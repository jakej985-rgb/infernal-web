// Isolated provider registry for media-storage ONLY.
// Reads ONLY R2_* secrets. NEVER reads R2_DOCS_* or R2_ID_SCANS_*.
//
// HONEST LIMITATION: Supabase Edge Function secrets are project-wide inside
// Deno.env. Separate registries provide code-level isolation only — NOT
// runtime isolation against a compromised peer function. See
// workers/r2-signing-broker/ for the credential-isolating Worker broker design.

import {
  loadS3BucketConfig,
  S3CompatibleStorageProvider,
  StorageProviderError,
} from "../shared/storage/provider.ts";
import type {
  CopyObjectOptions,
  DownloadUrlOptions,
  EnvGetter,
  ObjectHead,
  ReadRangeOptions,
  S3BucketConfig,
  StorageProvider,
  StoredObject,
  UploadUrlOptions,
} from "../shared/storage/provider.ts";
import type { BucketRegistry } from "../shared/storage/routing.ts";

export {
  loadS3BucketConfig,
  S3CompatibleStorageProvider,
  StorageProviderError,
};
export type {
  CopyObjectOptions,
  DownloadUrlOptions,
  EnvGetter,
  ObjectHead,
  ReadRangeOptions,
  S3BucketConfig,
  StorageProvider,
  StoredObject,
  UploadUrlOptions,
};

export type R2Config = {
  accountId: string;
  accessKeyId: string;
  secretAccessKey: string;
  bucket: string;
  endpoint: string;
  region?: string;
  bucketKey?: string;
};

export function loadR2Config(env: EnvGetter): S3BucketConfig | null {
  return loadS3BucketConfig(env, "R2", { bucketKey: "private_media" });
}

export type ProviderRegistry = BucketRegistry & {
  get(providerType: string, bucketKey?: string): StorageProvider | null;
  configured: boolean;
};

export function createProviderRegistry(
  env: EnvGetter,
  fetchImpl: typeof fetch = fetch,
): ProviderRegistry {
  const r2Config = loadR2Config(env);
  const r2Provider = r2Config
    ? new S3CompatibleStorageProvider("cloudflare_r2", r2Config, fetchImpl)
    : null;

  const buckets = new Map<string, StorageProvider>();
  if (r2Provider) {
    buckets.set("private_media", r2Provider);
  }

  return {
    configured: Boolean(r2Provider),
    get(providerType: string, bucketKey?: string): StorageProvider | null {
      const type = String(providerType ?? "").trim().toLowerCase();
      if (type !== "cloudflare_r2" && type !== "s3_compatible") {
        return null;
      }
      if (!bucketKey) return r2Provider;
      return buckets.get(bucketKey) ?? null;
    },
    listBucketKeys() {
      return [...buckets.keys()];
    },
  };
}
