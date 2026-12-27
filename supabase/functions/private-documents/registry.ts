// Isolated R2 bucket registry for private-documents ONLY.
// Reads ONLY R2_DOCS_* secrets. Never references R2_ID_SCANS_* or R2_* media vars.
//
// HONEST LIMITATION: Supabase Edge Function secrets are project-wide inside
// Deno.env. Separate registries prevent accidental cross-bucket routing inside
// this function, NOT runtime isolation against a compromised peer function.
// See workers/r2-signing-broker/ for the credential-isolating Worker broker design.

import { loadS3BucketConfig, S3CompatibleStorageProvider } from "../shared/storage/provider.ts";
import type { EnvGetter, StorageProvider } from "../shared/storage/provider.ts";
import type { BucketRegistry } from "../shared/storage/routing.ts";

export function createPrivateDocsRegistry(
  env: EnvGetter,
  options: { fetchImpl?: typeof fetch; allowInsecureLocalhost?: boolean } = {},
): BucketRegistry {
  const buckets = new Map<string, StorageProvider>();
  const primary = loadS3BucketConfig(env, "R2_DOCS", {
    bucketKey: "private_document",
    allowInsecureLocalhost: options.allowInsecureLocalhost,
  });
  if (primary) {
    buckets.set("private_document", new S3CompatibleStorageProvider("cloudflare_r2", primary, options.fetchImpl));
  }

  return {
    get(providerType: string, bucketKey: string): StorageProvider | null {
      const normalized = providerType.trim().toLowerCase();
      if (normalized !== "cloudflare_r2" && normalized !== "s3_compatible") return null;
      return buckets.get(bucketKey) ?? null;
    },
    listBucketKeys() {
      return [...buckets.keys()];
    },
  };
}
