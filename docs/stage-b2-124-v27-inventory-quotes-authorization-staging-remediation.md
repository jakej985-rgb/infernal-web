# Stage B2.124 (V-27) — Inventory & Quotes Authorization Design and Staging Remediation (B2.20Y)

**Date:** 2026-12-27 (UTC)  
**Verdict:** **PASS** — Approved **I-B** (`inventory`), **Q-B** (`quotes`), and **UUID** ID strategy are implemented and verified on staging (`lciosyezfsmbyyxhbonn`) only. Live PostgREST, composite-FK, hard-DELETE, CHECK-constraint, Realtime isolation, and tenant regression checks passed **`75/75`**. Application fallback identities (`'default-artist-uuid'`, `orElse: () => 1`) are removed, Inventory write controls are gated to shop admins, `flutter analyze` reported **`No issues found!`**, full `flutter test` passed **`277/277`**, and `m3tal-review` approved **`A` (100/100 Security/Bug Gate, 99/100 Overall)**. **Zero production changes occurred.**

---

## 1. Executive Summary

- **Staging database (`lciosyezfsmbyyxhbonn`):** Forward-only migrations **`46_inventory_schema_and_rls.sql`** and **`47_quotes_schema_and_rls.sql`** applied cleanly via Supabase CLI (`36 → 38` remote migrations; subsequent `--dry-run` reports `upToDate: true`).
- **Authorization & integrity verified live (`75/75 PASS`):** `anon` and platform `su` excluded on both tables; Inventory **I-B** (`admin` + `artist` `SELECT`, `admin`-only `INSERT`/`UPDATE`/soft-delete); Quotes **Q-B** (`admin` org-wide RW, `artist` own-quote RW with same-org non-owner denial proved in both Shop A & Shop B); composite FKs reject cross-org `client_id`, cross-org `artist_id`, and `su` `artist_id` (`23503`); hard `DELETE` denied (`42501`); `'default-artist-uuid'` rejected (`22P02`); CHECK constraints enforced (`23514`); Realtime WAL isolation verified with clean `phx_leave`.
- **Flutter fixes & tests:** Removed `'default-artist-uuid'` and `orElse: () => 1`, added strict fail-closed UUID/org validation in `QuoteService`, required auth in `QuoteFormPage`, gated `InventoryHubPage` write UI with `RolePermissions.isShopAdmin`, and added 9 focused tests (`6` unit + `3` widget).
- **Baseline restored:** Staging tables returned to exact pre-test counts (`inventory=0`, `quotes=0`, `clients_total=3`, `clients_active=0`, `media_total=2`, `docs_active=0`, `id_scans_active=0`, `staging-shop-a:122616/0, staging-shop-b:6030/0`). Staging Cloudflare Worker remains dark (`HTTP 404`, `error code: 1042`).
- **Production (`nmrnbwnyivxktbjukspu`):** Strictly untouched. An **unexecuted** phased containment plan is documented in Section 12, explicitly marked `PROPOSED ONLY — NOT EXECUTED` / `NOT AUTHORIZED — DO NOT EXECUTE`.

---

## 2. Baseline Workspace, Branch & Identities

- **Feature worktree:** `/home/m3tal/apps/infernal-web-private-docs`
  - **Branch:** `fix/b2-inventory-quotes-rls-staging` (branched off `origin/nightly` @ `a52397b7a783c935edc488df726cfbea534ca13a`, tag `v1.0.18-nightly.8`)
  - **Pre-existing local files preserved untouched:** `deno.lock`, `docs/stage-b2-117..123.md`, `M docs/stage-b2-final-readiness-report.md`
- **Untouched worktrees:**
  - `/home/m3tal/apps/infernal-web` — `main` @ `449b5c37555bf7eb41d38926b73fd059d26fb90e`
  - `/home/m3tal/apps/infernal-web-checkpoint` — `checkpoint/phase1-5-media-storage` @ `f592badf497b135b7b7fd68d2b94b767c3809472`
- **Supabase projects:**
  - **Staging (target):** `infernal-web-preview` / `lciosyezfsmbyyxhbonn` (`us-east-2`, `ACTIVE_HEALTHY`, Postgres `17.12.0.010`)
  - **Production (strictly off-limits):** `Ink N Steel` / `nmrnbwnyivxktbjukspu` (`us-east-2`, `ACTIVE_HEALTHY`, Postgres `17.12.0.002`)
- **Review tool:** `/home/m3tal/apps/m3tal-review/m3tal-review` (`c1ab62b82b87d7f767d7760543d280819f08d663`, v1.1.0)

---

## 3. Approved Decisions & Canonical Identity Mapping

| Area | Approved Model | Effective Enforcement |
|---|---|---|
| **Inventory** | **I-B** | Shop members (`admin`, `artist`) `SELECT`; shop `admin` only `INSERT`/`UPDATE` (incl. soft-delete); **no direct hard `DELETE`**; `su` excluded |
| **Quotes** | **Q-B** | Shop `admin` full org `SELECT`/`INSERT`/`UPDATE` (incl. soft-delete); `artist` own quotes only (`artist_id = (SELECT auth.uid())`) within org; **no direct hard `DELETE`**; `su` excluded |
| **Identifiers** | **UUID** | UUID PKs and `client_id` / `artist_id` UUID FKs matching staging `clients.id` & `users.id` (`organizations.id` remains `text`) |

- **Canonical artist identity verified:** `auth.uid() = public.users.id (uuid PK) → public.users.org_id → quotes.(org_id, artist_id)`. Verified **`6/6`** staging `public.users` rows match `auth.users.id` with zero empty `org_id` rows; platform `su` rows keep `org_id = NULL` (allowed by `UNIQUE (org_id, id)` because SQL NULLs are distinct, and disallowed as `quotes.artist_id` because `quotes.org_id` is `NOT NULL`).
- **Existing staging auth helpers verified:** `current_org_id`, `is_org_admin`, `is_platform_admin`, `current_shop_org_id`, `current_shop_admin_org_id`, `is_shop_member`, `is_shop_admin`, `is_shop_privileged` all run `SECURITY DEFINER`, owned by `postgres`, `search_path=public, pg_temp`, executable only by `authenticated`, `postgres`, and `service_role`.

---

## 4. Migrations Applied to Staging Only (`lciosyezfsmbyyxhbonn`)

| Migration | SHA-256 | Summary |
|---|---|---|
| [46_inventory_schema_and_rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/supabase/migrations/46_inventory_schema_and_rls.sql) | `e01d7d956d5635690a2a45368227aaff50f953855d641c3de8292b85e0bcad0c` | 12-col `public.inventory` (UUID PK), `org_id` FK (`ON DELETE CASCADE`), non-empty/non-negative CHECKs, `inventory_org_active_idx`, grants `SELECT,INSERT,UPDATE` to `authenticated` (`ALL` to `service_role`, zero `PUBLIC`/`anon`/`DELETE`/`TRUNCATE`), I-B RLS (`shop_members_select_inventory`, `shop_admins_insert_inventory`, `shop_admins_update_inventory` w/ `USING`+`WITH CHECK`), `supabase_realtime` membership. |
| [47_quotes_schema_and_rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/supabase/migrations/47_quotes_schema_and_rls.sql) | `e3eb95fd3e1af331fd9487e1c5103e386580b79729a0735a82c00aa598a86d6e` | Non-destructive `users_org_id_id_unique UNIQUE (org_id, id)` on `public.users`; 26-col `public.quotes` (UUID `id`, `client_id`, `artist_id`; no `updated_at`), composite FKs `quotes_org_client_fkey` & `quotes_org_artist_fkey` (`ON DELETE RESTRICT`), dimension/complexity(`1..5`)/hours/price/confidence(`0..1`)/similar-jobs CHECKs, 3 partial/composite indexes, grants `SELECT,INSERT,UPDATE` to `authenticated` (`ALL` to `service_role`, zero `PUBLIC`/`anon`/`DELETE`/`TRUNCATE`), Q-B RLS (`quotes_{select,insert,update}_admin_or_own_artist`), `supabase_realtime` membership. |

- **Post-migration CLI check:** `supabase db push --project-ref lciosyezfsmbyyxhbonn --dry-run` → `{"upToDate":true,"dryRun":true,"migrations":[],"seeds":[],"roles":[]}` (`migration_count=38`).
- **Staging-only rollback SQL** (if ever needed on staging — **do not run on prod with real data**):
  ```sql
  -- STAGING ONLY (destructive if rows exist)
  ALTER PUBLICATION supabase_realtime DROP TABLE public.quotes, public.inventory;
  DROP TABLE IF EXISTS public.quotes, public.inventory;
  ALTER TABLE public.users DROP CONSTRAINT IF EXISTS users_org_id_id_unique;
  ```

---

## 5. Application Changes

- [quote_service.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/core/services/quote_service.dart):
  - Removed `'default-artist-uuid'` fallback and the `_mapRowToDomain` `artist_id` fallback to `1`.
  - Added `authUserIdProvider` optional constructor injection (preserving `QuoteService(ref)` compatibility and `quote_service.g.dart` hash).
  - Added `_requireUuid(...)` and `resolveCreateIdentity(quote, {String? artistUuid})` failing closed on empty/`'tester'` `org_id`, unmapped `artistId > 0`, missing auth user UUID when `artistId == 0`, unmapped `clientId`, or malformed/non-UUID identifiers (incl. `'default-artist-uuid'`).
  - Made `updateQuote` fail closed if `quote.clientId != null` lacks a valid UUID mapping instead of silently nulling `client_id`.
- [quote_form_page.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/quotes/presentation/quote_form_page.dart):
  - Replaced `orElse: () => 1` / `?? 1` with fail-closed `if (user == null) throw StateError('You must be signed in to save a quote.');`.
  - Passes `artistId: widget.quoteId == null ? 0 : user.id` so creates always bind to the authenticated Supabase `auth.uid()` UUID while updates keep existing behavior (never sending `artist_id`/`org_id`).
- [inventory_hub_page.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/inventory/presentation/inventory_hub_page.dart):
  - Gates the `+` `FloatingActionButton`, card edit `onTap`, and long-press delete `onLongPress` on `RolePermissions.isShopAdmin(authUser)` (UX defense-in-depth alongside server I-B RLS).
  - Note: `InventoryFormPage` has no direct GoRouter route (reachable only from `InventoryHubPage`).
- **Fallback literal sweep:** `grep -rn "default-artist-uuid\|orElse: () => 1" app/lib/` returned **`ZERO_FALLBACK_LITERALS_IN_LIB`**.

---

## 6. Live Staging Verification (`75/75 PASS`)

Executed with short-lived in-memory magiclink JWTs verified against `sub` and `role=authenticated` for all 5 staging accounts (`staging-shop-admin-a`, `staging-shop-artist-a`, `staging-shop-admin-b`, `staging-shop-artist-b`, `staging-platform-admin`), plus `anon`. Zero credentials or JWTs printed or persisted; zero `clients` rows mutated (reused existing soft-deleted Shop A fixture `8555faba-d0cc-4714-9e8f-360dfa2491d0`, avoiding `on_client_changes_trigger` `pg_net` webhooks).

- **Inventory I-B (`INV-01`–`INV-22`, `24/24 PASS`):**
  - `anon` `SELECT`/`INSERT`/hard `DELETE` denied (`401`/`42501`).
  - Shop A `admin` `INSERT`/`SELECT`/`UPDATE`/soft-delete succeeded (`201`/`200`).
  - Shop A `artist` `SELECT` allowed (`200`, 1 row); `INSERT` denied (`403`/`42501`); `UPDATE`/soft-delete affected `0` rows (`200`).
  - Platform `su` `SELECT`/`UPDATE` returned `0` rows; `INSERT` denied (`403`/`42501`).
  - Shop B `admin` and `artist` cross-org `SELECT`/`UPDATE`/soft-delete returned `0` rows.
  - Tampered `org_id` on `INSERT` and `UPDATE` denied (`403`/`42501`).
  - Authenticated hard `DELETE` denied (`403`/`42501`).
  - Negative stock & blank name rejected (`400`/`23514`); non-UUID `id` rejected (`400`/`22P02`).
- **Quotes Q-B (`QUO-01`–`QUO-31`, `33/33 PASS`):**
  - `anon` `SELECT`/`INSERT`/hard `DELETE` denied (`401`/`42501`).
  - Artist A `INSERT` (with valid same-org client FK)/`SELECT`/`UPDATE`/soft-delete own quote succeeded.
  - Admin A `INSERT` own quote and `SELECT`/`UPDATE` Artist A's quote succeeded; Admin A soft-delete own quote succeeded.
  - **Same-org non-owner denial** *(note: staging Shop A has 1 artist account, so Admin A's quote proves non-owner isolation inside Shop A; Admin B vs Artist B proves it in Shop B)*: Artist A cannot `SELECT`/`UPDATE`/soft-delete Admin A's quote (`0` rows); Artist B cannot `SELECT` Admin B's quote (`0` rows).
  - Artist A `INSERT` with `artist_id=Admin A`, `UPDATE` reassigning `artist_id`, and `UPDATE` reassigning `org_id` all denied (`403`/`42501`).
  - Shop B `admin` & `artist` cross-org `SELECT`/`UPDATE` on Shop A quotes returned `0` rows.
  - Platform `su` `SELECT` returned `0` rows; `INSERT` denied (`403`/`42501`).
  - Composite FKs rejected cross-org `client_id` (`409`/`23503`), cross-org `artist_id` (`409`/`23503`), and `su` `artist_id` (`409`/`23503`).
  - `'default-artist-uuid'` rejected (`400`/`22P02`).
  - Hard `DELETE` denied for artist, admin (`403`/`42501`), and `anon` (`401`/`42501`).
  - Complexity `> 5`, `hours_high < hours_low`, and `confidence_score > 1` CHECKs rejected (`400`/`23514`).
- **Existing tenant regressions (`REG-*`, `3/3 PASS`):** `clients` (`A=3, B=0`), `appointments` (`A=0, B=0`), `settings` (`A=1, B=1`), all rows strictly matching caller `org_id`.
- **Realtime isolation (`RT-01`–`RT-09`, `15/15 PASS`):**
  - Shop A `admin`: `3` events (inventory + Artist A quote + Admin A quote).
  - Shop A `artist`: `2` events (inventory + own quote; **0** Admin A quote).
  - Shop B `admin`, Shop B `artist`, platform `su`: **`0`** frames received.
  - `anon`: received **redacted unauthorized envelopes only** (`{"table":"inventory","type":"INSERT","record":{},"columns":[],"errors":["Error 401: Unauthorized"],"schema":"public","commit_timestamp":null}` — zero row IDs or data; raw probe verified).
  - All 6 sockets × 2 channels returned `phx_leave` `status: "ok"`.

---

## 7. Automated Flutter Checks & `m3tal-review`

- **New tests added (formatted with `dart format`):**
  - [quote_service_identity_test.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/test/shared/core/services/quote_service_identity_test.dart) (`6` tests): empty/`'tester'` org, unmapped `artistId > 0`, null auth user on `artistId == 0`, `'default-artist-uuid'` / non-UUID override, unmapped/non-UUID `clientId`, valid auth/mapper/override resolution.
  - [inventory_hub_role_test.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/test/features/inventory/inventory_hub_role_test.dart) (`3` widget tests): shop `admin` sees FAB + edit + delete dialog; `artist` read-only without FAB/edit/delete; platform `su` and `admin` w/ empty `orgId` read-only.
- **`flutter analyze`:** **`No issues found!`**
- **Full `flutter test`:** **`277 / 277 passed`** (`+9` vs. B2.20V baseline of `268`).
- **`m3tal-review pr-review --base=origin/nightly`:**
  - Verdict: **Approved**
  - Security/Bug Gate: **`A` (100/100)**
  - Overall (incl. Slop): **`A` (99/100)**
  - Critical: `0` · High: `0` · Medium: `0` · Low/Style: `1` (`code-slop` duplicate `if (quote.clientId != null)` lookup at `quote_service.dart:154`).

---

## 8. Post-Migration Staging Security Advisors

`get_advisors` on `lciosyezfsmbyyxhbonn` remained **identical** to the B2.20X pre-migration baseline (zero new warnings introduced):
- `INFO` (`4`): `rls_enabled_no_policy` on service-role-only tables (`broker_audit_logs`, `email_delivery_claims`, `integration_delete_events`, `oauth_state_nonces`).
- `WARN` (`1`): `extension_in_public` (`pg_net` — pre-existing accepted staging limitation).
- `WARN` (`16`): `authenticated_security_definer_function_executable` (unchanged; Migrations 46–47 added zero functions).
- `WARN` (`1`): `auth_leaked_password_protection` (staging Auth config).

---

## 9. Staging Baseline Restoration & Dark-Worker Check

- `public.inventory`: **`0`** rows (`2` test rows deleted in `finally`).
- `public.quotes`: **`0`** rows (`5` test rows deleted in `finally`).
- `public.clients`: **`3`** total / **`0`** active (unchanged).
- `public.media_objects`: **`2`** total; `client_documents` active: **`0`**; `client_id_scans` active: **`0`**.
- `organization_storage_usage`: `staging-shop-a:122616/0, staging-shop-b:6030/0`.
- `schema_migrations`: **`38`**.
- Cloudflare staging Worker (`https://infernal-r2-signing-broker-staging.jakej985.workers.dev/health`): **`HTTP 404`** / `error code: 1042` (dark).
- `/dev/shm/b220*`: **`NO_SHM_B220`** (clean).

---

## 10. Deferred & Pre-Existing Items (Out of Scope)

1. `inventory_form_page.dart:222`: `SUPPLIER (Optional)` validator still requires non-empty input.
2. Pre-existing `dart format` diffs in `quote_details_page.dart`, `quote_form_page.dart`, `inventory_service.dart`, `quote_service.dart` (intentionally not reformatted wholesale).
3. `quote_service.dart:154`: 1 `LOW` `code-slop` duplicate block note from `m3tal-review` (`if (quote.clientId != null)` helper extraction optional in a follow-up).
4. `stats_repository.dart:45`: stale comment claiming `"Quotes is fully deprecated/stubbed"`.
5. Supabase Realtime `anon` subscription envelope: `postgres_changes` emits `{record: {}, columns: [], errors: ["Error 401: Unauthorized"], commit_timestamp: null}` (zero row data/IDs leaked, though it signals event occurrence). Consider switching sensitive feeds to private Realtime Broadcast / RLS-gated channels in a future hardening pass if event-timing metadata needs suppression.

---

## 11. Secret Scan & Git Status

- Secret scan of modified/new files: clean (zero secrets/JWTs/API keys embedded).
- Modified tracked files: `quote_service.dart`, `quote_form_page.dart`, `inventory_hub_page.dart`, `docs/stage-b2-final-readiness-report.md`.
- New untracked files from B2.20Y: `supabase/migrations/46_inventory_schema_and_rls.sql`, `supabase/migrations/47_quotes_schema_and_rls.sql`, `app/test/shared/core/services/quote_service_identity_test.dart`, `app/test/features/inventory/inventory_hub_role_test.dart`, `docs/stage-b2-124-v27-inventory-quotes-authorization-staging-remediation.md`.
- Zero commits, pushes, PRs, merges, `rc`/`main` promotions, or deployments performed.

---

## 12. Production Containment Plan

> **PROPOSED ONLY — NOT EXECUTED**  
> **NOT AUTHORIZED — DO NOT EXECUTE**

Production (`nmrnbwnyivxktbjukspu`) **cannot** run Migrations 46 or 47 verbatim because:
1. Production `inventory.id`, `quotes.id`, `quotes.client_id`, and `quotes.artist_id` are **`text`**, whereas staging Migrations 46–47 use **`uuid`** (matching staging `clients.id`/`users.id`).
2. Production lacks `current_shop_org_id()`, `is_shop_member()`, and `is_shop_admin()` (legacy helpers only, with `search_path=public` without `pg_temp`).
3. Production may contain live rows (none were read in B2.20X or B2.20Y), including potential non-UUID IDs, `'default-artist-uuid'`, or cross-org references.

### Phase P1 — Immediate Emergency Containment (Separate Operator Authorization Required)

*Reversible, zero type conversion, zero row deletion. Blocks `anon` exposure, `DELETE`/`TRUNCATE`/`TRIGGER`/`REFERENCES`, and unauthenticated Realtime leakage immediately.*

```sql
-- PROPOSED ONLY — NOT EXECUTED
-- NOT AUTHORIZED — DO NOT EXECUTE

BEGIN;

-- 1. Strip PUBLIC/anon entirely and strip DELETE/TRUNCATE/REFERENCES/TRIGGER from authenticated.
REVOKE ALL ON TABLE public.inventory, public.quotes FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.inventory, public.quotes TO authenticated;
GRANT ALL ON TABLE public.inventory, public.quotes TO service_role;

-- 2. Enable RLS immediately (fail-closed until Phase P2 policies are verified).
--    NOTE: Enabling RLS with 0 policies blocks all authenticated client reads/writes
--    on /inventory and /quotes until Phase P2 policies are applied in the same window.
ALTER TABLE public.inventory ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quotes ENABLE ROW LEVEL SECURITY;

-- 3. Optional immediate Realtime removal until RLS + policies are verified live.
--    ALTER PUBLICATION supabase_realtime DROP TABLE public.inventory, public.quotes;

COMMIT;
```

### Phase P2 — Hardened Auth Helpers + Text-Compatible RLS Policies (After Read-Only Data Audit)

*Prerequisite: Separate read-only authorization to inspect production `organizations`, `users`, `clients`, `inventory`, and `quotes` row counts, ID formats (`uuid` regex check), and orphan/cross-org counts, PLUS separate deployment of hardened `search_path=public, pg_temp` auth helpers from Migration 36 (`current_shop_org_id`, `is_shop_member`, `is_shop_admin`).*

```sql
-- PROPOSED ONLY — NOT EXECUTED
-- NOT AUTHORIZED — DO NOT EXECUTE
-- Assumes Migration 36 helpers (is_shop_member, is_shop_admin) exist on prod first.

BEGIN;

-- Inventory (I-B)
DROP POLICY IF EXISTS "shop_members_select_inventory" ON public.inventory;
CREATE POLICY "shop_members_select_inventory"
  ON public.inventory FOR SELECT TO authenticated
  USING (public.is_shop_member(org_id));

DROP POLICY IF EXISTS "shop_admins_insert_inventory" ON public.inventory;
CREATE POLICY "shop_admins_insert_inventory"
  ON public.inventory FOR INSERT TO authenticated
  WITH CHECK (public.is_shop_admin(org_id));

DROP POLICY IF EXISTS "shop_admins_update_inventory" ON public.inventory;
CREATE POLICY "shop_admins_update_inventory"
  ON public.inventory FOR UPDATE TO authenticated
  USING (public.is_shop_admin(org_id))
  WITH CHECK (public.is_shop_admin(org_id));

-- Quotes (Q-B, text-compatible interim comparison against auth.uid()::text)
DROP POLICY IF EXISTS "quotes_select_admin_or_own_artist" ON public.quotes;
CREATE POLICY "quotes_select_admin_or_own_artist"
  ON public.quotes FOR SELECT TO authenticated
  USING (
    public.is_shop_admin(org_id)
    OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid())::text)
  );

DROP POLICY IF EXISTS "quotes_insert_admin_or_own_artist" ON public.quotes;
CREATE POLICY "quotes_insert_admin_or_own_artist"
  ON public.quotes FOR INSERT TO authenticated
  WITH CHECK (
    public.is_shop_admin(org_id)
    OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid())::text)
  );

DROP POLICY IF EXISTS "quotes_update_admin_or_own_artist" ON public.quotes;
CREATE POLICY "quotes_update_admin_or_own_artist"
  ON public.quotes FOR UPDATE TO authenticated
  USING (
    public.is_shop_admin(org_id)
    OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid())::text)
  )
  WITH CHECK (
    public.is_shop_admin(org_id)
    OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid())::text)
  );

COMMIT;
```

### Phase P3 — `text` → `uuid` Schema Parity & Composite FKs (Planned Maintenance Window)

1. Audit & remediate any non-UUID rows (`'default-artist-uuid'`, legacy string IDs, cross-org `client_id` / `artist_id`) using a verified snapshot backup.
2. Convert `clients.id`, `users.id`, `inventory.id`, `quotes.id`, `quotes.client_id`, `quotes.artist_id` to `uuid` in dependency order (with full dry-run on a restored prod clone first).
3. Add `UNIQUE (org_id, id)` on `public.users` & `public.clients`, replace single-column `quotes_client_id_fkey` (`ON DELETE SET NULL`) with composite `quotes_org_client_fkey` & `quotes_org_artist_fkey` (`ON DELETE RESTRICT`), add CHECK constraints and indexes from Migrations 46–47, and drop `::text` casts from Q-B policies.
4. Roll out the updated Flutter client (`quote_service.dart`, `quote_form_page.dart`, `inventory_hub_page.dart`) via `nightly → rc → main`.

---

## 13. Explicit Safety Statement

- **Production Supabase (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified in B2.20Y (zero DDL, DML, policy, grant, Realtime, secret, Edge Function, Storage, or row reads).
- **Staging Supabase (`lciosyezfsmbyyxhbonn`):** Only authorized Migrations 46–47 applied + synthetic test rows created and fully cleaned up.
- **Cloudflare / R2 / Worker / Secrets / Vercel:** Zero mutations; staging Worker verified dark (`HTTP 404`, `error code: 1042`).
- **Git / deployments:** No commits, pushes, PRs, merges, `rc`/`main` promotions, or deployments occurred.
