// Validation helpers and shared rules for the media-storage Edge Function.

import {
  isValidWebpObject,
  isWebpBytes,
  sanitizeFilename,
} from "../shared/storage/file_validation.ts";
import type { StorageClass } from "../shared/storage/routing.ts";
import { validateStrictObjectKeys } from "../shared/storage/security_utils.ts";

export { isValidWebpObject, isWebpBytes, sanitizeFilename };

export const MAX_FILE_SIZE_BYTES = 15 * 1024 * 1024; // 15 MiB per original image
export const MAX_THUMBNAIL_SIZE_BYTES = 1024 * 1024; // 1 MiB per thumbnail
export const ALLOWED_CONTENT_TYPE = "image/webp";
export const UPLOAD_URL_TTL_SECONDS = 300;
export const DOWNLOAD_URL_TTL_SECONDS = 300;
export const UPLOAD_SESSION_TTL_SECONDS = 900;
export const DEFAULT_ORPHAN_GRACE_HOURS = 24;

export const MEDIA_CATEGORIES = [
  "portfolio",
  "artist_portfolio",
  "client_photo",
  "appointment_image",
] as const;

export type MediaCategory = (typeof MEDIA_CATEGORIES)[number];

export type WarningLevel = "ok" | "warning" | "critical" | "full";

/** D1: artist_portfolio follows portfolio routing. */
export function storageClassForCategory(category: MediaCategory): StorageClass {
  return category === "portfolio" || category === "artist_portfolio"
    ? "portfolio"
    : "private_media";
}

export class ApiError extends Error {
  status: number;
  code: string;
  extra: Record<string, unknown>;

  constructor(
    status: number,
    code: string,
    message: string,
    extra: Record<string, unknown> = {},
  ) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.code = code;
    this.extra = extra;
  }
}

const SAFE_ID = /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const IDEMPOTENCY_KEY = /^[A-Za-z0-9:_.-]{8,100}$/;

export function isUuid(value: unknown): value is string {
  return typeof value === "string" && UUID.test(value.trim());
}

export function isSafePathId(value: unknown): value is string {
  return typeof value === "string" && SAFE_ID.test(value);
}

export function assertAllowedMediaKeys(
  body: Record<string, unknown>,
  allowedKeys: ReadonlySet<string>,
): void {
  const err = validateStrictObjectKeys(body, allowedKeys);
  if (err) throw new ApiError(400, err.code, err.message);
}

export function validateEntityId(value: unknown, required: boolean): string | null {
  if (value === undefined || value === null || value === "") {
    if (required) {
      throw new ApiError(400, "entity_id_required", "A record ID is required for this media type.");
    }
    return null;
  }
  if (!isSafePathId(value)) {
    throw new ApiError(400, "invalid_entity_id", "Record ID is not valid.");
  }
  return value;
}

export function assertSafeOrganizationId(value: unknown): string {
  if (!isSafePathId(value)) {
    throw new ApiError(400, "invalid_organization", "Organization is not valid.");
  }
  return value;
}

export function assertSafeMediaId(value: unknown): string {
  if (!isUuid(value)) {
    throw new ApiError(400, "invalid_media_id", "Media ID is not valid.");
  }
  return value.trim().toLowerCase();
}

export type ObjectKeys = {
  objectKey: string;
  thumbnailObjectKey: string;
  entityId: string | null;
};

export function buildObjectKeys(input: {
  category: MediaCategory;
  organizationId: string;
  mediaId: string;
  entityId?: string | null;
  userId?: string | null;
}): ObjectKeys {
  const orgId = assertSafeOrganizationId(input.organizationId);
  const mediaId = assertSafeMediaId(input.mediaId);
  const base = `shops/${orgId}`;

  switch (input.category) {
    case "portfolio":
      return {
        objectKey: `${base}/portfolio/${mediaId}/original.webp`,
        thumbnailObjectKey: `${base}/portfolio/${mediaId}/thumbnail.webp`,
        entityId: null,
      };
    case "artist_portfolio": {
      const artistId = validateEntityId(input.entityId ?? input.userId, false);
      const id = artistId ?? validateEntityId(input.userId, true);
      if (!id) throw new ApiError(400, "entity_id_required", "An artist ID is required.");
      return {
        objectKey: `${base}/artists/${id}/${mediaId}.webp`,
        thumbnailObjectKey: `${base}/artists/${id}/${mediaId}_thumb.webp`,
        entityId: id,
      };
    }
    case "client_photo": {
      const clientId = validateEntityId(input.entityId, true);
      return {
        objectKey: `${base}/clients/${clientId}/${mediaId}.webp`,
        thumbnailObjectKey: `${base}/clients/${clientId}/${mediaId}_thumb.webp`,
        entityId: clientId,
      };
    }
    case "appointment_image": {
      const appointmentId = validateEntityId(input.entityId, false);
      if (appointmentId === null) {
        return {
          objectKey: `${base}/stencils/${mediaId}.webp`,
          thumbnailObjectKey: `${base}/stencils/${mediaId}_thumb.webp`,
          entityId: null,
        };
      }
      return {
        objectKey: `${base}/appointments/${appointmentId}/${mediaId}.webp`,
        thumbnailObjectKey: `${base}/appointments/${appointmentId}/${mediaId}_thumb.webp`,
        entityId: appointmentId,
      };
    }
    default:
      throw new ApiError(400, "invalid_category", "Media type is not supported.");
  }
}

export function stagingObjectKey(
  organizationId: string,
  sessionId: string,
  variant: "original" | "thumbnail",
): string {
  const orgId = assertSafeOrganizationId(organizationId);
  if (!isUuid(sessionId)) {
    throw new ApiError(400, "invalid_session_id", "Upload session ID is not valid.");
  }
  return `shops/${orgId}/.staging/${sessionId.trim().toLowerCase()}/${variant}.webp`;
}

export type RequestUploadPayload = {
  category: MediaCategory;
  entityId: string | null;
  idempotencyKey: string;
  filename: string;
  contentType: string;
  fileSizeBytes: number;
  thumbnailSizeBytes: number;
  width: number | null;
  height: number | null;
  replacesMediaId: string | null;
};

const REQUEST_UPLOAD_ALLOWED_KEYS = new Set([
  "action",
  "category",
  "entityId",
  "idempotencyKey",
  "filename",
  "originalFilename",
  "contentType",
  "thumbnailContentType",
  "fileSizeBytes",
  "thumbnailSizeBytes",
  "width",
  "height",
  "replacesMediaId",
]);

function parsePositiveInt(value: unknown, field: string, max: number): number {
  if (typeof value !== "number" || !Number.isFinite(value) || !Number.isInteger(value)) {
    throw new ApiError(400, "invalid_" + field, `${field} must be a whole number.`);
  }
  if (value < 1 || value > max) {
    throw new ApiError(400, "invalid_" + field, `${field} is out of range.`);
  }
  return value;
}

export function parseRequestUploadPayload(
  payload: Record<string, unknown>,
): RequestUploadPayload {
  assertAllowedMediaKeys(payload, REQUEST_UPLOAD_ALLOWED_KEYS);

  const category = payload.category;
  if (
    typeof category !== "string" ||
    !(MEDIA_CATEGORIES as readonly string[]).includes(category)
  ) {
    throw new ApiError(400, "invalid_category", "Media type is not supported.");
  }

  const contentType = typeof payload.contentType === "string"
    ? payload.contentType.trim().toLowerCase()
    : "";
  if (contentType && contentType !== ALLOWED_CONTENT_TYPE) {
    throw new ApiError(
      415,
      "unsupported_media_type",
      "Only WebP images are accepted. Convert the image before uploading.",
    );
  }

  const thumbnailContentType = typeof payload.thumbnailContentType === "string"
    ? payload.thumbnailContentType.trim().toLowerCase()
    : ALLOWED_CONTENT_TYPE;
  if (thumbnailContentType !== ALLOWED_CONTENT_TYPE) {
    throw new ApiError(
      415,
      "unsupported_media_type",
      "Thumbnails must be WebP images.",
    );
  }

  const fileSizeBytes = payload.fileSizeBytes;
  if (
    typeof fileSizeBytes !== "number" || !Number.isInteger(fileSizeBytes) ||
    fileSizeBytes < 1
  ) {
    throw new ApiError(400, "invalid_file_size", "File size must be a positive whole number.");
  }
  if (fileSizeBytes > MAX_FILE_SIZE_BYTES) {
    throw new ApiError(
      413,
      "file_too_large",
      `Images must be ${Math.floor(MAX_FILE_SIZE_BYTES / (1024 * 1024))} MB or smaller.`,
    );
  }

  const thumbnailSizeBytes = payload.thumbnailSizeBytes;
  if (
    typeof thumbnailSizeBytes !== "number" || !Number.isInteger(thumbnailSizeBytes) ||
    thumbnailSizeBytes < 1
  ) {
    throw new ApiError(400, "invalid_thumbnail_size", "Thumbnail size must be a positive whole number.");
  }
  if (thumbnailSizeBytes > MAX_THUMBNAIL_SIZE_BYTES) {
    throw new ApiError(
      413,
      "thumbnail_too_large",
      "Thumbnails must be 1 MB or smaller.",
    );
  }

  const idempotencyKey = typeof payload.idempotencyKey === "string"
    ? payload.idempotencyKey.trim()
    : "";
  if (!IDEMPOTENCY_KEY.test(idempotencyKey)) {
    throw new ApiError(400, "invalid_idempotency_key", "Upload request key is missing or not valid.");
  }

  const entityId = validateEntityId(
    payload.entityId,
    category === "client_photo",
  );
  if (category === "portfolio" && entityId !== null) {
    throw new ApiError(400, "entity_id_not_allowed", "Portfolio images cannot specify a record ID.");
  }

  const width = payload.width === undefined || payload.width === null
    ? null
    : parsePositiveInt(payload.width, "width", 20000);
  const height = payload.height === undefined || payload.height === null
    ? null
    : parsePositiveInt(payload.height, "height", 20000);

  let replacesMediaId: string | null = null;
  if (payload.replacesMediaId !== undefined && payload.replacesMediaId !== null && payload.replacesMediaId !== "") {
    if (!isUuid(payload.replacesMediaId)) {
      throw new ApiError(400, "invalid_replaces_media_id", "Replaced media ID is not valid.");
    }
    replacesMediaId = payload.replacesMediaId.trim().toLowerCase();
  }

  return {
    category: category as MediaCategory,
    entityId,
    idempotencyKey,
    filename: sanitizeFilename(payload.filename ?? payload.originalFilename, "image.webp"),
    contentType: ALLOWED_CONTENT_TYPE,
    fileSizeBytes,
    thumbnailSizeBytes,
    width,
    height,
    replacesMediaId,
  };
}

export function warningLevel(usedBytes: number, quotaBytes: number): WarningLevel {
  if (!Number.isFinite(quotaBytes) || quotaBytes <= 0) return "full";
  if (usedBytes >= quotaBytes) return "full";
  if (usedBytes * 100 >= quotaBytes * 90) return "critical";
  if (usedBytes * 100 >= quotaBytes * 80) return "warning";
  return "ok";
}

export function percentageUsed(usedBytes: number, quotaBytes: number): number {
  if (!Number.isFinite(quotaBytes) || quotaBytes <= 0) return 100;
  return Math.min(100, Math.max(0, (usedBytes / quotaBytes) * 100));
}

export type CallerLike = {
  id: string;
  orgId: string | null;
  role: string;
  isDeleted?: boolean;
};

export function isPlatformAdminCaller(caller: CallerLike): boolean {
  return !caller.isDeleted && caller.role.trim().toLowerCase() === "su";
}

/** V-06 / D3: shop admin is strictly 'admin' (no 'su', no 'owner'). */
export function isOrgAdminRole(role: string | null | undefined): boolean {
  return String(role ?? "").trim().toLowerCase() === "admin";
}

export const SHOP_MEMBER_ROLES = new Set(["admin", "artist"]);

/** True when the caller is an active shop 'admin' or 'artist' (matches SQL). */
export function isShopMemberOf(caller: CallerLike, targetOrgId: string): boolean {
  if (caller.isDeleted || !caller.orgId || caller.orgId !== targetOrgId) return false;
  return SHOP_MEMBER_ROLES.has(String(caller.role ?? "").trim().toLowerCase());
}

/** True when the caller may read org-level status (shop member or su). */
export function canAccessOrganization(caller: CallerLike, targetOrgId: string): boolean {
  if (caller.isDeleted) return false;
  if (isPlatformAdminCaller(caller)) return true;
  return Boolean(caller.orgId) && caller.orgId === targetOrgId;
}

/** True when the caller may read/list/download shop media content (V-06: su denied). */
export function canAccessMediaContent(caller: CallerLike, targetOrgId: string): boolean {
  return isShopMemberOf(caller, targetOrgId);
}

/** True when the caller may finalize or abort an upload session (V-06: su denied). */
export function canManageUploadSession(
  caller: CallerLike,
  session: { organizationId: string; userId: string },
): boolean {
  if (!isShopMemberOf(caller, session.organizationId)) return false;
  if (caller.id === session.userId) return true;
  return isOrgAdminRole(caller.role);
}

/** True when the caller may delete or replace a media object (V-04/V-06: su denied). */
export function canDeleteMedia(
  caller: CallerLike,
  media: { organizationId: string; uploadedBy: string | null },
): boolean {
  if (!isShopMemberOf(caller, media.organizationId)) return false;
  if (media.uploadedBy && media.uploadedBy === caller.id) return true;
  return isOrgAdminRole(caller.role);
}
