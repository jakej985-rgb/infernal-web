# Stage B2.108 — V-12 Staging Worker Secret Provisioning Report (Retry)

**Date:** 2026-12-26 (UTC)  
**Cloudflare Account:** `Jakej985@gmail.com's Account` (`ed2576400ca84224f92d2ef3fbea5a19`)  
**Target Worker:** `infernal-r2-signing-broker-staging`  
**Config:** [wrangler.staging.toml](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/wrangler.staging.toml) (unchanged)  
**Status:** **`PASS — FIVE STAGING WORKER SECRETS PROVISIONED & VERIFIED (NAMES ONLY; WORKER STILL DARK)`**

---

## 1. Git State (Initial & Final)
- **Worktree / branch / HEAD / upstream:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472` / `none`
- **Initial state:** `staged=0`, `modified=56`, `untracked=183`, `short=194`, `stash=0`
- **Final state (post-report):** `staged=0`, `modified=56`, `untracked=184`, `short=195`, `stash=0` *(+1 new file: `docs/stage-b2-108-v12-worker-staging-secret-provisioning.md`; `docs/stage-b2-final-readiness-report.md` was already untracked)*
- **Primary worktree (`/home/m3tal/apps/infernal-web`):** `short=3` — untouched.
- **Checkpoint worktree (`/home/m3tal/apps/infernal-web-checkpoint`):** `short=0` — untouched.

## 2. Pre-Provisioning Verification
- **Account identity verified:** `Jakej985@gmail.com's Account` (`ed2576400ca84224f92d2ef3fbea5a19`).
- **Pre-mutation Worker version:** `feba914c-7781-4bdf-94d1-77eea3193722` (`Source: Upload`, `2026-12-26T19:38:18.496Z`).
- **Pre-mutation `infernal-bootstrap` version:** `f386cb28-6bb6-4ca7-8109-3dcd8665afe3`.
- **Bindings verified:** `BUCKET_MEDIA → infernal-media-staging`, `BUCKET_DOCS → infernal-docs-staging`, `BUCKET_ID_SCANS → infernal-id-scans-staging`, `NONCE_GUARD → NonceGuardDurableObject`.
- **Initial secret-name inventory:** `[]` (`0` secrets — all 5 target names confirmed absent).
- **Pre-mutation local validation (`scripts/v12-broker-preflight.mjs`, `deploy-ready` mode, in-memory env):** **`18/18` passed, `0` errors**, zero secret leakage.
- *(Note: An initial read-only preflight call hit HTTP `401` on the cached Wrangler OAuth token before Wrangler refreshed it; zero mutations occurred, and re-running with fresh token read per request succeeded cleanly.)*

## 3. Five Secrets Provisioned (Generation / Source & Handling)
All 5 values were verified pairwise distinct (`5` unique secret strings) and passed sequentially via `stdin` to `wrangler secret put <NAME> -c wrangler.staging.toml` from a cleaned-up temp dir (**zero** CLI arguments, **zero** temp files, **zero** shell history, **zero** echoed values or hashes):

| # | Secret Name | Source / Generation Method (No Values) | CLI Exit | Leaked in CLI Output? | Resulting `Secret Change` Version ID (UTC) |
| --- | --- | --- | ---: | --- | --- |
| 1 | `BROKER_HMAC_KEYS_JSON` | 3 independent 32-byte OS CSPRNG keys (`secrets.token_bytes(32).hex()`) matching `validateCallerServiceConfigs` for `media-storage` (`media-storage-staging-v1`: `portfolio`, `private_media`), `private-documents` (`private-documents-staging-v1`: `private_document`), and `id-scans` (`id-scans-staging-v1`: `id_scan`), all 7 broker ops. Retained in local OS keyring (`libsecret`) for future caller cutover. | `0` | `false` | `3adbf5ca-04e6-42b6-9322-6446f5b54209` (`19:42:58.810Z`) |
| 2 | `CAPABILITY_SIGNING_SECRET` | Independent 32-byte OS CSPRNG secret (`64` lowercase hex chars). Retained in local OS keyring (`libsecret`). | `0` | `false` | `5d2cfd8d-5829-4e5c-a96c-2cd873614343` (`19:43:00.478Z`) |
| 3 | `ALLOWED_ORIGINS` | Exact approved staging origin `https://infernal-web-git-nightly-m3tal-creates.vercel.app` (HTTPS only, no wildcard, no `localhost`, no prod origin; validated by `v12-broker-preflight.mjs` / `parseAllowedOrigins()`). | `0` | `false` | `2dc11c95-85d9-410a-a782-0d22737170db` (`19:43:02.559Z`) |
| 4 | `AUDIT_WRITER_URL` | `https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/broker-audit-writer` (verified live staging endpoint). | `0` | `false` | `bb866cf6-7ded-48a4-8469-24f376ca37b9` (`19:43:04.233Z`) |
| 5 | `AUDIT_WRITER_AUTH_TOKEN` | Reused **verbatim** in-memory from local OS keyring (`BROKER_AUDIT_WRITER_TOKEN`, `64` lowercase hex chars, verified against Supabase staging in B2.20D; never regenerated, printed, hashed, or written to disk). | `0` | `false` | `d062c7c5-f6f4-442f-8937-8042d8eb569a` (`19:43:05.896Z`) |

*(Keyring identifiers and credential-store metadata are intentionally omitted. Zero credential values, key material, hashes, or Authorization headers appear anywhere in this report or repository.)*

## 4. Post-Provisioning Verification (Name-Only & Metadata)
- **Final secret-name inventory (`wrangler secret list`):** `['ALLOWED_ORIGINS', 'AUDIT_WRITER_AUTH_TOKEN', 'AUDIT_WRITER_URL', 'BROKER_HMAC_KEYS_JSON', 'CAPABILITY_SIGNING_SECRET']`
  - `ADDED`: exact 5 target names.
  - `REMOVED`: `[]`.
- **Deployment / code-upload transparency:**
  - **Zero code uploads occurred** (`Source: Upload` remains `feba914c-7781-4bdf-94d1-77eea3193722` from `2026-12-26T19:38:18.496Z`).
  - As standard Cloudflare Workers behavior, each `wrangler secret put` automatically created a secret-only deployment version (`Source: Secret Change`); current active version is **`d062c7c5-f6f4-442f-8937-8042d8eb569a`** (`2026-12-26T19:43:05.896Z`).
- **Exposure remains dark:** `subdomain: {'enabled': False, 'previews_enabled': False}`, `0` custom domains.
- **Other Workers untouched:** Account scripts `['infernal-bootstrap', 'infernal-r2-signing-broker-staging']`; `infernal-bootstrap` unchanged (`f386cb28-6bb6-4ca7-8109-3dcd8665afe3`).
- **R2 staging baseline unchanged:** `infernal-media-staging` (`4` / `129 kB`), `infernal-docs-staging` (`0` / `0 B`), `infernal-id-scans-staging` (`0` / `0 B`). `infernal-media` was **not** inspected.
- **Runtime behavior note:** Runtime operation is **NOT** claimed verified merely from secret-name presence; the Worker remains dark with zero routes/public exposure pending separately authorized staging route/testing steps.

## 5. Exact External Mutations & Zero-Mutation Confirmations
- **Only authorized external mutations executed:** Provisioned the 5 named staging secrets on `infernal-r2-signing-broker-staging` (creating 5 Cloudflare `Source: Secret Change` versions; zero code redeploy).
- **Failed / partial operations:** `NONE` (`5/5` succeeded on first write).
- **Worker code/config, DO config, `infernal-bootstrap`, R2, Supabase, active callers, Flutter, legacy `R2_*` secrets, production (`nmrnbwnyivxktbjukspu`), Git history, PR #172:** **`ZERO`**.
