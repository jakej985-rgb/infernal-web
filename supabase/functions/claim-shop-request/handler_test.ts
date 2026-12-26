import { assertEquals, assertStringIncludes } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import { handleClaimShopRequest } from "./handler.ts";

const ALLOWED_ORIGIN = "https://infernal-web-git-nightly-m3tal-creates.vercel.app";
const ENV = (name: string) => (name === "ALLOWED_ORIGINS" ? ALLOWED_ORIGIN : undefined);

function makeApprovedRow(overrides: Record<string, unknown> = {}) {
  return {
    id: "req-1",
    email: "Owner@Example.INVALID",
    shop_name: "Test Shop",
    shop_id: "test-shop-1",
    display_name: "Shop Owner",
    status: "approved",
    invite_token: "tok-valid",
    approved_at: new Date().toISOString(),
    requested_at: new Date().toISOString(),
    ...overrides,
  };
}

function makeAdmin(opts: {
  requestRow?: Record<string, unknown> | null;
  reqError?: { code?: string; message: string } | null;
  lockedRows?: Array<{ id: string }>;
  existingOrg?: { id: string } | null;
  maxActiveShops?: number | null;
  activeShopCount?: number;
  authError?: { message: string } | null;
  insertErrorTable?: "organizations" | "settings" | "users";
  events?: string[];
} = {}) {
  const events = opts.events ?? [];
  return {
    auth: {
      admin: {
        createUser: () => {
          events.push("auth.createUser");
          return Promise.resolve({
            data: { user: opts.authError ? null : { id: "new-owner-1" } },
            error: opts.authError ?? null,
          });
        },
        deleteUser: (id: string) => {
          events.push(`auth.deleteUser:${id}`);
          return Promise.resolve({ error: null });
        },
      },
    },
    from: (table: string) => ({
      select: (_cols: string, selOpts?: { head?: boolean }) => {
        if (selOpts?.head && table === "organizations") {
          return Promise.resolve({ count: opts.activeShopCount ?? 0, error: null });
        }
        return {
          eq: () => ({
            maybeSingle: () => {
              if (table === "requests") {
                return Promise.resolve({
                  data: opts.requestRow === undefined ? null : opts.requestRow,
                  error: opts.reqError ?? null,
                });
              }
              if (table === "organizations") {
                return Promise.resolve({ data: opts.existingOrg ?? null, error: null });
              }
              if (table === "platform_settings") {
                return Promise.resolve({
                  data: opts.maxActiveShops === undefined ? null : { max_active_shops: opts.maxActiveShops },
                  error: null,
                });
              }
              return Promise.resolve({ data: null, error: null });
            },
          }),
        };
      },
      update: (patch: Record<string, unknown>) => {
        if (table === "requests" && patch.status === "approved") {
          events.push("requests.releaseClaim");
          return { eq: () => Promise.resolve({ error: null }) };
        }
        events.push("requests.lockClaim");
        return {
          eq: () => ({
            eq: () => ({
              eq: () => ({
                select: () =>
                  Promise.resolve({
                    data: opts.lockedRows === undefined ? [{ id: "req-1" }] : opts.lockedRows,
                    error: null,
                  }),
              }),
            }),
          }),
        };
      },
      insert: (row: Record<string, unknown>) => {
        events.push(`${table}.insert:${String(row.role ?? row.id ?? row.org_id ?? "")}`);
        if (opts.insertErrorTable === table) {
          return Promise.resolve({ error: { code: "23505", message: "SECRET_SETUP_SQL" } });
        }
        return Promise.resolve({ error: null });
      },
      delete: () => ({
        eq: () => {
          events.push(`${table}.delete`);
          return Promise.resolve({ error: null });
        },
      }),
    }),
  };
}

Deno.test("claim-shop-request enforces CORS allowlist, methods, and missing Origin", async () => {
  const evil = await handleClaimShopRequest(
    new Request("https://fn.test/", { method: "OPTIONS", headers: { Origin: "https://evil.example" } }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(evil.status, 403);
  assertEquals(evil.headers.get("Access-Control-Allow-Origin"), null);

  const ok = await handleClaimShopRequest(
    new Request("https://fn.test/", { method: "OPTIONS", headers: { Origin: ALLOWED_ORIGIN } }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(ok.status, 200);
  assertEquals(ok.headers.get("Access-Control-Allow-Origin"), ALLOWED_ORIGIN);

  const getRes = await handleClaimShopRequest(
    new Request("https://fn.test/", { method: "GET" }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(getRes.status, 405);
});

Deno.test("claim-shop-request rejects malformed JSON, missing fields, and sanitizes DB errors", async () => {
  const badJson = await handleClaimShopRequest(
    new Request("https://fn.test/", { method: "POST", body: "{bad" }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(badJson.status, 400);
  assertEquals(badJson.headers.get("Access-Control-Allow-Origin"), null);

  const missing = await handleClaimShopRequest(
    new Request("https://fn.test/", { method: "POST", body: JSON.stringify({ action: "lookup" }) }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(missing.status, 400);

  const dbLeak = await handleClaimShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Origin: ALLOWED_ORIGIN },
      body: JSON.stringify({ action: "lookup", requestId: "r-1", inviteToken: "t-1" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ reqError: { code: "42P01", message: "SECRET_SQL_TABLE_LEAK" } }) },
  );
  assertEquals(dbLeak.status, 500);
  assertEquals(dbLeak.headers.get("Access-Control-Allow-Origin"), ALLOWED_ORIGIN);
  const text = await dbLeak.text();
  assertEquals(text.includes("SECRET_SQL_TABLE_LEAK"), false);
  assertStringIncludes(text, "internal_error");
});

Deno.test("claim-shop-request preserves lookup schema, TTL expiry, state checks, and atomic claim rollback", async () => {
  const wrongToken = await handleClaimShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ action: "lookup", requestId: "req-1", inviteToken: "wrong" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ requestRow: makeApprovedRow() }) },
  );
  assertEquals(wrongToken.status, 404);

  const lookupOk = await handleClaimShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ action: "lookup", requestId: "req-1", inviteToken: "tok-valid" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ requestRow: makeApprovedRow() }) },
  );
  assertEquals(lookupOk.status, 200);
  const lookupBody = await lookupOk.json();
  assertEquals(lookupBody.status, "approved");
  assertEquals(lookupBody.expired, false);
  assertEquals(lookupBody.shopId, "test-shop-1");
  assertEquals(lookupBody.shopName, "Test Shop");
  assertEquals(lookupBody.displayName, "Shop Owner");

  const expiredDate = new Date(Date.now() - 8 * 24 * 60 * 60 * 1000).toISOString();
  const lookupExpired = await handleClaimShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ action: "lookup", requestId: "req-1", inviteToken: "tok-valid" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ requestRow: makeApprovedRow({ approved_at: expiredDate }) }) },
  );
  assertEquals((await lookupExpired.json()).status, "expired");

  const claimExpired = await handleClaimShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ action: "claim", requestId: "req-1", inviteToken: "tok-valid", password: "StrongPassword123!" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ requestRow: makeApprovedRow({ approved_at: expiredDate }) }) },
  );
  assertEquals(claimExpired.status, 410);

  const claimed = await handleClaimShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ action: "claim", requestId: "req-1", inviteToken: "tok-valid", password: "StrongPassword123!" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ requestRow: makeApprovedRow({ status: "claimed" }) }) },
  );
  assertEquals(claimed.status, 409);

  const pending = await handleClaimShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ action: "claim", requestId: "req-1", inviteToken: "tok-valid", password: "StrongPassword123!" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ requestRow: makeApprovedRow({ status: "pending" }) }) },
  );
  assertEquals(pending.status, 400);

  const conflict = await handleClaimShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ action: "claim", requestId: "req-1", inviteToken: "tok-valid", password: "StrongPassword123!" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ requestRow: makeApprovedRow(), lockedRows: [] }) },
  );
  assertEquals(conflict.status, 409);

  const orgTakenEvents: string[] = [];
  const orgTaken = await handleClaimShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ action: "claim", requestId: "req-1", inviteToken: "tok-valid", password: "StrongPassword123!" }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () => makeAdmin({ requestRow: makeApprovedRow(), existingOrg: { id: "test-shop-1" }, events: orgTakenEvents }),
    },
  );
  assertEquals(orgTaken.status, 409);
  assertEquals(orgTakenEvents.includes("requests.releaseClaim"), true);

  const limitEvents: string[] = [];
  const limitHit = await handleClaimShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ action: "claim", requestId: "req-1", inviteToken: "tok-valid", password: "StrongPassword123!" }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () =>
        makeAdmin({ requestRow: makeApprovedRow(), maxActiveShops: 2, activeShopCount: 2, events: limitEvents }),
    },
  );
  assertEquals(limitHit.status, 409);
  assertEquals(limitEvents.includes("requests.releaseClaim"), true);

  const dupAuthEvents: string[] = [];
  const dupAuth = await handleClaimShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ action: "claim", requestId: "req-1", inviteToken: "tok-valid", password: "StrongPassword123!" }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () =>
        makeAdmin({ requestRow: makeApprovedRow(), authError: { message: "Email already registered SECRET_RAW" }, events: dupAuthEvents }),
    },
  );
  assertEquals(dupAuth.status, 409);
  assertEquals(dupAuthEvents.includes("requests.releaseClaim"), true);
  assertEquals((await dupAuth.text()).includes("SECRET_RAW"), false);

  const rollbackEvents: string[] = [];
  const setupFail = await handleClaimShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ action: "claim", requestId: "req-1", inviteToken: "tok-valid", password: "StrongPassword123!" }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () =>
        makeAdmin({ requestRow: makeApprovedRow(), insertErrorTable: "users", events: rollbackEvents }),
    },
  );
  assertEquals(setupFail.status, 500);
  const setupBody = await setupFail.text();
  assertEquals(setupBody.includes("SECRET_SETUP_SQL"), false);
  assertStringIncludes(setupBody, "setup_failed");
  assertEquals(rollbackEvents.includes("users.delete"), true);
  assertEquals(rollbackEvents.includes("settings.delete"), true);
  assertEquals(rollbackEvents.includes("organizations.delete"), true);
  assertEquals(rollbackEvents.includes("auth.deleteUser:new-owner-1"), true);
  assertEquals(rollbackEvents.includes("requests.releaseClaim"), true);

  const okEvents: string[] = [];
  const claimOk = await handleClaimShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Origin: ALLOWED_ORIGIN },
      body: JSON.stringify({ action: "claim", requestId: "req-1", inviteToken: "tok-valid", password: "StrongPassword123!" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ requestRow: makeApprovedRow(), events: okEvents }) },
  );
  assertEquals(claimOk.status, 200);
  assertEquals(await claimOk.json(), { success: true, email: "owner@example.invalid", userId: "new-owner-1" });
  assertEquals(okEvents.includes("users.insert:admin"), true);
});
