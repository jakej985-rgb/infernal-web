import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  buildCorsHeaders,
  isOriginAllowed,
  parseAllowedOrigins,
  SECURITY_RESPONSE_HEADERS,
} from "../shared/storage/security_utils.ts";
import {
  createConfiguredReconcileProvider,
  createFeatureFlaggedBucketRegistry,
  isFeatureFlaggedProviderConfigured,
  loadBrokerReconcileRuntimeConfig,
  loadBrokerServiceRuntimeConfig,
  resolveRoutingMode,
} from "../shared/storage/broker_routing.ts";
import { createMediaHandler } from "./handler.ts";
import { createProviderRegistry } from "./provider.ts";
import { createSupabaseMediaStore } from "./supabase_store.ts";
import { ApiError } from "./validation.ts";

// Signed-in endpoint for portfolio and private shop media storage on R2.
// Legacy path reads ONLY R2_* secrets; broker path (default OFF) reads ONLY
// BROKER_URL and BROKER_MEDIA_* secrets. Never reads R2_DOCS_* or R2_ID_SCANS_*.

const allowedOrigins = parseAllowedOrigins(Deno.env.get("ALLOWED_ORIGINS"));

function json(req: Request, body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...buildCorsHeaders(req, allowedOrigins),
      ...SECURITY_RESPONSE_HEADERS,
      "Content-Type": "application/json",
    },
  });
}

serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    if (!isOriginAllowed(req, allowedOrigins)) {
      return new Response(
        JSON.stringify({ error: "Origin not allowed.", code: "origin_forbidden" }),
        {
          status: 403,
          headers: { ...SECURITY_RESPONSE_HEADERS, "Content-Type": "application/json" },
        },
      );
    }
    return new Response("ok", { headers: buildCorsHeaders(req, allowedOrigins) });
  }
  if (req.method !== "POST") {
    return json(req, { error: "Method not allowed", code: "method_not_allowed" }, 405);
  }
  if (!isOriginAllowed(req, allowedOrigins)) {
    return json(req, { error: "Origin not allowed.", code: "origin_forbidden" }, 403);
  }

  try {
    const authHeader = req.headers.get("Authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "").trim();
    if (!token) {
      return json(req, { error: "Sign in required.", code: "unauthenticated" }, 401);
    }

    const supabaseAdmin = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
      { auth: { persistSession: false, autoRefreshToken: false, flowType: "implicit" } },
    );

    const { data: callerData, error: callerError } = await supabaseAdmin.auth.getUser(token);
    if (callerError || !callerData.user) {
      return json(req, { error: "Sign in required.", code: "unauthenticated" }, 401);
    }

    const payload = await req.json().catch(() => null);
    if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
      return json(req, { error: "Request body must be a JSON object.", code: "invalid_request" }, 400);
    }

    const env = (name: string) => Deno.env.get(name);
    const legacyProviders = createProviderRegistry(env);
    const brokerRuntime = loadBrokerServiceRuntimeConfig(env, "media");
    const brokerReconcileRuntime = loadBrokerReconcileRuntimeConfig(env);
    const handler = createMediaHandler({
      store: createSupabaseMediaStore(supabaseAdmin),
      providers: legacyProviders,
      providersForContext: (context, options) =>
        createFeatureFlaggedBucketRegistry(brokerRuntime, legacyProviders, context, options),
      isProviderConfigured: (input) =>
        isFeatureFlaggedProviderConfigured(brokerRuntime, legacyProviders, input),
      isBrokerBucketForOrg: (organizationId, bucketKey) =>
        resolveRoutingMode({
          flag: brokerRuntime.flag,
          organizationId,
          bucketKey,
          isExistingObject: true,
        }) === "broker",
      reconcileProviderForOrg: ({ actorId, role, organizationId, bucketKey, storageClass }) =>
        createConfiguredReconcileProvider(brokerReconcileRuntime, {
          authVerified: true,
          userId: actorId,
          role,
          organizationId,
          bucketKey,
          storageClass,
        }),
    });

    const result = await handler.handle(callerData.user.id, payload);
    return json(req, result.body, result.status);
  } catch (error) {
    if (error instanceof ApiError) {
      return json(req, { error: error.message, code: error.code, ...error.extra }, error.status);
    }
    console.error("media-storage error:", error instanceof Error ? error.name : "unknown");
    return json(
      req,
      { error: "Storage request failed.", code: "internal_error" },
      500,
    );
  }
});
