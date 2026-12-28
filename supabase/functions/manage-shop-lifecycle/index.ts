// Edge Function: manage-shop-lifecycle
// Platform admin (role = 'su') endpoint for suspending, reactivating, and
// scheduling/canceling 30-day shop deletions (Issue #147).

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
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
};

serve(async (req: Request) => {
  const allowedOrigins = parseAllowedOrigins(Deno.env.get("ALLOWED_ORIGINS"));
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

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!supabaseUrl || !supabaseAnonKey || !supabaseServiceKey) {
    return safeJsonResponse(503, { error: "Service configuration incomplete." }, corsHeaders);
  }

  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return safeJsonResponse(401, { error: "Missing Authorization header." }, corsHeaders);
  }

  const supabaseClient = createClient(supabaseUrl, supabaseAnonKey, {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: { user }, error: userError } = await supabaseClient.auth.getUser();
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

  const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);
  const { data: caller, error: callerErr } = await supabaseAdmin
    .from("users")
    .select("role, is_deleted")
    .eq("id", user.id)
    .maybeSingle();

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
    const { data: events, error: eventsErr } = await supabaseAdmin
      .from("organization_lifecycle_events")
      .select("id, organization_id, action, actor_id, reason, previous_status, next_status, scheduled_delete_at, created_at")
      .eq("organization_id", orgId)
      .order("created_at", { ascending: false })
      .limit(25);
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
    return safeJsonResponse(400, { error: "The platform ADMIN organization cannot be suspended or deleted." }, corsHeaders);
  }

  const { data: rpcRes, error: rpcErr } = await supabaseAdmin.rpc(
    "set_organization_status",
    {
      p_org_id: orgId,
      p_action: sqlAction,
      p_actor_id: user.id,
      p_reason: reason,
    },
  );
  if (rpcErr || !rpcRes) {
    return safeJsonResponse(500, { error: "Failed to update shop lifecycle status." }, corsHeaders);
  }

  const resObj = rpcRes as Record<string, unknown>;
  if (resObj.status === "not_found") {
    return safeJsonResponse(404, { error: "Shop not found." }, corsHeaders);
  }
  if (resObj.status === "protected_org") {
    return safeJsonResponse(400, { error: "Protected organization." }, corsHeaders);
  }
  if (resObj.status !== "ok") {
    return safeJsonResponse(400, { error: `Lifecycle update rejected: ${String(resObj.status)}` }, corsHeaders);
  }

  return safeJsonResponse(200, resObj, corsHeaders);
});
