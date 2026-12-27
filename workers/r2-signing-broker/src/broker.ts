// Local prototype of a Cloudflare Worker R2 capability-URL broker (Stage 5 / V-12).
//
// Preferred architecture: Worker-proxied capability URLs backed by native
// R2Bucket bindings (BUCKET_MEDIA, BUCKET_DOCS, BUCKET_ID_SCANS).
//   * Eliminates static R2 S3 API keys from Supabase Edge Function Deno.env
//     AND from the Worker itself!
//   * Control plane (/v1/storage): authenticated per-service HMAC requests from
//     Supabase Edge Functions with linearizable Durable Object replay rejection
//     and mandatory rate limiting.
//   * Data plane (/v1/cap/put, /v1/cap/get): short-lived HMAC capability URLs
//     (single-use jti on PUT, bounded streaming byte-length enforcement, strict
//     CORS allowlist, nosniff + no-store + attachment headers).
//
// Local prototype only — NOT deployed, zero live credentials provisioned.

export const STORAGE_CLASSES = [
  "portfolio",
  "private_media",
  "private_document",
  "id_scan",
] as const;

export type StorageClass = (typeof STORAGE_CLASSES)[number];

export const BROKER_OPERATIONS = [
  "presign_put",
  "presign_get",
  "head",
  "read_range",
  "copy",
  "delete",
  "list_prefix",
] as const;

export type BrokerOperation = (typeof BROKER_OPERATIONS)[number];

export type CallerServiceConfig = {
  service: string;
  keyId: string;
  secret: string;
  allowedStorageClasses: StorageClass[];
  allowedOperations: BrokerOperation[];
};

export type BrokerRequestBody = {
  operation: BrokerOperation;
  storageClass: StorageClass;
  organizationId: string;
  objectKey?: string;
  sourceKey?: string;
  destinationKey?: string;
  prefix?: string;
  contentType?: string;
  contentLengthBytes?: number;
  ttlSeconds?: number;
  ifMatchEtag?: string;
  ifNoneMatchStar?: boolean;
  cacheControl?: string;
  contentDisposition?: string;
  startByte?: number;
  endByte?: number;
  responseContentDisposition?: string;
  responseCacheControl?: string;
};

/**
 * Typed conditional-operation failure preserving distinct read vs copy error
 * identities so controlHandler maps expected conflicts to HTTP 409 (never 502).
 */
export class BrokerPreconditionError extends Error {
  readonly status = 409;
  readonly code: "read_precondition_failed" | "copy_precondition_failed";

  constructor(code: "read_precondition_failed" | "copy_precondition_failed") {
    super(code);
    this.name = "BrokerPreconditionError";
    this.code = code;
  }
}

export class BrokerListError extends Error {
  readonly status = 502;
  readonly code: "storage_list_incomplete" | "storage_error";

  constructor(code: "storage_list_incomplete" | "storage_error", message: string) {
    super(message);
    this.name = "BrokerListError";
    this.code = code;
  }
}

export type SignedUrlResult = {
  url: string;
  expiresAt: string;
};

export type BrokerObjectHead = {
  contentLength: number;
  contentType: string;
  etag: string;
  lastModified: string | null;
};

export interface BrokerStorageAdapter {
  presignPut(input: {
    storageClass: StorageClass;
    organizationId: string;
    objectKey: string;
    contentType: string;
    contentLengthBytes: number;
    ttlSeconds: number;
    now: Date;
  }): Promise<SignedUrlResult>;
  presignGet(input: {
    storageClass: StorageClass;
    organizationId: string;
    objectKey: string;
    ttlSeconds: number;
    now: Date;
    responseContentType?: string;
    responseContentDisposition?: string;
    responseCacheControl?: string;
  }): Promise<SignedUrlResult>;
  head(storageClass: StorageClass, objectKey: string): Promise<BrokerObjectHead | null>;
  readRange(
    storageClass: StorageClass,
    objectKey: string,
    startByte: number,
    endByte: number,
    ifMatchEtag?: string,
  ): Promise<Uint8Array | null>;
  copy(input: {
    storageClass: StorageClass;
    sourceKey: string;
    destinationKey: string;
    contentType: string;
    ifMatchEtag?: string;
    ifNoneMatchStar?: boolean;
    cacheControl?: string;
    contentDisposition?: string;
  }): Promise<void>;
  delete(storageClass: StorageClass, objectKey: string): Promise<void>;
  listPrefix(
    storageClass: StorageClass,
    prefix: string,
  ): Promise<Array<{ key: string; size: number; lastModified: string | null }>>;
}

/** Minimal Cloudflare native R2Bucket binding contract (no external types required). */
export interface R2ObjectMetaLike {
  key: string;
  size: number;
  etag: string;
  uploaded?: Date | null;
  httpMetadata?: { contentType?: string; contentDisposition?: string; cacheControl?: string };
}

export interface R2ObjectLike extends R2ObjectMetaLike {
  arrayBuffer(): Promise<ArrayBuffer>;
  body: ReadableStream<Uint8Array>;
}

export interface R2BucketLike {
  head(key: string): Promise<R2ObjectMetaLike | null>;
  // On Cloudflare Workers, failed `onlyIf` conditions return R2Object (meta only, no body).
  get(
    key: string,
    options?: {
      range?: { offset: number; length: number };
      onlyIf?: { etagMatches?: string };
    },
  ): Promise<R2ObjectLike | R2ObjectMetaLike | null>;
  put(
    key: string,
    value: Uint8Array | ArrayBuffer | ReadableStream<Uint8Array>,
    options?: {
      httpMetadata?: { contentType?: string; contentDisposition?: string; cacheControl?: string };
      onlyIf?: { etagDoesNotMatch?: string };
    },
  ): Promise<unknown>;
  delete(key: string): Promise<void>;
  list(options: { prefix: string; limit?: number; cursor?: string }): Promise<{
    objects: Array<{ key: string; size: number; uploaded?: Date | null }>;
    truncated?: boolean;
    cursor?: string;
  }>;
}

export interface NonceStore {
  /** Atomically returns true if nonce was unused and is now recorded for ttlSeconds. */
  consume(keyId: string, nonce: string, ttlSeconds: number, nowMs: number): Promise<boolean>;
}

export interface RateLimiter {
  allow(bucket: string, limit: number, windowMs: number, nowMs: number): Promise<boolean>;
}

export type BrokerAuditPhase = "prepared" | "completed" | "failed" | "denied";

export type BrokerAuditEvent = {
  eventId?: string;
  requestId: string;
  timestamp: string;
  callerService: string;
  organizationId: string;
  storageClass: string;
  operation: string;
  phase?: BrokerAuditPhase;
  status: number;
  code: string;
  // Intentionally omits objectKey (for privacy), signed URLs, capability tokens, and credentials.
};

export type AuditFailureNotice = {
  requestId: string;
  eventId?: string;
  phase: BrokerAuditPhase;
  operation: string;
  storageClass: string;
  organizationId: string;
  reason: "missing_sink" | "returned_false" | "threw";
};

export type BrokerDeps = {
  keys: CallerServiceConfig[];
  storage: BrokerStorageAdapter;
  nonces: NonceStore;
  rateLimiter: RateLimiter;
  logAudit?: (event: BrokerAuditEvent) => void | boolean | Promise<void | boolean>;
  /** Strictly non-secret observability hook invoked when an audit write fails. */
  onAuditFailure?: (notice: AuditFailureNotice) => void;
  now?: () => Date;
  randomId?: () => string;
  maxSkewSeconds?: number;
  rateLimitPerMinute?: number;
  /** Disabled by default to match private-documents Edge Function PDF policy. */
  allowPrivateDocPdf?: boolean;
};

export type CapabilityTokenPayload = {
  op: "put" | "get";
  storageClass: StorageClass;
  organizationId: string;
  objectKey: string;
  contentType: string;
  contentLengthBytes?: number;
  exp: number;
  jti: string;
  responseContentDisposition?: string;
  responseCacheControl?: string;
};

const SAFE_ORG_ID = /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/;
const SAFE_NONCE = /^[A-Za-z0-9_-]{16,128}$/;
const SAFE_TIMESTAMP = /^\d{10}$/;
const SAFE_UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const SAFE_FILENAME_CHARS = /^[A-Za-z0-9._ -]{1,120}$/;
const MAX_CONTROL_BODY_BYTES = 16_384;
const MAX_RANGE_BYTES = 65_536;
const MAX_LIST_PAGES = 100;
const MAX_LIST_RESULTS = 50_000;
const SAFE_LIST_CURSOR = /^[A-Za-z0-9._+/=-]{1,2048}$/;
const SAFE_CACHE_CONTROL = /^[A-Za-z0-9,= _-]{1,128}$/;
const SAFE_COPY_DISPOSITION = /^attachment(?:;\s*filename="([A-Za-z0-9._ -]{1,120})")?$/i;
const DEFAULT_MAX_SKEW_SECONDS = 60;
const DEFAULT_RATE_LIMIT_PER_MINUTE = 120;

export const MAX_TTL_BY_CLASS: Record<StorageClass, { put: number; get: number }> = {
  portfolio: { put: 300, get: 300 },
  private_media: { put: 300, get: 300 },
  private_document: { put: 300, get: 120 },
  id_scan: { put: 180, get: 60 },
};

export const MAX_BYTES_BY_CLASS: Record<StorageClass, number> = {
  portfolio: 15 * 1024 * 1024,
  private_media: 15 * 1024 * 1024,
  private_document: 20 * 1024 * 1024,
  id_scan: 10 * 1024 * 1024,
};

export const ALLOWED_MIMES_BY_CLASS: Record<StorageClass, ReadonlySet<string>> = {
  portfolio: new Set(["image/webp"]),
  private_media: new Set(["image/webp"]),
  // PDF disabled by default to match private-documents Edge Function policy.
  private_document: new Set(["image/jpeg", "image/png", "image/webp"]),
  id_scan: new Set(["image/jpeg", "image/png", "image/webp"]),
};

export function allowedMimesForClass(
  storageClass: StorageClass,
  allowPrivateDocPdf = false,
): ReadonlySet<string> {
  if (storageClass === "private_document" && allowPrivateDocPdf) {
    return new Set(["image/jpeg", "image/png", "image/webp", "application/pdf"]);
  }
  return ALLOWED_MIMES_BY_CLASS[storageClass];
}

const RESPONSE_HEADERS = {
  "Content-Type": "application/json",
  "Cache-Control": "no-store, no-cache, must-revalidate",
  "Pragma": "no-cache",
  "X-Content-Type-Options": "nosniff",
  "Referrer-Policy": "no-referrer",
};

const encoder = new TextEncoder();
const decoder = new TextDecoder();

function toHex(bytes: Uint8Array): string {
  return [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function base64UrlEncode(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function base64UrlDecode(input: string): Uint8Array | null {
  if (!/^[A-Za-z0-9_-]+$/.test(input)) return null;
  try {
    const padded = input.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - (input.length % 4)) % 4);
    const binary = atob(padded);
    const out = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
    return out;
  } catch {
    return null;
  }
}

export async function sha256HexBytes(bytes: Uint8Array): Promise<string> {
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  const digest = await crypto.subtle.digest("SHA-256", copy);
  return toHex(new Uint8Array(digest));
}

export async function sha256Hex(input: string): Promise<string> {
  return await sha256HexBytes(encoder.encode(input));
}

export async function hmacSha256Hex(secret: string, message: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw",
    encoder.encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", key, encoder.encode(message));
  return toHex(new Uint8Array(sig));
}

export function timingSafeEqualHex(a: string, b: string): boolean {
  if (a.length !== b.length || a.length === 0) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

export function validateCallerServiceConfigs(raw: unknown): CallerServiceConfig[] | null {
  if (!Array.isArray(raw) || raw.length === 0) return null;
  const seenIds = new Set<string>();
  const out: CallerServiceConfig[] = [];
  for (const item of raw) {
    if (!item || typeof item !== "object" || Array.isArray(item)) return null;
    const cfg = item as Record<string, unknown>;
    if (
      typeof cfg.service !== "string" || !cfg.service.trim() ||
      typeof cfg.keyId !== "string" || !/^[A-Za-z0-9._-]{4,64}$/.test(cfg.keyId) ||
      typeof cfg.secret !== "string" || cfg.secret.length < 32 ||
      !Array.isArray(cfg.allowedStorageClasses) || cfg.allowedStorageClasses.length === 0 ||
      !Array.isArray(cfg.allowedOperations) || cfg.allowedOperations.length === 0
    ) {
      return null;
    }
    if (seenIds.has(cfg.keyId)) return null;
    seenIds.add(cfg.keyId);
    const classes = cfg.allowedStorageClasses as string[];
    const ops = cfg.allowedOperations as string[];
    if (classes.some((c) => !(STORAGE_CLASSES as readonly string[]).includes(c))) return null;
    if (ops.some((o) => !(BROKER_OPERATIONS as readonly string[]).includes(o))) return null;
    const service = cfg.service.trim();
    if (service === "media-reconciler") {
      if (classes.some((c) => c !== "portfolio" && c !== "private_media")) return null;
      if (ops.length !== 1 || ops[0] !== "list_prefix") return null;
    }
    out.push({
      service,
      keyId: cfg.keyId,
      secret: cfg.secret,
      allowedStorageClasses: classes as StorageClass[],
      allowedOperations: ops as BrokerOperation[],
    });
  }
  return out;
}

export function canonicalBrokerString(input: {
  method: string;
  path: string;
  timestamp: string;
  nonce: string;
  keyId: string;
  bodySha256: string;
}): string {
  return [
    input.method.toUpperCase(),
    input.path,
    input.timestamp,
    input.nonce,
    input.keyId,
    input.bodySha256,
  ].join("\n");
}

function isSafeObjectKeySyntax(key: string): boolean {
  if (!key || key.length > 512) return false;
  if (key.startsWith("/") || key.endsWith("/")) return false;
  if (key.includes("..") || key.includes("//") || key.includes("\\")) return false;
  if (key.includes("%")) return false;
  if (/[\x00-\x1f\x7f\s]/.test(key)) return false;
  return true;
}

function isStagingKey(storageClass: StorageClass, orgId: string, key: string): boolean {
  if (!isSafeObjectKeySyntax(key)) return false;
  if (storageClass === "portfolio" || storageClass === "private_media") {
    return key.startsWith(`shops/${orgId}/.staging/`);
  }
  const prefix = `staging/${orgId}/`;
  if (!key.startsWith(prefix)) return false;
  const suffix = key.slice(prefix.length);
  return SAFE_UUID.test(suffix);
}

function isFinalKey(storageClass: StorageClass, orgId: string, key: string): boolean {
  if (!isSafeObjectKeySyntax(key)) return false;
  switch (storageClass) {
    case "portfolio":
    case "private_media":
      return key.startsWith(`shops/${orgId}/`) && !key.startsWith(`shops/${orgId}/.staging/`);
    case "private_document": {
      const prefix = `docs/${orgId}/`;
      return key.startsWith(prefix) && SAFE_UUID.test(key.slice(prefix.length));
    }
    case "id_scan": {
      const prefix = `o/${orgId}/`;
      return key.startsWith(prefix) && SAFE_UUID.test(key.slice(prefix.length));
    }
  }
}

function isOrgScopedKey(storageClass: StorageClass, orgId: string, key: string): boolean {
  return isStagingKey(storageClass, orgId, key) || isFinalKey(storageClass, orgId, key);
}

function isAllowedListPrefix(storageClass: StorageClass, orgId: string, prefix: string): boolean {
  if (!prefix || prefix.includes("..") || prefix.includes("\\") || prefix.includes("%")) return false;
  if (/[\x00-\x1f\x7f\s]/.test(prefix)) return false;
  switch (storageClass) {
    case "portfolio":
    case "private_media":
      return prefix.startsWith(`shops/${orgId}/`);
    case "private_document":
      return prefix.startsWith(`docs/${orgId}/`) || prefix.startsWith(`staging/${orgId}/`);
    case "id_scan":
      return prefix.startsWith(`o/${orgId}/`) || prefix.startsWith(`staging/${orgId}/`);
  }
}

function sanitizeContentDisposition(raw: string | undefined): string {
  if (!raw) return "attachment";
  const cleaned = raw.replace(/[\r\n\0]/g, "").trim();
  if (cleaned === "attachment") return "attachment";
  const match = /^attachment;\s*filename="([^"]+)"$/i.exec(cleaned);
  if (match && SAFE_FILENAME_CHARS.test(match[1])) {
    return `attachment; filename="${match[1]}"`;
  }
  return "attachment";
}

function sanitizeCacheControl(raw: string | undefined, storageClass: StorageClass): string {
  if (storageClass === "id_scan" || storageClass === "private_document") {
    return "no-store, private, max-age=0";
  }
  if (!raw || /[\r\n\0]/.test(raw)) return "private, no-store";
  return raw.trim().slice(0, 80);
}

function validateCopyCacheControl(
  raw: unknown,
  storageClass: StorageClass,
): { ok: true; value?: string } | { ok: false } {
  if (raw === undefined) return { ok: true, value: undefined };
  if (typeof raw !== "string") return { ok: false };
  const trimmed = raw.trim();
  if (!trimmed || /[\r\n\0]/.test(trimmed) || !SAFE_CACHE_CONTROL.test(trimmed)) return { ok: false };
  if (
    (storageClass === "id_scan" || storageClass === "private_document") &&
    /\b(public|s-maxage|immutable)\b/i.test(trimmed)
  ) {
    return { ok: false };
  }
  if (storageClass === "id_scan" || storageClass === "private_document") {
    const maxAgeMatch = /\bmax-age=(\d+)\b/i.exec(trimmed);
    if (maxAgeMatch && parseInt(maxAgeMatch[1], 10) > 0) return { ok: false };
  }
  return { ok: true, value: trimmed };
}

function validateCopyContentDisposition(raw: unknown): { ok: true; value?: string } | { ok: false } {
  if (raw === undefined) return { ok: true, value: undefined };
  if (typeof raw !== "string") return { ok: false };
  const trimmed = raw.trim();
  if (!trimmed || trimmed.length > 160 || /[\r\n\0]/.test(trimmed)) return { ok: false };
  const match = SAFE_COPY_DISPOSITION.exec(trimmed);
  if (!match) return { ok: false };
  return { ok: true, value: match[1] ? `attachment; filename="${match[1]}"` : "attachment" };
}

function sanitizeMime(raw: unknown): string {
  if (typeof raw !== "string") return "";
  return raw.split(";")[0].trim().toLowerCase();
}

export class InMemoryNonceStore implements NonceStore {
  private readonly seen = new Map<string, number>();

  async consume(keyId: string, nonce: string, ttlSeconds: number, nowMs: number): Promise<boolean> {
    for (const [k, exp] of this.seen) {
      if (exp <= nowMs) this.seen.delete(k);
    }
    const id = `${keyId}:${nonce}`;
    if (this.seen.has(id)) return false;
    this.seen.set(id, nowMs + ttlSeconds * 1000);
    return true;
  }
}

export class InMemoryRateLimiter implements RateLimiter {
  private readonly buckets = new Map<string, { count: number; resetAt: number }>();

  async allow(bucket: string, limit: number, windowMs: number, nowMs: number): Promise<boolean> {
    const existing = this.buckets.get(bucket);
    if (!existing || existing.resetAt <= nowMs) {
      this.buckets.set(bucket, { count: 1, resetAt: nowMs + windowMs });
      return true;
    }
    if (existing.count >= limit) return false;
    existing.count += 1;
    return true;
  }
}

function bytesToBase64(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
  return btoa(binary);
}

async function readStreamWithLimit(
  body: ReadableStream<Uint8Array> | null,
  maxBytes: number,
): Promise<{ ok: true; bytes: Uint8Array } | { ok: false; reason: "too_large" | "read_error" }> {
  if (!body) return { ok: true, bytes: new Uint8Array(0) };
  const reader = body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      if (!value) continue;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel().catch(() => {});
        return { ok: false, reason: "too_large" };
      }
      chunks.push(value);
    }
  } catch {
    return { ok: false, reason: "read_error" };
  }
  const merged = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    merged.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return { ok: true, bytes: merged };
}

export function createExactLengthStream(expectedLength: number): TransformStream<Uint8Array, Uint8Array> {
  let seen = 0;
  return new TransformStream<Uint8Array, Uint8Array>({
    transform(chunk, controller) {
      seen += chunk.byteLength;
      if (seen > expectedLength) {
        controller.error(new RangeError("length_exceeded"));
        return;
      }
      controller.enqueue(chunk);
    },
    flush(controller) {
      if (seen !== expectedLength) {
        controller.error(new RangeError("length_short"));
      }
    },
  });
}

function defaultFixedLengthStream(expectedLength: number): TransformStream<Uint8Array, Uint8Array> {
  const maybeCtor = (globalThis as {
    FixedLengthStream?: new (length: number) => TransformStream<Uint8Array, Uint8Array>;
  }).FixedLengthStream;
  if (typeof maybeCtor === "function") {
    return new maybeCtor(expectedLength);
  }
  return createExactLengthStream(expectedLength);
}

/**
 * Signs a short-lived capability token for Worker-proxied PUT/GET over native
 * R2Bucket bindings (zero static S3 credentials required).
 */
export async function createCapabilityToken(
  payload: CapabilityTokenPayload,
  secret: string,
): Promise<string> {
  if (secret.trim().length < 32) {
    throw new Error("capability_secret_too_short");
  }
  const encodedPayload = base64UrlEncode(encoder.encode(JSON.stringify(payload)));
  const sigHex = await hmacSha256Hex(secret, `cap:v1:${encodedPayload}`);
  return `${encodedPayload}.${sigHex}`;
}

export async function verifyCapabilityToken(
  token: string,
  secret: string,
  nowMs: number,
  allowPrivateDocPdf = false,
): Promise<{ ok: true; payload: CapabilityTokenPayload } | { ok: false; status: 400 | 401; code: string }> {
  if (!token || token.length > 4096 || secret.trim().length < 32) {
    return { ok: false, status: 401, code: "invalid_capability_token" };
  }
  const parts = token.split(".");
  if (parts.length !== 2) {
    return { ok: false, status: 401, code: "invalid_capability_token" };
  }
  const [encodedPayload, sigHex] = parts;
  const expectedSig = await hmacSha256Hex(secret, `cap:v1:${encodedPayload}`);
  if (!timingSafeEqualHex(expectedSig, sigHex.toLowerCase())) {
    return { ok: false, status: 401, code: "invalid_capability_signature" };
  }
  const raw = base64UrlDecode(encodedPayload);
  if (!raw) return { ok: false, status: 401, code: "invalid_capability_token" };
  let parsed: Partial<CapabilityTokenPayload>;
  try {
    parsed = JSON.parse(decoder.decode(raw));
  } catch {
    return { ok: false, status: 401, code: "invalid_capability_token" };
  }
  if (
    (parsed.op !== "put" && parsed.op !== "get") ||
    !(STORAGE_CLASSES as readonly string[]).includes(String(parsed.storageClass)) ||
    typeof parsed.organizationId !== "string" || !SAFE_ORG_ID.test(parsed.organizationId) ||
    typeof parsed.objectKey !== "string" ||
    typeof parsed.jti !== "string" || !SAFE_NONCE.test(parsed.jti) ||
    typeof parsed.exp !== "number" || !Number.isInteger(parsed.exp)
  ) {
    return { ok: false, status: 401, code: "invalid_capability_token" };
  }
  if (parsed.exp <= Math.floor(nowMs / 1000)) {
    return { ok: false, status: 401, code: "capability_token_expired" };
  }
  const storageClass = parsed.storageClass as StorageClass;
  const mime = sanitizeMime(parsed.contentType);
  const allowedMimes = allowedMimesForClass(storageClass, allowPrivateDocPdf);
  if (parsed.op === "put") {
    if (!isStagingKey(storageClass, parsed.organizationId, parsed.objectKey)) {
      return { ok: false, status: 401, code: "invalid_capability_token" };
    }
    if (!allowedMimes.has(mime)) {
      return { ok: false, status: 401, code: "invalid_capability_token" };
    }
    if (
      typeof parsed.contentLengthBytes !== "number" ||
      !Number.isInteger(parsed.contentLengthBytes) ||
      parsed.contentLengthBytes < 1 ||
      parsed.contentLengthBytes > MAX_BYTES_BY_CLASS[storageClass]
    ) {
      return { ok: false, status: 401, code: "invalid_capability_token" };
    }
  } else {
    if (!isFinalKey(storageClass, parsed.organizationId, parsed.objectKey)) {
      return { ok: false, status: 401, code: "invalid_capability_token" };
    }
    if (mime && !allowedMimes.has(mime)) {
      return { ok: false, status: 401, code: "invalid_capability_token" };
    }
  }
  return {
    ok: true,
    payload: {
      op: parsed.op,
      storageClass,
      organizationId: parsed.organizationId,
      objectKey: parsed.objectKey,
      contentType: mime,
      contentLengthBytes: parsed.contentLengthBytes,
      exp: parsed.exp,
      jti: parsed.jti,
      responseContentDisposition: parsed.responseContentDisposition,
      responseCacheControl: parsed.responseCacheControl,
    },
  };
}

export function createBrokerHandler(deps: BrokerDeps) {
  const now = deps.now ?? (() => new Date());
  const randomId = deps.randomId ?? (() => crypto.randomUUID());
  const maxSkewSeconds = deps.maxSkewSeconds ?? DEFAULT_MAX_SKEW_SECONDS;
  const rateLimitPerMinute = deps.rateLimitPerMinute ?? DEFAULT_RATE_LIMIT_PER_MINUTE;
  const allowPrivateDocPdf = deps.allowPrivateDocPdf ?? false;
  const keyMap = new Map(deps.keys.map((k) => [k.keyId, k]));

  function notifyAuditFailure(
    event: BrokerAuditEvent,
    phase: BrokerAuditPhase,
    eventId: string | undefined,
    reason: AuditFailureNotice["reason"],
  ) {
    if (!deps.onAuditFailure) return;
    try {
      deps.onAuditFailure({
        requestId: event.requestId,
        eventId,
        phase,
        operation: event.operation,
        storageClass: event.storageClass,
        organizationId: event.organizationId,
        reason,
      });
    } catch {
      // Observer failures must never break request handling or leak details.
    }
  }

  async function emitAudit(event: BrokerAuditEvent, required: boolean): Promise<boolean> {
    const phase = event.phase ?? (event.status >= 400 ? "denied" : "completed");
    const eventId = event.eventId ?? `${event.requestId}:${phase}:${event.operation}`;
    if (!deps.logAudit) {
      if (required) notifyAuditFailure(event, phase, eventId, "missing_sink");
      return !required;
    }
    const enriched: BrokerAuditEvent = {
      ...event,
      phase,
      eventId,
    };
    try {
      const outcome = await deps.logAudit(enriched);
      if (outcome === false) {
        notifyAuditFailure(event, phase, eventId, "returned_false");
        return false;
      }
      return true;
    } catch {
      notifyAuditFailure(event, phase, eventId, "threw");
      return false;
    }
  }

  async function respond(
    status: number,
    payload: Record<string, unknown>,
    audit: Omit<BrokerAuditEvent, "status" | "code"> & { code: string; phase?: BrokerAuditPhase },
    auditRequired = false,
  ): Promise<Response> {
    const phase = audit.phase ?? (status >= 500 ? "failed" : status >= 400 ? "denied" : "completed");
    const logged = await emitAudit({ ...audit, phase, status }, auditRequired);
    if (!logged && auditRequired) {
      return new Response(
        JSON.stringify({
          error: "Required audit logging failed.",
          code: "audit_unavailable",
          requestId: audit.requestId,
        }),
        { status: 503, headers: RESPONSE_HEADERS },
      );
    }
    return new Response(JSON.stringify({ ...payload, requestId: audit.requestId }), {
      status,
      headers: RESPONSE_HEADERS,
    });
  }

  async function reject(
    status: number,
    code: string,
    message: string,
    auditBase: Omit<BrokerAuditEvent, "status" | "code">,
  ): Promise<Response> {
    const phase: BrokerAuditPhase = status >= 500 ? "failed" : "denied";
    return await respond(status, { error: message, code }, { ...auditBase, code, phase }, false);
  }

  function auditUnavailableResponse(requestId: string): Response {
    return new Response(
      JSON.stringify({ error: "Required audit logging failed.", code: "audit_unavailable", requestId }),
      { status: 503, headers: RESPONSE_HEADERS },
    );
  }

  async function handle(req: Request): Promise<Response> {
    const current = now();
    const nowMs = current.getTime();
    const requestId = randomId();
    const url = new URL(req.url);

    let auditBase: Omit<BrokerAuditEvent, "status" | "code"> = {
      requestId,
      timestamp: current.toISOString(),
      callerService: "unknown",
      organizationId: "unknown",
      storageClass: "unknown",
      operation: "unknown",
    };

    if (req.method !== "POST" || url.pathname !== "/v1/storage") {
      return await reject(404, "not_found", "Endpoint not found.", auditBase);
    }

    const keyId = (req.headers.get("x-broker-key-id") ?? "").trim();
    const timestamp = (req.headers.get("x-broker-timestamp") ?? "").trim();
    const nonce = (req.headers.get("x-broker-nonce") ?? "").trim();
    const signature = (req.headers.get("x-broker-signature") ?? "").trim().toLowerCase();

    if (!keyId || !timestamp || !nonce || !signature) {
      return await reject(401, "missing_auth_headers", "Broker authentication headers are required.", auditBase);
    }
    if (!SAFE_NONCE.test(nonce)) {
      return await reject(400, "invalid_nonce", "Invalid request nonce.", auditBase);
    }
    if (!SAFE_TIMESTAMP.test(timestamp)) {
      return await reject(401, "timestamp_skew", "Request timestamp format is invalid.", auditBase);
    }

    const tsSeconds = parseInt(timestamp, 10);
    if (Math.abs(Math.floor(nowMs / 1000) - tsSeconds) > maxSkewSeconds) {
      return await reject(401, "timestamp_skew", "Request timestamp is outside the allowed window.", auditBase);
    }

    const keyCfg = keyMap.get(keyId);
    if (!keyCfg) {
      return await reject(401, "unknown_key", "Broker key is not recognized.", auditBase);
    }
    auditBase = { ...auditBase, callerService: keyCfg.service };

    const declaredLen = req.headers.get("content-length");
    if (declaredLen !== null && (!/^\d+$/.test(declaredLen) || parseInt(declaredLen, 10) > MAX_CONTROL_BODY_BYTES)) {
      return await reject(413, "payload_too_large", "Broker request body is too large.", auditBase);
    }

    const bodyRead = await readStreamWithLimit(req.body, MAX_CONTROL_BODY_BYTES);
    if (!bodyRead.ok) {
      return await reject(
        bodyRead.reason === "too_large" ? 413 : 400,
        bodyRead.reason === "too_large" ? "payload_too_large" : "invalid_body",
        bodyRead.reason === "too_large" ? "Broker request body is too large." : "Could not read request body.",
        auditBase,
      );
    }
    // Hash exact raw request bytes before UTF-8 decoding so invalid sequences
    // cannot be rewritten into U+FFFD prior to HMAC verification.
    const bodySha256 = await sha256HexBytes(bodyRead.bytes);
    const expectedSig = await hmacSha256Hex(
      keyCfg.secret,
      canonicalBrokerString({
        method: req.method,
        path: url.pathname,
        timestamp,
        nonce,
        keyId,
        bodySha256,
      }),
    );

    if (!timingSafeEqualHex(expectedSig, signature)) {
      return await reject(401, "invalid_signature", "Broker signature verification failed.", auditBase);
    }

    const freshNonce = await deps.nonces.consume(keyId, nonce, maxSkewSeconds * 2, nowMs);
    if (!freshNonce) {
      return await reject(409, "replayed_nonce", "Request nonce has already been used.", auditBase);
    }

    const rawBody = decoder.decode(bodyRead.bytes);

    let body: BrokerRequestBody;
    try {
      const parsed = JSON.parse(rawBody);
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        return await reject(400, "invalid_json", "Body must be a JSON object.", auditBase);
      }
      body = parsed as BrokerRequestBody;
    } catch {
      return await reject(400, "invalid_json", "Body must be valid JSON.", auditBase);
    }

    const { operation, storageClass, organizationId } = body;
    auditBase = {
      ...auditBase,
      storageClass: typeof storageClass === "string" ? storageClass : "unknown",
      operation: typeof operation === "string" ? operation : "unknown",
      organizationId: typeof organizationId === "string" && SAFE_ORG_ID.test(organizationId)
        ? organizationId
        : "invalid",
    };

    if (!(BROKER_OPERATIONS as readonly string[]).includes(operation)) {
      return await reject(400, "invalid_operation", "Operation is not supported.", auditBase);
    }
    if (!(STORAGE_CLASSES as readonly string[]).includes(storageClass)) {
      return await reject(400, "invalid_storage_class", "Storage class is not supported.", auditBase);
    }
    if (typeof organizationId !== "string" || !SAFE_ORG_ID.test(organizationId)) {
      return await reject(400, "invalid_organization", "Organization ID is invalid.", auditBase);
    }

    if (!keyCfg.allowedStorageClasses.includes(storageClass)) {
      return await reject(403, "storage_class_forbidden", "Caller service cannot access this storage class.", auditBase);
    }
    if (!keyCfg.allowedOperations.includes(operation)) {
      return await reject(403, "operation_forbidden", "Caller service cannot perform this operation.", auditBase);
    }

    const allowed = await deps.rateLimiter.allow(
      `${keyCfg.service}:${organizationId}:${storageClass}`,
      rateLimitPerMinute,
      60_000,
      nowMs,
    );
    if (!allowed) {
      return await reject(429, "rate_limited", "Broker rate limit exceeded.", auditBase);
    }

    // Fail-closed broker-side audit for ALL id_scan control-plane operations (V12-S2)
    // and ALL restricted media-reconciler listings (B2.20M).
    // Pre-operation events use phase="prepared" (never status=200 ok) so success
    // is recorded ONLY after the storage adapter completes.
    const auditRequired = storageClass === "id_scan" || keyCfg.service === "media-reconciler";
    const prepareAudit = async (): Promise<boolean> => {
      if (!auditRequired) return true;
      return await emitAudit({ ...auditBase, phase: "prepared", status: 0, code: "prepared" }, true);
    };
    const completeAudit = async (status = 200, code = "ok"): Promise<void> => {
      if (auditRequired) {
        await emitAudit({ ...auditBase, phase: "completed", status, code }, false);
      }
    };

    try {
      switch (operation) {
        case "presign_put": {
          const objectKey = typeof body.objectKey === "string" ? body.objectKey : "";
          if (!isStagingKey(storageClass, organizationId, objectKey)) {
            return await reject(403, "invalid_object_key", "Upload URLs may target org-scoped staging keys only.", auditBase);
          }
          const mime = sanitizeMime(body.contentType);
          if (!allowedMimesForClass(storageClass, allowPrivateDocPdf).has(mime)) {
            return await reject(415, "unsupported_media_type", "Content type is not permitted for this storage class.", auditBase);
          }
          const maxBytes = MAX_BYTES_BY_CLASS[storageClass];
          if (
            typeof body.contentLengthBytes !== "number" ||
            !Number.isInteger(body.contentLengthBytes) ||
            body.contentLengthBytes < 1 ||
            body.contentLengthBytes > maxBytes
          ) {
            return await reject(400, "invalid_content_length", "Content length is out of bounds for this storage class.", auditBase);
          }
          const maxTtl = MAX_TTL_BY_CLASS[storageClass].put;
          const ttlSeconds = Math.max(1, Math.min(maxTtl, Math.floor(body.ttlSeconds ?? maxTtl)));
          if (!(await prepareAudit())) return auditUnavailableResponse(requestId);
          const signed = await deps.storage.presignPut({
            storageClass,
            organizationId,
            objectKey,
            contentType: mime,
            contentLengthBytes: body.contentLengthBytes,
            ttlSeconds,
            now: current,
          });
          if (auditRequired) {
            await completeAudit();
            return new Response(JSON.stringify({ status: "ok", url: signed.url, expiresAt: signed.expiresAt, requestId }), {
              status: 200,
              headers: RESPONSE_HEADERS,
            });
          }
          return await respond(200, { status: "ok", url: signed.url, expiresAt: signed.expiresAt }, { ...auditBase, code: "ok" });
        }

        case "presign_get": {
          const objectKey = typeof body.objectKey === "string" ? body.objectKey : "";
          if (!isFinalKey(storageClass, organizationId, objectKey)) {
            return await reject(403, "invalid_object_key", "Download URLs may target org-scoped final keys only.", auditBase);
          }
          const mime = sanitizeMime(body.contentType);
          if (mime && !allowedMimesForClass(storageClass, allowPrivateDocPdf).has(mime)) {
            return await reject(415, "unsupported_media_type", "Content type is not permitted for this storage class.", auditBase);
          }
          const maxTtl = MAX_TTL_BY_CLASS[storageClass].get;
          const ttlSeconds = Math.max(1, Math.min(maxTtl, Math.floor(body.ttlSeconds ?? maxTtl)));
          const disposition = sanitizeContentDisposition(body.responseContentDisposition);
          const cacheControl = sanitizeCacheControl(body.responseCacheControl, storageClass);
          if (!(await prepareAudit())) return auditUnavailableResponse(requestId);
          const signed = await deps.storage.presignGet({
            storageClass,
            organizationId,
            objectKey,
            ttlSeconds,
            now: current,
            responseContentType: mime || undefined,
            responseContentDisposition: disposition,
            responseCacheControl: cacheControl,
          });
          if (auditRequired) {
            await completeAudit();
            return new Response(JSON.stringify({ status: "ok", url: signed.url, expiresAt: signed.expiresAt, requestId }), {
              status: 200,
              headers: RESPONSE_HEADERS,
            });
          }
          return await respond(200, { status: "ok", url: signed.url, expiresAt: signed.expiresAt }, { ...auditBase, code: "ok" });
        }

        case "head": {
          const objectKey = typeof body.objectKey === "string" ? body.objectKey : "";
          if (!isOrgScopedKey(storageClass, organizationId, objectKey)) {
            return await reject(403, "invalid_object_key", "Object key is outside caller organization scope.", auditBase);
          }
          if (!(await prepareAudit())) return auditUnavailableResponse(requestId);
          const head = await deps.storage.head(storageClass, objectKey);
          if (auditRequired) {
            await completeAudit();
            return new Response(JSON.stringify({ status: "ok", head, requestId }), {
              status: 200,
              headers: RESPONSE_HEADERS,
            });
          }
          return await respond(200, { status: "ok", head }, { ...auditBase, code: "ok" });
        }

        case "read_range": {
          const objectKey = typeof body.objectKey === "string" ? body.objectKey : "";
          if (!isOrgScopedKey(storageClass, organizationId, objectKey)) {
            return await reject(403, "invalid_object_key", "Object key is outside caller organization scope.", auditBase);
          }
          const start = Math.floor(body.startByte ?? 0);
          const end = Math.floor(body.endByte ?? -1);
          if (!Number.isFinite(start) || !Number.isFinite(end) || start < 0 || end < start || (end - start + 1) > MAX_RANGE_BYTES) {
            return await reject(400, "invalid_range", "Requested byte range is invalid or exceeds 64 KiB.", auditBase);
          }
          if (!(await prepareAudit())) return auditUnavailableResponse(requestId);
          const bytes = await deps.storage.readRange(storageClass, objectKey, start, end, body.ifMatchEtag);
          if (auditRequired) {
            await completeAudit();
            return new Response(
              JSON.stringify({ status: "ok", dataBase64: bytes ? bytesToBase64(bytes) : null, requestId }),
              { status: 200, headers: RESPONSE_HEADERS },
            );
          }
          return await respond(
            200,
            { status: "ok", dataBase64: bytes ? bytesToBase64(bytes) : null },
            { ...auditBase, code: "ok" },
          );
        }

        case "copy": {
          const sourceKey = typeof body.sourceKey === "string" ? body.sourceKey : "";
          const destinationKey = typeof body.destinationKey === "string" ? body.destinationKey : "";
          if (!isStagingKey(storageClass, organizationId, sourceKey) || !isFinalKey(storageClass, organizationId, destinationKey)) {
            return await reject(403, "invalid_object_key", "Copy must promote org-scoped staging key to final key.", auditBase);
          }
          const mime = sanitizeMime(body.contentType);
          if (!allowedMimesForClass(storageClass, allowPrivateDocPdf).has(mime)) {
            return await reject(415, "unsupported_media_type", "Content type is not permitted for this storage class.", auditBase);
          }
          const cc = validateCopyCacheControl(body.cacheControl, storageClass);
          if (!cc.ok) {
            return await reject(400, "invalid_metadata", "Copy cacheControl metadata is invalid.", auditBase);
          }
          const cd = validateCopyContentDisposition(body.contentDisposition);
          if (!cd.ok) {
            return await reject(400, "invalid_metadata", "Copy contentDisposition metadata is invalid.", auditBase);
          }
          if (!(await prepareAudit())) return auditUnavailableResponse(requestId);
          await deps.storage.copy({
            storageClass,
            sourceKey,
            destinationKey,
            contentType: mime,
            ifMatchEtag: body.ifMatchEtag,
            ifNoneMatchStar: body.ifNoneMatchStar ?? true,
            ...(cc.value !== undefined ? { cacheControl: cc.value } : {}),
            ...(cd.value !== undefined ? { contentDisposition: cd.value } : {}),
          });
          if (auditRequired) {
            await completeAudit();
            return new Response(JSON.stringify({ status: "ok", requestId }), {
              status: 200,
              headers: RESPONSE_HEADERS,
            });
          }
          return await respond(200, { status: "ok" }, { ...auditBase, code: "ok" });
        }

        case "delete": {
          const objectKey = typeof body.objectKey === "string" ? body.objectKey : "";
          if (!isOrgScopedKey(storageClass, organizationId, objectKey)) {
            return await reject(403, "invalid_object_key", "Object key is outside caller organization scope.", auditBase);
          }
          if (!(await prepareAudit())) return auditUnavailableResponse(requestId);
          await deps.storage.delete(storageClass, objectKey);
          if (auditRequired) {
            await completeAudit();
            return new Response(JSON.stringify({ status: "ok", requestId }), {
              status: 200,
              headers: RESPONSE_HEADERS,
            });
          }
          return await respond(200, { status: "ok" }, { ...auditBase, code: "ok" });
        }

        case "list_prefix": {
          const prefix = typeof body.prefix === "string" ? body.prefix : "";
          const exactReconcilePrefix = `shops/${organizationId}/`;
          if (
            !isAllowedListPrefix(storageClass, organizationId, prefix) ||
            (keyCfg.service === "media-reconciler" && prefix !== exactReconcilePrefix)
          ) {
            return await reject(403, "invalid_prefix", "Prefix is outside caller organization scope.", auditBase);
          }
          if (!(await prepareAudit())) return auditUnavailableResponse(requestId);
          const objects = await deps.storage.listPrefix(storageClass, prefix);
          if (auditRequired) {
            await completeAudit();
            return new Response(JSON.stringify({ status: "ok", objects, requestId }), {
              status: 200,
              headers: RESPONSE_HEADERS,
            });
          }
          return await respond(200, { status: "ok", objects }, { ...auditBase, code: "ok" });
        }
      }
    } catch (err) {
      if (err instanceof BrokerPreconditionError) {
        const msg = err.code === "read_precondition_failed"
          ? "The staged object changed during verification."
          : "The object changed before conditional copy completed.";
        return await reject(409, err.code, msg, auditBase);
      }
      if (err instanceof BrokerListError) {
        return await reject(502, err.code, err.message, auditBase);
      }
      return await reject(502, "storage_error", "Storage broker operation failed.", auditBase);
    }
  }

  return { handle };
}

export type R2CapabilityBrokerDeps = {
  keys: CallerServiceConfig[];
  buckets: Record<StorageClass, R2BucketLike>;
  capabilitySecret: string;
  workerOrigin: string;
  allowedOrigins: readonly string[];
  nonces: NonceStore;
  rateLimiter: RateLimiter;
  logAudit?: (event: BrokerAuditEvent) => void | boolean | Promise<void | boolean>;
  /** Strictly non-secret observability hook invoked when an audit write fails. */
  onAuditFailure?: (notice: AuditFailureNotice) => void;
  now?: () => Date;
  randomId?: () => string;
  maxSkewSeconds?: number;
  rateLimitPerMinute?: number;
  allowPrivateDocPdf?: boolean;
  /** Defaults to "same-site". Set "cross-origin" only with explicit CORS-gated cross-site deployment. */
  corpPolicy?: "same-site" | "cross-origin";
  /** Optional pagination bounds (defaults: 100 pages, 50,000 objects). */
  maxListPages?: number;
  maxListResults?: number;
  /** Overrides FixedLengthStream (defaults to Cloudflare globalThis.FixedLengthStream or exact-length TransformStream). */
  createFixedLengthStream?: (expectedLength: number) => TransformStream<Uint8Array, Uint8Array>;
};

/**
 * Full Worker-proxied capability-URL broker over native R2Bucket bindings.
 * Holds ZERO static R2 S3 API keys.
 */
export function createR2CapabilityBroker(deps: R2CapabilityBrokerDeps) {
  const now = deps.now ?? (() => new Date());
  const randomId = deps.randomId ?? (() => crypto.randomUUID());
  const origin = deps.workerOrigin.replace(/\/+$/, "");
  const allowPrivateDocPdf = deps.allowPrivateDocPdf ?? false;
  const corpPolicy = deps.corpPolicy ?? "same-site";
  const maxListPages = Math.max(1, deps.maxListPages ?? MAX_LIST_PAGES);
  const maxListResults = Math.max(1, deps.maxListResults ?? MAX_LIST_RESULTS);
  const makeFixedLengthStream = deps.createFixedLengthStream ?? defaultFixedLengthStream;

  function notifyDataPlaneAuditFailure(
    event: BrokerAuditEvent,
    phase: BrokerAuditPhase,
    reason: AuditFailureNotice["reason"],
  ) {
    if (!deps.onAuditFailure) return;
    try {
      deps.onAuditFailure({
        requestId: event.requestId,
        eventId: event.eventId,
        phase,
        operation: event.operation,
        storageClass: event.storageClass,
        organizationId: event.organizationId,
        reason,
      });
    } catch {
      // Ignore observer errors.
    }
  }

  async function emitDataPlaneAudit(event: BrokerAuditEvent, required: boolean): Promise<boolean> {
    const phase = event.phase ?? (event.status >= 400 ? "denied" : "completed");
    if (!deps.logAudit) {
      if (required) notifyDataPlaneAuditFailure(event, phase, "missing_sink");
      return !required;
    }
    try {
      const outcome = await deps.logAudit(event);
      if (outcome === false) {
        notifyDataPlaneAuditFailure(event, phase, "returned_false");
        return false;
      }
      return true;
    } catch {
      notifyDataPlaneAuditFailure(event, phase, "threw");
      return false;
    }
  }

  const adapter: BrokerStorageAdapter = {
    async presignPut(input) {
      const exp = Math.floor(input.now.getTime() / 1000) + input.ttlSeconds;
      const jti = `cap-${crypto.randomUUID().replaceAll("-", "")}`;
      const token = await createCapabilityToken(
        {
          op: "put",
          storageClass: input.storageClass,
          organizationId: input.organizationId,
          objectKey: input.objectKey,
          contentType: input.contentType,
          contentLengthBytes: input.contentLengthBytes,
          exp,
          jti,
        },
        deps.capabilitySecret,
      );
      return {
        url: `${origin}/v1/cap/put?t=${encodeURIComponent(token)}`,
        expiresAt: new Date(exp * 1000).toISOString(),
      };
    },
    async presignGet(input) {
      const exp = Math.floor(input.now.getTime() / 1000) + input.ttlSeconds;
      const jti = `cap-${crypto.randomUUID().replaceAll("-", "")}`;
      const token = await createCapabilityToken(
        {
          op: "get",
          storageClass: input.storageClass,
          organizationId: input.organizationId,
          objectKey: input.objectKey,
          contentType: input.responseContentType ?? "",
          exp,
          jti,
          responseContentDisposition: input.responseContentDisposition,
          responseCacheControl: input.responseCacheControl,
        },
        deps.capabilitySecret,
      );
      return {
        url: `${origin}/v1/cap/get?t=${encodeURIComponent(token)}`,
        expiresAt: new Date(exp * 1000).toISOString(),
      };
    },
    async head(storageClass, objectKey) {
      const obj = await deps.buckets[storageClass].head(objectKey);
      if (!obj) return null;
      return {
        contentLength: obj.size,
        contentType: obj.httpMetadata?.contentType ?? "application/octet-stream",
        etag: obj.etag,
        lastModified: obj.uploaded ? obj.uploaded.toISOString() : null,
      };
    },
    async readRange(storageClass, objectKey, startByte, endByte, ifMatchEtag) {
      const obj = await deps.buckets[storageClass].get(objectKey, {
        range: { offset: startByte, length: endByte - startByte + 1 },
        onlyIf: ifMatchEtag ? { etagMatches: ifMatchEtag } : undefined,
      });
      if (!obj) return null;
      if (!("arrayBuffer" in obj) || typeof obj.arrayBuffer !== "function") {
        throw new BrokerPreconditionError("read_precondition_failed");
      }
      return new Uint8Array(await obj.arrayBuffer());
    },
    async copy(input) {
      const bucket = deps.buckets[input.storageClass];
      const src = await bucket.get(input.sourceKey, {
        onlyIf: input.ifMatchEtag ? { etagMatches: input.ifMatchEtag } : undefined,
      });
      if (!src) throw new Error("copy_source_missing");
      // On Cloudflare R2, a failed onlyIf returns R2Object metadata without .body.
      if (!("body" in src) || !src.body) throw new BrokerPreconditionError("copy_precondition_failed");
      const httpMetadata: { contentType: string; cacheControl?: string; contentDisposition?: string } = {
        contentType: input.contentType,
      };
      const cacheControl = input.cacheControl ?? src.httpMetadata?.cacheControl;
      if (cacheControl) httpMetadata.cacheControl = cacheControl;
      const contentDisposition = input.contentDisposition ?? src.httpMetadata?.contentDisposition;
      if (contentDisposition) httpMetadata.contentDisposition = contentDisposition;
      let putResult: unknown;
      try {
        putResult = await bucket.put(input.destinationKey, src.body, {
          httpMetadata,
          onlyIf: input.ifNoneMatchStar ? { etagDoesNotMatch: "*" } : undefined,
        });
      } catch (err) {
        if (err instanceof Error && err.message.includes("precondition_failed")) {
          throw new BrokerPreconditionError("copy_precondition_failed");
        }
        throw err;
      }
      if (input.ifNoneMatchStar && putResult === null) {
        throw new BrokerPreconditionError("copy_precondition_failed");
      }
    },
    async delete(storageClass, objectKey) {
      await deps.buckets[storageClass].delete(objectKey);
    },
    async listPrefix(storageClass, prefix) {
      const bucket = deps.buckets[storageClass];
      const objects: Array<{ key: string; size: number; lastModified: string | null }> = [];
      const seenCursors = new Set<string>();
      let cursor: string | undefined;

      for (let page = 0; page < maxListPages; page++) {
        const listed = await bucket.list({
          prefix,
          limit: 1000,
          ...(cursor ? { cursor } : {}),
        });
        if (!listed || !Array.isArray(listed.objects)) {
          throw new BrokerListError("storage_error", "Storage object listing returned an invalid response.");
        }
        for (const o of listed.objects) {
          if (typeof o?.key !== "string" || !o.key.startsWith(prefix)) {
            throw new BrokerListError("storage_error", "Storage object listing violated prefix scope.");
          }
          objects.push({
            key: o.key,
            size: o.size,
            lastModified: o.uploaded ? o.uploaded.toISOString() : null,
          });
          if (objects.length > maxListResults) {
            throw new BrokerListError("storage_list_incomplete", "Storage object listing exceeded maximum result limit.");
          }
        }
        if (listed.truncated !== true) {
          objects.sort((a, b) => (a.key < b.key ? -1 : a.key > b.key ? 1 : 0));
          return objects;
        }
        if (typeof listed.cursor !== "string" || !SAFE_LIST_CURSOR.test(listed.cursor)) {
          throw new BrokerListError("storage_list_incomplete", "Storage object listing was truncated without a valid cursor.");
        }
        if (seenCursors.has(listed.cursor)) {
          throw new BrokerListError("storage_list_incomplete", "Storage object listing repeated a pagination cursor.");
        }
        seenCursors.add(listed.cursor);
        cursor = listed.cursor;
      }

      throw new BrokerListError("storage_list_incomplete", "Storage object listing exceeded maximum page limit.");
    },
  };

  const controlHandler = createBrokerHandler({
    keys: deps.keys,
    storage: adapter,
    nonces: deps.nonces,
    rateLimiter: deps.rateLimiter,
    logAudit: deps.logAudit,
    onAuditFailure: deps.onAuditFailure,
    now: deps.now,
    randomId: deps.randomId,
    maxSkewSeconds: deps.maxSkewSeconds,
    rateLimitPerMinute: deps.rateLimitPerMinute,
    allowPrivateDocPdf,
  });

  function corsFor(req: Request): { allowed: boolean; headers: Record<string, string> } {
    const reqOrigin = (req.headers.get("Origin") ?? "").trim().replace(/\/+$/, "");
    const headers: Record<string, string> = {
      "Vary": "Origin",
      "Access-Control-Allow-Methods": "GET, PUT, OPTIONS",
      "Access-Control-Allow-Headers": "content-type",
      "Access-Control-Max-Age": "600",
    };
    if (!reqOrigin) return { allowed: true, headers };
    if (deps.allowedOrigins.includes(reqOrigin)) {
      headers["Access-Control-Allow-Origin"] = reqOrigin;
      headers["Access-Control-Expose-Headers"] =
        "Content-Disposition, X-Content-Type-Options, Cache-Control, Content-Length";
      return { allowed: true, headers };
    }
    return { allowed: false, headers };
  }

  async function handleCapabilityPut(req: Request, url: URL): Promise<Response> {
    const cors = corsFor(req);
    if (!cors.allowed) {
      return new Response(JSON.stringify({ error: "Origin not allowed.", code: "origin_forbidden" }), {
        status: 403,
        headers: { ...RESPONSE_HEADERS, ...cors.headers },
      });
    }
    const current = now();
    const nowMs = current.getTime();
    const requestId = randomId();
    const token = url.searchParams.get("t") ?? "";
    const verified = await verifyCapabilityToken(token, deps.capabilitySecret, nowMs, allowPrivateDocPdf);
    if (!verified.ok || verified.payload.op !== "put") {
      return new Response(
        JSON.stringify({ error: "Invalid or expired upload capability.", code: verified.ok ? "wrong_op" : verified.code }),
        { status: 401, headers: { ...RESPONSE_HEADERS, ...cors.headers } },
      );
    }
    const cap = verified.payload;
    const expectedLen = cap.contentLengthBytes!;

    const allowed = await deps.rateLimiter.allow(
      `cap_put:${cap.organizationId}:${cap.storageClass}`,
      deps.rateLimitPerMinute ?? DEFAULT_RATE_LIMIT_PER_MINUTE,
      60_000,
      nowMs,
    );
    if (!allowed) {
      return new Response(JSON.stringify({ error: "Rate limit exceeded.", code: "rate_limited" }), {
        status: 429,
        headers: { ...RESPONSE_HEADERS, ...cors.headers },
      });
    }

    const contentType = sanitizeMime(req.headers.get("content-type"));
    if (contentType !== cap.contentType) {
      return new Response(
        JSON.stringify({ error: "Content-Type does not match signed upload.", code: "content_type_mismatch" }),
        { status: 415, headers: { ...RESPONSE_HEADERS, ...cors.headers } },
      );
    }

    const declaredLenHeader = req.headers.get("content-length");
    if (declaredLenHeader !== null) {
      if (!/^\d+$/.test(declaredLenHeader) || parseInt(declaredLenHeader, 10) !== expectedLen) {
        return new Response(
          JSON.stringify({ error: "Content-Length does not match signed upload size.", code: "content_length_mismatch" }),
          { status: 400, headers: { ...RESPONSE_HEADERS, ...cors.headers } },
        );
      }
    }

    if (!req.body) {
      return new Response(
        JSON.stringify({ error: "Upload body is required.", code: "missing_body" }),
        { status: 400, headers: { ...RESPONSE_HEADERS, ...cors.headers } },
      );
    }

    const auditRequired = cap.storageClass === "id_scan";
    // V12-S3: Consume single-use jti BEFORE emitting any prepared/authorized audit
    // event so replayed PUT requests NEVER record an "authorized"/"prepared" row.
    const ttlRemaining = Math.max(1, cap.exp - Math.floor(nowMs / 1000) + 60);
    const fresh = await deps.nonces.consume("cap_put", cap.jti, ttlRemaining, nowMs);
    if (!fresh) {
      await emitDataPlaneAudit(
        {
          eventId: `${requestId}:denied:capability_replayed`,
          requestId,
          timestamp: current.toISOString(),
          callerService: "capability_put",
          organizationId: cap.organizationId,
          storageClass: cap.storageClass,
          operation: "cap_put",
          phase: "denied",
          status: 409,
          code: "capability_replayed",
        },
        false,
      );
      return new Response(
        JSON.stringify({ error: "Upload capability has already been used.", code: "capability_replayed" }),
        { status: 409, headers: { ...RESPONSE_HEADERS, ...cors.headers } },
      );
    }

    if (auditRequired) {
      const preLogged = await emitDataPlaneAudit(
        {
          eventId: `${requestId}:prepared:cap_put`,
          requestId,
          timestamp: current.toISOString(),
          callerService: "capability_put",
          organizationId: cap.organizationId,
          storageClass: cap.storageClass,
          operation: "cap_put",
          phase: "prepared",
          status: 0,
          code: "prepared",
        },
        true,
      );
      if (!preLogged) {
        return new Response(
          JSON.stringify({ error: "Required audit logging failed.", code: "audit_unavailable", requestId }),
          { status: 503, headers: { ...RESPONSE_HEADERS, ...cors.headers } },
        );
      }
    }

    // Bounded O(chunk) streaming pass-through using FixedLengthStream on workerd
    // (exact-length TransformStream fallback in non-workerd Deno unit tests).
    const fixedStream = makeFixedLengthStream(expectedLen);
    const fixedReadable = req.body.pipeThrough(fixedStream);
    try {
      await deps.buckets[cap.storageClass].put(cap.objectKey, fixedReadable, {
        httpMetadata: {
          contentType: cap.contentType,
          cacheControl: sanitizeCacheControl(undefined, cap.storageClass),
        },
        onlyIf: { etagDoesNotMatch: "*" },
      });
    } catch (err) {
      const msg = err instanceof Error ? err.message : "";
      let failStatus = 502;
      let failCode = "stream_error";
      let failMsg = "Upload stream failed.";
      if (msg.includes("length_exceeded") || /larger|exceed/i.test(msg)) {
        failStatus = 413;
        failCode = "payload_too_large";
        failMsg = "Upload exceeded signed size limit.";
      } else if (msg.includes("length_short") || /shorter|length|expected/i.test(msg)) {
        failStatus = 400;
        failCode = "content_length_mismatch";
        failMsg = "Upload size did not match signed size.";
      } else if (msg.includes("precondition_failed")) {
        failStatus = 409;
        failCode = "object_exists";
        failMsg = "Staging object already exists.";
      }
      await emitDataPlaneAudit(
        {
          eventId: `${requestId}:failed:cap_put`,
          requestId,
          timestamp: current.toISOString(),
          callerService: "capability_put",
          organizationId: cap.organizationId,
          storageClass: cap.storageClass,
          operation: "cap_put",
          phase: "failed",
          status: failStatus,
          code: failCode,
        },
        false,
      );
      return new Response(
        JSON.stringify({ error: failMsg, code: failCode }),
        { status: failStatus, headers: { ...RESPONSE_HEADERS, ...cors.headers } },
      );
    }

    await emitDataPlaneAudit(
      {
        eventId: `${requestId}:completed:cap_put`,
        requestId,
        timestamp: current.toISOString(),
        callerService: "capability_put",
        organizationId: cap.organizationId,
        storageClass: cap.storageClass,
        operation: "cap_put",
        phase: "completed",
        status: 200,
        code: "ok",
      },
      false,
    );

    return new Response(JSON.stringify({ status: "ok" }), {
      status: 200,
      headers: { ...RESPONSE_HEADERS, ...cors.headers },
    });
  }

  async function handleCapabilityGet(req: Request, url: URL): Promise<Response> {
    const cors = corsFor(req);
    if (!cors.allowed) {
      return new Response(JSON.stringify({ error: "Origin not allowed.", code: "origin_forbidden" }), {
        status: 403,
        headers: { ...RESPONSE_HEADERS, ...cors.headers },
      });
    }
    const current = now();
    const nowMs = current.getTime();
    const requestId = randomId();
    const token = url.searchParams.get("t") ?? "";
    const verified = await verifyCapabilityToken(token, deps.capabilitySecret, nowMs, allowPrivateDocPdf);
    if (!verified.ok || verified.payload.op !== "get") {
      return new Response(
        JSON.stringify({ error: "Invalid or expired download capability.", code: verified.ok ? "wrong_op" : verified.code }),
        { status: 401, headers: { ...RESPONSE_HEADERS, ...cors.headers } },
      );
    }
    const cap = verified.payload;

    const allowed = await deps.rateLimiter.allow(
      `cap_get:${cap.organizationId}:${cap.storageClass}`,
      deps.rateLimitPerMinute ?? DEFAULT_RATE_LIMIT_PER_MINUTE,
      60_000,
      nowMs,
    );
    if (!allowed) {
      return new Response(JSON.stringify({ error: "Rate limit exceeded.", code: "rate_limited" }), {
        status: 429,
        headers: { ...RESPONSE_HEADERS, ...cors.headers },
      });
    }

    const auditRequired = cap.storageClass === "id_scan";
    if (auditRequired) {
      const preLogged = await emitDataPlaneAudit(
        {
          eventId: `${requestId}:prepared:cap_get`,
          requestId,
          timestamp: current.toISOString(),
          callerService: "capability_get",
          organizationId: cap.organizationId,
          storageClass: cap.storageClass,
          operation: "cap_get",
          phase: "prepared",
          status: 0,
          code: "prepared",
        },
        true,
      );
      if (!preLogged) {
        return new Response(
          JSON.stringify({ error: "Required audit logging failed.", code: "audit_unavailable", requestId }),
          { status: 503, headers: { ...RESPONSE_HEADERS, ...cors.headers } },
        );
      }
    }

    let obj: Awaited<ReturnType<R2BucketLike["get"]>>;
    try {
      obj = await deps.buckets[cap.storageClass].get(cap.objectKey);
    } catch {
      await emitDataPlaneAudit(
        {
          eventId: `${requestId}:failed:cap_get`,
          requestId,
          timestamp: current.toISOString(),
          callerService: "capability_get",
          organizationId: cap.organizationId,
          storageClass: cap.storageClass,
          operation: "cap_get",
          phase: "failed",
          status: 502,
          code: "storage_error",
        },
        false,
      );
      return new Response(JSON.stringify({ error: "Storage broker operation failed.", code: "storage_error" }), {
        status: 502,
        headers: { ...RESPONSE_HEADERS, ...cors.headers },
      });
    }
    if (!obj) {
      await emitDataPlaneAudit(
        {
          eventId: `${requestId}:failed:cap_get`,
          requestId,
          timestamp: current.toISOString(),
          callerService: "capability_get",
          organizationId: cap.organizationId,
          storageClass: cap.storageClass,
          operation: "cap_get",
          phase: "failed",
          status: 404,
          code: "not_found",
        },
        false,
      );
      return new Response(JSON.stringify({ error: "Object not found.", code: "not_found" }), {
        status: 404,
        headers: { ...RESPONSE_HEADERS, ...cors.headers },
      });
    }
    if (!("body" in obj) || !obj.body) {
      await emitDataPlaneAudit(
        {
          eventId: `${requestId}:failed:cap_get`,
          requestId,
          timestamp: current.toISOString(),
          callerService: "capability_get",
          organizationId: cap.organizationId,
          storageClass: cap.storageClass,
          operation: "cap_get",
          phase: "failed",
          status: 502,
          code: "storage_error",
        },
        false,
      );
      return new Response(JSON.stringify({ error: "Object stream unavailable.", code: "storage_error" }), {
        status: 502,
        headers: { ...RESPONSE_HEADERS, ...cors.headers },
      });
    }

    await emitDataPlaneAudit(
      {
        eventId: `${requestId}:completed:cap_get`,
        requestId,
        timestamp: current.toISOString(),
        callerService: "capability_get",
        organizationId: cap.organizationId,
        storageClass: cap.storageClass,
        operation: "cap_get",
        phase: "completed",
        status: 200,
        code: "ok",
      },
      false,
    );

    const safeMime = cap.contentType ||
      (allowedMimesForClass(cap.storageClass, allowPrivateDocPdf).has(sanitizeMime(obj.httpMetadata?.contentType))
        ? sanitizeMime(obj.httpMetadata?.contentType)
        : "application/octet-stream");

    return new Response(obj.body, {
      status: 200,
      headers: {
        ...cors.headers,
        "Content-Type": safeMime,
        "Content-Length": String(obj.size),
        "Content-Disposition": sanitizeContentDisposition(cap.responseContentDisposition),
        "Cache-Control": sanitizeCacheControl(cap.responseCacheControl, cap.storageClass),
        "Pragma": "no-cache",
        "X-Content-Type-Options": "nosniff",
        "Referrer-Policy": "no-referrer",
        "Cross-Origin-Resource-Policy": corpPolicy,
      },
    });
  }

  async function handle(req: Request): Promise<Response> {
    const url = new URL(req.url);
    if (url.pathname === "/v1/cap/put" || url.pathname === "/v1/cap/get") {
      if (req.method === "OPTIONS") {
        const cors = corsFor(req);
        return new Response(cors.allowed ? "ok" : "Origin not allowed.", {
          status: cors.allowed ? 200 : 403,
          headers: { ...cors.headers, "Cache-Control": "no-store" },
        });
      }
      if (url.pathname === "/v1/cap/put" && req.method === "PUT") {
        return await handleCapabilityPut(req, url);
      }
      if (url.pathname === "/v1/cap/get" && req.method === "GET") {
        return await handleCapabilityGet(req, url);
      }
      return new Response(JSON.stringify({ error: "Method not allowed.", code: "method_not_allowed" }), {
        status: 405,
        headers: RESPONSE_HEADERS,
      });
    }
    return await controlHandler.handle(req);
  }

  return { handle };
}
