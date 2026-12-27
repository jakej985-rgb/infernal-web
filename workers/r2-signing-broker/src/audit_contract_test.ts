import { assertEquals } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import {
  computeAuditPayloadHash,
  createLogAuditAdapter,
  HttpDurableAuditSink,
  InMemoryDurableAuditSink,
  prepareAuditPayload,
  QueueAuditSink,
  sanitizeAuditEvent,
} from "./audit.ts";
import {
  canonicalBrokerString,
  createBrokerHandler,
  createR2CapabilityBroker,
  hmacSha256Hex,
  InMemoryNonceStore,
  InMemoryRateLimiter,
  sha256HexBytes,
} from "./broker.ts";
import type {
  AuditFailureNotice,
  BrokerAuditEvent,
  BrokerStorageAdapter,
  CallerServiceConfig,
  R2BucketLike,
} from "./broker.ts";

const NOW = new Date("2026-12-26T18:00:00.000Z");
const UUID_1 = "11111111-1111-4111-8111-111111111111";
const CAP_SECRET = "cap-contract-secret-do-not-use-prod-9999";
const AUDIT_TOKEN = "audit-writer-token-do-not-use-prod-12345";
const ID_KEY: CallerServiceConfig = {
  service: "id-scans",
  keyId: "key-audit-id",
  secret: "hmac-audit-secret-do-not-use-prod-56789",
  allowedStorageClasses: ["id_scan"],
  allowedOperations: ["presign_put", "presign_get", "head", "read_range", "copy", "delete", "list_prefix"],
};

async function signedPost(body: Record<string, unknown>, nonce: string): Promise<Request> {
  const raw = JSON.stringify(body);
  const bytes = new TextEncoder().encode(raw);
  const ts = String(Math.floor(NOW.getTime() / 1000));
  const hash = await sha256HexBytes(bytes);
  const sig = await hmacSha256Hex(
    ID_KEY.secret,
    canonicalBrokerString({ method: "POST", path: "/v1/storage", timestamp: ts, nonce, keyId: ID_KEY.keyId, bodySha256: hash }),
  );
  return new Request("https://broker.test/v1/storage", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-broker-key-id": ID_KEY.keyId,
      "x-broker-timestamp": ts,
      "x-broker-nonce": nonce,
      "x-broker-signature": sig,
    },
    body: raw,
  });
}

function makeFakeBucket(): R2BucketLike & { store: Map<string, Uint8Array> } {
  const store = new Map<string, Uint8Array>();
  return {
    store,
    async head(key) {
      const b = store.get(key);
      if (!b) return null;
      return { key, size: b.length, etag: `"e-${b.length}"`, uploaded: NOW, httpMetadata: { contentType: "image/jpeg" } };
    },
    async get(key) {
      const b = store.get(key);
      if (!b) return null;
      return {
        key,
        size: b.length,
        etag: `"e-${b.length}"`,
        uploaded: NOW,
        httpMetadata: { contentType: "image/jpeg" },
        body: new ReadableStream({
          start(c) {
            c.enqueue(b.slice());
            c.close();
          },
        }),
        async arrayBuffer() {
          return b.slice().buffer;
        },
      };
    },
    async put(key, value) {
      if (value instanceof ReadableStream) {
        const reader = value.getReader();
        const chunks: Uint8Array[] = [];
        let total = 0;
        while (true) {
          const { done, value: chunk } = await reader.read();
          if (done) break;
          chunks.push(chunk);
          total += chunk.length;
        }
        const out = new Uint8Array(total);
        let offset = 0;
        for (const c of chunks) {
          out.set(c, offset);
          offset += c.length;
        }
        store.set(key, out);
      } else {
        store.set(key, new Uint8Array(value as ArrayBuffer));
      }
      return { key };
    },
    async delete(key) {
      store.delete(key);
    },
    async list({ prefix }) {
      const objects = [...store.entries()]
        .filter(([k]) => k.startsWith(prefix))
        .map(([key, b]) => ({ key, size: b.length, uploaded: NOW }));
      return { objects };
    },
  };
}

function makeFakeAdapter(): BrokerStorageAdapter {
  return {
    async presignPut({ now, ttlSeconds }) {
      return { url: "https://cap.test/put", expiresAt: new Date(now.getTime() + ttlSeconds * 1000).toISOString() };
    },
    async presignGet({ now, ttlSeconds }) {
      return { url: "https://cap.test/get", expiresAt: new Date(now.getTime() + ttlSeconds * 1000).toISOString() };
    },
    async head() {
      return { contentLength: 4, contentType: "image/jpeg", etag: '"e"', lastModified: NOW.toISOString() };
    },
    async readRange() {
      return new Uint8Array([1, 2, 3, 4]);
    },
    async copy() {},
    async delete() {},
    async listPrefix() {
      return [];
    },
  };
}

/** Local mock of a transactional append-only Postgres audit writer. */
function createMockWriter() {
  const rows = new Map<string, { payloadHash: string; commitId: string; persistedAt: string; body: Record<string, unknown> }>();
  let txSeq = 0;
  let mode: "normal" | "malformed" | "queued" | "wrong_event_id" | "bad_hash" | "fail_500" = "normal";
  const setMode = (m: typeof mode) => {
    mode = m;
  };
  const fetchImpl: typeof fetch = async (_url, init) => {
    const auth = new Headers(init?.headers).get("Authorization");
    if (auth !== `Bearer ${AUDIT_TOKEN}`) return Response.json({ error: "unauthorized" }, { status: 401 });
    if (mode === "fail_500") return Response.json({ error: "db_down" }, { status: 500 });
    if (mode === "malformed") return Response.json({ ok: true });
    if (mode === "queued") return Response.json({ status: "queued" }, { status: 202 });

    const body = JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>;
    const eventId = String(body.eventId ?? "");
    const payloadHash = String(body.payloadHash ?? "");
    const existing = rows.get(eventId);
    if (existing) {
      if (existing.payloadHash !== payloadHash) {
        return Response.json({ status: "conflict", eventId }, { status: 409 });
      }
      return Response.json({
        status: "duplicate",
        eventId: mode === "wrong_event_id" ? "other-event" : eventId,
        payloadHash: mode === "bad_hash" ? "0".repeat(64) : existing.payloadHash,
        commitId: existing.commitId,
        persistedAt: existing.persistedAt,
      });
    }
    const rec = { payloadHash, commitId: `tx-${++txSeq}`, persistedAt: NOW.toISOString(), body };
    rows.set(eventId, rec);
    return Response.json({
      status: "persisted",
      eventId: mode === "wrong_event_id" ? "other-event" : eventId,
      payloadHash: mode === "bad_hash" ? "0".repeat(64) : payloadHash,
      commitId: rec.commitId,
      persistedAt: rec.persistedAt,
    }, { status: 201 });
  };
  return { rows, setMode, fetchImpl };
}

Deno.test("B2.15 contract: HttpDurableAuditSink validates auth, eventId, payloadHash, commitId, conflicts, and rejects queue/malformed acks", async () => {
  const writer = createMockWriter();
  const sink = new HttpDurableAuditSink({
    endpointUrl: "https://audit.staging.example/v1/events",
    authToken: AUDIT_TOKEN,
    fetchImpl: writer.fetchImpl,
  });

  const base: BrokerAuditEvent = {
    requestId: "req-contract-1",
    timestamp: NOW.toISOString(),
    callerService: "id-scans",
    organizationId: "org-1",
    storageClass: "id_scan",
    operation: "presign_get",
    phase: "prepared",
    status: 0,
    code: "prepared",
  };

  // Validation rejects unsafe code/URL smuggling, bad timestamps, bad phases, bad tenant IDs.
  assertEquals(sanitizeAuditEvent({ ...base, code: "https://r2.test/?X-Amz-Signature=123" }), null);
  assertEquals(sanitizeAuditEvent({ ...base, organizationId: "../org-2" }), null);
  assertEquals(sanitizeAuditEvent({ ...base, timestamp: "not-a-date" }), null);
  assertEquals(sanitizeAuditEvent({ ...base, phase: "authorized" as never }), null);

  // Deterministic eventId & payloadHash stability across repeated preparation.
  const p1 = await prepareAuditPayload(base);
  const p2 = await prepareAuditPayload({ ...base });
  assertEquals(p1?.event.eventId, "req-contract-1:prepared:presign_get");
  assertEquals(p1?.payloadHash, p2?.payloadHash);
  assertEquals(p1?.payloadHash, await computeAuditPayloadHash(p1!.event));

  // Initial commit (persisted).
  const r1 = await sink.write(base);
  assertEquals(r1.accepted, true);
  assertEquals(r1.durable, true);
  assertEquals(r1.duplicate, false);
  assertEquals(r1.commitId, "tx-1");

  // Scenario 9: Duplicate with matching payload is idempotent.
  const rDup = await sink.write(base);
  assertEquals(rDup.accepted, true);
  assertEquals(rDup.durable, true);
  assertEquals(rDup.duplicate, true);
  assertEquals(rDup.commitId, "tx-1");
  assertEquals(writer.rows.size, 1);

  // Scenario 10: Duplicate with conflicting payload is rejected and never overwrites row.
  const rConflict = await sink.write({ ...base, status: 200, code: "ok" });
  assertEquals(rConflict.accepted, false);
  assertEquals(rConflict.durable, false);
  assertEquals(rConflict.conflict, true);
  assertEquals(rConflict.errorCode, "audit_payload_conflict");
  assertEquals(writer.rows.get(p1!.event.eventId!)?.body.code, "prepared");

  // Scenario 8: Malformed success, queued-only 202, mismatched eventId, mismatched payloadHash all fail closed.
  writer.setMode("malformed");
  assertEquals((await sink.write({ ...base, requestId: "req-m1" })).accepted, false);
  writer.setMode("queued");
  assertEquals((await sink.write({ ...base, requestId: "req-m2" })).accepted, false);
  writer.setMode("wrong_event_id");
  assertEquals((await sink.write({ ...base, requestId: "req-m3" })).accepted, false);
  writer.setMode("bad_hash");
  assertEquals((await sink.write({ ...base, requestId: "req-m4" })).accepted, false);
  writer.setMode("fail_500");
  assertEquals((await sink.write({ ...base, requestId: "req-m5" })).accepted, false);

  // QueueAuditSink NEVER reports durable: true.
  const qSink = new QueueAuditSink({ send: async () => {} });
  const qRes = await qSink.write(base);
  assertEquals(qRes.accepted, true);
  assertEquals(qRes.durable, false);
  assertEquals(await createLogAuditAdapter(qSink, { requireDurable: true })(base), false);
});

Deno.test("B2.15 integrity: all 10 Phase 4 audit lifecycle scenarios", async () => {
  // 1. Prepared succeeds, storage succeeds, completion succeeds.
  const s1Sink = new InMemoryDurableAuditSink();
  let seq = 0;
  const s1Broker = createBrokerHandler({
    keys: [ID_KEY],
    storage: makeFakeAdapter(),
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: createLogAuditAdapter(s1Sink, { requireDurable: true }),
    randomId: () => `req-int-${++seq}`,
    now: () => NOW,
  });
  const okRes = await s1Broker.handle(
    await signedPost({ operation: "head", storageClass: "id_scan", organizationId: "org-1", objectKey: `o/org-1/${UUID_1}` }, "nonce-int-00000001"),
  );
  assertEquals(okRes.status, 200);
  assertEquals(s1Sink.events.map((e) => `${e.phase}:${e.status}:${e.code}`), [
    "prepared:0:prepared",
    "completed:200:ok",
  ]);

  // 2. Prepared audit fails -> 503 audit_unavailable, storage never called, failure observed.
  let storageCalled = false;
  const failObs2: AuditFailureNotice[] = [];
  const s2Adapter = makeFakeAdapter();
  s2Adapter.presignGet = async () => {
    storageCalled = true;
    throw new Error("should_not_run");
  };
  const s2Sink = new InMemoryDurableAuditSink();
  s2Sink.failWrites = true;
  const s2Broker = createBrokerHandler({
    keys: [ID_KEY],
    storage: s2Adapter,
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: createLogAuditAdapter(s2Sink, { requireDurable: true }),
    onAuditFailure: (n) => failObs2.push(n),
    randomId: () => "req-int-prepfail",
    now: () => NOW,
  });
  const prepFailRes = await s2Broker.handle(
    await signedPost({ operation: "presign_get", storageClass: "id_scan", organizationId: "org-1", objectKey: `o/org-1/${UUID_1}` }, "nonce-int-00000002"),
  );
  assertEquals(prepFailRes.status, 503);
  assertEquals(storageCalled, false);
  assertEquals(failObs2.length, 1);
  assertEquals(failObs2[0].phase, "prepared");
  assertEquals(failObs2[0].reason, "returned_false");

  // 3. Storage fails after prepared audit -> prepared:0 + failed:502, never completed.
  const s3Sink = new InMemoryDurableAuditSink();
  const s3Adapter = makeFakeAdapter();
  s3Adapter.delete = async () => {
    throw new Error("r2_unavailable");
  };
  const s3Broker = createBrokerHandler({
    keys: [ID_KEY],
    storage: s3Adapter,
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: createLogAuditAdapter(s3Sink, { requireDurable: true }),
    randomId: () => "req-int-storfail",
    now: () => NOW,
  });
  const storFailRes = await s3Broker.handle(
    await signedPost({ operation: "delete", storageClass: "id_scan", organizationId: "org-1", objectKey: `o/org-1/${UUID_1}` }, "nonce-int-00000003"),
  );
  assertEquals(storFailRes.status, 502);
  assertEquals(s3Sink.events.map((e) => `${e.phase}:${e.status}`), ["prepared:0", "failed:502"]);

  // 4. Completion persistence fails -> storage side effect succeeded, ZERO false completed row, observable notice emitted.
  const s4Sink = new InMemoryDurableAuditSink();
  const failObs4: AuditFailureNotice[] = [];
  const s4Broker = createBrokerHandler({
    keys: [ID_KEY],
    storage: makeFakeAdapter(),
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: async (ev) => {
      if (ev.phase === "completed") {
        s4Sink.failWrites = true;
      }
      return await createLogAuditAdapter(s4Sink, { requireDurable: true })(ev);
    },
    onAuditFailure: (n) => failObs4.push(n),
    randomId: () => "req-int-compfail",
    now: () => NOW,
  });
  const compFailRes = await s4Broker.handle(
    await signedPost({ operation: "presign_get", storageClass: "id_scan", organizationId: "org-1", objectKey: `o/org-1/${UUID_1}` }, "nonce-int-00000004"),
  );
  assertEquals(compFailRes.status, 200);
  assertEquals(s4Sink.events.map((e) => e.phase), ["prepared"]);
  assertEquals(failObs4.length, 1);
  assertEquals(failObs4[0].phase, "completed");

  // 5. Duplicate completion retry is idempotent (same eventId + payloadHash).
  const compEvent: BrokerAuditEvent = {
    eventId: "req-int-compfail:completed:presign_get",
    requestId: "req-int-compfail",
    timestamp: NOW.toISOString(),
    callerService: "id-scans",
    organizationId: "org-1",
    storageClass: "id_scan",
    operation: "presign_get",
    phase: "completed",
    status: 200,
    code: "ok",
  };
  s4Sink.failWrites = false;
  assertEquals((await s4Sink.write(compEvent)).duplicate, false);
  assertEquals((await s4Sink.write(compEvent)).duplicate, true);
  assertEquals(s4Sink.events.filter((e) => e.phase === "completed").length, 1);

  // 6. Replay occurs (both control-plane nonce replay & capability PUT replay).
  const s6Sink = new InMemoryDurableAuditSink();
  const capBroker = createR2CapabilityBroker({
    keys: [ID_KEY],
    buckets: {
      portfolio: makeFakeBucket(),
      private_media: makeFakeBucket(),
      private_document: makeFakeBucket(),
      id_scan: makeFakeBucket(),
    },
    capabilitySecret: CAP_SECRET,
    workerOrigin: "https://cap.test",
    allowedOrigins: ["https://staging.example"],
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: createLogAuditAdapter(s6Sink, { requireDurable: true }),
    now: () => NOW,
  });
  const grantRes = await capBroker.handle(
    await signedPost({
      operation: "presign_put",
      storageClass: "id_scan",
      organizationId: "org-1",
      objectKey: `staging/org-1/${UUID_1}`,
      contentType: "image/jpeg",
      contentLengthBytes: 4,
    }, "nonce-int-00000006"),
  );
  assertEquals(grantRes.status, 200);
  const putUrl = (await grantRes.json()).url as string;
  // Control-plane replay rejected 409.
  assertEquals((await capBroker.handle(
    await signedPost({
      operation: "presign_put",
      storageClass: "id_scan",
      organizationId: "org-1",
      objectKey: `staging/org-1/${UUID_1}`,
      contentType: "image/jpeg",
      contentLengthBytes: 4,
    }, "nonce-int-00000006"),
  )).status, 409);
  // First PUT succeeds, second PUT emits denied/409 (zero extra prepared rows).
  assertEquals((await capBroker.handle(new Request(putUrl, {
    method: "PUT",
    headers: { "Content-Type": "image/jpeg", "Content-Length": "4" },
    body: new Uint8Array([1, 2, 3, 4]),
  }))).status, 200);
  const preparedBeforeReplay = s6Sink.events.filter((e) => e.operation === "cap_put" && e.phase === "prepared").length;
  assertEquals((await capBroker.handle(new Request(putUrl, {
    method: "PUT",
    headers: { "Content-Type": "image/jpeg", "Content-Length": "4" },
    body: new Uint8Array([1, 2, 3, 4]),
  }))).status, 409);
  const preparedAfterReplay = s6Sink.events.filter((e) => e.operation === "cap_put" && e.phase === "prepared").length;
  assertEquals(preparedAfterReplay, preparedBeforeReplay);
  assertEquals(s6Sink.events.some((e) => e.operation === "cap_put" && e.phase === "denied" && e.code === "capability_replayed"), true);

  // 7. Concurrent requests share an event boundary -> distinct eventIds, zero collision, 100% persisted.
  const s7Sink = new InMemoryDurableAuditSink();
  let cSeq = 0;
  const s7Broker = createBrokerHandler({
    keys: [ID_KEY],
    storage: makeFakeAdapter(),
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: createLogAuditAdapter(s7Sink, { requireDurable: true }),
    randomId: () => `req-conc-${++cSeq}`,
    now: () => NOW,
  });
  const concResults = await Promise.all(
    Array.from({ length: 8 }, (_, i) =>
      signedPost(
        { operation: "head", storageClass: "id_scan", organizationId: "org-1", objectKey: `o/org-1/${UUID_1}` },
        `nonce-conc-${String(i).padStart(8, "0")}`,
      ).then((r) => s7Broker.handle(r))
    ),
  );
  assertEquals(concResults.every((r) => r.status === 200), true);
  assertEquals(s7Sink.events.length, 16); // 8 prepared + 8 completed
  assertEquals(new Set(s7Sink.events.map((e) => e.eventId)).size, 16);

  // Verify conflicting payload against InMemoryDurableAuditSink also fails closed.
  const dupTarget = s7Sink.events[0];
  assertEquals((await s7Sink.write(dupTarget)).duplicate, true);
  const conflictTarget = await s7Sink.write({ ...dupTarget, code: "tampered" });
  assertEquals(conflictTarget.conflict, true);
  assertEquals(conflictTarget.accepted, false);
});

Deno.test("B2.20K: HttpDurableAuditSink default fetch preserves globalThis receiver (workerd Illegal invocation guard)", async () => {
  const writer = createMockWriter();
  const origFetch = globalThis.fetch;
  let receiverWasGlobal = false;
  let throwNetwork = false;
  let defaultFetchCalls = 0;

  // Mimics Cloudflare workerd: calling fetch with any receiver other than globalThis throws TypeError.
  globalThis.fetch = function (this: unknown, input: RequestInfo | URL, init?: RequestInit): Promise<Response> {
    if (this !== globalThis) {
      throw new TypeError("Illegal invocation: function called with incorrect this reference");
    }
    receiverWasGlobal = true;
    defaultFetchCalls += 1;
    if (throwNetwork) {
      return Promise.reject(new TypeError("network_unreachable"));
    }
    return writer.fetchImpl(input, init);
  };

  const base: BrokerAuditEvent = {
    requestId: "req-b220k-1",
    timestamp: NOW.toISOString(),
    callerService: "id-scans",
    organizationId: "org-1",
    storageClass: "id_scan",
    operation: "presign_put",
    phase: "prepared",
    status: 0,
    code: "prepared",
  };

  try {
    // 1 & 2. Default fetch preserves globalThis receiver and submits event successfully.
    const defaultSink = new HttpDurableAuditSink({
      endpointUrl: "https://audit.staging.example/v1/events",
      authToken: AUDIT_TOKEN,
    });
    const okRes = await defaultSink.write(base);
    assertEquals(receiverWasGlobal, true);
    assertEquals(defaultFetchCalls, 1);
    assertEquals(okRes.accepted, true);
    assertEquals(okRes.durable, true);
    assertEquals(okRes.duplicate, false);
    assertEquals(okRes.commitId, "tx-1");

    // 3. Explicitly injected fetchImpl continues to work without calling globalThis.fetch.
    let injectedCalls = 0;
    const injectedSink = new HttpDurableAuditSink({
      endpointUrl: "https://audit.staging.example/v1/events",
      authToken: AUDIT_TOKEN,
      fetchImpl: async (input, init) => {
        injectedCalls += 1;
        return await writer.fetchImpl(input, init);
      },
    });
    const injRes = await injectedSink.write({ ...base, requestId: "req-b220k-inj" });
    assertEquals(injRes.accepted, true);
    assertEquals(injRes.durable, true);
    assertEquals(injectedCalls, 1);
    assertEquals(defaultFetchCalls, 1);

    // 4. Network throw and HTTP 500 still return expected non-durable error codes.
    throwNetwork = true;
    const netFail = await defaultSink.write({ ...base, requestId: "req-b220k-net" });
    assertEquals(netFail.accepted, false);
    assertEquals(netFail.durable, false);
    assertEquals(netFail.errorCode, "audit_sink_unreachable");
    throwNetwork = false;

    writer.setMode("fail_500");
    const httpFail = await defaultSink.write({ ...base, requestId: "req-b220k-500" });
    assertEquals(httpFail.accepted, false);
    assertEquals(httpFail.durable, false);
    assertEquals(httpFail.errorCode, "http_500");

    // 5. Audit failure remains fail-closed: no capability URL minted and no R2 op performed.
    const idBucket = makeFakeBucket();
    let r2Touched = false;
    const origHead = idBucket.head.bind(idBucket);
    const origPut = idBucket.put.bind(idBucket);
    const origGet = idBucket.get.bind(idBucket);
    idBucket.head = async (k) => {
      r2Touched = true;
      return await origHead(k);
    };
    idBucket.put = async (k, v, o) => {
      r2Touched = true;
      return await origPut(k, v, o);
    };
    idBucket.get = async (k, o) => {
      r2Touched = true;
      return await origGet(k, o);
    };
    const broker = createR2CapabilityBroker({
      keys: [ID_KEY],
      buckets: {
        portfolio: makeFakeBucket(),
        private_media: makeFakeBucket(),
        private_document: makeFakeBucket(),
        id_scan: idBucket,
      },
      capabilitySecret: CAP_SECRET,
      workerOrigin: "https://cap.test",
      allowedOrigins: ["https://staging.example"],
      nonces: new InMemoryNonceStore(),
      rateLimiter: new InMemoryRateLimiter(),
      logAudit: createLogAuditAdapter(defaultSink, { requireDurable: true }),
      now: () => NOW,
    });
    const blockedRes = await broker.handle(
      await signedPost({
        operation: "presign_put",
        storageClass: "id_scan",
        organizationId: "org-1",
        objectKey: `staging/org-1/${UUID_1}`,
        contentType: "image/jpeg",
        contentLengthBytes: 1024,
      }, "nonce-b220k-failclosed-1"),
    );
    assertEquals(blockedRes.status, 503);
    const blockedBody = await blockedRes.json();
    assertEquals(blockedBody.code, "audit_unavailable");
    assertEquals(blockedBody.url, undefined);
    assertEquals(r2Touched, false);
  } finally {
    globalThis.fetch = origFetch;
  }
});
