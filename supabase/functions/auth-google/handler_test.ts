import { assertEquals, assertStringIncludes } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import { signOAuthState } from "../shared/integration_security.ts";
import { handleAuthGoogle } from "./handler.ts";
import type { AuthGoogleDeps } from "./handler.ts";

const ORIGIN = "https://app.example.com";
const STATE_SECRET = "0123456789abcdef0123456789abcdef-google-auth";
const NOW_MS = Date.parse("2026-12-30T00:00:00.000Z");

function makeEnv(overrides: Record<string, string | undefined> = {}): Record<string, string | undefined> {
  return {
    ALLOWED_ORIGINS: ORIGIN,
    GOOGLE_CLIENT_ID: "google-client-id",
    GOOGLE_CLIENT_SECRET: "google-client-secret",
    GOOGLE_OAUTH_STATE_SECRET: STATE_SECRET,
    SUPABASE_URL: "https://example.supabase.co",
    SUPABASE_ANON_KEY: "anon-key",
    SUPABASE_SERVICE_ROLE_KEY: "service-key",
    ...overrides,
  };
}

function makeDeps(
  envOverrides: Record<string, string | undefined> = {},
  overrides: Partial<AuthGoogleDeps> = {},
): AuthGoogleDeps {
  const env = makeEnv(envOverrides);
  return {
    getEnv: (name) => env[name],
    nowMs: () => NOW_MS,
    randomNonce: () => "nonce-google-0123456789abcdef",
    getAuthUser: async () => ({ user: { id: "admin-1" }, error: null }),
    getUserProfile: async () => ({ data: { org_id: "shop-a", role: "admin", is_deleted: false }, error: null }),
    getOrgStatus: async () => "active",
    issueNonce: async () => ({ data: { status: "ok" }, error: null }),
    consumeNonce: async () => ({ data: { status: "ok" }, error: null }),
    saveIntegration: async () => ({ data: { status: "ok" }, error: null }),
    fetchFn: async () => new Response("{}", { status: 200 }),
    logError: () => {},
    ...overrides,
  };
}

Deno.test("auth-google fails closed when OAuth env is missing and enforces CORS/JWT", async () => {
  const noOauth = makeDeps({ GOOGLE_CLIENT_ID: "" });
  const r1 = await handleAuthGoogle(
    new Request("https://example.supabase.co/functions/v1/auth-google", { method: "POST", headers: { Origin: ORIGIN } }),
    noOauth,
  );
  assertEquals(r1.status, 503);

  const deps = makeDeps();
  const badOrigin = await handleAuthGoogle(
    new Request("https://example.supabase.co/functions/v1/auth-google", { method: "POST", headers: { Origin: "https://evil.example.com" } }),
    deps,
  );
  assertEquals(badOrigin.status, 403);

  const noAuth = await handleAuthGoogle(
    new Request("https://example.supabase.co/functions/v1/auth-google", { method: "POST", headers: { Origin: ORIGIN } }),
    deps,
  );
  assertEquals(noAuth.status, 401);
});

Deno.test("auth-google Step 1 rejects inactive org before issuing nonce and succeeds for active admin", async () => {
  let issued = 0;
  const suspendedDeps = makeDeps({}, {
    getOrgStatus: async () => "suspended",
    issueNonce: async () => {
      issued += 1;
      return { data: { status: "ok" }, error: null };
    },
  });
  const blocked = await handleAuthGoogle(
    new Request("https://example.supabase.co/functions/v1/auth-google", {
      method: "POST",
      headers: { Origin: ORIGIN, Authorization: "Bearer jwt", "content-type": "application/json" },
      body: JSON.stringify({ orgId: "shop-a", redirectUrl: `${ORIGIN}/settings` }),
    }),
    suspendedDeps,
  );
  assertEquals(blocked.status, 403);
  assertEquals(issued, 0);

  const okDeps = makeDeps();
  const okRes = await handleAuthGoogle(
    new Request("https://example.supabase.co/functions/v1/auth-google", {
      method: "POST",
      headers: { Origin: ORIGIN, Authorization: "Bearer jwt", "content-type": "application/json" },
      body: JSON.stringify({ orgId: "shop-a", redirectUrl: `${ORIGIN}/settings` }),
    }),
    okDeps,
  );
  assertEquals(okRes.status, 200);
  const { authUrl } = await okRes.json();
  assertStringIncludes(authUrl, "accounts.google.com/o/oauth2/v2/auth");
});

Deno.test("auth-google Step 2 rejects replayed nonce, revoked/inactive initiator, and stores valid tokens", async () => {
  const validState = await signOAuthState(
    { orgId: "shop-a", userId: "00000000-0000-4000-8000-0000000000aa", redirectUrl: `${ORIGIN}/settings`, nonce: "a1b2c3d4e5f60718293a4b5c6d7e8f90" },
    STATE_SECRET,
    NOW_MS,
    600,
  );

  let fetched = 0;
  const replayDeps = makeDeps({}, {
    consumeNonce: async () => ({ data: { status: "already_used" }, error: null }),
    fetchFn: async () => {
      fetched += 1;
      return new Response("{}", { status: 200 });
    },
  });
  const replay = await handleAuthGoogle(
    new Request(`https://example.supabase.co/functions/v1/auth-google?code=abc&state=${encodeURIComponent(validState)}`),
    replayDeps,
  );
  assertEquals(replay.status, 400);
  assertEquals(fetched, 0);

  let saved = 0;
  const inactiveDeps = makeDeps({}, {
    getOrgStatus: async () => "pending_delete",
    saveIntegration: async () => {
      saved += 1;
      return { data: { status: "ok" }, error: null };
    },
    fetchFn: async () => {
      fetched += 1;
      return new Response("{}", { status: 200 });
    },
  });
  const inactive = await handleAuthGoogle(
    new Request(`https://example.supabase.co/functions/v1/auth-google?code=abc&state=${encodeURIComponent(validState)}`),
    inactiveDeps,
  );
  assertEquals(inactive.status, 403);
  assertEquals(saved, 0);
  assertEquals(fetched, 0);

  let savedPayload: Record<string, unknown> | null = null;
  const okDeps = makeDeps({}, {
    saveIntegration: async (params) => {
      savedPayload = params as unknown as Record<string, unknown>;
      return { data: { status: "ok" }, error: null };
    },
    fetchFn: async (input) => {
      if (String(input).includes("oauth2.googleapis.com/token")) {
        return new Response(JSON.stringify({
          access_token: "at-1",
          refresh_token: "rt-1",
          expires_in: 3600,
          scope: "openid email",
        }), { status: 200 });
      }
      return new Response(JSON.stringify({ email: "owner@example.com" }), { status: 200 });
    },
  });
  const okRes = await handleAuthGoogle(
    new Request(`https://example.supabase.co/functions/v1/auth-google?code=abc&state=${encodeURIComponent(validState)}`),
    okDeps,
  );
  assertEquals(okRes.status, 302);
  assertStringIncludes(okRes.headers.get("Location") ?? "", "google_connected=true");
  assertEquals(savedPayload?.["p_google_email"], "owner@example.com");
  assertEquals(savedPayload?.["p_google_scopes"], ["openid", "email"]);
});
