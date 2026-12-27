import { validateStrictObjectKeys } from "../shared/storage/security_utils.ts";

export const MAX_ID_SCAN_SIZE_BYTES = 10 * 1024 * 1024; // 10 MiB
export const UPLOAD_URL_TTL_SECONDS = 180; // 3 min
export const DOWNLOAD_URL_TTL_SECONDS = 60; // 1 min
export const UPLOAD_SESSION_TTL_SECONDS = 900; // 15 min

export const ID_SCAN_MIME_TYPES = ["image/jpeg", "image/png", "image/webp"] as const;

export const ID_DOCUMENT_TYPES = [
  "government_id",
  "drivers_license",
  "passport",
  "state_id",
  "military_id",
  "other_official_id",
] as const;

export const SCAN_SIDES = ["front", "back", "single"] as const;

export const EXTRA_FORBIDDEN_ID_SCAN_FIELDS = new Set([
  "originalFilename",
  "original_filename",
  "filename",
  "fileName",
  "thumbnailSizeBytes",
  "thumbnail_size_bytes",
  "thumbnailContentType",
  "thumbnail_content_type",
  "idNumber",
  "id_number",
  "documentNumber",
  "document_number",
  "licenseNumber",
  "license_number",
  "passportNumber",
  "passport_number",
  "ssn",
  "dob",
  "dateOfBirth",
  "date_of_birth",
  "retentionOverride",
  "breakGlass",
  "break_glass",
]);

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const SAFE_ID_RE = /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/;
const IDEMPOTENCY_RE = /^[A-Za-z0-9:_.-]{8,100}$/;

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

export function isUuid(value: unknown): value is string {
  return typeof value === "string" && UUID_RE.test(value.trim());
}

export function isSafeOrgId(value: unknown): value is string {
  return typeof value === "string" && SAFE_ID_RE.test(value);
}

export type IdScanCaller = {
  id: string;
  orgId: string | null;
  role: string;
  isDeleted: boolean;
};

/**
 * Strictly shop 'admin' ONLY. Excludes artist, platform 'su', legacy 'owner',
 * deleted users, and missing/unsafe org_id. No break-glass bypass (D3/D7).
 */
export function isAuthorizedIdScanAdmin(caller: IdScanCaller): boolean {
  return !caller.isDeleted &&
    Boolean(caller.orgId && isSafeOrgId(caller.orgId)) &&
    caller.role.trim().toLowerCase() === "admin";
}

export function buildIdScanKeys(orgId: string, idScanId: string, sessionId: string) {
  if (!isSafeOrgId(orgId)) throw new ApiError(400, "invalid_organization", "Organization is invalid.");
  if (!isUuid(idScanId)) throw new ApiError(400, "invalid_id_scan_id", "ID scan ID is invalid.");
  if (!isUuid(sessionId)) throw new ApiError(400, "invalid_session_id", "Session ID is invalid.");
  return {
    // Opaque UUID keys only — zero client ID, zero filename, zero scan side, zero extension.
    objectKey: `o/${orgId}/${idScanId.trim().toLowerCase()}`,
    stagingObjectKey: `staging/${orgId}/${sessionId.trim().toLowerCase()}`,
  };
}

export function assertAllowedKeys(body: Record<string, unknown>, allowed: ReadonlySet<string>) {
  const err = validateStrictObjectKeys(body, allowed, EXTRA_FORBIDDEN_ID_SCAN_FIELDS);
  if (err) throw new ApiError(400, err.code, err.message);
}

export type ParsedIdScanUpload = {
  clientId: string;
  idDocumentType: (typeof ID_DOCUMENT_TYPES)[number];
  scanSide: (typeof SCAN_SIDES)[number];
  contentType: (typeof ID_SCAN_MIME_TYPES)[number];
  fileSizeBytes: number;
  idempotencyKey: string;
  retentionExpiresAt: string | null;
};

export function parseIdScanUploadRequest(body: Record<string, unknown>): ParsedIdScanUpload {
  assertAllowedKeys(
    body,
    new Set(["action", "clientId", "idDocumentType", "scanSide", "contentType", "fileSizeBytes", "idempotencyKey", "retentionExpiresAt"]),
  );

  if (!isUuid(body.clientId)) {
    throw new ApiError(400, "invalid_client_id", "A valid client ID is required.");
  }
  const clientId = body.clientId.trim().toLowerCase();

  const idDocumentType = body.idDocumentType === undefined
    ? "government_id"
    : (typeof body.idDocumentType === "string" ? body.idDocumentType.trim() : "");
  if (!(ID_DOCUMENT_TYPES as readonly string[]).includes(idDocumentType)) {
    throw new ApiError(400, "invalid_id_document_type", "ID document type is not supported.");
  }

  const scanSide = body.scanSide === undefined
    ? "single"
    : (typeof body.scanSide === "string" ? body.scanSide.trim() : "");
  if (!(SCAN_SIDES as readonly string[]).includes(scanSide)) {
    throw new ApiError(400, "invalid_scan_side", "Scan side must be front, back, or single.");
  }

  const contentType = typeof body.contentType === "string"
    ? body.contentType.split(";")[0].trim().toLowerCase()
    : "";
  if (!(ID_SCAN_MIME_TYPES as readonly string[]).includes(contentType)) {
    throw new ApiError(415, "unsupported_media_type", "ID scans only accept JPEG, PNG, or WebP images.");
  }

  const fileSizeBytes = body.fileSizeBytes;
  if (typeof fileSizeBytes !== "number" || !Number.isInteger(fileSizeBytes) || fileSizeBytes < 1) {
    throw new ApiError(400, "invalid_file_size", "File size must be a positive whole number.");
  }
  if (fileSizeBytes > MAX_ID_SCAN_SIZE_BYTES) {
    throw new ApiError(413, "file_too_large", "ID scans must be 10 MiB or smaller.");
  }

  const idempotencyKey = typeof body.idempotencyKey === "string" ? body.idempotencyKey.trim() : "";
  if (!IDEMPOTENCY_RE.test(idempotencyKey)) {
    throw new ApiError(400, "invalid_idempotency_key", "Upload request key is missing or invalid.");
  }

  let retentionExpiresAt: string | null = null;
  if (body.retentionExpiresAt !== undefined && body.retentionExpiresAt !== null && body.retentionExpiresAt !== "") {
    if (typeof body.retentionExpiresAt !== "string" || Number.isNaN(Date.parse(body.retentionExpiresAt))) {
      throw new ApiError(400, "invalid_retention_date", "Retention expiry date is invalid.");
    }
    retentionExpiresAt = new Date(body.retentionExpiresAt).toISOString();
  }

  return {
    clientId,
    idDocumentType: idDocumentType as (typeof ID_DOCUMENT_TYPES)[number],
    scanSide: scanSide as (typeof SCAN_SIDES)[number],
    contentType: contentType as (typeof ID_SCAN_MIME_TYPES)[number],
    fileSizeBytes,
    idempotencyKey,
    retentionExpiresAt,
  };
}
