import type { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2";
import type { StorageProviderRowLike } from "../shared/storage/routing.ts";
import type {
  CallerProfile,
  ClientCheck,
  IdScanAuditEntry,
  IdScanRow,
  IdScanSessionRow,
  IdScanStore,
  ReserveIdScanInput,
} from "./store.ts";
import { ApiError } from "./validation.ts";

const str = (v: unknown, fallback = ""): string => (typeof v === "string" ? v : fallback);
const num = (v: unknown, fallback = 0): number => {
  const n = typeof v === "number" ? v : Number(v);
  return Number.isFinite(n) ? n : fallback;
};

function mapProvider(row: Record<string, unknown>): StorageProviderRowLike {
  return {
    id: str(row.id),
    organizationId: str(row.organization_id),
    providerType: str(row.provider_type),
    storageClass: str(row.storage_class) as StorageProviderRowLike["storageClass"],
    bucketKey: str(row.bucket_key),
    isActive: row.is_active === true,
    allowNewUploads: row.allow_new_uploads === true,
    decommissionedAt: typeof row.decommissioned_at === "string" ? row.decommissioned_at : null,
  };
}

function mapScan(row: Record<string, unknown>, clientDeletedMap?: Map<string, boolean>): IdScanRow {
  const clientId = str(row.client_id);
  return {
    id: str(row.id),
    organizationId: str(row.organization_id),
    clientId,
    clientDeleted: clientDeletedMap?.get(clientId) ?? false,
    uploadedBy: typeof row.uploaded_by === "string" ? row.uploaded_by : null,
    providerId: str(row.provider_id),
    providerType: str(row.provider_type),
    storageClass: "id_scan",
    bucketKey: str(row.bucket_key),
    objectKey: str(row.object_key),
    idDocumentType: str(row.id_document_type),
    scanSide: str(row.scan_side),
    contentType: str(row.content_type),
    fileSizeBytes: num(row.file_size_bytes),
    sha256Hex: typeof row.sha256_hex === "string" ? row.sha256_hex : null,
    status: str(row.status),
    retentionExpiresAt: typeof row.retention_expires_at === "string" ? row.retention_expires_at : null,
    legalHold: row.legal_hold === true,
    legalHoldReason: typeof row.legal_hold_reason === "string" ? row.legal_hold_reason : null,
    legalHoldSetAt: typeof row.legal_hold_set_at === "string" ? row.legal_hold_set_at : null,
    legalHoldSetBy: typeof row.legal_hold_set_by === "string" ? row.legal_hold_set_by : null,
    createdAt: str(row.created_at),
    updatedAt: str(row.updated_at),
  };
}

function mapSession(row: Record<string, unknown>): IdScanSessionRow {
  return {
    id: str(row.id),
    organizationId: str(row.organization_id),
    clientId: str(row.client_id),
    userId: str(row.user_id),
    providerId: str(row.provider_id),
    providerType: str(row.provider_type),
    storageClass: "id_scan",
    bucketKey: str(row.bucket_key),
    idScanId: str(row.id_scan_id),
    objectKey: str(row.object_key),
    stagingObjectKey: str(row.staging_object_key),
    idDocumentType: str(row.id_document_type),
    scanSide: str(row.scan_side),
    contentType: str(row.content_type),
    expectedSizeBytes: num(row.expected_size_bytes),
    actualSizeBytes: row.actual_size_bytes === null || row.actual_size_bytes === undefined
      ? null
      : num(row.actual_size_bytes),
    retentionExpiresAt: typeof row.retention_expires_at === "string" ? row.retention_expires_at : null,
    status: str(row.status),
    finalizingToken: typeof row.finalizing_token === "string" ? row.finalizing_token : null,
    idempotencyKey: typeof row.idempotency_key === "string" ? row.idempotency_key : null,
    requestFingerprint: str(row.request_fingerprint),
    expiresAt: str(row.expires_at),
    createdAt: str(row.created_at),
    updatedAt: str(row.updated_at),
  };
}

export function createSupabaseIdScanStore(client: SupabaseClient): IdScanStore {
  async function rpc(name: string, params: Record<string, unknown>): Promise<Record<string, unknown>> {
    const { data, error } = await client.rpc(name, params);
    if (error) throw new Error(`Database error in ${name}`);
    return data && typeof data === "object" ? data as Record<string, unknown> : {};
  }

  async function loadClientDeletedMap(orgId: string, clientIds: string[]): Promise<Map<string, boolean>> {
    const map = new Map<string, boolean>();
    const unique = [...new Set(clientIds.filter(Boolean))];
    if (unique.length === 0) return map;
    const { data, error } = await client
      .from("clients")
      .select("id, is_deleted")
      .eq("org_id", orgId)
      .in("id", unique);
    if (error) throw new Error("Failed to check client statuses.");
    for (const row of data ?? []) {
      map.set(str(row.id), row.is_deleted === true);
    }
    return map;
  }

  return {
    async getCallerProfile(userId: string): Promise<CallerProfile | null> {
      const { data, error } = await client
        .from("users")
        .select("id, org_id, role, is_deleted")
        .eq("id", userId)
        .maybeSingle();
      if (error) throw new Error("Failed to load caller profile.");
      if (!data) return null;
      return {
        id: str(data.id),
        orgId: typeof data.org_id === "string" && data.org_id.trim() ? data.org_id.trim() : null,
        role: str(data.role, ""), // Fail-closed.
        isDeleted: data.is_deleted === true,
      };
    },

    async verifyClient(orgId: string, clientId: string): Promise<ClientCheck> {
      const { data, error } = await client
        .from("clients")
        .select("id, is_deleted")
        .eq("id", clientId)
        .eq("org_id", orgId)
        .maybeSingle();
      if (error) throw new Error("Failed to verify client ownership.");
      if (!data) return { exists: false, isDeleted: false };
      return { exists: true, isDeleted: data.is_deleted === true };
    },

    async getActiveRoute(orgId: string): Promise<StorageProviderRowLike | null> {
      const { data, error } = await client
        .from("storage_providers")
        .select("id, organization_id, provider_type, storage_class, bucket_key, is_active, allow_new_uploads, decommissioned_at")
        .eq("organization_id", orgId)
        .eq("storage_class", "id_scan")
        .eq("is_active", true)
        .eq("allow_new_uploads", true)
        .is("decommissioned_at", null)
        .maybeSingle();
      if (error) throw new Error("Failed to load ID scan storage route.");
      return data ? mapProvider(data as Record<string, unknown>) : null;
    },

    async getProviderById(orgId: string, providerId: string): Promise<StorageProviderRowLike | null> {
      const { data, error } = await client
        .from("storage_providers")
        .select("id, organization_id, provider_type, storage_class, bucket_key, is_active, allow_new_uploads, decommissioned_at")
        .eq("id", providerId)
        .eq("organization_id", orgId)
        .maybeSingle();
      if (error) throw new Error("Failed to load ID scan storage provider.");
      return data ? mapProvider(data as Record<string, unknown>) : null;
    },

    async reserveUpload(input: ReserveIdScanInput) {
      return await rpc("id_scan_reserve_upload", {
        p_organization_id: input.organizationId,
        p_actor_id: input.actorId,
        p_client_id: input.clientId,
        p_id_scan_id: input.idScanId,
        p_object_key: input.objectKey,
        p_staging_object_key: input.stagingObjectKey,
        p_id_document_type: input.idDocumentType,
        p_scan_side: input.scanSide,
        p_content_type: input.contentType,
        p_expected_size_bytes: input.expectedSizeBytes,
        p_idempotency_key: input.idempotencyKey,
        p_request_fingerprint: input.requestFingerprint,
        p_expires_at: input.expiresAt,
        p_retention_expires_at: input.retentionExpiresAt,
      });
    },

    async getSession(sessionId: string): Promise<IdScanSessionRow | null> {
      const { data, error } = await client
        .from("id_scan_upload_sessions")
        .select("*")
        .eq("id", sessionId)
        .maybeSingle();
      if (error) throw new Error("Failed to load ID scan upload session.");
      return data ? mapSession(data as Record<string, unknown>) : null;
    },

    async beginFinalize(sessionId: string, actorId: string) {
      return await rpc("id_scan_begin_finalize", {
        p_session_id: sessionId,
        p_actor_id: actorId,
      });
    },

    async releaseFinalizeLock(sessionId: string, finalizingToken: string) {
      return await rpc("id_scan_release_finalize_lock", {
        p_session_id: sessionId,
        p_finalizing_token: finalizingToken,
      });
    },

    async finalizeUpload(
      sessionId: string,
      actorId: string,
      actualSizeBytes: number,
      finalizingToken: string,
      sha256Hex: string | null = null,
    ) {
      return await rpc("id_scan_finalize_upload", {
        p_session_id: sessionId,
        p_actor_id: actorId,
        p_actual_size_bytes: actualSizeBytes,
        p_finalizing_token: finalizingToken,
        p_sha256_hex: sha256Hex,
      });
    },

    async failUpload(
      sessionId: string,
      actorId: string | null,
      reason: string,
      status: "failed" | "cancelled",
      finalizingToken: string | null = null,
    ) {
      return await rpc("id_scan_fail_upload", {
        p_session_id: sessionId,
        p_actor_id: actorId,
        p_reason: reason,
        p_status: status,
        p_finalizing_token: finalizingToken,
      });
    },

    async getIdScan(idScanId: string): Promise<IdScanRow | null> {
      const { data, error } = await client
        .from("client_id_scans")
        .select("*")
        .eq("id", idScanId)
        .maybeSingle();
      if (error) throw new Error("Failed to load ID scan.");
      if (!data) return null;
      const row = data as Record<string, unknown>;
      const deletedMap = await loadClientDeletedMap(str(row.organization_id), [str(row.client_id)]);
      return mapScan(row, deletedMap);
    },

    async listIdScans(orgId: string, options): Promise<IdScanRow[]> {
      let query = client
        .from("client_id_scans")
        .select("*")
        .eq("organization_id", orgId)
        .eq("status", "active");
      if (options.clientId) query = query.eq("client_id", options.clientId);
      const { data, error } = await query
        .order("created_at", { ascending: false })
        .range(options.offset, options.offset + options.limit - 1);
      if (error) throw new Error("Failed to list ID scans.");
      const rows = (data ?? []) as Record<string, unknown>[];
      const deletedMap = await loadClientDeletedMap(orgId, rows.map((r) => str(r.client_id)));
      const mapped = rows.map((r) => mapScan(r, deletedMap));
      return options.includeDeletedClients ? mapped : mapped.filter((s) => !s.clientDeleted);
    },

    async beginDelete(idScanId: string, orgId: string, actorId: string, reason = null) {
      return await rpc("id_scan_begin_delete", {
        p_id_scan_id: idScanId,
        p_organization_id: orgId,
        p_actor_id: actorId,
        p_reason: reason,
      });
    },

    async confirmStorageDeleted(idScanId: string, orgId: string, actorId: string) {
      return await rpc("id_scan_confirm_storage_deleted", {
        p_id_scan_id: idScanId,
        p_organization_id: orgId,
        p_actor_id: actorId,
      });
    },

    async setLegalHold(idScanId: string, orgId: string, actorId: string, legalHold: boolean, reason: string) {
      return await rpc("id_scan_set_legal_hold", {
        p_id_scan_id: idScanId,
        p_organization_id: orgId,
        p_actor_id: actorId,
        p_legal_hold: legalHold,
        p_reason: reason,
      });
    },

    async updateRetention(idScanId: string, orgId: string, actorId: string, retentionExpiresAt: string | null) {
      return await rpc("id_scan_update_retention", {
        p_id_scan_id: idScanId,
        p_organization_id: orgId,
        p_actor_id: actorId,
        p_retention_expires_at: retentionExpiresAt,
      });
    },

    async logAuditOrThrow(entry: IdScanAuditEntry): Promise<void> {
      const { error } = await client.from("id_scan_audit_logs").insert({
        organization_id: entry.organizationId,
        actor_id: entry.actorId,
        actor_role: entry.actorRole,
        action: entry.action,
        id_scan_id: entry.idScanId ?? null,
        client_id: entry.clientId ?? null,
        request_id: entry.requestId ?? null,
        details: entry.details ?? {},
      });
      if (error) {
        throw new ApiError(503, "audit_unavailable", "Audit logging is temporarily unavailable. Request aborted.");
      }
    },
  };
}
