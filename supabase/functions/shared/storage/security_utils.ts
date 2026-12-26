// Shared request validation, CORS allowlist, security headers, and URL
// redaction utilities for storage Edge Functions. Zero Deno.env reads.

export const FORBIDDEN_STORAGE_FIELDS = new Set([
  "providerId",
  "provider_id",
  "providerType",
  "provider_type",
  "bucketKey",
  "bucket_key",
  "bucket",
  "bucketName",
  "bucket_name",
  "objectKey",
  "object_key",
  "stagingObjectKey",
  "staging_object_key",
  "thumbnailObjectKey",
  "thumbnail_object_key",
  "storageClass",
  "storage_class",
  "isPublic",
  "is_public",
  "publicUrl",
  "public_url",
  "uploadedBy",
  "uploaded_by",
  "userId",
  "user_id",
  "organizationId",
  "organization_id",
  "role",
  "accessScope",
  "access_scope",
  "endpoint",
  "endpointUrl",
]);

export const SECURITY_RESPONSE_HEADERS: Record<string, string> = {
  "Cache-Control": "no-store, no-cache, must-revalidate",
  "Pragma": "no-cache",
  "X-Content-Type-Options": "nosniff",
  "Referrer-Policy": "no-referrer",
};

/**
 * Parses an explicit comma-separated ALLOWED_ORIGINS list.
 *
 * A-04: Fails closed (returns []) when unset, empty, or containing no valid
 * origins. Never injects localhost, loopback, or preview URL defaults.
 * Loopback HTTP origins (http://localhost / http://127.0.0.1) are accepted
 * only when explicitly provided for local development configuration.
 */
export function parseAllowedOrigins(rawValue: string | undefined): string[] {
  const trimmed = (rawValue ?? "").trim();
  if (!trimmed) return [];
  const seen = new Set<string>();
  const origins: string[] = [];
  for (const rawEntry of trimmed.split(",")) {
    const entry = rawEntry.trim();
    if (!entry || entry.includes("*")) continue;
    let parsed: URL;
    try {
      parsed = new URL(entry);
    } catch {
      continue;
    }
    if (parsed.username || parsed.password) continue;
    if (parsed.search || parsed.hash) continue;
    if (parsed.pathname !== "/" && parsed.pathname !== "") continue;
    const isLoopback = parsed.hostname === "localhost" || parsed.hostname === "127.0.0.1";
    if (parsed.protocol !== "https:" && !(parsed.protocol === "http:" && isLoopback)) {
      continue;
    }
    if (!seen.has(parsed.origin)) {
      seen.add(parsed.origin);
      origins.push(parsed.origin);
    }
  }
  return origins;
}

export function buildCorsHeaders(
  req: Request,
  allowedOrigins: readonly string[],
): Record<string, string> {
  const origin = (req.headers.get("Origin") ?? "").trim().replace(/\/+$/, "");
  const headers: Record<string, string> = {
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
  if (origin && allowedOrigins.includes(origin)) {
    headers["Access-Control-Allow-Origin"] = origin;
  }
  return headers;
}

export function isOriginAllowed(req: Request, allowedOrigins: readonly string[]): boolean {
  const origin = (req.headers.get("Origin") ?? "").trim().replace(/\/+$/, "");
  if (!origin) return true; // Non-browser server/CLI request with no Origin header.
  return allowedOrigins.includes(origin);
}

export type KeyValidationError = { code: "forbidden_field" | "unexpected_field"; message: string };

export function validateStrictObjectKeys(
  body: Record<string, unknown>,
  allowedKeys: ReadonlySet<string>,
  extraForbiddenKeys: ReadonlySet<string> = new Set(),
): KeyValidationError | null {
  for (const key of Object.keys(body)) {
    if (extraForbiddenKeys.has(key) || (FORBIDDEN_STORAGE_FIELDS.has(key) && !allowedKeys.has(key))) {
      return { code: "forbidden_field", message: `Field '${key}' cannot be supplied by clients.` };
    }
    if (!allowedKeys.has(key)) {
      return { code: "unexpected_field", message: `Field '${key}' is not accepted for this action.` };
    }
  }
  return null;
}

/**
 * Strips presigned query parameters, AWS SigV4 signatures, bearer tokens, and
 * storage endpoint URLs from error strings and telemetry payloads (V-08).
 */
export function redactSensitiveUrls(input: string): string {
  if (!input) return "";
  return input
    // Redact Bearer / Basic auth headers and JWT-like tokens.
    .replace(/\b(Bearer|Basic)\s+[A-Za-z0-9\-._~+/=]+/gi, "$1 [REDACTED]")
    .replace(/\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/g, "[REDACTED_JWT]")
    // Redact full URLs containing R2/S3/signed parameters.
    .replace(
      /https?:\/\/[^\s"'<>)]*(?:r2\.cloudflarestorage\.com|amazonaws\.com|X-Amz-|response-content-|storage\/v1\/object)[^\s"'<>)]*/gi,
      "[REDACTED_STORAGE_URL]",
    )
    // Redact any remaining URL query string parameters that may hold tokens/sigs.
    .replace(/(https?:\/\/[^\s"'<>?)]+)\?[^\s"'<>)]*/gi, "$1?[REDACTED]")
    // Redact standalone SigV4 or token assignments.
    .replace(
      /\b(X-Amz-(?:Signature|Credential|Security-Token|Date)|access_token|refresh_token|token|apikey|api_key|sig|signature)=[^&\s"'<>]+/gi,
      "$1=[REDACTED]",
    );
}
