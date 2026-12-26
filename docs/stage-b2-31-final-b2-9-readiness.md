# Stage B2.31 — Final Stage B2.9 Readiness Summary

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PostgreSQL `17.12.0.010`, `pg_net 0.20.4`, `ACTIVE_HEALTHY`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified.  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`  
**Stage B2.9 Verdict:** **`PASS — B2.9 READINESS PLANS COMPLETE`** *(means planning & verification deliverables are complete; does **NOT** mean live JWT, SMTP, Google OAuth, V-12, or production `pg_net` work are complete).*

---

## 1. Status Separation (Verified Facts vs. Plans vs. Prerequisites)

| Category | Items |
|---|---|
| **Verified facts** | Staging baseline exact match (`35` migrations, `44` once, `vault.secrets=2`, `net_queue=0`, `net_responses=5`, `17` active Edge Functions, C1/C2 SHA-256 unchanged, Shop A `122616`/`0`, Shop B `6030`/`0`); `extensions.apply_pg_net_grants()` body confirmed read-only; `ZERO_FLUTTER_AUTH_GOOGLE_CALLERS`; Deno `19/19`, `127/127`, Worker `13/13` verification reruns passed |
| **Proposed changes (NOT executed)** | Staging/prod `pg_net` `supabase_admin` grant/revoke + rollback SQL ([B2.28](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-28-pg-net-remediation-plan.md)); Google OAuth Step 1 caller + `--no-verify-jwt` deploy ([B2.29](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-29-google-oauth-implementation-plan.md)); V-12 Worker `BrokerStorageProvider` + durable audit sink ([B2.30](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-30-v12-worker-implementation-plan.md)) |
| **Unverified assumptions** | Production `nmrnbwnyivxktbjukspu` `pg_net` version/ACLs (not queried); whether `ALTER EXTENSION pg_net UPDATE` preserves Option B revokes; Google OAuth scope verification timeline; `workerd` `< 128 MiB` RAM under 5× 20 MiB concurrent uploads |
| **External prerequisites** | Operator-supplied short-lived staging JWTs; approved SMTP sandbox & test inbox; non-prod GCP OAuth client & test Google account; Cloudflare account/R2 buckets/Durable Object/audit sink; Supabase Support (`supabase_admin`) for `pg_net` |
| **Required approvals** | Separate explicit approvals for (1) Track C/E live JWT execution, (2) Track D SMTP test sends, (3) `pg_net` Option B/C change, (4) Google OAuth secrets + `--no-verify-jwt` deploy, (5) V-12 buckets/secrets/deploy, (6) any production action |

---

## 2. Verification Reruns Executed in B2.9

*(Zero source code changed in B2.9; these are **verification reruns**, not new feature validation.)*

| Command | Exit Code | Result |
|---|---:|---|
| `deno check --no-lock --node-modules-dir=none supabase/functions/*/index.ts` | `0` | **`DENO_CHECK_OK count=19`** |
| `deno test --allow-read --allow-net=127.0.0.1 --no-lock --node-modules-dir=none supabase/functions/` | `0` | **`127 passed \| 0 failed`** |
| `deno test --config workers/r2-signing-broker/deno.json --allow-read --no-lock --node-modules-dir=none workers/r2-signing-broker/src/broker_test.ts` | `0` | **`13 passed \| 0 failed`** |

---

## 3. Verified Staging Baseline (`lciosyezfsmbyyxhbonn`)

- **Migrations:** `35` total, `44` count = `1`.
- **Edge Functions (`17` active, unchanged):** `shop-user-auth-help` v3 (`true`), `update-recovery-password` v3 (`true`), `create-platform-admin` v5 (`true`), `claim-shop-request` v6 (`false`), `submit-shop-request` v5 (`false`), `report-crash` v5 (`false`), `platform-email` v2 (`true`), `disconnect-integration` v5 (`true`), `save-smtp-config` v5 (`true`), `test-smtp-connection` v5 (`true`), `get-google-contacts` v5 (`true`), `sync-all-appointments` v5 (`true`), `media-storage` v4 (`true`), `send-email` v5 (`false`), `sync-appointment` v5 (`false`), `sync-contact` v5 (`false`), `auth-google` v4 (`true` — stale/deferred).
- **Vault & `pg_net`:** `vault.secrets = 2`, `net.http_request_queue = 0`, `net._http_response = 5`.
- **Table counts:** `organizations=2`, `users=6`, `auth.users=6`, `settings=2`, `storage_providers=8`, `media_objects=2`, `media_upload_sessions=2`, `storage_audit_logs=12`, `platform_email_settings=1`, `requests=1`, `crash_reports=1`; all 15 other tracked tables (`clients`, `appointments`, `communications`, docs, ID scans, integrations, `platform_email_secrets`, M44 tables) = `0`.
- **Storage & Fixtures:** `staging-shop-a` `122616`/`0`/`5368709120`; `staging-shop-b` `6030`/`0`/`5368709120`; C1 (`19c2f0ee-...`) `object_key_sha256=1653b6ebdd3cb2625bb1442e8ca25e7265de51b832c0c5cce2ec318575abb1df`, `thumb_key_sha256=c6578445123ff5119af5ea9010ee5333791f3c5218dd160fbd04b9d952ed8947`; C2 (`ef5d4d3a-...`) `object_key_sha256=2314581712dcd9c6bd347a37b0c607db4d421d3880fbf1bb2ef7d72d8dcf62ec`, `thumb_key_sha256=e8094246c92ffa92c2f10458388ff84b3b6a89641acd9c1be20eecc203c26e98`.

---

## 4. Explicit Open Blockers (NOT Downgraded by Planning Docs)

1. **Operator-supplied staging sessions for live JWT Track C/E** (`BLOCKED — OPERATOR SESSION INPUT REQUIRED`).
2. **Approved SMTP sandbox and test inbox for Track D** (`BLOCKED — approved SMTP sandbox unavailable`).
3. **Google OAuth non-production credentials and Flutter Step 1 caller** (`auth-google` v4 stays deferred; must deploy with `--no-verify-jwt`).
4. **V-12 Worker broker implementation and durable fail-closed audit sink** (`id-scans` hard-blocked; `private-documents` deferred).
5. **Production `pg_net` compatibility assessment** (pending real production evidence in a future approved production preflight).
