# Stage B2.28 — Phase C: `pg_net` Security Remediation & Production Compatibility Plan

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PG `17.12`, `pg_net 0.20.4`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT queried, accessed, or modified.  
**Changes Executed:** **NONE** (planning only; zero `GRANT`, `REVOKE`, or `ALTER EXTENSION`).

---

## 1. Verified Staging Facts (Including `extensions.apply_pg_net_grants()`)

Read directly from staging `lciosyezfsmbyyxhbonn`:
1. `pg_net` `0.20.4` (owner `supabase_admin`) is installed; `pg_graphql` is **not** installed; `pg_publication_tables` for `net` is **`[]`**; only `cli_login_postgres` exists outside built-in roles.
2. **`extensions.apply_pg_net_grants()`** explicitly sets:
   - `net.http_get`, `net.http_post`, `net.http_delete` → **`SECURITY INVOKER` (`reset search_path`)** for `extversion >= 0.12.0`.
   - `revoke trigger, references, truncate on all tables in schema net from public;` (leaving `PUBLIC` with `=arwdm` = `SELECT, INSERT, UPDATE, DELETE, MAINTAIN` on PG17!).
   - `grant trigger, truncate on all tables in schema net to postgres with grant option;` (`D*t*`).
   - *"A role that holds no USAGE gets nothing"* — meaning **Migration 43's explicit revokes on `anon`/`authenticated` persist across `ALTER EXTENSION pg_net UPDATE`**.
   - Comment in `apply_pg_net_grants()` explicitly anticipates **`pg_net 1.0.0`** restricting `worker_restart` from `PUBLIC`.
3. `postgres` holds `U*` on schema `net`, `X*` on `http_{get,post,delete}`, `D*t*` on queue/response tables, and **no direct `INSERT` on `net.http_request_queue` or `USAGE, SELECT` on `net.http_request_queue_id_seq`** — relying on `supabase_admin`-owned `PUBLIC` grants.
4. `supabase_functions_admin` holds `USAGE` on `net` and `EXECUTE` on `http_{get,post,delete}` (Database Webhooks role). If Supabase Database Webhooks are enabled anywhere, revoking `PUBLIC` also needs explicit grants for `supabase_functions_admin`.
5. Note on `information_schema.role_table_grants`: returned `[]` for `cli_login_postgres` (restricted read role); authoritative ACL source is `pg_class.relacl` verified in B2.8 (`=arwdm/supabase_admin`, `=rwU/supabase_admin`).

---

## 2. Options Comparison

| Dimension | Option A — Retain Current `PUBLIC` Grants (Compensating Controls) | Option B — Replace `PUBLIC` With Narrow `postgres` Grants (`supabase_admin`) | Option C — Upgrade `pg_net` (Supported Supabase Release) |
|---|---|---|---|
| **Immediate behavior change** | None (already working; B1–B5 `PASS`) | Medium risk (must grant `INSERT` + sequence `USAGE, SELECT` *before* revoking `PUBLIC`) | Medium–High (extension behavior/version shift) |
| **Database-level exposure** | **Remains** (`PUBLIC` has `arwdm` on queue/response, `rwU` on seq, `X` on 12 funcs) | **Eliminated** for `anon`/`authenticated`/untrusted SQL roles | Depends on target release (`1.0.0+` restricts `worker_restart`; verify table/seq ACLs) |
| **API-gateway compensating controls** | Required (`net` excluded from `PGRST_DB_SCHEMAS`, `pg_graphql` absent, `net` not in Realtime, `0` custom login roles) | Defense in depth | Defense in depth |
| **Who can execute** | No action | **Supabase Support (`supabase_admin`) only** | Supabase platform upgrade / Support |
| **Upgrade persistence** | Default | **Unverified assumption** — `ALTER EXTENSION pg_net UPDATE` may re-grant `PUBLIC` | Platform-managed |
| **Rollback complexity** | N/A | Simple (`supabase_admin` re-grants exact original ACLs) | Hard (extension downgrades typically unsupported) |
| **Recommended role** | **Staging interim only (already accepted)** | **Staging test first via Support ticket, then prod gate** | **Long-term target once verified by Supabase** |

---

## 3. Staging Approval Gate — Proposed SQL & Rollback (DOCUMENTATION ONLY)

**Required approval:** Separate explicit operator approval + **Supabase Support (`supabase_admin`)** execution on `lciosyezfsmbyyxhbonn` only.

### Preflight Checks (Before Support Executes)
1. Confirm project ref = `lciosyezfsmbyyxhbonn`, `pg_net = 0.20.4`, `net.http_request_queue = 0`.
2. Snapshot exact `pg_namespace.nspacl`, `pg_class.relacl`, and `pg_proc.proacl` for schema `net`.
3. Confirm whether Supabase Database Webhooks (`supabase_functions_admin`) are used (not used by our 3 triggers; all 3 are `postgres`-owned `SECURITY DEFINER`).

### Proposed Remediation SQL (`supabase_admin` ONLY — NOT Executed)
```sql
BEGIN;
-- 1. Grant minimum direct privileges required by SECURITY INVOKER net.http_post
--    called from postgres-owned triggers BEFORE revoking PUBLIC.
GRANT INSERT ON TABLE net.http_request_queue TO postgres;
GRANT USAGE, SELECT ON SEQUENCE net.http_request_queue_id_seq TO postgres;
-- Optional read-only ops inspection (omit if not required):
-- GRANT SELECT ON TABLE net._http_response TO postgres;
-- If Supabase Database Webhooks are used, also grant supabase_functions_admin:
-- GRANT INSERT ON TABLE net.http_request_queue TO supabase_functions_admin;
-- GRANT USAGE, SELECT ON SEQUENCE net.http_request_queue_id_seq TO supabase_functions_admin;

-- 2. Remove PUBLIC exposure on pg_net objects.
REVOKE ALL ON TABLE net.http_request_queue FROM PUBLIC;
REVOKE ALL ON TABLE net._http_response FROM PUBLIC;
REVOKE ALL ON SEQUENCE net.http_request_queue_id_seq FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA net FROM PUBLIC;
REVOKE USAGE ON SCHEMA net FROM PUBLIC;
COMMIT;
```

### Rollback SQL (`supabase_admin` ONLY — Restores Exact Staging ACL Flags)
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

### Post-Change Verification & Failure Recovery
1. Verify `has_table_privilege('anon','net.http_request_queue','SELECT') = false`, same for `authenticated`.
2. Re-run B2.5 Track B1–B5 synthetic webhook dispatch (confirm `200`/`200`/`500`, queue drains to `0`, zero secret leaks).
3. Verify `anon`/`authenticated` `USAGE` on `net` = `false`, `EXECUTE` on `net.http_post` = `false`.
4. **Failure recovery trigger:** Any trigger raises `42501 permission denied` or `net.http_request_queue` fails to drain → immediately run Rollback SQL via Support and re-verify Track B.

---

## 4. Production `pg_net` Checklist (Placeholders — Production NOT Queried!)

> **Do NOT assume staging ACLs match production (`nmrnbwnyivxktbjukspu`).**

- [ ] Actual production PostgreSQL version: `<TBD — verify in prod window>`
- [ ] Actual production `pg_net` version: `<TBD>`
- [ ] Production `net` schema / table / sequence / function ACL snapshot: `<TBD>`
- [ ] Production `extensions.apply_pg_net_grants()` body matches staging?: `<TBD>`
- [ ] Production `pg_graphql` / Realtime `net` / `PGRST_DB_SCHEMAS` / custom login roles: `<TBD>`
- [ ] Existing production webhook triggers & `supabase_functions_admin` Database Webhooks inventory: `<TBD>`
- [ ] Backup / PITR verified prior to maintenance window: `<TBD>`
- [ ] Maintenance window & Support escalation contact scheduled: `<TBD>`
- [ ] Monitoring alerts configured for `42501` DB errors, `net.http_request_queue` depth > 0, and Edge `401`/`5xx` spikes: `<TBD>`
- [ ] Rollback trigger thresholds approved (`permission denied` on trigger, queue stall > 2 min, webhook failure spike): `<TBD>`
- [ ] Staging Option B or Option C passed full Track B + security assertions first: `<PENDING>`
