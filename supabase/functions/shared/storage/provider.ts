// Pure S3-compatible storage provider using AWS Signature Version 4.
// Zero implicit Deno.env reads — callers inject credentials explicitly via
// loadS3BucketConfig(env, prefix, options) inside their own isolated registry.

import { presignUrl, signRequest, uriEncode } from "./sigv4.ts";
import type { SignedUrl } from "./sigv4.ts";

export type EnvGetter = (name: string) => string | undefined;

export const MAX_RANGE_READ_BYTES = 65536;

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

export type UploadUrlOptions = {
  /** Signed Content-Length enforces exact byte size at upload time (V-05). */
  contentLengthBytes?: number;
};

export type DownloadUrlOptions = {
  responseContentDisposition?: string;
  responseCacheControl?: string;
  responseContentType?: string;
};

export type ReadRangeOptions = {
  ifMatchEtag?: string;
};

export type CopyObjectOptions = {
  ifMatchEtag?: string;
  contentType?: string;
  cacheControl?: string;
  contentDisposition?: string;
  ifNoneMatchStar?: boolean;
};

export interface StorageProvider {
  readonly providerType: string;
  readonly bucketKey: string;
  createUploadUrl(
    objectKey: string,
    contentType: string,
    ttlSeconds: number,
    now?: Date,
    options?: UploadUrlOptions,
  ): Promise<SignedUrl>;
  createDownloadUrl(
    objectKey: string,
    ttlSeconds: number,
    now?: Date,
    options?: DownloadUrlOptions,
  ): Promise<SignedUrl>;
  headObject(objectKey: string): Promise<ObjectHead | null>;
  readRange(
    objectKey: string,
    startByte: number,
    endByte: number,
    options?: ReadRangeOptions,
  ): Promise<Uint8Array | null>;
  readPrefix(
    objectKey: string,
    byteCount: number,
    options?: ReadRangeOptions,
  ): Promise<Uint8Array | null>;
  copyObject(
    sourceKey: string,
    destinationKey: string,
    options?: CopyObjectOptions,
  ): Promise<void>;
  deleteObject(objectKey: string): Promise<void>;
  listObjects(prefix: string): Promise<StoredObject[]>;
}

export type S3BucketConfig = {
  accountId: string;
  accessKeyId: string;
  secretAccessKey: string;
  bucket: string;
  endpoint: string;
  region: string;
  bucketKey: string;
  supportsResponseHeaderOverrides?: boolean;
};

function trimmed(env: EnvGetter, name: string): string {
  return (env(name) ?? "").trim();
}

/**
 * Loads an S3-compatible/R2 bucket config from an explicit env prefix with ZERO
 * fallback to any other namespace (e.g. "R2", "R2_DOCS", "R2_ID_SCANS").
 */
export function loadS3BucketConfig(
  env: EnvGetter,
  prefix: string,
  options: {
    bucketKey: string;
    allowInsecureLocalhost?: boolean;
    supportsResponseHeaderOverrides?: boolean;
  },
): S3BucketConfig | null {
  const accountId = trimmed(env, `${prefix}_ACCOUNT_ID`);
  const accessKeyId = trimmed(env, `${prefix}_ACCESS_KEY_ID`);
  const secretAccessKey = trimmed(env, `${prefix}_SECRET_ACCESS_KEY`);
  const bucket = trimmed(env, `${prefix}_BUCKET_NAME`);
  if (!accountId || !accessKeyId || !secretAccessKey || !bucket) return null;

  const endpoint = (
    trimmed(env, `${prefix}_ENDPOINT`) ||
    `https://${accountId}.r2.cloudflarestorage.com`
  ).replace(/\/+$/, "");

  let parsed: URL;
  try {
    parsed = new URL(endpoint);
  } catch {
    throw new StorageProviderError(`${prefix}_ENDPOINT must be a valid URL.`, 500, "storage_misconfigured");
  }

  const isLocalHttp = options.allowInsecureLocalhost === true &&
    parsed.protocol === "http:" &&
    (parsed.hostname === "127.0.0.1" || parsed.hostname === "localhost" || parsed.hostname === "[::1]");

  if (parsed.protocol !== "https:" && !isLocalHttp) {
    throw new StorageProviderError(`${prefix}_ENDPOINT must be an https URL.`, 500, "storage_misconfigured");
  }
  if (parsed.username || parsed.password) {
    throw new StorageProviderError(`${prefix}_ENDPOINT must not include credentials.`, 500, "storage_misconfigured");
  }

  const region = trimmed(env, `${prefix}_REGION`) || "auto";

  return {
    accountId,
    accessKeyId,
    secretAccessKey,
    bucket,
    endpoint,
    region,
    bucketKey: options.bucketKey,
    supportsResponseHeaderOverrides: options.supportsResponseHeaderOverrides ?? true,
  };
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

export class S3CompatibleStorageProvider implements StorageProvider {
  readonly providerType: string;
  readonly bucketKey: string;
  private readonly config: S3BucketConfig;
  private readonly fetchImpl: typeof fetch;

  constructor(
    providerType: string,
    config: S3BucketConfig,
    fetchImpl: typeof fetch = fetch,
  ) {
    this.providerType = providerType;
    this.bucketKey = config.bucketKey;
    this.config = config;
    this.fetchImpl = fetchImpl;
  }

  private credentials() {
    return {
      accessKeyId: this.config.accessKeyId,
      secretAccessKey: this.config.secretAccessKey,
      region: this.config.region || "auto",
      service: "s3",
    };
  }

  private objectUrl(key: string): URL {
    if (!key || key.startsWith("/") || key.includes("..") || /[\u0000-\u001f\u007f]/.test(key)) {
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
    try {
      return await this.fetchImpl(url.toString(), {
        method,
        headers: signedHeaders,
        body: body ? (body as unknown as BodyInit) : undefined,
      });
    } catch {
      throw new StorageProviderError(
        "Could not reach the storage provider.",
        502,
        "storage_unreachable",
      );
    }
  }

  async createUploadUrl(
    objectKey: string,
    contentType: string,
    ttlSeconds: number,
    now?: Date,
    options: UploadUrlOptions = {},
  ): Promise<SignedUrl> {
    const headers: Record<string, string> = { "content-type": contentType };
    if (options.contentLengthBytes !== undefined) {
      if (!Number.isInteger(options.contentLengthBytes) || options.contentLengthBytes <= 0) {
        throw new StorageProviderError("Invalid content length.", 400, "invalid_content_length");
      }
      headers["content-length"] = String(options.contentLengthBytes);
    }
    return await presignUrl({
      method: "PUT",
      url: this.objectUrl(objectKey),
      headers,
      credentials: this.credentials(),
      expiresSeconds: ttlSeconds,
      now,
    });
  }

  async createDownloadUrl(
    objectKey: string,
    ttlSeconds: number,
    now?: Date,
    options: DownloadUrlOptions = {},
  ): Promise<SignedUrl> {
    const queryParams: Record<string, string> = {};
    if (this.config.supportsResponseHeaderOverrides !== false) {
      if (options.responseContentDisposition) {
        queryParams["response-content-disposition"] = options.responseContentDisposition;
      }
      if (options.responseCacheControl) {
        queryParams["response-cache-control"] = options.responseCacheControl;
      }
      if (options.responseContentType) {
        queryParams["response-content-type"] = options.responseContentType;
      }
    }
    return await presignUrl({
      method: "GET",
      url: this.objectUrl(objectKey),
      queryParams,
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

  async readRange(
    objectKey: string,
    startByte: number,
    endByte: number,
    options: ReadRangeOptions = {},
  ): Promise<Uint8Array | null> {
    if (
      !Number.isInteger(startByte) || !Number.isInteger(endByte) ||
      startByte < 0 || endByte < startByte
    ) {
      throw new StorageProviderError("Invalid byte range.", 400, "invalid_read_range");
    }
    const expectedLen = endByte - startByte + 1;
    if (expectedLen > MAX_RANGE_READ_BYTES) {
      throw new StorageProviderError("Requested byte range is too large.", 400, "invalid_read_range");
    }

    const headers: Record<string, string> = {
      range: `bytes=${startByte}-${endByte}`,
    };
    if (options.ifMatchEtag) {
      headers["if-match"] = options.ifMatchEtag;
    }

    const response = await this.signedFetch("GET", this.objectUrl(objectKey), headers);
    if (response.status === 404) return null;
    if (response.status === 412) {
      throw new StorageProviderError(
        "The staged object changed during verification.",
        409,
        "read_precondition_failed",
      );
    }
    if (response.status === 416) {
      throw new StorageProviderError(
        "Requested byte range could not be satisfied.",
        416,
        "storage_range_not_satisfiable",
      );
    }
    if (!response.ok) {
      throw new StorageProviderError(
        `Storage content check failed (${response.status}).`,
        502,
        "storage_read_failed",
      );
    }

    // Fail closed if an S3 endpoint ignores Range and returns a huge 200 body.
    if (response.status === 200) {
      const lengthHeader = Number(response.headers.get("content-length") ?? "NaN");
      if (Number.isFinite(lengthHeader) && lengthHeader > endByte + 1 && lengthHeader > MAX_RANGE_READ_BYTES) {
        await response.body?.cancel().catch(() => {});
        throw new StorageProviderError(
          "Storage provider ignored the byte-range request.",
          502,
          "storage_range_unsupported",
        );
      }
      const bytes = new Uint8Array(await response.arrayBuffer());
      if (bytes.length > MAX_RANGE_READ_BYTES && endByte >= MAX_RANGE_READ_BYTES) {
        throw new StorageProviderError(
          "Storage provider ignored the byte-range request.",
          502,
          "storage_range_unsupported",
        );
      }
      return bytes.slice(startByte, Math.min(bytes.length, endByte + 1));
    }

    const bytes = new Uint8Array(await response.arrayBuffer());
    return bytes.length > expectedLen ? bytes.slice(0, expectedLen) : bytes;
  }

  async readPrefix(
    objectKey: string,
    byteCount: number,
    options: ReadRangeOptions = {},
  ): Promise<Uint8Array | null> {
    const count = Math.max(1, Math.min(Math.floor(byteCount), MAX_RANGE_READ_BYTES));
    return await this.readRange(objectKey, 0, count - 1, options);
  }

  async copyObject(
    sourceKey: string,
    destinationKey: string,
    options: CopyObjectOptions = {},
  ): Promise<void> {
    this.objectUrl(sourceKey);
    if ((options.cacheControl || options.contentDisposition) && !options.contentType) {
      throw new StorageProviderError(
        "contentType is required when overriding object metadata during copy.",
        400,
        "invalid_copy_options",
      );
    }

    const headers: Record<string, string> = {
      "x-amz-copy-source": `/${uriEncode(this.config.bucket)}/${uriEncode(sourceKey, false)}`,
    };
    if (options.ifMatchEtag) {
      headers["x-amz-copy-source-if-match"] = options.ifMatchEtag;
    }
    if (options.ifNoneMatchStar) {
      headers["if-none-match"] = "*";
    }
    if (options.contentType) {
      headers["content-type"] = options.contentType;
      headers["x-amz-metadata-directive"] = "REPLACE";
    }
    if (options.cacheControl) {
      headers["cache-control"] = options.cacheControl;
    }
    if (options.contentDisposition) {
      headers["content-disposition"] = options.contentDisposition;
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
