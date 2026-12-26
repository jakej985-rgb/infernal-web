// Pure testable handler for the broker-audit-writer Edge Function.
//
// Zero Deno.env reads — all config and DB store injected explicitly.
// Implements the exact HttpDurableAuditSink contract defined in:
//   docs/stage-b2-56-v12-audit-writer-contract.md
//
// Trust model:
//   * Server-to-server endpoint called by the V-12 Cloudflare Worker using a
//     dedicated CSPRNG bearer token (>= 32 bytes; NOT a user JWT, NOT
//     service_role, NOT INTERNAL_WEBHOOK_SECRET, NOT an HMAC or R2 key).
//   * Never exposes SQL errors, credentials, or auth headers in responses or logs.

import {
  isJsonContentType,
  safeJsonResponse,
  sha256Hex,
  timingSafeEqualStrings,
} from "../shared/integration_security.ts";

export const MAX_AUDIT_BODY_BYTES = 4096;
export const MIN_WRITER_TOKEN_BYTES = 32;

const ALLOWED_KEYS = new Set([
  "schemaVersion",
  "eventId",
  "requestId",
  "timestamp",
  "callerService",
  "organizationId",
  "storageClass",
  "operation",
  "phase",
  "status",
  "code",
  "payloadHash",
]);

const VALID_PHASES = new Set(["prepared", "completed", "failed", "denied"]);
const SAFE_TENANT_ID = /^(?:[A-Za-z0-9][A-Za-z0-9_-]{0,63}|unknown|invalid)$/;
const SAFE_REQUEST_ID = /^[A-Za-z0-9._:-]{1,96}$/;
const SAFE_EVENT_ID = /^[A-Za-z0-9._:-]{1,128}$/;
const SAFE_AUDIT_TOKEN = /^[A-Za-z0-9._:-]{1,64}$/;
const SHA256_HEX = /^[0-9a-f]{64}$/;

const encoder = new TextEncoder();

export interface ValidatedAuditRecord {
  schemaVersion: 1;
  eventId: string;
  requestId: string;
  timestamp: string;
  callerService: string;
  organizationId: string;
  storageClass: string;
  operation: string;
  phase: "prepared" | "completed" | "failed" | "denied";
  status: number;
  code: string;
  payloadHash: string;
}

export type AuditStoreResult =
  | { status: "persisted"; eventId: string; payloadHash: string; commitId: string; persistedAt: string }
  | { status: "duplicate"; eventId: string; payloadHash: string; commitId: string; persistedAt: string }
  | { status: "conflict"; eventId: string };

export interface BrokerAuditWriterStore {
  recordEvent(event: ValidatedAuditRecord): Promise<AuditStoreResult>;
}

export interface BrokerAuditWriterDeps {
  authToken: string | undefined;
  store: BrokerAuditWriterStore;
  allowInsecureLocalhost?: boolean;
  /** Optional explicit organization allowlist for tighter tenant restriction. */
  allowedOrganizations?: ReadonlySet<string>;
}

export function canonicalAuditJson(event: Omit<ValidatedAuditRecord, "schemaVersion" | "payloadHash">): string {
  return JSON.stringify({
    eventId: event.eventId,
    requestId: event.requestId,
    timestamp: event.timestamp,
    callerService: event.callerService,
    organizationId: event.organizationId,
    storageClass: event.storageClass,
    operation: event.operation,
    phase: event.phase,
    status: event.status,
    code: event.code,
  });
}

async function readBoundedText(req: Request, maxBytes: number): Promise<{ ok: true; text: string } | { ok: false; status: number; code: string }> {
  const declared = req.headers.get("content-length");
  if (declared !== null) {
    if (!/^\d+$/.test(declared) || parseInt(declared, 10) > maxBytes) {
      return { ok: false, status: 413, code: "payload_too_large" };
    }
  }
  if (!req.body) {
    return { ok: false, status: 400, code: "invalid_schema" };
  }
  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel().catch(() => {});
        return { ok: false, status: 413, code: "payload_too_large" };
      }
      chunks.push(value);
    }
  } catch {
    return { ok: false, status: 400, code: "invalid_schema" };
  }
  const combined = new Uint8Array(total);
  let offset = 0;
  for (const c of chunks) {
    combined.set(c, offset);
    offset += c.byteLength;
  }
  return { ok: true, text: new TextDecoder().decode(combined) };
}

function isHttpsOrAllowedLocal(req: Request, allowLocal: boolean): boolean {
  const forwarded = (req.headers.get("x-forwarded-proto") ?? "").split(",")[0].trim().toLowerCase();
  let parsed: URL;
  try {
    parsed = new URL(req.url);
  } catch {
    return false;
  }
  const isLocalHost = allowLocal && (parsed.hostname === "127.0.0.1" || parsed.hostname === "localhost");
  if (forwarded === "https") return true;
  if (forwarded === "http") return isLocalHost;
  if (parsed.protocol === "https:") return true;
  return parsed.protocol === "http:" && isLocalHost;
}

export function createBrokerAuditWriterHandler(deps: BrokerAuditWriterDeps) {
  const allowLocal = deps.allowInsecureLocalhost === true;

  return async (req: Request): Promise<Response> => {
    if (req.method !== "POST") {
      return safeJsonResponse(405, { error: "Method not allowed.", code: "method_not_allowed" });
    }
    if (!isHttpsOrAllowedLocal(req, allowLocal)) {
      return safeJsonResponse(403, { error: "HTTPS is required.", code: "https_required" });
    }

    const configuredToken = (deps.authToken ?? "").trim();
    if (encoder.encode(configuredToken).byteLength < MIN_WRITER_TOKEN_BYTES) {
      return safeJsonResponse(503, { error: "Audit writer is not configured.", code: "writer_unconfigured" });
    }

    const authHeader = req.headers.get("Authorization") ?? "";
    const match = /^Bearer\s+(\S+)$/i.exec(authHeader.trim());
    if (!match || !(await timingSafeEqualStrings(match[1], configuredToken))) {
      return safeJsonResponse(401, { error: "Unauthorized.", code: "unauthorized" });
    }

    if (!isJsonContentType(req)) {
      return safeJsonResponse(415, { error: "Content-Type must be application/json.", code: "unsupported_media_type" });
    }

    const bodyRead = await readBoundedText(req, MAX_AUDIT_BODY_BYTES);
    if (!bodyRead.ok) {
      return safeJsonResponse(
        bodyRead.status,
        { error: bodyRead.status === 413 ? "Audit payload is too large." : "Invalid audit payload.", code: bodyRead.code },
      );
    }

    let raw: Record<string, unknown>;
    try {
      const parsed = JSON.parse(bodyRead.text);
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        return safeJsonResponse(400, { error: "Invalid audit schema.", code: "invalid_schema" });
      }
      raw = parsed as Record<string, unknown>;
    } catch {
      return safeJsonResponse(400, { error: "Invalid JSON payload.", code: "invalid_json" });
    }

    // Strict allowlist rejects any unexpected or sensitive field (objectKey, url, token, etc.).
    for (const key of Object.keys(raw)) {
      if (!ALLOWED_KEYS.has(key)) {
        return safeJsonResponse(400, { error: "Unexpected field in audit payload.", code: "forbidden_or_unexpected_field" });
      }
    }

    if (raw.schemaVersion !== 1) {
      return safeJsonResponse(400, { error: "Unsupported audit schema version.", code: "invalid_schema_version" });
    }
    const eventId = typeof raw.eventId === "string" ? raw.eventId.trim() : "";
    const requestId = typeof raw.requestId === "string" ? raw.requestId.trim() : "";
    const timestamp = typeof raw.timestamp === "string" ? raw.timestamp.trim() : "";
    const callerService = typeof raw.callerService === "string" ? raw.callerService.trim() : "";
    const organizationId = typeof raw.organizationId === "string" ? raw.organizationId.trim() : "";
    const storageClass = typeof raw.storageClass === "string" ? raw.storageClass.trim() : "";
    const operation = typeof raw.operation === "string" ? raw.operation.trim() : "";
    const phase = typeof raw.phase === "string" ? raw.phase.trim() : "";
    const code = typeof raw.code === "string" ? raw.code.trim() : "";
    const payloadHash = typeof raw.payloadHash === "string" ? raw.payloadHash.trim() : "";
    const status = raw.status;

    if (!SAFE_EVENT_ID.test(eventId)) {
      return safeJsonResponse(400, { error: "Invalid eventId.", code: "invalid_event_id" });
    }
    if (!SAFE_REQUEST_ID.test(requestId)) {
      return safeJsonResponse(400, { error: "Invalid requestId.", code: "invalid_request_id" });
    }
    if (!timestamp || timestamp.length > 40 || !Number.isFinite(Date.parse(timestamp))) {
      return safeJsonResponse(400, { error: "Invalid timestamp.", code: "invalid_timestamp" });
    }
    if (!VALID_PHASES.has(phase)) {
      return safeJsonResponse(400, { error: "Invalid audit phase.", code: "invalid_phase" });
    }
    if (
      !SAFE_AUDIT_TOKEN.test(callerService) ||
      !SAFE_AUDIT_TOKEN.test(storageClass) ||
      !SAFE_AUDIT_TOKEN.test(operation) ||
      !SAFE_AUDIT_TOKEN.test(code)
    ) {
      return safeJsonResponse(400, { error: "Invalid audit identifier field.", code: "invalid_audit_field" });
    }
    if (!SAFE_TENANT_ID.test(organizationId)) {
      return safeJsonResponse(400, { error: "Invalid organizationId.", code: "invalid_organization_id" });
    }
    if (deps.allowedOrganizations && !deps.allowedOrganizations.has(organizationId)) {
      return safeJsonResponse(403, { error: "Organization not permitted.", code: "organization_forbidden" });
    }
    if (typeof status !== "number" || !Number.isInteger(status) || status < 0 || status > 599) {
      return safeJsonResponse(400, { error: "Invalid status code.", code: "invalid_status" });
    }
    if (!SHA256_HEX.test(payloadHash)) {
      return safeJsonResponse(400, { error: "Invalid payloadHash.", code: "invalid_payload_hash" });
    }
    if (!eventId.startsWith(`${requestId}:${phase}:`)) {
      return safeJsonResponse(400, { error: "eventId does not match requestId and phase.", code: "invalid_event_id_correlation" });
    }

    const idemHeader = req.headers.get("x-idempotency-key");
    if (idemHeader !== null && idemHeader.trim() !== eventId) {
      return safeJsonResponse(400, { error: "Idempotency header mismatch.", code: "idempotency_key_mismatch" });
    }
    const hashHeader = req.headers.get("x-audit-payload-sha256");
    if (hashHeader !== null && !(await timingSafeEqualStrings(hashHeader.trim(), payloadHash))) {
      return safeJsonResponse(400, { error: "Payload hash header mismatch.", code: "payload_hash_mismatch" });
    }

    const canonical = canonicalAuditJson({
      eventId,
      requestId,
      timestamp,
      callerService,
      organizationId,
      storageClass,
      operation,
      phase: phase as ValidatedAuditRecord["phase"],
      status,
      code,
    });
    const recomputedHash = await sha256Hex(canonical);
    if (!(await timingSafeEqualStrings(recomputedHash, payloadHash))) {
      return safeJsonResponse(400, { error: "Payload hash verification failed.", code: "payload_hash_mismatch" });
    }

    const validated: ValidatedAuditRecord = {
      schemaVersion: 1,
      eventId,
      requestId,
      timestamp,
      callerService,
      organizationId,
      storageClass,
      operation,
      phase: phase as ValidatedAuditRecord["phase"],
      status,
      code,
      payloadHash: recomputedHash,
    };

    try {
      const outcome = await deps.store.recordEvent(validated);
      if (
        (outcome.status === "persisted" || outcome.status === "duplicate") &&
        outcome.eventId === validated.eventId &&
        outcome.payloadHash === validated.payloadHash &&
        outcome.commitId &&
        Number.isFinite(Date.parse(outcome.persistedAt))
      ) {
        return safeJsonResponse(outcome.status === "persisted" ? 201 : 200, {
          status: outcome.status,
          eventId: outcome.eventId,
          payloadHash: outcome.payloadHash,
          commitId: outcome.commitId,
          persistedAt: outcome.persistedAt,
        });
      }
      if (outcome.status === "conflict" && outcome.eventId === validated.eventId) {
        return safeJsonResponse(409, { status: "conflict", eventId: outcome.eventId });
      }
      console.error("broker-audit-writer unexpected store outcome");
      return safeJsonResponse(503, { error: "Audit storage unavailable.", code: "audit_storage_unavailable" });
    } catch {
      // Never log or return raw SQL errors, headers, or tokens.
      console.error("broker-audit-writer store error");
      return safeJsonResponse(503, { error: "Audit storage unavailable.", code: "audit_storage_unavailable" });
    }
  };
}
