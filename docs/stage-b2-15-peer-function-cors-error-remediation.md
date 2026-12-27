# Stage B2.15 — Six Peer Edge Functions CORS & Error-Sanitization Remediation

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified.  
**Verdict:** `PASS — SIX PEER FUNCTIONS HARDENED AND VERIFIED`

---

## 1. Scope

Remediated pre-existing wildcard CORS (`Access-Control-Allow-Origin: *`) and raw DB/Auth/provider `error.message` leakage on **exactly six** peer Edge Functions:
1. `shop-user-auth-help` (`verify_jwt = true`)
2. `update-recovery-password` (`verify_jwt = true`)
3. `create-platform-admin` (`verify_jwt = true`)
4. `claim-shop-request` (`verify_jwt = false`, `--no-verify-jwt`)
5. `submit-shop-request` (`verify_jwt = false`, `--no-verify-jwt`)
6. `report-crash` (`verify_jwt = false`, `--no-verify-jwt`)

No changes were made to `supabase/config.toml`, `supabase/migrations/`, `supabase/functions/shared/`, `report-crash/alerts.ts` (already modified prior to B2.6 to apply `redactSensitiveUrls`), Flutter code, or `workers/r2-signing-broker/`.

---

## 2. Code Changes

Each of the six functions was refactored into a testable `handler.ts` (injectable `getEnv`, `createAdminClient`, optional `waitUntil`), a thin `index.ts` entrypoint, and a `handler_test.ts` regression suite reusing `../shared/integration_security.ts` (`parseAllowedOrigins`, `buildIntegrationCorsHeaders`, `isOriginAllowed`, `safeJsonResponse`, `SECURITY_RESPONSE_HEADERS`, `redactSensitiveUrls`):

- **Tracked diffs (`git diff --stat`):** `7 files changed, 88 insertions(+), 992 deletions(-)` across the six `index.ts` wrappers plus the pre-existing 12-line `report-crash/alerts.ts` diff.
- **New files (12):**
  - `supabase/functions/shop-user-auth-help/{handler.ts,handler_test.ts}`
  - `supabase/functions/update-recovery-password/{handler.ts,handler_test.ts}`
  - `supabase/functions/create-platform-admin/{handler.ts,handler_test.ts}`
  - `supabase/functions/claim-shop-request/{handler.ts,handler_test.ts}`
  - `supabase/functions/submit-shop-request/{handler.ts,handler_test.ts}`
  - `supabase/functions/report-crash/{handler.ts,handler_test.ts}`

### Security Controls Enforced
- **Strict CORS allowlist (`ALLOWED_ORIGINS`):**
  - Disallowed `Origin` → `403 {"error":"Origin not allowed.","code":"origin_forbidden"}` with **no** `Access-Control-Allow-Origin` header.
  - Allowed `Origin` → exact origin echoed + `Vary: Origin` (never `*`).
  - Missing `Origin` → permitted for native/non-browser clients without `Access-Control-Allow-Origin`.
- **Response hardening:** `X-Content-Type-Options: nosniff` and `Cache-Control: no-store, no-cache, must-revalidate` via `SECURITY_RESPONSE_HEADERS`.
- **Error sanitization:** Malformed JSON → `400 invalid_json`; all database/Auth/provider failures return sanitized client messages with stable machine-readable `code`s; internal diagnostic logging avoids raw exception strings and credentials.
- **Static audits:**
  - Wildcard CORS grep across all 6 directories: **`ZERO_WILDCARD_CORS_OK`**
  - Wildcard CORS grep across all 19 functions in `supabase/functions/`: **`ZERO_WILDCARD_CORS_ALL_OK`**
  - `error.message` / literal `Access-Control-Allow-Origin` grep across the 6 `handler.ts` + `index.ts` files: **`NO_RAW_ERROR_MESSAGE_OR_ACAO`**

---

## 3. Local Verification (Pre-Deployment)

| Command | Exit Code | Result |
|---|---:|---|
| `deno check --no-lock --node-modules-dir=none supabase/functions/*/index.ts` | `0` | **`DENO_CHECK_OK count=19`** |
| `deno test --allow-read --allow-net=127.0.0.1 --no-lock --node-modules-dir=none supabase/functions/` | `0` | **`121 passed \| 0 failed`** (`109` prior + `12` new handler tests) |
| `deno test --config workers/r2-signing-broker/deno.json --allow-read --no-lock --node-modules-dir=none workers/r2-signing-broker/src/broker_test.ts` | `0` | **`13 passed \| 0 failed`** |

*(Each of the 6 `handler_test.ts` files adds 2 test cases covering CORS allowlist/missing-Origin/methods AND auth/role/JSON/schema/sanitized-error handling.)*

---

## 4. Sequential Staging Deployment (`lciosyezfsmbyyxhbonn`)

Deployed sequentially via explicit `--remote=lciosyezfsmbyyxhbonn` (exit code `0` for all 6; total window `2026-12-26T17:25:47.282Z`–`2026-12-26T17:26:08.154Z`, `21s`).

> **CLI label note:** Supabase CLI prints `· production` as the environment label for the linked project's primary branch (`infernal-web-preview`, ref `lciosyezfsmbyyxhbonn`). Production project `nmrnbwnyivxktbjukspu` was never targeted or accessed.

| # | Function | Pre-Ver → Post-Ver | `verify_jwt` | Deploy Window (UTC) | `updated_at` (ms) | Post `ezbr_sha256` | Post `source_sha256` |
|---:|---|---:|:---:|---|---:|---|---|
| 1 | `shop-user-auth-help` | `2` → **`3`** | `true` | `17:25:47.282Z`–`17:25:51.182Z` | `1798305949901` | `070e7b732f96c57303684afe1dbab0f98a0633b3984a48eeb23f50a5505a137e` | `70c1a317689b4cedbf6c6737f5a1cb43824add3db31c7712e274c8471253e918` |
| 2 | `update-recovery-password` | `2` → **`3`** | `true` | `17:25:51.186Z`–`17:25:54.336Z` | `1798305953148` | `5fc8944fc540c1e9e54e9814aa6a39ee1cd0d7df89c04ac8a7bc83f39e60b602` | `8ffa281d279fb5876065d2be9c8804e3d766278be42cf285c0220a8b90428720` |
| 3 | `create-platform-admin` | `4` → **`5`** | `true` | `17:25:54.340Z`–`17:25:57.405Z` | `1798305956219` | `f55bb6784b0bf37466c4e5a623ef6b62d00570834b44386c4bd5e652683e2524` | `f9cc42617dc03a836dc6202180a7e68dc2cc932f11a6fe7cc23c65ea1fdeaf90` |
| 4 | `claim-shop-request` | `5` → **`6`** | `false` | `17:25:57.410Z`–`17:26:01.159Z` | `1798305959794` | `bac5e4c41aa365fdf079eb2738f8c5947fd3e2bbd9e530c81bdd851f30d8ad64` | `f64d45fc687cccde95f3352589a8fac303cc39289a7e2861712f6706633a190f` |
| 5 | `submit-shop-request` | `4` → **`5`** | `false` | `17:26:01.163Z`–`17:26:04.402Z` | `1798305963222` | `1b6271b7c2626ce1242bb55a742f896cb8346fedd4e36da5ebdf7c7ecf1a3307` | `0a1b9707fee88839eac917b6ed811ac79021a87d9b0389a610e6f48ed9ace4a5` |
| 6 | `report-crash` | `4` → **`5`** | `false` | `17:26:04.407Z`–`17:26:08.154Z` | `1798305966974` | `bca4c67b93d9dfd886b65cdacd83c327ae77eefb6489f4d00127c02754162b54` | `0cb7f35a34f3bd61cbef629dd3977472e1f830dea94b9957df77aedc97f89457` |

*(Pre-remediation versions reflect the Phase 4 secret-reload `+1` increment over B2.10 versions: `shop-user-auth-help` `44aab8e2...`, `update-recovery-password` `8bc55f5d...`, `create-platform-admin` `0163314f...`, `claim-shop-request` `98a00282...`, `submit-shop-request` `2cb77fb9...`, `report-crash` `72f83f69...`.)*

All **11** other active Edge Functions (`platform-email` v2, `send-email` v5, `sync-appointment` v5, `sync-contact` v5, `disconnect-integration` v5, `save-smtp-config` v5, `test-smtp-connection` v5, `get-google-contacts` v5, `sync-all-appointments` v5, `auth-google` v4, `media-storage` v4) remained **completely untouched** (`17` total active functions confirmed via `list_edge_functions`).

---

## 5. Non-Mutating Hosted HTTP Verification (`42/42 PASS`)

Allowed staging origin tested: `https://infernal-web-git-nightly-m3tal-creates.vercel.app`.  
Disallowed origin tested: `https://evil.example`.

### A. CORS Preflight — All 6 Functions (`18/18 PASS`)
| Probe | Expected | Actual (All 6) |
|---|---|---|
| `OPTIONS` evil `Origin` | `403`, `ACAO=''`, `nosniff`, `no-store` | `403 {"error":"Origin not allowed.","code":"origin_forbidden"}`, `ACAO=''`, `X-Content-Type-Options: nosniff`, `Cache-Control: no-store, no-cache, must-revalidate` |
| `OPTIONS` allowed `Origin` | `200`, exact staging `ACAO`, `Vary` contains `Origin` | `200 ok`, exact staging `ACAO`, `Vary: Accept-Encoding, Origin`, `nosniff`, `no-store` |
| `OPTIONS` missing `Origin` | `200`, `ACAO=''` | `200 ok`, `ACAO=''`, `Vary: Accept-Encoding, Origin`, `nosniff`, `no-store` |

### B. `verify_jwt = true` Functions — Platform Gateway Auth (`9/9 PASS`)
On `shop-user-auth-help`, `update-recovery-password`, and `create-platform-admin`:
- `GET` no-auth → `401 {"code":"UNAUTHORIZED_NO_AUTH_HEADER","message":"Missing authorization header"}`
- `POST` no-auth → `401 {"code":"UNAUTHORIZED_NO_AUTH_HEADER","message":"Missing authorization header"}`
- `POST` invalid JWT (`Bearer not-a-jwt`) → `401 {"code":"UNAUTHORIZED_INVALID_JWT_FORMAT","message":"Invalid JWT"}`

> **Gateway vs. Handler Note:** The `Access-Control-Allow-Origin: *` header observed on these `401` responses is emitted by Supabase's platform edge gateway before the request reaches the function handler (same behavior documented for `media-storage` in Stage B2.12). Every response produced by the function handlers themselves (`OPTIONS` preflights on all 6 functions + all `GET`/`POST` checks below) enforces strict `ALLOWED_ORIGINS` with zero wildcard CORS.

### C. `verify_jwt = false` Functions — Direct Handler Enforcement (`15/15 PASS`)
| Function | `GET` allowed | `GET` missing `Origin` | `POST` evil `Origin` | `POST` malformed JSON (`{bad`) | `POST` empty object (`{}`) |
|---|---|---|---|---|---|
| `claim-shop-request` | `405 method_not_allowed` (exact `ACAO`) | `405 method_not_allowed` (`ACAO=''`) | `403 origin_forbidden` (`ACAO=''`) | `400 invalid_json` (exact `ACAO`) | `400 missing_invitation_details` (exact `ACAO`) |
| `submit-shop-request` | `405 method_not_allowed` (exact `ACAO`) | `405 method_not_allowed` (`ACAO=''`) | `403 origin_forbidden` (`ACAO=''`) | `400 invalid_json` (exact `ACAO`) | `400 invalid_email` (exact `ACAO`) |
| `report-crash` | `405 method_not_allowed` (exact `ACAO`) | `405 method_not_allowed` (`ACAO=''`) | `403 origin_forbidden` (`ACAO=''`) | `400 invalid_json` (exact `ACAO`) | `400 missing_error_message` (exact `ACAO`) |

All 15 responses returned `X-Content-Type-Options: nosniff` and `Cache-Control: no-store, no-cache, must-revalidate`. Database counts verified zero mutations (`requests = 1`, `crash_reports = 1`).

---

## 6. Verdict

`PASS — SIX PEER FUNCTIONS HARDENED AND VERIFIED`
