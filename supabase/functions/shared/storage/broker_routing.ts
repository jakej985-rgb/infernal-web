// Server-controlled feature-flagged routing between legacy S3/R2 storage and
// the V-12 Cloudflare Worker R2 capability broker.
//
// Security invariants:
//   * Zero Deno.env reads inside this module — callers inject EnvGetter.
//   * ALL broker feature flags default to FALSE (fail-safe legacy default).
//   * Optional per-org and per-user allowlists fail closed on malformed entries.
//   * ZERO silent fallback from a broker-routed request to direct S3/R2 keys:
//     when a request resolves to "broker", missing/invalid broker config or
//     broker outages return StorageProviderError (503) directly.
//   * Mixed-provider & rollback safety:
//       - Broker-pinned bucketKeys (r2_{media,docs,id_scans}_broker*) ALWAYS
//         resolve to the broker (even after the new-upload flag is turned OFF).
//       - Legacy-pinned bucketKeys (r2_{media,docs,id_scans}_legacy*) ALWAYS
//         resolve to the legacy S3CompatibleStorageProvider.
//       - Default bucketKeys (private_media, private_document, id_scan) follow
//         the per-class/org/user feature flag.
//   * BrokerStorageProvider is instantiated strictly per verified request via
//     createAuthorizedBrokerStorageProvider(context, config).

import {
  createAuthorizedBrokerStorageProvider,
  createBrokerReconcileProvider,
} from "./broker_provider.ts";
import type {
  AuthorizedReconcileContext,
  AuthorizedTenantContext,
  BrokerClientOperation,
  BrokerFactoryConfig,
  BrokerStorageClass,
} from "./broker_provider.ts";
import { StorageProviderError } from "./provider.ts";
import type { EnvGetter, StorageProvider } from "./provider.ts";
import type { BucketRegistry, StorageClass } from "./routing.ts";

export type BrokerFlagService = "media" | "private_docs" | "id_scans";

export interface BrokerFeatureFlag {
  readonly service: BrokerFlagService;
  readonly enabled: boolean;
  /** Empty means no org restriction when enabled=true; non-empty restricts strictly to listed orgs. */
  readonly allowedOrgs: readonly string[];
  /** Empty means no user restriction when enabled=true; non-empty restricts strictly to listed user UUIDs. */
  readonly allowedUserIds: readonly string[];
  /** True if any allowlist env var was provided but contained invalid entries (fail closed). */
  readonly allowlistInvalid: boolean;
}

export interface BrokerServiceRuntimeConfig {
  readonly service: BrokerFlagService;
  readonly envPrefix: string;
  readonly flag: BrokerFeatureFlag;
  readonly factoryConfig: BrokerFactoryConfig | null;
  readonly configError: string | null;
  readonly allowedClasses: readonly BrokerStorageClass[];
  readonly allowedOperations?: readonly BrokerClientOperation[];
}

export type BrokerRouteMode = "broker" | "legacy";

export interface VerifiedStorageCallerContext {
  readonly authVerified: boolean;
  readonly userId: string;
  readonly organizationId: string;
  readonly membershipVerified: boolean;
  readonly role: string;
  readonly storageClass: StorageClass;
}

const SAFE_ORG_ID = /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const ENV_PREFIX_BY_SERVICE: Record<BrokerFlagService, string> = {
  media: "BROKER_MEDIA",
  private_docs: "BROKER_PRIVATE_DOCS",
  id_scans: "BROKER_ID_SCANS",
};

const CLASSES_BY_SERVICE: Record<BrokerFlagService, readonly BrokerStorageClass[]> = {
  media: ["portfolio", "private_media"],
  private_docs: ["private_document"],
  id_scans: ["id_scan"],
};

const BROKER_PINNED_PREFIXES = [
  "r2_media_broker",
  "r2_docs_broker",
  "r2_id_scans_broker",
] as const;

const LEGACY_PINNED_PREFIXES = [
  "r2_media_legacy",
  "r2_docs_legacy",
  "r2_id_scans_legacy",
] as const;

function trimmed(env: EnvGetter, name: string): string {
  return (env(name) ?? "").trim();
}

function parseValidatedList(
  raw: string,
  pattern: RegExp,
  normalize: (v: string) => string,
): { values: string[]; invalid: boolean } {
  if (!raw) return { values: [], invalid: false };
  const out: string[] = [];
  const seen = new Set<string>();
  for (const part of raw.split(",")) {
    const entry = normalize(part.trim());
    if (!entry || !pattern.test(entry)) {
      return { values: [], invalid: true };
    }
    if (!seen.has(entry)) {
      seen.add(entry);
      out.push(entry);
    }
  }
  return { values: out, invalid: false };
}

export function loadBrokerFeatureFlag(
  env: EnvGetter,
  service: BrokerFlagService,
): BrokerFeatureFlag {
  const prefix = ENV_PREFIX_BY_SERVICE[service];
  const enabled = trimmed(env, `${prefix}_ENABLED`).toLowerCase() === "true";
  const orgs = parseValidatedList(
    trimmed(env, `${prefix}_ALLOWED_ORGS`),
    SAFE_ORG_ID,
    (v) => v,
  );
  const users = parseValidatedList(
    trimmed(env, `${prefix}_ALLOWED_USER_IDS`),
    UUID_RE,
    (v) => v.toLowerCase(),
  );
  return {
    service,
    enabled,
    allowedOrgs: orgs.values,
    allowedUserIds: users.values,
    allowlistInvalid: orgs.invalid || users.invalid,
  };
}

export function isBrokerEnabledFor(
  flag: BrokerFeatureFlag,
  organizationId: string,
  userId?: string,
): boolean {
  if (!flag.enabled || flag.allowlistInvalid) return false;
  if (flag.allowedOrgs.length > 0 && !flag.allowedOrgs.includes(organizationId)) {
    return false;
  }
  if (flag.allowedUserIds.length > 0) {
    const normalizedUser = (userId ?? "").trim().toLowerCase();
    if (!normalizedUser || !flag.allowedUserIds.includes(normalizedUser)) {
      return false;
    }
  }
  return true;
}

export function isBrokerPinnedBucketKey(bucketKey: string): boolean {
  const key = bucketKey.trim();
  return BROKER_PINNED_PREFIXES.some((prefix) => key.startsWith(prefix));
}

export function isLegacyPinnedBucketKey(bucketKey: string): boolean {
  const key = bucketKey.trim();
  return LEGACY_PINNED_PREFIXES.some((prefix) => key.startsWith(prefix));
}

export function resolveRoutingMode(input: {
  flag: BrokerFeatureFlag;
  organizationId: string;
  userId?: string;
  bucketKey?: string;
  isExistingObject: boolean;
}): BrokerRouteMode {
  if (input.isExistingObject && input.bucketKey) {
    if (isBrokerPinnedBucketKey(input.bucketKey)) return "broker";
    if (isLegacyPinnedBucketKey(input.bucketKey)) return "legacy";
  }
  return isBrokerEnabledFor(input.flag, input.organizationId, input.userId)
    ? "broker"
    : "legacy";
}

function validateBrokerUrl(
  rawUrl: string,
  allowInsecureLocalhost: boolean,
): { ok: true; url: string } | { ok: false; error: string } {
  let parsed: URL;
  try {
    parsed = new URL(rawUrl);
  } catch {
    return { ok: false, error: "BROKER_URL must be a valid URL." };
  }
  const isLocalHttp = allowInsecureLocalhost &&
    parsed.protocol === "http:" &&
    (parsed.hostname === "127.0.0.1" || parsed.hostname === "localhost");
  if (parsed.protocol !== "https:" && !isLocalHttp) {
    return { ok: false, error: "BROKER_URL must use HTTPS." };
  }
  if (parsed.username || parsed.password) {
    return { ok: false, error: "BROKER_URL must not contain credentials." };
  }
  if (parsed.search || parsed.hash) {
    return { ok: false, error: "BROKER_URL must not contain query parameters or fragments." };
  }
  return { ok: true, url: parsed.origin };
}

/**
 * Loads ONLY the requested service's broker feature flag and HMAC credentials.
 * Never reads another service's HMAC secret or any R2_* secret.
 */
export function loadBrokerServiceRuntimeConfig(
  env: EnvGetter,
  service: BrokerFlagService,
  options: {
    allowInsecureLocalhost?: boolean;
    fetchImpl?: typeof fetch;
    now?: () => Date;
    nonceGenerator?: () => string;
    allowedOperations?: readonly BrokerClientOperation[];
  } = {},
): BrokerServiceRuntimeConfig {
  const envPrefix = ENV_PREFIX_BY_SERVICE[service];
  const flag = loadBrokerFeatureFlag(env, service);
  const allowedClasses = CLASSES_BY_SERVICE[service];

  const brokerUrlRaw = trimmed(env, "BROKER_URL");
  const keyId = trimmed(env, `${envPrefix}_HMAC_KEY_ID`);
  const secret = trimmed(env, `${envPrefix}_HMAC_SECRET`);

  if (!brokerUrlRaw && !keyId && !secret) {
    return {
      service,
      envPrefix,
      flag,
      factoryConfig: null,
      configError: "Broker credentials are not configured.",
      allowedClasses,
      allowedOperations: options.allowedOperations,
    };
  }

  if (!brokerUrlRaw || !keyId || secret.length < 32) {
    return {
      service,
      envPrefix,
      flag,
      factoryConfig: null,
      configError: "Broker URL or service HMAC credentials are incomplete or invalid.",
      allowedClasses,
      allowedOperations: options.allowedOperations,
    };
  }

  const checkedUrl = validateBrokerUrl(brokerUrlRaw, options.allowInsecureLocalhost === true);
  if (!checkedUrl.ok) {
    return {
      service,
      envPrefix,
      flag,
      factoryConfig: null,
      configError: checkedUrl.error,
      allowedClasses,
      allowedOperations: options.allowedOperations,
    };
  }

  return {
    service,
    envPrefix,
    flag,
    factoryConfig: {
      brokerUrl: checkedUrl.url,
      keyId,
      secret,
      allowedOperations: options.allowedOperations,
      allowInsecureLocalhost: options.allowInsecureLocalhost,
      fetchImpl: options.fetchImpl,
      now: options.now,
      nonceGenerator: options.nonceGenerator,
    },
    configError: null,
    allowedClasses,
    allowedOperations: options.allowedOperations,
  };
}

/**
 * Returns a per-request, single-tenant, single-storage-class BucketRegistry
 * honoring server-controlled feature flags and immutable bucketKey pinning.
 *
 * When a lookup resolves to "broker":
 *   - ZERO fallback to legacyRegistry under any circumstance.
 *   - Missing/invalid broker config throws StorageProviderError(503, "broker_misconfigured")
 *     so routing fails closed with an honest error instead of silently leaking to legacy R2.
 */
export function createFeatureFlaggedBucketRegistry(
  runtime: BrokerServiceRuntimeConfig,
  legacyRegistry: BucketRegistry,
  context: VerifiedStorageCallerContext,
  options: { isExistingObject: boolean },
): BucketRegistry {
  const modeByBucket = (bucketKey: string): BrokerRouteMode =>
    resolveRoutingMode({
      flag: runtime.flag,
      organizationId: context.organizationId,
      userId: context.userId,
      bucketKey,
      isExistingObject: options.isExistingObject,
    });

  return {
    get(providerType: string, bucketKey: string): StorageProvider | null {
      const normalized = String(providerType ?? "").trim().toLowerCase();
      if (normalized !== "cloudflare_r2" && normalized !== "s3_compatible") {
        return null;
      }
      if (
        context.storageClass === "portfolio" &&
        !options.isExistingObject &&
        normalized === "cloudflare_r2"
      ) {
        // Portfolio uploads must never write to platform Cloudflare R2.
        return null;
      }
      const mode = modeByBucket(bucketKey);
      if (mode === "legacy") {
        return legacyRegistry.get(providerType, bucketKey);
      }

      if (!runtime.allowedClasses.includes(context.storageClass)) {
        throw new StorageProviderError(
          "Storage class is not permitted for this broker service.",
          403,
          "storage_class_mismatch",
        );
      }
      if (!runtime.factoryConfig) {
        // Return null so resolveProviderForNewUpload/ExistingObject reports
        // 503 provider_unavailable with zero fallback to legacy credentials.
        return null;
      }

      const authCtx: AuthorizedTenantContext = {
        authVerified: context.authVerified,
        userId: context.userId,
        organizationId: context.organizationId,
        membershipVerified: context.membershipVerified,
        role: context.role,
        storageClass: context.storageClass,
        bucketKey,
      };
      return createAuthorizedBrokerStorageProvider(authCtx, runtime.factoryConfig);
    },
    listBucketKeys(): string[] {
      return legacyRegistry.listBucketKeys ? legacyRegistry.listBucketKeys() : [];
    },
  };
}

/**
 * Non-content configuration check safe for platform `su` storage-status views.
 * Never instantiates BrokerStorageProvider and never calls the Worker.
 */
export function isFeatureFlaggedProviderConfigured(
  runtime: BrokerServiceRuntimeConfig,
  legacyRegistry: BucketRegistry,
  input: {
    providerType: string;
    bucketKey: string;
    organizationId: string;
    storageClass: StorageClass;
  },
): boolean {
  const normalized = String(input.providerType ?? "").trim().toLowerCase();
  if (normalized !== "cloudflare_r2" && normalized !== "s3_compatible") {
    return false;
  }
  const mode = resolveRoutingMode({
    flag: runtime.flag,
    organizationId: input.organizationId,
    bucketKey: input.bucketKey,
    isExistingObject: true,
  });
  if (mode === "legacy") {
    return Boolean(legacyRegistry.get(input.providerType, input.bucketKey));
  }
  return Boolean(
    runtime.factoryConfig && runtime.allowedClasses.includes(input.storageClass),
  );
}

export interface BrokerReconcileRuntimeConfig {
  readonly factoryConfig: BrokerFactoryConfig | null;
  readonly configError: string | null;
}

/**
 * Loads the dedicated least-privilege media reconciliation broker identity
 * (B2.20M). Rejects missing/short credentials and rejects secret reuse against
 * BROKER_MEDIA_HMAC_SECRET. Zero Deno.env reads.
 */
export function loadBrokerReconcileRuntimeConfig(
  env: EnvGetter,
  options: {
    allowInsecureLocalhost?: boolean;
    fetchImpl?: typeof fetch;
    now?: () => Date;
    nonceGenerator?: () => string;
  } = {},
): BrokerReconcileRuntimeConfig {
  const brokerUrlRaw = trimmed(env, "BROKER_URL");
  const keyId = trimmed(env, "BROKER_MEDIA_RECONCILE_HMAC_KEY_ID");
  const secret = trimmed(env, "BROKER_MEDIA_RECONCILE_HMAC_SECRET");
  const mediaSecret = trimmed(env, "BROKER_MEDIA_HMAC_SECRET");

  if (!brokerUrlRaw && !keyId && !secret) {
    return { factoryConfig: null, configError: "Reconciliation broker credentials are not configured." };
  }
  if (!brokerUrlRaw || !keyId || secret.length < 32) {
    return { factoryConfig: null, configError: "Reconciliation broker URL or HMAC credentials are incomplete or invalid." };
  }
  if (mediaSecret && secret === mediaSecret) {
    return { factoryConfig: null, configError: "Reconciliation broker secret must be independent from content broker secret." };
  }
  const checkedUrl = validateBrokerUrl(brokerUrlRaw, options.allowInsecureLocalhost === true);
  if (!checkedUrl.ok) {
    return { factoryConfig: null, configError: checkedUrl.error };
  }
  return {
    factoryConfig: {
      brokerUrl: checkedUrl.url,
      keyId,
      secret,
      allowedOperations: ["list_prefix"],
      allowInsecureLocalhost: options.allowInsecureLocalhost,
      fetchImpl: options.fetchImpl,
      now: options.now,
      nonceGenerator: options.nonceGenerator,
    },
    configError: null,
  };
}

export function createConfiguredReconcileProvider(
  runtime: BrokerReconcileRuntimeConfig,
  context: AuthorizedReconcileContext,
): StorageProvider | null {
  if (!runtime.factoryConfig) return null;
  return createBrokerReconcileProvider(context, runtime.factoryConfig);
}
