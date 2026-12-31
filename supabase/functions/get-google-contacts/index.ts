import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  getActiveGoogleToken,
  getOrCreateContactGroup,
  resolveGoogleShopLabel,
} from "../shared/google-client.ts";
import { personBelongsToContactGroup } from "../shared/google_labels.ts";
import {
  buildIntegrationCorsHeaders,
  fetchOrganizationStatus,
  isAuthorizedShopCaller,
  isOriginAllowed,
  isSafeOrgId,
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

    const credentials = await getActiveGoogleToken(orgId);
    const shopGroupOnly = body.shopGroupOnly === true;
    const shopName = await resolveGoogleShopLabel(orgId);
    const group = shopGroupOnly
      ? await getOrCreateContactGroup(
        orgId,
        credentials.accessToken,
        shopName,
        credentials.contactGroupResourceName,
      )
      : { resourceName: credentials.contactGroupResourceName ?? null, groupName: shopName };

    const contactsRes = await fetch(
      "https://people.googleapis.com/v1/people/me/connections?pageSize=200&personFields=names,emailAddresses,phoneNumbers,memberships",
      {
        headers: { Authorization: `Bearer ${credentials.accessToken}` },
      },
    );

    if (!contactsRes.ok) {
      throw new Error(`people_api_${contactsRes.status}`);
    }

    const responseData = await contactsRes.json();
    const rawConnections = Array.isArray(responseData?.connections) ? responseData.connections : [];
    const connections = shopGroupOnly
      ? (group.resourceName
        ? rawConnections.filter((p: Record<string, unknown>) =>
          personBelongsToContactGroup(p, group.resourceName!),
        )
        : [])
      : rawConnections;
    const contacts = connections.map((person: Record<string, unknown>) => {
      const names = Array.isArray(person?.names) ? person.names : [];
      const emails = Array.isArray(person?.emailAddresses) ? person.emailAddresses : [];
      const phones = Array.isArray(person?.phoneNumbers) ? person.phoneNumbers : [];
      return {
        name: typeof (names[0] as Record<string, unknown> | undefined)?.displayName === "string"
          ? (names[0] as Record<string, unknown>).displayName
          : "Unknown Name",
        email: typeof (emails[0] as Record<string, unknown> | undefined)?.value === "string"
          ? (emails[0] as Record<string, unknown>).value
          : "",
        phone: typeof (phones[0] as Record<string, unknown> | undefined)?.value === "string"
          ? (phones[0] as Record<string, unknown>).value
          : "",
      };
    });

    return safeJsonResponse(200, { contacts, contactGroupName: group.groupName }, corsHeaders);
  } catch (error) {
    const code = error instanceof Error && /^people_api_\d{3}$/.test(error.message)
      ? error.message
      : (error instanceof Error ? error.name : "unknown_error");
    console.error("get-google-contacts failed:", code);
    if (code === "people_api_403") {
      return safeJsonResponse(
        403,
        {
          error:
            "Google People API access denied. Enable People API in Google Cloud Console and verify Contacts permissions.",
        },
        corsHeaders,
      );
    }
    return safeJsonResponse(500, { error: "Failed to load Google contacts." }, corsHeaders);
  }
});
