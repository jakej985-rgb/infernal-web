import {
  buildIntegrationCorsHeaders,
  isOriginAllowed,
  parseAllowedOrigins,
  redactSensitiveUrls,
  safeJsonResponse,
  SECURITY_RESPONSE_HEADERS,
} from "../shared/integration_security.ts";
import {
  hasCrashAlertChannel,
  isCrashAlertRegression,
  logPartialEmailSetup,
  notifyNewCrashReport,
  resolveAlertCooldownMinutes,
} from "./alerts.ts";

// Anonymous endpoint for app crash reports.
// Deduplication and rate limiting run inside store_crash_report in Postgres.

const MAX_MESSAGE_LENGTH = 4000;
const MAX_STACK_LENGTH = 20000;
const MAX_FIELD_LENGTH = 200;

// deno-lint-ignore no-explicit-any
export type SupabaseAdminLike = any;

export interface ReportCrashDeps {
  getEnv: (name: string) => string | undefined;
  createAdminClient: () => SupabaseAdminLike;
  waitUntil?: (promise: Promise<unknown>) => void;
}

function cleanField(value: unknown): string {
  if (typeof value !== "string") return "";
  return value.trim().slice(0, MAX_FIELD_LENGTH);
}

function getClientIp(req: Request): string {
  const cfIp = req.headers.get("cf-connecting-ip")?.trim();
  if (cfIp) return cfIp;
  const forwarded = req.headers.get("x-forwarded-for");
  if (forwarded) {
    const first = forwarded.split(",")[0]?.trim();
    if (first) return first;
  }
  const realIp = req.headers.get("x-real-ip")?.trim();
  if (realIp) return realIp;
  return "unknown";
}

async function sha256Hex(value: string): Promise<string> {
  const bytes = new TextEncoder().encode(value);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest))
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

export async function handleReportCrash(
  req: Request,
  deps: ReportCrashDeps,
): Promise<Response> {
  const allowedOrigins = parseAllowedOrigins(deps.getEnv("ALLOWED_ORIGINS"));
  const corsHeaders = buildIntegrationCorsHeaders(req, allowedOrigins, "POST, OPTIONS");

  if (req.method === "OPTIONS") {
    if (!isOriginAllowed(req, allowedOrigins)) {
      return safeJsonResponse(403, { error: "Origin not allowed.", code: "origin_forbidden" });
    }
    return new Response("ok", { headers: { ...corsHeaders, ...SECURITY_RESPONSE_HEADERS } });
  }
  if (req.method !== "POST") {
    return safeJsonResponse(405, { error: "Method not allowed.", code: "method_not_allowed" }, corsHeaders);
  }
  if (!isOriginAllowed(req, allowedOrigins)) {
    return safeJsonResponse(403, { error: "Origin not allowed.", code: "origin_forbidden" });
  }

  try {
    const parsed = await req.json().catch(() => null);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return safeJsonResponse(400, { error: "Invalid crash report payload.", code: "invalid_json" }, corsHeaders);
    }
    const payload = parsed as Record<string, unknown>;

    const rawMessage = typeof payload.errorMessage === "string" ? payload.errorMessage.trim() : "";
    if (!rawMessage) {
      return safeJsonResponse(
        400,
        { error: "Crash report needs an error message.", code: "missing_error_message" },
        corsHeaders,
      );
    }
    if (rawMessage.length > MAX_MESSAGE_LENGTH) {
      return safeJsonResponse(
        413,
        { error: `Crash message must be ${MAX_MESSAGE_LENGTH} characters or fewer.`, code: "message_too_large" },
        corsHeaders,
      );
    }

    const rawStack = typeof payload.stackTrace === "string" ? payload.stackTrace : "";
    if (rawStack.length > MAX_STACK_LENGTH) {
      return safeJsonResponse(
        413,
        { error: `Stack trace must be ${MAX_STACK_LENGTH} characters or fewer.`, code: "stack_too_large" },
        corsHeaders,
      );
    }

    const supabaseAdmin = deps.createAdminClient();

    let userId: string | null = null;
    let userEmail: string | null = null;
    const authHeader = req.headers.get("Authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "").trim();
    if (token) {
      const { data: userData, error: userError } = await supabaseAdmin.auth.getUser(token);
      if (!userError && userData?.user) {
        userId = userData.user.id;
        const { data: profile } = await supabaseAdmin
          .from("users")
          .select("email")
          .eq("id", userId)
          .maybeSingle();
        const profileEmail = typeof profile?.email === "string" ? profile.email : "";
        const authEmail = typeof userData.user.email === "string" ? userData.user.email : "";
        userEmail = profileEmail || authEmail || null;
      }
    }

    const appVersion = cleanField(payload.appVersion);
    const platform = cleanField(payload.platform);
    const route = redactSensitiveUrls(cleanField(payload.route));
    const safeMessage = redactSensitiveUrls(rawMessage).slice(0, MAX_MESSAGE_LENGTH);
    const safeStack = redactSensitiveUrls(rawStack).slice(0, MAX_STACK_LENGTH);
    const ipAddress = getClientIp(req);
    const clientKey = await sha256Hex(userId ? `user:${userId}` : `ip:${ipAddress}`);
    const dedupeKey = await sha256Hex(`${clientKey}\n${safeMessage}\n${safeStack}`);

    const { data: stored, error: storeError } = await supabaseAdmin.rpc(
      "store_crash_report",
      {
        p_client_key: clientKey,
        p_dedupe_key: dedupeKey,
        p_error_message: safeMessage,
        p_stack_trace: safeStack,
        p_app_version: appVersion,
        p_platform: platform,
        p_route: route,
        p_user_id: userId,
        p_user_email: userEmail,
      },
    );

    if (storeError || !stored || typeof stored !== "object") {
      console.error("report-crash store failed:", storeError?.code ?? "db_error");
      return safeJsonResponse(500, { error: "Failed to store crash report.", code: "store_failed" }, corsHeaders);
    }

    if (stored.status === "duplicate") {
      return safeJsonResponse(200, { success: true, id: stored.id, duplicate: true }, corsHeaders);
    }

    if (stored.status === "rate_limited") {
      const retryAfter = Number(stored.retry_after_seconds) || 60;
      return safeJsonResponse(
        429,
        {
          error: "Too many crash reports from this client. Try again later.",
          code: "rate_limited",
          retryAfterSeconds: retryAfter,
        },
        { ...corsHeaders, "Retry-After": String(retryAfter) },
      );
    }

    if (stored.status !== "stored" || !stored.id) {
      console.error("report-crash unexpected rpc status");
      return safeJsonResponse(500, { error: "Failed to store crash report.", code: "store_failed" }, corsHeaders);
    }

    const getEnv = deps.getEnv;
    const alertPromise = (async () => {
      if (!hasCrashAlertChannel(getEnv)) {
        logPartialEmailSetup(getEnv, (message) => console.warn(message));
        return;
      }

      const groupKey = await sha256Hex(safeMessage);
      const cooldownSeconds = resolveAlertCooldownMinutes(getEnv) * 60;

      let force = false;
      const { data: previousReports, error: regressionError } =
        await supabaseAdmin
          .from("crash_reports")
          .select("resolved")
          .eq("error_message", safeMessage)
          .neq("id", stored.id);
      if (regressionError) {
        console.warn("report-crash regression check failed:", regressionError.code ?? "db_error");
      } else {
        force = isCrashAlertRegression(
          (previousReports ?? []).map((row: { resolved?: boolean | null }) => row.resolved === true),
        );
      }

      const { data: claimed, error: claimError } = await supabaseAdmin.rpc(
        "claim_crash_alert",
        {
          p_group_key: groupKey,
          p_cooldown_seconds: cooldownSeconds,
          p_error_message: safeMessage,
          p_force: force,
        },
      );
      if (claimError) {
        console.error("report-crash alert cooldown check failed:", claimError.code ?? "db_error");
        return;
      }
      if (claimed !== true) return;

      const outcome = await notifyNewCrashReport({
        id: String(stored.id),
        errorMessage: safeMessage,
        platform,
        appVersion,
        route,
        occurredAt: new Date().toISOString(),
      });

      const attemptedAt = new Date().toISOString();
      const stateUpdate = outcome.ok
        ? {
          last_status: "sent",
          last_error: null,
          last_attempt_at: attemptedAt,
        }
        : {
          last_status: "failed",
          last_error: outcome.error,
          last_attempt_at: attemptedAt,
          last_alerted_at: new Date(0).toISOString(),
        };
      const { error: stateError } = await supabaseAdmin
        .from("crash_alert_state")
        .update(stateUpdate)
        .eq("group_key", groupKey);
      if (stateError) {
        console.warn("report-crash alert state save failed:", stateError.code ?? "db_error");
      }
      if (!outcome.ok) {
        console.error("report-crash alert send failed");
      }
    })().catch((error) => {
      console.error("report-crash alert error:", error instanceof Error ? error.name : "unknown_error");
    });

    if (deps.waitUntil) {
      deps.waitUntil(alertPromise);
    } else {
      await alertPromise;
    }

    return safeJsonResponse(200, { success: true, id: stored.id }, corsHeaders);
  } catch (error) {
    console.error("report-crash error:", error instanceof Error ? error.name : "unknown_error");
    return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
  }
}
