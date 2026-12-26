import {
  buildIntegrationCorsHeaders,
  isOriginAllowed,
  parseAllowedOrigins,
  safeJsonResponse,
  SECURITY_RESPONSE_HEADERS,
} from "../shared/integration_security.ts";
import { failedPasswordRule } from "../shared/password_policy.ts";

// Anonymous endpoint for the approved-shop invitation flow.
// Uses service role because the visitor has no session yet; validates invite
// token, 7-day expiry, atomic status lock, and active shop limit.

const INVITE_TTL_MS = 7 * 24 * 60 * 60 * 1000;

// deno-lint-ignore no-explicit-any
export type SupabaseAdminLike = any;

export interface ClaimShopRequestDeps {
  getEnv: (name: string) => string | undefined;
  createAdminClient: () => SupabaseAdminLike;
}

export async function handleClaimShopRequest(
  req: Request,
  deps: ClaimShopRequestDeps,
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
      return safeJsonResponse(400, { error: "Invalid request body.", code: "invalid_json" }, corsHeaders);
    }
    const payload = parsed as Record<string, unknown>;
    const action = typeof payload.action === "string" ? payload.action : "";
    const requestId = typeof payload.requestId === "string" ? payload.requestId.trim() : "";
    const inviteToken = typeof payload.inviteToken === "string" ? payload.inviteToken.trim() : "";

    if (!requestId || !inviteToken) {
      return safeJsonResponse(
        400,
        { error: "Missing invitation details.", code: "missing_invitation_details" },
        corsHeaders,
      );
    }

    const supabaseAdmin = deps.createAdminClient();

    const { data: requestRow, error: requestError } = await supabaseAdmin
      .from("requests")
      .select("id, email, shop_name, shop_id, display_name, status, invite_token, approved_at, requested_at")
      .eq("id", requestId)
      .maybeSingle();

    if (requestError) {
      console.error("claim-shop-request lookup failed:", requestError.code ?? "db_error");
      return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
    }
    if (!requestRow || !requestRow.invite_token || requestRow.invite_token !== inviteToken) {
      return safeJsonResponse(
        404,
        { error: "Sanctum invitation link not found.", code: "invitation_not_found" },
        corsHeaders,
      );
    }

    const approvedAtMs = Date.parse(String(requestRow.approved_at ?? requestRow.requested_at ?? ""));
    const expiresAt = Number.isFinite(approvedAtMs)
      ? new Date(approvedAtMs + INVITE_TTL_MS).toISOString()
      : null;
    const isExpired = requestRow.status === "approved" &&
      (expiresAt === null || Date.now() >= Date.parse(expiresAt));

    if (action === "lookup") {
      return safeJsonResponse(200, {
        id: requestRow.id,
        status: isExpired ? "expired" : requestRow.status,
        expired: isExpired,
        expiresAt,
        email: requestRow.email,
        shopName: requestRow.shop_name,
        shopId: requestRow.shop_id,
        displayName: requestRow.display_name,
      }, corsHeaders);
    }

    if (action !== "claim") {
      return safeJsonResponse(400, { error: "Unknown action.", code: "invalid_action" }, corsHeaders);
    }

    if (requestRow.status === "claimed") {
      return safeJsonResponse(
        409,
        { error: "This invitation has already been claimed.", code: "already_claimed" },
        corsHeaders,
      );
    }
    if (requestRow.status !== "approved") {
      return safeJsonResponse(
        400,
        { error: "This setup request has not been approved yet.", code: "not_approved" },
        corsHeaders,
      );
    }
    if (isExpired) {
      return safeJsonResponse(
        410,
        { error: "This invitation link has expired. Ask for a new link.", code: "invitation_expired" },
        corsHeaders,
      );
    }

    const password = typeof payload.password === "string" ? payload.password : "";
    const passwordError = failedPasswordRule(password);
    if (passwordError) {
      return safeJsonResponse(400, { error: passwordError, code: "invalid_password" }, corsHeaders);
    }

    const email = String(requestRow.email ?? "").trim().toLowerCase();
    const orgId = String(requestRow.shop_id ?? "").trim().toLowerCase();
    const orgName = String(requestRow.shop_name ?? "").trim() || "Shop Sanctum";
    const displayName = String(requestRow.display_name ?? "").trim() || email.split("@")[0];

    if (!email || !orgId) {
      return safeJsonResponse(
        400,
        { error: "This request is missing an email or shop code.", code: "incomplete_request" },
        corsHeaders,
      );
    }

    // Claiming is a one-shot operation: lock the request row first.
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
      console.error("claim-shop-request lock failed:", lockError.code ?? "db_error");
      return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
    }
    if (!lockedRows || lockedRows.length === 0) {
      return safeJsonResponse(
        409,
        { error: "This invitation is no longer available.", code: "claim_conflict" },
        corsHeaders,
      );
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
      console.error("claim-shop-request org check failed:", orgCheckError.code ?? "db_error");
      return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
    }
    if (existingOrg) {
      await releaseClaim();
      return safeJsonResponse(
        409,
        { error: "This shop code is already taken.", code: "shop_code_taken" },
        corsHeaders,
      );
    }

    const { data: platformSettings, error: settingsCheckError } = await supabaseAdmin
      .from("platform_settings")
      .select("max_active_shops")
      .eq("id", 1)
      .maybeSingle();

    if (settingsCheckError) {
      await releaseClaim();
      console.error("claim-shop-request settings check failed:", settingsCheckError.code ?? "db_error");
      return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
    }
    if (platformSettings && typeof platformSettings.max_active_shops === "number") {
      const { count: activeShops, error: countError } = await supabaseAdmin
        .from("organizations")
        .select("id", { count: "exact", head: true });
      if (countError) {
        await releaseClaim();
        console.error("claim-shop-request shop count failed:", countError.code ?? "db_error");
        return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
      }
      if ((activeShops ?? 0) >= platformSettings.max_active_shops) {
        await releaseClaim();
        return safeJsonResponse(409, {
          error:
            "The platform has reached its active shop limit. Ask a platform admin to raise the limit.",
          code: "shop_limit_reached",
        }, corsHeaders);
      }
    }

    const { data: createdUser, error: authError } = await supabaseAdmin.auth.admin.createUser({
      email,
      password,
      email_confirm: true,
    });

    if (authError || !createdUser?.user) {
      await releaseClaim();
      const lower = String(authError?.message ?? "").toLowerCase();
      console.error("claim-shop-request auth create failed:", authError?.code ?? authError?.name ?? "auth_error");
      if (/already|exists|registered/.test(lower)) {
        return safeJsonResponse(
          409,
          { error: "An account with that email already exists.", code: "account_exists" },
          corsHeaders,
        );
      }
      return safeJsonResponse(
        400,
        { error: "Could not create the account.", code: "account_create_failed" },
        corsHeaders,
      );
    }

    const userId = createdUser.user.id;
    const nowIso = new Date().toISOString();
    const username = email.split("@")[0];

    try {
      const { error: orgInsertError } = await supabaseAdmin
        .from("organizations")
        .insert({ id: orgId, name: orgName });
      if (orgInsertError) throw new Error("org_insert_failed");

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
      if (settingsError) throw new Error("settings_insert_failed");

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
      if (userError) throw new Error("profile_insert_failed");
    } catch (setupError) {
      await supabaseAdmin.from("users").delete().eq("id", userId);
      await supabaseAdmin.from("settings").delete().eq("org_id", orgId);
      await supabaseAdmin.from("organizations").delete().eq("id", orgId);
      await supabaseAdmin.auth.admin.deleteUser(userId).catch(() => {});
      await releaseClaim();
      console.error("claim-shop-request setup failed:", setupError instanceof Error ? setupError.message : "setup_error");
      return safeJsonResponse(500, { error: "Could not complete shop setup.", code: "setup_failed" }, corsHeaders);
    }

    return safeJsonResponse(200, { success: true, email, userId }, corsHeaders);
  } catch (error) {
    console.error("claim-shop-request error:", error instanceof Error ? error.name : "unknown_error");
    return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
  }
}
