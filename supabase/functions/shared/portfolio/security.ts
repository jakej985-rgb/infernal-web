// Pure security helpers for external portfolio providers.
// Zero implicit Deno.env reads so every control is unit-testable.

import {
  MAX_PORTFOLIO_UPLOAD_BYTES,
  PortfolioAdapterError,
} from "./types.ts";
import type { PortfolioAssetType, PortfolioImageContentType } from "./types.ts";

const SAFE_BUCKET_REGEX = /^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$/;
const SAFE_REGION_REGEX = /^[a-z0-9-]{2,32}$/i;
const SAFE_PREFIX_REGEX = /^[A-Za-z0-9][A-Za-z0-9/_-]{0,127}$/;

const BLOCKED_HOSTNAMES = new Set([
  "localhost",
  "metadata.google.internal",
  "metadata.goog",
  "instance-data",
]);

function isBlockedIpv4(host: string): boolean {
  const m = host.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/);
  if (!m) return false;
  const octets = m.slice(1).map((n) => Number(n));
  if (octets.some((n) => n < 0 || n > 255)) return true;
  const [a, b] = octets;
  if (a === 0 || a === 10 || a === 127) return true;
  if (a === 169 && b === 254) return true;
  if (a === 172 && b >= 16 && b <= 31) return true;
  if (a === 192 && b === 168) return true;
  if (a === 100 && b >= 64 && b <= 127) return true; // CGNAT
  if (a >= 224) return true; // multicast / reserved
  return false;
}

function isBlockedIpv6(host: string): boolean {
  const clean = host.replace(/^\[|\]$/g, "").toLowerCase();
  if (!clean.includes(":")) return false;
  if (clean === "::" || clean === "::1" || clean === "0:0:0:0:0:0:0:1") {
    return true;
  }
  if (clean.startsWith("fe8") || clean.startsWith("fe9") ||
    clean.startsWith("fea") || clean.startsWith("feb")) {
    return true; // link-local fe80::/10
  }
  if (clean.startsWith("fc") || clean.startsWith("fd")) {
    return true; // unique local fc00::/7
  }
  if (clean.startsWith("::ffff:")) {
    return isBlockedIpv4(clean.slice("::ffff:".length));
  }
  return false;
}

/**
 * Validates a shop-supplied S3-compatible / BYO R2 endpoint URL against SSRF.
 * Enforces HTTPS, no embedded credentials, no query/hash, and blocks private,
 * loopback, link-local, CGNAT, and cloud-metadata hosts.
 */
export function validateExternalS3Endpoint(raw: unknown): string {
  if (typeof raw !== "string") {
    throw new PortfolioAdapterError("S3 endpoint URL is required.", 400, "invalid_endpoint");
  }
  const trimmed = raw.trim().replace(/\/+$/, "");
  if (!trimmed || trimmed.length > 512) {
    throw new PortfolioAdapterError("S3 endpoint URL is invalid.", 400, "invalid_endpoint");
  }
  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    throw new PortfolioAdapterError("S3 endpoint must be a valid URL.", 400, "invalid_endpoint");
  }
  if (parsed.protocol !== "https:") {
    throw new PortfolioAdapterError("S3 endpoint must use https://.", 400, "invalid_endpoint");
  }
  if (parsed.username || parsed.password) {
    throw new PortfolioAdapterError(
      "S3 endpoint must not include embedded credentials.",
      400,
      "invalid_endpoint",
    );
  }
  if (parsed.search || parsed.hash) {
    throw new PortfolioAdapterError(
      "S3 endpoint must not include query strings or fragments.",
      400,
      "invalid_endpoint",
    );
  }
  const host = parsed.hostname.toLowerCase();
  if (
    !host ||
    BLOCKED_HOSTNAMES.has(host) ||
    host.endsWith(".localhost") ||
    host.endsWith(".local") ||
    host.endsWith(".internal") ||
    isBlockedIpv4(host) ||
    isBlockedIpv6(host)
  ) {
    throw new PortfolioAdapterError(
      "S3 endpoint host is not permitted.",
      400,
      "invalid_endpoint",
    );
  }
  return parsed.origin + (parsed.pathname === "/" ? "" : parsed.pathname.replace(/\/+$/, ""));
}

export function validateS3BucketName(raw: unknown): string {
  const value = typeof raw === "string" ? raw.trim() : "";
  if (!SAFE_BUCKET_REGEX.test(value) || value.includes("..") || isBlockedIpv4(value)) {
    throw new PortfolioAdapterError("Bucket name is invalid.", 400, "invalid_bucket");
  }
  return value;
}

export function validateS3Region(raw: unknown): string {
  const value = typeof raw === "string" && raw.trim() ? raw.trim() : "auto";
  if (!SAFE_REGION_REGEX.test(value)) {
    throw new PortfolioAdapterError("Region is invalid.", 400, "invalid_region");
  }
  return value;
}

export function validateS3Prefix(raw: unknown): string {
  if (raw === undefined || raw === null) return "";
  if (typeof raw !== "string") {
    throw new PortfolioAdapterError("Folder prefix is invalid.", 400, "invalid_prefix");
  }
  const value = raw.trim().replace(/^\/+|\/+$/g, "");
  if (!value) return "";
  if (value.includes("..") || value.includes("\\") || !SAFE_PREFIX_REGEX.test(value)) {
    throw new PortfolioAdapterError("Folder prefix contains invalid characters.", 400, "invalid_prefix");
  }
  return value;
}

export function sanitizePortfolioFilename(raw: unknown, fallbackExt = "webp"): string {
  const base = typeof raw === "string" ? raw.trim() : "";
  const cleaned = base
    .replace(/[^A-Za-z0-9._-]+/g, "_")
    .replace(/^_+|_+$/g, "")
    .slice(0, 120);
  if (!cleaned || cleaned === "." || cleaned === "..") {
    return `portfolio.${fallbackExt}`;
  }
  return cleaned;
}

/**
 * Sanitizes a human-readable folder/file label for Google Drive, OneDrive, and S3.
 * Preserves spaces and basic punctuation while removing path separators, reserved
 * drive characters, control characters, and traversal sequences.
 */
export function sanitizeDriveLabel(raw: unknown, fallback: string, maxLen = 60): string {
  const value = typeof raw === "string" ? raw : "";
  const cleaned = value
    .replace(/[\u0000-\u001f\u007f]/g, " ")
    .replace(/[\/\\:*?"<>|]/g, " ")
    .replace(/\.\.+/g, " ")
    .replace(/\s+/g, " ")
    .trim()
    .replace(/^[.\s_-]+|[.\s_-]+$/g, "")
    .slice(0, maxLen)
    .trim();
  return cleaned || fallback;
}

export function normalizePortfolioAssetType(raw: unknown): PortfolioAssetType | null {
  if (raw === undefined || raw === null || raw === "") return "portfolio";
  if (typeof raw !== "string") return null;
  const v = raw.trim().toLowerCase();
  if (v === "portfolio" || v === "stencil") return v;
  return null;
}

function shortId(raw: string): string {
  return raw.replace(/[^A-Za-z0-9]/g, "").slice(0, 8).toLowerCase() || "item";
}

function formatUploadDate(raw?: string): string {
  if (raw && /^\d{4}-\d{2}-\d{2}$/.test(raw)) return raw;
  return new Date().toISOString().slice(0, 10);
}

/**
 * Returns the readable subfolder path segments beneath a shop's portfolio root:
 *   - Client tagged: ["Clients", "<Client Name> - <shortClientId>", "Portfolio" | "Stencils"]
 *   - General:       ["General", "Portfolio" | "Stencils"]
 */
export function buildPortfolioFolderSegments(input: {
  clientId?: string | null;
  clientName?: string | null;
  assetType?: PortfolioAssetType;
}): string[] {
  const typeFolder = input.assetType === "stencil" ? "Stencils" : "Portfolio";
  const cid = typeof input.clientId === "string" ? input.clientId.trim() : "";
  if (cid) {
    const label = sanitizeDriveLabel(input.clientName, "Client");
    return ["Clients", `${label} - ${shortId(cid)}`, typeFolder];
  }
  return ["General", typeFolder];
}

/**
 * Returns a readable collision-free filename:
 *   - Client tagged: "<Client Name> - YYYY-MM-DD_<shortItemId>.<ext>"
 *   - General:       "<Title> - YYYY-MM-DD_<shortItemId>.<ext>" (or "YYYY-MM-DD_<shortItemId>.<ext>")
 */
export function buildPortfolioFileName(input: {
  id: string;
  clientId?: string | null;
  clientName?: string | null;
  title?: string | null;
  uploadDate?: string;
  ext: string;
}): string {
  const dateStr = formatUploadDate(input.uploadDate);
  const sid = shortId(input.id);
  const cid = typeof input.clientId === "string" ? input.clientId.trim() : "";
  if (cid) {
    const label = sanitizeDriveLabel(input.clientName, "Client");
    return `${label} - ${dateStr}_${sid}.${input.ext}`;
  }
  const titleLabel = sanitizeDriveLabel(input.title, "");
  if (titleLabel) {
    return `${titleLabel} - ${dateStr}_${sid}.${input.ext}`;
  }
  return `${dateStr}_${sid}.${input.ext}`;
}

export function extensionForContentType(contentType: PortfolioImageContentType): string {
  switch (contentType) {
    case "image/webp":
      return "webp";
    case "image/png":
      return "png";
    case "image/jpeg":
      return "jpg";
  }
}

/**
 * Validates actual image magic bytes so arbitrary files (HTML, SVG, PDF, etc.)
 * can never be smuggled into an external portfolio folder as an image.
 */
export function detectPortfolioImageType(bytes: Uint8Array): PortfolioImageContentType | null {
  if (bytes.length < 12) return null;
  // JPEG: FF D8 FF
  if (bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) {
    return "image/jpeg";
  }
  // PNG: 89 50 4E 47 0D 0A 1A 0A
  if (
    bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47 &&
    bytes[4] === 0x0d && bytes[5] === 0x0a && bytes[6] === 0x1a && bytes[7] === 0x0a
  ) {
    return "image/png";
  }
  // WebP: RIFF....WEBP
  if (
    bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46 &&
    bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50
  ) {
    return "image/webp";
  }
  return null;
}

export function decodeBase64Image(raw: unknown): {
  bytes: Uint8Array;
  contentType: PortfolioImageContentType;
} {
  if (typeof raw !== "string" || !raw.trim()) {
    throw new PortfolioAdapterError("Image data is required.", 400, "invalid_image");
  }
  let normalized = raw.trim();
  const marker = ";base64,";
  const lower = normalized.toLowerCase();
  if (lower.startsWith("data:image/")) {
    const idx = lower.indexOf(marker);
    if (idx > 11 && idx < 64) {
      normalized = normalized.slice(idx + marker.length);
    }
  }
  // Quick upper bound check before decoding (base64 expands bytes by ~1.34x).
  if (normalized.length > Math.ceil(MAX_PORTFOLIO_UPLOAD_BYTES * 1.34) + 64) {
    throw new PortfolioAdapterError(
      "Portfolio image exceeds the 8 MB limit.",
      413,
      "file_too_large",
    );
  }
  let binary: string;
  try {
    binary = atob(normalized);
  } catch {
    throw new PortfolioAdapterError("Image payload is not valid base64.", 400, "invalid_image");
  }
  if (binary.length === 0 || binary.length > MAX_PORTFOLIO_UPLOAD_BYTES) {
    throw new PortfolioAdapterError(
      "Portfolio image must be between 1 byte and 8 MB.",
      413,
      "file_too_large",
    );
  }
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  const contentType = detectPortfolioImageType(bytes);
  if (!contentType) {
    throw new PortfolioAdapterError(
      "Only valid JPEG, PNG, or WebP images are supported.",
      400,
      "unsupported_image_type",
    );
  }
  return { bytes, contentType };
}

export function encodeBase64(bytes: Uint8Array): string {
  let binary = "";
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    binary += String.fromCharCode(...bytes.subarray(i, i + chunk));
  }
  return btoa(binary);
}
