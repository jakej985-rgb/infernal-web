import { assertEquals, assertStringIncludes } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import { handleReportCrash } from "./handler.ts";

const ALLOWED_ORIGIN = "https://infernal-web-git-nightly-m3tal-creates.vercel.app";
const ENV = (name: string) => (name === "ALLOWED_ORIGINS" ? ALLOWED_ORIGIN : undefined);

function makeAdmin(opts: {
  storeError?: { code?: string; message: string } | null;
  rpcData?: Record<string, unknown>;
  authUser?: { id: string; email?: string } | null;
  profileEmail?: string | null;
  capturedRpc?: Array<Record<string, unknown>>;
} = {}) {
  return {
    auth: {
      getUser: () =>
        Promise.resolve({
          data: { user: opts.authUser ?? null },
          error: opts.authUser ? null : new Error("invalid"),
        }),
    },
    from: () => ({
      select: () => ({
        eq: () => ({
          maybeSingle: () =>
            Promise.resolve({
              data: opts.profileEmail ? { email: opts.profileEmail } : null,
              error: null,
            }),
        }),
      }),
    }),
    rpc: (_fn: string, params: Record<string, unknown>) => {
      if (opts.capturedRpc) opts.capturedRpc.push(params);
      return Promise.resolve({
        data: opts.storeError ? null : (opts.rpcData ?? { status: "stored", id: "crash-1" }),
        error: opts.storeError ?? null,
      });
    },
  };
}

Deno.test("report-crash enforces CORS allowlist, allows missing Origin, and rejects GET", async () => {
  const evil = await handleReportCrash(
    new Request("https://fn.test/", { method: "OPTIONS", headers: { Origin: "https://evil.example" } }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(evil.status, 403);
  assertEquals(evil.headers.get("Access-Control-Allow-Origin"), null);

  const ok = await handleReportCrash(
    new Request("https://fn.test/", { method: "OPTIONS", headers: { Origin: ALLOWED_ORIGIN } }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(ok.status, 200);
  assertEquals(ok.headers.get("Access-Control-Allow-Origin"), ALLOWED_ORIGIN);

  const missingOrigin = await handleReportCrash(
    new Request("https://fn.test/", { method: "POST", body: JSON.stringify({ errorMessage: "boom" }) }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(missingOrigin.status, 200);
  assertEquals(missingOrigin.headers.get("Access-Control-Allow-Origin"), null);

  const getRes = await handleReportCrash(
    new Request("https://fn.test/", { method: "GET" }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(getRes.status, 405);
});

Deno.test("report-crash rejects invalid JSON/schema and sanitizes DB errors", async () => {
  const badJson = await handleReportCrash(
    new Request("https://fn.test/", { method: "POST", body: "{bad" }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(badJson.status, 400);

  const emptyMsg = await handleReportCrash(
    new Request("https://fn.test/", { method: "POST", body: JSON.stringify({ errorMessage: "   " }) }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(emptyMsg.status, 400);

  const leak = await handleReportCrash(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Origin: ALLOWED_ORIGIN },
      body: JSON.stringify({ errorMessage: "app boom" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ storeError: { code: "XX000", message: "SECRET_INTERNAL_CRASH_DB_LEAK" } }) },
  );
  assertEquals(leak.status, 500);
  assertEquals(leak.headers.get("Access-Control-Allow-Origin"), ALLOWED_ORIGIN);
  const text = await leak.text();
  assertEquals(text.includes("SECRET_INTERNAL_CRASH_DB_LEAK"), false);
  assertStringIncludes(text, "store_failed");
});

Deno.test("report-crash enforces size limits, redacts before storage/dedupe, and preserves duplicate/429/auth parity", async () => {
  const tooLongMsg = await handleReportCrash(
    new Request("https://fn.test/", { method: "POST", body: JSON.stringify({ errorMessage: "x".repeat(4001) }) }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(tooLongMsg.status, 413);

  const tooLongStack = await handleReportCrash(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ errorMessage: "ok", stackTrace: "s".repeat(20001) }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(tooLongStack.status, 413);

  const captured: Array<Record<string, unknown>> = [];
  let waitUntilCalls = 0;
  const r1 = await handleReportCrash(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer valid-tok", "cf-connecting-ip": "203.0.113.5" },
      body: JSON.stringify({
        errorMessage: "Failed https://acct.r2.cloudflarestorage.com/obj?X-Amz-Signature=SIG1",
        stackTrace: "Bearer SUPERSECRETJWTTOKEN",
        route: "/reset-password?token=TOK1",
        appVersion: "1.2.3",
        platform: "web",
      }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () =>
        makeAdmin({
          authUser: { id: "u-99", email: "auth@example.invalid" },
          profileEmail: "profile@example.invalid",
          capturedRpc: captured,
        }),
      waitUntil: (p) => {
        waitUntilCalls++;
        void p;
      },
    },
  );
  assertEquals(r1.status, 200);
  assertEquals(waitUntilCalls, 1);
  assertEquals(captured[0].p_user_id, "u-99");
  assertEquals(captured[0].p_user_email, "profile@example.invalid");
  assertEquals(String(captured[0].p_error_message).includes("SIG1"), false);
  assertEquals(String(captured[0].p_stack_trace).includes("SUPERSECRETJWTTOKEN"), false);
  assertEquals(String(captured[0].p_route).includes("TOK1"), false);

  // Same underlying crash differing only in ephemeral signature deduplicates identically.
  await handleReportCrash(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer valid-tok", "cf-connecting-ip": "203.0.113.5" },
      body: JSON.stringify({
        errorMessage: "Failed https://acct.r2.cloudflarestorage.com/obj?X-Amz-Signature=SIG2",
        stackTrace: "Bearer ANOTHERSECRETTOKEN",
        route: "/reset-password?token=TOK2",
      }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () =>
        makeAdmin({
          authUser: { id: "u-99", email: "auth@example.invalid" },
          profileEmail: "profile@example.invalid",
          capturedRpc: captured,
        }),
    },
  );
  assertEquals(captured[0].p_dedupe_key, captured[1].p_dedupe_key);

  // Stale/invalid auth token falls back to anonymous IP-hashed report.
  await handleReportCrash(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer stale-tok", "x-forwarded-for": "198.51.100.7, 10.0.0.1" },
      body: JSON.stringify({ errorMessage: "anon crash" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ authUser: null, capturedRpc: captured }) },
  );
  assertEquals(captured[2].p_user_id, null);
  assertEquals(captured[2].p_user_email, null);

  const dup = await handleReportCrash(
    new Request("https://fn.test/", { method: "POST", body: JSON.stringify({ errorMessage: "dup" }) }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ rpcData: { status: "duplicate", id: "c-dup" } }) },
  );
  assertEquals(dup.status, 200);
  assertEquals(await dup.json(), { success: true, id: "c-dup", duplicate: true });

  const rl = await handleReportCrash(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Origin: ALLOWED_ORIGIN },
      body: JSON.stringify({ errorMessage: "spam" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ rpcData: { status: "rate_limited", retry_after_seconds: 42 } }) },
  );
  assertEquals(rl.status, 429);
  assertEquals(rl.headers.get("Retry-After"), "42");
  assertEquals(rl.headers.get("Access-Control-Allow-Origin"), ALLOWED_ORIGIN);
  assertEquals((await rl.json()).retryAfterSeconds, 42);

  const unexpected = await handleReportCrash(
    new Request("https://fn.test/", { method: "POST", body: JSON.stringify({ errorMessage: "weird" }) }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ rpcData: { status: "weird_status" } }) },
  );
  assertEquals(unexpected.status, 500);
  assertStringIncludes(await unexpected.text(), "store_failed");
});
