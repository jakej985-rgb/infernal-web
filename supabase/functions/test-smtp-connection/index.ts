import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import nodemailer from "npm:nodemailer@^6.9.0";
import {
  buildIntegrationCorsHeaders,
  buildPinnedSmtpTransportOptions,
  fetchOrganizationStatus,
  isAuthorizedShopCaller,
  isOriginAllowed,
  isSafeOrgId,
  isValidEmailAddress,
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

    const cleanUser = smtpUser.trim();
    const transporter = nodemailer.createTransport(
      buildPinnedSmtpTransportOptions(
        hostCheck,
        validatedPort,
        { user: cleanUser, pass: password },
        { connectionTimeout: 10000, greetingTimeout: 10000, socketTimeout: 15000 },
      ),
    );

    await transporter.verify();

    if (isValidEmailAddress(cleanUser)) {
      await transporter.sendMail({
        from: cleanUser,
        to: cleanUser,
        subject: "Infernal Ink & Steel - SMTP Connection Test",
        text: "Thy connection to the SMTP server is verified and active.",
      });
    }

    return safeJsonResponse(200, { success: true }, corsHeaders);
  } catch (error) {
    console.error("test-smtp-connection failed:", error instanceof Error ? error.name : "unknown_error");
    return safeJsonResponse(502, { error: "SMTP connection test failed." }, corsHeaders);
  }
});
