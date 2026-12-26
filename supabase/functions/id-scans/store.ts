import type { StorageProviderRowLike } from "../shared/storage/routing.ts";

export type CallerProfile = {
  id: string;
  orgId: string | null;
  role: string;
  isDeleted: boolean;
};

export type ClientCheck = {
  exists: boolean;
  isDeleted: boolean;
};

export type IdScanRow = {
  id: string;
  organizationId: string;
  clientId: string;
  clientDeleted: boolean;
  uploadedBy: string | null;
  providerId: string;
  providerType: string;
  storageClass: "id_scan";
  bucketKey: string;
  objectKey: string;
  idDocumentType: string;
  scanSide: string;
  contentType: string;
  fileSizeBytes: number;
  sha256Hex: string | null;
  status: string;
  retentionExpiresAt: string | null;
  legalHold: boolean;
  legalHoldReason: string | null;
  legalHoldSetAt: string | null;
  legalHoldSetBy: string | null;
  createdAt: string;
  updatedAt: string;
};

export type IdScanSessionRow = {
  id: string;
  organizationId: string;
  clientId: string;
  userId: string;
  providerId: string;
  providerType: string;
  storageClass: "id_scan";
  bucketKey: string;
  idScanId: string;
  objectKey: string;
  stagingObjectKey: string;
  idDocumentType: string;
  scanSide: string;
  contentType: string;
  expectedSizeBytes: number;
  actualSizeBytes: number | null;
  retentionExpiresAt: string | null;
  status: string;
  finalizingToken: string | null;
  idempotencyKey: string | null;
  requestFingerprint: string;
  expiresAt: string;
  createdAt: string;
  updatedAt: string;
};

export type ReserveIdScanInput = {
  organizationId: string;
  actorId: string;
  clientId: string;
  idScanId: string;
  objectKey: string;
  stagingObjectKey: string;
  idDocumentType: string;
  scanSide: string;
  contentType: string;
  expectedSizeBytes: number;
  idempotencyKey: string;
  requestFingerprint: string;
  expiresAt: string;
  retentionExpiresAt: string | null;
};

export type IdScanAuditEntry = {
  organizationId: string;
  actorId: string | null;
  actorRole: string;
  action:
    | "metadata_listed"
    | "download_authorized"
    | "download_denied"
    | "access_denied"
    | "storage_delete_failed";
  idScanId?: string | null;
  clientId?: string | null;
  requestId?: string | null;
  details?: Record<string, unknown>;
};

export interface IdScanStore {
  getCallerProfile(userId: string): Promise<CallerProfile | null>;
  verifyClient(orgId: string, clientId: string): Promise<ClientCheck>;
  getActiveRoute(orgId: string): Promise<StorageProviderRowLike | null>;
  getProviderById(orgId: string, providerId: string): Promise<StorageProviderRowLike | null>;
  reserveUpload(input: ReserveIdScanInput): Promise<Record<string, unknown>>;
  getSession(sessionId: string): Promise<IdScanSessionRow | null>;
  beginFinalize(sessionId: string, actorId: string): Promise<Record<string, unknown>>;
  releaseFinalizeLock(sessionId: string, finalizingToken: string): Promise<Record<string, unknown>>;
  finalizeUpload(
    sessionId: string,
    actorId: string,
    actualSizeBytes: number,
    finalizingToken: string,
    sha256Hex?: string | null,
  ): Promise<Record<string, unknown>>;
  failUpload(
    sessionId: string,
    actorId: string | null,
    reason: string,
    status: "failed" | "cancelled",
    finalizingToken?: string | null,
  ): Promise<Record<string, unknown>>;
  getIdScan(idScanId: string): Promise<IdScanRow | null>;
  listIdScans(
    orgId: string,
    options: { clientId?: string | null; includeDeletedClients: boolean; limit: number; offset: number },
  ): Promise<IdScanRow[]>;
  beginDelete(idScanId: string, orgId: string, actorId: string, reason?: string | null): Promise<Record<string, unknown>>;
  confirmStorageDeleted(idScanId: string, orgId: string, actorId: string): Promise<Record<string, unknown>>;
  setLegalHold(idScanId: string, orgId: string, actorId: string, legalHold: boolean, reason: string): Promise<Record<string, unknown>>;
  updateRetention(idScanId: string, orgId: string, actorId: string, retentionExpiresAt: string | null): Promise<Record<string, unknown>>;
  /** Fail-closed audit write: MUST throw if persistence fails. */
  logAuditOrThrow(entry: IdScanAuditEntry): Promise<void>;
}
