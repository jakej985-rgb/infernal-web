# Stage B2.77 — V-12 Hosted Activation Preflight & Discrepancy Inventory

**Date:** 2026-12-26 (UTC)  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`

---

## 1. Source-to-Documentation Discrepancies Caught & Resolved in B2.18

| # | Discrepancy Found | Resolution in B2.18 |
|---:|---|---|
| 1 | **Migration 45 SHA-256 prompt truncation:** B2.18 prompt listed 63 hex chars (`...04e`); actual file SHA-256 on disk (matching B2.17 output) is **64 hex chars**: `52a6b42bb8642e0d7979ce5c46b04a6096d276f5d1a148c2bb0a8424ee4a04e4`. | File intact and unchanged; discrepancy documented verbatim. |
| 2 | **Stale `sql_suite.ts` migration count:** `scripts/media-integration/sql_suite.ts:284-315` expected `35` migrations (`00-44`) instead of `36` (`00-45`). | Updated locally to expect `36` including `45_broker_audit_logs.sql`; verified `SQL_RESULTS passed=166 failed=0`. |
| 3 | **`index.ts` missing env-driven `HttpDurableAuditSink` wiring:** `BrokerEnv` in `workers/r2-signing-broker/src/index.ts` lacked `AUDIT_WRITER_URL` and `AUDIT_WRITER_AUTH_TOKEN`, and `createWorkerFetch()` only accepted `options.auditSink` (or queue-only override). | Added `AUDIT_WRITER_URL`/`AUDIT_WRITER_AUTH_TOKEN` to `BrokerEnv` + `HttpDurableAuditSink` construction + secret-independence check (`503 invalid_audit_config` if token matches `CAPABILITY_SIGNING_SECRET` or any HMAC secret). Default `fetch()` **still retains `503 prototype_not_deployable` (`line 193`)**. |
| 4 | **`wrangler.staging.example.toml` missing `AUDIT_WRITER_URL` / `AUDIT_WRITER_AUTH_TOKEN` docs:** Template only listed `AUDIT_QUEUE`. | Updated comments to document `AUDIT_WRITER_URL` and `AUDIT_WRITER_AUTH_TOKEN` while keeping exact placeholders (`REPLACE_ME_INFERNAL_{MEDIA,DOCS,ID_SCANS}_STAGING`). |
| 5 | **Preflight gaps on public buckets, queue-only sink, and secret reuse:** `scripts/v12-broker-preflight.mjs` lacked explicit `no_public_buckets` (`r2.dev`/`custom_domain`/`public`), still accepted `AUDIT_QUEUE` alone in `deploy-ready`, and did not check writer-token independence. | Hardened `scripts/v12-broker-preflight.mjs` and expanded `v12-broker-preflight_test.mjs` (`5/5 PASS`; live refusal `EXIT_CODE=1`, 11 structural checks OK + 6 expected blockers). |
| 6 | **Missing `test_supabase_security.mjs` at repo root:** Referenced in earlier history; not present at root path. | Noted (local PG security coverage lives in `sql_suite.ts` + `broker_audit_sql_suite.ts`). |

## 2. Durable Object (`NonceGuardDurableObject`) Activation Requirements
- **Class & Storage:** `NonceGuardDurableObject` (`workers/r2-signing-broker/src/durable_objects.ts`), SQLite-backed (`new_sqlite_classes = ["NonceGuardDurableObject"]`, migration `tag = "v1"`), `compatibility_date = "2026-12-01"`.
- **State & TTL Cleanup:** Tables `nonces(id, expires_at_ms)` + `rate_limits(bucket, count, reset_at_ms)` with alarm-based expiry garbage collection; uses DO-local `Date.now()` (ignores caller-supplied `nowMs`).
- **Replay & `jti` Consumption:** Deterministic shard per `nonce:${keyId}:${nonce}` (and `cap_put` `jti`!). Serializes requests per shard inside Cloudflare's single-threaded DO isolate.
- **Failure Behavior:** Non-2xx or DO failure throws `nonce_guard_unavailable` / `rate_limiter_unavailable` (fails closed — zero capability URL issued).
- **Hosted Limitation:** Multi-POP linearizability, DO alarm durability, and real `workerd` behavior are **NOT** proven by Deno in-memory mocks.

## 3. Worker Template Verification
- Logical classes: `portfolio`/`private_media` → `BUCKET_MEDIA`, `private_document` → `BUCKET_DOCS`, `id_scan` → `BUCKET_ID_SCANS`.
- Placeholders confirmed: `REPLACE_ME_INFERNAL_MEDIA_STAGING`, `REPLACE_ME_INFERNAL_DOCS_STAGING`, `REPLACE_ME_INFERNAL_ID_SCANS_STAGING`.
- Zero production identifiers, zero static `R2_*` S3 keys, `workers_dev = false`, `ENVIRONMENT = "staging"`, `CORP_POLICY = "same-site"`, `ALLOW_PRIVATE_DOC_PDF = "false"`.
