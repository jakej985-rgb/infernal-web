// Shop-owned S3-compatible / BYO Cloudflare R2 portfolio storage adapter.
// Reuses the repo's pure Web Crypto SigV4 signer — zero platform R2 secrets.

import { signRequest, uriEncode } from "../storage/sigv4.ts";
import {
  buildPortfolioFileName,
  buildPortfolioFolderSegments,
  extensionForContentType,
  validateExternalS3Endpoint,
  validateS3BucketName,
  validateS3Prefix,
  validateS3Region,
} from "./security.ts";
import { PortfolioAdapterError } from "./types.ts";
import type {
  ExternalPortfolioProvider,
  FetchLike,
  PortfolioDownloadedImage,
  PortfolioTestResult,
  PortfolioUploadInput,
  PortfolioUploadResult,
  S3PortfolioConfig,
} from "./types.ts";

export class S3PortfolioAdapter implements ExternalPortfolioProvider {
  readonly providerType = "s3_compatible" as const;
  private readonly endpoint: string;
  private readonly bucket: string;
  private readonly region: string;
  private readonly prefix: string;
  private readonly accessKeyId: string;
  private readonly secretAccessKey: string;
  private readonly fetchFn: FetchLike;

  constructor(config: S3PortfolioConfig, fetchFn: FetchLike = fetch) {
    this.endpoint = validateExternalS3Endpoint(config.endpoint);
    this.bucket = validateS3BucketName(config.bucket);
    this.region = validateS3Region(config.region);
    this.prefix = validateS3Prefix(config.prefix);
    this.accessKeyId = config.accessKeyId.trim();
    this.secretAccessKey = config.secretAccessKey.trim();
    if (!this.accessKeyId || !this.secretAccessKey) {
      throw new PortfolioAdapterError(
        "S3 access key ID and secret access key are required.",
        400,
        "invalid_credentials",
      );
    }
    this.fetchFn = fetchFn;
  }

  private credentials() {
    return {
      accessKeyId: this.accessKeyId,
      secretAccessKey: this.secretAccessKey,
      region: this.region,
      service: "s3",
    };
  }

  private objectUrl(key: string): URL {
    if (!key || key.startsWith("/") || key.includes("..") || /[\u0000-\u001f\u007f]/.test(key)) {
      throw new PortfolioAdapterError("Invalid portfolio object key.", 400, "invalid_object_key");
    }
    return new URL(`${this.endpoint}/${uriEncode(this.bucket)}/${uriEncode(key, false)}`);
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
      return await this.fetchFn(url.toString(), {
        method,
        headers: signedHeaders,
        body: body ? (body as unknown as BodyInit) : undefined,
        redirect: "error",
      });
    } catch {
      throw new PortfolioAdapterError(
        "Could not reach the configured S3 endpoint.",
        502,
        "external_unreachable",
      );
    }
  }

  async testConnection(): Promise<PortfolioTestResult> {
    const url = new URL(`${this.endpoint}/${uriEncode(this.bucket)}`);
    url.searchParams.set("list-type", "2");
    url.searchParams.set("max-keys", "1");
    if (this.prefix) url.searchParams.set("prefix", `${this.prefix}/`);

    const res = await this.signedFetch("GET", url);
    if (!res.ok) {
      throw new PortfolioAdapterError(
        `S3 bucket probe failed (${res.status}). Check endpoint, bucket, region, and keys.`,
        res.status === 403 || res.status === 401 ? 403 : 502,
        "external_probe_failed",
      );
    }
    return {
      accountLabel: `${this.bucket} (${new URL(this.endpoint).hostname})`,
      folderId: this.prefix || undefined,
      quota: { totalBytes: null, usedBytes: null, remainingBytes: null },
    };
  }

  async upload(input: PortfolioUploadInput): Promise<PortfolioUploadResult> {
    const ext = extensionForContentType(input.contentType);
    const base = this.prefix ? `${this.prefix}/` : "";
    const segments = buildPortfolioFolderSegments({
      clientId: input.clientId,
      clientName: input.clientName,
      assetType: input.assetType,
    });
    const fileName = buildPortfolioFileName({
      id: input.id,
      clientId: input.clientId,
      clientName: input.clientName,
      title: input.title,
      uploadDate: input.uploadDate,
      ext,
    });
    const objectKey = `${base}shops/${input.orgId}/portfolio/${segments.join("/")}/${fileName}`;
    const url = this.objectUrl(objectKey);

    const res = await this.signedFetch(
      "PUT",
      url,
      {
        "Content-Type": input.contentType,
        "Cache-Control": "private, max-age=300",
      },
      input.bytes,
    );
    if (!res.ok) {
      throw new PortfolioAdapterError(
        `Failed to upload portfolio image to S3 bucket (${res.status}).`,
        502,
        "external_upload_failed",
      );
    }
    return {
      externalObjectId: objectKey,
      folderId: this.prefix || undefined,
    };
  }

  async download(externalObjectId: string): Promise<PortfolioDownloadedImage> {
    const url = this.objectUrl(externalObjectId);
    const res = await this.signedFetch("GET", url);
    if (res.status === 404) {
      throw new PortfolioAdapterError("Portfolio image not found in S3 bucket.", 404, "not_found");
    }
    if (!res.ok) {
      throw new PortfolioAdapterError(
        `Failed to load portfolio image from S3 bucket (${res.status}).`,
        502,
        "external_download_failed",
      );
    }
    const bytes = new Uint8Array(await res.arrayBuffer());
    const contentType = res.headers.get("content-type")?.split(";")[0]?.trim() ||
      "application/octet-stream";
    return { bytes, contentType };
  }

  async deleteObject(externalObjectId: string): Promise<void> {
    const url = this.objectUrl(externalObjectId);
    const res = await this.signedFetch("DELETE", url);
    if (res.status === 404) return;
    if (!res.ok) {
      throw new PortfolioAdapterError(
        `Failed to delete portfolio image from S3 bucket (${res.status}).`,
        502,
        "external_delete_failed",
      );
    }
  }
}
