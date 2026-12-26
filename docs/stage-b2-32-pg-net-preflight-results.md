# Stage B2.32 — Phase A & B: Fresh Staging `pg_net 0.20.4` ACL Preflight & Approval Gate

**Date:** 2026-12-26 (UTC)  
**Target Staging Project (independently verified via `get_project`):** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, `ACTIVE_HEALTHY`, PostgreSQL `17.12.0.010`, `ga`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT queried, accessed, or modified.  
**Execution Status:** **STOPPED AT PHASE B APPROVAL GATE — ZERO `GRANT`, `REVOKE`, OR `ALTER EXTENSION` EXECUTED.**  
**Preflight Verdict:** `PARTIAL — PREFLIGHT COMPLETE; APPROVAL OR TEST DEPENDENCY REMAINS`

---

## 1. Fresh Live Staging Inventory (`lciosyezfsmbyyxhbonn`)

- **Extension:** `pg_net` **`0.20.4`**, owner **`supabase_admin`**, schema `public`.
- **`extensions.apply_pg_net_grants()`:** owner `supabase_admin`, `SECURITY INVOKER` (`prosecdef=false`), `search_path = pg_catalog, pg_temp`, definition SHA-256 `bbd698ef1fce86161729ac19e3c8abc877545abdb16aaaa953da0e3dd18031d2` (unchanged from B2.9).
- **Schema `net`:** owner `supabase_admin`, ACL `{supabase_admin=UC/supabase_admin,=U/supabase_admin,postgres=U*/supabase_admin,service_role=U/postgres,supabase_functions_admin=U/supabase_admin}` (`anon_u=true`, `auth_u=true` via `PUBLIC`).

### Required & Additional `pg_net` Object Permission Table

| Object | Owner | `prosecdef` | `PUBLIC` Current ACL | `postgres` Direct ACL (Effective) | `supabase_functions_admin` Direct ACL | Required Direct ACL for `postgres` (if `PUBLIC` revoked) |
|---|---|---|---|---|---|---|
| `net` (schema) | `supabase_admin` | — | `=U/supabase_admin` | `U*/supabase_admin` (effective `true`) | `U/supabase_admin` | Already present (`U*`) |
| `net.http_request_queue` (table) | `supabase_admin` | — | `=arwdm/supabase_admin` (`INS/SEL=true`) | `D*t*/supabase_admin` *(effective `INS/SEL=true` **only via `PUBLIC`**)* | None *(effective via `PUBLIC`)* | **`INSERT`** (minimum required by `net.http_post`) |
| `net.http_request_queue_id_seq` (seq) | `supabase_admin` | — | `=rwU/supabase_admin` (`USAGE=true`) | None *(effective `USAGE/SELECT=true` **only via `PUBLIC`**)* | None *(effective via `PUBLIC`)* | **`USAGE, SELECT`** (required by `nextval()`) |
| `net._http_response` (table, additional) | `supabase_admin` | — | `=arwdm/supabase_admin` (`INS/SEL=true`) | `D*t*/supabase_admin` *(effective via `PUBLIC`)* | None *(effective via `PUBLIC`)* | Optional `SELECT` only for ops inspection; omit for strictest minimum |
| `net.http_post` (function) | `supabase_admin` | **`false` (INVOKER)** | `=X/supabase_admin` | `X*/supabase_admin` | `X/supabase_admin` | Already present (`X*`) |
| `net.http_get` (function) | `supabase_admin` | **`false` (INVOKER)** | `=X/supabase_admin` | `X*/supabase_admin` | `X/supabase_admin` | Already present (`X*`) |
| `net.http_delete` (function) | `supabase_admin` | **`false` (INVOKER)** | `=X/supabase_admin` | `X*/supabase_admin` | `X/supabase_admin` | Already present (`X*`) |
| Other 9 `net.*` functions (additional) | `supabase_admin` | `false` | Default `PUBLIC=X` (`worker_restart` has `postgres=X*`) | Effective via `PUBLIC` (`worker_restart` direct `X*`) | Effective via `PUBLIC` | Revoke `PUBLIC`; verify triggers do not call helper funcs directly |

### Trigger & Dispatch Helper Verification (All Live on Staging)

| Table | Trigger | `tgenabled` | Function | Owner | `prosecdef` | `search_path` | `pub_x` / `sfa_x` |
|---|---|---|---|---|---:|---|---|
| `appointments` | `on_appointment_changes_trigger` | `O` | `on_appointment_changes` | `postgres` | `true` | `public, pg_temp` | `false` / `false` |
| `clients` | `on_client_changes_trigger` | `O` | `on_client_changes` | `postgres` | `true` | `public, pg_temp` | `false` / `false` |
| `communications` | `on_communication_created_trigger` | `O` | `on_communication_created` | `postgres` | `true` | `public, pg_temp` | `false` / `false` |
| — | — | — | `function_base_url` | `postgres` | `true` | `public, pg_temp` | `false` / `false` |
| — | — | — | `integration_webhook_secret` | `postgres` | `true` | `public, pg_temp` | `false` / `false` |

### Does `supabase_functions_admin` Require Direct Privileges?
- **No for Infernal Web's current triggers:** The live trigger query returned **zero** `supabase_functions.*` Database Webhooks — only our 3 `postgres`-owned triggers invoke `net.http_*`.
- **Nuance for Support:** `supabase_functions_admin` holds `USAGE` on `net` and `EXECUTE` on `http_{get,post,delete}` from `apply_pg_net_grants()`. Only add `GRANT INSERT` + sequence `USAGE, SELECT` for `supabase_functions_admin` if Supabase Database Webhooks will be used on this project in the future.

---

## 2. Phase B Approval Gate — Exact Proposed SQL & Rollback (NOT Executed)

**Requires:** Separate explicit operator approval **and** execution by **`supabase_admin`** (Supabase Support). Do **not** impersonate `supabase_admin` or bypass managed-role restrictions.

### Exact Proposed `GRANT` Statements (`supabase_admin`)
```sql
BEGIN;
GRANT INSERT ON TABLE net.http_request_queue TO postgres;
GRANT USAGE, SELECT ON SEQUENCE net.http_request_queue_id_seq TO postgres;
-- Optional ops inspection only (omit for strictest minimum):
-- GRANT SELECT ON TABLE net._http_response TO postgres;
-- Optional ONLY if Supabase Database Webhooks are enabled later:
-- GRANT INSERT ON TABLE net.http_request_queue TO supabase_functions_admin;
-- GRANT USAGE, SELECT ON SEQUENCE net.http_request_queue_id_seq TO supabase_functions_admin;
```

### Exact Proposed `REVOKE` Statements (`supabase_admin`, same transaction)
```sql
REVOKE ALL ON TABLE net.http_request_queue FROM PUBLIC;
REVOKE ALL ON TABLE net._http_response FROM PUBLIC;
REVOKE ALL ON SEQUENCE net.http_request_queue_id_seq FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA net FROM PUBLIC;
REVOKE USAGE ON SCHEMA net FROM PUBLIC;
COMMIT;
```

### Exact Rollback Statements (`supabase_admin`, restores captured pre-change ACLs)
```sql
BEGIN;
GRANT USAGE ON SCHEMA net TO PUBLIC;
GRANT SELECT, INSERT, UPDATE, DELETE, MAINTAIN ON TABLE net.http_request_queue TO PUBLIC;
GRANT SELECT, INSERT, UPDATE, DELETE, MAINTAIN ON TABLE net._http_response TO PUBLIC;
GRANT USAGE, SELECT, UPDATE ON SEQUENCE net.http_request_queue_id_seq TO PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA net TO PUBLIC;
REVOKE INSERT ON TABLE net.http_request_queue FROM postgres;
REVOKE USAGE, SELECT ON SEQUENCE net.http_request_queue_id_seq FROM postgres;
COMMIT;
```

### Expected Post-Change Behavior & Failure Recovery
- **Expected:** `anon`/`authenticated` have `USAGE=false`, `INSERT/SELECT=false`, `EXECUTE=false`; `postgres` retains `U*`, `X*`, direct `INSERT` on queue, and direct `USAGE, SELECT` on queue sequence; all 3 triggers (`on_client_changes`, `on_appointment_changes`, `on_communication_created`) enqueue & drain to `0` (`200`/`200`/`500` matching B2.13 Track B) with zero secrets in headers/payloads.
- **Failure recovery:** Any `42501 permission denied`, stalled queue (`> 0`), or unexpected ACL diff → immediately execute the exact Rollback SQL via `supabase_admin` (do not improvise new grants) and re-verify Track B.

---

## 3. Approval Status

- **Status:** **`AWAITING SEPARATE EXPLICIT APPROVAL & SUPABASE SUPPORT EXECUTION`**
- **Phase C (`docs/stage-b2-33-pg-net-staging-execution.md`):** Intentionally **NOT created** because no permission change occurred.
