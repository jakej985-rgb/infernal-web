import { assertEquals, assertStringIncludes } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import { handleCreatePlatformAdmin } from "./handler.ts";

const ALLOWED_ORIGIN = "https://infernal-web-git-nightly-m3tal-creates.vercel.app";
const ENV = (name: string) => (name === "ALLOWED_ORIGINS" ? ALLOWED_ORIGIN : undefined);

function makeAdmin(opts: {
  role?: string;
  isDeleted?: boolean;
  createError?: { code?: string; message: string } | null;
  insertError?: { code?: string; message: string } | null;
  calls?: {
    authCreate?: Record<string, unknown>;
    profileInsert?: Record<string, unknown>;
    deletedUserId?: string;
  };
} = {}) {
  return {
    auth: {
      getUser: () => Promise.resolve({ data: { user: { id: "su-1" } }, error: null }),
      admin: {
        createUser: (payload: Record<string, unknown>) => {
          if (opts.calls) opts.calls.authCreate = payload;
          return Promise.resolve({
            data: { user: opts.createError ? null : { id: "new-su-1" } },
            error: opts.createError ?? null,
          });
        },
        deleteUser: (id: string) => {
          if (opts.calls) opts.calls.deletedUserId = id;
          return Promise.resolve({ error: null });
        },
      },
    },
    from: () => ({
      select: () => ({
        eq: () => ({
          maybeSingle: () =>
            Promise.resolve({
              data: { role: opts.role ?? "su", is_deleted: opts.isDeleted ?? false },
              error: null,
            }),
        }),
      }),
      insert: (row: Record<string, unknown>) => {
        if (opts.calls) opts.calls.profileInsert = row;
        return Promise.resolve({ error: opts.insertError ?? null });
      },
    }),
  };
}

Deno.test("create-platform-admin enforces CORS allowlist, methods, and missing Origin", async () => {
  const evil = await handleCreatePlatformAdmin(
    new Request("https://fn.test/", { method: "OPTIONS", headers: { Origin: "https://evil.example" } }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(evil.status, 403);
  assertEquals(evil.headers.get("Access-Control-Allow-Origin"), null);

  const ok = await handleCreatePlatformAdmin(
    new Request("https://fn.test/", { method: "OPTIONS", headers: { Origin: ALLOWED_ORIGIN } }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(ok.status, 200);
  assertEquals(ok.headers.get("Access-Control-Allow-Origin"), ALLOWED_ORIGIN);

  const getRes = await handleCreatePlatformAdmin(
    new Request("https://fn.test/", { method: "GET" }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(getRes.status, 405);
});

Deno.test("create-platform-admin enforces su role, JSON schema, and sanitizes auth/db errors", async () => {
  const noAuth = await handleCreatePlatformAdmin(
    new Request("https://fn.test/", { method: "POST", body: "{}" }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(noAuth.status, 401);

  const forbidden = await handleCreatePlatformAdmin(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ email: "x@example.invalid", password: "StrongPassword123!" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ role: "admin" }) },
  );
  assertEquals(forbidden.status, 403);

  const deletedSu = await handleCreatePlatformAdmin(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ email: "x@example.invalid", password: "StrongPassword123!" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ role: "su", isDeleted: true }) },
  );
  assertEquals(deletedSu.status, 403);

  const badJson = await handleCreatePlatformAdmin(
    new Request("https://fn.test/", { method: "POST", headers: { Authorization: "Bearer tok" }, body: "{" }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(badJson.status, 400);

  const calls: { deletedUserId?: string } = {};
  const leak = await handleCreatePlatformAdmin(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ email: "x@example.invalid", password: "StrongPassword123!" }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () =>
        makeAdmin({
          insertError: { code: "23514", message: "SECRET_PG_CONSTRAINT_DETAIL" },
          calls,
        }),
    },
  );
  assertEquals(leak.status, 500);
  assertEquals(calls.deletedUserId, "new-su-1");
  const text = await leak.text();
  assertEquals(text.includes("SECRET_PG_CONSTRAINT_DETAIL"), false);
  assertStringIncludes(text, "profile_create_failed");
});

Deno.test("create-platform-admin preserves happy path, validation, and duplicate 409 parity", async () => {
  const calls: { authCreate?: Record<string, unknown>; profileInsert?: Record<string, unknown> } = {};
  const ok = await handleCreatePlatformAdmin(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok", Origin: ALLOWED_ORIGIN },
      body: JSON.stringify({ email: "  NewAdmin@Example.INVALID ", password: "StrongPassword123!" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ calls }) },
  );
  assertEquals(ok.status, 200);
  assertEquals(await ok.json(), {
    success: true,
    userId: "new-su-1",
    email: "newadmin@example.invalid",
    displayName: "newadmin",
  });
  assertEquals(calls.authCreate?.email_confirm, true);
  assertEquals(calls.profileInsert?.org_id, null);
  assertEquals(calls.profileInsert?.role, "su");
  assertEquals(calls.profileInsert?.hourly_rate, 0);
  assertEquals(calls.profileInsert?.is_deleted, false);

  const badEmail = await handleCreatePlatformAdmin(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ email: "bad", password: "StrongPassword123!" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(badEmail.status, 400);

  const weakPw = await handleCreatePlatformAdmin(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ email: "ok@example.invalid", password: "weak" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(weakPw.status, 400);

  const dup = await handleCreatePlatformAdmin(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ email: "dup@example.invalid", password: "StrongPassword123!" }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () => makeAdmin({ createError: { message: "User already registered SECRET_RAW" } }),
    },
  );
  assertEquals(dup.status, 409);
  const dupBody = await dup.text();
  assertEquals(dupBody.includes("SECRET_RAW"), false);
  assertStringIncludes(dupBody, "account_exists");

  const otherCreateFail = await handleCreatePlatformAdmin(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ email: "fail@example.invalid", password: "StrongPassword123!" }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () => makeAdmin({ createError: { message: "SECRET_CREATE_DETAIL" } }),
    },
  );
  assertEquals(otherCreateFail.status, 400);
  const failBody = await otherCreateFail.text();
  assertEquals(failBody.includes("SECRET_CREATE_DETAIL"), false);
  assertStringIncludes(failBody, "account_create_failed");
});
