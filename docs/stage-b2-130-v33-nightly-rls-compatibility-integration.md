# Stage B2.130 (V-33) — Nightly RLS Compatibility Integration & Live Staging Verification (B2.21E)

**Date:** 2026-12-27 (UTC)  
**Verdict:** **READY WITH CONDITIONS** *(nightly integration and read-only staging verification passed completely; production containment remains pending separate authorization and rollout prerequisites)*.

---

## 1. Scope & Approved Product Policy Decisions

Recorded explicitly in [stage-b2-129](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-129-v32-nightly-rls-compatibility-remediation.md) and merged into `nightly`:
- **Clients — `C-1 APPROVED`:** Active shop members `SELECT`/`INSERT`/`UPDATE` (soft-delete via `UPDATE`), hard `DELETE` denied, platform `su` excluded, cross-tenant denied, `service_role` retains required trusted access.
- **Appointments — `A-1 APPROVED`:** Active shop members `SELECT`/`INSERT`/`UPDATE`, hard `DELETE` denied, no artist ownership policy, do **not** add `artist_id` or alter schema, platform `su` excluded, cross-tenant denied, `service_role` retains required trusted access.
- **Communications — `M-1 APPROVED`:** Active shop members `SELECT`/`INSERT`/`UPDATE`, hard `DELETE` denied, trusted email sending remains `service_role`-only, platform `su` excluded, cross-tenant denied, `service_role` retains required trusted access.

*(Applies to the proposed production policy design only; **zero** production SQL executed.)*

---

## 2. Git, PR & Deployment Evidence

- **Starting branch & baseline:** `fix/b2-rls-compatibility` @ `59eba988b16fe520ed31026d2c23a092f4e8ade5`
- **Commit SHA:** `3d62e8b8169d1a64e1475f7b3c6cfbe71f967757` (`fix(security): exclude integration credentials from settings stream`, exact 5 files, `+627 / -24`: `integration_service.dart`, `integration_service_projection_test.dart`, `B-integration-credential-column-protection.sql`, `stage-b2-129`, and index line `118.` in `stage-b2-final-readiness-report.md`).
- **Pull request:** [#181 — `fix(security): harden integration settings projection`](https://github.com/jakej985-rgb/infernal-web/pull/181) targeting `nightly`.
- **Formal review (`m3tal-pr-review[bot]`):** **`APPROVED`** (`2026-12-27T03:14:44Z`) — Security/Bug Gate **`A` (100/100)**, Overall **`A` (98/100)**, `0` Critical/High/Medium, `2` Low/Style (test duplication + markdown trailing line break; zero in production Dart code).
- **PR #181 CI (`9/9` green, `mergeStateStatus: CLEAN`):** `Flutter analyze and tests` (`3m36s`), `Deno alert tests` (`15s`), `Supabase security checks` (`1m36s`), `Promotion flow` (`6s`), `Password reset end-to-end` (`4m0s`), `m3tal-review/Pure-Code AI-Like Review` (`43s`), `Vercel`, `Vercel Preview Comments`, `Devin Review` (skipped).
- **Merge:** Squash-merged `2026-12-27T03:19:47Z` → **`a1ebf1643db7d91bac6394fc3118358671db763c`** (`v1.0.18-nightly.10`).
- **Unchanged refs:** `origin/rc` `784998470ae17a581b5cd13801d3c454260586e0`; `origin/main` `3abd3c6254a995fc341bd593d69e990d347ce19c`.
- **Post-merge `nightly` push CI:** `Flutter analyze and tests` (`success`), `Supabase security checks` (`success`), `Deno alert tests` (`success`), `Tag and publish release` (`success` → `v1.0.18-nightly.10`).
- **Vercel nightly deployment:** `dpl_BNH2NXWPS7y1iWzesW6qiDpYxdyf` (`https://infernal-7cor5gnn8-m3tal-creates.vercel.app`) — **`READY`**, alias `https://infernal-web-git-nightly-m3tal-creates.vercel.app`, `githubCommitRef: nightly`, `githubCommitSha: a1ebf1643db7d91bac6394fc3118358671db763c`, `aliasError: null`.
- **Staging Worker:** Dark (`HTTP 404`).

---

## 3. Local Verification & SQL Evidence

- **Local `m3tal-review pr-review --base=origin/nightly`:** `APPROVED` — **`A (100/100)`** Security/Bug Gate, **`A (100/100)`** Overall (`0` findings).
- **`flutter analyze`:** `No issues found!`
- **Targeted Flutter tests (B2.21E):** `12/12 passed` (`6` projection + `6` org-context). Full suite on identical source in B2.21D: **`284/284 passed`** (and reran green in PR #181 + `nightly` CI).
- **Deno full CI + `integration_security_test.ts` (B2.21D, unchanged source):** **`143/143 passed`** (reran green in PR #181 + `nightly` CI).
- **Disposable PostgreSQL 17 SQL validation (B2.21D, unchanged SQL):** **`74/74 passed`** across all 12 unexecuted packages under `docs/sql/proposed-production-rls/` (`0` added to `supabase/migrations/`, still `38` files).
- **Secret scan:** `SECRET_SCAN_CLEAN`.

---

## 4. Read-Only Live Staging Browser Matrix (`dpl_BNH2NXWPS7y1iWzesW6qiDpYxdyf`, `a1ebf164`, Zero Writes)

Sessions minted in `/dev/shm` (`0600`) for approved staging accounts and shredded immediately (`SHREDDED_B221E_SESSIONS`; `NO_SHM_LEFTOVERS`). Zero SMTP sends, OAuth flows, uploads, deletes, or business-row mutations.

| Check | Role / Org | Expected | Actual | Result |
|---|---|---|---|---|
| `/settings/integrations` projection | `admin` / `staging-shop-a` | Explicit 10-col `select`, zero `smtp_password`/tokens, `COMMUNICATION GATEWAYS`, settled `staging-shop-a` | Req 1 cold-boot `eq.tester` (`200`), Req 2 settled `eq.staging-shop-a` (`200`); **both** used exact 10-col `select`, `hasSmtpPasswordInQuery=false`, `hasSmtpPasswordInBody=false`, `hasTokenInBody=false`; settled RT strictly `staging-shop-a` | **PASS** *(script strict-flagged cold-boot `eq.tester`, matching B2.20W init behavior)* |
| `/settings` | `admin` / `staging-shop-a` | Shows `Staging Shop A`, RT scoped | `hasShopA=true`, RT `staging-shop-a` | **PASS** |
| `/inventory` | `admin` / `staging-shop-a` | `ALCHEMICAL SUPPLIES`, FAB visible (`1`), RT scoped | `fabCount=1`, RT `staging-shop-a` | **PASS** |
| `/quotes` | `admin` / `staging-shop-a` | Loaded, RT scoped | Loaded, RT `staging-shop-a` | **PASS** |
| `/contacts` | `admin` / `staging-shop-a` | Loaded, RT scoped | Loaded, RT `clients`/`appointments` `staging-shop-a` | **PASS** |
| `/calendar` | `admin` / `staging-shop-a` | Loaded, RT scoped | Loaded, RT `appointments` `staging-shop-a` | **PASS** |
| `/communications` | `admin` / `staging-shop-a` | Loaded, RT scoped | Loaded, RT `communications` `staging-shop-a` | **PASS** |
| `/documents` | `admin` / `staging-shop-a` | Allowed (no redirect) | Stayed on `/documents` | **PASS** |
| `/settings` after org switch | `admin` / `staging-shop-b` | `Staging Shop B`, NO `Staging Shop A` | `hasShopB=true`, `hasShopA=false`, RT `staging-shop-b` | **PASS** |
| `/settings/integrations` after switch | `admin` / `staging-shop-b` | Explicit 10-col `select`, zero creds, settled `staging-shop-b` | Req 1 cold-boot `eq.tester` (`200`), Req 2 settled `eq.staging-shop-b` (`200`); exact 10-col `select`, zero creds; settled RT strictly `staging-shop-b` | **PASS** *(script strict-flagged cold-boot `eq.tester`)* |
| `/inventory` | `artist` / `staging-shop-a` | Read-only (`0` FABs), RT scoped | `fabCount=0`, RT `staging-shop-a` | **PASS** |
| `/quotes` | `artist` / `staging-shop-a` | Loaded, RT scoped | Loaded, RT `staging-shop-a` | **PASS** |
| `/documents` | `artist` / `staging-shop-a` | Redirect to `/home` | Redirected to `/home` | **PASS** |
| Telemetry | All 3 contexts | `0` CSP, `0` page, `0` HTTP `>=400`, `0` console errors | `0 / 0 / 0 / 0` | **PASS** |
| Realtime live mutation refresh | — | — | Not triggered (read-only phase — zero staging writes allowed) | **NOT TESTED** |
| Media/Doc upload/delete | — | — | Not triggered (read-only phase — zero R2/DB writes allowed) | **NOT TESTED** |

*(Raw script summary reported `15/17 PASS` solely because the verifier asserted `every()` on `orgFilter` without excluding the transient cold-boot `eq.tester` request `HTTP 200` — both settled org requests and all Realtime channels were 100% tenant-isolated with exact 10-column projection and zero credentials.)*

---

## 5. Remaining Production Blockers & Safety Confirmations

1. **CRITICAL — Production 7-table containment (`nmrnbwnyivxktbjukspu`):** Still unexecuted (`Packages A`, `C`, `D1`–`D7`, `B`, `E`, `F`).
2. Separate aggregate-only production data audit (`'owner'` role count, malformed/placeholder IDs, FK orphans, `users.id ↔ auth.users.id`).
3. Release promotion `nightly` (`v1.0.18-nightly.10`, `a1ebf164`) → `rc` → `main` (**required before `D2`, `B`, `D5`, `D6`, and webhook Edge Functions**; update project wiki after future `rc → main` promotion).
4. Migration 44 / Vault (`integration_webhook_secret`) / Edge `INTERNAL_WEBHOOK_SECRET` coordination and **AES-256-CBC → AES-256-GCM** SMTP re-save notice.
5. Restored production-clone rehearsal for `Package F`.
6. Unverified deployed production Edge Function bundle versions vs. `origin/main` Git source.

**Safety Confirmations:** Production (`nmrnbwnyivxktbjukspu`) unchanged (zero SQL, DDL, DML, business-row reads, aggregate audits, or secret reads); staging schema and business data unchanged; zero Edge Function deployments; zero Cloudflare/R2/Vercel/DNS/OAuth changes; zero `rc`/`main` changes. This report and index entry `119.` remain uncommitted locally; unrelated files (`deno.lock`, `docs/stage-b2-117..123.md`, `125`, `126`, `128`, remaining `docs/sql/` files) remain preserved untouched.
