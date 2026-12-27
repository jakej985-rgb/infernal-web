# Stage B2.139 (V-42) — Master Production Security Remediation Plan (B2.22)

**Date:** 2026-12-27 (UTC)  
**Target Production Project:** `Ink N Steel` (`nmrnbwnyivxktbjukspu`, `us-east-2`, PostgreSQL `17.12.0.002`, `ACTIVE_HEALTHY`)  
**Staging Project (Read-Only Verified):** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PostgreSQL `17.12.0.010`, `pg_net 0.20.4`, `38` migrations through `47`)  
**Branch / HEAD:** `fix/b2-rls-compatibility` @ `3d62e8b8169d1a64e1475f7b3c6cfbe71f967757`  
**Release Flow:** `nightly` (`a1ebf164`) → `rc` (`78499847`) → `main` (`3abd3c62`)  
**Master Readiness Verdict:** **`READY WITH CONDITIONS — RELEASE PROMOTION & OPERATOR DECISIONS GATE EXECUTION`**  
**Execution Status:** **ZERO production or staging mutations executed.** *All remaining SQL packages (`D2`, `B`, `D5`, `D6`, `D7`, `E`, `F`, `Mig 40`, `Mig 44`) and newly created read-only verification scripts were NOT executed against production.*

---

## 1. Executive Summary

This master plan coordinates **all seven remaining production security remediation workstreams** (`D2`, `D5 + B`, `D6`, `D7`, `E`, `F`, and `Migration 40 + 44`) into one dependency-ordered campaign. **Critical overarching discovery:** `D2` (`quotes`), `B + D5` (`integration_settings`), `D6` (`documents`), and `D7` (`communications`) **all share one hard upstream release prerequisite** — promoting `origin/nightly` (`>= a1ebf164`) → `rc` → `main` before database cutover — because `origin/main` (`3abd3c62`) and `origin/rc` (`78499847`) still emit `'default-artist-uuid'` (`quotes`), `.stream()` `SELECT *` (`integration_settings`), and `'default-admin-uuid'` public-bucket uploads (`documents`), plus unauthenticated webhook Edge Functions (`send-email`, `sync-appointment`, `sync-contact`).

All **8 missing read-only preflight/postflight/verify SQL scripts** have been authored and validated together inside a single full-stack disposable PostgreSQL 17 suite (`C → D1 → D3 → D4 → D2 → B → D5 → D6 → D7 → E → F`: **`38 / 38 PASS`**, `0` leftover containers), alongside **`flutter analyze` (`No issues found!`)**, **`flutter test` (`284 / 284 PASS`)**, **Deno Edge tests (`137 / 137 PASS`)**, and **Deno Worker tests (`24 / 24 PASS`)**.

---

## 2. Production Baseline & Git State (`2026-12-27T05:54:52.862704+00:00`)

- **Git baseline:** `fix/b2-rls-compatibility` @ `3d62e8b8169d1a64e1475f7b3c6cfbe71f967757`; `staged=0`, `modified=1`, `untracked=44` (prior to 8 new SQL scripts + this report), `stash=0`, `supabase/migrations/`=`38`.
- **Remote branch refs:** `origin/nightly` `a1ebf1643db7d91bac6394fc3118358671db763c`, `origin/rc` `784998470ae17a581b5cd13801d3c454260586e0`, `origin/main` `3abd3c6254a995fc341bd593d69e990d347ce19c`.
- **Extensions & Vault on production:** `pg_net=0.20.3`, `pgcrypto=1.3`, `supabase_vault=0.3.1`, **`vault_secret_count=0`**.
- **Absent nightly/staging tables on production:** `integration_delete_events`, `oauth_state_nonces`, `email_delivery_claims`, `broker_audit_logs`, `media_objects`, `id_scans`, `private_documents`. **Present:** `public.integration_secrets` (`1` row, `rls=true`, `qual=false` policy, **but excess `anon`/`authenticated` `arwdDxtm` grants remain**).
- **Completed production packages (all verified live, zero drift):**
  - **Package A:** `PUBLIC`/`anon` zero privileges across all 7 target tables.
  - **Package C:** 4/4 hardened helpers (`f39ca6f2b6d83db1c7601387e9b07bb9`).
  - **D1 (`inventory`):** `rls=true`, `rls_forced=false`, `3` policies (`56189752c1d88af721df4af79f7778fd`).
  - **D3 (`clients`):** `rls=true`, `rls_forced=false`, `3` policies (`f7f263271f48897b176364d763d5d1ac`).
  - **D4 (`appointments`):** `rls=true`, `rls_forced=false`, `3` policies (`84042bfc69a86216b8f7537a738a4357`).
- **Remaining 4 RLS-disabled target tables:** `quotes` (`26` cols, `2` rows), `integration_settings` (`11` cols, `1` row), `documents` (`8` cols, `0` rows), `communications` (`11` cols, `0` rows).
- **Triggers & Realtime:** `all_7_triggers_hash = 6f873d2295fc450748e25ff278ae492c`, `realtime_pub_hash = 346df9994aeb220bdbc3830d112458c2` (`11` published tables: 7 targets + `organizations`, `requests`, `settings`, `users`).
- **Storage buckets:** `documents` (`public: true`, `0` objects, `0` `storage.objects` policies).
- **Staging status (read-only):** `lciosyezfsmbyyxhbonn`, PG `17.12`, `pg_net 0.20.4`, `38` migrations (`40`–`47` applied), `vault_secret_count=2`, all 9 Mig 36–47 tables present.

---

## 3. Workstream Dependency Graph & Matrix

```mermaid
flowchart TD
  REL["Release Gate: Promote nightly (>= a1ebf164) -> rc -> main"]
  DEC_SU["Operator Decision: 2 su-owned prod quotes (service_role-only)"]
  DEC_SMTP["Operator Decision: SMTP CBC->GCM re-entry vs one-time script"]
  DEC_D7["Operator Decision: Confirm M-1 / Mig 40+44 webhook rollout"]
  BK["Verified PITR / Logical Backup + Clone Rehearsal"]

  A["Pkg A (LIVE)"] --> C["Pkg C (LIVE)"]
  C --> D1["D1 inventory (LIVE)"]
  C --> D3["D3 clients (LIVE)"]
  C --> D4["D4 appointments (LIVE)"]

  C --> D2["D2 quotes (Q-B)"]
  REL --> D2
  DEC_SU --> D2

  C --> BD5["Pkg B + D5 integration_settings"]
  REL --> BD5
  DEC_SMTP --> M40["Mig 40 -> Mig 44 + Vault + Nightly Edge"]

  C --> D6["D6 documents (read-only archive)"]
  REL --> D6

  C --> D7["D7 communications (M-1)"]
  M40 --> D7
  DEC_D7 --> M40

  D2 --> E["Pkg E Realtime Isolation Audit / Drop legacy docs"]
  BD5 --> E
  D6 --> E
  D7 --> E

  D2 --> F["Pkg F UUID + Composite FKs (IRREVERSIBLE)"]
  D6 --> F
  D7 --> F
  BK --> F
  REL --> F
```

| Workstream | Prerequisites | Blocking Dependencies | Code Changes Needed | SQL Changes | Staging Validation | Prod Exec Requirements | Rollback Method |
|---|---|---|---|---|---|---|---|
| **D2 (`quotes`)** | Pkg A, C | `nightly → rc → main` (`default-artist-uuid`); `su` quote ack | Already on `nightly` | `D2-quotes-rls.sql` | Live Mig 47 Q-B tests | CLI v3.8.0 + pre/post | Never disable RLS; adjust policies forward |
| **B + D5 (`integration_settings`)** | Pkg A, C | `nightly → rc → main` (`.select(10 cols)`); CBC→GCM SMTP plan | Already on `nightly`; optional UI guard | `B-*.sql` + `D5-*.sql` + optional `integration_secrets` `REVOKE` | Mig 42 + explicit 10-col | CLI v3.8.0 + pre/post; retain `smtp_password` col | Keep column; roll forward app |
| **D6 (`documents`)** | Pkg A, C | `nightly → rc → main` (retires `DocumentService`) | Already retired on `nightly`; Storage bucket privacy separate | `D6-documents-rls.sql` + separate bucket `public=false` | Mig 37–38 + R2 broker E2E | CLI v3.8.0 + pre/post | Never disable RLS; keep legacy R2 fallback |
| **D7 (`communications`)** | Pkg A, C | Coordinate w/ **Mig 40 + Mig 44** + Vault + nightly `send-email` | Already on `nightly` | `D7-communications-rls.sql` | Mig 41 + 40 + 44 + Track D | CLI v3.8.0 + pre/post | Never disable RLS; policy-only adjust |
| **Mig 40 → Mig 44 (Webhooks)** | Vault + secrets (`>=32B`) | `SMTP_ENCRYPTION_KEY`, `INTERNAL_WEBHOOK_SECRET`, `ALLOWED_ORIGINS` | Already on `nightly` | `40_*.sql` → `44_*.sql` (**BOTH required!**) | Already live on staging | Separate secret/Vault/Edge deploy auth | Re-save CBC? No — keep backup key offline until verified |
| **E (Realtime)** | D1–D7 live | Drop legacy `documents` only post-`nightly` | Already fixed on `nightly` (PR #176–#179) | Optional `DROP TABLE documents` from `supabase_realtime` | 2-org Chromium WS frame test | Read-only verify + optional drop | `ALTER PUBLICATION ... ADD TABLE` (only w/ RLS on) |
| **F (UUID + Composite FKs)** | D1–D7 + `nightly` live | PITR/logical backup + clone dry-run + `0` anomalies | Drop `::text` cast in Q-B policies | `F-*.sql` (`NOT VALID` → `VALIDATE`) | Staging Mig 46–47 already UUID | Separate maintenance window + backup | **Pre-COMMIT auto-rollback; post-COMMIT PITR only** |

---

## 4. D2 — `public.quotes` (Model Q-B) Readiness & Conditions

- **Status:** **`READY WITH CONDITIONS`** (full report in [stage-b2-138-v41-production-quotes-rls-readiness.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-138-v41-production-quotes-rls-readiness.md)).
- **SQL:** [D2-quotes-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D2-quotes-rls.sql) (`7500eeca609c22d237e55d9269dd739f4bfd96d1fb6b91fcca651e6976c1431f`), PG 17 tested `39/39 PASS`.
- **Two open gates (zero modifications made to production data):**
  1. Promote `origin/nightly` (`>= a1ebf164`) → `rc` → `main` (eliminates `'default-artist-uuid'` / `orElse: () => 1`).
  2. Explicit user decision on the **2 `su`-owned production quotes** (`1` active, `1` soft-deleted; `0` active org `admin`/`artist`): under Q-B both become `service_role`-only without deleting, reassigning, or changing `org_id`.

---

## 5. D5 + Package B — `integration_settings` & SMTP Credential Migration Plan

- **Verified live production credential format (aggregate/metadata ONLY — zero values/ciphertexts read!):**
  - `public.integration_settings`: `1` row, `smtp_connected=true`, `google_connected=false`, **`smtp_password` is `NULL` (`0` non-null)**.
  - `public.integration_secrets`: `1` row, `smtp_password` non-null (`1`), **`len=97`, `has_colon=true`**, **`secrets_smtp_pw_format_cbc_colon=1`, `secrets_smtp_pw_format_gcm_v1=0`** (confirmed **legacy AES-256-CBC** `32-hex IV : 64-hex ciphertext`!). `google_refresh_token=0`, `google_access_token=0`.
  - **Bonus finding:** `public.integration_secrets` has `rls=true` and `Block all client access` (`qual=false`), **but `anon` and `authenticated` still hold table-level `arwdDxtm` grants** — recommend a separate defense-in-depth `REVOKE ALL ON TABLE public.integration_secrets FROM PUBLIC, anon, authenticated;`.
- **Encryption incompatibility (confirmed from source):**
  - `origin/main` `save-smtp-config`/`send-email`: `SHA-256(SMTP_ENCRYPTION_KEY)` + **AES-256-CBC** (`iv:ct`).
  - `origin/nightly` `integration_security.ts:229`: `HKDF-SHA256` + **AES-256-GCM** (`gcm:v1:iv:ct`), **explicitly rejects** legacy CBC ciphertexts!
- **Recommended Credential Migration Plan (Option 1 — Preferred, Zero Legacy Crypto Retained):**
  1. Promote `origin/nightly` (`>= a1ebf164`) Flutter app (`integration_service.dart` explicit 10-column projection — avoids `origin/main`'s `.stream()` `SELECT *` `42501` breakage!).
  2. Apply **Package B** + **Package D5** (retaining `integration_settings.smtp_password` column until `disconnect-integration` is upgraded; `service_role` keeps full access).
  3. Provision `ALLOWED_ORIGINS`, `INTERNAL_WEBHOOK_SECRET` (`>=32B` CSPRNG), `SMTP_ENCRYPTION_KEY` (new dedicated `>=32B` CSPRNG — do NOT reuse across envs/purposes!), and Vault entries (`functions_base_url`, `integration_webhook_secret`).
  4. Apply **Mig 40 → Mig 44** and deploy nightly `save-smtp-config`, `disconnect-integration`, `test-smtp-connection`, `send-email`, `sync-appointment`, `sync-contact` (`verify_jwt=false` on webhooks).
  5. **Admin re-enters SMTP password once** via the upgraded Settings → Integrations UI → `save-smtp-config` writes `gcm:v1:...` atomically via `set_shop_smtp_integration`. Verify via `test-smtp-connection` and synthetic email! *(Alternative Option 2 — one-time operator CBC→GCM migration script inside Edge runtime keeping old key offline — only needed if operator cannot re-enter SMTP password; do NOT add CBC fallback code to production!)*
  6. Only after verifying `0` CBC rows and deployed nightly `disconnect-integration`, consider a future migration dropping `integration_settings.smtp_password`.
- **Note:** `D5-integration-settings-rls.sql` already includes the exact `REVOKE ALL` + 10-column `GRANT SELECT` from Package B; both scripts remain idempotent together.

---

## 6. D6 — `public.documents` & Storage Broker Boundary

- **Live production state:** `public.documents` has `8` cols, **`0` rows**, `0` triggers, `in_realtime=true`. Storage bucket `documents` is **`public: true`** with **`0` objects** and `0` `storage.objects` policies.
- **Architectural boundary (CRITICAL):** RLS on `public.documents` does **NOT** protect Supabase Storage or Cloudflare R2 objects!
  - `origin/main` `DocumentService` still writes `public.documents` with `'uploaded_by_user_id': 'default-admin-uuid'` and uploads to the public `'documents'` bucket.
  - `origin/nightly` retires `DocumentService` to a fail-closed stub and routes active private documents/ID scans through `client_documents` / `client_id_scans` (Mig 37–38 — **not yet on production**) + audited Edge Functions + private R2 buckets behind the V-12 Worker broker.
- **Action sequence:** Promote `origin/nightly → rc → main` first → apply **D6** (admin-only `SELECT` read-only archive, `0` `INSERT`/`UPDATE`/`DELETE`) → separately flip empty `storage.buckets` `'documents'` to `public=false` → separately authorize Mig 36–39 + V-12 prod Worker/R2 rollout (retaining legacy storage fallback until soak/rollback pass).

---

## 7. D7 — `public.communications` (Model M-1)

- **Live production state:** `11` cols, **`0` rows**, `in_realtime=true`, trigger `on_communication_created_trigger` (`AFTER INSERT WHEN type='Email' AND direction='OUTBOUND' AND status='PENDING'`, `SECURITY DEFINER`, `postgres`-owned, **`proconfig=NULL`**, sends **NO `x-webhook-secret`**).
- **Email-sending authorization analysis:** `communications_hub_page.dart:46` queues outbound emails by inserting `status='PENDING'` directly into `public.communications`; SMTP sending itself runs inside `send-email` via `service_role`. **Today on production**, `origin/main` `send-email` lacks `x-webhook-secret` authentication (HTTP-callable!). Once **Mig 40 → Mig 44 + Vault + nightly `send-email`** are deployed, `send-email` strictly requires `x-webhook-secret` (`401`/`503` otherwise) and uses atomic `claim_email_delivery` / `complete_email_delivery`, preventing authenticated bypass of the `service_role`-only SMTP pathway.
- **SQL:** [D7-communications-rls.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/D7-communications-rls.sql) (`6520eb4b...`, exact `M-1`: `is_shop_member(org_id)` `SELECT`/`INSERT`/`UPDATE`, `0` `DELETE`/`ALL`, `su`/`anon` denied).

---

## 8. Package E — Realtime Isolation (All 11 Published Tables)

- **7 target tables** (`inventory`, `quotes`, `clients`, `appointments`, `integration_settings`, `documents`, `communications`): all `replica_identity = 'd'` (PK only, sufficient for `.stream()` + soft-delete `UPDATE`s). After `D1`–`D7`, **7/7** report `RLS_PROTECTED` (`pkg_e_all_7_realtime_tables_rls_protected` verified!).
- **4 adjacent published tables verified live on production:** `organizations` (`rls=true`, `4` policies), `requests` (`rls=true`, `3` policies), `settings` (`rls=true`, `6` policies), `users` (`rls=true`, `6` policies) — note all 4 still carry `anon_sel=true` table grant (mitigated by `TO authenticated` RLS policies, worth future `REVOKE` hygiene).
- **Flutter Realtime audit (`12` `.stream(` calls + `integration_service.dart` `.onPostgresChanges`):** PR #176–#179 fixed `orgIdProvider` watches across `clients`, `appointments`, `inventory`, `integration`, `quote`, `settings`, `communication`, and `user` services on `nightly`. `origin/main` still lacks several of those `ref.watch(orgIdProvider)` lines (fail-closed under RLS, stale-org `0` rows).
- **Known Supabase Realtime caveat (B2.20Y):** `anon` receives redacted `{record:{}, columns:[], errors:["Error 401: Unauthorized"]}` envelopes (zero data/IDs; event timing only). Suppressing timing requires future private Broadcast channels.
- **Optional cleanup (post-`nightly`):** drop retired `public.documents` from `supabase_realtime` per [E-realtime-isolation.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/E-realtime-isolation.sql).

---

## 9. Package F — Identifier & Composite Foreign-Key Integrity

- **Verified live production FK audit (`13` FKs):**
  - `appointments_client_id_fkey`, `communications_client_id_fkey`, `documents_client_id_fkey` (`ON DELETE CASCADE`), and `quotes_client_id_fkey` (`ON DELETE SET NULL`) are all **single-column `client_id → clients(id)`** (missing `org_id` tenant tie!).
  - **`quotes.artist_id`** has **NO FK constraint to `public.users(id)`** at all!
  - `users_org_id_fkey`, `clients_org_id_fkey`, `appointments_org_id_fkey`, `communications_org_id_fkey`, `documents_org_id_fkey`, `inventory_org_id_fkey`, `quotes_org_id_fkey`, `integration_settings_org_id_fkey`, `integration_secrets_org_id_fkey` reference `organizations(id)` (`text`).
- **Live aggregate readiness:** `0` orphan/cross-org `client_id` or `artist_id` across all tables; `users.id ↔ auth.users.id = 2/2`; `quotes.artist_id` lowercase UUID `2/2`; `documents.uploaded_by_user_id = 'default-admin-uuid'` count `0`.
- **Disposable PG 17 proof:** Extracted and executed the full DDL sketch in [F-identifier-migration-dependencies.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/F-identifier-migration-dependencies.sql) (`NOT VALID` → `VALIDATE CONSTRAINT`): blocked cross-org `client_id` on `appointments`/`quotes`, blocked cross-org `artist_id` and `'default-artist-uuid'` on `quotes` **even for a shop admin**, and preserved UUID Q-B RLS cleanly!
- **Safety gate:** **IRREVERSIBLE post-`COMMIT`!** Execute only inside a separate maintenance window after verified PITR / logical backup + restored production-clone rehearsal + `nightly → rc → main` rollout.

---

## 10. Migration 40 → Migration 44 Webhook Hardening Plan

**CRITICAL ORDERING DISCOVERY:** Production has **neither Migration 40 nor Migration 44**.
- **`40_integration_webhook_auth_and_security.sql`** (`e42e7b0a...`) hardens **`function_base_url()`**, **`integration_webhook_secret()`**, **`on_communication_created()`**, `on_appointment_changes()`, and `on_client_changes()` (`SET search_path = public, pg_temp` + `'x-webhook-secret'`).
- **`44_integration_security_hardening.sql`** (`fd1f2f76...`) upgrades `integration_webhook_secret()` to `>= 32` UTF-8 bytes, adds `oauth_state_nonces`, `integration_delete_events`, `email_delivery_claims`, `set_shop_smtp_integration`, `set_shop_google_integration`, and upgrades `on_appointment_changes()` + `on_client_changes()` with authoritative `DELETE` tombstones.
- **Note:** `Migration 44` does **NOT** redefine `on_communication_created()` or `function_base_url()` — **Migration 40 MUST run before Migration 44**!
- **Deployment order:** Provision `INTERNAL_WEBHOOK_SECRET` (`>=32B`) + `SMTP_ENCRYPTION_KEY` + `ALLOWED_ORIGINS` + Vault (`functions_base_url`, `integration_webhook_secret`) → `Mig 40` → `Mig 44` → deploy nightly Edge Functions (`--no-verify-jwt` on `send-email`, `sync-appointment`, `sync-contact`, `auth-google`). Also track `pg_net 0.20.3` (production) `PUBLIC` grants gate separately.

---

## 11. Flutter & Edge Compatibility Summary (`HEAD`/`nightly` vs `rc`/`main`)

- **No application or Edge code modified during B2.22** (required fixes are already implemented on `fix/b2-rls-compatibility` / `origin/nightly` `a1ebf164`!).
- **Key deltas blocking immediate cutover before `nightly → rc → main`:**
  1. `quotes`: `origin/main` & `origin/rc` emit `'default-artist-uuid'` / `orElse: () => 1`.
  2. `integration_settings`: `origin/main` uses `.stream()` (`SELECT *` → `42501` under Package B/D5).
  3. `documents`: `origin/main` writes `public.documents` + `'default-admin-uuid'` + public `'documents'` bucket.
  4. `appointments` & `communications`: `origin/main` misses `ref.watch(orgIdProvider)` (fail-closed `0` rows).
  5. `inventory`: `origin/main` lacks `InventoryHubPage` admin gating (fail-closed `42501` for artists).
  6. Edge Functions: `origin/main` uses legacy CBC + unauthenticated webhooks + `smtp_password: null` write in `disconnect-integration`.
- **Minor non-blocking UI notes:** `quote_form_page.dart:164-170` `_loadClient` edit stub; `IntegrationsPage` lacks UI admin guard (fail-closed).

---

## 12. Unified Staging Validation Plan (A–M — Ready to Run After Authorization)

Staging `lciosyezfsmbyyxhbonn` is already at migration `47` with `vault_secret_count=2` and Worker `infernal-r2-signing-broker-staging` (`workers_dev=false`, buckets `infernal-media-staging`, `infernal-docs-staging`, `infernal-id-scans-staging`). Before writing synthetic fixtures, verify project ref, flags, quotas, and rollback paths:
- **A–C:** 7-table tenant isolation + Admin/Artist matrix + Q-B quote ownership (Shop A Admin, Shop A Artist, Shop B Admin JWTs).
- **D:** SMTP save (`gcm:v1:...`), disconnect, reconnect, invalid-key rejection (requires approved SMTP sandbox).
- **E–F:** Private documents & ID scans upload/download/delete, 60s expiry, replay `409`, artist `403`, cross-tenant `404`.
- **G:** Communications `M-1` + `send-email` `401` without `x-webhook-secret` + `claim_email_delivery` idempotency.
- **H:** 2-org Chromium Realtime WS isolation + cold-boot `tester` cancellation verification.
- **I:** Composite FK negative tests (`23503`) on `quotes`, `appointments`, `communications`, `documents`.
- **J–M:** Edge authz (`401`/`403`/`415`/`409`), Flutter Web interactive workflows, offline/lost-finalize recovery, and broker-pinned rollback.

---

## 13. Test Totals & Verification Results (Live Runs in B2.22)

| Suite | Result | Exit |
|---|---|---:|
| B2.22 Full-Stack Disposable PG 17 ([validate_b222_full_stack.py](file:///home/m3tal/.gemini/antigravity/brain/67c0ae26-0799-46ff-8856-cafdc2cf914a/scratch/validate_b222_full_stack.py), `C→D1→D3→D4→D2→B→D5→D6→D7→E→F`) | **`38 passed \| 0 failed`** (`0` leftover containers) | `0` |
| D2 Disposable PG 17 (B2.21M) | **`39 passed \| 0 failed`** | `0` |
| D4 Disposable PG 17 (B2.21L) | **`35 passed \| 0 failed`** | `0` |
| `flutter analyze` (`app/`) | **`No issues found! (5.0s)`** | `0` |
| `flutter test` (`app/`) | **`284 passed \| 0 failed`** | `0` |
| `deno test` Edge Functions (`supabase/functions/`) | **`137 passed \| 0 failed`** | `0` |
| `deno test` R2 Signing Broker (`workers/r2-signing-broker/src/`) | **`24 passed \| 0 failed`** | `0` |

*(Note: `node --test workers/r2-signing-broker/scripts/*.test.mjs` matched 0 files — preflight test file uses a different glob/path.)*

---

## 14. Security Review & MBS-001 Status

- **`m3tal-review` v1.1.0:** `0` cross-language findings on D2/D4 SQL copies, **but `Audit incomplete: 3/3 .sql files unanalyzed` (exit `1`)** — no SQL analyzer registered in v1.1.0; printed `Grade: A (100/100)` is **NOT** SQL certification.
- **Confirmed Critical security failures on remaining workstreams:** **`0`** inside proposed SQL packages. **MBS-001 (`>= 90%`, `0` confirmed Critical):** proposed SQL packages satisfy design checks, **but production remains `CONDITIONAL` until `D2`, `B+D5`, `D6`, `D7`, `Mig 40+44`, and `nightly → rc → main` ship** (leaving legacy `origin/main` `send-email` unauthenticated, legacy `documents` bucket public [empty], and 4 tables RLS-disabled today).
- **Medium findings tracked:** CBC credential in `integration_secrets` (`1` row); `integration_secrets` excess table grants; missing composite FKs (`Package F`); `on_appointment_changes()`/`on_communication_created()` `proconfig=NULL` & no secret (`Mig 40+44`); `pg_net 0.20.3` `PUBLIC` grants (prod).

---

## 15. Exact SQL Hash Inventory (All Production Packages & Scripts)

| File | SHA-256 |
|---|---|
| `A-seven-table-privilege-containment.sql` *(LIVE)* | `0111ee6f0edb4a80a10dd73f11865f9d97edcfa6599218d8ca836ce5b56ce0a5` |
| `B-integration-credential-column-protection.sql` | `f14114f9ba43ff0663968dc83391c2689666418c3e9fbe2ff6019719e0304127` |
| `C-helper-function-compatibility.sql` *(LIVE)* | `4f23d5b3e2e66d1cc4f609a255ca5326a2975c4ea42e03e45fe80d70c22c8c09` |
| `D1-inventory-rls.sql` *(LIVE)* | `e4bd7ed4d702a39035075a67ee19ae5307659e40785951dff99671831b63f877` |
| `D2-quotes-rls.sql` | `7500eeca609c22d237e55d9269dd739f4bfd96d1fb6b91fcca651e6976c1431f` |
| `D3-clients-rls.sql` *(LIVE)* | `7f0b0c77a693e0d9a569dce06065918f01060e244bfb94760eb815657658dae2` |
| `D4-appointments-rls.sql` *(LIVE)* | `e6359b9bc2aab58c05a97d89802629df5da5be501c05f8b45c6251c9f6a56cee` |
| `D5-integration-settings-rls.sql` | `52e9a9d4a05f247329b87e75c07e06ccc347f0eb60a06c3030f5ee11c644f0b9` |
| `D6-documents-rls.sql` | `0f959f2455b63cc8968573cc1c55e15be6026aed34c312c9ae863c4aa9d0d02c` |
| `D7-communications-rls.sql` | `6520eb4b646321d3c9f7f370e32ae303889a7a0e6fe123c5c2c0c6c946ac561c` |
| `E-realtime-isolation.sql` | `1f1262465672259f84c413d8b05a982ac331649bc6e0f9e132ee16bebb1dc856` |
| `F-identifier-migration-dependencies.sql` | `36825c657f629fb2b39f65a23076c906a1847016706f7bbe5faab92b7b0bc6fa` |
| `40_integration_webhook_auth_and_security.sql` | `e42e7b0a20c21679bfe19cac9121f23c0bd4e8506e5c3a7b301de5f69f1ef21c` |
| `44_integration_security_hardening.sql` | `fd1f2f763bf5b83461789d10a1b04897c74505288fda92ebc85e5d2491e1e57c` |
| `PACKAGE-B-D5-preflight-readonly.sql` *(NEW)* | `b39e64c7b09c3e155f5afe45057820dd039027425f69fc6982cb95b52a6fc2a8` |
| `PACKAGE-B-D5-postflight-readonly.sql` *(NEW)* | `59fec87858803682401574a028ced064d5706fa844ab378167b6df73492a220f` |
| `PACKAGE-D6-preflight-readonly.sql` *(NEW)* | `d68727573ab2e480a222bae6bf1edc41825742921f0d11b0f38dfcf384865d30` |
| `PACKAGE-D6-postflight-readonly.sql` *(NEW)* | `176f302fd4f75531532fa950000546750d5cc70aa428be3aeb51a3a9ebfeb86e` |
| `PACKAGE-D7-preflight-readonly.sql` *(NEW)* | `cd4501bfcf8f2dbb263413b21833a8326e429a20a5a0f69c76b5116ba8745b33` |
| `PACKAGE-D7-postflight-readonly.sql` *(NEW)* | `227d685b2a00099bcd6f2a22d111dcccf96396e01399b80c7d99277072820d7c` |
| `PACKAGE-E-verify-readonly.sql` *(NEW)* | `a5f441ae49d9082a5d06809481a4a792efd39d05e651fde414a1e6a1557b612f` |
| `PACKAGE-F-preflight-readonly.sql` *(NEW)* | `7dc8df380df039e985f4b7ddc928319fe19f2d17d6ca6c063b43943dfa50c27a` |

*(Plus previously verified `PACKAGE-{A,C,D1,D2,D3,D4}-{pre,post}flight-readonly.sql` and `AUDIT-B221H-aggregate-readonly.sql` — all unchanged.)*

---

## 16. Release Progression & Wiki Gate (`nightly → rc → main`)

1. **Nightly:** Merge any final B2.22 docs/scripts via authorized PR; keep full Flutter (`284/284`), Deno (`137/137`, `24/24`), and staging validation green.
2. **RC:** Promote `nightly → rc`; verify CI, security review, zero release-blocking findings, SMTP sandbox test, and full A–M staging regression.
3. **Main:** Promote `rc → main` only with explicit authorization; verify production web client rollout removes `'default-artist-uuid'`, `.stream()` `SELECT *`, and `'default-admin-uuid'`.
4. **Post-`main` wiki update:** Update project wiki to match shipped `main` (architecture, features, setup/config, release notes).
5. **Production DB sequence (separate per-step authorizations, Supabase CLI v3.8.0 `--remote=nmrnbwnyivxktbjukspu --yes`):**
   `D2` → `B + D5` → `D6` (+ flip empty `documents` bucket private) → `Secrets + Vault + Mig 40 → Mig 44 + Nightly Edge Functions` → `D7` → `SMTP re-entry/cutover` → `E` verify (+ optional drop legacy `documents`) → `Backup + Clone Rehearsal + F`.

---

## 17. Rollback Requirements

- **RLS packages (`D2`, `D5`, `D6`, `D7`):** NEVER disable RLS on live PII/credential tables. Fix predicates in-place forward or revert app code without dropping RLS.
- **Package B:** Never re-grant `smtp_password` to `PUBLIC`/`anon`/`authenticated`; roll forward Flutter explicit projection.
- **Mig 40 / 44 + Edge:** Keep old `SMTP_ENCRYPTION_KEY` offline until admin confirms SMTP re-save (`gcm:v1:...`) works; webhook helpers fail closed (`NULL` → warning, skip POST) if Vault entry removed.
- **Package F:** **IRREVERSIBLE post-`COMMIT`** — requires verified PITR or logical dump backup + restored clone rehearsal prior to execution.

---

## 18. Outstanding Operator Decisions Required

1. **Release promotion:** Authorize `origin/nightly` (`>= a1ebf164`) → `rc` → `main` promotion before `D2`, `B+D5`, `D6`.
2. **Legacy `su` quotes (`D2`):** Confirm the `2` `su`-owned production quotes (`1` active, `1` deleted; `0` org `admin`/`artist`) should become `service_role`-only under Q-B.
3. **SMTP credential cutover (`B+D5` + `Mig 44`):** Approve **Option 1** (admin re-enters SMTP password once after GCM deploy) vs **Option 2** (one-time offline CBC→GCM conversion script).
4. **Legacy `documents` bucket & Realtime:** Confirm flipping empty `storage.buckets` `'documents'` to `public=false` and dropping retired `public.documents` from `supabase_realtime` post-`nightly`.
5. **Production `integration_secrets` `REVOKE`:** Approve revoking excess table grants from `PUBLIC`, `anon`, `authenticated` (defense-in-depth alongside `qual=false` RLS policy).
6. **Production `pg_net 0.20.3` `PUBLIC` grants:** Accept interim API-gateway isolation for rollout or wait for `pg_net 1.0.0+` / Supabase Support.
7. **Package F maintenance window:** Approve PITR/logical backup + clone rehearsal before any UUID/composite FK DDL.

---

## 19. Explicit Authorization Boundaries Confirmed

**Zero production or staging mutations occurred during B2.22.** No SQL execution of `D2`, `B`, `D5`, `D6`, `D7`, `E`, `F`, `Mig 40`, or `Mig 44`; no secret/Vault/Edge/Cloudflare/R2/Vercel/DNS changes; no production data modifications; no Git commits, pushes, PRs, merges, or branch promotions. **STOP and await separate authorization for each gated step above.**
