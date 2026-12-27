# Stage B2.128 (V-31) — Production Seven-Table RLS Containment Design Completion (B2.21C)

**Date:** 2026-12-27 (UTC)  
**Verdict:** **READY WITH CONDITIONS** — Complete metadata inventories, full `origin/nightly` + `origin/main` application/Edge Function dependency maps, six-role authorization matrices, `integration_settings.smtp_password` analysis, helper compatibility design, corrected Package A/C1 classification, Realtime analysis, UUID dependency graph, and **12 unexecuted SQL proposal packages** (`docs/sql/proposed-production-rls/`) are complete. **Zero production or staging changes, zero business-row reads, zero aggregate data audits, zero secret values read, zero Git commits/pushes/PRs/merges/deployments.**

> **All SQL packages in `docs/sql/proposed-production-rls/` are:**  
> **PROPOSED ONLY — NOT EXECUTED** · **NOT AUTHORIZED — DO NOT EXECUTE**

---

## 1. Phase 0 — Repository & Evidence Baseline

- **Repo root:** `/home/m3tal/apps/infernal-web-private-docs`
- **Active branch / HEAD / upstream:** `fix/b2-inventory-quotes-rls-staging` @ `21003a76ba54040d4faa8d0ebf91823beed711da` tracking `origin/fix/b2-inventory-quotes-rls-staging`
- **Remote branch SHAs (read-only):**
  - `origin/nightly`: `59eba988b16fe520ed31026d2c23a092f4e8ade5` (`v1.0.18-nightly.9`, PR #180 merged)
  - `origin/rc`: `784998470ae17a581b5cd13801d3c454260586e0`
  - `origin/main`: `3abd3c6254a995fc341bd593d69e990d347ce19c`
- **Pre-existing working-tree state preserved untouched:** `staged=0`; `M docs/stage-b2-final-readiness-report.md`; `?? deno.lock`, `?? docs/stage-b2-117..123.md`, `?? docs/stage-b2-125`, `?? docs/stage-b2-126`.
- **Note on B2.21B:** No `docs/stage-b2-127*.md` file exists locally; B2.21B findings are incorporated directly from the task baseline and independently re-verified against live production metadata.
- **Readiness report index:** Highest prior entry is `116.` (`stage-b2-126`); next entry is **`117.`**.
- **Production identity & fresh advisors (`nmrnbwnyivxktbjukspu`, `Ink N Steel`, PG `17.12.0.002`, `2026-12-27 UTC`):**
  - Latest recorded migration version: **`32`** (`platform_shop_db_stats_single_scan`; 22 recorded migrations `00`, `12`–`32`; **migrations `33`–`47` absent**).
  - `pgrst.db_schemas = NULL` (default PostgREST exposes `public`).
  - `ERROR rls_disabled_in_public` (**`7`**): `inventory`, `quotes`, `clients`, `appointments`, `integration_settings`, `documents`, `communications`.
  - `WARN function_search_path_mutable` (**`4`**): `on_communication_created`, `on_appointment_changes`, `on_client_changes`, `function_base_url`.
  - `WARN extension_in_public` (**`1`**): `pg_net`.
  - `WARN anon_security_definer_function_executable` (**`7`**): `current_org_id`, `guard_crash_report_update`, `is_org_admin`, `is_platform_admin`, `on_appointment_changes`, `on_client_changes`, `on_communication_created`.
  - `WARN authenticated_security_definer_function_executable` (**`9`**): above 7 + `platform_shop_db_stats`, `platform_update_shop_user`.
  - `WARN auth_leaked_password_protection` (**`1`**).

---

## 2. Phase 1 — Complete Seven-Table Production Metadata Inventory

All 7 tables: owner=`postgres`, `rls_enabled=false`, `rls_forced=false`, `policies=0`, `replica_identity='d'` (DEFAULT/PK), `in_supabase_realtime=true`, **0 generated columns**, **0 identity columns**, **0 sequences**, **PK-only indexes**, **0 CHECK constraints**, and **identical table/column privilege exposure**: `anon`, `authenticated`, `service_role` hold all 7 table privs (`DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE`, `grantable=false`); `postgres` holds all 7 (`grantable=true`); every column grants `INSERT,REFERENCES,SELECT,UPDATE` to all 4 roles (**`1,536` total col-grant rows across 7 tables = `384 × 4`**, `1,152` non-`postgres`).

| Table | Cols | PK / FKs | Triggers (Owner `postgres`, `SECURITY DEFINER`) | Key Schema Notes |
|---|---|---|---|---|
| `inventory` | 12 | PK `id text`; FK `org_id → organizations(id) CASCADE` | None | `stock_quantity`/`minimum_quantity` `float8` |
| `quotes` | 26 | PK `id text`; FK `org_id → organizations(id) CASCADE`; single-col `client_id → clients(id) SET NULL` | None | `client_id text NULL`, `artist_id text NOT NULL` (**no FK!**), no `updated_at` |
| `clients` | 13 | PK `id text`; FK `org_id → organizations(id) CASCADE` | `on_client_changes_trigger` (`AFTER I/U/D` → `on_client_changes()`) | Referenced by **4 incoming FKs** (`appointments`, `communications`, `documents` `CASCADE`; `quotes` `SET NULL`); **no `UNIQUE (org_id,id)`** |
| `appointments` | 15 | PK `id text`; FK `org_id → organizations(id) CASCADE`; single-col `client_id → clients(id) CASCADE` | `on_appointment_changes_trigger` (`AFTER I/U/D` → `on_appointment_changes()`) | **NO `artist_id` column**; `client_id text NOT NULL` |
| `integration_settings` | 11 | PK `org_id text`; FK `org_id → organizations(id) CASCADE` | None | **Legacy `smtp_password text NULL` present** (`anon`/`authenticated` hold `I/R/S/U`!) |
| `documents` | 8 | PK `id text`; FK `org_id → organizations(id) CASCADE`; single-col `client_id → clients(id) CASCADE` | None | `uploaded_by_user_id text NOT NULL` (legacy table; **replaced on `nightly`**) |
| `communications` | 11 | PK `id text`; FK `org_id → organizations(id) CASCADE`; single-col `client_id → clients(id) CASCADE` | `on_communication_created_trigger` (`AFTER I` → `on_communication_created()`) | `client_id text NOT NULL`; `sent_at` used on soft-delete |

*(Context parent tables: `organizations` `id text`, `rls=true`; `users` `id text`, `org_id text NULL`, `role text DEFAULT 'artist'`, `is_deleted bool`, `rls=true`, **no `UNIQUE (org_id,id)`**.)*

### Production Function Security Inventory
| Function | Owner | `SECDEF` | `search_path` | `PUBLIC` / `anon` / `auth` / `sr` | Role / Exposure |
|---|---|---|---|---|---|
| `current_org_id()` | `postgres` | `true` | `public` *(no `pg_temp`)* | `T / T / T / T` | RPC-callable; does not reject empty `org_id` or `'su'` |
| `is_org_admin()` | `postgres` | `true` | `public` *(no `pg_temp`)* | `T / T / T / T` | RPC-callable; **`lower(role) IN ('su','admin','owner')`** |
| `is_platform_admin()` | `postgres` | `true` | `public` *(no `pg_temp`)* | `T / T / T / T` | RPC-callable; `lower(role) = 'su'` |
| `on_appointment_changes()` | `postgres` | `true` | **`NULL` (mutable!)** | `T / T / T / T` | Trigger (`pg_net` → `/functions/v1/sync-appointment`, **no webhook secret header!**) |
| `on_client_changes()` | `postgres` | `true` | **`NULL` (mutable!)** | `T / T / T / T` | Trigger (`pg_net` → `/functions/v1/sync-contact`, **no webhook secret header!**) |
| `on_communication_created()` | `postgres` | `true` | **`NULL` (mutable!)** | `T / T / T / T` | Trigger (`pg_net` → `/functions/v1/send-email`, **no webhook secret header!**) |
| `function_base_url()` | `postgres` | `false` | **`NULL` (mutable!)** | `F / F / F / T` | Internal helper (`postgres`, `service_role` only) |
| `platform_shop_db_stats(text)` | `postgres` | `true` | `public, pg_temp` | `F / F / T / T` | RPC; checks `is_platform_admin()` internally |
| `platform_update_shop_user(uuid,text,bool)` | `postgres` | `true` | `public, pg_temp` | `F / F / T / T` | RPC; checks `is_platform_admin()`; **`p_user_id uuid` vs `users.id text` drift!** |

---

## 3. Phase 2 — Complete Application & Edge Function Dependency Map (`origin/nightly` `59eba988`)

| Table | Flutter Client Ops (`authenticated`, zero hard `.delete()`) | Edge Functions (`service_role`) | Realtime Consumer | Offline Cache | UI Role Gate | Breaks Under 0-Policy RLS? |
|---|---|---|---|---|---|---|
| `inventory` | `inventory_service.dart`: `.stream().eq('org_id', _orgId)`, `.insert()`, `.update()`, soft-delete `.update({is_deleted:true})` | None | Yes | `IdMapper` (`SharedPreferences`) | `InventoryHubPage` gates FAB/edit/delete to `RolePermissions.isShopAdmin` (`origin/main` has **no** gate!) | Yes (all client R/W); N/A `service_role` |
| `quotes` | `quote_service.dart`: `.stream().eq('org_id', ...)`, `.stream().eq('id', ...)`, `.insert()` (fail-closed `resolveCreateIdentity`), `.update()` (fail-closed `resolveClientUuid`), soft-delete | None | Yes | `IdMapper` | None (`admin` + `artist` access `/quotes`; `origin/main` emits `'default-artist-uuid'` / `orElse: () => 1`!) | Yes (all client R/W) |
| `clients` | `client_service_supabase_impl.dart`: `.select().eq('org_id', ...)`, `.select().eq('id', ...)`, `.insert()`, `.update()`, soft-delete, `.stream().eq('org_id', ...)` | `sync-contact`, `send-email`, `private-documents`, `id-scans`, `media-storage` (`service_role`) | Yes | `IdMapper` | None (`/contacts` open to shop members) | Client R/W **yes**; Edge Functions **no** (`service_role` bypasses RLS) |
| `appointments` | `appointment_service_supabase_impl.dart`: `.select()`, `.insert()`, `.update()`, soft-delete, `.stream().eq('org_id', ...)` | `sync-appointment`, `sync-all-appointments`, `media-storage`, `private-documents` (`service_role`) | Yes | `IdMapper` | None (`/calendar` open to shop members) | Client R/W **yes**; Edge Functions **no** |
| `integration_settings` | `integration_service.dart`: `.stream(primaryKey:['org_id']).eq('org_id', ...)` (**SELECT *!**); writes via Edge Functions `save-smtp-config`, `test-smtp-connection`, `disconnect-integration`, `get-google-contacts`, `sync-all-appointments` | `save-smtp-config` (`set_shop_smtp_integration` RPC), `disconnect-integration`, `auth-google`, `send-email`, `sync-*` (`service_role` + `isAuthorizedShopCaller(…, ["admin"])`) | Yes | None (`settings_provider` caches `settings`, not `integration_settings`) | **No Flutter UI gate** on `/settings/integrations` (Edge Functions enforce `admin`!) | Client `SELECT` **yes**; Edge Functions **no** |
| `documents` *(legacy)* | **Retired on `nightly`** (`document_service.dart` fail-closed stub!). *(On `origin/main`: direct `.from('documents')` + `'uploaded_by_user_id': 'default-admin-uuid'` + public Storage bucket!)* | None (active docs use `client_documents`/`client_id_scans`!) | **No** on `nightly` | None (`IdMapper` purged `'document'` namespace!) | `router.dart` + pages enforce `RolePermissions.canAccessPrivateDocuments` (`admin` only) | `nightly`: **no**; legacy `main`: **yes** |
| `communications` | `communication_service.dart`: `.stream().eq('org_id', ...)`, `.insert()`, soft-delete `.update({is_deleted:true, sent_at:...})` | `send-email` (`service_role` + `claim_email_delivery`/`complete_email_delivery` RPCs in Mig 44) | Yes | `IdMapper` | None (`/communications` open to shop members) | Client R/W **yes**; `send-email` **no** |

*Important:* **Client `.eq('org_id', ...)` is NOT authorization** — every client table call trusts `_orgId` in the query until Postgres RLS enforces membership. All Edge Function writes/reads run via `service_role` and bypass RLS safely.

---

## 4. Phase 3 — Six-Role Authorization Matrix

Legend: **`REQUIRED`** (directly evidenced) · **`PROPOSED`** (aligned w/ staging Mig 41, needs product sign-off) · **`UNCLEAR`** · **`DENIED`**

| Table | `anon` | Shop Member (`admin`+`artist`) | `artist` | Shop `admin` | Platform `su` | `service_role` | Helper Status on Prod |
|---|---|---|---|---|---|---|---|
| `inventory` (**I-B**) | `DENIED` (all) | `S`: `REQUIRED` | `S`: `REQUIRED`; `I/U/D/RT`: `U/I/D DENIED` | `S/I/U/RT`: `REQUIRED`; `D`: `DENIED` | `DENIED` (all) | All (`REQUIRED`) | **BLOCKED** pending Pkg C |
| `quotes` (**Q-B**) | `DENIED` (all) | Own only | `S/I/U/RT` own (`artist_id=auth.uid()`): `REQUIRED`; other artist/hard `D`: `DENIED` | Org-wide `S/I/U/RT`: `REQUIRED`; hard `D`: `DENIED` | `DENIED` (all) | All (`REQUIRED`) | **BLOCKED** pending Pkg C |
| `clients` | `DENIED` (all) | `S/I/U/RT`: `PROPOSED` (Mig 41) | `S/I/U/RT`: `PROPOSED`; hard `D`: `DENIED` | `S/I/U/RT`: `REQUIRED`; hard `D`: `DENIED` | `DENIED` (all) | All (`REQUIRED`) | **BLOCKED** pending Pkg C |
| `appointments` | `DENIED` (all) | `S/I/U/RT`: `PROPOSED` (Mig 41; no `artist_id` col!) | `S/I/U/RT`: `PROPOSED`; ownership `UNCLEAR` (no col) | `S/I/U/RT`: `REQUIRED`; hard `D`: `DENIED` | `DENIED` (all) | All (`REQUIRED`) | **BLOCKED** pending Pkg C |
| `integration_settings` | `DENIED` (all) | `DENIED` | `DENIED` | `S/RT` (non-secret cols): `REQUIRED`; `I/U/D`: `DENIED` | `DENIED` | All (`REQUIRED`) | **BLOCKED** pending Pkg C |
| `documents` *(legacy)* | `DENIED` (all) | `DENIED` | `DENIED` | `S` archive: `PROPOSED`; `I/U/D`: `DENIED` (post-`nightly`) | `DENIED` | All (`REQUIRED`) | **BLOCKED** pending Pkg C |
| `communications` | `DENIED` (all) | `S/I/U/RT`: `PROPOSED` (Mig 41) | `S/I/U/RT`: `PROPOSED` (or create-only `UNCLEAR`) | `S/I/U/RT`: `REQUIRED`; hard `D`: `DENIED` | `DENIED` | All (`REQUIRED`) | **BLOCKED** pending Pkg C |

*(Note: `D` = direct hard `DELETE`, denied for all non-`service_role` roles across all 7 tables; soft-deletes use `UPDATE`.)*

---

## 5. Phase 4 — `integration_settings.smtp_password` Discrepancy Findings

1. **Classification:** **Legacy active on `origin/main` (`3abd3c62`), unused on `origin/nightly` (`59eba988`).**
   - `origin/main:supabase/functions/save-smtp-config/index.ts:74` writes `smtp_password: encryptedPass` into `integration_settings`.
   - `origin/main:supabase/functions/disconnect-integration/index.ts:74` writes `smtp_password: null` into `integration_settings`.
   - `origin/nightly`: `save-smtp-config` uses `set_shop_smtp_integration` RPC → `integration_secrets` exclusively; `disconnect-integration` deletes from `integration_secrets` and omits `smtp_password`; `send-email` & `platform-email` read `integration_secrets.smtp_password` only; Flutter `integration_service.dart` never reads or writes `smtp_password`.
2. **Immediate risk:** `anon` and `authenticated` hold `INSERT, REFERENCES, SELECT, UPDATE` on `integration_settings.smtp_password`!
3. **Can it be dropped now?** **NO** — would break deployed `origin/main` `save-smtp-config` and `disconnect-integration` Edge Functions!
4. **CRITICAL client catch on column-level `SELECT` revocation (`Package B`):** Flutter `integration_service.dart:122` uses `.stream(primaryKey: ['org_id'])`, which issues `SELECT *` on initial fetch! Revoking `smtp_password` from `authenticated` `SELECT` while `integration_service.dart` uses `.stream()` returns **`42501` / HTTP `403`**. Therefore, **before** executing Package B / D5, either (a) update `integration_service.dart` to explicit non-secret columns / view, or (b) promote `nightly` Edge Functions to prod and drop `integration_settings.smtp_password` in a follow-up compatibility migration!

---

## 6. Phase 5 — Corrected C1 Assessment (`Package A`)

What Package A (`REVOKE ALL ... FROM PUBLIC, anon, authenticated` + minimum grants) **actually accomplishes vs. does NOT**:
- **A. Anonymous containment:** **YES** — completely removes `PUBLIC`/`anon` table & column access (zero data exposure via REST; Realtime emits empty `401` envelopes only).
- **B. Excess authenticated privileges:** **YES** — removes `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER` on all 7 tables and `INSERT`/`UPDATE` on `integration_settings`.
- **C. Authenticated cross-tenant containment:** **NO** — **revoking privileges while RLS remains disabled does NOT isolate organizations or roles!** Packages **C + D1–D7** are strictly required.
- **D. `service_role` continuity:** **PRESERVED** (`GRANT ALL ... TO service_role`).
- **E. Trigger execution continuity:** **PRESERVED** (triggers owned by `postgres`).
- **F. Realtime containment:** **PARTIAL** — stops `anon` row leakage, NOT authenticated cross-tenant leakage until RLS (`D1`–`D7`) is enabled.
- **Zero-downtime status:** Safe to execute **before** `nightly → rc → main` promotion (zero legitimate client uses `anon`, hard `DELETE`, or direct `integration_settings` writes).

---

## 7. Phases 6–9 — Design Summary (RLS, Helpers, Realtime, Identifiers)

- **Helpers (`Package C`):** Deploys the 4 hardened Migration 36 functions verbatim (`current_shop_org_id`, `current_shop_admin_org_id`, `is_shop_member`, `is_shop_admin`) with `SET search_path = public, pg_temp`, `REVOKE ... FROM PUBLIC, anon`, `GRANT EXECUTE ... TO authenticated, service_role`. Already cast `u.id::text = (SELECT auth.uid())::text` — **works on prod's `text` `users.id` immediately** with zero silent change to legacy `is_org_admin()`!
- **Per-table RLS (`Packages D1–D7`):** Individual file per table (no generic blanket policy); `D1` (`inventory` I-B), `D2` (`quotes` Q-B w/ interim `::text` cast), `D3` (`clients` Mig 41 shop-member RW `PROPOSED`), `D4` (`appointments` Mig 41 shop-member RW `PROPOSED`, no `artist_id` col), `D5` (`integration_settings` Mig 42 admin-only `SELECT` w/ `smtp_password` excluded), `D6` (`documents` legacy admin-only read-only archive post-`nightly`), `D7` (`communications` Mig 41 shop-member RW `PROPOSED`).
- **Realtime (`Package E`):** 6 tables actively consumed by `.stream()` (keep post-RLS); legacy `documents` unconsumed on `nightly` (candidate for publication drop post-`nightly`); `replica_identity='d'` adequate for `INSERT`/soft-delete `UPDATE`; `anon` `401` metadata-envelope limitation documented.
- **Identifiers & Migration Dependencies (`Package F`):** **RLS does NOT need to wait for `text → uuid` conversion!** All `D1`–`D7` policies operate on prod's existing `text` IDs via `::text` comparisons. `Package F` (maintenance window + verified backup + clone rehearsal) converts `users.id`, `clients.id`, `appointments.{id,client_id}`, `communications.{id,client_id}`, `documents.{id,client_id}`, `inventory.id`, and `quotes.{id,client_id,artist_id}` in dependency order, adds `UNIQUE (org_id,id)` on `clients` & `users`, and upgrades `quotes` FKs to composite `ON DELETE RESTRICT`. *(Bonus note: existing prod RPC `platform_update_shop_user(p_user_id uuid,...)` already expects `uuid`!)*.

---

## 8. Recommended Execution Sequence & Rollout Ordering (`nightly → rc → main`)

1. **Package A** *(immediate, zero downtime, safe before app rollout)* — removes `PUBLIC`/`anon` + excess `authenticated` privs on all 7 tables.
2. **Separate Read-Only Aggregate Audit** *(outside B2.21C)* — check `'owner'` roles, malformed/placeholder IDs (`'default-artist-uuid'`, `'default-admin-uuid'`), orphan/cross-org FKs, `users.id ↔ auth.users.id`.
3. **Package C** *(zero downtime)* — deploy 4 hardened Migration 36 helpers (resolve `'owner'` rows first if > 0!).
4. **Release Promotion (`nightly` `59eba988` → `rc` → `main`) + Vault/Mig 44 Webhook Secret Coordination + `integration_service.dart` non-secret select fix** — mandatory **before** `D2` (Q-B), `D5`/`B` (`smtp_password`), `D6` (`documents` retirement), and webhook Edge Functions (`send-email`, `sync-appointment`, `sync-contact` require `INTERNAL_WEBHOOK_SECRET`!).
5. **Packages D1–D7** *(per-table atomic transactions; `D1` & `D3` & `D4` & `D7` can run immediately after `C` + `'owner'` decision; `D2` & `D6` after `nightly` rollout; `D5` + `B` after `integration_service.dart` non-secret select or `smtp_password` drop)*.
6. **Package E** *(optional)* — drop retired legacy `documents` from `supabase_realtime` after `nightly` rollout.
7. **Package F** *(separate maintenance window, backup + clone rehearsal required)* — `text → uuid` + composite FKs.

**Rollback principle:** NEVER disable RLS or restore `PUBLIC`/`anon`/`DELETE`/`TRUNCATE`/`smtp_password` grants as a routine rollback. Policy predicates may be refined in-place; `Package F` is irreversible post-commit without PITR/logical snapshot restore.

---

## 9. SQL Proposal Files Created (`docs/sql/proposed-production-rls/`)

None placed in `supabase/migrations/`; all stamped `PROPOSED ONLY — NOT EXECUTED` / `NOT AUTHORIZED — DO NOT EXECUTE`:
- [A-seven-table-privilege-containment.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/A-seven-table-privilege-containment.sql)
- [B-integration-credential-column-protection.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/B-integration-credential-column-protection.sql)
- [C-helper-function-compatibility.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/C-helper-function-compatibility.sql)
- [D1-inventory-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D1-inventory-rls.sql)
- [D2-quotes-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D2-quotes-rls.sql)
- [D3-clients-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D3-clients-rls.sql)
- [D4-appointments-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D4-appointments-rls.sql)
- [D5-integration-settings-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D5-integration-settings-rls.sql)
- [D6-documents-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D6-documents-rls.sql)
- [D7-communications-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D7-communications-rls.sql)
- [E-realtime-isolation.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/E-realtime-isolation.sql)
- [F-identifier-migration-dependencies.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/F-identifier-migration-dependencies.sql)

---

## 10. Safety Confirmation

- **Production (`nmrnbwnyivxktbjukspu`):** Read-only metadata & security advisors ONLY. Zero DDL, DML, grants/revokes, RLS, policies, functions, triggers, publications, business-row reads, aggregate data audits, or secret inspections.
- **Staging (`lciosyezfsmbyyxhbonn`):** Untouched in B2.21C.
- **Git / Deployments:** Zero commits, pushes, PRs, merges, branch switches/promotions, or deployments.
