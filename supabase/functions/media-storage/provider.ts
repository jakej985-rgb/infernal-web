// Storage provider abstraction. Cloudflare R2 is the initial provider and uses
// the S3-compatible API. Google Drive, Microsoft OneDrive and other providers
// can be added by implementing StorageProvider and registering a factory here.
// The Flutter app only talks to the media-storage Edge Function, so adding a
// provider never changes UI code.

import { presignUrl, signRequest, uriEncode } from "./sigv4.ts";
import type { SignedUrl } from "./sigv4.ts";

export type EnvGetter = (name: string) => string | undefined;

export class StorageProviderError extends Error {
  status: number;
  code: string;

  constructor(message: string, status = 502, code = "storage_provider_error") {
    super(message);
    this.name = "StorageProviderError";
    this.status = status;
    this.code = code;
  }
}

export type ObjectHead = {
  contentLength: number;
  contentType: string;
  etag: string;
  lastModified: string | null;
};

export type StoredObject = {
  key: string;
  size: number;
  lastModified: string | null;
};

export interface StorageProvider {
  readonly providerType: string;
  createUploadUrl(
    objectKey: string,
    contentType: string,
    ttlSeconds: number,
    now?: Date,
  ): Promise<SignedUrl>;
  createDownloadUrl(
    objectKey: string,
    ttlSeconds: number,
    now?: Date,
  ): Promise<SignedUrl>;
  headObject(objectKey: string): Promise<ObjectHead | null>;
  readPrefix(objectKey: string, byteCount: number): Promise<Uint8Array | null>;
  copyObject(
    sourceKey: string,
    destinationKey: string,
    options?: { ifMatchEtag?: string; contentType?: string },
  ): Promise<void>;
  deleteObject(objectKey: string): Promise<void>;
  listObjects(prefix: string): Promise<StoredObject[]>;
}

export type R2Config = {
  accountId: string;
  accessKeyId: string;
  secretAccessKey: string;
  bucket: string;
  endpoint: string;
};

function trimmed(env: EnvGetter, name: string): string {
  return (env(name) ?? "").trim();
}

export function loadR2Config(env: EnvGetter): R2Config | null {
  const accountId = trimmed(env, "R2_ACCOUNT_ID");
  const accessKeyId = trimmed(env, "R2_ACCESS_KEY_ID");
  const secretAccessKey = trimmed(env, "R2_SECRET_ACCESS_KEY");
  const bucket = trimmed(env, "R2_BUCKET_NAME");
  if (!accountId || !accessKeyId || !secretAccessKey || !bucket) return null;
  const endpoint = (trimmed(env, "R2_ENDPOINT") ||
    `https://${accountId}.r2.cloudflarestorage.com`).replace(/\/+$/, "");
  if (!/^https:\/\//.test(endpoint)) {
    throw new StorageProviderError("R2_ENDPOINT must be an https URL.", 500, "storage_misconfigured");
  }
  return { accountId, accessKeyId, secretAccessKey, bucket, endpoint };
}

function decodeXml(value: string): string {
  return value
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'")
    .replace(/&amp;/g, "&");
}

function firstTag(xml: string, tag: string): string | null {
  const match = xml.match(new RegExp(`<${tag}>([\\s\\S]*?)</${tag}>`));
  return match ? decodeXml(match[1]) : null;
}

function parseListObjects(xml: string): StoredObject[] {
  const objects: StoredObject[] = [];
  const contents = xml.match(/<Contents>[\s\S]*?<\/Contents>/g) ?? [];
  for (const block of contents) {
    const key = firstTag(block, "Key");
    if (!key) continue;
    const size = Number(firstTag(block, "Size") ?? "0");
    objects.push({
      key,
      size: Number.isFinite(size) ? size : 0,
      lastModified: firstTag(block, "LastModified"),
    });
  }
  return objects;
}

/**
 * S3-compatible provider using AWS Signature Version 4. Used for Cloudflare
 * R2 (initial provider) and future S3-compatible providers.
 */
export class S3CompatibleStorageProvider implements StorageProvider {
  readonly providerType: string;
  private readonly config: R2Config;
  private readonly fetchImpl: typeof fetch;

  constructor(
    providerType: string,
    config: R2Config,
    fetchImpl: typeof fetch = fetch,
  ) {
    this.providerType = providerType;
    this.config = config;
    this.fetchImpl = fetchImpl;
  }

  private credentials() {
    return {
      accessKeyId: this.config.accessKeyId,
      secretAccessKey: this.config.secretAccessKey,
      region: "auto",
      service: "s3",
    };
  }

  private objectUrl(key: string): URL {
    if (!key || key.startsWith("/") || key.includes("..")) {
      throw new StorageProviderError("Invalid storage object key.", 400, "invalid_object_key");
    }
    return new URL(
      `${this.config.endpoint}/${uriEncode(this.config.bucket)}/${uriEncode(key, false)}`,
    );
  }

  private bucketUrl(): URL {
    return new URL(`${this.config.endpoint}/${uriEncode(this.config.bucket)}`);
  }

  private async signedFetch(
    method: string,
    url: URL,
    headers: Record<string, string> = {},
    body?: Uint8Array,
  ): Promise<Response> {
    const signedHeaders = await signRequest({
      method,
      url,
      headers,
      body,
      credentials: this.credentials(),
    });
    let response: Response;
    try {
      response = await this.fetchImpl(url.toString(), {
        method,
        headers: signedHeaders,
        body: body ? (body as unknown as BodyInit) : undefined,
      });
    } catch (_error) {
      throw new StorageProviderError(
        "Could not reach the storage provider.",
        502,
        "storage_unreachable",
      );
    }
    return response;
  }

  async createUploadUrl(
    objectKey: string,
    contentType: string,
    ttlSeconds: number,
    now?: Date,
  ): Promise<SignedUrl> {
    return await presignUrl({
      method: "PUT",
      url: this.objectUrl(objectKey),
      headers: { "content-type": contentType },
      credentials: this.credentials(),
      expiresSeconds: ttlSeconds,
      now,
    });
  }

  async createDownloadUrl(
    objectKey: string,
    ttlSeconds: number,
    now?: Date,
  ): Promise<SignedUrl> {
    return await presignUrl({
      method: "GET",
      url: this.objectUrl(objectKey),
      credentials: this.credentials(),
      expiresSeconds: ttlSeconds,
      now,
    });
  }

  async headObject(objectKey: string): Promise<ObjectHead | null> {
    const response = await this.signedFetch("HEAD", this.objectUrl(objectKey));
    if (response.status === 404) return null;
    if (!response.ok) {
      throw new StorageProviderError(
        `Storage metadata check failed (${response.status}).`,
        502,
        "storage_head_failed",
      );
    }
    const contentLength = Number(response.headers.get("content-length") ?? "0");
    return {
      contentLength: Number.isFinite(contentLength) ? contentLength : 0,
      contentType: (response.headers.get("content-type") ?? "").toLowerCase(),
      etag: response.headers.get("etag") ?? "",
      lastModified: response.headers.get("last-modified"),
    };
  }

  async readPrefix(objectKey: string, byteCount: number): Promise<Uint8Array | null> {
    const count = Math.max(1, Math.min(byteCount, 256));
    const response = await this.signedFetch("GET", this.objectUrl(objectKey), {
      range: `bytes=0-${count - 1}`,
    });
    if (response.status === 404) return null;
    if (!response.ok) {
      throw new StorageProviderError(
        `Storage content check failed (${response.status}).`,
        502,
        "storage_read_failed",
      );
    }
    return new Uint8Array(await response.arrayBuffer());
  }

  async copyObject(
    sourceKey: string,
    destinationKey: string,
    options: { ifMatchEtag?: string; contentType?: string } = {},
  ): Promise<void> {
    // Use the source object's current URL; object keys are validated by
    // objectUrl(). The copy is conditional on the ETag seen during
    // verification so a client cannot swap the staged bytes during finalize.
    this.objectUrl(sourceKey);
    const headers: Record<string, string> = {
      "x-amz-copy-source": `/${uriEncode(this.config.bucket)}/${uriEncode(sourceKey, false)}`,
    };
    if (options.ifMatchEtag) {
      headers["x-amz-copy-source-if-match"] = options.ifMatchEtag;
    }
    if (options.contentType) {
      headers["content-type"] = options.contentType;
      headers["x-amz-metadata-directive"] = "REPLACE";
    }
    const response = await this.signedFetch("PUT", this.objectUrl(destinationKey), headers);
    const body = await response.text().catch(() => "");
    if (response.status === 412) {
      throw new StorageProviderError(
        "The staged object changed during verification.",
        409,
        "copy_precondition_failed",
      );
    }
    if (!response.ok || /<Error>/.test(body)) {
      throw new StorageProviderError(
        `Storage copy failed (${response.status}).`,
        502,
        "storage_copy_failed",
      );
    }
  }

  async deleteObject(objectKey: string): Promise<void> {
    const response = await this.signedFetch("DELETE", this.objectUrl(objectKey));
    if (response.status === 404 || response.ok) return;
    throw new StorageProviderError(
      `Storage delete failed (${response.status}).`,
      502,
      "storage_delete_failed",
    );
  }

  async listObjects(prefix: string): Promise<StoredObject[]> {
    const objects: StoredObject[] = [];
    let continuationToken: string | null = null;
    const maxPages = 1000;
    for (let page = 0; page < maxPages; page++) {
      const url = this.bucketUrl();
      url.searchParams.set("list-type", "2");
      url.searchParams.set("prefix", prefix);
      url.searchParams.set("max-keys", "1000");
      if (continuationToken) {
        url.searchParams.set("continuation-token", continuationToken);
      }
      const response = await this.signedFetch("GET", url);
      if (!response.ok) {
        throw new StorageProviderError(
          `Storage object listing failed (${response.status}).`,
          502,
          "storage_list_failed",
        );
      }
      const xml = await response.text();
      objects.push(...parseListObjects(xml));
      const truncated = (firstTag(xml, "IsTruncated") ?? "false").toLowerCase() === "true";
      if (!truncated) return objects;
      continuationToken = firstTag(xml, "NextContinuationToken");
      if (!continuationToken) {
        throw new StorageProviderError(
          "Storage object listing was incomplete.",
          502,
          "storage_list_incomplete",
        );
      }
    }
    throw new StorageProviderError(
      "Storage object listing was incomplete.",
      502,
      "storage_list_incomplete",
    );
  }
}

export type ProviderRegistry = {
  get(providerType: string): StorageProvider | null;
  configured: boolean;
};

/**
 * Builds the provider registry from server-side secrets. R2 credentials are
 * read from Edge Function secrets only. Future providers (Google Drive,
 * OneDrive, another S3-compatible vendor) plug in here.
 */
export function createProviderRegistry(
  env: EnvGetter,
  fetchImpl: typeof fetch = fetch,
): ProviderRegistry {
  const r2Config = loadR2Config(env);
  const r2Provider = r2Config
    ? new S3CompatibleStorageProvider("cloudflare_r2", r2Config, fetchImpl)
    : null;

  return {
    configured: Boolean(r2Provider),
    get(providerType: string): StorageProvider | null {
      const type = String(providerType ?? "").trim().toLowerCase();
      if (type === "cloudflare_r2") return r2Provider;
      // Other S3-compatible storage providers can use the same S3 adapter once
      // their own server-side configuration is added.
      if (type === "s3_compatible") return r2Provider;
      // google_drive and onedrive are extension points and are not implemented.
      return null;
    },
  };
}
