import { assertEquals, assertRejects } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import {
  BrokerStorageProvider,
  createAuthorizedBrokerStorageProvider,
} from "./broker_provider.ts";
import type { AuthorizedTenantContext } from "./broker_provider.ts";
import { StorageProviderError } from "./provider.ts";

const NOW = new Date("2026-12-26T18:00:00.000Z");
const SECRET = "adapter-hmac-secret-do-not-use-in-prod-123456";
const UUID = "11111111-1111-4111-8111-111111111111";

function makeProvider(fetchImpl: typeof fetch, overrides: Record<string, unknown> = {}) {
  return new BrokerStorageProvider({
    brokerUrl: "https://broker.staging.example",
    keyId: "key-id-1",
    secret: SECRET,
    organizationId: "org-1",
    storageClass: "id_scan",
    bucketKey: "id_scan",
    fetchImpl,
    now: () => NOW,
    nonceGenerator: (() => {
      let i = 0;
      return () => `nonce-test-${String(++i).padStart(12, "0")}`;
    })(),
    ...overrides,
  });
}

function makeFactoryConfig(fetchImpl: typeof fetch) {
  return {
    brokerUrl: "https://broker.staging.example",
    keyId: "key-id-1",
    secret: SECRET,
    fetchImpl,
    now: () => NOW,
    nonceGenerator: (() => {
      let i = 0;
      return () => `nonce-fact-${String(++i).padStart(12, "0")}`;
    })(),
  };
}

const VALID_CTX: AuthorizedTenantContext = {
  authVerified: true,
  userId: "user-admin-1",
  organizationId: "org-a",
  membershipVerified: true,
  role: "admin",
  storageClass: "private_document",
  bucketKey: "private_document",
};

Deno.test("BrokerStorageProvider signs requests, validates URL expiry, and enforces allowlists/HTTPS", async () => {
  let threw = false;
  try {
    makeProvider(() => Promise.resolve(new Response("{}")), { brokerUrl: "http://broker.example" });
  } catch (err) {
    threw = err instanceof StorageProviderError && err.code === "broker_misconfigured";
  }
  assertEquals(threw, true);

  const seenHeaders: Headers[] = [];
  const p = makeProvider(async (_url, init) => {
    seenHeaders.push(new Headers(init?.headers));
    return Response.json({
      status: "ok",
      url: "https://broker.staging.example/v1/cap/put?t=tok.sig",
      expiresAt: new Date(NOW.getTime() + 180_000).toISOString(),
      requestId: "r-1",
    });
  }, { allowedOperations: ["presign_put", "head"] });

  const signed = await p.createUploadUrl(`staging/org-1/${UUID}`, "image/jpeg", 180, NOW, { contentLengthBytes: 512 });
  assertEquals(signed.url.startsWith("https://broker.staging.example/v1/cap/put"), true);
  assertEquals(seenHeaders[0].get("x-broker-key-id"), "key-id-1");
  assertEquals(typeof seenHeaders[0].get("x-broker-signature"), "string");

  await assertRejects(() => p.deleteObject(`o/org-1/${UUID}`), StorageProviderError, "not allowed");
  assertEquals(seenHeaders.length, 1);

  const expiredP = makeProvider(() =>
    Promise.resolve(
      Response.json({
        status: "ok",
        url: "https://broker.staging.example/v1/cap/get?t=expired",
        expiresAt: new Date(NOW.getTime() - 1000).toISOString(),
      }),
    )
  );
  await assertRejects(() => expiredP.createDownloadUrl(`o/org-1/${UUID}`, 60, NOW), StorageProviderError, "expired");
});

Deno.test("BrokerStorageProvider retries only idempotent reads, never falls back, and redacts leaked URLs", async () => {
  let headCalls = 0;
  const retryP = makeProvider(() => {
    headCalls++;
    if (headCalls === 1) return Promise.resolve(Response.json({ error: "busy", code: "unavailable" }, { status: 503 }));
    return Promise.resolve(
      Response.json({ status: "ok", head: { contentLength: 9, contentType: "image/jpeg", etag: '"e"', lastModified: null } }),
    );
  });
  const head = await retryP.headObject(`o/org-1/${UUID}`);
  assertEquals(head?.contentLength, 9);
  assertEquals(headCalls, 2);

  let putCalls = 0;
  const noRetryP = makeProvider(() => {
    putCalls++;
    return Promise.resolve(
      Response.json(
        { error: "down https://acct.r2.cloudflarestorage.com/k?X-Amz-Signature=LEAK", code: "audit_unavailable" },
        { status: 503 },
      ),
    );
  });
  const err = await assertRejects(
    () => noRetryP.createUploadUrl(`staging/org-1/${UUID}`, "image/jpeg", 180, NOW, { contentLengthBytes: 10 }),
    StorageProviderError,
  );
  assertEquals(putCalls, 1);
  assertEquals(err.status, 503);
  assertEquals(err.message.includes("LEAK"), false);

  const downP = makeProvider(() => Promise.reject(new TypeError("network down")));
  const netErr = await assertRejects(() => downP.copyObject(`staging/org-1/${UUID}`, `o/org-1/${UUID}`, { contentType: "image/jpeg" }), StorageProviderError);
  assertEquals(netErr.status, 503);
  assertEquals(netErr.code, "broker_unreachable");
});

Deno.test("B2.16 GAP 1: createAuthorizedBrokerStorageProvider enforces tenant/class isolation, immutability, and concurrency", async () => {
  const seen: Array<{ org: string; cls: string }> = [];
  const fetchImpl: typeof fetch = async (_url, init) => {
    const body = JSON.parse(String(init?.body ?? "{}"));
    seen.push({ org: body.organizationId, cls: body.storageClass });
    return Response.json({ status: "ok", head: { contentLength: 1, contentType: "image/jpeg", etag: '"e"', lastModified: null } });
  };
  const cfg = makeFactoryConfig(fetchImpl);

  // Valid org + class builds frozen adapter.
  const pA = createAuthorizedBrokerStorageProvider(VALID_CTX, cfg);
  assertEquals(Object.isFrozen(pA), true);
  assertEquals(pA.boundOrganizationId, "org-a");
  assertEquals(pA.boundStorageClass, "private_document");

  // Missing identity, unverified membership, platform su, invalid class, tenant/class overrides all fail closed.
  const expectErr = (fn: () => unknown, code: string) => {
    let caught: unknown;
    try {
      fn();
    } catch (e) {
      caught = e;
    }
    assertEquals(caught instanceof StorageProviderError && caught.code === code, true);
  };
  expectErr(() => createAuthorizedBrokerStorageProvider({ ...VALID_CTX, authVerified: false }, cfg), "unauthenticated_tenant_context");
  expectErr(() => createAuthorizedBrokerStorageProvider({ ...VALID_CTX, userId: "" }, cfg), "unauthenticated_tenant_context");
  expectErr(() => createAuthorizedBrokerStorageProvider({ ...VALID_CTX, membershipVerified: false }, cfg), "membership_not_verified");
  expectErr(() => createAuthorizedBrokerStorageProvider({ ...VALID_CTX, role: "su" }, cfg), "role_forbidden");
  expectErr(() => createAuthorizedBrokerStorageProvider({ ...VALID_CTX, storageClass: "public" as never }, cfg), "invalid_storage_class");
  expectErr(() => createAuthorizedBrokerStorageProvider({ ...VALID_CTX, requestedOrganizationId: "org-b" }, cfg), "tenant_mismatch");
  expectErr(() => createAuthorizedBrokerStorageProvider({ ...VALID_CTX, requestedStorageClass: "id_scan" }, cfg), "storage_class_mismatch");
  expectErr(() => pA.assertScope("org-b", "private_document"), "tenant_mismatch");
  expectErr(() => pA.assertScope("org-a", "id_scan"), "storage_class_mismatch");

  // Concurrent requests for two different orgs never leak context across adapters.
  const pB = createAuthorizedBrokerStorageProvider({ ...VALID_CTX, organizationId: "org-b", storageClass: "id_scan", bucketKey: "id_scan" }, cfg);
  await Promise.all([
    pA.headObject(`docs/org-a/${UUID}`),
    pB.headObject(`o/org-b/${UUID}`),
  ]);
  assertEquals(seen.length, 2);
  assertEquals(seen.some((s) => s.org === "org-a" && s.cls === "private_document"), true);
  assertEquals(seen.some((s) => s.org === "org-b" && s.cls === "id_scan"), true);

  // Prefix validation rejects empty/traversal prefixes client-side.
  await assertRejects(() => pA.listObjects("../org-b/"), StorageProviderError, "prefix");
});

Deno.test("B2.16 GAP 3: BrokerStorageProvider forwards valid copy metadata, omits absent fields, and rejects invalid metadata", async () => {
  const sentBodies: Array<Record<string, unknown>> = [];
  const p = makeProvider(async (_url, init) => {
    sentBodies.push(JSON.parse(String(init?.body ?? "{}")));
    return Response.json({ status: "ok", requestId: "cp-1" });
  });

  await p.copyObject(`staging/org-1/${UUID}`, `o/org-1/${UUID}`, {
    contentType: "image/jpeg",
    cacheControl: "no-store, private, max-age=0",
    contentDisposition: "attachment",
  });
  assertEquals(sentBodies[0].cacheControl, "no-store, private, max-age=0");
  assertEquals(sentBodies[0].contentDisposition, "attachment");

  await p.copyObject(`staging/org-1/${UUID}`, `o/org-1/${UUID}`, { contentType: "image/jpeg" });
  assertEquals("cacheControl" in sentBodies[1], false);
  assertEquals("contentDisposition" in sentBodies[1], false);

  await assertRejects(
    () => p.copyObject(`staging/org-1/${UUID}`, `o/org-1/${UUID}`, { contentType: "image/jpeg", cacheControl: "public, max-age=3600" }),
    StorageProviderError,
    "not permitted",
  );
  await assertRejects(
    () => p.copyObject(`staging/org-1/${UUID}`, `o/org-1/${UUID}`, { contentType: "image/jpeg", contentDisposition: "inline" }),
    StorageProviderError,
    "content-disposition",
  );
});
