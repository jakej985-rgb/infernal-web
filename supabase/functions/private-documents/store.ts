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

export type AppointmentCheck = {
  exists: boolean;
  isDeleted: boolean;
  clientId: string | null;
};

export type DocumentRow = {
  id: string;
  organizationId: string;
  clientId: string;
  clientDeleted: boolean;
  appointmentId: string | null;
  uploadedBy: string | null;
  providerId: string;
  providerType: string;
  storageClass: "private_document";
  bucketKey: string;
  objectKey: string;
  originalFilename: string;
  title: string;
  notes: string;
  documentType: string;
  accessScope: string;
  contentType: string;
  fileSizeBytes: number;
  sha256Hex: string | null;
  status: string;
  createdAt: string;
  updatedAt: string;
};

export type DocumentSessionRow = {
  id: string;
  organizationId: string;
  clientId: string;
  appointmentId: string | null;
  userId: string;
  providerId: string;
  providerType: string;
  storageClass: "private_document";
  bucketKey: string;
  documentId: string;
  objectKey: string;
  stagingObjectKey: string;
  originalFilename: string;
  title: string;
  notes: string;
  documentType: string;
  contentType: string;
  expectedSizeBytes: number;
  actualSizeBytes: number | null;
  status: string;
  finalizingToken: string | null;
  idempotencyKey: string | null;
  requestFingerprint: string;
  expiresAt: string;
  createdAt: string;
  updatedAt: string;
};

export type ReserveDocumentInput = {
  organizationId: string;
  actorId: string;
  clientId: string;
  appointmentId: string | null;
  documentId: string;
  objectKey: string;
  stagingObjectKey: string;
  originalFilename: string;
  title: string;
  notes: string;
  documentType: string;
  contentType: string;
  expectedSizeBytes: number;
  idempotencyKey: string;
  requestFingerprint: string;
  expiresAt: string;
};

export type DocumentAuditEntry = {
  organizationId: string;
  actorId: string | null;
  actorRole: string;
  action:
    | "metadata_listed"
    | "download_authorized"
    | "download_denied"
    | "access_denied"
    | "storage_delete_failed";
  documentId?: string | null;
  clientId?: string | null;
  requestId?: string | null;
  details?: Record<string, unknown>;
};

export interface PrivateDocumentStore {
  getCallerProfile(userId: string): Promise<CallerProfile | null>;
  verifyClient(orgId: string, clientId: string): Promise<ClientCheck>;
  verifyAppointment(orgId: string, appointmentId: string): Promise<AppointmentCheck>;
  getActiveRoute(orgId: string): Promise<StorageProviderRowLike | null>;
  getProviderById(orgId: string, providerId: string): Promise<StorageProviderRowLike | null>;
  reserveUpload(input: ReserveDocumentInput): Promise<Record<string, unknown>>;
  getSession(sessionId: string): Promise<DocumentSessionRow | null>;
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
  expireSessions(orgId: string): Promise<number>;
  getDocument(documentId: string): Promise<DocumentRow | null>;
  listDocuments(
    orgId: string,
    options: { clientId?: string | null; appointmentId?: string | null; documentType?: string | null; limit: number; offset: number },
  ): Promise<DocumentRow[]>;
  beginDelete(documentId: string, orgId: string, actorId: string, reason?: string | null): Promise<Record<string, unknown>>;
  confirmStorageDeleted(documentId: string, orgId: string, actorId: string): Promise<Record<string, unknown>>;
  updateMetadata(input: {
    documentId: string;
    organizationId: string;
    actorId: string;
    title: string | null;
    notes: string | null;
    documentType: string | null;
    updateAppointment: boolean;
    appointmentId: string | null;
  }): Promise<Record<string, unknown>>;
  /** Fail-closed audit write: MUST throw if persistence fails. */
  logAuditOrThrow(entry: DocumentAuditEntry): Promise<void>;
}
