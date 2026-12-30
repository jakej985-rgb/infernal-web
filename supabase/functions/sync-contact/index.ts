import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  getActiveGoogleToken,
  getOrCreateContactGroup,
  resolveGoogleShopLabel,
} from "../shared/google-client.ts";
import {
  buildGoogleContactPayload,
  personBelongsToContactGroup,
} from "../shared/google_labels.ts";
import {
  encodeGoogleContactPath,
  isJsonContentType,
  isSafeOrgId,
  isUuid,
  isValidGoogleContactResourceName,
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
      payload.table !== "clients" ||
      payload.schema !== "public"
    ) {
      return safeTextResponse(400, "Unexpected webhook event.");
    }

    const record = payload.record as Record<string, unknown> | undefined;
    if (!record || !isUuid(record.id) || !isSafeOrgId(record.org_id)) {
      return safeTextResponse(400, "Missing or invalid client identifier.");
    }

    const clientId = record.id.trim().toLowerCase();
    const orgId = record.org_id;

    let firstName = "";
    let lastName = "";
    let email = "";
    let phone = "";
    let notes = "";
    let googleContactName: string | null = null;
    let isDeleted = false;

    if (type === "DELETE") {
      // Never trust caller-supplied google_contact_resource_name on DELETE.
      // Consume only the authoritative trigger-recorded tombstone scoped to
      // (delete_event_id, 'clients', clientId, orgId).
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
          p_entity_table: "clients",
          p_entity_id: clientId,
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
      googleContactName = (delEvent as { google_resource_id: string }).google_resource_id;
    } else {
      const { data: row, error: rowError } = await supabaseAdmin
        .from("clients")
        .select("id, org_id, first_name, last_name, email, phone, notes, google_contact_resource_name, is_deleted")
        .eq("id", clientId)
        .eq("org_id", orgId)
        .maybeSingle();
      if (rowError || !row) {
        return safeTextResponse(404, "Client not found.");
      }
      firstName = typeof row.first_name === "string" ? row.first_name : "";
      lastName = typeof row.last_name === "string" ? row.last_name : "";
      email = typeof row.email === "string" ? row.email : "";
      phone = typeof row.phone === "string" ? row.phone : "";
      notes = typeof row.notes === "string" ? row.notes : "";
      googleContactName = typeof row.google_contact_resource_name === "string"
        ? row.google_contact_resource_name
        : null;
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

    if (type === "DELETE" || isDeleted) {
      if (googleContactName) {
        if (!isValidGoogleContactResourceName(googleContactName)) {
          return safeTextResponse(400, "Invalid Google contact resource name.");
        }
        const safePath = encodeGoogleContactPath(googleContactName);
        const delRes = await fetch(
          `https://people.googleapis.com/v1/${safePath}:deleteContact`,
          {
            method: "DELETE",
            headers: { Authorization: `Bearer ${credentials.accessToken}` },
          },
        );
        if (!delRes.ok && delRes.status !== 404 && delRes.status !== 410) {
          console.error(`sync-contact delete status=${delRes.status}`);
        }
        if (type !== "DELETE") {
          await supabaseAdmin
            .from("clients")
            .update({ google_contact_resource_name: null })
            .eq("id", clientId)
            .eq("org_id", orgId);
        }
      }
      return safeTextResponse(200, "ok (deleted/soft-deleted)");
    }

    const group = await getOrCreateContactGroup(
      orgId,
      credentials.accessToken,
      shopName,
      credentials.contactGroupResourceName,
    );
    const contactData = buildGoogleContactPayload({
      clientId,
      orgId,
      shopName,
      firstName,
      lastName,
      email,
      phone,
      notes,
      contactGroupResourceName: group.resourceName,
    });

    if (googleContactName) {
      if (!isValidGoogleContactResourceName(googleContactName)) {
        return safeTextResponse(400, "Invalid Google contact resource name.");
      }
      const safePath = encodeGoogleContactPath(googleContactName);
      const getRes = await fetch(
        `https://people.googleapis.com/v1/${safePath}?personFields=names,emailAddresses,phoneNumbers,biographies,memberships,userDefined`,
        {
          headers: { Authorization: `Bearer ${credentials.accessToken}` },
        },
      );
      if (getRes.ok) {
        const getData = await getRes.json();
        // Preserve any existing Google Contact labels the user added manually.
        const existingMemberships = Array.isArray(getData?.memberships) ? getData.memberships : [];
        let mergedMemberships = existingMemberships;
        if (group.resourceName && !personBelongsToContactGroup(getData, group.resourceName)) {
          mergedMemberships = [
            ...existingMemberships,
            { contactGroupMembership: { contactGroupResourceName: group.resourceName } },
          ];
        }
        const updatePayload: Record<string, unknown> = {
          etag: getData.etag,
          ...contactData,
          ...(group.resourceName ? { memberships: mergedMemberships } : {}),
        };
        const updateFields = group.resourceName
          ? "names,emailAddresses,phoneNumbers,biographies,memberships,userDefined"
          : "names,emailAddresses,phoneNumbers,biographies,userDefined";
        const updateRes = await fetch(
          `https://people.googleapis.com/v1/${safePath}:updateContact?updatePersonFields=${updateFields}`,
          {
            method: "PATCH",
            headers: {
              Authorization: `Bearer ${credentials.accessToken}`,
              "Content-Type": "application/json",
            },
            body: JSON.stringify(updatePayload),
          },
        );
        if (!updateRes.ok) {
          throw new Error(`Contact update failed (${updateRes.status}).`);
        }
        return safeTextResponse(200, "ok (updated)");
      }
      if (getRes.status !== 404 && getRes.status !== 410) {
        throw new Error(`Contact fetch failed (${getRes.status}).`);
      }
    }

    let createRes = await fetch("https://people.googleapis.com/v1/people:createContact", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${credentials.accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(contactData),
    });
    // Cached Contact Group was likely deleted in Google; refresh once and retry.
    if (!createRes.ok && (createRes.status === 400 || createRes.status === 404) && group.resourceName) {
      const refreshedGroup = await getOrCreateContactGroup(
        orgId,
        credentials.accessToken,
        shopName,
        undefined,
        true,
      );
      const retryPayload = buildGoogleContactPayload({
        clientId,
        orgId,
        shopName,
        firstName,
        lastName,
        email,
        phone,
        notes,
        contactGroupResourceName: refreshedGroup.resourceName,
      });
      createRes = await fetch("https://people.googleapis.com/v1/people:createContact", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${credentials.accessToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify(retryPayload),
      });
    }
    if (!createRes.ok) {
      throw new Error(`Contact create failed (${createRes.status}).`);
    }
    const createData = await createRes.json();
    if (isValidGoogleContactResourceName(createData?.resourceName)) {
      await supabaseAdmin
        .from("clients")
        .update({ google_contact_resource_name: createData.resourceName })
        .eq("id", clientId)
        .eq("org_id", orgId);
    }
    return safeTextResponse(200, googleContactName ? "ok (recreated)" : "ok (inserted)");
  } catch (error) {
    console.error("sync-contact failed:", error instanceof Error ? error.name : "unknown_error");
    return safeTextResponse(500, "Failed to sync contact.");
  }
});
