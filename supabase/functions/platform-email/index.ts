import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  buildIntegrationCorsHeaders,
  buildPinnedSmtpTransportOptions,
  decryptSecretGcm,
  encryptSecretGcm,
  isOriginAllowed,
  isValidEmailAddress,
  parseAllowedOrigins,
  parseAndValidateSmtpPort,
  safeJsonResponse,
  sanitizeHeaderValue,
  SECURITY_RESPONSE_HEADERS,
  type ValidatedSmtpHost,
  validateSmtpHostAndResolve,
} from "../shared/integration_security.ts";

// Signed-in endpoint for platform admin email sending.
//
// The caller must be an active platform admin (role su). Actions:
//   save-smtp    Save an SMTP server and its AES-256-GCM encrypted password.
//   test-smtp    Check the SMTP settings and send a test email to the caller.
//   disconnect   Remove the SMTP connection and its password.
//   send         Send one email. If no SMTP or Google connection exists, or
//                the SMTP send fails, return sent=false and fallback=system
//                so the app opens the system email app.
//
// Hardened (A-06): explicit ALLOWED_ORIGINS CORS, AES-256-GCM encryption via
// shared helper (no CBC, no hardcoded fallback), SSRF host/IP and strict port
// validation, and sanitized errors/logs.

const ACTIONS = ["save-smtp", "test-smtp", "disconnect", "send"] as const;
const PLATFORM_KEY_LABEL = "PLATFORM_SMTP_ENCRYPTION_KEY";

function cleanText(value: unknown, maxLength: number): string {
  if (typeof value !== "string") return "";
  return value.trim().slice(0, maxLength);
}

type SmtpSettings = {
  host: string;
  port: number;
  user: string;
  password: string;
};

function readSmtpPayload(payload: Record<string, unknown>): SmtpSettings | string {
  const host = cleanText(payload.host, 253);
  const port = parseAndValidateSmtpPort(payload.port);
  const user = sanitizeHeaderValue(payload.user, 254);
  const password = typeof payload.password === "string" ? payload.password : "";

  if (!host || /[\s\r\n\0]/.test(host)) return "Enter a valid SMTP host.";
  if (port === null) return "Enter a permitted SMTP port (25, 465, 587, or 2525).";
  if (!user) return "Enter the SMTP user.";
  if (!password || password.length > 1024) return "Enter a valid SMTP password.";
  return { host, port, user, password };
}

async function createTransport(
  hostCheck: ValidatedSmtpHost,
  port: number,
  user: string,
  password: string,
) {
  const nodemailerModule = await import("npm:nodemailer@^6.9.0");
  const nodemailer = (nodemailerModule as { default?: unknown }).default ?? nodemailerModule;
  const createTransportFn = (nodemailer as {
    createTransport: (options: Record<string, unknown>) => {
      verify: () => Promise<void>;
      sendMail: (message: Record<string, unknown>) => Promise<void>;
    };
  }).createTransport;

  return createTransportFn(
    buildPinnedSmtpTransportOptions(
      hostCheck,
      port,
      { user, pass: password },
      { connectionTimeout: 5000, greetingTimeout: 5000, socketTimeout: 10000 },
    ),
  );
}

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
    const authHeader = req.headers.get("Authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "").trim();
    if (!token) {
      return safeJsonResponse(401, { error: "Sign in required." }, corsHeaders);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!supabaseUrl || !supabaseServiceKey) {
      return safeJsonResponse(503, { error: "Service configuration is incomplete." }, corsHeaders);
    }

    const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey, {
      auth: { persistSession: false, autoRefreshToken: false, flowType: "implicit" },
    });

    const { data: callerData, error: callerError } = await supabaseAdmin.auth.getUser(token);
    if (callerError || !callerData.user) {
      return safeJsonResponse(401, { error: "Sign in required." }, corsHeaders);
    }

    const { data: callerProfile, error: profileError } = await supabaseAdmin
      .from("users")
      .select("role, is_deleted, email")
      .eq("id", callerData.user.id)
      .maybeSingle();

    if (profileError) {
      throw new Error("profile_lookup_failed");
    }
    if (
      !callerProfile ||
      callerProfile.is_deleted === true ||
      String(callerProfile.role ?? "").trim().toLowerCase() !== "su"
    ) {
      return safeJsonResponse(
        403,
        { error: "Only platform admins can manage platform email." },
        corsHeaders,
      );
    }

    const callerEmail = sanitizeHeaderValue(
      callerProfile.email ?? callerData.user.email ?? "",
      254,
    );

    const parsed = await req.json().catch(() => null);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return safeJsonResponse(400, { error: "Invalid request body." }, corsHeaders);
    }
    const payload = parsed as Record<string, unknown>;
    const action = typeof payload.action === "string" ? payload.action.trim() : "";
    if (!ACTIONS.includes(action as typeof ACTIONS[number])) {
      return safeJsonResponse(400, { error: "Unknown email action." }, corsHeaders);
    }

    if (action === "save-smtp") {
      const smtp = readSmtpPayload(payload);
      if (typeof smtp === "string") {
        return safeJsonResponse(400, { error: smtp }, corsHeaders);
      }

      const hostCheck = await validateSmtpHostAndResolve(smtp.host);
      if (!hostCheck.ok) {
        return safeJsonResponse(400, { error: hostCheck.message }, corsHeaders);
      }

      const encryptionKey = Deno.env.get(PLATFORM_KEY_LABEL);
      if (!encryptionKey || encryptionKey.trim().length < 16) {
        return safeJsonResponse(
          503,
          { error: "Platform SMTP encryption is not configured." },
          corsHeaders,
        );
      }
      const encryptedPassword = await encryptSecretGcm(
        smtp.password,
        encryptionKey,
        PLATFORM_KEY_LABEL,
      );

      const nowIso = new Date().toISOString();
      const { error: secretsError } = await supabaseAdmin
        .from("platform_email_secrets")
        .upsert({
          id: 1,
          smtp_password: encryptedPassword,
          updated_at: nowIso,
        }, { onConflict: "id" });
      if (secretsError) {
        throw new Error("secret_save_failed");
      }

      const { error: settingsError } = await supabaseAdmin
        .from("platform_email_settings")
        .upsert({
          id: 1,
          type: "smtp",
          smtp_connected: true,
          smtp_host: hostCheck.host,
          smtp_port: smtp.port,
          smtp_user: smtp.user,
          google_connected: false,
          updated_at: nowIso,
        }, { onConflict: "id" });
      if (settingsError) {
        throw new Error("settings_save_failed");
      }

      return safeJsonResponse(200, { success: true }, corsHeaders);
    }

    if (action === "test-smtp") {
      const smtp = readSmtpPayload(payload);
      if (typeof smtp === "string") {
        return safeJsonResponse(400, { error: smtp }, corsHeaders);
      }

      const hostCheck = await validateSmtpHostAndResolve(smtp.host);
      if (!hostCheck.ok) {
        return safeJsonResponse(400, { error: hostCheck.message }, corsHeaders);
      }

      const transporter = await createTransport(hostCheck, smtp.port, smtp.user, smtp.password);
      await transporter.verify();
      const testRecipient = isValidEmailAddress(callerEmail)
        ? callerEmail
        : isValidEmailAddress(smtp.user)
        ? smtp.user
        : "";
      if (testRecipient) {
        await transporter.sendMail({
          from: smtp.user,
          to: testRecipient,
          subject: "Ink & Steel Platform Email Test",
          text: "Your platform admin SMTP connection works. This is a test email.",
        });
      }
      return safeJsonResponse(200, { success: true }, corsHeaders);
    }

    if (action === "disconnect") {
      const nowIso = new Date().toISOString();
      const { error: secretsError } = await supabaseAdmin
        .from("platform_email_secrets")
        .delete()
        .eq("id", 1);
      if (secretsError) {
        throw new Error("secret_delete_failed");
      }

      const { error: settingsError } = await supabaseAdmin
        .from("platform_email_settings")
        .upsert({
          id: 1,
          type: null,
          smtp_connected: false,
          smtp_host: null,
          smtp_port: 587,
          smtp_user: null,
          google_connected: false,
          updated_at: nowIso,
        }, { onConflict: "id" });
      if (settingsError) {
        throw new Error("settings_reset_failed");
      }

      return safeJsonResponse(200, { success: true }, corsHeaders);
    }

    // send
    const to = sanitizeHeaderValue(payload.to, 254);
    const subject = sanitizeHeaderValue(payload.subject, 300);
    const text = cleanText(payload.text, 20000);
    if (!isValidEmailAddress(to)) {
      return safeJsonResponse(400, { error: "Enter a valid recipient email address." }, corsHeaders);
    }
    if (!subject) {
      return safeJsonResponse(400, { error: "Email subject is required." }, corsHeaders);
    }
    if (!text) {
      return safeJsonResponse(400, { error: "Email body is required." }, corsHeaders);
    }

    const { data: settings, error: settingsError } = await supabaseAdmin
      .from("platform_email_settings")
      .select("type, smtp_connected, smtp_host, smtp_port, smtp_user, google_connected")
      .eq("id", 1)
      .maybeSingle();
    if (settingsError) {
      throw new Error("settings_load_failed");
    }

    if (
      !settings ||
      settings.smtp_connected !== true ||
      settings.type !== "smtp" ||
      !settings.smtp_host ||
      !settings.smtp_user
    ) {
      return safeJsonResponse(200, { sent: false, fallback: "system" }, corsHeaders);
    }

    try {
      const hostCheck = await validateSmtpHostAndResolve(settings.smtp_host);
      const port = parseAndValidateSmtpPort(settings.smtp_port);
      const smtpUser = sanitizeHeaderValue(settings.smtp_user, 254);
      if (!hostCheck.ok || port === null || !smtpUser) {
        return safeJsonResponse(
          200,
          {
            sent: false,
            fallback: "system",
            error: "Saved SMTP configuration is invalid or blocked.",
          },
          corsHeaders,
        );
      }

      const { data: secrets, error: secretsError } = await supabaseAdmin
        .from("platform_email_secrets")
        .select("smtp_password")
        .eq("id", 1)
        .maybeSingle();
      if (secretsError) throw new Error("secret_load_failed");
      if (!secrets?.smtp_password) {
        return safeJsonResponse(
          200,
          {
            sent: false,
            fallback: "system",
            error: "SMTP credentials are unavailable. Save SMTP settings again.",
          },
          corsHeaders,
        );
      }

      const password = await decryptSecretGcm(
        String(secrets.smtp_password),
        Deno.env.get(PLATFORM_KEY_LABEL),
        PLATFORM_KEY_LABEL,
      );
      const transporter = await createTransport(hostCheck, port, smtpUser, password);
      await transporter.sendMail({
        from: smtpUser,
        to,
        subject,
        text,
      });
      return safeJsonResponse(200, { sent: true, provider: "smtp" }, corsHeaders);
    } catch (sendError) {
      console.error(
        "platform-email SMTP send failed:",
        sendError instanceof Error ? sendError.name : "unknown_error",
      );
      return safeJsonResponse(
        200,
        {
          sent: false,
          fallback: "system",
          error: "SMTP send failed.",
        },
        corsHeaders,
      );
    }
  } catch (error) {
    console.error(
      "platform-email error:",
      error instanceof Error ? error.name : "unknown_error",
    );
    return safeJsonResponse(500, { error: "Request failed." }, corsHeaders);
  }
});
