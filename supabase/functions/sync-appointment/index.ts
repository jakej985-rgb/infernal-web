import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  getActiveGoogleToken,
  getOrCreateCalendar,
  resolveGoogleShopLabel,
} from "../shared/google-client.ts";
import { buildCalendarEventPayload } from "../shared/google_labels.ts";
import {
  isJsonContentType,
  isSafeOrgId,
  isUuid,
  isValidGoogleCalendarId,
  isValidGoogleEventId,
  safeTextResponse,
  verifyWebhookRequest,
} from "../shared/integration_security.ts";

serve(async (req: Request) => {
  if (req.method !== "POST") {
    return safeTextResponse(405, "Method not allowed.");
  }

  const webhookAuth = await verifyWebhookRequest(req, Deno.env.get("INTERNAL_WEBHOOK_SECRET"));
  if (!webhookAuth.ok) {
    return safeTextResponse(webhookAuth.status, webhookAuth.message);
  }
  if (!isJsonContentType(req)) {
    return safeTextResponse(415, "Content-Type must be application/json.");
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!supabaseUrl || !supabaseServiceKey) {
    return safeTextResponse(503, "Service configuration is incomplete.");
  }
  const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);

  try {
    const rawBody = await req.text();
    if (rawBody.length > 65_536) {
      return safeTextResponse(413, "Payload too large.");
    }
    let payload: Record<string, unknown>;
    try {
      const parsed = JSON.parse(rawBody);
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        return safeTextResponse(400, "Invalid payload.");
      }
      payload = parsed as Record<string, unknown>;
    } catch {
      return safeTextResponse(400, "Invalid JSON payload.");
    }

    const type = payload.type;
    if (
      (type !== "INSERT" && type !== "UPDATE" && type !== "DELETE") ||
      payload.table !== "appointments" ||
      payload.schema !== "public"
    ) {
      return safeTextResponse(400, "Unexpected webhook event.");
    }

    const record = payload.record as Record<string, unknown> | undefined;
    if (!record || !isUuid(record.id) || !isSafeOrgId(record.org_id)) {
      return safeTextResponse(400, "Missing or invalid appointment identifier.");
    }

    const apptId = record.id.trim().toLowerCase();
    const orgId = record.org_id;

    // Fetch authoritative row for non-DELETE events, or consume the
    // trigger-recorded authoritative tombstone for DELETE events. Never trust
    // caller-supplied google_event_id values from webhook payloads.
    let clientName = "";
    let title = "";
    let notes = "";
    let startTime: string | null = null;
    let endTime: string | null = null;
    let googleEventId: string | null = null;
    let isDeleted = false;

    if (type === "DELETE") {
      isDeleted = true;
      const rawDeleteEventId = payload.delete_event_id;
      if (rawDeleteEventId === undefined || rawDeleteEventId === null) {
        return safeTextResponse(200, "ok (no authoritative delete event)");
      }
      if (!isUuid(rawDeleteEventId)) {
        return safeTextResponse(400, "Invalid delete event identifier.");
      }
      const { data: delEvent, error: delErr } = await supabaseAdmin.rpc(
        "consume_integration_delete_event",
        {
          p_delete_event_id: rawDeleteEventId.trim().toLowerCase(),
          p_entity_table: "appointments",
          p_entity_id: apptId,
          p_org_id: orgId,
        },
      );
      if (
        delErr ||
        !delEvent ||
        (delEvent as { status?: string }).status !== "ok" ||
        typeof (delEvent as { google_resource_id?: unknown }).google_resource_id !== "string"
      ) {
        return safeTextResponse(404, "Delete event not found.");
      }
      googleEventId = (delEvent as { google_resource_id: string }).google_resource_id;
    } else {
      const { data: row, error: rowError } = await supabaseAdmin
        .from("appointments")
        .select("id, org_id, client_name, title, notes, start_time, end_time, google_event_id, is_deleted")
        .eq("id", apptId)
        .eq("org_id", orgId)
        .maybeSingle();
      if (rowError || !row) {
        return safeTextResponse(404, "Appointment not found.");
      }
      clientName = typeof row.client_name === "string" ? row.client_name : "";
      title = typeof row.title === "string" ? row.title : "";
      notes = typeof row.notes === "string" ? row.notes : "";
      startTime = typeof row.start_time === "string" ? row.start_time : null;
      endTime = typeof row.end_time === "string" ? row.end_time : null;
      googleEventId = typeof row.google_event_id === "string" ? row.google_event_id : null;
      isDeleted = row.is_deleted === true;
    }

    const { data: integration, error: integrationError } = await supabaseAdmin
      .from("integration_settings")
      .select("type")
      .eq("org_id", orgId)
      .maybeSingle();

    if (integrationError || !integration || integration.type !== "google") {
      return safeTextResponse(200, "Google integration not active, skipping sync.");
    }

    const credentials = await getActiveGoogleToken(orgId);
    const shopName = await resolveGoogleShopLabel(orgId);
    const cal = await getOrCreateCalendar(orgId, credentials.accessToken, credentials.calendarId, shopName);
    let calendarId = cal.calendarId;
    if (!isValidGoogleCalendarId(calendarId)) {
      throw new Error("Invalid Google calendar identifier.");
    }
    let encodedCal = encodeURIComponent(calendarId);

    if (type === "DELETE" || isDeleted) {
      if (googleEventId) {
        if (!isValidGoogleEventId(googleEventId)) {
          return safeTextResponse(400, "Invalid Google event identifier.");
        }
        const delRes = await fetch(
          `https://www.googleapis.com/calendar/v3/calendars/${encodedCal}/events/${encodeURIComponent(googleEventId)}`,
          {
            method: "DELETE",
            headers: { Authorization: `Bearer ${credentials.accessToken}` },
          },
        );
        if (!delRes.ok && delRes.status !== 404 && delRes.status !== 410) {
          console.error(`sync-appointment delete status=${delRes.status}`);
        }
        if (type !== "DELETE") {
          await supabaseAdmin
            .from("appointments")
            .update({ google_event_id: null })
            .eq("id", apptId)
            .eq("org_id", orgId);
        }
      }
      return safeTextResponse(200, "ok (deleted/soft-deleted)");
    }

    if (!startTime || !endTime) {
      return safeTextResponse(200, "Missing start_time or end_time, skipping sync.");
    }
    const startDate = new Date(startTime);
    const endDate = new Date(endTime);
    if (!Number.isFinite(startDate.getTime()) || !Number.isFinite(endDate.getTime())) {
      return safeTextResponse(400, "Invalid appointment timestamps.");
    }

    const event = buildCalendarEventPayload({
      apptId,
      orgId,
      shopName,
      clientName,
      title,
      notes,
      startIso: startDate.toISOString(),
      endIso: endDate.toISOString(),
    });

    if (googleEventId) {
      if (!isValidGoogleEventId(googleEventId)) {
        return safeTextResponse(400, "Invalid Google event identifier.");
      }
      const updateRes = await fetch(
        `https://www.googleapis.com/calendar/v3/calendars/${encodedCal}/events/${encodeURIComponent(googleEventId)}`,
        {
          method: "PUT",
          headers: {
            Authorization: `Bearer ${credentials.accessToken}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify(event),
        },
      );
      if (updateRes.ok) {
        return safeTextResponse(200, "ok (updated)");
      }
      if (updateRes.status !== 404 && updateRes.status !== 410) {
        throw new Error(`Calendar update failed (${updateRes.status}).`);
      }
    }

    let createRes = await fetch(
      `https://www.googleapis.com/calendar/v3/calendars/${encodedCal}/events`,
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${credentials.accessToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify(event),
      },
    );
    // Cached calendar may have been deleted in Google; re-resolve once and retry.
    if (createRes.status === 404 && calendarId !== "primary") {
      const refreshed = await getOrCreateCalendar(
        orgId,
        credentials.accessToken,
        undefined,
        shopName,
        true,
      );
      if (isValidGoogleCalendarId(refreshed.calendarId)) {
        calendarId = refreshed.calendarId;
        encodedCal = encodeURIComponent(calendarId);
        createRes = await fetch(
          `https://www.googleapis.com/calendar/v3/calendars/${encodedCal}/events`,
          {
            method: "POST",
            headers: {
              Authorization: `Bearer ${credentials.accessToken}`,
              "Content-Type": "application/json",
            },
            body: JSON.stringify(event),
          },
        );
      }
    }
    if (!createRes.ok) {
      throw new Error(`Calendar create failed (${createRes.status}).`);
    }
    const createData = await createRes.json();
    if (isValidGoogleEventId(createData?.id)) {
      await supabaseAdmin
        .from("appointments")
        .update({ google_event_id: createData.id })
        .eq("id", apptId)
        .eq("org_id", orgId);
    }
    return safeTextResponse(200, googleEventId ? "ok (recreated)" : "ok (inserted)");
  } catch (error) {
    console.error("sync-appointment failed:", error instanceof Error ? error.name : "unknown_error");
    return safeTextResponse(500, "Failed to sync appointment.");
  }
});
