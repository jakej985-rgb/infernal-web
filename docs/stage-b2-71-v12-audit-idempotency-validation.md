# Stage B2.71 — V-12 Audit Idempotency, Transactions & Conflict Validation

**Date:** 2026-12-26 (UTC)  
**Test Suite:** [broker_audit_sql_suite.ts](file:///home/m3tal/apps/infernal-web-private-docs/scripts/media-integration/broker_audit_sql_suite.ts) executed against **real disposable** `public.ecr.aws/supabase/postgres:17.12.0.012` (`PostgreSQL 17.12`).

---

## 1. Transactional Semantics (`public.record_broker_audit_event`)

Uses Postgres-enforced uniqueness on `event_id PRIMARY KEY` inside a single atomic RPC (never app-level check-then-insert):
1. Validates schema version, regexes, phase enum, status `0..599`, 64-hex `payload_hash`, parseable timestamp, and `event_id` prefix correlation (`22023` on invalid input).
2. `INSERT INTO public.broker_audit_logs (...) VALUES (...) ON CONFLICT (event_id) DO NOTHING RETURNING commit_id, persisted_at`.
3. **New event (`FOUND`):** Returns `status: "persisted"` with generated `commitId` + UTC ISO `persistedAt`.
4. **Conflict (`NOT FOUND`):** Under `READ COMMITTED`, Postgres waits for the competing writer transaction to commit/abort before exiting `ON CONFLICT DO NOTHING`, so the follow-up `SELECT payload_hash, commit_id, persisted_at` sees the authoritative committed row:
   - Matching `payload_hash` → `status: "duplicate"` echoing original `commitId` + `persistedAt`.
   - Differing `payload_hash` → `status: "conflict"`, `eventId` only (**zero** `commitId`, **zero** `persistedAt`, **zero** overwrite).

## 2. Real PostgreSQL 17.12 Proof Results (`24 passed | 0 failed`)

- **Transaction rollback:** `BEGIN` → `record_broker_audit_event` returned `persisted` → `ROLLBACK` → **0 rows** persisted.
- **Sequential lifecycle:** New → `persisted`; exact duplicate → `duplicate` (identical `commitId`); conflicting duplicate → `conflict` (no `commitId`, stored row still `status=0, code='prepared'`, `retention_class='id_scan_compliance'`).
- **10-way concurrent identical race:** `10` pooled connections → **`1 persisted + 9 duplicate`**, **1 unique `commitId`**, **1 row**.
- **10-way concurrent conflicting race (5 variants):** `10` pooled connections → **`1 persisted`**, **`>= 1 conflict`**, **1 authoritative row**.
- **Full E2E `HttpDurableAuditSink` → `broker-audit-writer` → real PG 17.12:** `persisted` (`"unknown"` sentinel accepted), `duplicate` (same `commitId`), `conflict` (`accepted: false, durable: false, conflict: true`).

## 3. Classification
- **Real database tested (local disposable PG 17.12):** All 24 assertions passed.
- **Hosted dependency:** Same RPC/Edge Function behavior on hosted staging Postgres (network latency, pooler, TLS) requires separate staging deployment authorization.
