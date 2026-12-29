import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  buildIntegrationCorsHeaders,
  encryptSecretGcm,
  fetchOrganizationStatus,
  isAuthorizedShopCaller,
  isOriginAllowed,
  isSafeOrgId,
  parseAllowedOrigins,
  parseAndValidateSmtpPort,
  safeJsonResponse,
  SECURITY_RESPONSE_HEADERS,
  validateSmtpHostAndResolve,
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

    const { orgId, host, port, user: smtpUser, password } = body;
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

    const validatedPort = parseAndValidateSmtpPort(port);
    if (validatedPort === null) {
      return safeJsonResponse(400, { error: "Invalid SMTP port." }, corsHeaders);
    }
    if (
      typeof smtpUser !== "string" ||
      smtpUser.trim().length === 0 ||
      smtpUser.length > 254 ||
      /[\r\n\0]/.test(smtpUser) ||
      typeof password !== "string" ||
      password.length === 0 ||
      password.length > 1024
    ) {
      return safeJsonResponse(400, { error: "Invalid SMTP credentials." }, corsHeaders);
    }

    const hostCheck = await validateSmtpHostAndResolve(host);
    if (!hostCheck.ok) {
      return safeJsonResponse(400, { error: hostCheck.message }, corsHeaders);
    }

    const encryptionKey = Deno.env.get("SMTP_ENCRYPTION_KEY");
    if (!encryptionKey || encryptionKey.trim().length < 16) {
      return safeJsonResponse(503, { error: "SMTP encryption is not configured." }, corsHeaders);
    }
    const encryptedPass = await encryptSecretGcm(password, encryptionKey);

    const { data: saveRes, error: saveError } = await supabaseAdmin.rpc(
      "set_shop_smtp_integration",
      {
        p_org_id: orgId,
        p_smtp_host: hostCheck.host,
        p_smtp_port: validatedPort,
        p_smtp_user: smtpUser.trim(),
        p_encrypted_password: encryptedPass,
      },
    );
    if (saveError || !saveRes || (saveRes as { status?: string }).status !== "ok") {
      throw new Error("atomic_smtp_save_failed");
    }

    return safeJsonResponse(200, { success: true }, corsHeaders);
  } catch (error) {
    console.error("save-smtp-config failed:", error instanceof Error ? error.name : "unknown_error");
    return safeJsonResponse(500, { error: "Failed to save SMTP configuration." }, corsHeaders);
  }
});
