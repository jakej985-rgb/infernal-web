import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  buildCorsHeaders,
  isOriginAllowed,
  parseAllowedOrigins,
  SECURITY_RESPONSE_HEADERS,
} from "../shared/storage/security_utils.ts";
import {
  createFeatureFlaggedBucketRegistry,
  loadBrokerServiceRuntimeConfig,
} from "../shared/storage/broker_routing.ts";
import { createPrivateDocumentsHandler } from "./handler.ts";
import { createPrivateDocsRegistry } from "./registry.ts";
import { createSupabasePrivateDocumentStore } from "./supabase_store.ts";
import { ApiError } from "./validation.ts";

// Private documents Edge Function (consent forms, waivers, aftercare, intake,
// custom). Admin-only until artist/client assignment authorization exists.
// PDF uploads remain disabled by default unless PRIVATE_DOCS_ALLOW_PDF=true.
// Legacy path reads ONLY R2_DOCS_*; broker path (default OFF) reads ONLY
// BROKER_URL and BROKER_PRIVATE_DOCS_*.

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
    const legacyRegistry = createPrivateDocsRegistry(env);
    const brokerRuntime = loadBrokerServiceRuntimeConfig(env, "private_docs");
    const allowPdf = (env("PRIVATE_DOCS_ALLOW_PDF") ?? "").trim().toLowerCase() === "true";
    const handler = createPrivateDocumentsHandler({
      store: createSupabasePrivateDocumentStore(supabaseAdmin),
      registry: legacyRegistry,
      registryForContext: (context, options) =>
        createFeatureFlaggedBucketRegistry(brokerRuntime, legacyRegistry, context, options),
      allowPdf,
    });

    const result = await handler.handle(callerData.user.id, payload);
    return json(req, result.body, result.status);
  } catch (error) {
    if (error instanceof ApiError) {
      return json(req, { error: error.message, code: error.code, ...error.extra }, error.status);
    }
    // Never log request bodies, object keys, or signed URLs.
    console.error("private-documents error:", error instanceof Error ? error.name : "unknown");
    return json(req, { error: "Private document request failed.", code: "internal_error" }, 500);
  }
});
