# Stage B2.140 (V-43) — Coordinated Security Remediation Execution Plan (B2.23)

**Date:** 2026-12-27 (UTC)  
**Production Target:** `Ink N Steel` (`nmrnbwnyivxktbjukspu`, `us-east-2`, PostgreSQL `17.12.0.002`, `ACTIVE_HEALTHY`)  
**Staging Reference:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PG `17.12.0.010`, `pg_net 0.20.4`, `38` migrations through `47`)  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `fix/b2-rls-compatibility` @ `3d62e8b8169d1a64e1475f7b3c6cfbe71f967757`  
**Master Execution Readiness Verdict:** **`READY WITH CONDITIONS — 10 INDEPENDENT AUTHORIZATION GATES PREPARED`**  
**Execution Status:** **ZERO production mutations executed.** *No SQL executed against production, no secrets/Vault/Edge/storage/Realtime modified, no branches promoted.*

---

## 1. Six User-Approved Final Design Decisions (Design Approved; Execution NOT Yet Authorized)

1. **D2 `su`-owned quotes:** Preserve both existing `su`-owned production quotes (`1` active, `1` soft-deleted) unchanged (contents and `org_id` intact; no deletion or reassignment). Under Q-B they become `service_role`-only.
2. **SMTP credential migration (Option 1):** Deploy GCM-compatible implementation (`gcm:v1:...`); require an authorized shop admin to re-enter the SMTP password **once**. **No** CBC-to-GCM migration script. Retain rollback key offline until verified.
3. **Legacy `documents` storage bucket:** Flip `storage.buckets.public=false` **only after** `nightly → rc → main` compatibility is verified and empty-bucket guard passes (`0` objects verified).
4. **Legacy `documents` Realtime:** Remove retired `public.documents` from `supabase_realtime` **only after** `nightly → rc → main` compatibility is verified.
5. **`integration_secrets` grants:** Revoke all privileges from `PUBLIC`, `anon`, and `authenticated`; retain `service_role` access only.
6. **Production `pg_net 0.20.3`:** Temporarily accept `PUBLIC` grants on production with API-gateway isolation as compensating control; do **not** upgrade extension unapproved; keep upgrade / Supabase Support tracked.

---

## 2. Fresh Baselines (`2026-12-27T06:05:58.521906+00:00`)

- **Completed production packages (zero drift):** **A** (7-table `PUBLIC`/`anon` revoked), **C** (`4/4`, `f39ca6f2b6d83db1c7601387e9b07bb9`), **D1 `inventory`** (`56189752c1d88af721df4af79f7778fd`), **D3 `clients`** (`f7f263271f48897b176364d763d5d1ac`), **D4 `appointments`** (`84042bfc69a86216b8f7537a738a4357`).
- **Triggers / Realtime / Extensions:** `all_7_triggers_hash = 6f873d2295fc450748e25ff278ae492c`, `realtime_pub_hash = 346df9994aeb220bdbc3830d112458c2`, `pg_net=0.20.3`, `vault_secret_count=0`.
- **Remaining 4 RLS-disabled tables:** `quotes` (`2` rows), `integration_settings` (`1` row), `documents` (`0` rows), `communications` (`0` rows).
- **Adjacent items verified live:** `integration_secrets` (`rls=true`, `anon_sel=true`, `auth_sel=true`, `sr_all_8=true`, `1` CBC row `len=97`); `storage.buckets` `'documents'` (`public=true`, `objects=0`).
- **Adjacent published tables (out of scope — tracked separately):** `organizations`, `requests`, `settings`, `users` (all `rls=true`, `anon_sel=true` table grant mitigated by RLS).

---

## 3. Critical New Discovery in B2.23 — Verbatim `Migration 44` Fails on Production `text` IDs!

Disposable PostgreSQL 17 testing proved directly:
- **`40_integration_webhook_auth_and_security.sql` (`e42e7b0a...`):** ZERO `uuid` columns/FKs — **applies cleanly on production's `text`-ID schema TODAY** (immediately pinning `search_path=public, pg_temp` + adding `x-webhook-secret` to `function_base_url()`, `integration_webhook_secret()`, `on_communication_created()`, `on_appointment_changes()`, and `on_client_changes()`!).
- **`44_integration_security_hardening.sql` (`fd1f2f76...`):** **FAILS** on production's `text`-ID schema with **`42804: foreign key constraint "email_delivery_claims_comm_id_fkey" cannot be implemented — Key columns "comm_id" and "id" are of incompatible types: uuid and text`** (also `integration_delete_events.entity_id uuid` vs `OLD.id text`, plus 3 RPC signatures taking `uuid`).
- **Required corrected ordering (proven `19/19 PASS` in disposable PG 17):**
  - **`Migration 40`** → **`C → D1 → D3 → D4`** *(already live)* → **`Release Gate: nightly → rc → main`** → **`D2`** → **`B1`** → **`B + D5`** → **`D6` → `D6B`** → **`D7`** → **`E1` + `E verify`** → **`Backup + Clone Rehearsal + Package F (text → uuid + composite FKs)`** → **`Migration 44` (verbatim!) + Vault (`functions_base_url`, `integration_webhook_secret >=32B`) + Edge Secrets (`INTERNAL_WEBHOOK_SECRET`, `SMTP_ENCRYPTION_KEY`, `ALLOWED_ORIGINS`) + Nightly Edge Functions** → **`Admin SMTP Password Re-Entry (Option 1 — GCM)`**.
  - *(Note: Deploying `Mig 40` **without** Vault/secret leaves triggers failing closed with `RAISE WARNING` and skipping webhook POSTs — so coordinate `Mig 40` + Vault + `send-email`/`sync-appointment`/`sync-contact` together, OR deploy `Mig 44` verbatim right after `Package F`! Running `Mig 44` before `Package F` would require a separate throwaway `text`-ID fork of `Mig 44`.)*

---

## 4. Phase B — Release Readiness Package (`nightly → rc → main`)

- **Remote refs (verified live):** `origin/main` `3abd3c6254a995fc341bd593d69e990d347ce19c` | `origin/rc` `784998470ae17a581b5cd13801d3c454260586e0` (**`main..rc = 0`**) | `origin/nightly` `a1ebf1643db7d91bac6394fc3118358671db763c` (`v1.0.18-nightly.10`, **`rc..nightly = 24` commits**, `0` open PRs).
- **Verified inside `origin/nightly` (`a1ebf164`):**
  - `default-artist-uuid`: **`0`** matches in `app/lib/`
  - `default-admin-uuid`: **`0`** matches in `app/lib/`
  - `orElse: () => 1` in `quote_form_page.dart`: **`0`** matches
  - Explicit 10-col `integration_settings` projection: **present**
  - Retired `DocumentService` fail-closed stub: **present**
  - `ref.watch(orgIdProvider)` across `appointments`, `communications`, `quotes`, `inventory`, `integration`, `settings`, `clients`: **present**
- **Branch protection (`nightly`, `rc`, `main` — identical):** `enforce_admins=true`, `required_approving_review_count=0`, required checks: `"Flutter analyze and tests"`, `"Deno alert tests"`, `"Supabase security checks"`, `"Promotion flow"`.
- **Promotion checklist:**
  1. `nightly → rc` PR (`24` commits: `v1.0.18-nightly.2`..`.10` incl. PR #172–#181); wait for all 4 required checks green + manual security review.
  2. Verify RC preview deployment against staging (`lciosyezfsmbyyxhbonn`) — quotes, integration settings 10-col, retired docs, comms, Realtime.
  3. `rc → main` PR; wait for all 4 required checks green + explicit operator approval.
  4. Verify live Vercel production web build contains zero `'default-artist-uuid'`, zero `.stream()` `SELECT *`, zero `'default-admin-uuid'`.
  5. Update project wiki to reflect shipped `main`.
  6. Rollback: Vercel instant rollback to previous production deployment (`3abd3c62`) if client regression occurs (before irreversible DB changes!).

---

## 5. Exact SQL Hash Inventory (Including 3 New Standalone Scripts)

- **Live on production:** `A` `0111ee6f0edb4a80a10dd73f11865f9d97edcfa6599218d8ca836ce5b56ce0a5`, `C` `4f23d5b3e2e66d1cc4f609a255ca5326a2975c4ea42e03e45fe80d70c22c8c09`, `D1` `e4bd7ed4d702a39035075a67ee19ae5307659e40785951dff99671831b63f877`, `D3` `7f0b0c77a693e0d9a569dce06065918f01060e244bfb94760eb815657658dae2`, `D4` `e6359b9bc2aab58c05a97d89802629df5da5be501c05f8b45c6251c9f6a56cee`.
- **Existing unexecuted proposals:** `B` `f14114f9ba43ff0663968dc83391c2689666418c3e9fbe2ff6019719e0304127`, `D2` `7500eeca609c22d237e55d9269dd739f4bfd96d1fb6b91fcca651e6976c1431f`, `D5` `52e9a9d4a05f247329b87e75c07e06ccc347f0eb60a06c3030f5ee11c644f0b9`, `D6` `0f959f2455b63cc8968573cc1c55e15be6026aed34c312c9ae863c4aa9d0d02c`, `D7` `6520eb4b646321d3c9f7f370e32ae303889a7a0e6fe123c5c2c0c6c946ac561c`, `E` `1f1262465672259f84c413d8b05a982ac331649bc6e0f9e132ee16bebb1dc856`, `F` `36825c657f629fb2b39f65a23076c906a1847016706f7bbe5faab92b7b0bc6fa`, `40_*.sql` `e42e7b0a20c21679bfe19cac9121f23c0bd4e8506e5c3a7b301de5f69f1ef21c`, `44_*.sql` `fd1f2f763bf5b83461789d10a1b04897c74505288fda92ebc85e5d2491e1e57c`.
- **Newly created standalone execution scripts (B2.23, PG 17 validated, NOT executed):**
  - [PACKAGE-B1-integration-secrets-revoke.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-B1-integration-secrets-revoke.sql) — `71aab81059c9364831ba88626feff29bfd8ed6b623d986c98b5c4dc6ff3a09d9`
  - [PACKAGE-D6B-documents-bucket-private.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-D6B-documents-bucket-private.sql) — `a84439c9d71bfa144b996a678c6fa6b7110a5762b7c4e9ec499d77df8c451683`
  - [PACKAGE-E1-drop-documents-realtime.sql](file:///home/m3tal/apps/infernal-web-private-docs/docs/sql/proposed-production-rls/PACKAGE-E1-drop-documents-realtime.sql) — `93d56e2a83d9b2f37967b998bc43048b0fcbf562b6a2bee1406ce058e63102a8`
- **Read-only preflight/postflight scripts (B2.21M–B2.22):** `PACKAGE-D2-{pre,post}` (`47463ce3...` / `69b8f398...`), `PACKAGE-B-D5-{pre,post}` (`b39e64c7...` / `59fec878...`), `PACKAGE-D6-{pre,post}` (`d6872757...` / `176f302f...`), `PACKAGE-D7-{pre,post}` (`cd4501bf...` / `227d685b...`), `PACKAGE-E-verify` (`a5f441ae...`), `PACKAGE-F-preflight` (`7dc8df38...`).

---

## 6. Ten Independent Production Authorization Packages (Phase J)

*(For all SQL gates below: target **`nmrnbwnyivxktbjukspu`** explicitly via Supabase CLI v3.8.0 `--remote=nmrnbwnyivxktbjukspu --file <path> --yes --output-format json`; **never** bare `--linked` [`linked-project.json` = staging]; run preflight/postflight in `postgres` context. Approval of one gate does NOT authorize any other gate!)*

| Gate | Package / SHA-256 | Preconditions | Preflight | Expected Tx / Postflight | Rollback / Recovery | Scope Boundary |
|---|---|---|---|---|---|---|
| **1** | Release Promotion `nightly a1ebf164 → rc → main` | 4 required CI checks + staging RC smoke | Diff + CI logs | `main` updated, Vercel prod live, wiki updated | Instant Vercel rollback to `3abd3c62` | Code/PR only; zero DB writes |
| **2** | **D2 `quotes`** (`7500eeca...`) | Gate 1 live; 2 `su` quotes stay unchanged | `PACKAGE-D2-preflight-readonly.sql` | `BEGIN..COMMIT`; `PASS 13/13`, `3` Q-B policies | Never disable RLS; adjust policies forward | `public.quotes` only |
| **3** | **B1 `integration_secrets`** (`71aab810...`) | Gate 1 optional (safe standalone; RLS already on) | `integration_secrets` metadata check | `BEGIN..COMMIT`; `anon`/`auth` zero privs, `sr` all 8 | Do not re-grant `anon`/`auth` | `public.integration_secrets` ACL only |
| **4** | **Package B + D5** (`f14114f9...`, `52e9a9d4...`) | Gate 1 live (10-col `integration_service.dart`) | `PACKAGE-B-D5-preflight-readonly.sql` | `BEGIN..COMMIT`; `PASS 6/6`, `smtp_password` revoked | Never re-grant `smtp_password`; roll forward client | `public.integration_settings` only (`smtp_password` col kept) |
| **5** | **D6 `documents`** (`0f959f24...`) | Gate 1 live (retires `DocumentService`) | `PACKAGE-D6-preflight-readonly.sql` | `BEGIN..COMMIT`; `PASS 3/3`, admin `SELECT` archive | Never disable RLS | `public.documents` only |
| **6** | **D6B `documents` bucket** (`a84439c9...`) | Gate 1 + Gate 5 live; `objects=0` | `storage.buckets` + `count(objects)` | `BEGIN..COMMIT`; `public=false` | `UPDATE storage.buckets SET public=true` only if approved emergency | `storage.buckets` row `'documents'` only |
| **7** | **D7 `communications`** (`6520eb4b...`) | Gate 1 live + Vault/`Mig 40` plan ready | `PACKAGE-D7-preflight-readonly.sql` | `BEGIN..COMMIT`; `PASS 4/4`, `3` M-1 policies | Never disable RLS | `public.communications` only |
| **8** | **E1 `documents` Realtime drop** (`93d56e2a...`) | Gate 1 + Gate 5 live | `PACKAGE-E-verify-readonly.sql` | `BEGIN..COMMIT`; `6/6` `RLS_PROTECTED`, `documents` absent | `ADD TABLE public.documents` (only w/ D6 RLS on) | `supabase_realtime` publication only |
| **9** | **Backup/Clone + Package F** (`36825c65...`) | Gates 1–8 + PITR/logical backup + restored clone rehearsal + `0` anomalies | `PACKAGE-F-preflight-readonly.sql` | `text→uuid`, `2` composite UNIQUEs, `5` composite FKs (`NOT VALID` → `VALIDATE`), Q-B without `::text` | **Pre-COMMIT rollback; post-COMMIT PITR ONLY** | Maintenance window; 7 tables only |
| **10** | **Secrets + Vault + Mig 40 (`e42e7b0a...`) → Mig 44 (`fd1f2f76...`) + Edge + SMTP Re-Entry (Option 1)** | Gate 9 (`uuid` IDs!) for verbatim `Mig 44` *(or `Mig 40` standalone earlier)* | Secret presence, Vault count, `uuid` check | `5/5` funcs `search_path`, `3/3` triggers `x-webhook-secret`, `>=32B`, GCM `gcm:v1:...` after admin re-entry | Keep old `SMTP_ENCRYPTION_KEY` offline until GCM verified | Vault, Edge secrets, Edge deploys, triggers, `Mig 44` tables |

*(Note: Package F's `ON DELETE` changes [`CASCADE → RESTRICT` on `appointments`/`communications`/`documents`, `SET NULL → RESTRICT` on `quotes`] should be confirmed during the clone rehearsal against application soft-delete expectations.)*

---

## 7. Unified Validation Evidence & Security Review

- **B2.23 Unified Disposable PG 17** (`validate_b223_unified.py`): **`19 passed | 0 failed`** (`0` leftover containers) — proved `B1` idempotency, `D6B` non-empty guard + flip, `E1` drop + `6/6` `RLS_PROTECTED`, `Mig 40` on `text` IDs, **`Mig 44` expected fail on `text` IDs (`42804`)**, `C→D1→D3→D4→D2→B→D5→D6→D7`, `Package F`, and `Mig 44` succeeding verbatim post-`F` (`pinned=5/5`, `xws=3/3`, `len32=t`)!
- **Prior B2.22 suites (0 code changes since):** B2.22 full-stack PG 17 **`38/38`**, `D2` PG 17 **`39/39`**, `D4` PG 17 **`35/35`**, `flutter analyze` **`No issues found! (5.0s)`**, `flutter test` **`284/284`**, Deno Edge **`137/137`**, Deno Worker **`24/24`**.
- **`m3tal-review` v1.1.0:** `0` cross-language findings on the 3 new SQL scripts, **`Audit incomplete: 3/3 .sql files unanalyzed` (exit `1`)** — default `A (100/100)` is **NOT** SQL certification.
- **MBS-001 (`>=90%`, `0` confirmed Critical):** Proposed SQL packages have `0` Critical defects; **live production remains `CONDITIONAL`** until Gates 1–10 ship (legacy `origin/main` unauthenticated webhooks, 4 RLS-disabled tables, `public=true` empty `documents` bucket, legacy CBC SMTP secret, `pg_net 0.20.3` accepted interim risk).

---

## 8. Explicit Stop Statement

**ZERO production mutations executed.** No release promotion, no SQL execution, no grant/Vault/secret/SMTP/Edge/storage/Realtime/Cloudflare/R2/Vercel/DNS/data change, and no `pg_net` upgrade occurred. **STOP and authorize Gate 1 (`nightly → rc → main`) first, followed individually by Gates 2–10.**
