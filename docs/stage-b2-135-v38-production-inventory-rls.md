# Stage B2.135 (V-38) — Production Inventory RLS Execution Report (Package D1, B2.21J)

**Date:** 2026-12-27 (UTC)  
**Target Production Project:** `Ink N Steel` (`nmrnbwnyivxktbjukspu`, `us-east-2`, PostgreSQL `17.12.0.002`)  
**Package:** [D1-inventory-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D1-inventory-rls.sql)  
**Package D1 SHA-256:** `e4bd7ed4d702a39035075a67ee19ae5307659e40785951dff99671831b63f877`  
**Verdict:** **`D1 EXECUTED SUCCESSFULLY`** *(updated after explicit user execution authorization; all `10/10` postflight assertions passed, `0` blocked, `public.inventory` RLS enabled w/ 3 exact Model I-B policies, all 4 non-target baseline hashes unchanged. **Other 6 tables remain RLS-disabled — only `public.inventory` is isolated.**)*

> **AUTHORIZATION & EXECUTION SUMMARY:**  
> Initial B2.21J review stopped safely without mutating production (`READY FOR SEPARATE D1 EXECUTION AUTHORIZATION`). After explicit user execution authorization for Package D1 on `nmrnbwnyivxktbjukspu`, preflight re-ran (`PASS`), exact unmodified 76-line `D1-inventory-rls.sql` committed cleanly (`[]`, MCP call wall-clock `2m22s`), and postflight passed (`10/10`, `blocked=0`). Zero other tables, helpers, triggers, or Realtime publications changed.

---

## 1. Scope, Baseline & Checksums

- **Scope:** Single table (`public.inventory`), approved Model **I-B** only. Other 6 tables (`quotes`, `clients`, `appointments`, `integration_settings`, `documents`, `communications`), helpers, triggers, and Realtime remain untouched.
- **Worktree / branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `fix/b2-rls-compatibility` @ `3d62e8b8169d1a64e1475f7b3c6cfbe71f967757`
- **Remote refs (unchanged):** `origin/nightly` `a1ebf1643db7d91bac6394fc3118358671db763c` (`v1.0.18-nightly.10`), `origin/rc` `784998470ae17a581b5cd13801d3c454260586e0`, `origin/main` `3abd3c6254a995fc341bd593d69e990d347ce19c`
- **Production identity (`supabase_mcp:list_projects`):** `Ink N Steel` / `nmrnbwnyivxktbjukspu` / `us-east-2` / `ACTIVE_HEALTHY` / PG `17.12.0.002`.
- **SHA-256 digests (verified unmodified):**
  - [D1-inventory-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D1-inventory-rls.sql): `e4bd7ed4d702a39035075a67ee19ae5307659e40785951dff99671831b63f877`
  - [C-helper-function-compatibility.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/C-helper-function-compatibility.sql): `4f23d5b3e2e66d1cc4f609a255ca5326a2975c4ea42e03e45fe80d70c22c8c09`
  - [A-seven-table-privilege-containment.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/A-seven-table-privilege-containment.sql): `0111ee6f0edb4a80a10dd73f11865f9d97edcfa6599218d8ca836ce5b56ce0a5`
  - [PACKAGE-D1-preflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-D1-preflight-readonly.sql): `e5ee14e3133867e6b2f20931f1d105b0b457f8cd1ce743475c35e2e5c2530504`
  - [PACKAGE-D1-postflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-D1-postflight-readonly.sql): `1b306c3beb90df02bd4dc798d91241908fe65c9aeaa2cef8093588a23d51e01b`
- **`supabase/migrations/`:** Unchanged (`38` files).

---

## 2. D1 Policy Review & Security Distinctions (Model I-B)

Exact statements in `D1-inventory-rls.sql` (76 lines, single `BEGIN; ... COMMIT;`):
1. Precondition `DO $$` asserts `public.is_shop_member(text)` and `public.is_shop_admin(text)` exist.
2. Re-affirms table grants idempotently: `PUBLIC`/`anon` none, `authenticated` `SELECT, INSERT, UPDATE` (`arw`), `service_role` `ALL` (`arwdDxtm`).
3. Drops (if exists) and creates **3 permissive policies** on `public.inventory` targeting `authenticated`:
   - `shop_members_select_inventory`: `FOR SELECT TO authenticated USING (public.is_shop_member(org_id))`
   - `shop_admins_insert_inventory`: `FOR INSERT TO authenticated WITH CHECK (public.is_shop_admin(org_id))`
   - `shop_admins_update_inventory`: `FOR UPDATE TO authenticated USING (public.is_shop_admin(org_id)) WITH CHECK (public.is_shop_admin(org_id))`
   - **Zero `DELETE` policy and zero `DELETE` grant.** Soft-delete is an `UPDATE` restricted to shop `admin`.
4. `ALTER TABLE public.inventory ENABLE ROW LEVEL SECURITY;`

### Required Security Distinctions
- **RLS enabled vs. `FORCE ROW LEVEL SECURITY`:** D1 enables RLS (`relrowsecurity = true`) and does **NOT** force RLS (`relforcerowsecurity = false`). Table owner `postgres` and `service_role` (`BYPASSRLS`) bypass RLS.
- **Grants vs. effective policy access:** `PUBLIC`/`anon` are blocked at the grant layer (`42501`). `authenticated` holds `SELECT, INSERT, UPDATE` table grants, narrowed per row by RLS; hard `DELETE` is blocked at **both** grant (`42501`) and policy layers.
- **SELECT vs. write policies:** Active shop `admin` and `artist` can `SELECT` own-shop rows; only active shop `admin` can `INSERT`/`UPDATE` (incl. soft-delete).
- **`USING` vs. `WITH CHECK`:** `SELECT` uses `USING` only; `INSERT` uses `WITH CHECK` only (blocks cross-tenant insert); `UPDATE` uses both `USING` (blocks targeting another org's row or non-admin updates) and `WITH CHECK` (blocks reassigning `org_id` across orgs).
- **Authenticated vs. `service_role`:** `authenticated` is strictly RLS-enforced using Package C helpers (excludes `su`, `owner`, soft-deleted users, `NULL`/blank `org_id`, unknown roles, `NULL` `auth.uid()`); `service_role` keeps `arwdDxtm` + `BYPASSRLS`.
- **Single-table boundary:** D1 isolates **`public.inventory` only**. The other 6 tables remain RLS-disabled until their own authorized packages execute.

---

## 3. Read-Only Production Preflight Results (`nmrnbwnyivxktbjukspu`)

- **Timestamp:** `2026-12-27T04:44:29.423599+00:00`
- **Verdict:** **`PASS`** (`blocked=0, warn=1, pass=12`)
  - **`PASS` (12):** PG `17.12`, executor `postgres`, `public.inventory` owned by `postgres` (`id text NN`, `org_id text NN`, `is_deleted boolean NN`; `12` columns, PK `id`, FK `org_id → organizations(id) CASCADE`), `RLS=false`/`FORCE=false`/`policies=0`, Package A grants intact (`arw` for `authenticated`, `PUBLIC`/`anon` none, `service_role` all 8), Package C helpers **`4/4` exact `prosrc_md5` + security properties**, other 6 tables match Package A w/ `RLS=false`/`policies=0`, `0` unexpected role memberships, `0` views/functions referencing `inventory`, in `supabase_realtime`, `0` triggers, `0` active `owner` rows (point-in-time).
  - **`WARN` (1):** `origin/main` `InventoryHubPage` lacks UI admin gating — artists (currently `0` on prod) would see write controls that fail closed until `nightly → rc → main` promotes.
- **Baseline hashes saved for future postflight diff:**
  - `inventory_relacl_rls`: `relacl={postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres,authenticated=arw/postgres}`, `rls=false`, `rls_forced=false`, `policies=0`, `inventory_row_count_only=0`
  - `other_6_tables_acl_rls_hash`: `e27e5edd6706e13304e3afea9d3e2824`
  - `package_c_helpers_hash`: `f39ca6f2b6d83db1c7601387e9b07bb9`
  - `all_7_triggers_hash`: `6f873d2295fc450748e25ff278ae492c`
  - `realtime_pub_hash`: `346df9994aeb220bdbc3830d112458c2`

---

## 4. Disposable PostgreSQL 17 Validation Results

- **Script:** [validate_b221j_package_d1.py](file:///home/m3tal/.gemini/antigravity/brain/67c0ae26-0799-46ff-8856-cafdc2cf914a/scratch/validate_b221j_package_d1.py) (`postgres:17`, `--network none`, `--rm`, synthetic data only)
- **Result:** **`27 / 27 PASS`**, **`0` leftover containers**, **`SECRET_SCAN_HITS= 0`** on all 3 SQL files.
- **All 17 required security cases + lifecycle checks passed:** preflight `PASS` before / `BLOCKED` on extra policy; postflight `BLOCKED` before / `PASS` after; forced mid-tx rollback atomicity (`RLS` stayed `false`); other 6 tables untouched; active `admin`/`artist` own-shop `SELECT` (`inv-a1` only, cross-shop excluded); `admin` `INSERT ... RETURNING` & soft-delete `UPDATE`; `artist` `INSERT` denied (RLS) & `UPDATE` `0` rows; soft-deleted, `su`, `NULL` `org_id`, unknown role, and `NULL` `auth.uid()` all return `0` rows & `INSERT` denied; `service_role` sees `2` rows & can `DELETE`; cross-tenant `INSERT` `WITH CHECK` denied; `UPDATE` `USING` (`0` rows) & `WITH CHECK` (reassign `org_id`) denied; authenticated hard `DELETE` denied (`42501`); `anon` denied (`42501`); unintended permissive OR policy caught by postflight (`BLOCKED`); idempotent 2nd run (`PASS`).

---

## 5. Controlled Production Execution & Postflight Results (Authorized)

- **Pre-execution identity & checksum recheck (`2026-12-27T04:47:33.994Z`):** `nmrnbwnyivxktbjukspu` (`Ink N Steel`, `us-east-2`, `ACTIVE_HEALTHY`, PG `17.12.0.002`); D1, preflight, and postflight SHA-256 all `OK`.
- **Pre-execution read-only preflight (`2026-12-27T04:47:52.316349+00:00`):** **`PASS`** (`blocked=0, warn=1, pass=12`; identical baseline hashes to Section 3).
- **Package D1 execution:** Exact unmodified 76 lines of `D1-inventory-rls.sql` (`e4bd7ed4d702a39035075a67ee19ae5307659e40785951dff99671831b63f877`), single `BEGIN; ... COMMIT;`.
  - **Start (UTC):** `2026-12-27T04:48:04.596Z`
  - **Completion (UTC):** `2026-12-27T04:50:43.271Z` *(MCP tool wall-clock `2m22s` + turn overhead)*
  - **Database response:** `[]` (committed cleanly, zero errors/warnings).
- **Read-only postflight (`2026-12-27T04:50:44.514567+00:00`):** **`PASS`** (`blocked=0, pass=10`):
  1. `inventory_rls_enabled_and_not_forced`: **`PASS`** (`relrowsecurity=true`, `relforcerowsecurity=false`)
  2. `inventory_exact_3_policies_zero_delete`: **`PASS`** (`total=3, delete=0`)
  3. `select_policy_exact_member_using`: **`PASS`** (`shop_members_select_inventory`, `SELECT`, `{authenticated}`, `PERMISSIVE`, `USING (is_shop_member(org_id))`)
  4. `insert_policy_exact_admin_with_check`: **`PASS`** (`shop_admins_insert_inventory`, `INSERT`, `{authenticated}`, `PERMISSIVE`, `WITH CHECK (is_shop_admin(org_id))`)
  5. `update_policy_exact_admin_using_and_with_check`: **`PASS`** (`shop_admins_update_inventory`, `UPDATE`, `{authenticated}`, `PERMISSIVE`, `USING (is_shop_admin(org_id))`, `WITH CHECK (is_shop_admin(org_id))`)
  6. `inventory_grants_exact_model_ib`: **`PASS`** (`PUBLIC`/`anon` none, `authenticated` `arw`, `service_role` all 8, `owner=postgres`)
  7. `policy_depends_on_package_c_helpers`: **`PASS`** (`public.is_shop_member`, `public.is_shop_admin`)
  8. `other_6_tables_rls_off_zero_policies_pkg_a_intact`: **`PASS`**
  9. `package_c_helpers_unchanged`: **`PASS`**
  10. `triggers_and_realtime_unchanged`: **`PASS`**

### Before vs. After Catalog Hash Comparison
| Catalog Metric | Pre-Execution (`04:47:52Z`) | Post-Execution (`04:50:44Z`) | Status |
|---|---|---|---|
| `inventory_policies_hash` | *(empty — `0` policies)* | `56189752c1d88af721df4af79f7778fd` | **`+3` exact Model I-B policies** |
| `all_7_tables_acl_rls_hash` | *(pre-D1 `inventory` `rls=false`)* | `fc0143529ef43c42917cdc1eef4f7491` | **Only `inventory` changed (`rls=true`)** |
| `other_6_tables_acl_rls_hash` | `e27e5edd6706e13304e3afea9d3e2824` | `e27e5edd6706e13304e3afea9d3e2824` | **UNCHANGED** |
| `package_c_helpers_hash` | `f39ca6f2b6d83db1c7601387e9b07bb9` | `f39ca6f2b6d83db1c7601387e9b07bb9` | **UNCHANGED** |
| `all_7_triggers_hash` | `6f873d2295fc450748e25ff278ae492c` | `6f873d2295fc450748e25ff278ae492c` | **UNCHANGED** |
| `realtime_pub_hash` | `346df9994aeb220bdbc3830d112458c2` | `346df9994aeb220bdbc3830d112458c2` | **UNCHANGED** |

- **Project health post-execution:** `nmrnbwnyivxktbjukspu` (`Ink N Steel`, `us-east-2`) remains **`ACTIVE_HEALTHY`**.

---

## 6. Objects Changed vs. Unchanged, Tracked Follow-Up & Limitations

- **Production objects changed:** **`public.inventory` ONLY** — RLS enabled (`relrowsecurity=true`, `relforcerowsecurity=false`), 3 permissive Model I-B policies created, grants idempotently re-affirmed (`PUBLIC`/`anon` none, `authenticated` `arw`, `service_role` all 8).
- **Production objects NOT changed:** Other 6 tables (`quotes`, `clients`, `appointments`, `integration_settings`, `documents`, `communications` remain RLS-disabled w/ `0` policies), Package C helpers, legacy helpers, triggers, Realtime publication, `public.inventory` row count (`0`), business data, secrets.
- **Tracked UI follow-up (do NOT modify Flutter during SQL execution):** Production `origin/main` `InventoryHubPage` lacks UI-level admin gating (fixed on `nightly` `a1ebf164` / `v1.0.18-nightly.10`). Promote via the mandatory `nightly → rc → main` release process.
- **Local files updated:** This report and line `126.` in [stage-b2-final-readiness-report.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-final-readiness-report.md). All SQL files and `supabase/migrations/` (`38`) untouched; zero commits/pushes/PRs/merges/branch promotions; staging (`lciosyezfsmbyyxhbonn`) and infrastructure untouched.
- **Limitations:** `owner=0` and `artist=0` are point-in-time checks; `FORCE RLS` not set (by design for `postgres`/`service_role`); **6 other tables remain RLS-disabled**.
- **Next recommended phase:** Separately reviewed/authorized Package **`D3`** (`clients`, `C-1 APPROVED`), **`D4`** (`appointments`, `A-1 APPROVED`), or **`D7`** (`communications`, `M-1 APPROVED`) — keeping `B`, `D2`, `D5`, `D6`, and webhook Edge Functions behind `nightly → rc → main`. *(Stopped after D1.)*
