import { assertEquals, assertStringIncludes } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import { handleSubmitShopRequest } from "./handler.ts";

const ALLOWED_ORIGIN = "https://infernal-web-git-nightly-m3tal-creates.vercel.app";
const ENV = (name: string) => (name === "ALLOWED_ORIGINS" ? ALLOWED_ORIGIN : undefined);

function makeAdmin(opts: {
  orgError?: { code?: string; message: string } | null;
  existingOrg?: { id: string } | null;
  insertError?: { code?: string; message: string } | null;
  capturedInsert?: Record<string, unknown>[];
} = {}) {
  return {
    from: () => ({
      select: () => ({
        eq: () => ({
          maybeSingle: () =>
            Promise.resolve({ data: opts.existingOrg ?? null, error: opts.orgError ?? null }),
        }),
      }),
      insert: (row: Record<string, unknown>) => {
        if (opts.capturedInsert) opts.capturedInsert.push(row);
        return Promise.resolve({ error: opts.insertError ?? null });
      },
    }),
  };
}

Deno.test("submit-shop-request enforces CORS allowlist, methods, and missing Origin", async () => {
  const evil = await handleSubmitShopRequest(
    new Request("https://fn.test/", { method: "OPTIONS", headers: { Origin: "https://evil.example" } }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(evil.status, 403);
  assertEquals(evil.headers.get("Access-Control-Allow-Origin"), null);

  const ok = await handleSubmitShopRequest(
    new Request("https://fn.test/", { method: "OPTIONS", headers: { Origin: ALLOWED_ORIGIN } }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(ok.status, 200);
  assertEquals(ok.headers.get("Access-Control-Allow-Origin"), ALLOWED_ORIGIN);

  const getRes = await handleSubmitShopRequest(
    new Request("https://fn.test/", { method: "GET" }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(getRes.status, 405);
});

Deno.test("submit-shop-request rejects invalid JSON/schema and sanitizes DB errors", async () => {
  const badJson = await handleSubmitShopRequest(
    new Request("https://fn.test/", { method: "POST", body: "{bad" }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(badJson.status, 400);

  const badSchema = await handleSubmitShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ email: "not-an-email", shopName: "A", shopId: "a", displayName: "A" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(badSchema.status, 400);

  const leak = await handleSubmitShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Origin: ALLOWED_ORIGIN },
      body: JSON.stringify({
        email: "owner@example.invalid",
        shopName: "Test Shop",
        shopId: "test-shop-1",
        displayName: "Owner",
      }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ orgError: { code: "08006", message: "SECRET_DB_CONN_LEAK" } }) },
  );
  assertEquals(leak.status, 500);
  assertEquals(leak.headers.get("Access-Control-Allow-Origin"), ALLOWED_ORIGIN);
  const text = await leak.text();
  assertEquals(text.includes("SECRET_DB_CONN_LEAK"), false);
  assertStringIncludes(text, "internal_error");
});

Deno.test("submit-shop-request preserves field limits, normalization, 409 conflicts, and happy path", async () => {
  const captured: Record<string, unknown>[] = [];
  const ok = await handleSubmitShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      headers: { Origin: ALLOWED_ORIGIN },
      body: JSON.stringify({
        email: "  Owner@Example.INVALID ",
        shopName: "  Test Shop  ",
        shopId: "  TEST-SHOP-1 ",
        displayName: "  Owner Name ",
      }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ capturedInsert: captured }) },
  );
  assertEquals(ok.status, 200);
  const okBody = await ok.json();
  assertEquals(okBody.success, true);
  assertEquals(typeof okBody.requestId, "string");
  assertEquals(captured.length, 1);
  assertEquals(captured[0].email, "owner@example.invalid");
  assertEquals(captured[0].shop_id, "test-shop-1");
  assertEquals(captured[0].shop_name, "Test Shop");
  assertEquals(captured[0].display_name, "Owner Name");
  assertEquals(captured[0].status, "pending");

  const badShopId = await handleSubmitShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ email: "a@b.invalid", shopName: "A", shopId: "bad_underscore", displayName: "A" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(badShopId.status, 400);

  const longName = await handleSubmitShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ email: "a@b.invalid", shopName: "A".repeat(121), shopId: "shop-a", displayName: "A" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin() },
  );
  assertEquals(longName.status, 400);

  const orgTaken = await handleSubmitShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ email: "a@b.invalid", shopName: "A", shopId: "shop-a", displayName: "A" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ existingOrg: { id: "shop-a" } }) },
  );
  assertEquals(orgTaken.status, 409);

  const dupReq = await handleSubmitShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ email: "a@b.invalid", shopName: "A", shopId: "shop-a", displayName: "A" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ insertError: { code: "23505", message: "dup" } }) },
  );
  assertEquals(dupReq.status, 409);
  assertStringIncludes(await dupReq.text(), "duplicate_request");

  const insertFail = await handleSubmitShopRequest(
    new Request("https://fn.test/", {
      method: "POST",
      body: JSON.stringify({ email: "a@b.invalid", shopName: "A", shopId: "shop-a", displayName: "A" }),
    }),
    { getEnv: ENV, createAdminClient: () => makeAdmin({ insertError: { code: "XX000", message: "SECRET_INSERT" } }) },
  );
  assertEquals(insertFail.status, 500);
  assertEquals((await insertFail.text()).includes("SECRET_INSERT"), false);
});
