// Durable audit abstraction & writer API contract for the V-12 Cloudflare Worker
// R2 capability broker.
//
// Core durability invariants:
//   * A successful queue enqueue (QueueAuditSink) is NOT confirmed durable
//     database persistence. QueueAuditSink ALWAYS returns
//     { accepted: true, durable: false }.
//   * Confirmed durability (HttpDurableAuditSink) requires an authenticated,
//     explicit commit acknowledgement echoing eventId, canonical payloadHash,
//     non-empty commitId, and valid ISO persistedAt.
//   * Duplicate eventIds are idempotent ONLY when payloadHash matches;
//     conflicting payloads return { accepted: false, durable: false,
//     conflict: true, errorCode: "audit_payload_conflict" } and never mutate
//     an existing durable record.
//   * Zero objectKey values, signed URLs, capability tokens, query strings, or
//     secrets are permitted in persisted audit payloads.
//   * Retention & cleanup guidance: retain id_scan audit records in append-only
//     storage per legal/compliance policy (do not auto-purge active legal holds);
//     schedule archival/cleanup strictly after retention expiry via ops job.

import type { BrokerAuditEvent, BrokerAuditPhase } from "./broker.ts";

export interface AuditWriteResult {
  accepted: boolean;
  /** True ONLY once confirmed in final durable storage (NOT merely queued). */
  durable: boolean;
  duplicate?: boolean;
  /** True when the writer detected an existing eventId with a different payloadHash. */
  conflict?: boolean;
  commitId?: string;
  persistedAt?: string;
  payloadHash?: string;
  errorCode?: string;
}

export interface PreparedAuditPayload {
  event: BrokerAuditEvent;
  payloadHash: string;
}

export interface AuditSink {
  readonly kind: "http_durable" | "queue" | "memory";
  write(event: BrokerAuditEvent): Promise<AuditWriteResult>;
}

export interface QueueBindingLike {
  send(message: unknown): Promise<void>;
}

const VALID_PHASES = new Set<BrokerAuditPhase>(["prepared", "completed", "failed", "denied"]);
const SAFE_TENANT_ID = /^(?:[A-Za-z0-9][A-Za-z0-9_-]{0,63}|unknown|invalid)$/;
const SAFE_REQUEST_ID = /^[A-Za-z0-9._:-]{1,96}$/;
const SAFE_EVENT_ID = /^[A-Za-z0-9._:-]{1,128}$/;
const SAFE_AUDIT_TOKEN = /^[A-Za-z0-9._:-]{1,64}$/;
const FORBIDDEN_AUDIT_KEYS = new Set([
  "objectKey",
  "object_key",
  "sourceKey",
  "destinationKey",
  "url",
  "signedUrl",
  "token",
  "secret",
  "signature",
  "authorization",
  "headers",
  "body",
]);

const encoder = new TextEncoder();

export function isValidAuditTenantId(orgId: unknown): orgId is string {
  return typeof orgId === "string" && SAFE_TENANT_ID.test(orgId);
}

function toHex(bytes: Uint8Array): string {
  return [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
}

/**
 * Fixed-key canonical JSON representation used to compute payloadHash so
 * writer idempotency checks cannot be fooled by key-order differences.
 */
export function canonicalAuditPayload(clean: BrokerAuditEvent): string {
  return JSON.stringify({
    eventId: clean.eventId,
    requestId: clean.requestId,
    timestamp: clean.timestamp,
    callerService: clean.callerService,
    organizationId: clean.organizationId,
    storageClass: clean.storageClass,
    operation: clean.operation,
    phase: clean.phase,
    status: clean.status,
    code: clean.code,
  });
}

export async function computeAuditPayloadHash(clean: BrokerAuditEvent): Promise<string> {
  const bytes = encoder.encode(canonicalAuditPayload(clean));
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return toHex(new Uint8Array(digest));
}

/**
 * Returns a strictly allowlisted, sanitized copy of a BrokerAuditEvent with
 * deterministic eventId correlation so downstream writers can deduplicate safely.
 */
export function sanitizeAuditEvent(event: BrokerAuditEvent): BrokerAuditEvent | null {
  if (!event || typeof event !== "object") return null;
  if (typeof event.requestId !== "string") return null;
  const requestId = event.requestId.trim();
  if (!SAFE_REQUEST_ID.test(requestId)) return null;
  if (!isValidAuditTenantId(event.organizationId)) return null;

  const timestamp = String(event.timestamp ?? "").trim();
  if (!timestamp || timestamp.length > 40 || !Number.isFinite(Date.parse(timestamp))) {
    return null;
  }

  const phase: BrokerAuditPhase = event.phase ?? "completed";
  if (!VALID_PHASES.has(phase)) return null;

  const callerService = String(event.callerService ?? "unknown").trim();
  const storageClass = String(event.storageClass ?? "unknown").trim();
  const operation = String(event.operation ?? "unknown").trim();
  const code = String(event.code ?? "unknown").trim();
  if (
    !SAFE_AUDIT_TOKEN.test(callerService) ||
    !SAFE_AUDIT_TOKEN.test(storageClass) ||
    !SAFE_AUDIT_TOKEN.test(operation) ||
    !SAFE_AUDIT_TOKEN.test(code)
  ) {
    return null;
  }

  if (!Number.isInteger(event.status) || event.status < 0 || event.status > 599) {
    return null;
  }

  const rawEventId = typeof event.eventId === "string" && event.eventId.trim()
    ? event.eventId.trim()
    : `${requestId}:${phase}:${operation}`;
  if (!SAFE_EVENT_ID.test(rawEventId)) return null;

  const clean: BrokerAuditEvent = {
    eventId: rawEventId,
    requestId,
    timestamp,
    callerService,
    organizationId: event.organizationId,
    storageClass,
    operation,
    phase,
    status: event.status,
    code,
  };

  for (const key of Object.keys(clean)) {
    if (FORBIDDEN_AUDIT_KEYS.has(key)) return null;
  }
  return clean;
}

export async function prepareAuditPayload(event: BrokerAuditEvent): Promise<PreparedAuditPayload | null> {
  const clean = sanitizeAuditEvent(event);
  if (!clean) return null;
  const payloadHash = await computeAuditPayloadHash(clean);
  return { event: clean, payloadHash };
}

/**
 * Cloudflare Queue-backed audit sink.
 *
 * IMPORTANT: Enqueueing onto a Queue is asynchronous delivery buffering — NOT
 * a confirmed durable Postgres INSERT. This sink ALWAYS returns
 * `{ accepted: true, durable: false }` so callers requiring confirmed final
 * persistence cannot mistake queue enqueue for database durability.
 */
export class QueueAuditSink implements AuditSink {
  readonly kind = "queue" as const;

  constructor(private readonly queue: QueueBindingLike) {}

  async write(event: BrokerAuditEvent): Promise<AuditWriteResult> {
    const prepared = await prepareAuditPayload(event);
    if (!prepared) return { accepted: false, durable: false, errorCode: "invalid_audit_event" };
    try {
      await this.queue.send({
        schemaVersion: 1,
        payloadHash: prepared.payloadHash,
        ...prepared.event,
      });
      return { accepted: true, durable: false, payloadHash: prepared.payloadHash };
    } catch {
      return { accepted: false, durable: false, errorCode: "queue_send_failed" };
    }
  }
}

/**
 * Synchronous HTTPS writer sink targeting an append-only durable audit service
 * (e.g., Hyperdrive-backed Postgres writer executing a transaction with
 * `INSERT INTO broker_audit_logs (event_id, payload_hash, ...) VALUES (...)
 * ON CONFLICT (event_id) DO NOTHING`, then verifying stored `payload_hash`).
 *
 * Does NOT blindly retry 4xx or payload conflicts. Callers may retry transient
 * 5xx/network failures ONLY with the identical eventId and payloadHash.
 */
export class HttpDurableAuditSink implements AuditSink {
  readonly kind = "http_durable" as const;
  private readonly endpointUrl: string;
  private readonly authToken: string;
  private readonly fetchImpl: typeof fetch;

  constructor(options: {
    endpointUrl: string;
    authToken: string;
    fetchImpl?: typeof fetch;
    allowInsecureLocalhost?: boolean;
  }) {
    const parsed = new URL(options.endpointUrl);
    const isLocalHttp = options.allowInsecureLocalhost === true &&
      parsed.protocol === "http:" &&
      (parsed.hostname === "127.0.0.1" || parsed.hostname === "localhost");
    if (parsed.protocol !== "https:" && !isLocalHttp) {
      throw new Error("audit_endpoint_must_be_https");
    }
    if (parsed.username || parsed.password) {
      throw new Error("audit_endpoint_no_credentials_in_url");
    }
    if (!options.authToken || options.authToken.trim().length < 32) {
      throw new Error("audit_auth_token_too_short");
    }
    this.endpointUrl = parsed.toString();
    this.authToken = options.authToken.trim();
    this.fetchImpl = options.fetchImpl ?? ((input, init) => globalThis.fetch(input, init));
  }

  async write(event: BrokerAuditEvent): Promise<AuditWriteResult> {
    const prepared = await prepareAuditPayload(event);
    if (!prepared) return { accepted: false, durable: false, errorCode: "invalid_audit_event" };
    const { event: clean, payloadHash } = prepared;
    try {
      const res = await this.fetchImpl(this.endpointUrl, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "Authorization": `Bearer ${this.authToken}`,
          "x-idempotency-key": clean.eventId!,
          "x-audit-payload-sha256": payloadHash,
        },
        body: JSON.stringify({ schemaVersion: 1, payloadHash, ...clean }),
      });

      if (res.status === 409) {
        return { accepted: false, durable: false, conflict: true, payloadHash, errorCode: "audit_payload_conflict" };
      }
      if (!res.ok) {
        return { accepted: false, durable: false, payloadHash, errorCode: `http_${res.status}` };
      }

      const body = await res.json().catch(() => null) as Record<string, unknown> | null;
      if (!body || typeof body !== "object" || Array.isArray(body)) {
        return { accepted: false, durable: false, payloadHash, errorCode: "unconfirmed_durability" };
      }
      if (body.status === "conflict") {
        return { accepted: false, durable: false, conflict: true, payloadHash, errorCode: "audit_payload_conflict" };
      }
      if (body.status !== "persisted" && body.status !== "duplicate") {
        return { accepted: false, durable: false, payloadHash, errorCode: "unconfirmed_durability" };
      }

      const ackEventId = typeof body.eventId === "string" ? body.eventId : "";
      const ackHash = typeof body.payloadHash === "string" ? body.payloadHash : "";
      const commitId = typeof body.commitId === "string" ? body.commitId.trim() : "";
      const persistedAt = typeof body.persistedAt === "string" ? body.persistedAt.trim() : "";

      if (ackEventId !== clean.eventId || !commitId || !persistedAt || !Number.isFinite(Date.parse(persistedAt))) {
        return { accepted: false, durable: false, payloadHash, errorCode: "unconfirmed_durability" };
      }
      if (ackHash !== payloadHash) {
        if (body.status === "duplicate") {
          return { accepted: false, durable: false, conflict: true, payloadHash, errorCode: "audit_payload_conflict" };
        }
        return { accepted: false, durable: false, payloadHash, errorCode: "unconfirmed_durability" };
      }

      return {
        accepted: true,
        durable: true,
        duplicate: body.status === "duplicate",
        commitId,
        persistedAt,
        payloadHash,
      };
    } catch {
      return { accepted: false, durable: false, payloadHash, errorCode: "audit_sink_unreachable" };
    }
  }
}

interface StoredAuditRecord {
  event: BrokerAuditEvent;
  payloadHash: string;
  commitId: string;
  persistedAt: string;
}

/**
 * Local unit-test durable audit sink mirroring transactional append-only
 * Postgres semantics: ON CONFLICT (event_id) DO NOTHING + payloadHash check.
 */
export class InMemoryDurableAuditSink implements AuditSink {
  readonly kind = "memory" as const;
  readonly events: BrokerAuditEvent[] = [];
  private readonly byEventId = new Map<string, StoredAuditRecord>();
  private seq = 0;
  failWrites = false;

  getRecord(eventId: string): StoredAuditRecord | undefined {
    return this.byEventId.get(eventId);
  }

  async write(event: BrokerAuditEvent): Promise<AuditWriteResult> {
    if (this.failWrites) return { accepted: false, durable: false, errorCode: "simulated_outage" };
    const prepared = await prepareAuditPayload(event);
    if (!prepared) return { accepted: false, durable: false, errorCode: "invalid_audit_event" };
    const { event: clean, payloadHash } = prepared;
    const existing = this.byEventId.get(clean.eventId!);
    if (existing) {
      if (existing.payloadHash !== payloadHash) {
        return {
          accepted: false,
          durable: false,
          conflict: true,
          payloadHash,
          errorCode: "audit_payload_conflict",
        };
      }
      return {
        accepted: true,
        durable: true,
        duplicate: true,
        commitId: existing.commitId,
        persistedAt: existing.persistedAt,
        payloadHash,
      };
    }
    const record: StoredAuditRecord = {
      event: clean,
      payloadHash,
      commitId: `mem-commit-${++this.seq}`,
      persistedAt: new Date().toISOString(),
    };
    this.byEventId.set(clean.eventId!, record);
    this.events.push(clean);
    return {
      accepted: true,
      durable: true,
      duplicate: false,
      commitId: record.commitId,
      persistedAt: record.persistedAt,
      payloadHash,
    };
  }
}

/**
 * Adapts an AuditSink to BrokerDeps.logAudit.
 * Fails closed unless `accepted` is true, `conflict` is NOT true, AND
 * (when `requireDurable` is true) `durable` is explicitly confirmed true.
 */
export function createLogAuditAdapter(
  sink: AuditSink,
  options: { requireDurable?: boolean } = {},
): (event: BrokerAuditEvent) => Promise<boolean> {
  const requireDurable = options.requireDurable ?? true;
  return async (event: BrokerAuditEvent): Promise<boolean> => {
    const result = await sink.write(event);
    if (!result.accepted || result.conflict === true) return false;
    if (requireDurable && !result.durable) return false;
    return true;
  };
}
