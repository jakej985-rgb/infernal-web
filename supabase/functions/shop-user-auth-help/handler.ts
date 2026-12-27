import {
  buildIntegrationCorsHeaders,
  isOriginAllowed,
  parseAllowedOrigins,
  safeJsonResponse,
  SECURITY_RESPONSE_HEADERS,
} from "../shared/integration_security.ts";

// Handler for platform admin shop user sign-in help.
// Caller must be an active platform admin (role su). Target must belong to a
// shop (org_id set) and cannot be a platform admin profile.

const ACTIONS = ["reset-password", "sign-out-everywhere", "unlock-sign-in"] as const;
const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// deno-lint-ignore no-explicit-any
export type SupabaseAdminLike = any;

export interface ShopUserAuthHelpDeps {
  getEnv: (name: string) => string | undefined;
  createAdminClient: () => SupabaseAdminLike;
}

// The reset email is opened in the app, so it must land on the recovery screen.
function recoveryRedirectUrl(
  req: Request,
  appUrlRaw: string | undefined,
  allowedOrigins: readonly string[],
): string | undefined {
  const configured = (appUrlRaw ?? "").trim().replace(/\/+$/, "");
  if (configured) return `${configured}/reset-password`;
  const origin = (req.headers.get("Origin") ?? "").trim().replace(/\/+$/, "");
  if (!origin || !allowedOrigins.includes(origin)) return undefined;
  try {
    const url = new URL(origin);
    const isLocal = url.hostname === "localhost" || url.hostname === "127.0.0.1";
    if (url.protocol === "https:" || (url.protocol === "http:" && isLocal)) {
      return `${url.origin}/reset-password`;
    }
  } catch {
    return undefined;
  }
  return undefined;
}

export async function handleShopUserAuthHelp(
  req: Request,
  deps: ShopUserAuthHelpDeps,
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
    const authHeader = req.headers.get("Authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "").trim();
    if (!token) {
      return safeJsonResponse(401, { error: "Sign in required.", code: "unauthenticated" }, corsHeaders);
    }

    const supabaseAdmin = deps.createAdminClient();

    const { data: callerData, error: callerError } = await supabaseAdmin.auth.getUser(token);
    if (callerError || !callerData?.user) {
      return safeJsonResponse(401, { error: "Sign in required.", code: "unauthenticated" }, corsHeaders);
    }

    const { data: callerProfile, error: profileError } = await supabaseAdmin
      .from("users")
      .select("role, is_deleted")
      .eq("id", callerData.user.id)
      .maybeSingle();

    if (profileError) {
      console.error("shop-user-auth-help caller lookup failed:", profileError.code ?? "db_error");
      return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
    }
    if (
      !callerProfile ||
      callerProfile.is_deleted ||
      String(callerProfile.role ?? "").toLowerCase() !== "su"
    ) {
      return safeJsonResponse(
        403,
        { error: "Only platform admins can help shop users sign in.", code: "forbidden" },
        corsHeaders,
      );
    }

    const parsed = await req.json().catch(() => null);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return safeJsonResponse(400, { error: "Invalid request body.", code: "invalid_json" }, corsHeaders);
    }
    const payload = parsed as Record<string, unknown>;
    const userId = typeof payload.userId === "string" ? payload.userId.trim() : "";
    const action = typeof payload.action === "string" ? payload.action.trim() : "";

    if (!UUID_REGEX.test(userId)) {
      return safeJsonResponse(400, { error: "Enter a valid user id.", code: "invalid_user_id" }, corsHeaders);
    }
    if (!ACTIONS.includes(action as typeof ACTIONS[number])) {
      return safeJsonResponse(400, { error: "Unknown sign-in help action.", code: "invalid_action" }, corsHeaders);
    }

    const { data: targetProfile, error: targetError } = await supabaseAdmin
      .from("users")
      .select("id, email, org_id, role, is_deleted")
      .eq("id", userId)
      .maybeSingle();

    if (targetError) {
      console.error("shop-user-auth-help target lookup failed:", targetError.code ?? "db_error");
      return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
    }
    if (!targetProfile) {
      return safeJsonResponse(404, { error: "User not found.", code: "user_not_found" }, corsHeaders);
    }
    if (!targetProfile.org_id || String(targetProfile.org_id).trim() === "") {
      return safeJsonResponse(400, { error: "This user is not in a shop.", code: "not_shop_user" }, corsHeaders);
    }
    if (String(targetProfile.role ?? "").toLowerCase() === "su") {
      return safeJsonResponse(
        403,
        { error: "Platform admin profiles cannot be changed here.", code: "forbidden_target" },
        corsHeaders,
      );
    }

    const { data: authUser, error: authUserError } = await supabaseAdmin.auth.admin.getUserById(userId);
    if (authUserError || !authUser?.user) {
      return safeJsonResponse(
        404,
        { error: "This user has no sign-in account.", code: "auth_user_not_found" },
        corsHeaders,
      );
    }

    if (action === "reset-password") {
      const email = String(targetProfile.email ?? authUser.user.email ?? "").trim();
      if (!email) {
        return safeJsonResponse(
          400,
          { error: "This user has no email address.", code: "missing_email" },
          corsHeaders,
        );
      }
      const redirectTo = recoveryRedirectUrl(req, deps.getEnv("APP_URL"), allowedOrigins);
      const { error: resetError } = await supabaseAdmin.auth.resetPasswordForEmail(
        email,
        redirectTo ? { redirectTo } : undefined,
      );
      if (resetError) {
        console.error("shop-user-auth-help reset email failed:", resetError.code ?? resetError.name ?? "auth_error");
        return safeJsonResponse(
          500,
          { error: "Could not send password reset email.", code: "reset_email_failed" },
          corsHeaders,
        );
      }
      return safeJsonResponse(200, { success: true, action }, corsHeaders);
    }

    if (action === "sign-out-everywhere") {
      const { data: revoked, error: signOutError } = await supabaseAdmin.rpc(
        "revoke_user_sessions",
        { p_user_id: userId },
      );
      if (signOutError) {
        console.error("shop-user-auth-help revoke sessions failed:", signOutError.code ?? "db_error");
        return safeJsonResponse(
          500,
          { error: "Could not sign out user sessions.", code: "revoke_sessions_failed" },
          corsHeaders,
        );
      }
      return safeJsonResponse(200, { success: true, action, revoked: Number(revoked ?? 0) }, corsHeaders);
    }

    // unlock-sign-in: clear any Supabase Auth ban on the account.
    const { error: unlockError } = await supabaseAdmin.auth.admin.updateUserById(userId, {
      ban_duration: "none",
    });
    if (unlockError) {
      console.error("shop-user-auth-help unlock failed:", unlockError.code ?? unlockError.name ?? "auth_error");
      return safeJsonResponse(
        500,
        { error: "Could not unlock sign-in for this account.", code: "unlock_failed" },
        corsHeaders,
      );
    }
    return safeJsonResponse(200, { success: true, action }, corsHeaders);
  } catch (error) {
    console.error("shop-user-auth-help error:", error instanceof Error ? error.name : "unknown_error");
    return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
  }
}
