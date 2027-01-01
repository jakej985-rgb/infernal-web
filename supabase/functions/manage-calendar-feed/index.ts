import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { generateFeedToken, sha256Hex } from "../shared/ics.ts";
import {
  buildIntegrationCorsHeaders,
  fetchOrganizationStatus,
  isAuthorizedShopCaller,
  isOriginAllowed,
  isSafeOrgId,
  parseAllowedOrigins,
  safeJsonResponse,
  SECURITY_RESPONSE_HEADERS,
} from "../shared/integration_security.ts";

serve(async (req: Request) => {
  const allowedOrigins = parseAllowedOrigins(Deno.env.get("ALLOWED_ORIGINS"));
  const corsHeaders = buildIntegrationCorsHeaders(req, allowedOrigins, "POST, OPTIONS");

  if (req.method === "OPTIONS") {
    if (!isOriginAllowed(req, allowedOrigins)) {
      return safeJsonResponse(403, { error: "Origin not allowed." });
    }
    return new Response("ok", { headers: { ...corsHeaders, ...SECURITY_RESPONSE_HEADERS } });
  }
  if (req.method !== "POST") {
    return safeJsonResponse(405, { error: "Method not allowed." }, corsHeaders);
  }
  if (!isOriginAllowed(req, allowedOrigins)) {
    return safeJsonResponse(403, { error: "Origin not allowed." });
  }

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return safeJsonResponse(401, { error: "Missing Authorization header." }, corsHeaders);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!supabaseUrl || !supabaseAnonKey || !supabaseServiceKey) {
      return safeJsonResponse(503, { error: "Service configuration is incomplete." }, corsHeaders);
    }

    const supabaseClient = createClient(supabaseUrl, supabaseAnonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: { user }, error: userError } = await supabaseClient.auth.getUser();
    if (userError || !user) {
      return safeJsonResponse(401, { error: "Unauthorized." }, corsHeaders);
    }

    const parsed = await req.json().catch(() => null);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return safeJsonResponse(400, { error: "Invalid request body." }, corsHeaders);
    }
    const body = parsed as Record<string, unknown>;
    const orgId = body.orgId;
    const action = typeof body.action === "string" ? body.action.trim().toLowerCase() : "status";
    if (!isSafeOrgId(orgId)) {
      return safeJsonResponse(400, { error: "Missing or invalid orgId." }, corsHeaders);
    }

    const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);
    const { data: callerProfile, error: profileError } = await supabaseAdmin
      .from("users")
      .select("org_id, role, is_deleted")
      .eq("id", user.id)
      .maybeSingle();

    const orgStatus = await fetchOrganizationStatus(supabaseAdmin, orgId);
    if (profileError || !isAuthorizedShopCaller(callerProfile, orgId, ["admin"], orgStatus)) {
      return safeJsonResponse(403, { error: "Forbidden." }, corsHeaders);
    }

    if (action === "status") {
      const { data: activeRow, error } = await supabaseAdmin
        .from("calendar_feed_tokens")
        .select("id, label, last_accessed_at, created_at")
        .eq("org_id", orgId)
        .is("revoked_at", null)
        .order("created_at", { ascending: false })
        .limit(1)
        .maybeSingle();
      if (error) {
        return safeJsonResponse(500, { error: "Failed to load feed status." }, corsHeaders);
      }
      return safeJsonResponse(
        200,
        { active: Boolean(activeRow), feed: activeRow ?? null },
        corsHeaders,
      );
    }

    if (action === "revoke") {
      const { error } = await supabaseAdmin
        .from("calendar_feed_tokens")
        .update({ revoked_at: new Date().toISOString() })
        .eq("org_id", orgId)
        .is("revoked_at", null);
      if (error) {
        return safeJsonResponse(500, { error: "Failed to revoke feed." }, corsHeaders);
      }
      return safeJsonResponse(200, { active: false, revoked: true }, corsHeaders);
    }

    if (action === "rotate") {
      const nowIso = new Date().toISOString();
      const label = typeof body.label === "string" && body.label.trim().length > 0
        ? body.label.trim().slice(0, 80)
        : "Studio Calendar Feed";

      const { error: revokeErr } = await supabaseAdmin
        .from("calendar_feed_tokens")
        .update({ revoked_at: nowIso })
        .eq("org_id", orgId)
        .is("revoked_at", null);
      if (revokeErr) {
        return safeJsonResponse(500, { error: "Failed to rotate existing feed." }, corsHeaders);
      }

      const rawToken = generateFeedToken();
      const tokenHash = await sha256Hex(rawToken);
      const { data: inserted, error: insertErr } = await supabaseAdmin
        .from("calendar_feed_tokens")
        .insert({
          org_id: orgId,
          token_hash: tokenHash,
          label,
          created_by: user.id,
        })
        .select("id, label, last_accessed_at, created_at")
        .single();
      if (insertErr) {
        return safeJsonResponse(500, { error: "Failed to create feed token." }, corsHeaders);
      }

      const baseUrl = supabaseUrl.replace(/\/+$/, "");
      const feedUrl = `${baseUrl}/functions/v1/calendar-ics-feed?token=${rawToken}`;
      return safeJsonResponse(
        200,
        { active: true, feed: inserted, feedUrl },
        corsHeaders,
      );
    }

    return safeJsonResponse(400, { error: "Unsupported action." }, corsHeaders);
  } catch (error) {
    console.error("manage-calendar-feed error:", error instanceof Error ? error.name : "unknown_error");
    return safeJsonResponse(500, { error: "Internal error." }, corsHeaders);
  }
});
