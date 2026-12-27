# Stage B2.126 (V-29) — Production Security Containment Readiness Review (B2.21A)

**Date:** 2026-12-27 (UTC)  
**Verdict:** **READY WITH CONDITIONS** — Production metadata for `public.inventory` and `public.quotes` (and FK-parent metadata for `organizations`, `users`, and `clients`) is fully verified read-only with **zero business rows read** and **zero mutations**. **Phase C1 (immediate `anon` and excess-privilege containment)** is ready to execute upon operator authorization with zero schema breakage. **Phases C2 and C3 (RLS activation, hardened helpers, `text → uuid` alignment, composite FKs)** are blocked on explicit conditions: (1) a separately authorized aggregate-only data audit, (2) promoting the `nightly` client (`59eba988`) before enforcing Q-B RLS, and (3) separate maintenance-window authorization for dependency-ordered UUID conversion across `clients`, `users`, `appointments`, `communications`, `documents`, `inventory`, and `quotes`.

> **All SQL snippets in this document are:**  
> **PROPOSED ONLY — NOT EXECUTED**  
> **NOT AUTHORIZED — DO NOT EXECUTE**

---

## 1. Exact Baselines (Verified 2026-12-27 UTC)

### Git & Release Baseline
- **Feature worktree:** `/home/m3tal/apps/infernal-web-private-docs`
- **Local branch / HEAD:** `fix/b2-inventory-quotes-rls-staging` @ `21003a76ba54040d4faa8d0ebf91823beed711da`
- **`origin/nightly`:** `59eba988b16fe520ed31026d2c23a092f4e8ade5` (tag `v1.0.18-nightly.9`, PR #180 `MERGED` at `2026-12-27T02:05:36Z`, Vercel `dpl_AmXef42xaEBCJuSDLEwpSRbbA7M5` `READY`, B2.20Z smoke tests `14/14 PASS`)
- **`origin/rc`:** `784998470ae17a581b5cd13801d3c454260586e0` (does **NOT** contain PR #180; still has `'default-artist-uuid'` and un-gated Inventory UI)
- **`origin/main`:** `3abd3c6254a995fc341bd593d69e990d347ce19c` (does **NOT** contain PR #180; still has `'default-artist-uuid'`, `orElse: () => 1`, and un-gated Inventory UI)
- **Pre-existing local status preserved untouched:** `M docs/stage-b2-final-readiness-report.md`, `?? deno.lock`, `?? docs/stage-b2-117..123.md`, `?? docs/stage-b2-125-v28-inventory-quotes-nightly-integration.md`.

### Supabase Project Identities
- **Staging:** `infernal-web-preview` / `lciosyezfsmbyyxhbonn` (`us-east-2`, `ACTIVE_HEALTHY`, Postgres `17.12.0.010`, migrations through `47`)
- **Production (read-only metadata ONLY):** `Ink N Steel` / `nmrnbwnyivxktbjukspu` (`us-east-2`, `ACTIVE_HEALTHY`, Postgres `17.12.0.002`, latest recorded migration version **`32`** `platform_shop_db_stats_single_scan`)

---

## 2. Production Metadata Baseline (Zero Business Rows Read)

Inspected strictly via `pg_class`, `pg_namespace`, `information_schema.columns`, `pg_constraint`, `pg_indexes`, `information_schema.triggers`, `pg_policies`, `information_schema.table_privileges`, `information_schema.column_privileges`, `pg_publication_tables`, `pg_proc`, `supabase_migrations.schema_migrations`, `current_setting('pgrst.db_schemas', true)`, and `get_advisors` (`type=security`).

- **Schema exposure:** `pgrst.db_schemas = NULL` (default PostgREST exposes `public`).
- **Table states:**
  | Table | Owner | RLS Enabled | RLS Forced | In `supabase_realtime` | Key Column Types |
  |---|---|---|---|---|---|
  | `public.inventory` | `postgres` | **`false`** | `false` | **`true`** | `id text`, `org_id text` (12 cols total) |
  | `public.quotes` | `postgres` | **`false`** | `false` | **`true`** | `id text`, `org_id text`, `client_id text NULL`, `artist_id text` (26 cols, no `updated_at`) |
  | `public.clients` | `postgres` | **`false`** *(adjacent finding)* | `false` | `true` | `id text`, `org_id text` |
  | `public.users` | `postgres` | `true` | `false` | `true` | `id text`, `org_id text NULL` |
  | `public.organizations` | `postgres` | `true` | `false` | `true` | `id text` |
- **Policies / Triggers / Secondary Indexes on `inventory` & `quotes`:** **0 policies**, **0 triggers**, **PK-only indexes** (`inventory_pkey`, `quotes_pkey`).
- **Constraints:**
  - `inventory`: `inventory_pkey (id)`, `inventory_org_id_fkey (org_id) → organizations(id) ON DELETE CASCADE`. Zero CHECK constraints.
  - `quotes`: `quotes_pkey (id)`, `quotes_org_id_fkey (org_id) → organizations(id) ON DELETE CASCADE`, single-col `quotes_client_id_fkey (client_id) → clients(id) ON DELETE SET NULL` (**does NOT prevent cross-org `client_id`**). **No FK on `artist_id`.** Zero CHECK constraints.
  - `clients`: `clients_pkey (id)`, `clients_org_id_fkey (org_id) → organizations(id) ON DELETE CASCADE`. **Missing `UNIQUE (org_id, id)`.**
  - `users`: `users_pkey (id)`, `users_org_id_fkey (org_id) → organizations(id) ON DELETE SET NULL`. **Missing `UNIQUE (org_id, id)`.**
- **Incoming foreign keys (dependency discovery):**
  - Referencing `inventory` or `quotes`: **none**.
  - Referencing `public.clients(id)`: **4 tables** — `appointments_client_id_fkey` (`ON DELETE CASCADE`), `communications_client_id_fkey` (`ON DELETE CASCADE`), `documents_client_id_fkey` (`ON DELETE CASCADE`), `quotes_client_id_fkey` (`ON DELETE SET NULL`).
- **Table privileges (identical on `inventory` and `quotes`):**
  - `anon`: `DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE` (`grantable=false`)
  - `authenticated`: `DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE` (`grantable=false`)
  - `service_role`: `DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE` (`grantable=false`)
  - `postgres`: all 7 (`grantable=true`)
- **Column privileges:** **`608` total rows** across all 4 grantees (`192` on `inventory`: `48 × 4`; `416` on `quotes`: `104 × 4`; **`456`** non-`postgres` rows matching B2.20X). Every role holds `INSERT, REFERENCES, SELECT, UPDATE` on every column.
- **Auth helper functions present on production:**
  | Function | Owner | `SECURITY DEFINER` | `search_path` | `public_exec` | `executable_by` | Semantic Difference vs. Migration 36 |
  |---|---|---|---|---|---|---|
  | `current_org_id()` | `postgres` | `true` | `public` *(no `pg_temp`)* | **`true`** | `anon,authenticated,postgres,service_role` | Does not check non-empty `org_id` or exclude `'su'` |
  | `is_org_admin()` | `postgres` | `true` | `public` *(no `pg_temp`)* | **`true`** | `anon,authenticated,postgres,service_role` | **Checks `lower(role) IN ('su', 'admin', 'owner')`** — grants platform `su` & `'owner'`! |
  | `is_platform_admin()` | `postgres` | `true` | `public` *(no `pg_temp`)* | **`true`** | `anon,authenticated,postgres,service_role` | `lower(role) = 'su'` |
  | `current_shop_org_id()` / `current_shop_admin_org_id()` / `is_shop_member(text)` / `is_shop_admin(text)` / `is_shop_privileged(text)` | — | — | — | — | — | **ABSENT on production** |
- **Production `get_advisors` (`type=security`, `2026-12-27T02:41:27Z`):**
  - `ERROR` `rls_disabled_in_public` (**`7` tables**): `inventory`, `quotes`, **plus adjacent out-of-scope tables `clients`, `appointments`, `integration_settings`, `documents`, `communications`**.
  - `WARN` `function_search_path_mutable` (`4` functions): `on_communication_created`, `on_appointment_changes`, `on_client_changes`, `function_base_url`.
  - `WARN` `extension_in_public` (`1`): `pg_net`.
  - `WARN` `anon_security_definer_function_executable` (`7`): `current_org_id`, `guard_crash_report_update`, `is_org_admin`, `is_platform_admin`, `on_appointment_changes`, `on_client_changes`, `on_communication_created`.
  - `WARN` `authenticated_security_definer_function_executable` (`9`): above 7 + `platform_shop_db_stats`, `platform_update_shop_user`.
  - `WARN` `auth_leaked_password_protection` (`1`): Auth leaked-password protection disabled.

---

## 3. Confirmed Security Exposure

1. **CRITICAL — Unauthenticated full table access (`inventory`, `quotes`):** `public` is exposed via PostgREST (`pgrst.db_schemas = NULL`), RLS is disabled, and `anon` holds all 7 table privileges (incl. `SELECT`, `INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`) plus all column privileges.
2. **CRITICAL — Cross-tenant & cross-role authenticated access (`inventory`, `quotes`):** Any authenticated user (any org, artist, or `su`) can read, modify, delete, or truncate any organization's inventory and quotes, bypassing client-side `.eq('org_id', ...)`.
3. **CRITICAL — Unfiltered Realtime broadcasts:** Both tables are members of `supabase_realtime` with RLS disabled.
4. **HIGH — Missing relational tenant integrity:** Single-column `quotes_client_id_fkey` allows referencing another org's client; `quotes.artist_id` has zero FK validation; no non-negative/bounds CHECK constraints exist.
5. **HIGH — Helper mismatch:** Legacy `is_org_admin()` permits `'su'` and `'owner'`, lacks `pg_temp`, and is executable by `PUBLIC`/`anon`.
6. **URGENT ADJACENT FINDING (out of B2.21A scope — separate authorization required):** Production `get_advisors` confirmed **5 additional tables** have `rls_disabled_in_public`: `public.clients`, `public.appointments`, `public.integration_settings`, `public.documents`, and `public.communications`. Do not fold those into the `inventory`/`quotes` execution window; authorize containment separately with priority on `integration_settings`, `documents`, and `clients`.

---

## 4. Production vs. Staging Migrations 46 & 47 Comparison

| Dimension | Production (`nmrnbwnyivxktbjukspu`) | Staging Migrations 46 & 47 (`lciosyezfsmbyyxhbonn`) | Direct Apply Safe? |
|---|---|---|---|
| `inventory.id`, `quotes.id` | `text` | `uuid` (`DEFAULT gen_random_uuid()`) | **NO** — `CREATE TABLE IF NOT EXISTS` would silently skip; existing `text` cols stay unaligned |
| `quotes.client_id`, `quotes.artist_id` | `text` | `uuid` | **NO** — FK creation fails against `text` parent PKs |
| `clients.id`, `users.id` | `text` | `uuid` | **NO** — composite FKs require matching types + `UNIQUE (org_id, id)` |
| `clients(org_id, id)` unique | Missing | Present | **NO** — must add after verifying non-null/unique |
| `users(org_id, id)` unique | Missing | Present (`users_org_id_id_unique`) | **NO** — add in Phase C3 |
| `quotes` FKs | Single-col `client_id` (`SET NULL`); none on `artist_id` | Composite `(org_id, client_id)` & `(org_id, artist_id)` (`RESTRICT`) | **NO** — requires orphan/cross-org cleanup & UUID conversion |
| Auth helpers | Legacy only (`is_org_admin` includes `'su'`/`'owner'`, no `pg_temp`, `anon` exec) | Hardened Migration 36 helpers (`admin`/`artist` only, `pg_temp`, no `anon` exec) | **NO** — Migration 36 helpers must be deployed first (they already cast `u.id::text = (SELECT auth.uid())::text`!) |
| Existing `'owner'` roles / malformed IDs / `'default-artist-uuid'` | **UNKNOWN** (rows not inspected) | Clean (`6/6` UUID `users.id = auth.users.id`) | **NO** — requires aggregate-only audit first |
| Grants | All 7 to `anon`, `authenticated`, `service_role`, `postgres` | `SELECT, INSERT, UPDATE` to `authenticated`; `ALL` to `service_role` | **YES** (Phase C1) |
| RLS & policies | `false` / `0` policies | `true` / `3` I-B + `3` Q-B policies | **ONLY after helpers + audit + app rollout** (Phase C2) |
| Indexes & CHECKs | PK-only / `0` CHECKs | 4 indexes / 9 CHECKs | Add in C2/C3 (`NOT VALID` → `VALIDATE`) |
| `supabase_realtime` | Member (`rls=false`) | Member (`rls=true`) | Keep only with verified RLS or drop temporarily in C1 |
| App client | `main` (`3abd3c62`) sends `'default-artist-uuid'`, `orElse: () => 1`, no Inventory UI gating | `nightly` (`59eba988`) fails closed, no fallbacks, admin-gated Inventory | **NO** — deploy `nightly` before C2 Q-B RLS |

---

## 5. Proposed Safe Containment & Alignment Sequence

> **PROPOSED ONLY — NOT EXECUTED**  
> **NOT AUTHORIZED — DO NOT EXECUTE**

### Phase C0 — Pre-Change Metadata Snapshot & Aggregate-Only Data Audit (Separate Read-Only Auth)
1. Save exact pre-change outputs of the metadata queries in Section 10 as rollback evidence.
2. Under **separate read-only aggregate authorization** (zero row values returned!), run counts only:
   ```sql
   -- PROPOSED ONLY — NOT EXECUTED (REQUIRES SEPARATE AGGREGATE READ AUTH)
   SELECT
     (SELECT count(*) FROM public.inventory) AS inv_rows,
     (SELECT count(*) FROM public.inventory WHERE id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') AS inv_non_uuid_id,
     (SELECT count(*) FROM public.inventory WHERE btrim(org_id) = '' OR stock_quantity < 0 OR minimum_quantity < 0 OR btrim(name) = '') AS inv_check_violations,
     (SELECT count(*) FROM public.quotes) AS quo_rows,
     (SELECT count(*) FROM public.quotes WHERE id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') AS quo_non_uuid_id,
     (SELECT count(*) FROM public.quotes WHERE artist_id = 'default-artist-uuid') AS quo_default_artist,
     (SELECT count(*) FROM public.quotes WHERE artist_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') AS quo_non_uuid_artist,
     (SELECT count(*) FROM public.quotes WHERE client_id IS NOT NULL AND client_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') AS quo_non_uuid_client,
     (SELECT count(*) FROM public.quotes q LEFT JOIN public.clients c ON c.id = q.client_id WHERE q.client_id IS NOT NULL AND (c.id IS NULL OR c.org_id <> q.org_id)) AS quo_bad_client_fk,
     (SELECT count(*) FROM public.quotes q LEFT JOIN public.users u ON u.id = q.artist_id WHERE u.id IS NULL OR u.org_id IS DISTINCT FROM q.org_id) AS quo_bad_artist_fk,
     (SELECT count(*) FROM public.users WHERE lower(btrim(role)) = 'owner' AND is_deleted = false) AS active_owner_roles,
     (SELECT count(*) FROM public.users u LEFT JOIN auth.users au ON au.id::text = u.id WHERE au.id IS NULL) AS users_missing_auth_id,
     (SELECT count(*) FROM public.clients WHERE id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') AS clients_non_uuid_id,
     (SELECT count(*) FROM public.users WHERE id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') AS users_non_uuid_id;
   ```
   *(If `active_owner_roles > 0`, resolve whether `'owner'` maps to `'admin'` before deploying `is_shop_admin()`!)*

### Phase C1 — Immediate Exposure Containment (Smallest Safe First Change — Zero App Downtime)
Removes `anon` & `PUBLIC` completely and strips `DELETE`/`TRUNCATE`/`REFERENCES`/`TRIGGER` from `authenticated` (both table and column grants). Neither `inventory_service.dart` nor `quote_service.dart` uses `anon` or hard `DELETE`/`TRUNCATE`/`REFERENCES`/`TRIGGER`, so legitimate signed-in operations continue uninterrupted.

```sql
-- PROPOSED ONLY — NOT EXECUTED
-- NOT AUTHORIZED — DO NOT EXECUTE
BEGIN;

REVOKE ALL ON TABLE public.inventory, public.quotes FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.inventory, public.quotes TO authenticated;
GRANT ALL ON TABLE public.inventory, public.quotes TO service_role;

-- Optional: remove from Realtime temporarily if event-timing metadata suppression
-- is desired until Phase C2c RLS policies are verified live:
-- ALTER PUBLICATION supabase_realtime DROP TABLE public.inventory, public.quotes;

COMMIT;
```
- **Break-glass variant (only if active cross-tenant abuse is suspected before Phase C2b app rollout):** add `ALTER TABLE public.inventory ENABLE ROW LEVEL SECURITY; ALTER TABLE public.quotes ENABLE ROW LEVEL SECURITY;` with zero policies (fail-closed; temporarily blocks authenticated `/inventory` and `/quotes` until Phase C2c completes).

### Phase C2 — Helper Hardening, Client Rollout & Text-Compatible RLS Alignment
- **Step C2a — Deploy the 4 hardened Migration 36 helpers (text-ID compatible today!):**
  - `public.current_shop_org_id()`, `public.current_shop_admin_org_id()`, `public.is_shop_member(text)`, `public.is_shop_admin(text)` verbatim from [36_storage_routing_and_immutability.sql](file:///home/m3tal/apps/infernal-web-private-docs/supabase/migrations/36_storage_routing_and_immutability.sql#L23-L95) (`SET search_path = public, pg_temp`, `REVOKE ALL ... FROM PUBLIC, anon`, `GRANT EXECUTE ... TO authenticated, service_role`). Do **not** alter legacy `is_org_admin()` in the same step (check its existing callers first).
- **Step C2b — Promote & deploy updated Flutter client (`origin/nightly` `59eba988`, `v1.0.18-nightly.9` → `rc` → `main`):**
  - Removes `'default-artist-uuid'` and `orElse: () => 1`, binds `artist_id` to `auth.uid()`, gates Inventory write UI to shop admins.
  - **Must precede C2c** so active clients stop sending `'default-artist-uuid'`.
- **Step C2c — Single-transaction RLS + policy activation + safe `NOT VALID` CHECKs:**
  ```sql
  -- PROPOSED ONLY — NOT EXECUTED
  -- NOT AUTHORIZED — DO NOT EXECUTE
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

  -- Quotes (Q-B, interim text comparison against auth.uid()::text)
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

  ALTER TABLE public.inventory ENABLE ROW LEVEL SECURITY;
  ALTER TABLE public.quotes ENABLE ROW LEVEL SECURITY;

  -- Optional non-blocking CHECKs (only if C0 aggregate violations == 0; otherwise add NOT VALID and validate after cleanup)
  ALTER TABLE public.inventory
    ADD CONSTRAINT inventory_org_id_nonempty_check CHECK (btrim(org_id) <> '') NOT VALID,
    ADD CONSTRAINT inventory_name_nonempty_check CHECK (btrim(name) <> '') NOT VALID,
    ADD CONSTRAINT inventory_stock_nonnegative_check CHECK (stock_quantity >= 0) NOT VALID,
    ADD CONSTRAINT inventory_minimum_nonnegative_check CHECK (minimum_quantity >= 0) NOT VALID;

  ALTER TABLE public.quotes
    ADD CONSTRAINT quotes_org_id_nonempty_check CHECK (btrim(org_id) <> '') NOT VALID,
    ADD CONSTRAINT quotes_dimensions_nonnegative_check CHECK (width >= 0 AND height >= 0) NOT VALID,
    ADD CONSTRAINT quotes_complexity_bounds_check CHECK (
      coverage_level BETWEEN 1 AND 5 AND line_complexity BETWEEN 1 AND 5
      AND shading_complexity BETWEEN 1 AND 5 AND color_complexity BETWEEN 1 AND 5
      AND difficulty BETWEEN 1 AND 5
    ) NOT VALID,
    ADD CONSTRAINT quotes_hours_bounds_check CHECK (estimated_hours_low >= 0 AND estimated_hours_high >= estimated_hours_low) NOT VALID,
    ADD CONSTRAINT quotes_price_bounds_check CHECK (price_low >= 0 AND price_high >= price_low AND shop_minimum >= 0 AND recommended_deposit >= 0) NOT VALID,
    ADD CONSTRAINT quotes_confidence_bounds_check CHECK (confidence_score >= 0 AND confidence_score <= 1) NOT VALID,
    ADD CONSTRAINT quotes_similar_jobs_nonnegative_check CHECK (similar_jobs_count >= 0) NOT VALID;

  COMMIT;
  ```
- **Step C2d — Non-blocking indexes & constraint validation (outside transaction):**
  - `CREATE INDEX CONCURRENTLY` for `inventory_org_active_idx`, `quotes_org_active_created_idx`, `quotes_org_artist_active_idx`, `quotes_org_client_idx`.
  - `ALTER TABLE ... VALIDATE CONSTRAINT ...;` for each `NOT VALID` CHECK once C0 confirms zero violations (or after remediation).
  - Verify Realtime (or re-add `inventory`/`quotes` to `supabase_realtime` if dropped in C1).

### Phase C3 — Full `text → uuid` Schema Alignment & Composite FKs (Separate Maintenance Window — **IRREVERSIBLE WITHOUT BACKUP**)
1. Take a verified PITR/logical snapshot backup and rehearse the entire script on a **restored production clone**.
2. Remediate every non-zero anomaly found in Phase C0 (`'default-artist-uuid'`, non-UUID IDs, orphaned/cross-org `client_id` & `artist_id`, `users.id` ↔ `auth.users.id` mismatches). **Irreversible data transformations** — preserve original-to-new ID mapping table in restricted schema or backup archive.
3. Dependency-ordered conversion (short maintenance window, `SET lock_timeout = '5s';`):
   - Drop the 4 incoming FKs referencing `public.clients(id)`: `appointments_client_id_fkey`, `communications_client_id_fkey`, `documents_client_id_fkey`, `quotes_client_id_fkey`.
   - Drop & recreate `quotes` RLS policies (Postgres blocks `ALTER COLUMN artist_id TYPE uuid` while policy expressions reference `artist_id`).
   - Convert `clients.id`, `users.id`, `appointments.client_id`, `communications.client_id`, `documents.client_id`, `inventory.id`, `quotes.id`, `quotes.client_id`, `quotes.artist_id` using `USING col::uuid`.
   - Add `UNIQUE (org_id, id)` on `public.clients` and `public.users` (`users_org_id_id_unique`).
   - Recreate incoming FKs on `appointments`, `communications`, `documents` (preferring composite org-aware FKs if those tables are aligned simultaneously; otherwise original FK definitions until their dedicated migration).
   - Add composite `quotes_org_client_fkey` & `quotes_org_artist_fkey` (`ON DELETE RESTRICT`, `NOT VALID` → `VALIDATE CONSTRAINT`).
   - Recreate Q-B policies without `::text` (`artist_id = (SELECT auth.uid())`) matching Migration 47 verbatim.
4. **Phase C4 — Cleanup & legacy privilege review:** Confirm zero residual `'anon'`/`'PUBLIC'` grants, verify `supabase_migrations` parity/reconciliation plan, confirm `rls_disabled_in_public` no longer flags `inventory` or `quotes`.

---

## 6. Application & Realtime Compatibility Assessment

- **`origin/nightly` (`59eba988`, `v1.0.18-nightly.9`):**
  - `inventory_service.dart`: Uses `SELECT` (`.stream(primaryKey: ['id']).eq('org_id', resolvedOrgId)`), `INSERT`, `UPDATE`, and soft-delete `UPDATE {is_deleted: true}`. Zero hard `.delete()` calls; fully compatible with `SELECT, INSERT, UPDATE`-only grants and I-B RLS. *(Minor non-blocking gap: `addItem` lacks an empty/`'tester'` `org_id` client-side guard; RLS rejects it server-side.)*
  - `inventory_hub_page.dart`: Write controls (`+` FAB, edit tap, long-press delete) gated by `RolePermissions.isShopAdmin(authUser)` — matches I-B.
  - `quote_service.dart`: Removes `'default-artist-uuid'` and `1` fallbacks; `resolveCreateIdentity` & `resolveClientUuid` fail closed on empty/`'tester'` `org_id`, unmapped/non-UUID `clientId`, or missing/unmapped `artistId`; zero hard `.delete()` calls; compatible with Q-B RLS and UUID composite FKs.
  - `quote_form_page.dart`: Fails closed if unauthenticated; passes `artistId: widget.quoteId == null ? 0 : user.id` so creates bind to `auth.uid()`.
- **`origin/main` (`3abd3c62`) & `origin/rc` (`78499847`) — INCOMPATIBLE WITH PHASE C2c / C3:**
  - Both still contain `'default-artist-uuid'`, `orElse: () => 1`, and un-gated Inventory write UI (artists get 403/0-row failures on edit/delete, and any unmapped quote create fails Q-B RLS / UUID cast!).
  - **Deployment rule:** Phase C1 is safe against current `main`. Promote `nightly` (`59eba988`) → `rc` → `main` (and verify live production client rollout) **before** executing Phase C2c or C3.
- **Realtime compatibility:**
  - Both `inventory` and `quotes` are in `supabase_realtime`. Once RLS is enabled (C2c), Realtime filters `postgres_changes` per subscriber JWT — matching B2.20Y (`RT-01`–`RT-09`, `15/15 PASS`).
  - Note: Revoking `SELECT` from `anon` stops row/ID leakage, though Supabase Realtime emits redacted `401` metadata envelopes (`{record:{}, columns:[], errors:["Error 401: Unauthorized"]}`) to unauthenticated subscribers listening on published tables; dropping tables from `supabase_realtime` is optional if even event-timing metadata must be suppressed.

---

## 7. Rollback & Failure Analysis

> **Rule:** **NEVER disable RLS or re-grant `anon`/`PUBLIC`/`DELETE`/`TRUNCATE` as a routine rollback.** Doing so restores the confirmed CRITICAL exposure.

| Phase | Reversible? | Safe Rollback / Recovery Action | Prohibited Rollback |
|---|---|---|---|
| **C1 (Revoke `anon`/excess privs)** | Yes (grants only) | Restore `authenticated` `SELECT, INSERT, UPDATE` only if accidentally over-revoked; if Realtime dropped and needed, re-add **only after C2c RLS** | Re-granting `PUBLIC`, `anon`, `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER` |
| **C2a (Migration 36 helpers)** | Yes | Leave in place (zero effect on existing policies until referenced); drop only if unused | Weakening `search_path` or adding `'su'`/`'owner'` to `is_shop_admin` |
| **C2c (RLS + I-B/Q-B policies)** | Policy tweak yes; RLS disable **NO** | If legitimate admin/`'owner'` users are blocked: adjust policy predicate / backfill `'owner' → 'admin'` decision (or hotfix client to stop sending `'default-artist-uuid'`). Inspect policy evaluation using non-destructive read-only checks. | `ALTER TABLE ... DISABLE ROW LEVEL SECURITY;` (restores CRITICAL exposure!) |
| **C2c/C2d (`NOT VALID` CHECKs / indexes)** | Yes | `DROP CONSTRAINT` on newly added failing CHECK; `DROP INDEX CONCURRENTLY` if needed | Skipping data audit and forcing writes off |
| **C3 (`text → uuid` + composite FKs)** | **IRREVERSIBLE without backup** | Rehearse on clone first; abort transaction automatically on any cast/FK error inside `BEGIN ... COMMIT` before commit; post-commit recovery requires PITR/logical snapshot restore | Manual partial type reversion or dropping `UNIQUE (org_id, id)` silently |

---

## 8. Read-Only Verification SQL Package

Execute after Phases C1, C2c, and C3 (zero writes, zero business rows read):

```sql
-- V1: RLS state, forced state, Realtime membership
SELECT c.relname, c.relrowsecurity, c.relforcerowsecurity,
       EXISTS (SELECT 1 FROM pg_publication_tables pt WHERE pt.pubname='supabase_realtime' AND pt.schemaname='public' AND pt.tablename=c.relname) AS in_realtime
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relname IN ('inventory','quotes') ORDER BY 1;
-- Expected post-C2c: relrowsecurity=true, relforcerowsecurity=false (or true if opted in), in_realtime per C2d decision.

-- V2: Policy definitions & role targeting
SELECT tablename, policyname, roles, cmd, qual, with_check
FROM pg_policies WHERE schemaname='public' AND tablename IN ('inventory','quotes') ORDER BY 1,2;
-- Expected post-C2c: exactly 3 policies per table, roles={authenticated}, no DELETE policy.

-- V3: Table privileges (zero PUBLIC/anon, zero DELETE/TRUNCATE/REFERENCES/TRIGGER for authenticated)
SELECT table_name, grantee, string_agg(privilege_type, ',' ORDER BY privilege_type) AS privs
FROM information_schema.table_privileges
WHERE table_schema='public' AND table_name IN ('inventory','quotes')
GROUP BY 1,2 ORDER BY 1,2;
-- Expected post-C1: ONLY authenticated (INSERT,SELECT,UPDATE), postgres (all 7), service_role (all 7). Zero anon/PUBLIC rows!

-- V4: Column privileges (zero anon/PUBLIC)
SELECT table_name, grantee, string_agg(DISTINCT privilege_type, ',' ORDER BY privilege_type) AS privs, count(*)
FROM information_schema.column_privileges
WHERE table_schema='public' AND table_name IN ('inventory','quotes')
GROUP BY 1,2 ORDER BY 1,2;
-- Expected post-C1: zero anon/PUBLIC rows.

-- V5: Constraints & types (post-C3)
SELECT table_name, column_name, data_type FROM information_schema.columns
WHERE table_schema='public' AND ((table_name='inventory' AND column_name='id') OR (table_name='quotes' AND column_name IN ('id','client_id','artist_id')))
ORDER BY 1,2;
-- Expected post-C3: all uuid.

SELECT cl.relname, c.conname, c.convalidated, pg_get_constraintdef(c.oid, true)
FROM pg_constraint c JOIN pg_class cl ON cl.oid=c.conrelid JOIN pg_namespace n ON n.oid=cl.relnamespace
WHERE n.nspname='public' AND cl.relname IN ('inventory','quotes','users','clients') AND c.contype IN ('u','f','c')
ORDER BY 1,2;
-- Expected post-C3: convalidated=true on all CHECKs, UNIQUE (org_id,id) on users/clients, composite quotes_org_{client,artist}_fkey (ON DELETE RESTRICT).

-- V6: Helper function security
SELECT p.proname, p.prosecdef, p.proconfig, has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_exec,
       has_function_privilege('public', p.oid, 'EXECUTE') AS public_exec,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS auth_exec
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE n.nspname='public' AND p.proname IN ('current_shop_org_id','current_shop_admin_org_id','is_shop_member','is_shop_admin')
ORDER BY 1;
-- Expected post-C2a: prosecdef=true, proconfig={search_path=public, pg_temp}, anon_exec=false, public_exec=false, auth_exec=true.
```

### JWT / Authenticated Verification Matrix *(Run on Restored Prod Clone — Never Write Synthetic Rows on Live Prod)*
| Test Identity | Expected Result |
|---|---|
| `anon` (no JWT) | `inventory`/`quotes` `SELECT`/`INSERT`/`UPDATE`/`DELETE` → `401`/`42501`; Realtime receives zero row data/IDs |
| Shop A `admin` | `inventory` RW + soft-delete OK; `quotes` org-wide RW OK; hard `DELETE` → `403`/`42501`; cross-org `org_id` → `403`/`42501` |
| Shop A `artist` | `inventory` `SELECT` OK, writes → `403`/`0` rows; own quotes RW OK; other artist/admin quote → `0` rows; reassign `artist_id`/`org_id` → `403`/`42501` |
| Shop B `admin`/`artist` | Zero Shop A rows on REST & Realtime; cross-org `client_id`/`artist_id` FK → `409`/`23503` (post-C3) |
| Platform `su` (`org_id=NULL`) | Zero rows & `INSERT` denied (`403`/`42501`) on both tables; `su` as `quotes.artist_id` → `409`/`23503` (post-C3) |
| Supabase `get_advisors` | `inventory` & `quotes` **no longer appear** under `rls_disabled_in_public` |

---

## 9. Required Approvals & Execution Prerequisites

1. **Approval 1 (Urgent):** Authorize **Phase C1** (zero-downtime `REVOKE` of `PUBLIC`/`anon` + excess `authenticated` grants on `inventory` & `quotes`; optionally specify whether to drop Realtime membership temporarily).
2. **Approval 2:** Authorize **Phase C0** read-only aggregate-only SQL audit (`count(*)` only, zero row values) to resolve `'owner'` role count, malformed IDs, `'default-artist-uuid'`, and FK anomalies.
3. **Approval 3:** Authorize **Phase C2a** (Migration 36 hardened helpers) and **Phase C2b** (`nightly` `59eba988` → `rc` → `main` production client release).
4. **Approval 4:** Authorize **Phase C2c/C2d** (`ENABLE ROW LEVEL SECURITY` + `text`-compatible I-B/Q-B policies + `NOT VALID` CHECKs + concurrent indexes).
5. **Approval 5 (Maintenance Window):** Authorize **Phase C3** (verified backup + restored clone rehearsal + dependency-ordered `text → uuid` conversion + composite FKs).
6. **Separate Urgent Authorization (Outside B2.21A):** Containment planning for the **5 other `rls_disabled_in_public` production tables** (`clients`, `appointments`, `integration_settings`, `documents`, `communications`).

---

## 10. Explicit List of Actions NOT Performed

- **NO** production DDL, DML, policy, grant, function, trigger, constraint, or Realtime changes executed.
- **NO** production business/customer rows read (strictly catalog metadata + advisors).
- **NO** production secrets, Edge Functions, Cloudflare, R2, Vercel, DNS, or Auth settings touched.
- **NO** staging database or staging application modifications performed.
- **NO** Git commits, pushes, PRs, merges, `rc`/`main` promotions, or deployments performed.
- **NO** unrelated working-tree files modified or discarded (`deno.lock`, `docs/stage-b2-117..123.md`, `docs/stage-b2-125`, readiness entries `107.`–`115.`).
