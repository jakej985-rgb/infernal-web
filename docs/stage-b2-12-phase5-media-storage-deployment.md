# Stage B2.12 — Phase 5: `media-storage` Review and Staging Deployment

**Phase 5 Verdict:** `PASS — MEDIA-STORAGE DEPLOYED AND VERIFIED`

---

## 1. Scope & Target

- **Function deployed:** `media-storage` **only** (upgrading stale pre-Migration-36 `v2`/`v3` bundle `e867a9e7...` to current `feature/private-documents-id-scans` source).
- **Target:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`).
- **Explicitly excluded:** `auth-google`, `private-documents`, `id-scans`, Worker broker deployment, R2 bucket/token edits, production (`nmrnbwnyivxktbjukspu`).

---

## 2. Source & Security Review

Inspected complete current source:
- `supabase/functions/media-storage/index.ts`, `handler.ts` (1,499 lines), `supabase_store.ts` (537 lines), `provider.ts`, `validation.ts`.
- `supabase/functions/shared/storage/routing.ts`, `provider.ts`, `security_utils.ts`.
- `supabase/config.toml` (`[functions.media-storage] verify_jwt = true`).

Confirmed security invariants:
- **Authentication:** `verify_jwt = true` at gateway + `supabaseAdmin.auth.getUser(token)` inside handler; missing/deleted profiles rejected (`403 account_inactive`).
- **Tenant isolation & role enforcement:** `isShopMemberOf` strictly permits active `admin`/`artist` in `targetOrgId` (denies `su` on upload, finalize, abort, download, list, and delete; allows `su` only on `storage-status` & `admin-reconcile`). `verifyEntityOwnership` checks `clients`/`appointments`/`users` scoped to `org.id`. Indistinguishable `404` responses (M1) on nonexistent and cross-org `abort`, `delete`, `download`, and `finalize`.
- **Upload / finalize / abort / delete / quota lifecycle:** Server-controlled `storageClassForCategory` (`artist_portfolio` → `portfolio`); immutable provider resolution (`resolveProviderForExistingObject`); atomic `media_begin_finalize` + `finalizingToken` lock + `If-None-Match: *` copy precondition; V-05 signed `Content-Length`; WebP structural validation; `failUpload` releases reservations; delete removes R2 objects **before** `media_delete_record` (returns `502` on R2 error so metadata is never falsely deleted); per-bucket `admin-reconcile` skips objects missing parseable timestamps (A-11).
- **CORS & errors:** Strict `ALLOWED_ORIGINS` (`403 origin_forbidden` with empty `ACAO` on disallowed origin), `SECURITY_RESPONSE_HEADERS` (`no-store`, `nosniff`, `no-referrer`), sanitized `500 Storage request failed.`.

---

## 3. Migration, R2 & V-12 Dependency Checks

- **Remote `media_*` RPCs verified on staging (`lciosyezfsmbyyxhbonn`):** All 8 RPCs (`media_begin_finalize`, `media_delete_record`, `media_expire_sessions`, `media_fail_upload`, `media_finalize_upload`, `media_reconcile_usage`, `media_release_finalize_lock`, `media_reserve_upload`) match `supabase_store.ts` signatures exactly; all `SECURITY DEFINER`, `search_path = public, pg_temp`, `0` `PUBLIC`/`anon`/`authenticated` `EXECUTE` grants; `media_finalize_upload` checks `finalizing_token ... IS NULL` (M2).
- **RLS enabled (`true`)** on `media_objects`, `media_upload_sessions`, `organization_storage_usage`, `storage_audit_logs`, `storage_providers`.
- **R2 namespace check:** `media-storage/provider.ts` reads **only** `R2_*` (`private_media` bucketKey). Existing 5 staging `R2_*` secrets remain untouched (`updated_at = 2026-12-25T01:55:26.413Z`; values not printed). Zero references to `R2_DOCS_*`, `R2_ID_SCANS_*`, or production bucket literals in runtime code.
- **V-12 assessment:** `media-storage` does **not** import or depend on `workers/r2-signing-broker/`. Deployment is **not** blocked by V-12. *(Residual limitation documented: project-wide `Deno.env` shares `R2_*` across functions in the same project; `R2_DOCS_*` and `R2_ID_SCANS_*` do not exist on staging.)*

---

## 4. Local Verification Results

| Command | Exit Code | Result |
|---|---:|---|
| `deno check --no-lock --node-modules-dir=none supabase/functions/*/index.ts` | `0` | 19/19 passed |
| `deno test --allow-read --allow-net=127.0.0.1 --no-lock --node-modules-dir=none supabase/functions/` | `0` | `109 passed \| 0 failed` |
| `deno test --config workers/r2-signing-broker/deno.json --allow-read --no-lock --node-modules-dir=none workers/r2-signing-broker/src/broker_test.ts` | `0` | `13 passed \| 0 failed` |

*(Note: `npm run test:supabase:local` was not re-run during Phase 5 because zero source or migration files changed since Stage B2.7's `455/455` clean pass.)*

---

## 5. Staging Deployment Record

| Field | Value |
|---|---|
| Command | `npx --no-install supabase functions deploy media-storage --remote=lciosyezfsmbyyxhbonn --use-api --yes` |
| Window (UTC) | `2026-12-26T08:53:23.908Z`–`2026-12-26T08:53:27.370Z` (`3.462 s`) |
| Exit code | `0` |
| Pre-version → Post-version | `3` (stale bundle `e867a9e7...`) → **`4`** |
| `updated_at` (epoch ms) | `1798275206090` |
| `verify_jwt` | **`true`** |
| `ezbr_sha256` | `097052afad1b172f43d51493c240ac79cb3795282b7cc633af40557d582ebdc4` |
| `source_sha256` | `ed09625bc09c81cedd6ca154fddc558961bbbd38fe64f570d370c0074971b972` |
| Unrelated functions changed | None (`17` active functions remain; exact same fingerprints on all other 16) |

Exact 11 files bundled: `media-storage/{index,validation,supabase_store,store,provider,handler}.ts` and `shared/storage/{security_utils,routing,provider,sigv4,file_validation}.ts`.

---

## 6. Non-Mutating Hosted HTTP Checks

| Probe | Status | `Access-Control-Allow-Origin` | Response Body |
|---|---:|---|---|
| `GET` no-auth | `401` | `*` *(gateway 401)* | `UNAUTHORIZED_NO_AUTH_HEADER` |
| `POST` no-auth | `401` | `*` *(gateway 401)* | `UNAUTHORIZED_NO_AUTH_HEADER` |
| `POST` malformed JSON no-auth | `401` | `*` *(gateway 401)* | `UNAUTHORIZED_NO_AUTH_HEADER` |
| `POST` invalid JWT | `401` | `*` *(gateway 401)* | `UNAUTHORIZED_INVALID_JWT_FORMAT` |
| `OPTIONS` `https://evil.example` | **`403`** | `""` *(absent)* | `{"error":"Origin not allowed.","code":"origin_forbidden"}` (`Cache-Control: no-store, ...`) |
| `OPTIONS` `https://infernal-web-git-nightly-m3tal-creates.vercel.app` | **`200`** | `https://infernal-web-git-nightly-m3tal-creates.vercel.app` | `ok` |

Zero R2 writes, uploads, reservations, or deletes executed in Phase 5.

---

## 7. Final Phase 5 Verdict

`PASS — MEDIA-STORAGE DEPLOYED AND VERIFIED`
