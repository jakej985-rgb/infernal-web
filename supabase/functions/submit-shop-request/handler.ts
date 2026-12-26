import {
  buildIntegrationCorsHeaders,
  isOriginAllowed,
  parseAllowedOrigins,
  safeJsonResponse,
  SECURITY_RESPONSE_HEADERS,
} from "../shared/integration_security.ts";

// Anonymous endpoint: a new shop sends a setup request.
// Writes with the service role so the public anon key needs no table access.

// deno-lint-ignore no-explicit-any
export type SupabaseAdminLike = any;

export interface SubmitShopRequestDeps {
  getEnv: (name: string) => string | undefined;
  createAdminClient: () => SupabaseAdminLike;
}

export async function handleSubmitShopRequest(
  req: Request,
  deps: SubmitShopRequestDeps,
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
    const email = typeof payload.email === "string" ? payload.email.trim().toLowerCase() : "";
    const shopName = typeof payload.shopName === "string" ? payload.shopName.trim() : "";
    const shopId = typeof payload.shopId === "string" ? payload.shopId.trim().toLowerCase() : "";
    const displayName = typeof payload.displayName === "string" ? payload.displayName.trim() : "";

    if (!email || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
      return safeJsonResponse(400, { error: "Enter a valid email address.", code: "invalid_email" }, corsHeaders);
    }
    if (!shopName || shopName.length > 120) {
      return safeJsonResponse(400, { error: "Shop name is required.", code: "invalid_shop_name" }, corsHeaders);
    }
    if (!shopId || shopId.length > 60 || !/^[a-z0-9-]+$/.test(shopId)) {
      return safeJsonResponse(
        400,
        { error: "Shop code must use lowercase letters, numbers and dashes only.", code: "invalid_shop_id" },
        corsHeaders,
      );
    }
    if (!displayName || displayName.length > 120) {
      return safeJsonResponse(
        400,
        { error: "Owner display name is required.", code: "invalid_display_name" },
        corsHeaders,
      );
    }

    const supabaseAdmin = deps.createAdminClient();

    const { data: existingOrg, error: orgError } = await supabaseAdmin
      .from("organizations")
      .select("id")
      .eq("id", shopId)
      .maybeSingle();

    if (orgError) {
      console.error("submit-shop-request org check failed:", orgError.code ?? "db_error");
      return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
    }
    if (existingOrg) {
      return safeJsonResponse(
        409,
        { error: "This shop code is already taken.", code: "shop_code_taken" },
        corsHeaders,
      );
    }

    const requestId = crypto.randomUUID();
    const { error: insertError } = await supabaseAdmin
      .from("requests")
      .insert({
        id: requestId,
        email,
        shop_name: shopName,
        shop_id: shopId,
        display_name: displayName,
        status: "pending",
        requested_at: new Date().toISOString(),
      });

    if (insertError) {
      if (insertError.code === "23505") {
        return safeJsonResponse(
          409,
          { error: "An open request already exists for this shop code.", code: "duplicate_request" },
          corsHeaders,
        );
      }
      console.error("submit-shop-request insert failed:", insertError.code ?? "db_error");
      return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
    }

    return safeJsonResponse(200, { success: true, requestId }, corsHeaders);
  } catch (error) {
    console.error("submit-shop-request error:", error instanceof Error ? error.name : "unknown_error");
    return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
  }
}
