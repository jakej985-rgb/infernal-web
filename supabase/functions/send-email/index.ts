import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { Buffer } from "node:buffer";
import nodemailer from "npm:nodemailer@^6.9.0";
import { getActiveGoogleToken } from "../shared/google-client.ts";
import { resolveOutboundEmailProvider } from "../shared/google_labels.ts";
import {
  formatFromHeader,
  formatPlainTextEmailHtml,
  resolveFallbackSubject,
} from "../shared/email_format.ts";
import {
  buildPinnedSmtpTransportOptions,
  decryptSecretGcm,
  isJsonContentType,
  isSafeOrgId,
  isUuid,
  isValidEmailAddress,
  parseAndValidateSmtpPort,
  safeTextResponse,
  sanitizeHeaderValue,
  validateSmtpHostAndResolve,
  verifyWebhookRequest,
} from "../shared/integration_security.ts";

function makeGmailBody(
  to: string,
  from: string,
  subject: string,
  htmlMessage: string,
  replyTo?: string,
): string {
  const safeTo = sanitizeHeaderValue(to, 254);
  const safeFrom = sanitizeHeaderValue(from, 360);
  const safeSubject = sanitizeHeaderValue(subject, 200);
  const safeReplyTo = replyTo ? sanitizeHeaderValue(replyTo, 254) : "";
  const lines = [
    `To: ${safeTo}\r\n`,
    `From: ${safeFrom}\r\n`,
    ...(safeReplyTo ? [`Reply-To: ${safeReplyTo}\r\n`] : []),
    `Subject: =?utf-8?B?${Buffer.from(safeSubject).toString("base64")}?=\r\n`,
    "MIME-Version: 1.0\r\n",
    'Content-Type: text/html; charset="UTF-8"\r\n\r\n',
    htmlMessage,
  ];
  const str = lines.join("");

  return Buffer.from(str)
    .toString("base64")
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "");
}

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

  let commId: string | null = null;
  let orgId: string | null = null;
  let claimToken: string | null = null;
  let sendAttemptStarted = false;
  let sendAcceptedByProvider = false;

  const finalizeClaim = async (
    outcome: "SENT" | "FAILED" | "UNCERTAIN",
    errorCode?: string,
  ): Promise<boolean> => {
    if (!commId || !orgId || !claimToken) return false;
    const { data, error } = await supabaseAdmin.rpc("complete_email_delivery", {
      p_comm_id: commId,
      p_org_id: orgId,
      p_claim_token: claimToken,
      p_outcome: outcome,
      p_error_code: errorCode ?? null,
    });
    if (error || !data || (data as { status?: string }).status !== "ok") {
      console.error("send-email claim finalize failed");
      return false;
    }
    claimToken = null;
    return true;
  };

  try {
    const rawBody = await req.text();
    if (rawBody.length > 131_072) {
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

    if (
      payload.type !== "INSERT" ||
      payload.table !== "communications" ||
      payload.schema !== "public"
    ) {
      return safeTextResponse(400, "Unexpected webhook event.");
    }

    const record = payload.record as Record<string, unknown> | undefined;
    if (!record || !isUuid(record.id) || !isSafeOrgId(record.org_id)) {
      return safeTextResponse(400, "Missing or invalid communication identifier.");
    }
    commId = record.id.trim().toLowerCase();
    orgId = record.org_id;

    // Durable atomic delivery claim scoped to (commId, orgId).
    // Prevents duplicate sends on sequential/concurrent webhook deliveries and
    // transitions expired/abandoned claims to UNCERTAIN (never auto-resends).
    const { data: claimRes, error: claimError } = await supabaseAdmin.rpc(
      "claim_email_delivery",
      {
        p_comm_id: commId,
        p_org_id: orgId,
        p_lease_seconds: 120,
      },
    );
    if (claimError || !claimRes || typeof claimRes !== "object") {
      console.error("send-email claim rpc failed");
      return safeTextResponse(500, "Failed to claim outbound email.");
    }

    const claimData = claimRes as {
      status?: string;
      claim_token?: string;
      comm?: {
        id?: string;
        org_id?: string;
        client_id?: string | null;
        subject?: string | null;
        content?: string | null;
      };
    };
    if (claimData.status === "not_found") {
      return safeTextResponse(404, "Communication record not found.");
    }
    if (claimData.status === "not_pending") {
      return safeTextResponse(200, "Skipped: communication is not pending outbound email.");
    }
    if (claimData.status === "already_handled" || claimData.status === "already_claimed") {
      return safeTextResponse(200, "Skipped: delivery already claimed or processed.");
    }
    if (claimData.status === "uncertain") {
      return safeTextResponse(409, "Delivery claim expired; manual reconciliation required.");
    }
    if (claimData.status !== "claimed" || !isUuid(claimData.claim_token) || !claimData.comm) {
      return safeTextResponse(500, "Failed to claim outbound email.");
    }

    claimToken = claimData.claim_token;
    const body = typeof claimData.comm.content === "string" ? claimData.comm.content : "";
    const clientId = isUuid(claimData.comm.client_id)
      ? claimData.comm.client_id.trim().toLowerCase()
      : null;
    const rawSubject = typeof claimData.comm.subject === "string"
      ? claimData.comm.subject
      : "";
    // Look up studio display name and optional Reply-To address.
    let shopName = "";
    let replyTo: string | undefined;
    const [{ data: shopSettings }, { data: orgRow }] = await Promise.all([
      supabaseAdmin
        .from("settings")
        .select("shop_name, reply_to_email")
        .eq("org_id", orgId)
        .maybeSingle(),
      supabaseAdmin
        .from("organizations")
        .select("name")
        .eq("id", orgId)
        .maybeSingle(),
    ]);
    if (shopSettings && typeof shopSettings.shop_name === "string" && shopSettings.shop_name.trim()) {
      shopName = shopSettings.shop_name.trim();
    } else if (orgRow && typeof orgRow.name === "string" && orgRow.name.trim()) {
      shopName = orgRow.name.trim();
    }
    if (shopSettings && isValidEmailAddress(shopSettings.reply_to_email)) {
      replyTo = shopSettings.reply_to_email.trim();
    }
    const subject = resolveFallbackSubject(rawSubject, shopName);
    const htmlBody = formatPlainTextEmailHtml(body);

    // Strictly scope client lookup by organization ID to prevent cross-tenant lookup.
    let toEmail = "";
    if (clientId) {
      const { data: client } = await supabaseAdmin
        .from("clients")
        .select("email")
        .eq("id", clientId)
        .eq("org_id", orgId)
        .maybeSingle();
      if (client && isValidEmailAddress(client.email)) {
        toEmail = client.email.trim();
      }
    }

    if (!toEmail || !body) {
      await finalizeClaim("FAILED", "missing_recipient_or_body");
      return safeTextResponse(200, "Skipped: recipient email or body missing.");
    }

    const { data: integration, error: integrationError } = await supabaseAdmin
      .from("integration_settings")
      .select(
        "type, google_connected, google_email_enabled, google_email, " +
        "smtp_connected, smtp_host, smtp_port, smtp_user",
      )
      .eq("org_id", orgId)
      .maybeSingle();

    const integrationRow = integration as unknown as {
      type?: string | null;
      google_connected?: boolean | null;
      google_email_enabled?: boolean | null;
      google_email?: string | null;
      smtp_connected?: boolean | null;
      smtp_host?: string | null;
      smtp_port?: number | null;
      smtp_user?: string | null;
    } | null;

    const emailProvider = integrationRow
      ? resolveOutboundEmailProvider(integrationRow)
      : null;
    if (integrationError || !integrationRow || !emailProvider) {
      throw new Error("No active email integration configured.");
    }

    if (emailProvider === "google") {
      const credentials = await getActiveGoogleToken(orgId);
      const fromEmail = isValidEmailAddress(integrationRow.google_email)
        ? integrationRow.google_email.trim()
        : "me";
      if (fromEmail !== "me" && !isValidEmailAddress(fromEmail)) {
        throw new Error("Invalid Google sender email.");
      }

      const gmailFrom = fromEmail === "me"
        ? "me"
        : formatFromHeader(shopName, fromEmail);
      const gmailBody = makeGmailBody(toEmail, gmailFrom, subject, htmlBody, replyTo);
      sendAttemptStarted = true;
      const sendRes = await fetch("https://gmail.googleapis.com/gmail/v1/users/me/messages/send", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${credentials.accessToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ raw: gmailBody }),
      });

      if (!sendRes.ok) {
        if (sendRes.status >= 400 && sendRes.status < 500 && sendRes.status !== 408 && sendRes.status !== 429) {
          sendAttemptStarted = false; // Explicit 4xx rejection: message was not accepted.
          throw new Error(`Gmail API rejected send (${sendRes.status}).`);
        }
        throw new Error(`Gmail API uncertain outcome (${sendRes.status}).`);
      }
      sendAcceptedByProvider = true;
    } else if (emailProvider === "smtp") {
      const hostCheck = await validateSmtpHostAndResolve(integrationRow.smtp_host);
      const port = parseAndValidateSmtpPort(integrationRow.smtp_port);
      const smtpUser = sanitizeHeaderValue(integrationRow.smtp_user, 254);
      if (!hostCheck.ok || port === null || !smtpUser) {
        throw new Error("Invalid SMTP configuration.");
      }

      const { data: secrets } = await supabaseAdmin
        .from("integration_secrets")
        .select("smtp_password")
        .eq("org_id", orgId)
        .maybeSingle();

      if (!secrets || typeof secrets.smtp_password !== "string" || !secrets.smtp_password) {
        throw new Error("SMTP credentials unavailable.");
      }

      const decryptedPassword = await decryptSecretGcm(
        secrets.smtp_password,
        Deno.env.get("SMTP_ENCRYPTION_KEY"),
      );

      // Pin TCP destination to the validated public IP literal (prevents DNS
      // rebinding) while preserving TLS SNI and cert verification for hostname.
      const transporter = nodemailer.createTransport(
        buildPinnedSmtpTransportOptions(
          hostCheck,
          port,
          { user: smtpUser, pass: decryptedPassword },
          { connectionTimeout: 10000, greetingTimeout: 10000, socketTimeout: 15000 },
        ),
      );

      sendAttemptStarted = true;
      await transporter.sendMail({
        from: formatFromHeader(shopName, smtpUser),
        to: toEmail,
        ...(replyTo ? { replyTo } : {}),
        subject,
        text: body,
        html: htmlBody,
      });
      sendAcceptedByProvider = true;
    } else {
      throw new Error("Unsupported integration type.");
    }

    const markedSent = await finalizeClaim("SENT");
    if (!markedSent) {
      // Provider accepted the message, but local status commit failed.
      // Leaving claim CLAIMED causes expiry -> UNCERTAIN (never auto-resend).
      return safeTextResponse(500, "Delivery sent but final status recording failed.");
    }

    return safeTextResponse(200, "ok");
  } catch (error) {
    console.error("send-email failed:", error instanceof Error ? error.name : "unknown_error");
    if (claimToken) {
      try {
        // Distinguish guaranteed pre-send failures (FAILED) from ambiguous
        // post-attempt errors where the provider may already have accepted the email (UNCERTAIN).
        const outcome = sendAttemptStarted || sendAcceptedByProvider ? "UNCERTAIN" : "FAILED";
        const code = sendAcceptedByProvider
          ? "post_send_db_error"
          : sendAttemptStarted
          ? "send_outcome_uncertain"
          : "pre_send_failed";
        await finalizeClaim(outcome, code);
      } catch {
        console.error("send-email claim error transition failed");
      }
    }
    return safeTextResponse(500, "Failed to process outbound email.");
  }
});
