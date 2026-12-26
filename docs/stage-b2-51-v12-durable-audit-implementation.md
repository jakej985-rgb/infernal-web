# Stage B2.51 — V-12 Durable Audit Sink Implementation

**Date:** 2026-12-26 (UTC)  
**Scope:** Local-only implementation ([audit.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/audit.ts)); **zero Cloudflare Queues, Hyperdrive, or Postgres audit tables provisioned**.

---

## 1. Core Durability Invariant

A successful queue enqueue is **never** misrepresented as a final confirmed durable database record.

- `AuditWriteResult` separates `accepted` from `durable` (`{ accepted: boolean; durable: boolean; duplicate?: boolean; errorCode?: string }`).
- `createLogAuditAdapter(sink, { requireDurable = true })` fails closed (`false` → `503 audit_unavailable` for required `id_scan` operations) unless `accepted === true` **and** (when `requireDurable` is `true`) `durable === true`.

## 2. Implemented Sinks & Helpers

| Component | `kind` | Returned Durability | Key Guarantees |
|---|---|---|---|
| `sanitizeAuditEvent` | helper | n/a | Strict allowlist (`eventId`, `requestId`, `timestamp`, `callerService`, `organizationId`, `storageClass`, `operation`, `phase`, `status`, `code`); validates `SAFE_TENANT_ID`; forbids `objectKey`, `object_key`, `sourceKey`, `destinationKey`, `url`, `signedUrl`, `token`, `secret`, `signature`, `authorization`, `headers`, `body`; computes deterministic `eventId` (`${requestId}:${phase}:${operation}`). |
| `QueueAuditSink` | `"queue"` | **`durable: false` always** | Enqueues `{ schemaVersion: 1, ...clean }` onto `QueueBindingLike.send(...)`; returns `{ accepted: true, durable: false }` on success and `{ accepted: false, durable: false, errorCode: "queue_send_failed" }` on failure. Rejected by default when `requireDurable = true`. |
| `HttpDurableAuditSink` | `"http_durable"` | **`durable: true` only on explicit ack** | HTTPS-only (unless `allowInsecureLocalhost` for `127.0.0.1`/`localhost`); rejects credentials in URL; requires bearer token `>= 32` chars; sends `x-idempotency-key: clean.eventId`; accepts **only** JSON `{ status: "persisted" }` (`duplicate: false`) or `{ status: "duplicate" }` (`duplicate: true`). Any non-2xx, unreachable host, or unconfirmed body fails closed (`accepted: false, durable: false`). |
| `InMemoryDurableAuditSink` | `"memory"` | `durable: true` (test only) | Deduplicates on `eventId` (matching `ON CONFLICT (event_id) DO NOTHING`) and supports `failWrites = true` outage simulation. |

## 3. Hosting Architecture Evaluation (Queue + Consumer vs. Direct HTTPS / Hyperdrive)

- **Cloudflare Queue alone (`QueueAuditSink`):** Insufficient for strict fail-closed `id_scan` durability because enqueue confirms broker buffering, not Postgres commit.
- **Recommended hosted pattern:** `HttpDurableAuditSink` targeting a dedicated append-only writer backed by Postgres (e.g., Hyperdrive + `broker_audit_logs` with `PRIMARY KEY (event_id)` and `INSERT ... ON CONFLICT (event_id) DO NOTHING`), with optional Cloudflare Queue buffering for non-`id_scan` telemetry or dead-letter recovery.
- **Retention & cleanup guidance (documented in `audit.ts:11-13`):** Retain `id_scan` audit rows in append-only storage per legal/compliance policy; do not auto-purge records under active legal hold; schedule archival/cleanup only after retention expiry via ops job.

## 4. Status

- **Resolved locally:** Interface, strict sanitization, idempotent `eventId` correlation, queue-vs-durable distinction, and unit tests (`B2.14: Durable audit sinks enforce queue-vs-durable semantics, dedupe, and strict sanitization` — passed).
- **Blocked by hosted infra:** No hosted `broker_audit_logs` table, append-only HTTPS audit endpoint, Hyperdrive config, or Cloudflare Queue consumer exists yet.
