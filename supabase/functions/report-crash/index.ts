import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

// Anonymous endpoint for app crash reports.
//
// Crashes can happen before sign-in, so this function accepts calls without a
// user session. The crash_reports table has no client insert policy; this
// function validates the payload, resolves the signed-in reporter when a user
// token is present, and inserts with the service role.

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

    const { data: inserted, error: insertError } = await supabaseAdmin
      .from("crash_reports")
      .insert({
        app_version: cleanField(payload.appVersion),
        platform: cleanField(payload.platform),
        route: cleanField(payload.route),
        user_id: userId,
        user_email: userEmail,
        error_message: rawMessage,
        stack_trace: rawStack,
      })
      .select("id")
      .single();

    if (insertError || !inserted) {
      throw new Error(insertError?.message ?? "Failed to store crash report.");
    }

    return json({ success: true, id: inserted.id });
  } catch (error) {
    console.error("report-crash error:", error);
    return json({ error: error instanceof Error ? error.message : "Request failed." }, 500);
  }
});
