// Storage access contract used by the media-storage request handler.

import type { StorageClass } from "../shared/storage/routing.ts";

export type CallerProfile = {
  id: string;
  orgId: string | null;
  role: string;
  isDeleted: boolean;
  email: string;
};

export type OrganizationRow = {
  id: string;
  name: string;
};

export type StorageProviderRow = {
  id: string;
  organizationId: string;
  providerType: string;
  storageClass?: StorageClass;
  bucketKey?: string;
  isActive: boolean;
  allowNewUploads?: boolean;
  decommissionedAt?: string | null;
  configuration: Record<string, unknown>;
};

export type UsageRow = {
  organizationId: string;
  quotaBytes: number;
  usedBytes: number;
  reservedBytes: number;
  uploadsDisabled: boolean;
  lastReconciledAt: string | null;
  updatedAt: string;
};

export type MediaRow = {
  id: string;
  organizationId: string;
  uploadedBy: string | null;
  providerId: string | null;
  providerType?: string;
  storageClass?: StorageClass;
  bucketKey?: string;
  objectKey: string;
  originalFilename: string;
  contentType: string;
  fileSizeBytes: number;
  mediaCategory: string;
  entityId: string | null;
  thumbnailObjectKey: string | null;
  thumbnailSizeBytes: number;
  totalSizeBytes: number;
  width: number | null;
  height: number | null;
  createdAt: string;
  updatedAt: string;
};

export type SessionRow = {
  id: string;
  organizationId: string;
  userId: string;
  providerId: string | null;
  providerType?: string;
  storageClass?: StorageClass;
  bucketKey?: string;
  mediaId: string;
  replacesMediaId: string | null;
  objectKey: string;
  thumbnailObjectKey: string | null;
  originalFilename: string;
  mediaCategory: string;
  entityId: string | null;
  contentType: string;
  thumbnailContentType: string | null;
  expectedSizeBytes: number;
  expectedThumbnailSizeBytes: number;
  actualSizeBytes: number | null;
  actualThumbnailSizeBytes: number | null;
  status: string;
  finalizingToken?: string | null;
  failureReason: string | null;
  idempotencyKey: string | null;
  requestFingerprint?: string | null;
  expiresAt: string;
  createdAt: string;
  updatedAt: string;
  finalizedAt: string | null;
};

export type ReserveInput = {
  organizationId: string;
  userId: string;
  providerId: string | null;
  mediaId: string;
  objectKey: string;
  thumbnailObjectKey: string;
  originalFilename: string;
  mediaCategory: string;
  entityId: string | null;
  contentType: string;
  thumbnailContentType: string;
  expectedSizeBytes: number;
  expectedThumbnailSizeBytes: number;
  width: number | null;
  height: number | null;
  idempotencyKey: string;
  requestFingerprint?: string | null;
  expiresAt: string;
  replacesMediaId: string | null;
};

export type AuditEntry = {
  organizationId: string | null;
  actorId: string | null;
  actorRole: string;
  action: string;
  mediaId?: string | null;
  objectKey?: string | null;
  details?: Record<string, unknown>;
};

export type ListMediaOptions = {
  category?: string | null;
  entityId?: string | null;
  limit: number;
  offset: number;
};

export type MediaSizeEntry = {
  objectKey: string;
  fileSizeBytes: number;
  thumbnailObjectKey: string | null;
  thumbnailSizeBytes: number;
  bucketKey?: string;
  providerType?: string;
};

export interface MediaStore {
  getCallerProfile(userId: string): Promise<CallerProfile | null>;
  getOrganization(orgId: string): Promise<OrganizationRow | null>;
  getActiveProvider(orgId: string, storageClass?: StorageClass): Promise<StorageProviderRow | null>;
  getProviderById?(orgId: string, providerId: string): Promise<StorageProviderRow | null>;
  listOrgProviders?(orgId: string): Promise<StorageProviderRow[]>;
  verifyEntityOwnership?(
    orgId: string,
    category: "client_photo" | "appointment_image" | "artist_portfolio",
    entityId: string,
  ): Promise<boolean>;
  getUsage(orgId: string): Promise<UsageRow | null>;
  countMedia(orgId: string): Promise<number>;
  reserveUpload(input: ReserveInput): Promise<Record<string, unknown>>;
  getUploadSession(sessionId: string): Promise<SessionRow | null>;
  beginFinalize?(sessionId: string, actorId: string): Promise<Record<string, unknown>>;
  releaseFinalizeLock?(sessionId: string, finalizingToken: string): Promise<Record<string, unknown>>;
  finalizeUpload(
    sessionId: string,
    actualSizeBytes: number,
    actualThumbnailSizeBytes: number,
    finalizingToken?: string | null,
    actorId?: string | null,
    actorRole?: string | null,
  ): Promise<Record<string, unknown>>;
  failUpload(
    sessionId: string,
    reason: string,
    status: "failed" | "cancelled",
    finalizingToken?: string | null,
    actorId?: string | null,
    actorRole?: string | null,
  ): Promise<Record<string, unknown>>;
  getMedia(mediaId: string): Promise<MediaRow | null>;
  listMedia(orgId: string, options: ListMediaOptions): Promise<MediaRow[]>;
  updateMediaEntity?(
    mediaId: string,
    orgId: string,
    entityId: string | null,
  ): Promise<MediaRow | null>;
  deleteRecord(
    mediaId: string,
    orgId: string,
    actorId: string,
    actorRole: string,
  ): Promise<Record<string, unknown>>;
  reconcileUsage(orgId: string): Promise<Record<string, unknown>>;
  expireSessions(orgId: string): Promise<number>;
  listActiveObjectKeys(orgId: string, bucketKey?: string): Promise<string[]>;
  listMediaObjectSizes(orgId: string, bucketKey?: string): Promise<MediaSizeEntry[]>;
  logAudit(entry: AuditEntry): Promise<void>;
  /** Fail-closed audit write used before issuing download URLs (V-11). */
  logAuditOrThrow?(entry: AuditEntry): Promise<void>;
}
