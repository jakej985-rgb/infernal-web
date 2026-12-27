# Stage B2.131 (V-34) — Production Package A Containment Readiness Review (B2.21F)

**Date:** 2026-12-27 (UTC)  
**Target Package:** [A-seven-table-privilege-containment.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/A-seven-table-privilege-containment.sql)  
**Package A SHA-256:** `0111ee6f0edb4a80a10dd73f11865f9d97edcfa6599218d8ca836ce5b56ce0a5`  
**Target Environment:** Production Supabase `Ink N Steel` (`nmrnbwnyivxktbjukspu`, `us-east-2`, PostgreSQL `17.12.0.002`)  
**Verdict:** **`READY FOR SEPARATE EXECUTION AUTHORIZATION`**

> **CRITICAL AUTHORIZATION NOTICE:**  
> This verdict means Package A is technically prepared for the operator to consider authorizing in a separate execution step. It does **NOT** authorize execution. Zero production or staging mutations, zero business-row reads, zero aggregate data audits, and zero secret reads occurred in B2.21F.

> **CRITICAL SECURITY CLASSIFICATION:**  
> Package A removes `PUBLIC`/`anon` access and excess `authenticated` privileges (`DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER`, PG 17 `MAINTAIN`, and `INSERT`/`UPDATE` on `integration_settings`). **Package A does NOT enable RLS and does NOT enforce authenticated cross-tenant isolation.** Any authenticated user can still read/write across organizations on the 6 DML tables (and `SELECT` `integration_settings`, including legacy `smtp_password`) until Packages `C`, `D1`–`D7`, and `B` are applied. Treat the post-Package-A window as a controlled, time-limited exposure.

---

## 1. Current Baseline & Production Identity

### Git & Reference Baseline
- **Worktree:** `/home/m3tal/apps/infernal-web-private-docs` *(no branch switch performed)*
- **Active branch / HEAD:** `fix/b2-rls-compatibility` @ `3d62e8b8169d1a64e1475f7b3c6cfbe71f967757` *(merged into `nightly` via PR #181)*
- **`origin/nightly`:** `a1ebf1643db7d91bac6394fc3118358671db763c` (`v1.0.18-nightly.10`)
- **`origin/rc`:** `784998470ae17a581b5cd13801d3c454260586e0`
- **`origin/main`:** `3abd3c6254a995fc341bd593d69e990d347ce19c`
- **Pre-existing working-tree files preserved untouched:** `M docs/stage-b2-final-readiness-report.md`, `?? deno.lock`, `?? docs/sql/proposed-production-rls/{A,C,D1..D7,E,F}.sql`, `?? docs/stage-b2-{117..123,125,126,128,130}*.md`.
- **Prior report references:**
  - B2.21C: [stage-b2-128-v31-production-seven-table-rls-containment-design.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-128-v31-production-seven-table-rls-containment-design.md)
  - B2.21D: [stage-b2-129-v32-nightly-rls-compatibility-remediation.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-129-v32-nightly-rls-compatibility-remediation.md)
  - B2.21E: [stage-b2-130-v33-nightly-rls-compatibility-integration.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-130-v33-nightly-rls-compatibility-integration.md)

### Verified Production Metadata Baseline (Read-Only, Zero Business Rows Read)
- **Project:** `Ink N Steel` (`nmrnbwnyivxktbjukspu`), `us-east-2`, `ACTIVE_HEALTHY`, `PostgreSQL 17.12 on aarch64-unknown-linux-gnu` (`17.12.0.002`).
- **Executor role (MCP read-only metadata queries):** `postgres`.
- **Schema migrations recorded:** `22` (`min_ver = '00'`, `max_ver = '32'`).
- **Installed extensions:** `pg_net 0.20.3` *(note: staging is `0.20.4`)*, `pg_stat_statements 1.11`, `pgcrypto 1.3`, `plpgsql 1.0`, `supabase_vault 0.3.1`, `uuid-ossp 1.1`. **`cron` schema absent (`false`).**
- **PostgREST schema config (`authenticator` role):** `pgrst.db_schemas = NULL` (default exposes `public`).
- **Non-target `public` tables with RLS disabled:** **`[]` (zero)** — only the 7 target tables have RLS disabled.
- **Views / materialized views referencing the 7 tables:** **`[]` (zero)** — no view-owner bypass path exists.
- **Triggers on `auth.users`:** **`[]` (zero)**.
- **`public.integration_secrets` present:** `true`; **`vault` schema present:** `true`.
- **All 7 target tables (`inventory`, `quotes`, `clients`, `appointments`, `integration_settings`, `documents`, `communications`):**
  - Owner: `postgres`; `rls_enabled = false`; `rls_forced = false`; `policy_count = 0`; `replica_identity = 'd'`; all 7 in `supabase_realtime`.
  - Exact live `relacl` on all 7: `{postgres=arwdDxtm/postgres,anon=arwdDxtm/postgres,authenticated=arwdDxtm/postgres,service_role=arwdDxtm/postgres}` *(zero `PUBLIC` ACE; includes PostgreSQL 17 **`m` = `MAINTAIN`** privilege!)*.
  - Explicit `pg_attribute.attacl`: **`0` columns** on all 7 tables — all **`1,536`** `information_schema.column_privileges` rows (`appointments=240`, `clients=208`, `communications=176`, `documents=128`, `integration_settings=176`, `inventory=192`, `quotes=416`) are derived from table-level `relacl`.
- **Schema ACLs:**
  - `public`: `{pg_database_owner=UC/pg_database_owner,=U/pg_database_owner,postgres=U/pg_database_owner,anon=U/pg_database_owner,authenticated=U/pg_database_owner,service_role=U/pg_database_owner}`
  - `net`: `USAGE` granted to `PUBLIC`, `supabase_functions_admin`, `postgres`, `anon`, `authenticated`, `service_role` *(separate `pg_net` production gate; outside Package A)*.
  - `vault`: `anon`/`authenticated` have `USAGE = false`; `postgres` (`U*`) and `service_role` (`U`) have `USAGE`.
- **Role attributes & memberships (`pg_roles` / `pg_auth_members`):**
  - `authenticator`: `LOGIN`, `NOINHERIT`, member of `anon`, `authenticated`, `service_role` (`inherit_option=false`, `set_option=true`).
  - `anon`: `NOLOGIN`, `INHERIT`, `NOBYPASSRLS`, **0 memberships**.
  - `authenticated`: `NOLOGIN`, `INHERIT`, `NOBYPASSRLS`, **0 memberships**.
  - `service_role`: `NOLOGIN`, `INHERIT`, `BYPASSRLS`, **0 memberships**.
  - `postgres`: `LOGIN`, `INHERIT`, `BYPASSRLS`, `CREATEDB`, `CREATEROLE`, member of `anon`, `authenticated`, `authenticator`, `service_role`, `pg_read_all_data`, `pg_monitor`, `pg_signal_backend`, `pg_create_subscription`, `supabase_privileged_role`.
  - `cli_login_postgres` → `postgres` (`NOINHERIT`, `SET`); `supabase_storage_admin` → `authenticator` (`NOINHERIT`, `SET`).
- **`pg_default_acl` in `public` (CRITICAL ongoing hygiene finding):**
  - Both `postgres` and `supabase_admin` grant `arwdDxtm` on **future tables**, `X` on **future functions**, and `rwU` on **future sequences** to `postgres, anon, authenticated, service_role`.
  - Does **not** retroactively re-grant privileges on existing tables, so Package A remains durable on the 7 target tables — **however**, any newly created or recreated table in `public` will inherit full `anon`/`authenticated` grants unless default ACLs are hardened separately or explicit `REVOKE`s accompany table creation.

---

## 2. Statement-by-Statement Package A Revalidation

**Source file:** [A-seven-table-privilege-containment.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/A-seven-table-privilege-containment.sql) (134 lines, **unmodified**; SHA-256 `0111ee6f0edb4a80a10dd73f11865f9d97edcfa6599218d8ca836ce5b56ce0a5`).

| Lines | Statement / Object | Current Prod State | Proposed Change | Resulting State | App Dependency | Rollback Command | Rollback Risk |
|---|---|---|---|---|---|---|---|
| `33` | `BEGIN;` | — | Start single atomic transaction | All statements commit or roll back together | — | Automatic on error / `ROLLBACK;` | None |
| `36–51` | `DO $$` existence check (7 tables) | All 7 base tables exist in `public` | Read-only metadata assertion; raises if any missing | Zero rows or objects modified | Prevents partial containment on wrong DB | N/A (read-only) | None |
| `54–62` | `REVOKE ALL ON TABLE <7 tables> FROM PUBLIC, anon, authenticated;` | `anon`, `authenticated` hold `arwdDxtm` (incl. PG 17 `MAINTAIN`); `PUBLIC` has no ACE; `0` explicit `attacl` | Revoke all 8 PG 17 table privs + any explicit column grants from `PUBLIC`, `anon`, `authenticated` | `PUBLIC`/`anon`/`authenticated` have zero grants until next statements inside same tx | Stops all unauthenticated REST/Realtime exposure & removes `D`/`D_trunc`/`x`/`t`/`m` | **PROHIBITED** to restore `PUBLIC`/`anon`/`DELETE`/`TRUNCATE`/`REFERENCES`/`TRIGGER`/`MAINTAIN` | **High/Critical** if blindly restored |
| `66–73` | `GRANT SELECT, INSERT, UPDATE ON TABLE <6 tables> TO authenticated;` | Granted inside `arwdDxtm` | Restore minimal DML on `inventory`, `quotes`, `clients`, `appointments`, `documents`, `communications` | `authenticated` holds `arw` only (`SELECT, INSERT, UPDATE`); `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER`, `MAINTAIN` denied | Preserves all `origin/main` + `origin/nightly` reads, creates, updates, soft-deletes | Keep `arw`; do not restore `dDxtm` | N/A |
| `78` | `GRANT SELECT ON TABLE public.integration_settings TO authenticated;` | Granted inside `arwdDxtm` | Restore read-only `SELECT` on all 11 cols (incl. `smtp_password` until **Package B**) | `authenticated` holds `r` only (`INSERT`/`UPDATE`/`DELETE`/`TRUNCATE`/`REFERENCES`/`TRIGGER`/`MAINTAIN` denied) | Preserves `origin/main` `.stream()` (`SELECT *`) and `origin/nightly` 10-col `.select()` | Only if an unforeseen legacy client writes directly: `GRANT INSERT, UPDATE ON TABLE public.integration_settings TO authenticated;` | **Medium**: also re-grants `INSERT`/`UPDATE` on `smtp_password` until Package B runs |
| `81–89` | `GRANT ALL ON TABLE <7 tables> TO service_role;` | `service_role` holds `arwdDxtm` | Re-affirm all 8 PG 17 table privs (`arwdDxtm`) | `service_role` unchanged (`arwdDxtm`, `grantable=false`) | All Edge Functions (`supabaseAdmin`) | N/A (unchanged from baseline) | None |
| `91` | `COMMIT;` | — | Atomically publish ACL changes | Instantaneous visibility on commit | — | See Section 6 | See Section 6 |

### Ten-Point Package A Criteria Check
1. Removes all table-level privileges from `anon` on all 7 tables (incl. PG 17 `MAINTAIN`): **YES** (verified in PG 17).
2. Removes all column-level privileges from `anon` (both derived `information_schema.column_privileges` and explicit `pg_attribute.attacl`): **YES** (verified in PG 17, including adversarial explicit `attacl` test).
3. Removes unnecessary `authenticated` `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER` (plus PG 17 `MAINTAIN`): **YES**.
4. Preserves required `authenticated` `SELECT`, `INSERT`, `UPDATE` on the 6 DML tables until RLS is installed: **YES**.
5. Removes `authenticated` `INSERT`/`UPDATE` from `integration_settings` (service-role-only writes): **YES**.
6. Preserves `service_role` privileges (all 8 PG 17 privileges): **YES**.
7. Preserves `postgres` ownership and administrative grantable privileges: **YES**.
8. Does not break required trigger execution: **YES** (verified live in PG 17 — all 3 triggers fired 5/5 stubbed `net.http_post` calls under `authenticated` DML).
9. Does not alter function ownership: **YES** (zero `ALTER FUNCTION` statements).
10. Does not change unrelated tables: **YES** (verified via `public.unrelated_sentinel` ACL comparison).

### Non-Blocking Comment-Drift Observations (Package A Intentionally Unmodified)
1. **Lines 25–27** say `"see Package D5 to tighten authenticated to SELECT-only"` — slightly stale because line 78 of Package A **already** tightens `authenticated` to `SELECT`-only on `integration_settings`.
2. **Line 75** says `"Flutter only reads via stream()"` — accurate for `origin/main` (`3abd3c62`), superseded on `origin/nightly` (`a1ebf164`) by explicit 10-column `.select()` + Realtime re-fetch.
3. **Line 106** post-check comment says `"'postgres' and 'service_role': all 7 privileges"` — omits PostgreSQL 17's 8th privilege `MAINTAIN` (`m` in `relacl`), which `information_schema.table_privileges` does not display. `PACKAGE-A-postflight-readonly.sql` explicitly verifies `MAINTAIN` too.
4. **Line 133** minimal rollback comment (`GRANT INSERT, UPDATE ON TABLE public.integration_settings TO authenticated;`) omits warning that it also temporarily restores column-level `INSERT`/`UPDATE` on `smtp_password` until Package B runs (verified in PG 17).
5. **Line 19** notes repo verification against `origin/main` and `origin/nightly`; deployed production Edge Function bundle versions remain **`UNVERIFIED`** (see Section 3).

None of these observations alter SQL execution semantics or justify modifying Package A before authorization.

---

## 3. Application Compatibility Review (`origin/main` vs. `origin/nightly`)

> **Important Unverified Boundary:** Deployed production Edge Function bundle versions on `nmrnbwnyivxktbjukspu` cannot be proven to match `origin/main` Git source without reading deployment bundle metadata/source (not inspected here). Deployed bundle identity is therefore **`UNVERIFIED`**.

| Table | `origin/main` (`3abd3c62`) | `origin/nightly` (`a1ebf164`, `v1.0.18-nightly.10`) | Edge Functions (`supabaseAdmin` / `service_role`) | Hard `.delete()`? | Package A Impact |
|---|---|---|---|---|---|
| `inventory` | `inventory_service.dart`: `.stream()`, `.insert()`, `.update()`, soft-delete `.update()` *(no UI admin gate)* | Same table ops; `InventoryHubPage` gated to `RolePermissions.isShopAdmin` | None | **None** | **Safe** (`arw` preserved) |
| `quotes` | `quote_service.dart`: `.stream()`, `.insert()`, `.update()`, soft-delete `.update()` *(emits `'default-artist-uuid'` / `orElse: () => 1`)* | Same table ops; fail-closed `resolveCreateIdentity` / `resolveClientUuid` | None | **None** | **Safe** (`arw` preserved) |
| `clients` | `client_service_supabase_impl.dart`: `.select()`, `.stream()`, `.insert()`, `.update()`, soft-delete `.update()` | Same table ops | `sync-contact`, `send-email` (`main`+`nightly`); `media-storage`, `private-documents`, `id-scans` (`nightly`) | **None** | **Safe** (`arw` + triggers + `service_role`) |
| `appointments` | `appointment_service_supabase_impl.dart`: `.select()`, `.stream()`, `.insert()`, `.update()`, soft-delete `.update()` | Same table ops | `sync-appointment`, `sync-all-appointments` (`main`+`nightly`); `media-storage`, `private-documents` (`nightly`) | **None** | **Safe** (`arw` + triggers + `service_role`) |
| `integration_settings` | `integration_service.dart:118-119`: `.stream(primaryKey: ['org_id'])` (**`SELECT *`**) | `integration_service.dart:14,186-202`: explicit 10-col `kIntegrationSettingsPublicColumns` `.select()` + Realtime re-fetch | `auth-google`, `disconnect-integration`, `save-smtp-config`, `send-email`, `sync-all-appointments`, `sync-appointment`, `sync-contact` — **all use `supabaseAdmin` (`service_role`)** | **None** | **Safe** (`SELECT` preserved incl. `smtp_password` for `origin/main` `.stream()` until Package B!) |
| `documents` *(legacy)* | `document_service.dart:27,47,84,125,137`: direct `.from('documents')` + `'uploaded_by_user_id': 'default-admin-uuid'` + public Storage `getPublicUrl` | **Retired** fail-closed stub (`UnsupportedError`); replaced by `client_documents` / `client_id_scans` | None | **None** | **Safe** (`arw` preserved until `nightly` rollout + `D6`) |
| `communications` | `communication_service.dart`: `.stream()`, `.insert()`, soft-delete `.update()` | Same table ops | `send-email` (`service_role`; `nightly` adds `email_delivery_claims` RPCs) | **None** | **Safe** (`arw` + trigger + `service_role`) |

### Additional Compatibility Checks
- **`.delete()` audit across entire `app/lib` and `supabase/functions`:** On `origin/main` and `origin/nightly`, the only database `.delete()` calls target `crash_reports` (platform admin), `claim-shop-request` rollback (`users`/`settings`/`organizations`), `disconnect-integration` (`integration_secrets`), and `platform-email` (transient secret/state cleanup) — **zero** hard `.delete()` calls target any of the 7 Package A tables!
- **`supabaseClient` (anon-key/user-JWT client) audit in `origin/main` Edge Functions:** `disconnect-integration:25`, `get-google-contacts:26`, `save-smtp-config:42`, `sync-all-appointments:26`, and `test-smtp-connection:26` call `supabaseClient.auth.getUser()` **only**. Every table read/write uses `supabaseAdmin` (`SUPABASE_SERVICE_ROLE_KEY`).
- **Legacy `origin/main` Edge Function security differences (preserved for tracking — unaffected by Package A):**
  - `save-smtp-config/index.ts:71-76` writes AES-256-CBC ciphertext to `integration_secrets` (no caller-role check).
  - `disconnect-integration/index.ts:63-76` writes `smtp_password: null` to `integration_settings` (no caller-role check).
  - `send-email`, `sync-contact`, `sync-appointment` lack `x-webhook-secret` verification (`origin/main` `send-email` uses AES-256-CBC while `origin/nightly` uses AES-256-GCM only and rejects legacy CBC!).
- **RPCs referencing the 7 tables:** Production catalog scan found **zero** non-trigger functions accessing any of the 7 tables (`guard_claimed_shop_request_update` matched only the literal word `'clients'` in its error message string).
- **Background jobs / `pg_cron`:** `cron` schema does not exist on production; `app/lib` contains no `Workmanager`/`BackgroundFetch`/cron references touching the 7 tables.
- **Realtime:** All 7 tables remain in `supabase_realtime`. Package A stops `anon` row leakage; authenticated cross-tenant Realtime access continues until Packages `C` + `D1`–`D7` enable RLS.
- **Client `.eq('org_id', ...)` is NOT security enforcement:** Treated strictly as query scoping, never authorization.

---

## 4. Trigger & Function Compatibility

| Function | Trigger / Table | Owner | `SECDEF` | `search_path` | `PUBLIC`/`anon`/`auth`/`sr` `EXECUTE` | Flags Verified (Metadata Only) |
|---|---|---|---|---|---|---|
| `on_client_changes()` | `on_client_changes_trigger` (`AFTER I/U/D` on `clients`) | `postgres` | `true` | **`NULL` (mutable)** | `T / T / T / T` | `net.http_post=T`, `function_base_url=T`, `DELETE=T`, `x-webhook-secret=F`, `vault=F`, `integration_settings=F` |
| `on_appointment_changes()` | `on_appointment_changes_trigger` (`AFTER I/U/D` on `appointments`) | `postgres` | `true` | **`NULL` (mutable)** | `T / T / T / T` | `net.http_post=T`, `function_base_url=T`, `DELETE=T`, `x-webhook-secret=F`, `vault=F`, `integration_settings=F` |
| `on_communication_created()` | `on_communication_created_trigger` (`AFTER I` on `communications`, Email/OUTBOUND/PENDING) | `postgres` | `true` | **`NULL` (mutable)** | `T / T / T / T` | `net.http_post=T`, `function_base_url=T`, `DELETE=F`, `x-webhook-secret=F`, `vault=F`, `integration_settings=F` |
| `function_base_url()` | Internal helper | `postgres` | `false` | **`NULL` (mutable)** | `F / F / F / T` | `postgres` & `service_role` `EXECUTE=true` |

- **Why Package A cannot break triggers:** All 3 triggers are `SECURITY DEFINER` owned by `postgres`. `postgres` retains table ownership and `EXECUTE` on both the trigger functions and `function_base_url()`. Trigger invocation on `authenticated` `INSERT`/`UPDATE` succeeded **5/5** (`net.http_calls=5`) in disposable PG 17 post-Package-A testing.
- **Future separate transition (Migration 44 / Vault / Webhooks — NOT part of Package A):**
  1. Provision Vault secret `integration_webhook_secret` (`>= 32` UTF-8 bytes) matching Edge Function secret `INTERNAL_WEBHOOK_SECRET`.
  2. Apply Migration 44 (adds `email_delivery_claims`, `integration_delete_events`, `oauth_state_nonces`, hardens `search_path`, adds `x-webhook-secret` header, revokes trigger `EXECUTE` from `PUBLIC`/`anon`/`authenticated`).
  3. Deploy `nightly` `send-email`, `sync-appointment`, `sync-contact` atomically with trigger activation (plus SMTP re-save notice for AES-256-CBC → AES-256-GCM).
  4. Resolve `pg_net 0.20.3` `PUBLIC` grant exposure separately (production gate).

---

## 5. Exact Before / After Effective Privilege Matrix (All 8 PG 17 Privileges)

Legend: `S`=SELECT, `I`=INSERT, `U`=UPDATE, `D`=DELETE, `Tr`=TRUNCATE, `R`=REFERENCES, `Tg`=TRIGGER, `M`=MAINTAIN (PG 17-only, omitted by `information_schema.table_privileges`!).

| Tables | Role | Before (Live Prod) | After Package A | Layer Notes (Table + Col + `PUBLIC` + Membership) | Status / Later Package |
|---|---|---|---|---|---|
| **6 DML tables** (`inventory`, `quotes`, `clients`, `appointments`, `documents`, `communications`) | `PUBLIC` | none *(no ACE)* | **none** | 0 `relacl` ACE, 0 `attacl`, 0 `info_schema` rows | Contained |
| **6 DML tables** | `anon` | `S,I,U,D,Tr,R,Tg,M` | **none** | 0 table, 0 col (`340` rows removed*), 0 memberships | **Contained** |
| **6 DML tables** | `authenticated` | `S,I,U,D,Tr,R,Tg,M` | **`S,I,U`** *(temp)* | Derived cols = `S,I,U` only; 0 `R`/`D`/`Tr`/`Tg`/`M`; **NO RLS!** | Temp until `C` + `D1–D4,D6,D7` |
| **6 DML tables** | `service_role` | `S,I,U,D,Tr,R,Tg,M` | `S,I,U,D,Tr,R,Tg,M` | `BYPASSRLS`; Edge Functions continuity | Preserved |
| **6 DML tables** | `postgres` | `S,I,U,D,Tr,R,Tg,M` (`*`) | `S,I,U,D,Tr,R,Tg,M` (`*`) | Table owner; grantable; triggers fire as `postgres` | Preserved |
| **`integration_settings`** | `PUBLIC` | none *(no ACE)* | **none** | 0 `relacl` ACE, 0 `attacl`, 0 `info_schema` rows | Contained |
| **`integration_settings`** | `anon` | `S,I,U,D,Tr,R,Tg,M` | **none** | 0 table, 0 col (`44` rows removed), 0 memberships | **Contained** |
| **`integration_settings`** | `authenticated` | `S,I,U,D,Tr,R,Tg,M` | **`S`** *(temp, all 11 cols incl. `smtp_password`)* | 0 `I`/`U`/`D`/`Tr`/`R`/`Tg`/`M`; **still reads `smtp_password` until Package B!** | Temp until `B` + `D5` |
| **`integration_settings`** | `service_role` | `S,I,U,D,Tr,R,Tg,M` | `S,I,U,D,Tr,R,Tg,M` | `BYPASSRLS`; Edge Function writes intact | Preserved |
| **`integration_settings`** | `postgres` | `S,I,U,D,Tr,R,Tg,M` (`*`) | `S,I,U,D,Tr,R,Tg,M` (`*`) | Table owner; grantable | Preserved |

*\*Column-grant row totals (`information_schema.column_privileges`): before Package A = `1,536` (`384 × 4` roles; `anon` holds `384` rows across all 7 tables = `340` on the 6 DML tables + `44` on `integration_settings`). After Package A = `anon`: **`0` rows**, `PUBLIC`: **`0` rows**, `authenticated`: `255` on the 6 DML tables (`85 × 3` `I/S/U`) + `11` on `integration_settings` (`S` only, incl. `smtp_password` until Package B) = **`266` rows**, `service_role`: `384`, `postgres`: `384`.*

**Effective-privilege checks confirmed:**
- `pg_auth_members`: `anon` and `authenticated` have **0** role memberships; `authenticator` has `NOINHERIT` (`rolinherit=false`).
- `pg_attribute.attacl`: **0** explicit column ACLs on production; disposable PG 17 adversarial test additionally proved `REVOKE ALL ON TABLE ... FROM PUBLIC, anon, authenticated;` clears explicit `attacl` AND explicit `PUBLIC` grants.
- `pg_default_acl`: `postgres` and `supabase_admin` default ACLs still grant `arwdDxtm` to `anon`/`authenticated` on **future** tables created in `public` — tracked as a separate hardening item.
- **No tenant isolation claim:** Authenticated cross-tenant reads/writes remain possible until RLS is enabled by Packages `C` + `D1`–`D7`.

---

## 6. Rollback & Emergency Recovery Plan

> **DO NOT EXECUTE ROLLBACK UNLESS AUTHORIZED.**  
> **NEVER** blindly restore the pre-execution grant state — doing so recreates critical anonymous exposure and destructive privileges.

- **Pre-execution snapshot (mandatory before running Package A):** Save Section 2–6 output of `PACKAGE-A-preflight-readonly.sql` (table ACLs, `relacl`, `table_privileges`, `column_privileges` summary, role memberships, trigger ownership/EXECUTE).
- **Transaction protection:** Package A is wrapped in a single `BEGIN; ... COMMIT;`. Any error (including the missing-table `DO $$` assertion or a lock/statement timeout) rolls back **all** statements atomically with **zero** partial privilege changes (verified in PG 17).
- **Failed-transaction recovery:** Run `ROLLBACK;` if inside an interactive session, verify `PACKAGE-A-preflight-readonly.sql` returns pre-change state and `PACKAGE-A-postflight-readonly.sql` returns `BLOCKED`, diagnose root cause, and retry only under authorization.
- **Prohibited privileges (NEVER restore as rollback):**
  - Any grant to `PUBLIC` or `anon`.
  - `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER`, or `MAINTAIN` to `authenticated`.
- **Safe minimal rollback (ONLY if an unforeseen legacy authenticated client truly writes `integration_settings` directly — unexpected per repo evidence):**
  ```sql
  -- PROPOSED ONLY — NOT EXECUTED
  BEGIN;
  GRANT INSERT, UPDATE ON TABLE public.integration_settings TO authenticated;
  COMMIT;
  ```
  - **Risk:** Verified in PG 17 to also restore column-level `INSERT`/`UPDATE` on `integration_settings.smtp_password` for `authenticated` until Package B runs (does **not** restore `PUBLIC`/`anon`/`DELETE`/`TRUNCATE`/`REFERENCES`/`TRIGGER`/`MAINTAIN`). Prefer fixing the caller to go through `service_role` Edge Functions immediately.
- **Controlled emergency access procedure (if an emergency write/delete is required):**
  1. Perform the operation via an authorized, audited `service_role` Edge Function or `postgres` SQL window inside an explicit change ticket.
  2. Never temporarily widen `anon` or `authenticated` grants to `DELETE`/`TRUNCATE`.
- **Rollback verification:** Re-run `PACKAGE-A-postflight-readonly.sql` (expect `BLOCKED` strictly on check `authenticated_select_only_on_integration_settings`, and `PASS` on all `PUBLIC`/`anon`/excess-privilege/`service_role`/trigger checks).
- **PostgREST schema cache:** Regular PostgREST queries check role privileges dynamically per statement; reload (`NOTIFY pgrst, 'reload schema';`) only if OpenAPI / `OPTIONS` introspection appears stale.

---

## 7. Read-Only Preflight & Postflight Assertion Scripts

Created under `docs/sql/proposed-production-rls/` (**not moved into `supabase/migrations/`**, **not executed on production**):

1. **[PACKAGE-A-preflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-A-preflight-readonly.sql)**
   - Header: `READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION`.
   - Pure `SELECT` catalog queries (safe inside `BEGIN READ ONLY; ... ROLLBACK;`).
   - Checks: PG 17 major version, `postgres` membership, `public` schema, 5 roles, 7 base tables owned by `postgres`, RLS=off & 0 policies, zero unexpected `anon`/`authenticated` memberships & `authenticator` `NOINHERIT`, 3 active `postgres`-owned `SECDEF` triggers, `function_base_url()`, explicit `attacl` warning, `pg_default_acl` future-table warning, pre-existing excess grants warning, views referencing target tables warning.
   - Outputs `OVERALL_VERDICT = PASS` / `BLOCKED` plus full snapshot sections.
2. **[PACKAGE-A-postflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-A-postflight-readonly.sql)**
   - Header: `READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION`.
   - Pure `SELECT` catalog queries (safe inside `BEGIN READ ONLY; ... ROLLBACK;`).
   - Checks: 7 tables owned by `postgres`, 0 `PUBLIC`/`anon` `table_privileges`, 0 `PUBLIC`/`anon` across all 8 PG 17 privileges (`MAINTAIN` included) and `relacl`, 0 `PUBLIC`/`anon` `column_privileges` & `attacl`, `authenticated` exact `S/I/U` on 6 DML tables & `S`-only on `integration_settings`, zero unexpected `authenticated` `attacl`/`REFERENCES`, `service_role` all 8 PG 17 privileges, `postgres` grantable owner + `MAINTAIN`, RLS unchanged (`false`/0 policies), 3 triggers + 7 `supabase_realtime` tables intact, zero unexpected role memberships.
   - Outputs `OVERALL_VERDICT = PASS` / `BLOCKED` plus resulting privilege snapshot.

- **Digests (SHA-256):**
  - `PACKAGE-A-preflight-readonly.sql`: `ade1e3f16fa378c573acfdd50dc9ca39a404d281cc5b5af12882e9dfa69e2b79`
  - `PACKAGE-A-postflight-readonly.sql`: `2f34eb3c2ec2b8a7265ca1fd802924b4644096676f2d32c6f9e98f051db12d18`

---

## 8. Operational Impact & Locking Assessment

- **Verified PostgreSQL 17 lock behavior (disposable `postgres:17` empirical test):**
  - Inside `BEGIN; REVOKE ALL ...; GRANT ...; SELECT ... FROM pg_locks; ROLLBACK;`, **zero relation-level lock remained held on the target user table** — only `AccessShareLock` on `pg_class`/indexes and an `object`-level `AccessShareLock` (catalog tuple update lock on `pg_class` is released immediately post-update; concurrent `GRANT`/`REVOKE`/`ALTER TABLE` serialize on the target `pg_class` row).
  - Concurrent test with `SET lock_timeout = '500ms'` while another session held active `AccessShareLock` + `RowExclusiveLock` (`SELECT` + `INSERT`) on `public.clients` returned **`REVOKE_COMPLETED_WITHOUT_BLOCKING`** immediately.
- **Transaction safety:** Single `BEGIN; ... COMMIT;` wraps the entire package atomically. Recommended operator session guard before running Package A (without editing the file):
  ```sql
  SET lock_timeout = '5s';
  SET statement_timeout = '15s';
  ```
- **Downtime:** **No downtime estimate invented.** Locking evidence shows normal `SELECT`/`INSERT`/`UPDATE` DML does not block Package A, and Package A does not acquire table-level blocking locks against normal DML.
- **Active requests & session recycling:** Existing sessions do **not** need recycling; PostgreSQL enforces table privileges dynamically on each statement. Any in-flight `anon` query or unexpected `authenticated` `DELETE`/`integration_settings` write committed after Package A receives `SQLSTATE 42501 (permission denied)`.
- **PostgREST schema cache reload:** Not required for normal DML privilege enforcement (PostgreSQL checks grants per request). Optional `NOTIFY pgrst, 'reload schema';` only if OpenAPI / `OPTIONS` metadata appears stale ([PostgREST Schema Cache docs](https://docs.postgrest.org/en/v12/references/schema_cache.html), [PostgREST Auth docs](https://docs.postgrest.org/en/v12/references/auth.html)).
- **Partial-execution detection:** Single transaction prevents partial state; detect failures by SQL exit code/exception and verify with `PACKAGE-A-postflight-readonly.sql` (`PASS` vs `BLOCKED`).
- **Sources:** PostgreSQL 17 Documentation — [Explicit Locking](https://www.postgresql.org/docs/17/explicit-locking.html) and [Privileges / `MAINTAIN`](https://www.postgresql.org/docs/17/ddl-priv.html); empirical disposable `postgres:17` `pg_locks` & concurrency tests (Section 11).

---

## 9. Separate Unexecuted Aggregate-Only Data Audit Plan

> **NOT EXECUTED IN B2.21F — SEPARATE AUTHORIZATION REQUIRED.**  
> **NOT PART OF PACKAGE A.** Returns **integer aggregate counts only** — zero business rows, zero emails, zero names, zero phone numbers, zero client data, zero IDs, zero credentials/tokens.

```sql
-- ============================================================================
-- SEPARATE AGGREGATE-ONLY AUDIT — NOT AUTHORIZED — DO NOT EXECUTE IN B2.21F
-- Safe inside `BEGIN READ ONLY; ... ROLLBACK;`
-- Returns aggregate integer counts ONLY (zero PII, zero rows, zero IDs).
-- ============================================================================

-- 1. public.users normalized role counts (highlights 'owner', 'admin', 'artist', 'su')
SELECT
  COALESCE(NULLIF(lower(btrim(role)), ''), '<blank_or_null>') AS role_bucket,
  count(*) AS row_count,
  count(*) FILTER (WHERE COALESCE(is_deleted, false)) AS soft_deleted_count
FROM public.users
GROUP BY 1
ORDER BY 1;

-- 2. Non-UUID, NULL/blank, and placeholder ID counts across text ID/FK columns
--    (organizations.id intentionally stays text — included for baseline count only)
WITH uuid_re AS (
  SELECT '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' AS pat
),
checks(table_col, total_rows, null_or_blank, non_uuid, placeholder_count) AS (
  SELECT 'users.id', count(*),
    count(*) FILTER (WHERE id IS NULL OR btrim(id) = ''),
    count(*) FILTER (WHERE id IS NOT NULL AND btrim(id) <> '' AND id !~* (SELECT pat FROM uuid_re)),
    count(*) FILTER (WHERE lower(id) IN ('default-artist-uuid','default-admin-uuid','default-user-uuid','tester','placeholder'))
  FROM public.users
  UNION ALL
  SELECT 'clients.id', count(*),
    count(*) FILTER (WHERE id IS NULL OR btrim(id) = ''),
    count(*) FILTER (WHERE id IS NOT NULL AND btrim(id) <> '' AND id !~* (SELECT pat FROM uuid_re)),
    count(*) FILTER (WHERE lower(id) IN ('default-artist-uuid','default-admin-uuid','default-client-uuid','tester','placeholder'))
  FROM public.clients
  UNION ALL
  SELECT 'inventory.id', count(*),
    count(*) FILTER (WHERE id IS NULL OR btrim(id) = ''),
    count(*) FILTER (WHERE id IS NOT NULL AND btrim(id) <> '' AND id !~* (SELECT pat FROM uuid_re)),
    count(*) FILTER (WHERE lower(id) LIKE 'default-%')
  FROM public.inventory
  UNION ALL
  SELECT 'quotes.id', count(*),
    count(*) FILTER (WHERE id IS NULL OR btrim(id) = ''),
    count(*) FILTER (WHERE id IS NOT NULL AND btrim(id) <> '' AND id !~* (SELECT pat FROM uuid_re)),
    count(*) FILTER (WHERE lower(id) LIKE 'default-%')
  FROM public.quotes
  UNION ALL
  SELECT 'quotes.client_id', count(*),
    count(*) FILTER (WHERE client_id IS NULL OR btrim(client_id) = ''),
    count(*) FILTER (WHERE client_id IS NOT NULL AND btrim(client_id) <> '' AND client_id !~* (SELECT pat FROM uuid_re)),
    count(*) FILTER (WHERE lower(client_id) LIKE 'default-%')
  FROM public.quotes
  UNION ALL
  SELECT 'quotes.artist_id', count(*),
    count(*) FILTER (WHERE artist_id IS NULL OR btrim(artist_id) = ''),
    count(*) FILTER (WHERE artist_id IS NOT NULL AND btrim(artist_id) <> '' AND artist_id !~* (SELECT pat FROM uuid_re)),
    count(*) FILTER (WHERE lower(artist_id) IN ('default-artist-uuid','default-admin-uuid','default-user-uuid','tester','placeholder'))
  FROM public.quotes
  UNION ALL
  SELECT 'appointments.id', count(*),
    count(*) FILTER (WHERE id IS NULL OR btrim(id) = ''),
    count(*) FILTER (WHERE id IS NOT NULL AND btrim(id) <> '' AND id !~* (SELECT pat FROM uuid_re)),
    count(*) FILTER (WHERE lower(id) LIKE 'default-%')
  FROM public.appointments
  UNION ALL
  SELECT 'appointments.client_id', count(*),
    count(*) FILTER (WHERE client_id IS NULL OR btrim(client_id) = ''),
    count(*) FILTER (WHERE client_id IS NOT NULL AND btrim(client_id) <> '' AND client_id !~* (SELECT pat FROM uuid_re)),
    count(*) FILTER (WHERE lower(client_id) LIKE 'default-%')
  FROM public.appointments
  UNION ALL
  SELECT 'documents.id', count(*),
    count(*) FILTER (WHERE id IS NULL OR btrim(id) = ''),
    count(*) FILTER (WHERE id IS NOT NULL AND btrim(id) <> '' AND id !~* (SELECT pat FROM uuid_re)),
    count(*) FILTER (WHERE lower(id) LIKE 'default-%')
  FROM public.documents
  UNION ALL
  SELECT 'documents.client_id', count(*),
    count(*) FILTER (WHERE client_id IS NULL OR btrim(client_id) = ''),
    count(*) FILTER (WHERE client_id IS NOT NULL AND btrim(client_id) <> '' AND client_id !~* (SELECT pat FROM uuid_re)),
    count(*) FILTER (WHERE lower(client_id) LIKE 'default-%')
  FROM public.documents
  UNION ALL
  SELECT 'documents.uploaded_by_user_id', count(*),
    count(*) FILTER (WHERE uploaded_by_user_id IS NULL OR btrim(uploaded_by_user_id) = ''),
    count(*) FILTER (WHERE uploaded_by_user_id IS NOT NULL AND btrim(uploaded_by_user_id) <> '' AND uploaded_by_user_id !~* (SELECT pat FROM uuid_re)),
    count(*) FILTER (WHERE lower(uploaded_by_user_id) IN ('default-artist-uuid','default-admin-uuid','default-user-uuid','tester','placeholder'))
  FROM public.documents
  UNION ALL
  SELECT 'communications.id', count(*),
    count(*) FILTER (WHERE id IS NULL OR btrim(id) = ''),
    count(*) FILTER (WHERE id IS NOT NULL AND btrim(id) <> '' AND id !~* (SELECT pat FROM uuid_re)),
    count(*) FILTER (WHERE lower(id) LIKE 'default-%')
  FROM public.communications
  UNION ALL
  SELECT 'communications.client_id', count(*),
    count(*) FILTER (WHERE client_id IS NULL OR btrim(client_id) = ''),
    count(*) FILTER (WHERE client_id IS NOT NULL AND btrim(client_id) <> '' AND client_id !~* (SELECT pat FROM uuid_re)),
    count(*) FILTER (WHERE lower(client_id) LIKE 'default-%')
  FROM public.communications
)
SELECT * FROM checks ORDER BY table_col;

-- 3. FK orphan & cross-organization mismatch counts
SELECT 'quotes.client_id -> clients' AS rel,
  count(*) FILTER (WHERE q.client_id IS NOT NULL AND c.id IS NULL) AS orphan_count,
  count(*) FILTER (WHERE c.id IS NOT NULL AND c.org_id <> q.org_id) AS cross_org_mismatch_count
FROM public.quotes q LEFT JOIN public.clients c ON c.id = q.client_id
UNION ALL
SELECT 'quotes.artist_id -> users',
  count(*) FILTER (WHERE u.id IS NULL),
  count(*) FILTER (WHERE u.id IS NOT NULL AND u.org_id IS DISTINCT FROM q.org_id)
FROM public.quotes q LEFT JOIN public.users u ON u.id = q.artist_id
UNION ALL
SELECT 'appointments.client_id -> clients',
  count(*) FILTER (WHERE c.id IS NULL),
  count(*) FILTER (WHERE c.id IS NOT NULL AND c.org_id <> a.org_id)
FROM public.appointments a LEFT JOIN public.clients c ON c.id = a.client_id
UNION ALL
SELECT 'documents.client_id -> clients',
  count(*) FILTER (WHERE c.id IS NULL),
  count(*) FILTER (WHERE c.id IS NOT NULL AND c.org_id <> d.org_id)
FROM public.documents d LEFT JOIN public.clients c ON c.id = d.client_id
UNION ALL
SELECT 'documents.uploaded_by_user_id -> users',
  count(*) FILTER (WHERE u.id IS NULL),
  count(*) FILTER (WHERE u.id IS NOT NULL AND u.org_id IS DISTINCT FROM d.org_id)
FROM public.documents d LEFT JOIN public.users u ON u.id = d.uploaded_by_user_id
UNION ALL
SELECT 'communications.client_id -> clients',
  count(*) FILTER (WHERE c.id IS NULL),
  count(*) FILTER (WHERE c.id IS NOT NULL AND c.org_id <> m.org_id)
FROM public.communications m LEFT JOIN public.clients c ON c.id = m.client_id;

-- 4. public.users.id <-> auth.users.id compatibility counts
SELECT
  count(*) AS public_users_total,
  count(*) FILTER (WHERE u.id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') AS public_users_uuid_format,
  count(*) FILTER (WHERE a.id IS NOT NULL) AS matched_auth_users,
  count(*) FILTER (WHERE a.id IS NULL) AS unmatched_public_users
FROM public.users u
LEFT JOIN auth.users a ON a.id::text = u.id;

SELECT count(*) AS auth_users_without_public_user
FROM auth.users a
LEFT JOIN public.users u ON u.id = a.id::text
WHERE u.id IS NULL;

-- 5. text -> uuid migration dependency check (organizations.id stays text; duplicate composite key check)
SELECT
  (SELECT count(*) FROM (SELECT org_id, id FROM public.clients GROUP BY 1, 2 HAVING count(*) > 1) d1) AS dup_clients_org_id,
  (SELECT count(*) FROM (SELECT org_id, id FROM public.users GROUP BY 1, 2 HAVING count(*) > 1) d2) AS dup_users_org_id,
  (SELECT count(*) FROM public.clients WHERE org_id IS NULL) AS clients_null_org,
  (SELECT count(*) FROM public.users WHERE org_id IS NULL) AS users_null_org;
```

---

## 10. Release & Rollout Dependencies (`nightly → rc → main`)

- **Current branch progression (zero promotions performed):** `nightly` (`a1ebf164`, `v1.0.18-nightly.10`) → `rc` (`78499847`) → `main` (`3abd3c62`).
- **Package A does NOT depend on later RLS packages or `nightly → rc → main` promotion** — safe to run immediately upon separate authorization.
- **Future packages requiring `nightly → rc → main` promotion FIRST:**
  - **`B`** (`integration_settings.smtp_password` column `SELECT` revocation — requires B2.21D explicit 10-col `integration_service.dart`!)
  - **`D2`** (`quotes` Q-B — requires PR #180 `resolveCreateIdentity` / `resolveClientUuid` removing `'default-artist-uuid'`)
  - **`D5`** (`integration_settings` admin-only RLS + `smtp_password` exclusion)
  - **`D6`** (`documents` legacy read-only archive — requires `nightly` retired `document_service.dart` stub)
  - **Webhook Edge Function changes** (`send-email`, `sync-appointment`, `sync-contact` + Migration 44 + Vault `integration_webhook_secret` + `INTERNAL_WEBHOOK_SECRET` + AES-256-CBC → AES-256-GCM SMTP re-save notice)
- **Future packages with independent dependencies (do NOT require `nightly` promotion):**
  - **`C`** (hardened Migration 36 helpers — depends on `'owner'` count check from Section 9 aggregate audit)
  - **`D1`** (`inventory` I-B — works on existing `text` schema after `C`)
  - **`D3`** (`clients` `C-1 APPROVED` — works on existing `text` schema after `C`)
  - **`D4`** (`appointments` `A-1 APPROVED` — works on existing `text` schema after `C`)
  - **`D7`** (`communications` `M-1 APPROVED` — works on existing `text` schema after `C`)
  - **`E`** (Realtime publication drop of retired legacy `documents` — independent of `F`; schedule after `nightly` retires legacy `documents`)
  - **`F`** (`text → uuid` + composite FKs — separate maintenance window, PITR/logical backup, zero-anomaly audit, and restored prod-clone rehearsal; **not** a prerequisite for RLS!)
- **Interim security window after Package A:**
  - Anonymous access is eliminated across all 7 tables.
  - Excess authenticated privileges (`DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER`, `MAINTAIN`, `integration_settings` writes) are eliminated.
  - **Authenticated cross-tenant access remains possible until Packages `C` + `D1`–`D7` enable RLS** (and `integration_settings.smtp_password` remains `SELECT`-able to `authenticated` until Package `B`). Treat this window as controlled and time-limited.

---

## 11. Local Disposable PostgreSQL 17 Validation Results

- **Environment:** Isolated `postgres:17` (`--network none`, `--rm`), reconstructed exact 7-table schema (`96` cols, `1,536` `column_privileges` rows, PG 17 `MAINTAIN`, `anon`/`authenticated`/`service_role`/`authenticator` `NOINHERIT`, `pg_default_acl`, `supabase_realtime`, 3 `SECURITY DEFINER` triggers + `function_base_url()` stub, `public.unrelated_sentinel`). Zero prod/staging data; zero files moved into `supabase/migrations/`.
- **Test script:** `/home/m3tal/.gemini/antigravity/brain/67c0ae26-0799-46ff-8856-cafdc2cf914a/scratch/validate_b221f_package_a.py`
- **Results:**
  - Initial harness run: **`48 / 49 PASS`** (the 1 harness miss filtered `pg_locks` to target user tables only, revealing PG 17 holds **no** relation lock on the target user tables after `REVOKE`/`GRANT`!).
  - Follow-up lock & concurrency run (`b221f_locks`, `--network none --rm`): **confirmed zero target-table relation lock** (`AccessShareLock` on `pg_class`/indexes + `object` only) and **`REVOKE_COMPLETED_WITHOUT_BLOCKING`** with `lock_timeout = '500ms'` against active `AccessShareLock` + `RowExclusiveLock`.
  - **All functional & security assertions passed:**
    - `baseline_col_priv_rows_1536`, `baseline_pg17_maintain_present`
    - `preflight_readonly_pass_before_pkg_a` (`BEGIN READ ONLY; ... ROLLBACK;`), `preflight_warns_default_acl`
    - `postflight_readonly_blocked_before_pkg_a`
    - Adversarial explicit `attacl` + explicit `PUBLIC` grant cleared (`ADV_ATTACL|0`, `ADV_PUB_ANON_COL|0`, `ADV_AUTH_SMTP_INS_UPD_REF|0`)
    - Forced mid-transaction failure (`1/0`): aborted cleanly, zero partial state (`anon_sel=t`), postflight still `BLOCKED`
    - Package A 1st run OK, postflight `BEGIN READ ONLY` **`PASS`**, unrelated sentinel ACL untouched
    - `0` `PUBLIC`/`anon` table & column privs; PG 17 `MAINTAIN` revoked from `anon`/`authenticated`, preserved on `service_role`
    - `anon` `SELECT` denied (`42501`) on all 7 tables
    - `authenticated` DML + all 3 triggers fired (`http_calls=5`); hard `DELETE` denied on all 7 tables; `integration_settings` `INSERT`/`UPDATE` denied; `integration_settings` `SELECT smtp_password` preserved for `origin/main` until Package B
    - `service_role` full DML + `DELETE` + `integration_settings` `smtp_password = NULL` preserved
    - Idempotent 2nd run: identical `relacl` + postflight `PASS`
    - Minimal rollback SQL verified (`RB_AUTH_UPD|t`, `RB_ANON_SEL|f`, `RB_AUTH_DEL|f`, and `RB_SMTP_UPD|t` caveat confirmed)
    - Negative tests: missing table aborts Package A & blocks preflight; unexpected `anon` membership blocks preflight & postflight; `anon` `MAINTAIN`-only blocks postflight; zero business-row mutation (`clients=2`).
- **Cleanup verified:** `--rm` removed both temporary containers cleanly.

---

## 12. Artifacts & Remaining Blockers

- **Files created/updated in B2.21F:**
  - [PACKAGE-A-preflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-A-preflight-readonly.sql) *(new, unexecuted)*
  - [PACKAGE-A-postflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-A-postflight-readonly.sql) *(new, unexecuted)*
  - [stage-b2-131-v34-production-package-a-containment-readiness.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-131-v34-production-package-a-containment-readiness.md) *(this report)*
  - [stage-b2-final-readiness-report.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-final-readiness-report.md) *(index entry `120.` appended; all prior entries preserved)*
- **Remaining blockers (outside Package A execution authorization):**
  1. Explicit separate operator authorization to run preflight, Package A, and postflight on `nmrnbwnyivxktbjukspu`.
  2. Authenticated cross-tenant exposure remains open until Packages `C` + `D1`–`D7` execute (and `integration_settings.smtp_password` remains readable by `authenticated` until Package `B`).
  3. Separate `pg_default_acl` hardening for future tables created in `public`.
  4. Separate `pg_net 0.20.3` `PUBLIC`-grant / Migration 44 / Vault webhook transition.
  5. Deployed production Edge Function bundle versions remain `UNVERIFIED`.
  6. Separate authorization for the aggregate-only data audit (Section 9) and `nightly → rc → main` release promotion.

---

## 13. Authorization Boundaries Confirmed

- **Production (`nmrnbwnyivxktbjukspu`):** Read-only catalog metadata inspection only. Zero DDL, DML, `GRANT`/`REVOKE`, RLS/policy, function, trigger, publication, secret, business-row, or aggregate-audit operations. **Package A NOT executed.**
- **Staging (`lciosyezfsmbyyxhbonn`):** Untouched.
- **Cloudflare / R2 / Vercel / DNS / Edge Function deploys:** Untouched.
- **Git / PRs / branches:** Zero commits, pushes, PRs, merges, tags, or `rc`/`main` promotions. Zero files moved into `supabase/migrations/`.
- **Stop condition honored:** Stopped after preparing the B2.21F readiness package. Did not continue into B2.21G.
