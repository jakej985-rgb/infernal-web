# Stage B2.25 — Final Stage B2.8 Regression & Staging Baseline Report

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PostgreSQL `17.12.0.010`, `pg_net 0.20.4`, `ACTIVE_HEALTHY`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified.  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`

---

## 1. Stage B2.8 Verdicts

| Gate | Verdict |
|---|---|
| **Session enablement (Phase A)** | **`BLOCKED — SAFE SESSION ACCESS UNAVAILABLE`** |
| **Live Track C/E (Phases B–C)** | **`BLOCKED — NO SAFE STAGING SESSIONS`** |
| **Track D SMTP sandbox (Phase D)** | **`BLOCKED — approved SMTP sandbox unavailable`** |
| **`pg_net 0.20.4` compatibility (Phase E)** | **`PASS — CURRENT PERMISSIONS VERIFIED SUFFICIENT`** |
| **Google OAuth & V-12 readiness (Phase F)** | **Documented (not deployed; prerequisites listed in [B2.24](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-24-google-v12-readiness.md))** |
| **Overall Stage B2.8** | **`PARTIAL — SECURITY IMPROVED; DOCUMENTED BLOCKERS REMAIN`** |

---

## 2. Local Regression Results (Executed in B2.8)

| Command | Exit Code | Result | vs. B2.7 |
|---|---:|---|---|
| `deno check --no-lock --node-modules-dir=none supabase/functions/*/index.ts` | `0` | **`DENO_CHECK_OK count=19`** | Match (`19/19`) |
| `deno test --allow-read --allow-net=127.0.0.1 --no-lock --node-modules-dir=none supabase/functions/` | `0` | **`127 passed \| 0 failed`** | Match (`127/127`) |
| `deno test --config workers/r2-signing-broker/deno.json --allow-read --no-lock --node-modules-dir=none workers/r2-signing-broker/src/broker_test.ts` | `0` | **`13 passed \| 0 failed`** | Match (`13/13`) |

*(Zero code, SQL, migration, permission, or Flutter changes occurred in B2.8; SQL `455/455` and Flutter `244/244` remain historical prior evidence only.)*

---

## 3. Final Read-Only Staging Baseline (`lciosyezfsmbyyxhbonn`)

| Check | Expected | Observed | Match |
|---|---:|---:|---|
| Applied migrations | `35` (`44` once) | `35` (`44` count = `1`) | Yes |
| `vault.secrets` | `2` | `2` | Yes |
| `net.http_request_queue` / `net._http_response` | `0` / `5` | `0` / `5` | Yes |
| `organizations` / `users` / `auth.users` / `settings` | `2` / `6` / `6` / `2` | `2` / `6` / `6` / `2` | Yes |
| `storage_providers` / `media_objects` / `media_upload_sessions` / `storage_audit_logs` | `8` / `2` / `2` / `12` | `8` / `2` / `2` / `12` | Yes |
| `platform_email_settings` / `platform_email_secrets` | `1` / `0` | `1` / `0` | Yes |
| `requests` / `crash_reports` | `1` / `1` | `1` / `1` | Yes |
| All other tracked tables (`clients`, `appointments`, `communications`, docs, ID scans, integrations, M44 tables) | `0` each | `0` each | Yes |
| `staging-shop-a` (`used` / `reserved` / `quota`) | `122616` / `0` / `5368709120` | `122616` / `0` / `5368709120` | Yes |
| `staging-shop-b` (`used` / `reserved` / `quota`) | `6030` / `0` / `5368709120` | `6030` / `0` / `5368709120` | Yes |
| C1 (`19c2f0ee-7288-4142-829b-c2072439fd11`) `object_key_sha256` | `1653b6ebdd3cb2625bb1442e8ca25e7265de51b832c0c5cce2ec318575abb1df` | Exact match | Yes |
| C1 `thumb_key_sha256` | `c6578445123ff5119af5ea9010ee5333791f3c5218dd160fbd04b9d952ed8947` | Exact match | Yes |
| C2 (`ef5d4d3a-2416-429a-abb5-a65f4c13b74b`) `object_key_sha256` | `2314581712dcd9c6bd347a37b0c607db4d421d3880fbf1bb2ef7d72d8dcf62ec` | Exact match | Yes |
| C2 `thumb_key_sha256` | `e8094246c92ffa92c2f10458388ff84b3b6a89641acd9c1be20eecc203c26e98` | Exact match | Yes |
| `pg_publication_tables` (`schemaname = 'net'`) | `[]` | `[]` | Yes |
| Custom login roles (excl. built-ins) | `cli_login_postgres` only | `cli_login_postgres` only | Yes |

Zero records created, zero deletions needed, zero `GRANT`/`REVOKE` executed, zero deployments performed, zero production access, zero Git commits/pushes/merges/PR changes.

---

## 4. Remaining Blockers

1. **Operator-supplied short-lived staging sessions** for live JWT **Track C & Track E** (no duplicate accounts or password resets).
2. **Approved staging SMTP sandbox & test inbox** for **Track D**.
3. **Production `pg_net 0.20.4` `PUBLIC` grant remediation** via `supabase_admin` (Supabase Support) with paired explicit `postgres` `INSERT` + sequence `USAGE, SELECT` grants ([B2.23](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-23-pg-net-compatibility-assessment.md)), or `pg_net 1.0.0+`.
4. **Google OAuth setup** (non-prod client, redirect URI, secrets, scopes review, test account, Flutter Step 1 caller, `--no-verify-jwt` deploy over stale `auth-google` v4).
5. **V-12 Worker broker** (3 private R2 buckets, `wrangler.toml`, durable fail-closed audit sink, `workerd`/real-R2/multi-POP tests, `BrokerStorageProvider`, secret cutover).
