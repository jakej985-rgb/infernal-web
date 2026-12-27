# Stage B2.132 (V-35) — Production Package A Execution Report (B2.21G)

**Date:** 2026-12-27 (UTC)  
**Verdict:** **`SUCCESS WITH WARNINGS`** *(Package A executed verbatim and committed cleanly; postflight **`PASS` `12/12`**, `0` blocked, zero collateral changes. Warnings: expected `pg_default_acl` future-table warning from preflight, stateless MCP `execute_sql` did not permit injecting separate session-level `lock_timeout`/`statement_timeout` without modifying Package A, and **RLS remains disabled — authenticated cross-tenant isolation is NOT yet enforced**.)*

> **SECURITY INTERPRETATION — INTERIM CONTAINMENT ONLY:**  
> - **Anonymous (`PUBLIC` / `anon`) table and column access is REMOVED** across all 7 target tables (including PostgreSQL 17 `MAINTAIN`).  
> - **Excess `authenticated` privileges (`DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER`, `MAINTAIN`, and `INSERT`/`UPDATE` on `integration_settings`) are REMOVED.**  
> - **`service_role` and `postgres` privileges, all 3 triggers, and `supabase_realtime` remain intact.**  
> - **RLS remains DISABLED (`0` policies) on all 7 tables.** Authenticated cross-tenant access remains possible until Packages `C` + `D1`–`D7` execute, and `integration_settings.smtp_password` remains `SELECT`-able by `authenticated` until Package `B` executes.

---

## 1. Authorized Scope & Project Identity

- **Authorized package:** [A-seven-table-privilege-containment.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/A-seven-table-privilege-containment.sql)
- **Authorized operations:** Read-only identity verification, read-only preflight, exact Package A transaction execution, read-only postflight, local documentation updates. **Zero other production operations authorized or executed.**
- **Production project identity (verified pre- and post-execution via `supabase_mcp:list_projects`):**
  - Project ref: **`nmrnbwnyivxktbjukspu`**
  - Project name: **`Ink N Steel`**
  - Region: **`us-east-2`**
  - Status: **`ACTIVE_HEALTHY`** *(before & after)*
  - PostgreSQL version: **`17.12.0.002`** (`17.12` via `current_setting('server_version')`)
  - Executor role: **`postgres`**
  - Schema migrations recorded: `22` (`00`..`32`, unchanged)

---

## 2. Checksums & Git Baseline

- **Worktree:** `/home/m3tal/apps/infernal-web-private-docs`
- **Branch / HEAD:** `fix/b2-rls-compatibility` @ `3d62e8b8169d1a64e1475f7b3c6cfbe71f967757`
- **Remote refs (unchanged):**
  - `origin/nightly`: `a1ebf1643db7d91bac6394fc3118358671db763c` (`v1.0.18-nightly.10`)
  - `origin/rc`: `784998470ae17a581b5cd13801d3c454260586e0`
  - `origin/main`: `3abd3c6254a995fc341bd593d69e990d347ce19c`
- **Verified SHA-256 digests (all unmodified):**
  - `A-seven-table-privilege-containment.sql`: `0111ee6f0edb4a80a10dd73f11865f9d97edcfa6599218d8ca836ce5b56ce0a5` *(matched authorized hash preflight & immediately before execution)*
  - `PACKAGE-A-preflight-readonly.sql`: `ade1e3f16fa378c573acfdd50dc9ca39a404d281cc5b5af12882e9dfa69e2b79`
  - `PACKAGE-A-postflight-readonly.sql`: `2f34eb3c2ec2b8a7265ca1fd802924b4644096676f2d32c6f9e98f051db12d18`
- **Safety grep on Package A:** Zero RLS, policy, function, trigger, publication, default-privilege, or DML statements (only `GRANT SELECT, INSERT, UPDATE` and comments).

---

## 3. Read-Only Preflight Results

- **Script:** [PACKAGE-A-preflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-A-preflight-readonly.sql) *(executed as pure read-only `SELECT` catalog queries; zero business rows or secrets read)*
- **Snapshot timestamp:** `2026-12-27T03:46:16.855437+00:00`
- **Verdict:** **`PASS`** (`blocked=0, warn=1, pass=13`)
  - `PASS`: `pg_major_version_17` (`17.12`), `executor_can_manage_grants_as_postgres` (`postgres`), `public_schema_present`, `required_roles_present` (`5`), `all_7_target_tables_exist_as_base_tables`, `all_7_owned_by_postgres`, `all_7_rls_disabled_and_zero_policies`, `no_unexpected_role_inheritance_for_anon_auth` (`0`), `expected_3_triggers_active_and_owned_by_postgres` (`3`), `function_base_url_helper_present_pg_exec`, `no_explicit_column_acl_drift_warning` (`0`), `pre_change_anon_or_excess_auth_grants_present`, `no_views_referencing_target_tables`.
  - `WARN`: `default_acl_future_tables_warning` — `pg_default_acl` grants `anon`/`authenticated` `arwdDxtm` on **future** tables created in `public` (expected; does not revert Package A on existing tables).
- **Pre-change baseline hashes:**
  - `unrelated_tables_count = 9`
  - `unrelated_tables_acl_hash = 961a323291a4fc2d2f7b789c8f517ca4`
  - `default_acls_hash = f0921035df5a9053ef286be852868453`
  - `realtime_pub_hash = 346df9994aeb220bdbc3830d112458c2`
  - `trigger_funcs_hash = 300094bccff9868ac3917bd62b9bd8aa`
  - `triggers_hash = 6f873d2295fc450748e25ff278ae492c`
  - `column_privileges` total: `1,536` (`384 × 4` roles)

---

## 4. Package A Execution Record

- **Execution status:** **EXECUTED & COMMITTED** *(verbatim 134 lines of `A-seven-table-privilege-containment.sql`, zero additions/omissions)*
- **Start timestamp (UTC, immediately prior to MCP call):** `2026-12-27T03:46:26.873Z`
- **Completion timestamp (UTC, immediately after MCP return):** `2026-12-27T03:46:59.323Z` *(includes turn overhead; single DB transaction committed cleanly)*
- **Database response:** `[]` (no errors, no exceptions, no SQL warnings)
- **Timeout note:** `supabase_mcp:execute_sql` is stateless per call (no persistent session for separate `SET lock_timeout = '5s'; SET statement_timeout = '15s';`), and per §6 rules no extra statements were added inside Package A's transaction string. Prior disposable PG 17 testing already verified zero target-table relation lock and non-blocking execution against active `SELECT` + `INSERT`.

---

## 5. Read-Only Postflight Results

- **Script:** [PACKAGE-A-postflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-A-postflight-readonly.sql)
- **Snapshot timestamp:** `2026-12-27T03:47:00.69486+00:00`
- **Verdict:** **`PASS`** (`blocked=0, pass=12`)
  - All 7 tables present and owned by `postgres`.
  - `PUBLIC` / `anon`: **`0`** `table_privileges` rows, **`0`** `column_privileges` rows, **`0`** `attacl` rows, **`0`** `relacl` ACEs, **`false`** across all 8 PG 17 privileges (incl. `MAINTAIN`).
  - `authenticated`: exact `SELECT, INSERT, UPDATE` (`arw`) on the 6 DML tables; exact `SELECT` (`r`) only on `integration_settings`; zero `DELETE`/`TRUNCATE`/`REFERENCES`/`TRIGGER`/`MAINTAIN`; zero unexpected `attacl`.
  - `service_role`: all 8 PG 17 privileges retained (`arwdDxtm`).
  - `postgres`: grantable owner + `MAINTAIN` retained (`arwdDxtm`).
  - `rls_enabled = false`, `rls_forced = false`, `policy_count = 0` on all 7 tables (unchanged).
  - `3` enabled `postgres`-owned triggers & all `7` tables in `supabase_realtime` intact.
  - `0` unexpected `anon`/`authenticated` role memberships (`authenticator` `NOINHERIT`).

### Exact Cryptographic Diff (Before vs. After)
| Catalog Metric | Before (`03:46:16Z`) | After (`03:47:00Z`) | Status |
|---|---|---|---|
| `unrelated_tables_count` | `9` | `9` | **UNCHANGED** |
| `unrelated_tables_acl_hash` | `961a323291a4fc2d2f7b789c8f517ca4` | `961a323291a4fc2d2f7b789c8f517ca4` | **UNCHANGED** |
| `default_acls_hash` | `f0921035df5a9053ef286be852868453` | `f0921035df5a9053ef286be852868453` | **UNCHANGED** |
| `realtime_pub_hash` | `346df9994aeb220bdbc3830d112458c2` | `346df9994aeb220bdbc3830d112458c2` | **UNCHANGED** |
| `trigger_funcs_hash` | `300094bccff9868ac3917bd62b9bd8aa` | `300094bccff9868ac3917bd62b9bd8aa` | **UNCHANGED** |
| `triggers_hash` | `6f873d2295fc450748e25ff278ae492c` | `6f873d2295fc450748e25ff278ae492c` | **UNCHANGED** |
| `prod_migrations_count` | `22` | `22` | **UNCHANGED** |
| `explicit_attacl_total` | `0` | `0` | **UNCHANGED** |
| `column_privileges` total rows | `1,536` | **`1,034`** | **`anon` `384→0`, `auth` `384→266`, `sr`/`pg` `384` unchanged** |

### Verified Resulting Effective Privilege Matrix (Live Production)
| Tables | `PUBLIC` | `anon` | `authenticated` | `service_role` | `postgres` | `relacl` |
|---|---|---|---|---|---|---|
| `appointments`, `clients`, `communications`, `documents`, `inventory`, `quotes` | none | **none** | **`arw`** *(S,I,U; temp — no RLS!)* | `arwdDxtm` | `arwdDxtm` (`*`) | `{postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres,authenticated=arw/postgres}` |
| `integration_settings` | none | **none** | **`r`** *(S only, incl. `smtp_password` until Pkg B!)* | `arwdDxtm` | `arwdDxtm` (`*`) | `{postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres,authenticated=r/postgres}` |

*Column-privilege rows post-Package-A: `appointments` (`auth=45, sr=60, pg=60`), `clients` (`auth=39, sr=52, pg=52`), `communications` (`auth=33, sr=44, pg=44`), `documents` (`auth=24, sr=32, pg=32`), `integration_settings` (`auth=11, sr=44, pg=44`), `inventory` (`auth=36, sr=48, pg=48`), `quotes` (`auth=78, sr=104, pg=104`). Zero rows for `PUBLIC` or `anon`.*

---

## 6. Post-Execution Operational Checks

- `supabase_mcp:list_projects` confirmed `nmrnbwnyivxktbjukspu` (`Ink N Steel`, `us-east-2`) remains **`ACTIVE_HEALTHY`**.
- Database connectivity and catalog metadata queries executed cleanly with zero errors.
- No business-row CRUD tests, emails, webhooks, integration changes, document/media writes, or setting changes performed.
- No automatic rollback executed (none needed).

---

## 7. Remaining Exposure & Next Required Authorizations

1. **CRITICAL — Authenticated cross-tenant isolation NOT yet enforced:** RLS remains disabled on all 7 tables until **Package `C`** + **Packages `D1`–`D7`** execute.
2. **Aggregate-only production data audit** (separate authorization required; see §9 of [stage-b2-131](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-131-v34-production-package-a-containment-readiness.md)).
3. **Package `C`** (hardened Migration 36 helpers — after `'owner'` role count check), then **`D1`** (`inventory` I-B), **`D3`** (`clients` `C-1`), **`D4`** (`appointments` `A-1`), **`D7`** (`communications` `M-1`).
4. **Release promotion `nightly` (`a1ebf164`, `v1.0.18-nightly.10`) → `rc` (`78499847`) → `main` (`3abd3c62`)** — mandatory before **`B`** (`integration_settings.smtp_password` column `SELECT` revocation), **`D2`** (`quotes` Q-B), **`D5`** (`integration_settings` RLS), **`D6`** (`documents` RO archive), and **webhook Edge Functions**.
5. **Migration 44 / Vault (`integration_webhook_secret`) / `INTERNAL_WEBHOOK_SECRET` / AES-256-CBC→GCM SMTP re-save notice** & `pg_net 0.20.3` remediation.
6. **Package `E`** (drop retired legacy `documents` from `supabase_realtime` after `nightly` rollout).
7. **Package `F`** (`text → uuid` + composite FKs — separate maintenance window, backup, and prod-clone rehearsal).
8. **Separate `pg_default_acl` hardening** for future `public` tables.

---

## 8. Infrastructure & Git Confirmations

- **Only Package A modified production privileges** on the 7 target tables in `nmrnbwnyivxktbjukspu`.
- Zero production business rows read; zero production secrets/tokens accessed; zero other production SQL executed (no B/C/D1–D7/E/F, no aggregate audit).
- Zero staging (`lciosyezfsmbyyxhbonn`), Edge Function, Vault, Cloudflare, R2, Worker, Vercel, DNS, or OAuth changes.
- Zero Git commits, pushes, PRs, merges, or `rc`/`main` branch promotions; Package A, preflight, and postflight remain unmodified.
- **Stop condition honored:** Stopped immediately after Package A postflight and documentation. Did not continue to B2.21H.
