# Stage B2.133 (V-36) — Production Aggregate-Only Security Audit & RLS Migration Preflight (B2.21H)

**Date:** 2026-12-27 (UTC)  
**Target Production Project:** `Ink N Steel` (`nmrnbwnyivxktbjukspu`, `us-east-2`, PostgreSQL `17.12.0.002`)  
**Verdict:** **`READY FOR PACKAGE C`**

> **AUTHORIZATION NOTICE:**  
> `READY FOR PACKAGE C` means aggregate evidence supports preparing/reviewing a separately authorized Package C execution phase. It does **NOT** authorize executing Package C, B, D1–D7, E, or F. Zero DDL, DML, grants/revokes, RLS/policy changes, business-row reads, or secret reads occurred in B2.21H.

---

## 1. Baseline, Identity & Audit SQL Checksums

- **Worktree / branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `fix/b2-rls-compatibility` @ `3d62e8b8169d1a64e1475f7b3c6cfbe71f967757`
- **Remote refs (unchanged):** `origin/nightly` `a1ebf1643db7d91bac6394fc3118358671db763c` (`v1.0.18-nightly.10`), `origin/rc` `784998470ae17a581b5cd13801d3c454260586e0`, `origin/main` `3abd3c6254a995fc341bd593d69e990d347ce19c`
- **Prior reports:** B2.21F ([stage-b2-131](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-131-v34-production-package-a-containment-readiness.md)), B2.21G ([stage-b2-132](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-132-v35-production-package-a-execution.md))
- **Production identity verified (`supabase_mcp:list_projects` + `Audit M`):**
  - Ref: **`nmrnbwnyivxktbjukspu`** | Name: **`Ink N Steel`** | Region: **`us-east-2`** | Status: **`ACTIVE_HEALTHY`** | PG: **`17.12` (`17.12.0.002`)** | DB: `postgres` | Executor: `postgres`
- **SQL files & SHA-256 digests:**
  - Package A (verified intact): [A-seven-table-privilege-containment.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/A-seven-table-privilege-containment.sql) — `0111ee6f0edb4a80a10dd73f11865f9d97edcfa6599218d8ca836ce5b56ce0a5`
  - Package C (reviewed, NOT executed): [C-helper-function-compatibility.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/C-helper-function-compatibility.sql) — `4f23d5b3e2e66d1cc4f609a255ca5326a2975c4ea42e03e45fe80d70c22c8c09`
  - Package F (reviewed, NOT executed): [F-identifier-migration-dependencies.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/F-identifier-migration-dependencies.sql) — `36825c657f629fb2b39f65a23076c906a1847016706f7bbe5faab92b7b0bc6fa`
  - **Audit SQL (authored & validated before execution):** [AUDIT-B221H-aggregate-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/AUDIT-B221H-aggregate-readonly.sql) — `8b0e286326be97d38581f02735c613b20164b5818b331ef8ae68bd8694ab2821`
- **Execution timestamps (UTC):**
  - Local start marker: `2026-12-27T03:51:35.230Z`
  - Database `Audit M` capture: `2026-12-27T03:51:35.990425+00:00`
  - All 6 queries (`Audit M`, `A`, `B`, `C`, `D`, `E`) executed individually as stateless pure-`SELECT` read-only aggregate/metadata statements (`supabase_mcp:execute_sql` is stateless per HTTP call, so no cross-call `BEGIN READ ONLY;` session was assumed). Zero rows/IDs/PII/secrets returned.

---

## 2. Audit A — Legacy Role Counts (`public.users`)

| Role category | Total | Active | Soft-deleted | Non-canonical format |
|---|---:|---:|---:|---:|
| `admin` | `1` | `1` | `0` | `0` |
| `artist` | `0` | `0` | `0` | `0` |
| `su` | `1` | `1` | `0` | `0` |
| `owner` | **`0`** | **`0`** | `0` | `0` |
| `NULL` | `0` | `0` | `0` | `0` |
| `empty` | `0` | `0` | `0` | `0` |
| `unknown` | `0` | `0` | `0` | `0` |

- **`owner` finding:** **`0` `owner` rows exist** as of `2026-12-27T03:51:35Z` (point-in-time evidence, NOT a guarantee about future inserts). Package C is **not** blocked by legacy `owner` rows.
- **`su` note:** `1` active `su` row exists. Under Package C, `su` is **intentionally excluded** from shop helpers (`current_shop_org_id`, `is_shop_member`, `is_shop_admin`) while retaining platform-admin status via `is_platform_admin()`.
- **Non-canonical formatting:** `0` — stored role values exactly equal normalized `lower(btrim(role))`.

---

## 3. Audit B — Identifier Compatibility Matrix (Zero IDs Returned)

All identifier columns across `organizations`, `users`, `clients`, `appointments`, `communications`, `documents`, `inventory`, `quotes`, and `integration_settings` are PostgreSQL `text` (`appointments` has **no** `artist_id` column). `integration_settings.smtp_password` remains `text NULL`.

| Table | Column | Type / Nullable | Total | NULL | Empty | Whitespace | UUID-valid | Non-UUID | Placeholder-match* |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|
| `organizations` | `id` *(slug, intentionally text)* | `text NOT NULL` | `4` | `0` | `0` | `0` | `0` | `4` | `2` |
| `users` | `id` | `text NOT NULL` | `2` | `0` | `0` | `0` | **`2`** | `0` | `0` |
| `users` | `org_id` | `text NULL` | `2` | `0` | `0` | `0` | `0` | `2` | `1` |
| `clients` | `id` | `text NOT NULL` | `3` | `0` | `0` | `0` | **`3`** | `0` | `0` |
| `clients` | `org_id` | `text NOT NULL` | `3` | `0` | `0` | `0` | `0` | `3` | `0` |
| `appointments` | `id` | `text NOT NULL` | `0` | `0` | `0` | `0` | `0` | `0` | `0` |
| `appointments` | `org_id` | `text NOT NULL` | `0` | `0` | `0` | `0` | `0` | `0` | `0` |
| `appointments` | `client_id` | `text NOT NULL` | `0` | `0` | `0` | `0` | `0` | `0` | `0` |
| `communications` | `id` | `text NOT NULL` | `0` | `0` | `0` | `0` | `0` | `0` | `0` |
| `communications` | `org_id` | `text NOT NULL` | `0` | `0` | `0` | `0` | `0` | `0` | `0` |
| `communications` | `client_id` | `text NOT NULL` | `0` | `0` | `0` | `0` | `0` | `0` | `0` |
| `documents` | `id` | `text NOT NULL` | `0` | `0` | `0` | `0` | `0` | `0` | `0` |
| `documents` | `org_id` | `text NOT NULL` | `0` | `0` | `0` | `0` | `0` | `0` | `0` |
| `documents` | `client_id` | `text NOT NULL` | `0` | `0` | `0` | `0` | `0` | `0` | `0` |
| `documents` | `uploaded_by_user_id` | `text NOT NULL` | `0` | `0` | `0` | `0` | `0` | `0` | `0` |
| `inventory` | `id` | `text NOT NULL` | `0` | `0` | `0` | `0` | `0` | `0` | `0` |
| `inventory` | `org_id` | `text NOT NULL` | `0` | `0` | `0` | `0` | `0` | `0` | `0` |
| `quotes` | `id` | `text NOT NULL` | `2` | `0` | `0` | `0` | **`2`** | `0` | `0` |
| `quotes` | `org_id` | `text NOT NULL` | `2` | `0` | `0` | `0` | `0` | `2` | `2` |
| `quotes` | `client_id` | `text NULL` | `2` | `2` | `0` | `0` | `0` | `0` | `0` |
| `quotes` | `artist_id` | `text NOT NULL` | `2` | `0` | `0` | `0` | **`2`** | `0` | `0` |
| `integration_settings` | `org_id` | `text NOT NULL` | `1` | `0` | `0` | `0` | `0` | `1` | `1` |

*\*Placeholder matcher tested `default-artist-uuid`, `default-admin-uuid`, `default-client-uuid`, `default-user-uuid`, `default-org-uuid`, `tester`, `test`, `placeholder`, `unknown`, `none`, `null`, `n/a`, `admin`, `artist`, `system`, nil-UUID, `default-%`, `placeholder%`, and `test-%`. **All entity ID columns (`users.id`, `clients.id`, `quotes.id`, `quotes.artist_id`) have `0` non-UUIDs and `0` placeholders!** Matches occur solely on `org_id` / `organizations.id` (which are intentionally `text` slugs — NOT converted by Package F — and remain referentially valid with `0` orphans; raw slug values were intentionally NOT retrieved).*

---

## 4. Audit C — Foreign-Key & Logical Relationship Integrity

### Live FK Constraints (`Audit M`, all `ON UPDATE NO ACTION`)
- `appointments.client_id → clients(id)` (`ON DELETE CASCADE`, **not tenant-scoped!**)
- `communications.client_id → clients(id)` (`ON DELETE CASCADE`, **not tenant-scoped!**)
- `documents.client_id → clients(id)` (`ON DELETE CASCADE`, **not tenant-scoped!**)
- `quotes.client_id → clients(id)` (`ON DELETE SET NULL`, **not tenant-scoped!**)
- `users.org_id → organizations(id)` (`ON DELETE SET NULL`)
- `clients`, `appointments`, `communications`, `documents`, `inventory`, `quotes`, `integration_settings` `org_id → organizations(id)` (`ON DELETE CASCADE`)
- `quotes.artist_id → users(id)` and `documents.uploaded_by_user_id → users(id)`: **no FK constraint**.
- Zero `UNIQUE (org_id, id)` constraints currently exist on `clients` or `users`.

### Aggregate Integrity Counts (`0` Orphans, `0` Cross-Org Mismatches)
| Relationship | FK? | Total | NULL ref | Orphan | Cross-org mismatch |
|---|---|---:|---:|---:|---:|
| `appointments.client_id → clients(id)` | Yes | `0` | `0` | `0` | `0` |
| `communications.client_id → clients(id)` | Yes | `0` | `0` | `0` | `0` |
| `documents.client_id → clients(id)` | Yes | `0` | `0` | `0` | `0` |
| `quotes.client_id → clients(id)` | Yes | `2` | `2` | `0` | `0` |
| `quotes.artist_id → users(id)` | **No** | `2` | `0` | `0` | `0` |
| `documents.uploaded_by_user_id → users(id)` | **No** | `0` | `0` | `0` | `0` |
| `users.org_id → organizations(id)` | Yes | `2` | `0` | `0` | `0` |
| `clients.org_id → organizations(id)` | Yes | `3` | `0` | `0` | `0` |
| `inventory.org_id → organizations(id)` | Yes | `0` | `0` | `0` | `0` |
| `quotes.org_id → organizations(id)` | Yes | `2` | `0` | `0` | `0` |
| `appointments.org_id → organizations(id)` | Yes | `0` | `0` | `0` | `0` |
| `communications.org_id → organizations(id)` | Yes | `0` | `0` | `0` | `0` |
| `documents.org_id → organizations(id)` | Yes | `0` | `0` | `0` | `0` |
| `integration_settings.org_id → organizations(id)` | Yes | `1` | `0` | `0` | `0` |

> **Important distinction:** Referential integrity (`0` orphans) and current tenant relationship integrity (`0` cross-org mismatches) do **NOT** constitute enforcement. Single-column `client_id` FKs still permit cross-org references structurally until composite `(org_id, client_id)` FKs are added (Package F), and authorization enforcement requires RLS (Packages C + D1–D7).

---

## 5. Audit D — Composite Key Readiness

- **`organizations_total`:** `4`
- **Duplicates:** `0` across `users(org_id,id)`, `clients(org_id,id)`, `quotes(org_id,id)`, `appointments(org_id,id)`, `communications(org_id,id)`, `documents(org_id,id)`, `inventory(org_id,id)`, `users(id)`, `clients(id)`.
- **NULL components:** `users.org_id=0`, `users.id=0`, `clients.org_id=0`, `clients.id=0`, `quotes.org_id=0`, `quotes.artist_id=0`, `quotes.client_id=2` *(nullable FK)*.
- **Cross-org / orphan counts:** `0` across `quotes`, `appointments`, `communications`, `documents`.

| Proposed Constraint (Package F) | Data Readiness | Maintenance / Design Condition |
|---|---|---|
| `clients_org_id_id_unique` `UNIQUE (org_id, id)` | **READY** | Separate Package F window + backup + clone rehearsal |
| `users_org_id_id_unique` `UNIQUE (org_id, id)` | **READY** | Separate Package F window (`NULLS DISTINCT` allows future `su` w/ NULL `org_id`) |
| `appointments_org_client_fkey` | **READY** | Changes `ON DELETE CASCADE → RESTRICT` (product confirmation) |
| `communications_org_client_fkey` | **READY** | Changes `ON DELETE CASCADE → RESTRICT` (product confirmation) |
| `documents_org_client_fkey` | **READY** | Changes `ON DELETE CASCADE → RESTRICT` (product confirmation) |
| `quotes_org_client_fkey` | **READY** | Changes `ON DELETE SET NULL → RESTRICT` (product confirmation; nullable `client_id` allowed!) |
| `quotes_org_artist_fkey` | **READY** | Adds missing FK (`ON DELETE RESTRICT`) |

---

## 6. Audit E — `public.users.id` ↔ `auth.users.id` Compatibility

| Check | Value / Count |
|---|---:|
| `public.users.id` data type | `text` (`NOT NULL`) |
| `auth.users.id` data type | `uuid` |
| `public.users` total | `2` |
| UUID-valid IDs | **`2`** |
| Non-UUID IDs | **`0`** |
| Matching `auth.users` IDs | **`2`** |
| Unmatched `public.users` IDs | **`0`** |
| `auth.users` total | `2` |
| `auth.users` without `public.users` | **`0`** |
| `NULL` `org_id` | **`0`** |
| Empty `org_id` | **`0`** |
| Active users (`admin` / `artist` / `owner` / `su`) | `2` (`1` / `0` / `0` / `1`) |
| Active non-UUID / unmatched auth / shop-role NULL-org | **`0` / `0` / `0`** |

**Conclusion:** `100%` of `public.users` rows are valid UUIDs matching `auth.users.id` 1:1. Zero lockout risk for the active shop `admin`.

---

## 7. Audit F — Seven-Table RLS Readiness

Package A state, `rls_enabled=false`, `policy_count=0`, `views_referencing_7=[]`, `unexpected_role_memberships=0`, trigger counts (`appointments=1`, `clients=1`, `communications=1`), and `supabase_realtime` membership (all `7`) are all confirmed unchanged since B2.21G.

| Table | Package A State | RLS | Policies | Schema Parity | Readiness |
|---|---|---|---:|---|---|
| `inventory` | `anon=none`, `auth=S,I,U`, `sr=all8` | `false` | `0` | `text` PK/org (`0` rows) | **BLOCKED** *(awaits Pkg C)* |
| `quotes` | `anon=none`, `auth=S,I,U`, `sr=all8` | `false` | `0` | `text` IDs, `2` UUID rows (`0` orphans/cross-org), no artist FK | **BLOCKED** *(awaits Pkg C + `nightly` promotion)* |
| `clients` | `anon=none`, `auth=S,I,U`, `sr=all8` | `false` | `0` | `text` IDs, `3` UUID rows | **BLOCKED** *(awaits Pkg C)* |
| `appointments` | `anon=none`, `auth=S,I,U`, `sr=all8` | `false` | `0` | `text` IDs, no `artist_id` (`0` rows) | **BLOCKED** *(awaits Pkg C)* |
| `integration_settings` | `anon=none`, `auth=S`, `sr=all8` | `false` | `0` | `smtp_password text NULL` present (`1` row) | **BLOCKED** *(awaits Pkg C + `nightly` 10-col projection + Pkg B)* |
| `documents` | `anon=none`, `auth=S,I,U`, `sr=all8` | `false` | `0` | Legacy `text` IDs (`0` rows); retired on `nightly` | **BLOCKED** *(awaits Pkg C + `nightly` promotion)* |
| `communications` | `anon=none`, `auth=S,I,U`, `sr=all8` | `false` | `0` | `text` IDs (`0` rows) | **BLOCKED** *(awaits Pkg C)* |

---

## 8. Audit G — Package C Helper Compatibility

- **Existing `public` functions (zero collisions):** Only legacy `current_org_id()`, `is_org_admin()`, `is_platform_admin()` exist (`SECDEF`, `search_path=public`, `PUBLIC`/`anon` `EXECUTE=true`).
- **Helpers defined in `C-helper-function-compatibility.sql` (all 4 currently absent):**
  - `public.current_shop_org_id() RETURNS text`
  - `public.current_shop_admin_org_id() RETURNS text`
  - `public.is_shop_member(p_org_id text) RETURNS boolean`
  - `public.is_shop_admin(p_org_id text) RETURNS boolean`
- **IMPORTANT DISCREPANCY NOTED — `public.is_shop_privileged(text)` omitted from Package C:**
  - `origin/nightly:supabase/migrations/36_storage_routing_and_immutability.sql:72` also defines `public.is_shop_privileged(p_org_id text)` (and `assert_actor_is_shop_privileged(uuid, text)`).
  - Neither is currently present on prod, and **zero** of `D1`–`D7` reference `is_shop_privileged(text)` (verified via grep; only Migrations `37`/`38` call `assert_actor_is_shop_privileged`). Therefore this does **not** block Package C or `D1`–`D7`, but Package C must not be described as full Migration 36 parity.
- **Security & compatibility checks:** `u.id::text = (SELECT auth.uid())::text` works cleanly on `text` and future `uuid`; `owner` count = `0`; `su` excluded intentionally; `NULL`/blank `org_id` rejected; `SET search_path = public, pg_temp`; `REVOKE ... FROM PUBLIC, anon`; `GRANT EXECUTE ... TO authenticated, service_role`; zero overwrite of legacy functions.
- **Package C status:** **`READY`** *(for separate authorization; does not affect existing queries until D1–D7 apply).*

---

## 9. Audit H — Package F Identifier Migration Readiness

- **Data blockers:** **`0`** — all entity IDs (`users.id=2`, `clients.id=3`, `quotes.id=2`, `quotes.artist_id=2`) are valid UUIDs; `0` orphans; `0` cross-org mismatches; `0` composite duplicates. *(All 4 `organizations.id` values remain `text` slugs — Package F does **not** convert `organizations.id`.)*
- **Non-data requirements / gaps to address in Package F before maintenance window:**
  1. Verified PITR / logical backup + restored prod-clone rehearsal.
  2. `documents.uploaded_by_user_id` is noted in comments only (not converted in Package F lines 58–69).
  3. Package F drops `quotes` policies before `ALTER TYPE`, but should verify no other `D1`–`D7` policy depends on altered column types (e.g., `users.id`) during clone rehearsal.
  4. Review `ON DELETE` policy changes (`CASCADE`/`SET NULL` → `RESTRICT`).
  5. Schedule lock-aware maintenance window (`ALTER COLUMN TYPE` acquires `AccessExclusiveLock` and rewrites tables; `ADD CONSTRAINT ... NOT VALID` + separate `VALIDATE CONSTRAINT` reduces lock duration).
  6. Pre-plan index strategy (`UNIQUE (org_id, id)` builds unique btree index; negligible at current row counts, validate on clone).
  7. **Irreversible post-`COMMIT` without PITR / logical snapshot restore.**
  8. Promote `nightly` (`a1ebf164`) first so clients emit UUIDs only (eliminates `'default-artist-uuid'` / `'default-admin-uuid'`).

---

## 10. Audit I — Security Interpretation

- **Already achieved:** Anonymous (`PUBLIC`/`anon`) access removed from all 7 target tables; excess `authenticated` privileges removed (`DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER`, `MAINTAIN`, `integration_settings` writes); Package A committed cleanly; triggers and Realtime preserved.
- **NOT yet achieved:** Authenticated cross-tenant isolation (RLS still OFF, `0` policies); shop-member / shop-admin RLS enforcement; `integration_settings.smtp_password` column-level `SELECT` protection (Package B); hardened helper functions (Package C); legacy `documents` Realtime removal (Package E); UUID + composite FK hardening (Package F); Migration 44 / Vault / webhook secret transition & `pg_net 0.20.3` / `pg_default_acl` hardening.
- **New risk observation:** `organizations.id` / `quotes.org_id` / `integration_settings.org_id` / `users.org_id` contain `text` org slugs matching the broad placeholder-slug pattern (`tester` / `test-*` / `default-*` / `system`) — confirm operationally (outside this aggregate-only audit) whether those represent legacy/internal test orgs that should be reviewed prior to go-live; no raw slug values were retrieved here.

---

## 11. Audit J — Updated Rollout Dependency Matrix

| Package | Dependency | Readiness |
|---|---|---|
| `A` | Already executed (B2.21G) | **COMPLETE** |
| `C` | Role (`owner=0`) & helper compatibility (`0` collisions; `is_shop_privileged` omitted note) | **READY** *(separate auth required)* |
| `D1` | `C`, `inventory` compatibility (`0` rows, I-B) | **READY WITH CONDITIONS** *(after `C`)* |
| `D2` | `C`, quote/client/artist compatibility (`0` orphans/cross-org), `nightly` promotion (PR #180) | **BLOCKED** *(awaits `C` + `nightly → rc → main`)* |
| `D3` | `C`, `clients` integrity (`3` UUID rows), `C-1 APPROVED` | **READY WITH CONDITIONS** *(after `C`)* |
| `D4` | `C`, `appointments` integrity (`0` rows), `A-1 APPROVED` | **READY WITH CONDITIONS** *(after `C`)* |
| `D5` | `C`, `nightly` promotion (B2.21D 10-col projection), `integration_settings` | **BLOCKED** *(awaits `C` + `nightly → rc → main`)* |
| `D6` | `C`, `nightly` promotion (retired `document_service.dart` stub) | **BLOCKED** *(awaits `C` + `nightly → rc → main`)* |
| `D7` | `C`, `communications` integrity (`0` rows), `M-1 APPROVED` | **READY WITH CONDITIONS** *(after `C`)* |
| `B` | `nightly` promotion (B2.21D explicit 10-col projection; keep `smtp_password` for `disconnect-integration`) | **BLOCKED** *(awaits `nightly → rc → main`)* |
| `E` | Retired `documents` Realtime decision post-`nightly` | **NOT STARTED** *(awaits `nightly` rollout)* |
| `F` | Backup, prod-clone rehearsal, `ON DELETE` review, maintenance window (`0` data blockers) | **READY WITH CONDITIONS** *(separate window)* |

---

## 12. Local Validation, Git State & Safety Confirmation

- **Local disposable PG 17 validation** (`validate_b221h_audit.py`, `--network none`, `--rm`): **`26 / 26 PASS`**, covering zero counts, adversarial populated data (bad UUIDs, NULLs, empty, whitespace, placeholders, mixed-case/padded/owner/su/unknown roles, orphans, cross-org mismatches), **`7/7` zero-leak assertions** (never leaked unknown role string, placeholder, UUID, bad ID, or org slug), static write/PII scan clean, leftover containers **`0`**.
- **Git state:** `fix/b2-rls-compatibility` @ `3d62e8b8169d1a64e1475f7b3c6cfbe71f967757`; added only [AUDIT-B221H-aggregate-readonly.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/AUDIT-B221H-aggregate-readonly.sql), [stage-b2-133-v36-production-aggregate-security-audit.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-133-v36-production-aggregate-security-audit.md), and line `122.` in [stage-b2-final-readiness-report.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-final-readiness-report.md). Zero commits, pushes, PRs, merges, or promotions; `supabase/migrations/` untouched (`38`).
- **Safety confirmation:** Zero production DDL/DML, zero grants/revokes, zero RLS/policy/function/trigger/publication/default-ACL changes, zero business rows/PII/IDs/secrets read or returned, zero staging/Edge/Cloudflare/R2/Vercel/DNS/OAuth changes.
- **Stop condition honored:** Stopped before Package C or B2.21I.
