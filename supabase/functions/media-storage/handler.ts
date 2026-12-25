// Request handler for the media-storage Edge Function.
//
// Flow: authenticated caller -> organization membership check -> quota
// reservation (database row lock) -> short-lived signed upload URLs -> direct
// upload to storage -> server-side verification (HEAD + content signature) ->
// finalize (real size accounting) -> signed downloads / deletion / reconcile.
//
// All dependency access goes through MediaStore and StorageProvider, so the
// complete workflow is testable without network access.

import { StorageProviderError } from "./provider.ts";
import type { ProviderRegistry, StorageProvider } from "./provider.ts";
import type { MediaRow, MediaStore, SessionRow, StorageProviderRow } from "./store.ts";
import {
  ALLOWED_CONTENT_TYPE,
  ApiError,
  assertSafeOrganizationId,
  buildObjectKeys,
  canAccessOrganization,
  canDeleteMedia,
  canManageUploadSession,
  DEFAULT_ORPHAN_GRACE_HOURS,
  DOWNLOAD_URL_TTL_SECONDS,
  isPlatformAdminCaller,
  isSafePathId,
  isUuid,
  isValidWebpObject,
  MAX_FILE_SIZE_BYTES,
  MAX_THUMBNAIL_SIZE_BYTES,
  MEDIA_CATEGORIES,
  parseRequestUploadPayload,
  percentageUsed,
  stagingObjectKey,
  UPLOAD_SESSION_TTL_SECONDS,
  UPLOAD_URL_TTL_SECONDS,
  warningLevel,
} from "./validation.ts";
import type { CallerLike } from "./validation.ts";

export type HandlerResult = {
  status: number;
  body: Record<string, unknown>;
};

export type MediaHandlerDeps = {
  store: MediaStore;
  providers: ProviderRegistry;
  now?: () => Date;
  randomId?: () => string;
};

function toNum(value: unknown, fallback = 0): number {
  const n = typeof value === "number" ? value : Number(value);
  return Number.isFinite(n) ? n : fallback;
}

function toStr(value: unknown, fallback = ""): string {
  return typeof value === "string" ? value : fallback;
}

function fail(
  status: number,
  code: string,
  message: string,
  extra: Record<string, unknown> = {},
): HandlerResult {
  return { status, body: { error: message, code, ...extra } };
}

function mediaJson(row: MediaRow) {
  return {
    id: row.id,
    organizationId: row.organizationId,
    uploadedBy: row.uploadedBy,
    providerId: row.providerId,
    objectKey: row.objectKey,
    originalFilename: row.originalFilename,
    contentType: row.contentType,
    fileSizeBytes: row.fileSizeBytes,
    mediaCategory: row.mediaCategory,
    entityId: row.entityId,
    thumbnailObjectKey: row.thumbnailObjectKey,
    thumbnailSizeBytes: row.thumbnailSizeBytes,
    totalSizeBytes: row.totalSizeBytes,
    width: row.width,
    height: row.height,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
  };
}

export function createMediaHandler(deps: MediaHandlerDeps) {
  const store = deps.store;
  const now = deps.now ?? (() => new Date());
  const randomId = deps.randomId ?? (() => crypto.randomUUID());

  async function resolveProvider(orgId: string): Promise<{
    row: StorageProviderRow | null;
    provider: StorageProvider | null;
    providerType: string;
  }> {
    const row = await store.getActiveProvider(orgId);
    const providerType = row?.providerType ?? "cloudflare_r2";
    return { row, provider: deps.providers.get(providerType), providerType };
  }

  function providerUnavailable(providerRow: StorageProviderRow | null, providerType: string): HandlerResult {
    if (!providerRow) {
      return fail(409, "provider_not_configured", "No storage provider is configured for this shop.");
    }
    if (providerType === "cloudflare_r2" || providerType === "s3_compatible") {
      return fail(503, "provider_unavailable", "Media storage is not configured on the server yet.");
    }
    return fail(501, "provider_unsupported", "This storage provider is not available yet.");
  }

  async function deleteStorageObjects(
    provider: StorageProvider | null,
    keys: Array<string | null | undefined>,
    caller: CallerLike,
    isPlatformAdmin: boolean,
    extra: { organizationId: string; mediaId?: string | null; reason: string },
  ): Promise<boolean> {
    let allDeleted = true;
    for (const key of keys) {
      if (!key) continue;
      if (!provider) {
        allDeleted = false;
        continue;
      }
      try {
        await provider.deleteObject(key);
      } catch (_error) {
        allDeleted = false;
        await store.logAudit({
          organizationId: extra.organizationId,
          actorId: caller.id,
          actorRole: isPlatformAdmin ? "platform_admin" : caller.role,
          action: "storage_cleanup_failed",
          mediaId: extra.mediaId ?? null,
          objectKey: key,
          details: { reason: extra.reason },
        });
      }
    }
    return allDeleted;
  }

  async function handleRequestUpload(caller: CallerLike, body: Record<string, unknown>): Promise<HandlerResult> {
    const input = parseRequestUploadPayload(body);
    if (!caller.orgId) {
      return fail(403, "organization_missing", "Your account is not linked to a shop.");
    }
    const org = await store.getOrganization(caller.orgId);
    if (!org) return fail(404, "organization_missing", "Shop not found.");

    const { row: providerRow, provider, providerType } = await resolveProvider(org.id);
    if (!providerRow || !provider) return providerUnavailable(providerRow, providerType);

    const mediaId = randomId();
    const keys = buildObjectKeys({
      category: input.category,
      organizationId: org.id,
      mediaId,
      entityId: input.entityId,
      userId: caller.id,
    });
    const current = now();
    const sessionExpiresAt = new Date(current.getTime() + UPLOAD_SESSION_TTL_SECONDS * 1000).toISOString();

    const reserved = await store.reserveUpload({
      organizationId: org.id,
      userId: caller.id,
      providerId: providerRow.id,
      mediaId,
      objectKey: keys.objectKey,
      thumbnailObjectKey: keys.thumbnailObjectKey,
      originalFilename: input.filename,
      mediaCategory: input.category,
      entityId: keys.entityId,
      contentType: input.contentType,
      thumbnailContentType: ALLOWED_CONTENT_TYPE,
      expectedSizeBytes: input.fileSizeBytes,
      expectedThumbnailSizeBytes: input.thumbnailSizeBytes,
      width: input.width,
      height: input.height,
      idempotencyKey: input.idempotencyKey,
      expiresAt: sessionExpiresAt,
      replacesMediaId: input.replacesMediaId,
    });

    const status = toStr(reserved.status);
    if (status === "quota_exceeded") {
      return fail(
        409,
        "quota_exceeded",
        "Storage quota reached. Delete some media or ask a platform admin to raise the quota.",
        {
          quotaBytes: toNum(reserved.quota_bytes),
          usedBytes: toNum(reserved.used_bytes),
          reservedBytes: toNum(reserved.reserved_bytes),
          requestedBytes: toNum(reserved.requested_bytes),
          replaceReleaseBytes: toNum(reserved.replace_release_bytes),
          warningLevel: toStr(reserved.warning_level, "full"),
        },
      );
    }
    if (status === "uploads_disabled") {
      return fail(403, "uploads_disabled", "Uploads are disabled for this shop by a platform admin.", {
        quotaBytes: toNum(reserved.quota_bytes),
        usedBytes: toNum(reserved.used_bytes),
        reservedBytes: toNum(reserved.reserved_bytes),
      });
    }
    if (status === "completed") {
      return {
        status: 200,
        body: {
          status: "completed",
          alreadyUploaded: true,
          mediaId: toStr(reserved.media_id),
        },
      };
    }
    if (status === "replacement_not_found") {
      return fail(404, "replacement_not_found", "The media file to replace was not found.");
    }
    if (status === "replacement_in_progress") {
      return fail(409, "replacement_in_progress", "Another replacement of this media file is already in progress.");
    }
    if (status === "organization_missing") {
      return fail(404, "organization_missing", "Shop not found.");
    }
    if (status !== "ok" && status !== "idempotent") {
      throw new Error(`Unexpected reservation result: ${status}`);
    }

    const sessionId = toStr(reserved.session_id);
    const objectKey = toStr(reserved.object_key, keys.objectKey);
    const thumbnailKey = toStr(reserved.thumbnail_object_key, keys.thumbnailObjectKey);
    const resolvedMediaId = toStr(reserved.media_id, mediaId);

    // Presigned PUT URLs target staging keys only. Final keys are written by
    // the server after verification, so a still-valid upload URL cannot be
    // reused to overwrite or grow a finalized object.
    const stagingOriginalKey = stagingObjectKey(org.id, sessionId, "original");
    const stagingThumbnailKey = stagingObjectKey(org.id, sessionId, "thumbnail");

    let upload: Awaited<ReturnType<StorageProvider["createUploadUrl"]>>;
    let thumbnailUpload: Awaited<ReturnType<StorageProvider["createUploadUrl"]>>;
    try {
      upload = await provider.createUploadUrl(stagingOriginalKey, ALLOWED_CONTENT_TYPE, UPLOAD_URL_TTL_SECONDS, current);
      thumbnailUpload = await provider.createUploadUrl(
        stagingThumbnailKey,
        ALLOWED_CONTENT_TYPE,
        UPLOAD_URL_TTL_SECONDS,
        current,
      );
    } catch (error) {
      await store.failUpload(sessionId, "Could not create the upload authorization.", "failed");
      if (error instanceof ApiError) throw error;
      return fail(503, "provider_unavailable", "Could not create the upload authorization.");
    }

    return {
      status: 200,
      body: {
        status: "ok",
        sessionId,
        mediaId: resolvedMediaId,
        uploadUrl: upload.url,
        uploadHeaders: { "Content-Type": ALLOWED_CONTENT_TYPE },
        uploadUrlExpiresAt: upload.expiresAt,
        thumbnailUploadUrl: thumbnailUpload.url,
        thumbnailUploadHeaders: { "Content-Type": ALLOWED_CONTENT_TYPE },
        thumbnailUploadUrlExpiresAt: thumbnailUpload.expiresAt,
        sessionExpiresAt: toStr(reserved.expires_at, sessionExpiresAt),
        objectKey,
        thumbnailObjectKey: thumbnailKey,
        mediaCategory: toStr(reserved.media_category, input.category),
        replacesMediaId: (reserved.replaces_media_id as string | null) ?? input.replacesMediaId,
        idempotent: status === "idempotent",
      },
    };
  }

  async function handleFinalizeUpload(caller: CallerLike, body: Record<string, unknown>): Promise<HandlerResult> {
    if (!isUuid(body.sessionId)) {
      return fail(400, "invalid_session_id", "Upload session ID is not valid.");
    }
    const sessionId = String(body.sessionId).trim().toLowerCase();
    let session = await store.getUploadSession(sessionId);
    if (!session) return fail(404, "session_not_found", "Upload session not found.");
    if (!canAccessOrganization(caller, session.organizationId)) {
      return fail(404, "session_not_found", "Upload session not found.");
    }
    if (!canManageUploadSession(caller, session)) {
      return fail(403, "not_allowed", "You cannot finalize this upload.");
    }

    if (session.status === "pending" || session.status === "uploaded") {
      const current = now();
      if (Date.parse(session.expiresAt) <= current.getTime()) {
        await store.expireSessions(session.organizationId);
        session = (await store.getUploadSession(sessionId)) ?? session;
      }
    }

    const stagingOriginalKey = stagingObjectKey(session.organizationId, session.id, "original");
    const stagingThumbnailKey = stagingObjectKey(session.organizationId, session.id, "thumbnail");
    const cleanupObjectKeys = [
      session.objectKey,
      session.thumbnailObjectKey,
      stagingOriginalKey,
      stagingThumbnailKey,
    ];

    if (session.status === "completed") {
      const actualOriginal = session.actualSizeBytes ?? session.expectedSizeBytes;
      const actualThumbnail = session.actualThumbnailSizeBytes ?? session.expectedThumbnailSizeBytes;
      return {
        status: 200,
        body: {
          status: "uploaded",
          alreadyFinalized: true,
          mediaId: session.mediaId,
          fileSizeBytes: actualOriginal,
          thumbnailSizeBytes: actualThumbnail,
          totalSizeBytes: actualOriginal + actualThumbnail,
        },
      };
    }
    if (session.status !== "pending" && session.status !== "uploaded") {
      // Best-effort removal of objects left behind by an expired or cancelled
      // session so that they do not linger as orphans until reconciliation.
      try {
        const { row: staleProviderRow, provider: staleProvider } = await resolveProvider(session.organizationId);
        if (staleProviderRow && staleProvider) {
          await deleteStorageObjects(
            staleProvider,
            cleanupObjectKeys,
            caller,
            isPlatformAdminCaller(caller),
            {
              organizationId: session.organizationId,
              mediaId: session.mediaId,
              reason: `session_${session.status}`,
            },
          );
        }
      } catch (_error) {
        // Cleanup is best effort; reconciliation removes leftover objects.
      }
      return fail(409, "invalid_session_state", "This upload session is no longer active.", {
        sessionStatus: session.status,
      });
    }

    const { row: providerRow, provider, providerType } = await resolveProvider(session.organizationId);
    if (!providerRow || !provider) return providerUnavailable(providerRow, providerType);

    const current = now();
    const isPlatformAdmin = isPlatformAdminCaller(caller);
    const rejectUpload = async (
      status: number,
      code: string,
      message: string,
      reason: string,
      extra: Record<string, unknown> = {},
    ): Promise<HandlerResult> => {
      await deleteStorageObjects(
        provider,
        cleanupObjectKeys,
        caller,
        isPlatformAdmin,
        { organizationId: session.organizationId, mediaId: session.mediaId, reason: code },
      );
      await store.failUpload(session.id, reason, "failed");
      return fail(status, code, message, extra);
    };

    const thumbnailKey = session.thumbnailObjectKey;
    if (!thumbnailKey) {
      return await rejectUpload(409, "upload_missing_thumbnail", "The upload is missing its thumbnail.", "Uploaded thumbnail was not found in storage.");
    }

    let originalHead;
    let thumbnailHead;
    try {
      originalHead = await provider.headObject(stagingOriginalKey);
      thumbnailHead = await provider.headObject(stagingThumbnailKey);
    } catch (_error) {
      // Do not fail the reservation on a temporary storage read error. The
      // queue can retry finalize, and expired sessions are released later.
      return fail(503, "storage_unavailable", "Could not verify the uploaded file. Try again.");
    }

    if (!originalHead || !thumbnailHead) {
      return await rejectUpload(409, "upload_not_found", "The uploaded file was not found in storage. Upload it again.", "Uploaded objects were not found in storage.");
    }

    const contentTypeOk = (value: string) => value.split(";")[0].trim().toLowerCase() === ALLOWED_CONTENT_TYPE;
    if (!contentTypeOk(originalHead.contentType) || !contentTypeOk(thumbnailHead.contentType)) {
      return await rejectUpload(415, "invalid_content_type", "The uploaded file type is not supported.", "Stored object content type is not image/webp.");
    }

    const originalSize = originalHead.contentLength;
    const thumbnailSize = thumbnailHead.contentLength;
    if (!Number.isFinite(originalSize) || originalSize <= 0 || !Number.isFinite(thumbnailSize) || thumbnailSize <= 0) {
      return await rejectUpload(422, "invalid_upload", "The uploaded file is empty or unreadable.", "Stored object size is invalid.");
    }
    if (originalSize > MAX_FILE_SIZE_BYTES || thumbnailSize > MAX_THUMBNAIL_SIZE_BYTES) {
      return await rejectUpload(413, "file_too_large", "The uploaded image is larger than the allowed limit.", "Stored object is larger than the allowed maximum.");
    }

    let originalPrefix: Uint8Array | null;
    let thumbnailPrefix: Uint8Array | null;
    try {
      originalPrefix = await provider.readPrefix(stagingOriginalKey, 16);
      thumbnailPrefix = await provider.readPrefix(stagingThumbnailKey, 16);
    } catch (_error) {
      return fail(503, "storage_unavailable", "Could not verify the uploaded file. Try again.");
    }
    if (!originalPrefix || !thumbnailPrefix) {
      return await rejectUpload(409, "upload_not_found", "The uploaded file was not found in storage. Upload it again.", "Uploaded objects were not found in storage.");
    }
    if (
      !isValidWebpObject(originalPrefix, originalSize) ||
      !isValidWebpObject(thumbnailPrefix, thumbnailSize)
    ) {
      return await rejectUpload(415, "invalid_image_content", "The uploaded file is not a valid WebP image.", "Uploaded content is not a structurally valid WebP file.");
    }

    // The staging copy is conditioned on the ETag seen during verification so
    // a client cannot swap or grow the staged bytes between HEAD/prefix checks
    // and the copy. Fail closed when the provider returns no ETag instead of
    // silently dropping that protection.
    if (!originalHead.etag || !thumbnailHead.etag) {
      return await rejectUpload(
        422,
        "invalid_upload",
        "The stored file could not be verified. Upload it again.",
        "Stored object did not include an ETag for the copy precondition.",
      );
    }

    // Copy the verified staging objects to the final (never presigned) keys.
    // If the copy fails transiently the session stays pending so finalize can
    // be retried; staging and any partial final object are cleaned when the
    // session expires or is aborted.
    try {
      await provider.copyObject(stagingOriginalKey, session.objectKey, {
        ifMatchEtag: originalHead.etag,
        contentType: ALLOWED_CONTENT_TYPE,
      });
      await provider.copyObject(stagingThumbnailKey, thumbnailKey, {
        ifMatchEtag: thumbnailHead.etag,
        contentType: ALLOWED_CONTENT_TYPE,
      });
    } catch (error) {
      if (error instanceof StorageProviderError && error.code === "copy_precondition_failed") {
        return await rejectUpload(
          409,
          "upload_changed",
          "The uploaded file changed while it was being verified. Upload it again.",
          "Staged object changed before it could be copied to its final key.",
        );
      }
      if (error instanceof StorageProviderError && error.code === "invalid_object_key") {
        return await rejectUpload(
          400,
          "invalid_object_key",
          "Could not store the uploaded file.",
          "Generated object key is invalid.",
        );
      }
      return fail(503, "storage_unavailable", "Could not store the uploaded file. Try again.");
    }

    let finalOriginalHead;
    let finalThumbnailHead;
    try {
      finalOriginalHead = await provider.headObject(session.objectKey);
      finalThumbnailHead = await provider.headObject(thumbnailKey);
    } catch (_error) {
      return fail(503, "storage_unavailable", "Could not verify the stored file. Try again.");
    }
    const finalOriginalOk = Boolean(finalOriginalHead) &&
      contentTypeOk(finalOriginalHead!.contentType) &&
      finalOriginalHead!.contentLength === originalSize;
    const finalThumbnailOk = Boolean(finalThumbnailHead) &&
      contentTypeOk(finalThumbnailHead!.contentType) &&
      finalThumbnailHead!.contentLength === thumbnailSize;
    if (!finalOriginalOk || !finalThumbnailOk) {
      return await rejectUpload(
        422,
        "invalid_upload",
        "The stored file could not be verified. Upload it again.",
        "Final object verification failed after copying the staged upload.",
      );
    }

    const finalized = await store.finalizeUpload(session.id, originalSize, thumbnailSize);
    const finalStatus = toStr(finalized.status);

    if (finalStatus === "ok" || finalStatus === "completed") {
      // Staging objects are no longer needed once the final copies exist and
      // the database has committed the media row. Clean them best effort; a
      // re-PUT to a still-valid staging URL only creates an orphan that
      // reconciliation removes and never touches a finalized media key.
      await deleteStorageObjects(
        provider,
        [stagingOriginalKey, stagingThumbnailKey],
        caller,
        isPlatformAdmin,
        { organizationId: session.organizationId, mediaId: session.mediaId, reason: "staging_cleanup" },
      );
      const replaced = Array.isArray(finalized.replaced_object_keys)
        ? (finalized.replaced_object_keys as unknown[]).filter(
          (key): key is string =>
            typeof key === "string" && key.length > 0 &&
            key !== session.objectKey && key !== thumbnailKey,
        )
        : [];
      for (const key of replaced) {
        try {
          await provider.deleteObject(key);
        } catch (_error) {
          await store.logAudit({
            organizationId: session.organizationId,
            actorId: caller.id,
            actorRole: isPlatformAdmin ? "platform_admin" : caller.role,
            action: "replacement_cleanup_failed",
            mediaId: session.mediaId,
            objectKey: key,
            details: { session_id: session.id },
          });
        }
      }
      return {
        status: 200,
        body: {
          status: "uploaded",
          mediaId: toStr(finalized.media_id, session.mediaId),
          fileSizeBytes: originalSize,
          thumbnailSizeBytes: thumbnailSize,
          totalSizeBytes: originalSize + thumbnailSize,
          alreadyFinalized: finalStatus === "completed" || finalized.already_finalized === true,
          replacesMediaId: session.replacesMediaId,
        },
      };
    }

    if (finalStatus === "quota_exceeded") {
      // The database already marked the session failed and released the
      // reservation. Remove the newly uploaded objects so they do not orphan.
      await deleteStorageObjects(
        provider,
        cleanupObjectKeys,
        caller,
        isPlatformAdmin,
        { organizationId: session.organizationId, mediaId: session.mediaId, reason: "quota_exceeded" },
      );
      return fail(
        409,
        "quota_exceeded",
        "The uploaded file does not fit in the remaining storage quota. Free some space and try again.",
        {
          quotaBytes: toNum(finalized.quota_bytes),
          usedBytes: toNum(finalized.used_bytes),
          reservedBytes: toNum(finalized.reserved_bytes),
          actualBytes: toNum(finalized.actual_bytes),
          replaceReleaseBytes: toNum(finalized.replace_release_bytes),
        },
      );
    }
    if (finalStatus === "invalid_state") {
      await deleteStorageObjects(
        provider,
        cleanupObjectKeys,
        caller,
        isPlatformAdmin,
        { organizationId: session.organizationId, mediaId: session.mediaId, reason: "invalid_state" },
      );
      return fail(409, "invalid_session_state", "This upload session is no longer active.", {
        sessionStatus: toStr(finalized.session_status),
      });
    }
    if (finalStatus === "session_not_found" || finalStatus === "organization_missing") {
      return fail(404, "session_not_found", "Upload session not found.");
    }
    throw new Error(`Unexpected finalize result: ${finalStatus}`);
  }

  async function handleAbortUpload(caller: CallerLike, body: Record<string, unknown>): Promise<HandlerResult> {
    if (!isUuid(body.sessionId)) {
      return fail(400, "invalid_session_id", "Upload session ID is not valid.");
    }
    const sessionId = String(body.sessionId).trim().toLowerCase();
    const session = await store.getUploadSession(sessionId);
    if (!session) return { status: 200, body: { status: "cancelled", alreadyReleased: true, releasedBytes: 0 } };
    if (!canAccessOrganization(caller, session.organizationId)) {
      return fail(404, "session_not_found", "Upload session not found.");
    }
    if (!canManageUploadSession(caller, session)) {
      return fail(403, "not_allowed", "You cannot cancel this upload.");
    }
    if (session.status === "completed") {
      return fail(409, "already_completed", "This upload already finished and cannot be cancelled.");
    }

    const { provider } = await resolveProvider(session.organizationId);
    let storageCleanupFailed = false;
    if (session.status === "pending" || session.status === "uploaded") {
      const cleaned = await deleteStorageObjects(
        provider,
        [
          session.objectKey,
          session.thumbnailObjectKey,
          stagingObjectKey(session.organizationId, session.id, "original"),
          stagingObjectKey(session.organizationId, session.id, "thumbnail"),
        ],
        caller,
        isPlatformAdminCaller(caller),
        { organizationId: session.organizationId, mediaId: session.mediaId, reason: "upload_cancelled" },
      );
      storageCleanupFailed = !cleaned;
    }

    const reason = typeof body.reason === "string" && body.reason.trim()
      ? body.reason.trim().slice(0, 300)
      : "Upload cancelled by user.";
    const result = await store.failUpload(session.id, reason, "cancelled");
    if (toStr(result.status) === "completed") {
      return fail(409, "already_completed", "This upload already finished and cannot be cancelled.");
    }
    return {
      status: 200,
      body: {
        status: "cancelled",
        sessionStatus: toStr(result.session_status, "cancelled"),
        releasedBytes: toNum(result.released_bytes),
        storageCleanupFailed,
      },
    };
  }

  async function handleGetDownloadUrl(caller: CallerLike, body: Record<string, unknown>): Promise<HandlerResult> {
    if (!isUuid(body.mediaId)) {
      return fail(400, "invalid_media_id", "Media ID is not valid.");
    }
    const mediaId = String(body.mediaId).trim().toLowerCase();
    const media = await store.getMedia(mediaId);
    if (!media) return fail(404, "media_not_found", "Media not found.");
    // Cross-organization access looks exactly like a missing media object.
    if (!canAccessOrganization(caller, media.organizationId)) {
      return fail(404, "media_not_found", "Media not found.");
    }

    const variant = body.variant === "original" ? "original" : "thumbnail";
    const objectKey = variant === "original" ? media.objectKey : media.thumbnailObjectKey;
    if (!objectKey) return fail(404, "variant_not_found", "This media does not have that version.");

    const { row: providerRow, provider, providerType } = await resolveProvider(media.organizationId);
    if (!providerRow || !provider) return providerUnavailable(providerRow, providerType);

    const signed = await provider.createDownloadUrl(objectKey, DOWNLOAD_URL_TTL_SECONDS, now());
    return {
      status: 200,
      body: {
        status: "ok",
        mediaId: media.id,
        variant,
        url: signed.url,
        expiresAt: signed.expiresAt,
        contentType: variant === "original" ? media.contentType : ALLOWED_CONTENT_TYPE,
        fileSizeBytes: variant === "original" ? media.fileSizeBytes : media.thumbnailSizeBytes,
        originalFilename: media.originalFilename,
      },
    };
  }

  async function handleListMedia(caller: CallerLike, body: Record<string, unknown>): Promise<HandlerResult> {
    const isPlatformAdmin = isPlatformAdminCaller(caller);
    let targetOrg = caller.orgId;
    if (isPlatformAdmin && typeof body.orgId === "string" && body.orgId.trim()) {
      targetOrg = assertSafeOrganizationId(body.orgId.trim());
    }
    if (!targetOrg) {
      return fail(403, "organization_missing", "Your account is not linked to a shop.");
    }
    if (!canAccessOrganization(caller, targetOrg)) {
      return fail(404, "organization_missing", "Shop not found.");
    }

    let category: string | null = null;
    if (typeof body.category === "string" && body.category.trim()) {
      if (!(MEDIA_CATEGORIES as readonly string[]).includes(body.category.trim())) {
        return fail(400, "invalid_category", "Media type is not supported.");
      }
      category = body.category.trim();
    }
    let entityId: string | null = null;
    if (typeof body.entityId === "string" && body.entityId.trim()) {
      if (!isSafePathId(body.entityId.trim())) {
        return fail(400, "invalid_entity_id", "Record ID is not valid.");
      }
      entityId = body.entityId.trim();
    }

    const rawLimit = toNum(body.limit, 100);
    const rawOffset = toNum(body.offset, 0);
    const limit = Math.max(1, Math.min(200, Math.floor(rawLimit)));
    const offset = Math.max(0, Math.floor(rawOffset));

    const rows = await store.listMedia(targetOrg, { category, entityId, limit, offset });
    const { provider } = await resolveProvider(targetOrg);
    const current = now();
    const media: Array<Record<string, unknown>> = [];
    for (const row of rows) {
      let thumbnailUrl: string | null = null;
      let thumbnailUrlExpiresAt: string | null = null;
      if (provider && row.thumbnailObjectKey) {
        try {
          const signed = await provider.createDownloadUrl(
            row.thumbnailObjectKey,
            DOWNLOAD_URL_TTL_SECONDS,
            current,
          );
          thumbnailUrl = signed.url;
          thumbnailUrlExpiresAt = signed.expiresAt;
        } catch (_error) {
          thumbnailUrl = null;
        }
      }
      media.push({ ...mediaJson(row), thumbnailUrl, thumbnailUrlExpiresAt });
    }
    return {
      status: 200,
      body: { status: "ok", organizationId: targetOrg, count: media.length, media },
    };
  }

  async function handleStorageStatus(caller: CallerLike, body: Record<string, unknown>): Promise<HandlerResult> {
    const isPlatformAdmin = isPlatformAdminCaller(caller);
    let targetOrg = caller.orgId;
    if (isPlatformAdmin && typeof body.orgId === "string" && body.orgId.trim()) {
      targetOrg = assertSafeOrganizationId(body.orgId.trim());
    }
    if (!targetOrg) {
      return fail(403, "organization_missing", "Your account is not linked to a shop.");
    }
    if (!canAccessOrganization(caller, targetOrg)) {
      return fail(404, "organization_missing", "Shop not found.");
    }

    const usage = await store.getUsage(targetOrg);
    if (!usage) return fail(404, "organization_missing", "Shop not found.");
    const objectCount = await store.countMedia(targetOrg);
    const { row: providerRow } = await resolveProvider(targetOrg);
    const remaining = Math.max(0, usage.quotaBytes - usage.usedBytes - usage.reservedBytes);
    return {
      status: 200,
      body: {
        status: "ok",
        organizationId: targetOrg,
        storageQuotaBytes: usage.quotaBytes,
        storageUsedBytes: usage.usedBytes,
        storageReservedBytes: usage.reservedBytes,
        storageRemainingBytes: remaining,
        percentageUsed: percentageUsed(usage.usedBytes, usage.quotaBytes),
        warningLevel: warningLevel(usage.usedBytes, usage.quotaBytes),
        uploadsDisabled: usage.uploadsDisabled,
        lastReconciledAt: usage.lastReconciledAt,
        objectCount,
        providerType: providerRow?.providerType ?? "cloudflare_r2",
        providerConfigured: Boolean(deps.providers.get(providerRow?.providerType ?? "cloudflare_r2")),
      },
    };
  }

  async function handleDeleteMedia(caller: CallerLike, body: Record<string, unknown>): Promise<HandlerResult> {
    if (!isUuid(body.mediaId)) {
      return fail(400, "invalid_media_id", "Media ID is not valid.");
    }
    const mediaId = String(body.mediaId).trim().toLowerCase();
    const media = await store.getMedia(mediaId);
    if (!media) {
      return { status: 200, body: { status: "deleted", deleted: true, alreadyDeleted: true, releasedBytes: 0 } };
    }
    if (!canAccessOrganization(caller, media.organizationId)) {
      return fail(404, "media_not_found", "Media not found.");
    }
    if (!canDeleteMedia(caller, media)) {
      return fail(403, "not_allowed", "Only the uploader or a shop admin can delete this media.");
    }

    const { row: providerRow, provider, providerType } = await resolveProvider(media.organizationId);
    if (!providerRow || !provider) return providerUnavailable(providerRow, providerType);

    try {
      await provider.deleteObject(media.objectKey);
      if (media.thumbnailObjectKey) await provider.deleteObject(media.thumbnailObjectKey);
    } catch (_error) {
      await store.logAudit({
        organizationId: media.organizationId,
        actorId: caller.id,
        actorRole: isPlatformAdminCaller(caller) ? "platform_admin" : caller.role,
        action: "delete_storage_failed",
        mediaId: media.id,
        objectKey: media.objectKey,
        details: {},
      });
      return fail(502, "storage_delete_failed", "Could not delete the stored file. Try again.");
    }

    const removed = await store.deleteRecord(
      media.id,
      media.organizationId,
      caller.id,
      isPlatformAdminCaller(caller) ? "platform_admin" : caller.role,
    );
    const removedStatus = toStr(removed.status);
    if (removedStatus !== "ok" && removedStatus !== "not_found") {
      throw new Error(`Unexpected delete result: ${removedStatus}`);
    }
    return {
      status: 200,
      body: {
        status: "deleted",
        deleted: true,
        alreadyDeleted: removedStatus === "not_found",
        releasedBytes: toNum(removed.released_bytes),
        mediaId: media.id,
      },
    };
  }

  async function handleAdminReconcile(caller: CallerLike, body: Record<string, unknown>): Promise<HandlerResult> {
    if (!isPlatformAdminCaller(caller)) {
      return fail(403, "platform_admin_only", "Only platform admins can reconcile storage.");
    }
    const orgId = assertSafeOrganizationId(body.orgId);
    const usage = await store.getUsage(orgId);
    if (!usage) return fail(404, "organization_missing", "Shop not found.");

    const cleanupOrphans = body.cleanupOrphans === true;
    const rawGrace = toNum(body.graceHours, DEFAULT_ORPHAN_GRACE_HOURS);
    const graceHours = Math.max(0, Math.min(720, rawGrace));

    const expiredCount = await store.expireSessions(orgId);
    const dbReconcile = await store.reconcileUsage(orgId);
    if (toStr(dbReconcile.status) !== "ok") {
      return fail(404, "organization_missing", "Shop not found.");
    }

    const current = now();
    const { row: providerRow, provider, providerType } = await resolveProvider(orgId);
    const reconciledAt = toStr(dbReconcile.reconciled_at, current.toISOString());

    if (!providerRow || !provider) {
      const result = providerUnavailable(providerRow, providerType);
      await store.logAudit({
        organizationId: orgId,
        actorId: caller.id,
        actorRole: "platform_admin",
        action: "reconcile_completed",
        details: {
          storage_check: "skipped",
          reason: toStr(result.body.code),
          expired_sessions: expiredCount,
          total_actual_bytes: null,
          used_after_bytes: toNum(dbReconcile.used_after_bytes),
          reserved_after_bytes: toNum(dbReconcile.reserved_after_bytes),
          reconciled_at: reconciledAt,
        },
      });
      return {
        status: 200,
        body: {
          status: "ok",
          organizationId: orgId,
          storageCheck: "skipped",
          warning: providerType === "cloudflare_r2" || providerType === "s3_compatible"
            ? "Storage credentials are not configured on the server. Database usage was reconciled only."
            : "This storage provider is not available yet. Database usage was reconciled only.",
          expiredSessions: expiredCount,
          usage: {
            quotaBytes: toNum(dbReconcile.storage_quota_bytes),
            usedBeforeBytes: toNum(dbReconcile.used_before_bytes),
            usedAfterBytes: toNum(dbReconcile.used_after_bytes),
            reservedBeforeBytes: toNum(dbReconcile.reserved_before_bytes),
            reservedAfterBytes: toNum(dbReconcile.reserved_after_bytes),
            reconciledAt,
          },
          orphanObjectKeys: [],
          missingObjectKeys: [],
          sizeMismatchObjectKeys: [],
          sizeMismatches: [],
          cleanedObjectKeys: [],
          failedCleanupObjectKeys: [],
          checkedObjectCount: 0,
          totalActualBytes: null,
        },
      };
    }

    const prefix = `shops/${orgId}/`;
    let listed: Awaited<ReturnType<StorageProvider["listObjects"]>> = [];
    let listError: string | null = null;
    let totalActualBytes: number | null = null;
    try {
      listed = await provider.listObjects(prefix);
      totalActualBytes = listed.reduce((sum, item) => sum + item.size, 0);
    } catch (_error) {
      listError = "Could not list stored objects for the orphan check.";
    }

    const storedKeys = new Set(listed.map((item) => item.key));
    const byKey = new Map(listed.map((item) => [item.key, item]));
    const dbKeys = new Set(await store.listActiveObjectKeys(orgId));

    // Compare stored sizes with media_objects accounting. This catches
    // out-of-band overwrites that cannot happen through the API (final keys
    // are never presigned) and is reported without deleting anything.
    let sizeEntries: Awaited<ReturnType<MediaStore["listMediaObjectSizes"]>> = [];
    if (!listError) {
      try {
        sizeEntries = await store.listMediaObjectSizes(orgId);
      } catch (_error) {
        listError = "Could not verify stored object sizes during reconciliation.";
      }
    }
    const sizeMismatchKeys: string[] = [];
    const sizeMismatchDetails: Array<{ key: string; storedBytes: number; recordedBytes: number }> = [];
    if (!listError) {
      for (const entry of sizeEntries) {
        const storedOriginal = byKey.get(entry.objectKey);
        if (storedOriginal && storedOriginal.size !== entry.fileSizeBytes) {
          sizeMismatchKeys.push(entry.objectKey);
          sizeMismatchDetails.push({
            key: entry.objectKey,
            storedBytes: storedOriginal.size,
            recordedBytes: entry.fileSizeBytes,
          });
        }
        if (entry.thumbnailObjectKey) {
          const storedThumb = byKey.get(entry.thumbnailObjectKey);
          if (storedThumb && storedThumb.size !== entry.thumbnailSizeBytes) {
            sizeMismatchKeys.push(entry.thumbnailObjectKey);
            sizeMismatchDetails.push({
              key: entry.thumbnailObjectKey,
              storedBytes: storedThumb.size,
              recordedBytes: entry.thumbnailSizeBytes,
            });
          }
        }
      }
    }

    const orphanKeys = listError ? [] : [...storedKeys].filter((key) => !dbKeys.has(key)).sort();
    // "Missing" only applies to keys a finalized media row expects to exist.
    // Reserved final keys of a pending session are not expected in storage
    // until the server copies the staged objects, so they are protected from
    // orphan cleanup via dbKeys but are not reported as missing.
    const expectedMediaKeys = new Set<string>();
    for (const entry of sizeEntries) {
      expectedMediaKeys.add(entry.objectKey);
      if (entry.thumbnailObjectKey) expectedMediaKeys.add(entry.thumbnailObjectKey);
    }
    const missingKeys = listError ? [] : [...expectedMediaKeys].filter((key) => !storedKeys.has(key)).sort();

    const cleanedKeys: string[] = [];
    const failedCleanupKeys: string[] = [];
    if (cleanupOrphans && orphanKeys.length > 0) {
      const cutoffMs = current.getTime() - graceHours * 60 * 60 * 1000;
      for (const key of orphanKeys) {
        const info = byKey.get(key);
        const modifiedMs = info?.lastModified ? Date.parse(info.lastModified) : NaN;
        const oldEnough = Number.isFinite(modifiedMs)
          ? modifiedMs <= cutoffMs
          : graceHours === 0;
        if (!oldEnough) continue;
        try {
          await provider.deleteObject(key);
          cleanedKeys.push(key);
        } catch (_error) {
          failedCleanupKeys.push(key);
        }
      }
    }

    await store.logAudit({
      organizationId: orgId,
      actorId: caller.id,
      actorRole: "platform_admin",
      action: "reconcile_completed",
      details: {
        storage_check: listError ? "list_failed" : "ok",
        expired_sessions: expiredCount,
        checked_objects: listed.length,
        total_actual_bytes: totalActualBytes,
        orphan_count: orphanKeys.length,
        missing_count: missingKeys.length,
        size_mismatch_count: sizeMismatchKeys.length,
        size_mismatch_keys: sizeMismatchKeys.slice(0, 100),
        size_mismatch_details: sizeMismatchDetails.slice(0, 100),
        orphan_keys: orphanKeys.slice(0, 100),
        missing_keys: missingKeys.slice(0, 100),
        cleaned_count: cleanedKeys.length,
        cleaned_keys: cleanedKeys.slice(0, 100),
        failed_cleanup_count: failedCleanupKeys.length,
        failed_cleanup_keys: failedCleanupKeys.slice(0, 100),
        used_before_bytes: toNum(dbReconcile.used_before_bytes),
        used_after_bytes: toNum(dbReconcile.used_after_bytes),
        reserved_after_bytes: toNum(dbReconcile.reserved_after_bytes),
        reconciled_at: reconciledAt,
      },
    });

    return {
      status: 200,
      body: {
        status: "ok",
        organizationId: orgId,
        storageCheck: listError ? "list_failed" : "ok",
        ...(listError ? { warning: listError } : {}),
        expiredSessions: expiredCount,
        usage: {
          quotaBytes: toNum(dbReconcile.storage_quota_bytes),
          usedBeforeBytes: toNum(dbReconcile.used_before_bytes),
          usedAfterBytes: toNum(dbReconcile.used_after_bytes),
          reservedBeforeBytes: toNum(dbReconcile.reserved_before_bytes),
          reservedAfterBytes: toNum(dbReconcile.reserved_after_bytes),
          reconciledAt,
        },
        orphanObjectKeys: orphanKeys,
        missingObjectKeys: missingKeys,
        sizeMismatchObjectKeys: sizeMismatchKeys,
        sizeMismatches: sizeMismatchDetails,
        cleanedObjectKeys: cleanedKeys,
        failedCleanupObjectKeys: failedCleanupKeys,
        checkedObjectCount: listed.length,
        totalActualBytes,
      },
    };
  }

  async function handle(callerUserId: string, rawBody: unknown): Promise<HandlerResult> {
    if (!rawBody || typeof rawBody !== "object" || Array.isArray(rawBody)) {
      return fail(400, "invalid_request", "Request body must be a JSON object.");
    }
    const body = rawBody as Record<string, unknown>;
    const action = typeof body.action === "string" ? body.action.trim() : "";

    const profile = await store.getCallerProfile(callerUserId);
    if (!profile || profile.isDeleted) {
      return fail(403, "account_inactive", "This account is not active.");
    }
    const caller: CallerLike = {
      id: profile.id,
      orgId: profile.orgId,
      role: profile.role,
      isDeleted: profile.isDeleted,
    };

    try {
      switch (action) {
        case "request-upload":
          return await handleRequestUpload(caller, body);
        case "finalize-upload":
          return await handleFinalizeUpload(caller, body);
        case "abort-upload":
          return await handleAbortUpload(caller, body);
        case "get-download-url":
          return await handleGetDownloadUrl(caller, body);
        case "list-media":
          return await handleListMedia(caller, body);
        case "storage-status":
          return await handleStorageStatus(caller, body);
        case "delete-media":
          return await handleDeleteMedia(caller, body);
        case "admin-reconcile":
          return await handleAdminReconcile(caller, body);
        default:
          return fail(400, "unknown_action", "Unknown storage action.");
      }
    } catch (error) {
      if (error instanceof ApiError) {
        return fail(error.status, error.code, error.message, error.extra);
      }
      throw error;
    }
  }

  return { handle };
}
