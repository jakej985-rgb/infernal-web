# Stage B2.57 — V-12 Audit Event Integrity Validation

**Date:** 2026-12-26 (UTC)  
**Scope:** Local verification of every broker-emitted audit path in [broker.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker.ts) plus 10 lifecycle scenarios in [audit_contract_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/audit_contract_test.ts).

---

## 1. Local Observability Hardening Added in B2.15

Added optional `onAuditFailure?: (notice: AuditFailureNotice) => void` on both `BrokerDeps` and `R2CapabilityBrokerDeps`:
- Fires inside a `try/catch` (observer errors never break request handling) whenever an audit write fails (`reason: "missing_sink" | "returned_false" | "threw"`).
- Carries **strictly non-secret metadata only**: `requestId`, `eventId`, `phase`, `operation`, `storageClass`, `organizationId`, `reason` — zero `objectKey`, signed URLs, tokens, or error messages.

## 2. Phase 4 Scenario Matrix (All 10 Tested Locally / Mocked)

| # | Scenario | Expected Behavior | Verified Result |
|---:|---|---|---|
| 1 | `prepared` succeeds → storage succeeds → `completed` succeeds | Two rows: `prepared:0:prepared`, `completed:200:ok` | **PASS (mock)** |
| 2 | `prepared` audit fails | `503 audit_unavailable`; storage adapter **never called**; `onAuditFailure` fires (`phase: "prepared"`) | **PASS (mock)** |
| 3 | Storage fails after `prepared` audit | `502 storage_error`; rows are `prepared:0`, `failed:502`; **never** `completed` | **PASS (mock)** |
| 4 | Completion persistence fails after storage succeeds | Response returns `200`; durable store holds `prepared` **only** (zero false `completed` row); `onAuditFailure` fires (`phase: "completed"`) | **PASS (mock)** |
| 5 | Duplicate completion retry | Same `eventId` + `payloadHash` → `duplicate: true`; single row stored | **PASS (mock)** |
| 6 | Replay occurs (control-plane nonce & `cap_put` `jti`) | Control replay → `409`; `cap_put` replay → `409`, `denied:409:capability_replayed`, **zero** extra `prepared` rows | **PASS (mock)** |
| 7 | Concurrent requests share boundary | 8 concurrent signed `head` calls → 16 distinct `eventId`s (`8 prepared + 8 completed`), zero collision | **PASS (mock)** |
| 8 | Writer returns malformed success / queued `202` / wrong `eventId` / bad `payloadHash` / `500` | Every case fails closed (`accepted: false, durable: false`) | **PASS (mock)** |
| 9 | Writer returns duplicate with matching payload | `accepted: true, durable: true, duplicate: true`, original `commitId` preserved | **PASS (mock)** |
| 10 | Writer returns duplicate with conflicting payload | `accepted: false, durable: false, conflict: true, errorCode: "audit_payload_conflict"`; stored row unmodified | **PASS (mock)** |

## 3. Broker Operation Ordering Check

- **Control plane (`presign_put`, `presign_get`, `head`, `read_range`, `copy`, `delete`, `list_prefix`):** For `id_scan`, `prepared:0:prepared` runs **fail-closed** (`503`) prior to storage; `completed:200:ok` runs strictly **after** storage resolves; thrown errors emit `failed:502:storage_error`.
- **Data plane `cap_put`:** `nonces.consume("cap_put", cap.jti, ...)` executes **before** `prepared` audit (replays never emit `prepared`/`authorized`; audit outage burns `jti`, requiring a fresh upload grant).
- **Data plane `cap_get`:** `prepared:0:prepared` runs fail-closed (`503`) before `bucket.get()`; missing object emits `failed:404:not_found`; missing `.body` or thrown R2 error emits `failed:502:storage_error`; `completed:200:ok` runs strictly after a readable stream is returned.

## 4. Unavoidable Uncertainty (Documented)

When `prepared` succeeds, the storage side effect succeeds (e.g., presigned URL issued, R2 `copy`/`delete` executed, or `cap_get` stream opened), and the subsequent `completed` audit write fails:
1. The audit system **does not falsely record** the operation as `completed`.
2. An operator sees an orphaned `prepared` row paired with an `onAuditFailure(phase: "completed")` alert.
3. Because R2/external HTTP do not share a two-phase commit transaction with Postgres, reconciliation must treat orphaned `prepared` rows as **outcome-unknown** (investigate via R2 state / DB metadata) rather than assuming failure or success.
4. On `cap_get`, `completed` is written when R2 returns the stream object — mid-stream client disconnects are not separately audited.
