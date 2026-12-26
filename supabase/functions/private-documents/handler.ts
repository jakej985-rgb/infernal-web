// Request handler for private-documents Edge Function.
//
// Security guarantees:
//   * Admin-only access until artist/client assignment authorization exists.
//   * Platform 'su' denied on every action.
//   * Server-controlled routing via isolated R2_DOCS_* registry.
//   * Existing objects always resolve via stored immutable provider identity.
//   * Staging-only presigned PUT URLs signing Content-Type + Content-Length.
//   * Atomic finalizing lock prevents finalize/abort races.
//   * Header + tail structural validation bound by ETag (If-Match).
//   * PDF uploads disabled by default (D9).
//   * Fail-closed audit logging before download URL issuance and metadata list.
//   * Zero object keys, provider IDs, or signed URLs in metadata listings.

import {
  buildSafeContentDisposition,
  validateObjectHeaderAndTail,
} from "../shared/storage/file_validation.ts";
import { StorageProviderError } from "../shared/storage/provider.ts";
import {
  resolveProviderForExistingObject,
  resolveProviderForNewUpload,
} from "../shared/storage/routing.ts";
import type { VerifiedStorageCallerContext } from "../shared/storage/broker_routing.ts";
import type { BucketRegistry } from "../shared/storage/routing.ts";
import { sha256Hex } from "../shared/storage/sigv4.ts";
import type { DocumentRow, PrivateDocumentStore } from "./store.ts";
import {
  ApiError,
  assertAllowedKeys,
  buildDocumentKeys,
  DOCUMENT_TYPES,
  DOWNLOAD_URL_TTL_SECONDS,
  isAuthorizedShopAdmin,
  isUuid,
  MAX_DOCUMENT_SIZE_BYTES,
  parseDocumentUploadRequest,
  UPLOAD_SESSION_TTL_SECONDS,
  UPLOAD_URL_TTL_SECONDS,
} from "./validation.ts";
import type { DocCaller } from "./validation.ts";

export type HandlerResult = {
  status: number;
  body: Record<string, unknown>;
};

export type PrivateDocumentsHandlerDeps = {
  store: PrivateDocumentStore;
  registry: BucketRegistry;
  registryForContext?: (
    context: VerifiedStorageCallerContext,
    options: { isExistingObject: boolean },
  ) => BucketRegistry;
  allowPdf?: boolean;
  now?: () => Date;
  randomId?: () => string;
};

const toStr = (v: unknown, fallback = ""): string => (typeof v === "string" ? v : fallback);
const toNum = (v: unknown, fallback = 0): number => {
  const n = typeof v === "number" ? v : Number(v);
  return Number.isFinite(n) ? n : fallback;
};

function fail(
  status: number,
  code: string,
  message: string,
  extra: Record<string, unknown> = {},
): HandlerResult {
  return { status, body: { error: message, code, ...extra } };
}

/** Public metadata DTO — intentionally omits objectKey, providerId, bucketKey, URLs. */
function documentMetadataJson(doc: DocumentRow) {
  return {
    id: doc.id,
    clientId: doc.clientId,
    clientDeleted: doc.clientDeleted,
    appointmentId: doc.appointmentId,
    documentType: doc.documentType,
    title: doc.title,
    notes: doc.notes,
    originalFilename: doc.originalFilename,
    contentType: doc.contentType,
    fileSizeBytes: doc.fileSizeBytes,
    uploadedBy: doc.uploadedBy,
    createdAt: doc.createdAt,
    updatedAt: doc.updatedAt,
  };
}

export function createPrivateDocumentsHandler(deps: PrivateDocumentsHandlerDeps) {
  const { store, registry } = deps;
  const allowPdf = deps.allowPdf === true;
  const now = deps.now ?? (() => new Date());
  const randomId = deps.randomId ?? (() => crypto.randomUUID());

  function registryFor(
    caller: DocCaller,
    orgId: string,
    isExistingObject: boolean,
  ): BucketRegistry {
    if (!deps.registryForContext) return registry;
    return deps.registryForContext(
      {
        authVerified: true,
        userId: caller.id,
        organizationId: orgId,
        membershipVerified: true,
        role: caller.role,
        storageClass: "private_document",
      },
      { isExistingObject },
    );
  }

  async function tryLogDenied(caller: DocCaller | null, requestId: string, reason: string) {
    if (!caller?.orgId) return;
    try {
      await store.logAuditOrThrow({
        organizationId: caller.orgId,
        actorId: caller.id,
        actorRole: caller.role || "unknown",
        action: "access_denied",
        requestId,
        details: { reason },
      });
    } catch {
      // Denied response is still returned; never mask 403.
    }
  }

  async function handleRequestUpload(
    caller: DocCaller,
    orgId: string,
    body: Record<string, unknown>,
  ): Promise<HandlerResult> {
    const input = parseDocumentUploadRequest(body, allowPdf);

    const clientCheck = await store.verifyClient(orgId, input.clientId);
    if (!clientCheck.exists) return fail(404, "client_not_found", "Client not found.");
    if (clientCheck.isDeleted) return fail(409, "client_deleted", "Cannot upload documents for a deleted client.");

    if (input.appointmentId) {
      const appt = await store.verifyAppointment(orgId, input.appointmentId);
      if (!appt.exists || appt.isDeleted) {
        return fail(404, "appointment_not_found", "Appointment not found.");
      }
      if (appt.clientId && appt.clientId !== input.clientId) {
        return fail(404, "appointment_not_found", "Appointment not found.");
      }
    }

    const activeRoute = await store.getActiveRoute(orgId);
    const activeRegistry = registryFor(caller, orgId, false);
    const resolved = resolveProviderForNewUpload(activeRegistry, activeRoute, "private_document");
    if (!resolved.ok) return fail(resolved.status, resolved.code, resolved.message);

    const documentId = randomId().toLowerCase();
    const pendingSessionId = randomId().toLowerCase();
    const keys = buildDocumentKeys(orgId, documentId, pendingSessionId);
    const current = now();
    const expiresAt = new Date(current.getTime() + UPLOAD_SESSION_TTL_SECONDS * 1000).toISOString();
    const fingerprint = await sha256Hex(
      [
        input.clientId,
        input.appointmentId ?? "",
        input.documentType,
        input.contentType,
        String(input.fileSizeBytes),
        input.title,
      ].join("|"),
    );

    const reserved = await store.reserveUpload({
      organizationId: orgId,
      actorId: caller.id,
      clientId: input.clientId,
      appointmentId: input.appointmentId,
      documentId,
      objectKey: keys.objectKey,
      stagingObjectKey: keys.stagingObjectKey,
      originalFilename: input.filename,
      title: input.title,
      notes: input.notes,
      documentType: input.documentType,
      contentType: input.contentType,
      expectedSizeBytes: input.fileSizeBytes,
      idempotencyKey: input.idempotencyKey,
      requestFingerprint: fingerprint,
      expiresAt,
    });

    const status = toStr(reserved.status);
    if (status === "uploads_disabled") return fail(403, "uploads_disabled", "Uploads are disabled for this shop.");
    if (status === "client_not_found") return fail(404, "client_not_found", "Client not found.");
    if (status === "client_deleted") return fail(409, "client_deleted", "Cannot upload documents for a deleted client.");
    if (status === "provider_not_configured") return fail(409, "provider_not_configured", "Document storage is not configured.");
    if (status === "idempotency_conflict") return fail(409, "idempotency_conflict", "Upload key was already used with different parameters.");
    if (status === "too_many_pending_uploads") return fail(429, "too_many_pending_uploads", "Too many pending document uploads.");
    if (status === "finalizing") return fail(409, "upload_finalizing", "This upload is already being finalized.");
    if (status === "quota_exceeded") {
      return fail(409, "quota_exceeded", "Storage quota reached.", {
        quotaBytes: toNum(reserved.quota_bytes),
        usedBytes: toNum(reserved.used_bytes),
        reservedBytes: toNum(reserved.reserved_bytes),
        requestedBytes: toNum(reserved.requested_bytes),
      });
    }
    if (status === "completed") {
      return {
        status: 200,
        body: {
          status: "completed",
          alreadyUploaded: true,
          documentId: toStr(reserved.document_id),
        },
      };
    }
    if (status !== "ok" && status !== "idempotent") {
      throw new Error(`Unexpected reservation status: ${status}`);
    }

    const sessionId = toStr(reserved.session_id);
    const stagingKey = toStr(reserved.staging_object_key, keys.stagingObjectKey);
    const resolvedDocId = toStr(reserved.document_id, documentId);

    // Always resolve existing/idempotent session provider explicitly.
    let targetProvider = resolved.provider;
    if (status === "idempotent") {
      const existingProvId = toStr(reserved.provider_id);
      const existingProvRow = existingProvId ? await store.getProviderById(orgId, existingProvId) : null;
      const existingResolved = resolveProviderForExistingObject(
        registryFor(caller, orgId, true),
        {
          organizationId: orgId,
          storageClass: "private_document",
          providerId: existingProvId,
          providerType: toStr(reserved.provider_type),
          bucketKey: toStr(reserved.bucket_key),
          objectKey: toStr(reserved.object_key),
        },
        existingProvRow,
      );
      if (!existingResolved.ok) return fail(existingResolved.status, existingResolved.code, existingResolved.message);
      targetProvider = existingResolved.provider;
    }

    let upload;
    try {
      upload = await targetProvider.createUploadUrl(
        stagingKey,
        input.contentType,
        UPLOAD_URL_TTL_SECONDS,
        current,
        { contentLengthBytes: input.fileSizeBytes },
      );
    } catch {
      await store.failUpload(sessionId, caller.id, "Could not issue upload authorization.", "failed");
      return fail(503, "provider_unavailable", "Could not issue upload authorization.");
    }

    return {
      status: 200,
      body: {
        status: "ok",
        sessionId,
        documentId: resolvedDocId,
        uploadUrl: upload.url,
        // Note: Content-Length is intentionally omitted from JS-set headers
        // because browsers set Content-Length automatically from body length;
        // it IS signed inside the SigV4 URL.
        uploadHeaders: { "Content-Type": input.contentType },
        signedContentLengthBytes: input.fileSizeBytes,
        uploadUrlExpiresAt: upload.expiresAt,
        sessionExpiresAt: toStr(reserved.expires_at, expiresAt),
        documentType: toStr(reserved.document_type, input.documentType),
        idempotent: status === "idempotent",
      },
    };
  }

  async function handleFinalizeUpload(
    caller: DocCaller,
    orgId: string,
    body: Record<string, unknown>,
  ): Promise<HandlerResult> {
    assertAllowedKeys(body, new Set(["action", "sessionId"]));
    if (!isUuid(body.sessionId)) {
      return fail(400, "invalid_session_id", "Upload session ID is invalid.");
    }
    const sessionId = body.sessionId.trim().toLowerCase();
    const session = await store.getSession(sessionId);
    if (!session || session.organizationId !== orgId) {
      return fail(404, "session_not_found", "Upload session not found.");
    }

    const claim = await store.beginFinalize(sessionId, caller.id);
    const claimStatus = toStr(claim.status);
    if (claimStatus === "completed") {
      return {
        status: 200,
        body: {
          status: "uploaded",
          alreadyFinalized: true,
          documentId: toStr(claim.document_id, session.documentId),
          fileSizeBytes: toNum(claim.actual_size_bytes, session.expectedSizeBytes),
        },
      };
    }
    if (claimStatus === "expired") return fail(409, "session_expired", "Upload session expired.");
    if (claimStatus === "uploads_disabled") return fail(403, "uploads_disabled", "Uploads are disabled for this shop.");
    if (claimStatus === "finalizing") return fail(409, "upload_finalizing", "Upload finalization is already in progress.");
    if (claimStatus === "session_not_found") return fail(404, "session_not_found", "Upload session not found.");
    if (claimStatus !== "claimed") {
      return fail(409, "invalid_session_state", "Upload session is no longer active.");
    }

    const finalizingToken = toStr(claim.finalizing_token);
    if (!finalizingToken) {
      return fail(409, "invalid_session_state", "Upload finalization lock was not issued.");
    }
    const provRow = await store.getProviderById(orgId, session.providerId);
    const resolved = resolveProviderForExistingObject(registryFor(caller, orgId, true), session, provRow);
    if (!resolved.ok) {
      await store.releaseFinalizeLock(sessionId, finalizingToken);
      return fail(resolved.status, resolved.code, resolved.message);
    }
    const provider = resolved.provider;

    // Only staging keys are deleted on failure — never touch finalized keys!
    const rejectStaged = async (status: number, code: string, message: string, reason: string) => {
      try {
        await provider.deleteObject(session.stagingObjectKey);
      } catch {
        // Native R2 lifecycle on staging/ cleans any leftover object.
      }
      await store.failUpload(sessionId, caller.id, reason, "failed", finalizingToken);
      return fail(status, code, message);
    };

    let head;
    try {
      head = await provider.headObject(session.stagingObjectKey);
    } catch {
      await store.releaseFinalizeLock(sessionId, finalizingToken);
      return fail(503, "storage_unavailable", "Could not verify the uploaded document. Try again.");
    }
    if (!head) {
      return await rejectStaged(409, "upload_not_found", "Uploaded document not found in staging.", "Staged object missing.");
    }

    const headMime = head.contentType.split(";")[0].trim().toLowerCase();
    if (headMime !== session.contentType) {
      return await rejectStaged(415, "invalid_content_type", "Uploaded file type does not match reservation.", "MIME mismatch.");
    }
    if (headMime === "application/pdf" && !allowPdf) {
      return await rejectStaged(415, "pdf_disabled", "PDF uploads are disabled.", "PDF disabled.");
    }
    if (!Number.isFinite(head.contentLength) || head.contentLength <= 0 || head.contentLength > MAX_DOCUMENT_SIZE_BYTES) {
      return await rejectStaged(413, "file_too_large", "Document exceeds the 20 MiB limit.", "Size out of bounds.");
    }
    if (head.contentLength !== session.expectedSizeBytes) {
      return await rejectStaged(422, "content_length_mismatch", "Uploaded document size does not match reservation.", "Size mismatch.");
    }
    if (!head.etag) {
      return await rejectStaged(422, "invalid_upload", "Stored document is missing ETag verification.", "Missing ETag.");
    }

    let prefix: Uint8Array | null;
    let tail: Uint8Array | null;
    try {
      prefix = await provider.readPrefix(session.stagingObjectKey, 33, { ifMatchEtag: head.etag });
      const tailLen = headMime === "application/pdf" ? Math.min(head.contentLength, 1024) : Math.min(head.contentLength, 16);
      const tailStart = Math.max(0, head.contentLength - tailLen);
      tail = await provider.readRange(session.stagingObjectKey, tailStart, head.contentLength - 1, { ifMatchEtag: head.etag });
    } catch (error) {
      if (error instanceof StorageProviderError && error.code === "read_precondition_failed") {
        return await rejectStaged(409, "upload_changed", "Uploaded file changed during verification.", "ETag changed.");
      }
      await store.releaseFinalizeLock(sessionId, finalizingToken);
      return fail(503, "storage_unavailable", "Could not inspect the uploaded document. Try again.");
    }
    if (!prefix || !tail) {
      return await rejectStaged(409, "upload_not_found", "Uploaded document not found in staging.", "Missing object during read.");
    }
    if (!validateObjectHeaderAndTail(headMime, head.contentLength, prefix, tail)) {
      return await rejectStaged(415, "invalid_file_content", "Uploaded file content failed structural validation.", "Magic/structure check failed.");
    }

    try {
      await provider.copyObject(session.stagingObjectKey, session.objectKey, {
        ifMatchEtag: head.etag,
        ifNoneMatchStar: true,
        contentType: session.contentType,
        cacheControl: "no-store, private, max-age=0",
        contentDisposition: "attachment",
      });
    } catch (error) {
      if (error instanceof StorageProviderError && error.code === "copy_precondition_failed") {
        return await rejectStaged(409, "upload_changed", "Uploaded file changed before finalization.", "Copy precondition failed.");
      }
      await store.releaseFinalizeLock(sessionId, finalizingToken);
      return fail(503, "storage_unavailable", "Could not store the document. Try again.");
    }

    let finalHead;
    try {
      finalHead = await provider.headObject(session.objectKey);
    } catch {
      await store.releaseFinalizeLock(sessionId, finalizingToken);
      return fail(503, "storage_unavailable", "Could not verify the stored document. Try again.");
    }
    if (!finalHead ||
      finalHead.contentLength !== head.contentLength ||
      finalHead.contentType.split(";")[0].trim().toLowerCase() !== session.contentType) {
      return await rejectStaged(422, "invalid_upload", "Final document verification failed.", "Post-copy HEAD mismatch.");
    }

    const finalized = await store.finalizeUpload(sessionId, caller.id, head.contentLength, finalizingToken, null);
    const finalStatus = toStr(finalized.status);
    if (finalStatus === "ok" || finalStatus === "completed") {
      try {
        await provider.deleteObject(session.stagingObjectKey);
      } catch {
        // Staging lifecycle rule removes leftover staging objects.
      }
      return {
        status: 200,
        body: {
          status: "uploaded",
          documentId: toStr(finalized.document_id, session.documentId),
          contentType: session.contentType,
          fileSizeBytes: head.contentLength,
          documentType: session.documentType,
          alreadyFinalized: finalStatus === "completed" || finalized.already_finalized === true,
        },
      };
    }

    if (finalStatus === "quota_exceeded") {
      try {
        await provider.deleteObject(session.stagingObjectKey);
        await provider.deleteObject(session.objectKey);
      } catch {
        // Reconciliation cleans orphans.
      }
      return fail(409, "quota_exceeded", "Document does not fit in remaining storage quota.");
    }
    if (finalStatus === "uploads_disabled") {
      try {
        await provider.deleteObject(session.objectKey);
      } catch {
        // Reconciliation cleans any uncommitted copy.
      }
      await store.releaseFinalizeLock(sessionId, finalizingToken);
      return fail(403, "uploads_disabled", "Uploads are disabled for this shop.");
    }
    return fail(409, "invalid_session_state", "Upload session could not be finalized.");
  }

  async function handleAbortUpload(
    caller: DocCaller,
    orgId: string,
    body: Record<string, unknown>,
  ): Promise<HandlerResult> {
    assertAllowedKeys(body, new Set(["action", "sessionId", "reason"]));
    if (!isUuid(body.sessionId)) {
      return fail(400, "invalid_session_id", "Upload session ID is invalid.");
    }
    const sessionId = body.sessionId.trim().toLowerCase();
    const session = await store.getSession(sessionId);
    // M1: Return indistinguishable 404 for nonexistent and cross-org sessions.
    if (!session || session.organizationId !== orgId) {
      return fail(404, "session_not_found", "Upload session not found.");
    }
    if (session.status === "completed") {
      return fail(409, "already_completed", "This upload has already completed.");
    }
    if (session.status === "finalizing") {
      return fail(409, "upload_finalizing", "This upload is currently being finalized and cannot be cancelled.");
    }

    const reason = typeof body.reason === "string" && body.reason.trim()
      ? body.reason.trim().slice(0, 300)
      : "Upload cancelled by user.";

    // Transition DB state BEFORE deleting staging so an active finalize never
    // loses its staged bytes mid-copy (V-03). Never delete final objectKey!
    const failed = await store.failUpload(sessionId, caller.id, reason, "cancelled");
    const status = toStr(failed.status);
    if (status === "completed") return fail(409, "already_completed", "This upload has already completed.");
    if (status === "finalizing") return fail(409, "upload_finalizing", "This upload is currently being finalized.");

    let storageCleanupFailed = false;
    if (status === "ok") {
      const provRow = await store.getProviderById(orgId, session.providerId);
      const resolved = resolveProviderForExistingObject(registryFor(caller, orgId, true), session, provRow);
      if (resolved.ok) {
        try {
          await resolved.provider.deleteObject(session.stagingObjectKey);
        } catch {
          storageCleanupFailed = true;
        }
      }
    }

    return {
      status: 200,
      body: {
        status: "cancelled",
        releasedBytes: toNum(failed.released_bytes),
        storageCleanupFailed,
      },
    };
  }

  async function handleListDocuments(
    caller: DocCaller,
    orgId: string,
    requestId: string,
    body: Record<string, unknown>,
  ): Promise<HandlerResult> {
    assertAllowedKeys(body, new Set(["action", "clientId", "appointmentId", "documentType", "limit", "offset"]));

    let clientId: string | null = null;
    if (body.clientId !== undefined && body.clientId !== null && body.clientId !== "") {
      if (!isUuid(body.clientId)) return fail(400, "invalid_client_id", "Client ID is invalid.");
      clientId = body.clientId.trim().toLowerCase();
      const check = await store.verifyClient(orgId, clientId);
      if (!check.exists) return fail(404, "client_not_found", "Client not found.");
    }

    let appointmentId: string | null = null;
    if (body.appointmentId !== undefined && body.appointmentId !== null && body.appointmentId !== "") {
      if (!isUuid(body.appointmentId)) return fail(400, "invalid_appointment_id", "Appointment ID is invalid.");
      appointmentId = body.appointmentId.trim().toLowerCase();
    }

    let documentType: string | null = null;
    if (body.documentType !== undefined && body.documentType !== null && body.documentType !== "") {
      const dt = typeof body.documentType === "string" ? body.documentType.trim() : "";
      if (!(DOCUMENT_TYPES as readonly string[]).includes(dt)) {
        return fail(400, "invalid_document_type", "Document type is not supported.");
      }
      documentType = dt;
    }

    const limit = Math.max(1, Math.min(100, Math.floor(toNum(body.limit, 50))));
    const offset = Math.max(0, Math.floor(toNum(body.offset, 0)));

    const rows = await store.listDocuments(orgId, { clientId, appointmentId, documentType, limit, offset });

    // Fail-closed audit before returning metadata.
    await store.logAuditOrThrow({
      organizationId: orgId,
      actorId: caller.id,
      actorRole: "admin",
      action: "metadata_listed",
      clientId,
      requestId,
      details: { count: rows.length, document_type: documentType, limit, offset },
    });

    return {
      status: 200,
      body: {
        status: "ok",
        count: rows.length,
        documents: rows.map(documentMetadataJson),
      },
    };
  }

  async function handleGetDownloadUrl(
    caller: DocCaller,
    orgId: string,
    requestId: string,
    body: Record<string, unknown>,
  ): Promise<HandlerResult> {
    assertAllowedKeys(body, new Set(["action", "documentId"]));
    if (!isUuid(body.documentId)) return fail(400, "invalid_document_id", "Document ID is invalid.");
    const documentId = body.documentId.trim().toLowerCase();

    const doc = await store.getDocument(documentId);
    if (!doc || doc.organizationId !== orgId || doc.status !== "active") {
      return fail(404, "document_not_found", "Document not found.");
    }

    const provRow = await store.getProviderById(orgId, doc.providerId);
    const resolved = resolveProviderForExistingObject(registryFor(caller, orgId, true), doc, provRow);
    if (!resolved.ok) return fail(resolved.status, resolved.code, resolved.message);

    // AUDIT-BEFORE-DOWNLOAD (fail-closed): if insert fails, throws ApiError(503)
    // and createDownloadUrl is NEVER called.
    await store.logAuditOrThrow({
      organizationId: orgId,
      actorId: caller.id,
      actorRole: "admin",
      action: "download_authorized",
      documentId: doc.id,
      clientId: doc.clientId,
      requestId,
      details: {
        ttl_seconds: DOWNLOAD_URL_TTL_SECONDS,
        document_type: doc.documentType,
        content_type: doc.contentType,
        file_size_bytes: doc.fileSizeBytes,
        client_deleted: doc.clientDeleted,
      },
    });

    const signed = await resolved.provider.createDownloadUrl(
      doc.objectKey,
      DOWNLOAD_URL_TTL_SECONDS,
      now(),
      {
        responseContentDisposition: buildSafeContentDisposition(doc.originalFilename, doc.contentType),
        responseCacheControl: "no-store, private, max-age=0",
        responseContentType: doc.contentType,
      },
    );

    return {
      status: 200,
      body: {
        status: "ok",
        documentId: doc.id,
        clientId: doc.clientId,
        clientDeleted: doc.clientDeleted,
        url: signed.url,
        expiresAt: signed.expiresAt,
        contentType: doc.contentType,
        fileSizeBytes: doc.fileSizeBytes,
        originalFilename: doc.originalFilename,
      },
    };
  }

  async function handleDeleteDocument(
    caller: DocCaller,
    orgId: string,
    requestId: string,
    body: Record<string, unknown>,
  ): Promise<HandlerResult> {
    assertAllowedKeys(body, new Set(["action", "documentId", "reason"]));
    if (!isUuid(body.documentId)) return fail(400, "invalid_document_id", "Document ID is invalid.");
    const documentId = body.documentId.trim().toLowerCase();
    const reason = typeof body.reason === "string" ? body.reason.trim().slice(0, 500) : null;

    const existing = await store.getDocument(documentId);
    // M1: Return indistinguishable 404 for nonexistent and cross-org documents.
    if (!existing || existing.organizationId !== orgId) {
      return fail(404, "document_not_found", "Document not found.");
    }

    const begun = await store.beginDelete(documentId, orgId, caller.id, reason);
    const beginStatus = toStr(begun.status);
    if (beginStatus === "already_deleted") {
      return { status: 200, body: { status: "deleted", deleted: true, alreadyDeleted: true, releasedBytes: 0 } };
    }
    if (beginStatus === "not_found") {
      return fail(404, "document_not_found", "Document not found.");
    }

    const provId = toStr(begun.provider_id, existing.providerId);
    const provRow = await store.getProviderById(orgId, provId);
    const resolved = resolveProviderForExistingObject(
      registryFor(caller, orgId, true),
      {
        organizationId: orgId,
        storageClass: "private_document",
        providerId: provId,
        providerType: toStr(begun.provider_type, existing.providerType),
        bucketKey: toStr(begun.bucket_key, existing.bucketKey),
        objectKey: toStr(begun.object_key, existing.objectKey),
      },
      provRow,
    );
    if (!resolved.ok) return fail(resolved.status, resolved.code, resolved.message);

    try {
      await resolved.provider.deleteObject(toStr(begun.object_key, existing.objectKey));
    } catch {
      try {
        await store.logAuditOrThrow({
          organizationId: orgId,
          actorId: caller.id,
          actorRole: "admin",
          action: "storage_delete_failed",
          documentId,
          clientId: existing.clientId,
          requestId,
        });
      } catch {
        // Still return 502 while row stays pending_storage_delete for retry.
      }
      return fail(502, "storage_delete_failed", "Could not delete the stored document. Retry to finish deletion.");
    }

    const confirmed = await store.confirmStorageDeleted(documentId, orgId, caller.id);
    return {
      status: 200,
      body: {
        status: "deleted",
        deleted: true,
        alreadyDeleted: toStr(confirmed.status) === "already_deleted",
        documentId,
        releasedBytes: toNum(confirmed.released_bytes),
      },
    };
  }

  async function handleUpdateMetadata(
    caller: DocCaller,
    orgId: string,
    body: Record<string, unknown>,
  ): Promise<HandlerResult> {
    assertAllowedKeys(body, new Set(["action", "documentId", "title", "notes", "documentType", "appointmentId"]));
    if (!isUuid(body.documentId)) return fail(400, "invalid_document_id", "Document ID is invalid.");
    const documentId = body.documentId.trim().toLowerCase();

    const doc = await store.getDocument(documentId);
    if (!doc || doc.organizationId !== orgId || doc.status !== "active") {
      return fail(404, "document_not_found", "Document not found.");
    }

    const hasTitle = body.title !== undefined;
    const hasNotes = body.notes !== undefined;
    const hasType = body.documentType !== undefined;
    const hasAppt = body.appointmentId !== undefined;
    if (!hasTitle && !hasNotes && !hasType && !hasAppt) {
      return fail(400, "no_updates", "At least one editable metadata field is required.");
    }

    const title = hasTitle ? (typeof body.title === "string" ? body.title.trim() : "") : null;
    if (hasTitle && (title!.length < 1 || title!.length > 200)) {
      return fail(400, "invalid_title", "Document title must be 1 to 200 characters.");
    }
    const notes = hasNotes ? (typeof body.notes === "string" ? body.notes.slice(0, 2000) : "") : null;
    const documentType = hasType ? (typeof body.documentType === "string" ? body.documentType.trim() : "") : null;
    if (hasType && !(DOCUMENT_TYPES as readonly string[]).includes(documentType!)) {
      return fail(400, "invalid_document_type", "Document type is not supported.");
    }

    let appointmentId: string | null = null;
    if (hasAppt && body.appointmentId !== null && body.appointmentId !== "") {
      if (!isUuid(body.appointmentId)) return fail(400, "invalid_appointment_id", "Appointment ID is invalid.");
      appointmentId = body.appointmentId.trim().toLowerCase();
      const appt = await store.verifyAppointment(orgId, appointmentId);
      if (!appt.exists || appt.isDeleted || (appt.clientId && appt.clientId !== doc.clientId)) {
        return fail(404, "appointment_not_found", "Appointment not found.");
      }
    }

    const updated = await store.updateMetadata({
      documentId,
      organizationId: orgId,
      actorId: caller.id,
      title,
      notes,
      documentType,
      updateAppointment: hasAppt,
      appointmentId,
    });
    if (toStr(updated.status) !== "ok") return fail(404, "document_not_found", "Document not found.");

    return {
      status: 200,
      body: {
        status: "ok",
        document: {
          ...documentMetadataJson(doc),
          title: toStr(updated.title, doc.title),
          notes: toStr(updated.notes, doc.notes),
          documentType: toStr(updated.document_type, doc.documentType),
          appointmentId: updated.appointment_id ?? null,
          updatedAt: toStr(updated.updated_at, doc.updatedAt),
        },
      },
    };
  }

  async function handle(callerUserId: string, rawBody: unknown): Promise<HandlerResult> {
    if (!rawBody || typeof rawBody !== "object" || Array.isArray(rawBody)) {
      return fail(400, "invalid_request", "Request body must be a JSON object.");
    }
    const body = rawBody as Record<string, unknown>;
    const action = typeof body.action === "string" ? body.action.trim() : "";
    const requestId = randomId().toLowerCase();

    const profile = await store.getCallerProfile(callerUserId);
    if (!profile || profile.isDeleted) {
      return fail(403, "account_inactive", "This account is not active.");
    }
    if (!isAuthorizedShopAdmin(profile)) {
      await tryLogDenied(profile, requestId, `role_denied:${action || "unknown"}`);
      if (profile.role.trim().toLowerCase() === "su") {
        return fail(403, "platform_admin_denied", "Platform admins cannot access private documents.");
      }
      if (!profile.orgId) {
        return fail(403, "organization_missing", "Your account is not linked to a shop.");
      }
      return fail(403, "admin_only", "Only shop admins can access private documents.");
    }

    const orgId = profile.orgId!;
    try {
      switch (action) {
        case "request-upload":
          return await handleRequestUpload(profile, orgId, body);
        case "finalize-upload":
          return await handleFinalizeUpload(profile, orgId, body);
        case "abort-upload":
          return await handleAbortUpload(profile, orgId, body);
        case "list-documents":
          return await handleListDocuments(profile, orgId, requestId, body);
        case "get-download-url":
          return await handleGetDownloadUrl(profile, orgId, requestId, body);
        case "delete-document":
          return await handleDeleteDocument(profile, orgId, requestId, body);
        case "update-metadata":
          return await handleUpdateMetadata(profile, orgId, body);
        default:
          return fail(400, "unknown_action", "Unknown private-document action.");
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
