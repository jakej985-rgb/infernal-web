# Release Notes & Operator Runbook — `v1.0.18` RC Cycle (Target Production: `v1.0.19`)

**Current Development / RC Version:** `1.0.18+18` (`app/pubspec.yaml` — prerelease tags stay in `v1.0.18-nightly.*` / `v1.0.18-rc.*`)  
**Target Production Version (`main` only):** `1.0.19+19` *(base version advances **only** as part of the final explicitly authorized `rc → main` promotion; corrected in B2.25)*  
**Release Channel:** Coordinated Release Candidate (`nightly → rc`; **`rc → main` held for separate authorization**)  
**Production Target (NOT MUTATED BY THIS RELEASE):** `Ink N Steel` (`nmrnbwnyivxktbjukspu`, `us-east-2`, PostgreSQL `17.12.0.002`)  
**Staging Reference:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PostgreSQL `17.12.0.010`)

> **Production Boundary:** Integrating this release candidate into `rc` does **not** authorize any production SQL execution, migration, grant change, RLS change, bucket privacy change, Realtime change, Vault/secret change, Edge Function deployment, Cloudflare/R2/DNS change, `pg_net` upgrade, SMTP password re-entry, `rc → main` promotion, or wiki edit. Each production gate requires its own separate explicit authorization.

---

## 1. Release Changelog (`v1.0.18` on `main` → `v1.0.18` RC Cycle / Future `v1.0.19`)

### Security, Storage & Backend Hardening (PRs #172–#175, #177, #180, #181)
- **Private Documents, ID Scans & Brokered R2 Storage:** Migrations `36`–`39` and `45`, hardened `media-storage`, `private-documents`, `id-scans`, and `broker-audit-writer` Edge Functions, Cloudflare R2 signing broker Worker (`workers/r2-signing-broker/`) with durable audit fail-closed semantics, and `media-reconciler` tooling.
- **Integration Security & Webhook Authentication:** Migrations `40`–`44`, shared `x-webhook-secret` verification (`>= 32` UTF-8 bytes) via `INTERNAL_WEBHOOK_SECRET` and Vault (`functions_base_url`, `integration_webhook_secret`), AES-256-GCM (`gcm:v1:...`) SMTP encryption with zero hardcoded fallback key, OAuth state replay nonces, DELETE webhook provenance, outbound email delivery claims, and atomic `set_shop_smtp_integration` / `set_shop_google_integration` RPCs.
- **Compatible `disconnect-integration`:** Stops writing `integration_settings.smtp_password`; clears `integration_secrets` and resets the 10 non-secret settings columns only.
- **Web Security Headers & Worker CORS:** CSP and browser security headers plus Worker `expose-headers`.
- **Inventory & Quotes Tenant RLS (Staging Parity):** Migrations `46`–`47` (Models I-B and Q-B, UUID identifiers).

### Flutter Application Compatibility (PRs #174, #176, #178–#181)
- **Explicit 10-Column `integration_settings` Projection:** Eliminated `.stream()` `SELECT *` so revoking `SELECT` on legacy `integration_settings.smtp_password` (Packages B + D5) does not trigger HTTP 403 / SQLSTATE `42501`.
- **Reactive Organization Scoping (`ref.watch(orgIdProvider)`):** Fixed stale org subscriptions across `clients`, `appointments`, `inventory`, `integration`, `quotes`, `settings`, `communications`, and `user_management` providers/services, plus `ShopSettingsNotifier` cross-org cache isolation.
- **Quote Artist Identity Fallback Removal:** Removed `'default-artist-uuid'`, `'default-admin-uuid'`, and `orElse: () => 1` fallbacks from `app/lib/`.
- **Retired Legacy `DocumentService`:** Converted to fail-closed stub so legacy `public.documents` and public storage bucket `'documents'` are no longer written or subscribed to by new clients.
- **Inventory Admin UI Authorization:** Aligned UI controls with Model I-B (shop admins write; non-admin members read-only).

### Production Remediation Artifacts & Release Documentation (B2.24)
- **Versioning Policy (Corrected in B2.25):** `app/pubspec.yaml` remains **`1.0.18+18`** throughout `nightly` and `rc` development (`v1.0.18-nightly.11`, `v1.0.18-rc.3`, etc.); B2.24 prematurely bumped to `1.0.19+19`, which B2.25 reverted. Advance the base version to `1.0.19+19` **only** in the final approved `rc → main` promotion to satisfy `Version guard (rc -> main)` against existing tag `v1.0.18`.
- **Unmodified Proposed Production SQL Packages (36 files):** Full set under `docs/sql/proposed-production-rls/` including execution scripts (`A`, `B`, `B1`, `C`, `D1`–`D7`, `D6B`, `E`, `E1`, `F`), aggregate audit (`AUDIT-B221H`), and read-only preflight/postflight/verify scripts.
- **Audit Trail & Readiness Reports:** Added `docs/stage-b2-117`–`140` (excluding already-tracked `124` and `129`) and updated `docs/stage-b2-final-readiness-report.md` through entry `134.`.

---

## 2. Six Approved Design Decisions

1. **D2 `su`-owned quotes:** Preserve both existing `su`-owned production quotes (`1` active, `1` soft-deleted) unchanged (contents and `org_id` intact; no deletion or reassignment). Under Q-B they become `service_role`-only.
2. **SMTP credential migration (Option 1):** Deploy AES-256-GCM (`gcm:v1:...`) code and require an authorized shop admin to re-enter the SMTP password **once**. Do **not** build or execute an offline CBC-to-GCM migration script. Keep the old `SMTP_ENCRYPTION_KEY` offline for rollback until the new GCM credential is verified.
3. **Legacy `documents` storage bucket (D6B):** Flip `storage.buckets.public = false` only after compatible client code (`>= v1.0.18-rc.3` / future `v1.0.19` on `main`) is live and the empty-bucket guard passes (`0` objects).
4. **Legacy `documents` Realtime (E1):** Drop retired `public.documents` from `supabase_realtime` only after compatible client code (`>= v1.0.18-rc.3` / future `v1.0.19` on `main`) and D6 RLS are live.
5. **`integration_secrets` grants (B1):** Revoke `PUBLIC`, `anon`, and `authenticated` privileges while preserving `service_role`.
6. **Production `pg_net 0.20.3`:** Interim acceptance of `PUBLIC` grants with API-gateway isolation as compensating control; do not upgrade the extension without separate approval; track upgrade / Supabase Support separately.

---

## 3. Verified Migration Dependency Graph

```text
Live on Production Today (Packages A, C, D1, D3, D4)
  ├─ A:  7-table PUBLIC/anon privilege containment
  ├─ C:  4 hardened helper functions (text org_id, search_path = public, pg_temp)
  ├─ D1: public.inventory RLS (Model I-B)
  ├─ D3: public.clients RLS (Model C-1)
  └─ D4: public.appointments RLS (Model A-1)

Required Ordering for Remaining Gates
  [Gate 1] Release compatibility (current RC: 1.0.18+18; bump to 1.0.19+19 only on rc → main)
     ├─ [Gate 2] D2:  public.quotes RLS (Model Q-B, interim ::text cast)
     ├─ [Gate 3] B1:  public.integration_secrets REVOKE PUBLIC/anon/authenticated
     ├─ [Gate 4] B+D5: public.integration_settings column-level SELECT (keeps smtp_password col) + RLS
     ├─ [Gate 5] D6:  public.documents read-only admin archive RLS
     ├─ [Gate 6] D6B: storage.buckets 'documents' public=false (aborts if non-empty)
     ├─ [Gate 7] D7:  public.communications RLS (Model M-1)
     └─ [Gate 8] E1:  DROP public.documents from supabase_realtime + E verify

  [Gate 9] PITR/logical backup + restored clone rehearsal + 0-anomaly audit
           → Package F (text → uuid PK/FK conversion, 2 composite UNIQUEs,
                        5 composite org-aware FKs NOT VALID → VALIDATE,
                        recreate Q-B policies without ::text cast)

  [Gate 10] Migration 40 (text-ID compatible!) + Vault + Edge Secrets + Edge Deploys
            → Migration 44 (VERBATIM — MUST execute AFTER Package F!)
            → Authorized Admin SMTP Password Re-Entry (Option 1 — gcm:v1:...)
```

> **CRITICAL — Do Not Reorder Migration 44 Ahead of Package F:**  
> Verbatim `supabase/migrations/44_integration_security_hardening.sql` **fails** on production's `text`-ID schema with SQLSTATE `42804` (`email_delivery_claims.comm_id` `uuid` vs `communications.id` `text`; also `integration_delete_events.entity_id` `uuid` vs `OLD.id` `text` and 3 RPC argument signatures).  
> Conversely, `supabase/migrations/40_integration_webhook_auth_and_security.sql` has zero `uuid` columns/FKs, applies cleanly on `text` IDs, and **must** precede Migration 44 because Migration 44 does not redefine `function_base_url()` or `on_communication_created()`.  
> Disposable PostgreSQL 17 validates the exact sequence `Mig 40 → C → D1 → D3 → D4 → D2 → B1 → B → D5 → D6 → D6B → D7 → E1 → E → Package F → Mig 44 (verbatim)`.

> **NOTE on `F-identifier-migration-dependencies.sql`:**  
> This file is intentionally wrapped in `/* ... */` as a non-auto-executable dependency sketch until PITR backup, zero-anomaly audit, and restored-clone rehearsal confirm `ON DELETE` semantics (`CASCADE → RESTRICT` on `appointments`/`communications`/`documents`; `SET NULL → RESTRICT` on `quotes`).

---

## 4. Complete Ten-Gate Map & Exact SHA-256 Inventory

*(For every SQL gate against production, use Supabase CLI v3.8.0 with explicit `--remote=nmrnbwnyivxktbjukspu --yes` — never bare `--linked` or `--remote`, because local `supabase/.temp/linked-project.json` points to staging `lciosyezfsmbyyxhbonn`.)*

| Gate | Scope | Primary RC Artifacts & SHA-256 | Read-Only Preflight / Postflight | Preconditions & Rollback |
|---|---|---|---|---|
| **1** | Release compatibility & versioning | `app/pubspec.yaml` (`1.0.18+18` on `nightly`/`rc`; `1.0.19+19` on final `rc → main`), `app/lib/`, `supabase/functions/`, `workers/r2-signing-broker/` | 4 required CI checks + RC preview smoke | Hold `rc → main` for separate approval. Rollback: instant Vercel rollback to `3abd3c62`. |
| **2** | D2 — `public.quotes` RLS (Model Q-B) | `docs/sql/proposed-production-rls/D2-quotes-rls.sql` (`7500eeca609c22d237e55d9269dd739f4bfd96d1fb6b91fcca651e6976c1431f`) | `PACKAGE-D2-preflight-readonly.sql` (`47463ce3...`) / `PACKAGE-D2-postflight-readonly.sql` (`69b8f398...`) | Gate 1 live; 2 `su` quotes stay unchanged (`service_role`-only). Never disable RLS. |
| **3** | B1 — `integration_secrets` grants | `docs/sql/proposed-production-rls/PACKAGE-B1-integration-secrets-revoke.sql` (`71aab81059c9364831ba88626feff29bfd8ed6b623d986c98b5c4dc6ff3a09d9`) | Metadata check (`rls=true`, `anon`/`auth` zero privs, `service_role` all 8) | Standalone-safe (RLS already on). Never re-grant `anon`/`auth`. |
| **4** | B + D5 — `integration_settings` credential protection | `B-integration-credential-column-protection.sql` (`f14114f9ba43ff0663968dc83391c2689666418c3e9fbe2ff6019719e0304127`), `D5-integration-settings-rls.sql` (`52e9a9d4a05f247329b87e75c07e06ccc347f0eb60a06c3030f5ee11c644f0b9`) | `PACKAGE-B-D5-preflight-readonly.sql` (`b39e64c7...`) / `PACKAGE-B-D5-postflight-readonly.sql` (`59fec878...`) | Gate 1 live (10-col projection). Keep `smtp_password` column until compatible `disconnect-integration` is live. Never re-grant `smtp_password`. |
| **5** | D6 — `public.documents` archive RLS | `docs/sql/proposed-production-rls/D6-documents-rls.sql` (`0f959f2455b63cc8968573cc1c55e15be6026aed34c312c9ae863c4aa9d0d02c`) | `PACKAGE-D6-preflight-readonly.sql` (`d6872757...`) / `PACKAGE-D6-postflight-readonly.sql` (`176f302f...`) | Gate 1 live (`DocumentService` retired). Admin `SELECT` archive only. Never disable RLS. |
| **6** | D6B — Legacy `documents` bucket privacy | `docs/sql/proposed-production-rls/PACKAGE-D6B-documents-bucket-private.sql` (`a84439c9d71bfa144b996a678c6fa6b7110a5762b7c4e9ec499d77df8c451683`) | Bucket existence + `count(storage.objects) = 0` guard built into SQL | Gate 1 + Gate 5 live; aborts automatically if bucket is non-empty. |
| **7** | D7 — `public.communications` RLS (Model M-1) | `docs/sql/proposed-production-rls/D7-communications-rls.sql` (`6520eb4b646321d3c9f7f370e32ae303889a7a0e6fe123c5c2c0c6c946ac561c`) | `PACKAGE-D7-preflight-readonly.sql` (`cd4501bf...`) / `PACKAGE-D7-postflight-readonly.sql` (`227d685b...`) | Gate 1 live; coordinate with webhook auth (`Gate 10`). Never disable RLS. |
| **8** | E1 — Drop `public.documents` from Realtime | `PACKAGE-E1-drop-documents-realtime.sql` (`93d56e2a83d9b2f37967b998bc43048b0fcbf562b6a2bee1406ce058e63102a8`), `E-realtime-isolation.sql` (`1f1262465672259f84c413d8b05a982ac331649bc6e0f9e132ee16bebb1dc856`) | `PACKAGE-E-verify-readonly.sql` (`a5f441ae...`) | Gate 1 + Gate 5 live. Re-adding only safe with D6 RLS enabled. |
| **9** | Package F — UUID & composite FK migration | `docs/sql/proposed-production-rls/F-identifier-migration-dependencies.sql` (`36825c657f629fb2b39f65a23076c906a1847016706f7bbe5faab92b7b0bc6fa`) | `PACKAGE-F-preflight-readonly.sql` (`7dc8df38...`) | PITR/logical backup + restored clone rehearsal + `0` anomalies + maintenance window. Pre-COMMIT rollback; post-COMMIT **PITR only**. |
| **10** | Secrets/Vault + `Mig 40` → `Mig 44` + Edge + SMTP GCM | `supabase/migrations/40_integration_webhook_auth_and_security.sql` (`e42e7b0a20c21679bfe19cac9121f23c0bd4e8506e5c3a7b301de5f69f1ef21c`), `supabase/migrations/44_integration_security_hardening.sql` (`fd1f2f763bf5b83461789d10a1b04897c74505288fda92ebc85e5d2491e1e57c`) | Secret presence, Vault counts, `uuid` check, `5/5` pinned `search_path`, `3/3` `x-webhook-secret` | `Mig 40` safe on `text` IDs; **verbatim `Mig 44` requires Gate 9 (`uuid` IDs)**. Keep old `SMTP_ENCRYPTION_KEY` offline until GCM verified. |

### Already-Live Production Packages (Reference Inventory — Unmodified)
- `A-seven-table-privilege-containment.sql` — `0111ee6f0edb4a80a10dd73f11865f9d97edcfa6599218d8ca836ce5b56ce0a5`
- `C-helper-function-compatibility.sql` — `4f23d5b3e2e66d1cc4f609a255ca5326a2975c4ea42e03e45fe80d70c22c8c09`
- `D1-inventory-rls.sql` — `e4bd7ed4d702a39035075a67ee19ae5307659e40785951dff99671831b63f877`
- `D3-clients-rls.sql` — `7f0b0c77a693e0d9a569dce06065918f01060e244bfb94760eb815657658dae2`
- `D4-appointments-rls.sql` — `e6359b9bc2aab58c05a97d89802629df5da5be501c05f8b45c6251c9f6a56cee`
- `AUDIT-B221H-aggregate-readonly.sql` — `8b0e286326be97d38581f02735c613b20164b5818b331ef8ae68bd8694ab2821`

### Staging Migrations Included in Tree (Reference Inventory)
- `45_broker_audit_logs.sql` — `52a6b42bb8642e0d7979ce5c46b04a6096d276f5d1a148c2bb0a8424ee4a04e4`
- `46_inventory_schema_and_rls.sql` — `e01d7d956d5635690a2a45368227aaff50f953855d641c3de8292b85e0bcad0c`
- `47_quotes_schema_and_rls.sql` — `e3eb95fd3e1af331fd9487e1c5103e386580b79729a0735a82c00aa598a86d6e`

---

## 5. Gate 10 Operator Workflow — Webhook Secrets, Vault & SMTP Option 1 (GCM)

1. Provision Vault entries on the target project only (never committed to Git):
   - `functions_base_url` — exact HTTPS origin URL (`https://<ref>.supabase.co`).
   - `integration_webhook_secret` — cryptographically random secret, **`>= 32` UTF-8 bytes** (recommended: 32 random bytes hex = 64 ASCII chars).
2. Provision matching Edge Function secrets:
   - `INTERNAL_WEBHOOK_SECRET` (exact match to Vault `integration_webhook_secret`).
   - `SMTP_ENCRYPTION_KEY` (keep any previous key offline until GCM re-entry is verified; never commit or print).
   - `ALLOWED_ORIGINS` (exact approved web origins).
3. Apply `40_integration_webhook_auth_and_security.sql` (safe on `text` IDs; skips HTTP + `RAISE WARNING` if Vault/secret absent).
4. After Gate 9 (`Package F`) converts IDs to `uuid`, apply `44_integration_security_hardening.sql` verbatim (creates `oauth_state_nonces`, `integration_delete_events`, `email_delivery_claims`, transactional RPCs, enforces `octet_length >= 32`, and records authoritative DELETE provenance).
5. Deploy compatible Edge Functions (`send-email`, `sync-appointment`, `sync-contact`, `save-smtp-config`, `disconnect-integration`, `auth-google`).
6. **SMTP Option 1 Re-Entry:** Have an authorized shop admin re-enter the SMTP password **once** in Settings → Integrations. `save-smtp-config` encrypts with AES-256-GCM (`gcm:v1:...`) via `set_shop_smtp_integration` into `public.integration_secrets`. Confirm `send-email` succeeds; only then retire the offline legacy key and consider dropping `public.integration_settings.smtp_password` in a separate future migration.

---

## 6. Security Review & Verification Notes

- **`m3tal-review` SQL Analyzer Limitation:** `m3tal-review` v1.1.0 does not include a registered SQL analyzer and marks `.sql` files as unanalyzed. Do **not** treat its numeric score as SQL security certification; SQL packages rely on disposable PostgreSQL 17 execution tests, catalog assertions, and manual review.
- **No Production Side Effects:** All validation in B2.24 ran locally against disposable PostgreSQL 17 containers, unit/widget tests, Deno checks, and GitHub Actions CI.
