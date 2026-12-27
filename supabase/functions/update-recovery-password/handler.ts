import {
  buildIntegrationCorsHeaders,
  isOriginAllowed,
  parseAllowedOrigins,
  safeJsonResponse,
  SECURITY_RESPONSE_HEADERS,
} from "../shared/integration_security.ts";
import { failedPasswordRule } from "../shared/password_policy.ts";

// Sets a new password for the signed-in recovery user.
// Password rule validation runs server-side using shared/password_policy.ts.

// deno-lint-ignore no-explicit-any
export type SupabaseAdminLike = any;

export interface UpdateRecoveryPasswordDeps {
  getEnv: (name: string) => string | undefined;
  createAdminClient: () => SupabaseAdminLike;
}

export async function handleUpdateRecoveryPassword(
  req: Request,
  deps: UpdateRecoveryPasswordDeps,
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

    const parsed = await req.json().catch(() => null);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return safeJsonResponse(400, { error: "Invalid request body.", code: "invalid_json" }, corsHeaders);
    }
    const payload = parsed as Record<string, unknown>;
    const password = typeof payload.password === "string" ? payload.password : "";
    const passwordError = failedPasswordRule(password);
    if (passwordError) {
      return safeJsonResponse(400, { error: passwordError, code: "invalid_password" }, corsHeaders);
    }

    const supabaseAdmin = deps.createAdminClient();

    const { data: callerData, error: callerError } = await supabaseAdmin.auth.getUser(token);
    if (callerError || !callerData?.user) {
      return safeJsonResponse(
        401,
        { error: "This password reset link is invalid or has expired.", code: "invalid_recovery_session" },
        corsHeaders,
      );
    }

    const { error: updateError } = await supabaseAdmin.auth.admin.updateUserById(
      callerData.user.id,
      { password },
    );
    if (updateError) {
      const lower = String(updateError.message ?? "").toLowerCase();
      console.error("update-recovery-password update failed:", updateError.code ?? updateError.name ?? "auth_error");
      if (lower.includes("password")) {
        return safeJsonResponse(
          400,
          { error: "Password does not meet the security requirements.", code: "invalid_password" },
          corsHeaders,
        );
      }
      return safeJsonResponse(
        500,
        { error: "Could not update password.", code: "password_update_failed" },
        corsHeaders,
      );
    }

    return safeJsonResponse(200, { success: true }, corsHeaders);
  } catch (error) {
    console.error("update-recovery-password error:", error instanceof Error ? error.name : "unknown_error");
    return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
  }
}
