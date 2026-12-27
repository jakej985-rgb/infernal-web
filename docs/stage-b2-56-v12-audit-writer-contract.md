# Stage B2.56 — V-12 Durable Audit Writer Contract

**Date:** 2026-12-26 (UTC)  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`  
**Scope:** Local-only contract strengthening in [audit.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/audit.ts) and tests in [audit_contract_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/audit_contract_test.ts). **Zero database tables, HTTP endpoints, Queues, Hyperdrive bindings, or Cloudflare resources created.**

---

## 1. Durability State Distinction

| State | Meaning | Returned `AuditWriteResult` | Treated as Durable? |
|---|---|---|---|
| **Queued** (`QueueAuditSink`) | Enqueued to buffer; consumer has not committed DB row | `{ accepted: true, durable: false, payloadHash }` | **NO** — blocked when `requireDurable = true` |
| **Delivered (unconfirmed)** | HTTP `200`/`202` returning `{ ok: true }`, `{ status: "queued" }`, missing `commitId`/`persistedAt`, or mismatched `eventId`/`payloadHash` | `{ accepted: false, durable: false, errorCode: "unconfirmed_durability" }` | **NO** |
| **Committed (`persisted`)** | Authenticated writer committed DB transaction and echoed `eventId`, `payloadHash`, `commitId`, `persistedAt` | `{ accepted: true, durable: true, duplicate: false, commitId, persistedAt, payloadHash }` | **YES** |
| **Deduplicated (`duplicate`)** | Row already committed with **identical** `eventId` and `payloadHash` | `{ accepted: true, durable: true, duplicate: true, commitId, persistedAt, payloadHash }` | **YES** (idempotent) |
| **Conflicting duplicate** | Row already exists for `eventId` with **different** `payloadHash` (HTTP `409`, `{ status: "conflict" }`, or mismatched echoed `payloadHash`) | `{ accepted: false, durable: false, conflict: true, errorCode: "audit_payload_conflict" }` | **NO** (never overwrites) |
| **Failed / unreachable** | HTTP `5xx`/`4xx`, network throw, or invalid event payload | `{ accepted: false, durable: false, errorCode }` | **NO** |

## 2. Exact Gap Identified & Fixed vs. B2.14

In B2.14, `HttpDurableAuditSink` accepted bare `{ status: "persisted" }` or `{ status: "duplicate" }` JSON without:
1. A canonical `payloadHash` to detect conflicting duplicate payloads for the same `eventId`.
2. Echoed `eventId`, `payloadHash`, `commitId`, and ISO `persistedAt` proving an actual commit rather than proxy/queue acceptance.
3. Strict validation rejecting URL/token smuggling in `code`/`callerService`/`storageClass`/`operation`, invalid ISO timestamps, or invalid `phase` values (e.g., `"authorized"`).

All three gaps are now fixed locally in `workers/r2-signing-broker/src/audit.ts`.

## 3. Authoritative Writer HTTP API Contract (For Future Hosted Implementation)

- **Method & Transport:** `POST` over HTTPS only (`allowInsecureLocalhost` restricted strictly to `127.0.0.1`/`localhost` for tests); zero credentials in URL.
- **Authentication:** `Authorization: Bearer <token>` (`>= 32` chars; dedicated CSPRNG secret, never reused from HMAC/R2/Supabase keys).
- **Idempotency Headers:** `x-idempotency-key: <eventId>` and `x-audit-payload-sha256: <64-hex SHA-256>`.
- **Request JSON Body (`schemaVersion: 1`):**
  - `eventId`: `^[A-Za-z0-9._:-]{1,128}$` (deterministic `${requestId}:${phase}:${operation}`)
  - `requestId`: `^[A-Za-z0-9._:-]{1,96}$`
  - `timestamp`: parseable ISO-8601 (`<= 40` chars)
  - `callerService`, `storageClass`, `operation`, `code`: `^[A-Za-z0-9._:-]{1,64}$`
  - `organizationId`: `^(?:[A-Za-z0-9][A-Za-z0-9_-]{0,63}|unknown|invalid)$`
  - `phase`: `"prepared" | "completed" | "failed" | "denied"`
  - `status`: integer `0..599`
  - `payloadHash`: lowercase SHA-256 hex of fixed-key canonical JSON (`canonicalAuditPayload`)
  - **Forbidden fields (never persisted):** `objectKey`, `object_key`, `sourceKey`, `destinationKey`, `url`, `signedUrl`, `token`, `secret`, `signature`, `authorization`, `headers`, `body`.
- **Database Transaction Semantics (future hosted writer):**
  1. Validate bearer token, schema, and recompute `payloadHash` server-side from received fields.
  2. Within one Postgres transaction: `INSERT INTO broker_audit_logs (event_id, payload_hash, ...) VALUES (...) ON CONFLICT (event_id) DO NOTHING RETURNING commit_id, persisted_at`.
  3. If inserted → commit and return `201 { status: "persisted", eventId, payloadHash, commitId, persistedAt }`.
  4. If conflict on `event_id` → `SELECT payload_hash, commit_id, persisted_at FROM broker_audit_logs WHERE event_id = $1`:
     - Matching `payload_hash` → return `200 { status: "duplicate", eventId, payloadHash, commitId, persistedAt }`.
     - Differing `payload_hash` → return `409 { status: "conflict", eventId }` (never mutate existing row).
- **Error Responses:** `400` invalid schema, `401` invalid auth, `409` payload conflict, `5xx` storage/DB unavailable.
- **Retry Policy:** `HttpDurableAuditSink` performs **no blind retries** on `4xx` or `conflict`. Callers may retry transient `502`/`503`/`504`/network failures **only** using the identical `eventId` and `payloadHash`.

## 4. Honest Boundary

The writer API contract **cannot by itself cryptographically prove** that a malicious/buggy server actually fsynced to disk — only that an authenticated, trusted writer explicitly attested a commit (`commitId` + `persistedAt` + echoed `eventId` + `payloadHash`). Real durability verification requires deploying the hosted Postgres-backed writer and running fault-injection/restart tests in staging.
