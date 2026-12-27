// Server-controlled storage-class routing & immutable provider resolution.
//
// Zero Deno.env reads. Each Edge Function passes its own isolated
// BucketRegistry so media-storage and private-documents never instantiate
// ID-scan credentials.

import type { StorageProvider } from "./provider.ts";

export const STORAGE_CLASSES = [
  "portfolio",
  "private_media",
  "private_document",
  "id_scan",
] as const;

export type StorageClass = (typeof STORAGE_CLASSES)[number];

export type StorageProviderRowLike = {
  id: string;
  organizationId: string;
  providerType: string;
  storageClass: StorageClass;
  bucketKey: string;
  isActive: boolean;
  allowNewUploads: boolean;
  decommissionedAt: string | null;
};

export type ImmutableObjectBinding = {
  organizationId: string;
  storageClass: StorageClass;
  providerId: string;
  providerType: string;
  bucketKey: string;
  objectKey: string;
};

export interface BucketRegistry {
  get(providerType: string, bucketKey: string): StorageProvider | null;
  listBucketKeys?(): string[];
}

export type RouteErrorCode =
  | "provider_not_configured"
  | "provider_unavailable"
  | "provider_unsupported"
  | "provider_decommissioned"
  | "provider_class_mismatch";

export type ResolveResult =
  | { ok: true; provider: StorageProvider; row?: StorageProviderRowLike; providerType: string; bucketKey: string; storageClass: StorageClass }
  | { ok: false; status: number; code: RouteErrorCode; message: string };

const R2_LIKE = new Set(["cloudflare_r2", "s3_compatible"]);

/** Hard allowlist preventing sensitive classes from routing to wrong buckets/CDNs. */
export function isAllowedClassBinding(
  storageClass: StorageClass,
  providerType: string,
  bucketKey: string,
): boolean {
  const type = providerType.trim().toLowerCase();
  const key = bucketKey.trim();

  switch (storageClass) {
    case "portfolio":
      return key === "private_media" ||
        key === "portfolio_external" ||
        /^(r2_media_|ext_portfolio_)[a-z0-9_]+$/.test(key);
    case "private_media":
      return R2_LIKE.has(type) &&
        (key === "private_media" || /^r2_media_[a-z0-9_]+$/.test(key));
    case "private_document":
      return R2_LIKE.has(type) &&
        (key === "private_document" || /^r2_docs_[a-z0-9_]+$/.test(key));
    case "id_scan":
      return R2_LIKE.has(type) &&
        (key === "id_scan" || /^r2_id_scans_[a-z0-9_]+$/.test(key));
    default:
      return false;
  }
}

export function resolveProviderForNewUpload(
  registry: BucketRegistry,
  row: StorageProviderRowLike | null,
  expectedStorageClass: StorageClass,
): ResolveResult {
  if (!row) {
    return {
      ok: false,
      status: 409,
      code: "provider_not_configured",
      message: "No storage provider is configured for this storage class.",
    };
  }
  if (row.decommissionedAt) {
    return {
      ok: false,
      status: 410,
      code: "provider_decommissioned",
      message: "This storage provider has been decommissioned.",
    };
  }
  if (!row.isActive || !row.allowNewUploads) {
    return {
      ok: false,
      status: 409,
      code: "provider_not_configured",
      message: "This storage provider is not accepting new uploads.",
    };
  }
  if (row.storageClass !== expectedStorageClass ||
    !isAllowedClassBinding(expectedStorageClass, row.providerType, row.bucketKey)) {
    return {
      ok: false,
      status: 409,
      code: "provider_class_mismatch",
      message: "Storage provider routing does not permit this storage class.",
    };
  }
  const provider = registry.get(row.providerType, row.bucketKey);
  if (!provider) {
    if (R2_LIKE.has(row.providerType.trim().toLowerCase())) {
      return {
        ok: false,
        status: 503,
        code: "provider_unavailable",
        message: "Storage backend is not configured on the server.",
      };
    }
    return {
      ok: false,
      status: 501,
      code: "provider_unsupported",
      message: "This storage provider is not available yet.",
    };
  }
  return {
    ok: true,
    provider,
    row,
    providerType: row.providerType,
    bucketKey: row.bucketKey,
    storageClass: expectedStorageClass,
  };
}

/**
 * Resolves the exact provider recorded on an existing object or session.
 * Works even when the provider row is draining (isActive = false or
 * allowNewUploads = false). NEVER falls back to the org's current active route.
 */
export function resolveProviderForExistingObject(
  registry: BucketRegistry,
  binding: ImmutableObjectBinding,
  providerRow?: StorageProviderRowLike | null,
): ResolveResult {
  if (providerRow) {
    if (providerRow.organizationId !== binding.organizationId ||
      providerRow.id !== binding.providerId ||
      providerRow.storageClass !== binding.storageClass ||
      providerRow.bucketKey !== binding.bucketKey) {
      return {
        ok: false,
        status: 409,
        code: "provider_class_mismatch",
        message: "Stored provider provenance does not match provider registry.",
      };
    }
    if (providerRow.decommissionedAt) {
      return {
        ok: false,
        status: 410,
        code: "provider_decommissioned",
        message: "The storage provider holding this object has been decommissioned.",
      };
    }
  }

  if (!isAllowedClassBinding(binding.storageClass, binding.providerType, binding.bucketKey)) {
    return {
      ok: false,
      status: 409,
      code: "provider_class_mismatch",
      message: "Stored object binding violates storage-class routing policy.",
    };
  }

  const provider = registry.get(binding.providerType, binding.bucketKey);
  if (!provider) {
    if (R2_LIKE.has(binding.providerType.trim().toLowerCase())) {
      return {
        ok: false,
        status: 503,
        code: "provider_unavailable",
        message: "The storage bucket holding this object is not configured on the server.",
      };
    }
    return {
      ok: false,
      status: 501,
      code: "provider_unsupported",
      message: "This storage provider is not available yet.",
    };
  }

  return {
    ok: true,
    provider,
    row: providerRow ?? undefined,
    providerType: binding.providerType,
    bucketKey: binding.bucketKey,
    storageClass: binding.storageClass,
  };
}
