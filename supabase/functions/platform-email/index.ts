import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import crypto from "node:crypto";
import { Buffer } from "node:buffer";

// Signed-in endpoint for platform admin email sending.
//
// The caller must be an active platform admin (role su). Actions:
//   save-smtp    Save an SMTP server and its encrypted password.
//   test-smtp    Check the SMTP settings and send a test email to the caller.
//   disconnect   Remove the SMTP connection and its password.
//   send         Send one email. If no SMTP or Google connection exists, or
//                the SMTP send fails, return sent=false and fallback=system
//                so the app opens the system email app.
//
// Google is not set up yet and has no connection path here.

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const ACTIONS = ["save-smtp", "test-smtp", "disconnect", "send"] as const;
const ALGORITHM = "aes-256-cbc";

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function getSecretKey(): Buffer {
  const keyBase = (Deno.env.get("PLATFORM_SMTP_ENCRYPTION_KEY") ?? "").trim();
  if (!keyBase) {
    throw new Error("Platform SMTP encryption key is not configured on the server.");
  }
  return crypto.createHash("sha256").update(keyBase).digest();
}

function encrypt(text: string): string {
  const iv = crypto.randomBytes(16);
  const cipher = crypto.createCipheriv(ALGORITHM, getSecretKey(), iv);
  let encrypted = cipher.update(text, "utf8", "hex");
  encrypted += cipher.final("hex");
  return `${iv.toString("hex")}:${encrypted}`;
}

function decrypt(encryptedText: string): string {
  const parts = encryptedText.split(":");
  if (parts.length !== 2) throw new Error("Invalid encrypted text format");
  const iv = Buffer.from(parts[0], "hex");
  const cipherText = parts[1];
  const decipher = crypto.createDecipheriv(ALGORITHM, getSecretKey(), iv);
  let decrypted = decipher.update(cipherText, "hex", "utf8");
  decrypted += decipher.final("utf8");
  return decrypted;
}

function cleanText(value: unknown, maxLength: number): string {
  if (typeof value !== "string") return "";
  return value.trim().slice(0, maxLength);
}

function parsePort(value: unknown): number | null {
  const port = typeof value === "string" && value.trim() !== ""
    ? Number(value.trim())
    : typeof value === "number"
    ? value
    : NaN;
  if (!Number.isInteger(port) || port < 1 || port > 65535) return null;
  return port;
}

type SmtpSettings = {
  host: string;
  port: number;
  user: string;
  password: string;
};

function readSmtpPayload(payload: Record<string, unknown>): SmtpSettings | string {
  const host = cleanText(payload.host, 253);
  const port = parsePort(payload.port);
  const user = cleanText(payload.user, 320);
  const password = typeof payload.password === "string" ? payload.password : "";

  if (!host || /\s/.test(host)) return "Enter a valid SMTP host.";
  if (port === null) return "Enter a valid SMTP port between 1 and 65535.";
  if (!user) return "Enter the SMTP user.";
  if (!password) return "Enter the SMTP password.";
  return { host, port, user, password };
}

async function createTransport(settings: SmtpSettings) {
  const nodemailerModule = await import("npm:nodemailer@^6.9.0");
  const nodemailer = (nodemailerModule as { default?: unknown }).default ?? nodemailerModule;
  const createTransportFn = (nodemailer as {
    createTransport: (options: Record<string, unknown>) => {
      verify: () => Promise<void>;
      sendMail: (message: Record<string, unknown>) => Promise<void>;
    };
  }).createTransport;

  return createTransportFn({
    host: settings.host,
    port: settings.port,
    secure: settings.port === 465,
    auth: { user: settings.user, pass: settings.password },
    connectionTimeout: 5000,
    greetingTimeout: 5000,
    socketTimeout: 10000,
  });
}

serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return json({ error: "Method not allowed" }, 405);
  }

  try {
    const authHeader = req.headers.get("Authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "").trim();
    if (!token) {
      return json({ error: "Sign in required." }, 401);
    }

    const supabaseAdmin = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
      { auth: { persistSession: false, autoRefreshToken: false, flowType: "implicit" } },
    );

    const { data: callerData, error: callerError } = await supabaseAdmin.auth.getUser(token);
    if (callerError || !callerData.user) {
      return json({ error: "Sign in required." }, 401);
    }

    const { data: callerProfile, error: profileError } = await supabaseAdmin
      .from("users")
      .select("role, is_deleted, email")
      .eq("id", callerData.user.id)
      .maybeSingle();

    if (profileError) {
      throw new Error(`Failed to check caller: ${profileError.message}`);
    }
    if (
      !callerProfile ||
      callerProfile.is_deleted ||
      String(callerProfile.role ?? "").toLowerCase() !== "su"
    ) {
      return json({ error: "Only platform admins can manage platform email." }, 403);
    }

    const callerEmail = cleanText(
      callerProfile.email ?? callerData.user.email ?? "",
      320,
    );

    const payload = await req.json().catch(() => ({}));
    const action = typeof payload.action === "string" ? payload.action.trim() : "";
    if (!ACTIONS.includes(action as typeof ACTIONS[number])) {
      return json({ error: "Unknown email action." }, 400);
    }

    if (action === "save-smtp") {
      const smtp = readSmtpPayload(payload);
      if (typeof smtp === "string") return json({ error: smtp }, 400);

      const nowIso = new Date().toISOString();
      const { error: secretsError } = await supabaseAdmin
        .from("platform_email_secrets")
        .upsert({
          id: 1,
          smtp_password: encrypt(smtp.password),
          updated_at: nowIso,
        }, { onConflict: "id" });
      if (secretsError) {
        throw new Error(`Failed to save SMTP secret: ${secretsError.message}`);
      }

      const { error: settingsError } = await supabaseAdmin
        .from("platform_email_settings")
        .upsert({
          id: 1,
          type: "smtp",
          smtp_connected: true,
          smtp_host: smtp.host,
          smtp_port: smtp.port,
          smtp_user: smtp.user,
          google_connected: false,
          updated_at: nowIso,
        }, { onConflict: "id" });
      if (settingsError) {
        throw new Error(`Failed to save SMTP settings: ${settingsError.message}`);
      }

      return json({ success: true });
    }

    if (action === "test-smtp") {
      const smtp = readSmtpPayload(payload);
      if (typeof smtp === "string") return json({ error: smtp }, 400);

      const transporter = await createTransport(smtp);
      await transporter.verify();
      await transporter.sendMail({
        from: smtp.user,
        to: callerEmail || smtp.user,
        subject: "Ink & Steel Platform Email Test",
        text: "Your platform admin SMTP connection works. This is a test email.",
      });
      return json({ success: true });
    }

    if (action === "disconnect") {
      const nowIso = new Date().toISOString();
      const { error: secretsError } = await supabaseAdmin
        .from("platform_email_secrets")
        .delete()
        .eq("id", 1);
      if (secretsError) {
        throw new Error(`Failed to clear SMTP secret: ${secretsError.message}`);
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
        throw new Error(`Failed to clear SMTP settings: ${settingsError.message}`);
      }

      return json({ success: true });
    }

    // send
    const to = cleanText(payload.to, 320);
    const subject = cleanText(payload.subject, 300);
    const text = cleanText(payload.text, 20000);
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(to)) {
      return json({ error: "Enter a valid recipient email address." }, 400);
    }
    if (!subject) return json({ error: "Email subject is required." }, 400);
    if (!text) return json({ error: "Email body is required." }, 400);

    const { data: settings, error: settingsError } = await supabaseAdmin
      .from("platform_email_settings")
      .select("type, smtp_connected, smtp_host, smtp_port, smtp_user, google_connected")
      .eq("id", 1)
      .maybeSingle();
    if (settingsError) {
      throw new Error(`Failed to read email settings: ${settingsError.message}`);
    }

    if (
      !settings ||
      settings.smtp_connected !== true ||
      settings.type !== "smtp" ||
      !settings.smtp_host ||
      !settings.smtp_user
    ) {
      return json({ sent: false, fallback: "system" });
    }

    try {
      const { data: secrets, error: secretsError } = await supabaseAdmin
        .from("platform_email_secrets")
        .select("smtp_password")
        .eq("id", 1)
        .maybeSingle();
      if (secretsError) throw new Error(secretsError.message);
      if (!secrets?.smtp_password) {
        throw new Error("SMTP password is missing. Save the SMTP settings again.");
      }

      const password = decrypt(String(secrets.smtp_password));
      const transporter = await createTransport({
        host: String(settings.smtp_host),
        port: Number(settings.smtp_port),
        user: String(settings.smtp_user),
        password,
      });
      await transporter.sendMail({
        from: String(settings.smtp_user),
        to,
        subject,
        text,
      });
      return json({ sent: true, provider: "smtp" });
    } catch (sendError) {
      const message = sendError instanceof Error ? sendError.message : "SMTP send failed.";
      console.error("platform-email SMTP send failed:", message);
      return json({
        sent: false,
        fallback: "system",
        error: message.slice(0, 300),
      });
    }
  } catch (error) {
    console.error("platform-email error:", error);
    return json({ error: error instanceof Error ? error.message : "Request failed." }, 500);
  }
});
