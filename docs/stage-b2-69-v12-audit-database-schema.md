# Stage B2.69 — V-12 Audit Database Schema (`Migration 45`)

**Date:** 2026-12-26 (UTC)  
**Migration File (local only — NOT applied to staging or production):** [45_broker_audit_logs.sql](file:///home/m3tal/apps/infernal-web-private-docs/supabase/migrations/45_broker_audit_logs.sql)  
**Verified Next Version:** `45` (verified `35` existing migrations ending at `44_integration_security_hardening.sql`; no uncommitted migration reserved `45`).

---

## 1. Schema: `public.broker_audit_logs`

| Column | Type | Constraint / Default | Purpose |
|---|---|---|---|
| `event_id` | `text` | `PRIMARY KEY`, `^[A-Za-z0-9._:-]{1,128}$` | Deterministic idempotency key (`${requestId}:${phase}:...`) |
| `commit_id` | `uuid` | `NOT NULL UNIQUE DEFAULT gen_random_uuid()` | Explicit durable commit identifier echoed in acks |
| `request_id` | `text` | `NOT NULL`, `^[A-Za-z0-9._:-]{1,96}$` | Correlation ID |
| `event_timestamp` | `timestamptz` | `NOT NULL` | Indexed timestamp for range/retention queries |
| `event_timestamp_raw` | `text` | `NOT NULL`, len `1..40` | Exact ISO string hashed by caller (prevents TZ format drift) |
| `caller_service` | `text` | `NOT NULL`, `^[A-Za-z0-9._:-]{1,64}$` | Broker caller identity (`id-scans`, `capability_put`, etc.) |
| `organization_id` | `text` | `NOT NULL`, `^(?:[A-Za-z0-9][A-Za-z0-9_-]{0,63}\|unknown\|invalid)$` | Tenant scope (sentinels intentionally allowed for pre-auth rejections — **no FK to `organizations`**) |
| `storage_class` | `text` | `NOT NULL`, `^[A-Za-z0-9._:-]{1,64}$` | Storage class |
| `operation` | `text` | `NOT NULL`, `^[A-Za-z0-9._:-]{1,64}$` | Control/data-plane op |
| `phase` | `text` | `NOT NULL`, `IN ('prepared','completed','failed','denied')` | Audit phase |
| `status` | `integer` | `NOT NULL`, `0..599` | Outcome status |
| `code` | `text` | `NOT NULL`, `^[A-Za-z0-9._:-]{1,64}$` | Sanitized code |
| `payload_hash` | `text` | `NOT NULL`, `^[0-9a-f]{64}$` | SHA-256 hex of fixed-key canonical JSON |
| `schema_version` | `integer` | `NOT NULL DEFAULT 1 CHECK (= 1)` | Contract version |
| `retention_class` | `text` | `NOT NULL DEFAULT 'standard'`, `IN ('standard','id_scan_compliance','legal_hold')` | Auto-set to `'id_scan_compliance'` for `id_scan` |
| `legal_hold` | `boolean` | `NOT NULL DEFAULT false` | Prevents premature archival |
| `persisted_at` | `timestamptz` | `NOT NULL DEFAULT clock_timestamp()` | Server commit timestamp echoed in acks |

**Indexes:** `(organization_id, persisted_at DESC)`, `(request_id, persisted_at ASC)`, `(retention_class, persisted_at ASC)`.  
**Excluded from Realtime:** NOT added to `supabase_realtime`.  
**Sensitive fields excluded:** Zero HMAC secrets, tokens, signed URLs, query strings, or `objectKey` values.

## 2. Classification
- **Implemented / Locally verified / Real database tested:** Applied as migration #36 on disposable `public.ecr.aws/supabase/postgres:17.12.0.012` (`MIGRATIONS_OK 36`) and idempotently re-applied (`MIGRATION_45_IDEMPOTENT_OK`).
- **Not attempted / Requires separate authorization:** Applying Migration 45 to staging or production.
