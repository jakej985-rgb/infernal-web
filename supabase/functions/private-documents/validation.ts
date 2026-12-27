import { sanitizeFilename } from "../shared/storage/file_validation.ts";
import { validateStrictObjectKeys } from "../shared/storage/security_utils.ts";

export const MAX_DOCUMENT_SIZE_BYTES = 20 * 1024 * 1024; // 20 MiB
export const UPLOAD_URL_TTL_SECONDS = 300;
export const DOWNLOAD_URL_TTL_SECONDS = 120;
export const UPLOAD_SESSION_TTL_SECONDS = 900;

export const DOCUMENT_TYPES = [
  "consent_form",
  "waiver",
  "aftercare_form",
  "intake_form",
  "custom",
] as const;

export type DocumentType = (typeof DOCUMENT_TYPES)[number];

export const RASTER_MIME_TYPES = ["image/jpeg", "image/png", "image/webp"] as const;
export const PDF_MIME_TYPE = "application/pdf";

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

export type DocCaller = {
  id: string;
  orgId: string | null;
  role: string;
  isDeleted: boolean;
};

/**
 * Private documents are shop-admin ONLY until artist/client assignment
 * authorization exists. Platform 'su' and 'owner' are explicitly excluded.
 */
export function isAuthorizedShopAdmin(caller: DocCaller): boolean {
  return !caller.isDeleted &&
    Boolean(caller.orgId && isSafeOrgId(caller.orgId)) &&
    caller.role.trim().toLowerCase() === "admin";
}

export function buildDocumentKeys(orgId: string, documentId: string, sessionId: string) {
  if (!isSafeOrgId(orgId)) throw new ApiError(400, "invalid_organization", "Organization is invalid.");
  if (!isUuid(documentId)) throw new ApiError(400, "invalid_document_id", "Document ID is invalid.");
  if (!isUuid(sessionId)) throw new ApiError(400, "invalid_session_id", "Session ID is invalid.");
  return {
    objectKey: `docs/${orgId}/${documentId.trim().toLowerCase()}`,
    stagingObjectKey: `staging/${orgId}/${sessionId.trim().toLowerCase()}`,
  };
}

export function assertAllowedKeys(
  body: Record<string, unknown>,
  allowed: ReadonlySet<string>,
  extraForbidden: ReadonlySet<string> = new Set(),
) {
  const err = validateStrictObjectKeys(body, allowed, extraForbidden);
  if (err) throw new ApiError(400, err.code, err.message);
}

export const REQUEST_UPLOAD_KEYS = new Set([
  "action",
  "clientId",
  "appointmentId",
  "documentType",
  "title",
  "notes",
  "filename",
  "contentType",
  "fileSizeBytes",
  "idempotencyKey",
]);

export type ParsedDocUpload = {
  clientId: string;
  appointmentId: string | null;
  documentType: DocumentType;
  title: string;
  notes: string;
  filename: string;
  contentType: string;
  fileSizeBytes: number;
  idempotencyKey: string;
};

export function parseDocumentUploadRequest(
  body: Record<string, unknown>,
  allowPdf: boolean,
): ParsedDocUpload {
  assertAllowedKeys(body, REQUEST_UPLOAD_KEYS);

  if (!isUuid(body.clientId)) {
    throw new ApiError(400, "invalid_client_id", "A valid client ID is required.");
  }
  const clientId = body.clientId.trim().toLowerCase();

  let appointmentId: string | null = null;
  if (body.appointmentId !== undefined && body.appointmentId !== null && body.appointmentId !== "") {
    if (!isUuid(body.appointmentId)) {
      throw new ApiError(400, "invalid_appointment_id", "Appointment ID is invalid.");
    }
    appointmentId = body.appointmentId.trim().toLowerCase();
  }

  const documentType = typeof body.documentType === "string" ? body.documentType.trim() : "";
  if (!(DOCUMENT_TYPES as readonly string[]).includes(documentType)) {
    throw new ApiError(400, "invalid_document_type", "Document type is not supported.");
  }

  const title = typeof body.title === "string" ? body.title.trim() : "";
  if (title.length < 1 || title.length > 200) {
    throw new ApiError(400, "invalid_title", "Document title must be 1 to 200 characters.");
  }

  const notes = typeof body.notes === "string" ? body.notes.slice(0, 2000) : "";

  const contentType = typeof body.contentType === "string"
    ? body.contentType.split(";")[0].trim().toLowerCase()
    : "";
  if (!contentType) {
    throw new ApiError(400, "content_type_required", "Content type is required.");
  }
  if (contentType === PDF_MIME_TYPE) {
    if (!allowPdf) {
      throw new ApiError(415, "pdf_disabled", "PDF uploads are disabled until scanning and serving controls are enabled.");
    }
  } else if (!(RASTER_MIME_TYPES as readonly string[]).includes(contentType)) {
    throw new ApiError(415, "unsupported_media_type", "Only JPEG, PNG, and WebP documents are accepted.");
  }

  const fileSizeBytes = body.fileSizeBytes;
  if (typeof fileSizeBytes !== "number" || !Number.isInteger(fileSizeBytes) || fileSizeBytes < 1) {
    throw new ApiError(400, "invalid_file_size", "File size must be a positive whole number.");
  }
  if (fileSizeBytes > MAX_DOCUMENT_SIZE_BYTES) {
    throw new ApiError(413, "file_too_large", "Documents must be 20 MiB or smaller.");
  }

  const idempotencyKey = typeof body.idempotencyKey === "string" ? body.idempotencyKey.trim() : "";
  if (!IDEMPOTENCY_RE.test(idempotencyKey)) {
    throw new ApiError(400, "invalid_idempotency_key", "Upload request key is missing or invalid.");
  }

  const filename = sanitizeFilename(body.filename, "document");

  return {
    clientId,
    appointmentId,
    documentType: documentType as DocumentType,
    title,
    notes,
    filename,
    contentType,
    fileSizeBytes,
    idempotencyKey,
  };
}
