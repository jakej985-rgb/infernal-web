import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

// Signed-in endpoint for platform admin shop user sign-in help.
//
// The caller must be an active platform admin (role su). The target must be a
// shop user (org_id set) and cannot be a platform admin profile.
//
// Actions:
//   reset-password      Send a password reset email to the user.
//   sign-out-everywhere End all of the user's auth sessions (service role RPC).
//   unlock-sign-in      Clear a Supabase Auth ban or lock on the account.

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const ACTIONS = ["reset-password", "sign-out-everywhere", "unlock-sign-in"] as const;

// The reset email is opened in the app, so it must land on the recovery screen.
function recoveryRedirectUrl(req: Request): string | undefined {
  const configured = (Deno.env.get("APP_URL") ?? "").trim().replace(/\/+$/, "");
  if (configured) return `${configured}/reset-password`;
  const origin = (req.headers.get("Origin") ?? "").trim().replace(/\/+$/, "");
  try {
    const url = new URL(origin);
    const isLocal = url.hostname === "localhost" || url.hostname === "127.0.0.1";
    if (url.protocol === "https:" || (url.protocol === "http:" && isLocal)) {
      return `${url.origin}/reset-password`;
    }
  } catch (originError) {
    console.debug("shop-user-auth-help: ignoring invalid origin", originError);
  }
  return undefined;
}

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
      { auth: { persistSession: false, autoRefreshToken: false, flowType: "implicit" } },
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
      callerProfile.is_deleted ||
      String(callerProfile.role ?? "").toLowerCase() !== "su"
    ) {
      return json({ error: "Only platform admins can help shop users sign in." }, 403);
    }

    const payload = await req.json().catch(() => ({}));
    const userId = typeof payload.userId === "string" ? payload.userId.trim() : "";
    const action = typeof payload.action === "string" ? payload.action.trim() : "";

    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(userId)) {
      return json({ error: "Enter a valid user id." }, 400);
    }
    if (!ACTIONS.includes(action as typeof ACTIONS[number])) {
      return json({ error: "Unknown sign-in help action." }, 400);
    }

    const { data: targetProfile, error: targetError } = await supabaseAdmin
      .from("users")
      .select("id, email, org_id, role, is_deleted")
      .eq("id", userId)
      .maybeSingle();

    if (targetError) {
      throw new Error(`Failed to check target user: ${targetError.message}`);
    }
    if (!targetProfile) {
      return json({ error: "User not found." }, 404);
    }
    if (!targetProfile.org_id || String(targetProfile.org_id).trim() === "") {
      return json({ error: "This user is not in a shop." }, 400);
    }
    if (String(targetProfile.role ?? "").toLowerCase() === "su") {
      return json({ error: "Platform admin profiles cannot be changed here." }, 403);
    }

    const { data: authUser, error: authUserError } = await supabaseAdmin.auth.admin.getUserById(userId);
    if (authUserError || !authUser.user) {
      return json({ error: "This user has no sign-in account." }, 404);
    }

    if (action === "reset-password") {
      const email = String(targetProfile.email ?? authUser.user.email ?? "").trim();
      if (!email) {
        return json({ error: "This user has no email address." }, 400);
      }
      const redirectTo = recoveryRedirectUrl(req);
      const { error: resetError } = await supabaseAdmin.auth.resetPasswordForEmail(
        email,
        redirectTo ? { redirectTo } : undefined,
      );
      if (resetError) {
        return json({ error: resetError.message }, 500);
      }
      return json({ success: true, action });
    }

    if (action === "sign-out-everywhere") {
      const { data: revoked, error: signOutError } = await supabaseAdmin.rpc(
        "revoke_user_sessions",
        { p_user_id: userId },
      );
      if (signOutError) {
        return json({ error: signOutError.message }, 500);
      }
      return json({ success: true, action, revoked: Number(revoked ?? 0) });
    }

    // unlock-sign-in: clear any Supabase Auth ban on the account.
    const { error: unlockError } = await supabaseAdmin.auth.admin.updateUserById(userId, {
      ban_duration: "none",
    });
    if (unlockError) {
      return json({ error: unlockError.message }, 500);
    }
    return json({ success: true, action });
  } catch (error) {
    console.error("shop-user-auth-help error:", error);
    return json({ error: error instanceof Error ? error.message : "Request failed." }, 500);
  }
});
