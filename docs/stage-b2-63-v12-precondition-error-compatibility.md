# Stage B2.63 — GAP 2: Precondition Error Compatibility

**Date:** 2026-12-26 (UTC)  
**Scope:** Local implementation in [broker.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker.ts), updated assertion in [broker_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker_test.ts#L704-L716), and regression coverage in [broker_compat_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker_compat_test.ts).

---

## 1. Caller Contract Verified Against All 3 Edge Functions

- `media-storage/handler.ts:690,720` → branches on `read_precondition_failed` and `copy_precondition_failed` (`409 upload_changed`).
- `private-documents/handler.ts:355` → branches on `read_precondition_failed` (`409 upload_changed`).
- `id-scans/handler.ts:334,356` → branches on `read_precondition_failed` and `copy_precondition_failed` (`409 upload_changed`).

## 2. Implementation

- Added typed `BrokerPreconditionError` (`status = 409`, `code: "read_precondition_failed" | "copy_precondition_failed"`).
- `adapter.readRange`: throws `BrokerPreconditionError("read_precondition_failed")` when R2 returns metadata-only `R2Object` (no `arrayBuffer`).
- `adapter.copy`: throws `BrokerPreconditionError("copy_precondition_failed")` when source `onlyIf` fails (no `.body`), when `bucket.put` with `ifNoneMatchStar` returns `null` (CF R2 conflict), or when `put` throws `precondition_failed`.
- `controlHandler` `catch`: maps `BrokerPreconditionError` to HTTP `409` with sanitized static message + exact `code` (`reject()` emits `phase: "denied"`, `status: 409`, **never** `completed:200:ok`). All other unexpected exceptions remain HTTP `502 storage_error` (`phase: "failed"`, zero internal stack/message leakage).
- `BrokerStorageProvider` already propagates `409` + `code` verbatim into `StorageProviderError` and does **not** retry `409`.

## 3. Verification & Classification
- **Implemented / Mock-tested:** `B2.16 GAP 2` test verifies successful conditional read/copy (`200`), read mismatch (`409 read_precondition_failed`, audit `prepared:0 → denied:409`), source copy mismatch (`409 copy_precondition_failed`), destination exists conflict (`409 copy_precondition_failed`), and genuine infra error (`502 storage_error`, audit `prepared:0 → failed:502`, secret stack text absent). Also updated `broker_test.ts:714` from obsolete `502` to `409 copy_precondition_failed`.
- **Hosted dependency:** Real Cloudflare R2 `onlyIf` semantics on both `get` and `put` must be re-verified in staging.
- **Not attempted:** Active Edge Function caller edits.
