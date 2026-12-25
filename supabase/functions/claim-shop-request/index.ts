import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { failedPasswordRule } from "../shared/password_policy.ts";

// Anonymous endpoint for the approved-shop invitation flow.
//
// action = "lookup": return safe request details when the invite token matches.
// action = "claim":  create the auth account, organization, default settings
//                    and owner profile, then mark the request claimed.
//
// The service role is used because the visitor has no session yet. RLS on
// requests/organizations/settings/users stays closed to anonymous callers.

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

// Approved invite links stay valid for seven days. This matches the app's
// shopInviteLifetime value.
const INVITE_TTL_MS = 7 * 24 * 60 * 60 * 1000;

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
    const payload = await req.json();
    const action = typeof payload.action === "string" ? payload.action : "";
    const requestId = typeof payload.requestId === "string" ? payload.requestId.trim() : "";
    const inviteToken = typeof payload.inviteToken === "string" ? payload.inviteToken.trim() : "";

    if (!requestId || !inviteToken) {
      return json({ error: "Missing invitation details." }, 400);
    }

    const supabaseAdmin = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
      { auth: { persistSession: false } },
    );

    const { data: requestRow, error: requestError } = await supabaseAdmin
      .from("requests")
      .select("id, email, shop_name, shop_id, display_name, status, invite_token, approved_at, requested_at")
      .eq("id", requestId)
      .maybeSingle();

    if (requestError) {
      throw new Error(`Failed to load request: ${requestError.message}`);
    }
    if (!requestRow || !requestRow.invite_token || requestRow.invite_token !== inviteToken) {
      return json({ error: "Sanctum invitation link not found." }, 404);
    }

    const approvedAtMs = Date.parse(String(requestRow.approved_at ?? requestRow.requested_at ?? ""));
    const expiresAt = Number.isFinite(approvedAtMs)
      ? new Date(approvedAtMs + INVITE_TTL_MS).toISOString()
      : null;
    const isExpired = requestRow.status === "approved" &&
      (expiresAt === null || Date.now() >= Date.parse(expiresAt));

    if (action === "lookup") {
      return json({
        id: requestRow.id,
        status: isExpired ? "expired" : requestRow.status,
        expired: isExpired,
        expiresAt,
        email: requestRow.email,
        shopName: requestRow.shop_name,
        shopId: requestRow.shop_id,
        displayName: requestRow.display_name,
      });
    }

    if (action !== "claim") {
      return json({ error: "Unknown action." }, 400);
    }

    if (requestRow.status === "claimed") {
      return json({ error: "This invitation has already been claimed." }, 409);
    }
    if (requestRow.status !== "approved") {
      return json({ error: "This setup request has not been approved yet." }, 400);
    }
    if (isExpired) {
      return json({ error: "This invitation link has expired. Ask for a new link." }, 410);
    }

    const password = typeof payload.password === "string" ? payload.password : "";
    const passwordError = failedPasswordRule(password);
    if (passwordError) {
      return json({ error: passwordError }, 400);
    }

    const email = String(requestRow.email ?? "").trim().toLowerCase();
    const orgId = String(requestRow.shop_id ?? "").trim().toLowerCase();
    const orgName = String(requestRow.shop_name ?? "").trim() || "Shop Sanctum";
    const displayName = String(requestRow.display_name ?? "").trim() || email.split("@")[0];

    if (!email || !orgId) {
      return json({ error: "This request is missing an email or shop code." }, 400);
    }

    // Claiming is a one-shot operation: lock the request row first so two
    // concurrent claims cannot both create an account.
    const { data: lockedRows, error: lockError } = await supabaseAdmin
      .from("requests")
      .update({
        status: "claimed",
        claimed_at: new Date().toISOString(),
      })
      .eq("id", requestId)
      .eq("status", "approved")
      .eq("invite_token", inviteToken)
      .select("id");

    if (lockError) {
      throw new Error(`Failed to claim request: ${lockError.message}`);
    }
    if (!lockedRows || lockedRows.length === 0) {
      return json({ error: "This invitation is no longer available." }, 409);
    }

    const releaseClaim = async () => {
      await supabaseAdmin
        .from("requests")
        .update({ status: "approved", claimed_at: null })
        .eq("id", requestId);
    };

    const { data: existingOrg, error: orgCheckError } = await supabaseAdmin
      .from("organizations")
      .select("id")
      .eq("id", orgId)
      .maybeSingle();

    if (orgCheckError) {
      await releaseClaim();
      throw new Error(`Failed to check organization: ${orgCheckError.message}`);
    }
    if (existingOrg) {
      await releaseClaim();
      return json({ error: "This shop code is already taken." }, 409);
    }

    // Respect the platform active shop limit before creating any account.
    // The organizations trigger enforces the same limit in the database.
    const { data: platformSettings, error: settingsCheckError } = await supabaseAdmin
      .from("platform_settings")
      .select("max_active_shops")
      .eq("id", 1)
      .maybeSingle();

    if (settingsCheckError) {
      await releaseClaim();
      throw new Error(`Failed to check the active shop limit: ${settingsCheckError.message}`);
    }
    if (platformSettings && typeof platformSettings.max_active_shops === "number") {
      const { count: activeShops, error: countError } = await supabaseAdmin
        .from("organizations")
        .select("id", { count: "exact", head: true });
      if (countError) {
        await releaseClaim();
        throw new Error(`Failed to count active shops: ${countError.message}`);
      }
      if ((activeShops ?? 0) >= platformSettings.max_active_shops) {
        await releaseClaim();
        return json({
          error:
            "The platform has reached its active shop limit. Ask a platform admin to raise the limit.",
        }, 409);
      }
    }

    // 1. Create the auth account.
    const { data: createdUser, error: authError } = await supabaseAdmin.auth.admin.createUser({
      email,
      password,
      email_confirm: true,
    });

    if (authError || !createdUser.user) {
      await releaseClaim();
      const message = authError?.message ?? "Failed to create the account.";
      const status = message.toLowerCase().includes("already") ? 409 : 400;
      return json({ error: message }, status);
    }

    const userId = createdUser.user.id;
    const nowIso = new Date().toISOString();
    const username = email.split("@")[0];

    try {
      // 2. Organization.
      const { error: orgInsertError } = await supabaseAdmin
        .from("organizations")
        .insert({ id: orgId, name: orgName });
      if (orgInsertError) throw new Error(orgInsertError.message);

      // 3. Default shop settings.
      const { error: settingsError } = await supabaseAdmin
        .from("settings")
        .insert({
          org_id: orgId,
          shop_name: orgName,
          logo_path: "",
          accent_color: "#FF0000",
          deposit_type: "percentage",
          deposit_amount: 20.0,
          tattoo_per_hour: 150.0,
          piercing_single: 50.0,
          piercing_multi: 80.0,
          shop_minimum_rate: 80.0,
          tax_rate: 0.08,
        });
      if (settingsError) throw new Error(settingsError.message);

      // 4. Owner profile. Role 'admin' matches the app's UserRole enum.
      const { error: userError } = await supabaseAdmin
        .from("users")
        .insert({
          id: userId,
          org_id: orgId,
          email,
          username,
          display_name: displayName,
          role: "admin",
          hourly_rate: 150.0,
          is_deleted: false,
          created_at: nowIso,
          updated_at: nowIso,
        });
      if (userError) throw new Error(userError.message);
    } catch (setupError) {
      // Roll back everything created above so the invite can be retried.
      await supabaseAdmin.from("users").delete().eq("id", userId);
      await supabaseAdmin.from("settings").delete().eq("org_id", orgId);
      await supabaseAdmin.from("organizations").delete().eq("id", orgId);
      await supabaseAdmin.auth.admin.deleteUser(userId).catch(() => {});
      await releaseClaim();
      throw setupError;
    }

    return json({ success: true, email, userId });
  } catch (error) {
    console.error("claim-shop-request error:", error);
    return json({ error: error instanceof Error ? error.message : "Request failed." }, 500);
  }
});
