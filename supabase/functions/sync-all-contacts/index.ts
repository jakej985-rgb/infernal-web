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
  buildIntegrationCorsHeaders,
  encodeGoogleContactPath,
  fetchOrganizationStatus,
  isAuthorizedShopCaller,
  isOriginAllowed,
  isSafeOrgId,
  isValidGoogleContactResourceName,
  parseAllowedOrigins,
  safeJsonResponse,
  SECURITY_RESPONSE_HEADERS,
} from "../shared/integration_security.ts";

serve(async (req: Request) => {
  const allowedOrigins = parseAllowedOrigins(Deno.env.get("ALLOWED_ORIGINS"));
  const corsHeaders = buildIntegrationCorsHeaders(
    req,
    allowedOrigins,
    "POST, OPTIONS",
  );

  if (req.method === "OPTIONS") {
    if (!isOriginAllowed(req, allowedOrigins)) {
      return safeJsonResponse(403, { error: "Origin not allowed." });
    }
    return new Response("ok", {
      headers: { ...corsHeaders, ...SECURITY_RESPONSE_HEADERS },
    });
  }
  if (req.method !== "POST") {
    return safeJsonResponse(405, { error: "Method not allowed." }, corsHeaders);
  }
  if (!isOriginAllowed(req, allowedOrigins)) {
    return safeJsonResponse(403, { error: "Origin not allowed." }, corsHeaders);
  }

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return safeJsonResponse(
        401,
        { error: "Missing Authorization header." },
        corsHeaders,
      );
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!supabaseUrl || !supabaseAnonKey || !supabaseServiceKey) {
      return safeJsonResponse(
        503,
        { error: "Service configuration is incomplete." },
        corsHeaders,
      );
    }

    const supabaseClient = createClient(supabaseUrl, supabaseAnonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const {
      data: { user },
      error: userError,
    } = await supabaseClient.auth.getUser();
    if (userError || !user) {
      return safeJsonResponse(401, { error: "Unauthorized." }, corsHeaders);
    }

    let body: Record<string, unknown>;
    try {
      const parsed = await req.json();
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        return safeJsonResponse(
          400,
          { error: "Invalid request body." },
          corsHeaders,
        );
      }
      body = parsed as Record<string, unknown>;
    } catch {
      return safeJsonResponse(400, { error: "Invalid JSON body." }, corsHeaders);
    }

    const orgId = body.orgId;
    if (!isSafeOrgId(orgId)) {
      return safeJsonResponse(
        400,
        { error: "Missing or invalid orgId." },
        corsHeaders,
      );
    }

    const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);
    const { data: callerProfile, error: profileError } = await supabaseAdmin
      .from("users")
      .select("org_id, role, is_deleted")
      .eq("id", user.id)
      .maybeSingle();

    const orgStatus = await fetchOrganizationStatus(supabaseAdmin, orgId);
    if (
      profileError ||
      !isAuthorizedShopCaller(callerProfile, orgId, ["admin"], orgStatus)
    ) {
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
      return safeJsonResponse(
        400,
        { error: "Google integration is not connected." },
        corsHeaders,
      );
    }

    const credentials = await getActiveGoogleToken(orgId);
    const shopName = await resolveGoogleShopLabel(orgId);
    let group = await getOrCreateContactGroup(
      orgId,
      credentials.accessToken,
      shopName,
      credentials.contactGroupResourceName,
    );

    const { data: clients, error: clientsError } = await supabaseAdmin
      .from("clients")
      .select(
        "id, first_name, last_name, email, phone, notes, google_contact_resource_name",
      )
      .eq("org_id", orgId)
      .eq("is_deleted", false);

    if (clientsError) {
      throw new Error("clients_load_failed");
    }

    let successCount = 0;
    let failureCount = 0;

    for (const row of clients || []) {
      const clientId = String(row.id);
      const firstName = typeof row.first_name === "string" ? row.first_name : "";
      const lastName = typeof row.last_name === "string" ? row.last_name : "";
      const email = typeof row.email === "string" ? row.email : "";
      const phone = typeof row.phone === "string" ? row.phone : "";
      const notes = typeof row.notes === "string" ? row.notes : "";
      const existingResource = typeof row.google_contact_resource_name === "string"
        ? row.google_contact_resource_name
        : null;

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

      try {
        if (existingResource && isValidGoogleContactResourceName(existingResource)) {
          const safePath = encodeGoogleContactPath(existingResource);
          const getRes = await fetch(
            `https://people.googleapis.com/v1/${safePath}?personFields=names,emailAddresses,phoneNumbers,biographies,memberships,userDefined`,
            { headers: { Authorization: `Bearer ${credentials.accessToken}` } },
          );
          if (getRes.ok) {
            const getData = await getRes.json();
            const existingMemberships = Array.isArray(getData?.memberships)
              ? getData.memberships
              : [];
            let mergedMemberships = existingMemberships;
            if (
              group.resourceName &&
              !personBelongsToContactGroup(getData, group.resourceName)
            ) {
              mergedMemberships = [
                ...existingMemberships,
                {
                  contactGroupMembership: {
                    contactGroupResourceName: group.resourceName,
                  },
                },
              ];
            }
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
                body: JSON.stringify({
                  etag: getData.etag,
                  ...contactData,
                  ...(group.resourceName ? { memberships: mergedMemberships } : {}),
                }),
              },
            );
            if (updateRes.ok) {
              successCount++;
              continue;
            }
            console.error(`sync-all-contacts update status=${updateRes.status}`);
            failureCount++;
            continue;
          }
          if (getRes.status !== 404 && getRes.status !== 410) {
            console.error(`sync-all-contacts fetch status=${getRes.status}`);
            failureCount++;
            continue;
          }
        }

        let createRes = await fetch(
          "https://people.googleapis.com/v1/people:createContact",
          {
            method: "POST",
            headers: {
              Authorization: `Bearer ${credentials.accessToken}`,
              "Content-Type": "application/json",
            },
            body: JSON.stringify(contactData),
          },
        );
        if (
          !createRes.ok &&
          (createRes.status === 400 || createRes.status === 404) &&
          group.resourceName
        ) {
          group = await getOrCreateContactGroup(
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
            contactGroupResourceName: group.resourceName,
          });
          createRes = await fetch(
            "https://people.googleapis.com/v1/people:createContact",
            {
              method: "POST",
              headers: {
                Authorization: `Bearer ${credentials.accessToken}`,
                "Content-Type": "application/json",
              },
              body: JSON.stringify(retryPayload),
            },
          );
        }

        if (createRes.ok) {
          const createData = await createRes.json();
          if (isValidGoogleContactResourceName(createData?.resourceName)) {
            await supabaseAdmin
              .from("clients")
              .update({ google_contact_resource_name: createData.resourceName })
              .eq("id", clientId)
              .eq("org_id", orgId);
          }
          successCount++;
        } else {
          console.error(`sync-all-contacts create status=${createRes.status}`);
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
        contactGroupName: group.groupName,
      },
      corsHeaders,
    );
  } catch (error) {
    console.error(
      "sync-all-contacts failed:",
      error instanceof Error ? error.name : "unknown_error",
    );
    return safeJsonResponse(
      500,
      { error: "Failed to sync contacts." },
      corsHeaders,
    );
  }
});
