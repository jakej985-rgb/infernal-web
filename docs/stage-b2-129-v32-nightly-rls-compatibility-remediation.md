# Stage B2.129 (V-32) — Nightly RLS Compatibility Remediation & Validation (B2.21D)

**Date:** 2026-12-27 (UTC)  
**Verdict:** **READY WITH CONDITIONS** — Nightly `integration_settings` explicit non-secret column projection is implemented and verified (`flutter analyze` clean, `284/284` Flutter tests, `143/143` Deno tests, `m3tal-review` **`A 100/100`** / **`A 100/100`**), and **all 12 proposed SQL packages (`A`, `B`, `C`, `D1`–`D7`, `E`, `F`) executed cleanly (`74/74 PASS`) in a disposable PostgreSQL 17 container (`--network none`, `--rm`)**. Product policies **`C-1`**, **`A-1`**, and **`M-1`** were explicitly approved in B2.21E. Production rollout remains conditioned on: (1) operator authorization & PR/promotion of `fix/b2-rls-compatibility` (`nightly` → `rc` → `main`), (2) aggregate-only production data audit, (3) Migration 44 / Vault webhook secret coordination & legacy AES-256-CBC → AES-256-GCM SMTP re-save notice, and (4) restored production-clone rehearsal for `Package F`. **Zero production or staging changes occurred.**

---

## 1. Baseline & Working-Tree State

- **Dedicated branch created cleanly from `origin/nightly`:** `fix/b2-rls-compatibility` @ `59eba988b16fe520ed31026d2c23a092f4e8ade5` (tree identical to prior `21003a76ba54040d4faa8d0ebf91823beed711da`; zero files lost or modified on switch).
- **Remote branch SHAs:** `origin/nightly` `59eba988b16fe520ed31026d2c23a092f4e8ade5` (`v1.0.18-nightly.9`), `origin/rc` `784998470ae17a581b5cd13801d3c454260586e0`, `origin/main` `3abd3c6254a995fc341bd593d69e990d347ce19c`.
- **Pre-existing local files preserved untouched:** `deno.lock`, `docs/stage-b2-117..123.md`, `125`, `126`, `128`, `docs/sql/proposed-production-rls/` (only Package B header comment corrected), and prior lines in `docs/stage-b2-final-readiness-report.md`.
- **Source files changed/added in B2.21D:**
  - Modified: [integration_service.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/core/services/integration_service.dart)
  - Added: [integration_service_projection_test.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/test/shared/core/services/integration_service_projection_test.dart)
  - Updated comment only: [B-integration-credential-column-protection.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/B-integration-credential-column-protection.sql)

---

## 2. `integration_settings` Explicit Projection Fix & Repository `SELECT *` Audit

- **Root cause confirmed in dependency source:** `supabase-2.13.0/lib/src/supabase_stream_builder.dart:250` hardcodes `_queryBuilder.select()` (`SELECT *`). Calling `.stream(primaryKey: ['org_id'])` on `integration_settings` fails with `HTTP 403 / 42501` once `smtp_password` column `SELECT` is revoked (Package B / D5).
- **Fix implemented in `integration_service.dart`:**
  - Added explicit allowlist `kIntegrationSettingsPublicColumns` / `kIntegrationSettingsPublicSelect` (`org_id,type,google_connected,google_email,google_scopes,smtp_connected,smtp_host,smtp_port,smtp_user,updated_at` — zero credential columns).
  - Replaced `.stream(primaryKey: ['org_id'])` with explicit `.select(kIntegrationSettingsPublicSelect).eq('org_id', orgId).maybeSingle()` plus a Realtime `onPostgresChanges` listener scoped to `org_id=eq.$orgId` that re-fetches via the explicit projection on change and cleans up via `client.removeChannel(channel)` on cancel.
  - Added `IntegrationService.mapRowToConfig` ignoring any unexpected keys (incl. `smtp_password`, `google_refresh_token`), epoch guard against late async emissions after cancel, and error propagation (`controller.addError`) instead of silently substituting `IntegrationConfig.empty()`.
  - Added optional constructor DI (`fetchConfig`, `subscribeChanges`) preserving `IntegrationService(ref)` and `integration_service.g.dart` hash.
- **Remaining broad `.select()` / `.stream()` references in `app/lib/` (all non-credential tables — safe for Package A/D1–D7, though explicit projections are optional future hardening):**
  - `auth_service.dart:455`, `user_service.dart:29,45,57` (`users` — confirm no sensitive columns added)
  - `appointment_service_supabase_impl.dart:24,47,145,166` (`appointments` — no credential cols)
  - `client_service_supabase_impl.dart:25,48,128,149` (`clients` — no credential cols)
  - `communication_service.dart:29` (`communications` — no credential cols)
  - `inventory_service.dart:29` (`inventory` — no credential cols)
  - `quote_service.dart:87,107` (`quotes` — no credential cols)
  - `settings_service.dart:33` (`settings` — no credential cols)
  - `org_labels_provider.dart:11` (`organizations` — no credential cols)
  - **Zero** remaining broad `integration_settings` queries anywhere in `app/`!

---

## 3. SMTP Credential Migration Compatibility (`smtp_password` NOT Dropped)

> **Correction to B2.21C:** Reading exact `origin/main` lines proved `origin/main:supabase/functions/save-smtp-config/index.ts:71-76` writes `smtp_password` to **`integration_secrets`**, **NOT** `integration_settings` (though it lacked caller-role checks!). Only `origin/main:supabase/functions/disconnect-integration/index.ts:74` writes `smtp_password: null` to **`integration_settings`**.

| Component | `origin/main` (`3abd3c62`) | `origin/nightly` (`59eba988`) + B2.21D | Required Transition |
|---|---|---|---|
| Flutter `integration_service.dart` | `.stream()` (`SELECT *`), no projection | Explicit 10-col `.select()` + Realtime re-fetch | Promote `nightly` + B2.21D **before** Package B / D5 |
| `save-smtp-config` | Writes `integration_secrets` w/ **AES-256-CBC** + hardcoded fallback salt; **NO caller-role/org check** | `isAuthorizedShopCaller(["admin"])`, DNS-pinning, **AES-256-GCM**, `set_shop_smtp_integration` atomic RPC | Promote `nightly` + Mig 44; set `SMTP_ENCRYPTION_KEY >= 16` |
| `disconnect-integration` | Writes **`integration_settings.smtp_password: null`**; **NO caller-role/org check** | `isAuthorizedShopCaller(["admin"])`, deletes `integration_secrets`, omits `smtp_password` | Promote `nightly` **before** ever dropping `integration_settings.smtp_password` |
| `test-smtp-connection` | Legacy (no role check check) | `isAuthorizedShopCaller(["admin"])` + SSRF/DNS pinning | Promote `nightly` |
| `integration_secrets` | AES-256-CBC ciphertext w/ fallback salt | **AES-256-GCM only — explicitly rejects legacy CBC!** *(verified by `integration_security_test.ts`!)* | **Breaking transition:** existing prod shops must re-save SMTP password (or run a one-time re-encryption job) when `nightly` `send-email` deploys |

- **When Package B & D5 are safe:** Immediately after B2.21D `integration_service.dart` is promoted to production (`nightly` → `rc` → `main`) — `smtp_password` stays on `integration_settings` for `service_role` until `nightly`'s `disconnect-integration` is live on prod, then dropping the column is a separate future migration.
- **Unverified:** Whether currently deployed production Edge Function bundles match `origin/main` verbatim (requires separate read-only Edge Function deployment inspection, out of scope here).

---

## 4. Webhook Trigger / Edge Function Compatibility

| Trigger / Function | Current Production Contract | `origin/nightly` Contract | Deployment Dependency | Validation |
|---|---|---|---|---|
| `on_client_changes()` → `sync-contact` | `SECDEF`, mutable `search_path`, `PUBLIC`/`anon` exec, **no `x-webhook-secret` header** | `verifyWebhookRequest(INTERNAL_WEBHOOK_SECRET)` (`>= 32` UTF-8 bytes), `consume_integration_delete_event` RPC | Vault `integration_webhook_secret` + Edge `INTERNAL_WEBHOOK_SECRET` + Migration 44 **atomic with deploy** | `integration_security_test.ts` (`11/11 PASS`) |
| `on_appointment_changes()` → `sync-appointment` | Same as above | Same as above + `consume_integration_delete_event` | Same as above | `integration_security_test.ts` |
| `on_communication_created()` → `send-email` | Same as above; `main` `send-email` has **no webhook auth**, no `org_id` filter on `clients`, no idempotency | `verifyWebhookRequest` + `claim_email_delivery` / `complete_email_delivery` (`email_delivery_claims`) + AES-256-GCM | Same + Migration 44 `email_delivery_claims` + **CBC → GCM re-save caveat** | `integration_security_test.ts` |
| `sync-all-appointments` / `get-google-contacts` | Legacy JWT check | `isAuthorizedShopCaller(callerProfile, orgId, ["admin"])` | Promote `nightly` (`auth-google` requires `oauth_state_nonces` + `GOOGLE_OAUTH_STATE_SECRET`) | Static verified |
| `disconnect-integration` | No role check; writes `smtp_password: null` | `isAuthorizedShopCaller(["admin"])`, omits `smtp_password` | Promote `nightly` | Static verified |

- **Required Vault/secret names (do NOT read/create in B2.21D):** Vault secret `integration_webhook_secret` (`>= 32` UTF-8 bytes) matching Edge Function secret `INTERNAL_WEBHOOK_SECRET`.
- **Exact transition order:** (1) Provision Vault + Edge `INTERNAL_WEBHOOK_SECRET` → (2) Apply Migration 44 (`email_delivery_claims`, `integration_delete_events`, `oauth_state_nonces`, hardened triggers w/ `x-webhook-secret` + `REVOKE FROM PUBLIC,anon,authenticated`) → (3) Deploy `nightly` `send-email`, `sync-appointment`, `sync-contact` (and `disconnect-integration`, `save-smtp-config`, `test-smtp-connection`) → (4) Verify rejected missing/wrong webhook secret (`401`) and authorized round-trip on staging clone/staging before prod.

---

## 5. Product Policy Decision Sheet (Approved in B2.21E)

> **Recorded Approval (B2.21E, 2026-12-27 UTC):** The user explicitly approved **`C-1`**, **`A-1`**, and **`M-1`** for the proposed production policy design (no production SQL executed in B2.21D or B2.21E).

| Table | Approved Option (Matches Staging Mig 41 & Current UI) | Status | Alternative(s) Not Selected | Schema Dependency |
|---|---|---|---|---|
| **`clients`** | **Option C-1:** Active shop members (`admin` + `artist`) `SELECT`/`INSERT`/`UPDATE` (incl. soft-delete via `UPDATE`) within org; hard `DELETE` denied; platform `su` excluded; cross-tenant denied; `service_role` retains required trusted access | **APPROVED (B2.21E)** | C-2 (admin-only soft-delete); C-3 (admin-only writes) | None (works on current `text` schema) |
| **`appointments`** | **Option A-1:** Active shop members `SELECT`/`INSERT`/`UPDATE` within org; hard `DELETE` denied; no artist ownership policy; do **not** add `artist_id` or alter schema; platform `su` excluded; cross-tenant denied; `service_role` retains required trusted access | **APPROVED (B2.21E)** | A-2 (artist ownership — deferred) | None (works on current `text` schema) |
| **`communications`** | **Option M-1:** Active shop members `SELECT`/`INSERT`/`UPDATE` within org; hard `DELETE` denied; trusted email sending remains `service_role`-only; platform `su` excluded; cross-tenant denied; `service_role` retains required trusted access | **APPROVED (B2.21E)** | M-2 (artists insert-only); M-3 (admin-only) | None (Mig 44 `email_delivery_claims` stays `service_role`-only) |

*(Hard `DELETE` stays denied for normal roles on all three; `su` excluded from all three. Package D3, D4, and D7 already implement C-1, A-1, and M-1 verbatim.)*

---

## 6. Disposable PostgreSQL 17 SQL Package Validation (`74/74 PASS`)

- **Environment:** Isolated disposable container `postgres:17` (`--network none`, `--rm`), reconstructed exact production metadata schema (`text` IDs, `anon`/`authenticated`/`service_role`, `auth.uid()` stub, `net.http_post()` stub, `supabase_realtime`, 3 triggers, synthetic Shop A/B admin/artist/artist2 + `su` rows — zero prod rows).
- **Honest environment limitation:** `public.ecr.aws/supabase/postgres:17.12.0.002` required Supabase's custom entrypoint/bootstrap flags so vanilla `postgres:17` was used with minimal `auth`/`net`/`supabase_realtime` stubs; PostgREST HTTP layer and GoTrue JWT issuance were not emulated (already verified live on staging for `46`/`47` in B2.20Y). `Package F` ran against zero-anomaly synthetic UUID data — real prod clone rehearsal remains mandatory.

| Package | Precond | Executed | Idempotent | Role / Tenant / `su` Tests | Rollback Verified | Result |
|---|---|---|---|---|---|---|
| `A-seven-table-privilege-containment.sql` | OK | OK | OK | `anon` denied on all 7 tables | No `anon` re-grant | **PASS** |
| `B-integration-credential-column-protection.sql` | OK | OK | OK | `SELECT *` → `42501`; 10-col `SELECT` OK; `service_role` keeps `smtp_password` | Prohibited to re-grant `smtp_password` | **PASS** |
| `C-helper-function-compatibility.sql` | OK | OK | OK | `su` excluded; `D1` before `C` aborts cleanly | `DROP` blocked while `D` policies exist | **PASS** |
| `D1-inventory-rls.sql` | OK | OK | OK | Artist `S=1`, `I`/`U` denied; Admin `U` OK, hard `D` denied; `su=0` | RLS disable prohibited | **PASS** |
| `D2-quotes-rls.sql` | OK | OK | OK | Artist1 sees own (`1`), not Artist2; reassign denied; Admin sees `2`; `su=0` | RLS disable prohibited | **PASS** |
| `D3-clients-rls.sql` | OK | OK | OK | Artist `S=1`, `U`+trigger OK; hard `D` denied; Shop B `1`; `su=0` | RLS disable prohibited | **PASS** |
| `D4-appointments-rls.sql` | OK | OK | OK | Artist `S=1`, `U`+trigger OK; hard `D` denied; Shop B `1`; `su=0` | RLS disable prohibited | **PASS** |
| `D5-integration-settings-rls.sql` | OK | OK | OK | Admin `S=1` (10 cols); Artist `0`; `su=0` | RLS disable prohibited | **PASS** |
| `D6-documents-rls.sql` | OK | OK | OK | Admin `S=1`, `U` denied (RO archive); Artist `0`; `su=0` | RLS disable prohibited | **PASS** |
| `D7-communications-rls.sql` | OK | OK | OK | Artist `S=1`, `U`+trigger OK; hard `D` denied; Shop B `1`; `su=0` | RLS disable prohibited | **PASS** |
| `E-realtime-isolation.sql` | OK | OK | N/A | `documents` dropped from `supabase_realtime` | Re-add keeps RLS on & `anon` denied | **PASS** |
| `F-identifier-migration-dependencies.sql` | OK | OK | N/A | `VALIDATE` composite FKs OK; cross-org `client_id`/`artist_id` rejected; post-uuid Q-B OK | Irreversible post-commit w/o backup | **PASS** (synthetic clean data) |

---

## 7. Test & Review Summary

- **`flutter analyze`:** **`No issues found! (7.7s)`**
- **Full `flutter test`:** **`284 / 284 passed`** (`+6` new tests in `integration_service_projection_test.dart`, `+1` `resolveClientUuid` from B2.20Z on top of `277`).
- **Full Deno CI + `integration_security_test.ts`:** **`143 / 143 passed`** (`17` alerts + `65` media-storage + `26` private storage/audit + `24` Worker broker + `11` `integration_security_test.ts --allow-net=127.0.0.1`).
- **`m3tal-review pr-review --base=origin/nightly`:** **`APPROVED`** — Security/Bug Gate **`A` (100/100)**, Overall **`A` (100/100)**, `0` Critical, `0` High, `0` Medium, `0` Low/Style, `0` Suggestions.
- **Disposable PG 17 validator:** **`74 / 74 passed`**.

---

## 8. Corrected Rollout Sequence (`nightly → rc → main`)

1. **Product sign-off (`DONE` in B2.21E):** `clients` **`C-1`**, `appointments` **`A-1`**, and `communications` **`M-1`** approved (active `'owner'` role disposition still checked in Step 4).
2. **PR & merge `fix/b2-rls-compatibility` → `nightly`** (separate authorization required; not performed here).
3. **Execute `Package A` on prod** *(immediate, zero downtime, can precede app promotion; stops `anon` + excess grants, NOT cross-tenant isolation)*.
4. **Separate aggregate-only production data audit** (`count(*)` only: `'owner'` roles, non-UUID/placeholder IDs, FK orphans, `users.id ↔ auth.users.id`).
5. **Execute `Package C` on prod** (hardened Migration 36 helpers, after `'owner'` resolution).
6. **Execute `D1` (inventory), and `D3`/`D4`/`D7` once product policy signed off** *(text-ID compatible; zero need to wait for `Package F`!)*.
7. **Promote `nightly` (incl. PR #180 + B2.21D) → `rc` → `main` + verify deployed client** *(mandatory **before** `D2`, `B`, `D5`, `D6`, and webhook Edge Functions!)*. *(Update project wiki after future `rc → main` promotion.)*
8. **Coordinate Migration 44 / Vault (`integration_webhook_secret`) / Edge `INTERNAL_WEBHOOK_SECRET` + deploy `nightly` Edge Functions** (communicate **AES-256-CBC → AES-256-GCM** SMTP re-save requirement!).
9. **Execute `B` + `D5` (`integration_settings`), `D2` (`quotes` Q-B), and `D6` (`documents` RO archive)**; optionally drop `documents` from Realtime (**`Package E`**) and later drop `integration_settings.smtp_password` once `nightly` `disconnect-integration` is verified live.
10. **Separate maintenance window (`Package F`)** after verified backup + restored prod-clone rehearsal.

---

## 9. Authorization Boundaries Confirmed

- **Production (`nmrnbwnyivxktbjukspu`):** Zero DDL, DML, grants, RLS, policies, functions, triggers, publication changes, business-row reads, aggregate audits, or secret reads/changes.
- **Staging (`lciosyezfsmbyyxhbonn`):** Untouched.
- **Cloudflare / R2 / Vercel / DNS / Worker / Edge Function deploys:** Zero changes.
- **Git:** Dedicated local branch `fix/b2-rls-compatibility` only; zero commits, pushes, PRs, merges, tags, or promotions to `rc`/`main`.
