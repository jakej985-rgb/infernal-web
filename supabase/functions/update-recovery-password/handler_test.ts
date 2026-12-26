import { assertEquals, assertStringIncludes } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import { handleUpdateRecoveryPassword } from "./handler.ts";

const ALLOWED_ORIGIN = "https://infernal-web-git-nightly-m3tal-creates.vercel.app";
const ENV = (name: string) => (name === "ALLOWED_ORIGINS" ? ALLOWED_ORIGIN : undefined);

function makeAdmin(
  updateError: { code?: string; message: string } | null = null,
  validUser = true,
  calls?: { updatedUserId?: string; password?: string },
) {
  return {
    auth: {
      getUser: () =>
        Promise.resolve({
          data: { user: validUser ? { id: "u-1" } : null },
          error: validUser ? null : new Error("expired"),
        }),
      admin: {
        updateUserById: (userId: string, attrs: { password: string }) => {
          if (calls) {
            calls.updatedUserId = userId;
            calls.password = attrs.password;
          }
          return Promise.resolve({ error: updateError });
        },
      },
    },
  };
}

Deno.test("update-recovery-password enforces CORS allowlist, methods, and no wildcard", async () => {
  const evil = await handleUpdateRecoveryPassword(
    new Request("https://fn.test/", { method: "OPTIONS", headers: { Origin: "https://evil.example" } }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(evil.status, 403);
  assertEquals(evil.headers.get("Access-Control-Allow-Origin"), null);

  const ok = await handleUpdateRecoveryPassword(
    new Request("https://fn.test/", { method: "OPTIONS", headers: { Origin: ALLOWED_ORIGIN } }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(ok.status, 200);
  assertEquals(ok.headers.get("Access-Control-Allow-Origin"), ALLOWED_ORIGIN);

  const getRes = await handleUpdateRecoveryPassword(
    new Request("https://fn.test/", { method: "GET" }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(getRes.status, 405);
  assertEquals(getRes.headers.get("Access-Control-Allow-Origin"), null);
});

Deno.test("update-recovery-password rejects unauth, bad JSON, weak password, and sanitizes errors", async () => {
  const noAuth = await handleUpdateRecoveryPassword(
    new Request("https://fn.test/", { method: "POST", body: "{}" }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(noAuth.status, 401);

  const badJson = await handleUpdateRecoveryPassword(
    new Request("https://fn.test/", { method: "POST", headers: { Authorization: "Bearer tok" }, body: "bad" }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(badJson.status, 400);

  const arrayJson = await handleUpdateRecoveryPassword(
    new Request("https://fn.test/", { method: "POST", headers: { Authorization: "Bearer tok" }, body: "[]" }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(arrayJson.status, 400);
  assertStringIncludes(await arrayJson.text(), "invalid_json");

  const weak = await handleUpdateRecoveryPassword(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ password: "short" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(weak.status, 400);

  const leak = await handleUpdateRecoveryPassword(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ password: "StrongPassword123!" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ code: "db", message: "SECRET_INTERNAL_AUTH_TRACE" }) },
  );
  assertEquals(leak.status, 500);
  const text = await leak.text();
  assertEquals(text.includes("SECRET_INTERNAL_AUTH_TRACE"), false);
  assertStringIncludes(text, "password_update_failed");
});

Deno.test("update-recovery-password preserves happy path, invalid session 401, and password-error 400 mapping", async () => {
  const calls: { updatedUserId?: string; password?: string } = {};
  const ok = await handleUpdateRecoveryPassword(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok", Origin: ALLOWED_ORIGIN },
      body: JSON.stringify({ password: "StrongPassword123!" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin(null, true, calls) },
  );
  assertEquals(ok.status, 200);
  assertEquals(await ok.json(), { success: true });
  assertEquals(calls, { updatedUserId: "u-1", password: "StrongPassword123!" });

  const expired = await handleUpdateRecoveryPassword(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer expired-tok" },
      body: JSON.stringify({ password: "StrongPassword123!" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin(null, false) },
  );
  assertEquals(expired.status, 401);
  assertStringIncludes(await expired.text(), "invalid_recovery_session");

  const pwRejected = await handleUpdateRecoveryPassword(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ password: "StrongPassword123!" }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () => makeAdmin({ code: "weak_password", message: "Password leaked SECRET_RAW_DETAIL" }),
    },
  );
  assertEquals(pwRejected.status, 400);
  const body = await pwRejected.text();
  assertEquals(body.includes("SECRET_RAW_DETAIL"), false);
  assertStringIncludes(body, "invalid_password");
});
