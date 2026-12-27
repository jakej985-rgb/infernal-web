# Stage B2.65 — GAP 4: `listPrefix` Pagination & Scope Enforcement

**Date:** 2026-12-26 (UTC)  
**Scope:** Local implementation in [broker.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker.ts) and tests in [broker_compat_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker_compat_test.ts).

---

## 1. Implementation

- Extended `R2BucketLike.list` signature with optional `cursor?: string` and return fields `truncated?: boolean`, `cursor?: string` matching Cloudflare Workers `R2Objects`.
- Added typed `BrokerListError` (`status = 502`, `code: "storage_list_incomplete" | "storage_error"`), mirroring `S3CompatibleStorageProvider.listObjects` (`provider.ts:507-517`).
- Defaults: `MAX_LIST_PAGES = 100`, `MAX_LIST_RESULTS = 50_000` (configurable via `maxListPages`/`maxListResults` on `R2CapabilityBrokerDeps`).
- Cursor regex: `SAFE_LIST_CURSOR = /^[A-Za-z0-9._+/=-]{1,2048}$/`.
- **Per-page fail-closed guarantees:**
  1. Validates `listed.objects` is an array.
  2. Verifies **every** returned object `key.startsWith(prefix)` on every page (fails closed `502 storage_error` on scope violation).
  3. Rejects exceeding `maxListResults` (`502 storage_list_incomplete`).
  4. When `truncated === true`: rejects missing/invalid cursor or repeated cursor (`seenCursors`) with `502 storage_list_incomplete`.
  5. When loop exhausts `maxListPages` while still truncated: fails closed `502 storage_list_incomplete` — **never returns partial results as complete**.
  6. Sorts complete results deterministically by `key` before returning `{ status: "ok", objects }`.
  7. Any storage throw on page 2+ bubbles to `502 storage_error` without returning partial page 1 data.

## 2. Classification
- **Implemented / Mock-tested:** Empty, single-page, multi-page with deterministic sort, truncated+missing cursor, repeated cursor, invalid cursor, max page limit, page-2 storage throw, out-of-scope object returned by bucket (`502`), and cross-tenant prefix (`403`) — all passing in `B2.16 GAP 4` (`broker_compat_test.ts`).
- **Hosted dependency:** Real Cloudflare R2 cursor behavior and memory profile at `> 1,000` objects require staging test.
- **Not attempted:** Switching `media-storage` `reconcile` to broker.
