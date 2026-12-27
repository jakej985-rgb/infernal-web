// Request handler for the media-storage Edge Function.
//
// Security invariants enforced here:
//   * Server-controlled storage-class routing (portfolio vs private_media;
//     artist_portfolio follows portfolio per D1). NEVER instantiates
//     private_document or id_scan buckets.
//   * Immutable provider resolution for existing objects & sessions.
//   * Atomic finalize-vs-abort lock (beginFinalize / finalizingToken) +
//     If-None-Match: * on final copy; abort/expiry only delete staging keys (V-03).
//   * Replacement ownership & category/entity validation (V-04).
//   * Signed Content-Length on presigned PUT URLs (V-05).
//   * Platform 'su' denied on content endpoints; allowed only on storage-status
//     and admin-reconcile (V-06).
//   * Request fingerprint idempotency & pending upload limits (V-07).
//   * Fail-closed audit logging BEFORE issuing signed download URLs (V-11).
//   * Entity ownership checks against clients/appointments/users (V-13).
//   * Cross-provider cleanup on replacement & per-bucket reconcile (V-14).

import {
  isAllowedNewUploadBinding,
  resolveProviderForExistingObject,
  resolveProviderForNewUpload,
} from "../shared/storage/routing.ts";
import type {
  BucketRegistry,
  StorageClass,
  StorageProviderRowLike,
} from "../shared/storage/routing.ts";
import type { VerifiedStorageCallerContext } from "../shared/storage/broker_routing.ts";
import { sha256Hex } from "../shared/storage/sigv4.ts";
import { StorageProviderError } from "./provider.ts";
import type { ProviderRegistry, StorageProvider } from "./provider.ts";
import type {
  AuditEntry,
  MediaRow,
  MediaStore,
  SessionRow,
  StorageProviderRow,
} from "./store.ts";
import {
  ALLOWED_CONTENT_TYPE,
  ApiError,
  assertAllowedMediaKeys,
  assertSafeOrganizationId,
  buildObjectKeys,
  canAccessMediaContent,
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
  storageClassForCategory,
  UPLOAD_SESSION_TTL_SECONDS,
  UPLOAD_URL_TTL_SECONDS,
  warningLevel,
} from "./validation.ts";
import type { CallerLike, MediaCategory } from "./validation.ts";

export type HandlerResult = {
  status: number;
  body: Record<string, unknown>;
};

export type MediaHandlerDeps = {
  store: MediaStore;
  providers: ProviderRegistry;
  providersForContext?: (
    context: VerifiedStorageCallerContext,
    options: { isExistingObject: boolean },
  ) => BucketRegistry;
  isProviderConfigured?: (input: {
    providerType: string;
    bucketKey: string;
    organizationId: string;
    storageClass: StorageClass;
  }) => boolean;
  isBrokerBucketForOrg?: (
    organizationId: string,
    bucketKey: string,
    storageClass: StorageClass,
  ) => boolean;
  reconcileProviderForOrg?: (input: {
    actorId: string;
    role: string;
    organizationId: string;
    bucketKey: string;
    storageClass: "portfolio" | "private_media";
  }) => StorageProvider | null;
  now?: () => Date;
  randomId?: () => string;
};

const FINALIZE_ALLOWED_KEYS = new Set(["action", "sessionId"]);
const ABORT_ALLOWED_KEYS = new Set(["action", "sessionId", "reason"]);
const DOWNLOAD_ALLOWED_KEYS = new Set(["action", "mediaId", "variant"]);
const LIST_ALLOWED_KEYS = new Set(["action", "category", "entityId", "limit", "offset"]);
const STATUS_ALLOWED_KEYS = new Set(["action", "orgId"]);
const DELETE_ALLOWED_KEYS = new Set(["action", "mediaId"]);
const TAG_ALLOWED_KEYS = new Set(["action", "mediaId", "entityId"]);
const RECONCILE_ALLOWED_KEYS = new Set(["action", "orgId", "cleanupOrphans", "graceHours"]);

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

function toRouteRow(row: StorageProviderRow | null, fallbackClass: StorageClass): StorageProviderRowLike | null {
  if (!row) return null;
  return {
    id: row.id,
    organizationId: row.organizationId,
    providerType: row.providerType,
    storageClass: row.storageClass ?? fallbackClass,
    bucketKey: row.bucketKey ?? "private_media",
    isActive: row.isActive,
    allowNewUploads: row.allowNewUploads ?? row.isActive,
    decommissionedAt: row.decommissionedAt ?? null,
  };
}

function mediaJson(row: MediaRow) {
  return {
    id: row.id,
    organizationId: row.organizationId,
    uploadedBy: row.uploadedBy,
    providerId: row.providerId,
    storageClass: row.storageClass ?? storageClassForCategory(row.mediaCategory as MediaCategory),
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

  function registryFor(
    caller: CallerLike | undefined,
    orgId: string,
    storageClass: StorageClass,
    isExistingObject: boolean,
  ): BucketRegistry {
    if (!deps.providersForContext || !caller || !caller.orgId || caller.orgId !== orgId) {
      return deps.providers;
    }
    return deps.providersForContext(
      {
        authVerified: true,
        userId: caller.id,
        organizationId: orgId,
        membershipVerified: true,
        role: caller.role,
        storageClass,
      },
      { isExistingObject },
    );
  }

  async function resolveNewUploadProvider(
    orgId: string,
    storageClass: StorageClass,
    caller?: CallerLike,
  ) {
    const rawRow = await store.getActiveProvider(orgId, storageClass);
    const routeRow = toRouteRow(rawRow, storageClass);
    return resolveProviderForNewUpload(
      registryFor(caller, orgId, storageClass, false),
      routeRow,
      storageClass,
    );
  }

  async function resolveExistingProvider(record: {
    organizationId: string;
    providerId: string | null;
    providerType?: string;
    storageClass?: StorageClass;
    bucketKey?: string;
    mediaCategory: string;
    objectKey: string;
  }, caller?: CallerLike) {
    const storageClass = record.storageClass ??
      storageClassForCategory(record.mediaCategory as MediaCategory);
    const providerRow = record.providerId && store.getProviderById
      ? await store.getProviderById(record.organizationId, record.providerId)
      : null;

    if (!record.providerId) {
      return {
        ok: false as const,
        status: 409,
        code: "provider_not_configured" as const,
        message: "This media record is missing its storage provider binding.",
      };
    }

    const providerType = record.providerType ?? providerRow?.providerType ?? "cloudflare_r2";
    const bucketKey = record.bucketKey ?? providerRow?.bucketKey ?? "private_media";
    return resolveProviderForExistingObject(
      registryFor(caller, record.organizationId, storageClass, true),
      {
        organizationId: record.organizationId,
        storageClass,
        providerId: record.providerId,
        providerType,
        bucketKey,
        objectKey: record.objectKey,
      },
      toRouteRow(providerRow, storageClass),
    );
  }

  async function requireAudit(entry: AuditEntry): Promise<boolean> {
    try {
      if (store.logAuditOrThrow) {
        await store.logAuditOrThrow(entry);
      } else {
        await store.logAudit(entry);
      }
      return true;
    } catch {
      return false;
    }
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
      } catch {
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
    if (isPlatformAdminCaller(caller)) {
      return fail(403, "platform_admin_denied", "Platform admins cannot upload shop media.");
    }
    if (!caller.orgId) {
      return fail(403, "organization_missing", "Your account is not linked to a shop.");
    }
    const org = await store.getOrganization(caller.orgId);
    if (!org) return fail(404, "organization_missing", "Shop not found.");

    // V-13: verify entity ownership inside caller's org before reserving quota.
    const resolvedEntityId = input.category === "artist_portfolio"
      ? (input.entityId ?? caller.id)
      : input.entityId;
    if (
      resolvedEntityId &&
      store.verifyEntityOwnership &&
      (input.category === "client_photo" ||
        input.category === "appointment_image" ||
        input.category === "artist_portfolio")
    ) {
      const owned = await store.verifyEntityOwnership(org.id, input.category, resolvedEntityId);
      if (!owned) {
        return fail(404, "entity_not_found", "Referenced record was not found in this shop.");
      }
    }

    // V-04: preflight replacement ownership and category/entity match.
    if (input.replacesMediaId) {
      const existing = await store.getMedia(input.replacesMediaId);
      if (!existing || existing.organizationId !== org.id) {
        return fail(404, "replacement_not_found", "The media file to replace was not found.");
      }
      if (!canDeleteMedia(caller, existing)) {
        return fail(403, "replacement_not_allowed", "You do not have permission to replace this media file.");
      }
      if (existing.mediaCategory !== input.category || existing.entityId !== resolvedEntityId) {
        return fail(409, "replacement_mismatch", "Replacement media must match category and target record.");
      }
    }

    const storageClass = storageClassForCategory(input.category);
    const newRoute = await resolveNewUploadProvider(org.id, storageClass, caller);
    if (!newRoute.ok || !newRoute.row) {
      return fail(
        newRoute.ok ? 409 : newRoute.status,
        newRoute.ok ? "provider_not_configured" : newRoute.code,
        newRoute.ok ? "No storage provider is configured for this shop." : newRoute.message,
      );
    }

    const mediaId = randomId().toLowerCase();
    const keys = buildObjectKeys({
      category: input.category,
      organizationId: org.id,
      mediaId,
      entityId: input.entityId,
      userId: caller.id,
    });
    const current = now();
    const sessionExpiresAt = new Date(current.getTime() + UPLOAD_SESSION_TTL_SECONDS * 1000).toISOString();
    const requestFingerprint = await sha256Hex(
      [
        input.category,
        keys.entityId ?? "",
        input.contentType,
        String(input.fileSizeBytes),
        String(input.thumbnailSizeBytes),
        input.replacesMediaId ?? "",
      ].join("|"),
    );

    const reserved = await store.reserveUpload({
      organizationId: org.id,
      userId: caller.id,
      providerId: newRoute.row.id,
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
      requestFingerprint,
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
    if (status === "idempotency_conflict") {
      return fail(409, "idempotency_conflict", "Upload request key was already used with different parameters.");
    }
    if (status === "too_many_pending_uploads") {
      return fail(429, "too_many_pending_uploads", "Too many pending uploads. Finish or cancel existing uploads first.");
    }
    if (status === "finalizing") {
      return fail(409, "upload_finalizing", "This upload is currently being finalized.");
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
    if (status === "replacement_not_allowed") {
      return fail(403, "replacement_not_allowed", "You do not have permission to replace this media file.");
    }
    if (status === "replacement_mismatch") {
      return fail(409, "replacement_mismatch", "Replacement media must match category and target record.");
    }
    if (status === "replacement_in_progress") {
      return fail(409, "replacement_in_progress", "Another replacement of this media file is already in progress.");
    }
    if (status === "organization_missing") {
      return fail(404, "organization_missing", "Shop not found.");
    }
    if (status === "provider_not_configured") {
      return fail(409, "provider_not_configured", "No storage provider is configured for this storage class.");
    }
    if (status !== "ok" && status !== "idempotent") {
      throw new Error(`Unexpected reservation result: ${status}`);
    }

    const sessionId = toStr(reserved.session_id);
    const objectKey = toStr(reserved.object_key, keys.objectKey);
    const thumbnailKey = toStr(reserved.thumbnail_object_key, keys.thumbnailObjectKey);
    const resolvedMediaId = toStr(reserved.media_id, mediaId);

    // On idempotent replay, honor the session's immutable provider binding.
    let targetProvider = newRoute.provider;
    if (status === "idempotent" && typeof reserved.provider_id === "string" && reserved.provider_id) {
      const existingResolved = await resolveExistingProvider({
        organizationId: org.id,
        providerId: reserved.provider_id,
        providerType: typeof reserved.provider_type === "string" ? reserved.provider_type : undefined,
        storageClass: typeof reserved.storage_class === "string"
          ? reserved.storage_class as StorageClass
          : storageClass,
        bucketKey: typeof reserved.bucket_key === "string" ? reserved.bucket_key : undefined,
        mediaCategory: toStr(reserved.media_category, input.category),
        objectKey,
      }, caller);
      if (!existingResolved.ok) {
        return fail(existingResolved.status, existingResolved.code, existingResolved.message);
      }
      targetProvider = existingResolved.provider;
    }

    const stagingOriginalKey = stagingObjectKey(org.id, sessionId, "original");
    const stagingThumbnailKey = stagingObjectKey(org.id, sessionId, "thumbnail");

    // V-05: bind Content-Length into SigV4 signed headers.
    let upload: Awaited<ReturnType<StorageProvider["createUploadUrl"]>>;
    let thumbnailUpload: Awaited<ReturnType<StorageProvider["createUploadUrl"]>>;
    try {
      upload = await targetProvider.createUploadUrl(
        stagingOriginalKey,
        ALLOWED_CONTENT_TYPE,
        UPLOAD_URL_TTL_SECONDS,
        current,
        { contentLengthBytes: input.fileSizeBytes },
      );
      thumbnailUpload = await targetProvider.createUploadUrl(
        stagingThumbnailKey,
        ALLOWED_CONTENT_TYPE,
        UPLOAD_URL_TTL_SECONDS,
        current,
        { contentLengthBytes: input.thumbnailSizeBytes },
      );
    } catch (error) {
      await store.failUpload(
        sessionId,
        "Could not create the upload authorization.",
        "failed",
        null,
        caller.id,
        caller.role,
      );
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
        signedContentLengthBytes: input.fileSizeBytes,
        uploadUrlExpiresAt: upload.expiresAt,
        thumbnailUploadUrl: thumbnailUpload.url,
        thumbnailUploadHeaders: { "Content-Type": ALLOWED_CONTENT_TYPE },
        signedThumbnailContentLengthBytes: input.thumbnailSizeBytes,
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
    assertAllowedMediaKeys(body, FINALIZE_ALLOWED_KEYS);
    if (!isUuid(body.sessionId)) {
      return fail(400, "invalid_session_id", "Upload session ID is not valid.");
    }
    const sessionId = String(body.sessionId).trim().toLowerCase();
    // A-07: Deny platform su before querying session state (prevents existence oracle).
    if (isPlatformAdminCaller(caller)) {
      return fail(403, "platform_admin_denied", "Platform admins cannot finalize shop media uploads.");
    }
    let session = await store.getUploadSession(sessionId);
    if (!session) return fail(404, "session_not_found", "Upload session not found.");
    if (!canAccessMediaContent(caller, session.organizationId)) {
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
    const stagingKeys = [stagingOriginalKey, stagingThumbnailKey];

    // V-03: Atomically claim pending -> finalizing so concurrent abort/finalize cannot collide.
    let finalizingToken: string | null = null;
    if (store.beginFinalize) {
      const claim = await store.beginFinalize(session.id, caller.id);
      const claimStatus = toStr(claim.status);
      if (claimStatus === "completed") {
        const actualOriginal = toNum(claim.actual_size_bytes, session.actualSizeBytes ?? session.expectedSizeBytes);
        const actualThumbnail = toNum(
          claim.actual_thumbnail_size_bytes,
          session.actualThumbnailSizeBytes ?? session.expectedThumbnailSizeBytes,
        );
        return {
          status: 200,
          body: {
            status: "uploaded",
            alreadyFinalized: true,
            mediaId: toStr(claim.media_id, session.mediaId),
            fileSizeBytes: actualOriginal,
            thumbnailSizeBytes: actualThumbnail,
            totalSizeBytes: actualOriginal + actualThumbnail,
          },
        };
      }
      if (claimStatus === "finalizing") {
        return fail(409, "upload_finalizing", "This upload is currently being finalized.");
      }
      if (claimStatus === "uploads_disabled") {
        return fail(403, "uploads_disabled", "Uploads are disabled for this shop by a platform admin.");
      }
      if (claimStatus === "expired") {
        const staleResolved = await resolveExistingProvider(session, caller);
        if (staleResolved.ok) {
          await deleteStorageObjects(staleResolved.provider, stagingKeys, caller, false, {
            organizationId: session.organizationId,
            mediaId: session.mediaId,
            reason: "session_expired",
          });
        }
        return fail(409, "invalid_session_state", "This upload session is no longer active.", {
          sessionStatus: "expired",
        });
      }
      if (claimStatus === "session_not_found") {
        return fail(404, "session_not_found", "Upload session not found.");
      }
      if (claimStatus !== "claimed") {
        // V-03: NEVER touch final keys for inactive/cancelled/failed sessions.
        const staleResolved = await resolveExistingProvider(session, caller);
        if (staleResolved.ok) {
          await deleteStorageObjects(staleResolved.provider, stagingKeys, caller, false, {
            organizationId: session.organizationId,
            mediaId: session.mediaId,
            reason: `session_${toStr(claim.session_status, session.status)}`,
          });
        }
        return fail(409, "invalid_session_state", "This upload session is no longer active.", {
          sessionStatus: toStr(claim.session_status, session.status),
        });
      }
      finalizingToken = toStr(claim.finalizing_token) || null;
      if (!finalizingToken) {
        return fail(500, "internal_error", "Could not acquire upload finalization lock.");
      }
    } else {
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
        const staleResolved = await resolveExistingProvider(session, caller);
        if (staleResolved.ok) {
          await deleteStorageObjects(staleResolved.provider, stagingKeys, caller, false, {
            organizationId: session.organizationId,
            mediaId: session.mediaId,
            reason: `session_${session.status}`,
          });
        }
        return fail(409, "invalid_session_state", "This upload session is no longer active.", {
          sessionStatus: session.status,
        });
      }
    }

    const releaseLock = async () => {
      if (finalizingToken && store.releaseFinalizeLock) {
        await store.releaseFinalizeLock(session!.id, finalizingToken);
      }
    };

    const resolved = await resolveExistingProvider(session, caller);
    if (!resolved.ok) {
      await releaseLock();
      return fail(resolved.status, resolved.code, resolved.message);
    }
    const provider = resolved.provider;

    const rejectUpload = async (
      status: number,
      code: string,
      message: string,
      reason: string,
      extra: Record<string, unknown> = {},
      deleteUncommittedFinalKeys = false,
    ): Promise<HandlerResult> => {
      const keysToDelete = deleteUncommittedFinalKeys && session!.thumbnailObjectKey
        ? [...stagingKeys, session!.objectKey, session!.thumbnailObjectKey]
        : stagingKeys;
      await deleteStorageObjects(
        provider,
        keysToDelete,
        caller,
        false,
        { organizationId: session!.organizationId, mediaId: session!.mediaId, reason: code },
      );
      await store.failUpload(session!.id, reason, "failed", finalizingToken, caller.id, caller.role);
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
    } catch {
      await releaseLock();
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
    if (originalSize !== session.expectedSizeBytes || thumbnailSize !== session.expectedThumbnailSizeBytes) {
      return await rejectUpload(422, "content_length_mismatch", "The uploaded file size does not match the reservation.", "Stored object size does not match reserved size.");
    }

    if (!originalHead.etag || !thumbnailHead.etag) {
      return await rejectUpload(
        422,
        "invalid_upload",
        "The stored file could not be verified. Upload it again.",
        "Stored object did not include an ETag for the copy precondition.",
      );
    }

    let originalPrefix: Uint8Array | null;
    let thumbnailPrefix: Uint8Array | null;
    try {
      originalPrefix = await provider.readPrefix(stagingOriginalKey, 16, { ifMatchEtag: originalHead.etag });
      thumbnailPrefix = await provider.readPrefix(stagingThumbnailKey, 16, { ifMatchEtag: thumbnailHead.etag });
    } catch (error) {
      if (error instanceof StorageProviderError && error.code === "read_precondition_failed") {
        return await rejectUpload(409, "upload_changed", "The uploaded file changed while it was being verified. Upload it again.", "Staged object changed during signature read.");
      }
      await releaseLock();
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

    try {
      await provider.copyObject(stagingOriginalKey, session.objectKey, {
        ifMatchEtag: originalHead.etag,
        ifNoneMatchStar: true,
        contentType: ALLOWED_CONTENT_TYPE,
        cacheControl: "no-store, private, max-age=0",
      });
      await provider.copyObject(stagingThumbnailKey, thumbnailKey, {
        ifMatchEtag: thumbnailHead.etag,
        ifNoneMatchStar: true,
        contentType: ALLOWED_CONTENT_TYPE,
        cacheControl: "no-store, private, max-age=0",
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
      await releaseLock();
      return fail(503, "storage_unavailable", "Could not store the uploaded file. Try again.");
    }

    let finalOriginalHead;
    let finalThumbnailHead;
    try {
      finalOriginalHead = await provider.headObject(session.objectKey);
      finalThumbnailHead = await provider.headObject(thumbnailKey);
    } catch {
      await releaseLock();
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
        {},
        true,
      );
    }

    const finalized = await store.finalizeUpload(
      session.id,
      originalSize,
      thumbnailSize,
      finalizingToken,
      caller.id,
      caller.role,
    );
    const finalStatus = toStr(finalized.status);

    if (finalStatus === "ok" || finalStatus === "completed") {
      await deleteStorageObjects(
        provider,
        stagingKeys,
        caller,
        false,
        { organizationId: session.organizationId, mediaId: session.mediaId, reason: "staging_cleanup" },
      );

      // V-14: delete replaced object from ITS original immutable provider/bucket.
      const replaced = Array.isArray(finalized.replaced_object_keys)
        ? (finalized.replaced_object_keys as unknown[]).filter(
          (key): key is string =>
            typeof key === "string" && key.length > 0 &&
            key !== session!.objectKey && key !== thumbnailKey,
        )
        : [];
      if (replaced.length > 0) {
        const replacedProviderId = typeof finalized.replaced_provider_id === "string"
          ? finalized.replaced_provider_id
          : session.providerId;
        const replacedProviderType = typeof finalized.replaced_provider_type === "string"
          ? finalized.replaced_provider_type
          : session.providerType;
        const replacedBucketKey = typeof finalized.replaced_bucket_key === "string"
          ? finalized.replaced_bucket_key
          : session.bucketKey;
        const oldResolved = replacedProviderId
          ? await resolveExistingProvider({
            organizationId: session.organizationId,
            providerId: replacedProviderId,
            providerType: replacedProviderType,
            storageClass: session.storageClass,
            bucketKey: replacedBucketKey,
            mediaCategory: session.mediaCategory,
            objectKey: replaced[0],
          }, caller)
          : { ok: false as const };
        const cleanupProvider = oldResolved.ok ? oldResolved.provider : null;
        for (const key of replaced) {
          if (!cleanupProvider) {
            await store.logAudit({
              organizationId: session.organizationId,
              actorId: caller.id,
              actorRole: caller.role,
              action: "replacement_cleanup_failed",
              mediaId: session.mediaId,
              objectKey: key,
              details: { session_id: session.id, reason: "old_provider_unavailable" },
            });
            continue;
          }
          try {
            await cleanupProvider.deleteObject(key);
          } catch {
            await store.logAudit({
              organizationId: session.organizationId,
              actorId: caller.id,
              actorRole: caller.role,
              action: "replacement_cleanup_failed",
              mediaId: session.mediaId,
              objectKey: key,
              details: { session_id: session.id },
            });
          }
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

    if (finalStatus === "uploads_disabled") {
      await deleteStorageObjects(
        provider,
        [session.objectKey, thumbnailKey],
        caller,
        false,
        { organizationId: session.organizationId, mediaId: session.mediaId, reason: "uploads_disabled" },
      );
      await releaseLock();
      return fail(403, "uploads_disabled", "Uploads are disabled for this shop by a platform admin.");
    }

    if (finalStatus === "quota_exceeded") {
      await deleteStorageObjects(
        provider,
        [...stagingKeys, session.objectKey, thumbnailKey],
        caller,
        false,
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
    if (finalStatus === "invalid_state" || finalStatus === "finalizing_token_mismatch") {
      // V-03: Only delete staging keys when we do not hold commit ownership.
      await deleteStorageObjects(
        provider,
        stagingKeys,
        caller,
        false,
        { organizationId: session.organizationId, mediaId: session.mediaId, reason: finalStatus },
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
    assertAllowedMediaKeys(body, ABORT_ALLOWED_KEYS);
    if (isPlatformAdminCaller(caller)) {
      return fail(403, "platform_admin_denied", "Platform admins cannot cancel shop media uploads.");
    }
    if (!isUuid(body.sessionId)) {
      return fail(400, "invalid_session_id", "Upload session ID is not valid.");
    }
    const sessionId = String(body.sessionId).trim().toLowerCase();
    const session = await store.getUploadSession(sessionId);
    // M1: Return indistinguishable 404 for nonexistent and cross-org sessions.
    if (!session || !canAccessMediaContent(caller, session.organizationId)) {
      return fail(404, "session_not_found", "Upload session not found.");
    }
    if (!canManageUploadSession(caller, session)) {
      return fail(403, "not_allowed", "You cannot cancel this upload.");
    }
    if (session.status === "completed") {
      return fail(409, "already_completed", "This upload already finished and cannot be cancelled.");
    }
    if (session.status === "finalizing") {
      return fail(409, "upload_finalizing", "This upload is currently being finalized and cannot be cancelled.");
    }

    const reason = typeof body.reason === "string" && body.reason.trim()
      ? body.reason.trim().slice(0, 300)
      : "Upload cancelled by user.";
    // V-03: Flip DB state FIRST so abort can never delete a finalized object.
    const result = await store.failUpload(session.id, reason, "cancelled", null, caller.id, caller.role);
    const resultStatus = toStr(result.status);
    if (resultStatus === "completed") {
      return fail(409, "already_completed", "This upload already finished and cannot be cancelled.");
    }
    if (resultStatus === "finalizing") {
      return fail(409, "upload_finalizing", "This upload is currently being finalized and cannot be cancelled.");
    }

    let storageCleanupFailed = false;
    if (session.status === "pending" || session.status === "uploaded") {
      const resolved = await resolveExistingProvider(session, caller);
      if (resolved.ok) {
        const cleaned = await deleteStorageObjects(
          resolved.provider,
          [
            stagingObjectKey(session.organizationId, session.id, "original"),
            stagingObjectKey(session.organizationId, session.id, "thumbnail"),
          ],
          caller,
          false,
          { organizationId: session.organizationId, mediaId: session.mediaId, reason: "upload_cancelled" },
        );
        storageCleanupFailed = !cleaned;
      } else {
        storageCleanupFailed = true;
      }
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
    assertAllowedMediaKeys(body, DOWNLOAD_ALLOWED_KEYS);
    if (isPlatformAdminCaller(caller)) {
      return fail(403, "platform_admin_denied", "Platform admins cannot access shop media content.");
    }
    if (!isUuid(body.mediaId)) {
      return fail(400, "invalid_media_id", "Media ID is not valid.");
    }
    const mediaId = String(body.mediaId).trim().toLowerCase();
    const media = await store.getMedia(mediaId);
    if (!media) return fail(404, "media_not_found", "Media not found.");
    if (!canAccessMediaContent(caller, media.organizationId)) {
      return fail(404, "media_not_found", "Media not found.");
    }

    const variant = body.variant === "original" ? "original" : "thumbnail";
    const objectKey = variant === "original" ? media.objectKey : media.thumbnailObjectKey;
    if (!objectKey) return fail(404, "variant_not_found", "This media does not have that version.");

    const resolved = await resolveExistingProvider(media, caller);
    if (!resolved.ok) return fail(resolved.status, resolved.code, resolved.message);

    // V-11: fail-closed audit BEFORE signing the download URL.
    const audited = await requireAudit({
      organizationId: media.organizationId,
      actorId: caller.id,
      actorRole: caller.role,
      action: "download_url_issued",
      mediaId: media.id,
      objectKey,
      details: { variant, media_category: media.mediaCategory },
    });
    if (!audited) {
      return fail(503, "audit_unavailable", "Unable to record download audit log.");
    }

    const signed = await resolved.provider.createDownloadUrl(
      objectKey,
      DOWNLOAD_URL_TTL_SECONDS,
      now(),
      {
        responseContentType: variant === "original" ? media.contentType : ALLOWED_CONTENT_TYPE,
        responseCacheControl: "private, no-store",
      },
    );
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
    assertAllowedMediaKeys(body, LIST_ALLOWED_KEYS);
    // V-06: platform 'su' cannot browse shop media content or receive signed thumbnail URLs.
    if (isPlatformAdminCaller(caller)) {
      return fail(403, "platform_admin_denied", "Platform admins cannot list shop media content.");
    }
    const targetOrg = caller.orgId;
    if (!targetOrg) {
      return fail(403, "organization_missing", "Your account is not linked to a shop.");
    }
    if (!canAccessMediaContent(caller, targetOrg)) {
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

    const audited = await requireAudit({
      organizationId: targetOrg,
      actorId: caller.id,
      actorRole: caller.role,
      action: "media_list_viewed",
      details: { category, count: rows.length, limit, offset },
    });
    if (!audited) {
      return fail(503, "audit_unavailable", "Unable to record media access audit log.");
    }

    const current = now();
    const media: Array<Record<string, unknown>> = [];
    for (const row of rows) {
      let thumbnailUrl: string | null = null;
      let thumbnailUrlExpiresAt: string | null = null;
      if (row.thumbnailObjectKey) {
        const resolved = await resolveExistingProvider(row, caller);
        if (resolved.ok) {
          try {
            const signed = await resolved.provider.createDownloadUrl(
              row.thumbnailObjectKey,
              DOWNLOAD_URL_TTL_SECONDS,
              current,
              {
                responseContentType: ALLOWED_CONTENT_TYPE,
                responseCacheControl: "private, no-store",
              },
            );
            thumbnailUrl = signed.url;
            thumbnailUrlExpiresAt = signed.expiresAt;
          } catch {
            thumbnailUrl = null;
          }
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
    assertAllowedMediaKeys(body, STATUS_ALLOWED_KEYS);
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
    const providerRow = await store.getActiveProvider(targetOrg, "private_media");
    const portfolioRow = await store.getActiveProvider(targetOrg, "portfolio");
    const portfolioRoute = toRouteRow(portfolioRow, "portfolio");
    const portfolioExternalReady = Boolean(
      portfolioRoute &&
        !portfolioRoute.decommissionedAt &&
        portfolioRoute.isActive &&
        portfolioRoute.allowNewUploads &&
        isAllowedNewUploadBinding("portfolio", portfolioRoute.providerType, portfolioRoute.bucketKey) &&
        (deps.isProviderConfigured
          ? deps.isProviderConfigured({
            providerType: portfolioRoute.providerType,
            bucketKey: portfolioRoute.bucketKey,
            organizationId: targetOrg,
            storageClass: "portfolio",
          })
          : Boolean(deps.providers.get(portfolioRoute.providerType, portfolioRoute.bucketKey))),
    );
    const remaining = Math.max(0, usage.quotaBytes - usage.usedBytes - usage.reservedBytes);
    const primaryType = providerRow?.providerType ?? "cloudflare_r2";
    const primaryBucketKey = providerRow?.bucketKey ?? "private_media";
    const primaryClass: StorageClass = "private_media";
    const providerConfigured = Boolean(
      providerRow && (deps.isProviderConfigured
        ? deps.isProviderConfigured({
          providerType: primaryType,
          bucketKey: primaryBucketKey,
          organizationId: targetOrg,
          storageClass: primaryClass,
        })
        : Boolean(deps.providers.get(primaryType, primaryBucketKey))),
    );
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
        providerType: primaryType,
        providerConfigured,
        portfolioExternalRequired: true,
        portfolioProviderConfigured: portfolioExternalReady,
      },
    };
  }

  async function handleTagMedia(caller: CallerLike, body: Record<string, unknown>): Promise<HandlerResult> {
    assertAllowedMediaKeys(body, TAG_ALLOWED_KEYS);
    if (isPlatformAdminCaller(caller)) {
      return fail(403, "platform_admin_denied", "Platform admins cannot modify shop media.");
    }
    if (!caller.orgId) {
      return fail(403, "organization_missing", "Your account is not linked to a shop.");
    }
    if (!isUuid(body.mediaId)) {
      return fail(400, "invalid_media_id", "Media ID is not valid.");
    }
    const mediaId = String(body.mediaId).trim().toLowerCase();
    const media = await store.getMedia(mediaId);
    if (!media || !canAccessMediaContent(caller, media.organizationId)) {
      return fail(404, "media_not_found", "Media not found.");
    }
    if (!canDeleteMedia(caller, media)) {
      return fail(403, "not_allowed", "Only the uploader or a shop admin can tag this media.");
    }
    if (media.mediaCategory !== "appointment_image") {
      return fail(400, "category_not_taggable", "Only stencils can be tagged to an appointment.");
    }
    const rawEntity = body.entityId;
    let nextEntityId: string | null = null;
    if (rawEntity !== undefined && rawEntity !== null && String(rawEntity).trim() !== "") {
      if (typeof rawEntity !== "string") {
        return fail(400, "invalid_entity_id", "Appointment ID is not valid.");
      }
      const trimmed = rawEntity.trim();
      if (!/^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$/.test(trimmed)) {
        return fail(400, "invalid_entity_id", "Appointment ID is not valid.");
      }
      if (store.verifyEntityOwnership) {
        const owned = await store.verifyEntityOwnership(media.organizationId, "appointment_image", trimmed);
        if (!owned) {
          return fail(404, "entity_not_found", "Referenced appointment was not found in this shop.");
        }
      }
      nextEntityId = trimmed;
    }
    if (!store.updateMediaEntity) {
      return fail(501, "tag_not_supported", "Tagging is not supported by this storage store.");
    }
    const updated = await store.updateMediaEntity(media.id, media.organizationId, nextEntityId);
    if (!updated) {
      return fail(404, "media_not_found", "Media not found.");
    }
    await store.logAudit({
      organizationId: media.organizationId,
      actorId: caller.id,
      actorRole: caller.role,
      action: "media_tagged",
      mediaId: media.id,
      objectKey: media.objectKey,
      details: { entity_id: nextEntityId },
    });
    return {
      status: 200,
      body: {
        status: "ok",
        mediaId: updated.id,
        entityId: updated.entityId,
      },
    };
  }

  async function handleDeleteMedia(caller: CallerLike, body: Record<string, unknown>): Promise<HandlerResult> {
    assertAllowedMediaKeys(body, DELETE_ALLOWED_KEYS);
    if (isPlatformAdminCaller(caller)) {
      return fail(403, "platform_admin_denied", "Platform admins cannot delete shop media content.");
    }
    if (!isUuid(body.mediaId)) {
      return fail(400, "invalid_media_id", "Media ID is not valid.");
    }
    const mediaId = String(body.mediaId).trim().toLowerCase();
    const media = await store.getMedia(mediaId);
    // M1: Return indistinguishable 404 for nonexistent and cross-org media.
    if (!media || !canAccessMediaContent(caller, media.organizationId)) {
      return fail(404, "media_not_found", "Media not found.");
    }
    if (!canDeleteMedia(caller, media)) {
      return fail(403, "not_allowed", "Only the uploader or a shop admin can delete this media.");
    }

    const resolved = await resolveExistingProvider(media, caller);
    if (!resolved.ok) return fail(resolved.status, resolved.code, resolved.message);

    try {
      await resolved.provider.deleteObject(media.objectKey);
      if (media.thumbnailObjectKey) await resolved.provider.deleteObject(media.thumbnailObjectKey);
    } catch {
      await store.logAudit({
        organizationId: media.organizationId,
        actorId: caller.id,
        actorRole: caller.role,
        action: "delete_storage_failed",
        mediaId: media.id,
        objectKey: media.objectKey,
        details: { bucket_key: resolved.bucketKey },
      });
      return fail(502, "storage_delete_failed", "Could not delete the stored file. Try again.");
    }

    const removed = await store.deleteRecord(
      media.id,
      media.organizationId,
      caller.id,
      caller.role,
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
    assertAllowedMediaKeys(body, RECONCILE_ALLOWED_KEYS);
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
    const reconciledAt = toStr(dbReconcile.reconciled_at, current.toISOString());

    // V-14: reconcile per distinct media/portfolio bucket configured for this org.
    // private_document and id_scan buckets are never touched by media-storage.
    const mediaProviders = store.listOrgProviders
      ? (await store.listOrgProviders(orgId)).filter(
        (p) => (p.storageClass === "portfolio" || p.storageClass === "private_media") && !p.decommissionedAt,
      )
      : (() => Promise.resolve([]))();
    const providerList = await mediaProviders;
    const distinctBuckets = new Map<string, {
      providerType: string;
      bucketKey: string;
      provider: StorageProvider;
      isBroker: boolean;
    }>();
    let skippedBrokerBucket = false;
    let hasBrokerBucket = false;
    const attachBrokerReconciler = (bucketKey: string, rowClass: StorageClass, providerType: string) => {
      if (rowClass !== "portfolio" && rowClass !== "private_media") {
        skippedBrokerBucket = true;
        return;
      }
      const reconciler = deps.reconcileProviderForOrg?.({
        actorId: caller.id,
        role: caller.role,
        organizationId: orgId,
        bucketKey,
        storageClass: rowClass,
      }) ?? null;
      if (!reconciler) {
        // Platform 'su' is excluded from content broker access (FORBIDDEN_CONTENT_ROLES).
        // Never silently fall back to legacy R2_* credentials for a broker-routed bucket.
        skippedBrokerBucket = true;
        return;
      }
      hasBrokerBucket = true;
      if (!distinctBuckets.has(bucketKey)) {
        distinctBuckets.set(bucketKey, { providerType, bucketKey, provider: reconciler, isBroker: true });
      }
    };
    for (const row of providerList) {
      const bucketKey = row.bucketKey ?? "private_media";
      const rowClass = row.storageClass ?? "private_media";
      if (deps.isBrokerBucketForOrg?.(orgId, bucketKey, rowClass)) {
        attachBrokerReconciler(bucketKey, rowClass, row.providerType);
        continue;
      }
      const provider = deps.providers.get(row.providerType, bucketKey);
      if (provider && !distinctBuckets.has(bucketKey)) {
        distinctBuckets.set(bucketKey, { providerType: row.providerType, bucketKey, provider, isBroker: false });
      }
    }
    if (distinctBuckets.size === 0 && !skippedBrokerBucket) {
      const fallbackRow = await store.getActiveProvider(orgId, "private_media");
      const fallbackType = fallbackRow?.providerType ?? "cloudflare_r2";
      const fallbackBucket = fallbackRow?.bucketKey ?? "private_media";
      if (deps.isBrokerBucketForOrg?.(orgId, fallbackBucket, "private_media")) {
        attachBrokerReconciler(fallbackBucket, "private_media", fallbackType);
      } else {
        const fallbackProvider = deps.providers.get(fallbackType, fallbackBucket);
        if (fallbackRow && fallbackProvider) {
          distinctBuckets.set(fallbackBucket, {
            providerType: fallbackType,
            bucketKey: fallbackBucket,
            provider: fallbackProvider,
            isBroker: false,
          });
        }
      }
    }

    if (distinctBuckets.size === 0) {
      const skipReason = skippedBrokerBucket ? "broker_service_identity_required" : "provider_unavailable";
      const skipWarning = skippedBrokerBucket
        ? "Broker-backed reconciliation requires a dedicated non-content service identity. Database usage was reconciled only."
        : "Storage credentials are not configured on the server. Database usage was reconciled only.";
      await store.logAudit({
        organizationId: orgId,
        actorId: caller.id,
        actorRole: "platform_admin",
        action: "reconcile_completed",
        details: {
          storage_check: "skipped",
          reason: skipReason,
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
          warning: skipWarning,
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
    const orphanKeys: string[] = [];
    const missingKeys: string[] = [];
    const sizeMismatchKeys: string[] = [];
    const sizeMismatchDetails: Array<{ key: string; storedBytes: number; recordedBytes: number }> = [];
    const cleanedKeys: string[] = [];
    const failedCleanupKeys: string[] = [];
    let checkedObjectCount = 0;
    let totalActualBytes = 0;
    let listError: string | null = null;
    let cleanupSkippedReason: string | null = null;
    const cutoffMs = current.getTime() - graceHours * 60 * 60 * 1000;

    if (hasBrokerBucket) {
      const preAudited = await requireAudit({
        organizationId: orgId,
        actorId: caller.id,
        actorRole: "platform_admin",
        action: "reconcile_started",
        details: {
          mode: "broker_read_only",
          cleanup_requested: cleanupOrphans,
          bucket_keys: [...distinctBuckets.values()].filter((b) => b.isBroker).map((b) => b.bucketKey),
        },
      });
      if (!preAudited) {
        return fail(503, "audit_unavailable", "Unable to record reconciliation audit log.");
      }
    }

    for (const entry of distinctBuckets.values()) {
      let listed: Awaited<ReturnType<StorageProvider["listObjects"]>> = [];
      try {
        listed = await entry.provider.listObjects(prefix);
        checkedObjectCount += listed.length;
        totalActualBytes += listed.reduce((sum, item) => sum + item.size, 0);
      } catch {
        listError = "Could not list stored objects for the orphan check.";
        continue;
      }

      const storedKeys = new Set(listed.map((item) => item.key));
      const byKey = new Map(listed.map((item) => [item.key, item]));
      // Only filter by bucketKey when multiple distinct buckets are present.
      const bucketFilter = distinctBuckets.size > 1 ? entry.bucketKey : undefined;
      const dbKeys = new Set(await store.listActiveObjectKeys(orgId, bucketFilter));
      let sizeEntries: Awaited<ReturnType<MediaStore["listMediaObjectSizes"]>> = [];
      try {
        sizeEntries = await store.listMediaObjectSizes(orgId, bucketFilter);
      } catch {
        listError = "Could not verify stored object sizes during reconciliation.";
        continue;
      }

      for (const sizeEntry of sizeEntries) {
        const storedOriginal = byKey.get(sizeEntry.objectKey);
        if (storedOriginal && storedOriginal.size !== sizeEntry.fileSizeBytes) {
          sizeMismatchKeys.push(sizeEntry.objectKey);
          sizeMismatchDetails.push({
            key: sizeEntry.objectKey,
            storedBytes: storedOriginal.size,
            recordedBytes: sizeEntry.fileSizeBytes,
          });
        }
        if (sizeEntry.thumbnailObjectKey) {
          const storedThumb = byKey.get(sizeEntry.thumbnailObjectKey);
          if (storedThumb && storedThumb.size !== sizeEntry.thumbnailSizeBytes) {
            sizeMismatchKeys.push(sizeEntry.thumbnailObjectKey);
            sizeMismatchDetails.push({
              key: sizeEntry.thumbnailObjectKey,
              storedBytes: storedThumb.size,
              recordedBytes: sizeEntry.thumbnailSizeBytes,
            });
          }
        }
      }

      const bucketOrphans = [...storedKeys].filter((key) => !dbKeys.has(key)).sort();
      orphanKeys.push(...bucketOrphans);

      const expectedMediaKeys = new Set<string>();
      for (const sizeEntry of sizeEntries) {
        expectedMediaKeys.add(sizeEntry.objectKey);
        if (sizeEntry.thumbnailObjectKey) expectedMediaKeys.add(sizeEntry.thumbnailObjectKey);
      }
      missingKeys.push(...[...expectedMediaKeys].filter((key) => !storedKeys.has(key)).sort());

      if (cleanupOrphans && bucketOrphans.length > 0) {
        if (entry.isBroker) {
          // B2.20M: media-reconciler is strictly list_prefix-only (no delete/read/write).
          cleanupSkippedReason = "read_only_reconcile_identity";
        } else {
          for (const key of bucketOrphans) {
            const info = byKey.get(key);
            const modifiedMs = info?.lastModified ? Date.parse(info.lastModified) : NaN;
            // A-11: Never delete objects with missing/unparseable timestamps automatically.
            const oldEnough = Number.isFinite(modifiedMs) ? modifiedMs <= cutoffMs : false;
            if (!oldEnough) continue;
            try {
              await entry.provider.deleteObject(key);
              cleanedKeys.push(key);
            } catch {
              failedCleanupKeys.push(key);
            }
          }
        }
      }
    }

    const auditEntry: AuditEntry = {
      organizationId: orgId,
      actorId: caller.id,
      actorRole: "platform_admin",
      action: "reconcile_completed",
      details: {
        storage_check: listError ? "list_failed" : "ok",
        expired_sessions: expiredCount,
        checked_objects: checkedObjectCount,
        total_actual_bytes: listError ? null : totalActualBytes,
        orphan_count: orphanKeys.length,
        missing_count: missingKeys.length,
        size_mismatch_count: sizeMismatchKeys.length,
        cleaned_count: cleanedKeys.length,
        failed_cleanup_count: failedCleanupKeys.length,
        ...(hasBrokerBucket ? { broker_reconciled: true } : {}),
        ...(cleanupSkippedReason ? { cleanup_skipped_reason: cleanupSkippedReason } : {}),
        used_before_bytes: toNum(dbReconcile.used_before_bytes),
        used_after_bytes: toNum(dbReconcile.used_after_bytes),
        reserved_after_bytes: toNum(dbReconcile.reserved_after_bytes),
        reconciled_at: reconciledAt,
      },
    };
    if (hasBrokerBucket) {
      const postAudited = await requireAudit(auditEntry);
      if (!postAudited) {
        return fail(503, "audit_unavailable", "Unable to record reconciliation completion audit log.");
      }
    } else {
      await store.logAudit(auditEntry);
    }

    const warning = listError ??
      (cleanupSkippedReason
        ? "Broker orphan cleanup skipped because the reconciliation identity is strictly read-only (list_prefix)."
        : null);

    return {
      status: 200,
      body: {
        status: "ok",
        organizationId: orgId,
        storageCheck: listError ? "list_failed" : "ok",
        ...(warning ? { warning } : {}),
        ...(cleanupSkippedReason ? { cleanupSkippedReason } : {}),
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
        checkedObjectCount,
        totalActualBytes: listError ? null : totalActualBytes,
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
        case "tag-media":
          return await handleTagMedia(caller, body);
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
      if (error instanceof StorageProviderError) {
        return fail(error.status, error.code, error.message);
      }
      throw error;
    }
  }

  return { handle };
}
