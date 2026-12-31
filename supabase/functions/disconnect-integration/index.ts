import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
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

    const rawTarget = typeof body.target === "string" ? body.target.trim().toLowerCase() : "all";
    if (rawTarget !== "all" && rawTarget !== "google" && rawTarget !== "smtp") {
      return safeJsonResponse(400, { error: "Invalid disconnect target." }, corsHeaders);
    }

    if (rawTarget === "all") {
      const { error: secretsError } = await supabaseAdmin
        .from("integration_secrets")
        .delete()
        .eq("org_id", orgId);
      if (secretsError) {
        throw new Error("secret_delete_failed");
      }

      const { error: settingsError } = await supabaseAdmin
        .from("integration_settings")
        .upsert({
          org_id: orgId,
          type: null,
          google_connected: false,
          google_email: null,
          google_scopes: null,
          google_email_enabled: false,
          google_calendar_name: null,
          google_contact_group_name: null,
          smtp_connected: false,
          smtp_host: null,
          smtp_port: 587,
          smtp_user: null,
          updated_at: new Date().toISOString(),
        });
      if (settingsError) {
        throw new Error("settings_reset_failed");
      }
      return safeJsonResponse(200, { success: true, target: "all" }, corsHeaders);
    }

    const { data: existing } = await supabaseAdmin
      .from("integration_settings")
      .select("google_connected, smtp_connected")
      .eq("org_id", orgId)
      .maybeSingle();

    const nowIso = new Date().toISOString();
    if (rawTarget === "google") {
      const { error: secErr } = await supabaseAdmin
        .from("integration_secrets")
        .update({
          google_access_token: null,
          google_refresh_token: null,
          google_expiry_date: null,
          google_calendar_id: null,
          google_contact_group_resource_name: null,
          updated_at: nowIso,
        })
        .eq("org_id", orgId);
      if (secErr) throw new Error("secret_update_failed");

      const keepSmtp = existing?.smtp_connected === true;
      const { error: setErr } = await supabaseAdmin
        .from("integration_settings")
        .update({
          type: keepSmtp ? "smtp" : null,
          google_connected: false,
          google_email: null,
          google_scopes: null,
          google_email_enabled: false,
          google_calendar_name: null,
          google_contact_group_name: null,
          updated_at: nowIso,
        })
        .eq("org_id", orgId);
      if (setErr) throw new Error("settings_update_failed");
      return safeJsonResponse(200, { success: true, target: "google" }, corsHeaders);
    }

    // rawTarget === "smtp": keep Google Calendar & Contacts intact.
    const { error: secErr } = await supabaseAdmin
      .from("integration_secrets")
      .update({ smtp_password: null, updated_at: nowIso })
      .eq("org_id", orgId);
    if (secErr) throw new Error("secret_update_failed");

    const keepGoogle = existing?.google_connected === true;
    const { error: setErr } = await supabaseAdmin
      .from("integration_settings")
      .update({
        type: keepGoogle ? "google" : null,
        smtp_connected: false,
        smtp_host: null,
        smtp_port: 587,
        smtp_user: null,
        updated_at: nowIso,
      })
      .eq("org_id", orgId);
    if (setErr) throw new Error("settings_update_failed");

    return safeJsonResponse(200, { success: true, target: "smtp" }, corsHeaders);
  } catch (error) {
    console.error("disconnect-integration failed:", error instanceof Error ? error.name : "unknown_error");
    return safeJsonResponse(500, { error: "Failed to disconnect integration." }, corsHeaders);
  }
});
