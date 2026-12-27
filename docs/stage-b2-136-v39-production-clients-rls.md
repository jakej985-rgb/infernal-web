# Stage B2.136 (V-39) — Production Clients RLS Execution Report (Package D3, B2.21K — Timed Out, Zero Mutations)

**Date:** 2026-12-27 (UTC)  
**Target Production Project:** `Ink N Steel` (`nmrnbwnyivxktbjukspu`, `us-east-2`, PostgreSQL `17.12.0.002`)  
**Package:** [D3-clients-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D3-clients-rls.sql)  
**Package D3 SHA-256:** `7f0b0c77a693e0d9a569dce06065918f01060e244bfb94760eb815657658dae2`  
**Verdict:** **`FAILED`** *(MCP `execute_sql` timed out after `3m0s` (`context deadline exceeded`). Read-only diagnostics confirmed **zero production mutations occurred** — `public.clients` remains cleanly in pre-D3 state (`rls=false`, `policy_count=0`), zero locks/active DDL backends remain, and all 5 baseline hashes match identically. Stopped without retrying per stop conditions.)*

> **EXECUTION INCIDENT SUMMARY:**  
> Pre-execution preflight passed (`12/12`, `0` blockers). The exact unmodified 74-line `D3-clients-rls.sql` was submitted via `supabase_mcp:execute_sql` at `2026-12-27T04:59:59.337Z` and hit the MCP 3-minute client timeout (`context deadline exceeded`). Notice the same MCP endpoint previously took `2m22s` on D1 (likely Supabase Management API latency/hang on explicit `BEGIN; ... DO $$ ... COMMIT;` DDL). **Zero retry was attempted.** Read-only diagnostics verified `nmrnbwnyivxktbjukspu` is `ACTIVE_HEALTHY`, all backends are `idle`, zero locks exist on `public.clients`, and **zero partial changes** exist.

---

## 1. Objective, Scope & Baseline

- **Scope:** Single table (`public.clients`), approved Model **C-1** only (`C-1 APPROVED` in B2.21E). Other 6 tables (incl. D1 `public.inventory`), helpers, triggers, and Realtime remain untouched.
- **Worktree / branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `fix/b2-rls-compatibility` @ `3d62e8b8169d1a64e1475f7b3c6cfbe71f967757`
- **Remote refs (unchanged):** `origin/nightly` `a1ebf1643db7d91bac6394fc3118358671db763c` (`v1.0.18-nightly.10`), `origin/rc` `784998470ae17a581b5cd13801d3c454260586e0`, `origin/main` `3abd3c6254a995fc341bd593d69e990d347ce19c`
- **Production identity (`supabase_mcp:list_projects`):** `Ink N Steel` / `nmrnbwnyivxktbjukspu` / `us-east-2` / `ACTIVE_HEALTHY` / PG `17.12.0.002`.
- **Verified SHA-256 digests (all unmodified):**
  - [D3-clients-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D3-clients-rls.sql): `7f0b0c77a693e0d9a569dce06065918f01060e244bfb94760eb815657658dae2`
  - [D1-inventory-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D1-inventory-rls.sql): `e4bd7ed4d702a39035075a67ee19ae5307659e40785951dff99671831b63f877`
  - [C-helper-function-compatibility.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/C-helper-function-compatibility.sql): `4f23d5b3e2e66d1cc4f609a255ca5326a2975c4ea42e03e45fe80d70c22c8c09`
  - [A-seven-table-privilege-containment.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/A-seven-table-privilege-containment.sql): `0111ee6f0edb4a80a10dd73f11865f9d97edcfa6599218d8ca836ce5b56ce0a5`
  - [PACKAGE-D3-preflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-D3-preflight-readonly.sql): `cf5740e6023767d2406c5e339e1771d074ae804356675298032205c0fd04cdcd`
  - [PACKAGE-D3-postflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-D3-postflight-readonly.sql): `96f534c647eb1b78eb1c4b6b4a789190d9ab201a34d90c0c45963b19ed9844eb`
- **`supabase/migrations/`:** Unchanged (`38` files).

---

## 2. D3 Policy Review & Model C-1 Verification

Exact statements in `D3-clients-rls.sql` (74 lines, single `BEGIN; ... COMMIT;`, **unmodified**):
1. Precondition `DO $$` asserts `public.is_shop_member(text)` exists.
2. Re-affirms table grants idempotently: `PUBLIC`/`anon` none, `authenticated` `SELECT, INSERT, UPDATE` (`arw`), `service_role` `ALL` (`arwdDxtm`).
3. Drops (if exists) and creates **3 permissive policies** targeting `authenticated`:
   - `shop_members_select_clients`: `FOR SELECT TO authenticated USING (public.is_shop_member(org_id))`
   - `shop_members_insert_clients`: `FOR INSERT TO authenticated WITH CHECK (public.is_shop_member(org_id))`
   - `shop_members_update_clients`: `FOR UPDATE TO authenticated USING (public.is_shop_member(org_id)) WITH CHECK (public.is_shop_member(org_id))`
   - **Zero `DELETE` policy and zero `DELETE` grant.** Soft-delete uses `UPDATE` (`is_deleted = true`) within own org.
4. `ALTER TABLE public.clients ENABLE ROW LEVEL SECURITY;` (**NOT** `FORCE ROW LEVEL SECURITY` — `postgres` and `service_role` [`BYPASSRLS`] bypass RLS).

- **Security properties:** Uses verified Package C `is_shop_member(text)` exclusively (excludes `su`, `owner`, soft-deleted users, `NULL`/blank `org_id`, unknown roles, `NULL` `auth.uid()`); `USING` + `WITH CHECK` on `UPDATE` block cross-tenant reads/updates and `org_id` reassignment; `on_client_changes_trigger` (`SECURITY DEFINER`, owned by `postgres`) continues firing cleanly under RLS.
- **Minor stale comment noted (SQL unmodified):** Header lines 2 and 17–18 still state `"PROPOSED"` / `"Product decision open on whether client soft-delete should later be restricted to shop admins only"`; `C-1 APPROVED` in B2.21E finalized shop-member RW (incl. soft-delete via `UPDATE`). Zero semantic difference.

---

## 3. Read-Only Production Preflight Results (`nmrnbwnyivxktbjukspu`)

- **Timestamp:** `2026-12-27T04:55:55.427455+00:00`
- **Verdict:** **`PASS`** (`blocked=0, warn=1, pass=12`)
  - **`PASS` (12):** PG `17.12`, executor `postgres`, `public.clients` owned by `postgres` (`13` cols, `id text NN`, `org_id text NN`, `is_deleted bool NN`, PK `id`, FK `org_id → organizations(id) CASCADE`), `RLS=false`/`FORCE=false`/`policies=0`, Package A grants intact, Package C helpers `4/4` exact `prosrc_md5`, **D1 `public.inventory` intact** (`rls=true`, `rls_forced=false`, `3` policies, `0` `DELETE`, hash `56189752c1d88af721df4af79f7778fd`), other 5 tables (`quotes`, `appointments`, `integration_settings`, `documents`, `communications`) untouched w/ `RLS=false`/`0` policies, `on_client_changes_trigger` active/SECDEF/`postgres`-owned, in `supabase_realtime`, `0` views, `0` unexpected functions (excluding known error-string false match `guard_claimed_shop_request_update`), `0` unexpected role memberships, `0` active `owner` rows.
  - **`WARN` (1):** D3 header comment drift note (see Section 2).
- **Baseline hashes saved for future postflight diff:**
  - `clients_row_count_only`: `3` *(count only — zero PII/IDs read)*
  - `clients_relacl_rls`: `relacl={postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres,authenticated=arw/postgres}`, `rls=false`, `rls_forced=false`, `policies=0`
  - `d1_inventory_policies_hash`: `56189752c1d88af721df4af79f7778fd`
  - `other_5_tables_acl_rls_hash`: `c5dc3c9c462be1ef8a9e05dbfe56b13a`
  - `package_c_helpers_hash`: `f39ca6f2b6d83db1c7601387e9b07bb9`
  - `all_7_triggers_hash`: `6f873d2295fc450748e25ff278ae492c`
  - `realtime_pub_hash`: `346df9994aeb220bdbc3830d112458c2`

---

## 4. Disposable PostgreSQL 17 Validation Results

- **Script:** [validate_b221k_package_d3.py](file:///home/m3tal/.gemini/antigravity/brain/67c0ae26-0799-46ff-8856-cafdc2cf914a/scratch/validate_b221k_package_d3.py) (`postgres:17`, `--network none`, `--rm`, synthetic data only)
- **Result:** **`29 / 29 PASS`**, **`0` leftover containers**, **`SECRET_SCAN_HITS= 0`** on all 3 SQL files.
- **Verified:** All 22 required cases passed — preflight `PASS` / negative extra-policy `BLOCKED`; postflight `BLOCKED` before / `PASS` after; forced mid-tx rollback (`RLS` stayed `false`); active `admin` & `artist` own-shop `SELECT`/`INSERT`/`UPDATE`/soft-delete; **`on_client_changes_trigger` fired under RLS (`delta=2`)**; cross-tenant `SELECT`/`INSERT`/`UPDATE`/org-reassign denied; hard `DELETE` & `anon` denied (`42501`); `su`, soft-deleted, `NULL` `org_id`, unknown role, `NULL` `auth.uid()` denied; `service_role` full access; unintended permissive OR policy caught by postflight (`BLOCKED`); **D1 `inventory` policy behavior intact**; idempotent 2nd run (`PASS`).

---

## 5. Controlled Execution Attempt & Read-Only Post-Timeout Verification

- **Pre-execution identity & checksum recheck (`2026-12-27T04:59:27.763Z`):** `nmrnbwnyivxktbjukspu` (`Ink N Steel`, `us-east-2`, `ACTIVE_HEALTHY`, PG `17.12.0.002`); D3, preflight, and postflight SHA-256 all `OK`.
- **Pre-execution read-only preflight (`2026-12-27T04:59:45.801656+00:00`):** **`PASS`** (`blocked=0, warn=1, pass=12`; identical baseline hashes to Section 3).
- **Package D3 execution attempt:**
  - **SQL:** Exact unmodified 74 lines of `D3-clients-rls.sql` (`7f0b0c77a693e0d9a569dce06065918f01060e244bfb94760eb815657658dae2`).
  - **Start (UTC):** `2026-12-27T04:59:59.337Z`
  - **Timeout check (UTC):** `2026-12-27T05:03:11.308Z`
  - **Error:** `MCP tool call to server "supabase_mcp" timed out after 3m0s: context deadline exceeded`.
  - **Retry attempted:** **NO** (stopped per stop condition).
- **Read-only post-timeout state verification (`2026-12-27T05:03:11.85825+00:00` & `05:03:24.391816+00:00`):**
  - `public.clients`: `rls=false`, `rls_forced=false`, `policy_count=0`, `policies=[]`, `relacl={postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres,authenticated=arw/postgres}`, `clients_row_count_only=3` (**100% unchanged — zero partial state!**).
  - `clients_locks`: **`[]`** (zero locks).
  - `active_sessions_meta_only`: all 4 other client backends **`idle`** (zero in-flight transactions or DDL queries; raw `query` text intentionally NOT queried).
  - Project health (`supabase_mcp:list_projects`): **`ACTIVE_HEALTHY`**.

### Before vs. After Timeout Catalog Hash Comparison
| Catalog Metric | Pre-Attempt (`04:59:45Z`) | Post-Timeout (`05:03:11Z` / `05:03:24Z`) | Status |
|---|---|---|---|
| `clients` `rls` / `policies` | `false` / `0` | `false` / `0` | **UNCHANGED (clean rollback/no-op)** |
| `clients_row_count_only` | `3` | `3` | **UNCHANGED** |
| `d1_inventory_policies_hash` | `56189752c1d88af721df4af79f7778fd` | `56189752c1d88af721df4af79f7778fd` | **UNCHANGED** |
| `other_5_tables_acl_rls_hash` | `c5dc3c9c462be1ef8a9e05dbfe56b13a` | `c5dc3c9c462be1ef8a9e05dbfe56b13a` | **UNCHANGED** |
| `package_c_helpers_hash` | `f39ca6f2b6d83db1c7601387e9b07bb9` | `f39ca6f2b6d83db1c7601387e9b07bb9` | **UNCHANGED** |
| `all_7_triggers_hash` | `6f873d2295fc450748e25ff278ae492c` | `6f873d2295fc450748e25ff278ae492c` | **UNCHANGED** |
| `realtime_pub_hash` | `346df9994aeb220bdbc3830d112458c2` | `346df9994aeb220bdbc3830d112458c2` | **UNCHANGED** |

*(Note: `PACKAGE-D3-postflight-readonly.sql` was not executed separately as PASS because `clients` did not change; the read-only diagnostic confirmed exact pre-D3 state.)*

---

## 6. Objects Changed vs. Unchanged & Recommended Next Action

- **Production objects changed:** **NONE** (`0` DDL/DML/grants/RLS/policies/functions/triggers/Realtime — confirmed by all hashes and `clients_state`).
- **Unchanged:** `public.clients` (still RLS-disabled, Package A intact), `public.inventory` (D1 live, `rls=true`, `3` policies), other 5 tables (RLS-disabled), Package C helpers, triggers, Realtime, `supabase/migrations/` (`38`), staging (`lciosyezfsmbyyxhbonn`), Edge/Cloudflare/R2/Vercel/DNS/OAuth, Git branches (`nightly`/`rc`/`main`).
- **Local files updated:** This report and line `128.` in [stage-b2-final-readiness-report.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-final-readiness-report.md). All SQL files remain unmodified.
- **Root-cause hypothesis:** Supabase MCP `execute_sql` Management API previously took `2m22s` on D1 and timed out at `3m0s` on D3 (both explicit `BEGIN; ... DO $$ ... COMMIT;` blocks), despite metadata `SELECT` queries completing in `<1s` and zero locks/active sessions existing in PostgreSQL.
- **Recommended next action (requires separate explicit retry authorization):** Authorize a single controlled retry of **Package D3** (`7f0b0c77a693e0d9a569dce06065918f01060e244bfb94760eb815657658dae2`) using direct **Supabase CLI / `psql`** (consistent with staging Migration 36 recovery) rather than `supabase_mcp:execute_sql`, verifying `pg_stat_activity` first. *(Stopped after timeout diagnostics.)*

---

## 7. Final Execution Result — B2.21K-R Authorized Retry (Supabase CLI v3.8.0, Option A)

**Verdict:** **`D3 EXECUTED SUCCESSFULLY`** *(Exact unmodified `D3-clients-rls.sql` committed atomically in **`1.18s`** via Supabase CLI v3.8.0 `--remote=nmrnbwnyivxktbjukspu --yes`; immediate `postgres`-context postflight **`PASS` `11/11`, `blocked=0`**, and all 5 baseline hashes matched identically. Previous B2.21K timeout history in Sections 1–6 preserved above.)*

### 7.1 Pre-Execution Recheck (`2026-12-27T05:14:02Z–05:14:23Z`)
- **Production identity (CLI `projects list`):** `Ink N Steel` / `nmrnbwnyivxktbjukspu` / `us-east-2` / `ACTIVE_HEALTHY` / PostgreSQL `17.12.0.002`.
- **CLI version & auth:** Supabase CLI `3.8.0` (`/home/m3tal/.npm/_npx/aa8e5c70f9d8d161/node_modules/.bin/supabase`), existing OS keyring session (zero tokens printed/persisted).
- **Explicit target guardrail:** Passed `--remote=nmrnbwnyivxktbjukspu` (never bare `--remote` / `--linked`; `supabase/.temp/linked-project.json` remains staging `lciosyezfsmbyyxhbonn`).
- **SHA-256 re-verified (`OK`):**
  - `D3-clients-rls.sql`: `7f0b0c77a693e0d9a569dce06065918f01060e244bfb94760eb815657658dae2`
  - `PACKAGE-D3-preflight-readonly.sql`: `cf5740e6023767d2406c5e339e1771d074ae804356675298032205c0fd04cdcd`
  - `PACKAGE-D3-postflight-readonly.sql`: `96f534c647eb1b78eb1c4b6b4a789190d9ab201a34d90c0c45963b19ed9844eb`
- **Read-only CLI identity check:** `db=postgres`, `usr=supabase_read_only_user`, `ver=17.12`, `ro=on`.
- **Read-only preflight (`postgres` context, `2026-12-27T05:14:23.273998+00:00`):** **`OVERALL_VERDICT = PASS`** (`blocked=0, warn=1, pass=12`; single expected comment-drift `WARN`); `clients` `rls=false`, `rls_forced=false`, `policies=0`, `clients_row_count_only=3`.

### 7.2 Single Authorized Execution
- **Command:** `supabase db query --remote=nmrnbwnyivxktbjukspu --file docs/sql/proposed-production-rls/D3-clients-rls.sql --yes --output-format json`
- **Start (UTC):** `2026-12-27T05:14:30.651727Z`
- **End (UTC):** `2026-12-27T05:14:31.831484Z` (**`1.18s`** elapsed)
- **Exit status:** **`0`**
- **Structured response:** `{"boundary":"15a004ca8be1a41bd2fd7de61de186fc","rows":[],...}`
- **Transaction outcome:** Single `BEGIN; ... COMMIT;` committed cleanly on first CLI attempt; no retries, no `db push`/`migration up`, no MCP fallback used for DDL.

### 7.3 Immediate Read-Only Postflight (`postgres` context, `2026-12-27T05:14:49.019403+00:00`)
- **`OVERALL_VERDICT`:** **`PASS`** (`blocked=0, pass=11`)
- **`public.clients` RLS & grants:** `relrowsecurity=true`, `relforcerowsecurity=false`, owner `postgres`, `PUBLIC`/`anon` none, `authenticated` `arw` only, `service_role` all 8 PG 17 privileges, policy depends on `public.is_shop_member`.
- **Exact `public.clients` policies (`3` total, `0` `DELETE`, `0` `ALL`, hash `f7f263271f48897b176364d763d5d1ac`):**
  1. `shop_members_select_clients` — `FOR SELECT TO authenticated` (`PERMISSIVE`), `USING (is_shop_member(org_id))`, `WITH CHECK: null`
  2. `shop_members_insert_clients` — `FOR INSERT TO authenticated` (`PERMISSIVE`), `USING: null`, `WITH CHECK (is_shop_member(org_id))`
  3. `shop_members_update_clients` — `FOR UPDATE TO authenticated` (`PERMISSIVE`), `USING (is_shop_member(org_id))`, `WITH CHECK (is_shop_member(org_id))`

### 7.4 Pre- vs. Post-Execution Baseline Hash Comparison
| Metric | Preflight (`05:14:23Z`) | Postflight (`05:14:49Z`) | Result |
|---|---|---|---|
| `clients_row_count_only` | `3` | `3` | **UNCHANGED** |
| `clients_policies_hash` | *(0 policies)* | `f7f263271f48897b176364d763d5d1ac` | **D3 APPLIED (3 policies)** |
| `d1_inventory_policies_hash` | `56189752c1d88af721df4af79f7778fd` | `56189752c1d88af721df4af79f7778fd` | **UNCHANGED** |
| `other_5_tables_acl_rls_hash` | `c5dc3c9c462be1ef8a9e05dbfe56b13a` | `c5dc3c9c462be1ef8a9e05dbfe56b13a` | **UNCHANGED** |
| `package_c_helpers_hash` | `f39ca6f2b6d83db1c7601387e9b07bb9` | `f39ca6f2b6d83db1c7601387e9b07bb9` | **UNCHANGED** |
| `all_7_triggers_hash` | `6f873d2295fc450748e25ff278ae492c` | `6f873d2295fc450748e25ff278ae492c` | **UNCHANGED** |
| `realtime_pub_hash` | `346df9994aeb220bdbc3830d112458c2` | `346df9994aeb220bdbc3830d112458c2` | **UNCHANGED** |

### 7.5 Scope Confirmation
- **Changed on production:** `public.clients` RLS enabled + 3 Model C-1 policies (and idempotent re-affirmation of Package A `clients` grants) ONLY.
- **Unchanged:** D1 (`public.inventory`), D2/D4/D5/D6/D7 (`quotes`, `appointments`, `integration_settings`, `documents`, `communications` remain RLS-disabled), Packages B/E/F, Package C helpers, triggers, Realtime, business data (`3` client rows untouched), staging (`lciosyezfsmbyyxhbonn`), infrastructure, and Git branches/refs.
- **Stopped after D3.**
