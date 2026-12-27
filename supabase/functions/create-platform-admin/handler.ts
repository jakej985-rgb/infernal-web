import {
  buildIntegrationCorsHeaders,
  isOriginAllowed,
  parseAllowedOrigins,
  safeJsonResponse,
  SECURITY_RESPONSE_HEADERS,
} from "../shared/integration_security.ts";
import { failedPasswordRule } from "../shared/password_policy.ts";

// Signed-in endpoint for the platform admin team (role su only).

// deno-lint-ignore no-explicit-any
export type SupabaseAdminLike = any;

export interface CreatePlatformAdminDeps {
  getEnv: (name: string) => string | undefined;
  createAdminClient: () => SupabaseAdminLike;
}

export async function handleCreatePlatformAdmin(
  req: Request,
  deps: CreatePlatformAdminDeps,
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
      console.error("create-platform-admin caller lookup failed:", profileError.code ?? "db_error");
      return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
    }
    if (
      !callerProfile ||
      callerProfile.is_deleted === true ||
      String(callerProfile.role ?? "").toLowerCase() !== "su"
    ) {
      return safeJsonResponse(
        403,
        { error: "Only platform admins can add platform admins.", code: "forbidden" },
        corsHeaders,
      );
    }

    const parsed = await req.json().catch(() => null);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return safeJsonResponse(400, { error: "Invalid request body.", code: "invalid_json" }, corsHeaders);
    }
    const payload = parsed as Record<string, unknown>;
    const email = typeof payload.email === "string" ? payload.email.trim().toLowerCase() : "";
    const password = typeof payload.password === "string" ? payload.password : "";
    const rawDisplayName = typeof payload.displayName === "string" ? payload.displayName.trim() : "";

    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      return safeJsonResponse(400, { error: "Enter a valid email address.", code: "invalid_email" }, corsHeaders);
    }
    const passwordError = failedPasswordRule(password);
    if (passwordError) {
      return safeJsonResponse(400, { error: passwordError, code: "invalid_password" }, corsHeaders);
    }

    const displayName = rawDisplayName || email.split("@")[0];
    const username = email.split("@")[0];

    const { data: created, error: createError } = await supabaseAdmin.auth.admin.createUser({
      email,
      password,
      email_confirm: true,
    });

    if (createError || !created?.user) {
      const lower = String(createError?.message ?? "").toLowerCase();
      console.error("create-platform-admin auth create failed:", createError?.code ?? createError?.name ?? "auth_error");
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
      console.error("create-platform-admin profile insert failed:", insertError.code ?? "db_error");
      return safeJsonResponse(
        500,
        { error: "Failed to create platform admin profile.", code: "profile_create_failed" },
        corsHeaders,
      );
    }

    return safeJsonResponse(200, { success: true, userId, email, displayName }, corsHeaders);
  } catch (error) {
    console.error("create-platform-admin error:", error instanceof Error ? error.name : "unknown_error");
    return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
  }
}
