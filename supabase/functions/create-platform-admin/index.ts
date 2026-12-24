import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { failedPasswordRule } from "../shared/password_policy.ts";

// Signed-in endpoint for the platform admin team.
//
// The caller must be an active platform admin (role su). The function creates
// the auth account with the service role, confirms the email, and adds a
// public.users profile with role su and no shop organization.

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

    const supabaseAdmin = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
      { auth: { persistSession: false } },
    );

    const { data: callerData, error: callerError } = await supabaseAdmin.auth.getUser(token);
    if (callerError || !callerData.user) {
      return json({ error: "Sign in required." }, 401);
    }

    const { data: callerProfile, error: profileError } = await supabaseAdmin
      .from("users")
      .select("role, is_deleted")
      .eq("id", callerData.user.id)
      .maybeSingle();

    if (profileError) {
      throw new Error(`Failed to check caller: ${profileError.message}`);
    }
    if (
      !callerProfile ||
      callerProfile.is_deleted === true ||
      String(callerProfile.role ?? "").toLowerCase() !== "su"
    ) {
      return json({ error: "Only platform admins can add platform admins." }, 403);
    }

    const payload = await req.json().catch(() => ({}));
    const email = typeof payload.email === "string" ? payload.email.trim().toLowerCase() : "";
    const password = typeof payload.password === "string" ? payload.password : "";
    const rawDisplayName = typeof payload.displayName === "string" ? payload.displayName.trim() : "";

    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      return json({ error: "Enter a valid email address." }, 400);
    }
    const passwordError = failedPasswordRule(password);
    if (passwordError) {
      return json({ error: passwordError }, 400);
    }

    const displayName = rawDisplayName || email.split("@")[0];
    const username = email.split("@")[0];

    const { data: created, error: createError } = await supabaseAdmin.auth.admin.createUser({
      email,
      password,
      email_confirm: true,
    });

    if (createError || !created.user) {
      const message = createError?.message ?? "Failed to create the account.";
      const lower = message.toLowerCase();
      const status = /already|exists|registered/.test(lower) ? 409 : 400;
      return json({ error: message }, status);
    }

    const userId = created.user.id;
    const nowIso = new Date().toISOString();

    const { error: insertError } = await supabaseAdmin.from("users").insert({
      id: userId,
      org_id: null,
      email,
      username,
      display_name: displayName,
      role: "su",
      hourly_rate: 0,
      is_deleted: false,
      created_at: nowIso,
      updated_at: nowIso,
    });

    if (insertError) {
      await supabaseAdmin.auth.admin.deleteUser(userId).catch(() => {});
      return json({ error: `Failed to create platform admin profile: ${insertError.message}` }, 500);
    }

    return json({ success: true, userId, email, displayName });
  } catch (error) {
    console.error("create-platform-admin error:", error);
    return json({ error: error instanceof Error ? error.message : "Request failed." }, 500);
  }
});
