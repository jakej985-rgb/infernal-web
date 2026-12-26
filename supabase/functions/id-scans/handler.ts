// Request handler for the id-scans Edge Function.
//
// Security invariants:
//   * Shop 'admin' ONLY (no artist, no platform 'su', no break-glass).
//   * Zero direct client table access (D11).
//   * Raster images only: JPEG, PNG, WebP; max 10 MiB; no PDF, HEIC, or thumbnails.
//   * Opaque server-generated keys: staging/{org}/{session}, o/{org}/{scan_id}.
//   * Isolated R2_ID_SCANS_* registry (zero fallback to R2_* or R2_DOCS_*).
//   * Short-lived signed URLs: 180s upload (Content-Length signed), 60s download.
//   * Fail-closed audit logging BEFORE list response and BEFORE signing GET URL.
//   * Legal hold blocks manual deletion; zero automatic purge (D5).
//   * Client soft-delete preserves existing scans & blocks new uploads (D6).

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
import type { IdScanRow, IdScanStore } from "./store.ts";
import {
  ApiError,
  assertAllowedKeys,
  buildIdScanKeys,
  DOWNLOAD_URL_TTL_SECONDS,
  ID_SCAN_MIME_TYPES,
  isAuthorizedIdScanAdmin,
  isUuid,
  MAX_ID_SCAN_SIZE_BYTES,
  parseIdScanUploadRequest,
  UPLOAD_SESSION_TTL_SECONDS,
  UPLOAD_URL_TTL_SECONDS,
} from "./validation.ts";
import type { IdScanCaller } from "./validation.ts";

export type HandlerResult = {
  status: number;
  body: Record<string, unknown>;
};

export type IdScansHandlerDeps = {
  store: IdScanStore;
  registry: BucketRegistry;
  registryForContext?: (
    context: VerifiedStorageCallerContext,
    options: { isExistingObject: boolean },
  ) => BucketRegistry;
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

/** Strict metadata DTO — omits objectKey, providerId, bucketKey, filenames, URLs. */
function idScanMetadataJson(scan: IdScanRow) {
  return {
    id: scan.id,
    clientId: scan.clientId,
    clientDeleted: scan.clientDeleted,
    idDocumentType: scan.idDocumentType,
    scanSide: scan.scanSide,
    contentType: scan.contentType,
    fileSizeBytes: scan.fileSizeBytes,
    uploadedBy: scan.uploadedBy,
    retentionExpiresAt: scan.retentionExpiresAt,
    legalHold: scan.legalHold,
    legalHoldReason: scan.legalHoldReason,
    legalHoldSetAt: scan.legalHoldSetAt,
    legalHoldSetBy: scan.legalHoldSetBy,
    createdAt: scan.createdAt,
    updatedAt: scan.updatedAt,
  };
}

export function createIdScansHandler(deps: IdScansHandlerDeps) {
  const { store, registry } = deps;
  const now = deps.now ?? (() => new Date());
  const randomId = deps.randomId ?? (() => crypto.randomUUID());

  function registryFor(
    caller: IdScanCaller,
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
        storageClass: "id_scan",
      },
      { isExistingObject },
    );
  }

  async function tryLogDenied(caller: IdScanCaller | null, requestId: string, reason: string) {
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
      // Never mask 403.
    }
  }

  async function handleRequestUpload(
    caller: IdScanCaller,
    orgId: string,
    body: Record<string, unknown>,
  ): Promise<HandlerResult> {
    const input = parseIdScanUploadRequest(body);

    const clientCheck = await store.verifyClient(orgId, input.clientId);
    if (!clientCheck.exists) return fail(404, "client_not_found", "Client not found.");
    if (clientCheck.isDeleted) return fail(409, "client_deleted", "Cannot upload ID scans for a deleted client.");

    const activeRoute = await store.getActiveRoute(orgId);
    const activeRegistry = registryFor(caller, orgId, false);
    const resolved = resolveProviderForNewUpload(activeRegistry, activeRoute, "id_scan");
    if (!resolved.ok) return fail(resolved.status, resolved.code, resolved.message);

    const idScanId = randomId().toLowerCase();
    const pendingSessionId = randomId().toLowerCase();
    const keys = buildIdScanKeys(orgId, idScanId, pendingSessionId);
    const current = now();
    const expiresAt = new Date(current.getTime() + UPLOAD_SESSION_TTL_SECONDS * 1000).toISOString();
    const fingerprint = await sha256Hex(
      [
        input.clientId,
        input.idDocumentType,
        input.scanSide,
        input.contentType,
        String(input.fileSizeBytes),
      ].join("|"),
    );

    const reserved = await store.reserveUpload({
      organizationId: orgId,
      actorId: caller.id,
      clientId: input.clientId,
      idScanId,
      objectKey: keys.objectKey,
      stagingObjectKey: keys.stagingObjectKey,
      idDocumentType: input.idDocumentType,
      scanSide: input.scanSide,
      contentType: input.contentType,
      expectedSizeBytes: input.fileSizeBytes,
      idempotencyKey: input.idempotencyKey,
      requestFingerprint: fingerprint,
      expiresAt,
      retentionExpiresAt: input.retentionExpiresAt,
    });

    const status = toStr(reserved.status);
    if (status === "uploads_disabled") return fail(403, "uploads_disabled", "Uploads are disabled for this shop.");
    if (status === "client_not_found") return fail(404, "client_not_found", "Client not found.");
    if (status === "client_deleted") return fail(409, "client_deleted", "Cannot upload ID scans for a deleted client.");
    if (status === "provider_not_configured") return fail(409, "provider_not_configured", "ID scan storage is not configured.");
    if (status === "idempotency_conflict") return fail(409, "idempotency_conflict", "Upload key was already used with different parameters.");
    if (status === "too_many_pending_uploads") return fail(429, "too_many_pending_uploads", "Too many pending ID scan uploads.");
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
          idScanId: toStr(reserved.id_scan_id),
        },
      };
    }
    if (status !== "ok" && status !== "idempotent") {
      throw new Error(`Unexpected ID scan reservation status: ${status}`);
    }

    const sessionId = toStr(reserved.session_id);
    const stagingKey = toStr(reserved.staging_object_key, keys.stagingObjectKey);
    const resolvedScanId = toStr(reserved.id_scan_id, idScanId);

    let targetProvider = resolved.provider;
    if (status === "idempotent") {
      const existingProvId = toStr(reserved.provider_id);
      const existingProvRow = existingProvId ? await store.getProviderById(orgId, existingProvId) : null;
      const existingResolved = resolveProviderForExistingObject(
        registryFor(caller, orgId, true),
        {
          organizationId: orgId,
          storageClass: "id_scan",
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
        idScanId: resolvedScanId,
        uploadUrl: upload.url,
        uploadHeaders: { "Content-Type": input.contentType },
        signedContentLengthBytes: input.fileSizeBytes,
        uploadUrlExpiresAt: upload.expiresAt,
        sessionExpiresAt: toStr(reserved.expires_at, expiresAt),
        idDocumentType: toStr(reserved.id_document_type, input.idDocumentType),
        scanSide: toStr(reserved.scan_side, input.scanSide),
        idempotent: status === "idempotent",
      },
    };
  }

  async function handleFinalizeUpload(
    caller: IdScanCaller,
    orgId: string,
    body: Record<string, unknown>,
  ): Promise<HandlerResult> {
    assertAllowedKeys(body, new Set(["action", "sessionId"]));
    if (!isUuid(body.sessionId)) return fail(400, "invalid_session_id", "Upload session ID is invalid.");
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
          idScanId: toStr(claim.id_scan_id, session.idScanId),
          fileSizeBytes: toNum(claim.actual_size_bytes, session.expectedSizeBytes),
        },
      };
    }
    if (claimStatus === "expired") return fail(409, "session_expired", "Upload session expired.");
    if (claimStatus === "uploads_disabled") return fail(403, "uploads_disabled", "Uploads are disabled for this shop.");
    if (claimStatus === "finalizing") return fail(409, "upload_finalizing", "Upload finalization is already in progress.");
    if (claimStatus === "session_not_found") return fail(404, "session_not_found", "Upload session not found.");
    if (claimStatus !== "claimed") return fail(409, "invalid_session_state", "Upload session is no longer active.");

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

    const rejectStaged = async (status: number, code: string, message: string, reason: string) => {
      try {
        await provider.deleteObject(session.stagingObjectKey);
      } catch {
        // Native R2 lifecycle on staging/ cleans leftovers.
      }
      await store.failUpload(sessionId, caller.id, reason, "failed", finalizingToken);
      return fail(status, code, message);
    };

    let head;
    try {
      head = await provider.headObject(session.stagingObjectKey);
    } catch {
      await store.releaseFinalizeLock(sessionId, finalizingToken);
      return fail(503, "storage_unavailable", "Could not verify the uploaded ID scan. Try again.");
    }
    if (!head) {
      return await rejectStaged(409, "upload_not_found", "Uploaded ID scan not found in staging.", "Staged object missing.");
    }

    const headMime = head.contentType.split(";")[0].trim().toLowerCase();
    if (!(ID_SCAN_MIME_TYPES as readonly string[]).includes(headMime) || headMime !== session.contentType) {
      return await rejectStaged(415, "invalid_content_type", "ID scan file type does not match reservation.", "MIME mismatch.");
    }
    if (!Number.isFinite(head.contentLength) || head.contentLength <= 0 || head.contentLength > MAX_ID_SCAN_SIZE_BYTES) {
      return await rejectStaged(413, "file_too_large", "ID scan exceeds the 10 MiB limit.", "Size out of bounds.");
    }
    if (head.contentLength !== session.expectedSizeBytes) {
      return await rejectStaged(422, "content_length_mismatch", "Uploaded ID scan size does not match reservation.", "Size mismatch.");
    }
    if (!head.etag) {
      return await rejectStaged(422, "invalid_upload", "Stored ID scan is missing ETag verification.", "Missing ETag.");
    }

    let prefix: Uint8Array | null;
    let tail: Uint8Array | null;
    try {
      prefix = await provider.readPrefix(session.stagingObjectKey, 33, { ifMatchEtag: head.etag });
      const tailLen = Math.min(head.contentLength, 16);
      tail = await provider.readRange(
        session.stagingObjectKey,
        Math.max(0, head.contentLength - tailLen),
        head.contentLength - 1,
        { ifMatchEtag: head.etag },
      );
    } catch (error) {
      if (error instanceof StorageProviderError && error.code === "read_precondition_failed") {
        return await rejectStaged(409, "upload_changed", "Uploaded file changed during verification.", "ETag changed.");
      }
      await store.releaseFinalizeLock(sessionId, finalizingToken);
      return fail(503, "storage_unavailable", "Could not inspect the uploaded ID scan. Try again.");
    }
    if (!prefix || !tail) {
      return await rejectStaged(409, "upload_not_found", "Uploaded ID scan not found in staging.", "Missing object during read.");
    }
    if (!validateObjectHeaderAndTail(headMime, head.contentLength, prefix, tail)) {
      return await rejectStaged(415, "invalid_image_content", "Uploaded ID scan failed image validation.", "Image structure check failed.");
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
      return fail(503, "storage_unavailable", "Could not store the ID scan. Try again.");
    }

    let finalHead;
    try {
      finalHead = await provider.headObject(session.objectKey);
    } catch {
      await store.releaseFinalizeLock(sessionId, finalizingToken);
      return fail(503, "storage_unavailable", "Could not verify the stored ID scan. Try again.");
    }
    if (!finalHead ||
      finalHead.contentLength !== head.contentLength ||
      finalHead.contentType.split(";")[0].trim().toLowerCase() !== session.contentType) {
      return await rejectStaged(422, "invalid_upload", "Final ID scan verification failed.", "Post-copy HEAD mismatch.");
    }

    const finalized = await store.finalizeUpload(sessionId, caller.id, head.contentLength, finalizingToken, null);
    const finalStatus = toStr(finalized.status);
    if (finalStatus === "ok" || finalStatus === "completed") {
      try {
        await provider.deleteObject(session.stagingObjectKey);
      } catch {
        // Staging lifecycle rule handles leftovers.
      }
      return {
        status: 200,
        body: {
          status: "uploaded",
          idScanId: toStr(finalized.id_scan_id, session.idScanId),
          clientId: session.clientId,
          idDocumentType: session.idDocumentType,
          scanSide: session.scanSide,
          contentType: session.contentType,
          fileSizeBytes: head.contentLength,
          retentionExpiresAt: session.retentionExpiresAt,
          legalHold: false,
          alreadyFinalized: finalStatus === "completed" || finalized.already_finalized === true,
        },
      };
    }
    if (finalStatus === "quota_exceeded") {
      try {
        await provider.deleteObject(session.stagingObjectKey);
        await provider.deleteObject(session.objectKey);
      } catch {
        // Blind sweep cleans orphans.
      }
      return fail(409, "quota_exceeded", "ID scan does not fit in remaining storage quota.");
    }
    if (finalStatus === "uploads_disabled") {
      try {
        await provider.deleteObject(session.objectKey);
      } catch {
        // Blind sweep cleans any uncommitted copy.
      }
      await store.releaseFinalizeLock(sessionId, finalizingToken);
      return fail(403, "uploads_disabled", "Uploads are disabled for this shop.");
    }
    return fail(409, "invalid_session_state", "Upload session could not be finalized.");
  }

  async function handleAbortUpload(
    caller: IdScanCaller,
    orgId: string,
    body: Record<string, unknown>,
  ): Promise<HandlerResult> {
    assertAllowedKeys(body, new Set(["action", "sessionId", "reason"]));
    if (!isUuid(body.sessionId)) return fail(400, "invalid_session_id", "Upload session ID is invalid.");
    const sessionId = body.sessionId.trim().toLowerCase();
    const session = await store.getSession(sessionId);
    // M1: Return indistinguishable 404 for nonexistent and cross-org sessions.
    if (!session || session.organizationId !== orgId) {
      return fail(404, "session_not_found", "Upload session not found.");
    }
    if (session.status === "completed") return fail(409, "already_completed", "This upload already completed.");
    if (session.status === "finalizing") {
      return fail(409, "upload_finalizing", "This upload is currently being finalized.");
    }

    const reason = typeof body.reason === "string" && body.reason.trim()
      ? body.reason.trim().slice(0, 300)
      : "Upload cancelled by admin.";

    // Transition DB state BEFORE deleting staging so an active finalize never
    // loses its staged bytes mid-copy; never touch final objectKey (V-03).
    const failed = await store.failUpload(sessionId, caller.id, reason, "cancelled");
    const status = toStr(failed.status);
    if (status === "completed") return fail(409, "already_completed", "This upload already completed.");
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

  async function handleListIdScans(
    caller: IdScanCaller,
    orgId: string,
    requestId: string,
    body: Record<string, unknown>,
  ): Promise<HandlerResult> {
    assertAllowedKeys(body, new Set(["action", "clientId", "includeDeletedClients", "limit", "offset"]));

    let clientId: string | null = null;
    if (body.clientId !== undefined && body.clientId !== null && body.clientId !== "") {
      if (!isUuid(body.clientId)) return fail(400, "invalid_client_id", "Client ID is invalid.");
      clientId = body.clientId.trim().toLowerCase();
      // D6: Allow inspecting existing ID scans even when client is soft-deleted.
      const check = await store.verifyClient(orgId, clientId);
      if (!check.exists) return fail(404, "client_not_found", "Client not found.");
    }

    const includeDeletedClients = body.includeDeletedClients !== false;
    const limit = Math.max(1, Math.min(100, Math.floor(toNum(body.limit, 50))));
    const offset = Math.max(0, Math.floor(toNum(body.offset, 0)));

    const rows = await store.listIdScans(orgId, { clientId, includeDeletedClients, limit, offset });

    // Fail-closed audit before returning metadata.
    await store.logAuditOrThrow({
      organizationId: orgId,
      actorId: caller.id,
      actorRole: "admin",
      action: "metadata_listed",
      clientId,
      requestId,
      details: { count: rows.length, include_deleted_clients: includeDeletedClients, limit, offset },
    });

    return {
      status: 200,
      body: {
        status: "ok",
        count: rows.length,
        idScans: rows.map(idScanMetadataJson),
      },
    };
  }

  async function handleGetDownloadUrl(
    caller: IdScanCaller,
    orgId: string,
    requestId: string,
    body: Record<string, unknown>,
  ): Promise<HandlerResult> {
    assertAllowedKeys(body, new Set(["action", "idScanId"]));
    if (!isUuid(body.idScanId)) return fail(400, "invalid_id_scan_id", "ID scan ID is invalid.");
    const idScanId = body.idScanId.trim().toLowerCase();

    const scan = await store.getIdScan(idScanId);
    if (!scan || scan.organizationId !== orgId || scan.status !== "active") {
      return fail(404, "id_scan_not_found", "ID scan not found.");
    }

    const provRow = await store.getProviderById(orgId, scan.providerId);
    const resolved = resolveProviderForExistingObject(registryFor(caller, orgId, true), scan, provRow);
    if (!resolved.ok) return fail(resolved.status, resolved.code, resolved.message);

    // FAIL-CLOSED AUDIT BEFORE SIGNING: if insert fails, throws ApiError(503)
    // and createDownloadUrl is NEVER invoked.
    await store.logAuditOrThrow({
      organizationId: orgId,
      actorId: caller.id,
      actorRole: "admin",
      action: "download_authorized",
      idScanId: scan.id,
      clientId: scan.clientId,
      requestId,
      details: {
        ttl_seconds: DOWNLOAD_URL_TTL_SECONDS,
        id_document_type: scan.idDocumentType,
        scan_side: scan.scanSide,
        content_type: scan.contentType,
        file_size_bytes: scan.fileSizeBytes,
        client_deleted: scan.clientDeleted,
      },
    });

    const signed = await resolved.provider.createDownloadUrl(
      scan.objectKey,
      DOWNLOAD_URL_TTL_SECONDS,
      now(),
      {
        responseContentDisposition: buildSafeContentDisposition("", scan.contentType, `id-scan-${scan.scanSide}`),
        responseCacheControl: "no-store, private, max-age=0",
        responseContentType: scan.contentType,
      },
    );

    return {
      status: 200,
      body: {
        status: "ok",
        idScanId: scan.id,
        clientId: scan.clientId,
        clientDeleted: scan.clientDeleted,
        idDocumentType: scan.idDocumentType,
        scanSide: scan.scanSide,
        url: signed.url,
        expiresAt: signed.expiresAt,
        contentType: scan.contentType,
        fileSizeBytes: scan.fileSizeBytes,
      },
    };
  }

  async function handleDeleteIdScan(
    caller: IdScanCaller,
    orgId: string,
    requestId: string,
    body: Record<string, unknown>,
  ): Promise<HandlerResult> {
    assertAllowedKeys(body, new Set(["action", "idScanId", "reason"]));
    if (!isUuid(body.idScanId)) return fail(400, "invalid_id_scan_id", "ID scan ID is invalid.");
    const idScanId = body.idScanId.trim().toLowerCase();
    const reason = typeof body.reason === "string" ? body.reason.trim().slice(0, 500) : null;

    const existing = await store.getIdScan(idScanId);
    // M1: Return indistinguishable 404 for nonexistent and cross-org ID scans.
    if (!existing || existing.organizationId !== orgId) {
      return fail(404, "id_scan_not_found", "ID scan not found.");
    }

    const begun = await store.beginDelete(idScanId, orgId, caller.id, reason);
    const beginStatus = toStr(begun.status);
    if (beginStatus === "already_deleted") {
      return { status: 200, body: { status: "deleted", deleted: true, alreadyDeleted: true, releasedBytes: 0 } };
    }
    if (beginStatus === "legal_hold_active") {
      return fail(409, "legal_hold_active", "This ID scan is under legal hold and cannot be deleted.");
    }
    if (beginStatus === "not_found") return fail(404, "id_scan_not_found", "ID scan not found.");

    const provId = toStr(begun.provider_id, existing.providerId);
    const provRow = await store.getProviderById(orgId, provId);
    const resolved = resolveProviderForExistingObject(
      registryFor(caller, orgId, true),
      {
        organizationId: orgId,
        storageClass: "id_scan",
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
          idScanId,
          clientId: existing.clientId,
          requestId,
        });
      } catch {
        // Still return 502 while tombstone stays pending_storage_delete.
      }
      return fail(502, "storage_delete_failed", "Could not delete the stored ID scan. Retry to finish deletion.");
    }

    const confirmed = await store.confirmStorageDeleted(idScanId, orgId, caller.id);
    return {
      status: 200,
      body: {
        status: "deleted",
        deleted: true,
        alreadyDeleted: toStr(confirmed.status) === "already_deleted",
        idScanId,
        releasedBytes: toNum(confirmed.released_bytes),
      },
    };
  }

  async function handleSetLegalHold(
    caller: IdScanCaller,
    orgId: string,
    body: Record<string, unknown>,
  ): Promise<HandlerResult> {
    assertAllowedKeys(body, new Set(["action", "idScanId", "legalHold", "reason"]));
    if (!isUuid(body.idScanId)) return fail(400, "invalid_id_scan_id", "ID scan ID is invalid.");
    if (typeof body.legalHold !== "boolean") return fail(400, "invalid_legal_hold", "legalHold must be a boolean.");
    const reason = typeof body.reason === "string" ? body.reason.trim().slice(0, 500) : "";
    if (reason.length < 3) return fail(400, "reason_required", "A reason of at least 3 characters is required.");

    const result = await store.setLegalHold(body.idScanId.trim().toLowerCase(), orgId, caller.id, body.legalHold, reason);
    const status = toStr(result.status);
    if (status === "not_found") return fail(404, "id_scan_not_found", "ID scan not found.");
    if (status === "invalid_state") return fail(409, "invalid_state", "Cannot change legal hold on a deleted ID scan.");

    return {
      status: 200,
      body: { status: "ok", idScanId: toStr(result.id_scan_id), legalHold: body.legalHold },
    };
  }

  async function handleUpdateRetention(
    caller: IdScanCaller,
    orgId: string,
    body: Record<string, unknown>,
  ): Promise<HandlerResult> {
    assertAllowedKeys(body, new Set(["action", "idScanId", "retentionExpiresAt"]));
    if (!isUuid(body.idScanId)) return fail(400, "invalid_id_scan_id", "ID scan ID is invalid.");
    let retentionExpiresAt: string | null = null;
    if (body.retentionExpiresAt !== null && body.retentionExpiresAt !== undefined && body.retentionExpiresAt !== "") {
      if (typeof body.retentionExpiresAt !== "string" || Number.isNaN(Date.parse(body.retentionExpiresAt))) {
        return fail(400, "invalid_retention_date", "Retention expiry date is invalid.");
      }
      retentionExpiresAt = new Date(body.retentionExpiresAt).toISOString();
    }

    const result = await store.updateRetention(body.idScanId.trim().toLowerCase(), orgId, caller.id, retentionExpiresAt);
    const status = toStr(result.status);
    if (status === "not_found") return fail(404, "id_scan_not_found", "ID scan not found.");
    if (status === "invalid_state") return fail(409, "invalid_state", "Cannot update retention on a deleted ID scan.");

    return {
      status: 200,
      body: { status: "ok", idScanId: toStr(result.id_scan_id), retentionExpiresAt },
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
    if (!isAuthorizedIdScanAdmin(profile)) {
      await tryLogDenied(profile, requestId, `role_denied:${action || "unknown"}`);
      if (profile.role.trim().toLowerCase() === "su") {
        return fail(403, "admin_only", "Platform admins have no access to ID scans.");
      }
      if (!profile.orgId) {
        return fail(403, "organization_missing", "Your account is not linked to a shop.");
      }
      return fail(403, "admin_only", "Only shop admins can access ID scans.");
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
        case "list-id-scans":
          return await handleListIdScans(profile, orgId, requestId, body);
        case "get-download-url":
          return await handleGetDownloadUrl(profile, orgId, requestId, body);
        case "delete-id-scan":
          return await handleDeleteIdScan(profile, orgId, requestId, body);
        case "set-legal-hold":
          return await handleSetLegalHold(profile, orgId, body);
        case "update-retention":
          return await handleUpdateRetention(profile, orgId, body);
        default:
          return fail(400, "unknown_action", "Unknown ID scan action.");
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
