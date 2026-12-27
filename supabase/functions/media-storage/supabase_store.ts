// Supabase implementation of MediaStore. Uses the service role on the server;
// the caller's organization and role checks run in the request handler and the
// database functions enforce quota, lock order, immutability, and ownership.

import type { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2";
import type { StorageClass } from "../shared/storage/routing.ts";
import type {
  AuditEntry,
  CallerProfile,
  ListMediaOptions,
  MediaRow,
  MediaSizeEntry,
  MediaStore,
  OrganizationRow,
  ReserveInput,
  SessionRow,
  StorageProviderRow,
  UsageRow,
} from "./store.ts";
import { stagingObjectKey } from "./validation.ts";

function num(value: unknown, fallback = 0): number {
  const n = typeof value === "number" ? value : Number(value);
  return Number.isFinite(n) ? n : fallback;
}

function str(value: unknown, fallback = ""): string {
  return typeof value === "string" ? value : fallback;
}

function optStorageClass(value: unknown): StorageClass | undefined {
  if (
    value === "portfolio" ||
    value === "private_media" ||
    value === "private_document" ||
    value === "id_scan"
  ) {
    return value;
  }
  return undefined;
}

function mapUsage(row: Record<string, unknown>): UsageRow {
  return {
    organizationId: str(row.organization_id),
    quotaBytes: num(row.storage_quota_bytes),
    usedBytes: num(row.storage_used_bytes),
    reservedBytes: num(row.storage_reserved_bytes),
    uploadsDisabled: row.uploads_disabled === true,
    lastReconciledAt: typeof row.last_reconciled_at === "string" ? row.last_reconciled_at : null,
    updatedAt: str(row.updated_at),
  };
}

function mapMedia(row: Record<string, unknown>): MediaRow {
  const fileSize = num(row.file_size_bytes);
  const thumbnailSize = num(row.thumbnail_size_bytes);
  return {
    id: str(row.id),
    organizationId: str(row.organization_id),
    uploadedBy: typeof row.uploaded_by === "string" ? row.uploaded_by : null,
    providerId: typeof row.provider_id === "string" ? row.provider_id : null,
    providerType: typeof row.provider_type === "string" ? row.provider_type : undefined,
    storageClass: optStorageClass(row.storage_class),
    bucketKey: typeof row.bucket_key === "string" ? row.bucket_key : undefined,
    objectKey: str(row.object_key),
    originalFilename: str(row.original_filename),
    contentType: str(row.content_type),
    fileSizeBytes: fileSize,
    mediaCategory: str(row.media_category),
    entityId: typeof row.entity_id === "string" ? row.entity_id : null,
    thumbnailObjectKey: typeof row.thumbnail_object_key === "string" ? row.thumbnail_object_key : null,
    thumbnailSizeBytes: thumbnailSize,
    totalSizeBytes: row.total_size_bytes === undefined ? fileSize + thumbnailSize : num(row.total_size_bytes),
    width: row.width === null || row.width === undefined ? null : num(row.width),
    height: row.height === null || row.height === undefined ? null : num(row.height),
    createdAt: str(row.created_at),
    updatedAt: str(row.updated_at),
  };
}

function mapSession(row: Record<string, unknown>): SessionRow {
  return {
    id: str(row.id),
    organizationId: str(row.organization_id),
    userId: str(row.user_id),
    providerId: typeof row.provider_id === "string" ? row.provider_id : null,
    providerType: typeof row.provider_type === "string" ? row.provider_type : undefined,
    storageClass: optStorageClass(row.storage_class),
    bucketKey: typeof row.bucket_key === "string" ? row.bucket_key : undefined,
    mediaId: str(row.media_id),
    replacesMediaId: typeof row.replaces_media_id === "string" ? row.replaces_media_id : null,
    objectKey: str(row.object_key),
    thumbnailObjectKey: typeof row.thumbnail_object_key === "string" ? row.thumbnail_object_key : null,
    originalFilename: str(row.original_filename),
    mediaCategory: str(row.media_category),
    entityId: typeof row.entity_id === "string" ? row.entity_id : null,
    contentType: str(row.content_type),
    thumbnailContentType: typeof row.thumbnail_content_type === "string" ? row.thumbnail_content_type : null,
    expectedSizeBytes: num(row.expected_size_bytes),
    expectedThumbnailSizeBytes: num(row.expected_thumbnail_size_bytes),
    actualSizeBytes: row.actual_size_bytes === null || row.actual_size_bytes === undefined ? null : num(row.actual_size_bytes),
    actualThumbnailSizeBytes: row.actual_thumbnail_size_bytes === null || row.actual_thumbnail_size_bytes === undefined
      ? null
      : num(row.actual_thumbnail_size_bytes),
    status: str(row.status),
    finalizingToken: typeof row.finalizing_token === "string" ? row.finalizing_token : null,
    failureReason: typeof row.failure_reason === "string" ? row.failure_reason : null,
    idempotencyKey: typeof row.idempotency_key === "string" ? row.idempotency_key : null,
    requestFingerprint: typeof row.request_fingerprint === "string" ? row.request_fingerprint : null,
    expiresAt: str(row.expires_at),
    createdAt: str(row.created_at),
    updatedAt: str(row.updated_at),
    finalizedAt: typeof row.finalized_at === "string" ? row.finalized_at : null,
  };
}

function mapProvider(row: Record<string, unknown>): StorageProviderRow {
  return {
    id: str(row.id),
    organizationId: str(row.organization_id),
    providerType: str(row.provider_type),
    storageClass: optStorageClass(row.storage_class),
    bucketKey: typeof row.bucket_key === "string" ? row.bucket_key : undefined,
    isActive: row.is_active === true,
    allowNewUploads: row.allow_new_uploads === true,
    decommissionedAt: typeof row.decommissioned_at === "string" ? row.decommissioned_at : null,
    configuration: row.configuration && typeof row.configuration === "object"
      ? row.configuration as Record<string, unknown>
      : {},
  };
}

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function createSupabaseMediaStore(client: SupabaseClient): MediaStore {
  async function rpc(name: string, params: Record<string, unknown>): Promise<Record<string, unknown>> {
    const { data, error } = await client.rpc(name, params);
    if (error) throw new Error(`Database error in ${name}: ${error.message}`);
    return data && typeof data === "object" ? data as Record<string, unknown> : {};
  }

  return {
    async getCallerProfile(userId: string): Promise<CallerProfile | null> {
      const { data, error } = await client
        .from("users")
        .select("id, org_id, role, is_deleted, email")
        .eq("id", userId)
        .maybeSingle();
      if (error) throw new Error(`Failed to load caller profile: ${error.message}`);
      if (!data) return null;
      return {
        id: str(data.id),
        orgId: typeof data.org_id === "string" && data.org_id.trim() ? data.org_id : null,
        // Fail closed: missing/unexpected role never elevates to artist or admin.
        role: str(data.role, ""),
        isDeleted: data.is_deleted === true,
        email: str(data.email),
      };
    },

    async getOrganization(orgId: string): Promise<OrganizationRow | null> {
      const { data, error } = await client
        .from("organizations")
        .select("id, name")
        .eq("id", orgId)
        .maybeSingle();
      if (error) throw new Error(`Failed to load organization: ${error.message}`);
      return data ? { id: str(data.id), name: str(data.name) } : null;
    },

    async getActiveProvider(
      orgId: string,
      storageClass: StorageClass = "private_media",
    ): Promise<StorageProviderRow | null> {
      const { data, error } = await client
        .from("storage_providers")
        .select(
          "id, organization_id, provider_type, storage_class, bucket_key, is_active, allow_new_uploads, decommissioned_at, configuration",
        )
        .eq("organization_id", orgId)
        .eq("storage_class", storageClass)
        .eq("is_active", true)
        .maybeSingle();
      if (error) throw new Error(`Failed to load storage provider: ${error.message}`);
      return data ? mapProvider(data as Record<string, unknown>) : null;
    },

    async getProviderById(orgId: string, providerId: string): Promise<StorageProviderRow | null> {
      const { data, error } = await client
        .from("storage_providers")
        .select(
          "id, organization_id, provider_type, storage_class, bucket_key, is_active, allow_new_uploads, decommissioned_at, configuration",
        )
        .eq("organization_id", orgId)
        .eq("id", providerId)
        .maybeSingle();
      if (error) throw new Error(`Failed to load storage provider by id: ${error.message}`);
      return data ? mapProvider(data as Record<string, unknown>) : null;
    },

    async listOrgProviders(orgId: string): Promise<StorageProviderRow[]> {
      const { data, error } = await client
        .from("storage_providers")
        .select(
          "id, organization_id, provider_type, storage_class, bucket_key, is_active, allow_new_uploads, decommissioned_at, configuration",
        )
        .eq("organization_id", orgId)
        .in("storage_class", ["portfolio", "private_media"]);
      if (error) throw new Error(`Failed to list org storage providers: ${error.message}`);
      return (data ?? []).map((row) => mapProvider(row as Record<string, unknown>));
    },

    async verifyEntityOwnership(
      orgId: string,
      category: "client_photo" | "appointment_image" | "artist_portfolio",
      entityId: string,
    ): Promise<boolean> {
      if (!UUID_REGEX.test(entityId)) return false;
      if (category === "client_photo") {
        const { data, error } = await client
          .from("clients")
          .select("id, org_id, is_deleted")
          .eq("id", entityId)
          .eq("org_id", orgId)
          .maybeSingle();
        if (error) throw new Error(`Failed to verify client ownership: ${error.message}`);
        return Boolean(data && data.is_deleted !== true);
      }
      if (category === "appointment_image") {
        const { data, error } = await client
          .from("appointments")
          .select("id, org_id, is_deleted")
          .eq("id", entityId)
          .eq("org_id", orgId)
          .maybeSingle();
        if (error) throw new Error(`Failed to verify appointment ownership: ${error.message}`);
        return Boolean(data && data.is_deleted !== true);
      }
      const { data, error } = await client
        .from("users")
        .select("id, org_id, is_deleted, role")
        .eq("id", entityId)
        .eq("org_id", orgId)
        .maybeSingle();
      if (error) throw new Error(`Failed to verify artist ownership: ${error.message}`);
      return Boolean(data && data.is_deleted !== true && data.role !== "su");
    },

    async getUsage(orgId: string): Promise<UsageRow | null> {
      const { data, error } = await client
        .from("organization_storage_usage")
        .select(
          "organization_id, storage_quota_bytes, storage_used_bytes, storage_reserved_bytes, uploads_disabled, last_reconciled_at, updated_at",
        )
        .eq("organization_id", orgId)
        .maybeSingle();
      if (error) throw new Error(`Failed to load storage usage: ${error.message}`);
      return data ? mapUsage(data as Record<string, unknown>) : null;
    },

    async countMedia(orgId: string): Promise<number> {
      const { count, error } = await client
        .from("media_objects")
        .select("id", { count: "exact", head: true })
        .eq("organization_id", orgId);
      if (error) throw new Error(`Failed to count media: ${error.message}`);
      return count ?? 0;
    },

    async reserveUpload(input: ReserveInput): Promise<Record<string, unknown>> {
      return await rpc("media_reserve_upload", {
        p_organization_id: input.organizationId,
        p_user_id: input.userId,
        p_provider_id: input.providerId,
        p_media_id: input.mediaId,
        p_object_key: input.objectKey,
        p_thumbnail_object_key: input.thumbnailObjectKey,
        p_original_filename: input.originalFilename,
        p_media_category: input.mediaCategory,
        p_entity_id: input.entityId,
        p_content_type: input.contentType,
        p_thumbnail_content_type: input.thumbnailContentType,
        p_expected_size_bytes: input.expectedSizeBytes,
        p_expected_thumbnail_size_bytes: input.expectedThumbnailSizeBytes,
        p_width: input.width,
        p_height: input.height,
        p_idempotency_key: input.idempotencyKey,
        p_expires_at: input.expiresAt,
        p_replaces_media_id: input.replacesMediaId,
        p_request_fingerprint: input.requestFingerprint ?? null,
      });
    },

    async getUploadSession(sessionId: string): Promise<SessionRow | null> {
      const { data, error } = await client
        .from("media_upload_sessions")
        .select("*")
        .eq("id", sessionId)
        .maybeSingle();
      if (error) throw new Error(`Failed to load upload session: ${error.message}`);
      return data ? mapSession(data as Record<string, unknown>) : null;
    },

    async beginFinalize(sessionId: string, actorId: string): Promise<Record<string, unknown>> {
      return await rpc("media_begin_finalize", {
        p_session_id: sessionId,
        p_actor_id: actorId,
      });
    },

    async releaseFinalizeLock(sessionId: string, finalizingToken: string): Promise<Record<string, unknown>> {
      return await rpc("media_release_finalize_lock", {
        p_session_id: sessionId,
        p_finalizing_token: finalizingToken,
      });
    },

    async finalizeUpload(
      sessionId: string,
      actualSizeBytes: number,
      actualThumbnailSizeBytes: number,
      finalizingToken?: string | null,
      actorId?: string | null,
      actorRole?: string | null,
    ): Promise<Record<string, unknown>> {
      return await rpc("media_finalize_upload", {
        p_session_id: sessionId,
        p_actual_size_bytes: actualSizeBytes,
        p_actual_thumbnail_size_bytes: actualThumbnailSizeBytes,
        p_finalizing_token: finalizingToken ?? null,
        p_actor_id: actorId ?? null,
        p_actor_role: actorRole ?? null,
      });
    },

    async failUpload(
      sessionId: string,
      reason: string,
      status: "failed" | "cancelled",
      finalizingToken?: string | null,
      actorId?: string | null,
      actorRole?: string | null,
    ): Promise<Record<string, unknown>> {
      return await rpc("media_fail_upload", {
        p_session_id: sessionId,
        p_reason: reason,
        p_status: status,
        p_finalizing_token: finalizingToken ?? null,
        p_actor_id: actorId ?? null,
        p_actor_role: actorRole ?? null,
      });
    },

    async getMedia(mediaId: string): Promise<MediaRow | null> {
      const { data, error } = await client
        .from("media_objects")
        .select("*")
        .eq("id", mediaId)
        .maybeSingle();
      if (error) throw new Error(`Failed to load media: ${error.message}`);
      return data ? mapMedia(data as Record<string, unknown>) : null;
    },

    async listMedia(orgId: string, options: ListMediaOptions): Promise<MediaRow[]> {
      let query = client
        .from("media_objects")
        .select("*")
        .eq("organization_id", orgId);
      if (options.category) query = query.eq("media_category", options.category);
      if (options.entityId) query = query.eq("entity_id", options.entityId);
      const { data, error } = await query
        .order("created_at", { ascending: false })
        .range(options.offset, options.offset + options.limit - 1);
      if (error) throw new Error(`Failed to list media: ${error.message}`);
      return (data ?? []).map((row) => mapMedia(row as Record<string, unknown>));
    },

    async updateMediaEntity(
      mediaId: string,
      orgId: string,
      entityId: string | null,
    ): Promise<MediaRow | null> {
      const { data, error } = await client
        .from("media_objects")
        .update({ entity_id: entityId })
        .eq("id", mediaId)
        .eq("organization_id", orgId)
        .select("*")
        .maybeSingle();
      if (error) throw new Error(`Failed to update media tag: ${error.message}`);
      return data ? mapMedia(data as Record<string, unknown>) : null;
    },

    async deleteRecord(
      mediaId: string,
      orgId: string,
      actorId: string,
      actorRole: string,
    ): Promise<Record<string, unknown>> {
      return await rpc("media_delete_record", {
        p_media_id: mediaId,
        p_organization_id: orgId,
        p_actor_id: actorId,
        p_actor_role: actorRole,
      });
    },

    async reconcileUsage(orgId: string): Promise<Record<string, unknown>> {
      return await rpc("media_reconcile_usage", { p_organization_id: orgId });
    },

    async expireSessions(orgId: string): Promise<number> {
      const { data, error } = await client.rpc("media_expire_sessions", {
        p_organization_id: orgId,
      });
      if (error) throw new Error(`Failed to expire upload sessions: ${error.message}`);
      return num(data);
    },

    async listActiveObjectKeys(orgId: string, bucketKey?: string): Promise<string[]> {
      const pageSize = 1000;
      const maxRows = 5_000_000;
      const keys: string[] = [];

      // Query active sessions (including 'finalizing') BEFORE finalized media.
      let lastSessionId: string | null = null;
      let sessionRowCount = 0;
      for (;;) {
        let query = client
          .from("media_upload_sessions")
          .select("id, object_key, thumbnail_object_key")
          .eq("organization_id", orgId)
          .in("status", ["pending", "uploaded", "finalizing"]);
        if (bucketKey) query = query.eq("bucket_key", bucketKey);
        if (lastSessionId !== null) query = query.gt("id", lastSessionId);
        const { data, error } = await query
          .order("id", { ascending: true })
          .limit(pageSize);
        if (error) throw new Error(`Failed to load active upload keys: ${error.message}`);
        const rows = data ?? [];
        if (rows.length === 0) break;
        for (const row of rows) {
          if (typeof row.id !== "string" || row.id.length === 0) {
            throw new Error("Active upload row is missing its id.");
          }
          if (typeof row.object_key === "string") keys.push(row.object_key);
          if (typeof row.thumbnail_object_key === "string") keys.push(row.thumbnail_object_key);
          keys.push(stagingObjectKey(orgId, row.id, "original"));
          keys.push(stagingObjectKey(orgId, row.id, "thumbnail"));
        }
        lastSessionId = rows[rows.length - 1].id as string;
        sessionRowCount += rows.length;
        if (sessionRowCount > maxRows) throw new Error("Active upload listing exceeded the safety limit.");
      }

      let lastMediaId: string | null = null;
      let mediaRowCount = 0;
      for (;;) {
        let query = client
          .from("media_objects")
          .select("id, object_key, thumbnail_object_key")
          .eq("organization_id", orgId);
        if (bucketKey) query = query.eq("bucket_key", bucketKey);
        if (lastMediaId !== null) query = query.gt("id", lastMediaId);
        const { data, error } = await query
          .order("id", { ascending: true })
          .limit(pageSize);
        if (error) throw new Error(`Failed to load media keys: ${error.message}`);
        const rows = data ?? [];
        if (rows.length === 0) break;
        for (const row of rows) {
          if (typeof row.id !== "string" || row.id.length === 0) {
            throw new Error("Media object row is missing its id.");
          }
          if (typeof row.object_key === "string") keys.push(row.object_key);
          if (typeof row.thumbnail_object_key === "string") keys.push(row.thumbnail_object_key);
        }
        lastMediaId = rows[rows.length - 1].id as string;
        mediaRowCount += rows.length;
        if (mediaRowCount > maxRows) throw new Error("Media object listing exceeded the safety limit.");
      }

      return keys;
    },

    async listMediaObjectSizes(orgId: string, bucketKey?: string): Promise<MediaSizeEntry[]> {
      const pageSize = 1000;
      const maxRows = 5_000_000;
      const entries: MediaSizeEntry[] = [];
      let lastMediaId: string | null = null;
      let rowCount = 0;
      for (;;) {
        let query = client
          .from("media_objects")
          .select("id, object_key, file_size_bytes, thumbnail_object_key, thumbnail_size_bytes, bucket_key, provider_type")
          .eq("organization_id", orgId);
        if (bucketKey) query = query.eq("bucket_key", bucketKey);
        if (lastMediaId !== null) query = query.gt("id", lastMediaId);
        const { data, error } = await query
          .order("id", { ascending: true })
          .limit(pageSize);
        if (error) throw new Error(`Failed to load media sizes: ${error.message}`);
        const rows = data ?? [];
        if (rows.length === 0) break;
        for (const row of rows) {
          if (typeof row.id !== "string" || row.id.length === 0) {
            throw new Error("Media size row is missing its id.");
          }
          if (typeof row.object_key !== "string") continue;
          entries.push({
            objectKey: row.object_key,
            fileSizeBytes: num(row.file_size_bytes),
            thumbnailObjectKey: typeof row.thumbnail_object_key === "string" ? row.thumbnail_object_key : null,
            thumbnailSizeBytes: num(row.thumbnail_size_bytes),
            bucketKey: typeof row.bucket_key === "string" ? row.bucket_key : undefined,
            providerType: typeof row.provider_type === "string" ? row.provider_type : undefined,
          });
        }
        lastMediaId = rows[rows.length - 1].id as string;
        rowCount += rows.length;
        if (rowCount > maxRows) throw new Error("Media size listing exceeded the safety limit.");
      }
      return entries;
    },

    async logAudit(entry: AuditEntry): Promise<void> {
      const { error } = await client.from("storage_audit_logs").insert({
        organization_id: entry.organizationId,
        actor_id: entry.actorId,
        actor_role: entry.actorRole,
        action: entry.action,
        media_id: entry.mediaId ?? null,
        object_key: entry.objectKey ?? null,
        details: entry.details ?? {},
      });
      if (error) console.warn("media-storage audit log failed:", error.message);
    },

    async logAuditOrThrow(entry: AuditEntry): Promise<void> {
      const { error } = await client.from("storage_audit_logs").insert({
        organization_id: entry.organizationId,
        actor_id: entry.actorId,
        actor_role: entry.actorRole,
        action: entry.action,
        media_id: entry.mediaId ?? null,
        object_key: entry.objectKey ?? null,
        details: entry.details ?? {},
      });
      if (error) throw new Error(`Audit write failed: ${error.message}`);
    },
  };
}
