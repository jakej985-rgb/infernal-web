# Stage B2.35 — Final Stage B2.10 Regression & Baseline Report

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PostgreSQL `17.12.0.010`, `pg_net 0.20.4`, `ACTIVE_HEALTHY`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified.  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`

---

## 1. Stage B2.10 Verdicts

| Scope | Verdict |
|---|---|
| **`pg_net` Preflight / Approval Gate (Phases A–B)** | **`PARTIAL — PREFLIGHT COMPLETE; APPROVAL OR TEST DEPENDENCY REMAINS`** |
| **Phase C Execution (`stage-b2-33-...`)** | **Not executed / report intentionally omitted** (stopped at §9 approval gate) |
| **Track C/E Live JWT (Phase D)** | **`BLOCKED — NO SAFE STAGING SESSIONS`** |
| **Track D SMTP Sandbox (Phase E)** | **`BLOCKED — approved SMTP sandbox unavailable`** |
| **Overall Stage B2.10** | **`PARTIAL — SECURITY IMPROVED; DOCUMENTED BLOCKERS REMAIN`** |

---

## 2. Local Regression Results (Executed in B2.10)

| Command | Exit Code | Result |
|---|---:|---|
| `deno check --no-lock --node-modules-dir=none supabase/functions/*/index.ts` | `0` | **`DENO_CHECK_OK count=19`** |
| `deno test --allow-read --allow-net=127.0.0.1 --no-lock --node-modules-dir=none supabase/functions/` | `0` | **`127 passed \| 0 failed`** |
| `deno test --config workers/r2-signing-broker/deno.json --allow-read --no-lock --node-modules-dir=none workers/r2-signing-broker/src/broker_test.ts` | `0` | **`13 passed \| 0 failed`** |

*(Track B webhook validation was not re-run because zero `pg_net` permissions were changed. Zero live JWT requests were executed.)*

---

## 3. Staging Baseline Verification (`lciosyezfsmbyyxhbonn`, Read-Only)

| Check | Expected | Observed | Match |
|---|---:|---:|---|
| `migrations_total` / `migrations_m44` | `35` / `1` | `35` / `1` | Yes |
| `vault_secrets` / `net_queue` / `net_responses` | `2` / `0` / `5` | `2` / `0` / `5` | Yes |
| `organizations` / `users` / `auth_users` | `2` / `6` / `6` | `2` / `6` / `6` | Yes |
| `media_objects` / `media_upload_sessions` / `storage_audit_logs` | `2` / `2` / `12` | `2` / `2` / `12` | Yes |
| `requests` / `crash_reports` | `1` / `1` | `1` / `1` | Yes |
| `staging-shop-a` (`used` / `reserved` / `quota`) | `122616` / `0` / `5368709120` | `122616` / `0` / `5368709120` | Yes |
| `staging-shop-b` (`used` / `reserved` / `quota`) | `6030` / `0` / `5368709120` | `6030` / `0` / `5368709120` | Yes |
| C1 (`19c2f0ee-7288-4142-829b-c2072439fd11`) `object_key_sha256` | `1653b6ebdd3cb2625bb1442e8ca25e7265de51b832c0c5cce2ec318575abb1df` | Exact match | Yes |
| C1 `thumb_key_sha256` | `c6578445123ff5119af5ea9010ee5333791f3c5218dd160fbd04b9d952ed8947` | Exact match | Yes |
| C2 (`ef5d4d3a-2416-429a-abb5-a65f4c13b74b`) `object_key_sha256` | `2314581712dcd9c6bd347a37b0c607db4d421d3880fbf1bb2ef7d72d8dcf62ec` | Exact match | Yes |
| C2 `thumb_key_sha256` | `e8094246c92ffa92c2f10458388ff84b3b6a89641acd9c1be20eecc203c26e98` | Exact match | Yes |

---

## 4. Boundaries & Remaining Blockers
- Zero `GRANT`/`REVOKE`/`ALTER EXTENSION`, zero Vault/secret/R2/migration changes, zero deployments, zero production access, zero Git commits/pushes/merges/PR changes.
- Open blockers: (1) explicit approval + `supabase_admin` execution for `pg_net` Phase C, (2) operator-supplied staging JWTs for Track C/E, (3) approved SMTP sandbox for Track D, (4) Google OAuth creds + Flutter Step 1 caller + `--no-verify-jwt` deploy, (5) V-12 Worker broker wiring + durable audit sink, (6) production `pg_net` preflight.
