# Stage B2.74 — V-12 Future Staging Deployment Package (Audit Writer)

**Date:** 2026-12-26 (UTC)  
**Status:** **PREPARATION ONLY — ZERO STAGING OR PRODUCTION CHANGES EXECUTED.** Every step requires separate explicit operator authorization.

---

## 1. Future Staging Rollout Sequence (Target: `infernal-web-preview`, `lciosyezfsmbyyxhbonn`)

1. **Pre-check & Apply Migration 45:** Confirm staging is still at `35` migrations (`44` once), verify SHA-256 of `supabase/migrations/45_broker_audit_logs.sql`, run `supabase db push --dry-run --remote=lciosyezfsmbyyxhbonn` (must list `45_broker_audit_logs.sql` only), apply under change window, verify RLS/FORCE RLS/grants/`record_broker_audit_event`.
2. **Provision Dedicated Secret:** Generate a fresh CSPRNG secret (`>= 32` bytes) strictly for staging:
   - Supabase Edge Function secret: `BROKER_AUDIT_WRITER_TOKEN` (optional `BROKER_AUDIT_ALLOWED_ORGS`).
   - Cloudflare Worker Wrangler secret: `AUDIT_WRITER_AUTH_TOKEN` (identical value) + `AUDIT_WRITER_URL=https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/broker-audit-writer`.
   - Never reuse `service_role`, `INTERNAL_WEBHOOK_SECRET`, HMAC keys, or R2 tokens.
3. **Add `supabase/config.toml` entry (at deploy window) & Deploy Writer:**
   ```toml
   [functions.broker-audit-writer]
   verify_jwt = false
   ```
   Deploy `broker-audit-writer` with `--no-verify-jwt` because authentication uses `BROKER_AUDIT_WRITER_TOKEN`, not a user JWT.
4. **Post-Deploy Verification Queries (Read-Only):**
   - Confirm `anon`/`authenticated` denied `SELECT`/`INSERT`/`EXECUTE`.
   - Confirm `broker_audit_logs` absent from `supabase_realtime`.
   - Verify synthetic `persisted` (`201`), `duplicate` (`200`), `conflict` (`409`), bad token (`401`), bad hash (`400`) against staging writer before enabling any Worker traffic.
   - Sample read-only audit check: `SELECT retention_class, phase, status, count(*) FROM public.broker_audit_logs GROUP BY 1, 2, 3;`
5. **Worker Integration (Separate Stage A–B in B2.60):** Configure `HttpDurableAuditSink` inside `createWorkerFetch()` only after 3 private R2 buckets, `NONCE_GUARD` DO migration, and Worker secrets exist; keep `default.fetch()` returning `503 prototype_not_deployable` until then.

## 2. Rollback, Retention & Reconciliation
- **Rollback:** Revoke/rotate `BROKER_AUDIT_WRITER_TOKEN` (fails writer closed `401`/`503`) and/or keep Worker `default.fetch()` at `503 prototype_not_deployable`. **Do not drop or truncate `broker_audit_logs` during rollback** (triggers intentionally block `UPDATE`/`DELETE`/`TRUNCATE`).
- **Retention & Reconciliation:** Records with `storage_class = 'id_scan'` carry `retention_class = 'id_scan_compliance'`. Do not auto-purge active `legal_hold = true` rows. Orphans (`prepared` with no matching `completed`/`failed`/`denied` row for the same `request_id`) indicate outcome-unknown events (B2.57) and must be reconciled against R2 state and Supabase media/doc/id-scan tables.

## 3. Production Boundary
Separate production Supabase/Cloudflare plan required. Never point staging Worker or `BROKER_AUDIT_WRITER_TOKEN` at `nmrnbwnyivxktbjukspu`.
