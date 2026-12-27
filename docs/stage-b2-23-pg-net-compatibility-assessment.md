# Stage B2.23 — Phase E: `pg_net 0.20.4` PUBLIC Grant Compatibility Assessment

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PostgreSQL `17.12.0.010`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified.  
**Changes Executed:** **NONE** (read-only investigation; zero `GRANT`/`REVOKE` executed).  
**Verdict:** `PASS — CURRENT PERMISSIONS VERIFIED SUFFICIENT` *(no additional grants are required for webhook dispatch; `PUBLIC` grant removal requires `supabase_admin` coordination before production as documented below).*

---

## 1. Extension & Runtime Context (Live Staging Telemetry)

Queried read-only on `lciosyezfsmbyyxhbonn`:
- Installed extensions checked: `pg_net` **`0.20.4`** (owner `supabase_admin`, schema `public`), `supabase_vault` **`0.3.2`** (owner `supabase_admin`, schema `vault`). **`pg_graphql` is NOT installed.**
- `pg_publication_tables WHERE schemaname = 'net'`: **`[]`** (no `net` relation exposed in Realtime).
- Custom login roles (`pg_roles` excluding Supabase built-ins, `postgres`, `authenticator`, `pgbouncer`, `pg_monitor`): only **`cli_login_postgres`** (`0` custom application login roles).
- Existing staging webhook evidence (B2.13 Track B): `net._http_response = 5` (`[200, 200, 500, 200, 200]`), `net.http_request_queue = 0` — **triggers already dispatch cleanly with zero additional grants.**

### Trigger & Dispatch Helper Functions (`public.*`)
All 5 functions are owned by `postgres`, **`SECURITY DEFINER` (`prosecdef = true`)**, **`search_path = public, pg_temp`**, ACL `{postgres=X/postgres,service_role=X/postgres}`, with `anon_exec = false` and `auth_exec = false`:
- `on_client_changes()`
- `on_appointment_changes()`
- `on_communication_created()`
- `function_base_url()`
- `integration_webhook_secret()`

---

## 2. Exact Current ACL Inventory on `net` Objects (`lciosyezfsmbyyxhbonn`)

| Object | Owner | `prosecdef` | Current ACL | `anon` / `auth` Effective |
|---|---|---|---|---|
| Schema `net` | `supabase_admin` | — | `{supabase_admin=UC/supabase_admin,=U/supabase_admin,postgres=U*/supabase_admin,service_role=U/postgres,supabase_functions_admin=U/supabase_admin}` | `USAGE` via `PUBLIC` (`=U/supabase_admin`) |
| `net.http_request_queue` (table) | `supabase_admin` | — | `{supabase_admin=arwdDxtm/supabase_admin,=arwdm/supabase_admin,postgres=D*t*/supabase_admin}` | `SELECT` (+ `arwdm`) via `PUBLIC` |
| `net._http_response` (table) | `supabase_admin` | — | `{supabase_admin=arwdDxtm/supabase_admin,=arwdm/supabase_admin,postgres=D*t*/supabase_admin}` | `SELECT` (+ `arwdm`) via `PUBLIC` |
| `net.http_request_queue_id_seq` (seq) | `supabase_admin` | — | `{supabase_admin=rwU/supabase_admin,=rwU/supabase_admin}` | `rwU` via `PUBLIC` |
| `net.http_get`, `http_post`, `http_delete` | `supabase_admin` | **`false` (INVOKER)** | `{=X/supabase_admin,supabase_admin=X/supabase_admin,postgres=X*/supabase_admin,service_role=X/postgres,supabase_functions_admin=X/supabase_admin}` | `EXECUTE` via `PUBLIC` |
| Other 9 `net.*` functions (`_await_response`, `_encode_url_with_params_array`, `_http_collect_response`, `_urlencode_string`, `check_worker_is_up`, `http_collect_response`, `wait_until_running`, `wake`, `worker_restart`) | `supabase_admin` | `false` | `<default>` (`=X` to `PUBLIC`); `worker_restart`: `{=X/supabase_admin,supabase_admin=X/supabase_admin,postgres=X*/supabase_admin}` | `EXECUTE` via `PUBLIC` |
| `extensions.apply_pg_net_grants()` | `supabase_admin` | `false` | `{supabase_admin=X/supabase_admin}` | `false` / `false` |
| `extensions.grant_pg_net_access()` | `supabase_admin` | `false` | `{=X/supabase_admin,supabase_admin=X*/supabase_admin,dashboard_user=X/supabase_admin}` | `true` / `true` |

Migration 43 (`43_harden_pg_net_api_grants.sql`) already removed all explicit `postgres`-granted `USAGE` and `EXECUTE` privileges for `anon` and `authenticated`. `postgres` **cannot** revoke `supabase_admin`-owned `PUBLIC` grants.

---

## 3. Crucial Compatibility Finding & Security Analysis Matrix

**Key finding:** Because `net.http_post` / `http_get` / `http_delete` are **`SECURITY INVOKER` (`prosecdef = false`)**, they run as the calling trigger owner (`postgres`). Today, `postgres` only holds `D*t*` directly on `net.http_request_queue` and **NO direct grant** on `net.http_request_queue_id_seq` — it relies on `PUBLIC` (`=arwdm` and `=rwU`) to enqueue webhook rows!

Therefore:
- **Zero additional grants to `PUBLIC` are needed.**
- **Do NOT revoke `PUBLIC` in isolation** via `supabase_admin`: removing `PUBLIC` *without* granting `postgres` explicit `INSERT` on `net.http_request_queue` and `USAGE, SELECT` on `net.http_request_queue_id_seq` would **break** all three webhook triggers!

| Field | Schema `net` | `net.http_request_queue` | `net.http_request_queue_id_seq` | `net._http_response` | `net.http_{get,post,delete}` | Other 9 `net.*` functions |
|---|---|---|---|---|---|---|
| **Existing ACL** | `=U/supabase_admin`, `postgres=U*` | `=arwdm/supabase_admin`, `postgres=D*t*` | `=rwU/supabase_admin` | `=arwdm/supabase_admin`, `postgres=D*t*` | `=X/supabase_admin`, `postgres=X*` | Default `PUBLIC=X` |
| **Proposed ACL (Support only)** | Revoke `PUBLIC`; keep `postgres`, `service_role`, `supabase_functions_admin` `USAGE` | Revoke `PUBLIC`; grant `postgres` `INSERT` (+ `SELECT` only if needed) | Revoke `PUBLIC`; grant `postgres` `USAGE, SELECT` | Revoke `PUBLIC`; grant `postgres` `SELECT` only for ops checks | Revoke `PUBLIC`; keep `postgres`, `service_role`, `supabase_functions_admin` `EXECUTE` | Revoke `PUBLIC`; keep `postgres` `EXECUTE` only if needed |
| **Runtime dependency** | Resolve `net.http_post` | Trigger enqueue (`SECURITY INVOKER`) | `nextval()` for queue `id` | Optional response inspection | Trigger HTTP dispatch | Worker/utility helpers |
| **Current `PUBLIC` exposure** | Schema resolution | **High** if direct SQL role exists (plaintext `x-webhook-secret` header) | Low–Med | Med (response bodies/status) | High if direct SQL role exists (SSRF/enqueue) | Low–Med |
| **Staging exploitability** | Low (`net` excluded from `PGRST_DB_SCHEMAS`, `pg_graphql` absent, `net` not in Realtime, `0` custom login roles) | Same | Same | Same | Same | Same |
| **Narrower alternative** | Keep API-gateway isolation on staging; request `supabase_admin` remediation or `pg_net 1.0.0+` before production | Same | Same | Same | Same | Same |
| **Reversibility** | Re-grant `PUBLIC` (`supabase_admin` only) | Re-grant `PUBLIC` (`supabase_admin` only) | Re-grant `PUBLIC` (`supabase_admin` only) | Re-grant `PUBLIC` (`supabase_admin` only) | Re-grant `PUBLIC` (`supabase_admin` only) | Re-grant `PUBLIC` (`supabase_admin` only) |
| **Verification** | Run B2.5 Track B1–B5 + assert `has_table_privilege('anon','net.http_request_queue','SELECT') = false` & `has_table_privilege('authenticated',...) = false` | Same | Same | Same | Same | Same |

---

## 4. Proposed Future Remediation SQL (Documentation ONLY — NOT Executed; Requires `supabase_admin`)

```sql
-- PROPOSED ONLY — MUST BE REVIEWED & EXECUTED BY supabase_admin (Supabase Support),
-- NOT by postgres, and verified on staging before production.
GRANT INSERT ON TABLE net.http_request_queue TO postgres;
GRANT USAGE, SELECT ON SEQUENCE net.http_request_queue_id_seq TO postgres;
-- Optional read-only ops access:
-- GRANT SELECT ON TABLE net._http_response TO postgres;

REVOKE ALL ON TABLE net.http_request_queue FROM PUBLIC;
REVOKE ALL ON TABLE net._http_response FROM PUBLIC;
REVOKE ALL ON SEQUENCE net.http_request_queue_id_seq FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA net FROM PUBLIC;
REVOKE USAGE ON SCHEMA net FROM PUBLIC;
```

### Rollback SQL (Documentation ONLY — `supabase_admin`)
```sql
GRANT USAGE ON SCHEMA net TO PUBLIC;
GRANT SELECT, INSERT, UPDATE, DELETE, MAINTAIN ON TABLE net.http_request_queue TO PUBLIC;
GRANT SELECT, INSERT, UPDATE, DELETE, MAINTAIN ON TABLE net._http_response TO PUBLIC;
GRANT USAGE, SELECT, UPDATE ON SEQUENCE net.http_request_queue_id_seq TO PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA net TO PUBLIC;
REVOKE INSERT ON TABLE net.http_request_queue FROM postgres;
REVOKE USAGE, SELECT ON SEQUENCE net.http_request_queue_id_seq FROM postgres;
```

*(Note: Verify whether `pg_net` extension upgrades reset these ACLs via `extensions.apply_pg_net_grants()` or extension install scripts. No SQL above was executed.)*

---

## 5. Verdict

`PASS — CURRENT PERMISSIONS VERIFIED SUFFICIENT`
