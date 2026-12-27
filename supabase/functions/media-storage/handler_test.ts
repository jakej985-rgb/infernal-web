import { assertEquals } from "jsr:@std/assert@1";
import { createMediaHandler } from "./handler.ts";
import { StorageProviderError } from "./provider.ts";
import type { ProviderRegistry, StorageProvider } from "./provider.ts";
import type {
  AuditEntry,
  CallerProfile,
  ListMediaOptions,
  MediaRow,
  MediaStore,
  OrganizationRow,
  ReserveInput,
  SessionRow,
  StorageProviderRow,
  UsageRow,
} from "./store.ts";
import { MAX_FILE_SIZE_BYTES, MAX_THUMBNAIL_SIZE_BYTES, stagingObjectKey } from "./validation.ts";

// ---------------------------------------------------------------------------
// Test doubles
// ---------------------------------------------------------------------------

function webpBytes(size: number, fill = 0x41): Uint8Array {
  if (size < 20) throw new Error("WebP test bytes need at least 20 bytes");
  const bytes = new Uint8Array(size).fill(fill);
  bytes.set([0x52, 0x49, 0x46, 0x46], 0); // RIFF
  const riffSize = size - 8;
  bytes[4] = riffSize & 0xff;
  bytes[5] = (riffSize >>> 8) & 0xff;
  bytes[6] = (riffSize >>> 16) & 0xff;
  bytes[7] = (riffSize >>> 24) & 0xff;
  bytes.set([0x57, 0x45, 0x42, 0x50], 8); // WEBP
  bytes.set([0x56, 0x50, 0x38, 0x20], 12); // "VP8 " bitstream chunk
  return bytes;
}

const PNG_BYTES = new Uint8Array([
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
]);

type FakeObject = { bytes: Uint8Array; contentType: string; lastModified: string };

class FakeStorageProvider implements StorageProvider {
  readonly providerType = "cloudflare_r2";
  readonly bucketKey = "private_media";
  readonly objects = new Map<string, FakeObject>();
  readonly lastUploadContentTypes: string[] = [];
  omitEtag = false;
  clock: () => Date;

  constructor(clock: () => Date) {
    this.clock = clock;
  }

  put(key: string, bytes: Uint8Array, contentType = "image/webp", lastModified?: string) {
    this.objects.set(key, {
      bytes,
      contentType,
      lastModified: lastModified ?? this.clock().toISOString(),
    });
  }

  async createUploadUrl(objectKey: string, contentType: string, ttlSeconds: number, now?: Date) {
    this.lastUploadContentTypes.push(contentType);
    const at = now ?? this.clock();
    return {
      url: `https://r2.fake/upload/${objectKey}?X-Amz-Signature=put-sig&X-Amz-Expires=${ttlSeconds}`,
      expiresAt: new Date(at.getTime() + ttlSeconds * 1000).toISOString(),
    };
  }

  async createDownloadUrl(objectKey: string, ttlSeconds: number, now?: Date) {
    const at = now ?? this.clock();
    return {
      url: `https://r2.fake/download/${objectKey}?X-Amz-Signature=get-sig&X-Amz-Expires=${ttlSeconds}`,
      expiresAt: new Date(at.getTime() + ttlSeconds * 1000).toISOString(),
    };
  }

  private etagFor(object: FakeObject): string {
    return `"fake-${object.bytes.length}"`;
  }

  async headObject(objectKey: string) {
    const object = this.objects.get(objectKey);
    if (!object) return null;
    return {
      contentLength: object.bytes.length,
      contentType: object.contentType,
      etag: this.omitEtag ? "" : this.etagFor(object),
      lastModified: object.lastModified,
    };
  }

  async readPrefix(objectKey: string, byteCount: number) {
    const object = this.objects.get(objectKey);
    if (!object) return null;
    return object.bytes.slice(0, byteCount);
  }

  async readRange(objectKey: string, startByte: number, endByte: number) {
    const object = this.objects.get(objectKey);
    if (!object) return null;
    return object.bytes.slice(startByte, endByte + 1);
  }

  async copyObject(
    sourceKey: string,
    destinationKey: string,
    options: { ifMatchEtag?: string; contentType?: string } = {},
  ) {
    const source = this.objects.get(sourceKey);
    if (!source) {
      throw new StorageProviderError("The staged object is missing.", 404, "copy_source_missing");
    }
    if (options.ifMatchEtag && options.ifMatchEtag !== this.etagFor(source)) {
      throw new StorageProviderError(
        "The staged object changed during verification.",
        409,
        "copy_precondition_failed",
      );
    }
    this.objects.set(destinationKey, {
      bytes: source.bytes.slice(),
      contentType: options.contentType ?? source.contentType,
      lastModified: this.clock().toISOString(),
    });
  }

  async deleteObject(objectKey: string) {
    this.objects.delete(objectKey);
  }

  async listObjects(prefix: string) {
    return [...this.objects.entries()]
      .filter(([key]) => key.startsWith(prefix))
      .map(([key, value]) => ({
        key,
        size: value.bytes.length,
        lastModified: value.lastModified,
      }));
  }
}

class MemoryMediaStore implements MediaStore {
  readonly clock: () => Date;
  profiles = new Map<string, CallerProfile>();
  organizations = new Map<string, OrganizationRow>();
  providers = new Map<string, StorageProviderRow[]>(); // keyed by org id
  usages = new Map<string, UsageRow>();
  sessions = new Map<string, SessionRow>();
  media = new Map<string, MediaRow>();
  audit: AuditEntry[] = [];
  private sessionOrder: string[] = [];
  private mediaOrder: string[] = [];

  constructor(clock: () => Date) {
    this.clock = clock;
  }

  private iso() {
    return this.clock().toISOString();
  }

  async getCallerProfile(userId: string) {
    return this.profiles.get(userId) ?? null;
  }
  async getOrganization(orgId: string) {
    return this.organizations.get(orgId) ?? null;
  }
  async getActiveProvider(orgId: string, storageClass?: string) {
    const list = this.providers.get(orgId) ?? [];
    if (storageClass) {
      return list.find((p) => p.isActive && (p.storageClass ?? storageClass) === storageClass) ?? null;
    }
    return list.find((p) => p.isActive) ?? null;
  }
  async getProviderById(orgId: string, providerId: string) {
    const p = (this.providers.get(orgId) ?? []).find((row) => row.id === providerId);
    return p ? { ...p, storageClass: p.storageClass ?? "private_media", bucketKey: p.bucketKey ?? "private_media", allowNewUploads: p.allowNewUploads ?? p.isActive } : null;
  }
  async listOrgProviders(orgId: string) {
    return this.providers.get(orgId) ?? [];
  }
  async verifyEntityOwnership() {
    return true;
  }
  async beginFinalize(sessionId: string) {
    const s = this.sessions.get(sessionId);
    if (!s) return { status: "session_not_found" };
    if (s.status === "completed") {
      return {
        status: "completed",
        media_id: s.mediaId,
        actual_size_bytes: s.actualSizeBytes,
        actual_thumbnail_size_bytes: s.actualThumbnailSizeBytes,
      };
    }
    const usage = this.usages.get(s.organizationId);
    if (usage?.uploadsDisabled) return { status: "uploads_disabled" };
    if (s.status === "finalizing") return { status: "finalizing" };
    if (Date.parse(s.expiresAt) <= this.clock().getTime() && (s.status === "pending" || s.status === "uploaded")) {
      await this.expireSessions(s.organizationId);
      return { status: "expired" };
    }
    if (s.status !== "pending" && s.status !== "uploaded") {
      return { status: "invalid_state", session_status: s.status };
    }
    const token = crypto.randomUUID();
    s.status = "finalizing";
    s.finalizingToken = token;
    return { status: "claimed", finalizing_token: token };
  }
  async releaseFinalizeLock(sessionId: string, token: string) {
    const s = this.sessions.get(sessionId);
    if (s && s.status === "finalizing" && s.finalizingToken === token) {
      s.status = "pending";
      s.finalizingToken = null;
    }
    return { status: "released" };
  }
  async logAuditOrThrow(entry: AuditEntry) {
    await this.logAudit(entry);
  }
  async getUsage(orgId: string) {
    const usage = this.usages.get(orgId);
    return usage ? { ...usage } : null;
  }
  async countMedia(orgId: string) {
    return [...this.media.values()].filter((m) => m.organizationId === orgId).length;
  }

  async expireSessions(orgId: string) {
    const nowMs = this.clock().getTime();
    let count = 0;
    for (const session of this.sessions.values()) {
      if (session.organizationId !== orgId) continue;
      if (!["pending", "uploaded"].includes(session.status)) continue;
      if (Date.parse(session.expiresAt) > nowMs) continue;
      const usage = this.usages.get(orgId)!;
      usage.reservedBytes = Math.max(
        0,
        usage.reservedBytes - (session.expectedSizeBytes + session.expectedThumbnailSizeBytes),
      );
      usage.updatedAt = this.iso();
      session.status = "expired";
      session.failureReason = "Upload session expired before it was finalized.";
      this.audit.push({
        organizationId: orgId,
        actorId: session.userId,
        actorRole: "system",
        action: "upload_expired",
        mediaId: session.mediaId,
        details: {
          session_id: session.id,
          released_bytes: session.expectedSizeBytes + session.expectedThumbnailSizeBytes,
        },
      });
      count++;
    }
    return count;
  }

  async reserveUpload(input: ReserveInput) {
    await this.expireSessions(input.organizationId);
    const usage = this.usages.get(input.organizationId);
    if (!usage) return { status: "organization_missing" };
    const expectedTotal = input.expectedSizeBytes + input.expectedThumbnailSizeBytes;

    let reuseId: string | null = null;
    for (const existing of this.sessions.values()) {
      if (
        existing.organizationId !== input.organizationId ||
        existing.userId !== input.userId ||
        !input.idempotencyKey ||
        existing.idempotencyKey !== input.idempotencyKey
      ) continue;
      if (existing.status === "completed") {
        return { status: "completed", session_id: existing.id, media_id: existing.mediaId };
      }
      if (["pending", "uploaded"].includes(existing.status) && Date.parse(existing.expiresAt) > this.clock().getTime()) {
        return {
          status: "idempotent",
          session_id: existing.id,
          media_id: existing.mediaId,
          object_key: existing.objectKey,
          thumbnail_object_key: existing.thumbnailObjectKey,
          original_filename: existing.originalFilename,
          media_category: existing.mediaCategory,
          entity_id: existing.entityId,
          content_type: existing.contentType,
          thumbnail_content_type: existing.thumbnailContentType,
          expected_size_bytes: existing.expectedSizeBytes,
          expected_thumbnail_size_bytes: existing.expectedThumbnailSizeBytes,
          replaces_media_id: existing.replacesMediaId,
          expires_at: existing.expiresAt,
        };
      }
      reuseId = existing.id;
    }

    if (usage.uploadsDisabled) {
      return {
        status: "uploads_disabled",
        quota_bytes: usage.quotaBytes,
        used_bytes: usage.usedBytes,
        reserved_bytes: usage.reservedBytes,
      };
    }

    let oldTotal = 0;
    if (input.replacesMediaId) {
      const old = this.media.get(input.replacesMediaId);
      if (!old || old.organizationId !== input.organizationId) {
        return { status: "replacement_not_found" };
      }
      oldTotal = old.totalSizeBytes;
      for (const s of this.sessions.values()) {
        if (
          s.replacesMediaId === input.replacesMediaId &&
          ["pending", "uploaded"].includes(s.status) &&
          s.id !== reuseId
        ) {
          return { status: "replacement_in_progress" };
        }
      }
    }

    if (usage.usedBytes + usage.reservedBytes - oldTotal + expectedTotal > usage.quotaBytes) {
      return {
        status: "quota_exceeded",
        quota_bytes: usage.quotaBytes,
        used_bytes: usage.usedBytes,
        reserved_bytes: usage.reservedBytes,
        requested_bytes: expectedTotal,
        replace_release_bytes: oldTotal,
        warning_level: usage.quotaBytes <= 0
          ? "full"
          : usage.usedBytes >= usage.quotaBytes
          ? "full"
          : usage.usedBytes * 100 >= usage.quotaBytes * 90
          ? "critical"
          : usage.usedBytes * 100 >= usage.quotaBytes * 80
          ? "warning"
          : "ok",
      };
    }

    const nowIso = this.iso();
    let session: SessionRow;
    if (reuseId) {
      session = this.sessions.get(reuseId)!;
      Object.assign(session, {
        providerId: input.providerId,
        mediaId: input.mediaId,
        replacesMediaId: input.replacesMediaId,
        objectKey: input.objectKey,
        thumbnailObjectKey: input.thumbnailObjectKey,
        originalFilename: input.originalFilename,
        mediaCategory: input.mediaCategory,
        entityId: input.entityId,
        contentType: input.contentType,
        thumbnailContentType: input.thumbnailContentType,
        expectedSizeBytes: input.expectedSizeBytes,
        expectedThumbnailSizeBytes: input.expectedThumbnailSizeBytes,
        status: "pending",
        failureReason: null,
        expiresAt: input.expiresAt,
        finalizedAt: null,
        actualSizeBytes: null,
        actualThumbnailSizeBytes: null,
      });
    } else {
      const provRow = (this.providers.get(input.organizationId) ?? []).find((p) => p.id === input.providerId);
      session = {
        id: crypto.randomUUID(),
        organizationId: input.organizationId,
        userId: input.userId,
        providerId: input.providerId,
        providerType: provRow?.providerType ?? "cloudflare_r2",
        storageClass: provRow?.storageClass ?? "private_media",
        bucketKey: provRow?.bucketKey ?? "private_media",
        mediaId: input.mediaId,
        replacesMediaId: input.replacesMediaId,
        objectKey: input.objectKey,
        thumbnailObjectKey: input.thumbnailObjectKey,
        originalFilename: input.originalFilename,
        mediaCategory: input.mediaCategory,
        entityId: input.entityId,
        contentType: input.contentType,
        thumbnailContentType: input.thumbnailContentType,
        expectedSizeBytes: input.expectedSizeBytes,
        expectedThumbnailSizeBytes: input.expectedThumbnailSizeBytes,
        status: "pending",
        finalizingToken: null,
        failureReason: null,
        actualSizeBytes: null,
        actualThumbnailSizeBytes: null,
        idempotencyKey: input.idempotencyKey,
        expiresAt: input.expiresAt,
        createdAt: nowIso,
        updatedAt: nowIso,
        finalizedAt: null,
      };
      this.sessions.set(session.id, session);
      this.sessionOrder.push(session.id);
    }

    usage.reservedBytes += expectedTotal;
    usage.updatedAt = nowIso;
    this.audit.push({
      organizationId: input.organizationId,
      actorId: input.userId,
      actorRole: "user",
      action: "upload_reserved",
      mediaId: input.mediaId,
      objectKey: input.objectKey,
      details: {
        session_id: session.id,
        expected_size_bytes: input.expectedSizeBytes,
        expected_thumbnail_size_bytes: input.expectedThumbnailSizeBytes,
        replaces_media_id: input.replacesMediaId,
      },
    });

    return {
      status: "ok",
      session_id: session.id,
      media_id: session.mediaId,
      provider_id: session.providerId,
      object_key: session.objectKey,
      thumbnail_object_key: session.thumbnailObjectKey,
      original_filename: session.originalFilename,
      media_category: session.mediaCategory,
      entity_id: session.entityId,
      content_type: session.contentType,
      thumbnail_content_type: session.thumbnailContentType,
      expected_size_bytes: session.expectedSizeBytes,
      expected_thumbnail_size_bytes: session.expectedThumbnailSizeBytes,
      replaces_media_id: session.replacesMediaId,
      expires_at: session.expiresAt,
    };
  }

  async getUploadSession(sessionId: string) {
    const session = this.sessions.get(sessionId);
    return session ? { ...session } : null;
  }

  async finalizeUpload(
    sessionId: string,
    actualSizeBytes: number,
    actualThumbnailSizeBytes: number,
    finalizingToken?: string | null,
  ) {
    const session = this.sessions.get(sessionId);
    if (!session) return { status: "session_not_found" };
    const usage = this.usages.get(session.organizationId);
    if (!usage) return { status: "organization_missing" };
    if (session.status === "completed") {
      return { status: "completed", media_id: session.mediaId, already_finalized: true, replaced_object_keys: [] };
    }
    if (session.status !== "finalizing") {
      return { status: "invalid_state", session_status: session.status };
    }
    if (!finalizingToken || session.finalizingToken !== finalizingToken) {
      return { status: "finalizing_token_mismatch" };
    }

    const old = session.replacesMediaId ? this.media.get(session.replacesMediaId) : undefined;
    const oldTotal = old ? old.totalSizeBytes : 0;
    const actualTotal = actualSizeBytes + actualThumbnailSizeBytes;
    const newReserved = Math.max(
      0,
      usage.reservedBytes - (session.expectedSizeBytes + session.expectedThumbnailSizeBytes),
    );
    const newUsed = usage.usedBytes - oldTotal + actualTotal;
    const nowIso = this.iso();

    if (newUsed + newReserved > usage.quotaBytes) {
      usage.reservedBytes = newReserved;
      usage.updatedAt = nowIso;
      session.status = "failed";
      session.failureReason = "Verified upload size exceeds the remaining storage quota.";
      session.updatedAt = nowIso;
      this.audit.push({
        organizationId: session.organizationId,
        actorId: session.userId,
        actorRole: "user",
        action: "upload_rejected_quota",
        mediaId: session.mediaId,
        details: { session_id: session.id, actual_bytes: actualTotal },
      });
      return {
        status: "quota_exceeded",
        quota_bytes: usage.quotaBytes,
        used_bytes: usage.usedBytes,
        reserved_bytes: newReserved,
        actual_bytes: actualTotal,
        replace_release_bytes: oldTotal,
      };
    }

    const replacedKeys: Array<string | null> = [null, null];
    if (old) {
      replacedKeys[0] = old.objectKey;
      replacedKeys[1] = old.thumbnailObjectKey;
      this.media.delete(old.id);
      for (const s of this.sessions.values()) {
        if (s.replacesMediaId === old.id) s.replacesMediaId = null;
      }
      this.audit.push({
        organizationId: session.organizationId,
        actorId: session.userId,
        actorRole: "user",
        action: "media_replaced",
        mediaId: old.id,
        objectKey: old.objectKey,
        details: { replaced_by_media_id: session.mediaId, released_bytes: oldTotal },
      });
    }

    const row: MediaRow = {
      id: session.mediaId,
      organizationId: session.organizationId,
      uploadedBy: session.userId,
      providerId: session.providerId,
      providerType: session.providerType,
      storageClass: session.storageClass,
      bucketKey: session.bucketKey,
      objectKey: session.objectKey,
      originalFilename: session.originalFilename,
      contentType: session.contentType,
      fileSizeBytes: actualSizeBytes,
      mediaCategory: session.mediaCategory,
      entityId: session.entityId,
      thumbnailObjectKey: actualThumbnailSizeBytes > 0 ? session.thumbnailObjectKey : null,
      thumbnailSizeBytes: actualThumbnailSizeBytes,
      totalSizeBytes: actualTotal,
      width: null,
      height: null,
      createdAt: nowIso,
      updatedAt: nowIso,
    };
    this.media.set(row.id, row);
    this.mediaOrder.push(row.id);

    usage.usedBytes = newUsed;
    usage.reservedBytes = newReserved;
    usage.updatedAt = nowIso;
    session.status = "completed";
    session.finalizingToken = null;
    session.finalizedAt = nowIso;
    session.updatedAt = nowIso;
    session.actualSizeBytes = actualSizeBytes;
    session.actualThumbnailSizeBytes = actualThumbnailSizeBytes;

    this.audit.push({
      organizationId: session.organizationId,
      actorId: session.userId,
      actorRole: "user",
      action: "upload_finalized",
      mediaId: session.mediaId,
      objectKey: session.objectKey,
      details: { session_id: session.id, total_size_bytes: actualTotal },
    });

    return {
      status: "ok",
      media_id: session.mediaId,
      total_size_bytes: actualTotal,
      file_size_bytes: actualSizeBytes,
      thumbnail_size_bytes: actualThumbnailSizeBytes,
      replaced_object_keys: replacedKeys,
    };
  }

  async failUpload(
    sessionId: string,
    reason: string,
    status: "failed" | "cancelled",
    finalizingToken?: string | null,
  ) {
    const session = this.sessions.get(sessionId);
    if (!session) return { status: "session_not_found" };
    const usage = this.usages.get(session.organizationId);
    if (!usage) return { status: "organization_missing" };
    if (session.status === "completed") {
      return { status: "completed", session_status: session.status };
    }
    if (session.status === "finalizing") {
      if (!finalizingToken || session.finalizingToken !== finalizingToken) {
        return { status: "finalizing", session_status: session.status };
      }
    } else if (!["pending", "uploaded"].includes(session.status)) {
      return { status: "noop", session_status: session.status };
    }
    session.finalizingToken = null;
    usage.reservedBytes = Math.max(
      0,
      usage.reservedBytes - (session.expectedSizeBytes + session.expectedThumbnailSizeBytes),
    );
    usage.updatedAt = this.iso();
    session.status = status;
    session.failureReason = reason;
    session.updatedAt = this.iso();
    this.audit.push({
      organizationId: session.organizationId,
      actorId: session.userId,
      actorRole: "user",
      action: status === "cancelled" ? "upload_cancelled" : "upload_failed",
      mediaId: session.mediaId,
      objectKey: session.objectKey,
      details: {
        session_id: session.id,
        reason,
        released_bytes: session.expectedSizeBytes + session.expectedThumbnailSizeBytes,
      },
    });
    return {
      status: "ok",
      session_status: status,
      released_bytes: session.expectedSizeBytes + session.expectedThumbnailSizeBytes,
    };
  }

  async getMedia(mediaId: string) {
    const row = this.media.get(mediaId);
    return row ? { ...row } : null;
  }

  async listMedia(orgId: string, options: ListMediaOptions) {
    const rows = [...this.media.values()]
      .filter((m) => m.organizationId === orgId)
      .filter((m) => !options.category || m.mediaCategory === options.category)
      .filter((m) => !options.entityId || m.entityId === options.entityId)
      .sort((a, b) => b.createdAt.localeCompare(a.createdAt) || b.id.localeCompare(a.id));
    return rows.slice(options.offset, options.offset + options.limit).map((row) => ({ ...row }));
  }

  async updateMediaEntity(mediaId: string, orgId: string, entityId: string | null) {
    const row = this.media.get(mediaId);
    if (!row || row.organizationId !== orgId) return null;
    const updated = { ...row, entityId };
    this.media.set(mediaId, updated);
    return { ...updated };
  }

  async deleteRecord(mediaId: string, orgId: string, actorId: string, actorRole: string) {
    const usage = this.usages.get(orgId);
    if (!usage) return { status: "organization_missing" };
    const row = this.media.get(mediaId);
    if (!row || row.organizationId !== orgId) return { status: "not_found" };
    usage.usedBytes = Math.max(0, usage.usedBytes - row.totalSizeBytes);
    usage.updatedAt = this.iso();
    this.media.delete(mediaId);
    this.mediaOrder = this.mediaOrder.filter((id) => id !== mediaId);
    this.audit.push({
      organizationId: orgId,
      actorId,
      actorRole,
      action: "media_deleted",
      mediaId,
      objectKey: row.objectKey,
      details: { released_bytes: row.totalSizeBytes },
    });
    return {
      status: "ok",
      released_bytes: row.totalSizeBytes,
      object_key: row.objectKey,
      thumbnail_object_key: row.thumbnailObjectKey,
    };
  }

  async reconcileUsage(orgId: string) {
    await this.expireSessions(orgId);
    const usage = this.usages.get(orgId);
    if (!usage) return { status: "organization_missing" };
    const usedBefore = usage.usedBytes;
    const reservedBefore = usage.reservedBytes;
    const usedAfter = [...this.media.values()]
      .filter((m) => m.organizationId === orgId)
      .reduce((sum, m) => sum + m.totalSizeBytes, 0);
    const nowMs = this.clock().getTime();
    const reservedAfter = [...this.sessions.values()]
      .filter((s) =>
        s.organizationId === orgId && ["pending", "uploaded"].includes(s.status) &&
        Date.parse(s.expiresAt) > nowMs
      )
      .reduce((sum, s) => sum + s.expectedSizeBytes + s.expectedThumbnailSizeBytes, 0);
    usage.usedBytes = usedAfter;
    usage.reservedBytes = reservedAfter;
    usage.lastReconciledAt = this.iso();
    usage.updatedAt = this.iso();
    this.audit.push({
      organizationId: orgId,
      actorId: null,
      actorRole: "system",
      action: "usage_reconciled",
      details: { used_before: usedBefore, used_after: usedAfter },
    });
    return {
      status: "ok",
      organization_id: orgId,
      storage_quota_bytes: usage.quotaBytes,
      used_before_bytes: usedBefore,
      used_after_bytes: usedAfter,
      reserved_before_bytes: reservedBefore,
      reserved_after_bytes: reservedAfter,
      reconciled_at: usage.lastReconciledAt,
    };
  }

  async listActiveObjectKeys(orgId: string) {
    const keys: string[] = [];
    const nowMs = this.clock().getTime();
    for (const session of this.sessions.values()) {
      if (session.organizationId !== orgId) continue;
      if (!["pending", "uploaded"].includes(session.status)) continue;
      if (Date.parse(session.expiresAt) <= nowMs) continue;
      keys.push(session.objectKey);
      if (session.thumbnailObjectKey) keys.push(session.thumbnailObjectKey);
      keys.push(stagingObjectKey(orgId, session.id, "original"));
      keys.push(stagingObjectKey(orgId, session.id, "thumbnail"));
    }
    for (const row of this.media.values()) {
      if (row.organizationId !== orgId) continue;
      keys.push(row.objectKey);
      if (row.thumbnailObjectKey) keys.push(row.thumbnailObjectKey);
    }
    return keys;
  }

  async listMediaObjectSizes(orgId: string) {
    return [...this.media.values()]
      .filter((row) => row.organizationId === orgId)
      .map((row) => ({
        objectKey: row.objectKey,
        fileSizeBytes: row.fileSizeBytes,
        thumbnailObjectKey: row.thumbnailObjectKey,
        thumbnailSizeBytes: row.thumbnailSizeBytes,
      }));
  }

  async logAudit(entry: AuditEntry) {
    this.audit.push(entry);
  }
}

type HarnessOptions = {
  quotaBytes?: number;
  providerType?: string;
  registry?: (provider: StorageProvider) => ProviderRegistry;
};

function createHarness(options: HarnessOptions = {}) {
  let current = new Date("2026-01-01T12:00:00.000Z");
  const clock = () => current;
  const store = new MemoryMediaStore(clock);
  const storage = new FakeStorageProvider(clock);

  const orgOne = "shop-one";
  const orgTwo = "shop-two";
  store.organizations.set(orgOne, { id: orgOne, name: "Shop One" });
  store.organizations.set(orgTwo, { id: orgTwo, name: "Shop Two" });
  const pType = options.providerType ?? "cloudflare_r2";
  store.providers.set(orgOne, [
    {
      id: "provider-one-portfolio",
      organizationId: orgOne,
      providerType: options.providerType ?? "google_drive",
      storageClass: "portfolio",
      bucketKey: "portfolio_external",
      isActive: true,
      allowNewUploads: true,
      configuration: {},
    },
    {
      id: "provider-one",
      organizationId: orgOne,
      providerType: pType,
      storageClass: "private_media",
      bucketKey: "private_media",
      isActive: true,
      allowNewUploads: true,
      configuration: {},
    },
  ]);
  store.providers.set(orgTwo, [
    {
      id: "provider-two-portfolio",
      organizationId: orgTwo,
      providerType: "google_drive",
      storageClass: "portfolio",
      bucketKey: "portfolio_external",
      isActive: true,
      allowNewUploads: true,
      configuration: {},
    },
    {
      id: "provider-two",
      organizationId: orgTwo,
      providerType: "cloudflare_r2",
      storageClass: "private_media",
      bucketKey: "private_media",
      isActive: true,
      allowNewUploads: true,
      configuration: {},
    },
  ]);
  store.usages.set(orgOne, {
    organizationId: orgOne,
    quotaBytes: options.quotaBytes ?? 1000,
    usedBytes: 0,
    reservedBytes: 0,
    uploadsDisabled: false,
    lastReconciledAt: null,
    updatedAt: current.toISOString(),
  });
  store.usages.set(orgTwo, {
    organizationId: orgTwo,
    quotaBytes: 1000,
    usedBytes: 0,
    reservedBytes: 0,
    uploadsDisabled: false,
    lastReconciledAt: null,
    updatedAt: current.toISOString(),
  });

  const addUser = (id: string, orgId: string | null, role: string, isDeleted = false) => {
    store.profiles.set(id, {
      id,
      orgId,
      role,
      isDeleted,
      email: `${id}@example.com`,
    });
  };
  addUser("artist-a", orgOne, "artist");
  addUser("artist-a2", orgOne, "artist");
  addUser("admin-a", orgOne, "admin");
  addUser("artist-b", orgTwo, "artist");
  addUser("platform-admin", null, "su");
  addUser("disabled-a", orgOne, "artist", true);

  const registry: ProviderRegistry = options.registry
    ? options.registry(storage)
    : {
      configured: true,
      get: (type: string) => (type === "cloudflare_r2" ? storage : null),
    };

  const handler = createMediaHandler({
    store,
    providers: registry,
    now: clock,
  });

  const call = (userId: string, body: Record<string, unknown>) => handler.handle(userId, body);

  async function requestUpload(
    userId: string,
    overrides: Record<string, unknown> = {},
  ) {
    const category = overrides.category ?? "client_photo";
    const entityDefault =
      category === "client_photo"
        ? { entityId: "client-1" }
        : category === "appointment_image"
          ? { entityId: "appointment-1" }
          : {};
    return await call(userId, {
      action: "request-upload",
      category,
      ...entityDefault,
      contentType: "image/webp",
      fileSizeBytes: 120,
      thumbnailSizeBytes: 40,
      idempotencyKey: `upload:${crypto.randomUUID()}`,
      filename: "../../private/Portfolio Piece.webp",
      ...overrides,
    });
  }

  async function uploadAndFinalize(
    userId: string,
    overrides: Record<string, unknown> = {},
    bytes?: { original?: Uint8Array; thumbnail?: Uint8Array },
  ) {
    const original = bytes?.original ?? webpBytes(Number(overrides.fileSizeBytes ?? 120));
    const thumbnail = bytes?.thumbnail ?? webpBytes(Number(overrides.thumbnailSizeBytes ?? 40));
    const request = await requestUpload(userId, {
      fileSizeBytes: original.length,
      thumbnailSizeBytes: thumbnail.length,
      ...overrides,
    });
    if (request.status !== 200 || !request.body.uploadUrl) return { request, finalize: null };
    storage.put(stagingObjectKey(orgOne, String(request.body.sessionId), "original"), original);
    storage.put(stagingObjectKey(orgOne, String(request.body.sessionId), "thumbnail"), thumbnail);
    const finalize = await call(userId, {
      action: "finalize-upload",
      sessionId: request.body.sessionId,
    });
    return { request, finalize };
  }

  return {
    store,
    storage,
    handler,
    call,
    requestUpload,
    uploadAndFinalize,
    stagedOriginal: (body: Record<string, unknown>, orgId = orgOne) =>
      stagingObjectKey(orgId, String(body.sessionId), "original"),
    stagedThumbnail: (body: Record<string, unknown>, orgId = orgOne) =>
      stagingObjectKey(orgId, String(body.sessionId), "thumbnail"),
    orgOne,
    orgTwo,
    setClock: (date: Date) => {
      current = date;
    },
    advanceMinutes: (minutes: number) => {
      current = new Date(current.getTime() + minutes * 60 * 1000);
    },
  };
}

// ---------------------------------------------------------------------------
// Upload authorization
// ---------------------------------------------------------------------------

Deno.test("upload authorization rejects inactive users and accounts without a shop", async () => {
  const h = createHarness();
  const disabled = await h.requestUpload("disabled-a");
  assertEquals(disabled.status, 403);
  assertEquals(disabled.body.code, "account_inactive");

  const noOrg = await h.requestUpload("platform-admin");
  assertEquals(noOrg.status, 403);
  assertEquals(noOrg.body.code, "platform_admin_denied");

  const unknown = await h.requestUpload("does-not-exist");
  assertEquals(unknown.status, 403);
});

Deno.test("upload request returns signed PUT authorizations with server-built keys", async () => {
  const h = createHarness();
  const response = await h.requestUpload("artist-a");
  assertEquals(response.status, 200);
  assertEquals(response.body.status, "ok");
  const mediaId = String(response.body.mediaId);
  assertEquals(response.body.objectKey, `shops/shop-one/clients/client-1/${mediaId}.webp`);
  assertEquals(response.body.thumbnailObjectKey, `shops/shop-one/clients/client-1/${mediaId}_thumb.webp`);
  assertEquals(String(response.body.objectKey).includes("Portfolio Piece"), false);
  assertEquals(String(response.body.uploadUrl).startsWith("https://r2.fake/upload/"), true);
  assertEquals(String(response.body.uploadUrl).includes("X-Amz-Signature=put-sig"), true);
  assertEquals(
    String(response.body.uploadUrl).includes(`.staging/${response.body.sessionId}/original.webp`),
    true,
  );
  assertEquals(
    String(response.body.uploadUrl).includes(String(response.body.objectKey)),
    false,
  );
  assertEquals(response.body.uploadHeaders, { "Content-Type": "image/webp" });
  assertEquals(response.body.thumbnailUploadHeaders, { "Content-Type": "image/webp" });
  assertEquals(h.storage.lastUploadContentTypes, ["image/webp", "image/webp"]);
  const usage = await h.store.getUsage(h.orgOne);
  assertEquals(usage?.reservedBytes, 160);
  assertEquals(usage?.usedBytes, 0);
});

Deno.test("stencils allow untagged upload and tagging or untagging later", async () => {
  const h = createHarness();
  const { request, finalize } = await h.uploadAndFinalize("artist-a", {
    category: "appointment_image",
    entityId: undefined,
  });
  assertEquals(request.status, 200);
  const mediaId = String(finalize?.body.mediaId);
  assertEquals(request.body.objectKey, `shops/shop-one/stencils/${mediaId}.webp`);

  // Cross-org artist cannot tag another shop's stencil.
  const cross = await h.call("artist-b", { action: "tag-media", mediaId, entityId: "appt-1" });
  assertEquals(cross.status, 404);

  // Uploader can tag and clear later.
  const tagged = await h.call("artist-a", { action: "tag-media", mediaId, entityId: "appt-42" });
  assertEquals(tagged.status, 200);
  assertEquals(tagged.body.entityId, "appt-42");
  const untagged = await h.call("artist-a", { action: "tag-media", mediaId, entityId: null });
  assertEquals(untagged.status, 200);
  assertEquals(untagged.body.entityId, null);

  // Platform admin cannot tag shop media.
  const su = await h.call("platform-admin", { action: "tag-media", mediaId, entityId: "appt-9" });
  assertEquals(su.status, 403);
});

Deno.test("client photo and appointment uploads require and use an entity id", async () => {
  const h = createHarness();
  const missing = await h.requestUpload("artist-a", { category: "client_photo", entityId: undefined });
  assertEquals(missing.status, 400);
  assertEquals(missing.body.code, "entity_id_required");

  const client = await h.requestUpload("artist-a", { category: "client_photo", entityId: "client-42" });
  assertEquals(client.status, 200);
  assertEquals(
    String(client.body.objectKey),
    `shops/shop-one/clients/client-42/${client.body.mediaId}.webp`,
  );
  const appointment = await h.requestUpload("artist-a", {
    category: "appointment_image",
    entityId: "appointment-7",
  });
  assertEquals(appointment.status, 200);
  assertEquals(
    String(appointment.body.objectKey),
    `shops/shop-one/appointments/appointment-7/${appointment.body.mediaId}.webp`,
  );
});

// ---------------------------------------------------------------------------
// Happy path, signed URLs, organization isolation
// ---------------------------------------------------------------------------

Deno.test("happy path upload, finalize, list, download and storage status", async () => {
  const h = createHarness();
  const { request, finalize } = await h.uploadAndFinalize("artist-a");
  assertEquals(request.status, 200);
  assertEquals(finalize?.status, 200);
  assertEquals(finalize?.body.status, "uploaded");
  assertEquals(finalize?.body.fileSizeBytes, 120);
  assertEquals(finalize?.body.thumbnailSizeBytes, 40);
  assertEquals(finalize?.body.totalSizeBytes, 160);

  const usage = await h.store.getUsage(h.orgOne);
  assertEquals(usage?.usedBytes, 160);
  assertEquals(usage?.reservedBytes, 0);

  const status = await h.call("artist-a", { action: "storage-status" });
  assertEquals(status.status, 200);
  assertEquals(status.body.storageQuotaBytes, 1000);
  assertEquals(status.body.storageUsedBytes, 160);
  assertEquals(status.body.storageRemainingBytes, 840);
  assertEquals(status.body.objectCount, 1);
  assertEquals(status.body.warningLevel, "ok");
  assertEquals(status.body.uploadsDisabled, false);
  assertEquals(status.body.providerType, "cloudflare_r2");

  const list = await h.call("artist-a", { action: "list-media" });
  assertEquals(list.status, 200);
  assertEquals(list.body.count, 1);
  const item = (list.body.media as Array<Record<string, unknown>>)[0];
  assertEquals(item.originalFilename, "Portfolio Piece.webp");
  assertEquals(String(item.thumbnailUrl).includes("X-Amz-Signature=get-sig"), true);
  assertEquals(String(item.thumbnailUrl).includes("X-Amz-Expires=300"), true);

  const download = await h.call("artist-a", {
    action: "get-download-url",
    mediaId: item.id,
    variant: "original",
  });
  assertEquals(download.status, 200);
  assertEquals(download.body.variant, "original");
  assertEquals(String(download.body.url).includes("X-Amz-Expires=300"), true);
  assertEquals(download.body.fileSizeBytes, 120);

  // Second finalize call is idempotent and does not double-count.
  const again = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: request.body.sessionId,
  });
  assertEquals(again.status, 200);
  assertEquals(again.body.alreadyFinalized, true);
  assertEquals((await h.store.getUsage(h.orgOne))?.usedBytes, 160);
});

Deno.test("one organization cannot read another organization's media or download URLs", async () => {
  const h = createHarness();
  const { finalize } = await h.uploadAndFinalize("artist-a");
  const mediaId = String(finalize?.body.mediaId);

  const crossDownload = await h.call("artist-b", {
    action: "get-download-url",
    mediaId,
  });
  assertEquals(crossDownload.status, 404);
  assertEquals(crossDownload.body.code, "media_not_found");
  assertEquals("url" in crossDownload.body, false);

  const crossDelete = await h.call("artist-b", { action: "delete-media", mediaId });
  assertEquals(crossDelete.status, 404);
  assertEquals(crossDelete.body.code, "media_not_found");

  const crossList = await h.call("artist-b", { action: "list-media" });
  assertEquals(crossList.body.count, 0);

  const crossStatus = await h.call("artist-b", { action: "storage-status", orgId: "shop-one" });
  assertEquals(crossStatus.body.organizationId, "shop-two");
  assertEquals(crossStatus.body.storageUsedBytes, 0);

  // V-06: Platform admins cannot list shop media content (aggregate status only).
  const adminList = await h.call("platform-admin", { action: "list-media" });
  assertEquals(adminList.status, 403);
  assertEquals(adminList.body.code, "platform_admin_denied");
  const adminStatus = await h.call("platform-admin", { action: "storage-status", orgId: "shop-one" });
  assertEquals(adminStatus.status, 200);
  const adminDownload = await h.call("platform-admin", {
    action: "get-download-url",
    mediaId,
  });
  assertEquals(adminDownload.status, 403);
  assertEquals(adminDownload.body.code, "platform_admin_denied");

  // Another member of the same organization can read it.
  const sameOrg = await h.call("artist-a2", { action: "get-download-url", mediaId });
  assertEquals(sameOrg.status, 200);
});

Deno.test("finalizing another organization's upload session is blocked", async () => {
  const h = createHarness();
  const request = await h.requestUpload("artist-a");
  const cross = await h.call("artist-b", {
    action: "finalize-upload",
    sessionId: request.body.sessionId,
  });
  assertEquals(cross.status, 404);
  assertEquals(cross.body.code, "session_not_found");
  const crossAbort = await h.call("artist-b", {
    action: "abort-upload",
    sessionId: request.body.sessionId,
  });
  assertEquals(crossAbort.status, 404);
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 160);
});

// ---------------------------------------------------------------------------
// Quota enforcement
// ---------------------------------------------------------------------------

Deno.test("quota boundary: exact quota is accepted, one byte more is rejected", async () => {
  const h = createHarness({ quotaBytes: 1000 });
  const first = await h.uploadAndFinalize("artist-a", { fileSizeBytes: 580, thumbnailSizeBytes: 20 });
  assertEquals(first.finalize?.status, 200);
  assertEquals((await h.store.getUsage(h.orgOne))?.usedBytes, 600);

  const second = await h.requestUpload("artist-a", { fileSizeBytes: 390, thumbnailSizeBytes: 10 });
  assertEquals(second.status, 200);
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 400);

  const over = await h.requestUpload("artist-a", { fileSizeBytes: 1, thumbnailSizeBytes: 1 });
  assertEquals(over.status, 409);
  assertEquals(over.body.code, "quota_exceeded");
  assertEquals(over.body.quotaBytes, 1000);
  assertEquals(over.body.usedBytes, 600);
  assertEquals(over.body.reservedBytes, 400);
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 400);

  await h.call("artist-a", { action: "abort-upload", sessionId: second.body.sessionId });
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 0);
  const afterAbort = await h.requestUpload("artist-a", { fileSizeBytes: 390, thumbnailSizeBytes: 10 });
  assertEquals(afterAbort.status, 200);
});

Deno.test("concurrent reservations cannot exceed the quota", async () => {
  const h = createHarness({ quotaBytes: 500 });
  const a = await h.requestUpload("artist-a", { fileSizeBytes: 300, thumbnailSizeBytes: 50 });
  const b = await h.requestUpload("artist-a", { fileSizeBytes: 100, thumbnailSizeBytes: 20 });
  const c = await h.requestUpload("artist-a", { fileSizeBytes: 30, thumbnailSizeBytes: 10 });
  assertEquals(a.status, 200);
  assertEquals(b.status, 200);
  assertEquals(c.status, 409);
  assertEquals(c.body.code, "quota_exceeded");
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 470);
});

Deno.test("uploads disabled by a platform admin block new reservations", async () => {
  const h = createHarness();
  const usage = h.store.usages.get(h.orgOne)!;
  usage.uploadsDisabled = true;
  const blocked = await h.requestUpload("artist-a");
  assertEquals(blocked.status, 403);
  assertEquals(blocked.body.code, "uploads_disabled");
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 0);

  usage.uploadsDisabled = false;
  const allowed = await h.requestUpload("artist-a");
  assertEquals(allowed.status, 200);
});

Deno.test("V-05: finalize rejects staged object whose byte size mismatches reservation", async () => {
  const h = createHarness({ quotaBytes: 1000 });
  const request = await h.requestUpload("artist-a", { fileSizeBytes: 50, thumbnailSizeBytes: 10 });
  assertEquals(request.status, 200);
  const original = webpBytes(700);
  const thumbnail = webpBytes(60);
  h.storage.put(h.stagedOriginal(request.body), original);
  h.storage.put(h.stagedThumbnail(request.body), thumbnail);
  const finalize = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: request.body.sessionId,
  });
  assertEquals(finalize.status, 422);
  assertEquals(finalize.body.code, "content_length_mismatch");
  assertEquals((await h.store.getUsage(h.orgOne))?.usedBytes, 0);
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 0);
});

Deno.test("finalize fails closed when HEAD returns no ETag", async () => {
  const h = createHarness({ quotaBytes: 1000 });
  const request = await h.requestUpload("artist-a");
  assertEquals(request.status, 200);
  h.storage.put(h.stagedOriginal(request.body), webpBytes(120));
  h.storage.put(h.stagedThumbnail(request.body), webpBytes(40));
  h.storage.omitEtag = true;
  const finalize = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: request.body.sessionId,
  });
  assertEquals(finalize.status, 422);
  assertEquals(finalize.body.code, "invalid_upload");
  assertEquals((await h.store.getUploadSession(String(request.body.sessionId)))?.status, "failed");
  assertEquals(h.storage.objects.size, 0);
  const usage = await h.store.getUsage(h.orgOne);
  assertEquals(usage?.usedBytes, 0);
  assertEquals(usage?.reservedBytes, 0);
  assertEquals((await h.call("artist-a", { action: "list-media" })).body.count, 0);
});

Deno.test("upload larger than the remaining quota is rejected at finalize and released", async () => {
  const h = createHarness({ quotaBytes: 2000 });
  const request = await h.requestUpload("artist-a", { fileSizeBytes: 1200, thumbnailSizeBytes: 50 });
  assertEquals(request.status, 200);
  // Quota shrinks after reservation to test finalize-time enforcement.
  h.store.usages.get(h.orgOne)!.quotaBytes = 1000;
  h.storage.put(h.stagedOriginal(request.body), webpBytes(1200));
  h.storage.put(h.stagedThumbnail(request.body), webpBytes(50));
  const finalize = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: request.body.sessionId,
  });
  assertEquals(finalize.status, 409);
  assertEquals(finalize.body.code, "quota_exceeded");
  const usage = await h.store.getUsage(h.orgOne);
  assertEquals(usage?.usedBytes, 0);
  assertEquals(usage?.reservedBytes, 0);
  assertEquals(h.storage.objects.size, 0);
  assertEquals((await h.call("artist-a", { action: "list-media" })).body.count, 0);
});

// ---------------------------------------------------------------------------
// Retry, idempotency and failure recovery
// ---------------------------------------------------------------------------

Deno.test("duplicate upload requests with the same idempotency key do not double reserve", async () => {
  const h = createHarness({ quotaBytes: 1000 });
  const key = "upload:11111111-1111-4111-8111-111111111111";
  const first = await h.requestUpload("artist-a", {
    fileSizeBytes: 500,
    thumbnailSizeBytes: 100,
    idempotencyKey: key,
  });
  assertEquals(first.status, 200);
  assertEquals(first.body.idempotent, false);

  const second = await h.requestUpload("artist-a", {
    fileSizeBytes: 300,
    thumbnailSizeBytes: 100,
    idempotencyKey: key,
  });
  assertEquals(second.status, 200);
  assertEquals(second.body.idempotent, true);
  assertEquals(second.body.sessionId, first.body.sessionId);
  assertEquals(second.body.mediaId, first.body.mediaId);
  assertEquals(second.body.objectKey, first.body.objectKey);
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 600);

  h.storage.put(h.stagedOriginal(first.body), webpBytes(500));
  h.storage.put(h.stagedThumbnail(first.body), webpBytes(100));
  const finalize = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: first.body.sessionId,
  });
  assertEquals(finalize.status, 200);
  const third = await h.requestUpload("artist-a", { idempotencyKey: key });
  assertEquals(third.status, 200);
  assertEquals(third.body.status, "completed");
  assertEquals(third.body.alreadyUploaded, true);
  assertEquals(third.body.mediaId, first.body.mediaId);
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 0);
});

Deno.test("failed upload releases the reservation and can be retried with the same key", async () => {
  const h = createHarness({ quotaBytes: 1000 });
  const key = "upload:22222222-2222-4222-8222-222222222222";
  const first = await h.requestUpload("artist-a", {
    fileSizeBytes: 100,
    thumbnailSizeBytes: 20,
    idempotencyKey: key,
  });
  assertEquals(first.status, 200);
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 120);

  // Client never uploaded the objects.
  const failed = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: first.body.sessionId,
  });
  assertEquals(failed.status, 409);
  assertEquals(failed.body.code, "upload_not_found");
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 0);
  assertEquals((await h.store.getUploadSession(String(first.body.sessionId)))?.status, "failed");

  // Retry with the same idempotency key reserves again and uploads cleanly.
  const second = await h.requestUpload("artist-a", {
    fileSizeBytes: 100,
    thumbnailSizeBytes: 20,
    idempotencyKey: key,
  });
  assertEquals(second.status, 200);
  assertEquals(second.body.idempotent, false);
  h.storage.put(h.stagedOriginal(second.body), webpBytes(100));
  h.storage.put(h.stagedThumbnail(second.body), webpBytes(20));
  const finalize = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: second.body.sessionId,
  });
  assertEquals(finalize.status, 200);
  assertEquals((await h.store.getUsage(h.orgOne))?.usedBytes, 120);
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 0);
});

Deno.test("aborting an upload removes stored objects and releases the reservation", async () => {
  const h = createHarness();
  const request = await h.requestUpload("artist-a");
  h.storage.put(h.stagedOriginal(request.body), webpBytes(120));
  h.storage.put(h.stagedThumbnail(request.body), webpBytes(40));

  const abort = await h.call("artist-a", {
    action: "abort-upload",
    sessionId: request.body.sessionId,
    reason: "Cancelled from upload queue",
  });
  assertEquals(abort.status, 200);
  assertEquals(abort.body.status, "cancelled");
  assertEquals(abort.body.releasedBytes, 160);
  assertEquals(h.storage.objects.size, 0);
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 0);

  const again = await h.call("artist-a", {
    action: "abort-upload",
    sessionId: request.body.sessionId,
  });
  assertEquals(again.status, 200);
  assertEquals(again.body.releasedBytes, 0);
});

Deno.test("expired upload sessions release reservations before finalize", async () => {
  const h = createHarness();
  const request = await h.requestUpload("artist-a");
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 160);
  // The client uploaded both objects before the session expired.
  h.storage.put(h.stagedOriginal(request.body), webpBytes(120));
  h.storage.put(h.stagedThumbnail(request.body), webpBytes(40));
  h.advanceMinutes(16);
  const finalize = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: request.body.sessionId,
  });
  assertEquals(finalize.status, 409);
  assertEquals(finalize.body.code, "invalid_session_state");
  assertEquals(finalize.body.sessionStatus, "expired");
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 0);
  // Objects uploaded before expiry are removed instead of lingering as orphans.
  assertEquals(h.storage.objects.size, 0);
});

// ---------------------------------------------------------------------------
// Content and size validation
// ---------------------------------------------------------------------------

Deno.test("stored files with a non-WebP type or content are rejected and deleted", async () => {
  const h = createHarness();
  const badType = await h.requestUpload("artist-a", { fileSizeBytes: 20, thumbnailSizeBytes: 20 });
  h.storage.put(h.stagedOriginal(badType.body), webpBytes(20), "text/html");
  h.storage.put(h.stagedThumbnail(badType.body), webpBytes(20));
  const typeResult = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: badType.body.sessionId,
  });
  assertEquals(typeResult.status, 415);
  assertEquals(typeResult.body.code, "invalid_content_type");
  assertEquals(h.storage.objects.size, 0);
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 0);

  const badMagic = await h.requestUpload("artist-a", { fileSizeBytes: PNG_BYTES.length, thumbnailSizeBytes: 20 });
  h.storage.put(h.stagedOriginal(badMagic.body), PNG_BYTES);
  h.storage.put(h.stagedThumbnail(badMagic.body), webpBytes(20));
  const magicResult = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: badMagic.body.sessionId,
  });
  assertEquals(magicResult.status, 415);
  assertEquals(magicResult.body.code, "invalid_image_content");
  assertEquals(h.storage.objects.size, 0);
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 0);

  // Correct RIFF/WEBP magic is not enough: the RIFF size field must match the
  // stored object size and the first chunk must be a VP8 bitstream.
  const badStructure = await h.requestUpload("artist-a", { fileSizeBytes: 64, thumbnailSizeBytes: 20 });
  const truncatedHeader = webpBytes(64);
  truncatedHeader[4] = 49; // RIFF size claims 57 bytes instead of 56
  h.storage.put(h.stagedOriginal(badStructure.body), truncatedHeader);
  h.storage.put(h.stagedThumbnail(badStructure.body), webpBytes(20));
  const structureResult = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: badStructure.body.sessionId,
  });
  assertEquals(structureResult.status, 415);
  assertEquals(structureResult.body.code, "invalid_image_content");
  assertEquals(h.storage.objects.size, 0);
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 0);

  const badChunk = await h.requestUpload("artist-a", { fileSizeBytes: 64, thumbnailSizeBytes: 64 });
  const unknownChunk = webpBytes(64);
  unknownChunk.set([0x45, 0x58, 0x49, 0x46], 12); // "EXIF" instead of a VP8 chunk
  h.storage.put(h.stagedOriginal(badChunk.body), webpBytes(64));
  h.storage.put(h.stagedThumbnail(badChunk.body), unknownChunk);
  const chunkResult = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: badChunk.body.sessionId,
  });
  assertEquals(chunkResult.status, 415);
  assertEquals(chunkResult.body.code, "invalid_image_content");
  assertEquals(h.storage.objects.size, 0);
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 0);
});

Deno.test("stored objects larger than the individual limits are rejected", async () => {
  const h = createHarness({ quotaBytes: 100 * 1024 * 1024 });
  const request = await h.requestUpload("artist-a", { fileSizeBytes: 10, thumbnailSizeBytes: 10 });
  h.storage.put(h.stagedOriginal(request.body), webpBytes(50));
  h.storage.put(h.stagedThumbnail(request.body), webpBytes(MAX_THUMBNAIL_SIZE_BYTES + 1));
  const result = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: request.body.sessionId,
  });
  assertEquals(result.status, 413);
  assertEquals(result.body.code, "file_too_large");
  assertEquals(h.storage.objects.size, 0);

  const bigRequest = await h.requestUpload("artist-a", {
    fileSizeBytes: MAX_FILE_SIZE_BYTES,
    thumbnailSizeBytes: 10,
  });
  assertEquals(bigRequest.status, 200);
});

Deno.test("request validation rejects wrong content types and oversized requests", async () => {
  const h = createHarness();
  const svg = await h.requestUpload("artist-a", { contentType: "image/svg+xml" });
  assertEquals(svg.status, 415);
  assertEquals(svg.body.code, "unsupported_media_type");
  const tooBig = await h.requestUpload("artist-a", {
    fileSizeBytes: MAX_FILE_SIZE_BYTES + 1,
    thumbnailSizeBytes: 10,
  });
  assertEquals(tooBig.status, 413);
  assertEquals(tooBig.body.code, "file_too_large");
  const traversal = await h.requestUpload("artist-a", { entityId: "../escape" });
  assertEquals(traversal.status, 400);
});

// ---------------------------------------------------------------------------
// Replacement uploads
// ---------------------------------------------------------------------------

Deno.test("replacement upload releases the old object size and deletes old objects", async () => {
  const h = createHarness({ quotaBytes: 350 });
  const first = await h.uploadAndFinalize("artist-a", { fileSizeBytes: 260, thumbnailSizeBytes: 40 });
  assertEquals(first.finalize?.status, 200);
  const oldId = String(first.finalize?.body.mediaId);
  const oldKeys = Object.keys(Object.fromEntries(h.storage.objects));

  // 300 used + 100 new would exceed 350 without replacement accounting.
  const replacement = await h.requestUpload("artist-a", {
    fileSizeBytes: 80,
    thumbnailSizeBytes: 20,
    replacesMediaId: oldId,
  });
  assertEquals(replacement.status, 200);
  assertEquals(replacement.body.replacesMediaId, oldId);

  // A second concurrent replacement of the same media is blocked.
  const second = await h.requestUpload("artist-a", {
    fileSizeBytes: 10,
    thumbnailSizeBytes: 10,
    replacesMediaId: oldId,
  });
  assertEquals(second.status, 409);
  assertEquals(second.body.code, "replacement_in_progress");

  h.storage.put(h.stagedOriginal(replacement.body), webpBytes(80));
  h.storage.put(h.stagedThumbnail(replacement.body), webpBytes(20));
  const finalize = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: replacement.body.sessionId,
  });
  assertEquals(finalize.status, 200);
  assertEquals(finalize.body.mediaId, replacement.body.mediaId);

  const usage = await h.store.getUsage(h.orgOne);
  assertEquals(usage?.usedBytes, 100);
  assertEquals(usage?.reservedBytes, 0);
  assertEquals(await h.store.getMedia(oldId), null);
  for (const oldKey of oldKeys) assertEquals(h.storage.objects.has(oldKey), false);
  const list = await h.call("artist-a", { action: "list-media" });
  assertEquals(list.body.count, 1);
  assertEquals((list.body.media as Array<Record<string, unknown>>)[0].id, replacement.body.mediaId);
});

Deno.test("replacement of missing media and oversized replacements are rejected", async () => {
  const h = createHarness({ quotaBytes: 350 });
  const missing = await h.requestUpload("artist-a", {
    fileSizeBytes: 50,
    thumbnailSizeBytes: 10,
    replacesMediaId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
  });
  assertEquals(missing.status, 404);
  assertEquals(missing.body.code, "replacement_not_found");

  const first = await h.uploadAndFinalize("artist-a", { fileSizeBytes: 260, thumbnailSizeBytes: 40 });
  const oldId = String(first.finalize?.body.mediaId);
  const tooBig = await h.requestUpload("artist-a", {
    fileSizeBytes: 320,
    thumbnailSizeBytes: 50,
    replacesMediaId: oldId,
  });
  assertEquals(tooBig.status, 409);
  assertEquals(tooBig.body.code, "quota_exceeded");
  assertEquals(tooBig.body.replaceReleaseBytes, 300);
  assertEquals((await h.store.getMedia(oldId))?.id, oldId);
});

// ---------------------------------------------------------------------------
// Deletion and quota release
// ---------------------------------------------------------------------------

Deno.test("delete validates ownership, removes stored objects and releases quota", async () => {
  const h = createHarness();
  const { finalize } = await h.uploadAndFinalize("artist-a");
  const mediaId = String(finalize?.body.mediaId);
  assertEquals((await h.store.getUsage(h.orgOne))?.usedBytes, 160);
  assertEquals(h.storage.objects.size, 2);

  const otherArtist = await h.call("artist-a2", { action: "delete-media", mediaId });
  assertEquals(otherArtist.status, 403);
  assertEquals(otherArtist.body.code, "not_allowed");
  assertEquals((await h.store.getMedia(mediaId))?.id, mediaId);

  const adminDelete = await h.call("admin-a", { action: "delete-media", mediaId });
  assertEquals(adminDelete.status, 200);
  assertEquals(adminDelete.body.deleted, true);
  assertEquals(adminDelete.body.releasedBytes, 160);
  assertEquals(h.storage.objects.size, 0);
  assertEquals((await h.store.getUsage(h.orgOne))?.usedBytes, 0);
  assertEquals(await h.store.getMedia(mediaId), null);

  // M1: Hard-deleted media returns 404 (indistinguishable from nonexistent / cross-org IDs).
  const again = await h.call("admin-a", { action: "delete-media", mediaId });
  assertEquals(again.status, 404);
  assertEquals(again.body.code, "media_not_found");
  assertEquals((await h.call("artist-a", { action: "get-download-url", mediaId })).status, 404);
});

Deno.test("M1: media-storage abort and delete return indistinguishable 404 for nonexistent and cross-org IDs", async () => {
  const h = createHarness();
  const pending = await h.requestUpload("artist-a", { idempotencyKey: "m1-abort-a" });
  const sessionA = String(pending.body.sessionId);
  const { finalize } = await h.uploadAndFinalize("artist-a");
  const mediaA = String(finalize?.body.mediaId);
  const missingId = "99999999-9999-4999-8999-999999999999";

  const abortMissing = await h.call("artist-b", { action: "abort-upload", sessionId: missingId });
  const abortCrossOrg = await h.call("artist-b", { action: "abort-upload", sessionId: sessionA });
  assertEquals(abortMissing.status, 404);
  assertEquals(abortCrossOrg.status, abortMissing.status);
  assertEquals(abortCrossOrg.body, abortMissing.body);

  const deleteMissing = await h.call("artist-b", { action: "delete-media", mediaId: missingId });
  const deleteCrossOrg = await h.call("artist-b", { action: "delete-media", mediaId: mediaA });
  assertEquals(deleteMissing.status, 404);
  assertEquals(deleteCrossOrg.status, deleteMissing.status);
  assertEquals(deleteCrossOrg.body, deleteMissing.body);

  // Platform admin cannot probe session existence via abort-upload.
  const suAbortMissing = await h.call("platform-admin", { action: "abort-upload", sessionId: missingId });
  const suAbortReal = await h.call("platform-admin", { action: "abort-upload", sessionId: sessionA });
  assertEquals(suAbortMissing.status, 403);
  assertEquals(suAbortReal.status, 403);
  assertEquals(suAbortReal.body, suAbortMissing.body);
});

Deno.test("uploader can delete own media; storage failure keeps the record and quota", async () => {
  const h = createHarness();
  const { finalize } = await h.uploadAndFinalize("artist-a");
  const mediaId = String(finalize?.body.mediaId);

  const originalDelete = h.storage.deleteObject.bind(h.storage);
  h.storage.deleteObject = async () => {
    throw new Error("R2 down");
  };
  const failed = await h.call("artist-a", { action: "delete-media", mediaId });
  assertEquals(failed.status, 502);
  assertEquals(failed.body.code, "storage_delete_failed");
  assertEquals((await h.store.getUsage(h.orgOne))?.usedBytes, 160);
  assertEquals((await h.store.getMedia(mediaId))?.id, mediaId);

  h.storage.deleteObject = originalDelete;
  const ok = await h.call("artist-a", { action: "delete-media", mediaId });
  assertEquals(ok.status, 200);
  assertEquals((await h.store.getUsage(h.orgOne))?.usedBytes, 0);
});

// ---------------------------------------------------------------------------
// Reconciliation and orphan review
// ---------------------------------------------------------------------------

Deno.test("admin reconcile repairs usage and reports orphan and missing objects", async () => {
  const h = createHarness();
  const { finalize, request } = await h.uploadAndFinalize("artist-a");
  const thumbnailKey = String(request.body.thumbnailObjectKey);
  // Simulate an object missing from storage and two orphan objects.
  h.storage.objects.delete(thumbnailKey);
  h.storage.put("shops/shop-one/portfolio/orphan-old/original.webp", webpBytes(30), "image/webp", "2025-12-30T00:00:00.000Z");
  h.storage.put("shops/shop-one/portfolio/orphan-new/original.webp", webpBytes(30), "image/webp", "2026-01-01T11:00:00.000Z");
  h.store.usages.get(h.orgOne)!.usedBytes = 99999;

  const denied = await h.call("admin-a", { action: "admin-reconcile", orgId: "shop-one" });
  assertEquals(denied.status, 403);
  assertEquals(denied.body.code, "platform_admin_only");

  const reconcile = await h.call("platform-admin", { action: "admin-reconcile", orgId: "shop-one" });
  assertEquals(reconcile.status, 200);
  assertEquals(reconcile.body.storageCheck, "ok");
  assertEquals((reconcile.body.usage as Record<string, unknown>).usedBeforeBytes, 99999);
  assertEquals((reconcile.body.usage as Record<string, unknown>).usedAfterBytes, 160);
  assertEquals((reconcile.body.orphanObjectKeys as string[]).length, 2);
  assertEquals(reconcile.body.missingObjectKeys, [thumbnailKey]);
  assertEquals(reconcile.body.cleanedObjectKeys, []);
  assertEquals(reconcile.body.totalActualBytes, 180);
  assertEquals((await h.store.getUsage(h.orgOne))?.usedBytes, 160);

  const cleanup = await h.call("platform-admin", {
    action: "admin-reconcile",
    orgId: "shop-one",
    cleanupOrphans: true,
    graceHours: 24,
  });
  assertEquals(cleanup.status, 200);
  assertEquals(cleanup.body.cleanedObjectKeys, [
    "shops/shop-one/portfolio/orphan-old/original.webp",
  ]);
  assertEquals(cleanup.body.totalActualBytes, 180);
  assertEquals(h.storage.objects.has("shops/shop-one/portfolio/orphan-old/original.webp"), false);
  assertEquals(h.storage.objects.has("shops/shop-one/portfolio/orphan-new/original.webp"), true);

  const auditActions = h.store.audit.map((entry) => entry.action);
  assertEquals(auditActions.includes("reconcile_completed"), true);
  const reconcileAudit = [...h.store.audit].reverse().find((entry) =>
    entry.action === "reconcile_completed"
  );
  assertEquals(reconcileAudit?.details?.total_actual_bytes, 180);
  assertEquals(reconcileAudit?.details?.cleaned_count, 1);
  assertEquals(reconcileAudit?.details?.failed_cleanup_count, 0);
  assertEquals(String(finalize?.body.mediaId).length > 0, true);
});

Deno.test("admin reconcile still repairs database usage when storage credentials are missing", async () => {
  const h = createHarness({
    registry: () => ({ configured: false, get: () => null }),
  });
  await h.uploadAndFinalize("artist-a").catch(() => undefined);
  h.store.usages.get(h.orgOne)!.usedBytes = 500;
  const reconcile = await h.call("platform-admin", { action: "admin-reconcile", orgId: "shop-one" });
  assertEquals(reconcile.status, 200);
  assertEquals(reconcile.body.storageCheck, "skipped");
  assertEquals(reconcile.body.totalActualBytes, null);
  assertEquals((await h.store.getUsage(h.orgOne))?.usedBytes, 0);
  assertEquals((await h.store.getUsage(h.orgOne))?.lastReconciledAt !== null, true);
});

Deno.test("completed finalize replay returns the stored actual sizes", async () => {
  const h = createHarness();
  const request = await h.requestUpload("artist-a");
  assertEquals(request.status, 200);
  h.storage.put(h.stagedOriginal(request.body), webpBytes(120));
  h.storage.put(h.stagedThumbnail(request.body), webpBytes(40));
  const first = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: request.body.sessionId,
  });
  assertEquals(first.status, 200);
  assertEquals(first.body.fileSizeBytes, 120);
  assertEquals(first.body.thumbnailSizeBytes, 40);
  assertEquals(first.body.totalSizeBytes, 160);

  const again = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: request.body.sessionId,
  });
  assertEquals(again.status, 200);
  assertEquals(again.body.alreadyFinalized, true);
  assertEquals(again.body.fileSizeBytes, 120);
  assertEquals(again.body.thumbnailSizeBytes, 40);
  assertEquals(again.body.totalSizeBytes, 160);
});

Deno.test("reconcile does not flag or clean objects belonging to an active upload session", async () => {
  const h = createHarness();
  const completed = await h.uploadAndFinalize("artist-a");
  assertEquals(completed.finalize?.status, 200);

  // A second upload has a valid signed authorization and the client already
  // PUT both objects, but finalize has not happened yet.
  const pending = await h.requestUpload("artist-a");
  assertEquals(pending.status, 200);
  const pendingOriginalKey = h.stagedOriginal(pending.body);
  const pendingThumbnailKey = h.stagedThumbnail(pending.body);
  h.storage.put(pendingOriginalKey, webpBytes(120));
  h.storage.put(pendingThumbnailKey, webpBytes(40));
  // An unrelated orphan is still detected and can be cleaned.
  const orphanKey = "shops/shop-one/portfolio/orphan/original.webp";
  h.storage.put(orphanKey, webpBytes(20), "image/webp", "2025-12-01T00:00:00.000Z");

  const reconcile = await h.call("platform-admin", {
    action: "admin-reconcile",
    orgId: "shop-one",
    cleanupOrphans: true,
    graceHours: 0,
  });
  assertEquals(reconcile.status, 200);
  assertEquals(reconcile.body.storageCheck, "ok");
  assertEquals(reconcile.body.orphanObjectKeys, [orphanKey]);
  assertEquals(reconcile.body.missingObjectKeys, []);
  assertEquals(reconcile.body.cleanedObjectKeys, [orphanKey]);
  assertEquals(reconcile.body.totalActualBytes, 340);
  assertEquals(h.storage.objects.has(pendingOriginalKey), true);
  assertEquals(h.storage.objects.has(pendingThumbnailKey), true);
  assertEquals(h.storage.objects.has(orphanKey), false);

  // The in-flight upload can still be finalized after the reconcile cleanup.
  const finalized = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: pending.body.sessionId,
  });
  assertEquals(finalized.status, 200);
  assertEquals(finalized.body.fileSizeBytes, 120);
  assertEquals(finalized.body.thumbnailSizeBytes, 40);

  // The reconcile audit carries the timestamp so the admin UI can show it later.
  const auditEntry = [...h.store.audit].reverse().find((entry) =>
    entry.action === "reconcile_completed"
  );
  assertEquals(typeof auditEntry?.details?.reconciled_at, "string");
  assertEquals(String(auditEntry?.details?.reconciled_at).length > 0, true);
});

Deno.test("a still-valid upload URL cannot overwrite a finalized object", async () => {
  const h = createHarness();
  const { request, finalize } = await h.uploadAndFinalize("artist-a");
  assertEquals(finalize?.status, 200);
  const finalOriginalKey = String(request.body.objectKey);
  const finalThumbnailKey = String(request.body.thumbnailObjectKey);
  assertEquals(h.storage.objects.has(finalOriginalKey), true);
  assertEquals(h.storage.objects.has(finalThumbnailKey), true);

  // The staging URL is still within its TTL. Re-PUTing to it must only create
  // an orphan staging object; finalized keys and accounting are unchanged.
  const stagingKey = h.stagedOriginal(request.body);
  h.storage.put(stagingKey, webpBytes(5000));
  const headAfterReput = await h.storage.headObject(finalOriginalKey);
  assertEquals(headAfterReput?.contentLength, 120);
  assertEquals((await h.store.getUsage(h.orgOne))?.usedBytes, 160);

  const reconcile = await h.call("platform-admin", {
    action: "admin-reconcile",
    orgId: "shop-one",
    cleanupOrphans: true,
    graceHours: 0,
  });
  assertEquals(reconcile.status, 200);
  assertEquals(reconcile.body.storageCheck, "ok");
  assertEquals(reconcile.body.orphanObjectKeys, [stagingKey]);
  assertEquals(reconcile.body.cleanedObjectKeys, [stagingKey]);
  assertEquals(reconcile.body.missingObjectKeys, []);
  assertEquals(reconcile.body.sizeMismatchObjectKeys, []);
  assertEquals(h.storage.objects.has(stagingKey), false);
  assertEquals((await h.storage.headObject(finalOriginalKey))?.contentLength, 120);
  assertEquals(h.storage.objects.has(finalThumbnailKey), true);
  assertEquals((await h.store.getUsage(h.orgOne))?.usedBytes, 160);
});

Deno.test("finalize rejects a staged object that changed before the copy", async () => {
  const h = createHarness();
  const request = await h.requestUpload("artist-a");
  assertEquals(request.status, 200);
  const stagedOriginalKey = h.stagedOriginal(request.body);
  const stagedThumbnailKey = h.stagedThumbnail(request.body);
  h.storage.put(stagedOriginalKey, webpBytes(120));
  h.storage.put(stagedThumbnailKey, webpBytes(40));

  const originalCopy = h.storage.copyObject.bind(h.storage);
  h.storage.copyObject = async (sourceKey, destinationKey, options) => {
    // Simulate the client replacing the staged bytes after HEAD/prefix checks.
    h.storage.put(sourceKey, webpBytes(121), "image/webp");
    return await originalCopy(sourceKey, destinationKey, options);
  };

  const finalize = await h.call("artist-a", {
    action: "finalize-upload",
    sessionId: request.body.sessionId,
  });
  assertEquals(finalize.status, 409);
  assertEquals(finalize.body.code, "upload_changed");
  assertEquals(h.storage.objects.size, 0);
  const usage = await h.store.getUsage(h.orgOne);
  assertEquals(usage?.usedBytes, 0);
  assertEquals(usage?.reservedBytes, 0);
  assertEquals((await h.store.getMedia(String(request.body.mediaId))), null);
});

Deno.test("reconcile reports stored size mismatches without deleting finalized media", async () => {
  const h = createHarness();
  const { request, finalize } = await h.uploadAndFinalize("artist-a");
  assertEquals(finalize?.status, 200);
  const finalOriginalKey = String(request.body.objectKey);
  // Out-of-band overwrite (would require storage credentials; not possible via
  // presigned URLs). Reconcile must flag it, not silently trust the DB row.
  h.storage.put(finalOriginalKey, webpBytes(999));

  const reconcile = await h.call("platform-admin", {
    action: "admin-reconcile",
    orgId: "shop-one",
    cleanupOrphans: true,
    graceHours: 0,
  });
  assertEquals(reconcile.status, 200);
  assertEquals(reconcile.body.storageCheck, "ok");
  assertEquals(reconcile.body.sizeMismatchObjectKeys, [finalOriginalKey]);
  assertEquals(reconcile.body.totalActualBytes, 1039);
  const mismatches = reconcile.body.sizeMismatches as Array<Record<string, unknown>>;
  assertEquals(mismatches.length, 1);
  assertEquals(mismatches[0].key, finalOriginalKey);
  assertEquals(mismatches[0].storedBytes, 999);
  assertEquals(mismatches[0].recordedBytes, 120);
  assertEquals(reconcile.body.cleanedObjectKeys, []);
  assertEquals(h.storage.objects.has(finalOriginalKey), true);
  assertEquals((await h.store.getUsage(h.orgOne))?.usedBytes, 160);
});

Deno.test("portfolio and artist_portfolio uploads are rejected on platform R2", async () => {
  const h = createHarness();
  // Force a legacy cloudflare_r2 portfolio route with allowNewUploads=true.
  const orgOneProviders = h.store.providers.get(h.orgOne)!;
  orgOneProviders[0] = {
    ...orgOneProviders[0],
    providerType: "cloudflare_r2",
    bucketKey: "private_media",
    isActive: true,
    allowNewUploads: true,
  };
  const portRes = await h.requestUpload("artist-a", { category: "portfolio" });
  assertEquals(portRes.status, 403);
  assertEquals(portRes.body.code, "external_provider_required");
  const artistRes = await h.requestUpload("artist-a", { category: "artist_portfolio" });
  assertEquals(artistRes.status, 403);
  assertEquals(artistRes.body.code, "external_provider_required");
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 0);

  const status = await h.call("artist-a", { action: "storage-status" });
  assertEquals(status.status, 200);
  assertEquals(status.body.portfolioExternalRequired, true);
  assertEquals(status.body.portfolioProviderConfigured, false);
});

Deno.test("unsupported future providers fail with a clear error", async () => {
  const h = createHarness({ providerType: "google_drive" });
  const request = await h.requestUpload("artist-a", { category: "portfolio" });
  assertEquals(request.status, 501);
  assertEquals(request.body.code, "provider_unsupported");
  const status = await h.call("artist-a", { action: "storage-status" });
  assertEquals(status.status, 200);
  assertEquals(status.body.providerType, "google_drive");
  assertEquals(status.body.providerConfigured, false);
  assertEquals(status.body.portfolioExternalRequired, true);
  assertEquals(status.body.portfolioProviderConfigured, false);
});

Deno.test("unconfigured R2 returns provider_unavailable without reserving", async () => {
  const h = createHarness({ registry: () => ({ configured: false, get: () => null }) });
  const request = await h.requestUpload("artist-a");
  assertEquals(request.status, 503);
  assertEquals(request.body.code, "provider_unavailable");
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 0);
  const download = await h.call("artist-a", {
    action: "get-download-url",
    mediaId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
  });
  assertEquals(download.status, 404);
});

Deno.test("unknown actions and malformed requests fail cleanly", async () => {
  const h = createHarness();
  const unknown = await h.call("artist-a", { action: "drop-everything" });
  assertEquals(unknown.status, 400);
  assertEquals(unknown.body.code, "unknown_action");
  const bad = await h.handler.handle("artist-a", null);
  assertEquals(bad.status, 400);
  assertEquals(bad.body.code, "invalid_request");
  const badKey = await h.requestUpload("artist-a", { idempotencyKey: "x" });
  assertEquals(badKey.status, 400);
});

Deno.test("upload request rejects missing and unsupported categories without reserving", async () => {
  const h = createHarness();
  const missing = await h.call("artist-a", {
    action: "request-upload",
    contentType: "image/webp",
    fileSizeBytes: 120,
    thumbnailSizeBytes: 40,
    idempotencyKey: "upload:missing-category",
    filename: "x.webp",
  });
  assertEquals(missing.status, 400);
  assertEquals(missing.body.code, "invalid_category");

  const legacyField = await h.call("artist-a", {
    action: "request-upload",
    mediaCategory: "portfolio",
    contentType: "image/webp",
    fileSizeBytes: 120,
    thumbnailSizeBytes: 40,
    idempotencyKey: "upload:legacy-field",
    filename: "x.webp",
  });
  assertEquals(legacyField.status, 400);
  assertEquals(legacyField.body.code, "unexpected_field");

  const unsupported = await h.requestUpload("artist-a", { category: "avatar" });
  assertEquals(unsupported.status, 400);
  assertEquals(unsupported.body.code, "invalid_category");
  assertEquals((await h.store.getUsage(h.orgOne))?.reservedBytes, 0);
});

Deno.test("A-07: finalize-upload denies platform su identically for nonexistent and existing sessions", async () => {
  const h = createHarness();
  const up = await h.requestUpload("artist-a");
  assertEquals(up.status, 200);
  const existingSessionId = up.body.sessionId as string;
  const missingSessionId = "99999999-9999-4999-8999-999999999999";

  const suMissing = await h.call("platform-admin", {
    action: "finalize-upload",
    sessionId: missingSessionId,
  });
  const suExisting = await h.call("platform-admin", {
    action: "finalize-upload",
    sessionId: existingSessionId,
  });

  assertEquals(suMissing.status, 403);
  assertEquals(suExisting.status, suMissing.status);
  assertEquals(suExisting.body, suMissing.body);
});
