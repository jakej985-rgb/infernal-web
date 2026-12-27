// Structural file header/tail validators and safe Content-Disposition helpers.
//
// NOTE (D9): Structural header/tail validation prevents MIME confusion and
// simple preamble/trailing polyglots. It is NOT equivalent to antivirus or
// malware scanning.

const asciiSlice = (bytes: Uint8Array, start: number, len: number): string =>
  String.fromCharCode(...bytes.slice(start, start + len));

export function isWebpBytes(bytes: Uint8Array | null | undefined): boolean {
  if (!bytes || bytes.length < 12) return false;
  return asciiSlice(bytes, 0, 4) === "RIFF" && asciiSlice(bytes, 8, 4) === "WEBP";
}

export function isValidWebpObject(
  prefix: Uint8Array | null | undefined,
  totalSizeBytes: number,
): boolean {
  if (!prefix || prefix.length < 16 || !isWebpBytes(prefix)) return false;
  if (!Number.isFinite(totalSizeBytes) || totalSizeBytes < 20) return false;
  const riffSize =
    (prefix[4] | (prefix[5] << 8) | (prefix[6] << 16) | (prefix[7] << 24)) >>> 0;
  if (riffSize + 8 !== totalSizeBytes) return false;
  const chunk = asciiSlice(prefix, 12, 4);
  return chunk === "VP8 " || chunk === "VP8L" || chunk === "VP8X";
}

export function isValidJpegHeader(prefix: Uint8Array | null | undefined): boolean {
  if (!prefix || prefix.length < 4) return false;
  if (prefix[0] !== 0xff || prefix[1] !== 0xd8 || prefix[2] !== 0xff) return false;
  const marker = prefix[3];
  return (marker >= 0xe0 && marker <= 0xef) ||
    (marker >= 0xc0 && marker <= 0xcf) ||
    marker === 0xdb ||
    marker === 0xdd ||
    marker === 0xfe;
}

/** Rejects trailing non-zero payloads after EOI (FF D9) to block JPEG polyglots. */
export function isValidJpegTail(tail: Uint8Array | null | undefined): boolean {
  if (!tail || tail.length < 2) return false;
  let end = tail.length - 1;
  while (end >= 1 && tail[end] === 0x00) end--;
  return end >= 1 && tail[end - 1] === 0xff && tail[end] === 0xd9;
}

const PNG_SIG = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
const PNG_IEND = [0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82];

export function isValidPngHeader(prefix: Uint8Array | null | undefined): boolean {
  if (!prefix || prefix.length < 26) return false;
  for (let i = 0; i < PNG_SIG.length; i++) {
    if (prefix[i] !== PNG_SIG[i]) return false;
  }
  const ihdrLen =
    ((prefix[8] << 24) | (prefix[9] << 16) | (prefix[10] << 8) | prefix[11]) >>> 0;
  if (ihdrLen !== 13 || asciiSlice(prefix, 12, 4) !== "IHDR") return false;
  const width =
    ((prefix[16] << 24) | (prefix[17] << 16) | (prefix[18] << 8) | prefix[19]) >>> 0;
  const height =
    ((prefix[20] << 24) | (prefix[21] << 16) | (prefix[22] << 8) | prefix[23]) >>> 0;
  if (width < 1 || width > 20000 || height < 1 || height > 20000) return false;
  const bitDepth = prefix[24];
  const colorType = prefix[25];
  const validBitDepths = new Set([1, 2, 4, 8, 16]);
  const validColorTypes = new Set([0, 2, 3, 4, 6]);
  return validBitDepths.has(bitDepth) && validColorTypes.has(colorType);
}

/** Requires exact 12-byte IEND chunk at end of file (rejects trailing polyglots). */
export function isValidPngTail(tail: Uint8Array | null | undefined): boolean {
  if (!tail || tail.length < PNG_IEND.length) return false;
  const start = tail.length - PNG_IEND.length;
  for (let i = 0; i < PNG_IEND.length; i++) {
    if (tail[start + i] !== PNG_IEND[i]) return false;
  }
  return true;
}

export function isValidPdfHeader(prefix: Uint8Array | null | undefined): boolean {
  if (!prefix || prefix.length < 8) return false;
  const head = asciiSlice(prefix, 0, 8);
  return /^%PDF-[12]\.[0-7]/.test(head);
}

export function isValidPdfTail(tail: Uint8Array | null | undefined): boolean {
  if (!tail || tail.length < 5) return false;
  const text = new TextDecoder("latin1").decode(tail);
  return /%%EOF[\r\n\s\x00]*$/.test(text);
}

export function validateObjectHeaderAndTail(
  contentType: string,
  totalSizeBytes: number,
  prefix: Uint8Array | null | undefined,
  tail: Uint8Array | null | undefined,
): boolean {
  const mime = contentType.split(";")[0].trim().toLowerCase();
  switch (mime) {
    case "image/webp":
      return isValidWebpObject(prefix, totalSizeBytes);
    case "image/jpeg":
      return totalSizeBytes >= 16 && isValidJpegHeader(prefix) && isValidJpegTail(tail);
    case "image/png":
      return totalSizeBytes >= 45 && isValidPngHeader(prefix) && isValidPngTail(tail);
    case "application/pdf":
      return totalSizeBytes >= 32 && isValidPdfHeader(prefix) && isValidPdfTail(tail);
    default:
      return false;
  }
}

export function extensionForMime(contentType: string): string {
  switch (contentType.split(";")[0].trim().toLowerCase()) {
    case "image/webp":
      return "webp";
    case "image/jpeg":
      return "jpg";
    case "image/png":
      return "png";
    case "application/pdf":
      return "pdf";
    default:
      return "bin";
  }
}

/** Removes path components, control characters, and traversal sequences. */
export function sanitizeFilename(value: unknown, fallback = "file"): string {
  if (typeof value !== "string") return fallback;
  const base = value.split(/[\\/]/).pop() ?? "";
  const cleaned = base
    .replace(/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/g, "")
    .replace(/\.\./g, "")
    .trim()
    .slice(0, 200);
  return cleaned || fallback;
}

/**
 * Builds a header-injection-safe Content-Disposition attachment header.
 * When opaqueBasename is provided (e.g. for ID scans), user filename is ignored.
 */
export function buildSafeContentDisposition(
  rawFilename: string,
  contentType: string,
  opaqueBasename?: string,
): string {
  const ext = extensionForMime(contentType);
  if (opaqueBasename) {
    const safeBase = opaqueBasename.replace(/[^A-Za-z0-9._-]/g, "");
    const finalName = `${safeBase || "file"}.${ext}`;
    return `attachment; filename="${finalName}"`;
  }
  const cleaned = sanitizeFilename(rawFilename, `document.${ext}`);
  const ascii = cleaned
    .replace(/[^\x20-\x7e]/g, "_")
    .replace(/["\\;\r\n]/g, "_")
    .slice(0, 120) || `document.${ext}`;
  const encoded = encodeURIComponent(cleaned)
    .replace(/['()]/g, (c) => "%" + c.charCodeAt(0).toString(16).toUpperCase())
    .replace(/\*/g, "%2A");
  return `attachment; filename="${ascii}"; filename*=UTF-8''${encoded}`;
}
