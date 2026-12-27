# Stage B2.138 (V-41) — Production Quotes RLS Readiness Report (Package D2, B2.21M)

**Date:** 2026-12-27 (UTC)  
**Target Production Project:** `Ink N Steel` (`nmrnbwnyivxktbjukspu`, `us-east-2`, PostgreSQL `17.12.0.002`, `ACTIVE_HEALTHY`)  
**Package:** [D2-quotes-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D2-quotes-rls.sql) *(unmodified)*  
**Package D2 SHA-256:** `7500eeca609c22d237e55d9269dd739f4bfd96d1fb6b91fcca651e6976c1431f`  
**Readiness Verdict:** **`READY WITH CONDITIONS`**  
**Execution Status:** **NOT EXECUTED.** *Zero production or staging mutations occurred. `PACKAGE-D2-preflight-readonly.sql` and `PACKAGE-D2-postflight-readonly.sql` were validated in disposable PostgreSQL 17 only and were NOT executed against production.*

---

## 1. Executive Summary

Package D2 enforces approved Model **Q-B** on `public.quotes` (shop admins: org-wide `SELECT`/`INSERT`/`UPDATE`; active non-admin artists: own `artist_id = (SELECT auth.uid())::text` within own org only; hard `DELETE` denied; platform `su` and `anon` denied; `service_role` preserved). The SQL matches Q-B exactly, all completed production baselines (`A`, `C`, `D1`, `D3`, `D4`, triggers, Realtime) match prior reports identically, and disposable PostgreSQL 17 validation passed **`39 / 39`** assertions (`0` failed, `0` leftover containers). **Two explicit preconditions** yield **`READY WITH CONDITIONS`**:
1. **Release prerequisite:** `origin/main` (`3abd3c62`) and `origin/rc` (`78499847`) still emit `'default-artist-uuid'` (`quote_service.dart:66`) and `orElse: () => 1` (`quote_form_page.dart:201`). Promote `origin/nightly` (`>= a1ebf164`) → `rc` → `main` and verify rollout before executing D2, or legacy non-admin artist quote `INSERT`s will fail with `42501` (and legacy admins could insert corrupt `'default-artist-uuid'` rows).
2. **Legacy `su` quote visibility:** Both existing production quotes (`total_rows=2`: `1` active, `1` soft-deleted) are owned by the platform `su` user in an organization with `0` active `admin`/`artist` users; under Q-B, they become **`service_role`-only** (inaccessible to all authenticated users).

---

## 2. Production Identity & Verified Baseline (`2026-12-27T05:42:35.004963+00:00`)

- **Project identity (`supabase_mcp:list_projects`):** `Ink N Steel` / `nmrnbwnyivxktbjukspu` / `us-east-2` / `ACTIVE_HEALTHY` / PG `17.12.0.002` (`db=postgres`, `current_user=postgres`, `server_version=17.12`).
- **Completed packages verified live (zero drift):**
  - **Package A:** `PUBLIC`/`anon` zero privileges (`anon_any=false`) across all 7 tables; `authenticated` `arw` on 6 DML tables and `r` on `integration_settings`; `service_role` all 8 PG 17 privileges.
  - **Package C:** 4/4 helpers intact (`package_c_helpers_hash = f39ca6f2b6d83db1c7601387e9b07bb9`), `postgres`, `SECDEF`, `STABLE`, `search_path=public, pg_temp`, `PUBLIC`/`anon` revoked, `authenticated`/`service_role` granted (`current_shop_org_id=b6f48de0...`, `current_shop_admin_org_id=99495225...`, `is_shop_member=6d43d5c1...`, `is_shop_admin=82ca701c...`).
  - **D1 (`public.inventory`):** `rls=true`, `rls_forced=false`, `policy_count=3`, hash `56189752c1d88af721df4af79f7778fd`.
  - **D3 (`public.clients`):** `rls=true`, `rls_forced=false`, `policy_count=3`, hash `f7f263271f48897b176364d763d5d1ac`.
  - **D4 (`public.appointments`):** `rls=true`, `rls_forced=false`, `policy_count=3`, hash `84042bfc69a86216b8f7537a738a4357`.
- **Remaining 4 RLS-disabled tables (`rls=false`, `rls_forced=false`, `policy_count=0`):** `quotes` (D2 target), `integration_settings` (D5), `documents` (D6), `communications` (D7).
- **Triggers & Realtime:** `all_7_triggers_hash = 6f873d2295fc450748e25ff278ae492c`, `realtime_pub_hash = 346df9994aeb220bdbc3830d112458c2`.

---

## 3. Git Baseline

- **Worktree:** `/home/m3tal/apps/infernal-web-private-docs`
- **Branch / HEAD:** `fix/b2-rls-compatibility` @ `3d62e8b8169d1a64e1475f7b3c6cfbe71f967757`
- **State at Phase 0:** `staged=0`, `modified=1` (`docs/stage-b2-final-readiness-report.md`), `untracked=41`, `stash=0`, `supabase/migrations/`=`38`.
- **Zero commits, pushes, PRs, merges, stashes, resets, or cleans performed.**

---

## 4. D2 SQL Hash & Proposal Structure

- **SHA-256 digests (all baseline SQL files unmodified):**
  - [D2-quotes-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D2-quotes-rls.sql): `7500eeca609c22d237e55d9269dd739f4bfd96d1fb6b91fcca651e6976c1431f`
  - [A-seven-table-privilege-containment.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/A-seven-table-privilege-containment.sql): `0111ee6f0edb4a80a10dd73f11865f9d97edcfa6599218d8ca836ce5b56ce0a5`
  - [C-helper-function-compatibility.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/C-helper-function-compatibility.sql): `4f23d5b3e2e66d1cc4f609a255ca5326a2975c4ea42e03e45fe80d70c22c8c09`
  - [D1-inventory-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D1-inventory-rls.sql): `e4bd7ed4d702a39035075a67ee19ae5307659e40785951dff99671831b63f877`
  - [D3-clients-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D3-clients-rls.sql): `7f0b0c77a693e0d9a569dce06065918f01060e244bfb94760eb815657658dae2`
  - [D4-appointments-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D4-appointments-rls.sql): `e6359b9bc2aab58c05a97d89802629df5da5be501c05f8b45c6251c9f6a56cee`
- **Transaction structure (`89` lines, single atomic `BEGIN;` line 24 → `COMMIT;` line 69):**
  1. `DO $$` guard asserts both `public.is_shop_member(text)` and `public.is_shop_admin(text)` exist.
  2. Idempotently re-affirms Package A table grants (`PUBLIC`/`anon` none; `authenticated` `SELECT, INSERT, UPDATE`; `service_role` `ALL`).
  3. Drops (if exists) and creates 3 `PERMISSIVE` policies targeting `TO authenticated` (1 per command: `SELECT`, `INSERT`, `UPDATE`).
  4. `ALTER TABLE public.quotes ENABLE ROW LEVEL SECURITY;` (**not** `FORCE`).

---

## 5. Approved Model Q-B Policy Definition & Verification

Exact predicate in `D2-quotes-rls.sql` (PG 17 deparsed form verified verbatim: `(is_shop_admin(org_id) OR (is_shop_member(org_id) AND (artist_id = (( SELECT auth.uid() AS uid))::text)))`):
- `quotes_select_admin_or_own_artist` (`FOR SELECT TO authenticated`, `USING (Q-B)`)
- `quotes_insert_admin_or_own_artist` (`FOR INSERT TO authenticated`, `WITH CHECK (Q-B)`)
- `quotes_update_admin_or_own_artist` (`FOR UPDATE TO authenticated`, `USING (Q-B) WITH CHECK (Q-B)`)
- **Confirmed absent:** no `DELETE` policy, no `ALL` policy, no `DELETE` grant, no `FORCE ROW LEVEL SECURITY`.
- **Matches staging Migration 47** ([47_quotes_schema_and_rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/supabase/migrations/47_quotes_schema_and_rls.sql#L111-L137)) semantically with the interim `::text` cast required while production `quotes.artist_id` remains `text`.
- **Note on `is_shop_member` + `artist_id`:** Because `current_shop_org_id()` accepts `lower(btrim(role)) IN ('admin','artist')` with `is_deleted=false` and non-empty `org_id`, a non-admin artist satisfies Q-B **only** when `org_id = current_shop_org_id()` **AND** `artist_id = auth.uid()::text`. Admins satisfy `is_shop_admin(org_id)` (`lower(btrim(role)) = 'admin'`). Platform `su`, `owner`, soft-deleted members, `NULL`/`''` `org_id`, unknown roles, and `NULL` `auth.uid()` all evaluate `false`.

---

## 6. Production Quote Schema & Ownership Model (Catalog & Aggregates Only — Zero Rows/PII/Financials)

- **Owner / RLS / ACL:** `owner=postgres`, `rls=false`, `rls_forced=false`, `policy_count=0`, `relacl={postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres,authenticated=arw/postgres}`, `explicit_attacl_count=0`, `authenticated` `INSERT,SELECT,UPDATE` on all `26` columns, `PUBLIC`/`anon` none.
- **Columns (`26` total — exact parity with `QuoteService`):** `id` (`text NN`), `org_id` (`text NN`), `client_id` (`text NULL`), **`artist_id` (`text NN`)**, `placement`, `style`, `is_cover_up`, `width`, `height`, `coverage_level`, `line_complexity`, `shading_complexity`, `color_complexity`, `difficulty`, `estimated_hours_low`, `estimated_hours_high`, `price_low`, `price_high`, `shop_minimum`, `recommended_deposit`, `confidence_score`, `similar_jobs_count`, `notes`, `photo_path`, `is_deleted` (`bool NN default false`), `created_at` (`timestamptz NN`).
- **Constraints & Indexes:** `quotes_pkey (id)` (sole index), `quotes_org_id_fkey (org_id → organizations.id CASCADE)`, `quotes_client_id_fkey (client_id → clients.id SET NULL)` *(single-column FK)*. **NO FK constraint on `quotes.artist_id → public.users(id)`** (unlike staging Mig 47's composite `quotes_org_artist_fkey` and `quotes_org_client_fkey`). `inbound_fks=[]`, `dependent_views=[]`, `referencing_functions=[]`, `triggers=[]`, `in_realtime=true`, `role_inheritance_anomalies=[]`.
- **Related key types:** `organizations.id`, `clients.id`, `clients.org_id`, `users.id`, `users.org_id` are all `text`.
- **Aggregate-only data integrity & ownership verification:**
  - `total_rows=2` (`1` active, `1` `is_deleted=true`, `0` `is_deleted IS NULL`), `distinct_orgs=1`, `org_id_null_or_blank=0`, `orphan_org_ids=0`, `client_id_non_null=0`, `orphan_client_ids=0`, `cross_org_client_ids=0`.
  - `artist_id`: `0` null/blank, `0` `'default-artist-uuid'`, `2/2` lowercase canonical UUID matching `auth.users.id::text` and `public.users.id` verbatim (`artist_id_cross_org_or_orphan=0`).
  - **`users_role_summary`:** `1` active `admin` (has org) + `1` active `su` (has org); `0` active `owner` rows.
  - **`quotes_owner_is_su=2`**, `quotes_owner_is_deleted=0`, `quotes_owner_org_has_active_admin=0`, `quotes_owner_org_has_active_artist=0` → **both existing quotes belong to `su` in an org with zero active `admin`/`artist` users.**

---

## 7. Application Compatibility (`origin/nightly`/`HEAD` vs. `origin/main`/`origin/rc`)

Reviewed [quote_service.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/core/services/quote_service.dart), [quotes_provider.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/quotes/data/quotes_provider.dart), [quote_form_page.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/quotes/presentation/quote_form_page.dart), [quotes_list_page.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/quotes/presentation/quotes_list_page.dart), [quote_details_page.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/quotes/presentation/quote_details_page.dart), and [quote_controller.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/quotes/presentation/controllers/quote_controller.dart):

- **`HEAD` / `origin/nightly` (`a1ebf164`): COMPATIBLE.**
  - `quoteService` calls `ref.watch(orgIdProvider);` (`line 13`); `filteredQuotes` watches `orgIdProvider` and passes `orgId: orgId` to `watchQuotes(orgId: orgId)`.
  - `createQuote()` uses `resolveCreateIdentity()` (rejects empty/`'tester'` `orgId`, validates UUID, resolves `auth.currentUser?.id`, never `'default-artist-uuid'`).
  - `updateQuote()` omits `artist_id` and `org_id` from the update payload (cannot reassign ownership or org).
  - `deleteQuote()` performs soft-delete (`is_deleted: true`); zero hard `.delete()` calls exist.
  - `watchQuoteById()` filters `.eq('id', uuidVal)` and relies on Q-B RLS for both org and artist isolation.
  - `quotes_list_page.dart` applies no client-side artist filter, letting Q-B RLS return own quotes (artist) or org-wide quotes (admin).
- **`origin/main` (`3abd3c62`) & `origin/rc` (`78499847`): INCOMPATIBLE — RELEASE PREREQUISITE.**
  - `quote_service.dart:66` emits `artistUuid ??= 'default-artist-uuid';`
  - `quote_form_page.dart:201` falls back to `orElse: () => 1`
  - `quotes_provider.dart` omits `ref.watch(orgIdProvider)` in `filteredQuotes`.
  - Under Q-B, non-admin artists on `origin/main` or `origin/rc` fail `INSERT` with `42501` (and admins write corrupt `'default-artist-uuid'` values due to the missing FK).
- **Unrelated pre-existing UI bug noted (do not fix in D2):** `quote_form_page.dart:164-170` `_loadClient` is an empty stub on edit (saving without re-picking client writes `client_id: null`).
- **No Flutter code modified.**

---

## 8. Edge Function Compatibility

- Zero Edge Functions reference `public.quotes` (`ZERO_EDGE_REFS`). No service-role compatibility break.

---

## 9. Trigger & Realtime Review

- **Triggers:** Live production `public.quotes` has **`0` triggers** (`triggers=[]`). Disposable PG 17 also tested a temporary rolled-back `AFTER INSERT OR UPDATE` trigger under Q-B RLS as `authenticated` (`INSERT:quotes:synth-a,UPDATE:quotes:synth-a`, zero failures or cross-tenant writes).
- **Realtime:** `public.quotes` is a member of `supabase_realtime` (`in_realtime=true`). D2 leaves publication membership unchanged; RLS scopes Realtime SELECT visibility per Q-B (`admin` = org-wide, `artist` = own `artist_id` only).

---

## 10. Disposable PostgreSQL 17 Validation Results

- **Script:** [validate_b221m_package_d2.py](file:///home/m3tal/.gemini/antigravity/brain/67c0ae26-0799-46ff-8856-cafdc2cf914a/scratch/validate_b221m_package_d2.py) (`postgres:17`, `--network none`, `--rm`, synthetic data only, full `C` → `D1` → `D3` → `D4` → `D2` stack).
- **Result:** **`passed=39 failed=0`**, **`0` leftover containers**.
- **Verified results:**
  - **Preflight / Postflight / Atomicity / Idempotency:** preflight `PASS` (`blocked=0, warn=4, pass=14`, `su_no_admin_quotes=1`), postflight `BLOCKED` before / `PASS` after (`blocked=0, pass=13`), negative preflight on `'default-artist-uuid'` / extra policy / D4 drift (`BLOCKED`), forced mid-tx rollback (`rls=false`), 2nd-run idempotency (`PASS`).
  - **Admin:** org-wide `SELECT` (`q-a-adm,q-a-art1,q-a-art2`), `INSERT` for artist in own org, `UPDATE` all 3 own-org quotes, cross-org `INSERT` (`row-level security`) & `UPDATE` (`0` rows) denied.
  - **Artist:** `SELECT` own quote only (`q-a-art1`), `INSERT` self (`OK`), `INSERT` other artist (`row-level security`), legacy `'default-artist-uuid'` `INSERT` (`row-level security`), `UPDATE` & soft-delete own (`OK`), `UPDATE` other artist's or admin's quote (`0` rows), reassign `artist_id` (`row-level security`), reassign `org_id` (`row-level security`), cross-tenant `INSERT`/`UPDATE` denied.
  - **Excluded identities:** `su` (even on own quote), soft-deleted artist (even on own quote), `NULL` `org_id`, unknown role, missing user, and `NULL` `auth.uid()` all denied (`0` rows + `row-level security` on `INSERT`).
  - **DELETE / Service Role / Anon / Coexistence:** hard `DELETE` denied for admin & artist (`permission denied`), `0` `DELETE`/`ALL` policies; `service_role` full access (`5` rows incl. `su` quote + rolled-back `INSERT`/`UPDATE`/`DELETE`); `anon` denied (`permission denied`); Realtime preserved; synthetic trigger passed; D1/D3/D4 coexistence verified.
  - **Negative postflight & gap proofs:** permissive `OR` policy injection (`is_shop_member(org_id)`) → `BLOCKED`; `DELETE` policy → `BLOCKED`; missing composite FK admin gap confirmed (`known_pkg_f_admin_missing_composite_fks_confirmed`).

---

## 11. Permissive-Policy Composition Analysis

- D2 installs **exactly 1 `PERMISSIVE` policy per command** (`SELECT`, `INSERT`, `UPDATE`) targeting `TO authenticated` — zero sibling permissive policies exist to accidentally widen access via implicit `OR`.
- Inside each policy, boolean precedence is explicitly parenthesized: `is_shop_admin(org_id) OR (is_shop_member(org_id) AND artist_id = (SELECT auth.uid())::text)`. Because PostgreSQL binds `AND` tighter than `OR` and explicit parentheses enforce it, an artist (`is_shop_admin = false`) **cannot** bypass `artist_id = (SELECT auth.uid())::text`.
- Postflight explicitly asserts exact policy count (`3`), `0` `DELETE`/`ALL`, exact deparsed expression equality (blocking any injected permissive `OR` policy — proven in PG 17).

---

## 12. Independent Security Review & `m3tal-review`

- **`m3tal-review` v1.1.0:** Ran `audit --profile fast --no-apps` on an isolated scratch copy of the 3 D2 SQL files. Result: `0` cross-language findings emitted, **`Audit incomplete: 3 file(s) could not be analyzed` (exit `1`)** — v1.1.0 has no registered SQL analyzer; its default `Grade: A (100/100)` does **not** certify SQL semantics.
- **Independent manual SQL & security review (0 Critical, 0 High in D2 SQL):** `is_shop_admin`/`is_shop_member` `SECURITY DEFINER` with `search_path=public, pg_temp`, `PUBLIC`/`anon` revoked; explicit `TO authenticated`; symmetric `USING`/`WITH CHECK` on `UPDATE`; zero `DELETE`/`ALL`; `ENABLE RLS` (not `FORCE`); single atomic `BEGIN;...COMMIT;`; Packages `A`/`C` reused as dependencies; zero changes to other tables; lowercase UUID cast behavior verified against live prod (`2/2`).

---

## 13. Preflight & Postflight Scripts (Created — NOT Executed on Production)

- [PACKAGE-D2-preflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-D2-preflight-readonly.sql) — SHA-256 `47463ce3d4280d651378dc43c961658ace71f6a47836bd4466c4804a46b6d1fc` (`14` `PASS` checks + `4` `WARN`s + metadata snapshot JSON; validated in disposable PG 17 only).
- [PACKAGE-D2-postflight-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-D2-postflight-readonly.sql) — SHA-256 `69b8f398f9d6b27eedb4273d0d3ec6190a90825c07661c90e75412cbc34587ee` (`13` `PASS` checks incl. exact PG 17 deparsed Q-B expression, dependency on both helpers, D1/D3/D4 hashes, other 3 tables, Package C, triggers/Realtime + snapshot JSON; validated in disposable PG 17 only).

---

## 14. Outstanding Findings & Required Conditions

| Severity | Item | Disposition |
|---|---|---|
| **Condition 1 (HIGH operational prereq)** | `origin/main` (`3abd3c62`) & `origin/rc` (`78499847`) emit `'default-artist-uuid'` / `orElse: () => 1`; legacy non-admin artists fail Q-B `INSERT` (`42501`), admins store corrupt `'default-artist-uuid'`. | **Promote `origin/nightly` (`>= a1ebf164`) → `rc` → `main` & verify rollout BEFORE executing D2.** |
| **Condition 2 (Operator ack)** | `2` existing prod quotes (`1` active, `1` soft-deleted) belong to `su` in an org with `0` active `admin`/`artist` users; become `service_role`-only under Q-B. | **Confirm intended per Q-B prior to execution.** |
| **Medium (deferred — Package F)** | Missing FK `quotes.artist_id → public.users(id)` and single-column `quotes_client_id_fkey`; admins could insert arbitrary `artist_id` / cross-org `client_id`. Also migrate `artist_id` `text → uuid` and drop `::text` cast (Mig 47 parity). | **Package F** |
| **Low (unrelated UI bug)** | `quote_form_page.dart:164-170` `_loadClient` is an empty stub on edit (clears `client_id` to `null` if saved without re-selecting client). | Separate Flutter PR |
| **Low (perf / comment)** | `quotes_pkey` is sole index; D2 header lines 4–5 retain `PROPOSED`/`NOT AUTHORIZED`. | Deferred / cosmetic |

---

## 15. Readiness Verdict

**`READY WITH CONDITIONS`**

D2 SQL, Q-B semantics, schema compatibility, disposable PG 17 validation (`39/39`), and preflight/postflight scripts are complete and verified with zero Critical/High SQL defects — **but execution MUST wait for Conditions 1 & 2 above** (promoting `origin/nightly → rc → main` to eliminate `'default-artist-uuid'`, and operator acknowledgement that the `2` `su`-owned quotes become `service_role`-only).

---

## 16. Explicit Non-Execution Statement

**Package D2 (`D2-quotes-rls.sql`) was NOT executed against production (`nmrnbwnyivxktbjukspu`) or staging (`lciosyezfsmbyyxhbonn`).** `PACKAGE-D2-preflight-readonly.sql` and `PACKAGE-D2-postflight-readonly.sql` were NOT executed against production. Zero grants, RLS flags, policies, triggers, functions, Realtime publications, business rows, Edge Functions, Cloudflare/R2/Vercel/DNS/secret settings, or Git branches were modified. **STOP and wait for Conditions 1–2 and separate explicit production execution authorization.**
