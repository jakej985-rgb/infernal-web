// Pure handler for manage-shop-lifecycle (Issue #147 / F-010 testability extraction).
// Platform admin (role = 'su') endpoint for suspending, reactivating, and
// scheduling/canceling 30-day shop deletions.

import {
  buildIntegrationCorsHeaders,
  isOriginAllowed,
  isSafeOrgId,
  parseAllowedOrigins,
  safeJsonResponse,
  safeTextResponse,
  SECURITY_RESPONSE_HEADERS,
} from "../shared/integration_security.ts";

const ACTION_MAP: Record<string, string> = {
  "suspend": "suspend",
  "reactivate": "reactivate",
  "schedule-delete": "schedule_delete",
  "cancel-delete": "cancel_delete",
  "restore": "restore",
  "detach": "detach",
};

export interface LifecycleCallerRow {
  role?: string | null;
  is_deleted?: boolean | null;
}

export interface ManageShopLifecycleDeps {
  getEnv: (name: string) => string | undefined;
  getAuthUser: (authHeader: string) => Promise<{ user: { id: string } | null; error: unknown }>;
  getCallerProfile: (userId: string) => Promise<{ data: LifecycleCallerRow | null; error: unknown }>;
  listEvents: (orgId: string) => Promise<{ data: unknown[] | null; error: unknown }>;
  setOrganizationStatus: (params: {
    p_org_id: string;
    p_action: string;
    p_actor_id: string;
    p_reason: string | null;
  }) => Promise<{ data: Record<string, unknown> | null; error: unknown }>;
}

export async function handleManageShopLifecycle(
  req: Request,
  deps: ManageShopLifecycleDeps,
): Promise<Response> {
  const allowedOrigins = parseAllowedOrigins(deps.getEnv("ALLOWED_ORIGINS"));
  const corsHeaders = buildIntegrationCorsHeaders(req, allowedOrigins, "POST, OPTIONS");

  if (req.method === "OPTIONS") {
    if (!isOriginAllowed(req, allowedOrigins)) {
      return safeTextResponse(403, "Origin not allowed.");
    }
    return new Response("ok", { headers: { ...corsHeaders, ...SECURITY_RESPONSE_HEADERS } });
  }
  if (req.method !== "POST") {
    return safeTextResponse(405, "Method not allowed.", corsHeaders);
  }
  if (!isOriginAllowed(req, allowedOrigins)) {
    return safeJsonResponse(403, { error: "Origin not allowed." }, corsHeaders);
  }

  const supabaseUrl = deps.getEnv("SUPABASE_URL") ?? "";
  const supabaseAnonKey = deps.getEnv("SUPABASE_ANON_KEY") ?? "";
  const supabaseServiceKey = deps.getEnv("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!supabaseUrl || !supabaseAnonKey || !supabaseServiceKey) {
    return safeJsonResponse(503, { error: "Service configuration incomplete." }, corsHeaders);
  }

  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return safeJsonResponse(401, { error: "Missing Authorization header." }, corsHeaders);
  }

  const { user, error: userError } = await deps.getAuthUser(authHeader);
  if (userError || !user) {
    return safeJsonResponse(401, { error: "Unauthorized." }, corsHeaders);
  }

  let body: Record<string, unknown>;
  try {
    const parsed = await req.json();
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return safeJsonResponse(400, { error: "Invalid request body." }, corsHeaders);
    }
    body = parsed as Record<string, unknown>;
  } catch {
    return safeJsonResponse(400, { error: "Invalid JSON body." }, corsHeaders);
  }

  const { data: caller, error: callerErr } = await deps.getCallerProfile(user.id);
  const role = typeof caller?.role === "string" ? caller.role.trim().toLowerCase() : "";
  if (callerErr || !caller || caller.is_deleted === true || role !== "su") {
    return safeJsonResponse(403, { error: "Platform admin permission required." }, corsHeaders);
  }

  const action = typeof body.action === "string" ? body.action.trim().toLowerCase() : "";
  const orgId = typeof body.orgId === "string" ? body.orgId.trim() : "";
  const reason = typeof body.reason === "string" ? body.reason.trim().slice(0, 500) : null;

  if (!isSafeOrgId(orgId)) {
    return safeJsonResponse(400, { error: "Missing or invalid orgId." }, corsHeaders);
  }

  if (action === "list-events") {
    const { data: events, error: eventsErr } = await deps.listEvents(orgId);
    if (eventsErr) {
      return safeJsonResponse(500, { error: "Failed to load lifecycle history." }, corsHeaders);
    }
    return safeJsonResponse(200, { status: "ok", events: events ?? [] }, corsHeaders);
  }

  const sqlAction = ACTION_MAP[action];
  if (!sqlAction) {
    return safeJsonResponse(400, { error: "Unknown lifecycle action." }, corsHeaders);
  }
  if (orgId.toUpperCase() === "ADMIN") {
    return safeJsonResponse(
      400,
      { error: "The platform ADMIN organization cannot be suspended or deleted." },
      corsHeaders,
    );
  }

  const { data: rpcRes, error: rpcErr } = await deps.setOrganizationStatus({
    p_org_id: orgId,
    p_action: sqlAction,
    p_actor_id: user.id,
    p_reason: reason,
  });
  if (rpcErr || !rpcRes) {
    return safeJsonResponse(500, { error: "Failed to update shop lifecycle status." }, corsHeaders);
  }

  if (rpcRes.status === "not_found") {
    return safeJsonResponse(404, { error: "Shop not found." }, corsHeaders);
  }
  if (rpcRes.status === "protected_org") {
    return safeJsonResponse(400, { error: "Protected organization." }, corsHeaders);
  }
  if (rpcRes.status !== "ok") {
    return safeJsonResponse(400, { error: `Lifecycle update rejected: ${String(rpcRes.status)}` }, corsHeaders);
  }

  return safeJsonResponse(200, rpcRes, corsHeaders);
}
