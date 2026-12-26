import { assertEquals } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import {
  HttpDurableAuditSink,
  QueueAuditSink,
  createLogAuditAdapter,
} from "../../../workers/r2-signing-broker/src/audit.ts";
import type { BrokerAuditEvent } from "../../../workers/r2-signing-broker/src/broker.ts";
import {
  canonicalAuditJson,
  createBrokerAuditWriterHandler,
} from "./handler.ts";
import type { AuditStoreResult, ValidatedAuditRecord } from "./handler.ts";
import { sha256Hex } from "../shared/integration_security.ts";

const WRITER_TOKEN = "audit-writer-dedicated-token-do-not-use-prod-9999";
const NOW_ISO = "2026-12-26T18:00:00.000Z";

function makeInMemoryStore() {
  const rows = new Map<string, { event: ValidatedAuditRecord; commitId: string; persistedAt: string }>();
  let seq = 0;
  let failNext = false;
  let returnMalformed = false;
  return {
    rows,
    setFail(v: boolean) {
      failNext = v;
    },
    setMalformed(v: boolean) {
      returnMalformed = v;
    },
    async recordEvent(event: ValidatedAuditRecord): Promise<AuditStoreResult> {
      if (failNext) throw new Error("FATAL: relation secret_table leaked sql detail");
      if (returnMalformed) return { status: "persisted", eventId: "wrong", payloadHash: event.payloadHash, commitId: "", persistedAt: "bad" };
      const existing = rows.get(event.eventId);
      if (existing) {
        if (existing.event.payloadHash !== event.payloadHash) {
          return { status: "conflict", eventId: event.eventId };
        }
        return {
          status: "duplicate",
          eventId: event.eventId,
          payloadHash: existing.event.payloadHash,
          commitId: existing.commitId,
          persistedAt: existing.persistedAt,
        };
      }
      const rec = { event, commitId: `tx-uuid-${++seq}`, persistedAt: NOW_ISO };
      rows.set(event.eventId, rec);
      return {
        status: "persisted",
        eventId: event.eventId,
        payloadHash: event.payloadHash,
        commitId: rec.commitId,
        persistedAt: rec.persistedAt,
      };
    },
  };
}

async function signedEventBody(overrides: Record<string, unknown> = {}) {
  const base = {
    eventId: "req-w1:prepared:presign_get",
    requestId: "req-w1",
    timestamp: NOW_ISO,
    callerService: "id-scans",
    organizationId: "org-1",
    storageClass: "id_scan",
    operation: "presign_get",
    phase: "prepared" as const,
    status: 0,
    code: "prepared",
  };
  const payloadHash = await sha256Hex(canonicalAuditJson(base));
  return { schemaVersion: 1, payloadHash, ...base, ...overrides };
}

Deno.test("broker-audit-writer enforces HTTPS, auth, schema, hash, size, org allowlist, and redacted errors", async () => {
  const store = makeInMemoryStore();
  const handler = createBrokerAuditWriterHandler({
    authToken: WRITER_TOKEN,
    store,
    allowedOrganizations: new Set(["org-1", "unknown"]),
  });
  const body = await signedEventBody();

  // Method check (405).
  assertEquals((await handler(new Request("https://fn.test/broker-audit-writer", { method: "GET" }))).status, 405);

  // HTTPS required (403).
  assertEquals((await handler(new Request("http://fn.test/broker-audit-writer", { method: "POST" }))).status, 403);

  // Unconfigured / short token fails closed (503).
  const uncfg = createBrokerAuditWriterHandler({ authToken: "short", store });
  assertEquals((await uncfg(new Request("https://fn.test/broker-audit-writer", { method: "POST" }))).status, 503);

  // Missing / wrong bearer token (401).
  assertEquals((await handler(new Request("https://fn.test/broker-audit-writer", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  }))).status, 401);
  assertEquals((await handler(new Request("https://fn.test/broker-audit-writer", {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: "Bearer wrong-token-value-12345678901234567890" },
    body: JSON.stringify(body),
  }))).status, 401);

  const post = (payload: unknown, headers: Record<string, string> = {}) =>
    handler(new Request("https://fn.test/broker-audit-writer", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${WRITER_TOKEN}`,
        ...headers,
      },
      body: JSON.stringify(payload),
    }));

  // Non-JSON Content-Type (415).
  assertEquals((await handler(new Request("https://fn.test/broker-audit-writer", {
    method: "POST",
    headers: { "Content-Type": "text/plain", Authorization: `Bearer ${WRITER_TOKEN}` },
    body: JSON.stringify(body),
  }))).status, 415);

  // Oversized payload (413).
  assertEquals((await post({ ...body, pad: "x".repeat(5000) })).status, 413);

  // Forbidden / unexpected field (URL/objectKey smuggling -> 400).
  assertEquals((await post({ ...body, objectKey: "o/org-1/secret" })).status, 400);
  assertEquals((await post({ ...body, code: "https://r2.test/?t=leak" })).status, 400);

  // Invalid phase / timestamp / eventId correlation / payloadHash mismatch (400).
  assertEquals((await post(await signedEventBody({ phase: "authorized" }))).status, 400);
  assertEquals((await post(await signedEventBody({ timestamp: "not-iso" }))).status, 400);
  assertEquals((await post(await signedEventBody({ eventId: "other:prepared:presign_get" }))).status, 400);
  assertEquals((await post(await signedEventBody({ payloadHash: "a".repeat(64) }))).status, 400);
  assertEquals((await post(body, { "x-idempotency-key": "mismatch" })).status, 400);
  assertEquals((await post(body, { "x-audit-payload-sha256": "b".repeat(64) })).status, 400);

  // Org outside optional allowlist (403).
  assertEquals((await post(await signedEventBody({ organizationId: "org-2" }))).status, 403);

  // DB error sanitized (503, zero SQL details leaked).
  store.setFail(true);
  const dbErr = await post(body);
  assertEquals(dbErr.status, 503);
  assertEquals((await dbErr.text()).includes("secret_table"), false);
  store.setFail(false);

  // Malformed store outcome fails closed (503).
  store.setMalformed(true);
  assertEquals((await post(body)).status, 503);
});

Deno.test("HttpDurableAuditSink <-> broker-audit-writer end-to-end contract (persisted, duplicate, conflict, concurrent, queue)", async () => {
  const store = makeInMemoryStore();
  const handler = createBrokerAuditWriterHandler({ authToken: WRITER_TOKEN, store });
  const sink = new HttpDurableAuditSink({
    endpointUrl: "https://fn.test/broker-audit-writer",
    authToken: WRITER_TOKEN,
    fetchImpl: (input, init) => handler(new Request(input, init)),
  });

  const ev: BrokerAuditEvent = {
    requestId: "req-e2e-1",
    timestamp: NOW_ISO,
    callerService: "id-scans",
    organizationId: "org-1",
    storageClass: "id_scan",
    operation: "presign_get",
    phase: "prepared",
    status: 0,
    code: "prepared",
  };

  // Initial write -> 201 persisted.
  const r1 = await sink.write(ev);
  assertEquals(r1.accepted, true);
  assertEquals(r1.durable, true);
  assertEquals(r1.duplicate, false);

  // Exact duplicate -> 200 duplicate with same commitId.
  const r2 = await sink.write(ev);
  assertEquals(r2.accepted, true);
  assertEquals(r2.durable, true);
  assertEquals(r2.duplicate, true);
  assertEquals(r2.commitId, r1.commitId);

  // Conflicting duplicate -> 409 conflict, never overwrites existing row.
  const r3 = await sink.write({ ...ev, status: 200, code: "ok" });
  assertEquals(r3.accepted, false);
  assertEquals(r3.durable, false);
  assertEquals(r3.conflict, true);
  assertEquals(store.rows.get("req-e2e-1:prepared:presign_get")?.event.code, "prepared");

  // Concurrent exact duplicates -> 1 persisted, 7 duplicate, 1 stored row.
  const evConc: BrokerAuditEvent = { ...ev, requestId: "req-e2e-conc" };
  const conc = await Promise.all(Array.from({ length: 8 }, () => sink.write(evConc)));
  assertEquals(conc.filter((r) => r.durable && !r.duplicate).length, 1);
  assertEquals(conc.filter((r) => r.durable && r.duplicate).length, 7);
  assertEquals(new Set(conc.map((r) => r.commitId)).size, 1);

  // Queue acceptance alone is never durable.
  const qSink = new QueueAuditSink({ send: async () => {} });
  assertEquals(await createLogAuditAdapter(qSink, { requireDurable: true })(ev), false);
});
