# Media Storage (Cloudflare R2)

Organization-scoped media storage for Infernal Web. PostgreSQL keeps metadata,
ownership, quota accounting and audit records. Cloudflare R2 stores the image
binaries in a private bucket. The Flutter app never talks to R2 directly and
never sees R2 credentials.

> **Status (Phase 5B–5C.1 checkpoint update):**
> **Phase 5B staging C1 upload PASS; C2 upload PASS** (existing successful
> staging C1/C2 uploads preserved intact). **Phase 5C** completed the media
> provider architecture investigation (external image/media provider planned for
> portfolio images, provider not yet selected; private R2 for ordinary
> documents, consent forms, client ID scans, and sensitive attachments;
> server-controlled provider selection). **Phase 5C.1** completed the legacy
> `DocumentService` security inspection. Production was not inspected or
> modified, no implementation of the new document/ID-scan architecture has
> started, and the ID-scan permission model remains unapproved (Model A is the
> preferred proposed default; platform super-admin routine access denied;
> break-glass access undecided). See §18.
>
> **Status (Phase 5A authorized provisioning A1–A4, 2026-12-24):**
> **A1 and A4 are complete. A2 and A3 need manual Cloudflare dashboard actions.
> A5–A12 were not performed.** The staging bucket
> `infernal-media-staging` exists in ENAM/Standard with private defaults, is
> empty, and has the managed `r2.dev` domain disabled; custom-domain public
> access was not verifiable with the connected tools. No R2 S3 credentials or
> CORS policy were created because the connected tools have no R2 S3 key or
> CORS tool; an
> unsigned preflight confirms `CORS not configured for this bucket`. The
> confirmed Nightly Preview origin is
> `https://infernal-web-git-nightly-m3tal-creates.vercel.app`. The realtime
> migration mirror `supabase/migrations/20261223182753_enable_realtime_tables.sql`
> exactly matches the hosted statement; migration 29 is unchanged. Local
> validation applied all 26 migrations, confirmed the 7-table realtime
> publication, and passed the isolated SQL suite (86/86). No hosted Supabase
> change, Vercel change, commit, push or merge occurred; production was not
> changed. Phase 5B has not started. See §17.12.
>
> **Status (Phase 5A staging provisioning readiness analysis, 2026-12-24; pre-execution, see §17.12):**
> **READY FOR AUTHORIZED PROVISIONING.** Read-only re-inspection confirmed the
> Phase 5 blockers: no staging R2 bucket, credentials or CORS; the preview
> project has no `R2_*` secrets, no `media-storage`, stale
> `claim-shop-request` v1 and no migration rows for 24–35. Phase 5A analyzed
> the hosted `20261223182753 enable_realtime_tables` history entry: it stores
> the same DO block as repo migration 29, and its publication effects are
> verified (7 existing tables). The safe reconciliation and deployment plan,
> staging test-account plan, Vercel Preview plan and per-operation
> authorization requests are in §17. The Vercel integration token is invalid,
> but the local Vercel CLI is authenticated and the project is linked to
> `jakej985-rgb/infernal-web`. Required local checks pass (232 Flutter tests,
> 59 media Deno tests, 17 alerts Deno tests, checks and web build; all exit 0).
> No hosted mutation, deployment, commit, push or merge occurred. The Phase 5
> release gate stays NO-GO until staging is provisioned and Phase 5B live
> verification passes.
>
> **Status (Phase 5 staging inspection and release gate, 2026-12-24; historical, see Phase 5A in §17):**
> **NO-GO for promotion (`nightly → rc`).** Read-only re-inspection found no
> staging R2 bucket and no R2 Object Read & Write token scoped to a staging
> bucket. The Cloudflare account has only the empty production bucket
> `infernal-media` (managed `r2.dev` domain disabled; public access not
> tested), and its 2 active user API tokens have no R2 Object Read & Write
> permission (one has read-only Workers R2 Storage Read). The preview project
> has no `R2_*` secrets and no `media-storage` function. Its hosted migration
> history ends at 23 plus a timestamped `enable_realtime_tables` entry: there
> are no migration version rows for 24–35, and media tables and
> `platform_storage_aggregates` are absent. It has zero organizations. The
> Vercel integration still returns `403 invalidToken`. No hosted mutation was
> authorized or made. Live R2, hosted Supabase/Edge, Vercel Preview, Shop
> Details scenarios A–F and live two-shop isolation remain unverified, and the
> §12 release gate is not met (§16).
>
> **Status (Phase 4 verification, 2026-12-24):** Phase 4 audited Phases 1–3,
> fixed the findings in §6, moved dashboard aggregation into PostgreSQL
> (`platform_storage_aggregates`, migration 35), and passed **232 Flutter
> tests, 4 Chrome IndexedDB tests, 59 media-storage Deno tests, 17 alerts Deno
> tests, Deno check, local web build using the Vercel build script (example
> preview env; not deployed) + 24 direct-path checks, 25
> migrations, 84 SQL/RLS checks, 67 Edge/PostgREST/S3 checks and 386 local
> Supabase security checks** on the unchanged tree. Phase 5 re-ran the Flutter,
> Deno and web-build checks (all exit 0, same counts); the isolated SQL/Edge
> and local Supabase suites were not re-run in Phase 5. The Phase 4 code
> verdict remains **CONDITIONAL GO** (§13); staging setup and the
> deployment/operations runbook are in §11 and §15. Nothing was committed,
> pushed or deployed; production was not changed.

## 1. Architecture

- **Supabase Auth** authenticates every request. The `media-storage` Edge
  Function verifies the JWT, loads the caller from `public.users`, and checks
  organization membership on the server.
- **PostgreSQL** (migrations 33–35) owns:
  - `platform_settings` (singleton: `max_active_shops = 1`,
    `initial_storage_quota_bytes = 5368709120`, `default_storage_provider =
    'cloudflare_r2'`).
  - `storage_providers` (per-org provider config; a recursive, case-insensitive
    CHECK constraint forbids secret-like keys in `configuration`, including
    nested objects/arrays).
  - `organization_storage_usage` (quota, used bytes, reserved bytes,
    `uploads_disabled`, `last_reconciled_at`).
  - `media_objects` (metadata + generated `total_size_bytes`; rows are deleted
    on permanent delete).
  - `media_upload_sessions` (reservations with idempotency keys and expiry).
  - `storage_audit_logs` (security-relevant events without secrets or image
    content).
- **RPCs (SECURITY DEFINER)** are granted to `service_role` only and enforce
  the upload lifecycle atomically: `media_reserve_upload`,
  `media_finalize_upload`, `media_fail_upload`, `media_delete_record`,
  `media_reconcile_usage`, `media_expire_sessions`. Platform-admin RPCs
  (`platform_set_storage_quota`,
  `platform_set_organization_uploads_disabled`,
  `platform_update_platform_settings`) are granted to `authenticated` and
  check `is_platform_admin()`. Migration 35 adds
  `platform_storage_aggregates(p_organization_id)` (`SECURITY INVOKER`, so RLS
  stays in force, with an explicit `is_platform_admin()` check): it returns
  per-shop/category media item count, original bytes, thumbnail bytes and
  thumbnail object count. Shop Details and the platform Storage snapshot read
  these aggregates instead of downloading every `media_objects` row into
  Flutter.
- **Edge Function `media-storage`** (`supabase/functions/media-storage/`) owns
  R2 credentials and signs short-lived presigned PUT/GET URLs with its own
  SigV4 implementation (Web Crypto, no external SDK). It verifies stored
  objects with HEAD (existence, content type, actual size) and a Range GET
  prefix check that validates the WebP container structure: RIFF header, RIFF
  size equal to stored size − 8, `WEBP` FourCC, and a `VP8 `/`VP8L`/`VP8X`
  image bitstream chunk. Presigned PUT URLs only ever target staging keys
  (`shops/{org}/.staging/{session_id}/...`). After validation the server copies
  the staged objects to the final (never presigned) keys with an ETag-conditioned
  CopyObject and verifies the copies before committing the database row, then
  deletes the staging objects. A client cannot overwrite or extend a finalized
  object with a still-valid upload URL. Reconciliation also compares stored
  object sizes with `media_objects` and reports mismatches without deleting
  media.
- **Flutter** (`app/lib/features/media/`) uses a provider-agnostic
  `MediaStorageProvider` / `MediaStorageService`. The backend reports the
  provider type for the organization; Cloudflare R2 and S3-compatible
  providers work today, while Google Drive and OneDrive fail with a clear
  "not available yet" error until a backend adapter is added.

### Object keys

Keys are generated by the Edge Function; user filenames are stored for display
only and never used in keys. Path traversal is rejected before signing.
Upload URLs never sign final media keys; they sign staging keys
`shops/{organization_id}/.staging/{session_id}/{original,thumbnail}.webp`,
which the server deletes after a successful copy and reconciliation treats as
orphans once the session is finished.

- `shops/{organization_id}/portfolio/{media_id}/original.webp` + `thumbnail.webp`
- `shops/{organization_id}/artists/{artist_id}/{media_id}.webp`
- `shops/{organization_id}/clients/{client_id}/{media_id}.webp`
- `shops/{organization_id}/appointments/{appointment_id}/{media_id}.webp`

## 2. Files added and changed

### Database migrations

- `supabase/migrations/33_media_storage.sql` — tables, constraints, indexes,
  triggers (max active shops + auto-created 5 GiB usage row and active R2
  provider per new org), backfill for existing orgs, quota RPCs, RLS,
  `storage_config_has_secret_key()` for the recursive secret check.
- `supabase/migrations/34_media_storage_platform_admin.sql` — audited platform
  admin RPCs.
- `supabase/migrations/35_media_storage_aggregates.sql` — Phase 4
  `platform_storage_aggregates(text DEFAULT NULL)`: per-organization/category
  finalized-media aggregates for platform dashboards. `SECURITY INVOKER`;
  revoked from `PUBLIC`/`anon`, granted to `authenticated`, and raises
  `42501 platform admin only` for non-platform callers.

No existing table, policy, auth flow or RLS policy was modified by these
migrations. The current tree has 26 migration files: `00`, `12`–`35`, and the
`20261223182753_enable_realtime_tables.sql` history mirror added in Phase 5A
A4. They apply cleanly in version order on PostgreSQL 17 (latest validation:
`MIGRATIONS_OK 26`, isolated SQL suite 86/86; §17.12).

### Edge Functions

- `supabase/functions/media-storage/` (new):
  - `index.ts` — thin HTTP entry (CORS, JWT, service-role store).
  - `handler.ts` — actions: `request-upload`, `finalize-upload`,
    `abort-upload`, `get-download-url`, `list-media`, `storage-status`,
    `delete-media`, `admin-reconcile`.
  - `provider.ts` — R2/S3-compatible object adapter (presign PUT/GET,
    HEAD, Range GET prefix, ETag-conditioned CopyObject to a destination key,
    delete, paginated list; incomplete listings fail closed).
  - `sigv4.ts` — pure Deno SigV4 presigner/signer.
  - `validation.ts` — payload validation, key building, MIME/size/WebP
    container checks.
  - `store.ts` / `supabase_store.ts` — persistence boundary and Supabase
    implementation. `listActiveObjectKeys` queries active sessions before
    media and paginates explicitly until an empty page (protecting both
    reserved final keys and active staging keys), so a PostgREST row cap
    cannot hide active media or uploads from reconciliation.
    `listMediaObjectSizes` supplies expected sizes for mismatch checks.
  - Phase 3: `admin-reconcile` now also returns top-level `totalActualBytes`
    (sum of sizes of every listed object under the shop prefix, `null` when
    listing failed or was skipped) and writes `total_actual_bytes`,
    `cleaned_count`, `failed_cleanup_count` and `size_mismatch_keys` into the
    `reconcile_completed` audit details. Existing orphan/missing/size-mismatch
    safety behavior is unchanged.
  - Tests: `sigv4_test.ts`, `validation_test.ts`, `provider_test.ts`,
    `handler_test.ts` (59 tests total, including staging-copy, post-finalize
    overwrite, changed-staged-object, size-mismatch, `totalActualBytes`,
    truncated-listing and missing-ETag cases).
  - Phase 4 hardening: `listActiveObjectKeys` and `listMediaObjectSizes` use
    keyset pagination by `id` (`.gt('id', lastId)`) instead of offset `.range`
    so a PostgREST row cap or concurrent inserts cannot skip or duplicate rows,
    and fail if a row has no `id`; `listObjects` fails closed with
    `storage_list_incomplete` when R2 reports `IsTruncated` without a
    continuation token or the page cap is reached; finalize rejects an upload
    (422 via `rejectUpload`) if HEAD returns no ETag before the staged copy.
- `supabase/functions/claim-shop-request/index.ts` — checks the active shop
  limit before creating an account and returns `409` with a clear message
  when the limit is reached (the organizations trigger enforces it too).
- `supabase/config.toml` — `[functions.media-storage] verify_jwt = true`.

### Flutter app

- `app/lib/features/media/domain/media_models.dart` — provider/category/
  warning enums, `StorageStatus`, `MediaObject`, `ReservedUpload`,
  `FinalizedMedia`, `SignedMediaUrl`, `StorageException`, threshold helper.
- `app/lib/features/media/domain/upload_task.dart` — queue task model
  (`Pending / Uploading / Uploaded / Failed / Cancelled`, `nextRetryAt`,
  `replacementMediaId`, `ownerId` scoping the task to the signed-in local
  user; `canCancel` now includes in-flight `Uploading`).
- `app/lib/features/media/data/image_optimizer.dart` — device-side resize
  (2560 px portfolio/artist, 1600 px client/appointment), WebP encoding
  (`lossless: false`, quality 82 original / 72 thumbnail), 480 px thumbnail,
  EXIF orientation baked in; corrupt files throw a clear error.
- `app/lib/features/media/data/media_edge_api.dart` — Supabase Functions
  boundary + error mapping (quota/disabled/provider errors with details).
- `app/lib/features/media/data/media_storage_service.dart` — provider
  interface, Edge-backed provider, registry, and service that resolves the
  provider from `storage-status`; `listMedia` supports `offset` and `category`.
- `app/lib/features/media/data/upload_transport.dart` — direct signed HTTP PUT.
- `app/lib/features/media/data/upload_queue_store.dart` — queue store
  interface, `UploadQueueStorageException(storageFull)`, id/variant validators.
- `app/lib/features/media/data/upload_queue_store_web.dart` — IndexedDB store
  for Flutter Web (`infernal_media_upload_queue`, stores `meta` and `blobs`,
  raw `JSUint8Array` bytes).
- `app/lib/features/media/data/upload_queue_store_io.dart` — file store for
  Android/iOS/desktop in the app support directory (`media_upload_queue/`):
  `queue.json` (atomic temp+rename) and `blobs/<taskId>/{original,thumbnail}.webp`.
- `app/lib/features/media/data/upload_queue_store_stub.dart`,
  `upload_queue_store_factory.dart` — conditional-import platform selection and
  lazy single-instance wrapper.
- `app/lib/features/media/data/upload_queue_controller.dart` — offline queue
  controller (enqueue/optimize, idempotent processing, bounded exponential
  backoff with per-task `nextRetryAt` and a single one-shot timer, manual retry,
  cancel + server abort including in-flight uploads, remove, orphan cleanup,
  storage-full handling, restart recovery, serialized queue mutations,
  account/org owner scoping and purging foreign tasks, keeping local bytes
  when the final `Uploaded` metadata write fails).
- `app/lib/features/media/data/media_image_picker.dart` — testable image picker
  abstraction used by the upload sheet and the replacement flow.
- `app/lib/features/media/data/media_cache.dart` — offline cache of the last
  media list and small thumbnails (≤ 120 entries, thumbnails ≤ 512 KiB).
- `app/lib/features/media/data/media_providers.dart` — Riverpod wiring including
  `uploadQueueStoreProvider`, `mediaImagePickerProvider`,
  `mediaGalleryPageSizeProvider` (default 50) and the paginated
  `MediaGalleryController` family keyed by category.
- `app/lib/features/media/presentation/media_gallery_page.dart` — Media page:
  usage card with 80/90/100% feedback, uploads-disabled banner, queue panel
  with retry/cancel/remove, server-side category filter, paginated thumbnail
  grid with **Load more** + retry (raw server offset tracking), queue panel
  filtered to the current owner, detail sheet with signed original preview,
  **Replace photo** (confirm → picker → replacement upload) and delete, upload
  sheet with category/entity fields.
- `app/lib/features/media/presentation/upload_task_status.dart` — status
  colors/icons.
- `app/lib/features/admin/data/storage_admin_providers.dart` — platform admin
  snapshot and single-shop `fetchShopStorage` now call
  `platform_storage_aggregates` (no full `media_objects` download in Flutter),
  plus admin RPC calls, reconcile call, result models
  (`sizeMismatchObjectKeys`, `sizeMismatches`, `totalActualBytes` and
  `toReport()`), `platformShopStorageProvider`. Phase 4 fixes: snapshot
  prefers exact `cleaned_count` over truncated key lists, counts only
  `storage_check = 'ok'` audit rows as successful verification, and activity
  summaries prefer numeric counts over truncated lists.
- `app/lib/features/admin/data/shop_storage_models.dart` — Phase 3 models for
  the Shop Details R2 tracker: quota/usage/percentage/remaining, 80/90/100
  warning labels, category breakdown (original bytes per category plus separate
  thumbnails; no double count), stored object counts, pending reservations,
  7-day verification freshness, and reconciliation result parsing from both
  live responses and `storage_audit_logs` rows.
- `app/lib/features/admin/presentation/widgets/shop_storage_usage_section.dart`
  — Phase 3 `R2 STORAGE USAGE` card for Platform Admin Shop Details: progress,
  category breakdown, object/pending counts, last successful reconciliation and
  current/overdue verification, discrepancy summary, refresh/reconcile/view
  results/change quota controls, reconciliation result dialog and quota
  confirmation dialogs. Orphan deletion requires a separate confirmation.
- `app/lib/features/admin/presentation/platform_shop_detail_page.dart` —
  inserts `ShopStorageUsageSection` directly below Database Usage and refreshes
  it with the page refresh action.
- `app/lib/features/admin/presentation/platform_dashboard_page.dart` — compact
  platform-wide R2 storage overview section (used, allocated quotas, active
  shops, total media objects, shops approaching quota, accounting disclaimer).
- `app/lib/features/admin/presentation/storage_management_page.dart` — Storage
  management screen: totals, per-shop usage/quota/percentage/remaining/object
  count, warnings, quota editor (GiB), disable/enable uploads, reconcile with
  orphan/missing review + confirmed cleanup, failed/expired sessions, activity
  feed.
- `app/lib/app/router.dart` — `/media` and `/admin/storage` routes.
- `app/lib/shared/widgets/app_shell.dart` — shop "Media" nav item and platform
  "Storage" nav item.
- `app/lib/features/settings/presentation/settings_page.dart` — Storage entry
  for platform admins.
- `app/pubspec.yaml` / `app/pubspec.lock` — added `image` (^4.5.0, resolved
  4.14.0), `http` (^1.6.0), `web` (^1.1.1) and `path_provider` (^2.1.5).
- Phase 4 Flutter fixes: `upload_queue_controller.dart` treats abort
  `already_completed` as a committed finalize, finalizes then deletes the media
  so cancelling a lost-reply task leaves no orphan; `media_models.dart` marks
  HTTP 408/429 as retryable; `media_cache.dart` adds `removeMedia` and the
  gallery delete flow clears cached metadata/thumbnail; the upload sheet sends
  `entityId` only for categories that require it; the storage page reconcile
  dialog shows `Total actual bytes`, distinguishes `Not checked`/`Not
  available` for skipped or `list_failed` listings, shows size-mismatch
  details, fixes the empty-result message, and rejects unchanged or >1 PiB
  quotas.

### Tests, tooling and docs

- Flutter tests: `app/test/features/media/` (`image_optimizer_test.dart`,
  `media_storage_service_test.dart`, `upload_queue_test.dart`,
  `upload_queue_store_io_test.dart`, `media_gallery_page_test.dart`,
  `upload_queue_store_web_test.dart` (browser-only), `support/memory_upload_queue_store.dart`)
  and `app/test/features/admin/storage_admin_models_test.dart`,
  `storage_management_page_test.dart`, `shop_storage_models_test.dart`,
  `shop_storage_usage_section_test.dart`, `platform_dashboard_page_test.dart`
  (plus Shop Details R2 access assertions in `platform_shops_page_test.dart`).
- `scripts/media-integration/` (new, uncommitted on `nightly`): `apply_migrations.ts`,
  `shim.sql`, `sql_suite.ts`, `edge_suite.ts`, `README.md` — isolated local
  integration suite (see §9).
- `package.json` — `test:media-storage` script.
- `.github/workflows/ci.yml` — Deno job runs media-storage tests and
  `deno check` for `media-storage` and `claim-shop-request`; Flutter job runs
  browser IndexedDB store tests in Chrome.
- `scripts/test_supabase_security.mjs` — added media storage RLS, quota,
  reservation, deletion, toggle and reconcile checks; it temporarily raises
  `max_active_shops` for seeding and restores it in cleanup, and Phase 4 added
  upload-session RLS and aggregate RPC checks. Executed in Phase 4 via
  `npm run test:supabase:local`: **386 passed**; hosted staging still pending.
- `.env.example` (placeholder values only), `.gitignore` (`!.env.example`),
  `docs/README.md`, this document.

Existing document uploads (`documents` bucket in Supabase Storage) and client
avatars were left unchanged.

## 3. Upload workflow and quota enforcement

1. Flutter optimizes the picked image to WebP + thumbnail and queues it (see
   §4).
2. `request-upload` validates the payload, media type (`image/webp` only) and
   size limits (original ≤ 15 MiB, thumbnail ≤ 1 MiB), checks org membership
   and the org's active provider, then calls `media_reserve_upload`.
3. `media_reserve_upload` locks the org usage row (`FOR UPDATE`), handles
   idempotency (unique `(organization_id, user_id, idempotency_key)`),
   existing-completed replay, reuse of failed/expired/cancelled sessions,
   `uploads_disabled`, replacement locks and the quota check:
   `used + reserved - replaced_total + expected_total <= quota`.
   It inserts/updates the session, increments `storage_reserved_bytes` by
   original + thumbnail expected bytes, and writes an audit log.
4. The function signs short-lived presigned PUT URLs (5 minutes, signed
   `Content-Type`) for original and thumbnail.
5. Flutter uploads both objects directly to R2.
6. `finalize-upload` verifies with HEAD that both objects exist with
   `image/webp`, sizes within their limits, and reads a 16-byte prefix to
   validate the WebP container structure (RIFF size must match the stored
   object size − 8 and the first chunk must be `VP8 `, `VP8L` or `VP8X`).
   Invalid content is deleted and the upload fails.
7. `media_finalize_upload` verifies actual sizes again, rejects if
   `used - replaced_total + actual_total + other_reservations > quota` (marks
   the session failed and releases the reservation), inserts `media_objects`,
   updates `storage_used_bytes += actual_total`, releases the full expected
   reservation (original + thumbnail), deletes the replaced row (if any) and
   logs the event. The Edge Function then deletes the replaced objects from R2.
8. Failure paths call `media_fail_upload`/`abort-upload`, releasing the full
   reservation and deleting partial objects. Finalizing an expired, failed or
   cancelled session also best-effort deletes any objects left under that
   session's keys. Expired sessions are released by `media_expire_sessions`
   (also called during reconcile and each request).
9. Retries reuse the same idempotency key, so completed uploads return
   `alreadyUploaded` and never create duplicate rows or double-count quota.

Thresholds (`storage_warning_level`, shared with Flutter): `< 80% ok`,
`>= 80% warning`, `>= 90% critical`, `>= 100% full` (uploads rejected).
Photos are never auto-deleted.

## 4. Offline upload queue architecture

The queue no longer uses SharedPreferences/Base64.

- **Storage backend** (selected by conditional import in
  `upload_queue_store_factory.dart`):
  - **Flutter Web:** IndexedDB database `infernal_media_upload_queue` with
    `meta` (task metadata JSON) and `blobs` (raw `JSUint8Array` original and
    thumbnail bytes) object stores. No Base64 expansion; capacity is the
    browser's IndexedDB quota rather than the ~5 MB `localStorage` limit.
  - **Android, iOS, macOS, Linux, Windows:** raw binary files under the app
    support directory (`media_upload_queue/queue.json` + `blobs/<taskId>/original.webp`
    and `thumbnail.webp`). Metadata and blobs are written to temporary files and
    atomically renamed; a crash cannot leave a half-written image.
- **What is persisted:** every task field, including the stable idempotency
  key, `ownerId` (local signed-in user), category/entity/replacement IDs,
  status, error code/message, attempt count, `autoRetry`, `nextRetryAt`,
  session/media IDs, and actual byte files.
- **States:** `Pending`, `Uploading`, `Uploaded`, `Failed`, `Cancelled`.
- **Recovery:** on startup, tasks stuck in `Uploading` are restored to
  `Pending`, orphan blob directories are cleaned up, and pending/auto-retry
  tasks resume. Uploading reuses the persisted task ID/idempotency key so a
  task interrupted after a successful server finalize (but before local
  confirmation) replays `finalize-upload` idempotently instead of uploading
  twice. Local bytes stay until the server confirms finalization **and** the
  `Uploaded` metadata write succeeds; if that metadata save fails (for example
  local storage full), the bytes are kept so a restart can replay finalize
  idempotently. Cancel deletes local bytes and best-effort aborts the server
  session.
- **Account/org scoping:** each task records the local actor (`user:<id>`) and
  shop (`orgId`). Tasks from another account or shop are discarded when the
  queue opens (local bytes removed, session abort attempted best effort), are
  skipped by processing/scheduling, and are hidden from the queue panel for
  other identities. This prevents a shared device from auto-uploading one
  user's queued images under the next user's account.
- **Cancellation:** Pending, Failed **and in-flight Uploading** tasks can be
  cancelled. An in-flight task checks for cancellation after request-upload,
  after each PUT and before finalize; if cancellation wins, the reserved
  session is aborted and local bytes are removed. If cancel races a finalize
  that already committed, the newly finalized media is deleted best effort.
  Queue mutations are serialized so concurrent UI actions and the upload loop
  cannot overwrite each other's task list.
- **Bounded retries:** `UploadRetryPolicy` with exponential backoff of 5 s,
  15 s, 45 s, 120 s, 300 s, 600 s, 1800 s and `maxAttempts = 8`; a single
  one-shot timer targets the earliest `nextRetryAt`. Only retryable failures
  (network, 5xx, rate-limit/transient) auto-retry; validation/quota/disabled
  errors need user action. Manual **Retry** resets the attempt count.
- **Storage exhaustion:** the store maps out-of-space errors (e.g. `ENOSPC`,
  browser `QuotaExceededError`) to `UploadQueueStorageException(storageFull:
  true)`. The controller marks the task failed with a clear "not enough local
  storage" message and avoids an infinite retry loop.
- **Scope:** the queue is processed while the app/page is running (no
  background isolate/service). Thumbnails/list metadata are cached in
  SharedPreferences (≤ 120 entries, thumbnails ≤ 512 KiB) for offline viewing.
  The scheduler ignores tasks from other owners/orgs, so a skipped task can
  never re-queue itself in an endless microtask loop.

## 5. Gallery pagination, replacement and migration review

- **Pagination:** `MediaGalleryController` requests server pages of 50
  (`mediaGalleryPageSizeProvider`, override 1–200 enforced by the Edge
  Function) with `offset` and the selected category, so the gallery is no
  longer capped at the newest 200 items. The   grid shows a **Load more** button
  while a full page was returned, keeps already-loaded items on failure, and
  shows a retry action. The next offset advances by raw server rows fetched
  (not deduplicated item count), so a concurrent insert cannot leave the
  offset stuck on duplicate rows. Deletions while paginating can still shift
  an offset window; refreshing after delete/replace resets pagination. Category filters are applied server-side; the offline
  cache is only written for the unfiltered list.
- **Replacement uploads:** the photo detail sheet now has **Replace photo**.
  It asks for confirmation, uses the same image picker abstraction as the
  upload sheet, and enqueues an upload with `replacesMediaId` set to the old
  media ID. The server reserves quota against the old photo's bytes, deletes
  the old objects after finalization, and the UI reports the replacement.
  Replacement is blocked while uploads are disabled or another replacement of
  the same photo is pending.
- **Client/appointment uploads:** the provider, optimizer, queue and Edge
  Function accept `client_photo` and `appointment_image` with an `entityId`
  (object keys use `shops/{org}/clients/{id}/...` and
  `shops/{org}/appointments/{id}/...`). The upload sheet still takes the
  entity ID as text. **Recommendation:** replace the text field with a picker
  backed by the existing `filteredClientsProvider` (client selection UI exists
  in `features/appointments/presentation/widgets/client_selection_modal.dart`)
  and `allAppointmentsProvider`; validate that the selected record belongs to
  the same org before enqueueing. Not implemented in this phase.
- **Legacy documents and client avatars:** these still use Supabase Storage
  and were intentionally not migrated. **Recommendation:** keep them where
  they are for now; they are few, already work, and migrating them adds
  downtime/risk without a quota benefit. If unification is later required:
  1. add a server-side migration job (service role) that copies each object to
     R2 using the organization-scoped key layout, computes real original +
     thumbnail sizes, and inserts `media_objects` rows in a batch/RPC;
  2. run `media_reconcile_usage` per shop to rebuild used bytes from actual
     rows instead of hand-editing counters;
  3. keep a temporary dual-read fallback to Supabase Storage, then switch
     readers after verification, and only then remove old objects;
  4. do not migrate production files without explicit authorization.
  Avatars are small and referenced by profile UI; if kept in Supabase Storage,
  document the split clearly so nobody assumes all media is under the 5 GiB
  R2 quota.

## 6. Independent audit findings (Phase 1) and issues fixed

Verified working tree:

- All expected Phase 1 and Phase 2 implementation files exist; no unintended
  tracked source changes were found (tracked changes are limited to the media
  routes/nav/settings wiring, pubspec/lock, CI, docs index, package script,
  `supabase/config.toml`, `claim-shop-request`, and
  `scripts/test_supabase_security.mjs`).
- No credentials or secrets are committed; `.env.example` contains placeholders
  only; R2 credentials live in Edge Function secrets; the database secret
  constraint rejects nested/case-variant secret keys.
- Migrations 33 and 34 are additive and apply cleanly after migrations
  00, 12–34 on PostgreSQL 17 (`MIGRATIONS_OK 24` at the Phase 1 audit; Phase 4
  added migration 35 and reran all 25 files with `MIGRATIONS_OK 25`). Existing
  auth/org tables, policies and RPCs are not altered; one-shop enforcement
  remains in the database trigger and is now pre-checked by
  `claim-shop-request`.
- One active shop (`max_active_shops = 1`) and the 5 GiB initial quota are
  verified by the SQL suite; existing shops are backfilled.

Discrepancies found between the earlier implementation/documentation and fixed:

1. **Reconcile pagination bug (security/correctness):**
   `listActiveObjectKeys` loaded `media_objects` with one unpaginated query.
   PostgREST caps returned rows (default 1000), so a shop with more media than
   the cap could have active media keys omitted from reconciliation and treated
   as orphans (and deleted by cleanup). Fixed with explicit pagination until an
   empty page, with a safety limit; verified with PostgREST `db-max-rows = 2`
   and 3 finalized media plus an in-flight upload.
2. **Reconcile active-session filter used the Edge Function clock:**
   replaced with the statuses `pending`/`uploaded` after `expireSessions()`
   (which reconciliation calls first), removing clock-skew risk.
3. **Expired/cancelled finalize left uploaded objects orphaned until
   reconcile:** best-effort object cleanup added on that path and verified in
   the Edge suite.
4. **WebP check was a 12-byte magic check only:** strengthened to validate
   RIFF size against stored size and the first bitstream chunk; unit and real
   S3 integration tests cover invalid magic, mismatched RIFF size and an
   oversized thumbnail.
5. **Secret CHECK was top-level and case-sensitive:** replaced with recursive
   `storage_config_has_secret_key()` covering nested objects/arrays and
   case-insensitive secret-like keys.
6. **Offline queue used SharedPreferences/Base64 with a fixed 20 s retry and a
   200-item gallery with no pagination or replacement UI:** replaced/implemented
   as described in §4 and §5. (The earlier R2 queue feature was never deployed,
   so no legacy SharedPreferences queue migration is needed.)
7. **Documentation was out of date** (reported 49 vs 51 Deno tests, PGlite
   harness, SharedPreferences queue, 200-item gallery, no replacement UI,
   "full Flutter test suite not run"): this document reflects the verified
   state.

Final independent audit pass (freebuff-auditor) findings fixed in this phase:

8. **Post-finalization overwrite (critical, exercised by the auditor):**
   presigned PUT URLs used to target the final object keys and stayed valid for
   300 s. The auditor uploaded 100 B + 40 B, finalized (DB accounting 140 B),
   then re-used the still-valid upload URL to PUT 2,000,000 B; storage grew to
   2,000,000 B while PostgreSQL still counted 140 B, and reconcile (key-set
   based) never noticed. Fixed by staging keys + ETag-conditioned server-side
   copy to never-presigned final keys + post-copy verification + staging
   cleanup. Reconcile now also compares stored sizes with `media_objects` and
   reports `sizeMismatchObjectKeys`/`sizeMismatches` without deleting media.
   Edge suite re-runs the overwrite attempt and confirms finalized objects and
   accounting are unchanged; unit tests cover changed staged objects and size
   tampering.
9. **Upload queue identity/spin bug:** tasks had no user binding, so a pending
   task from another account could auto-upload under the next user; a skipped
   foreign-org task made `_scheduleNextRetry` re-queue `processQueue` in an
   endless microtask loop. Fixed with `ownerId`, account/org matching in the
   scheduler and processor, foreign-task purge on open, and an owner-filtered
   queue panel; covered by new Flutter tests.
10. **In-flight cancellation gap:** `Uploading` tasks could not be cancelled.
    `canCancel` now includes `Uploading`; cooperative cancel checks abort the
    session/delete local bytes, with a delete-media fallback if finalize
    already committed. Covered by a blocking-transport test.
11. **Local bytes deleted after failed metadata save:** if saving the final
    `Uploaded` state failed (storage full), `_markUploaded` still deleted the
    local image. It now keeps the bytes until the metadata save succeeds so a
    restart replays finalize idempotently; covered by a failing-store test.
12. **Reconcile ordering and listing completeness:** active sessions are now
    queried before media (protecting uploads whose finalize commits during
    reconcile) and active staging keys are included in the protected key set.
    `listObjects` fails closed (`storage_list_incomplete` → reconcile
    `storageCheck: list_failed`) instead of silently stopping after 100 pages,
    and `missingObjectKeys` now reports only keys expected from finalized
    media rows.
13. **Offset drift during pagination and queue mutation races:** the gallery
    tracks the raw server offset separately from deduplicated items; queue
    store mutations are serialized through a mutation chain so concurrent
    enqueue/update operations cannot overwrite each other's task snapshots.

Phase 4 audit findings fixed:

14. **Dashboard performance:** Shop Details and the platform Storage snapshot
    downloaded every `media_objects` row into Flutter to compute category
    and object totals. Migration 35 adds `platform_storage_aggregates`, which
    computes per-org/category counts and byte totals in PostgreSQL (no
    thumbnail double counting; totals match `organization_storage_usage`).
    Both providers now use it.
15. **Reconcile pagination drift:** `listActiveObjectKeys` and
    `listMediaObjectSizes` used offset `.range` pages; concurrent writes can
    shift offsets. Both now use keyset pagination by `id`, and reconciliation
    still passes with PostgREST capped at 2 rows.
16. **Incomplete R2 listings:** `listObjects` now fails closed with
    `storage_list_incomplete` if R2 says `IsTruncated` without a continuation
    token or the page limit is hit; reconcile reports `storageCheck:
    list_failed` instead of treating a partial listing as complete.
17. **Finalize without ETag:** finalize now rejects the upload (422) when HEAD
    returns no ETag, before copying staged objects to final keys.
18. **Reconcile result reporting:** the Storage page dialog now shows total
    actual bytes, marks orphaned/missing/size-mismatch rows `Not checked` when
    listing was skipped or failed, shows stored-vs-recorded size mismatches,
    and no longer claims a clean match for skipped checks; snapshot activity
    prefers exact `cleaned_count` over truncated key lists and only counts
    `storage_check = 'ok'` as verification.
19. **Quota validation:** both quota dialogs reject an unchanged quota and
    values above 1 PiB in addition to non-positive/non-finite input.
20. **Upload cancellation race:** if `abort-upload` returns
    `already_completed` (finalize committed but the reply was lost), cancel
    finalizes the session and deletes the finalized media instead of leaving
    an orphan; HTTP 408/429 now auto-retry. Gallery deletion now removes the
    cached list entry/thumbnail, and the upload sheet no longer sends an
    `entityId` for portfolio/artist uploads.

## 7. Security review and security test results

Design controls:

- **Ownership:** every action resolves the caller from the JWT and
  `public.users`; organization IDs are never trusted from request input for
  shop users. Upload sessions and media are checked against the caller's
  organization; platform admins (`role = su`, not deleted) are the only callers
  who can pass `orgId` for admin actions.
- **RLS/grants:** RLS enabled on all six new tables. `anon`/`authenticated`
  have `SELECT` only on rows allowed by RLS (shop members see their org;
  platform admins see all; `platform_settings` and `storage_audit_logs` are
  platform-admin only), and no write grants/policies exist for client roles.
  Service RPCs are revoked from `PUBLIC`, `anon` and `authenticated` and
  granted to `service_role`. Platform RPCs check `is_platform_admin()`.
- **Signed URLs:** R2/S3 objects stay private; presigned PUT/GET URLs expire
  after 300 seconds; upload URLs sign `Content-Type: image/webp`.
- **Content validation:** `image/webp` only, original ≤ 15 MiB, thumbnail
  ≤ 1 MiB, actual sizes from HEAD, WebP container structure validation,
  server-generated object keys, filename sanitized for display only.
- **Reservation lifecycle:** row-locked quota checks on reserve, fail, expire,
  finalize, delete and reconcile; idempotency keys; replacement locking;
  expired sessions release reservations; `uploads_disabled` blocks new
  reservations.
- **Secrets:** R2 credentials exist only in Edge Function environment
  (`R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`,
  `R2_BUCKET_NAME`, optional `R2_ENDPOINT`); never returned to clients, never
  stored in DB rows (`storage_providers.configuration` CHECK), and never
  logged.
- **Audit logging:** reservations, finalizations, rejections, failures,
  cancellations, expiry, deletion, replacement, cleanup failures, quota
  changes, upload toggles, platform setting changes and reconciles are logged
  without secrets or image bytes.

Security test results (all executed against the isolated local stack unless
noted):

| Attack / requirement | Test evidence | Result |
| --- | --- | --- |
| Upload to another shop | `request-upload` has no org input (uses profile org); SQL RLS/grants checks; Edge test for user without a shop (`403 organization_missing`) and deactivated/unknown account (`403 account_inactive`); cross-org finalize/abort/replacement checks | PASS |
| Download another shop's private media | Edge cross-org `get-download-url` → `404`; unsigned S3 GET → `403`; tampered `X-Amz-Signature` → `403`; tampered object path → `403`; expired 1-second download URL → `403` | PASS |
| Delete another shop's media | Edge cross-org `delete-media` → `404 media_not_found`; object still in storage; org usage unchanged; SQL cross-org delete/replacement checks | PASS |
| Manipulate quota accounting | SQL: `authenticated` cannot insert/update/delete `media_objects`, `organization_storage_usage`, `storage_audit_logs`, `storage_providers` (`42501`), cannot execute service RPCs; Edge: quota-exceeded reservation and finalize release reservations, actual bytes override declarations, usage restored to exact values, reconcile repairs corrupted counters; size tampering is reported by reconcile | PASS |
| Overwrite/grow a finalized object using a still-valid upload URL | Edge: after finalize, re-PUT 2,000,000 B to the captured presigned upload URL → only the staging key is re-created; finalized 700 B/60 B objects and 760 B DB accounting are unchanged; reconcile removes the staging orphan and keeps the media. Handler unit test covers the same. **This was a confirmed hole before the staging-copy fix.** | PASS |
| Swap staged bytes during finalize (TOCTOU) | Handler unit test mutates the staged object between HEAD/prefix validation and copy; ETag-conditioned copy fails with `copy_precondition_failed` → `409 upload_changed`, session failed, reservation released, objects deleted | PASS |
| Out-of-band overwrite of a finalized object (storage credentials only) | Edge: test harness directly overwrites a final key (2,000 B+ vs 110 B recorded) and runs reconcile; `sizeMismatchObjectKeys`/`sizeMismatches` report the mismatch, the object is not deleted automatically, and accounting stays reviewable. No client-writable URL exists for final keys. | PASS |
| Shared-device/account switch leaks or auto-uploads previous user's queue | Flutter tests: pending tasks with another owner or shop are dropped on open (local bytes + metadata removed), no request/PUT is sent; scheduler ignores foreign tasks; in-flight Uploading cancel aborts the session and removes bytes | PASS |
| Finalize without a valid object | Edge: no upload → `409 upload_not_found`; original only → `409` and partial object deleted; PNG bytes → `415 invalid_image_content` and objects deleted; WebP with wrong RIFF size → `415` and deleted; 1 MiB+1 thumbnail → `413 file_too_large` and deleted; reservation released each time. Reject paths clean both staging and final keys; final keys never exist before a verified copy. Handler test: HEAD returns no ETag → `422 invalid_upload`, staging cleaned, session failed, reservation released. | PASS |
| Reuse an expired upload authorization | Edge: expired session finalize → `409 invalid_session_state` (`expired`), objects deleted, reservation released; 1-second presigned upload URL after expiry → `403`; SQL expiry release + retry-with-same-key check | PASS |
| Make reconciliation delete an active upload | Edge: 3 finalized media + 1 pending session with staged objects + unrelated old orphan, PostgREST capped at 2 rows, `admin-reconcile cleanupOrphans=true graceHours=0` → only the orphan reported/cleaned; all 6 active media objects and the 2 in-flight staging objects preserved (active sessions are queried before media, and staging keys are protected); in-flight upload finalizes successfully afterward | PASS |
| Path traversal / object key injection | Deno validation tests reject traversal org/entity IDs and sanitize filenames; Edge verifies generated keys match `shops/org-a/portfolio/<uuid>/{original,thumbnail}.webp` and do not include the submitted filename | PASS |
| Secret exposure | Recursive `storage_providers` CHECK tested for top-level, nested, array, mixed-case and secret/password/token/credential-like keys (all rejected, bucket/region accepted); `.env.example` has placeholders only; secret scan of changed files found no real credentials | PASS |
| Platform admin RPC authorization | SQL: non-platform authenticated calls to quota/disabled/settings RPCs → `42501 platform admin only`; platform admin succeeds; Edge: shop admin `admin-reconcile` → `403 platform_admin_only`; SQL + local Supabase security suite: `platform_storage_aggregates` rejected for shop admins/artists, allowed for platform admins with exact per-category totals | PASS |
| Upload-session RLS | SQL suite: artist/admin A reads only org A sessions, admin B only org B sessions, platform admin sees all; local Supabase security suite: org A admin reads own sessions, org B admin cannot read org A sessions, platform admin can read any shop's sessions | PASS |
| Provider not configured | Edge: `request-upload` with unconfigured registry → `503 provider_unavailable` without reserving bytes | PASS |
| Audit logging | Edge: DB audit log contains `upload_reserved`, `upload_finalized`, `upload_rejected_quota`, `upload_cancelled`, `media_deleted`, `media_replaced`, `quota_updated`, `reconcile_completed`; SQL verifies deletion audit row | PASS |
| Concurrent quota race | SQL: two database connections, 3 GiB + 3 GiB against a 5 GiB quota with a real held row lock → one `ok`, one `quota_exceeded`, reserved 3 GiB once; Edge: `Promise.all` concurrent `request-upload` 1100 + 1100 vs 1500 → one accepted, one `409 quota_exceeded` | PASS |
| RLS existing behavior / new tables | SQL suite: RLS enabled on all six new tables, org isolation for artists/admins, platform-admin visibility, anon denied, client writes denied; migrations are additive and existing policies untouched | PASS |

Security checks **not executed here** (environment limits):

- Live R2 lifecycle/privacy, CORS preflight from staging/production origins
  and token scope were not tested against Cloudflare in Phase 4 (no R2 S3
  token existed then). As of Phase 5A A1–A4, staging bucket
  `infernal-media-staging` exists (created private by default, managed `r2.dev`
  disabled; custom public domain not configured or verified) but no staging S3
  token or CORS policy exists yet (§17.12). Local testing used versitygw with
  SigV4 presigned URLs.
- Hosted Supabase Auth/JWT gateway and Edge Function deployment
  (`verify_jwt = true`, `index.ts` HTTP handler) were not exercised. The local
  Supabase CLI stack (`npm run test:supabase:local`) ran the security
  regression script against local Auth/PostgREST/Kong with local JWT tokens;
  the suites call the real `handler.ts` with caller IDs and verify RLS via the
  local auth shim.
- `scripts/test_supabase_security.mjs` ran locally through
  `npm run test:supabase:local` (**386 checks passed**), including the new
  upload-session RLS and aggregate RPC checks; it was not run against a hosted
  staging project or Vercel deployment.
- WebP validation checks container structure, not full image decoding or
  malware scanning; a file with a valid header but corrupt bitstream could be
  stored and would fail to render client-side. SVG/HTML content types are
  rejected and objects are served as `image/webp` from a private bucket.
- **Staging URL residual risk:** after a successful finalize the presigned
  staging PUT URL remains usable until its 300 s TTL ends. A malicious user
  can re-PUT to the staging key, but that object is unattached to
  `media_objects`, never affects finalized media or quota accounting, and is
  detected as an orphan by the next reconcile (default cleanup grace 24 h).
  Because presigned PUT does not enforce a maximum body size, a very large
  re-PUT during that 5-minute window can temporarily consume R2 storage until
  orphan cleanup; run reconcile after abuse reports and monitor R2 metrics.
  Closing this fully would need POST-policy uploads with `content-length-range`
  or R2 lifecycle expiry on the `.staging/` prefix.
- Queue owner scoping is client-side: signing out while a task is actively
  uploading does not instantly cancel the in-flight HTTP request; foreign
  tasks are dropped when the queue next opens/is processed and hidden from the
  queue panel, and any server reservation expires automatically within 15
  minutes if its abort cannot be sent.

## 8. Automated test results (executed 2026-12-24)

**Phase 4 final-tree results** (all executed on the final working tree; local
isolated stack and local Supabase CLI only — no production or hosted service
was contacted):

| Suite | Command | Result |
| --- | --- | --- |
| Edge Function Deno tests | `deno test --no-lock supabase/functions/media-storage/` | **59 passed, 0 failed** |
| Existing alerts tests | `deno test --no-lock supabase/functions/report-crash/alerts_test.ts` | **17 passed, 0 failed** |
| Deno type check | `deno check supabase/functions/media-storage/index.ts supabase/functions/claim-shop-request/index.ts` | **passed** |
| Security script syntax | `node --check scripts/test_supabase_security.mjs` | **passed** |
| Auth redirect allowlist | `npm run test:auth-redirects` | **passed** |
| Local Supabase security regression | `npm run test:supabase:local` (Supabase CLI 3.7.0 local stack, all migrations, `scripts/test_supabase_security.mjs`) | **386 passed, 0 failed** |
| SQL migrations | `scripts/media-integration/apply_migrations.ts` on PostgreSQL 17.12 | **25 migrations applied (`MIGRATIONS_OK 25`)** |
| SQL / RLS / quota integration suite | `scripts/media-integration/sql_suite.ts` | **84 passed, 0 failed** |
| Edge + PostgREST + S3 integration suite | `scripts/media-integration/edge_suite.ts` (versitygw S3 gateway, real handler/store/provider) | **67 passed, 0 failed** |
| Flutter analyze | `flutter analyze` | **No issues found** |
| Full Flutter test suite | `flutter test` | **232 passed, 0 failed** |
| IndexedDB store (real Chrome) | `flutter test --platform chrome test/features/media/upload_queue_store_web_test.dart` | **4 passed, 0 failed** |
| Production web build (Vercel script) | `VERCEL_ENV=preview VERCEL_GIT_COMMIT_REF=nightly SUPABASE_URL=https://example.supabase.co SUPABASE_PUBLISHABLE_KEY=ci-test-key bash build-vercel.sh` | **succeeded (`Built build/web`)** |
| Vercel output direct paths | `node scripts/test_direct_paths.mjs` | **24 passed** |

Phase 4 closed these test gaps: removed the obsolete `fetchAllRowsByKeyset`
tests; added tests for aggregate-RPC model totals, exact `cleaned_count` over
truncated key lists, upload-session RLS, aggregate RPC authorization/totals,
incomplete R2 listing fail-closed, skipped/size-mismatch reconcile dialogs,
1 PiB/unchanged quota validation, cancel-after-lost-finalize with
`already_completed`, HTTP 429 auto-retry and cache removal after deletion. A
follow-up audit pass added a handler test for finalize with no HEAD ETag and
widget tests for gallery delete cache cleanup and upload-sheet `entityId`
gating (required for client/appointment uploads, omitted for portfolio).

### Phase 3 baseline (historical; superseded by Phase 4 reruns above)

| Suite | Command | Result |
| --- | --- | --- |
| Flutter analyze | `flutter analyze` | **No issues found** |
| Full Flutter test suite | `flutter test` | **206 passed, 0 failed** (176 Phase 2 + 30 Phase 3) |
| Edge Function Deno tests | `deno test --no-lock supabase/functions/media-storage/` | **57 passed, 0 failed** (includes new `totalActualBytes`/audit assertions) |
| Existing alerts tests | `deno test --no-lock supabase/functions/report-crash/alerts_test.ts` | **17 passed, 0 failed** |
| Deno type check | `deno check supabase/functions/media-storage/index.ts supabase/functions/claim-shop-request/index.ts` | **passed** |
| Production web build (Vercel script) | `VERCEL_ENV=preview VERCEL_GIT_COMMIT_REF=nightly SUPABASE_URL=https://example.supabase.co SUPABASE_PUBLISHABLE_KEY=ci-test-key bash build-vercel.sh` | **succeeded (`Built build/web`)** — run before the final audit-hardening changes (accounting label, keyset pagination, finite quota validation); those changes were verified by `flutter analyze` and the full Flutter suite, but the web build was not rerun after them |
| Vercel output direct paths | `node scripts/test_direct_paths.mjs` | **24 passed** |
| Security script syntax | `node --check scripts/test_supabase_security.mjs` | **passed** (hosted run not executed — needs Supabase test instance) |
| Phase 2 SQL / Edge integration suites | `scripts/media-integration/sql_suite.ts`, `edge_suite.ts` | **Not rerun in Phase 3** (local PostgreSQL/PostgREST/S3 stack was removed after Phase 2; results above remain the Phase 2 baseline). `edge_suite.ts` assertions were updated for `totalActualBytes` (705 before cleanup; 1544 after the size tamper) but were not executed in Phase 3. |

Phase 3 Flutter test coverage includes: quota display, usage percentage and
remaining calculation including reservations, 80/90/100 warning states and the
full-storage explanation, category breakdown and no-double-count totals,
object counts, pending reservation display, last successful reconciliation and
current/overdue verification, missing/orphaned/size-mismatch reporting from
dashboard and saved audit rows, live reconciliation results, cleanup
confirmation/cancel and cleanup-failure display, skipped/failed reconciliation
results, reconcile failure and refresh behavior, quota input validation,
confirmation/cancel/save/error paths and refresh after save, non-finite quota
input rejection (`NaN`, `Infinity`, `-Infinity`) on both Shop Details and the
Storage page, loading/error/retry/empty states, narrow Android layout without
overflow, Platform Dashboard R2 overview totals/disclaimer/error state, full
Shop Details R2 content plus page refresh wiring, and shop admin denial of all
Platform Admin R2 controls (no storage fetch, no reconcile/quota controls).
Phase 4 test coverage adds: `ShopStorageDetails.fromAggregates` totals matching
category rows without thumbnail double counting; `cleaned_count` preferred over
truncated lists; skipped `list_failed` dialog labels (`TOTAL ACTUAL BYTES`,
`Not available`, `Not checked`); size-mismatch stored-vs-recorded details;
unchanged/over-1-PiB quota rejection; cancel-after-lost-finalize deleting the
committed media via `already_completed`; HTTP 429 auto-retry; and
`MediaCache.removeMedia`, plus widget tests for delete cache cleanup and
`entityId` gating in the upload sheet.

Flutter test coverage includes: image optimizer, Edge API error mapping,
provider/service delegation, offline queue persistence/raw bytes/idempotent
retry/lost finalize/storage exhaustion/missing local file/bounded backoff/
auto-retry/cancel+abort/cancel in-flight Uploading/interrupted Uploading
recovery/full restart/restored backoff/orphan cleanup/invalid input/foreign
account+org task purge/metadata-save-failure byte retention and idempotent
restart replay/offline cache, IO file store round-trip and error mapping,
gallery pagination/load-more error/category filter/replacement/confirm/
disabled/offline cache/failed queue retry/remove, admin storage models/page,
and existing app suites.

## 9. Integration test results (isolated local stack)

Stack (Phase 4 rerun, local containers): PostgreSQL 17.12 (Supabase postgres
image) with a separate PostgREST login role, PostgREST 16.8 configured with
`db-max-rows = 2` to exercise pagination limits, a small `/rest/v1` strip proxy
for supabase-js, versitygw 1.12.0 with `--allow-any-region` (the provider signs
Cloudflare R2's `auto` region) and a private `infernal-media` bucket, Deno
2.9.7, Flutter 3.47.3 / Dart 3.13.3. The real
`handler.ts`, `createSupabaseMediaStore` (supabase-js → PostgREST → PostgreSQL)
and `S3CompatibleStorageProvider` (SigV4) were used. Scripts and usage are in
`scripts/media-integration/README.md`.

Actual results:

- **Migrations 00–35:** all **25** migration files applied cleanly on
  PostgreSQL 17.12 on top of a local Supabase-compatible auth shim. Schema,
  functions (including `platform_storage_aggregates`), triggers, RLS and
  backfill verified.
- **RLS/grants:** org isolation, platform-admin visibility, anon denied,
  authenticated write operations denied, service RPCs denied to clients,
  platform RPCs denied to non-platform users — all passed.
- **Quota boundaries:**
  - Upload that brings usage **exactly to 5 GiB**: SQL reserve + finalize
    reached `5368709120` bytes exactly (quota = used = 5 GiB, `full`); Edge
    with a real 1500-byte quota uploaded 1300 + 200 actual bytes and succeeded
    at exactly 1500 with `warningLevel: full`, `percentageUsed: 100`.
  - Upload that **exceeds 5 GiB**: reservation rejected (`quota_exceeded`);
    finalize whose actual bytes exceed remaining quota rejected, objects
    deleted, reservation released, session failed, usage unchanged.
  - **Two concurrent uploads competing for remaining quota:** SQL real
    concurrent transactions (3 GiB + 3 GiB vs 5 GiB) produced one accepted and
    one `quota_exceeded` with reserved counted once; Edge `Promise.all`
    concurrent requests (1100 + 1100 vs 1500) produced one 200 and one
    `409 quota_exceeded`; winning upload finalized at 1100 bytes.
  - **Replacement of an existing photo:** larger replacement (old 760 → new
    990) succeeded, old row and old objects deleted, used = 990; smaller
    replacement lowered used to 450; concurrent second replacement rejected
    (`replacement_in_progress`); missing/cross-org replacement returned
    `replacement_not_found`.
  - **Failed upload after reservation:** DB fail release of 2200 bytes and
    idempotent repeat; Edge cancel deleted uploaded objects and released
    reservation; finalize validation/quota failures released reservations and
    deleted objects.
  - **Successful upload followed by deletion:** DB released 830 bytes and
    recorded audit; Edge deleted objects from S3, released 450 bytes, object
    count became 0, second delete idempotent.
  - **Expired upload session:** DB expired session released reservation and
    rejected finalize (`invalid_state`); Edge expired session finalize returned
    `409` (`sessionStatus: expired`), objects cleaned up, reservation 0;
    1-second presigned download/upload URLs were rejected with 403 after
    expiry.
  - **Orphaned object:** Edge created a real stale orphan plus 3 finalized
    media and an in-flight upload with objects in S3. With PostgREST capped at
    2 rows, reconcile corrected corrupted usage (99999/777 → 435 used / 220
    reserved), reported exactly the orphan, cleaned only it, kept every active
    media and in-flight object, and the in-flight upload finalized afterward.
  - **Upload attempted by a user from another organization:** Edge org-B user
    could not download, delete, finalize, abort, replace or list org-A media;
    org-A object and usage stayed intact; users without a shop were rejected.
- **Actual object sizes vs PostgreSQL accounting:** uploads declared 1000/100
  but stored 700/60 actual bytes; finalize returned and recorded 700 + 60 =
  760, PostgreSQL `storage_used_bytes = 760`, media row
  `total_size_bytes = 760`, and S3 HEAD returned 700 and 60 bytes with
  `image/webp`. Oversized and invalid-content cases were rejected at HEAD/prefix
  validation and removed from S3.
- **Signed URL behavior:** upload/download URLs carry `X-Amz-Expires=300`;
  valid download returned the exact bytes; thumbnail variant returned the
  thumbnail; unsigned/tampered/tampered-path/expired URLs were rejected; wrong
  `Content-Type` PUT was rejected by the storage gateway. Upload URLs target
  `shops/org-a/.staging/<sessionId>/...`, staging objects are deleted after
  finalize, and re-PUTing 2,000,000 bytes to a still-valid upload URL after
  finalize only creates a staging orphan (removed by reconcile); the finalized
  700 B/60 B objects and 760 B accounting stayed unchanged. A direct
  out-of-band overwrite of a final object was detected by reconcile as a size
  mismatch without deleting media.
- **Staging copy verification:** `finalize-upload` copies staged objects to
  final keys using ETag-conditioned CopyObject, verifies the final HEAD size
  and `image/webp` content type, then commits the database row and removes
  staging objects. Unit tests cover precondition failure (`409 upload_changed`)
  and post-copy verification.
- **Reconcile safety:** `admin-reconcile` denied to shop admin, allowed for
  platform admin; active session keys excluded; cleanup respected the grace
  cut-off; finalization after cleanup succeeded; `reconcile_completed` audit
  recorded.
Phase 4 rerun (local isolated stack):

- **Migrations 00–35:** all **25** migration files applied cleanly
  (`MIGRATIONS_OK 25`), including `platform_storage_aggregates`.
- **SQL suite:** **84 passed, 0 failed** — includes new upload-session RLS
  checks (artist/admin A sees only org A, admin B only org B, platform admin
  sees all) and aggregate RPC checks (non-platform caller `42501`, platform
  admin per-category totals without double counting thumbnails, all-shop
  totals).
- **Edge suite:** **67 passed, 0 failed** against PostgREST capped at 2 rows
  and versitygw 1.12.0 (`--allow-any-region` for R2's `auto` signing region),
  exercising keyset pagination in `listActiveObjectKeys` and
  `listMediaObjectSizes`, staging copy/ETag checks, signed URL expiry, and
  reconciliation safety.
- **Local Supabase security suite:** `npm run test:supabase:local` ran the
  Supabase CLI 3.7.0 stack with all migrations and
  `scripts/test_supabase_security.mjs`: **386 passed, 0 failed**, including
  upload-session RLS and aggregate RPC authorization/totals.
- **Not run:** live Cloudflare R2 (staging bucket/CORS/token/privacy/real
  expiry), hosted Supabase deployment/Edge JWT gateway, Vercel preview
  deployment, Shop Details scenarios A–F against real uploads, and a live
  second-shop multi-tenant test. See §15.

## 10. Cost and usage controls

Implemented controls:

- **One active shop initially:** `platform_settings.max_active_shops = 1`
  enforced by the `organizations` trigger (and pre-checked by
  `claim-shop-request`); platform admin can raise it. Verified in SQL suite.
- **5 GiB initial shop quota:** `initial_storage_quota_bytes = 5368709120`
  applies via trigger to new shops and the migration backfills existing shops;
  per-shop quotas are stored in `organization_storage_usage`.
- **80% / 90% / 100% warnings:** `storage_warning_level` and
  `storage_warning_level()`/`percentageUsed` are computed server-side and
  returned in `storage-status` and admin snapshots; the Media page shows usage
  and warning states; Edge tests verified 80% `warning`, 90% `critical`, 100%
  `full`.
- **Server-enforced quota:** enforced under row lock at reservation and again
  at finalize using actual stored sizes; uploads rejected with `quota_exceeded`
  and/or `uploads_disabled`.
- **Original + thumbnail accounting:** reservations cover original +
  thumbnail expected bytes; finalize replaces the reservation with actual
  original + thumbnail bytes; delete/expiry/fail release exact stored bytes.
- **Usage reconciliation:** `media_reconcile_usage` rebuilds used/reserved from
  `media_objects` and active unexpired sessions; the Storage admin page and
  Shop Details R2 card call `admin-reconcile`, show orphan/missing/size-mismatch
  objects and total actual bytes, and can clean orphans older than the grace
  period (default 24 h) only after confirmation. Active uploads and finalized
  media are never deleted; size mismatches are reported only.
- **Shop Details R2 storage usage (Phase 3):** directly below Database Usage on
  Platform Admin Shop Details. Fast load reads only PostgreSQL
  (`organization_storage_usage`, `platform_storage_aggregates` RPC for
  categories/counts, active `media_upload_sessions`, latest
  `reconcile_completed` audit rows); it does not list or scan R2. Shows
  quota/used/reserved/remaining/percentage, 80/90/
  100% warning status, category breakdown (original bytes per existing media
  category + Other media + separate Thumbnails so rows sum to
  `total_size_bytes` without double counting), stored object count, pending
  upload reservations, last successful reconciliation and CURRENT/OVERDUE
  status (overdue after 7 days without a successful R2 check), and
  missing/orphaned/size-mismatch counts from the last successful check.
- **Platform-wide R2 overview:** compact section on the Platform Admin
  dashboard showing total accounted finalized bytes, total allocated quotas,
  active shops, total media items and shops at/above 80% of quota. It uses the
  Storage snapshot (`platform_storage_aggregates` RPC for item counts) and
  explicitly states that
  totals exclude pending reservations, temporary staging and orphaned R2
  objects and are not Cloudflare billing-level bucket usage.
- **Configurable future quotas:** platform admin RPCs can set one shop's quota
  (`platform_set_storage_quota`), disable/enable uploads for a shop
  (`platform_set_organization_uploads_disabled`) and change the active shop
  limit and default quota for new shops
  (`platform_update_platform_settings`). All writes are audited.

**Do not assume the Cloudflare R2 free tier covers usage.** The 5 GiB quota per
shop protects storage growth, but R2 billing also depends on operation counts
(Class A/B), storage GB-month, and your Cloudflare plan/pricing, which can
change; the bucket is shared by all shops, so total bucket usage also includes
orphans and any future non-shop objects. Monitoring steps:

1. In the Cloudflare dashboard, open **R2 → `infernal-media` → Metrics** and
   review storage, object count, Class A and Class B operations regularly.
2. Configure Cloudflare **Notifications / billing alerts** (for example a
   monthly R2 usage/cost budget threshold) rather than relying on the free
   allowance. If programmatic metrics are needed, use the Cloudflare GraphQL
   Analytics API or Logpush with an API token limited to analytics read.
3. In the app, platform admins use **Storage** in the sidebar to review each
   shop's used/quota/remaining bytes, percentage, warnings, object count,
   recent audit activity, failed/expired sessions and reconcile results.
   Schedule a periodic manual/automated reconcile call so orphaned objects and
   drifted counters are detected (no cron/scheduled reconcile is deployed by
   this change).
4. Watch `storage_audit_logs` for `storage_cleanup_failed`,
   `replacement_cleanup_failed`, `reconcile_completed` and quota changes.
5. Compare bucket-level storage with the sum of
   `organization_storage_usage.storage_used_bytes`; a persistent gap indicates
   orphans (including re-created `.staging/` objects) or objects outside the
   shop key prefix that cleanup does not cover. Reconcile reports
   `orphanObjectKeys`, `missingObjectKeys` and `sizeMismatchObjectKeys`.
6. Consider a Cloudflare R2 lifecycle rule that expires `shops/*/.staging/`
   objects after a short period as an extra cost guard for abandoned staging
   uploads (not configured by this change).

### Metrics that must not be treated as interchangeable

These five numbers answer different questions and will usually differ:

1. **Shop-accounted media usage** — `organization_storage_usage.storage_used_bytes`
   (PostgreSQL ledger of finalized media bytes, equal to the sum of
   `media_objects.total_size_bytes` after successful write RPCs/reconcile).
   Shown on the dashboard and Shop Details. Excludes reservations, staging and
   orphans.
2. **Actual R2 bucket usage** — bytes physically present in the bucket, as shown
   by Cloudflare R2 metrics/listing. Includes every shop's finalized objects,
   in-flight staging objects, orphaned objects and any non-shop objects.
3. **Temporary staging objects** — objects under `shops/{org}/.staging/...`
   uploaded for active (or abandoned but not yet cleaned) sessions. Included in
   R2 bucket usage, excluded from shop-accounted usage; reservation bytes in
   PostgreSQL are an estimate until finalize.
4. **Orphaned objects** — stored R2 objects not referenced by finalized media
   or an active session (for example re-created staging keys after finalize or
   abandoned uploads older than the grace period). Included in R2 bucket usage,
   excluded from shop accounting until cleanup.
5. **Cloudflare billable usage** — Cloudflare's billed storage GB-month and
   Class A/B operation counts, which also depend on plan, replication,
   lifecycle rules and billing period. It is not equal to any single app
   ledger; do not use shop-accounted bytes as a billing forecast.

### Monitoring, scheduling and backup recommendations (not enabled in production)

- **R2 usage and billing alerts:** review Cloudflare R2 metrics for the bucket
  and configure Cloudflare Notifications/billing budget alerts; optionally use
  the GraphQL Analytics API with a read-only analytics token. Do not expose R2
  credentials to the app for monitoring.
- **Supabase usage:** monitor project database size, Edge Function invocations/
  errors and bandwidth in the Supabase dashboard; alert on Edge 5xx/429 spikes
  or `provider_unavailable` responses.
- **Storage reconciliation scheduling:** no scheduled job is enabled. Evaluate
  **Supabase Cron (`pg_cron`)** for SQL-only maintenance such as expiring stale
  upload sessions, and/or a **Supabase Scheduled Edge Function** for calling
  the reconciliation logic with server-side credentials. Today `admin-reconcile`
  is a platform-admin JWT action, so a scheduler needs a dedicated audited
  server-side entry point rather than a stored user JWT. Require per-run audit
  records, failure alerting, an orphan-cleanup grace period (default 24 h), and
  never auto-delete finalized media or size mismatches. Do not enable any
  production schedule without explicit authorization.
- **Failed uploads / failed reconciles:** watch `media_upload_sessions` rows in
  `failed`/`expired`/`cancelled`, `storage_audit_logs` actions
  `storage_cleanup_failed`, `replacement_cleanup_failed`, `delete_storage_failed`
  and `reconcile_completed` with `storage_check != 'ok'`, and the 7-day OVERDUE
  state. The app currently surfaces these to platform admins only (no external
  alerting).
- **Quota warnings:** 80/90/100% thresholds are computed server-side and shown
  in the gallery/dashboards; external notification is not implemented.
- **Orphan cleanup:** manual, confirmed, platform-admin-only, with a 24 h grace
  period and active-upload/finalized-media protection. Consider an R2 lifecycle
  rule for `.staging/` as a cost guard; run reconcile after abuse reports.
- **Backup and recovery:** keep Supabase database backups/PITR enabled and test
  restores; back up or inventory the R2 bucket separately (Cloudflare does not
  automatically back up bucket contents for you). On a database restore, keep
  R2 objects intact and run PostgreSQL usage reconciliation + R2 reconcile to
  compare `media_objects` with stored objects; missing rows can be recreated
  from R2 inventories only with an explicit repair procedure, and orphan
  cleanup must stay disabled until the restore is verified. Store secret
  recovery copies in an approved password manager, never in git.

## 11. Production deployment steps (not executed; manual authorization required)

Nothing below was run in this assignment. Do not deploy migrations, Edge
Functions, change R2 credentials/objects/CORS or migrate files without explicit
authorization. Complete the isolated staging verification and runbook in §15
first; use this checklist only after staging passes and production deployment
is explicitly authorized.

1. **Pre-checks:** confirm the target Supabase project and Vercel branch; back
   up/record `platform_settings`, `organizations` and usage data. Confirm the
   active shop limit is still intended (default 1).
2. **Cloudflare R2 token and bucket:** in Cloudflare Dashboard → R2 → Manage API
   Tokens, create a token with **Object Read & Write** scoped only to
   `infernal-media`. Keep the bucket private (no public `r2.dev` or custom
   domain).
3. **R2 CORS:** add a bucket CORS policy allowing `PUT`, `GET`, `HEAD` only
   from the app's web origins (the Auth redirect allowlist in
   `supabase/config.toml` uses `https://www.inkandsteel.xyz`,
   `https://inkandsteel.xyz`, `https://infernal-web-m3tal-creates.vercel.app`,
   preview hosts `https://infernal-*-web-m3tal-creates.vercel.app`, and
   `http://localhost:3000` for local dev). Allow `Content-Type` in
   `AllowedHeaders`, expose `ETag`, and keep the policy as narrow as your
   preview-deployment workflow permits. Do not widen origins or add public
   access.
4. **Supabase Edge Function secrets:** set `R2_ACCOUNT_ID`,
   `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_BUCKET_NAME=infernal-media`
   and `R2_ENDPOINT=https://<account-id>.r2.cloudflarestorage.com` (use the
   current Cloudflare account ID; the bucket was created in account
   `ed2576400ca84224f92d2ef3fbea5a19`). Leave `R2_PUBLIC_BASE_URL` unset.
   Verify secret values are never added to git or client env.
5. **Migrations:** deploy migrations 33, 34 and 35 (`npx --yes supabase@3.7.0 db push --remote --yes` after linking the production project; the CLI defaults to local without `--remote`). Migration 35 is required before the Phase 4
   Flutter frontend because Shop Details and the Storage page call
   `platform_storage_aggregates`. Verify migrations 00–35 apply cleanly in
   order with no conflicting history; verify after push:
   `platform_settings` defaults (`max_active_shops = 1`,
   `initial_storage_quota_bytes = 5368709120`), every shop has one
   `organization_storage_usage` row and one active `cloudflare_r2` provider
   row, RLS enabled on the six new tables,
   `storage_config_has_secret_key` exists, and `platform_storage_aggregates`
   exists and rejects non-platform callers.
6. **Edge Functions:** deploy `media-storage` (`verify_jwt = true` per
   `supabase/config.toml`) and the updated `claim-shop-request`. **Deploy the
   updated `media-storage` function before the Flutter frontend.** Phase 4
   includes keyset pagination in `listActiveObjectKeys`/`listMediaObjectSizes`,
   fail-closed incomplete R2 listings and a required HEAD ETag before staging
   copy; Phase 3 reconciliation fields (`totalActualBytes`,
   `total_actual_bytes`, `cleaned_count`, `failed_cleanup_count`,
   `size_mismatch_keys`) remain included. Check function logs and that secrets
   resolve (no 503 `provider_unavailable`). Confirm the deployed function has
   JWT verification enabled (`--no-verify-jwt` must not be used).
7. **Flutter web build:** merge the frontend changes (including Phase 3 Shop
   Details R2 card, Platform Dashboard overview, and models/providers) and let
   Vercel rebuild (`build-vercel.sh` is unchanged; `SUPABASE_URL` +
   `SUPABASE_PUBLISHABLE_KEY`/`SUPABASE_ANON_KEY` as before). New Phase 2
   dependencies `web` and `path_provider` are in `pubspec.yaml`/`pubspec.lock`;
   Phase 4 added no new dependencies. IndexedDB is used automatically on web.
8. **Post-deploy live smoke checks (required before announcing media is live):**
   sign in as a shop artist and verify: upload a small image succeeds and
   storage-status/DB usage matches actual R2 HEAD sizes; original and thumbnail
   downloads work and signed URLs expire; gallery pagination and category
   filters work; replace a photo (old object removed, usage updated); delete a
   photo (objects and usage removed); queue an upload while offline in a
   browser and reload to confirm it resumes; platform admin Storage page loads
   and reconcile reports no unexpected orphans; a second shop user (or
   cross-org test fixture) is denied access; CORS preflight from the production
   origin succeeds.
   **Phase 3 dashboard smoke checks (Platform Admin → Shops → select shop →
   Shop Details):**
   - Open Shop Details and confirm **R2 STORAGE USAGE** appears directly below
     **DATABASE USAGE** with the 5 GiB initial quota, accounted usage matching
     `organization_storage_usage.storage_used_bytes`, remaining = quota − used
     − reserved, category rows summing (with separate thumbnails) to accounted
     bytes, stored object count, and pending uploads/reserved bytes. Opening the
     page must not call `admin-reconcile` or make an R2 bucket listing; check
     browser network/Edge logs.
   - Run **RECONCILE** and confirm the result dialog shows objects inspected,
     total actual bytes, database-accounted bytes, missing/orphaned/size
     mismatch counts and details, expired upload sessions cleaned up and cleanup
     failures. Verify the dashboard updates its last successful reconciliation
     timestamp, verification CURRENT/OVERDUE state and discrepancy counts. Do
     not delete production orphans during this smoke check; test cleanup
     confirmation and active-upload protection on a staging/non-production
     bucket or project, including cancelling the confirmation.
   - Open **CHANGE QUOTA**, validate input, confirm the old/new values and cancel
     once; only change a quota on staging/non-production (or with explicit
     approval) and verify the confirmation step, refreshed figures, audit
     `quota_updated` event and 80/90/100 warning transitions. Do not let a shop
     admin or artist open the Shop Details R2 controls; they must receive
     ACCESS DENIED / `403 platform_admin_only` from the server.
   - On the Platform Admin dashboard confirm the compact R2 Storage summary
     metrics and the disclaimer that totals use PostgreSQL finalized-media
     accounting and are not Cloudflare billing-level bucket usage.
   - Confirm unauthenticated `media-storage` requests are rejected by JWT
     verification, and a shop admin calling `admin-reconcile` or
     `platform_set_storage_quota` is rejected.
   Run `scripts/test_supabase_security.mjs` against a non-production Supabase
   project if available.
9. **Rollback:** redeploy the previous Vercel build and, if needed, redeploy
   the previous `media-storage`/`claim-shop-request` versions; migrations
   33–35 are additive and should not be dropped if media data exists. Platform
   admins can disable uploads per shop immediately as an incident control. Do
   not delete production media or R2 objects as part of rollback without
   separate authorization. Full rollback, credential rotation, backup/recovery
   and troubleshooting procedures are in §15.6–§15.8.

## 12. Remaining limitations

- **No live R2 or hosted Supabase staging verification yet:** real R2 uploads/
  thumbnails, object sizes, signed URL expiry, CORS preflight from the staging
  Flutter Web origin, bucket privacy, R2 token scope, hosted Edge Function
  JWT verification/deployment and Vercel preview deployment were not tested.
  The Shop Details R2 card and Platform Dashboard overview were tested with
  widget/model fixtures and local isolated PostgreSQL/PostgREST/S3 services,
  not viewed against live staging data; scenarios A–F in §15.4 remain to be
executed on staging.
- **No production deployment performed** (per authorization boundaries).
- **Supabase security script:** `scripts/test_supabase_security.mjs` ran
  locally through `npm run test:supabase:local` on the Supabase CLI 3.7.0 stack
  (**386 passed**) and runs in CI's `supabase` job. It has not been run against
  a hosted staging/production project. The SQL/Edge integration suites use the
  local auth shim rather than hosted GoTrue/Edge gateway.
- **Reconcile is manual:** no scheduled cron/Edge Function runs reconciliation
  or orphan cleanup automatically; expired sessions release on the next
  request/reconcile. Platform admins can run it from the Storage management
  page or the Shop Details R2 card; the R2 card marks verification OVERDUE when
  the last successful R2 check is older than 7 days (or never recorded). This
  7-day state is a UI prompt only, not enforcement or alerting.
- **No scheduled verification/alerting:** the last successful reconciliation
  timestamp is derived from the newest 30 `reconcile_completed` audit rows for
  the shop with `storage_check = 'ok'`; if those logs are pruned or buried
  under more than 30 newer failed/skipped attempts, the card shows Never/
  OVERDUE and may miss an older success. Orphan/missing/size-mismatch key lists
  in saved audit rows are truncated to the first 100 entries (counts are
  exact); live reconcile responses contain the full key lists.
- **No external alerting:** warnings are shown in the app and returned by the
  API; there is no email/webhook alert when a shop crosses 80/90/100%.
- **Client/appointment uploads still require typing the entity ID**; an entity
  picker using `filteredClientsProvider`/`allAppointmentsProvider` is
  recommended (see §5) but not implemented.
- **Legacy documents and client avatars remain on Supabase Storage**; no
  migration was performed or attempted. The migration recommendation is in §5.
- **Image validation is structural** (WebP container/size/chunk checks) rather
  than full decode or malware scanning.
- **Offline queue runs in the app process only** (no background service/isolate
  on mobile); IndexedDB storage limits depend on the browser/device. Storage-full
  errors are surfaced clearly. Browser-only IndexedDB tests run in CI via
  Chrome; the default `flutter test` VM run skips browser-only files.
- **Future providers:** Google Drive / OneDrive are represented in the model
  and registry but intentionally return `provider_unsupported` until backend
  adapters exist. S3-compatible providers reuse the same S3 adapter when
  configured server-side; only R2 credentials are wired in the Edge Function
  environment today.
- **`storage_providers` secrets CHECK** matches secret-like key names; it is a
  guardrail, not encryption. Real credentials must stay in Edge Function
  secrets.
- **Edge Function CORS is `Access-Control-Allow-Origin: *`** for the JSON API
  (same as other functions in this repo). Authentication uses explicit
  `Authorization: Bearer` tokens and no cookies/ambient credentials, so a
  browser origin cannot act as a signed-in user by itself; object access is
  protected by R2 CORS plus signed URLs. Tighten the JSON API CORS to the
  production origins if a stricter policy is required.
- **Aggregate RPC cost and dashboard queries:** Shop Details now reads
  category/object aggregates from `platform_storage_aggregates` (SQL `GROUP BY`)
  instead of downloading `media_objects` rows into Flutter, and the Storage
  snapshot uses the all-shop call. The RPC still scans `media_objects` rows for
  the requested scope on every call; it is not a materialized or cached
  rollup. Shop Details issues 4 parallel PostgreSQL queries (usage row,
  aggregate RPC, active sessions, latest 30 reconcile audit rows); the Storage
  snapshot issues 7 queries including limit-50 failed sessions and limit-60
  audit rows. With the 5 GiB quota these are small, but very large shops or
  frequent refreshes still add server work. A future optimization is
  incremental/materialized counters refreshed on writes/reconcile. The card
  makes no R2 calls until RECONCILE is pressed.
- **Stored object count vs. category rows:** the card reports stored objects
  as media items + thumbnail objects, while each category row reports original
  file bytes only and the separate Thumbnails row reports thumbnail bytes, so
  the rows sum to PostgreSQL finalized-media accounting without double
  counting. Category bytes for "Other media" stay 0 under the current
  `media_category` CHECK constraint and exist for forward compatibility.
- **Local S3, not live R2:** Phase 4 reran both integration suites on the
  local isolated stack (84 SQL, 67 Edge passed), but the S3 gateway is
  versitygw, not Cloudflare R2. R2-specific behavior (CORS, token permissions,
  private bucket enforcement, `https` endpoint, real expiry) remains to be
  verified on staging.

## 13. Production-readiness verdict

**CONDITIONAL GO** — Phase 4 found no remaining blocking security, reliability
or correctness issue in the audited code, and every automated/local isolated
check passes on the final tree:

- **Flutter:** `flutter analyze` clean; **232** tests pass; **4** real-Chrome
  IndexedDB tests pass; production Vercel build succeeds; **24** direct-path
  checks pass.
- **Edge/Deno:** **59** media-storage tests, **17** alerts tests, `deno check`,
  auth-redirects and security-script syntax all pass.
- **Isolated integration:** **25** migrations (`MIGRATIONS_OK 25`), **84** SQL/
  RLS/quota checks, **67** Edge/PostgREST/S3 (versitygw) checks.
- **Local Supabase:** **386** security regression checks pass on the local
  Supabase CLI stack, including upload-session RLS and the new aggregate RPC.

Phase 4 fixes the audit findings in §6, including server-side aggregation in
migration 35, keyset pagination for reconciliation queries, fail-closed
incomplete listings, ETag-required finalize, reconcile dialog correctness,
quota bounds, cache cleanup after deletion and the lost-reply cancel race.

**Conditions that remain before production deployment review can become GO:**

1. Complete the isolated staging setup and runbook in §15 with a dedicated
   staging Supabase project, a dedicated private staging R2 bucket and
   bucket-scoped Object Read & Write token, separate staging Edge secrets and
   narrow staging CORS. Never reuse production credentials.
2. Verify real Cloudflare R2 uploads/thumbnails, object sizes/accounting,
   signed download/upload expiry, deletion, retry/idempotency, private bucket
   behavior and browser CORS from the actual staging Flutter Web origin.
3. Verify hosted Supabase JWT/Edge gateway authorization, RLS/quota lifecycle,
   reconciliation and Platform Admin-only permissions; confirm ordinary shop
   admins cannot change quotas, reconcile/clean orphans, or read another shop's
   metadata/media.
4. Execute the Shop Details R2 tracker scenarios A–F with real staging uploads
   and compare against R2 listings and PostgreSQL records.
5. Run the live two-shop multi-tenant test with a temporary staging
   `max_active_shops = 2`, then restore the staging default.
6. Retire or explicitly accept the documented residual risks (staging PUT URL
   TTL/large re-PUT, manual reconciliation with no scheduler, structural WebP
   validation, no external alerting).

Nothing was committed, pushed, merged, promoted or deployed in Phase 4; no
production database, R2, credential, quota or scheduled-job change was made.

## 14. Phase 3: Shop Details R2 Storage Usage dashboard

### 14.1 UI changes

- **Shop Details R2 STORAGE USAGE card:** inserted directly below DATABASE
  USAGE on `PlatformShopDetailPage`; uses the existing `NeonPlate` card, gold
  section heading, dark theme, existing warning/success/ember/error tokens and
  compact rows. Shows used / quota with an explicit "Database-accounted
  finalized media" label directly beneath the headline figure, progress bar,
  percentage used, remaining and reserved bytes, warning/status pill (NORMAL /
  WARNING / CRITICAL / FULL)
  with threshold explanation and the full-storage uploads-blocked message,
  uploads-disabled banner, category breakdown with per-row counts, total
  stored objects, pending uploads with reserved bytes, last successful
  reconciliation timestamp with CURRENT / OVERDUE pill (7-day threshold), latest
  failed/skipped check warning, and missing/orphaned/size-mismatch metrics from
  the last successful check. Rows use flexible/wrapping layouts and single-line
  numeric/label cells; verified without overflow on a 360×800 test viewport.
- **Loading, error, empty and normal states:** loading spinner, inline error
  with RETRY, "No R2 storage record found for this shop yet." with refresh, and
  the full normal state; a category-vs-accounting difference is surfaced as a
  warning prompting reconciliation.
- **Controls:** REFRESH (PostgreSQL reload only), RECONCILE (runs existing
  `admin-reconcile`), VIEW RESULTS (saved latest reconciliation audit entry;
  enabled once any result exists), CHANGE QUOTA (input + confirmation).
- **Reconciliation result dialog:** shows storage-check status/warning,
  timestamp, objects inspected, total actual bytes, database-accounted bytes
  (with before value), missing/orphaned/size-mismatch counts and key/detail
  lists (stored vs recorded bytes for mismatches), expired upload sessions
  cleaned up, cleanup failures, cleaned orphans and reserved bytes after.
  Orphan cleanup is offered only from a fresh result with orphaned objects and
  requires a separate DELETE ORPHANED OBJECTS? confirmation that explains the
  24-hour grace period and active-upload/finalized-media protection. The
  Storage management page now uses the same confirmation before cleanup.
- **Quota dialog:** displays current quota, usage, reserved and remaining,
  validates positive finite GiB input (rejects zero, negative, `NaN` and
  infinity; must differ from the current value and be ≤ 1 PiB), shows a
  confirmation step with old/new quota, committed usage, remaining after change
  and a warning when lowering below used + reserved, then saves. Figures refresh
  after success and a snackbar confirms the new size.
- **Platform Admin dashboard:** compact **R2 STORAGE** section with total R2
  used, allocated quotas, active shops, total media objects, shops approaching
  quota (≥80%), names/percentages for approaching shops and a clear statement
  that totals use PostgreSQL finalized-media accounting and exclude pending
  reservations, temporary staging and orphaned R2 objects, and are not
  Cloudflare billing-level bucket usage. Has its own loading/error/retry state
  and links to the full Storage page; does not block the rest of the dashboard.

### 14.2 Data sources for each displayed metric

| Displayed metric | Source |
| --- | --- |
| Total R2 storage used | `organization_storage_usage.storage_used_bytes` (PostgreSQL finalized-media accounting, kept in sync by upload/delete/replace RPCs and repaired by reconcile; equals sum of `media_objects.total_size_bytes`) |
| Allocated quota | `organization_storage_usage.storage_quota_bytes` (initial 5 GiB = 5368709120 from `platform_settings` trigger/backfill; only changed by audited `platform_set_storage_quota`) |
| Reserved bytes / remaining | `storage_reserved_bytes`; remaining = max(0, quota − used − reserved), matching `storage-status` and the Storage page. Used percentage/warning thresholds use used/quota (reservations reduce remaining capacity, not used percentage) |
| Percentage and warning status | Flutter `computeStorageWarningLevel(used, quota)` mirroring SQL `storage_warning_level` (<80% Normal, ≥80% Warning, ≥90% Critical, ≥100% Full) |
| Category breakdown | PostgreSQL RPC `platform_storage_aggregates(p_organization_id)` (migration 35, `SECURITY INVOKER`, platform-admin only): per-category `media_item_count`, `original_bytes`, `thumbnail_bytes` and `thumbnail_object_count` computed with SQL `GROUP BY`; "Other media" catches unknown categories and a separate Thumbnails row prevents double counting. Rows sum to `total_size_bytes` = accounted finalized bytes. No R2 call |
| Total stored objects | Media item count + thumbnail object count (thumbnail key or size present) across finalized `media_objects`; helper text also shows the split |
| Pending uploads / reservations | Active `media_upload_sessions` rows (`pending` or `uploaded`) with unexpired `expires_at` counted; reserved bytes shown from `organization_storage_usage.storage_reserved_bytes`. Not finalized media |
| Last successful reconciliation / CURRENT vs OVERDUE | Latest `storage_audit_logs` rows (`action = reconcile_completed`, limit 30) with `details.storage_check = 'ok'`; timestamp = `details.reconciled_at` or log `created_at`. CURRENT within 7 days, otherwise OVERDUE/never. Latest failed/skipped attempt is shown as a warning |
| Missing / orphaned / size mismatches on the card | Latest successful (`storage_check = 'ok'`) `reconcile_completed` audit details: explicit counts when present, otherwise key-list lengths (audit key lists are truncated to 100; counts are exact) |
| Live reconciliation result fields | `media-storage` `admin-reconcile` response: `storageCheck`/`warning`, `checkedObjectCount`, new `totalActualBytes`, `usage.usedBeforeBytes`/`usedAfterBytes`/`reservedAfterBytes`/`reconciledAt`, `missingObjectKeys`, `orphanObjectKeys`, `sizeMismatchObjectKeys`/`sizeMismatches`, `expiredSessions`, `cleanedObjectKeys`, `failedCleanupObjectKeys` |
| Platform overview totals | `storageAdminSnapshotProvider`: sums `organization_storage_usage` quota/used/reserved, organizations count, finalized media item counts from the all-shop `platform_storage_aggregates()` RPC (no full media row download), and `shopsWithWarnings` (≥80%). Media objects total counts finalized media items (not thumbnails), matching the Storage page; Shop Details "Total objects" counts media items + thumbnail objects |

Loading the Shop Details card performs no R2 request: it issues four parallel
PostgreSQL reads through platform-admin RLS — `organization_storage_usage`, the
`platform_storage_aggregates(org)` RPC, active unexpired
`media_upload_sessions`, and the recent 30 `reconcile_completed` audits. The
Edge Function is called only when the admin explicitly runs reconciliation.

### 14.3 Actual R2 verification and accounting distinctions

- **Fast display vs bucket truth:** finalized usage shown on load is the
  PostgreSQL ledger, not a live bucket scan. R2 truth is checked when an admin
  runs `admin-reconcile`: the server lists every object under `shops/{org}/`,
  compares HEAD/list sizes with `media_objects` file and thumbnail sizes,
  reports `sizeMismatchObjectKeys`/`sizeMismatches` (stored vs recorded) without
  deleting finalized media, reports missing finalized keys and orphaned keys,
  and repairs `storage_used_bytes`/`storage_reserved_bytes` from source rows
  (`media_reconcile_usage`). The new `totalActualBytes` is the sum of all listed
  objects under the shop prefix (including staging/orphan objects that are
  inspected); the dialog separately shows database-accounted bytes so the two
  are never conflated.
- **Pending reservations and staging:** reserved bytes are held for active
  unexpired upload sessions and shown separately from used bytes; expired
  sessions are released on expiry/reconcile. Presigned uploads target
  `shops/{org}/.staging/...`; temporary staging objects are never part of
  `media_objects` or finalized category totals. Active session final/staging
  keys are included in the protected key set during reconcile cleanup, so
  legitimate active uploads are never deleted; finalized media and size
  mismatches are never auto-deleted.
- **Discrepancy handling:** missing objects (finalized rows without stored
  file), orphaned objects (stored keys not referenced by finalized media or an
  active session) and size mismatches are reported on the card from the last
  successful check and in full in the live result dialog. Orphan cleanup is
  opt-in (`cleanupOrphans: true`) after a separate confirmation, respects the
  24-hour default grace period, and reports cleaned keys and cleanup failures.
- **Skipped/failed checks:** if storage credentials are unavailable or listing
  fails, `admin-reconcile` still repairs DB accounting but returns
  `storageCheck: skipped`/`list_failed` with a warning and `totalActualBytes:
  null`; these attempts do not update the last successful verification time,
  and the card shows the failure plus OVERDUE if no successful check exists.

### 14.4 Quota authorization

- Shop Details renders `ShopStorageUsageSection` only after the existing
  platform-admin (`role == su`) page guard; shop admins and artists get
  `ACCESS DENIED: PLATFORM ADMIN ONLY` and no R2 controls, provider fetch,
  reconcile or quota actions (covered by `platform_shops_page_test.dart` and
  `storage_management_page_test.dart`).
- Quota changes always call the existing `platform_set_storage_quota` RPC via
  `StorageAdminActions.setQuota`. The SECURITY DEFINER SQL function checks
  `is_platform_admin()`, locks the usage row, updates the quota and writes a
  `quota_updated` audit row; non-platform callers fail with `42501 platform
  admin only` (Phase 2 SQL/Edge tests).
- The UI requires explicit input and a confirmation dialog before saving,
  shows the resulting remaining capacity (warning when lowering below used +
  reserved), refreshes after success, does not silently change quotas and does
  not alter the 5 GiB initial allocation/default.

### 14.5 Production-readiness review (no deployment performed)

| Review item | Current state in code/docs | Required before enabling real production media |
| --- | --- | --- |
| R2 API token scope | §11.2/§11.4 require an Object Read & Write token scoped only to `infernal-media`, kept in Edge secrets; code uses it only server-side and lists that bucket for reconcile | Create/verify the scoped token in Cloudflare; do not use an account-wide or client-exposed token; re-check scope and rotate if broader. Not live-verified |
| Bucket privacy | Private bucket; no `r2.dev`/custom public domain; `R2_PUBLIC_BASE_URL` unset; downloads use short-lived presigned URLs | Verify public access is disabled in Cloudflare and an unsigned object GET fails from outside; keep it private. Not live-verified |
| CORS | §11.3 documents narrow allowed production/preview/localhost origins, `PUT`/`GET`/`HEAD`, `Content-Type` allowed, `ETag` exposed | Apply/verify the exact production + preview origin list in Cloudflare; test browser preflight from production and preview hosts; do not widen to `*`. Not live-verified |
| Supabase Edge Function secrets | `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_BUCKET_NAME=infernal-media`, `R2_ENDPOINT` (documented account ID) belong only in Supabase function secrets; missing secrets fail closed (`provider_unavailable`, reconcile skipped) | Set/verify secrets in the hosted Supabase project and function logs; ensure values are never committed, client-exposed, or stored in DB; confirm no 503 on a staging upload |
| Production JWT verification | `supabase/config.toml` sets `verify_jwt = true` for `media-storage`; Edge loads caller from verified JWT and re-checks active profile/org; platform actions require platform-admin role; platform RPCs check `is_platform_admin()` | Deploy without `--no-verify-jwt`; verify unauthenticated request returns 401, shop-admin `admin-reconcile` returns `403 platform_admin_only`, quota RPC fails for shop admin, and hosted gateway JWT path works (Phase 2/3 did not exercise hosted gateway) |
| Actual R2 object-size verification | Finalize validates staged objects with HEAD/prefix, copies with ETag precondition, verifies final copies before committing actual sizes; reconcile lists objects and compares sizes, reports mismatches without deleting; `totalActualBytes` added Phase 3 | Live smoke check with a known-size upload: DB usage and R2 HEAD/list sizes match; run reconcile and confirm objects inspected/actual bytes/database-accounted bytes; verify only storage credentials can cause mismatch and no auto-delete occurs |
| Upload/download URL expiration | Presigned PUT/GET URLs expire after 300 s; upload sessions expire after 15 min; expired sessions release reservations; staging re-PUT residual risk is documented (§7) with reconciliation/lifecycle mitigation | Verify real R2 URL expiry and CORS in staging; monitor/cleanup staging re-PUT or add `content-length-range`/R2 lifecycle rule; run reconcile after abuse reports |
| Reconciliation behavior | Manual platform-admin-only `admin-reconcile`; expires sessions, repairs DB usage, compares sizes, protects active uploads, reports missing/orphan/size mismatch/cleanup failures; cleanup now requires confirmation in Shop Details and Storage pages; default 24 h grace; no scheduled reconcile; 7-day OVERDUE is UI-only | Deploy updated Edge Function before frontend; run live reconcile smoke checks; establish a manual/scheduled reconcile cadence and external alerting for failures/overdue if required; do not run production orphan cleanup without authorization |
| Storage quota enforcement | Row-locked quota checks at reserve and finalize using actual sizes; replacement accounting; uploads-disabled toggle; used >= quota blocks further uploads; platform_admin-only audited quota RPC; initial 5 GiB unchanged; UI requires explicit confirmation | Verify quota boundary/rejection and warnings in a non-production project; confirm production quotas are not silently changed; confirm shop admins cannot call the RPC or see controls (SQL/Edge tests + UI tests) |

Phase 4 update to this review: migration 35 and the aggregate RPC now replace
the client-side category scan for both Shop Details and the Storage page; the
local Supabase CLI security suite (386 checks) and the isolated SQL/Edge suites
(84 + 67 checks) pass on the final tree. The live staging checks in §15 remain
the gate. Deployment order (details in §11 and §15): deploy migration 35 before
the Flutter frontend, deploy the updated `media-storage` Edge Function before
the frontend, deploy the Flutter web build, then run the live smoke checks. Do
not deploy from this workspace without explicit production authorization.

## 15. Phase 4 staging verification and operations runbook

### 15.1 Current staging status and missing access

**Phase 4 snapshot (2026-12-24).** Phase 4 inspected the connected accounts
read-only; Phase 5 re-inspected them and records the current, more precise
evidence in §16.2–§16.3. A complete isolated staging environment **does not
exist yet**:

- **Cloudflare:** account `ed2576400ca84224f92d2ef3fbea5a19` has one bucket,
  `infernal-media` (empty, created 2026-12-24, ENAM/Standard) — this is the
  production bucket and was **not** used or modified. There is no separate
  staging bucket and the account has **0 R2 API tokens**, so no token scoped to
  a staging bucket exists.
- **Supabase:** the non-production project `infernal-web-preview`
  (`lciosyezfsmbyyxhbonn`, created 2026-12-22) exists, but its Edge Function
  secrets contain only defaults — **no `R2_*` secrets**. Production `Ink N
  Steel` (`nmrnbwnyivxktbjukspu`) was not touched. No hosted staging test
  user/org credentials were available.
- **Vercel:** the integration call failed with `403 invalidToken`, so no
  staging/preview deployment could be inspected or tested.

Because of these gaps, live R2 verification (§15.4), hosted Supabase/Edge
verification, Shop Details live scenarios A–F and the live multi-tenant test
were not executed. All safe local/isolated and local-Supabase checks were
executed instead (§8–§9). Do not claim live integration success until the
staging evidence below exists. Phase 5 re-inspected the same accounts and
found the hosted migration/function drift recorded in §16.2–§16.3; no hosted
mutation was authorized or made.

### 15.2 Required environment variables

**Flutter build (public, safe in client; never put R2 or service-role keys here):**

| Variable | Purpose |
| --- | --- |
| `SUPABASE_URL` | Staging/production Supabase project URL (`https://<ref>.supabase.co`) |
| `SUPABASE_PUBLISHABLE_KEY` (or legacy `SUPABASE_ANON_KEY`) | Supabase publishable/anon key; `build-vercel.sh` rejects secret/service-role keys |
| `VERCEL_ENV`, `VERCEL_GIT_COMMIT_REF` | Build metadata used by `build-vercel.sh` |

**`media-storage` Edge Function secrets (server-side only, set with `supabase secrets set`):**

| Secret | Staging example / rule |
| --- | --- |
| `R2_ACCOUNT_ID` | Cloudflare account ID |
| `R2_ACCESS_KEY_ID` | Staging R2 token access key ID |
| `R2_SECRET_ACCESS_KEY` | Staging R2 token secret |
| `R2_BUCKET_NAME` | Dedicated staging bucket name (for example `infernal-media-staging`), **not** `infernal-media` |
| `R2_ENDPOINT` | `https://<account-id>.r2.cloudflarestorage.com` (must be `https://`) |
| `R2_PUBLIC_BASE_URL` | Leave unset/empty to keep the bucket private |

Never commit secrets, put them in Vercel public variables, or paste them into
logs/test output. `.env.example` contains placeholders only.

### 15.3 Isolated staging setup and exact deployment commands

Use a dedicated staging Supabase project (e.g. `infernal-web-preview`) and a
dedicated staging R2 bucket. Never reuse production credentials.

**1. Create staging R2 resources (Cloudflare dashboard/API, manual):**

- Create a private bucket, for example `infernal-media-staging` (no public
  `r2.dev` or custom domain).
- Create an R2 API token with **Object Read & Write** permission scoped **only**
  to that staging bucket (no account-wide admin, no other bucket). Record the
  access key ID and secret in a password manager.
- R2 CORS policy for the staging bucket — allow only the staging/preview origins,
  `PUT`/`GET`/`HEAD`, `Content-Type` in `AllowedHeaders`, expose `ETag`:

```json
[
  {
    "AllowedOrigins": [
      "http://localhost:3000",
      "https://<staging-vercel-preview-origin>"
    ],
    "AllowedMethods": ["PUT", "GET", "HEAD"],
    "AllowedHeaders": ["Content-Type"],
    "ExposeHeaders": ["ETag"],
    "MaxAgeSeconds": 3600
  }
]
```

Do not use `AllowedOrigins: ["*"]` and do not make the bucket public.

**2. Staging Supabase setup/deployment commands (run only against staging):**

```bash
# Link the staging project once (use a staging access token in the shell; never commit it)
npx --yes supabase@3.7.0 link --project-ref <staging-project-ref>

# Apply migrations 00-35 to staging (verify history first; CLI 3.7.0 defaults to
# local unless --remote is passed, and hosted commands require --yes non-interactively)
npx --yes supabase@3.7.0 migration list --remote
npx --yes supabase@3.7.0 db push --remote --dry-run
npx --yes supabase@3.7.0 db push --remote --yes

# Set separate staging Edge Function secrets on the linked project
npx --yes supabase@3.7.0 secrets set --yes \
  R2_ACCOUNT_ID="<staging-account-id>" \
  R2_ACCESS_KEY_ID="<staging-access-key-id>" \
  R2_SECRET_ACCESS_KEY="<staging-secret-access-key>" \
  R2_BUCKET_NAME="infernal-media-staging" \
  R2_ENDPOINT="https://<staging-account-id>.r2.cloudflarestorage.com"

# Deploy both functions with JWT verification enabled (do not use --no-verify-jwt)
npx --yes supabase@3.7.0 functions deploy media-storage --remote --yes
npx --yes supabase@3.7.0 functions deploy claim-shop-request --remote --yes
```

For local CLI stack verification, use `npm run test:supabase:local` (starts a
fresh local Supabase CLI stack, resets DB with all migrations and runs
`scripts/test_supabase_security.mjs`; it creates/removes
`supabase/functions/.env` if needed).

**3. Staging Flutter Web build / deployment commands:**

Vercel builds with the existing script; set staging variables
(`SUPABASE_URL` = staging project URL, `SUPABASE_PUBLISHABLE_KEY` = staging
publishable/anon key) for the staging/preview branch only. Local production-like
web build and direct-path checks:

```bash
VERCEL_ENV=preview VERCEL_GIT_COMMIT_REF=nightly \
SUPABASE_URL="https://<staging-project-ref>.supabase.co" \
SUPABASE_PUBLISHABLE_KEY="<staging-publishable-or-anon-key>" \
bash build-vercel.sh
node scripts/test_direct_paths.mjs
```

No staging or production deployment was run in Phase 4.

**4. Local integration stack (reproducible isolated checks):**

```bash
export DATABASE_URL=postgres://postgres:postgres@127.0.0.1:55432/infernal_test
# Postgres 17.12 container on 127.0.0.1:55432; PostgREST 16.8 on 3001
# (`db-max-rows=2`, JWT secret, local pgrst_authenticator role) behind a
# `/rest/v1` strip proxy on 3003; versitygw 1.12.0 on 127.0.0.1:59000 with
# `--allow-any-region` and private bucket `infernal-media`.
deno run --node-modules-dir=auto --allow-net --allow-env --allow-read scripts/media-integration/apply_migrations.ts
deno run --node-modules-dir=auto --allow-net --allow-env --allow-read scripts/media-integration/sql_suite.ts
export SUPABASE_URL=http://127.0.0.1:3003
export SUPABASE_SERVICE_ROLE_KEY="<local test service-role JWT>"
export S3_ENDPOINT=http://127.0.0.1:59000 S3_BUCKET=infernal-media
export S3_ACCESS_KEY_ID=test-access-key S3_SECRET_ACCESS_KEY=test-secret-key
deno run --node-modules-dir=auto --allow-net --allow-env --allow-read scripts/media-integration/edge_suite.ts
```

See `scripts/media-integration/README.md`. The scripts refuse non-local hosts.

### 15.4 Live staging verification checklist (not yet executed)

**R2 integration (staging bucket only):**

1. Upload a real WebP image and its thumbnail through the app/Edge Function.
2. Confirm both objects exist in R2 under the organization-scoped final keys
   (`shops/<org>/<category>/<media-id>/{original,thumbnail}.webp`).
3. Verify actual R2 object sizes equal PostgreSQL `media_objects` and
   `organization_storage_usage.storage_used_bytes` (plus thumbnail bytes).
4. Generate a signed download URL, download and inspect both variants.
5. Verify signed URL expiry (403 after TTL) and tampered/unsigned URL rejection.
6. Delete the media; confirm R2 objects are removed and usage released.
7. Verify upload retry/idempotency (replay same idempotency key and finalize;
   no duplicate rows or double reservation).
8. Test CORS preflight from the actual staging Flutter Web origin
   (`OPTIONS` + `PUT`/`GET`/`HEAD` with `Content-Type`); confirm the private
   bucket rejects unsigned requests and no public access exists.

**Supabase integration (staging project):**

- Authentication/JWT verification through the deployed Edge Function gateway
  (unauthenticated → 401; shop user allowed; platform admin allowed).
- Organization membership, RLS, quota enforcement (reservation lifecycle,
  finalization, deletion, reconciliation), and Platform Admin permissions.
- Confirm an ordinary shop admin cannot change its quota, run reconcile/clean
  orphaned objects, call `platform_storage_aggregates`, or read another shop's
  metadata/media (403/42501, RLS-filtered rows).

**Shop Details R2 tracker scenarios (using real staging uploads; compare with
R2 listings and PostgreSQL records):**

- **A — Empty shop:** zero finalized usage, correct 5 GiB quota, no fabricated
  object counts, no false reconciliation success.
- **B — Normal uploads:** upload portfolio and artist images; usage increases
  accurately, category breakdown and thumbnail accounting are correct.
- **C — Pending upload:** interrupt an upload; reservation is shown separately,
  finalized usage does not increase, retry works.
- **D — Deletion:** delete an uploaded image; R2 object deletion succeeds,
  database usage decreases, dashboard reflects it (and cached thumbnail is
  gone).
- **E — Reconciliation discrepancy:** create a controlled discrepancy in
  staging (for example out-of-band object/size change); dashboard identifies
  it, finalized media is not auto-deleted, results are accurate.
- **F — Quota warnings:** use a staging-only quota to test 80% warning, 90%
  critical, 100% full and upload rejection; restore the staging quota after.

**Multi-tenant live verification (staging only):**

- Create a second test organization and temporarily set staging
  `max_active_shops = 2` via the audited platform RPC; restore afterwards.
  Never change the production one-shop limit.
- Verify both shops have independent accounting/quotas; Shop A cannot access
  Shop B photos and vice versa; Shop A cannot modify Shop B's quota;
  reconciliation is org-scoped; Platform Admin sees both shops and platform
  totals aggregate correctly.

### 15.5 Post-deployment smoke tests

Run the relevant staging/production checks after deployment: upload/download/
thumbnail/delete one small WebP as a shop artist; verify DB accounting and R2
HEAD sizes; check signed URL expiry and CORS preflight from the deployed web
origin; reload an offline-queued upload and confirm resume; verify gallery
pagination/category filter/replacement; confirm shop admin is denied Platform
Admin storage controls and cross-org access; run Platform Admin reconcile on a
staging shop and confirm `storageCheck`, objects inspected, total actual bytes,
missing/orphaned/size-mismatch counts and last successful reconciliation update;
confirm the Platform Dashboard R2 summary disclaimer and totals; confirm
unauthenticated Edge requests are rejected. Do not delete production orphans or
change production quotas during smoke tests.

### 15.6 Rollback procedure

1. Keep R2 objects and database rows: migrations 33–35 are additive; do not drop
   them while media data exists. Migration 35 only adds a read RPC used by the
   Phase 4 dashboard.
2. Redeploy the previous Vercel production deployment (rollback to the known-good
   build) and, if the new Edge Function caused the incident, redeploy the
   previous `media-storage` function version. Keep `verify_jwt = true` and valid
   secrets.
3. As an immediate incident control, a platform admin can disable uploads per
   shop (`platform_set_organization_uploads_disabled`) without deleting data.
4. Do not delete production media or R2 objects as part of rollback without
   separate authorization. If a bad migration must be reverted, do it only with
   a reviewed forward migration and database backup; never drop tables holding
   media metadata.
5. After rollback, verify shop upload/status endpoints, Platform Admin login and
   storage accounting; record the incident and follow up with a fix on `nightly`.

### 15.7 Credential rotation

- **R2 API token:** create a new token scoped only to the bucket with Object Read
  & Write, update `R2_ACCESS_KEY_ID`/`R2_SECRET_ACCESS_KEY` with
  `npx --yes supabase@3.7.0 secrets set ...` on the target project, redeploy or
  wait for Edge Function secret reload, verify an upload/download/reconcile, then
  revoke the old token. Never rotate production credentials during Phase 4 or
  without authorization; use separate staging tokens.
- **Supabase keys/services:** rotate publishable/anon/service-role/staging
  access tokens through the Supabase dashboard and update Vercel env vars/secrets
  and CI; service-role keys must never be shipped to Flutter or Vercel public
  variables (`build-vercel.sh` rejects them).
- **Platform SMTP/alert secrets:** rotate via `supabase secrets set`; never log
  or commit values.
- After any rotation, re-run smoke checks and confirm old credentials fail.

### 15.8 Backup and recovery

- **PostgreSQL/Supabase:** keep automated backups/PITR enabled in Supabase,
  record schema/migration versions (00–35), and test a restore into a
  non-production project before relying on it. Record `platform_settings`,
  `organization_storage_usage`, `storage_providers` and organization IDs before
  risky changes.
- **R2:** maintain an object inventory/backup strategy appropriate to the plan
  (Cloudflare does not provide automatic bucket backups for you). Media binaries
  live in R2; `media_objects` holds metadata and accounting. On restore, keep R2
  objects intact, reconcile DB usage from `media_objects` and active sessions,
  then run `admin-reconcile` without orphan cleanup first to compare missing/
  orphaned/size mismatch objects; only clean or repair with explicit approval.
- **Secrets/config:** store recovery copies of R2 tokens, Supabase project keys
  and Vercel env configuration in an approved secret manager; never commit them.

### 15.9 Troubleshooting

| Symptom | Likely cause / action |
| --- | --- |
| `503 provider_unavailable` on upload | `R2_*` secrets missing/misnamed or `R2_ENDPOINT` not `https://`; check `supabase secrets list` (names only) and function logs, set secrets, retry. |
| R2 upload 403/CORS error in browser | Bucket CORS missing the exact staging/production origin or `Content-Type` header, or presigned URL expired; check CORS JSON, clock skew and 300 s TTL. Never widen to `*`. |
| Download 403 | Signed URL expired (300 s), tampered, or wrong key; request a fresh URL. Unsigned access to a private bucket is expected to fail. |
| `storage_list_incomplete` / reconcile `storageCheck: list_failed` | R2 listing truncated without continuation token/page cap or credentials unusable; DB usage still repaired, object comparison skipped (`Not checked`/`Not available`); fix provider/credentials and rerun reconcile. |
| Reconcile reports orphans/missing/size mismatches | Orphans: unreferenced objects (grace 24 h, confirm before cleanup). Missing: DB row without R2 object. Size mismatch: stored bytes differ from recorded; do not auto-delete — investigate and repair with approval. |
| Upload rejected `quota_exceeded` / `uploads_disabled` | Shop at quota (80/90/100 warnings) or admin disabled uploads; check usage row and quota, raise quota only via platform-admin RPC/staging test, or re-enable uploads. |
| Cancel leaves a failure / `already_completed` | Finalize already committed before abort; current app finalizes then deletes the media on cancel; verify no orphan in reconcile. |
| Dashboard aggregate error / `42501 platform admin only` | Migration 35 not applied on target or caller is not a platform admin; apply migration 35 and verify role/RLS. |
| Shop Details shows OVERDUE/Never | No successful `reconcile_completed` (`storage_check = 'ok'`) in the latest 30 audit rows or older than 7 days; run reconcile and inspect audit logs. |
| Vercel build fails on Supabase config | Missing `SUPABASE_URL` or `SUPABASE_PUBLISHABLE_KEY`; or a secret/service-role key was supplied (script rejects it). |
| Local integration `storage_list_failed (400)` | versitygw signing-region mismatch: use `--allow-any-region` (provider signs R2 `auto` region). |

### 15.10 Staging-tested vs not yet tested

| Area | Local automated / isolated evidence | Live staging evidence |
| --- | --- | --- |
| Flutter UI/models, upload queue, IndexedDB, web build/routing | PASS (232 tests, 4 Chrome, build + 24 direct paths) | Not yet (Vercel integration 403 invalidToken) |
| Edge action logic, SigV4, validation | PASS (59 Deno tests + `deno check`) | Not yet (hosted Edge deploy/JWT gateway) |
| PostgreSQL schema/RLS/quota/RPC migrations 00–35 | PASS (25 migrations, 84 SQL checks) | Not yet (hosted staging project) |
| Real handler + PostgREST + S3-compatible storage | PASS (67 Edge checks on local versitygw, db-max-rows=2) | Not yet (Cloudflare R2 staging) |
| Supabase security regression incl. session RLS/aggregate RPC | PASS (386 checks on local Supabase CLI stack) | Not yet (hosted staging) |
| R2 token scope, CORS, privacy, expiry, real object sizes | Local SigV4/versitygw checks only | Not yet — requires staging bucket/token/origin |
| Shop Details tracker scenarios A–F | Widget/model/unit + local integration checks | Not yet — requires staging uploads |
| Two-shop live multi-tenant test | SQL/Edge/local security cross-org checks | Not yet — requires second staging shop |

**Phase 4 verdict: CONDITIONAL GO** — the code and automated verification are
ready for staging deployment review, but production readiness is conditional on
completing and recording the live staging evidence in §15.4. Do not promote or
deploy to production until those conditions are met and explicit authorization
is given.

## 16. Phase 5: staging inspection and release gate (2026-12-24)

Phase 5 tried to execute the live staging runbook in §15. No hosted changes
were authorized, and the staging resources needed for the run are missing.
This section records the exact inspection evidence, the fresh local checks and
the release gate result. All hosted inspection was read-only; production was
not changed or used.

### 16.1 Git worktree verification

- Branch: `nightly`; HEAD `fac79dc5c24d63c145674536d7549bf579c84d2b`
  (`Merge pull request #169 from jakej985-rgb/feat/system-status-app-version`),
  equal to `origin/nightly`.
- Remote tips: `origin/rc` `784998470ae17a581b5cd13801d3c454260586e0` and
  `origin/main` `3abd3c6254a995fc341bd593d69e990d347ce19c`; both untouched.
- Worktree: 69 changed/untracked paths (15 modified tracked files and 54
  untracked files), containing all Phase 1–4 work plus this Phase 5 doc
  update; no stashes. `git diff --check` exit 0 for tracked changes;
  `docs/media-storage.md` is untracked and was checked separately for trailing
  whitespace. See §2 for the file inventory.
- No commits, pushes, merges, promotion PRs or deployments were made.

### 16.2 Staging infrastructure inspection (read-only)

Inspection used the connected integration accounts read-only:
`CLOUDFLARE_LIST_ACCOUNTS`, `CLOUDFLARE_LIST_R2_BUCKETS`,
`CLOUDFLARE_GET_R2_BUCKET`, `CLOUDFLARE_GET_R2_MANAGED_DOMAIN`,
`CLOUDFLARE_LIST_R2_OBJECTS` and `CLOUDFLARE_LIST_USER_API_TOKENS`;
`SUPABASE_LIST_ALL_PROJECTS`, `SUPABASE_GET_PROJECT`,
`SUPABASE_LIST_PROJECT_SECRETS`, `SUPABASE_LIST_MIGRATION_HISTORY`,
`SUPABASE_LIST_FUNCTIONS`, `SUPABASE_GET_FUNCTION`,
`SUPABASE_GET_FUNCTION_BODY`, `SUPABASE_LIST_TABLES` and
`SUPABASE_RUN_READ_ONLY_QUERY`; and `VERCEL_GET_AUTH_USER`, `VERCEL_GET_TEAMS`,
`VERCEL_GET_PROJECTS`.

| Resource | Observation | Status |
| --- | --- | --- |
| Cloudflare account `ed2576400ca84224f92d2ef3fbea5a19` | 1 bucket `infernal-media` (production; created 2026-12-24, ENAM/Standard); 0 objects; managed `r2.dev` domain disabled (public access through a custom domain was not tested; no custom-domain call exists). No staging bucket. `CLOUDFLARE_LIST_USER_API_TOKENS` returned 2 active user API tokens; neither has R2 Object Read & Write or a staging-bucket scope (one has account-wide Workers R2 Storage Read only). That tool lists user API tokens, not R2 S3 access key pairs; no staging R2 credentials exist in the workspace or preview secrets. | Staging R2 absent |
| Supabase `infernal-web-preview` (`lciosyezfsmbyyxhbonn`) | `ACTIVE_HEALTHY`, Postgres 17.12.0.010. 13 active Edge Functions; no `media-storage`; `claim-shop-request` is version 1 (old body without the active-shop limit pre-check). Secrets: default `SUPABASE_*` names only; no `R2_*` values. | Media storage not deployed |
| Hosted preview database | 10 public tables (base app + crash reports): `appointments`, `clients`, `communications`, `crash_alert_state`, `crash_reports`, `integration_secrets`, `organizations`, `requests`, `settings`, `users`. No `platform_settings`, `storage_providers`, `organization_storage_usage`, `media_objects`, `media_upload_sessions`, `storage_audit_logs`, and no `platform_storage_aggregates`; 0 organizations. | Not migrated |
| Supabase production `Ink N Steel` (`nmrnbwnyivxktbjukspu`) | Not used, not modified. | Out of scope |
| Vercel (`vercel_besin-excise`) | `GET_AUTH_USER`, `GET_TEAMS` and `GET_PROJECTS` all fail with `403` `Not authorized` / `invalidToken: true`. | Preview unavailable |
| Staging accounts and origins | No staging test users/orgs exist (0 organizations); no Vercel Preview origin can be confirmed. | Missing |

### 16.3 Migration status and drift

- Repository: 25 migration files (`00_base_schema.sql`, `12`–`35`), including
  the three media migrations (`33_media_storage.sql`,
  `34_media_storage_platform_admin.sql`, `35_media_storage_aggregates.sql`).
- Hosted preview migration history (`SUPABASE_LIST_MIGRATION_HISTORY`, read
  only): `00`, `12`–`20`, `20261223182753 enable_realtime_tables`, `21`, `22`,
  `23`. There are no migration version rows for `24`–`35`, so those migrations
  are not applied; `enable_realtime_tables` exists only under the timestamped
  version above.
- Drift: the repository has
  `supabase/migrations/29_enable_realtime_tables.sql`, but hosted history
  records `enable_realtime_tables` under version `20261223182753` (listed
  between 20 and 21). Reconcile this row with a reviewed migration-history
  procedure before any `db push`, so migration 29 is not applied or recorded
  twice. Do not edit hosted migration history without review. Phase 5A verified
  the stored statement and its effects against repository migration 29; see
  §17.4 for the classification, safe reconciliation sequence and verification.
- Because migration 33 is not applied, `platform_settings`, the five storage
  tables, the quota RPCs, `platform_storage_aggregates` and media RLS do not
  exist on preview.
- No hosted dry run (`db push --remote --dry-run`) was executed: it needs
  authorization, a decision on the history drift and staging Supabase access.

### 16.4 Exact actions required to open the release gate

All items below are **not executed** and need explicit authorization plus the
missing access listed in §16.2. Production is excluded. Items 1–2 (Cloudflare
R2 and Supabase preview deployment) are superseded by §17.3–§17.5; **§17 is
the single canonical runbook**. The old Phase 5 commands above must not be run
(they lack `--include-all` and the mirror step, and they wrongly expect
`claim-shop-request` `verify_jwt = true`). Item 3 is expanded in §17.7.

3. **Vercel Preview:** replace the invalid integration token or reconnect the
   Vercel integration; deploy a Preview from `nightly` with staging
   `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` only. Never put service-role
   or R2 secrets in Vercel.
4. **Live tests (staging only):**
   - R2 lifecycle against `infernal-media-staging`: reserve, signed PUT,
     original + thumbnail upload, HEAD size/type/ETag, finalize, DB accounting,
     signed GET download (original + thumbnail), expiry, delete, accounting
     after delete, replay/idempotency, and CORS preflight from the confirmed
     staging origin (§15.4).
   - R2 failure cases: invalid signature, expired upload URL, expired download
     URL, tampered request, wrong content type, missing HEAD ETag, incorrect
     object size, interrupted upload, HTTP 429, R2 unavailable, incomplete R2
     listing (must fail closed), repeated finalize, cancel after a lost
     finalize response, and replacement upload failure.
   - Hosted Supabase JWT/RLS/Edge checks, including
     `scripts/test_supabase_security.mjs` pointed only at staging; confirm
     platform-admin-only RPCs reject shop admins and artists, and
     unauthenticated Edge requests return 401.
   - Shop Details scenarios A–F with real staging uploads (§15.4) and Platform
     Dashboard totals compared with Shop Details (documenting counting
     differences).
   - Two-organization isolation: cross-organization download, delete,
     finalize, abort, replacement, listing and upload-session reuse; platform
     totals; then restore `max_active_shops`.
   - Vercel Preview login, direct routes, Shop Details, storage dashboard,
     upload/download through browser CORS, refresh and error handling; and
     performance measurements (§10).
   Record actual requests, responses, query counts, timings, before/after
   accounting and migration/function versions. Restore temporary staging
   settings (quota, `max_active_shops`, uploads-disabled) afterwards.

### 16.5 Evidence classification

| Evidence category | What was verified | Result |
| --- | --- | --- |
| Locally verified | Phase 5 re-ran `flutter analyze` (No issues found, exit 0), full `flutter test` (232 passed, exit 0), Chrome IndexedDB test (4 passed, exit 0), media-storage Deno tests (59 passed, exit 0), alerts Deno tests (17 passed, exit 0), `deno check --no-lock` (exit 0), `node --check scripts/test_supabase_security.mjs` (exit 0), `npm run test:auth-redirects` (exit 0), local web build via `build-vercel.sh` with example preview env (built `build/web`, exit 0; not deployed), `node scripts/test_direct_paths.mjs` (24 passed, exit 0) and `git diff --check` (exit 0). Phase 4 on the unchanged tree, not re-run in Phase 5: local Supabase CLI security stack, 386 checks passed. | PASS |
| Local S3-compatible integration verified | Phase 4 isolated stack on the unchanged tree: 25 migrations applied, 84 SQL/RLS/quota checks, 67 Edge + PostgREST + versitygw checks (PostgREST `db-max-rows=2`). Not re-run in Phase 5. | PASS (not live R2) |
| Hosted Supabase verified | Read-only inspection only: preview project active/healthy; migration history through 23; 13 functions; no `media-storage`; stale `claim-shop-request` v1; no `R2_*` secrets; 10 base/crash tables; no media tables/RPC; 0 organizations. | Inspection only; media-storage hosted verification NOT DONE |
| Actual Cloudflare R2 verified | Read-only production bucket metadata only (empty; managed `r2.dev` domain disabled, public access through a custom domain not tested); no staging bucket/token/CORS; no object PUT/GET/HEAD/delete/list or signed-URL tests. | NOT VERIFIED |
| Vercel Preview verified | Vercel API returns `403 invalidToken`; no preview was inspected or deployed. Local build/direct-path checks are not a Vercel Preview deployment. | NOT VERIFIED |
| Not verified | R2 lifecycle/failure cases/CORS/privacy/expiry, hosted Edge JWT gateway and deployment, hosted RLS through real JWT claims, Shop Details A–F live, live two-shop isolation, hosted performance timings, Vercel Preview. | OPEN |

**Shop Details scenarios A–F (live):** A (empty shop) — NOT EXECUTED live;
B (normal uploads) — NOT EXECUTED live; C (pending upload) — NOT EXECUTED
live; D (deletion) — NOT EXECUTED live; E (reconciliation discrepancy) — NOT
EXECUTED live; F (quota warnings) — NOT EXECUTED live. All six need the
staging upload path; local widget/model and isolated integration coverage
exists from Phase 4, but it is not live staging evidence.

### 16.6 Performance and operational readiness

- No hosted timings could be measured without staging: aggregate RPC duration,
  dashboard query latency, R2 listing/reconcile duration, and upload/download
  latency are unmeasured on hosted infrastructure.
- Query shape from code/docs: a Shop Details load issues 4 parallel PostgreSQL
  reads (usage row, `platform_storage_aggregates`, active sessions, 30 audit
  rows) and makes no R2 call; the Storage snapshot issues 7 queries;
  reconciliation is manual and is not triggered on dashboard load.
  `platform_storage_aggregates` is a `GROUP BY` scan, not a materialized
  rollup.
- Operational procedures for R2 outages, upload failures, incorrect
  accounting, quota exhaustion, missing/orphan objects and unauthorized access
  remain in §10 and §15.6–§15.9. No scheduler, automatic destructive cleanup
  or external alerting was added.

### 16.7 Release gate

| # | Gate criterion (§12) | Result | Evidence |
| --- | --- | --- | --- |
| 1 | Actual R2 lifecycle tests pass | FAIL (not executed) | No staging bucket/token/CORS (§16.2) |
| 2 | Hosted Supabase and Edge Function verification passes | FAIL (not executed) | Preview lacks migrations 24–35, R2 secrets, `media-storage`, updated `claim-shop-request` and test orgs (§16.2–§16.3) |
| 3 | Shop Details scenarios A–F pass | NOT EXECUTED | Requires staging uploads; local widget/model coverage only |
| 4 | Two-organization isolation passes live | NOT EXECUTED | Requires a second staging shop; local SQL/Edge cross-org checks pass |
| 5 | Vercel Preview passes or accepted exception documented | FAIL | `403 invalidToken`; no accepted exception documented |
| 6 | Security checks pass | PARTIAL | Local SQL/Edge/local Supabase security checks pass; hosted live checks not run |
| 7 | No unresolved Critical or High security findings | PASS (code) | Phase 4 fixes intact; no new code security finding |
| 8 | Documentation and rollback plan complete | PASS | §11, §15 and this section |

**Phase 5 verdict: NO-GO for promotion.** The release gate is not satisfied,
so do not promote `nightly → rc`. This is a staging evidence and access
blocker, not a regression in the Phase 1–4 code: the unchanged tree passes all
fresh local checks. No commits, pushes, merges, promotion PRs or deployments
occurred; no production resources were changed.

### 16.8 Outstanding issues (classified)

| Severity | Issue | Release impact |
| --- | --- | --- |
| Critical | No staging R2 bucket, no staging-bucket R2 Object Read & Write token, and no staging bucket CORS. | Gate 1 cannot run; R2 lifecycle, CORS, privacy and expiry are unverified. |
| Critical | Preview project has no migration version rows for 24–35, no media tables/RPC, no `R2_*` secrets, no `media-storage` function, stale `claim-shop-request` v1 and zero organizations/test accounts. | Gates 2, 3 and 4 cannot run; hosted Supabase/Edge, Shop Details and multi-tenant behavior are unverified. |
| Critical | Vercel integration returns `403 invalidToken`; no accepted exception is documented. | Gate 5 fails; Preview cannot be deployed or checked. |
| High | Migration history drift: `enable_realtime_tables` is recorded as `20261223182753` while the repo file is `29_enable_realtime_tables.sql`. | Reconcile before `db push`; otherwise migration 29 may be applied or recorded twice. |
| Medium | No hosted performance measurements (aggregate RPC, dashboard queries, R2 listing/reconcile, upload/download latency). | Performance readiness is unproven on staging. |
| Medium | Manual reconciliation only; no scheduler and no external alerting; 7-day OVERDUE is UI-only. | Operational readiness depends on manual admin action; documented in §10 and §12. |
| Medium | Residual staging PUT URL risk: a still-valid 300 s URL can re-PUT a large staging object until reconcile/lifecycle cleanup. | Mitigated by staging cleanup/reconcile; consider an R2 lifecycle rule or POST-policy uploads (§7). |
| Low | Client/appointment uploads still require typing the entity ID; image validation is structural (WebP container/size, no full decode or malware scan). | Existing documented Phase 4 limitations, not regressions. |
| Informational | Production bucket `infernal-media` is empty with managed `r2.dev` disabled; only read-only metadata was inspected and nothing was modified. | No production impact. |
| Informational | Preview project is `ACTIVE_HEALTHY`; Phase 4 code fixes are intact and all fresh local checks pass (exit 0). | Code baseline is ready for staging execution. |

### 16.9 Promotion statement

No commits, pushes, merges, promotion PRs or production deployments occurred
in Phase 5. Work remains uncommitted on `nightly` at
`fac79dc5c24d63c145674536d7549bf579c84d2b`. Do not promote `nightly → rc` until
the gate items above pass on staging and explicit authorization is given.

## 17. Phase 5A: staging infrastructure provisioning and readiness (2026-12-24)

Phase 5A is a read-only inspection and local preparation phase. It resolved
nothing on hosted infrastructure by itself. It verified the blockers, analyzed
the migration-history discrepancy, prepared exact provisioning plans and test
data, re-ran local readiness checks, and stopped before any hosted mutation.

**Phase 5A verdict: READY FOR AUTHORIZED PROVISIONING.** A verified staging
provisioning plan exists. Staging is not provisioned and Phase 5B live testing
has not started. The Phase 5 release gate (§16.7) stays **NO-GO** until staging
is provisioned and Phase 5B evidence passes. No hosted mutation, deployment,
commit, push, merge or promotion PR was made. No production resource was used
or changed. Each hosted operation needs separate explicit authorization
(§17.10). The later authorized execution of A1–A4 is recorded in §17.12.

### 17.1 Git state

- Branch: `nightly`. HEAD: `fac79dc5c24d63c145674536d7549bf579c84d2b`
  (`Merge pull request #169 from jakej985-rgb/feat/system-status-app-version`),
  equal to `origin/nightly`. The working tree is not ahead/behind.
- Remote tips: `origin/rc` `784998470ae17a581b5cd13801d3c454260586e0` and
  `origin/main` `3abd3c6254a995fc341bd593d69e990d347ce19c`; both untouched.
- Worktree: 69 changed/untracked paths (15 modified tracked files and 54
  untracked files), containing all Phase 1–4 work plus the Phase 5/5A doc
  updates. No stashes. No unexpected changes. `git diff --check` exit 0 for
  tracked changes; this untracked doc has no trailing whitespace. After the
  A4 mirror file, the count is 70 paths (see §17.12).
- No commit, push, merge, promotion PR, branch protection change or CI/release
  automation change was made. No hosted deployment was made.
- Supabase CLI/project state: `supabase/.temp/project-ref` does not exist and
  the read-only `projects list` shows both preview and production as
  `linked=false`. Every remote command in this section pins
  `--remote=lciosyezfsmbyyxhbonn` so it cannot fall back to production.
- Supabase CLI 3.7.0 is authenticated to the management API (read-only
  `projects list` returned exit 0). Write scopes were not tested. No token value
  was read or printed.

### 17.2 Re-verified infrastructure (read-only)

This is the pre-execution inspection snapshot from Phase 5A analysis (before
A1–A4). Current staging state after A1–A4 is in §17.12. All hosted inspection
in this phase was read-only. Production resources were not touched and their
data was not read.

| Resource | Read-only observation (2026-12-24) |
| --- | --- |
| Cloudflare account `ed2576400ca84224f92d2ef3fbea5a19` | 1 bucket only: production `infernal-media` (created 2026-12-24T16:27:49Z, ENAM/Standard, 0 objects, managed `r2.dev` domain disabled; custom-domain public access not tested). No staging bucket. 2 active user API tokens, neither R2 Object Read & Write or staging-bucket scoped (one has account-wide Workers R2 Storage Read only). Connected tools now include bucket creation and general API token creation, but **no** R2 S3 access-key tool and **no** bucket CORS tool. |
| Supabase preview `infernal-web-preview` (`lciosyezfsmbyyxhbonn`) | `ACTIVE_HEALTHY`, Postgres 17.12.0.010. 13 active Edge Functions; no `media-storage`; `claim-shop-request` version 1 has the old body (no `max_active_shops` check) and `verify_jwt=false` by config. Secrets list has default `SUPABASE_*` names only; no `R2_*`. |
| Preview schema | 10 public tables (`appointments`, `clients`, `communications`, `crash_alert_state`, `crash_reports`, `integration_secrets`, `organizations`, `requests`, `settings`, `users`); 11 public functions (through migration 23); 4 triggers; 23 policies; 14 indexes. No media tables, no `platform_email_*` tables, no `platform_settings`, no `platform_storage_aggregates`. |
| Preview migration history | `00`, `12`–`20`, `20261223182753 enable_realtime_tables`, `21`, `22`, `23` (14 rows). No version rows for `24`–`35`. |
| Preview data | 1 auth user and 1 profile (`role=su`, `org_id NULL`, not deleted), 0 organizations, 1 approved request. No staging organizations or test accounts. |
| Supabase production `Ink N Steel` (`nmrnbwnyivxktbjukspu`) | Out of scope; not used or modified. |
| Vercel integration `vercel_besin-excise` | `GET_AUTH_USER`, `GET_TEAMS` and `GET_PROJECTS` all return `403 invalidToken`. |
| Vercel CLI (read-only) | CLI 69.7.0 authenticated as `admininksteel-6223`, team `m3tal-creates` (Hobby). Project `infernal-web` (`prj_CPzxnhtff8rSvBYPoj8ZZBk1NtaR`) is linked to GitHub repo `jakej985-rgb/infernal-web`, production branch `main`, root `.`, build `./build-vercel.sh`, output `app/build/web`, Node 24.x. Recent Preview deployments are Ready. Preview env names: `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` only (values not read). Protection: Vercel Authentication Standard Protection; Password Protection off; Git fork protection on. |

Vercel deployment hosts observed: `https://infernal-<hash>-m3tal-creates.vercel.app`
and branch aliases `https://infernal-web-git-<branch>-m3tal-creates.vercel.app`.
The expected Nightly alias is
`https://infernal-web-git-nightly-m3tal-creates.vercel.app`; confirm it after the
first Nightly Preview deploy.

### 17.3 Cloudflare R2 staging specification and provisioning path

| Item | Staging specification |
| --- | --- |
| Account | `ed2576400ca84224f92d2ef3fbea5a19` (same account as production; staging bucket only) |
| Bucket | `infernal-media-staging` |
| Location / class | ENAM (match production); Standard |
| Access | Private. No `r2.dev` managed domain, no public custom domain, no wildcard CORS. |
| Credentials | Dedicated staging R2 API token with Object Read & Write, scoped to specific bucket `infernal-media-staging` only. No access to `infernal-media`. |
| Endpoint | `https://ed2576400ca84224f92d2ef3fbea5a19.r2.cloudflarestorage.com` |
| CORS origins | Confirmed Nightly Preview origin plus `http://localhost:3000` only. No wildcard. |
| CORS methods/headers | Methods `PUT`, `GET`, `HEAD`; request header `Content-Type`; exposed response header `ETag`. |

**Tool capability limit:** the connected Cloudflare tools can create the bucket
(`CLOUDFLARE_CREATE_R2_BUCKET`) and create general account/user API tokens, but
they have no R2 S3 access-key creation tool and no bucket CORS tool. A general
Cloudflare API token is not assumed to be an R2 S3 access-key pair. Create the
R2 token and CORS through the Cloudflare dashboard (or an approved API path)
and never paste the Access Key ID or Secret Access Key into chat, docs or Git.

Manual dashboard steps (A1 bucket creation is complete; A2 and A3 are not):

1. **Completed in A1 on 2026-12-24T23:21:56Z:** created private bucket
   `infernal-media-staging` in ENAM/Standard; managed `r2.dev` domain disabled;
   0 objects. Do not create it again.
2. **R2 Object Storage** → **Overview** → **Manage API Tokens** → **Create
   Account API token** (account-owned). Name it e.g.
   `infernal-staging-media-storage`; Permissions: **Object Read & Write**;
   Apply to specific buckets only: `infernal-media-staging` only. Create it
   and copy the Access Key ID and Secret Access Key once into the approved
   secret manager. Do not open or grant access to `infernal-media`.
3. Nightly Preview origin is confirmed as
   `https://infernal-web-git-nightly-m3tal-creates.vercel.app` (latest Ready
   Nightly Preview, commit `fac79dc`): bucket `infernal-media-staging` →
   **Settings** → **CORS Policy** → add the policy below. Do not edit
   production bucket CORS.

```json
[
  {
    "AllowedOrigins": [
      "https://infernal-web-git-nightly-m3tal-creates.vercel.app",
      "https://infernal-web-git-rc-m3tal-creates.vercel.app",
      "http://localhost:3000"
    ],
    "AllowedMethods": ["PUT", "GET", "HEAD"],
    "AllowedHeaders": ["Content-Type"],
    "ExposeHeaders": ["ETag"],
    "MaxAgeSeconds": 3600
  }
]
```

The exact Nightly alias is confirmed. Add an exact deployment host only if it
is used; do not use wildcards. An unsigned preflight probe to the staging
bucket on 2026-12-24 returned HTTP 403 `CORS not configured for this bucket`,
so CORS is still missing. Phase 5B must verify: unsigned GET returns 403; token
cannot access `infernal-media`; preflight from the exact staging origin passes;
a non-allowed origin fails.

Rollback: revoke the staging R2 API token, remove the CORS policy, then delete
the empty `infernal-media-staging` bucket. These actions affect staging only.

### 17.4 Migration-history discrepancy analysis and reconciliation plan

**Repository inventory:** 25 migration files before A4 (`00_base_schema.sql`
and `12`–`35`); 26 after adding the mirror (§17.12). Migrations `24`–`35` have
no version rows on the preview project.
Hosted history has 14 rows: `00`, `12`–`20`, `20261223182753
enable_realtime_tables`, `21`, `22`, `23`.

**What the timestamped row contains:** `supabase_migrations.schema_migrations`
row `20261223182753` has `name=enable_realtime_tables`, `created_by` the
project owner, 1 statement. That DO block matches repository migration
`29_enable_realtime_tables.sql` (11 table names; each table is added to
`supabase_realtime` only when it exists). This is a **previously applied
equivalent migration** with a **migration-history version/name inconsistency**,
not an unapplied change. It is not a simple rename: the repository has no
file with version `20261223182753`.

**Effect verification (hosted preview, read-only):** the publication
`supabase_realtime` exists and `pg_publication_tables` has the 7 tables that
exist from the 11-name list: `appointments`, `clients`, `communications`,
`organizations`, `requests`, `settings`, `users`. The other 4 names (`quotes`,
`integration_settings`, `inventory`, `documents`) do not exist on preview and
were correctly skipped. There is no schema drift from migration 29.
Migrations 24–32 effects are absent (for example
`platform_update_shop_user`, `guard_claimed_shop_request_update`,
`platform_email_settings`, `platform_shop_db_stats`), and 33–35 media objects
are absent. Migrations 24–35 are therefore genuinely pending.

**Why a blind `db push` is unsafe:** hosted history contains version
`20261223182753`, which has no local file, so CLI `db push` reports a missing
local migration. Add the mirror file for that version to align local and
remote history before any push. `migration repair --status applied 29` alone
does not fix the remote-only timestamped row. Marking the timestamped row
reverted (or deleting it) violates the no-history-deletion rule. Editing
`29_enable_realtime_tables.sql` violates the no-change-to-applied-files rule.
Use explicit staging targeting, a backup, `--skip-vault`, and a reviewed dry
run; `--include-all` is a conservative control. Do not apply anything hosted in
A4.

**Chosen safe sequence (A4 local mirror and validation complete; hosted steps
3–6 not executed):**

1. Confirm target is staging only: project ref
   `lciosyezfsmbyyxhbonn` (`infernal-web-preview`). Do not link, push or run
   SQL against `nmrnbwnyivxktbjukspu`. Take a pre-change backup/snapshot
   (`supabase db dump --remote=lciosyezfsmbyyxhbonn --file <temp path>` may
   prompt for the DB password; or use a Supabase dashboard backup). Keep the
   backup outside the repository and delete it after verification.
2. Preserve repository migration `29_enable_realtime_tables.sql` unchanged.
   Add the missing history representation under a new file
   `supabase/migrations/20261223182753_enable_realtime_tables.sql`. Preferred:
   run `npx --yes supabase@3.7.0 migration fetch --remote=lciosyezfsmbyyxhbonn --yes`,
   then check `git status`/`git diff` to confirm it added only that file and
   did not rewrite existing migration files. If fetch adds extra files or
   prompts, stop and inspect. Alternative: create that file with the exact
   statement read from `supabase_migrations.schema_migrations` for version
   `20261223182753` (do not paraphrase SQL) plus a short comment that it
   mirrors the hosted history row. Do not fabricate a migration entry in
   hosted history. Before any hosted push, verify locally: the migration set
   must now contain 26 files (25 original plus the mirror). Apply all 26 to
   the local Supabase stack (for example local `db reset` or the existing
   local stack script) and confirm both realtime copies parse and are
   idempotent. If an existing local check asserts 25 migrations, update that
   expectation in the same authorized change. Do not push hosted yet.
3. Link the staging project and list remote migrations with the commands in
   the §17.5 command block (local link metadata plus read-only list). Confirm
   the timestamped row now has a matching local file, while `24`–`35` are
   local-only.
4. Run the dry-run command in §17.5 (`db push` with `--include-all`,
   `--dry-run`, `--skip-vault`, and explicit staging `--remote=...`). Expected
   plan: apply `24`–`35` (12 files). Migration 29 re-runs its idempotent DO
   block and must leave the 7-table publication unchanged. If the dry run
   lists other files, stop and review.
5. After the dry run is reviewed, run the matching apply command in §17.5
   (`--include-all`, `--yes`, `--skip-vault`, explicit staging `--remote=...`).
   Do not use `--include-all` without the mirror file and reviewed dry run.
6. Verify actual effects (not just history rows): 26 remote history rows (the
   14 existing rows plus `24`–`35`) match 26 local migration files (25 original
   plus the mirror); the 6 media tables and RPCs in §17.5 exist; the publication
   still lists the 7 realtime tables; no production object changed. Record
   the command outputs and verification results.

**Alternative considered:** rename repository migration 29 to
`20261223182753_enable_realtime_tables.sql` with identical content. This gives
one file per hosted row and avoids re-running 29, but it modifies an
already-applied migration file, which the current rules prohibit without
explicit approval. Default plan keeps migration 29 and adds the mirror file.
**Rejected:** deleting/reverting the hosted `20261223182753` row, editing
migration 29, or applying migrations without a dry run.

**Rollback/recovery:** if the push fails, stop and record the error; do not
retry blindly. Migrations 24–35 are additive (except replaced function bodies
and policies). Restore the pre-change backup/snapshot if the database state is
unsafe, or fix forward with a reviewed migration and explicit approval. Never
drop tables that hold data. Do not delete migration history rows.

### 17.5 Supabase staging deployment plan

Target: preview project `infernal-web-preview`, ref
`lciosyezfsmbyyxhbonn`, URL `https://lciosyezfsmbyyxhbonn.supabase.co`.
Confirmed `ACTIVE_HEALTHY` on PostgreSQL 17.12.0.010. Existing Cloudflare
account/production bucket and production Supabase project
`nmrnbwnyivxktbjukspu` are excluded.

**Pending migrations and preview dependencies:**

| Migration | Objects / purpose | Preview dependency check |
| --- | --- | --- |
| `24_platform_admin_shop_users.sql` | Policy `platform_admins_select_shop_users` on `public.users` | `is_platform_admin` exists (through 23) |
| `25_platform_shop_db_stats.sql` | `public.platform_shop_db_stats(text)` | Base tables and helper functions exist |
| `26_platform_shop_user_actions.sql` | `platform_update_shop_user(uuid,text,boolean)`; `users_update_by_org_admin` policy | `users`, `auth.uid()`, admin helpers exist |
| `27_revoke_user_sessions.sql` | `revoke_user_sessions(uuid)` (deletes `auth.sessions` rows for target) | Supabase `auth.sessions` exists |
| `28_guard_claimed_shop_request.sql` | `guard_claimed_shop_request_update()` trigger `requests_guard_claimed_update` | `requests` table exists |
| `29_enable_realtime_tables.sql` | Idempotent DO block; adds existing tables to `supabase_realtime` | Already applied as `20261223182753`; re-run leaves the 7 tables published |
| `30_platform_shop_db_size.sql` | Replaced `platform_shop_db_stats(text)` | Same base schema |
| `31_platform_email_settings.sql` | `platform_email_settings`, `platform_email_secrets`, RLS/policies/grants | Needed to align full history; adds no secret values. These are non-media tables already in repo sequence |
| `32_platform_shop_db_stats_single_scan.sql` | Replaced `platform_shop_db_stats(text)` single-scan version | Same base schema |
| `33_media_storage.sql` | `platform_settings`, `storage_providers`, `organization_storage_usage`, `media_objects`, `media_upload_sessions`, `storage_audit_logs`; quota/media RPCs; RLS; trigger on new organizations; defaults `max_active_shops=1`, quota 5 GiB, provider `cloudflare_r2` | `organizations`, `users`, `is_platform_admin` exist; backfills storage rows for existing shops |
| `34_media_storage_platform_admin.sql` | `platform_set_storage_quota`, `platform_set_organization_uploads_disabled`, `platform_update_platform_settings` | Depends on 33 |
| `35_media_storage_aggregates.sql` | `platform_storage_aggregates(text)` | Depends on 33; platform-admin check |

All 24–35 files are additive or replace functions/policies; no destructive
table drops. `--skip-vault` is used on `db push` so no Vault secret is changed.

**Required secrets (preview project only; names and sources, no values):**

| Name | Staging value | Handling |
| --- | --- | --- |
| `R2_ACCOUNT_ID` | Cloudflare account ID `ed2576400ca84224f92d2ef3fbea5a19` | Non-secret ID; still set via secret file |
| `R2_ACCESS_KEY_ID` | Access Key ID from the new staging R2 token (scoped to `infernal-media-staging`) | Sensitive; never print/commit |
| `R2_SECRET_ACCESS_KEY` | Secret Access Key from the same staging R2 token | Sensitive; never print/commit |
| `R2_BUCKET_NAME` | `infernal-media-staging` | Must not be `infernal-media` |
| `R2_ENDPOINT` | `https://ed2576400ca84224f92d2ef3fbea5a19.r2.cloudflarestorage.com` | Must be `https://`; provider rejects otherwise |
| `R2_PUBLIC_BASE_URL` | Leave unset/empty | Bucket is private; no public base URL |

Existing `SUPABASE_*` secrets stay unchanged. Never set staging secrets on
production and never put service-role or R2 secrets in Vercel/Flutter.

**Exact deployment commands (Supabase CLI 3.7.0; execute only after
authorization; never run unqualified `--remote`):**

```bash
# Prerequisite: §17.4 steps 1-5 completed (mirror file added, dry run reviewed).
# Confirm staging target and linked state (read-only):
npx --yes supabase@3.7.0 projects list --output json
npx --yes supabase@3.7.0 link --project-ref lciosyezfsmbyyxhbonn --yes
npx --yes supabase@3.7.0 migration list --remote=lciosyezfsmbyyxhbonn

# Migrations 24-35 (dry run first, then apply):
npx --yes supabase@3.7.0 db push --remote=lciosyezfsmbyyxhbonn --include-all --dry-run --yes --skip-vault
npx --yes supabase@3.7.0 db push --remote=lciosyezfsmbyyxhbonn --include-all --yes --skip-vault

# R2 secrets: create a mode-600 temp file safely before editing ONLY the five R2_* lines.
# Fill values from the approved secret manager; do not paste them into shell history.
(umask 077; install -m 600 /dev/null /tmp/infernal-staging-secrets.env)
# edit /tmp/infernal-staging-secrets.env here (R2_ACCOUNT_ID, R2_ACCESS_KEY_ID,
# R2_SECRET_ACCESS_KEY, R2_BUCKET_NAME=infernal-media-staging, R2_ENDPOINT)
[ "$(stat -c '%a' /tmp/infernal-staging-secrets.env)" = "600" ] || { echo "unsafe permissions"; exit 1; }
npx --yes supabase@3.7.0 secrets set --remote=lciosyezfsmbyyxhbonn --env-file /tmp/infernal-staging-secrets.env --yes
rm -f /tmp/infernal-staging-secrets.env
npx --yes supabase@3.7.0 secrets list --remote=lciosyezfsmbyyxhbonn

# Edge Functions. Archive current claim-shop-request v1 source first (dashboard or
# read-only function-body call) for rollback. Do not pass --no-verify-jwt.
npx --yes supabase@3.7.0 functions deploy media-storage --remote=lciosyezfsmbyyxhbonn --yes
npx --yes supabase@3.7.0 functions deploy claim-shop-request --remote=lciosyezfsmbyyxhbonn --yes
npx --yes supabase@3.7.0 functions list --remote=lciosyezfsmbyyxhbonn
```

If the deploy host lacks Docker, add `--use-api` to the two `functions deploy`
commands (server-side bundle); verify JWT settings after deploy in either case.
`media-storage` has `verify_jwt = true` in `supabase/config.toml`;
`claim-shop-request` has `verify_jwt = false` by design (public invite claim
endpoint; validates input server-side). Verify deployed values, not only config.

**Post-deployment verification (read-only SQL/HTTP; Phase 5B owns live
tests):**

1. History and objects: 26 rows in `schema_migrations` match 26 local files;
   `pg_tables` shows all six media tables with `rowsecurity = true`; functions
   in `pg_proc` exist: `media_reserve_upload`, `media_finalize_upload`,
   `media_fail_upload`, `media_delete_record`, `media_reconcile_usage`,
   `media_expire_sessions`, `storage_warning_level`, `storage_config_has_secret_key`,
   `initialize_organization_storage`, `enforce_max_active_shops`, `platform_set_storage_quota`,
   `platform_set_organization_uploads_disabled`,
   `platform_update_platform_settings`, `platform_storage_aggregates`, plus
   `platform_shop_db_stats`, `platform_update_shop_user`,
   `revoke_user_sessions`, `guard_claimed_shop_request_update`.
2. `platform_settings` singleton: `max_active_shops = 1`,
   `initial_storage_quota_bytes = 5368709120`, `default_storage_provider =
   'cloudflare_r2'`. Publication `supabase_realtime` still has the same 7
   existing tables.
3. Functions list: `media-storage` ACTIVE with `verify_jwt = true` and new
   deployment version; `claim-shop-request` ACTIVE at version greater than 1
   with `verify_jwt = false`.
4. Secrets: `secrets list` shows the five new `R2_*` names and no
   `R2_PUBLIC_BASE_URL`; no values are printed.
5. HTTP checks: unauthenticated call to `media-storage` returns 401; shop admin
   calling admin reconcile returns 403 `platform_admin_only`; shop admin
   calling `platform_storage_aggregates` gets `42501`; platform admin gets
   aggregate data; org A cannot see org B rows. Full live tests run in Phase 5B
   only.

**Rollback/recovery:** before push take the backup from §17.4 step 1. If a
migration fails, stop, inspect, and restore or fix forward with explicit
approval; never drop tables with data or delete history rows. For function
rollback, redeploy the archived `claim-shop-request` v1 source and delete the
newly created `media-storage` function with
`npx --yes supabase@3.7.0 functions delete media-storage --remote=lciosyezfsmbyyxhbonn --yes`
only with authorization. To remove staging secrets:
`npx --yes supabase@3.7.0 secrets unset --remote=lciosyezfsmbyyxhbonn --yes R2_ACCOUNT_ID R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_BUCKET_NAME R2_ENDPOINT`.
Use the targeted five-name command; never use `secrets unset --all` for cleanup.

### 17.6 Staging organizations and test accounts plan

Do not create anything now. The preview project has 0 organizations, 1 auth
user and 1 profile (`role=su`, `org_id NULL`), and 1 approved request. Use only
dedicated staging identities and synthetic data. Do not use real customer
data, real customer emails, or production credentials. Leave the existing
preview `su` auth user and profile unchanged; do not reuse, demote or delete it
for staging tests.

| Identity | `public.users.role` | `org_id` | Purpose / permissions |
| --- | --- | --- | --- |
| Staging platform admin | `su` | `NULL` | Platform admin RPCs: `platform_storage_aggregates`, quota/uploads/settings changes, shop-user actions, reconcile for any shop; read-only platform views including Shop Details |
| Shop admin A | `admin` | `staging-shop-a` | Own-shop media upload/download/delete/replace/list; cannot open Shop Details, call platform-only RPCs or access shop B |
| Shop admin B | `admin` | `staging-shop-b` | Same as A for shop B; proves two-shop isolation |
| Artist A | `artist` | `staging-shop-a` | Own-shop media operations allowed by app; cannot open Shop Details or perform user/settings/platform administration |
| Artist B (optional) | `artist` | `staging-shop-b` | Cross-shop read/write/delete denial checks |

Suggested staging-only emails use the reserved `.invalid` domain, for example
`staging-platform-admin@infernal-staging.invalid`,
`staging-shop-admin-a@infernal-staging.invalid`,
`staging-shop-admin-b@infernal-staging.invalid`, and
`staging-artist-a@infernal-staging.invalid`. Generate strong unique passwords
and store them only in the approved secret manager; never write them in this
repo, chat, logs or screenshots.

**Authentication and JWT claims:** each browser/API caller uses a normal
Supabase Auth session. The JWT needs a valid Supabase Auth access token with
`sub` = the auth user UUID and `role = authenticated` (plus normal `aud`,
`exp`, `iat`, `session_id`). No custom role claim is required: the Edge
Function and RLS policies resolve the user through `auth.uid()` into
`public.users` and check `role`, `org_id` and `is_platform_admin`. The
`service_role` key is server-side only and must never be in Flutter, Vercel
public env or test account clients. Do not forge or hand-edit JWTs.

**Creation sequence (after §17.10 authorizations, staging only):**

1. Apply migrations 24–35 first (migration 33 enforces `max_active_shops = 1`
   and initializes storage rows on organization insert).
2. Create dedicated staging auth users (for example with the Supabase Auth
   Admin API from a server-side script using the service-role key, or
   Dashboard **Authentication → Users → Add user**); set email confirmed for
   test accounts. Record auth UUIDs. Create a dedicated staging platform
   admin. Do not reuse, modify or delete the existing preview `su` auth
   user/profile.
3. Bootstrap the dedicated staging platform admin profile first with
   authorized server-side setup (never a client): insert its `public.users`
   row with `role=su`, `org_id NULL`, matching its auth UUID. A client cannot
   call platform RPCs before this profile exists. Sign in as this staging
   platform admin and confirm platform RPC access.
4. As the staging platform admin, call `platform_update_platform_settings` to
   set `max_active_shops = 2` temporarily. Create organizations
   `staging-shop-a` and `staging-shop-b` (synthetic names) through an
   authorized server-side setup path. Verify each has an
   `organization_storage_usage` row with the 5 GiB default and an active
   `storage_providers` row (`cloudflare_r2`, no secret-bearing configuration).
   Never edit settings tables by hand outside the audited RPC or authorized
   setup path.
5. Insert the `public.users` profiles for the shop admins and artists with
   the roles/orgs in the table above (authorized server-side setup only; never
   expose the service-role key to a client). Confirm the existing preview
   `su` profile is unchanged.
6. Verify permission boundaries with real staging JWTs: platform admin can
   call platform RPCs and open Shop Details; shop admins and artists are denied
   Shop Details and receive `42501 platform admin only`/403 from platform
   RPCs; shop B data is invisible to shop A members; unauthenticated requests
   to `media-storage` return 401.
7. Restore `max_active_shops = 1` through `platform_update_platform_settings`
   after Phase 5B two-shop tests (record before/after values).

**Cleanup/rollback:** record auth UUIDs and org IDs before creation. Remove
staging users, orgs, roles and any test media only after Phase 5B and with
explicit cleanup authorization; restore `max_active_shops = 1` and defaults.
Never run cleanup against `nmrnbwnyivxktbjukspu`.

### 17.7 Vercel Preview access and staging plan

**Integration failure:** the connected Vercel integration fails every tested
read call with `403 invalidToken` (`GET_AUTH_USER`, `GET_TEAMS`,
`GET_PROJECTS`). The integration token is invalid. The local Vercel CLI is
authenticated as `admininksteel-6223` with access to team `m3tal-creates`
(Hobby), so read inspection and deployment are possible through the CLI. The
project exists and is linked to the correct GitHub repository
`jakej985-rgb/infernal-web`; Preview deployments are enabled and recent Preview
deployments are Ready. Production branch remains `main`; do not change it or
any production setting.

**Manual integration recovery (only if API tools are needed):** in Freebuff
settings, disconnect and reconnect the Vercel integration, approve team
`m3tal-creates` and project `infernal-web`; complete the Vercel sign-in as
`admininksteel-6223` if asked. Verify `GET_AUTH_USER`, `GET_TEAMS` and
`GET_PROJECTS` succeed. Never paste a token into chat. This recovery is not
required for CLI-based Preview deployment.

**Exact Preview staging options (after authorization; no production):**

- **Option A — branch-scoped Preview env + Git Preview (recommended for a
  real Nightly Preview):** set Preview variables for git branch `nightly`
  only, with staging public values; keep existing all-preview variables
  unchanged. The value is piped from a file or stdin, never echoed:
  ```bash
  printf '%s' 'https://lciosyezfsmbyyxhbonn.supabase.co' | vercel env add SUPABASE_URL --environment preview --git-branch nightly --project infernal-web --sensitive --yes
  # Read the staging publishable key from the approved secret source; do not echo it:
  <secret-read-command> | vercel env add SUPABASE_PUBLISHABLE_KEY --environment preview --git-branch nightly --project infernal-web --sensitive --yes
  vercel env ls preview --project infernal-web
  ```
  Then create the Preview by an authorized commit+push to `nightly` (separate
  explicit Git authorization; Vercel builds Preview automatically), or by an
  authorized CLI Preview deploy. Never add `SUPABASE_SERVICE_ROLE_KEY` or any
  `R2_*` value to Vercel. Only `SUPABASE_URL` and
  `SUPABASE_PUBLISHABLE_KEY` are client values needed by the Flutter build.
- **Option B — CLI Preview without Vercel env mutation (no commit/push):**
  upload the local `nightly` tree as a Preview with staging public build values.
  Branch-scoped env vars may apply only to Git branch deployments, so pass the
  values as build env from shell variables (do not echo them):
  ```bash
  export STAGING_SUPABASE_URL='https://lciosyezfsmbyyxhbonn.supabase.co'
  # load staging publishable key into STAGING_SUPABASE_PUBLISHABLE_KEY from secret source
  vercel deploy --environment preview --project infernal-web --yes \
    --build-env SUPABASE_URL="$STAGING_SUPABASE_URL" \
    --build-env SUPABASE_PUBLISHABLE_KEY="$STAGING_SUPABASE_PUBLISHABLE_KEY"
  ```
  Do not pass `--prod` or use `--environment production`. After deploy, verify
  the built app targets `lciosyezfsmbyyxhbonn.supabase.co` (not production)
  before login/upload tests. If the CLI does not inject `--build-env` into the
  remote build as expected, stop and use Option A or correct the env scope.

**Preview access and origin checks:** Vercel Authentication Standard
Protection is on. Browser testers need an authorized Vercel team session or an
approved protection-bypass mechanism; otherwise Preview URLs challenge before
the app loads. The Nightly alias is confirmed as
`https://infernal-web-git-nightly-m3tal-creates.vercel.app` (alias of Ready
Nightly deployment `infernal-83yx8fd7t-m3tal-creates.vercel.app`, commit
`fac79dc`; `vercel inspect` and `vercel alias ls --limit 100` showed it, while
the default 20-item alias page omitted it). Add only this confirmed origin to
the staging R2 CORS policy. Preview env current values were not read; do not
assume they already point to staging until checked.

**Auth redirect finding:** `supabase/config.toml` lists preview redirect
patterns `https://infernal-*-web-m3tal-creates.vercel.app` (and `/**`), but the
observed Vercel hosts are `https://infernal-web-git-<branch>-m3tal-creates.vercel.app`
and `https://infernal-<hash>-m3tal-creates.vercel.app`. The repo pattern does
not match those observed hosts. Before Phase 5B auth-email/password-reset tests,
verify the preview project Auth Site URL and redirect allowlist include the
exact Nightly Preview host. Updating hosted staging Auth settings (if needed)
requires separate authorization and applies to staging only; do not edit
production Auth or widen allowlists to wildcards. A repo config change is not
made in Phase 5A.

**Rollback/recovery:** no production settings are touched. Remove only
Nightly branch-scoped Preview vars with
`vercel env remove SUPABASE_URL --environment preview --git-branch nightly --project infernal-web --confirm-name SUPABASE_URL`
(or the matching command for the publishable key). Remove only a deployment
created in this phase if cleanup is authorized (`vercel remove <preview-url>`).
Existing Preview deployments and production remain unchanged.

### 17.8 Local readiness check results

Run on the unchanged Phase 1–4 tree plus the Phase 5A docs update. These are
local checks only; they are not hosted staging evidence. No production or
hosted resources were used.

| Command | Result | Exit code |
| --- | --- | --- |
| `cd app && flutter analyze` | No issues found (5.1 s). Flutter auto-upgraded `analysis_options.yaml`; file restored to HEAD after the run. | 0 |
| `cd app && flutter test` | 232 passed, 0 failed. | 0 |
| `deno test --no-lock supabase/functions/media-storage/` | 59 passed, 0 failed. | 0 |
| `deno test --no-lock supabase/functions/report-crash/alerts_test.ts` | 17 passed, 0 failed. | 0 |
| `deno check --no-lock supabase/functions/media-storage/index.ts supabase/functions/claim-shop-request/index.ts` | No type errors. | 0 |
| `node --check scripts/test_supabase_security.mjs` | Syntax valid. | 0 |
| `VERCEL_ENV=preview VERCEL_GIT_COMMIT_REF=nightly SUPABASE_URL=https://lciosyezfsmbyyxhbonn.supabase.co SUPABASE_PUBLISHABLE_KEY=ci-test-key bash build-vercel.sh` | Local web build succeeded (`app/build/web`, 82.5 s compile). Used a placeholder publishable key; not a hosted deployment. | 0 |
| `node scripts/test_direct_paths.mjs` | All 24 direct path checks passed. | 0 |
| `git status --porcelain=v1 -uall \| wc -l` | 69 changed/untracked paths after restoring generated files. | 0 |
| `ls deno.lock` | Not present; `--no-lock` kept the workspace clean. | n/a |

`app/analysis_options.yaml` auto-change was reverted with
`git checkout --` (restored HEAD version; it was already unmodified in HEAD).
No test or build artifacts were committed or deployed. These Phase 5A results
predate the A4 mirror. Post-A4 validation results are in §17.12: the local
Supabase reset and isolated SQL suite were run; the Edge suite was not re-run.

### 17.9 Evidence classification

| Evidence category | What was verified | Result |
| --- | --- | --- |
| Locally verified | Fresh Phase 5A local checks in §17.8: analyze, 232 Flutter tests, 59 media Deno tests, 17 alerts Deno tests, Deno type check, Node syntax check, local web build, 24 direct-path checks; all exit 0. | PASS |
| Hosted read-only verified | Cloudflare account/bucket/token metadata; preview project health, 13 functions, secrets names only, schema/function/trigger/policy/index counts, 1 auth user/profile, 0 orgs, 1 approved request; migration history 14 rows; stored `20261223182753` statement and 7-table publication state. Vercel CLI project, repo link, Preview status, protection, env names, aliases, and `403 invalidToken` from integration. | VERIFIED READ-ONLY (not staging deployment evidence) |
| Reused local evidence (not re-run in 5A) | Phase 4 isolated stack on the unchanged tree: 25 migrations, 84 SQL/RLS checks, 67 Edge/PostgREST/S3 checks, 386 local Supabase security checks; 4 Chrome IndexedDB tests. | Existing local evidence only |
| Not verified | R2 staging bucket/token/CORS/privacy/expiry/lifecycle; hosted migrations 24–35; R2_* secrets; hosted Edge Functions and JWT gateway; staging RLS with real JWT claims; staging accounts/orgs; Vercel Preview staging build, login, upload/download CORS; Shop Details A–F live; live two-shop isolation; hosted performance timings; staging Auth redirect settings. | OPEN — Phase 5B |

No hosted change, deployment, commit, push, merge, promotion PR or production
use occurred in Phase 5A. No claim of live staging success is made.

### 17.10 Exact authorization requests (separate per operation)

General approval of Phase 5A is **not** authorization for any hosted operation
below. Authorize items individually by ID. Production resources
(`infernal-media`, `nmrnbwnyivxktbjukspu`, production Vercel settings) are
excluded from every request.

**Execution status (2026-12-24):** A1 and A4 are complete (§17.12). A2 and A3
need manual Cloudflare dashboard actions. A5–A12 were not performed.

| ID | Operation and exact resource | Expected impact | Required permissions | Rollback / recovery |
| --- | --- | --- | --- | --- |
| **A1** | Create private R2 bucket `infernal-media-staging` in Cloudflare account `ed2576400ca84224f92d2ef3fbea5a19` (ENAM, Standard, no public/`r2.dev` access). Can use `CLOUDFLARE_CREATE_R2_BUCKET` after authorization, or do it in dashboard. | One new empty private staging bucket; production bucket unchanged. | Connected Cloudflare credential with R2 bucket create permission (or dashboard account admin). | Delete empty `infernal-media-staging` bucket in dashboard; no production impact. |
| **A2** | Create dedicated Cloudflare R2 API token (Object Read & Write) scoped to specific bucket `infernal-media-staging` only, via dashboard (no connected S3-key tool). | New staging S3 Access Key ID/Secret Access Key; no access to `infernal-media`. | Cloudflare dashboard account admin; store keys in approved secret manager, never in chat/repo. | Revoke/delete the staging token in R2 → Manage API Tokens; staging bucket unaffected. |
| **A3** | Set CORS policy on `infernal-media-staging` only, after Nightly Preview origin is confirmed: origins exact Nightly alias + `http://localhost:3000`; methods `PUT`/`GET`/`HEAD`; header `Content-Type`; expose `ETag`. Manual dashboard (no CORS tool). | Allows browser uploads/downloads from staging origins only; production CORS unchanged. | Cloudflare dashboard account admin (R2 bucket settings). | Remove/replace CORS policy on staging bucket; production untouched. |
| **A4** | Repository-only migration mirror: add `supabase/migrations/20261223182753_enable_realtime_tables.sql` with the exact hosted statement (via `migration fetch` or exact SQL); keep migration 29 unchanged. No hosted change. | Adds one migration file; 26 local files; no hosted state changes yet. | Approval of this repo edit (no commit/push implied). | Delete the newly added file (untracked); migration 29 and all existing files remain intact. |
| **A5** | Link staging CLI (`link --project-ref lciosyezfsmbyyxhbonn`), take backup, run reviewed `db push --include-all --dry-run`, then apply migrations `24`–`35` to Supabase preview `infernal-web-preview` (`lciosyezfsmbyyxhbonn`) only. | Creates media/email tables, RPCs, policies, triggers; replaces functions/policies; adds history rows `24`–`35`; publication stays 7 tables. | Supabase CLI authenticated with staging project management/DB write access (or explicit approved token in shell); never production. | Restore pre-push backup/snapshot or fix forward with reviewed migration and explicit approval; never drop data tables or delete history rows. |
| **A6** | Set five staging Edge Function secrets on preview `lciosyezfsmbyyxhbonn`: `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_BUCKET_NAME=infernal-media-staging`, `R2_ENDPOINT` (no `R2_PUBLIC_BASE_URL`). Values from A2 via mode-600 temp env file. | Enables R2 provider in staging function; default `SUPABASE_*` secrets unchanged; no values logged. | Supabase CLI authenticated with staging secrets write access. | Unset only the five `R2_*` names (`secrets unset --remote=lciosyezfsmbyyxhbonn --yes R2_...`); never `--all`; revoke R2 token if compromised. |
| **A7** | Archive current `claim-shop-request` v1 source, then deploy `media-storage` and updated `claim-shop-request` to preview `lciosyezfsmbyyxhbonn` (no `--no-verify-jwt`). | Adds `media-storage` (JWT verify true); updates `claim-shop-request` to new version (verify_jwt=false by design). Staging only. | Supabase CLI authenticated with staging functions deploy access; Docker or `--use-api`. | Redeploy archived v1 `claim-shop-request`; delete newly created `media-storage` with `functions delete ... --remote=lciosyezfsmbyyxhbonn --yes`; explicit approval only. |
| **A8** | Create dedicated staging identities/orgs in preview (leave existing preview `su` user untouched): auth users, dedicated platform admin, shop admins A/B, artist(s) A/(B); profiles created server-side with platform admin profile first; orgs `staging-shop-a`/`staging-shop-b`; then platform admin raises `max_active_shops=2` via audited RPC and restores to 1 after Phase 5B. | Adds synthetic staging users/profiles/orgs and storage rows; no real customer data; temporary setting change. | Authorized staging admin/service-role setup access (server-side only); never client-embedded service key. | Record IDs; restore `max_active_shops=1`; delete staging users/orgs/test media only after Phase 5B with explicit cleanup authorization. |
| **A9** | Set Vercel Preview env vars scoped to git branch `nightly` for project `infernal-web` on team `m3tal-creates`: `SUPABASE_URL=https://lciosyezfsmbyyxhbonn.supabase.co` and staging `SUPABASE_PUBLISHABLE_KEY` only. Option B (no env mutation) is authorized instead if chosen. | Affects Nightly Preview builds only; existing all-preview/production env unchanged; no service/R2 secrets. | Vercel CLI authenticated as `admininksteel-6223` (or authorized dashboard) with project env write access. | Remove only Nightly branch-scoped vars (`vercel env remove ... --environment preview --git-branch nightly --project infernal-web --confirm-name ...`). |
| **A10** | Deploy a Preview for `nightly`: either (a) authorize commit+push of the uncommitted work to `nightly` so Vercel Git builds Preview (explicit Git authorization required; no merge/promote/PR), or (b) authorize `vercel deploy --environment preview --project infernal-web --yes` with staging public build env per §17.7 Option B. | One staging Preview deployment; no production deployment; production branch/settings unchanged. | Vercel CLI auth/team project deploy access; for (a) explicit GitHub commit/push authorization. | Delete only the new Preview deployment if cleanup authorized (`vercel remove <preview-url>`); do not touch production deployments/env. |
| **A11** | If needed, update **staging** Supabase Auth Site URL / redirect allowlist for preview `lciosyezfsmbyyxhbonn` to include the exact Nightly Preview host (repo `config.toml` preview pattern does not match observed Vercel hosts). | Fixes staging auth-email/password-reset redirects; production Auth unchanged; no wildcard. | Supabase dashboard/management Auth config write access for staging only. | Restore prior staging Auth settings recorded before change; never modify production Auth. |
| **A12** | Optional: reconnect Vercel integration `vercel_besin-excise` to fix `403 invalidToken` (manual account connection; grant team `m3tal-creates`). | Restores connected Vercel API tools; no deployment change. | User completes Vercel OAuth/sign-in; no token pasted in chat. | Disconnect/reconnect again or use CLI; no project data change. |

### 17.11 Phase 5B readiness

- **Satisfied now:** Git baseline on `nightly` with Phase 1–4 intact (A10(a)
  needs explicit commit/push only if the Git Preview route is chosen); migration
  discrepancy understood and local mirror validated (§17.4, §17.12); staging R2
  bucket `infernal-media-staging` exists and is verified (§17.12); local
  readiness checks pass (§17.8, §17.12).
- **Blocked on A2/A3:** staging bucket-scoped R2 S3 token and CORS (manual
  dashboard; Nightly Preview origin now confirmed).
- **Blocked on A5:** hosted migrations 24–35 on preview (A4 mirror is complete).
- **Blocked on A6/A7:** `R2_*` secrets and Edge Functions (`media-storage`,
  updated `claim-shop-request`).
- **Blocked on A8:** staging orgs and test accounts.
- **Blocked on A9/A10:** Vercel Nightly Preview staging env/build/deploy and
  Preview env verification, Protection access; the Nightly Preview origin
  `https://infernal-web-git-nightly-m3tal-creates.vercel.app` is confirmed.
- **Blocked on A11 (if needed):** staging Auth redirect/site URL for the
  Nightly host.
- **Not started:** Phase 5B live tests (R2 lifecycle/CORS/privacy/expiry, hosted
  Supabase JWT/RLS, Shop Details A–F, two-shop isolation, performance).

The Phase 5A success condition is met: the staging provisioning plan is
verified and documented, and the migration-history discrepancy is understood.
Staging is **not** deployed or tested. Phase 5B must not start until the
required authorization items are approved and executed, and the Phase 5
release gate stays NO-GO until Phase 5B evidence passes.

### 17.12 Authorized provisioning A1–A4 execution results (2026-12-24)

Only A1–A4 were authorized and attempted. A5–A12 were not performed. No hosted
Supabase migration, secret, function, user, org, Vercel env or Preview deploy
was changed. No production resource was changed. No commit, push, merge or PR
was made. Work remains uncommitted on `nightly` at `fac79dc`.

**A1 — Staging R2 bucket: COMPLETE.**

- Created with `CLOUDFLARE_CREATE_R2_BUCKET` in account
  `ed2576400ca84224f92d2ef3fbea5a19`; creation time
  `2026-12-24T23:21:56.500Z` (before creation, `LIST` returned only
  `infernal-media`, and `GET infernal-media-staging` returned 404 code 10006).
- Verified by read-only calls after creation:
  - `CLOUDFLARE_GET_R2_BUCKET`: name `infernal-media-staging`, location `ENAM`,
    storage class `Standard`, jurisdiction `default`.
  - `CLOUDFLARE_LIST_R2_BUCKETS`: 2 buckets; `infernal-media` unchanged
    (creation `2026-12-24T16:27:49.348Z`), new staging bucket present.
  - `CLOUDFLARE_LIST_R2_OBJECTS`: `[]` (0 objects; also empty after CORS probe).
  - `CLOUDFLARE_GET_R2_MANAGED_DOMAIN`: `enabled=false` (managed `r2.dev`
    domain disabled).
  - `CLOUDFLARE_GET_R2_BUCKET_LOCK`: `rules=[]`.
- No public access setting was enabled. The connected tools have no
  custom-domain binding inspection call: no custom public domain was configured
  by this work, and custom-domain public access was not verified. Only the
  managed `r2.dev` domain state (`enabled=false`) was verified. No production
  bucket setting or object was changed.

**A2 — Dedicated R2 S3 credentials: MANUAL DASHBOARD ACTION REQUIRED.**

- No credentials were created. The connected Cloudflare tools have no R2 S3
  access-key creation tool; `CLOUDFLARE_CREATE_USER_API_TOKEN` and
  `CLOUDFLARE_CREATE_ACCOUNT_API_TOKEN` create general Cloudflare API tokens,
  which are not R2 S3 access-key pairs. No general token was created as a
  substitute. No secret value was produced, printed or stored.
- Manual action: see §17.3 step 2. Create an account-owned R2 API token with
  Object Read & Write scoped to specific bucket `infernal-media-staging` only.
  Copy the Access Key ID and Secret Access Key once into the approved secret
  manager. Do not grant access to `infernal-media`. This subtask stops until
  that manual step is done.

**A3 — Staging R2 CORS: MANUAL DASHBOARD ACTION REQUIRED.**

- The exact Nightly Preview origin is confirmed:
  `https://infernal-web-git-nightly-m3tal-creates.vercel.app`. It is the alias
  of Ready Nightly deployment `infernal-83yx8fd7t-m3tal-creates.vercel.app`
  (commit `fac79dc`), shown by `vercel inspect` and
  `vercel alias ls --limit 100`. The default 20-item alias page omitted it.
- CORS was not configured because the connected tools have no bucket CORS
  tool and no staging S3 key exists. A read-only unsigned preflight (OPTIONS,
  no credentials) to
  `https://ed2576400ca84224f92d2ef3fbea5a19.r2.cloudflarestorage.com/infernal-media-staging/cors-probe`
  with `Origin: https://infernal-web-git-nightly-m3tal-creates.vercel.app`
  returned HTTP 403 `Unauthorized` / `CORS not configured for this bucket`.
  No object was created.
- Manual action: apply the policy in §17.3 step 3 to `infernal-media-staging`
  only. Origins must be
  `https://infernal-web-git-nightly-m3tal-creates.vercel.app` and
  `http://localhost:3000`; methods `PUT`, `GET`, `HEAD`; allowed header
  `Content-Type`; exposed header `ETag`; no wildcard. Verify with the same
  preflight after saving. This subtask stops until that manual step is done.

**A4 — Local migration-history mirror and validation: COMPLETE (local only).**

- Retrieved the hosted statement from preview `lciosyezfsmbyyxhbonn` with a
  read-only query of `supabase_migrations.schema_migrations` version
  `20261223182753` (1 statement, name `enable_realtime_tables`).
- Created `supabase/migrations/20261223182753_enable_realtime_tables.sql` with
  the exact hosted statement text (trimmed file equals hosted statement;
  SHA-256 `793b128862b63519774265ea66115be7f1d22004a982aeaf490f637bf0d57634`).
- Compared with `supabase/migrations/29_enable_realtime_tables.sql`: after
  removing SQL line comments and whitespace, the two DO blocks are identical
  and list the same 11 tables in the same order (`quotes`, `appointments`,
  `clients`, `integration_settings`, `users`, `settings`, `communications`,
  `inventory`, `documents`, `organizations`, `requests`). Migration 29 was
  preserved unchanged (SHA-256
  `b03a17cb549051cefea3c9af93525870f3abbd862eaa64d0518cf0307ec164fb`; clean in
  `git status`). No existing migration was modified. No hosted migration
  history was repaired, deleted or pushed.
- Local Supabase CLI 3.7.0 stack (`start --exclude
  realtime,storage-api,imgproxy,postgres-meta,studio,logflare,vector,supavisor`,
  then `db reset --yes`): exit 0. Applied all 26 migrations in official order:
  `00`, `12`–`20`, `20261223182753`, `21`–`29`, `30`–`35`. Local history had
  26 rows, including both `20261223182753:enable_realtime_tables` and
  `29:enable_realtime_tables`.
- Actual local DB publication query (`pg_publication_tables`, pubname
  `supabase_realtime`, schema `public`) returned exactly the expected 7 tables:
  `appointments,clients,communications,organizations,requests,settings,users`.
- Duplicate/idempotency check: re-applied the mirror file twice and migration
  29 twice with `ON_ERROR_STOP=1`; all four runs exit 0. Schema counts were
  unchanged before/after (18 public tables, 29 public functions, 7 public
  triggers, 36 public policies, 37 public indexes), and publication membership
  stayed the same 7 tables. No unintended schema change appeared.
- Isolated media-integration stack on local database `infernal_test`:
  - `apply_migrations.ts` sorts migration files by version prefix (same order
    as Supabase CLI: `20`, `20261223182753`, `21`; `29` before `30`) instead
    of raw filename order. Result: exit 0, `MIGRATIONS_OK 26`.
  - `sql_suite.ts` expects 26 files (including the mirror), checks the 7-table
    publication and checks version ordering (`20`, mirror, `21`; `29` before
    `30`). Result: exit 0, `SQL_RESULTS passed=86 failed=0`; publication after
    suite was still the same 7 tables.
  - `scripts/media-integration/README.md` states 26 files and records the A4
    verification. These files were already untracked from earlier phases. The
    Deno run created `deno.lock`; it was removed (absent at baseline). Local
    Supabase containers were stopped (`stop --no-backup`, exit 0; 0 Supabase
    containers remain).

**Required local validation after A4:**

| Command | Result | Exit code |
| --- | --- | ---: |
| `cd app && flutter analyze` | No issues found (10.7 s); auto-upgraded `analysis_options.yaml` restored to HEAD. | 0 |
| `cd app && flutter test` | 232 passed, 0 failed. | 0 |
| `deno test --no-lock supabase/functions/media-storage/` | 59 passed, 0 failed (381 ms). | 0 |
| `deno test --no-lock supabase/functions/report-crash/alerts_test.ts` | 17 passed, 0 failed (42 ms). | 0 |
| `deno check --no-lock supabase/functions/media-storage/index.ts supabase/functions/claim-shop-request/index.ts` | No type errors. | 0 |
| `node --check scripts/test_supabase_security.mjs` | Syntax valid. | 0 |
| Isolated SQL migration suite (`apply_migrations.ts` + `sql_suite.ts`) | `MIGRATIONS_OK 26`; `SQL_RESULTS passed=86 failed=0`. | 0 |

**Git and authorization after A1–A4:** branch `nightly`, HEAD
`fac79dc5c24d63c145674536d7549bf579c84d2b`; `origin/nightly` equal; `origin/rc`
and `origin/main` unchanged; 70 changed/untracked paths (baseline 69 plus the
new mirror file); no stashes; `git diff --check` exit 0; no `deno.lock`.
A5–A12 were not performed. Production Supabase, R2 bucket `infernal-media`,
production Vercel settings and production data were not changed.

## 18. Phase 5B, 5C, and 5C.1: Staging Uploads, Provider Architecture, and Legacy Document Inspection

### 18.1 Phase 5B — Staging upload verification (C1 / C2)

- **C1 staging upload:** PASS.
- **C2 staging upload:** PASS.
- Existing successful staging C1/C2 uploads remain intact and must be preserved
  during subsequent staging work.

### 18.2 Phase 5C — Provider architecture investigation

- **Portfolio images:** Targeted to use an external image/media provider. No
  provider has been selected or approved yet (ImageKit, Cloudinary, and
  Bunny.net are not approved).
- **Private R2:** Targeted for ordinary documents, consent forms, client ID
  scans, and sensitive attachments.
- **Server-controlled routing:** Provider selection must be enforced
  server-side, never controlled by the client.

### 18.3 Phase 5C.1 — Legacy `DocumentService` security inspection

Inspection of the existing `DocumentService` implementation confirmed it is
legacy and insecure:

- Uploads directly to the Supabase Storage `documents` bucket.
- Uses `getPublicUrl()` and stores the public URL in `documents.file_path`.
- Writes a hardcoded `uploaded_by_user_id` of `'default-admin-uuid'`.
- Lacks adequate server-side ownership enforcement.
- Bypasses the private R2 `media-storage` architecture and quota accounting.
- Lacks robust file validation and malware scanning.
- Soft deletion does not remove the underlying storage object.

Production has no legacy documents. Production was not inspected or modified.

### 18.4 Target ID-scan security controls & pending access decision

- **Security requirements:** Treat client ID scans as highly sensitive — no
  public URLs, no third-party image CDN or optimizer, short-lived signed
  downloads or authenticated download proxy, server-side organization/client
  ownership enforcement, access audit logging, explicit retention and deletion
  policy, and evaluation of a dedicated R2 bucket and credentials.
- **Access permission model (not yet approved or implemented):**
  - Preferred proposed default: **Model A** (shop owners and administrators
    only).
  - Platform super-admin routine access: **denied**.
  - Break-glass emergency access: **undecided**.
- **Implementation status:** No implementation of the new document or ID-scan
  architecture has started. Production Supabase, production R2, and Vercel
  settings remain untouched.
