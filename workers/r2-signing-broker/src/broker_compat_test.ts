import { assertEquals } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import {
  canonicalBrokerString,
  createR2CapabilityBroker,
  hmacSha256Hex,
  InMemoryNonceStore,
  InMemoryRateLimiter,
  sha256HexBytes,
  validateCallerServiceConfigs,
} from "./broker.ts";
import type { BrokerAuditEvent, CallerServiceConfig, R2BucketLike } from "./broker.ts";

const NOW = new Date("2026-12-26T18:00:00.000Z");
const UUID_1 = "11111111-1111-4111-8111-111111111111";
const UUID_2 = "22222222-2222-4222-8222-222222222222";
const CAP_SECRET = "cap-compat-secret-do-not-use-prod-123456";

const ID_KEY: CallerServiceConfig = {
  service: "id-scans",
  keyId: "key-compat-id",
  secret: "hmac-compat-secret-do-not-use-prod-12345",
  allowedStorageClasses: ["id_scan"],
  allowedOperations: ["presign_put", "presign_get", "head", "read_range", "copy", "delete", "list_prefix"],
};

const DOC_KEY: CallerServiceConfig = {
  service: "private-documents",
  keyId: "key-compat-doc",
  secret: "hmac-compat-doc-secret-do-not-use-123456",
  allowedStorageClasses: ["private_document"],
  allowedOperations: ["presign_put", "presign_get", "head", "read_range", "copy", "delete", "list_prefix"],
};

async function signedPost(cfg: CallerServiceConfig, body: Record<string, unknown>, nonce: string): Promise<Request> {
  const raw = JSON.stringify(body);
  const ts = String(Math.floor(NOW.getTime() / 1000));
  const hash = await sha256HexBytes(new TextEncoder().encode(raw));
  const sig = await hmacSha256Hex(
    cfg.secret,
    canonicalBrokerString({ method: "POST", path: "/v1/storage", timestamp: ts, nonce, keyId: cfg.keyId, bodySha256: hash }),
  );
  return new Request("https://broker.test/v1/storage", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-broker-key-id": cfg.keyId,
      "x-broker-timestamp": ts,
      "x-broker-nonce": nonce,
      "x-broker-signature": sig,
    },
    body: raw,
  });
}

function makeRichFakeBucket(): R2BucketLike & {
  store: Map<string, { bytes: Uint8Array; etag: string; httpMetadata?: { contentType?: string; cacheControl?: string; contentDisposition?: string } }>;
  listHandler?: R2BucketLike["list"];
} {
  const store = new Map<string, { bytes: Uint8Array; etag: string; httpMetadata?: { contentType?: string; cacheControl?: string; contentDisposition?: string } }>();
  const bucket: R2BucketLike & {
    store: typeof store;
    listHandler?: R2BucketLike["list"];
  } = {
    store,
    async head(key) {
      const rec = store.get(key);
      if (!rec) return null;
      return { key, size: rec.bytes.length, etag: rec.etag, uploaded: NOW, httpMetadata: rec.httpMetadata };
    },
    async get(key, options) {
      const rec = store.get(key);
      if (!rec) return null;
      if (options?.onlyIf?.etagMatches && options.onlyIf.etagMatches !== rec.etag) {
        // Cloudflare R2 returns metadata-only R2Object on failed onlyIf.
        return { key, size: rec.bytes.length, etag: rec.etag, uploaded: NOW, httpMetadata: rec.httpMetadata };
      }
      const slice = options?.range
        ? rec.bytes.slice(options.range.offset, options.range.offset + options.range.length)
        : rec.bytes.slice();
      return {
        key,
        size: rec.bytes.length,
        etag: rec.etag,
        uploaded: NOW,
        httpMetadata: rec.httpMetadata,
        body: new ReadableStream({
          start(c) {
            c.enqueue(slice);
            c.close();
          },
        }),
        async arrayBuffer() {
          return slice.buffer;
        },
      };
    },
    async put(key, value, options) {
      if (options?.onlyIf?.etagDoesNotMatch === "*" && store.has(key)) {
        return null; // Matches real Cloudflare R2 conditional PUT conflict.
      }
      const bytes = value instanceof ReadableStream
        ? new Uint8Array(await new Response(value).arrayBuffer())
        : new Uint8Array(value as ArrayBuffer);
      const etag = `"etag-${bytes.length}-${key.slice(-4)}"`;
      store.set(key, { bytes, etag, httpMetadata: options?.httpMetadata });
      return { key, size: bytes.length, etag };
    },
    async delete(key) {
      store.delete(key);
    },
    async list(opts) {
      if (bucket.listHandler) return await bucket.listHandler(opts);
      const objects = [...store.entries()]
        .filter(([k]) => k.startsWith(opts.prefix))
        .map(([key, rec]) => ({ key, size: rec.bytes.length, uploaded: NOW }));
      return { objects, truncated: false };
    },
  };
  return bucket;
}

Deno.test("B2.16 GAP 2: precondition errors map to 409 with distinct codes and accurate audit; real infra errors stay 502", async () => {
  const idBucket = makeRichFakeBucket();
  await idBucket.put(`staging/org-1/${UUID_1}`, new Uint8Array([0xff, 0xd8, 0xff, 0xe0]), {
    httpMetadata: { contentType: "image/jpeg" },
  });
  const audits: BrokerAuditEvent[] = [];
  const broker = createR2CapabilityBroker({
    keys: [ID_KEY],
    buckets: {
      portfolio: makeRichFakeBucket(),
      private_media: makeRichFakeBucket(),
      private_document: makeRichFakeBucket(),
      id_scan: idBucket,
    },
    capabilitySecret: CAP_SECRET,
    workerOrigin: "https://cap.test",
    allowedOrigins: ["https://staging.example"],
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: (e) => {
      audits.push(e);
      return true;
    },
    now: () => NOW,
  });

  // Successful conditional read (matching ETag) -> 200.
  const stagedHead = await idBucket.head(`staging/org-1/${UUID_1}`);
  const okRead = await broker.handle(await signedPost(ID_KEY, {
    operation: "read_range",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `staging/org-1/${UUID_1}`,
    startByte: 0,
    endByte: 3,
    ifMatchEtag: stagedHead!.etag,
  }, "nonce-g2-okread-0001"));
  assertEquals(okRead.status, 200);

  // Read precondition failure -> 409 read_precondition_failed (denied, never completed).
  audits.length = 0;
  const badRead = await broker.handle(await signedPost(ID_KEY, {
    operation: "read_range",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `staging/org-1/${UUID_1}`,
    startByte: 0,
    endByte: 3,
    ifMatchEtag: '"stale-etag"',
  }, "nonce-g2-badread-0002"));
  assertEquals(badRead.status, 409);
  assertEquals((await badRead.json()).code, "read_precondition_failed");
  assertEquals(audits.map((a) => `${a.phase}:${a.status}:${a.code}`), [
    "prepared:0:prepared",
    "denied:409:read_precondition_failed",
  ]);

  // Copy precondition failure (source ETag mismatch) -> 409 copy_precondition_failed.
  audits.length = 0;
  const badCopy = await broker.handle(await signedPost(ID_KEY, {
    operation: "copy",
    storageClass: "id_scan",
    organizationId: "org-1",
    sourceKey: `staging/org-1/${UUID_1}`,
    destinationKey: `o/org-1/${UUID_1}`,
    contentType: "image/jpeg",
    ifMatchEtag: '"stale-etag"',
  }, "nonce-g2-badcopy-0003"));
  assertEquals(badCopy.status, 409);
  assertEquals((await badCopy.json()).code, "copy_precondition_failed");
  assertEquals(audits.map((a) => `${a.phase}:${a.status}:${a.code}`), [
    "prepared:0:prepared",
    "denied:409:copy_precondition_failed",
  ]);

  // Successful conditional copy -> 200; duplicate destination (ifNoneMatchStar) -> 409 copy_precondition_failed.
  const okCopy = await broker.handle(await signedPost(ID_KEY, {
    operation: "copy",
    storageClass: "id_scan",
    organizationId: "org-1",
    sourceKey: `staging/org-1/${UUID_1}`,
    destinationKey: `o/org-1/${UUID_1}`,
    contentType: "image/jpeg",
    ifMatchEtag: stagedHead!.etag,
    ifNoneMatchStar: true,
  }, "nonce-g2-okcopy-0004"));
  assertEquals(okCopy.status, 200);

  const dupDestCopy = await broker.handle(await signedPost(ID_KEY, {
    operation: "copy",
    storageClass: "id_scan",
    organizationId: "org-1",
    sourceKey: `staging/org-1/${UUID_1}`,
    destinationKey: `o/org-1/${UUID_1}`,
    contentType: "image/jpeg",
    ifMatchEtag: stagedHead!.etag,
    ifNoneMatchStar: true,
  }, "nonce-g2-dupcopy-0005"));
  assertEquals(dupDestCopy.status, 409);
  assertEquals((await dupDestCopy.json()).code, "copy_precondition_failed");

  // Unexpected infrastructure exception stays 502 storage_error (never converted to 409).
  idBucket.delete = async () => {
    throw new Error("internal_r2_secret_stack_trace");
  };
  audits.length = 0;
  const infraErr = await broker.handle(await signedPost(ID_KEY, {
    operation: "delete",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `o/org-1/${UUID_1}`,
  }, "nonce-g2-infra-0006"));
  assertEquals(infraErr.status, 502);
  const infraBody = await infraErr.json();
  assertEquals(infraBody.code, "storage_error");
  assertEquals(JSON.stringify(infraBody).includes("secret_stack"), false);
  assertEquals(audits.map((a) => `${a.phase}:${a.status}:${a.code}`), [
    "prepared:0:prepared",
    "failed:502:storage_error",
  ]);
});

Deno.test("B2.16 GAP 3: copy preserves cacheControl and contentDisposition, handles partial/absent/invalid metadata, and blocks cross-tenant copy", async () => {
  const docBucket = makeRichFakeBucket();
  await docBucket.put(`staging/org-1/${UUID_1}`, new Uint8Array([1, 2, 3]), {
    httpMetadata: {
      contentType: "image/jpeg",
      cacheControl: "private, max-age=0",
      contentDisposition: "attachment",
    },
  });
  const audits: BrokerAuditEvent[] = [];
  const broker = createR2CapabilityBroker({
    keys: [DOC_KEY],
    buckets: {
      portfolio: makeRichFakeBucket(),
      private_media: makeRichFakeBucket(),
      private_document: docBucket,
      id_scan: makeRichFakeBucket(),
    },
    capabilitySecret: CAP_SECRET,
    workerOrigin: "https://cap.test",
    allowedOrigins: ["https://staging.example"],
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: (e) => {
      audits.push(e);
      return true;
    },
    now: () => NOW,
  });

  // Both supplied.
  assertEquals((await broker.handle(await signedPost(DOC_KEY, {
    operation: "copy",
    storageClass: "private_document",
    organizationId: "org-1",
    sourceKey: `staging/org-1/${UUID_1}`,
    destinationKey: `docs/org-1/${UUID_1}`,
    contentType: "image/jpeg",
    cacheControl: "no-store, private, max-age=0",
    contentDisposition: 'attachment; filename="consent.jpg"',
  }, "nonce-g3-both-0001"))).status, 200);
  const bothMeta = docBucket.store.get(`docs/org-1/${UUID_1}`)?.httpMetadata;
  assertEquals(bothMeta?.cacheControl, "no-store, private, max-age=0");
  assertEquals(bothMeta?.contentDisposition, 'attachment; filename="consent.jpg"');

  // Only cacheControl supplied -> preserves source contentDisposition.
  await docBucket.put(`staging/org-1/${UUID_2}`, new Uint8Array([4, 5, 6]), {
    httpMetadata: { contentType: "image/png", cacheControl: "no-store, private, max-age=0", contentDisposition: "attachment" },
  });
  assertEquals((await broker.handle(await signedPost(DOC_KEY, {
    operation: "copy",
    storageClass: "private_document",
    organizationId: "org-1",
    sourceKey: `staging/org-1/${UUID_2}`,
    destinationKey: `docs/org-1/${UUID_2}`,
    contentType: "image/png",
    cacheControl: "no-store, max-age=0",
  }, "nonce-g3-cconly-0002"))).status, 200);
  assertEquals(docBucket.store.get(`docs/org-1/${UUID_2}`)?.httpMetadata?.cacheControl, "no-store, max-age=0");
  assertEquals(docBucket.store.get(`docs/org-1/${UUID_2}`)?.httpMetadata?.contentDisposition, "attachment");

  // Only contentDisposition supplied & neither supplied preserve existing source metadata.
  const UUID_3 = "33333333-3333-4333-8333-333333333333";
  await docBucket.put(`staging/org-1/${UUID_3}`, new Uint8Array([7, 8, 9]), {
    httpMetadata: { contentType: "image/webp", cacheControl: "no-store, private, max-age=0", contentDisposition: "attachment" },
  });
  assertEquals((await broker.handle(await signedPost(DOC_KEY, {
    operation: "copy",
    storageClass: "private_document",
    organizationId: "org-1",
    sourceKey: `staging/org-1/${UUID_3}`,
    destinationKey: `docs/org-1/${UUID_3}`,
    contentType: "image/webp",
    contentDisposition: 'attachment; filename="waiver.webp"',
  }, "nonce-g3-cdonly-0003"))).status, 200);
  assertEquals(docBucket.store.get(`docs/org-1/${UUID_3}`)?.httpMetadata?.cacheControl, "no-store, private, max-age=0");

  const UUID_4 = "44444444-4444-4444-8444-444444444444";
  await docBucket.put(`staging/org-1/${UUID_4}`, new Uint8Array([1, 1, 1]), {
    httpMetadata: { contentType: "image/webp", cacheControl: "no-store, private, max-age=0", contentDisposition: "attachment" },
  });
  assertEquals((await broker.handle(await signedPost(DOC_KEY, {
    operation: "copy",
    storageClass: "private_document",
    organizationId: "org-1",
    sourceKey: `staging/org-1/${UUID_4}`,
    destinationKey: `docs/org-1/${UUID_4}`,
    contentType: "image/webp",
  }, "nonce-g3-none-0004"))).status, 200);
  assertEquals(docBucket.store.get(`docs/org-1/${UUID_4}`)?.httpMetadata?.cacheControl, "no-store, private, max-age=0");
  assertEquals(docBucket.store.get(`docs/org-1/${UUID_4}`)?.httpMetadata?.contentDisposition, "attachment");

  // Invalid metadata rejected 400 invalid_metadata.
  assertEquals((await broker.handle(await signedPost(DOC_KEY, {
    operation: "copy",
    storageClass: "private_document",
    organizationId: "org-1",
    sourceKey: `staging/org-1/${UUID_1}`,
    destinationKey: `docs/org-1/${UUID_1}`,
    contentType: "image/jpeg",
    cacheControl: "public, max-age=3600",
  }, "nonce-g3-badcc-0005"))).status, 400);
  assertEquals((await broker.handle(await signedPost(DOC_KEY, {
    operation: "copy",
    storageClass: "private_document",
    organizationId: "org-1",
    sourceKey: `staging/org-1/${UUID_1}`,
    destinationKey: `docs/org-1/${UUID_1}`,
    contentType: "image/jpeg",
    contentDisposition: "inline",
  }, "nonce-g3-badcd-0006"))).status, 400);

  // Cross-tenant copy denied 403.
  assertEquals((await broker.handle(await signedPost(DOC_KEY, {
    operation: "copy",
    storageClass: "private_document",
    organizationId: "org-1",
    sourceKey: `staging/org-1/${UUID_1}`,
    destinationKey: `docs/org-2/${UUID_1}`,
    contentType: "image/jpeg",
  }, "nonce-g3-xorg-0007"))).status, 403);
  assertEquals(audits.some((a) => a.phase === "denied" && a.status === 403), true);
});

Deno.test("B2.16 GAP 4: listPrefix paginates, enforces deterministic order, scope isolation, cursor checks, and page limits", async () => {
  const mediaBucket = makeRichFakeBucket();
  const broker = createR2CapabilityBroker({
    keys: [ID_KEY],
    buckets: {
      portfolio: makeRichFakeBucket(),
      private_media: makeRichFakeBucket(),
      private_document: makeRichFakeBucket(),
      id_scan: mediaBucket,
    },
    capabilitySecret: CAP_SECRET,
    workerOrigin: "https://cap.test",
    allowedOrigins: ["https://staging.example"],
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: () => true,
    maxListPages: 3,
    now: () => NOW,
  });

  // Empty results.
  mediaBucket.listHandler = async () => ({ objects: [], truncated: false });
  let res = await broker.handle(await signedPost(ID_KEY, { operation: "list_prefix", storageClass: "id_scan", organizationId: "org-1", prefix: "o/org-1/" }, "nonce-g4-empty-0001"));
  assertEquals(res.status, 200);
  assertEquals((await res.json()).objects, []);

  // Multi-page with deterministic sort.
  mediaBucket.listHandler = async ({ cursor }) => {
    if (!cursor) {
      return { objects: [{ key: "o/org-1/z", size: 2, uploaded: NOW }], truncated: true, cursor: "cur-1" };
    }
    if (cursor === "cur-1") {
      return { objects: [{ key: "o/org-1/a", size: 1, uploaded: NOW }], truncated: true, cursor: "cur-2" };
    }
    return { objects: [{ key: "o/org-1/m", size: 3, uploaded: NOW }], truncated: false };
  };
  res = await broker.handle(await signedPost(ID_KEY, { operation: "list_prefix", storageClass: "id_scan", organizationId: "org-1", prefix: "o/org-1/" }, "nonce-g4-multi-0002"));
  assertEquals(res.status, 200);
  assertEquals((await res.json()).objects.map((o: { key: string }) => o.key), ["o/org-1/a", "o/org-1/m", "o/org-1/z"]);

  // Truncated with missing cursor -> 502 storage_list_incomplete.
  mediaBucket.listHandler = async () => ({ objects: [{ key: "o/org-1/a", size: 1 }], truncated: true });
  res = await broker.handle(await signedPost(ID_KEY, { operation: "list_prefix", storageClass: "id_scan", organizationId: "org-1", prefix: "o/org-1/" }, "nonce-g4-nocurs-003"));
  assertEquals(res.status, 502);
  assertEquals((await res.json()).code, "storage_list_incomplete");

  // Repeated cursor -> 502 storage_list_incomplete.
  mediaBucket.listHandler = async () => ({ objects: [{ key: "o/org-1/a", size: 1 }], truncated: true, cursor: "loop-cur" });
  res = await broker.handle(await signedPost(ID_KEY, { operation: "list_prefix", storageClass: "id_scan", organizationId: "org-1", prefix: "o/org-1/" }, "nonce-g4-repeat-004"));
  assertEquals(res.status, 502);
  assertEquals((await res.json()).code, "storage_list_incomplete");

  // Invalid cursor -> 502 storage_list_incomplete.
  mediaBucket.listHandler = async () => ({ objects: [{ key: "o/org-1/a", size: 1 }], truncated: true, cursor: "bad cursor\n!" });
  res = await broker.handle(await signedPost(ID_KEY, { operation: "list_prefix", storageClass: "id_scan", organizationId: "org-1", prefix: "o/org-1/" }, "nonce-g4-badcur-005"));
  assertEquals(res.status, 502);
  assertEquals((await res.json()).code, "storage_list_incomplete");

  // Max page limit exceeded -> 502 storage_list_incomplete.
  let pCount = 0;
  mediaBucket.listHandler = async () => ({ objects: [{ key: `o/org-1/k-${pCount}`, size: 1 }], truncated: true, cursor: `cur-${++pCount}` });
  res = await broker.handle(await signedPost(ID_KEY, { operation: "list_prefix", storageClass: "id_scan", organizationId: "org-1", prefix: "o/org-1/" }, "nonce-g4-maxpg-0006"));
  assertEquals(res.status, 502);
  assertEquals((await res.json()).code, "storage_list_incomplete");

  // Storage error on page 2 -> 502 storage_error (never returns partial page 1).
  mediaBucket.listHandler = async ({ cursor }) => {
    if (!cursor) return { objects: [{ key: "o/org-1/a", size: 1 }], truncated: true, cursor: "cur-err" };
    throw new Error("r2_page_2_boom");
  };
  res = await broker.handle(await signedPost(ID_KEY, { operation: "list_prefix", storageClass: "id_scan", organizationId: "org-1", prefix: "o/org-1/" }, "nonce-g4-p2err-0007"));
  assertEquals(res.status, 502);
  assertEquals((await res.json()).code, "storage_error");

  // Returned object outside tenant prefix fails closed (502 storage_error).
  mediaBucket.listHandler = async () => ({ objects: [{ key: "o/org-2/leak", size: 1 }], truncated: false });
  res = await broker.handle(await signedPost(ID_KEY, { operation: "list_prefix", storageClass: "id_scan", organizationId: "org-1", prefix: "o/org-1/" }, "nonce-g4-leak-0008"));
  assertEquals(res.status, 502);

  // Cross-tenant prefix denied 403.
  res = await broker.handle(await signedPost(ID_KEY, { operation: "list_prefix", storageClass: "id_scan", organizationId: "org-1", prefix: "o/org-2/" }, "nonce-g4-xorg-0009"));
  assertEquals(res.status, 403);
});

Deno.test("B2.20M: media-reconciler enforces list_prefix-only, media-only, exact org root, and fail-closed audit", async () => {
  const secret = "hmac-reconcile-secret-do-not-use-prod-987654";
  // Misconfigured media-reconciler with delete/head/presign_get or id_scan/private_document is rejected.
  assertEquals(validateCallerServiceConfigs([{
    service: "media-reconciler",
    keyId: "rec-bad-op",
    secret,
    allowedStorageClasses: ["private_media"],
    allowedOperations: ["list_prefix", "delete"],
  }]), null);
  assertEquals(validateCallerServiceConfigs([{
    service: "media-reconciler",
    keyId: "rec-bad-cls",
    secret,
    allowedStorageClasses: ["private_document"],
    allowedOperations: ["list_prefix"],
  }]), null);
  const valid = validateCallerServiceConfigs([{
    service: "media-reconciler",
    keyId: "rec-v1-ok",
    secret,
    allowedStorageClasses: ["portfolio", "private_media"],
    allowedOperations: ["list_prefix"],
  }]);
  assertEquals(valid?.length, 1);

  const mediaBucket = makeRichFakeBucket();
  await mediaBucket.put("shops/org-1/a.webp", new Uint8Array([1, 2, 3]), { httpMetadata: { contentType: "image/webp" } });
  await mediaBucket.put("shops/org-2/b.webp", new Uint8Array([4, 5, 6]), { httpMetadata: { contentType: "image/webp" } });
  const audits: BrokerAuditEvent[] = [];
  let failAudit = false;
  const broker = createR2CapabilityBroker({
    keys: valid!,
    buckets: {
      portfolio: mediaBucket,
      private_media: mediaBucket,
      private_document: makeRichFakeBucket(),
      id_scan: makeRichFakeBucket(),
    },
    capabilitySecret: CAP_SECRET,
    workerOrigin: "https://cap.test",
    allowedOrigins: ["https://staging.example"],
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: (e) => {
      if (failAudit) return false;
      audits.push(e);
      return true;
    },
    now: () => NOW,
  });
  const cfg = valid![0];

  // Exact org root prefix allowed, tenant isolated.
  const ok = await broker.handle(await signedPost(cfg, {
    operation: "list_prefix",
    storageClass: "private_media",
    organizationId: "org-1",
    prefix: "shops/org-1/",
  }, "nonce-rec-ok-0001"));
  assertEquals(ok.status, 200);
  assertEquals((await ok.json()).objects.map((o: { key: string }) => o.key), ["shops/org-1/a.webp"]);
  assertEquals(audits.map((a) => `${a.callerService}:${a.phase}:${a.status}`), [
    "media-reconciler:prepared:0",
    "media-reconciler:completed:200",
  ]);

  // Sub-prefix probing denied (must match exact org root).
  const sub = await broker.handle(await signedPost(cfg, {
    operation: "list_prefix",
    storageClass: "private_media",
    organizationId: "org-1",
    prefix: "shops/org-1/clients/",
  }, "nonce-rec-sub-0002"));
  assertEquals(sub.status, 403);
  assertEquals((await sub.json()).code, "invalid_prefix");

  // Cross-tenant prefix denied.
  const xorg = await broker.handle(await signedPost(cfg, {
    operation: "list_prefix",
    storageClass: "private_media",
    organizationId: "org-1",
    prefix: "shops/org-2/",
  }, "nonce-rec-xorg-0003"));
  assertEquals(xorg.status, 403);

  // Content & write/delete operations denied.
  for (const [op, extra, nonce] of [
    ["presign_get", { objectKey: "shops/org-1/a.webp" }, "nonce-rec-get-0004"],
    ["head", { objectKey: "shops/org-1/a.webp" }, "nonce-rec-head-0005"],
    ["read_range", { objectKey: "shops/org-1/a.webp", startByte: 0, endByte: 1 }, "nonce-rec-rng-0006"],
    ["delete", { objectKey: "shops/org-1/a.webp" }, "nonce-rec-del-0007"],
  ] as const) {
    const r = await broker.handle(await signedPost(cfg, {
      operation: op,
      storageClass: "private_media",
      organizationId: "org-1",
      ...extra,
    }, nonce));
    assertEquals(r.status, 403);
    assertEquals((await r.json()).code, "operation_forbidden");
  }

  // Disallowed storage class denied.
  const badCls = await broker.handle(await signedPost(cfg, {
    operation: "list_prefix",
    storageClass: "id_scan",
    organizationId: "org-1",
    prefix: "o/org-1/",
  }, "nonce-rec-cls-0008"));
  assertEquals(badCls.status, 403);
  assertEquals((await badCls.json()).code, "storage_class_forbidden");

  // Fail-closed broker audit outage blocks listing.
  failAudit = true;
  const auditDown = await broker.handle(await signedPost(cfg, {
    operation: "list_prefix",
    storageClass: "private_media",
    organizationId: "org-1",
    prefix: "shops/org-1/",
  }, "nonce-rec-aud-0009"));
  assertEquals(auditDown.status, 503);
  assertEquals((await auditDown.json()).code, "audit_unavailable");
});
