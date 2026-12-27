# Stage B2.72 — V-12 Audit Database Security & Privilege Matrix

**Date:** 2026-12-26 (UTC)  
**Source:** [45_broker_audit_logs.sql](file:///home/m3tal/apps/infernal-web-private-docs/supabase/migrations/45_broker_audit_logs.sql) — **verified on local disposable `PostgreSQL 17.12` (`0` live `GRANT`/`REVOKE` executed).**

---

## 1. Privilege Matrix

| Role | `broker_audit_logs` Table | `record_broker_audit_event(...)` | `guard_broker_audit_logs_append_only()` |
|---|---|---|---|
| `PUBLIC` | **NONE** (revoked) | **NONE** (revoked) | **NONE** (revoked) |
| `anon` | **NONE** (revoked + RLS/FORCE RLS, 0 policies) | **NONE** (revoked) | **NONE** (revoked) |
| `authenticated` | **NONE** (revoked + RLS/FORCE RLS, 0 policies) | **NONE** (revoked) | **NONE** (revoked) |
| `service_role` | `SELECT`, `INSERT` only (**NO** `UPDATE`, `DELETE`, `TRUNCATE`) | `EXECUTE` | Trigger-only internally (not granted) |
| Owner (`postgres`) | Table owner; **`UPDATE`/`DELETE`/`TRUNCATE` blocked by triggers (`42501`)** unless triggers explicitly disabled in break-glass maintenance | Function owner (`SECURITY DEFINER`, `search_path = public, pg_temp`) | Function owner |

## 2. Security Controls Verified on Real PG 17.12
- `relrowsecurity = true` **AND** `relforcerowsecurity = true` (`FORCE ROW LEVEL SECURITY`).
- Zero policies for `PUBLIC`, `anon`, or `authenticated`.
- Absent from `supabase_realtime`.
- `record_broker_audit_event` verified `prosecdef = true`, `proconfig = ['search_path=public, pg_temp']`, zero dynamic SQL (`EXECUTE` string interpolation absent).
- Append-only triggers verified blocking `UPDATE`, `DELETE`, and `TRUNCATE` with SQLSTATE `42501` even as `postgres`.
- RPC input guards verified rejecting invalid `phase` (`'authorized'`), non-hex `payload_hash`, and mismatched `event_id` correlation (`22023`).
- `organization_id` intentionally allows `"unknown"` / `"invalid"` sentinels for pre-auth broker rejections (no FK to `organizations`); authenticated broker requests remain tenant-validated by the Worker HMAC key rules and optional `BROKER_AUDIT_ALLOWED_ORGS`.

## 3. Classification
- **Real database tested (local disposable PG 17.12):** Passed (`24/24`).
- **Not attempted / Requires separate authorization:** Live staging/production `GRANT`/`REVOKE` or migration execution.
