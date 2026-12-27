# Stage B2.137 (V-40) — Production Appointments RLS Readiness Report (Package D4, B2.21L)

**Date:** 2026-12-27 (UTC)  
**Target Production Project:** `Ink N Steel` (`nmrnbwnyivxktbjukspu`, `us-east-2`, PostgreSQL `17.12.0.002`, `ACTIVE_HEALTHY`)  
**Package:** [D4-appointments-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D4-appointments-rls.sql) *(unmodified)*  
**Package D4 SHA-256:** `e6359b9bc2aab58c05a97d89802629df5da5be501c05f8b45c6251c9f6a56cee`  
**Readiness Verdict:** **`READY FOR SEPARATE EXECUTION AUTHORIZATION`**  
**Execution Status:** **NOT EXECUTED.** *Zero production or staging mutations occurred. `PACKAGE-D4-preflight-readonly.sql` and `PACKAGE-D4-postflight-readonly.sql` were validated in disposable PostgreSQL 17 only and were NOT executed against production.*

---

## 1. Executive Summary

Package D4 prepares Row Level Security (RLS) on `public.appointments` under approved Model **A-1** (active shop members `SELECT`/`INSERT`/`UPDATE` within own organization; zero hard `DELETE`, zero artist-ownership restriction, platform `su` excluded, `service_role` preserved). Live read-only catalog inspection confirmed exact schema parity (`15` columns, no `artist_id`, `0` rows, `0` views, `0` public functions referencing `appointments`, `on_appointment_changes_trigger` active and `postgres`-owned `SECURITY DEFINER`, in `supabase_realtime`). Disposable PostgreSQL 17 validation passed **`35 / 35`** assertions (`0` failed, `0` leftover containers) against exact Packages `C` → `D1` → `D3` → `D4` state, including trigger firing under RLS, negative preflight/postflight catches, forced mid-transaction rollback, and idempotency. Zero Critical or High defects block D4; two pre-existing Medium items (single-column `client_id` FK tracked under Package F; legacy `on_appointment_changes()` missing `search_path` / webhook secret tracked under Migration 44) and `origin/main`'s missing `ref.watch(orgIdProvider)` (fail-closed, fixed in `nightly` PR #176) are documented below.

---

## 2. Production Identity & Verified Baseline (`2026-12-27T05:19:56.709514+00:00`)

- **Project identity (`supabase_mcp:list_projects`):** `Ink N Steel` / `nmrnbwnyivxktbjukspu` / `us-east-2` / `ACTIVE_HEALTHY` / PG `17.12.0.002` (`db=postgres`, `current_user=postgres`, `server_version=17.12`).
- **Completed packages verified live (all match prior reports identically):**
  - **Package A:** `PUBLIC`/`anon` zero privileges (`anon_any=false`) across all 7 tables; `authenticated` `arw` on 6 DML tables (`appointments`, `clients`, `communications`, `documents`, `inventory`, `quotes`) and `r` on `integration_settings`; `service_role` all 8 PG 17 privileges (`sr_all_8=true`).
  - **Package C:** 4/4 hardened helpers intact (`package_c_helpers_hash = f39ca6f2b6d83db1c7601387e9b07bb9`), `postgres`-owned, `SECDEF`, `STABLE`, `search_path=public, pg_temp`, `PUBLIC`/`anon` revoked, `authenticated`/`service_role` granted:
    - `current_shop_org_id()` (`b6f48de0cfd6eb396bfd037be50d86ff`)
    - `current_shop_admin_org_id()` (`9949522579f70f3b5cd7be7bcb15dfd4`)
    - `is_shop_member(p_org_id text)` (`6d43d5c16c849527154685c604185d28`)
    - `is_shop_admin(p_org_id text)` (`82ca701cb493da5f8f022dd7005a4872`)
  - **Package D1 (`public.inventory`):** `rls=true`, `rls_forced=false`, `policy_count=3`, `d1_inventory_policies_hash = 56189752c1d88af721df4af79f7778fd`.
  - **Package D3 (`public.clients`):** `rls=true`, `rls_forced=false`, `policy_count=3`, `d3_clients_policies_hash = f7f263271f48897b176364d763d5d1ac`.
- **Remaining 5 RLS-disabled tables (all `rls=false`, `rls_forced=false`, `policy_count=0`):** `appointments` (D4 target), `communications` (D7), `documents` (D6), `integration_settings` (D5), `quotes` (D2).
- **Triggers & Realtime baseline:** `all_7_triggers_hash = 6f873d2295fc450748e25ff278ae492c`, `realtime_pub_hash = 346df9994aeb220bdbc3830d112458c2`.
- **Baseline discrepancy check:** Zero unexpected differences.

---

## 3. Git Baseline

- **Worktree:** `/home/m3tal/apps/infernal-web-private-docs`
- **Branch / HEAD:** `fix/b2-rls-compatibility` @ `3d62e8b8169d1a64e1475f7b3c6cfbe71f967757`
- **State at Phase 0:** `staged=0`, `modified=1` (`docs/stage-b2-final-readiness-report.md`), `untracked=38`, `stash=0`, `supabase/migrations/`=`38` (unchanged).
- **Remote refs (unchanged):** `origin/nightly` `a1ebf1643db7d91bac6394fc3118358671db763c`, `origin/rc` `784998470ae17a581b5cd13801d3c454260586e0`, `origin/main` `3abd3c6254a995fc341bd593d69e990d347ce19c`.
- **Zero commits, pushes, merges, PRs, stashes, resets, or cleans performed.**

---

## 4. D4 SQL Hash & Proposal Structure

- **SHA-256 digests (all baseline SQL files unmodified):**
  - [D4-appointments-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D4-appointments-rls.sql): `e6359b9bc2aab58c05a97d89802629df5da5be501c05f8b45c6251c9f6a56cee`
  - [D3-clients-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D3-clients-rls.sql): `7f0b0c77a693e0d9a569dce06065918f01060e244bfb94760eb815657658dae2`
  - [D1-inventory-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D1-inventory-rls.sql): `e4bd7ed4d702a39035075a67ee19ae5307659e40785951dff99671831b63f877`
  - [C-helper-function-compatibility.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/C-helper-function-compatibility.sql): `4f23d5b3e2e66d1cc4f609a255ca5326a2975c4ea42e03e45fe80d70c22c8c09`
  - [A-seven-table-privilege-containment.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/A-seven-table-privilege-containment.sql): `0111ee6f0edb4a80a10dd73f11865f9d97edcfa6599218d8ca836ce5b56ce0a5`
- **Transaction structure (`73` lines, single atomic `BEGIN;` line 21 → `COMMIT;` line 53):**
  1. `DO $$` guard asserts `to_regprocedure('public.is_shop_member(text)') IS NOT NULL`.
  2. Idempotently re-affirms Package A table grants: `REVOKE ALL` from `PUBLIC, anon, authenticated`; `GRANT SELECT, INSERT, UPDATE` to `authenticated`; `GRANT ALL` to `service_role`.
  3. Drops (if exists) and creates exactly 3 `PERMISSIVE` policies targeting `authenticated`.
  4. `ALTER TABLE public.appointments ENABLE ROW LEVEL SECURITY;` (**not** `FORCE ROW LEVEL SECURITY`).
- **Minor stale comment noted (SQL unmodified):** Lines 2, 4, and 5 still read `PROPOSED` / `NOT AUTHORIZED — DO NOT EXECUTE` (`A-1` was approved in B2.21E). Zero semantic mismatch.

---

## 5. Approved Model A-1 Policy Verification

Exact match to **A-1 APPROVED** (and identical to nightly Migration 41 lines 303–317):
- `shop_members_select_appointments`: `FOR SELECT TO authenticated USING (public.is_shop_member(org_id))`
- `shop_members_insert_appointments`: `FOR INSERT TO authenticated WITH CHECK (public.is_shop_member(org_id))`
- `shop_members_update_appointments`: `FOR UPDATE TO authenticated USING (public.is_shop_member(org_id)) WITH CHECK (public.is_shop_member(org_id))`
- **Confirmed absent:** no `DELETE` policy, no `ALL` policy, no `artist_id` column or ownership policy, no `FORCE ROW LEVEL SECURITY`.
- **Confirmed excluded:** `anon`, platform `su`, `owner`, soft-deleted members, `NULL`/blank `org_id`, unknown roles, `NULL` `auth.uid()`, cross-tenant rows.
- **Confirmed retained:** `service_role` full access (`BYPASSRLS`, all 8 PG 17 privileges).

---

## 6. Live Production Schema Findings (Catalog & Aggregates Only — Zero Rows/PII)

- **Owner / RLS / ACL:** `owner=postgres`, `rls=false`, `rls_forced=false`, `policy_count=0`, `relacl={postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres,authenticated=arw/postgres}`, `explicit_attacl_count=0`; `authenticated` holds `INSERT,SELECT,UPDATE` on all 15 columns; `PUBLIC`/`anon` hold none.
- **Columns (`15` total — NO `artist_id`):** `id` (`text NN`), `org_id` (`text NN`), `client_id` (`text NN`), `client_name` (`text NULL`), `title` (`text NULL`), `notes` (`text NULL`), `start_time` (`timestamptz NN`), `end_time` (`timestamptz NN`), `status` (`text NN default 'Scheduled'`), `price_charged` (`double precision NN default 0.0`), `final_price` (`double precision NULL`), `is_deleted` (`boolean NN default false`), `created_at` (`timestamptz NN`), `updated_at` (`timestamptz NN`), `google_event_id` (`text NULL`).
- **Constraints & Indexes:**
  - `appointments_pkey`: `PRIMARY KEY (id)` (sole index — no index on `org_id`, `client_id`, or `start_time`).
  - `appointments_org_id_fkey`: `FOREIGN KEY (org_id) REFERENCES organizations(id) ON DELETE CASCADE`.
  - `appointments_client_id_fkey`: `FOREIGN KEY (client_id) REFERENCES clients(id) ON DELETE CASCADE` *(single-column FK, not composite `(org_id, client_id)` — see Section 12)*.
  - `inbound_fks`: `[]`.
- **Related key types:** `organizations.id`, `clients.id`, `clients.org_id`, `users.id`, `users.org_id` are all `text` (matching `appointments.id`/`org_id`/`client_id` and `is_shop_member(text)`).
- **Dependencies:** `dependent_views=[]`, `referencing_functions=[]`, `role_inheritance_anomalies=[]`, `in_realtime=true`.
- **Aggregate counts only:** `total_rows=0`, `org_id_null_or_blank=0`, `is_deleted_null=0`, `distinct_orgs=0`, `orphan_org_ids=0`, `client_id_non_null=0`, `orphan_client_ids=0`, `cross_org_client_ids=0`, `active_owner_users_count=0`.
- **Production `pg_net` version:** `0.20.3`.

---

## 7. Application & Edge Function Compatibility Review

All 10 Phase 3 compatibility checks reviewed against [appointment_service_supabase_impl.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/core/services/appointment_service_supabase_impl.dart), [appointments_provider.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/appointments/data/appointments_provider.dart), [appointment_controller.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/appointments/presentation/controllers/appointment_controller.dart), [appointments_list_page.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/appointments/presentation/appointments_list_page.dart), [appointment_details_page.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/appointments/presentation/appointment_details_page.dart), [appointment_form_page.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/appointments/presentation/appointment_form_page.dart), [router.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/app/router.dart), [role_permissions.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/domain/role_permissions.dart), and Edge Functions:

1. **Admins & artists read/create/update:** Compatible. `/calendar` has no `RolePermissions` gate; `createAppointment` sets `'org_id': _orgId` and omits nullable `google_event_id`; `updateAppointment` never mutates `org_id`. All columns match the 15 production columns.
2. **Cross-tenant protection closed by D4:** `getAppointmentById`, `watchAppointmentById`, `updateAppointment`, and `deleteAppointment` filter `.eq('id', uuidVal)` without `.eq('org_id', _orgId)`; D4 RLS closes that gap directly.
3. **Soft-delete only (no hard delete):** `deleteAppointment()` performs `UPDATE ... SET is_deleted = true`; zero hard `.delete()` calls exist anywhere in Flutter.
4. **No artist ownership filter required:** Matches A-1 and production schema (no `artist_id`).
5. **Realtime scoping:** `watchAppointments()` streams `.from('appointments').stream(primaryKey: ['id']).eq('org_id', _orgId)`; `watchAppointmentById()` filters `.eq('id', uuidVal)` and relies on RLS.
6. **Package A privileges:** Zero app code requests `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER`, `MAINTAIN`, or `anon` access.
7. **Other callers:** `clients_provider.dart` (`:61`, `:91`), `dashboard/data/stats_repository.dart` (`:16`, `:54`), and `reports/data/stats_provider.dart` (`:33`) all route through `appointmentServiceProvider`.
8. **Edge Functions:** Both `origin/main` and `HEAD` `sync-appointment` and `sync-all-appointments` (plus `media-storage`/`private-documents` store adapters on `HEAD`) use `SUPABASE_SERVICE_ROLE_KEY` (`BYPASSRLS`) for `appointments`.
9. **`origin/main` drift noted (non-blocking, fail-closed):** `origin/main` `appointments_provider.dart` omits `ref.watch(orgIdProvider);` (fixed on `nightly` PR #176). Under RLS, a brief stale/fallback `org_id` returns `0` rows (fail-closed — zero cross-tenant leak; tracked for `nightly → rc → main`).
10. **No application code modified in this phase.**

---

## 8. Trigger & Realtime Review

- **Trigger:** `on_appointment_changes_trigger` (`AFTER INSERT OR DELETE OR UPDATE ON public.appointments FOR EACH ROW EXECUTE FUNCTION on_appointment_changes()`, `tgenabled='O'`).
  - `on_appointment_changes()`: `owner=postgres`, `prosecdef=true`, **`proconfig=NULL`** (missing `SET search_path`). Calls `public.function_base_url()` (`owner=postgres`, `secdef=false`, `auth_exec=false`, `sr_exec=true`, `pub_exec=false`, `anon_exec=false`) and `net.http_post(... '/functions/v1/sync-appointment', ...)` **without** `x-webhook-secret` header (pre-Migration-44 production trigger matching `origin/main` `sync-appointment`).
  - Runs as `postgres` (`SECURITY DEFINER`), so RLS does **not** block `function_base_url()` or `net.http_post()`. Trigger fires cleanly on `INSERT`/`UPDATE` under RLS with exact row `org_id` (proven in Section 9).
- **Realtime:** `public.appointments` is a member of `supabase_realtime` (`in_realtime=true`). D4 does not alter publications; RLS filters Realtime SELECT visibility per authenticated session's `is_shop_member(org_id)`.

---

## 9. Disposable PostgreSQL 17 Validation Results

- **Script:** [validate_b221l_package_d4.py](file:///home/m3tal/.gemini/antigravity/brain/67c0ae26-0799-46ff-8856-cafdc2cf914a/scratch/validate_b221l_package_d4.py) (`postgres:17`, `--network none`, `--rm`, synthetic data only, real `C` → `D1` → `D3` → `D4` stack).
- **Result:** **`passed=35 failed=0`**, **`0` leftover containers**.
- **Verified coverage:**
  - `preflight_pass_before_d4` (`PASS`, `blocked=0, warn=3, pass=13`), `postflight_blocked_before_d4` (`BLOCKED`).
  - Negative preflight: extra policy (`BLOCKED`), `artist_id` added (`BLOCKED`), D3 policy dropped (`BLOCKED`).
  - Forced mid-tx rollback atomicity (`rls=false`).
  - Exact `D4` execution → `postflight_pass_after_d4` (`PASS`, `blocked=0, pass=12`, exact D1 `56189752...` & D3 `f7f26327...` hashes matched).
  - Admin & artist own-org `SELECT`, `INSERT`, `UPDATE`, soft-delete (`is_deleted=true`).
  - `on_appointment_changes_trigger` fired under RLS as `authenticated` (`delta=2`, `INSERT:appointments:synth-a:apt-trig,UPDATE:appointments:synth-a:apt-trig`, zero cross-tenant writes).
  - Cross-tenant `SELECT` (`0` rows), `INSERT` (`row-level security`), `UPDATE` (`0` rows), tampered `org_id` `UPDATE` (`row-level security`).
  - `su`, soft-deleted member, `NULL` `org_id`, unknown role, `NULL` `auth.uid()` all denied (`0` rows + `row-level security` on `INSERT`).
  - Hard `DELETE` denied (`permission denied`), `0` `DELETE`/`ALL` policies.
  - `service_role` full access (`2` rows + `INSERT`/`UPDATE`/`DELETE` rolled back); `anon` denied (`permission denied`).
  - Realtime membership preserved; negative postflight catches unintended `OR` policy & `DELETE` policy (`BLOCKED`).
  - Documented single-column FK gap confirmed (`known_pkg_f_single_col_fk_gap_confirmed` — tracks Package F composite FK).
  - Existing D1 (`inventory`) & D3 (`clients`) behaviors intact; D4 2nd-run idempotent (`PASS`).

---

## 10. Security Review (`m3tal-review` + Independent SQL Review)

- **`m3tal-review` v1.1.0 (`/home/m3tal/apps/m3tal-review/m3tal-review`):**
  - Ran `audit --profile fast` (with `--no-apps` and `--apps`) against an isolated scratch copy of the 3 D4 SQL files (zero repo pollution).
  - **Honest coverage result:** `0` cross-language security findings emitted, **HOWEVER `m3tal-review 1.1.0` reports `Audit incomplete: 3 file(s) could not be analyzed` (exit `1`)** because `explain-plan` has **no registered SQL analyzer** (`Cross-language security` only). Its printed default `Grade: A (100/100)` must **NOT** be treated as SQL-semantic certification.
- **Independent manual SQL & security review (0 Critical, 0 High):**
  - `SECURITY DEFINER` helper `is_shop_member(text)` pins `search_path=public, pg_temp`, `PUBLIC`/`anon` revoked.
  - Explicit `TO authenticated` targeting; `USING` + `WITH CHECK` symmetric on `UPDATE`; zero duplicate/broad `OR` policies; zero `DELETE`/`ALL` grant or policy; `ENABLE RLS` (not `FORCE`); single atomic `BEGIN;...COMMIT;`; idempotent `DROP POLICY IF EXISTS`; Packages A & C reused as dependencies (not recreated); zero changes to any other table.

---

## 11. Preflight & Postflight Scripts (Created — NOT Executed on Production)

- [PACKAGE-D4-preflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-D4-preflight-readonly.sql) — SHA-256 `ca91fd90fb17b5a1a8ce0d2ce01a5c681209876b69ab7b51572ed35e22c4392b` (`13` `PASS` checks + `3` informational `WARN`s + metadata snapshot JSON; validated in disposable PG 17: `PASS` before D4, `BLOCKED` on drift).
- [PACKAGE-D4-postflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-D4-postflight-readonly.sql) — SHA-256 `df70e60de22a315fa9057adcbb4281bf0efce46d734ffeab62d5f07f2c5643f6` (`12` `PASS` checks covering RLS/not-FORCE, exact 3 A-1 policies, `0` `DELETE`/`ALL`, grants, helper dependency, D1 `56189752...`, D3 `f7f26327...`, other 4 tables, Package C helpers, triggers/Realtime + snapshot JSON; validated in disposable PG 17: `BLOCKED` before D4, `PASS` after D4, `BLOCKED` on `OR`/`DELETE` policy injection).
- **Important execution note for future authorized run:** Based on B2.21K (`3m0s` MCP timeout) vs B2.21K-R (`1.18s` Supabase CLI v3.8.0 commit), execute D4 via Supabase CLI v3.8.0 (`--remote=nmrnbwnyivxktbjukspu --yes`, never bare `--remote`), and run preflight/postflight in `postgres` context (not `db query --read-only`, which connects as `supabase_read_only_user`).

---

## 12. Outstanding Risks & Deferred Items (None Blocking D4)

| Severity | Item | Owner / Target |
|---|---|---|
| **Medium (out of D4 scope)** | Single-column FK `appointments_client_id_fkey` (`clients(id)` rather than composite `(org_id, client_id)`); RLS alone does not block inserting own `org_id` + guessed cross-org `client_id` (proven in PG 17). Currently `0` rows in prod. | **Package F** / Migration 41 composite FK |
| **Medium (out of D4 scope)** | Pre-existing `on_appointment_changes()` is `SECURITY DEFINER` with `proconfig=NULL` (missing `search_path`) and omits `x-webhook-secret` header (matching legacy `origin/main` `sync-appointment`). | **Migration 44** / Stage B2 rollout |
| **Low (UX, fail-closed)** | `origin/main` `appointments_provider.dart` omits `ref.watch(orgIdProvider);` (fixed on `nightly` PR #176); stale fallback `org_id` yields `0` rows under RLS (no leak). | **`nightly → rc → main`** |
| **Low (comment drift)** | `D4-appointments-rls.sql` lines 2/4–5 say `PROPOSED`/`NOT AUTHORIZED` (`A-1` approved in B2.21E). | Cosmetic (keep SQL unmodified) |
| **Low (perf)** | Only `appointments_pkey` index exists (`0` rows today; no index on `org_id`, `client_id`, `start_time`). | Future index migration |

---

## 13. Readiness Verdict

**`READY FOR SEPARATE EXECUTION AUTHORIZATION`**

All Phase 7 requirements are satisfied: exact SHA-256 recorded, production schema parity confirmed, A-1 semantics verified, `35/35` disposable PG 17 assertions passed, app/Edge/trigger/Realtime compatibility confirmed, preflight/postflight validated locally, zero Critical/High findings, and exact live production baseline verified.

---

## 14. Explicit Non-Execution Statement

**Package D4 (`D4-appointments-rls.sql`) was NOT executed against production (`nmrnbwnyivxktbjukspu`) or staging (`lciosyezfsmbyyxhbonn`).** `PACKAGE-D4-preflight-readonly.sql` and `PACKAGE-D4-postflight-readonly.sql` were NOT executed against production. Zero grants, RLS flags, policies, triggers, functions, Realtime publications, business rows, Edge Functions, secrets, Cloudflare/R2/Vercel/DNS settings, or Git branches were modified. **STOP and await separate explicit authorization before executing D4.**

---

## 15. Execution Closeout — B2.21L-R Authorized Production Execution

**Final Verdict:** **`D4 EXECUTED SUCCESSFULLY — POSTFLIGHT PASS`** *(Exact unmodified `D4-appointments-rls.sql` committed atomically in **`1.91s`** via Supabase CLI v3.8.0 `--remote=nmrnbwnyivxktbjukspu --yes`; immediate `postgres`-context postflight **`PASS` `12/12`, `blocked=0`**, and all 6 baseline hashes + row count matched identically. Sections 1–14 preserve the pre-execution readiness record.)*

### 15.1 Phase 1 — Final Precheck (`2026-12-27T05:29:08Z–05:29:13Z`)
- **Production identity (CLI `projects list`):** `Ink N Steel` / `nmrnbwnyivxktbjukspu` / `us-east-2` / `ACTIVE_HEALTHY` / PostgreSQL `17.12.0.002`.
- **CLI version & auth:** Supabase CLI `3.8.0` (`/home/m3tal/.npm/_npx/aa8e5c70f9d8d161/node_modules/.bin/supabase`), existing OS keyring session (zero tokens printed/persisted). Read-only CLI check confirmed `db=postgres`, `usr=supabase_read_only_user`, `ver=17.12`, `ro=on`.
- **Explicit target guardrail:** `--remote=nmrnbwnyivxktbjukspu` (`supabase/.temp/linked-project.json` remained staging `lciosyezfsmbyyxhbonn`).
- **SHA-256 re-verified (`OK`):**
  - `D4-appointments-rls.sql`: `e6359b9bc2aab58c05a97d89802629df5da5be501c05f8b45c6251c9f6a56cee`
  - `PACKAGE-D4-preflight-readonly.sql`: `ca91fd90fb17b5a1a8ce0d2ce01a5c681209876b69ab7b51572ed35e22c4392b`
  - `PACKAGE-D4-postflight-readonly.sql`: `df70e60de22a315fa9057adcbb4281bf0efce46d734ffeab62d5f07f2c5643f6`
- **Preflight (`postgres` context, `2026-12-27T05:29:13.60571+00:00`):** **`OVERALL_VERDICT = PASS`** (`blocked=0, warn=3, pass=13`). The 3 warnings were strictly the same documented non-blocking findings (`d4_header_comment_drift_note`, `on_appointment_changes_legacy_trigger_note`, `single_column_client_fk_note`); zero new warnings.

### 15.2 Phase 2 — Single Authorized Execution
- **Command:** `supabase db query --remote=nmrnbwnyivxktbjukspu --file docs/sql/proposed-production-rls/D4-appointments-rls.sql --yes --output-format json` *(no `--single-transaction`; file contains `BEGIN; ... COMMIT;`)*
- **Start / End (UTC):** `2026-12-27T05:29:21.546076Z` → `2026-12-27T05:29:23.454953Z` (**`1.91s`**)
- **CLI exit status:** **`0`**
- **Structured response:** `{"boundary":"5bd4bafcc74f271cc7eba5edf412fea9","rows":[],...}`
- **Transaction outcome:** Single atomic `BEGIN; ... COMMIT;` committed cleanly on first attempt; zero retries, no `db push`/`migration up`, no MCP DDL fallback.

### 15.3 Phase 4 — Immediate Postflight (`postgres` context, `2026-12-27T05:29:43.6137+00:00`)
- **`OVERALL_VERDICT`:** **`PASS`** (`blocked=0, pass=12`).
- **`public.appointments` RLS & grants:** `relrowsecurity=true`, `relforcerowsecurity=false`, owner `postgres`, `relacl={postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres,authenticated=arw/postgres}` (`PUBLIC`/`anon` none, `authenticated` `SELECT`/`INSERT`/`UPDATE` only, `service_role` all 8 PG 17 privileges), policy depends on `public.is_shop_member`.
- **Exact `public.appointments` policies (`3` total, `0` `DELETE`, `0` `ALL`, hash `84042bfc69a86216b8f7537a738a4357`):**
  1. `shop_members_select_appointments` — `FOR SELECT TO authenticated` (`PERMISSIVE`), `USING (is_shop_member(org_id))`, `WITH CHECK: null`
  2. `shop_members_insert_appointments` — `FOR INSERT TO authenticated` (`PERMISSIVE`), `USING: null`, `WITH CHECK (is_shop_member(org_id))`
  3. `shop_members_update_appointments` — `FOR UPDATE TO authenticated` (`PERMISSIVE`), `USING (is_shop_member(org_id))`, `WITH CHECK (is_shop_member(org_id))`

### 15.4 Pre- vs. Post-Execution Baseline Comparison
| Metric | Preflight (`05:29:13Z`) | Postflight (`05:29:43Z`) | Result |
|---|---|---|---|
| `appointments_row_count_only` | `0` | `0` | **UNCHANGED** |
| `appointments_policies_hash` | *(0 policies)* | `84042bfc69a86216b8f7537a738a4357` | **D4 APPLIED (3 policies)** |
| `d1_inventory_policies_hash` | `56189752c1d88af721df4af79f7778fd` | `56189752c1d88af721df4af79f7778fd` | **UNCHANGED** |
| `d3_clients_policies_hash` | `f7f263271f48897b176364d763d5d1ac` | `f7f263271f48897b176364d763d5d1ac` | **UNCHANGED** |
| `other_4_tables_acl_rls_hash` | `456e153b418abe07810d265e9dcc5b28` | `456e153b418abe07810d265e9dcc5b28` | **UNCHANGED** |
| `package_c_helpers_hash` | `f39ca6f2b6d83db1c7601387e9b07bb9` | `f39ca6f2b6d83db1c7601387e9b07bb9` | **UNCHANGED** |
| `all_7_triggers_hash` | `6f873d2295fc450748e25ff278ae492c` | `6f873d2295fc450748e25ff278ae492c` | **UNCHANGED** |
| `realtime_pub_hash` | `346df9994aeb220bdbc3830d112458c2` | `346df9994aeb220bdbc3830d112458c2` | **UNCHANGED** |

### 15.5 Scope Confirmation & Stop
- **Changed on production:** `public.appointments` RLS enabled + 3 Model A-1 policies (and idempotent re-affirmation of Package A `appointments` grants) ONLY.
- **Unchanged:** D1 (`public.inventory`), D3 (`public.clients`), remaining 4 RLS-disabled tables (`quotes`, `integration_settings`, `documents`, `communications`), Packages B/E/F, Package C helpers, triggers, Realtime, business data (`0` appointment rows), staging (`lciosyezfsmbyyxhbonn`), Edge Functions, Cloudflare/R2/Vercel/DNS/secrets, and Git branches/refs.
- **Stopped after D4.**
