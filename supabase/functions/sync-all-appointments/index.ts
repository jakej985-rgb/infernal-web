import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  getActiveGoogleToken,
  getOrCreateCalendar,
  resolveGoogleShopLabel,
} from "../shared/google-client.ts";
import { buildCalendarEventPayload } from "../shared/google_labels.ts";
import {
  buildIntegrationCorsHeaders,
  fetchOrganizationStatus,
  isAuthorizedShopCaller,
  isOriginAllowed,
  isSafeOrgId,
  isValidGoogleCalendarId,
  isValidGoogleEventId,
  parseAllowedOrigins,
  safeJsonResponse,
  SECURITY_RESPONSE_HEADERS,
} from "../shared/integration_security.ts";

serve(async (req: Request) => {
  const allowedOrigins = parseAllowedOrigins(Deno.env.get("ALLOWED_ORIGINS"));
  const corsHeaders = buildIntegrationCorsHeaders(req, allowedOrigins, "POST, OPTIONS");

  if (req.method === "OPTIONS") {
    if (!isOriginAllowed(req, allowedOrigins)) {
      return safeJsonResponse(403, { error: "Origin not allowed." });
    }
    return new Response("ok", { headers: { ...corsHeaders, ...SECURITY_RESPONSE_HEADERS } });
  }
  if (req.method !== "POST") {
    return safeJsonResponse(405, { error: "Method not allowed." }, corsHeaders);
  }
  if (!isOriginAllowed(req, allowedOrigins)) {
    return safeJsonResponse(403, { error: "Origin not allowed." });
  }

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return safeJsonResponse(401, { error: "Missing Authorization header." }, corsHeaders);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!supabaseUrl || !supabaseAnonKey || !supabaseServiceKey) {
      return safeJsonResponse(503, { error: "Service configuration is incomplete." }, corsHeaders);
    }

    const supabaseClient = createClient(supabaseUrl, supabaseAnonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: { user }, error: userError } = await supabaseClient.auth.getUser();
    if (userError || !user) {
      return safeJsonResponse(401, { error: "Unauthorized." }, corsHeaders);
    }

    let body: Record<string, unknown>;
    try {
      const parsed = await req.json();
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        return safeJsonResponse(400, { error: "Invalid request body." }, corsHeaders);
      }
      body = parsed as Record<string, unknown>;
    } catch {
      return safeJsonResponse(400, { error: "Invalid JSON body." }, corsHeaders);
    }

    const orgId = body.orgId;
    if (!isSafeOrgId(orgId)) {
      return safeJsonResponse(400, { error: "Missing or invalid orgId." }, corsHeaders);
    }

    const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);
    const { data: callerProfile, error: profileError } = await supabaseAdmin
      .from("users")
      .select("org_id, role, is_deleted")
      .eq("id", user.id)
      .maybeSingle();

    const orgStatus = await fetchOrganizationStatus(supabaseAdmin, orgId);
    if (profileError || !isAuthorizedShopCaller(callerProfile, orgId, ["admin"], orgStatus)) {
      return safeJsonResponse(403, { error: "Forbidden." }, corsHeaders);
    }

    const { data: integration, error: integrationError } = await supabaseAdmin
      .from("integration_settings")
      .select("google_connected, type")
      .eq("org_id", orgId)
      .maybeSingle();

    const googleConnected = integration?.google_connected === true ||
      integration?.type === "google";
    if (integrationError || !integration || !googleConnected) {
      return safeJsonResponse(400, { error: "Google integration is not active." }, corsHeaders);
    }

    const credentials = await getActiveGoogleToken(orgId);
    const shopName = await resolveGoogleShopLabel(orgId);
    const cal = await getOrCreateCalendar(orgId, credentials.accessToken, credentials.calendarId, shopName);
    const calendarId = cal.calendarId;
    if (!isValidGoogleCalendarId(calendarId)) {
      throw new Error("invalid_calendar_id");
    }
    const encodedCal = encodeURIComponent(calendarId);

    const { data: appointments, error: apptError } = await supabaseAdmin
      .from("appointments")
      .select("id, client_name, title, notes, start_time, end_time, google_event_id")
      .eq("org_id", orgId)
      .eq("is_deleted", false);

    if (apptError) {
      throw new Error("appointments_load_failed");
    }

    let successCount = 0;
    let failureCount = 0;

    for (const appt of appointments || []) {
      if (!appt.start_time || !appt.end_time) continue;
      const startDate = new Date(appt.start_time);
      const endDate = new Date(appt.end_time);
      if (!Number.isFinite(startDate.getTime()) || !Number.isFinite(endDate.getTime())) {
        failureCount++;
        continue;
      }

      const event = buildCalendarEventPayload({
        apptId: String(appt.id),
        orgId,
        shopName,
        clientName: typeof appt.client_name === "string" ? appt.client_name : null,
        title: typeof appt.title === "string" ? appt.title : null,
        notes: typeof appt.notes === "string" ? appt.notes : null,
        startIso: startDate.toISOString(),
        endIso: endDate.toISOString(),
      });

      try {
        if (appt.google_event_id) {
          if (!isValidGoogleEventId(appt.google_event_id)) {
            failureCount++;
            continue;
          }
          const updateRes = await fetch(
            `https://www.googleapis.com/calendar/v3/calendars/${encodedCal}/events/${encodeURIComponent(appt.google_event_id)}`,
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
            successCount++;
            continue;
          }
          if (updateRes.status !== 404 && updateRes.status !== 410) {
            console.error(`sync-all-appointments update status=${updateRes.status}`);
            failureCount++;
            continue;
          }
        }

        const createRes = await fetch(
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

        if (createRes.ok) {
          const createData = await createRes.json();
          if (isValidGoogleEventId(createData?.id)) {
            await supabaseAdmin
              .from("appointments")
              .update({ google_event_id: createData.id })
              .eq("id", appt.id)
              .eq("org_id", orgId);
          }
          successCount++;
        } else {
          console.error(`sync-all-appointments create status=${createRes.status}`);
          failureCount++;
        }
      } catch {
        failureCount++;
      }
    }

    return safeJsonResponse(
      200,
      {
        success: true,
        synced: successCount,
        failed: failureCount,
        calendarName: cal.calendarName,
      },
      corsHeaders,
    );
  } catch (error) {
    console.error("sync-all-appointments failed:", error instanceof Error ? error.name : "unknown_error");
    return safeJsonResponse(500, { error: "Failed to sync appointments." }, corsHeaders);
  }
});
