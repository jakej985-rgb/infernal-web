import type { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2";
import type { StorageProviderRowLike } from "../shared/storage/routing.ts";
import type {
  AppointmentCheck,
  CallerProfile,
  ClientCheck,
  DocumentAuditEntry,
  DocumentRow,
  DocumentSessionRow,
  PrivateDocumentStore,
  ReserveDocumentInput,
} from "./store.ts";
import { ApiError } from "./validation.ts";

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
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

function mapDoc(row: Record<string, unknown>, clientDeletedMap?: Map<string, boolean>): DocumentRow {
  const clientId = str(row.client_id);
  return {
    id: str(row.id),
    organizationId: str(row.organization_id),
    clientId,
    clientDeleted: clientDeletedMap?.get(clientId) ?? false,
    appointmentId: typeof row.appointment_id === "string" ? row.appointment_id : null,
    uploadedBy: typeof row.uploaded_by === "string" ? row.uploaded_by : null,
    providerId: str(row.provider_id),
    providerType: str(row.provider_type),
    storageClass: "private_document",
    bucketKey: str(row.bucket_key),
    objectKey: str(row.object_key),
    originalFilename: str(row.original_filename),
    title: str(row.title),
    notes: str(row.notes),
    documentType: str(row.document_type),
    accessScope: str(row.access_scope),
    contentType: str(row.content_type),
    fileSizeBytes: num(row.file_size_bytes),
    sha256Hex: typeof row.sha256_hex === "string" ? row.sha256_hex : null,
    status: str(row.status),
    createdAt: str(row.created_at),
    updatedAt: str(row.updated_at),
  };
}

function mapSession(row: Record<string, unknown>): DocumentSessionRow {
  return {
    id: str(row.id),
    organizationId: str(row.organization_id),
    clientId: str(row.client_id),
    appointmentId: typeof row.appointment_id === "string" ? row.appointment_id : null,
    userId: str(row.user_id),
    providerId: str(row.provider_id),
    providerType: str(row.provider_type),
    storageClass: "private_document",
    bucketKey: str(row.bucket_key),
    documentId: str(row.document_id),
    objectKey: str(row.object_key),
    stagingObjectKey: str(row.staging_object_key),
    originalFilename: str(row.original_filename),
    title: str(row.title),
    notes: str(row.notes),
    documentType: str(row.document_type),
    contentType: str(row.content_type),
    expectedSizeBytes: num(row.expected_size_bytes),
    actualSizeBytes: row.actual_size_bytes === null || row.actual_size_bytes === undefined
      ? null
      : num(row.actual_size_bytes),
    status: str(row.status),
    finalizingToken: typeof row.finalizing_token === "string" ? row.finalizing_token : null,
    idempotencyKey: typeof row.idempotency_key === "string" ? row.idempotency_key : null,
    requestFingerprint: str(row.request_fingerprint),
    expiresAt: str(row.expires_at),
    createdAt: str(row.created_at),
    updatedAt: str(row.updated_at),
  };
}

export function createSupabasePrivateDocumentStore(client: SupabaseClient): PrivateDocumentStore {
  async function rpc(name: string, params: Record<string, unknown>): Promise<Record<string, unknown>> {
    const { data, error } = await client.rpc(name, params);
    if (error) throw new Error(`Database error in ${name}`);
    return data && typeof data === "object" ? data as Record<string, unknown> : {};
  }

  async function loadClientDeletedMap(orgId: string, clientIds: string[]): Promise<Map<string, boolean>> {
    const result = new Map<string, boolean>();
    const unique = [...new Set(clientIds.filter(Boolean))];
    if (unique.length === 0) return result;
    const { data, error } = await client
      .from("clients")
      .select("id, is_deleted")
      .eq("org_id", orgId)
      .in("id", unique);
    if (error) throw new Error("Failed to check client statuses.");
    for (const row of data ?? []) {
      result.set(str(row.id), row.is_deleted === true);
    }
    return result;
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
        // Fail-closed: never default missing role to "artist" or "admin".
        role: str(data.role, ""),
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

    async verifyAppointment(orgId: string, appointmentId: string): Promise<AppointmentCheck> {
      const { data, error } = await client
        .from("appointments")
        .select("id, org_id, is_deleted, client_id")
        .eq("id", appointmentId)
        .eq("org_id", orgId)
        .maybeSingle();
      if (error) {
        // A-03: Fail closed on all DB errors (RLS, transient, schema mismatch, etc.).
        // public.appointments.client_id is present from migration 00_base_schema.sql.
        throw new Error("Failed to verify appointment ownership.");
      }
      if (!data) return { exists: false, isDeleted: false, clientId: null };
      if (
        typeof data !== "object" ||
        Array.isArray(data) ||
        typeof data.id !== "string" ||
        data.id.trim().toLowerCase() !== appointmentId.trim().toLowerCase() ||
        data.org_id !== orgId ||
        (data.client_id !== null && data.client_id !== undefined && !UUID_REGEX.test(String(data.client_id)))
      ) {
        throw new Error("Malformed appointment ownership response.");
      }
      return {
        exists: true,
        isDeleted: data.is_deleted === true,
        clientId: typeof data.client_id === "string"
          ? data.client_id.trim().toLowerCase()
          : null,
      };
    },

    async getActiveRoute(orgId: string): Promise<StorageProviderRowLike | null> {
      const { data, error } = await client
        .from("storage_providers")
        .select("id, organization_id, provider_type, storage_class, bucket_key, is_active, allow_new_uploads, decommissioned_at")
        .eq("organization_id", orgId)
        .eq("storage_class", "private_document")
        .eq("is_active", true)
        .eq("allow_new_uploads", true)
        .is("decommissioned_at", null)
        .maybeSingle();
      if (error) throw new Error("Failed to load document storage route.");
      return data ? mapProvider(data as Record<string, unknown>) : null;
    },

    async getProviderById(orgId: string, providerId: string): Promise<StorageProviderRowLike | null> {
      const { data, error } = await client
        .from("storage_providers")
        .select("id, organization_id, provider_type, storage_class, bucket_key, is_active, allow_new_uploads, decommissioned_at")
        .eq("id", providerId)
        .eq("organization_id", orgId)
        .maybeSingle();
      if (error) throw new Error("Failed to load document storage provider.");
      return data ? mapProvider(data as Record<string, unknown>) : null;
    },

    async reserveUpload(input: ReserveDocumentInput) {
      return await rpc("document_reserve_upload", {
        p_organization_id: input.organizationId,
        p_actor_id: input.actorId,
        p_client_id: input.clientId,
        p_appointment_id: input.appointmentId,
        p_document_id: input.documentId,
        p_object_key: input.objectKey,
        p_staging_object_key: input.stagingObjectKey,
        p_original_filename: input.originalFilename,
        p_title: input.title,
        p_notes: input.notes,
        p_document_type: input.documentType,
        p_content_type: input.contentType,
        p_expected_size_bytes: input.expectedSizeBytes,
        p_idempotency_key: input.idempotencyKey,
        p_request_fingerprint: input.requestFingerprint,
        p_expires_at: input.expiresAt,
      });
    },

    async getSession(sessionId: string): Promise<DocumentSessionRow | null> {
      const { data, error } = await client
        .from("document_upload_sessions")
        .select("*")
        .eq("id", sessionId)
        .maybeSingle();
      if (error) throw new Error("Failed to load upload session.");
      return data ? mapSession(data as Record<string, unknown>) : null;
    },

    async beginFinalize(sessionId: string, actorId: string) {
      return await rpc("document_begin_finalize", {
        p_session_id: sessionId,
        p_actor_id: actorId,
      });
    },

    async releaseFinalizeLock(sessionId: string, finalizingToken: string) {
      return await rpc("document_release_finalize_lock", {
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
      return await rpc("document_finalize_upload", {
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
      return await rpc("document_fail_upload", {
        p_session_id: sessionId,
        p_actor_id: actorId,
        p_reason: reason,
        p_status: status,
        p_finalizing_token: finalizingToken,
      });
    },

    async expireSessions(orgId: string): Promise<number> {
      const { data, error } = await client.rpc("document_expire_sessions", { p_organization_id: orgId });
      if (error) throw new Error("Failed to expire upload sessions.");
      return num(data);
    },

    async getDocument(documentId: string): Promise<DocumentRow | null> {
      const { data, error } = await client
        .from("client_documents")
        .select("*")
        .eq("id", documentId)
        .maybeSingle();
      if (error) throw new Error("Failed to load document.");
      if (!data) return null;
      const row = data as Record<string, unknown>;
      const deletedMap = await loadClientDeletedMap(str(row.organization_id), [str(row.client_id)]);
      return mapDoc(row, deletedMap);
    },

    async listDocuments(orgId: string, options): Promise<DocumentRow[]> {
      let query = client
        .from("client_documents")
        .select("*")
        .eq("organization_id", orgId)
        .eq("status", "active");
      if (options.clientId) query = query.eq("client_id", options.clientId);
      if (options.appointmentId) query = query.eq("appointment_id", options.appointmentId);
      if (options.documentType) query = query.eq("document_type", options.documentType);
      const { data, error } = await query
        .order("created_at", { ascending: false })
        .range(options.offset, options.offset + options.limit - 1);
      if (error) throw new Error("Failed to list documents.");
      const rows = (data ?? []) as Record<string, unknown>[];
      const deletedMap = await loadClientDeletedMap(orgId, rows.map((r) => str(r.client_id)));
      return rows.map((r) => mapDoc(r, deletedMap));
    },

    async beginDelete(documentId: string, orgId: string, actorId: string, reason = null) {
      return await rpc("document_begin_delete", {
        p_document_id: documentId,
        p_organization_id: orgId,
        p_actor_id: actorId,
        p_reason: reason,
      });
    },

    async confirmStorageDeleted(documentId: string, orgId: string, actorId: string) {
      return await rpc("document_confirm_storage_deleted", {
        p_document_id: documentId,
        p_organization_id: orgId,
        p_actor_id: actorId,
      });
    },

    async updateMetadata(input) {
      return await rpc("document_update_metadata", {
        p_document_id: input.documentId,
        p_organization_id: input.organizationId,
        p_actor_id: input.actorId,
        p_title: input.title,
        p_notes: input.notes,
        p_document_type: input.documentType,
        p_update_appointment: input.updateAppointment,
        p_appointment_id: input.appointmentId,
      });
    },

    async logAuditOrThrow(entry: DocumentAuditEntry): Promise<void> {
      const { error } = await client.from("document_audit_logs").insert({
        organization_id: entry.organizationId,
        actor_id: entry.actorId,
        actor_role: entry.actorRole,
        action: entry.action,
        document_id: entry.documentId ?? null,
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
