// BrokerStorageProvider implements StorageProvider over the V-12 Cloudflare
// Worker R2 capability broker using per-service HMAC request signing.
//
// Security invariants:
//   * Zero Deno.env reads — all config injected explicitly.
//   * Zero fallback to direct S3/R2 credentials when broker is unavailable.
//   * Enforces storageClass & operation allowlists before issuing network calls.
//   * Retries ONLY idempotent reads (head, read_range, list_prefix) once on
//     transient 502/503/network failures — NEVER retries presign_put, presign_get,
//     copy, or delete.
//   * Validates signed URL expiry is in the future and never logs secrets or URLs.

import { StorageProviderError } from "./provider.ts";
import type {
  CopyObjectOptions,
  DownloadUrlOptions,
  ObjectHead,
  ReadRangeOptions,
  StorageProvider,
  StoredObject,
  UploadUrlOptions,
} from "./provider.ts";
import type { SignedUrl } from "./sigv4.ts";
import { redactSensitiveUrls } from "./security_utils.ts";

export type BrokerStorageClass =
  | "portfolio"
  | "private_media"
  | "private_document"
  | "id_scan";

export const BROKER_STORAGE_CLASSES: readonly BrokerStorageClass[] = [
  "portfolio",
  "private_media",
  "private_document",
  "id_scan",
] as const;

const BROKER_STORAGE_CLASS_SET = new Set<string>(BROKER_STORAGE_CLASSES);
const FORBIDDEN_CONTENT_ROLES = new Set(["su", "platform_admin", "super_admin"]);
const MAX_CACHE_CONTROL_LEN = 128;
const MAX_CONTENT_DISPOSITION_LEN = 160;
const SAFE_CACHE_CONTROL_RE = /^[A-Za-z0-9,= _-]+$/;
const SAFE_ATTACHMENT_RE = /^attachment(?:;\s*filename="[A-Za-z0-9._ -]{1,120}")?$/i;

/**
 * Server-verified authorization context produced strictly AFTER JWT
 * verification and database organization membership/ownership validation.
 * BrokerStorageProvider never trusts raw client organizationId/storageClass.
 */
export interface AuthorizedTenantContext {
  authVerified: boolean;
  userId: string;
  organizationId: string;
  membershipVerified: boolean;
  role: string;
  storageClass: BrokerStorageClass;
  bucketKey: string;
  /** Optional raw caller-supplied values checked against verified bindings. */
  requestedOrganizationId?: string;
  requestedStorageClass?: string;
}

export type BrokerFactoryConfig = Omit<
  BrokerStorageProviderConfig,
  "organizationId" | "storageClass" | "bucketKey"
>;

export type BrokerClientOperation =
  | "presign_put"
  | "presign_get"
  | "head"
  | "read_range"
  | "copy"
  | "delete"
  | "list_prefix";

const IDEMPOTENT_OPS = new Set<BrokerClientOperation>(["head", "read_range", "list_prefix"]);
const SAFE_ORG_ID = /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/;
const SAFE_KEY = /^(?!\/)(?!.*\.\.)(?!.*\/\/)(?!.*\\)(?!.*%)[^\x00-\x1f\x7f\s]{1,512}$/;

const encoder = new TextEncoder();

export interface BrokerStorageProviderConfig {
  brokerUrl: string;
  keyId: string;
  secret: string;
  organizationId: string;
  storageClass: BrokerStorageClass;
  bucketKey: string;
  allowedOperations?: readonly BrokerClientOperation[];
  providerType?: string;
  allowInsecureLocalhost?: boolean;
  fetchImpl?: typeof fetch;
  now?: () => Date;
  nonceGenerator?: () => string;
}

function toHex(bytes: Uint8Array): string {
  return [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
}

async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  const digest = await crypto.subtle.digest("SHA-256", copy);
  return toHex(new Uint8Array(digest));
}

async function hmacSha256Hex(secret: string, message: string): Promise<string> {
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

function base64ToBytes(b64: string): Uint8Array {
  const binary = atob(b64);
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
  return out;
}

function safeBrokerErrorMessage(raw: unknown, status: number): string {
  if (typeof raw === "string" && raw.trim()) {
    return redactSensitiveUrls(raw).slice(0, 160);
  }
  return `Storage broker request failed (${status}).`;
}

export class BrokerStorageProvider implements StorageProvider {
  readonly providerType: string;
  readonly bucketKey: string;
  readonly boundOrganizationId: string;
  readonly boundStorageClass: BrokerStorageClass;
  private readonly brokerEndpoint: string;
  private readonly keyId: string;
  private readonly secret: string;
  private readonly organizationId: string;
  private readonly storageClass: BrokerStorageClass;
  private readonly allowedOperations: ReadonlySet<BrokerClientOperation>;
  private readonly fetchImpl: typeof fetch;
  private readonly now: () => Date;
  private readonly nonceGenerator: () => string;

  constructor(config: BrokerStorageProviderConfig) {
    let parsed: URL;
    try {
      parsed = new URL(config.brokerUrl);
    } catch {
      throw new StorageProviderError("Broker URL is invalid.", 500, "broker_misconfigured");
    }
    const isLocalHttp = config.allowInsecureLocalhost === true &&
      parsed.protocol === "http:" &&
      (parsed.hostname === "127.0.0.1" || parsed.hostname === "localhost");
    if (parsed.protocol !== "https:" && !isLocalHttp) {
      throw new StorageProviderError("Broker URL must use HTTPS.", 500, "broker_misconfigured");
    }
    if (parsed.username || parsed.password) {
      throw new StorageProviderError("Broker URL must not contain credentials.", 500, "broker_misconfigured");
    }
    if (!config.keyId.trim() || !config.secret || config.secret.trim().length < 32) {
      throw new StorageProviderError("Broker HMAC credentials are invalid.", 500, "broker_misconfigured");
    }
    if (!SAFE_ORG_ID.test(config.organizationId)) {
      throw new StorageProviderError("Invalid organization scope.", 400, "invalid_organization");
    }
    if (!BROKER_STORAGE_CLASS_SET.has(config.storageClass)) {
      throw new StorageProviderError("Invalid storage class.", 400, "invalid_storage_class");
    }
    if (!config.bucketKey.trim()) {
      throw new StorageProviderError("Bucket key is required.", 500, "broker_misconfigured");
    }

    this.providerType = config.providerType ?? "cloudflare_r2";
    this.bucketKey = config.bucketKey;
    this.boundOrganizationId = config.organizationId;
    this.boundStorageClass = config.storageClass;
    this.brokerEndpoint = `${parsed.origin}/v1/storage`;
    this.keyId = config.keyId.trim();
    this.secret = config.secret;
    this.organizationId = config.organizationId;
    this.storageClass = config.storageClass;
    this.allowedOperations = new Set(
      config.allowedOperations ?? [
        "presign_put",
        "presign_get",
        "head",
        "read_range",
        "copy",
        "delete",
        "list_prefix",
      ],
    );
    this.fetchImpl = config.fetchImpl ?? fetch;
    this.now = config.now ?? (() => new Date());
    this.nonceGenerator = config.nonceGenerator ??
      (() => `${crypto.randomUUID().replaceAll("-", "")}`);
    Object.freeze(this);
  }

  assertScope(organizationId: string, storageClass: string): void {
    if (organizationId !== this.organizationId) {
      throw new StorageProviderError("Provider cannot be reused across organizations.", 403, "tenant_mismatch");
    }
    if (storageClass !== this.storageClass) {
      throw new StorageProviderError("Provider cannot be reused across storage classes.", 403, "storage_class_mismatch");
    }
  }

  private assertOperationAllowed(op: BrokerClientOperation): void {
    if (!this.allowedOperations.has(op)) {
      throw new StorageProviderError(`Operation '${op}' is not allowed for this adapter.`, 403, "operation_forbidden");
    }
  }

  private assertSafeKey(key: string): void {
    if (!SAFE_KEY.test(key)) {
      throw new StorageProviderError("Invalid storage object key.", 400, "invalid_object_key");
    }
  }

  private assertSafePrefix(prefix: string): void {
    if (
      !prefix || prefix.length > 512 || prefix.startsWith("/") ||
      prefix.includes("..") || prefix.includes("\\") || prefix.includes("%") ||
      /[\x00-\x1f\x7f\s]/.test(prefix)
    ) {
      throw new StorageProviderError("Invalid storage prefix.", 400, "invalid_prefix");
    }
  }

  private normalizeCopyMetadata(options: CopyObjectOptions): {
    cacheControl?: string;
    contentDisposition?: string;
  } {
    const out: { cacheControl?: string; contentDisposition?: string } = {};
    if (options.cacheControl !== undefined) {
      const cc = typeof options.cacheControl === "string" ? options.cacheControl.trim() : "";
      if (!cc || cc.length > MAX_CACHE_CONTROL_LEN || /[\r\n\0]/.test(cc) || !SAFE_CACHE_CONTROL_RE.test(cc)) {
        throw new StorageProviderError("Invalid cache-control metadata.", 400, "invalid_metadata");
      }
      if (
        (this.storageClass === "id_scan" || this.storageClass === "private_document") &&
        /\b(public|s-maxage|immutable)\b/i.test(cc)
      ) {
        throw new StorageProviderError("Cache-control directive not permitted for sensitive storage class.", 400, "invalid_metadata");
      }
      out.cacheControl = cc;
    }
    if (options.contentDisposition !== undefined) {
      const cd = typeof options.contentDisposition === "string" ? options.contentDisposition.trim() : "";
      if (!cd || cd.length > MAX_CONTENT_DISPOSITION_LEN || /[\r\n\0]/.test(cd) || !SAFE_ATTACHMENT_RE.test(cd)) {
        throw new StorageProviderError("Invalid content-disposition metadata.", 400, "invalid_metadata");
      }
      out.contentDisposition = cd;
    }
    return out;
  }

  private validateSignedUrl(data: Record<string, unknown>, operation: string): SignedUrl {
    const url = typeof data.url === "string" ? data.url : "";
    const expiresAt = typeof data.expiresAt === "string" ? data.expiresAt : "";
    const expMs = Date.parse(expiresAt);
    if (!url || !Number.isFinite(expMs) || expMs <= this.now().getTime()) {
      throw new StorageProviderError(
        `Broker returned an invalid or expired URL for ${operation}.`,
        502,
        "invalid_broker_url",
      );
    }
    return { url, expiresAt };
  }

  private async call(
    operation: BrokerClientOperation,
    payload: Record<string, unknown>,
  ): Promise<Record<string, unknown>> {
    this.assertOperationAllowed(operation);
    const maxAttempts = IDEMPOTENT_OPS.has(operation) ? 2 : 1;

    for (let attempt = 1; attempt <= maxAttempts; attempt++) {
      const ts = String(Math.floor(this.now().getTime() / 1000));
      const nonce = this.nonceGenerator();
      const rawBody = JSON.stringify({
        ...payload,
        operation,
        storageClass: this.storageClass,
        organizationId: this.organizationId,
      });
      const bodyBytes = encoder.encode(rawBody);
      const bodyHash = await sha256Hex(bodyBytes);
      const canonical = ["POST", "/v1/storage", ts, nonce, this.keyId, bodyHash].join("\n");
      const signature = await hmacSha256Hex(this.secret, canonical);

      let res: Response;
      try {
        res = await this.fetchImpl(this.brokerEndpoint, {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "x-broker-key-id": this.keyId,
            "x-broker-timestamp": ts,
            "x-broker-nonce": nonce,
            "x-broker-signature": signature,
          },
          body: rawBody,
        });
      } catch {
        if (attempt < maxAttempts) continue;
        throw new StorageProviderError("Storage broker is unreachable.", 503, "broker_unreachable");
      }

      if ((res.status === 502 || res.status === 503) && attempt < maxAttempts) {
        continue;
      }

      const parsed = await res.json().catch(() => null) as Record<string, unknown> | null;
      if (!res.ok) {
        const code = typeof parsed?.code === "string" ? parsed.code : "broker_error";
        const msg = safeBrokerErrorMessage(parsed?.error, res.status);
        throw new StorageProviderError(msg, res.status, code);
      }
      if (!parsed || parsed.status !== "ok") {
        throw new StorageProviderError("Unexpected broker response.", 502, "invalid_broker_response");
      }
      return parsed;
    }

    throw new StorageProviderError("Storage broker is unreachable.", 503, "broker_unreachable");
  }

  async createUploadUrl(
    objectKey: string,
    contentType: string,
    ttlSeconds: number,
    _now?: Date,
    options: UploadUrlOptions = {},
  ): Promise<SignedUrl> {
    this.assertSafeKey(objectKey);
    const data = await this.call("presign_put", {
      objectKey,
      contentType,
      ttlSeconds,
      contentLengthBytes: options.contentLengthBytes,
    });
    return this.validateSignedUrl(data, "presign_put");
  }

  async createDownloadUrl(
    objectKey: string,
    ttlSeconds: number,
    _now?: Date,
    options: DownloadUrlOptions = {},
  ): Promise<SignedUrl> {
    this.assertSafeKey(objectKey);
    const data = await this.call("presign_get", {
      objectKey,
      ttlSeconds,
      contentType: options.responseContentType,
      responseContentDisposition: options.responseContentDisposition,
      responseCacheControl: options.responseCacheControl,
    });
    return this.validateSignedUrl(data, "presign_get");
  }

  async headObject(objectKey: string): Promise<ObjectHead | null> {
    this.assertSafeKey(objectKey);
    const data = await this.call("head", { objectKey });
    if (!data.head || typeof data.head !== "object") return null;
    const h = data.head as Record<string, unknown>;
    return {
      contentLength: Number(h.contentLength ?? 0),
      contentType: String(h.contentType ?? ""),
      etag: String(h.etag ?? ""),
      lastModified: typeof h.lastModified === "string" ? h.lastModified : null,
    };
  }

  async readRange(
    objectKey: string,
    startByte: number,
    endByte: number,
    options: ReadRangeOptions = {},
  ): Promise<Uint8Array | null> {
    this.assertSafeKey(objectKey);
    if (
      !Number.isInteger(startByte) || !Number.isInteger(endByte) ||
      startByte < 0 || endByte < startByte || (endByte - startByte + 1) > 65_536
    ) {
      throw new StorageProviderError("Invalid byte range.", 400, "invalid_read_range");
    }
    const data = await this.call("read_range", {
      objectKey,
      startByte,
      endByte,
      ifMatchEtag: options.ifMatchEtag,
    });
    if (typeof data.dataBase64 !== "string") return null;
    return base64ToBytes(data.dataBase64);
  }

  async readPrefix(
    objectKey: string,
    byteCount: number,
    options: ReadRangeOptions = {},
  ): Promise<Uint8Array | null> {
    const count = Math.max(1, Math.min(Math.floor(byteCount), 65_536));
    return await this.readRange(objectKey, 0, count - 1, options);
  }

  async copyObject(
    sourceKey: string,
    destinationKey: string,
    options: CopyObjectOptions = {},
  ): Promise<void> {
    this.assertSafeKey(sourceKey);
    this.assertSafeKey(destinationKey);
    const metadata = this.normalizeCopyMetadata(options);
    const payload: Record<string, unknown> = {
      sourceKey,
      destinationKey,
      contentType: options.contentType,
      ifMatchEtag: options.ifMatchEtag,
      ifNoneMatchStar: options.ifNoneMatchStar ?? true,
    };
    if (metadata.cacheControl !== undefined) {
      payload.cacheControl = metadata.cacheControl;
    }
    if (metadata.contentDisposition !== undefined) {
      payload.contentDisposition = metadata.contentDisposition;
    }
    await this.call("copy", payload);
  }

  async deleteObject(objectKey: string): Promise<void> {
    this.assertSafeKey(objectKey);
    await this.call("delete", { objectKey });
  }

  async listObjects(prefix: string): Promise<StoredObject[]> {
    this.assertSafePrefix(prefix);
    const data = await this.call("list_prefix", { prefix });
    if (!Array.isArray(data.objects)) return [];
    return data.objects.map((o) => {
      const row = o as Record<string, unknown>;
      return {
        key: String(row.key ?? ""),
        size: Number(row.size ?? 0),
        lastModified: typeof row.lastModified === "string" ? row.lastModified : null,
      };
    });
  }
}

/**
 * Per-request factory constructing a frozen, single-tenant, single-class
 * BrokerStorageProvider ONLY after caller JWT authentication and database
 * organization membership checks have completed.
 *
 * Zero shared mutable state across tenants; zero Deno.env reads; zero fallback
 * to direct S3/R2 credentials.
 */
export function createAuthorizedBrokerStorageProvider(
  context: AuthorizedTenantContext,
  config: BrokerFactoryConfig,
): BrokerStorageProvider {
  if (!context || context.authVerified !== true || !context.userId || !context.userId.trim()) {
    throw new StorageProviderError("Authenticated identity is required.", 401, "unauthenticated_tenant_context");
  }
  const normalizedRole = String(context.role ?? "").trim().toLowerCase();
  if (!normalizedRole || FORBIDDEN_CONTENT_ROLES.has(normalizedRole)) {
    throw new StorageProviderError("Caller role is not authorized for storage content access.", 403, "role_forbidden");
  }
  if (context.membershipVerified !== true) {
    throw new StorageProviderError("Organization membership has not been verified.", 403, "membership_not_verified");
  }
  if (!SAFE_ORG_ID.test(context.organizationId)) {
    throw new StorageProviderError("Invalid organization scope.", 400, "invalid_organization");
  }
  if (!BROKER_STORAGE_CLASS_SET.has(context.storageClass)) {
    throw new StorageProviderError("Invalid storage class.", 400, "invalid_storage_class");
  }
  if (
    context.requestedOrganizationId !== undefined &&
    context.requestedOrganizationId !== context.organizationId
  ) {
    throw new StorageProviderError("Requested organization does not match verified tenant scope.", 403, "tenant_mismatch");
  }
  if (
    context.requestedStorageClass !== undefined &&
    context.requestedStorageClass !== context.storageClass
  ) {
    throw new StorageProviderError("Requested storage class does not match verified route.", 403, "storage_class_mismatch");
  }

  return new BrokerStorageProvider({
    ...config,
    organizationId: context.organizationId,
    storageClass: context.storageClass,
    bucketKey: context.bucketKey,
  });
}

export interface AuthorizedReconcileContext {
  authVerified: boolean;
  userId: string;
  role: string;
  organizationId: string;
  storageClass: "portfolio" | "private_media";
  bucketKey: string;
  requestedOrganizationId?: string;
}

/**
 * Dedicated least-privilege reconciliation adapter for platform admins (B2.20M).
 *
 * Strictly separate from createAuthorizedBrokerStorageProvider so
 * FORBIDDEN_CONTENT_ROLES remains intact on every content path:
 *   * Hardcodes allowedOperations = ["list_prefix"] only (zero read/write/delete).
 *   * Allows only "portfolio" or "private_media" (never private_document or id_scan).
 *   * Restricts listObjects() to the exact tenant root prefix `shops/${orgId}/`.
 */
export function createBrokerReconcileProvider(
  context: AuthorizedReconcileContext,
  config: BrokerFactoryConfig,
): StorageProvider {
  if (!context || context.authVerified !== true || !context.userId || !context.userId.trim()) {
    throw new StorageProviderError("Authenticated identity is required.", 401, "unauthenticated_reconcile_context");
  }
  const normalizedRole = String(context.role ?? "").trim().toLowerCase();
  if (!FORBIDDEN_CONTENT_ROLES.has(normalizedRole)) {
    throw new StorageProviderError("Only platform admins may use the reconciliation identity.", 403, "role_forbidden");
  }
  if (!SAFE_ORG_ID.test(context.organizationId)) {
    throw new StorageProviderError("Invalid organization scope.", 400, "invalid_organization");
  }
  if (
    context.requestedOrganizationId !== undefined &&
    context.requestedOrganizationId !== context.organizationId
  ) {
    throw new StorageProviderError("Requested organization does not match verified reconcile scope.", 403, "tenant_mismatch");
  }
  if (context.storageClass !== "portfolio" && context.storageClass !== "private_media") {
    throw new StorageProviderError("Reconciliation identity cannot access this storage class.", 403, "storage_class_mismatch");
  }

  const inner = new BrokerStorageProvider({
    ...config,
    organizationId: context.organizationId,
    storageClass: context.storageClass,
    bucketKey: context.bucketKey,
    allowedOperations: ["list_prefix"],
  });
  const allowedPrefix = `shops/${context.organizationId}/`;
  const deny = (op: string): never => {
    throw new StorageProviderError(
      `Operation '${op}' is not allowed for the reconciliation identity.`,
      403,
      "operation_forbidden",
    );
  };

  const provider: StorageProvider = {
    providerType: inner.providerType,
    bucketKey: inner.bucketKey,
    createUploadUrl: async () => deny("presign_put"),
    createDownloadUrl: async () => deny("presign_get"),
    headObject: async () => deny("head"),
    readRange: async () => deny("read_range"),
    readPrefix: async () => deny("read_prefix"),
    copyObject: async () => deny("copy"),
    deleteObject: async () => deny("delete"),
    async listObjects(prefix: string): Promise<StoredObject[]> {
      if (prefix !== allowedPrefix) {
        throw new StorageProviderError("Reconciliation prefix must match organization root exactly.", 403, "invalid_prefix");
      }
      return await inner.listObjects(prefix);
    },
  };
  return Object.freeze(provider);
}
