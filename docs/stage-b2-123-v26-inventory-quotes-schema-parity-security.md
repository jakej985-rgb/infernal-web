# Stage B2.123 (V-26) — Inventory & Quotes Schema Parity and Security Remediation (B2.20X)

**Date:** 2026-12-27 (UTC)  
**Verdict:** **BLOCKED** — Investigation is complete and verified, **no staging migration was applied**, and **no production changes occurred**. Staging remediation is intentionally held at the decision gate because (1) no documented or code-enforced artist-vs-admin authorization model exists in the repository for either `public.inventory` or `public.quotes`, (2) production and staging have incompatible column types (`text` vs. `uuid` on `clients.id` / `users.id`) alongside a `'default-artist-uuid'` fallback in `quote_service.dart:66`, and (3) **production `public.inventory` and `public.quotes` carry `CRITICAL` exposure** (RLS disabled, full `anon` and `authenticated` table/column privileges including `TRUNCATE`/`DELETE`, and `supabase_realtime` membership in the exposed `public` schema).

---

## 1. Executive Summary

- **Production (`nmrnbwnyivxktbjukspu`, `Ink N Steel`, `ACTIVE_HEALTHY`, PG `17.12.0.002`):** Both `public.inventory` and `public.quotes` exist (owned by `postgres`), originated outside `supabase/migrations/` (legacy Firestore-to-Supabase port), have **RLS disabled (`false`)**, **0 policies**, **all 7 table privileges (`SELECT`, `INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER`) granted to `anon`, `authenticated`, `service_role`, and `postgres`**, **456 column-level privilege rows**, and **active membership in `supabase_realtime`**. Neither table has a composite tenant-consistent FK or `updated_at` / check constraints beyond basic defaults.
- **Staging (`lciosyezfsmbyyxhbonn`, `infernal-web-preview`, `ACTIVE_HEALTHY`, PG `17.12.0.010`):** Matches local migrations `1:1` (`36` migrations, `00`–`45`). Neither `public.inventory` nor `public.quotes` exists on staging. `public.clients.id` and `public.users.id` are **`uuid`**, whereas production's `inventory.id`, `quotes.id`, `quotes.client_id`, and `quotes.artist_id` are **`text`**.
- **Action taken:** Read-only metadata inspection only. Zero migrations authored or applied, zero staging mutations, zero production mutations, zero row reads, zero Git commits/pushes/PRs.

---

## 2. Baseline Branch, HEAD & Supabase Identities

- **Feature worktree:** `/home/m3tal/apps/infernal-web-private-docs`
  - **Branch / HEAD:** `fix/b2-settings-org-cache-isolation` @ `f58477ab8e108d1a48a2a46d0cc552914ab80a33`
  - **`origin/nightly`:** `a52397b7a783c935edc488df726cfbea534ca13a` (`v1.0.18-nightly.8`, PRs #176–#179 intact)
  - **`origin/rc` / `origin/main`:** `784998470ae17a581b5cd13801d3c454260586e0` / `3abd3c6254a995fc341bd593d69e990d347ce19c`
  - **Pre-existing local status (preserved untouched):** `M docs/stage-b2-final-readiness-report.md`, `?? deno.lock`, `?? docs/stage-b2-117..122.md`.
- **Untouched worktrees:** `/home/m3tal/apps/infernal-web` (`449b5c3`), `/home/m3tal/apps/infernal-web-checkpoint` (`f592bad`).
- **Supabase projects verified via `list_projects`:**
  - **Staging:** `infernal-web-preview` / ref `lciosyezfsmbyyxhbonn` (`us-east-2`, `ACTIVE_HEALTHY`, Postgres `17.12.0.010`)
  - **Production:** `Ink N Steel` / ref `nmrnbwnyivxktbjukspu` (`us-east-2`, `ACTIVE_HEALTHY`, Postgres `17.12.0.002`)

---

## 3. Production Metadata Findings (Read-Only, Zero Rows Read)

Queries on `nmrnbwnyivxktbjukspu` were strictly limited to `pg_class`, `information_schema.columns`, `pg_constraint`, `pg_index`, `pg_trigger`, `pg_policies`, `information_schema.table_privileges`, `information_schema.column_privileges`, `pg_publication_tables`, `current_setting('pgrst.db_schemas', true)`, and the 5 named auth helper functions in `pg_proc`. Zero customer rows or unrelated tables were queried.

- **Ownership / RLS / Realtime:** Both owned by `postgres`; `relrowsecurity = false`, `relforcerowsecurity = false`, `in_supabase_realtime = true`, **0 policies**, **0 triggers**, **0 indexes beyond PKs**.
- **Table privileges (both tables identical):** `anon`, `authenticated`, `service_role` each hold `DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE` (`is_grantable = NO`); `postgres` holds all 7 with `is_grantable = YES`.
- **Column privileges (`456` rows total):** `anon`, `authenticated`, and `service_role` each hold `INSERT, REFERENCES, SELECT, UPDATE` on every column of both tables.
- **PostgREST schema config:** `current_setting('pgrst.db_schemas', true)` returned `NULL` (default Supabase PostgREST exposure includes `public`).
- **Constraints:**
  - `inventory`: `inventory_pkey PRIMARY KEY (id)`, `inventory_org_id_fkey FOREIGN KEY (org_id) REFERENCES organizations(id) ON DELETE CASCADE`.
  - `quotes`: `quotes_pkey PRIMARY KEY (id)`, `quotes_org_id_fkey FOREIGN KEY (org_id) REFERENCES organizations(id) ON DELETE CASCADE`, `quotes_client_id_fkey FOREIGN KEY (client_id) REFERENCES clients(id) ON DELETE SET NULL` (**single-column FK — does NOT prevent cross-org `client_id`**). **No FK on `artist_id`.**
- **Columns confirmed (exact match with prompt):**
  - `inventory` (12 cols): `id text NOT NULL`, `org_id text NOT NULL`, `name text NOT NULL`, `category text NOT NULL DEFAULT 'General'`, `stock_quantity float8 NOT NULL DEFAULT 0.0`, `minimum_quantity float8 NOT NULL DEFAULT 5.0`, `unit text NOT NULL DEFAULT 'pcs'`, `supplier text NULL`, `last_ordered_at timestamptz NULL`, `is_deleted bool NOT NULL DEFAULT false`, `created_at timestamptz NOT NULL DEFAULT timezone('utc', now())`, `updated_at timestamptz NOT NULL DEFAULT timezone('utc', now())`.
  - `quotes` (26 cols): `id text NOT NULL`, `org_id text NOT NULL`, `client_id text NULL`, `artist_id text NOT NULL`, `placement text NOT NULL`, `style text NOT NULL`, `is_cover_up bool NOT NULL DEFAULT false`, `width float8 NOT NULL DEFAULT 0.0`, `height float8 NOT NULL DEFAULT 0.0`, `coverage_level int4 NOT NULL DEFAULT 3`, `line_complexity int4 NOT NULL DEFAULT 3`, `shading_complexity int4 NOT NULL DEFAULT 3`, `color_complexity int4 NOT NULL DEFAULT 3`, `difficulty int4 NOT NULL DEFAULT 3`, `estimated_hours_low float8 NOT NULL DEFAULT 0.0`, `estimated_hours_high float8 NOT NULL DEFAULT 0.0`, `price_low float8 NOT NULL DEFAULT 0.0`, `price_high float8 NOT NULL DEFAULT 0.0`, `shop_minimum float8 NOT NULL DEFAULT 0.0`, `recommended_deposit float8 NOT NULL DEFAULT 0.0`, `confidence_score float8 NOT NULL DEFAULT 0.0`, `similar_jobs_count int4 NOT NULL DEFAULT 0`, `notes text NULL`, `photo_path text NULL`, `is_deleted bool NOT NULL DEFAULT false`, `created_at timestamptz NOT NULL DEFAULT timezone('utc', now())` *(no `updated_at` column)*.
- **Auth helper functions present on production:** Only legacy `current_org_id()`, `is_org_admin()`, `is_platform_admin()` (all `SECURITY DEFINER`, `search_path=public` without `pg_temp`). **`is_shop_member()`, `is_shop_admin()`, `current_shop_org_id()`, and `current_shop_admin_org_id()` do NOT exist on production yet** (introduced in Migration 36, staging-only).

### Production Security Exposure Distinction
- **RLS disabled:** No row-level filtering at Postgres layer.
- **Table & column privileges granted:** `anon` and `authenticated` hold full CRUD + `TRUNCATE` / `REFERENCES` / `TRIGGER`.
- **Data API exposure:** Confirmed reachable via Supabase Data API (`public` schema exposed by default + `anon`/`authenticated` grants). Unauthenticated requests carrying only the public anon/publishable key are not blocked by Postgres privileges or RLS.
- **Application-level authorization:** Client-side `.eq('org_id', resolvedOrgId)` filters provide **zero** enforcement against direct Data API or Realtime requests.
- **Realtime authorization:** Both tables are members of `supabase_realtime` with RLS disabled, allowing unauthorized subscriptions to row changes without tenant filtering.

---

## 4. Staging Metadata Findings (`lciosyezfsmbyyxhbonn`)

- `schema_migrations` count: **`36`** (exact match with local `supabase/migrations/`).
- `public.inventory` and `public.quotes`: **absent (`0` tables)**.
- Core reference PK types on staging: `organizations.id` = **`text`**, `clients.id` = **`uuid`** (with `UNIQUE (org_id, id)`), `users.id` = **`uuid`**.
- Core table grant pattern on staging (Migration 41): `clients`, `appointments`, `communications` grant **only `INSERT, SELECT, UPDATE` to `authenticated`** (zero `anon`, zero `DELETE`/`TRUNCATE`/`REFERENCES`/`TRIGGER`); `service_role` holds all 7.

---

## 5. Production vs. Staging Comparison

| Attribute | `public.inventory` (Prod) | `public.inventory` (Staging) | `public.quotes` (Prod) | `public.quotes` (Staging) | Severity |
|---|---|---|---|---|---|
| Existence | Exists | **Missing** | Exists | **Missing** | **High** (staging parity / UI 404s) |
| Primary key type | `text` | N/A (`clients.id`/`users.id` are `uuid`) | `text` | N/A | **Medium** (type drift vs. Migration 41) |
| Foreign keys | `org_id → organizations(id)` | N/A | `org_id → organizations(id)`; single-col `client_id → clients(id)`; **none on `artist_id`** | N/A | **High** (cross-org `client_id` & unvalidated `artist_id`) |
| Secondary indexes | None (PK only) | N/A | None (PK only) | N/A | **Low** (perf on `org_id` queries) |
| Check constraints | None | N/A | None | N/A | **Low** (negative qty/price, blank `org_id`) |
| Triggers | None | N/A | None | N/A | **Informational** (`updated_at` absent on `quotes`) |
| RLS enabled | **`false`** | N/A | **`false`** | N/A | **Critical** |
| Policies | **0** | N/A | **0** | N/A | **Critical** |
| Grants (`anon`) | **All 7 (incl. `DELETE`, `TRUNCATE`)** | N/A | **All 7 (incl. `DELETE`, `TRUNCATE`)** | N/A | **Critical** |
| Grants (`authenticated`) | **All 7 (incl. `DELETE`, `TRUNCATE`)** | N/A | **All 7 (incl. `DELETE`, `TRUNCATE`)** | N/A | **Critical** |
| `supabase_realtime` | **Member** (no RLS) | Not member | **Member** (no RLS) | Not member | **Critical** (prod) / **Informational** (staging) |
| Auth helpers | Legacy only (`search_path=public`) | `is_shop_member`, `is_shop_admin`, hardened `pg_temp` | Legacy only | Hardened helpers present | **High** (prod missing Migration 36/41 helpers) |

---

## 6. Repository History & Feature Status

- **Origin:** `inventory_service.dart` and `quote_service.dart` trace back to Firestore-to-Supabase refactoring commits (`40a80d5`, `e8815b5`, `ee5ee29`). Neither table ever had a `CREATE TABLE` migration in Git history (`00_base_schema.sql` only creates 7 core tables; `42_integration_settings_and_rls.sql` adds `integration_settings`).
- **Realtime migration hints:** `29_enable_realtime_tables.sql` and `20261223182753_enable_realtime_tables.sql` list `'quotes'` and `'inventory'` guarded by `IF to_regclass('public.' || t) IS NOT NULL`, explaining why staging silently skipped them while production (where tables were created manually outside migrations) added them.
- **No seed files or generated DB types** exist for Supabase in the repo.
- **Active UI evidence (contradicting `stats_repository.dart:45`'s `"Quotes is fully deprecated/stubbed"` comment):**
  - **Inventory:** Actively routed (`/inventory`, `router.dart:365`), linked from `dashboard_page.dart:279` and `tools_hub_page.dart:77`. Note minor existing bug: `inventory_form_page.dart:222` marks `SUPPLIER (Optional)` as required (`value.isEmpty`).
  - **Quotes:** Actively routed (`/quotes`, `/quotes/new`, `/quotes/:id`, `/quotes/:id/edit`, `router.dart:220`), linked in sidebar (`app_shell.dart:58`) and `dashboard_page.dart:122-123`.
- **Model vs. DB mismatches:**
  - `inventory_service.dart` matches all 12 production columns.
  - `quote_service.dart` matches all 26 production columns **except** `quote_form_page.dart:198-203` passes a hashed int `s.user.id` (fallback `1`) and `quote_service.dart:65-66` falls back to `'default-artist-uuid'` (incompatible with a `uuid` FK to `public.users(id)`!).

---

## 7. Authorization Model Analysis & Ambiguities (Why Migration Was Held)

- **Existing app role enum (`enums.dart:38-47`):** `su`, `admin`, `artist`.
- **Existing app gating (`role_permissions.dart`):** Defines only `isShopAdmin`, `canAccessPrivateDocuments`, `canAccessIdScans`, `isPlatformSuperAdmin` — **zero role checks exist anywhere in Flutter for Inventory or Quotes**.
- **Hard-delete prohibition (clear):** Both services perform soft-delete (`UPDATE ... SET is_deleted = true`). In every design option, revoke `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER` from `anon` and `authenticated`, and revoke ALL from `anon` and `PUBLIC`.

### Decisions Required Before Authoring Staging Migration

1. **Inventory access model (ambiguous — pick one):**
   - **Option I-A (Shop-member RW, matching Migration 41):** `admin` + `artist` can `SELECT`, `INSERT`, `UPDATE` (incl. soft-delete) via `public.is_shop_member(org_id)` (`su` excluded).
   - **Option I-B (Artist read/stock, Admin full) or (Artist read-only, Admin write):** Restrict `INSERT`/soft-delete (or all writes) to `public.is_shop_admin(org_id)`.
   - **Option I-C (Retire):** Remove `/inventory` routes and links.
2. **Quotes access model (ambiguous — pick one):**
   - **Option Q-A (Shop-member RW, matching Migration 41):** `admin` + `artist` can `SELECT`, `INSERT`, `UPDATE` org-scoped quotes via `public.is_shop_member(org_id)` (`su` excluded).
   - **Option Q-B (Artist-owned + Admin org-wide):** `admin` (`public.is_shop_admin(org_id)`) has full org access; `artist` can `SELECT`/`INSERT`/`UPDATE` only rows where `artist_id = (SELECT auth.uid())` (requires `artist_id uuid` + fixing `quote_form_page.dart` / `quote_service.dart` `'default-artist-uuid'`).
   - **Option Q-C (Retire):** Remove `/quotes` routes, links, and service (aligning with `stats_repository.dart:45`).
3. **ID column type decision:**
   - **Recommended for staging:** `uuid` for `id`, `client_id`, `artist_id` (enabling composite `(org_id, client_id) REFERENCES public.clients(org_id, id)` and `artist_id REFERENCES public.users(id)` FKs matching Migration 41), with production migration carefully converting/validating any existing `text` values later.
   - **Alternative:** `text` mirroring production (cannot use composite FK to `staging` `clients(org_id, id)` which is `uuid`).
4. **Separate urgent production containment (NOT authorized in B2.20X):**
   - Independently authorize revoking `anon` + `TRUNCATE`/`DELETE`/`TRIGGER`/`REFERENCES` on production `public.inventory` and `public.quotes` (and assessing whether any rows exist), and prioritizing Migration 36/41 + RLS enablement on production.

---

## 8. Staging Migration Design (Ready Once Decisions Approved)

Once Decisions 1–3 are chosen, author a single forward-only migration `supabase/migrations/46_inventory_and_quotes_schema_and_rls.sql`:
- `CREATE TABLE IF NOT EXISTS public.inventory` & `public.quotes` (chosen PK/FK types, `org_id text NOT NULL CHECK (btrim(org_id) <> '') REFERENCES public.organizations(id) ON DELETE CASCADE`, composite `(org_id, client_id)` FK if `uuid`, non-negative stock/price CHECK constraints, partial indexes on `(org_id) WHERE is_deleted = false`, `updated_at` trigger optional on `inventory`).
- `REVOKE ALL ON TABLE public.inventory, public.quotes FROM PUBLIC, anon, authenticated;`
- `GRANT SELECT, INSERT, UPDATE ON TABLE ... TO authenticated;` (`service_role` gets `ALL`).
- `ALTER TABLE ... ENABLE ROW LEVEL SECURITY;`
- Role-specific `SELECT`, `INSERT`, and `UPDATE` policies (`USING` **and** `WITH CHECK`, using `TO authenticated` + `public.is_shop_member(org_id)` / `public.is_shop_admin(org_id)` / `(SELECT auth.uid())`, zero `user_metadata`, zero `SECURITY DEFINER` shortcuts, zero `su` bypass).
- Add both tables to `supabase_realtime` idempotently.
- **Rollback plan:** `ALTER PUBLICATION supabase_realtime DROP TABLE ...; DROP TABLE IF EXISTS public.quotes, public.inventory;` (staging only; never drop tables containing real production data — on production, roll back policies/grants individually instead).
- **Planned test matrix:** Cross-org `SELECT`/`INSERT`/`UPDATE`/`DELETE` rejection (`staging-shop-a` vs `staging-shop-b`), artist-vs-admin rules per approved decision, tampered `org_id` / cross-org `client_id` FK rejection, Realtime subscription isolation + switch-off cleanup, and Flutter route/regression tests.

---

## 9. Validation & Staging Advisors

- **No staging changes or migration applied** (stopped at authorization/type decision gate per §5 & §7).
- **`dart format --output=none --set-exit-if-changed`** on `lib/features/{inventory,quotes}` + `inventory_service.dart` + `quote_service.dart`: 12 files checked, 4 pre-existing unformatted (`quote_details_page.dart`, `quote_form_page.dart`, `inventory_service.dart`, `quote_service.dart` — left unmodified).
- **`flutter analyze`:** **`No issues found!`** (`6.1s`).
- **`m3tal-review` (`c1ab62b8`):** `go test ./internal/review/rules/flutter/...` **`PASS`** (cached).
- **Staging security advisors (`get_advisors` on `lciosyezfsmbyyxhbonn` only):**
  - `INFO` (`4`): `rls_enabled_no_policy` on intentionally service-role-only tables (`broker_audit_logs`, `email_delivery_claims`, `integration_delete_events`, `oauth_state_nonces`).
  - `WARN` (`1`): `extension_in_public` (`pg_net` — pre-existing accepted staging limitation).
  - `WARN` (`16`): `authenticated_security_definer_function_executable` (pre-existing auth helpers and `platform_*` RPCs with internal `is_platform_admin()` checks).
  - `WARN` (`1`): `auth_leaked_password_protection` disabled on staging Auth.
  - Zero `inventory`/`quotes` findings on staging (tables absent).

---

## 10. Explicit Production & Safety Statement

- **Production (`nmrnbwnyivxktbjukspu`):** Read-only metadata inspection ONLY. **Zero** DDL, DML, policy, grant, Realtime, secret, Edge Function, Storage, or row reads performed.
- **Staging (`lciosyezfsmbyyxhbonn`):** Read-only inspection and advisors ONLY. **Zero** migrations or schema/data mutations applied.
- **Git / deployments:** No commits, pushes, PRs, merges, `rc`/`main` promotions, or deployments occurred.
