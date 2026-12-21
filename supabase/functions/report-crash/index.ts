import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  hasCrashAlertChannel,
  logPartialEmailSetup,
  notifyNewCrashReport,
  resolveAlertCooldownMinutes,
} from "./alerts.ts";

// Anonymous endpoint for app crash reports.
//
// Crashes can happen before sign-in, so this function accepts calls without a
// user session. The crash_reports table has no client insert policy; this
// function validates the payload, resolves the signed-in reporter when a user
// token is present, and stores the report with the service role.
//
// Duplicate protection and rate limiting run inside store_crash_report in the
// database, keyed by the signed-in user or the request IP address.

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const MAX_MESSAGE_LENGTH = 4000;
const MAX_STACK_LENGTH = 20000;
const MAX_FIELD_LENGTH = 200;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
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

serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return json({ error: "Method not allowed" }, 405);
  }

  try {
    const payload = await req.json().catch(() => null);
    if (!payload || typeof payload !== "object") {
      return json({ error: "Invalid crash report payload." }, 400);
    }

    const rawMessage = typeof payload.errorMessage === "string" ? payload.errorMessage.trim() : "";
    if (!rawMessage) {
      return json({ error: "Crash report needs an error message." }, 400);
    }
    if (rawMessage.length > MAX_MESSAGE_LENGTH) {
      return json(
        { error: `Crash message must be ${MAX_MESSAGE_LENGTH} characters or fewer.` },
        413,
      );
    }

    const rawStack = typeof payload.stackTrace === "string" ? payload.stackTrace : "";
    if (rawStack.length > MAX_STACK_LENGTH) {
      return json(
        { error: `Stack trace must be ${MAX_STACK_LENGTH} characters or fewer.` },
        413,
      );
    }

    const supabaseAdmin = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
      { auth: { persistSession: false } },
    );

    // Crashes can happen before sign-in. A valid user token adds the reporter;
    // a missing or stale token still stores the report without a reporter.
    let userId: string | null = null;
    let userEmail: string | null = null;
    const authHeader = req.headers.get("Authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "").trim();
    if (token) {
      const { data: userData, error: userError } = await supabaseAdmin.auth.getUser(token);
      if (!userError && userData.user) {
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
    const route = cleanField(payload.route);
    const ipAddress = getClientIp(req);
    const clientKey = await sha256Hex(userId ? `user:${userId}` : `ip:${ipAddress}`);
    const dedupeKey = await sha256Hex(`${clientKey}\n${rawMessage}\n${rawStack}`);

    const { data: stored, error: storeError } = await supabaseAdmin.rpc(
      "store_crash_report",
      {
        p_client_key: clientKey,
        p_dedupe_key: dedupeKey,
        p_error_message: rawMessage,
        p_stack_trace: rawStack,
        p_app_version: appVersion,
        p_platform: platform,
        p_route: route,
        p_user_id: userId,
        p_user_email: userEmail,
      },
    );

    if (storeError || !stored || typeof stored !== "object") {
      throw new Error(storeError?.message ?? "Failed to store crash report.");
    }

    if (stored.status === "duplicate") {
      return json({ success: true, id: stored.id, duplicate: true });
    }

    if (stored.status === "rate_limited") {
      const retryAfter = Number(stored.retry_after_seconds) || 60;
      return new Response(
        JSON.stringify({
          error: "Too many crash reports from this client. Try again later.",
          retryAfterSeconds: retryAfter,
        }),
        {
          status: 429,
          headers: {
            ...corsHeaders,
            "Content-Type": "application/json",
            "Retry-After": String(retryAfter),
          },
        },
      );
    }

    if (stored.status !== "stored" || !stored.id) {
      throw new Error("Unexpected crash report result.");
    }

    // Send optional alerts after the report is stored. Duplicates and
    // rate-limited requests return above and never send an alert. Alerts are
    // limited to one per error group until the cooldown time has passed.
    const getEnv = (name: string) => Deno.env.get(name);
    const alertPromise = (async () => {
      if (!hasCrashAlertChannel(getEnv)) {
        logPartialEmailSetup(getEnv, (message) => console.warn(message));
        return;
      }

      const groupKey = await sha256Hex(rawMessage);
      const cooldownSeconds = resolveAlertCooldownMinutes(getEnv) * 60;
      const { data: claimed, error: claimError } = await supabaseAdmin.rpc(
        "claim_crash_alert",
        { p_group_key: groupKey, p_cooldown_seconds: cooldownSeconds },
      );
      if (claimError) {
        throw new Error(`alert cooldown check failed: ${claimError.message}`);
      }
      if (claimed !== true) return;

      await notifyNewCrashReport({
        id: String(stored.id),
        errorMessage: rawMessage,
        platform,
        appVersion,
        route,
        occurredAt: new Date().toISOString(),
      });
    })().catch((error) => {
      console.error(
        "report-crash alert error:",
        error instanceof Error ? error.message : error,
      );
    });

    const edgeRuntime = (
      globalThis as {
        EdgeRuntime?: { waitUntil?: (promise: Promise<unknown>) => void };
      }
    ).EdgeRuntime;
    if (edgeRuntime?.waitUntil) {
      edgeRuntime.waitUntil(alertPromise);
    } else {
      await alertPromise;
    }

    return json({ success: true, id: stored.id });
  } catch (error) {
    console.error("report-crash error:", error);
    return json({ error: error instanceof Error ? error.message : "Request failed." }, 500);
  }
});
