import { assertEquals, assertStringIncludes } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import { handleShopUserAuthHelp } from "./handler.ts";

const ALLOWED_ORIGIN = "https://infernal-web-git-nightly-m3tal-creates.vercel.app";
const LOCAL_ORIGIN = "http://localhost:3000";
const TARGET_ID = "11111111-1111-4111-8111-111111111111";
const ENV = (name: string) => {
  if (name === "ALLOWED_ORIGINS") return `${ALLOWED_ORIGIN},${LOCAL_ORIGIN}`;
  if (name === "APP_URL") return ALLOWED_ORIGIN;
  return undefined;
};

function makeAdmin(opts: {
  callerUser?: { id: string } | null;
  callerProfile?: { role: string; is_deleted: boolean } | null;
  profileError?: { code: string; message: string } | null;
  targetProfile?: Record<string, unknown> | null;
  authTargetUser?: { id: string; email?: string | null } | null;
  resetError?: { code: string; message: string } | null;
  revokeError?: { code: string; message: string } | null;
  unlockError?: { code: string; message: string } | null;
  calls?: {
    resetRedirect?: string;
    revokedUserId?: string;
    unlocked?: { userId: string; ban_duration: string };
  };
} = {}) {
  return {
    auth: {
      getUser: () =>
        Promise.resolve({
          data: { user: opts.callerUser === undefined ? { id: "su-1" } : opts.callerUser },
          error: opts.callerUser === null ? new Error("bad jwt") : null,
        }),
      admin: {
        getUserById: () =>
          Promise.resolve({
            data: {
              user: opts.authTargetUser === undefined
                ? { id: TARGET_ID, email: "t@example.invalid" }
                : opts.authTargetUser,
            },
            error: opts.authTargetUser === null ? new Error("not found") : null,
          }),
        updateUserById: (userId: string, attrs: { ban_duration: string }) => {
          if (opts.calls) opts.calls.unlocked = { userId, ban_duration: attrs.ban_duration };
          return Promise.resolve({ error: opts.unlockError ?? null });
        },
      },
      resetPasswordForEmail: (_email: string, options?: { redirectTo?: string }) => {
        if (opts.calls) opts.calls.resetRedirect = options?.redirectTo;
        return Promise.resolve({ error: opts.resetError ?? null });
      },
    },
    from: (table: string) => ({
      select: () => ({
        eq: (_col: string, val: string) => ({
          maybeSingle: () => {
            if (table === "users" && val === "su-1") {
              return Promise.resolve({
                data: opts.callerProfile === undefined
                  ? { role: "su", is_deleted: false }
                  : opts.callerProfile,
                error: opts.profileError ?? null,
              });
            }
            return Promise.resolve({
              data: opts.targetProfile === undefined
                ? { id: val, email: "t@example.invalid", org_id: "shop-a", role: "artist", is_deleted: false }
                : opts.targetProfile,
              error: null,
            });
          },
        }),
      }),
    }),
    rpc: (_fn: string, args: { p_user_id: string }) => {
      if (opts.calls) opts.calls.revokedUserId = args.p_user_id;
      return Promise.resolve({ data: opts.revokeError ? null : 2, error: opts.revokeError ?? null });
    },
  };
}

Deno.test("shop-user-auth-help enforces CORS allowlist (evil 403, allowed exact, missing allowed)", async () => {
  const evilOpt = await handleShopUserAuthHelp(
    new Request("https://fn.test/", { method: "OPTIONS", headers: { Origin: "https://evil.example" } }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(evilOpt.status, 403);
  assertEquals(evilOpt.headers.get("Access-Control-Allow-Origin"), null);

  const okOpt = await handleShopUserAuthHelp(
    new Request("https://fn.test/", { method: "OPTIONS", headers: { Origin: ALLOWED_ORIGIN } }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(okOpt.status, 200);
  assertEquals(okOpt.headers.get("Access-Control-Allow-Origin"), ALLOWED_ORIGIN);
  assertEquals(okOpt.headers.get("Vary"), "Origin");

  const getRes = await handleShopUserAuthHelp(
    new Request("https://fn.test/", { method: "GET" }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(getRes.status, 405);
  assertEquals(getRes.headers.get("Access-Control-Allow-Origin"), null);
});

Deno.test("shop-user-auth-help enforces auth, su role, valid JSON/schema, and sanitizes internal errors", async () => {
  const noAuth = await handleShopUserAuthHelp(
    new Request("https://fn.test/", { method: "POST", body: "{}" }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(noAuth.status, 401);

  const nonSu = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok", Origin: LOCAL_ORIGIN },
      body: JSON.stringify({ userId: TARGET_ID, action: "unlock-sign-in" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ callerProfile: { role: "admin", is_deleted: false } }) },
  );
  assertEquals(nonSu.status, 403);
  assertEquals(nonSu.headers.get("Access-Control-Allow-Origin"), LOCAL_ORIGIN);

  const deletedSu = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ userId: TARGET_ID, action: "unlock-sign-in" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ callerProfile: { role: "su", is_deleted: true } }) },
  );
  assertEquals(deletedSu.status, 403);

  const badJson = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: "{bad",
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(badJson.status, 400);

  const dbLeak = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ userId: TARGET_ID, action: "reset-password" }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () =>
        makeAdmin({
          resetError: { code: "E_SMTP", message: "SECRET_SMTP_HOST_PASSWORD_LEAK" },
        }),
    },
  );
  assertEquals(dbLeak.status, 500);
  const body = await dbLeak.text();
  assertEquals(body.includes("SECRET_SMTP_HOST_PASSWORD_LEAK"), false);
  assertStringIncludes(body, "reset_email_failed");
});

Deno.test("shop-user-auth-help preserves action parity, target guards, and redirect allowlisting", async () => {
  const noAppUrlEnv = (name: string) =>
    name === "ALLOWED_ORIGINS" ? `${ALLOWED_ORIGIN},${LOCAL_ORIGIN}` : undefined;

  const resetCalls: { resetRedirect?: string } = {};
  const resetOk = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok", Origin: ALLOWED_ORIGIN },
      body: JSON.stringify({ userId: TARGET_ID, action: "reset-password" }),
    }),
    { getEnv: noAppUrlEnv, createAdminClient: () => makeAdmin({ calls: resetCalls }) },
  );
  assertEquals(resetOk.status, 200);
  assertEquals(await resetOk.json(), { success: true, action: "reset-password" });
  assertEquals(resetCalls.resetRedirect, `${ALLOWED_ORIGIN}/reset-password`);

  const resetNoOriginCalls: { resetRedirect?: string } = {};
  const resetNoOrigin = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ userId: TARGET_ID, action: "reset-password" }),
    }),
    { getEnv: noAppUrlEnv, createAdminClient: () => makeAdmin({ calls: resetNoOriginCalls }) },
  );
  assertEquals(resetNoOrigin.status, 200);
  assertEquals(resetNoOriginCalls.resetRedirect, undefined);

  const revokeCalls: { revokedUserId?: string } = {};
  const signOutOk = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ userId: TARGET_ID, action: "sign-out-everywhere" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ calls: revokeCalls }) },
  );
  assertEquals(signOutOk.status, 200);
  assertEquals(await signOutOk.json(), { success: true, action: "sign-out-everywhere", revoked: 2 });
  assertEquals(revokeCalls.revokedUserId, TARGET_ID);

  const unlockCalls: { unlocked?: { userId: string; ban_duration: string } } = {};
  const unlockOk = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ userId: TARGET_ID, action: "unlock-sign-in" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ calls: unlockCalls }) },
  );
  assertEquals(unlockOk.status, 200);
  assertEquals(await unlockOk.json(), { success: true, action: "unlock-sign-in" });
  assertEquals(unlockCalls.unlocked, { userId: TARGET_ID, ban_duration: "none" });

  // Target validation guards match HEAD behavior.
  const badUuid = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ userId: "not-a-uuid", action: "unlock-sign-in" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(badUuid.status, 400);

  const badAction = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ userId: TARGET_ID, action: "delete-user" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(badAction.status, 400);

  const missingTarget = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ userId: TARGET_ID, action: "unlock-sign-in" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ targetProfile: null }) },
  );
  assertEquals(missingTarget.status, 404);

  const nonShopTarget = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ userId: TARGET_ID, action: "unlock-sign-in" }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () =>
        makeAdmin({ targetProfile: { id: TARGET_ID, email: "x@example.invalid", org_id: null, role: "artist" } }),
    },
  );
  assertEquals(nonShopTarget.status, 400);

  const suTarget = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ userId: TARGET_ID, action: "unlock-sign-in" }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () =>
        makeAdmin({ targetProfile: { id: TARGET_ID, email: "x@example.invalid", org_id: "shop-a", role: "su" } }),
    },
  );
  assertEquals(suTarget.status, 403);

  const missingAuthUser = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ userId: TARGET_ID, action: "unlock-sign-in" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ authTargetUser: null }) },
  );
  assertEquals(missingAuthUser.status, 404);

  const noEmail = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ userId: TARGET_ID, action: "reset-password" }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () =>
        makeAdmin({
          targetProfile: { id: TARGET_ID, email: "", org_id: "shop-a", role: "artist" },
          authTargetUser: { id: TARGET_ID, email: "" },
        }),
    },
  );
  assertEquals(noEmail.status, 400);

  const revokeFail = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ userId: TARGET_ID, action: "sign-out-everywhere" }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () => makeAdmin({ revokeError: { code: "XX000", message: "SECRET_RPC_LEAK" } }),
    },
  );
  assertEquals(revokeFail.status, 500);
  const revokeText = await revokeFail.text();
  assertEquals(revokeText.includes("SECRET_RPC_LEAK"), false);
  assertStringIncludes(revokeText, "revoke_sessions_failed");

  const unlockFail = await handleShopUserAuthHelp(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Authorization: "Bearer tok" },
      body: JSON.stringify({ userId: TARGET_ID, action: "unlock-sign-in" }),
    }),
    {
      getEnv: ENV,
      createAdminClient: () => makeAdmin({ unlockError: { code: "AUTH", message: "SECRET_UNLOCK_LEAK" } }),
    },
  );
  assertEquals(unlockFail.status, 500);
  const unlockText = await unlockFail.text();
  assertEquals(unlockText.includes("SECRET_UNLOCK_LEAK"), false);
  assertStringIncludes(unlockText, "unlock_failed");
});
