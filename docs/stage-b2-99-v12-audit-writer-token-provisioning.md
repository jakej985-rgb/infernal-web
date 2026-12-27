# Stage B2.99 — V-12 Audit Writer Token Provisioning Report

**Date:** 2026-12-26 (`2026-12-26T18:55:31Z`)  
**Target:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, `ACTIVE_HEALTHY`, PostgreSQL `17.12.0.010`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified.  
**Authorized Mutation Executed:** **Exactly one** — Supabase Edge Function secret `BROKER_AUDIT_WRITER_TOKEN` provisioned on `infernal-web-preview`.  
**Status:** **`PASS — BROKER_AUDIT_WRITER_TOKEN PROVISIONED ON STAGING`**

---

## 1. Git State (Initial & Final)
- **Worktree / branch / HEAD / upstream:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472` / `none`
- **Initial state (pre-report):** `staged=0`, `modified=56`, `untracked=173`, `short=185`, `stash=0`
- **Final state (post-report):** `staged=0`, `modified=56`, `untracked=174`, `short=186`, `stash=0` *(+1 new file: `docs/stage-b2-99-v12-audit-writer-token-provisioning.md`; `docs/stage-b2-final-readiness-report.md` was already untracked)*
- **Primary worktree (`/home/m3tal/apps/infernal-web`):** `short=3` (`M app/analysis_options.yaml`, `M app/pubspec.lock`, `?? .wrangler/`) — untouched.
- **Checkpoint worktree (`/home/m3tal/apps/infernal-web-checkpoint`):** `short=0` — untouched.

## 2. Verified Staging Project Identity
- **Project name:** `infernal-web-preview`
- **Project ref:** `lciosyezfsmbyyxhbonn`
- **Region / status / database:** `us-east-2` / `ACTIVE_HEALTHY` / PostgreSQL `17.12.0.010`
- **Pre-mutation secret count:** `17` (`BROKER_AUDIT_WRITER_TOKEN` confirmed absent before generation; no existing secret overwritten).
- *(Note: The Supabase CLI prints `· production` as the project's default-branch label even for the staging project `infernal-web-preview` (`lciosyezfsmbyyxhbonn`). Project ref `lciosyezfsmbyyxhbonn` was explicitly targeted on every command; production project `nmrnbwnyivxktbjukspu` was never referenced or contacted.)*

## 3. Secret Provisioned & Generation Method
- **Secret name:** `BROKER_AUDIT_WRITER_TOKEN`
- **Generation method:** Generated once via Python's OS-backed CSPRNG (`secrets.token_bytes(32).hex()` — 32 random bytes encoded as 64 lowercase hexadecimal characters). Independent of `BROKER_HMAC_KEYS_JSON`, `CAPABILITY_SIGNING_SECRET`, `INTERNAL_WEBHOOK_SECRET`, and all other application secrets.
- **Value handling:** Never printed, echoed, logged, placed in shell command arguments, stored in shell history, hashed/digested as verification evidence, or written into any repository file or documentation.
- **Transfer mechanism:** Written atomically inside a Python script to a mode-`0600` temporary environment file under `/dev/shm`, passed via `npx --no-install supabase secrets set --yes --remote=lciosyezfsmbyyxhbonn --env-file <temp>`, then overwritten with zero bytes, `fsync`'d, and unlinked in a `finally:` block. Absence of leftover temporary files was verified post-run.
- **First attempt (consent gate):** An initial invocation without `--yes` exited `1` with `HostedMutationConsentRequiredError` (`Nothing was changed`). The subsequent authorized run passed `--yes` and reused the **exact** retained keyring token without regenerating or overwriting it.

## 4. Secure Durable Retention
- **Retention method:** Stored in the local operating-system keyring (`libsecret`) prior to remote provisioning so the exact same credential remains available for the future, separately authorized Cloudflare Worker `AUDIT_WRITER_AUTH_TOKEN` provisioning step. Specific keyring identifiers and credential-store metadata are intentionally omitted here.
- **Fallback file store:** Not needed and not created.
- **Round-trip check:** Silent lookup verified readability and exact 64-character length both before and after remote provisioning without printing or hashing the value.

## 5. Verification Results (Safe Metadata Only)
- **CLI result:** Exit code `0`; `{"project_ref":"lciosyezfsmbyyxhbonn","count":1,"message":"Finished supabase secrets set."}`; CLI output scan confirmed `token_in_cli_output=false`.
- **Name-only secret inventory diff (no values or digests retrieved or reported):**
  - Pre-mutation: `17` secrets (`BROKER_AUDIT_WRITER_TOKEN` absent).
  - Post-mutation: `18` secrets (`BROKER_AUDIT_WRITER_TOKEN` present).
  - Exact set diff: `added=['BROKER_AUDIT_WRITER_TOKEN']`, `removed=[]`.
- **Edge Function inventory:** `17` functions; `broker-audit-writer` remains absent (`has_broker_audit_writer=false`).
- **Temporary file cleanup:** Verified zero `b220b-env.*` files remain under `/dev/shm`.

## 6. Zero-Mutation Confirmations
- **Other Supabase secrets changed:** `ZERO` (`BROKER_AUDIT_ALLOWED_ORGS`, `SUPABASE_*`, SMTP, `R2_*`, and all other staging secrets untouched).
- **Cloudflare mutations (secrets, R2, DO, Worker):** `ZERO`.
- **Edge Function deployments / `verify_jwt` changes:** `ZERO`.
- **Worker deployments / activations:** `ZERO`.
- **Database / migration / `pg_net` changes:** `ZERO`.
- **Production access / modifications (`nmrnbwnyivxktbjukspu`):** `ZERO`.
- **Git commits / pushes / merges / PR #172 changes:** `ZERO`.
- **Primary & checkpoint worktree changes:** `ZERO`.

## 7. Stop Condition
Execution stopped cleanly after provisioning and verifying `BROKER_AUDIT_WRITER_TOKEN` on Supabase staging. Future steps (`broker-audit-writer` deployment with `--no-verify-jwt`, live writer verification, Cloudflare `AUDIT_WRITER_AUTH_TOKEN` provisioning, R2/DO/Worker setup, and caller cutover) each remain separately gated.
