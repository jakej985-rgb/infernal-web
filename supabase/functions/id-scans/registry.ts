// Isolated R2 bucket registry for id-scans ONLY.
// Reads ONLY R2_ID_SCANS_* secrets. Never references R2_* or R2_DOCS_* vars.
//
// HONEST LIMITATION: Supabase Edge Function secrets are project-wide inside
// Deno.env. Separate registries provide code-level isolation only — NOT
// runtime isolation against a compromised peer Edge Function in the same
// Supabase project. See workers/r2-signing-broker/ for the credential-isolating
// Cloudflare Worker broker architecture.

import { loadS3BucketConfig, S3CompatibleStorageProvider } from "../shared/storage/provider.ts";
import type { EnvGetter, StorageProvider } from "../shared/storage/provider.ts";
import type { BucketRegistry } from "../shared/storage/routing.ts";

export function createIdScansRegistry(
  env: EnvGetter,
  options: { fetchImpl?: typeof fetch; allowInsecureLocalhost?: boolean } = {},
): BucketRegistry {
  const buckets = new Map<string, StorageProvider>();
  const primary = loadS3BucketConfig(env, "R2_ID_SCANS", {
    bucketKey: "id_scan",
    allowInsecureLocalhost: options.allowInsecureLocalhost,
  });
  if (primary) {
    buckets.set("id_scan", new S3CompatibleStorageProvider("cloudflare_r2", primary, options.fetchImpl));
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
