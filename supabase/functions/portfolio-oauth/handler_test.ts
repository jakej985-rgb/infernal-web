import { assertEquals, assertStringIncludes } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import { decryptSecretGcm, signOAuthState } from "../shared/integration_security.ts";
import { buildCallbackUri, handlePortfolioOAuth, KEY_LABEL, providerStateSecret } from "./handler.ts";
import type { PortfolioOAuthDeps } from "./handler.ts";

const ORIGIN = "https://app.example.com";
const STATE_SECRET = "0123456789abcdef0123456789abcdef-portfolio";
const ENC_KEY = "portfolio-encryption-key-0123456789";
const NOW_MS = Date.parse("2026-12-30T00:00:00.000Z");

function makeEnv(overrides: Record<string, string | undefined> = {}): Record<string, string | undefined> {
  return {
    ALLOWED_ORIGINS: ORIGIN,
    SUPABASE_URL: "https://example.supabase.co",
    SUPABASE_ANON_KEY: "anon-key",
    SUPABASE_SERVICE_ROLE_KEY: "service-key",
    PORTFOLIO_OAUTH_STATE_SECRET: STATE_SECRET,
    [KEY_LABEL]: ENC_KEY,
    GOOGLE_DRIVE_CLIENT_ID: "gdrive-client-id",
    GOOGLE_DRIVE_CLIENT_SECRET: "gdrive-client-secret",
    ONEDRIVE_CLIENT_ID: "onedrive-client-id",
    ONEDRIVE_CLIENT_SECRET: "onedrive-client-secret",
    ...overrides,
  };
}

function makeDeps(
  envOverrides: Record<string, string | undefined> = {},
  overrides: Partial<PortfolioOAuthDeps> = {},
): PortfolioOAuthDeps {
  const env = makeEnv(envOverrides);
  return {
    getEnv: (name) => env[name],
    nowMs: () => NOW_MS,
    randomNonce: () => "nonce-fixed-0123456789abcdef",
    getAuthUser: async () => ({ user: { id: "admin-1" }, error: null }),
    getUserProfile: async () => ({ data: { org_id: "shop-a", role: "admin", is_deleted: false }, error: null }),
    getOrgStatus: async () => "active",
    issueNonce: async () => ({ data: { status: "ok" }, error: null }),
    consumeNonce: async () => ({ data: { status: "ok" }, error: null }),
    saveProvider: async () => ({ data: { status: "ok" }, error: null }),
    fetchFn: async () => new Response(JSON.stringify({}), { status: 200 }),
    logError: () => {},
    ...overrides,
  };
}

Deno.test("portfolio-oauth fails closed when secrets or provider credentials are missing", async () => {
  const noSecret = makeDeps({ PORTFOLIO_OAUTH_STATE_SECRET: "short" });
  const r1 = await handlePortfolioOAuth(
    new Request("https://example.supabase.co/functions/v1/portfolio-oauth", { method: "POST", headers: { Origin: ORIGIN } }),
    noSecret,
  );
  assertEquals(r1.status, 503);

  const noGDrive = makeDeps({ GOOGLE_DRIVE_CLIENT_ID: "", GOOGLE_DRIVE_CLIENT_SECRET: "" });
  const r2 = await handlePortfolioOAuth(
    new Request("https://example.supabase.co/functions/v1/portfolio-oauth", {
      method: "POST",
      headers: { Origin: ORIGIN, Authorization: "Bearer jwt", "content-type": "application/json" },
      body: JSON.stringify({ provider: "google_drive", orgId: "shop-a" }),
    }),
    noGDrive,
  );
  assertEquals(r2.status, 503);
});

Deno.test("portfolio-oauth Step 1 rejects inactive organizations before issuing nonce", async () => {
  let nonceIssued = 0;
  const deps = makeDeps({}, {
    getOrgStatus: async () => "suspended",
    issueNonce: async () => {
      nonceIssued += 1;
      return { data: { status: "ok" }, error: null };
    },
  });

  const res = await handlePortfolioOAuth(
    new Request("https://example.supabase.co/functions/v1/portfolio-oauth", {
      method: "POST",
      headers: { Origin: ORIGIN, Authorization: "Bearer jwt", "content-type": "application/json" },
      body: JSON.stringify({ provider: "google_drive", orgId: "shop-a", redirectUrl: `${ORIGIN}/settings` }),
    }),
    deps,
  );
  assertEquals(res.status, 403);
  assertEquals(nonceIssued, 0);
});

Deno.test("portfolio-oauth Step 1 returns provider-scoped authUrl with clean OneDrive callback path", async () => {
  const deps = makeDeps();
  const res = await handlePortfolioOAuth(
    new Request("https://example.supabase.co/functions/v1/portfolio-oauth", {
      method: "POST",
      headers: { Origin: ORIGIN, Authorization: "Bearer jwt", "content-type": "application/json" },
      body: JSON.stringify({ provider: "onedrive", orgId: "shop-a", redirectUrl: `${ORIGIN}/settings` }),
    }),
    deps,
  );
  assertEquals(res.status, 200);
  const { authUrl } = await res.json();
  const parsed = new URL(authUrl);
  assertEquals(parsed.origin, "https://login.microsoftonline.com");
  assertEquals(parsed.searchParams.get("redirect_uri"), "https://example.supabase.co/functions/v1/portfolio-oauth/onedrive");
  assertEquals(buildCallbackUri("https://example.supabase.co", "google_drive"), "https://example.supabase.co/functions/v1/portfolio-oauth?provider=google_drive");
});

Deno.test("portfolio-oauth Step 2 blocks cross-provider state replay, re-verifies org status, and encrypts tokens", async () => {
  const googleState = await signOAuthState(
    { orgId: "shop-a", userId: "00000000-0000-4000-8000-0000000000aa", redirectUrl: `${ORIGIN}/settings`, nonce: "a1b2c3d4e5f60718293a4b5c6d7e8f90" },
    providerStateSecret(STATE_SECRET, "google_drive"),
    NOW_MS,
    600,
  );

  // Cross-provider replay: Google state sent to OneDrive path must fail before nonce consume or token exchange
  let consumed = 0;
  let fetched = 0;
  const replayDeps = makeDeps({}, {
    consumeNonce: async () => {
      consumed += 1;
      return { data: { status: "ok" }, error: null };
    },
    fetchFn: async () => {
      fetched += 1;
      return new Response("{}", { status: 200 });
    },
  });
  const replayRes = await handlePortfolioOAuth(
    new Request(`https://example.supabase.co/functions/v1/portfolio-oauth/onedrive?code=abc&state=${encodeURIComponent(googleState)}`),
    replayDeps,
  );
  assertEquals(replayRes.status, 400);
  assertEquals(consumed, 0);
  assertEquals(fetched, 0);

  // Inactive org on callback must fail with 403 before token exchange or save
  let saved = 0;
  const inactiveCbDeps = makeDeps({}, {
    getOrgStatus: async () => "pending_delete",
    saveProvider: async () => {
      saved += 1;
      return { data: { status: "ok" }, error: null };
    },
    fetchFn: async () => {
      fetched += 1;
      return new Response("{}", { status: 200 });
    },
  });
  const inactiveCbRes = await handlePortfolioOAuth(
    new Request(`https://example.supabase.co/functions/v1/portfolio-oauth?provider=google_drive&code=abc&state=${encodeURIComponent(googleState)}`),
    inactiveCbDeps,
  );
  assertEquals(inactiveCbRes.status, 403);
  assertEquals(saved, 0);
  assertEquals(fetched, 0);

  // Active callback exchanges code, encrypts refresh token with GCM, persists, and redirects safely
  let capturedEncrypted = "";
  const okDeps = makeDeps({}, {
    saveProvider: async (params) => {
      capturedEncrypted = params.p_encrypted_config;
      return { data: { status: "ok" }, error: null };
    },
    fetchFn: async (input) => {
      const target = String(input);
      if (target.includes("oauth2.googleapis.com/token")) {
        return new Response(JSON.stringify({ access_token: "at-1", refresh_token: "rt-secret" }), { status: 200 });
      }
      return new Response(JSON.stringify({ email: "studio@example.com" }), { status: 200 });
    },
  });
  const okRes = await handlePortfolioOAuth(
    new Request(`https://example.supabase.co/functions/v1/portfolio-oauth?provider=google_drive&code=abc&state=${encodeURIComponent(googleState)}`),
    okDeps,
  );
  assertEquals(okRes.status, 302);
  assertStringIncludes(okRes.headers.get("Location") ?? "", "portfolio=connected&provider=google_drive");
  const decrypted = JSON.parse(await decryptSecretGcm(capturedEncrypted, ENC_KEY, KEY_LABEL));
  assertEquals(decrypted.kind, "google_drive");
  assertEquals(decrypted.refreshToken, "rt-secret");
  assertEquals(decrypted.accountEmail, "studio@example.com");
});
