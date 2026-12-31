import { assertEquals } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import { handleManageShopLifecycle } from "./handler.ts";
import type { ManageShopLifecycleDeps } from "./handler.ts";

const ORIGIN = "https://app.example.com";

function makeEnv(overrides: Record<string, string | undefined> = {}): Record<string, string | undefined> {
  return {
    ALLOWED_ORIGINS: ORIGIN,
    SUPABASE_URL: "https://example.supabase.co",
    SUPABASE_ANON_KEY: "anon-key",
    SUPABASE_SERVICE_ROLE_KEY: "service-key",
    ...overrides,
  };
}

function makeReq(options: {
  method?: string;
  origin?: string | null;
  auth?: string | null;
  body?: unknown;
} = {}): Request {
  const headers: Record<string, string> = { "content-type": "application/json" };
  if (options.origin !== null) headers["Origin"] = options.origin ?? ORIGIN;
  if (options.auth !== null) headers["Authorization"] = options.auth ?? "Bearer valid-jwt";
  const method = options.method ?? "POST";
  return new Request("https://example.supabase.co/functions/v1/manage-shop-lifecycle", {
    method,
    headers,
    body: method === "OPTIONS" || method === "GET"
      ? undefined
      : (typeof options.body === "string" ? options.body : JSON.stringify(options.body ?? { action: "suspend", orgId: "shop-a" })),
  });
}

function makeDeps(overrides: Partial<ManageShopLifecycleDeps> = {}): ManageShopLifecycleDeps {
  const env = makeEnv();
  return {
    getEnv: (name) => env[name],
    getAuthUser: async () => ({ user: { id: "su-1" }, error: null }),
    getCallerProfile: async () => ({ data: { role: "su", is_deleted: false }, error: null }),
    listEvents: async () => ({ data: [{ id: "ev-1", action: "suspend" }], error: null }),
    setOrganizationStatus: async () => ({ data: { status: "ok", next_status: "suspended" }, error: null }),
    ...overrides,
  };
}

Deno.test("manage-shop-lifecycle enforces CORS, method, config, and JWT auth", async () => {
  const deps = makeDeps();
  assertEquals((await handleManageShopLifecycle(makeReq({ method: "OPTIONS", origin: "https://evil.example.com" }), deps)).status, 403);
  assertEquals((await handleManageShopLifecycle(makeReq({ method: "OPTIONS" }), deps)).status, 200);
  assertEquals((await handleManageShopLifecycle(makeReq({ method: "GET" }), deps)).status, 405);
  assertEquals((await handleManageShopLifecycle(makeReq({ origin: "https://evil.example.com" }), deps)).status, 403);
  assertEquals((await handleManageShopLifecycle(makeReq({ auth: null }), deps)).status, 401);

  const missingCfg = makeDeps({ getEnv: (name) => name === "ALLOWED_ORIGINS" ? ORIGIN : undefined });
  assertEquals((await handleManageShopLifecycle(makeReq(), missingCfg)).status, 503);

  const badJwt = makeDeps({ getAuthUser: async () => ({ user: null, error: new Error("invalid") }) });
  assertEquals((await handleManageShopLifecycle(makeReq(), badJwt)).status, 401);
});

Deno.test("manage-shop-lifecycle restricts callers to active platform su role", async () => {
  const adminRole = makeDeps({ getCallerProfile: async () => ({ data: { role: "admin", is_deleted: false }, error: null }) });
  assertEquals((await handleManageShopLifecycle(makeReq(), adminRole)).status, 403);

  const deletedSu = makeDeps({ getCallerProfile: async () => ({ data: { role: "SU", is_deleted: true }, error: null }) });
  assertEquals((await handleManageShopLifecycle(makeReq(), deletedSu)).status, 403);

  const missing = makeDeps({ getCallerProfile: async () => ({ data: null, error: null }) });
  assertEquals((await handleManageShopLifecycle(makeReq(), missing)).status, 403);
});

Deno.test("manage-shop-lifecycle validates orgId, action, ADMIN protection, and maps RPC responses", async () => {
  let capturedParams: Record<string, unknown> | null = null;
  const deps = makeDeps({
    getCallerProfile: async () => ({ data: { role: "  SU ", is_deleted: false }, error: null }),
    setOrganizationStatus: async (params) => {
      capturedParams = params as unknown as Record<string, unknown>;
      return { data: { status: "ok", next_status: "suspended" }, error: null };
    },
  });

  assertEquals((await handleManageShopLifecycle(makeReq({ body: "{bad-json" }), deps)).status, 400);
  assertEquals((await handleManageShopLifecycle(makeReq({ body: { action: "suspend", orgId: "../bad" } }), deps)).status, 400);
  assertEquals((await handleManageShopLifecycle(makeReq({ body: { action: "unknown", orgId: "shop-a" } }), deps)).status, 400);
  assertEquals((await handleManageShopLifecycle(makeReq({ body: { action: "suspend", orgId: "admin" } }), deps)).status, 400);

  const listRes = await handleManageShopLifecycle(makeReq({ body: { action: "list-events", orgId: "shop-a" } }), deps);
  assertEquals(listRes.status, 200);
  assertEquals((await listRes.json()).events.length, 1);

  const okRes = await handleManageShopLifecycle(
    makeReq({ body: { action: "schedule-delete", orgId: "shop-a", reason: "  " + "x".repeat(600) } }),
    deps,
  );
  assertEquals(okRes.status, 200);
  assertEquals(capturedParams?.["p_action"], "schedule_delete");
  assertEquals(capturedParams?.["p_org_id"], "shop-a");
  assertEquals(capturedParams?.["p_actor_id"], "su-1");
  assertEquals(String(capturedParams?.["p_reason"]).length, 500);

  const detachRes = await handleManageShopLifecycle(
    makeReq({ body: { action: "detach", orgId: "contractor-a", reason: "moving standalone" } }),
    deps,
  );
  assertEquals(detachRes.status, 200);
  assertEquals(capturedParams?.["p_action"], "detach");
  assertEquals(capturedParams?.["p_org_id"], "contractor-a");

  const notFound = makeDeps({ setOrganizationStatus: async () => ({ data: { status: "not_found" }, error: null }) });
  assertEquals((await handleManageShopLifecycle(makeReq(), notFound)).status, 404);

  const quotaHit = makeDeps({
    setOrganizationStatus: async () => ({ data: { status: "max_active_shops_reached" }, error: null }),
  });
  assertEquals((await handleManageShopLifecycle(makeReq({ body: { action: "reactivate", orgId: "shop-a" } }), quotaHit)).status, 400);

  const rpcErr = makeDeps({ setOrganizationStatus: async () => ({ data: null, error: new Error("db_down") }) });
  assertEquals((await handleManageShopLifecycle(makeReq(), rpcErr)).status, 500);
});
