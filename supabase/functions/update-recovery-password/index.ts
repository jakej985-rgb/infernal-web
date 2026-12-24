import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { failedPasswordRule } from "../shared/password_policy.ts";

// Sets a new password for the signed-in recovery user.
//
// The app calls this after a password recovery link opens a session. The
// password rule is checked here so a weak password cannot be set by calling
// the function directly. The rule is shared with the other password endpoints
// and kept in sync with PasswordPolicy in the app.

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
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

    const payload = await req.json().catch(() => ({}));
    const password = typeof payload.password === "string" ? payload.password : "";
    const passwordError = failedPasswordRule(password);
    if (passwordError) {
      return json({ error: passwordError }, 400);
    }

    const supabaseAdmin = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
      { auth: { persistSession: false, autoRefreshToken: false } },
    );

    const { data: callerData, error: callerError } = await supabaseAdmin.auth.getUser(token);
    if (callerError || !callerData.user) {
      return json({ error: "This password reset link is invalid or has expired." }, 401);
    }

    const { error: updateError } = await supabaseAdmin.auth.admin.updateUserById(
      callerData.user.id,
      { password },
    );
    if (updateError) {
      const status = updateError.message.toLowerCase().includes("password") ? 400 : 500;
      return json({ error: updateError.message }, status);
    }

    return json({ success: true });
  } catch (error) {
    console.error("update-recovery-password error:", error);
    return json({ error: error instanceof Error ? error.message : "Request failed." }, 500);
  }
});
