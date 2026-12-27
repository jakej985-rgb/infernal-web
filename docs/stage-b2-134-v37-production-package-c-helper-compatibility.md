# Stage B2.134 (V-37) — Production Package C Helper-Function Compatibility Execution Report (B2.21I)

**Date:** 2026-12-27 (UTC)  
**Target Production Project:** `Ink N Steel` (`nmrnbwnyivxktbjukspu`, `us-east-2`, PostgreSQL `17.12.0.002`)  
**Package:** [C-helper-function-compatibility.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/C-helper-function-compatibility.sql)  
**Package C SHA-256:** `4f23d5b3e2e66d1cc4f609a255ca5326a2975c4ea42e03e45fe80d70c22c8c09`  
**Verdict:** **`PACKAGE C EXECUTED SUCCESSFULLY`** *(updated after explicit user execution authorization; all `9/9` postflight assertions passed, `0` blocked, exact `prosrc_md5` match, all 4 non-target catalog hashes unchanged. **RLS remains disabled (`0` policies) — authenticated cross-tenant isolation is NOT yet enforced.**)*

> **AUTHORIZATION & EXECUTION SUMMARY:**  
> Initial B2.21I review stopped safely without mutating production (`READY FOR SEPARATE PACKAGE C EXECUTION AUTHORIZATION`). After the user issued explicit production execution authorization for Package C (`nmrnbwnyivxktbjukspu`), preflight was re-run (`PASS`), the exact unmodified 160-line SQL executed atomically and committed cleanly (`[]`), and postflight passed (`9/9`, `blocked=0`). Zero other packages or objects were touched.

---

## 1. Objective, Scope & Baseline

- **Objective:** Complete final readiness review, read-only preflight, postflight preparation, and disposable PostgreSQL 17 validation for Package C's four shop authorization helper functions.
- **Worktree / branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `fix/b2-rls-compatibility` @ `3d62e8b8169d1a64e1475f7b3c6cfbe71f967757`
- **Remote refs (unchanged):** `origin/nightly` `a1ebf1643db7d91bac6394fc3118358671db763c` (`v1.0.18-nightly.10`), `origin/rc` `784998470ae17a581b5cd13801d3c454260586e0`, `origin/main` `3abd3c6254a995fc341bd593d69e990d347ce19c`
- **Production identity verified (`supabase_mcp:list_projects`):** `Ink N Steel` / `nmrnbwnyivxktbjukspu` / `us-east-2` / `ACTIVE_HEALTHY` / PG `17.12.0.002` / DB `postgres` / Executor `postgres`.
- **SHA-256 digests (all verified):**
  - [C-helper-function-compatibility.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/C-helper-function-compatibility.sql): `4f23d5b3e2e66d1cc4f609a255ca5326a2975c4ea42e03e45fe80d70c22c8c09` *(unmodified)*
  - [A-seven-table-privilege-containment.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/A-seven-table-privilege-containment.sql): `0111ee6f0edb4a80a10dd73f11865f9d97edcfa6599218d8ca836ce5b56ce0a5` *(unmodified)*
  - [PACKAGE-C-preflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-C-preflight-readonly.sql): `07727a9d80c7431b8e768aabc1f17065b602b17a1fb3e4d5857d395092bbacb2` *(new, read-only)*
  - [PACKAGE-C-postflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-C-postflight-readonly.sql): `09ef4a38b00dc9fc3a38b9ace8f4845d95e3dfb7af4b6d50ab797236524cdcbe` *(new, read-only, NOT executed on prod)*
- **`supabase/migrations/`:** Unchanged (`38` files, zero modifications).

---

## 2. Package C Exact Function & Security Review

Package C defines **exactly four** functions (`BEGIN; ... COMMIT;`), touches zero tables/RLS/policies/triggers/publications/legacy functions, and modifies no data:

| Function Signature | Return | `SECDEF` | `STABLE` | `search_path` | `PUBLIC`/`anon` | `authenticated`/`service_role` | Expected `prosrc_md5` |
|---|---|---|---|---|---|---|---|
| `public.current_shop_org_id()` | `text` | `true` | `s` | `public, pg_temp` | **revoked** | **granted** | `b6f48de0cfd6eb396bfd037be50d86ff` |
| `public.current_shop_admin_org_id()` | `text` | `true` | `s` | `public, pg_temp` | **revoked** | **granted** | `9949522579f70f3b5cd7be7bcb15dfd4` |
| `public.is_shop_member(p_org_id text)` | `boolean` | `true` | `s` | `public, pg_temp` | **revoked** | **granted** | `6d43d5c16c849527154685c604185d28` |
| `public.is_shop_admin(p_org_id text)` | `boolean` | `true` | `s` | `public, pg_temp` | **revoked** | **granted** | `82ca701cb493da5f8f022dd7005a4872` |

- **Logic verified:**
  - Active status strictly requires `u.is_deleted = false` (`public.users` has **no** separate `is_active` or `status` column — verified in live `information_schema.columns`).
  - `current_shop_org_id()` allows `lower(btrim(u.role)) IN ('admin', 'artist')`; `current_shop_admin_org_id()` allows `lower(btrim(u.role)) = 'admin'` only.
  - Platform `'su'` and legacy `'owner'` are strictly excluded.
  - `NULL`, empty `''`, and whitespace-only `org_id` values fail closed (`NULL` / `false`); strict equality prevents trailing-space matching.
  - Identity predicate `u.id::text = (SELECT auth.uid())::text` works cleanly for `public.users.id text` AND future `uuid`.
  - Cannot return another org's ID (`public.users.id` is PK; returns strictly the calling `auth.uid()` row's `org_id`).
  - `SECURITY DEFINER` owner `postgres` prevents RLS recursion on future `public.users` policies while `SET search_path = public, pg_temp` + explicit `public.users` qualification defeats `pg_temp` shadowing (tested directly in PG 17).
  - Zero reliance on `user_metadata` or secrets.
  - Note: Legacy `current_org_id()`, `is_org_admin()`, `is_platform_admin()`, and trigger functions remain intentionally unmodified (separate follow-up).

---

## 3. Migration 36 Discrepancy & Disposition

- **`origin/nightly:supabase/migrations/36_storage_routing_and_immutability.sql`** also defines:
  - `public.is_shop_privileged(p_org_id text)`
  - `public.assert_actor_is_shop_privileged(uuid, text)`
- **Package C omits both functions** (and was **not** edited to expand scope).
- **Re-verified repository dependencies:**
  - `docs/sql/proposed-production-rls/` (`D1`–`D7`, `B`, `E`, `F`): **`0` references** (only `AUDIT-B221H-aggregate-readonly.sql` checks for existence in metadata).
  - `origin/nightly` `app/lib` & `supabase/functions`: **`0` references** (`ZERO_APP_EDGE_REFS`). Only Migrations `37` & `38` (private docs / ID scans, not yet applied on prod) call `assert_actor_is_shop_privileged`.
- **Disposition:** **Non-blocking** for Package C and `D1`–`D7`, but Package C must **not** be described as complete Migration 36 parity.

---

## 4. Read-Only Production Preflight Results (`nmrnbwnyivxktbjukspu`)

- **Executed:** `PACKAGE-C-preflight-readonly.sql` (pure read-only `SELECT` catalog checks; zero business rows, IDs, emails, or secrets returned).
- **Timestamp:** `2026-12-27T04:35:52.825958+00:00`
- **Verdict:** **`PASS`** (`blocked=0, warn=2, pass=10`)
  - **`PASS` (10):** `pg_major_version_17` (`17.12`), `executor_can_create_as_postgres` (`postgres`), `required_roles_present` (`4`), `auth_uid_function_present`, `public_users_required_columns_and_types`, `zero_helper_name_or_signature_collisions` (`0`), `zero_existing_deps_on_helper_names`, `package_a_table_privilege_baseline_intact`, `no_active_owner_role_rows_warning` (`0` active `owner` rows — point-in-time), `legacy_helpers_unmodified_inventory_note` (`legacy_helper_count=3`).
  - **`WARN` (2):** `default_acl_functions_grants_anon_warning` (expected; Package C explicitly revokes `PUBLIC`/`anon`, and PG 17 proved that clears default-ACL `anon` grants); `migration_36_is_shop_privileged_absent_note` (expected; non-blocking for `D1`–`D7`).
- **Baseline hashes captured for postflight comparison (future execution):**
  - `public_func_count = 15` *(expected post-Package-C: `19`)*
  - `unrelated_public_funcs_hash = 7554d389151c900273746485e06935e1`
  - `target_tables_acl_rls_hash = 8be2f3d705f733bb92c6f4e179fd07bf`
  - `triggers_hash = 6f873d2295fc450748e25ff278ae492c`
  - `realtime_pub_hash = 346df9994aeb220bdbc3830d112458c2`

---

## 5. Disposable PostgreSQL 17 Validation Results

- **Script:** `/home/m3tal/.gemini/antigravity/brain/67c0ae26-0799-46ff-8856-cafdc2cf914a/scratch/validate_b221i_package_c.py`
- **Environment:** Isolated `postgres:17` (`--network none`, `--rm`), synthetic `auth.uid()` stub, prod-mirrored `pg_default_acl` granting `anon` `EXECUTE` on new functions, Package A table privileges, 3 trigger stubs, `supabase_realtime`, synthetic orgs/users only (zero real prod IDs/data).
- **Result:** **`49 / 49 PASS`**, **`0` leftover containers**, **`SECRET_SCAN_HITS= 0`** on all 3 SQL files.
- **Verified cases:**
  - Preflight `BLOCKED` when active synthetic `owner` row exists & on helper name collision; `PASS` when clean (`0` `owner` rows) with expected 2 `WARN`s.
  - Postflight `BLOCKED` before Package C; **`PASS`** after Package C (confirming `PUBLIC`/`anon` revoked even under prod `pg_default_acl`!).
  - Forced mid-transaction failure (`1/0`): aborted cleanly with `0` helpers created.
  - Unrelated functions hash completely unchanged.
  - **27/27 role/org/edge-case behavioral checks** (`active admin`, `active artist`, mixed-case/padded `' Admin '`, soft-deleted `admin`, `su`, `owner`, `NULL` `org_id`, empty `''` `org_id`, whitespace `'   '` `org_id`, padded arg `'synth-org-a '`, `org-b` cross-org isolation, unknown role, `NULL` `auth.uid()`).
  - `anon` `EXECUTE` denied (`42501`) on all 4; `service_role` `EXECUTE` allowed on all 4.
  - `pg_temp` hijack test (`pg_temp.users` + `pg_temp.btrim` spoof): **`HIJACK_RES|false|false`** (completely blocked!).
  - Idempotent 2nd run: identical result + postflight `PASS`.

---

## 6. Controlled Production Execution & Postflight Results (Authorized)

- **Pre-execution identity & checksum recheck (`2026-12-27T04:38:32.648Z`):** `nmrnbwnyivxktbjukspu` (`Ink N Steel`, `us-east-2`, `ACTIVE_HEALTHY`, PG `17.12.0.002`); Package C, preflight, and postflight SHA-256 all `OK`.
- **Pre-execution read-only preflight (`2026-12-27T04:38:48.71817+00:00`):** **`PASS`** (`blocked=0, warn=2, pass=10`; identical baseline hashes to Section 4).
- **Package C execution:** Exact unmodified 160 lines of `C-helper-function-compatibility.sql` (`4f23d5b3e2e66d1cc4f609a255ca5326a2975c4ea42e03e45fe80d70c22c8c09`), single `BEGIN; ... COMMIT;` transaction.
  - **Start (UTC):** `2026-12-27T04:39:03.164Z`
  - **Completion (UTC):** `2026-12-27T04:39:20.993Z` *(includes turn overhead)*
  - **Database response:** `[]` (committed cleanly, zero errors/warnings).
- **Read-only postflight (`2026-12-27T04:39:22.242849+00:00`):** **`PASS`** (`blocked=0, pass=9`):
  1. `exactly_4_expected_signatures_and_no_overloads`: **`PASS`** (`matched=4, total_actual=4`)
  2. `all_4_owned_by_postgres`: **`PASS`**
  3. `all_4_security_definer_and_stable`: **`PASS`** (`prosecdef=true`, `provolatile='s'`)
  4. `all_4_hardened_search_path_public_pg_temp`: **`PASS`** (`['search_path=public, pg_temp']`)
  5. `public_and_anon_execute_revoked_all_4`: **`PASS`** (`public_exec=false`, `anon_exec=false`, zero `PUBLIC`/`anon` `proacl` ACEs)
  6. `authenticated_and_service_role_execute_granted_all_4`: **`PASS`** (`auth_exec=true`, `sr_exec=true`)
  7. `helper_semantics_verified`: **`PASS`** (exact `prosrc_md5` matches disposable PG 17: `current_shop_org_id=b6f48de0cfd6eb396bfd037be50d86ff`, `current_shop_admin_org_id=9949522579f70f3b5cd7be7bcb15dfd4`, `is_shop_member=6d43d5c16c849527154685c604185d28`, `is_shop_admin=82ca701cb493da5f8f022dd7005a4872`)
  8. `package_a_baseline_and_rls_off_unchanged`: **`PASS`** (RLS=`false`, `0` policies on all 7 tables)
  9. `triggers_and_realtime_unchanged`: **`PASS`** (`3` active triggers, `7` `supabase_realtime` tables)

### Before vs. After Catalog Hash Comparison
| Catalog Metric | Pre-Execution (`04:38:48Z`) | Post-Execution (`04:39:22Z`) | Status |
|---|---|---|---|
| `public_func_count` | `15` | **`19`** | **`+4` exact helpers** |
| `unrelated_public_funcs_hash` | `7554d389151c900273746485e06935e1` | `7554d389151c900273746485e06935e1` | **UNCHANGED** |
| `target_tables_acl_rls_hash` | `8be2f3d705f733bb92c6f4e179fd07bf` | `8be2f3d705f733bb92c6f4e179fd07bf` | **UNCHANGED (Pkg A intact, RLS OFF)** |
| `triggers_hash` | `6f873d2295fc450748e25ff278ae492c` | `6f873d2295fc450748e25ff278ae492c` | **UNCHANGED** |
| `realtime_pub_hash` | `346df9994aeb220bdbc3830d112458c2` | `346df9994aeb220bdbc3830d112458c2` | **UNCHANGED** |

- **Project health post-execution:** `nmrnbwnyivxktbjukspu` (`Ink N Steel`, `us-east-2`) remains **`ACTIVE_HEALTHY`**.
- **Rollback note:** `DROP FUNCTION` rollback (lines 156–159 of Package C) remains unused and valid only before `D1`–`D7` create policy dependencies.

---

## 7. Warnings, Limitations & Safety Confirmations

- **Warnings / limitations:**
  1. `pg_default_acl` still grants `EXECUTE` to `anon` on **future** `public` functions (separate hardening item; Package C explicitly revoked `PUBLIC`/`anon` on all 4 new helpers).
  2. `owner = 0` is point-in-time evidence from `2026-12-27T04:38:48Z`, not a guarantee against future inserts.
  3. `public.users` has `is_deleted` only (no separate `is_active` column).
  4. Legacy `current_org_id()`, `is_org_admin()`, `is_platform_admin()`, and trigger functions remain unhardened (separate follow-up).
  5. Package C omits `is_shop_privileged(text)` / `assert_actor_is_shop_privileged(uuid, text)` (non-blocking for `D1`–`D7`).
  6. **RLS remains disabled (`0` policies) on all 7 tables — authenticated cross-tenant isolation is NOT yet enforced.**
- **Explicit confirmations:**
  - **Only Package C modified production (`nmrnbwnyivxktbjukspu`)** — adding exactly the 4 hardened helper functions (`15 → 19`). Zero business rows, tables, Package A grants, RLS settings, policies, legacy functions, triggers, or Realtime publications changed.
  - **Staging (`lciosyezfsmbyyxhbonn`) untouched.**
  - **Zero Edge Function / Cloudflare / R2 / Vercel / DNS / OAuth changes.**
  - **Zero Git commits, pushes, PRs, merges, or `nightly`/`rc`/`main` promotions; `supabase/migrations/` untouched (`38`).**
- **Next recommended phase:** Separately reviewed/authorized execution of `D1` (`inventory`), `D3` (`clients`), `D4` (`appointments`), and `D7` (`communications`) — keeping `B`, `D2`, `D5`, `D6`, and webhook Edge Functions behind `nightly → rc → main` promotion. *(Stopped after Package C.)*
