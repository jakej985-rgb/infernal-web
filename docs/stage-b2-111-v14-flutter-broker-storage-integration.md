# Stage B2.111 — V-14 Flutter & Edge Function Broker Storage Integration (B2.20L)

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PostgreSQL `17.12.0.010`)  
**Cloudflare Staging Worker:** `infernal-r2-signing-broker-staging` (`072922a6-762a-409d-a24a-96d61566a576`, **dark**: `workers_dev=false`, `0` custom domains)  
**Production (`nmrnbwnyivxktbjukspu` / `infernal-media`):** NOT accessed or modified.  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`  
**Verdict:** **`PARTIAL — LOCAL FEATURE-FLAGGED INTEGRATION & FULL TEST SUITES PASSED; HOSTED STAGING CUTOVER STOPPED AT DARK-WORKER INVOCATION & SECRET GATES (NOT PRODUCTION-READY)`**

> [!IMPORTANT]
> B2.20L intentionally stopped before enabling `workers.dev`, creating permanent Cloudflare routes/domains, provisioning `BROKER_*` HMAC secrets into Supabase staging `Deno.env`, or deploying Edge Functions pointing at an unreachable dark Worker, per Section 3 and the B2.20L Stop Conditions. Zero hosted Supabase, Cloudflare, R2, or production mutations were executed in B2.20L.

---

## 1. Architecture Discovered

The existing repository already implements an authenticated, server-mediated storage architecture with **zero** R2 credentials, broker secrets, or direct Worker calls inside Flutter:

- **Flutter Client (`app/lib/`):**
  - `media`: [media_edge_api.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/media/data/media_edge_api.dart) → [media_storage_service.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/media/data/media_storage_service.dart) → [upload_queue_controller.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/media/data/upload_queue_controller.dart) + [upload_transport.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/media/data/upload_transport.dart). `StorageAdminActions.reconcile` in [storage_admin_providers.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/admin/data/storage_admin_providers.dart) also invokes `media-storage`.
  - `private_documents`: [private_documents_api.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/private_documents/data/private_documents_api.dart) (ephemeral in-memory only; zero `MediaCache`, zero `UploadQueueStore`, zero `SharedPreferences`).
  - `id_scans`: [id_scans_api.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/id_scans/data/id_scans_api.dart) (ephemeral in-memory only; zero filename sent; zero persistent storage; EXIF strip + buffer zeroing).
  - Shared ephemeral transport & redaction: [direct_object_transport.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/core/storage/direct_object_transport.dart) and [redacted_storage_errors.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/core/storage/redacted_storage_errors.dart).
- **Supabase Edge Functions (`supabase/functions/`):**
  - `media-storage` (deployed v5 on staging), `private-documents` (absent on staging), `id-scans` (absent on staging).
  - Shared broker adapter already existed from B2.14–B2.16: [broker_provider.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/storage/broker_provider.ts), [routing.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/storage/routing.ts), [provider.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/storage/provider.ts).
  - **Gap found:** None of the three Edge Functions instantiated `BrokerStorageProvider` or exposed per-data-class feature flags; all three only read direct `R2_*` / `R2_DOCS_*` / `R2_ID_SCANS_*` secrets.
- **Database Schema & Staging Baseline (Read-Only Verified 2026-12-26):**
  - `public.storage_providers`: 8 rows (`staging-shop-a`, `staging-shop-b` × `portfolio`, `private_media`, `private_document`, `id_scan`), all `cloudflare_r2`, `is_active=true`, `allow_new_uploads=true`, `decommissioned_at=null`. Check constraints from Migration 36 already allow `r2_media_*`, `r2_docs_*`, and `r2_id_scans_*` bucket keys (zero schema migration required).
  - `public.organization_storage_usage`: `staging-shop-a` `used=122616, reserved=0, quota=5368709120`; `staging-shop-b` `used=6030, reserved=0, quota=5368709120`.
  - Row counts: `media_objects=2`, `media_upload_sessions=2`, `client_documents=0`, `document_upload_sessions=0`, `client_id_scans=0`, `id_scan_upload_sessions=0`, `broker_audit_logs=64`, `storage_audit_logs=12`.
  - Active staging Edge Functions (`list_edge_functions`): `18` (`media-storage` v5, `broker-audit-writer` v1; `private-documents` and `id-scans` absent).
  - **Note on staging secret names:** `supabase` CLI is not on `PATH` in this shell session; per B2.20B–B2.20K verified inventory, staging holds `18` secret names (zero `BROKER_URL` or `BROKER_*_HMAC_*` secrets, zero `R2_DOCS_*` / `R2_ID_SCANS_*`).

---

## 2. Existing vs. New Call Paths

### Legacy Path (Default — Flags OFF)
```
Flutter Client
  -> Supabase Edge Function (media-storage / private-documents / id-scans, verify_jwt=true)
  -> JWT + DB profile/role/org/entity/quota checks + DB fail-closed audit
  -> S3CompatibleStorageProvider (isolated R2_* / R2_DOCS_* / R2_ID_SCANS_*)
  -> Short-lived SigV4 PUT/GET URL
  -> Flutter HttpUploadTransport / DirectObjectTransport (HTTP PUT/GET)
```

### Broker Path (Opt-In, Server-Controlled, Per-Class/Org/User)
```
Flutter Client (zero broker secrets, zero direct Worker control calls)
  -> Supabase Edge Function (media-storage / private-documents / id-scans, verify_jwt=true)
  -> JWT + DB profile/role/org/entity/quota checks + DB fail-closed audit
  -> createFeatureFlaggedBucketRegistry(runtime, legacy, verifiedCtx, { isExistingObject })
  -> createAuthorizedBrokerStorageProvider(context, cfg)  [frozen, single-tenant, single-class]
  -> HMAC-SHA256 POST /v1/storage on infernal-r2-signing-broker-staging
     (services: media-storage | private-documents | id-scans; NONCE_GUARD SQLite DO replay guard;
      rate limiting; durable Postgres audit-before-storage for id_scan via broker-audit-writer)
  -> Short-lived capability URL (/v1/cap/put or /v1/cap/get; TTL clamped per class)
  -> Flutter HttpUploadTransport / DirectObjectTransport
     (Content-Type only, strips Content-Length, maps 401/403 expired & 409 replayed cleanly,
      zero persisted capability URLs, redacts URLs on every error path)
```

---

## 3. Feature Flags & Defaults

Implemented in [broker_routing.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/storage/broker_routing.ts) (zero `Deno.env` reads inside the module; callers inject `EnvGetter`):

| Service | Enable Flag (Default `false`) | Optional Org Allowlist | Optional User Allowlist | Service HMAC Env Names | Allowed Classes |
|---|---|---|---|---|---|
| `media-storage` | `BROKER_MEDIA_ENABLED` | `BROKER_MEDIA_ALLOWED_ORGS` | `BROKER_MEDIA_ALLOWED_USER_IDS` | `BROKER_URL`, `BROKER_MEDIA_HMAC_KEY_ID`, `BROKER_MEDIA_HMAC_SECRET` | `portfolio`, `private_media` |
| `private-documents` | `BROKER_PRIVATE_DOCS_ENABLED` | `BROKER_PRIVATE_DOCS_ALLOWED_ORGS` | `BROKER_PRIVATE_DOCS_ALLOWED_USER_IDS` | `BROKER_URL`, `BROKER_PRIVATE_DOCS_HMAC_KEY_ID`, `BROKER_PRIVATE_DOCS_HMAC_SECRET` | `private_document` |
| `id-scans` | `BROKER_ID_SCANS_ENABLED` | `BROKER_ID_SCANS_ALLOWED_ORGS` | `BROKER_ID_SCANS_ALLOWED_USER_IDS` | `BROKER_URL`, `BROKER_ID_SCANS_HMAC_KEY_ID`, `BROKER_ID_SCANS_HMAC_SECRET` | `id_scan` |

- Only exact lowercase/trimmed `"true"` enables a flag; unset or any other value stays `false`.
- Malformed allowlist entries (`SAFE_ORG_ID` / UUID) set `allowlistInvalid = true` and **fail closed** (`false` for all callers).
- **No silent fallback:** Whenever routing resolves to `"broker"`, missing/invalid `BROKER_URL`/HMAC secrets return `null` (`503 provider_unavailable`), and unreachable Worker/audit outages propagate `StorageProviderError` (`503 broker_unreachable` / `503 audit_unavailable`) directly — legacy `R2_*` credentials are never invoked.

---

## 4. Per-Data-Class & Mixed-Record Routing

`resolveRoutingMode()` enforces immutable per-record provider resolution without any DB rewrite:
- **New uploads:** `isBrokerEnabledFor(flag, orgId, userId)` → `"broker"` or `"legacy"`.
- **Existing objects & sessions:**
  - `bucketKey` prefixed `r2_media_broker*`, `r2_docs_broker*`, or `r2_id_scans_broker*` → **always `"broker"`** (even after the new-upload flag is disabled for rollback!).
  - `bucketKey` prefixed `r2_media_legacy*`, `r2_docs_legacy*`, or `r2_id_scans_legacy*` → **always `"legacy"`** (even while broker flags are enabled!).
  - Default `bucketKey` (`private_media`, `private_document`, `id_scan`) → follows the per-class/org/user feature flag.
- **Platform `su` safety (`FORBIDDEN_CONTENT_ROLES` untouched):**
  - `media-storage` `storage-status` uses `isFeatureFlaggedProviderConfigured()` (boolean only; never constructs `BrokerStorageProvider`).
  - `media-storage` `admin-reconcile` skips R2 listing on broker-routed buckets (`storageCheck: "skipped"`, `reason: "broker_service_identity_required"`) while still running DB usage reconciliation and never falling back to legacy `R2_*`.
- **All three Edge Function handlers (`media-storage`, `private-documents`, `id-scans`)** now catch `StorageProviderError` and return sanitized `{ error, code }` with exact HTTP status codes instead of `500 internal_error`.

---

## 5. Flutter Compatibility Fixes

Three minimal, targeted changes preserve existing behavior while handling Worker broker capability semantics:

1. [redacted_storage_errors.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/core/storage/redacted_storage_errors.dart): `PrivateStorageException.isExpiredUrl` now also recognizes HTTP `401` and `capability_token_expired` (in addition to `403`, `url_expired`, `upload_expired`).
2. [direct_object_transport.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/core/storage/direct_object_transport.dart):
   - `putBytes`: maps HTTP `401`/`403` → `upload_expired` and HTTP `409` → `upload_replayed` with redacted user-facing messages.
   - `getBytes`: maps HTTP `401`/`403` → `url_expired`.
3. [upload_transport.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/media/data/upload_transport.dart):
   - Strips any `Content-Length` / `content-length` header on PUT (matching `DirectObjectTransport` for browser XHR/Fetch compatibility).
   - Maps HTTP `401`/`403` → `upload_expired` and HTTP `409` → `upload_replayed` while preserving `statusCode`, so `StorageException.isRetryable` remains `false` (no infinite retries on expired/replayed/unauthorized capabilities).

---

## 6. Lifecycle, Quota, Metadata & Offline/Retry Verification

- **Upload / finalize / download / delete:** End-to-end tested in-process through all three real Edge Function handlers → `BrokerStorageProvider` → real `createR2CapabilityBroker` (`workers/r2-signing-broker/src/broker.ts`) with fake R2 buckets (unquoted ETags matching Cloudflare R2), `InMemoryNonceStore`, `InMemoryRateLimiter`, and audit sink.
- **Quota & idempotency:** Verified reservation before upload (`reservedBytes=96`), transition to `usedBytes` only after verified finalize (`reservedBytes=0, usedBytes=192`), and lost-finalize-response retry via `idempotencyKey` returning `alreadyUploaded: true` with zero duplicate objects or double quota counting.
- **Offline queue (`UploadTask`):** Verified `UploadTask.toJson()` stores zero `uploadUrl`, `thumbnailUploadUrl`, `uploadHeaders`, `uploadUrlExpiresAt`, or `capabilityToken` fields. Existing offline retry, cancellation, and account-change cleanup tests all continue to pass.
- **Security & tenant isolation:** Verified cross-tenant `404` on downloads, client-supplied `organizationId` rejection (`400`), `artist` and `su` denial on `id-scans` (`403`), single-use PUT capability replay (`409 capability_replayed`), 60s `id_scan` GET capability expiry (`401 capability_token_expired`), fail-closed `id_scan` audit outage (`503 audit_unavailable`), CORS exact-origin enforcement (`ALLOWED_ORIGINS`), strict response headers (`X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store, private, max-age=0`, sanitized `Content-Disposition`), and URL/token redaction in Flutter errors.

### Additional Observations / Security Findings (Non-Blocking Locally, Tracked for Hosted Rollout)
1. **`private-documents` `Content-Disposition` filename:** `buildSafeContentDisposition` appends `; filename*=UTF-8''...`, which `broker.ts:472-481` intentionally simplifies to `"attachment"` (safe, prevents header injection, forces download; filename not echoed in header).
2. **`media-storage` `list-media` control-plane rate limit:** `handleListMedia` requests one `presign_get` per thumbnail in a loop. With broker default `120 req/min` per `(service, orgId, storageClass)`, Flutter's default page size `50` fits one page comfortably, but rapid consecutive gallery refreshes (`> 2/min` on 50-item pages) can hit `429 rate_limited`.
3. **Broker-backed `admin-reconcile`:** Because `FORBIDDEN_CONTENT_ROLES` blocks `su` from `BrokerStorageProvider`, `admin-reconcile` skips R2 listing on broker-routed buckets (`storageCheck: "skipped"`). A dedicated non-content reconciliation identity is required later if R2 orphan sweeps are needed for broker-backed buckets.
4. **Live `media-storage` legacy check & `private-documents` / `id-scans` hosted tests:** Not executed in B2.20L because staging Track C/E JWT sessions remain unavailable (documented in B2.7–B2.10) and staging Worker exposure + `BROKER_*` secrets are gated.

---

## 7. Tests & Exact Results

| Suite | Exact Command | Result |
|---|---|---|
| Deno type check (4 entrypoints) | `deno check --no-lock --node-modules-dir=none supabase/functions/shared/storage/broker_routing.ts supabase/functions/media-storage/index.ts supabase/functions/private-documents/index.ts supabase/functions/id-scans/index.ts` | **Exit `0`** |
| Supabase Edge Function storage suite (incl. new `broker_routing_test.ts`: Flags A–G, real broker E2E, mixed reads, rollback, static secret isolation) | `deno test --no-lock --node-modules-dir=none --allow-read --allow-net supabase/functions/shared/storage/ supabase/functions/media-storage/ supabase/functions/private-documents/ supabase/functions/id-scans/` | **`88 passed \| 0 failed (1s)`** *(includes `5` `id-scans`, `36+10+7+12=65` `media-storage`, `6` `private-documents`, `4` `broker_provider`, `3` `broker_routing`, `5` `shared_storage`)* |
| Cloudflare Worker broker suite (no regressions) | `cd workers/r2-signing-broker && deno test --no-lock --node-modules-dir=none src/` | **`23 passed \| 0 failed (607ms)`** |
| Flutter static analysis | `cd app && flutter analyze` | **`No issues found! (ran in 34.7s)`** |
| Flutter full test suite (incl. new `broker_capability_transport_test.dart`: `4/4`) | `cd app && flutter test` | **`255 passed \| 0 failed \| 0 skipped (50s)`** |
| Hosted staging Supabase → Worker live E2E | *(Stopped per B2.20L Section 3 & Stop Conditions)* | **BLOCKED** — Worker dark (`workers_dev=false`, `0` custom domains), Supabase `BROKER_*` secrets absent, `private-documents`/`id-scans` undeployed, Track C/E JWT sessions absent |

*(Note: `node scripts/v12-broker-preflight.mjs --config workers/r2-signing-broker/wrangler.staging.toml --mode deploy-ready` was invoked without `V12_ENV=staging`, `CF_ACCOUNT_ID`, or injected secrets and confirmed the 14 non-env checks remain green including `workers_dev_disabled=true`, `no_production_identifiers=true`, `no_static_r2_keys=true`, `entrypoint_wired=true`.)*

---

## 8. Rollback Procedure & Evidence

- **Local/in-process rollback tested (`broker_routing_test.ts`):**
  1. Set `BROKER_MEDIA_ENABLED=false` (and `BROKER_PRIVATE_DOCS_ENABLED=false`, `BROKER_ID_SCANS_ENABLED=false`).
  2. New `media-storage` uploads immediately route back to legacy `S3CompatibleStorageProvider` (`private_media`).
  3. Existing broker-pinned records (`bucket_key = 'r2_media_broker_v1'`, `'r2_docs_broker_v1'`, `'r2_id_scans_broker_v1'`) remain readable strictly through `BrokerStorageProvider` without deleting R2 objects, altering metadata, removing broker infrastructure/secrets, or falling back to legacy `R2_*`.
  4. Legacy records (`private_media` / `r2_media_legacy`) remain readable with zero rewrite or migration.
- **Hosted staging rollback:** Not required because zero hosted staging mutations occurred (`media-storage` v5 remains live on legacy `R2_*`; `infernal-r2-signing-broker-staging` remains dark at `072922a6-762a-409d-a24a-96d61566a576`).

---

## 9. Remaining Blockers Before Live Staging Cutover

1. **Approved staging Worker HTTPS invocation path** (permanent staging custom domain/route OR separately authorized temporary `workers.dev` testing window) — currently dark (`workers_dev=false`, `0` domains).
2. **Separate authorization to provision Supabase staging Edge Function secrets** (`BROKER_URL`, `BROKER_MEDIA_HMAC_{KEY_ID,SECRET}`, `BROKER_PRIVATE_DOCS_HMAC_{KEY_ID,SECRET}`, `BROKER_ID_SCANS_HMAC_{KEY_ID,SECRET}` reused from the existing OS keyring entries paired with `BROKER_HMAC_KEYS_JSON` — never printed/exposed).
3. **Separate authorization for staged Edge Function deploys** (`media-storage` → `private-documents` → `id-scans`) with flags initially `false` and allowlisted to synthetic test org/user only.
4. **Dedicated staging test JWT sessions** for live Track C/E authenticated HTTP verification (plus live `media-storage` legacy check and rollback test on staging).
5. **Pre-existing non-B2.20L items:** `[functions.broker-audit-writer]` stanza in `supabase/config.toml`, B2.20K open items (RSS telemetry, single POP `SEA`, transient Run 1 `id_head`, live DO fault/alarm, real-browser CORS), `pg_net 0.20.4` `PUBLIC` grants (production gate), Track D SMTP sandbox, Google OAuth (`auth-google` v4), and dedicated reconciliation service identity for broker-backed media buckets.
