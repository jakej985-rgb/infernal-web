import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { createMediaHandler } from "./handler.ts";
import { createProviderRegistry } from "./provider.ts";
import { createSupabaseMediaStore } from "./supabase_store.ts";
import { ApiError } from "./validation.ts";

// Signed-in endpoint for media storage on Cloudflare R2.
//
// Supabase authenticates the caller, checks organization membership and role,
// enforces the organization storage quota in PostgreSQL, and issues short-lived
// signed URLs. The app uploads image bytes directly to R2. R2 credentials are
// read from Edge Function secrets only and never reach the app.
//
// Actions:
//   request-upload    Reserve quota and return short-lived signed PUT URLs
//   finalize-upload   Verify the stored object (HEAD + WebP signature) and finalize
//   abort-upload      Cancel an upload and release its reservation
//   get-download-url  Short-lived signed GET URL for a protected media object
//   list-media        List the caller's organization media metadata
//   storage-status    Quota, usage, warning level and object count
//   delete-media      Delete stored objects and release used quota
//   admin-reconcile   Platform admin: rebuild usage and find orphan/missing objects

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return json({ error: "Method not allowed", code: "method_not_allowed" }, 405);
  }

  try {
    const authHeader = req.headers.get("Authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "").trim();
    if (!token) {
      return json({ error: "Sign in required.", code: "unauthenticated" }, 401);
    }

    const supabaseAdmin = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
      { auth: { persistSession: false, autoRefreshToken: false, flowType: "implicit" } },
    );

    const { data: callerData, error: callerError } = await supabaseAdmin.auth.getUser(token);
    if (callerError || !callerData.user) {
      return json({ error: "Sign in required.", code: "unauthenticated" }, 401);
    }

    const payload = await req.json().catch(() => null);
    if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
      return json({ error: "Request body must be a JSON object.", code: "invalid_request" }, 400);
    }

    const handler = createMediaHandler({
      store: createSupabaseMediaStore(supabaseAdmin),
      providers: createProviderRegistry((name) => Deno.env.get(name)),
    });

    const result = await handler.handle(callerData.user.id, payload);
    return json(result.body, result.status);
  } catch (error) {
    if (error instanceof ApiError) {
      return json({ error: error.message, code: error.code, ...error.extra }, error.status);
    }
    console.error("media-storage error:", error instanceof Error ? error.message : error);
    return json(
      { error: "Storage request failed.", code: "internal_error" },
      500,
    );
  }
});
