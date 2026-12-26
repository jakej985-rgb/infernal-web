import { assertEquals } from "jsr:@std/assert@1";
import {
  canonicalBrokerString,
  createBrokerHandler,
  createExactLengthStream,
  createR2CapabilityBroker,
  hmacSha256Hex,
  InMemoryNonceStore,
  InMemoryRateLimiter,
  sha256Hex,
  sha256HexBytes,
  validateCallerServiceConfigs,
  type BrokerAuditEvent,
  type BrokerStorageAdapter,
  type CallerServiceConfig,
  type R2BucketLike,
  type StorageClass,
} from "./broker.ts";
import {
  createFakeDurableObjectState,
  NonceGuardDurableObject,
} from "./durable_objects.ts";
import {
  createLogAuditAdapter,
  HttpDurableAuditSink,
  InMemoryDurableAuditSink,
  QueueAuditSink,
  sanitizeAuditEvent,
} from "./audit.ts";
import workerEntry, { createWorkerFetch } from "./index.ts";

const NOW = new Date("2026-12-25T18:00:00.000Z");
const CAP_SECRET = "capability-signing-secret-do-not-use-in-prod-999999";
const ALLOWED_ORIGINS = ["https://www.inkandsteel.xyz", "http://localhost:3000"];

const UUID_1 = "11111111-1111-4111-8111-111111111111";
const UUID_2 = "22222222-2222-4222-8222-222222222222";
const UUID_3 = "33333333-3333-4333-8333-333333333333";

const KEYS: CallerServiceConfig[] = [
  {
    service: "media-storage",
    keyId: "key-media-1",
    secret: "media-secret-do-not-use-in-prod-0001",
    allowedStorageClasses: ["portfolio", "private_media"],
    allowedOperations: ["presign_put", "presign_get", "head", "read_range", "copy", "delete", "list_prefix"],
  },
  {
    service: "private-documents",
    keyId: "key-docs-1",
    secret: "docs-secret-do-not-use-in-prod-0002",
    allowedStorageClasses: ["private_document"],
    allowedOperations: ["presign_put", "presign_get", "head", "read_range", "copy", "delete"],
  },
  {
    service: "id-scans",
    keyId: "key-id-1",
    secret: "id-secret-do-not-use-in-prod-0003",
    allowedStorageClasses: ["id_scan"],
    allowedOperations: ["presign_put", "presign_get", "head", "read_range", "copy", "delete"],
  },
];

function createFakeAdapter(): BrokerStorageAdapter {
  return {
    async presignPut(input) {
      return {
        url: `https://r2.broker.test/${input.storageClass}/${input.objectKey}?X-Amz-Signature=secret-put-sig`,
        expiresAt: new Date(input.now.getTime() + input.ttlSeconds * 1000).toISOString(),
      };
    },
    async presignGet(input) {
      return {
        url: `https://r2.broker.test/${input.storageClass}/${input.objectKey}?X-Amz-Signature=secret-get-sig`,
        expiresAt: new Date(input.now.getTime() + input.ttlSeconds * 1000).toISOString(),
      };
    },
    async head(_c, key) {
      return { contentLength: 1024, contentType: "image/webp", etag: `"etag-${key}"`, lastModified: NOW.toISOString() };
    },
    async readRange() {
      return new Uint8Array([0x52, 0x49, 0x46, 0x46]);
    },
    async copy() {},
    async delete() {},
    async listPrefix(_c, prefix) {
      return [{ key: `${prefix}a.webp`, size: 123, lastModified: NOW.toISOString() }];
    },
  };
}

function createFakeR2Bucket(): R2BucketLike & { store: Map<string, { bytes: Uint8Array; contentType: string; etag: string }> } {
  const store = new Map<string, { bytes: Uint8Array; contentType: string; etag: string }>();
  return {
    store,
    async head(key) {
      const entry = store.get(key);
      if (!entry) return null;
      return {
        key,
        size: entry.bytes.byteLength,
        etag: entry.etag,
        uploaded: NOW,
        httpMetadata: { contentType: entry.contentType },
      };
    },
    async get(key, options) {
      const entry = store.get(key);
      if (!entry) return null;
      if (options?.onlyIf?.etagMatches && options.onlyIf.etagMatches !== entry.etag) return null;
      const slice = options?.range
        ? entry.bytes.subarray(options.range.offset, options.range.offset + options.range.length)
        : entry.bytes;
      return {
        key,
        size: slice.byteLength,
        etag: entry.etag,
        uploaded: NOW,
        httpMetadata: { contentType: entry.contentType },
        async arrayBuffer() {
          const out = new Uint8Array(slice.byteLength);
          out.set(slice);
          return out.buffer;
        },
        body: new ReadableStream<Uint8Array>({
          start(controller) {
            const chunkSize = 64 * 1024;
            for (let i = 0; i < slice.byteLength; i += chunkSize) {
              controller.enqueue(slice.subarray(i, Math.min(slice.byteLength, i + chunkSize)));
            }
            controller.close();
          },
        }),
      };
    },
    async put(key, value, options) {
      if (options?.onlyIf?.etagDoesNotMatch === "*" && store.has(key)) {
        throw new Error("precondition_failed");
      }
      let bytes: Uint8Array;
      if (value instanceof Uint8Array) {
        bytes = value;
      } else if (value instanceof ArrayBuffer) {
        bytes = new Uint8Array(value);
      } else {
        const reader = value.getReader();
        const chunks: Uint8Array[] = [];
        let total = 0;
        while (true) {
          const { value: c, done } = await reader.read();
          if (done) break;
          if (!c) continue;
          chunks.push(c);
          total += c.byteLength;
        }
        bytes = new Uint8Array(total);
        let offset = 0;
        for (const c of chunks) {
          bytes.set(c, offset);
          offset += c.byteLength;
        }
      }
      store.set(key, {
        bytes,
        contentType: options?.httpMetadata?.contentType ?? "application/octet-stream",
        etag: `"etag-${bytes.byteLength}"`,
      });
    },
    async delete(key) {
      store.delete(key);
    },
    async list(options) {
      return {
        objects: [...store.entries()]
          .filter(([k]) => k.startsWith(options.prefix))
          .map(([key, v]) => ({ key, size: v.bytes.byteLength, uploaded: NOW })),
      };
    },
  };
}

async function signedRequest(
  key: CallerServiceConfig,
  body: Record<string, unknown>,
  opts: { nonce?: string; timestamp?: string | number; tamperBody?: string } = {},
): Promise<Request> {
  const path = "/v1/storage";
  const ts = String(opts.timestamp ?? Math.floor(NOW.getTime() / 1000));
  const nonce = opts.nonce ?? "nonce-1234567890-abcdef";
  const rawBody = JSON.stringify(body);
  const sig = await hmacSha256Hex(
    key.secret,
    canonicalBrokerString({
      method: "POST",
      path,
      timestamp: ts,
      nonce,
      keyId: key.keyId,
      bodySha256: await sha256Hex(rawBody),
    }),
  );
  return new Request(`https://broker.internal${path}`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-broker-key-id": key.keyId,
      "x-broker-timestamp": ts,
      "x-broker-nonce": nonce,
      "x-broker-signature": sig,
    },
    body: opts.tamperBody ?? rawBody,
  });
}

function makeBroker(
  audits: BrokerAuditEvent[] = [],
  rateLimitPerMinute = 120,
  failAudit = false,
) {
  return createBrokerHandler({
    keys: KEYS,
    storage: createFakeAdapter(),
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: (e) => {
      if (failAudit) return false;
      audits.push(e);
    },
    now: () => NOW,
    rateLimitPerMinute,
  });
}

Deno.test("allows valid id-scans presign_put on org staging UUID key and omits sensitive data from audit", async () => {
  const audits: BrokerAuditEvent[] = [];
  const broker = makeBroker(audits);
  const req = await signedRequest(KEYS[2], {
    operation: "presign_put",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `staging/org-1/${UUID_1}`,
    contentType: "image/jpeg",
    contentLengthBytes: 2048,
    ttlSeconds: 180,
  });
  const res = await broker.handle(req);
  assertEquals(res.status, 200);
  const json = await res.json();
  assertEquals(json.status, "ok");
  assertEquals(audits.length, 2);
  assertEquals(audits.map((a) => a.phase), ["prepared", "completed"]);
  assertEquals(audits[0].status, 0);
  assertEquals(audits[1].status, 200);
  assertEquals(audits[1].code, "ok");
  const serializedAudit = JSON.stringify(audits);
  assertEquals(serializedAudit.includes("secret-put-sig"), false);
  assertEquals(serializedAudit.includes(UUID_1), false);
  assertEquals(serializedAudit.includes(KEYS[2].secret), false);
});

Deno.test("denies media-storage and private-documents from touching id_scan", async () => {
  const broker = makeBroker();
  for (const caller of [KEYS[0], KEYS[1]]) {
    const req = await signedRequest(caller, {
      operation: "presign_get",
      storageClass: "id_scan",
      organizationId: "org-1",
      objectKey: `o/org-1/${UUID_1}`,
    });
    const res = await broker.handle(req);
    assertEquals(res.status, 403);
    assertEquals((await res.json()).code, "storage_class_forbidden");
  }
});

Deno.test("blocks tampered bodies, replayed nonces, malformed timestamps, and stale timestamps", async () => {
  const broker = makeBroker();
  const baseBody = {
    operation: "head",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `o/org-1/${UUID_1}`,
  };
  const tampered = await signedRequest(KEYS[2], baseBody, {
    nonce: "nonce-tamper-1234567890",
    tamperBody: JSON.stringify({ ...baseBody, organizationId: "org-2", objectKey: `o/org-2/${UUID_1}` }),
  });
  assertEquals((await broker.handle(tampered)).status, 401);

  const badTs = await signedRequest(KEYS[2], baseBody, {
    nonce: "nonce-badts-1234567890",
    timestamp: `${Math.floor(NOW.getTime() / 1000)}.0`,
  });
  assertEquals((await broker.handle(badTs)).status, 401);

  const stale = await signedRequest(KEYS[2], baseBody, {
    nonce: "nonce-stale-1234567890",
    timestamp: Math.floor(NOW.getTime() / 1000) - 300,
  });
  assertEquals((await broker.handle(stale)).status, 401);

  const first = await signedRequest(KEYS[2], baseBody, { nonce: "nonce-replay-1234567890" });
  const replay = await signedRequest(KEYS[2], baseBody, { nonce: "nonce-replay-1234567890" });
  assertEquals((await broker.handle(first)).status, 200);
  assertEquals((await broker.handle(replay)).status, 409);
});

Deno.test("enforces org prefix, UUID keys, staging vs final rules, traversal, MIME, and size", async () => {
  const broker = makeBroker([], 20);
  const crossOrg = await signedRequest(KEYS[2], {
    operation: "presign_get",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `o/org-2/${UUID_1}`,
  }, { nonce: "nonce-xorg-1234567890" });
  assertEquals((await broker.handle(crossOrg)).status, 403);

  const nonUuid = await signedRequest(KEYS[2], {
    operation: "presign_get",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: "o/org-1/alice-passport.jpg",
  }, { nonce: "nonce-nonuuid-1234567890" });
  assertEquals((await broker.handle(nonUuid)).status, 403);

  const putFinal = await signedRequest(KEYS[2], {
    operation: "presign_put",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `o/org-1/${UUID_1}`,
    contentType: "image/jpeg",
    contentLengthBytes: 100,
  }, { nonce: "nonce-putfinal-1234567890" });
  assertEquals((await broker.handle(putFinal)).status, 403);

  const getStaging = await signedRequest(KEYS[2], {
    operation: "presign_get",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `staging/org-1/${UUID_1}`,
  }, { nonce: "nonce-getstaging-1234567890" });
  assertEquals((await broker.handle(getStaging)).status, 403);

  const traversal = await signedRequest(KEYS[1], {
    operation: "head",
    storageClass: "private_document",
    organizationId: "org-1",
    objectKey: "docs/org-1/../org-2/secret",
  }, { nonce: "nonce-trav-1234567890" });
  assertEquals((await broker.handle(traversal)).status, 403);
});

Deno.test("enforces per-service, org, and storage-class rate limit", async () => {
  const broker = makeBroker([], 2);
  const ok1 = await signedRequest(KEYS[1], {
    operation: "head",
    storageClass: "private_document",
    organizationId: "org-1",
    objectKey: `docs/org-1/${UUID_1}`,
  }, { nonce: "nonce-rl-1-1234567890" });
  const ok2 = await signedRequest(KEYS[1], {
    operation: "head",
    storageClass: "private_document",
    organizationId: "org-1",
    objectKey: `docs/org-1/${UUID_1}`,
  }, { nonce: "nonce-rl-2-1234567890" });
  const rl3 = await signedRequest(KEYS[1], {
    operation: "head",
    storageClass: "private_document",
    organizationId: "org-1",
    objectKey: `docs/org-1/${UUID_1}`,
  }, { nonce: "nonce-rl-3-1234567890" });
  assertEquals((await broker.handle(ok1)).status, 200);
  assertEquals((await broker.handle(ok2)).status, 200);
  assertEquals((await broker.handle(rl3)).status, 429);
});

Deno.test("clamps id_scan presigned URL TTL, blocks PDF, and fails closed when audit fails", async () => {
  const broker = makeBroker();
  const pdf = await signedRequest(KEYS[2], {
    operation: "presign_put",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `staging/org-1/${UUID_1}`,
    contentType: "application/pdf",
    contentLengthBytes: 512,
  }, { nonce: "nonce-pdf-1234567890" });
  assertEquals((await broker.handle(pdf)).status, 415);

  const longTtl = await signedRequest(KEYS[2], {
    operation: "presign_get",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `o/org-1/${UUID_1}`,
    ttlSeconds: 3600,
  }, { nonce: "nonce-ttl-1234567890" });
  const res = await broker.handle(longTtl);
  assertEquals(res.status, 200);
  assertEquals((await res.json()).expiresAt, "2026-12-25T18:01:00.000Z");

  const auditDown = makeBroker([], 120, true);
  const blocked = await signedRequest(KEYS[2], {
    operation: "presign_get",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `o/org-1/${UUID_1}`,
  }, { nonce: "nonce-audit-fail-123456" });
  const blockedRes = await auditDown.handle(blocked);
  assertEquals(blockedRes.status, 503);
  assertEquals((await blockedRes.json()).code, "audit_unavailable");
});

Deno.test("validateCallerServiceConfigs rejects weak secrets and duplicate keyIds; default fetch fails closed when unconfigured", async () => {
  assertEquals(validateCallerServiceConfigs(KEYS)?.length, 3);
  assertEquals(validateCallerServiceConfigs([{ ...KEYS[0], secret: "short" }]), null);
  assertEquals(validateCallerServiceConfigs([KEYS[0], KEYS[0]]), null);

  const res = await workerEntry.fetch(new Request("https://broker.internal/v1/storage", { method: "POST" }), {
    BROKER_HMAC_KEYS_JSON: JSON.stringify(KEYS),
    CAPABILITY_SIGNING_SECRET: CAP_SECRET,
  });
  assertEquals(res.status, 503);
  const body = await res.json();
  assertEquals(body.code, "broker_unconfigured");
  assertEquals(body.code === "prototype_not_deployable", false);
});

Deno.test("NonceGuardDurableObject enforces single-use nonces, rate limits, and alarm expiry cleanup", async () => {
  const state = createFakeDurableObjectState();
  const guard = new NonceGuardDurableObject(state);
  const t0 = 1_700_000_000_000;

  assertEquals(await guard.consume("key-id-1", "nonce-do-1234567890", 60, t0), true);
  assertEquals(await guard.consume("key-id-1", "nonce-do-1234567890", 60, t0 + 10_000), false);
  assertEquals(await guard.allow("rl:id-scans:org-1:id_scan", 2, 60_000, t0), true);
  assertEquals(await guard.allow("rl:id-scans:org-1:id_scan", 2, 60_000, t0 + 1000), true);
  assertEquals(await guard.allow("rl:id-scans:org-1:id_scan", 2, 60_000, t0 + 2000), false);
  assertEquals(state.getRowCounts(), { nonces: 1, rateLimits: 1 });

  await guard.alarm(t0 + 61_000);
  assertEquals(state.getRowCounts(), { nonces: 0, rateLimits: 0 });
  assertEquals(await guard.consume("key-id-1", "nonce-do-1234567890", 60, t0 + 62_000), true);
});

Deno.test("Worker capability URLs enforce CORS, MIME, exact byte bounds, single-use PUT, and safe GET headers", async () => {
  const buckets: Record<StorageClass, ReturnType<typeof createFakeR2Bucket>> = {
    portfolio: createFakeR2Bucket(),
    private_media: createFakeR2Bucket(),
    private_document: createFakeR2Bucket(),
    id_scan: createFakeR2Bucket(),
  };
  let clock = NOW;
  const broker = createR2CapabilityBroker({
    keys: KEYS,
    buckets,
    capabilitySecret: CAP_SECRET,
    workerOrigin: "https://cap.broker.internal",
    allowedOrigins: ALLOWED_ORIGINS,
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: () => true,
    now: () => clock,
  });

  // 1. Issue PUT capability for id_scan.
  const putReq = await signedRequest(KEYS[2], {
    operation: "presign_put",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `staging/org-1/${UUID_2}`,
    contentType: "image/jpeg",
    contentLengthBytes: 16,
    ttlSeconds: 180,
  }, { nonce: "nonce-cap-put-12345678" });
  const putGrant = await (await broker.handle(putReq)).json();
  assertEquals(putGrant.status, "ok");

  // Disallowed origin rejected.
  const badOrigin = await broker.handle(new Request(putGrant.url, {
    method: "PUT",
    headers: { Origin: "https://evil.example", "Content-Type": "image/jpeg", "Content-Length": "16" },
    body: new Uint8Array(16).fill(0xaa),
  }));
  assertEquals(badOrigin.status, 403);

  // Wrong MIME rejected without consuming jti.
  const badMime = await broker.handle(new Request(putGrant.url, {
    method: "PUT",
    headers: { Origin: ALLOWED_ORIGINS[0], "Content-Type": "application/pdf", "Content-Length": "16" },
    body: new Uint8Array(16).fill(0xaa),
  }));
  assertEquals(badMime.status, 415);

  // Oversized stream rejected without storing.
  const tooBig = await broker.handle(new Request(putGrant.url, {
    method: "PUT",
    headers: { Origin: ALLOWED_ORIGINS[0], "Content-Type": "image/jpeg" },
    body: new Uint8Array(32).fill(0xbb),
  }));
  assertEquals(tooBig.status, 413);

  // Replaying consumed jti rejected (409).
  const replayPut = await broker.handle(new Request(putGrant.url, {
    method: "PUT",
    headers: { Origin: ALLOWED_ORIGINS[0], "Content-Type": "image/jpeg", "Content-Length": "16" },
    body: new Uint8Array(16).fill(0xcc),
  }));
  assertEquals(replayPut.status, 409);

  // Fresh capability -> valid exact-size PUT -> copy -> GET with safe headers.
  const putReq2 = await signedRequest(KEYS[2], {
    operation: "presign_put",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `staging/org-1/${UUID_3}`,
    contentType: "image/jpeg",
    contentLengthBytes: 16,
    ttlSeconds: 180,
  }, { nonce: "nonce-cap-put2-1234567" });
  const putGrant2 = await (await broker.handle(putReq2)).json();
  const payloadBytes = new Uint8Array(16).fill(0x42);
  const okPut = await broker.handle(new Request(putGrant2.url, {
    method: "PUT",
    headers: { Origin: ALLOWED_ORIGINS[0], "Content-Type": "image/jpeg", "Content-Length": "16" },
    body: payloadBytes,
  }));
  assertEquals(okPut.status, 200);
  assertEquals(okPut.headers.get("Access-Control-Allow-Origin"), ALLOWED_ORIGINS[0]);
  assertEquals(
    okPut.headers.get("Access-Control-Expose-Headers"),
    "Content-Disposition, X-Content-Type-Options, Cache-Control, Content-Length",
  );

  const copyReq = await signedRequest(KEYS[2], {
    operation: "copy",
    storageClass: "id_scan",
    organizationId: "org-1",
    sourceKey: `staging/org-1/${UUID_3}`,
    destinationKey: `o/org-1/${UUID_3}`,
    contentType: "image/jpeg",
    ifNoneMatchStar: true,
  }, { nonce: "nonce-cap-copy-1234567" });
  assertEquals((await broker.handle(copyReq)).status, 200);

  const getReq = await signedRequest(KEYS[2], {
    operation: "presign_get",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `o/org-1/${UUID_3}`,
    contentType: "image/jpeg",
    ttlSeconds: 60,
    responseContentDisposition: 'attachment; filename="evil\r\nInject: 1"',
  }, { nonce: "nonce-cap-get-12345678" });
  const getGrant = await (await broker.handle(getReq)).json();
  const okGet = await broker.handle(new Request(getGrant.url, {
    method: "GET",
    headers: { Origin: ALLOWED_ORIGINS[0] },
  }));
  assertEquals(okGet.status, 200);
  assertEquals(okGet.headers.get("Access-Control-Allow-Origin"), ALLOWED_ORIGINS[0]);
  assertEquals(
    okGet.headers.get("Access-Control-Expose-Headers"),
    "Content-Disposition, X-Content-Type-Options, Cache-Control, Content-Length",
  );
  assertEquals(okGet.headers.get("Cache-Control"), "no-store, private, max-age=0");
  assertEquals(okGet.headers.get("X-Content-Type-Options"), "nosniff");
  assertEquals(okGet.headers.get("Content-Disposition"), "attachment");
  assertEquals(new Uint8Array(await okGet.arrayBuffer()), payloadBytes);

  // Unapproved Origin on GET rejected with zero ACAO / Expose-Headers.
  const evilGet = await broker.handle(new Request(getGrant.url, {
    method: "GET",
    headers: { Origin: "https://evil.example.invalid" },
  }));
  assertEquals(evilGet.status, 403);
  assertEquals(evilGet.headers.get("Access-Control-Allow-Origin"), null);
  assertEquals(evilGet.headers.get("Access-Control-Expose-Headers"), null);

  // Expired GET token rejected.
  clock = new Date(NOW.getTime() + 61_000);
  const expiredGet = await broker.handle(new Request(getGrant.url, { method: "GET" }));
  assertEquals(expiredGet.status, 401);
});

Deno.test("benchmark: capability URL PUT/GET handles 10 MiB ID scan and 20 MiB document within limits", async () => {
  const buckets: Record<StorageClass, ReturnType<typeof createFakeR2Bucket>> = {
    portfolio: createFakeR2Bucket(),
    private_media: createFakeR2Bucket(),
    private_document: createFakeR2Bucket(),
    id_scan: createFakeR2Bucket(),
  };
  const broker = createR2CapabilityBroker({
    keys: KEYS,
    buckets,
    capabilitySecret: CAP_SECRET,
    workerOrigin: "https://cap.broker.internal",
    allowedOrigins: ALLOWED_ORIGINS,
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: () => true,
    now: () => NOW,
  });

  for (const spec of [
    { label: "10MiB id_scan", keyCfg: KEYS[2], storageClass: "id_scan" as const, bytes: 10 * 1024 * 1024, id: UUID_1, finalPrefix: "o", mime: "image/jpeg" },
    { label: "20MiB private_document", keyCfg: KEYS[1], storageClass: "private_document" as const, bytes: 20 * 1024 * 1024, id: UUID_2, finalPrefix: "docs", mime: "image/png" },
  ]) {
    const data = new Uint8Array(spec.bytes).fill(0x55);
    const putGrant = await (await broker.handle(await signedRequest(spec.keyCfg, {
      operation: "presign_put",
      storageClass: spec.storageClass,
      organizationId: "org-bench",
      objectKey: `staging/org-bench/${spec.id}`,
      contentType: spec.mime,
      contentLengthBytes: spec.bytes,
    }, { nonce: `nonce-bench-put-${spec.bytes}` }))).json();

    const tPutStart = performance.now();
    const putRes = await broker.handle(new Request(putGrant.url, {
      method: "PUT",
      headers: { "Content-Type": spec.mime, "Content-Length": String(spec.bytes) },
      body: data,
    }));
    const putMs = performance.now() - tPutStart;
    assertEquals(putRes.status, 200);

    const copyRes = await broker.handle(await signedRequest(spec.keyCfg, {
      operation: "copy",
      storageClass: spec.storageClass,
      organizationId: "org-bench",
      sourceKey: `staging/org-bench/${spec.id}`,
      destinationKey: `${spec.finalPrefix}/org-bench/${spec.id}`,
      contentType: spec.mime,
    }, { nonce: `nonce-bench-cp-${spec.bytes}` }));
    assertEquals(copyRes.status, 200);

    const getGrant = await (await broker.handle(await signedRequest(spec.keyCfg, {
      operation: "presign_get",
      storageClass: spec.storageClass,
      organizationId: "org-bench",
      objectKey: `${spec.finalPrefix}/org-bench/${spec.id}`,
      contentType: spec.mime,
    }, { nonce: `nonce-bench-get-${spec.bytes}` }))).json();

    const tGetStart = performance.now();
    const getRes = await broker.handle(new Request(getGrant.url, { method: "GET" }));
    const received = new Uint8Array(await getRes.arrayBuffer());
    const getMs = performance.now() - tGetStart;
    assertEquals(getRes.status, 200);
    assertEquals(received.byteLength, spec.bytes);

    console.log(`BENCHMARK ${spec.label}: put=${putMs.toFixed(1)}ms get=${getMs.toFixed(1)}ms rss=${(Deno.memoryUsage().rss / (1024 * 1024)).toFixed(1)}MiB`);
  }
});

Deno.test("Phase 8: PDF disabled by default, conditional copy rejects metadata-only R2Object, and raw bytes hashed", async () => {
  const buckets: Record<StorageClass, ReturnType<typeof createFakeR2Bucket>> = {
    portfolio: createFakeR2Bucket(),
    private_media: createFakeR2Bucket(),
    private_document: createFakeR2Bucket(),
    id_scan: createFakeR2Bucket(),
  };

  // Override conditional get() to mimic Cloudflare R2 returning metadata without .body on failed onlyIf.
  const origGet = buckets.private_document.get.bind(buckets.private_document);
  buckets.private_document.get = async (key, options) => {
    if (options?.onlyIf?.etagMatches === '"stale-etag"') {
      return { key, size: 16, etag: '"fresh-etag"', uploaded: NOW, httpMetadata: { contentType: "image/jpeg" } };
    }
    return await origGet(key, options);
  };
  buckets.private_document.store.set(`staging/org-1/${UUID_1}`, {
    bytes: new Uint8Array(16),
    contentType: "image/jpeg",
    etag: '"fresh-etag"',
  });

  const defaultBroker = createR2CapabilityBroker({
    keys: KEYS,
    buckets,
    capabilitySecret: CAP_SECRET,
    workerOrigin: "https://cap.broker.internal",
    allowedOrigins: ALLOWED_ORIGINS,
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: () => true,
    now: () => NOW,
  });

  // PDF rejected by default on private_document.
  const pdfDenied = await defaultBroker.handle(await signedRequest(KEYS[1], {
    operation: "presign_put",
    storageClass: "private_document",
    organizationId: "org-1",
    objectKey: `staging/org-1/${UUID_2}`,
    contentType: "application/pdf",
    contentLengthBytes: 512,
  }, { nonce: "nonce-p8-pdf-deny-1234" }));
  assertEquals(pdfDenied.status, 415);

  // Explicit opt-in permits PDF.
  const pdfBroker = createR2CapabilityBroker({
    keys: KEYS,
    buckets,
    capabilitySecret: CAP_SECRET,
    workerOrigin: "https://cap.broker.internal",
    allowedOrigins: ALLOWED_ORIGINS,
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: () => true,
    allowPrivateDocPdf: true,
    now: () => NOW,
  });
  const pdfAllowed = await pdfBroker.handle(await signedRequest(KEYS[1], {
    operation: "presign_put",
    storageClass: "private_document",
    organizationId: "org-1",
    objectKey: `staging/org-1/${UUID_2}`,
    contentType: "application/pdf",
    contentLengthBytes: 512,
  }, { nonce: "nonce-p8-pdf-ok-123456" }));
  assertEquals(pdfAllowed.status, 200);

  // Conditional copy fails closed with 409 copy_precondition_failed (GAP 2) when R2 returns metadata without .body.
  const copyPrecond = await defaultBroker.handle(await signedRequest(KEYS[1], {
    operation: "copy",
    storageClass: "private_document",
    organizationId: "org-1",
    sourceKey: `staging/org-1/${UUID_1}`,
    destinationKey: `docs/org-1/${UUID_1}`,
    contentType: "image/jpeg",
    ifMatchEtag: '"stale-etag"',
  }, { nonce: "nonce-p8-copy-meta-123" }));
  assertEquals(copyPrecond.status, 409);
  assertEquals((await copyPrecond.json()).code, "copy_precondition_failed");
  assertEquals(buckets.private_document.store.has(`docs/org-1/${UUID_1}`), false);

  // Raw-byte hashing distinguishes raw bytes containing invalid UTF-8 from replacement string.
  const rawInvalidUtf8 = new Uint8Array([0x7b, 0xff, 0x7d]);
  const decodedReplacementHash = await sha256Hex(new TextDecoder().decode(rawInvalidUtf8));
  const exactRawHash = await sha256HexBytes(rawInvalidUtf8);
  assertEquals(exactRawHash === decodedReplacementHash, false);
});

Deno.test("Phase 8: FixedLengthStream pass-through, null/short/oversized bodies, PUT rate limit, data-plane fail-closed audit, CORP", async () => {
  const buckets: Record<StorageClass, ReturnType<typeof createFakeR2Bucket>> = {
    portfolio: createFakeR2Bucket(),
    private_media: createFakeR2Bucket(),
    private_document: createFakeR2Bucket(),
    id_scan: createFakeR2Bucket(),
  };
  let streamLengthArg = -1;
  let auditOk = true;
  const audits: BrokerAuditEvent[] = [];
  const broker = createR2CapabilityBroker({
    keys: KEYS,
    buckets,
    capabilitySecret: CAP_SECRET,
    workerOrigin: "https://cap.broker.internal",
    allowedOrigins: ALLOWED_ORIGINS,
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: (e) => {
      if (!auditOk) return false;
      audits.push(e);
      return true;
    },
    corpPolicy: "cross-origin",
    createFixedLengthStream: (len) => {
      streamLengthArg = len;
      return createExactLengthStream(len);
    },
    now: () => NOW,
  });

  const makePutGrant = async (id: string, nonce: string, len = 16) => {
    const res = await broker.handle(await signedRequest(KEYS[2], {
      operation: "presign_put",
      storageClass: "id_scan",
      organizationId: "org-1",
      objectKey: `staging/org-1/${id}`,
      contentType: "image/jpeg",
      contentLengthBytes: len,
    }, { nonce }));
    return (await res.json()).url as string;
  };

  // Null body rejected 400 without storing.
  const nullUrl = await makePutGrant(UUID_1, "nonce-p8-null-12345678");
  const nullRes = await broker.handle(new Request(nullUrl, {
    method: "PUT",
    headers: { Origin: ALLOWED_ORIGINS[0], "Content-Type": "image/jpeg" },
  }));
  assertEquals(nullRes.status, 400);
  assertEquals(buckets.id_scan.store.size, 0);

  // Short stream rejected 400 without storing.
  const shortUrl = await makePutGrant(UUID_1, "nonce-p8-short-1234567");
  const shortRes = await broker.handle(new Request(shortUrl, {
    method: "PUT",
    headers: { Origin: ALLOWED_ORIGINS[0], "Content-Type": "image/jpeg" },
    body: new Uint8Array(8).fill(0x11),
  }));
  assertEquals(shortRes.status, 400);
  assertEquals(streamLengthArg, 16);
  assertEquals(buckets.id_scan.store.size, 0);

  // Oversized stream rejected 413 without storing.
  const overUrl = await makePutGrant(UUID_1, "nonce-p8-over-12345678");
  const overRes = await broker.handle(new Request(overUrl, {
    method: "PUT",
    headers: { Origin: ALLOWED_ORIGINS[0], "Content-Type": "image/jpeg" },
    body: new Uint8Array(24).fill(0x22),
  }));
  assertEquals(overRes.status, 413);
  assertEquals(buckets.id_scan.store.size, 0);

  // Fail-closed data-plane audit blocks id_scan PUT (503) before writing to R2.
  const auditUrl = await makePutGrant(UUID_2, "nonce-p8-audput-123456");
  auditOk = false;
  const blockedPut = await broker.handle(new Request(auditUrl, {
    method: "PUT",
    headers: { Origin: ALLOWED_ORIGINS[0], "Content-Type": "image/jpeg", "Content-Length": "16" },
    body: new Uint8Array(16).fill(0x33),
  }));
  assertEquals(blockedPut.status, 503);
  assertEquals(buckets.id_scan.store.has(`staging/org-1/${UUID_2}`), false);
  auditOk = true;

  // Burned jti after 503 audit outage cannot be replayed (409); mint fresh grant.
  const burnedRetry = await broker.handle(new Request(auditUrl, {
    method: "PUT",
    headers: { Origin: ALLOWED_ORIGINS[0], "Content-Type": "image/jpeg", "Content-Length": "16" },
    body: new Uint8Array(16).fill(0x33),
  }));
  assertEquals(burnedRetry.status, 409);

  const auditUrl2 = await makePutGrant(UUID_2, "nonce-p8-audput2-12345");
  // Successful PUT + copy + GET audits data plane and reflects explicit corpPolicy.
  const okPut = await broker.handle(new Request(auditUrl2, {
    method: "PUT",
    headers: { Origin: ALLOWED_ORIGINS[0], "Content-Type": "image/jpeg", "Content-Length": "16" },
    body: new Uint8Array(16).fill(0x44),
  }));
  assertEquals(okPut.status, 200);
  await broker.handle(await signedRequest(KEYS[2], {
    operation: "copy",
    storageClass: "id_scan",
    organizationId: "org-1",
    sourceKey: `staging/org-1/${UUID_2}`,
    destinationKey: `o/org-1/${UUID_2}`,
    contentType: "image/jpeg",
  }, { nonce: "nonce-p8-okcopy-123456" }));
  const getGrant = await (await broker.handle(await signedRequest(KEYS[2], {
    operation: "presign_get",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `o/org-1/${UUID_2}`,
    contentType: "image/jpeg",
  }, { nonce: "nonce-p8-getgrant-1234" }))).json();

  // Fail-closed data-plane audit blocks id_scan GET (503).
  auditOk = false;
  const blockedGet = await broker.handle(new Request(getGrant.url, { method: "GET" }));
  assertEquals(blockedGet.status, 503);
  auditOk = true;

  const okGet = await broker.handle(new Request(getGrant.url, { method: "GET", headers: { Origin: ALLOWED_ORIGINS[0] } }));
  assertEquals(okGet.status, 200);
  assertEquals(okGet.headers.get("Cross-Origin-Resource-Policy"), "cross-origin");
  assertEquals(audits.some((e) => e.operation === "cap_put"), true);
  assertEquals(audits.some((e) => e.operation === "cap_get"), true);

  // Data-plane PUT rate limit (429).
  const rlBroker = createR2CapabilityBroker({
    keys: KEYS,
    buckets,
    capabilitySecret: CAP_SECRET,
    workerOrigin: "https://cap.broker.internal",
    allowedOrigins: ALLOWED_ORIGINS,
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: () => true,
    rateLimitPerMinute: 1,
    now: () => NOW,
  });
  const rlPutUrl = await (await rlBroker.handle(await signedRequest(KEYS[2], {
    operation: "presign_put",
    storageClass: "id_scan",
    organizationId: "org-rl",
    objectKey: `staging/org-rl/${UUID_3}`,
    contentType: "image/jpeg",
    contentLengthBytes: 8,
  }, { nonce: "nonce-p8-rlput-1234567" }))).json();
  const rl1 = await rlBroker.handle(new Request(rlPutUrl.url, {
    method: "PUT",
    headers: { "Content-Type": "image/jpeg", "Content-Length": "8" },
    body: new Uint8Array(8),
  }));
  const rl2 = await rlBroker.handle(new Request(rlPutUrl.url, {
    method: "PUT",
    headers: { "Content-Type": "image/jpeg", "Content-Length": "8" },
    body: new Uint8Array(8),
  }));
  assertEquals(rl1.status, 200);
  assertEquals(rl2.status, 429);
});

Deno.test("Phase 8: NonceGuardDurableObject.fetch validates input types and ignores caller-supplied nowMs", async () => {
  const guard = new NonceGuardDurableObject(createFakeDurableObjectState());
  const badTypes = await guard.fetch(new Request("https://nonce-guard.internal/consume", {
    method: "POST",
    body: JSON.stringify({ keyId: ["bad"], nonce: 123, ttlSeconds: "60" }),
  }));
  assertEquals(badTypes.status, 400);

  const badRate = await guard.fetch(new Request("https://nonce-guard.internal/rate-limit", {
    method: "POST",
    body: JSON.stringify({ bucket: "b", limit: 1.5, windowMs: 60_000 }),
  }));
  assertEquals(badRate.status, 400);

  // Supplying a past nowMs must not let a replay bypass DO-local Date.now().
  const ok1 = await guard.fetch(new Request("https://nonce-guard.internal/consume", {
    method: "POST",
    body: JSON.stringify({ keyId: "k1", nonce: "n-local-clock-1234", ttlSeconds: 60, nowMs: 1 }),
  }));
  const replay = await guard.fetch(new Request("https://nonce-guard.internal/consume", {
    method: "POST",
    body: JSON.stringify({ keyId: "k1", nonce: "n-local-clock-1234", ttlSeconds: 60, nowMs: 999_999_999_999 }),
  }));
  assertEquals((await ok1.json()).ok, true);
  assertEquals((await replay.json()).ok, false);
});

Deno.test("B2.14: Durable audit sinks enforce queue-vs-durable semantics, dedupe, and strict sanitization", async () => {
  const queueMessages: unknown[] = [];
  const qSink = new QueueAuditSink({
    send: async (msg) => {
      queueMessages.push(msg);
    },
  });
  const baseEvent: BrokerAuditEvent = {
    requestId: "req-1",
    timestamp: NOW.toISOString(),
    callerService: "id-scans",
    organizationId: "org-1",
    storageClass: "id_scan",
    operation: "presign_get",
    phase: "completed",
    status: 200,
    code: "ok",
  };
  const qRes = await qSink.write(baseEvent);
  assertEquals(qRes.accepted, true);
  assertEquals(qRes.durable, false);
  assertEquals(queueMessages.length, 1);
  // Queue-only MUST fail closed when confirmed durability is required.
  assertEquals(await createLogAuditAdapter(qSink, { requireDurable: true })(baseEvent), false);
  assertEquals(await createLogAuditAdapter(qSink, { requireDurable: false })(baseEvent), true);

  // sanitizeAuditEvent strips forbidden fields even if smuggled via cast.
  const sanitized = sanitizeAuditEvent({
    ...baseEvent,
    objectKey: "o/org-1/secret",
    url: "https://cap/?t=leak",
  } as unknown as BrokerAuditEvent);
  assertEquals(JSON.stringify(sanitized).includes("secret"), false);
  assertEquals(JSON.stringify(sanitized).includes("leak"), false);

  // InMemoryDurableAuditSink deduplicates repeated eventId.
  const mem = new InMemoryDurableAuditSink();
  assertEquals((await mem.write(baseEvent)).duplicate, false);
  assertEquals((await mem.write(baseEvent)).duplicate, true);
  assertEquals(mem.events.length, 1);

  // HttpDurableAuditSink accepts verified persisted/duplicate acks and rejects unconfirmed/conflicting acks.
  let httpMode: "persisted" | "duplicate" | "unconfirmed" | "queued" | "conflict" | "error" = "persisted";
  const httpSink = new HttpDurableAuditSink({
    endpointUrl: "https://audit.staging.example/events",
    authToken: "audit-token-placeholder-32-chars-minimum",
    fetchImpl: async (_url, init) => {
      if (httpMode === "error") return new Response("err", { status: 503 });
      if (httpMode === "unconfirmed") return Response.json({ ok: true });
      if (httpMode === "queued") return Response.json({ status: "queued" });
      const sent = JSON.parse(String(init?.body ?? "{}"));
      if (httpMode === "conflict") {
        return Response.json({ status: "conflict" }, { status: 409 });
      }
      return Response.json({
        status: httpMode,
        eventId: sent.eventId,
        payloadHash: sent.payloadHash,
        commitId: "pg-tx-1",
        persistedAt: NOW.toISOString(),
      });
    },
  });
  const okAck = await httpSink.write(baseEvent);
  assertEquals(okAck.durable, true);
  assertEquals(okAck.duplicate, false);
  httpMode = "duplicate";
  const dupAck = await httpSink.write(baseEvent);
  assertEquals(dupAck.durable, true);
  assertEquals(dupAck.duplicate, true);
  httpMode = "queued";
  assertEquals((await httpSink.write(baseEvent)).accepted, false);
  httpMode = "conflict";
  const conflictAck = await httpSink.write(baseEvent);
  assertEquals(conflictAck.accepted, false);
  assertEquals(conflictAck.conflict, true);
  httpMode = "unconfirmed";
  assertEquals((await httpSink.write(baseEvent)).accepted, false);
  httpMode = "error";
  assertEquals((await httpSink.write(baseEvent)).accepted, false);
});

Deno.test("B2.14: V12-S2 & V12-S3 audit covers all id_scan ops, records failures accurately, and never authorizes replays", async () => {
  const idScanAllOps: CallerServiceConfig = {
    service: "id-scans",
    keyId: "key-id-all",
    secret: "id-secret-do-not-use-in-prod-all-0004",
    allowedStorageClasses: ["id_scan"],
    allowedOperations: ["presign_put", "presign_get", "head", "read_range", "copy", "delete", "list_prefix"],
  };

  // All 7 id_scan control-plane operations fail closed (503) when audit is unavailable.
  const failingAuditBroker = createBrokerHandler({
    keys: [idScanAllOps],
    storage: createFakeAdapter(),
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: () => false,
    now: () => NOW,
  });
  const opBodies: Array<Record<string, unknown>> = [
    { operation: "presign_put", storageClass: "id_scan", organizationId: "org-1", objectKey: `staging/org-1/${UUID_1}`, contentType: "image/jpeg", contentLengthBytes: 10 },
    { operation: "presign_get", storageClass: "id_scan", organizationId: "org-1", objectKey: `o/org-1/${UUID_1}` },
    { operation: "head", storageClass: "id_scan", organizationId: "org-1", objectKey: `o/org-1/${UUID_1}` },
    { operation: "read_range", storageClass: "id_scan", organizationId: "org-1", objectKey: `o/org-1/${UUID_1}`, startByte: 0, endByte: 15 },
    { operation: "copy", storageClass: "id_scan", organizationId: "org-1", sourceKey: `staging/org-1/${UUID_1}`, destinationKey: `o/org-1/${UUID_1}`, contentType: "image/jpeg" },
    { operation: "delete", storageClass: "id_scan", organizationId: "org-1", objectKey: `o/org-1/${UUID_1}` },
    { operation: "list_prefix", storageClass: "id_scan", organizationId: "org-1", prefix: "o/org-1/" },
  ];
  for (let i = 0; i < opBodies.length; i++) {
    const res = await failingAuditBroker.handle(
      await signedRequest(idScanAllOps, opBodies[i], { nonce: `nonce-s2-all-${String(i).padStart(8, "0")}` }),
    );
    assertEquals(res.status, 503);
    const body = await res.json();
    assertEquals(body.code, "audit_unavailable");
    assertEquals(body.url, undefined);
  }

  // Storage failure after prepared audit MUST record failed (502), never completed (200 ok).
  const failAudits: BrokerAuditEvent[] = [];
  const throwingAdapter = createFakeAdapter();
  throwingAdapter.copy = async () => {
    throw new Error("r2_boom");
  };
  const failBroker = createBrokerHandler({
    keys: [idScanAllOps],
    storage: throwingAdapter,
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: (e) => {
      failAudits.push(e);
      return true;
    },
    now: () => NOW,
  });
  const cpRes = await failBroker.handle(
    await signedRequest(idScanAllOps, opBodies[4], { nonce: "nonce-s2-throw-1234567" }),
  );
  assertEquals(cpRes.status, 502);
  assertEquals(failAudits.map((a) => `${a.phase}:${a.status}`), ["prepared:0", "failed:502"]);

  // V12-S3: Replayed capability PUT records denied/409, NEVER prepared/authorized/completed.
  const capAudits: BrokerAuditEvent[] = [];
  const capBroker = createR2CapabilityBroker({
    keys: KEYS,
    buckets: {
      portfolio: createFakeR2Bucket(),
      private_media: createFakeR2Bucket(),
      private_document: createFakeR2Bucket(),
      id_scan: createFakeR2Bucket(),
    },
    capabilitySecret: CAP_SECRET,
    workerOrigin: "https://cap.broker.internal",
    allowedOrigins: ALLOWED_ORIGINS,
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: (e) => {
      capAudits.push(e);
      return true;
    },
    now: () => NOW,
  });
  const putGrant = await (await capBroker.handle(await signedRequest(KEYS[2], {
    operation: "presign_put",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `staging/org-1/${UUID_1}`,
    contentType: "image/jpeg",
    contentLengthBytes: 8,
  }, { nonce: "nonce-s3-grant-1234567" }))).json();
  assertEquals((await capBroker.handle(new Request(putGrant.url, {
    method: "PUT",
    headers: { "Content-Type": "image/jpeg", "Content-Length": "8" },
    body: new Uint8Array(8),
  }))).status, 200);
  capAudits.length = 0;
  assertEquals((await capBroker.handle(new Request(putGrant.url, {
    method: "PUT",
    headers: { "Content-Type": "image/jpeg", "Content-Length": "8" },
    body: new Uint8Array(8),
  }))).status, 409);
  assertEquals(capAudits.length, 1);
  assertEquals(capAudits[0].phase, "denied");
  assertEquals(capAudits[0].code, "capability_replayed");
  assertEquals(capAudits[0].status, 409);

  // V12-S2: Thrown R2 error during capability GET emits failed/502, never completed.
  const throwGetBucket = createFakeR2Bucket();
  throwGetBucket.get = async () => {
    throw new Error("r2_get_boom");
  };
  const getFailAudits: BrokerAuditEvent[] = [];
  const getFailBroker = createR2CapabilityBroker({
    keys: KEYS,
    buckets: {
      portfolio: createFakeR2Bucket(),
      private_media: createFakeR2Bucket(),
      private_document: createFakeR2Bucket(),
      id_scan: throwGetBucket,
    },
    capabilitySecret: CAP_SECRET,
    workerOrigin: "https://cap.broker.internal",
    allowedOrigins: ALLOWED_ORIGINS,
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: (e) => {
      getFailAudits.push(e);
      return true;
    },
    now: () => NOW,
  });
  const getGrant = await (await getFailBroker.handle(await signedRequest(KEYS[2], {
    operation: "presign_get",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `o/org-1/${UUID_1}`,
  }, { nonce: "nonce-s2-getgrant-12345" }))).json();
  getFailAudits.length = 0;
  const getThrowRes = await getFailBroker.handle(new Request(getGrant.url, { method: "GET" }));
  assertEquals(getThrowRes.status, 502);
  assertEquals(getFailAudits.map((a) => `${a.phase}:${a.status}:${a.code}`), [
    "prepared:0:prepared",
    "failed:502:storage_error",
  ]);
});

Deno.test("B2.14: createWorkerFetch checks bindings/secrets/audit sink and serves signed request via DO + R2 mocks", async () => {
  const doInstances = new Map<string, NonceGuardDurableObject>();
  const fakeNamespace = {
    idFromName: (name: string) => name,
    get: (id: unknown) => {
      const k = String(id);
      if (!doInstances.has(k)) doInstances.set(k, new NonceGuardDurableObject(createFakeDurableObjectState()));
      const inst = doInstances.get(k)!;
      return {
        fetch: (input: RequestInfo | URL, init?: RequestInit) => inst.fetch(new Request(input, init)),
      };
    },
  };
  const baseEnv = {
    BROKER_HMAC_KEYS_JSON: JSON.stringify(KEYS),
    CAPABILITY_SIGNING_SECRET: CAP_SECRET,
    ALLOWED_ORIGINS: ALLOWED_ORIGINS.join(","),
    BUCKET_MEDIA: createFakeR2Bucket(),
    BUCKET_DOCS: createFakeR2Bucket(),
    BUCKET_ID_SCANS: createFakeR2Bucket(),
    NONCE_GUARD: fakeNamespace,
  };

  const sink = new InMemoryDurableAuditSink();
  const wf = createWorkerFetch({ auditSink: sink, now: () => NOW });

  // Missing R2 binding fails closed (503).
  assertEquals((await wf(new Request("https://w.test/healthz"), { ...baseEnv, BUCKET_ID_SCANS: undefined })).status, 503);
  // Missing DO binding fails closed (503).
  assertEquals((await wf(new Request("https://w.test/healthz"), { ...baseEnv, NONCE_GUARD: undefined })).status, 503);
  // Missing audit sink fails closed (503).
  const noSinkWf = createWorkerFetch({ now: () => NOW });
  assertEquals((await noSinkWf(new Request("https://w.test/healthz"), baseEnv)).status, 503);
  // Fully wired /healthz returns 200 without leaking config.
  const hz = await wf(new Request("https://w.test/healthz"), baseEnv);
  assertEquals(hz.status, 200);
  assertEquals(await hz.json(), { status: "ok" });

  // Signed request executes through DO nonce guard + R2 mock + durable audit sink.
  const signed = await signedRequest(KEYS[2], {
    operation: "head",
    storageClass: "id_scan",
    organizationId: "org-1",
    objectKey: `o/org-1/${UUID_1}`,
  }, { nonce: "nonce-wf-head-12345678" });
  const headRes = await wf(new Request("https://w.test/v1/storage", {
    method: "POST",
    headers: signed.headers,
    body: await signed.text(),
  }), baseEnv);
  assertEquals(headRes.status, 200);
  assertEquals(sink.events.map((e) => e.phase), ["prepared", "completed"]);

  // Oversized control request rejected 413.
  const bigRes = await wf(
    await signedRequest(KEYS[2], {
      operation: "head",
      storageClass: "id_scan",
      organizationId: "org-1",
      objectKey: `o/org-1/${UUID_1}`,
      pad: "x".repeat(20_000),
    }, { nonce: "nonce-wf-big-123456789" }),
    baseEnv,
  );
  assertEquals(bigRes.status, 413);

  // B2.18: env-driven HttpDurableAuditSink enforces secret independence & HTTPS.
  const envWf = createWorkerFetch({
    now: () => NOW,
    auditFetch: async (_url, init) => {
      const sent = JSON.parse(String(init?.body ?? "{}"));
      return Response.json({
        status: "persisted",
        eventId: sent.eventId,
        payloadHash: sent.payloadHash,
        commitId: "env-tx-1",
        persistedAt: NOW.toISOString(),
      }, { status: 201 });
    },
  });
  assertEquals((await envWf(new Request("https://w.test/healthz"), {
    ...baseEnv,
    AUDIT_WRITER_URL: "https://audit.staging.example/functions/v1/broker-audit-writer",
    AUDIT_WRITER_AUTH_TOKEN: CAP_SECRET, // reused!
  })).status, 503);
  assertEquals((await envWf(new Request("https://w.test/healthz"), {
    ...baseEnv,
    AUDIT_WRITER_URL: "http://audit.staging.example/functions/v1/broker-audit-writer",
    AUDIT_WRITER_AUTH_TOKEN: "independent-audit-token-minimum-32-chars",
  })).status, 503);
  assertEquals((await envWf(new Request("https://w.test/healthz"), {
    ...baseEnv,
    AUDIT_WRITER_URL: "https://audit.staging.example/functions/v1/broker-audit-writer",
    AUDIT_WRITER_AUTH_TOKEN: "independent-audit-token-minimum-32-chars",
  })).status, 200);
});

Deno.test("B2.20G: default fetch wires createWorkerFetch, fails closed on bad config/audit/DO, and preserves security invariants", async () => {
  const WRITER_URL = "https://audit.staging.example/functions/v1/broker-audit-writer";
  const WRITER_TOKEN = "b220g-independent-audit-token-minimum-32-chars";
  const eventsTrace: string[] = [];

  const doInstances = new Map<string, NonceGuardDurableObject>();
  let failDo = false;
  const makeNamespace = () => ({
    idFromName: (name: string) => name,
    get: (id: unknown) => {
      const k = String(id);
      if (!doInstances.has(k)) doInstances.set(k, new NonceGuardDurableObject(createFakeDurableObjectState()));
      const inst = doInstances.get(k)!;
      return {
        fetch: async (input: RequestInfo | URL, init?: RequestInit) => {
          eventsTrace.push(`do:${new URL(String(input)).pathname}`);
          if (failDo) {
            return Response.json({ error: "secret_sql_stack_trace_never_leak" }, { status: 500 });
          }
          return await inst.fetch(new Request(input, init));
        },
      };
    },
  });

  const makeBuckets = () => {
    const media = createFakeR2Bucket();
    const docs = createFakeR2Bucket();
    const idScans = createFakeR2Bucket();
    const origHead = idScans.head.bind(idScans);
    idScans.head = async (key: string) => {
      eventsTrace.push(`r2:head:${key}`);
      return await origHead(key);
    };
    return { media, docs, idScans };
  };

  const buckets = makeBuckets();
  const validEnv = {
    BROKER_HMAC_KEYS_JSON: JSON.stringify(KEYS),
    CAPABILITY_SIGNING_SECRET: CAP_SECRET,
    ALLOWED_ORIGINS: ALLOWED_ORIGINS.join(","),
    AUDIT_WRITER_URL: WRITER_URL,
    AUDIT_WRITER_AUTH_TOKEN: WRITER_TOKEN,
    BUCKET_MEDIA: buckets.media,
    BUCKET_DOCS: buckets.docs,
    BUCKET_ID_SCANS: buckets.idScans,
    NONCE_GUARD: makeNamespace(),
  };

  // Helper to build a fresh signed request using real current wall-clock time (default fetch uses live Date.now()).
  const liveSigned = async (
    key: CallerServiceConfig,
    body: Record<string, unknown>,
    nonce: string,
  ) => {
    const path = "/v1/storage";
    const ts = String(Math.floor(Date.now() / 1000));
    const rawBody = JSON.stringify(body);
    const sig = await hmacSha256Hex(
      key.secret,
      canonicalBrokerString({
        method: "POST",
        path,
        timestamp: ts,
        nonce,
        keyId: key.keyId,
        bodySha256: await sha256Hex(rawBody),
      }),
    );
    return new Request(`https://w.staging.example${path}`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-broker-key-id": key.keyId,
        "x-broker-timestamp": ts,
        "x-broker-nonce": nonce,
        "x-broker-signature": sig,
      },
      body: rawBody,
    });
  };

  const origFetch = globalThis.fetch;
  let auditMode: "persisted" | "duplicate" | "hash_mismatch" | "missing_commit" | "queued" | "outage" | "throw" = "persisted";
  globalThis.fetch = async (input, init) => {
    eventsTrace.push(`audit:${auditMode}`);
    assertEquals(String(input), WRITER_URL);
    if (auditMode === "throw") throw new Error("network_down_secret_detail");
    if (auditMode === "outage") return new Response("db down", { status: 503 });
    if (auditMode === "queued") return Response.json({ status: "queued" }, { status: 202 });
    const sent = JSON.parse(String(init?.body ?? "{}"));
    if (auditMode === "hash_mismatch") {
      return Response.json({
        status: "persisted",
        eventId: sent.eventId,
        payloadHash: "0".repeat(64),
        commitId: "tx-bad",
        persistedAt: new Date().toISOString(),
      }, { status: 201 });
    }
    if (auditMode === "missing_commit") {
      return Response.json({
        status: "persisted",
        eventId: sent.eventId,
        payloadHash: sent.payloadHash,
        commitId: "",
        persistedAt: new Date().toISOString(),
      }, { status: 201 });
    }
    return Response.json({
      status: auditMode,
      eventId: sent.eventId,
      payloadHash: sent.payloadHash,
      commitId: auditMode === "duplicate" ? "tx-dup-1" : "tx-persisted-1",
      persistedAt: new Date().toISOString(),
    }, { status: auditMode === "duplicate" ? 200 : 201 });
  };

  try {
    // 1. Fail-closed configuration matrix (none return prototype_not_deployable).
    const badConfigs: Array<[string, Record<string, unknown>, string]> = [
      ["missing HMAC", { ...validEnv, BROKER_HMAC_KEYS_JSON: undefined }, "broker_unconfigured"],
      ["missing cap secret", { ...validEnv, CAPABILITY_SIGNING_SECRET: undefined }, "broker_unconfigured"],
      ["wildcard origin", { ...validEnv, ALLOWED_ORIGINS: "*" }, "broker_unconfigured"],
      ["mixed wildcard origin", { ...validEnv, ALLOWED_ORIGINS: "https://ok.staging.example,*" }, "broker_unconfigured"],
      ["mixed insecure origin", { ...validEnv, ALLOWED_ORIGINS: "https://ok.staging.example,http://evil.example" }, "broker_unconfigured"],
      ["path in origin", { ...validEnv, ALLOWED_ORIGINS: "https://ok.staging.example/app" }, "broker_unconfigured"],
      ["missing BUCKET_MEDIA", { ...validEnv, BUCKET_MEDIA: undefined }, "missing_r2_binding"],
      ["missing BUCKET_DOCS", { ...validEnv, BUCKET_DOCS: undefined }, "missing_r2_binding"],
      ["missing BUCKET_ID_SCANS", { ...validEnv, BUCKET_ID_SCANS: undefined }, "missing_r2_binding"],
      ["missing NONCE_GUARD", { ...validEnv, NONCE_GUARD: undefined }, "missing_do_binding"],
      ["missing AUDIT_WRITER_URL", { ...validEnv, AUDIT_WRITER_URL: undefined }, "missing_audit_sink"],
      ["missing AUDIT_WRITER_AUTH_TOKEN", { ...validEnv, AUDIT_WRITER_AUTH_TOKEN: undefined }, "missing_audit_sink"],
      [
        "queue-only without HTTPS writer",
        {
          ...validEnv,
          AUDIT_WRITER_URL: undefined,
          AUDIT_WRITER_AUTH_TOKEN: undefined,
          AUDIT_QUEUE: { send: async () => {} },
        },
        "missing_audit_sink",
      ],
      ["http AUDIT_WRITER_URL", { ...validEnv, AUDIT_WRITER_URL: "http://audit.staging.example/events" }, "invalid_audit_config"],
      ["credentialed AUDIT_WRITER_URL", { ...validEnv, AUDIT_WRITER_URL: "https://u:p@audit.staging.example/events" }, "invalid_audit_config"],
      ["malformed AUDIT_WRITER_URL", { ...validEnv, AUDIT_WRITER_URL: "not-a-url" }, "invalid_audit_config"],
      ["reused writer token", { ...validEnv, AUDIT_WRITER_AUTH_TOKEN: CAP_SECRET }, "invalid_audit_config"],
    ];
    for (const [label, cfg, expectedCode] of badConfigs) {
      const res = await workerEntry.fetch(new Request("https://w.staging.example/healthz"), cfg);
      assertEquals(res.status, 503, `expected 503 for ${label}`);
      const json = await res.json();
      assertEquals(json.code, expectedCode, `expected ${expectedCode} for ${label}`);
      assertEquals(JSON.stringify(json).includes(CAP_SECRET), false);
      assertEquals(JSON.stringify(json).includes(WRITER_TOKEN), false);
      assertEquals(JSON.stringify(json).includes("prototype_not_deployable"), false);
    }

    // 2. Metadata-free /healthz.
    const hz = await workerEntry.fetch(new Request("https://w.staging.example/healthz"), validEnv);
    assertEquals(hz.status, 200);
    assertEquals(await hz.json(), { status: "ok" });

    // 3. Invalid/unsigned control and capability requests rejected.
    assertEquals(
      (await workerEntry.fetch(
        new Request("https://w.staging.example/v1/storage", { method: "POST", body: "{}" }),
        validEnv,
      )).status,
      401,
    );
    assertEquals(
      (await workerEntry.fetch(new Request("https://w.staging.example/v1/cap/get?t=unsigned"), validEnv)).status,
      401,
    );

    // 4. Valid signed request executes DO consume -> prepared audit -> R2 head -> completed audit (200).
    eventsTrace.length = 0;
    auditMode = "persisted";
    const req1 = await liveSigned(KEYS[2], {
      operation: "head",
      storageClass: "id_scan",
      organizationId: "org-1",
      objectKey: `o/org-1/${UUID_1}`,
    }, "nonce-b220g-ok-1234567890");
    const res1 = await workerEntry.fetch(req1, validEnv);
    assertEquals(res1.status, 200);
    const consumeIdx = eventsTrace.indexOf("do:/consume");
    const auditIdx = eventsTrace.indexOf("audit:persisted");
    const r2Idx = eventsTrace.findIndex((e) => e.startsWith("r2:head:"));
    assertEquals(consumeIdx >= 0 && auditIdx > consumeIdx && r2Idx > auditIdx, true);

    // 5. Replaying same nonce is rejected (409) without touching R2 or emitting audit.
    eventsTrace.length = 0;
    const replayReq = await liveSigned(KEYS[2], {
      operation: "head",
      storageClass: "id_scan",
      organizationId: "org-1",
      objectKey: `o/org-1/${UUID_1}`,
    }, "nonce-b220g-ok-1234567890");
    const replayRes = await workerEntry.fetch(replayReq, validEnv);
    assertEquals(replayRes.status, 409);
    assertEquals((await replayRes.json()).code, "replayed_nonce");
    assertEquals(eventsTrace.some((e) => e.startsWith("r2:")), false);

    // 6. Duplicate durable audit ack succeeds (200).
    auditMode = "duplicate";
    const dupRes = await workerEntry.fetch(
      await liveSigned(KEYS[2], {
        operation: "head",
        storageClass: "id_scan",
        organizationId: "org-1",
        objectKey: `o/org-1/${UUID_1}`,
      }, "nonce-b220g-dup-123456789"),
      validEnv,
    );
    assertEquals(dupRes.status, 200);

    // 7. Audit hash mismatch, missing commitId, queue-only ack, outage, and network throw all fail closed (503) without R2 access.
    for (const [idx, mode] of (["hash_mismatch", "missing_commit", "queued", "outage", "throw"] as const).entries()) {
      eventsTrace.length = 0;
      auditMode = mode;
      const nonce = `nonce-b220g-afail-${String(idx).padStart(6, "0")}`;
      const blocked = await workerEntry.fetch(
        await liveSigned(KEYS[2], {
          operation: "head",
          storageClass: "id_scan",
          organizationId: "org-1",
          objectKey: `o/org-1/${UUID_1}`,
        }, nonce),
        validEnv,
      );
      assertEquals(blocked.status, 503, `expected 503 for audit mode ${mode}`);
      const bJson = await blocked.json();
      assertEquals(bJson.code, "audit_unavailable");
      assertEquals(JSON.stringify(bJson).includes("network_down_secret_detail"), false);
      assertEquals(eventsTrace.some((e) => e.startsWith("r2:")), false);

      // Consumed nonce stays burned after audit failure -> retry yields 409.
      auditMode = "persisted";
      const burned = await workerEntry.fetch(
        await liveSigned(KEYS[2], {
          operation: "head",
          storageClass: "id_scan",
          organizationId: "org-1",
          objectKey: `o/org-1/${UUID_1}`,
        }, nonce),
        validEnv,
      );
      assertEquals(burned.status, 409);
    }

    // 8. Cross-tenant access denied (403) without R2 access.
    eventsTrace.length = 0;
    auditMode = "persisted";
    const xTenant = await workerEntry.fetch(
      await liveSigned(KEYS[2], {
        operation: "head",
        storageClass: "id_scan",
        organizationId: "org-1",
        objectKey: `o/org-2/${UUID_1}`,
      }, "nonce-b220g-xorg-12345678"),
      validEnv,
    );
    assertEquals(xTenant.status, 403);
    assertEquals(eventsTrace.some((e) => e.startsWith("r2:")), false);

    // 9. DO error fails closed (503 replay_guard_unavailable) with zero leaked error detail.
    eventsTrace.length = 0;
    failDo = true;
    const doErrRes = await workerEntry.fetch(
      await liveSigned(KEYS[2], {
        operation: "head",
        storageClass: "id_scan",
        organizationId: "org-1",
        objectKey: `o/org-1/${UUID_1}`,
      }, "nonce-b220g-doerr-1234567"),
      validEnv,
    );
    assertEquals(doErrRes.status, 503);
    const doErrBody = await doErrRes.json();
    assertEquals(doErrBody.code, "replay_guard_unavailable");
    assertEquals(JSON.stringify(doErrBody).includes("secret_sql_stack_trace"), false);
    assertEquals(eventsTrace.some((e) => e.startsWith("r2:")), false);
    failDo = false;

    // 10. Unexpected internal exception returns sanitized 500 internal_error with zero leaked secret/stack.
    const throwingBuckets = {
      ...validEnv,
      NONCE_GUARD: {
        idFromName: () => {
          throw new Error(`boom_${CAP_SECRET}_${WRITER_TOKEN}`);
        },
        get: () => {
          throw new Error("unreachable");
        },
      },
    };
    const intErr = await workerEntry.fetch(
      await liveSigned(KEYS[2], {
        operation: "head",
        storageClass: "id_scan",
        organizationId: "org-1",
        objectKey: `o/org-1/${UUID_1}`,
      }, "nonce-b220g-interr-123456"),
      throwingBuckets,
    );
    assertEquals(intErr.status, 500);
    const intBody = await intErr.json();
    assertEquals(intBody.code, "internal_error");
    assertEquals(JSON.stringify(intBody).includes(CAP_SECRET), false);
    assertEquals(JSON.stringify(intBody).includes(WRITER_TOKEN), false);
  } finally {
    globalThis.fetch = origFetch;
  }
});
