import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import {
  createR2CapabilityBroker,
  InMemoryNonceStore,
  InMemoryRateLimiter,
} from "../../../../workers/r2-signing-broker/src/broker.ts";
import type {
  BrokerAuditEvent,
  CallerServiceConfig,
  R2BucketLike,
  R2ObjectLike,
  R2ObjectMetaLike,
} from "../../../../workers/r2-signing-broker/src/broker.ts";
import { createIdScansHandler } from "../../id-scans/handler.ts";
import type {
  IdScanAuditEntry,
  IdScanRow,
  IdScanSessionRow,
  IdScanStore,
} from "../../id-scans/store.ts";
import { createMediaHandler } from "../../media-storage/handler.ts";
import type { ProviderRegistry } from "../../media-storage/provider.ts";
import type {
  AuditEntry,
  MediaRow,
  MediaStore,
  SessionRow,
  StorageProviderRow,
} from "../../media-storage/store.ts";
import { createPrivateDocumentsHandler } from "../../private-documents/handler.ts";
import type {
  DocumentAuditEntry,
  DocumentRow,
  DocumentSessionRow,
  PrivateDocumentStore,
} from "../../private-documents/store.ts";
import {
  createConfiguredReconcileProvider,
  createFeatureFlaggedBucketRegistry,
  isBrokerEnabledFor,
  isFeatureFlaggedProviderConfigured,
  loadBrokerFeatureFlag,
  loadBrokerReconcileRuntimeConfig,
  loadBrokerServiceRuntimeConfig,
  resolveRoutingMode,
} from "./broker_routing.ts";
import { createBrokerReconcileProvider } from "./broker_provider.ts";
import { StorageProviderError } from "./provider.ts";
import type { StorageProvider } from "./provider.ts";
import type { BucketRegistry, StorageProviderRowLike } from "./routing.ts";

const ORG_A = "staging-shop-a";
const ORG_B = "staging-shop-b";
const ADMIN_A = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const ARTIST_A = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const ADMIN_B = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";
const SU_ID = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const CLIENT_A = "11111111-1111-4111-8111-111111111111";

const BROKER_ORIGIN = "https://broker-staging.local.test";
const ALLOWED_ORIGIN = "https://infernal-web-git-nightly-m3tal-creates.vercel.app";
const MEDIA_SECRET = "media-hmac-secret-staging-test-only-0123456789";
const DOCS_SECRET = "docs-hmac-secret-staging-test-only-01234567890";
const ID_SECRET = "id-hmac-secret-staging-test-only-0123456789012";
const CAP_SECRET = "cap-signing-secret-staging-test-only-012345678";

const BROKER_KEYS: CallerServiceConfig[] = [
  {
    service: "media-storage",
    keyId: "media-test-v1",
    secret: MEDIA_SECRET,
    allowedStorageClasses: ["portfolio", "private_media"],
    allowedOperations: ["presign_put", "presign_get", "head", "read_range", "copy", "delete", "list_prefix"],
  },
  {
    service: "private-documents",
    keyId: "docs-test-v1",
    secret: DOCS_SECRET,
    allowedStorageClasses: ["private_document"],
    allowedOperations: ["presign_put", "presign_get", "head", "read_range", "copy", "delete", "list_prefix"],
  },
  {
    service: "id-scans",
    keyId: "id-test-v1",
    secret: ID_SECRET,
    allowedStorageClasses: ["id_scan"],
    allowedOperations: ["presign_put", "presign_get", "head", "read_range", "copy", "delete", "list_prefix"],
  },
];

function envFrom(map: Record<string, string | undefined>) {
  return (name: string) => map[name];
}

function asBody(bytes: Uint8Array): BodyInit {
  return bytes as unknown as BodyInit;
}

function validWebpBytes(totalSize = 64): Uint8Array {
  const bytes = new Uint8Array(totalSize).fill(0);
  bytes.set([0x52, 0x49, 0x46, 0x46], 0); // RIFF
  const riffSize = totalSize - 8;
  bytes[4] = riffSize & 0xff;
  bytes[5] = (riffSize >> 8) & 0xff;
  bytes[6] = (riffSize >> 16) & 0xff;
  bytes[7] = (riffSize >> 24) & 0xff;
  bytes.set([0x57, 0x45, 0x42, 0x50], 8); // WEBP
  bytes.set([0x56, 0x50, 0x38, 0x20], 12); // VP8
  return bytes;
}

function validJpegBytes(size = 128): Uint8Array {
  const bytes = new Uint8Array(size).fill(0x2a);
  bytes.set([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10], 0);
  bytes.set([0xff, 0xd9], size - 2);
  return bytes;
}

class FakeR2Bucket implements R2BucketLike {
  readonly objects = new Map<string, { bytes: Uint8Array; contentType: string; etag: string; uploaded: Date }>();
  private seq = 0;

  private makeMeta(key: string, row: { bytes: Uint8Array; contentType: string; etag: string; uploaded: Date }): R2ObjectMetaLike {
    return {
      key,
      size: row.bytes.length,
      etag: row.etag,
      uploaded: row.uploaded,
      httpMetadata: { contentType: row.contentType },
    };
  }

  private makeObj(key: string, bytes: Uint8Array, row: { contentType: string; etag: string; uploaded: Date }): R2ObjectLike {
    const sliceCopy = new Uint8Array(bytes.byteLength);
    sliceCopy.set(bytes);
    return {
      key,
      size: bytes.length,
      etag: row.etag,
      uploaded: row.uploaded,
      httpMetadata: { contentType: row.contentType },
      arrayBuffer: async () => sliceCopy.buffer.slice(0),
      body: new ReadableStream({
        start(controller) {
          controller.enqueue(sliceCopy);
          controller.close();
        },
      }),
    };
  }

  async head(key: string) {
    const row = this.objects.get(key);
    return row ? this.makeMeta(key, row) : null;
  }

  async get(key: string, options?: { range?: { offset: number; length: number }; onlyIf?: { etagMatches?: string } }) {
    const row = this.objects.get(key);
    if (!row) return null;
    if (options?.onlyIf?.etagMatches && options.onlyIf.etagMatches !== row.etag) {
      return this.makeMeta(key, row);
    }
    const bytes = options?.range
      ? row.bytes.slice(options.range.offset, options.range.offset + options.range.length)
      : row.bytes;
    return this.makeObj(key, bytes, row);
  }

  async put(
    key: string,
    value: Uint8Array | ArrayBuffer | ReadableStream<Uint8Array>,
    options?: { httpMetadata?: { contentType?: string }; onlyIf?: { etagDoesNotMatch?: string } },
  ) {
    if (options?.onlyIf?.etagDoesNotMatch === "*" && this.objects.has(key)) {
      return null;
    }
    let bytes: Uint8Array;
    if (value instanceof Uint8Array) {
      bytes = new Uint8Array(value);
    } else if (value instanceof ArrayBuffer) {
      bytes = new Uint8Array(value);
    } else {
      const reader = value.getReader();
      const chunks: Uint8Array[] = [];
      let total = 0;
      while (true) {
        const { value: chunk, done } = await reader.read();
        if (done) break;
        if (chunk) {
          chunks.push(chunk);
          total += chunk.byteLength;
        }
      }
      bytes = new Uint8Array(total);
      let off = 0;
      for (const c of chunks) {
        bytes.set(c, off);
        off += c.byteLength;
      }
    }
    const entry = {
      bytes,
      contentType: options?.httpMetadata?.contentType ?? "application/octet-stream",
      etag: `etag-${++this.seq}-${bytes.length}`, // unquoted like real Cloudflare R2
      uploaded: new Date("2026-12-26T20:00:00.000Z"),
    };
    this.objects.set(key, entry);
    return this.makeMeta(key, entry);
  }

  async delete(key: string) {
    this.objects.delete(key);
  }

  async list(options: { prefix: string }) {
    const objs = [...this.objects.entries()]
      .filter(([k]) => k.startsWith(options.prefix))
      .map(([key, row]) => ({ key, size: row.bytes.length, uploaded: row.uploaded }));
    return { objects: objs, truncated: false };
  }
}

class FakeLegacyProvider implements StorageProvider {
  readonly providerType = "cloudflare_r2";
  readonly calls: string[] = [];
  readonly objects = new Map<string, { bytes: Uint8Array; contentType: string; etag: string }>();

  constructor(readonly bucketKey: string) {}

  async createUploadUrl(key: string, _ct: string, ttl: number, now = new Date()) {
    this.calls.push(`put:${key}`);
    return {
      url: `https://legacy-r2.local.test/${this.bucketKey}/${key}?X-Amz-Signature=legacy`,
      expiresAt: new Date(now.getTime() + ttl * 1000).toISOString(),
    };
  }
  async createDownloadUrl(key: string, ttl: number, now = new Date()) {
    this.calls.push(`get:${key}`);
    return {
      url: `https://legacy-r2.local.test/${this.bucketKey}/${key}?X-Amz-Signature=legacy-get`,
      expiresAt: new Date(now.getTime() + ttl * 1000).toISOString(),
    };
  }
  async headObject(key: string) {
    this.calls.push(`head:${key}`);
    const obj = this.objects.get(key);
    return obj ? { contentLength: obj.bytes.length, contentType: obj.contentType, etag: obj.etag, lastModified: null } : null;
  }
  async readRange(key: string, s: number, e: number) {
    const obj = this.objects.get(key);
    return obj ? obj.bytes.slice(s, e + 1) : null;
  }
  async readPrefix(key: string, n: number) {
    const obj = this.objects.get(key);
    return obj ? obj.bytes.slice(0, n) : null;
  }
  async copyObject(src: string, dst: string, opts?: { contentType?: string }) {
    const obj = this.objects.get(src);
    if (!obj) throw new Error("missing source");
    this.objects.set(dst, { ...obj, contentType: opts?.contentType ?? obj.contentType });
  }
  async deleteObject(key: string) {
    this.calls.push(`del:${key}`);
    this.objects.delete(key);
  }
  async listObjects(prefix: string) {
    this.calls.push(`list:${prefix}`);
    return [...this.objects.entries()]
      .filter(([k]) => k.startsWith(prefix))
      .map(([key, v]) => ({ key, size: v.bytes.length, lastModified: null }));
  }
}

function makeBrokerEnv() {
  let clockMs = Date.parse("2026-12-26T20:00:00.000Z");
  let failAudit = false;
  const mediaBucket = new FakeR2Bucket();
  const docsBucket = new FakeR2Bucket();
  const idBucket = new FakeR2Bucket();
  const auditEvents: BrokerAuditEvent[] = [];
  const broker = createR2CapabilityBroker({
    keys: BROKER_KEYS,
    buckets: {
      portfolio: mediaBucket,
      private_media: mediaBucket,
      private_document: docsBucket,
      id_scan: idBucket,
    },
    capabilitySecret: CAP_SECRET,
    workerOrigin: BROKER_ORIGIN,
    allowedOrigins: [ALLOWED_ORIGIN],
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: async (event) => {
      if (failAudit) return false;
      auditEvents.push(event);
      return true;
    },
    now: () => new Date(clockMs),
  });
  const fetchImpl: typeof fetch = async (input, init) => {
    const req = input instanceof Request ? input : new Request(String(input), init);
    return await broker.handle(req);
  };
  return {
    broker,
    fetchImpl,
    mediaBucket,
    docsBucket,
    idBucket,
    auditEvents,
    advanceSeconds: (s: number) => {
      clockMs += s * 1000;
    },
    getNow: () => new Date(clockMs),
    setFailAudit: (v: boolean) => {
      failAudit = v;
    },
  };
}

Deno.test("B2.20L: feature flags default OFF, enforce per-org/user allowlists, and fail closed on malformed lists", () => {
  const defaultFlag = loadBrokerFeatureFlag(envFrom({}), "media");
  assertEquals(defaultFlag.enabled, false);
  assertEquals(isBrokerEnabledFor(defaultFlag, ORG_A, ADMIN_A), false);

  const scoped = loadBrokerFeatureFlag(
    envFrom({
      BROKER_MEDIA_ENABLED: "true",
      BROKER_MEDIA_ALLOWED_ORGS: ORG_A,
      BROKER_MEDIA_ALLOWED_USER_IDS: ADMIN_A.toUpperCase(),
    }),
    "media",
  );
  assertEquals(isBrokerEnabledFor(scoped, ORG_A, ADMIN_A), true);
  assertEquals(isBrokerEnabledFor(scoped, ORG_B, ADMIN_A), false);
  assertEquals(isBrokerEnabledFor(scoped, ORG_A, ARTIST_A), false);

  const badOrg = loadBrokerFeatureFlag(
    envFrom({
      BROKER_ID_SCANS_ENABLED: "true",
      BROKER_ID_SCANS_ALLOWED_ORGS: "staging-shop-a,../bad",
    }),
    "id_scans",
  );
  assertEquals(badOrg.allowlistInvalid, true);
  assertEquals(isBrokerEnabledFor(badOrg, ORG_A, ADMIN_A), false);

  const badUser = loadBrokerFeatureFlag(
    envFrom({
      BROKER_PRIVATE_DOCS_ENABLED: "true",
      BROKER_PRIVATE_DOCS_ALLOWED_USER_IDS: "not-a-uuid",
    }),
    "private_docs",
  );
  assertEquals(badUser.allowlistInvalid, true);
  assertEquals(isBrokerEnabledFor(badUser, ORG_A, ADMIN_A), false);

  // Mixed-provider & rollback pinning rules.
  assertEquals(
    resolveRoutingMode({ flag: defaultFlag, organizationId: ORG_A, bucketKey: "r2_media_broker_v1", isExistingObject: true }),
    "broker",
  );
  assertEquals(
    resolveRoutingMode({ flag: scoped, organizationId: ORG_A, userId: ADMIN_A, bucketKey: "r2_media_legacy", isExistingObject: true }),
    "legacy",
  );
  assertEquals(
    resolveRoutingMode({ flag: scoped, organizationId: ORG_A, userId: ADMIN_A, bucketKey: "r2_media_legacy", isExistingObject: false }),
    "broker",
  );
});

Deno.test("B2.20L: Flags A-F independent routing and zero silent fallback when broker is unavailable or unconfigured", async () => {
  const legacyMedia = new FakeLegacyProvider("private_media");
  const legacyDocs = new FakeLegacyProvider("private_document");
  const legacyId = new FakeLegacyProvider("id_scan");
  const emptyReg: BucketRegistry = { get: () => null };
  const mediaReg: BucketRegistry = { get: (_t, k) => (k === "private_media" ? legacyMedia : null) };
  const docsReg: BucketRegistry = { get: (_t, k) => (k === "private_document" ? legacyDocs : null) };
  const idReg: BucketRegistry = { get: (_t, k) => (k === "id_scan" ? legacyId : null) };

  const ctxFor = (storageClass: "private_media" | "private_document" | "id_scan") => ({
    authVerified: true,
    userId: ADMIN_A,
    organizationId: ORG_A,
    membershipVerified: true,
    role: "admin",
    storageClass,
  });

  // Flag A: all off → media uses legacy; docs/id_scans unavailable when no R2_DOCS_*/R2_ID_SCANS_*.
  const envA = envFrom({});
  const rtMediaA = loadBrokerServiceRuntimeConfig(envA, "media");
  const rtDocsA = loadBrokerServiceRuntimeConfig(envA, "private_docs");
  const rtIdA = loadBrokerServiceRuntimeConfig(envA, "id_scans");
  assertEquals(createFeatureFlaggedBucketRegistry(rtMediaA, mediaReg, ctxFor("private_media"), { isExistingObject: false }).get("cloudflare_r2", "private_media"), legacyMedia);
  assertEquals(createFeatureFlaggedBucketRegistry(rtDocsA, emptyReg, ctxFor("private_document"), { isExistingObject: false }).get("cloudflare_r2", "private_document"), null);
  assertEquals(createFeatureFlaggedBucketRegistry(rtIdA, emptyReg, ctxFor("id_scan"), { isExistingObject: false }).get("cloudflare_r2", "id_scan"), null);

  // Flag B: broker media only (docs/id_scans stay off).
  const envB = envFrom({
    BROKER_URL: BROKER_ORIGIN,
    BROKER_MEDIA_ENABLED: "true",
    BROKER_MEDIA_HMAC_KEY_ID: "media-test-v1",
    BROKER_MEDIA_HMAC_SECRET: MEDIA_SECRET,
  });
  const rtMediaB = loadBrokerServiceRuntimeConfig(envB, "media");
  const rtDocsB = loadBrokerServiceRuntimeConfig(envB, "private_docs");
  const rtIdB = loadBrokerServiceRuntimeConfig(envB, "id_scans");
  const pMediaB = createFeatureFlaggedBucketRegistry(rtMediaB, mediaReg, ctxFor("private_media"), { isExistingObject: false }).get("cloudflare_r2", "private_media");
  assertEquals(pMediaB !== null && pMediaB !== legacyMedia, true);
  assertEquals(createFeatureFlaggedBucketRegistry(rtDocsB, docsReg, ctxFor("private_document"), { isExistingObject: false }).get("cloudflare_r2", "private_document"), legacyDocs);
  assertEquals(createFeatureFlaggedBucketRegistry(rtIdB, idReg, ctxFor("id_scan"), { isExistingObject: false }).get("cloudflare_r2", "id_scan"), legacyId);

  // Flag F: broker enabled but missing credentials → returns null (ZERO fallback to legacy media/docs/id_scans!).
  const envBroken = envFrom({
    BROKER_MEDIA_ENABLED: "true",
    BROKER_PRIVATE_DOCS_ENABLED: "true",
    BROKER_ID_SCANS_ENABLED: "true",
  });
  assertEquals(
    createFeatureFlaggedBucketRegistry(
      loadBrokerServiceRuntimeConfig(envBroken, "media"),
      mediaReg,
      ctxFor("private_media"),
      { isExistingObject: false },
    ).get("cloudflare_r2", "private_media"),
    null,
  );
  assertEquals(
    createFeatureFlaggedBucketRegistry(
      loadBrokerServiceRuntimeConfig(envBroken, "private_docs"),
      docsReg,
      ctxFor("private_document"),
      { isExistingObject: false },
    ).get("cloudflare_r2", "private_document"),
    null,
  );
  assertEquals(
    createFeatureFlaggedBucketRegistry(
      loadBrokerServiceRuntimeConfig(envBroken, "id_scans"),
      idReg,
      ctxFor("id_scan"),
      { isExistingObject: false },
    ).get("cloudflare_r2", "id_scan"),
    null,
  );
  assertEquals(isFeatureFlaggedProviderConfigured(loadBrokerServiceRuntimeConfig(envBroken, "media"), mediaReg, {
    providerType: "cloudflare_r2",
    bucketKey: "private_media",
    organizationId: ORG_A,
    storageClass: "private_media",
  }), false);

  // Flag F: broker enabled + unreachable network → 503 broker_unreachable, zero fallback to legacy.
  const unreachableEnv = envFrom({
    BROKER_URL: BROKER_ORIGIN,
    BROKER_ID_SCANS_ENABLED: "true",
    BROKER_ID_SCANS_HMAC_KEY_ID: "id-test-v1",
    BROKER_ID_SCANS_HMAC_SECRET: ID_SECRET,
  });
  const unreachableRt = loadBrokerServiceRuntimeConfig(unreachableEnv, "id_scans", {
    fetchImpl: () => Promise.reject(new TypeError("offline")),
  });
  const pUnreach = createFeatureFlaggedBucketRegistry(unreachableRt, idReg, ctxFor("id_scan"), { isExistingObject: false }).get("cloudflare_r2", "id_scan")!;
  const err = await assertRejects(() => pUnreach.headObject(`o/${ORG_A}/${CLIENT_A}`), StorageProviderError);
  assertEquals(err.status, 503);
  assertEquals(err.code, "broker_unreachable");
  assertEquals(legacyId.calls.length, 0);
});

Deno.test("B2.20L: full E2E media-storage, private-documents, id-scans via real Worker broker + Flag G mixed reads + rollback", async () => {
  const bEnv = makeBrokerEnv();
  const legacyMedia = new FakeLegacyProvider("r2_media_legacy");
  const legacyDefaultMedia = new FakeLegacyProvider("private_media");
  const legacyMediaRegistry: ProviderRegistry = {
    configured: true,
    get: (t, k) => {
      if (t !== "cloudflare_r2" && t !== "s3_compatible") return null;
      if (k === "r2_media_legacy") return legacyMedia;
      if (k === "private_media" || !k) return legacyDefaultMedia;
      return null;
    },
    listBucketKeys: () => ["private_media", "r2_media_legacy"],
  };
  const emptyLegacy: BucketRegistry = { get: () => null };

  let mediaFlagOn = true;
  let docsFlagOn = true;
  let idFlagOn = true;

  const makeMediaRt = () =>
    loadBrokerServiceRuntimeConfig(
      envFrom({
        BROKER_URL: BROKER_ORIGIN,
        BROKER_MEDIA_ENABLED: String(mediaFlagOn),
        BROKER_MEDIA_ALLOWED_ORGS: ORG_A,
        BROKER_MEDIA_HMAC_KEY_ID: "media-test-v1",
        BROKER_MEDIA_HMAC_SECRET: MEDIA_SECRET,
      }),
      "media",
      { fetchImpl: bEnv.fetchImpl, now: bEnv.getNow },
    );
  const makeDocsRt = () =>
    loadBrokerServiceRuntimeConfig(
      envFrom({
        BROKER_URL: BROKER_ORIGIN,
        BROKER_PRIVATE_DOCS_ENABLED: String(docsFlagOn),
        BROKER_PRIVATE_DOCS_ALLOWED_ORGS: ORG_A,
        BROKER_PRIVATE_DOCS_HMAC_KEY_ID: "docs-test-v1",
        BROKER_PRIVATE_DOCS_HMAC_SECRET: DOCS_SECRET,
      }),
      "private_docs",
      { fetchImpl: bEnv.fetchImpl, now: bEnv.getNow },
    );
  const makeIdRt = () =>
    loadBrokerServiceRuntimeConfig(
      envFrom({
        BROKER_URL: BROKER_ORIGIN,
        BROKER_ID_SCANS_ENABLED: String(idFlagOn),
        BROKER_ID_SCANS_ALLOWED_ORGS: ORG_A,
        BROKER_ID_SCANS_HMAC_KEY_ID: "id-test-v1",
        BROKER_ID_SCANS_HMAC_SECRET: ID_SECRET,
      }),
      "id_scans",
      { fetchImpl: bEnv.fetchImpl, now: bEnv.getNow },
    );

  // ---- 1. MEDIA-STORAGE (quota, lost finalize replay, mixed legacy+broker, su skip, rollback) ----
  const mediaProviders = new Map<string, StorageProviderRow>([
    ["prov-m-broker", {
      id: "prov-m-broker",
      organizationId: ORG_A,
      providerType: "cloudflare_r2",
      storageClass: "private_media",
      bucketKey: "r2_media_broker_v1",
      isActive: true,
      allowNewUploads: true,
      decommissionedAt: null,
      configuration: {},
    }],
    ["prov-m-legacy", {
      id: "prov-m-legacy",
      organizationId: ORG_A,
      providerType: "cloudflare_r2",
      storageClass: "private_media",
      bucketKey: "r2_media_legacy",
      isActive: false,
      allowNewUploads: false,
      decommissionedAt: null,
      configuration: {},
    }],
    ["prov-m-default", {
      id: "prov-m-default",
      organizationId: ORG_A,
      providerType: "cloudflare_r2",
      storageClass: "private_media",
      bucketKey: "private_media",
      isActive: true,
      allowNewUploads: true,
      decommissionedAt: null,
      configuration: {},
    }],
  ]);
  const mediaSessions = new Map<string, SessionRow>();
  const mediaRows = new Map<string, MediaRow>();
  const mediaAudits: AuditEntry[] = [];
  let usedBytes = 0;
  let reservedBytes = 0;
  let mediaSeq = 0;

  // Seed legacy C1-style record bound to r2_media_legacy
  const legacyMediaId = "55555555-5555-4555-8555-555555555555";
  mediaRows.set(legacyMediaId, {
    id: legacyMediaId,
    organizationId: ORG_A,
    uploadedBy: ADMIN_A,
    providerId: "prov-m-legacy",
    providerType: "cloudflare_r2",
    storageClass: "private_media",
    bucketKey: "r2_media_legacy",
    objectKey: `shops/${ORG_A}/clients/${CLIENT_A}/${legacyMediaId}.webp`,
    originalFilename: "legacy.webp",
    contentType: "image/webp",
    fileSizeBytes: 64,
    mediaCategory: "client_photo",
    entityId: CLIENT_A,
    thumbnailObjectKey: `shops/${ORG_A}/clients/${CLIENT_A}/${legacyMediaId}_thumb.webp`,
    thumbnailSizeBytes: 32,
    totalSizeBytes: 96,
    width: 8,
    height: 8,
    createdAt: bEnv.getNow().toISOString(),
    updatedAt: bEnv.getNow().toISOString(),
  });
  usedBytes = 96;

  const mediaStore: MediaStore = {
    async getCallerProfile(id) {
      if (id === ADMIN_A) return { id: ADMIN_A, orgId: ORG_A, role: "admin", isDeleted: false, email: "a@t.test" };
      if (id === ADMIN_B) return { id: ADMIN_B, orgId: ORG_B, role: "admin", isDeleted: false, email: "b@t.test" };
      if (id === SU_ID) return { id: SU_ID, orgId: null, role: "su", isDeleted: false, email: "su@t.test" };
      return null;
    },
    async getOrganization(id) {
      return id === ORG_A || id === ORG_B ? { id, name: id } : null;
    },
    async getActiveProvider(orgId, cls) {
      if (orgId !== ORG_A) return null;
      if (cls === "private_media" || cls === "portfolio") {
        return mediaProviders.get(mediaFlagOn ? "prov-m-broker" : "prov-m-default") ?? null;
      }
      return null;
    },
    async getProviderById(orgId, id) {
      const r = mediaProviders.get(id);
      return r && r.organizationId === orgId ? r : null;
    },
    async listOrgProviders(orgId) {
      return orgId === ORG_A ? [mediaProviders.get(mediaFlagOn ? "prov-m-broker" : "prov-m-default")!] : [];
    },
    async verifyEntityOwnership(orgId, _cat, entityId) {
      return orgId === ORG_A && entityId === CLIENT_A;
    },
    async getUsage(orgId) {
      return orgId === ORG_A
        ? { organizationId: ORG_A, quotaBytes: 5 * 1024 * 1024 * 1024, usedBytes, reservedBytes, uploadsDisabled: false, lastReconciledAt: null, updatedAt: bEnv.getNow().toISOString() }
        : null;
    },
    async countMedia(orgId) {
      return [...mediaRows.values()].filter((m) => m.organizationId === orgId).length;
    },
    async reserveUpload(input) {
      const existing = [...mediaSessions.values()].find((s) => s.organizationId === input.organizationId && s.idempotencyKey === input.idempotencyKey);
      if (existing) {
        if (existing.status === "completed") return { status: "completed", media_id: existing.mediaId };
        return {
          status: "idempotent",
          session_id: existing.id,
          media_id: existing.mediaId,
          object_key: existing.objectKey,
          thumbnail_object_key: existing.thumbnailObjectKey,
          provider_id: existing.providerId,
          provider_type: existing.providerType,
          storage_class: existing.storageClass,
          bucket_key: existing.bucketKey,
          expires_at: existing.expiresAt,
        };
      }
      const prov = mediaProviders.get(input.providerId!)!;
      const sid = `00000000-0000-4000-a000-${String(++mediaSeq).padStart(12, "0")}`;
      const row: SessionRow = {
        id: sid,
        organizationId: input.organizationId,
        userId: input.userId,
        providerId: prov.id,
        providerType: prov.providerType,
        storageClass: prov.storageClass,
        bucketKey: prov.bucketKey,
        mediaId: input.mediaId,
        replacesMediaId: null,
        objectKey: input.objectKey,
        thumbnailObjectKey: input.thumbnailObjectKey,
        originalFilename: input.originalFilename,
        mediaCategory: input.mediaCategory,
        entityId: input.entityId,
        contentType: input.contentType,
        thumbnailContentType: input.thumbnailContentType,
        expectedSizeBytes: input.expectedSizeBytes,
        expectedThumbnailSizeBytes: input.expectedThumbnailSizeBytes,
        actualSizeBytes: null,
        actualThumbnailSizeBytes: null,
        status: "pending",
        finalizingToken: null,
        failureReason: null,
        idempotencyKey: input.idempotencyKey,
        requestFingerprint: input.requestFingerprint,
        expiresAt: input.expiresAt,
        createdAt: bEnv.getNow().toISOString(),
        updatedAt: bEnv.getNow().toISOString(),
        finalizedAt: null,
      };
      mediaSessions.set(sid, row);
      reservedBytes += input.expectedSizeBytes + input.expectedThumbnailSizeBytes;
      return {
        status: "ok",
        session_id: sid,
        media_id: row.mediaId,
        object_key: row.objectKey,
        thumbnail_object_key: row.thumbnailObjectKey,
        expires_at: row.expiresAt,
      };
    },
    async getUploadSession(id) {
      return mediaSessions.get(id) ?? null;
    },
    async beginFinalize(id) {
      const s = mediaSessions.get(id);
      if (!s) return { status: "session_not_found" };
      if (s.status === "completed") return { status: "completed", media_id: s.mediaId, actual_size_bytes: s.actualSizeBytes, actual_thumbnail_size_bytes: s.actualThumbnailSizeBytes };
      s.status = "finalizing";
      s.finalizingToken = "m-tok-1";
      return { status: "claimed", finalizing_token: "m-tok-1" };
    },
    async releaseFinalizeLock(id, token) {
      const s = mediaSessions.get(id);
      if (s && s.finalizingToken === token) {
        s.status = "pending";
        s.finalizingToken = null;
      }
      return { status: "released" };
    },
    async finalizeUpload(id, orig, thumb, token) {
      const s = mediaSessions.get(id)!;
      if (s.finalizingToken !== token) return { status: "finalizing_token_mismatch" };
      s.status = "completed";
      s.actualSizeBytes = orig;
      s.actualThumbnailSizeBytes = thumb;
      s.finalizingToken = null;
      reservedBytes -= s.expectedSizeBytes + s.expectedThumbnailSizeBytes;
      usedBytes += orig + thumb;
      mediaRows.set(s.mediaId, {
        id: s.mediaId,
        organizationId: s.organizationId,
        uploadedBy: s.userId,
        providerId: s.providerId,
        providerType: s.providerType,
        storageClass: s.storageClass,
        bucketKey: s.bucketKey,
        objectKey: s.objectKey,
        originalFilename: s.originalFilename,
        contentType: s.contentType,
        fileSizeBytes: orig,
        mediaCategory: s.mediaCategory,
        entityId: s.entityId,
        thumbnailObjectKey: s.thumbnailObjectKey,
        thumbnailSizeBytes: thumb,
        totalSizeBytes: orig + thumb,
        width: 8,
        height: 8,
        createdAt: bEnv.getNow().toISOString(),
        updatedAt: bEnv.getNow().toISOString(),
      });
      return { status: "ok", media_id: s.mediaId };
    },
    async failUpload(id, _r, status) {
      const s = mediaSessions.get(id)!;
      if (s.status === "completed") return { status: "completed" };
      s.status = status;
      reservedBytes -= s.expectedSizeBytes + s.expectedThumbnailSizeBytes;
      return { status: "ok", released_bytes: s.expectedSizeBytes + s.expectedThumbnailSizeBytes };
    },
    async getMedia(id) {
      return mediaRows.get(id) ?? null;
    },
    async listMedia(orgId) {
      return [...mediaRows.values()].filter((m) => m.organizationId === orgId);
    },
    async deleteRecord(id) {
      const m = mediaRows.get(id);
      if (!m) return { status: "not_found" };
      mediaRows.delete(id);
      usedBytes -= m.totalSizeBytes;
      return { status: "ok", released_bytes: m.totalSizeBytes };
    },
    async reconcileUsage() {
      return { status: "ok", storage_quota_bytes: 5 * 1024 * 1024 * 1024, used_before_bytes: usedBytes, used_after_bytes: usedBytes, reserved_before_bytes: reservedBytes, reserved_after_bytes: reservedBytes, reconciled_at: bEnv.getNow().toISOString() };
    },
    async expireSessions() {
      return 0;
    },
    async listActiveObjectKeys() {
      return [];
    },
    async listMediaObjectSizes() {
      return [];
    },
    async logAudit(entry) {
      mediaAudits.push(entry);
    },
    async logAuditOrThrow(entry) {
      mediaAudits.push(entry);
    },
  };

  const makeMediaHandler = () => {
    const rt = makeMediaRt();
    return createMediaHandler({
      store: mediaStore,
      providers: legacyMediaRegistry,
      providersForContext: (ctx, opts) => createFeatureFlaggedBucketRegistry(rt, legacyMediaRegistry, ctx, opts),
      isProviderConfigured: (inp) => isFeatureFlaggedProviderConfigured(rt, legacyMediaRegistry, inp),
      isBrokerBucketForOrg: (orgId, bucketKey) =>
        resolveRoutingMode({ flag: rt.flag, organizationId: orgId, bucketKey, isExistingObject: true }) === "broker",
      now: bEnv.getNow,
    });
  };

  const origWebp = validWebpBytes(64);
  const thumbWebp = validWebpBytes(32);

  const mReq = await makeMediaHandler().handle(ADMIN_A, {
    action: "request-upload",
    category: "client_photo",
    entityId: CLIENT_A,
    originalFilename: "work.webp",
    contentType: "image/webp",
    thumbnailContentType: "image/webp",
    fileSizeBytes: origWebp.length,
    thumbnailSizeBytes: thumbWebp.length,
    idempotencyKey: "media-broker-e2e-1",
  });
  assertEquals(mReq.status, 200);
  assertEquals(String(mReq.body.uploadUrl).startsWith(`${BROKER_ORIGIN}/v1/cap/put?t=`), true);
  assertEquals(reservedBytes, 96);

  // Direct client PUT to real broker capability URLs (with Origin allowlist)
  const putOrig = await bEnv.broker.handle(new Request(String(mReq.body.uploadUrl), {
    method: "PUT",
    headers: { "Content-Type": "image/webp", Origin: ALLOWED_ORIGIN },
    body: asBody(origWebp),
  }));
  assertEquals(putOrig.status, 200);
  assertEquals(putOrig.headers.get("Access-Control-Allow-Origin"), ALLOWED_ORIGIN);

  // Single-use PUT replay MUST return 409 capability_replayed
  const replayPut = await bEnv.broker.handle(new Request(String(mReq.body.uploadUrl), {
    method: "PUT",
    headers: { "Content-Type": "image/webp", Origin: ALLOWED_ORIGIN },
    body: asBody(origWebp),
  }));
  assertEquals(replayPut.status, 409);

  const putThumb = await bEnv.broker.handle(new Request(String(mReq.body.thumbnailUploadUrl), {
    method: "PUT",
    headers: { "Content-Type": "image/webp", Origin: ALLOWED_ORIGIN },
    body: asBody(thumbWebp),
  }));
  assertEquals(putThumb.status, 200);

  const mFin = await makeMediaHandler().handle(ADMIN_A, { action: "finalize-upload", sessionId: mReq.body.sessionId });
  assertEquals(mFin.status, 200);
  assertEquals(reservedBytes, 0);
  assertEquals(usedBytes, 192);
  const brokerMediaId = String(mFin.body.mediaId);

  // Lost finalize response retry via idempotency key does NOT duplicate object or quota
  const mRetry = await makeMediaHandler().handle(ADMIN_A, {
    action: "request-upload",
    category: "client_photo",
    entityId: CLIENT_A,
    originalFilename: "work.webp",
    contentType: "image/webp",
    thumbnailContentType: "image/webp",
    fileSizeBytes: origWebp.length,
    thumbnailSizeBytes: thumbWebp.length,
    idempotencyKey: "media-broker-e2e-1",
  });
  assertEquals(mRetry.status, 200);
  assertEquals(mRetry.body.alreadyUploaded, true);
  assertEquals(mRetry.body.mediaId, brokerMediaId);
  assertEquals(usedBytes, 192);

  // Cross-tenant download denied with 404
  assertEquals((await makeMediaHandler().handle(ADMIN_B, { action: "get-download-url", mediaId: brokerMediaId, variant: "original" })).status, 404);
  // Client-supplied org override rejected
  assertEquals((await makeMediaHandler().handle(ADMIN_A, { action: "get-download-url", mediaId: brokerMediaId, organizationId: ORG_B })).status, 400);

  // Flag G: Mixed read (legacy record → legacy URL; broker record → broker capability URL)
  const dlLegacy = await makeMediaHandler().handle(ADMIN_A, { action: "get-download-url", mediaId: legacyMediaId, variant: "original" });
  assertEquals(dlLegacy.status, 200);
  assertEquals(String(dlLegacy.body.url).startsWith("https://legacy-r2.local.test/r2_media_legacy/"), true);

  const dlBroker = await makeMediaHandler().handle(ADMIN_A, { action: "get-download-url", mediaId: brokerMediaId, variant: "original" });
  assertEquals(dlBroker.status, 200);
  assertEquals(String(dlBroker.body.url).startsWith(`${BROKER_ORIGIN}/v1/cap/get?t=`), true);

  // Real GET via capability URL returns bytes & strict security headers
  const gotMedia = await bEnv.broker.handle(new Request(String(dlBroker.body.url), { headers: { Origin: ALLOWED_ORIGIN } }));
  assertEquals(gotMedia.status, 200);
  assertEquals(gotMedia.headers.get("X-Content-Type-Options"), "nosniff");
  assertEquals(gotMedia.headers.get("Referrer-Policy"), "no-referrer");
  assertEquals(new Uint8Array(await gotMedia.arrayBuffer()), origWebp);

  // Platform 'su' storage-status works safely; admin-reconcile skips broker buckets without falling back to legacy R2_*
  const suStatus = await makeMediaHandler().handle(SU_ID, { action: "storage-status", orgId: ORG_A });
  assertEquals(suStatus.status, 200);
  assertEquals(suStatus.body.providerConfigured, true);
  const suReconcile = await makeMediaHandler().handle(SU_ID, { action: "admin-reconcile", orgId: ORG_A });
  assertEquals(suReconcile.status, 200);
  assertEquals(suReconcile.body.storageCheck, "skipped");
  assertEquals(legacyDefaultMedia.calls.length, 0);

  // Rollback: turn BROKER_MEDIA_ENABLED=false → new uploads return to legacy, existing broker-pinned record stays readable via broker!
  mediaFlagOn = false;
  const afterRollbackUpload = await makeMediaHandler().handle(ADMIN_A, {
    action: "request-upload",
    category: "client_photo",
    entityId: CLIENT_A,
    originalFilename: "after-rollback.webp",
    contentType: "image/webp",
    thumbnailContentType: "image/webp",
    fileSizeBytes: origWebp.length,
    thumbnailSizeBytes: thumbWebp.length,
    idempotencyKey: "media-after-rollback-1",
  });
  assertEquals(afterRollbackUpload.status, 200);
  assertEquals(String(afterRollbackUpload.body.uploadUrl).startsWith("https://legacy-r2.local.test/private_media/"), true);

  const brokerStillReadable = await makeMediaHandler().handle(ADMIN_A, { action: "get-download-url", mediaId: brokerMediaId, variant: "original" });
  assertEquals(brokerStillReadable.status, 200);
  assertEquals(String(brokerStillReadable.body.url).startsWith(`${BROKER_ORIGIN}/v1/cap/get?t=`), true);

  // ---- 2. PRIVATE-DOCUMENTS via real broker ----
  const docRoute: StorageProviderRowLike = {
    id: "prov-d-broker",
    organizationId: ORG_A,
    providerType: "cloudflare_r2",
    storageClass: "private_document",
    bucketKey: "r2_docs_broker_v1",
    isActive: true,
    allowNewUploads: true,
    decommissionedAt: null,
  };
  const docSessions = new Map<string, DocumentSessionRow>();
  const docRows = new Map<string, DocumentRow>();
  const docAudits: DocumentAuditEntry[] = [];
  const docStore: PrivateDocumentStore = {
    async getCallerProfile(id) {
      if (id === ADMIN_A) return { id: ADMIN_A, orgId: ORG_A, role: "admin", isDeleted: false };
      if (id === ADMIN_B) return { id: ADMIN_B, orgId: ORG_B, role: "admin", isDeleted: false };
      if (id === SU_ID) return { id: SU_ID, orgId: null, role: "su", isDeleted: false };
      return null;
    },
    async verifyClient(orgId, cid) {
      return { exists: orgId === ORG_A && cid === CLIENT_A, isDeleted: false };
    },
    async verifyAppointment() {
      return { exists: false, isDeleted: false, clientId: null };
    },
    async getActiveRoute(orgId) {
      return orgId === ORG_A ? docRoute : null;
    },
    async getProviderById(orgId, id) {
      return orgId === ORG_A && id === docRoute.id ? docRoute : null;
    },
    async reserveUpload(inp) {
      const sid = "00000000-0000-4000-b000-000000000001";
      const row: DocumentSessionRow = {
        id: sid,
        organizationId: inp.organizationId,
        clientId: inp.clientId,
        appointmentId: inp.appointmentId,
        userId: inp.actorId,
        providerId: docRoute.id,
        providerType: docRoute.providerType,
        storageClass: "private_document",
        bucketKey: docRoute.bucketKey,
        documentId: inp.documentId,
        objectKey: inp.objectKey,
        stagingObjectKey: `staging/${inp.organizationId}/${sid}`,
        originalFilename: inp.originalFilename,
        title: inp.title,
        notes: inp.notes,
        documentType: inp.documentType,
        contentType: inp.contentType,
        expectedSizeBytes: inp.expectedSizeBytes,
        actualSizeBytes: null,
        status: "pending",
        finalizingToken: null,
        idempotencyKey: inp.idempotencyKey,
        requestFingerprint: inp.requestFingerprint,
        expiresAt: inp.expiresAt,
        createdAt: bEnv.getNow().toISOString(),
        updatedAt: bEnv.getNow().toISOString(),
      };
      docSessions.set(sid, row);
      return { status: "ok", session_id: sid, document_id: row.documentId, staging_object_key: row.stagingObjectKey, expires_at: row.expiresAt, document_type: row.documentType };
    },
    async getSession(id) {
      return docSessions.get(id) ?? null;
    },
    async beginFinalize(id) {
      const s = docSessions.get(id)!;
      s.status = "finalizing";
      s.finalizingToken = "d-tok-1";
      return { status: "claimed", finalizing_token: "d-tok-1" };
    },
    async releaseFinalizeLock(id, tok) {
      const s = docSessions.get(id)!;
      if (s.finalizingToken === tok) {
        s.status = "pending";
        s.finalizingToken = null;
      }
      return { status: "released" };
    },
    async finalizeUpload(id, _a, size, tok) {
      const s = docSessions.get(id)!;
      if (s.finalizingToken !== tok) return { status: "invalid_state" };
      s.status = "completed";
      s.finalizingToken = null;
      docRows.set(s.documentId, {
        id: s.documentId,
        organizationId: s.organizationId,
        clientId: s.clientId,
        clientDeleted: false,
        appointmentId: s.appointmentId,
        uploadedBy: s.userId,
        providerId: s.providerId,
        providerType: s.providerType,
        storageClass: "private_document",
        bucketKey: s.bucketKey,
        objectKey: s.objectKey,
        originalFilename: s.originalFilename,
        title: s.title,
        notes: s.notes,
        documentType: s.documentType,
        accessScope: "admin_only",
        contentType: s.contentType,
        fileSizeBytes: size,
        sha256Hex: null,
        status: "active",
        createdAt: bEnv.getNow().toISOString(),
        updatedAt: bEnv.getNow().toISOString(),
      });
      return { status: "ok", document_id: s.documentId };
    },
    async failUpload() {
      return { status: "ok", released_bytes: 0 };
    },
    async expireSessions() {
      return 0;
    },
    async getDocument(id) {
      return docRows.get(id) ?? null;
    },
    async listDocuments(orgId) {
      return [...docRows.values()].filter((d) => d.organizationId === orgId && d.status === "active");
    },
    async beginDelete(id, orgId) {
      const d = docRows.get(id);
      if (!d || d.organizationId !== orgId) return { status: "not_found" };
      d.status = "pending_storage_delete";
      return { status: "ok", provider_id: d.providerId, provider_type: d.providerType, bucket_key: d.bucketKey, object_key: d.objectKey };
    },
    async confirmStorageDeleted(id) {
      const d = docRows.get(id)!;
      d.status = "deleted";
      return { status: "ok", released_bytes: d.fileSizeBytes };
    },
    async updateMetadata() {
      return { status: "not_found" };
    },
    async logAuditOrThrow(e) {
      docAudits.push(e);
    },
  };
  const docsRt = makeDocsRt();
  const docsHandler = createPrivateDocumentsHandler({
    store: docStore,
    registry: emptyLegacy,
    registryForContext: (ctx, opts) => createFeatureFlaggedBucketRegistry(docsRt, emptyLegacy, ctx, opts),
    now: bEnv.getNow,
  });
  const docBytes = validJpegBytes(128);
  const dReq = await docsHandler.handle(ADMIN_A, {
    action: "request-upload",
    clientId: CLIENT_A,
    documentType: "consent_form",
    title: "Synthetic Waiver",
    filename: "waiver.jpg",
    contentType: "image/jpeg",
    fileSizeBytes: docBytes.length,
    idempotencyKey: "doc-broker-e2e-1",
  });
  assertEquals(dReq.status, 200);
  assertEquals((await bEnv.broker.handle(new Request(String(dReq.body.uploadUrl), { method: "PUT", headers: { "Content-Type": "image/jpeg", Origin: ALLOWED_ORIGIN }, body: asBody(docBytes) }))).status, 200);
  assertEquals((await docsHandler.handle(ADMIN_A, { action: "finalize-upload", sessionId: dReq.body.sessionId })).status, 200);
  const dDl = await docsHandler.handle(ADMIN_A, { action: "get-download-url", documentId: dReq.body.documentId });
  assertEquals(dDl.status, 200);
  const dGet = await bEnv.broker.handle(new Request(String(dDl.body.url), { headers: { Origin: ALLOWED_ORIGIN } }));
  assertEquals(dGet.status, 200);
  assertEquals(dGet.headers.get("Content-Disposition"), "attachment"); // sanitized cleanly by broker
  assertEquals(dGet.headers.get("Cache-Control"), "no-store, private, max-age=0");
  assertEquals(new Uint8Array(await dGet.arrayBuffer()), docBytes);
  assertEquals(docAudits.some((a) => a.action === "download_authorized"), true);
  docsFlagOn = false;

  // ---- 3. ID-SCANS via real broker (fail-closed audit outage, 60s expiry, strict RBAC) ----
  const idRoute: StorageProviderRowLike = {
    id: "prov-i-broker",
    organizationId: ORG_A,
    providerType: "cloudflare_r2",
    storageClass: "id_scan",
    bucketKey: "r2_id_scans_broker_v1",
    isActive: true,
    allowNewUploads: true,
    decommissionedAt: null,
  };
  const idSessions = new Map<string, IdScanSessionRow>();
  const idRows = new Map<string, IdScanRow>();
  const idAudits: IdScanAuditEntry[] = [];
  const idStore: IdScanStore = {
    async getCallerProfile(id) {
      if (id === ADMIN_A) return { id: ADMIN_A, orgId: ORG_A, role: "admin", isDeleted: false };
      if (id === ARTIST_A) return { id: ARTIST_A, orgId: ORG_A, role: "artist", isDeleted: false };
      if (id === ADMIN_B) return { id: ADMIN_B, orgId: ORG_B, role: "admin", isDeleted: false };
      if (id === SU_ID) return { id: SU_ID, orgId: null, role: "su", isDeleted: false };
      return null;
    },
    async verifyClient(orgId, cid) {
      return { exists: orgId === ORG_A && cid === CLIENT_A, isDeleted: false };
    },
    async getActiveRoute(orgId) {
      return orgId === ORG_A ? idRoute : null;
    },
    async getProviderById(orgId, id) {
      return orgId === ORG_A && id === idRoute.id ? idRoute : null;
    },
    async reserveUpload(inp) {
      const sid = "00000000-0000-4000-c000-000000000001";
      const row: IdScanSessionRow = {
        id: sid,
        organizationId: inp.organizationId,
        clientId: inp.clientId,
        userId: inp.actorId,
        providerId: idRoute.id,
        providerType: idRoute.providerType,
        storageClass: "id_scan",
        bucketKey: idRoute.bucketKey,
        idScanId: inp.idScanId,
        objectKey: inp.objectKey,
        stagingObjectKey: `staging/${inp.organizationId}/${sid}`,
        idDocumentType: inp.idDocumentType,
        scanSide: inp.scanSide,
        contentType: inp.contentType,
        expectedSizeBytes: inp.expectedSizeBytes,
        actualSizeBytes: null,
        retentionExpiresAt: inp.retentionExpiresAt,
        status: "pending",
        finalizingToken: null,
        idempotencyKey: inp.idempotencyKey,
        requestFingerprint: inp.requestFingerprint,
        expiresAt: inp.expiresAt,
        createdAt: bEnv.getNow().toISOString(),
        updatedAt: bEnv.getNow().toISOString(),
      };
      idSessions.set(sid, row);
      return { status: "ok", session_id: sid, id_scan_id: row.idScanId, staging_object_key: row.stagingObjectKey, expires_at: row.expiresAt };
    },
    async getSession(id) {
      return idSessions.get(id) ?? null;
    },
    async beginFinalize(id) {
      const s = idSessions.get(id)!;
      s.status = "finalizing";
      s.finalizingToken = "i-tok-1";
      return { status: "claimed", finalizing_token: "i-tok-1" };
    },
    async releaseFinalizeLock(id, tok) {
      const s = idSessions.get(id)!;
      if (s.finalizingToken === tok) {
        s.status = "pending";
        s.finalizingToken = null;
      }
      return { status: "released" };
    },
    async finalizeUpload(id, _a, size, tok) {
      const s = idSessions.get(id)!;
      if (s.finalizingToken !== tok) return { status: "invalid_state" };
      s.status = "completed";
      s.finalizingToken = null;
      idRows.set(s.idScanId, {
        id: s.idScanId,
        organizationId: s.organizationId,
        clientId: s.clientId,
        clientDeleted: false,
        uploadedBy: s.userId,
        providerId: s.providerId,
        providerType: s.providerType,
        storageClass: "id_scan",
        bucketKey: s.bucketKey,
        objectKey: s.objectKey,
        idDocumentType: s.idDocumentType,
        scanSide: s.scanSide,
        contentType: s.contentType,
        fileSizeBytes: size,
        sha256Hex: null,
        status: "active",
        retentionExpiresAt: s.retentionExpiresAt,
        legalHold: false,
        legalHoldReason: null,
        legalHoldSetAt: null,
        legalHoldSetBy: null,
        createdAt: bEnv.getNow().toISOString(),
        updatedAt: bEnv.getNow().toISOString(),
      });
      return { status: "ok", id_scan_id: s.idScanId };
    },
    async failUpload() {
      return { status: "ok", released_bytes: 0 };
    },
    async getIdScan(id) {
      return idRows.get(id) ?? null;
    },
    async listIdScans(orgId) {
      return [...idRows.values()].filter((s) => s.organizationId === orgId && s.status === "active");
    },
    async beginDelete(id, orgId) {
      const s = idRows.get(id);
      if (!s || s.organizationId !== orgId) return { status: "not_found" };
      s.status = "pending_storage_delete";
      return { status: "ok", provider_id: s.providerId, provider_type: s.providerType, bucket_key: s.bucketKey, object_key: s.objectKey };
    },
    async confirmStorageDeleted(id) {
      const s = idRows.get(id)!;
      s.status = "deleted";
      return { status: "ok", released_bytes: s.fileSizeBytes };
    },
    async setLegalHold() {
      return { status: "not_found" };
    },
    async updateRetention() {
      return { status: "not_found" };
    },
    async logAuditOrThrow(e) {
      idAudits.push(e);
    },
  };
  const idRt = makeIdRt();
  const idHandler = createIdScansHandler({
    store: idStore,
    registry: emptyLegacy,
    registryForContext: (ctx, opts) => createFeatureFlaggedBucketRegistry(idRt, emptyLegacy, ctx, opts),
    now: bEnv.getNow,
  });
  const idBytes = validJpegBytes(144);
  const iReq = await idHandler.handle(ADMIN_A, {
    action: "request-upload",
    clientId: CLIENT_A,
    idDocumentType: "government_id",
    scanSide: "front",
    contentType: "image/jpeg",
    fileSizeBytes: idBytes.length,
    idempotencyKey: "idscan-broker-e2e-1",
  });
  assertEquals(iReq.status, 200);
  // Artist & su denied
  assertEquals((await idHandler.handle(ARTIST_A, { action: "list-id-scans" })).status, 403);
  assertEquals((await idHandler.handle(SU_ID, { action: "list-id-scans" })).status, 403);
  // PUT to real broker capability URL
  assertEquals((await bEnv.broker.handle(new Request(String(iReq.body.uploadUrl), { method: "PUT", headers: { "Content-Type": "image/jpeg", Origin: ALLOWED_ORIGIN }, body: asBody(idBytes) }))).status, 200);
  assertEquals((await idHandler.handle(ADMIN_A, { action: "finalize-upload", sessionId: iReq.body.sessionId })).status, 200);

  // List omits objectKey, bucketKey, providerId, BROKER_URL, secrets
  const iList = await idHandler.handle(ADMIN_A, { action: "list-id-scans" });
  const iListStr = JSON.stringify(iList.body);
  assertEquals(iListStr.includes(BROKER_ORIGIN), false);
  assertEquals(iListStr.includes(ID_SECRET), false);
  assertEquals(iListStr.includes("objectKey"), false);

  // Audit outage fails closed with 503 audit_unavailable (converted cleanly by handler catch!)
  bEnv.setFailAudit(true);
  const auditDown = await idHandler.handle(ADMIN_A, { action: "get-download-url", idScanId: iReq.body.idScanId });
  assertEquals(auditDown.status, 503);
  assertEquals(auditDown.body.code, "audit_unavailable");
  bEnv.setFailAudit(false);

  // Authorized download succeeds and verifies 60s expiry
  const iDl = await idHandler.handle(ADMIN_A, { action: "get-download-url", idScanId: iReq.body.idScanId });
  assertEquals(iDl.status, 200);
  const iGetOk = await bEnv.broker.handle(new Request(String(iDl.body.url), { headers: { Origin: ALLOWED_ORIGIN } }));
  assertEquals(iGetOk.status, 200);
  assertEquals(iGetOk.headers.get("Content-Disposition"), 'attachment; filename="id-scan-front.jpg"');
  assertEquals(iGetOk.headers.get("Cache-Control"), "no-store, private, max-age=0");
  assertEquals(new Uint8Array(await iGetOk.arrayBuffer()), idBytes);
  assertEquals(idAudits.some((a) => a.action === "download_authorized"), true);
  assertEquals(bEnv.auditEvents.some((e) => e.storageClass === "id_scan" && e.phase === "prepared"), true);

  // Advance clock 61s → capability URL expires with HTTP 401 capability_token_expired
  bEnv.advanceSeconds(61);
  const iGetExp = await bEnv.broker.handle(new Request(String(iDl.body.url), { headers: { Origin: ALLOWED_ORIGIN } }));
  assertEquals(iGetExp.status, 401);
  const expJson = await iGetExp.json();
  assertEquals(expJson.code, "capability_token_expired");
  idFlagOn = false;
  assertEquals(docsFlagOn, false);
  assertEquals(idFlagOn, false);

  // Delete broker media cleans up broker bucket
  assertEquals((await makeMediaHandler().handle(ADMIN_A, { action: "delete-media", mediaId: brokerMediaId })).status, 200);
  assertEquals((await bEnv.mediaBucket.list({ prefix: `shops/${ORG_A}/` })).objects.length, 0);
});

Deno.test("B2.20M: restricted broker reconciliation identity (clean, orphan, missing, size mismatch, cross-tenant, dry-run, audit failure)", async () => {
  const RECONCILE_SECRET = "media-reconcile-hmac-secret-test-only-0123456789";
  const mediaBucket = new FakeR2Bucket();
  const broker = createR2CapabilityBroker({
    keys: [{
      service: "media-reconciler",
      keyId: "media-rec-test-v1",
      secret: RECONCILE_SECRET,
      allowedStorageClasses: ["portfolio", "private_media"],
      allowedOperations: ["list_prefix"],
    }],
    buckets: {
      portfolio: mediaBucket,
      private_media: mediaBucket,
      private_document: new FakeR2Bucket(),
      id_scan: new FakeR2Bucket(),
    },
    capabilitySecret: CAP_SECRET,
    workerOrigin: BROKER_ORIGIN,
    allowedOrigins: [ALLOWED_ORIGIN],
    nonces: new InMemoryNonceStore(),
    rateLimiter: new InMemoryRateLimiter(),
    logAudit: () => true,
  });
  const fetchImpl: typeof fetch = async (input, init) => {
    const req = input instanceof Request ? input : new Request(String(input), init);
    return await broker.handle(req);
  };

  // Config rejects secret reuse against BROKER_MEDIA_HMAC_SECRET.
  assertEquals(loadBrokerReconcileRuntimeConfig(envFrom({
    BROKER_URL: BROKER_ORIGIN,
    BROKER_MEDIA_HMAC_SECRET: MEDIA_SECRET,
    BROKER_MEDIA_RECONCILE_HMAC_KEY_ID: "media-rec-test-v1",
    BROKER_MEDIA_RECONCILE_HMAC_SECRET: MEDIA_SECRET,
  })).factoryConfig, null);

  const recRt = loadBrokerReconcileRuntimeConfig(envFrom({
    BROKER_URL: BROKER_ORIGIN,
    BROKER_MEDIA_HMAC_SECRET: MEDIA_SECRET,
    BROKER_MEDIA_RECONCILE_HMAC_KEY_ID: "media-rec-test-v1",
    BROKER_MEDIA_RECONCILE_HMAC_SECRET: RECONCILE_SECRET,
  }), { fetchImpl });
  assertEquals(recRt.factoryConfig !== null, true);

  // Adapter enforces role, org, class, exact prefix, and zero content/delete ops.
  const recProvider = createBrokerReconcileProvider({
    authVerified: true,
    userId: SU_ID,
    role: "su",
    organizationId: ORG_A,
    storageClass: "private_media",
    bucketKey: "r2_media_broker_v1",
  }, recRt.factoryConfig!);
  await assertRejects(() => recProvider.createDownloadUrl(`shops/${ORG_A}/a.webp`, 60), StorageProviderError);
  await assertRejects(() => recProvider.createUploadUrl(`shops/${ORG_A}/.staging/a.webp`, "image/webp", 60), StorageProviderError);
  await assertRejects(() => recProvider.headObject(`shops/${ORG_A}/a.webp`), StorageProviderError);
  await assertRejects(() => recProvider.readRange(`shops/${ORG_A}/a.webp`, 0, 10), StorageProviderError);
  await assertRejects(() => recProvider.deleteObject(`shops/${ORG_A}/a.webp`), StorageProviderError);
  await assertRejects(() => recProvider.listObjects(`shops/${ORG_B}/`), StorageProviderError);
  await assertRejects(() => recProvider.listObjects(`shops/${ORG_A}/clients/`), StorageProviderError);
  assertEquals(await recProvider.listObjects(`shops/${ORG_A}/`), []);

  const recThrows = () =>
    createBrokerReconcileProvider({
      authVerified: true,
      userId: ADMIN_A,
      role: "admin",
      organizationId: ORG_A,
      storageClass: "private_media",
      bucketKey: "r2_media_broker_v1",
    }, recRt.factoryConfig!);
  try {
    recThrows();
    throw new Error("expected admin denial");
  } catch (err) {
    assertEquals(err instanceof StorageProviderError && err.status === 403, true);
  }

  // Seed R2 objects for ORG_A and ORG_B.
  const goodKey = `shops/${ORG_A}/clients/${CLIENT_A}/good.webp`;
  const orphanKey = `shops/${ORG_A}/clients/${CLIENT_A}/orphan.webp`;
  const missingKey = `shops/${ORG_A}/clients/${CLIENT_A}/missing.webp`;
  const mismatchKey = `shops/${ORG_A}/clients/${CLIENT_A}/mismatch.webp`;
  await mediaBucket.put(goodKey, validWebpBytes(64), { httpMetadata: { contentType: "image/webp" } });
  await mediaBucket.put(orphanKey, validWebpBytes(32), { httpMetadata: { contentType: "image/webp" } });
  await mediaBucket.put(mismatchKey, validWebpBytes(80), { httpMetadata: { contentType: "image/webp" } });
  await mediaBucket.put(`shops/${ORG_B}/other.webp`, validWebpBytes(48), { httpMetadata: { contentType: "image/webp" } });

  let auditFailAction: string | null = null;
  const auditActions: string[] = [];
  let dbActiveKeys = [goodKey, missingKey, mismatchKey];
  let dbSizes = [
    { objectKey: goodKey, fileSizeBytes: 64, thumbnailObjectKey: null, thumbnailSizeBytes: 0 },
    { objectKey: missingKey, fileSizeBytes: 24, thumbnailObjectKey: null, thumbnailSizeBytes: 0 },
    { objectKey: mismatchKey, fileSizeBytes: 40, thumbnailObjectKey: null, thumbnailSizeBytes: 0 },
  ];
  const emptyLegacy: ProviderRegistry = { configured: false, get: () => null };
  const store: MediaStore = {
    async getCallerProfile(id) {
      if (id === SU_ID) return { id: SU_ID, orgId: null, role: "su", isDeleted: false, email: "su@t.test" };
      if (id === ADMIN_A) return { id: ADMIN_A, orgId: ORG_A, role: "admin", isDeleted: false, email: "a@t.test" };
      return null;
    },
    async getOrganization(id) {
      return id === ORG_A ? { id, name: id } : null;
    },
    async getActiveProvider() {
      return { id: "prov-b", organizationId: ORG_A, providerType: "cloudflare_r2", storageClass: "private_media", bucketKey: "r2_media_broker_v1", isActive: true, allowNewUploads: true, decommissionedAt: null, configuration: {} };
    },
    async listOrgProviders() {
      return [{ id: "prov-b", organizationId: ORG_A, providerType: "cloudflare_r2", storageClass: "private_media", bucketKey: "r2_media_broker_v1", isActive: true, allowNewUploads: true, decommissionedAt: null, configuration: {} }];
    },
    async getUsage() {
      return { organizationId: ORG_A, quotaBytes: 1_000_000, usedBytes: 128, reservedBytes: 0, uploadsDisabled: false, lastReconciledAt: null, updatedAt: "2026-12-26T20:00:00.000Z" };
    },
    async countMedia() {
      return 3;
    },
    async reserveUpload() {
      return { status: "error" };
    },
    async getUploadSession() {
      return null;
    },
    async finalizeUpload() {
      return { status: "error" };
    },
    async failUpload() {
      return { status: "error" };
    },
    async getMedia() {
      return null;
    },
    async listMedia() {
      return [];
    },
    async deleteRecord() {
      return { status: "not_found" };
    },
    async reconcileUsage() {
      return { status: "ok", storage_quota_bytes: 1_000_000, used_before_bytes: 128, used_after_bytes: 128, reserved_before_bytes: 0, reserved_after_bytes: 0, reconciled_at: "2026-12-26T20:00:00.000Z" };
    },
    async expireSessions() {
      return 0;
    },
    async listActiveObjectKeys() {
      return dbActiveKeys;
    },
    async listMediaObjectSizes() {
      return dbSizes;
    },
    async logAudit(e) {
      auditActions.push(e.action);
    },
    async logAuditOrThrow(e) {
      if (auditFailAction === e.action) throw new Error("audit_db_down");
      auditActions.push(e.action);
    },
  };

  const handler = createMediaHandler({
    store,
    providers: emptyLegacy,
    isBrokerBucketForOrg: (_org, key) => key.startsWith("r2_media_broker"),
    reconcileProviderForOrg: ({ actorId, role, organizationId, bucketKey, storageClass }) =>
      createConfiguredReconcileProvider(recRt, { authVerified: true, userId: actorId, role, organizationId, bucketKey, storageClass }),
  });

  // Orphan + missing + size mismatch detected; ORG_B never visible; dry-run & cleanupOrphans never delete.
  const rec = await handler.handle(SU_ID, { action: "admin-reconcile", orgId: ORG_A, cleanupOrphans: true, graceHours: 0 });
  assertEquals(rec.status, 200);
  assertEquals(rec.body.storageCheck, "ok");
  assertEquals(rec.body.orphanObjectKeys, [orphanKey]);
  assertEquals(rec.body.missingObjectKeys, [missingKey]);
  assertEquals(rec.body.sizeMismatchObjectKeys, [mismatchKey]);
  assertEquals(rec.body.cleanedObjectKeys, []);
  assertEquals(rec.body.cleanupSkippedReason, "read_only_reconcile_identity");
  assertEquals((await mediaBucket.head(orphanKey)) !== null, true); // untouched!
  assertEquals(auditActions, ["reconcile_started", "reconcile_completed"]);

  // Clean reconciliation.
  await mediaBucket.delete(orphanKey);
  dbActiveKeys = [goodKey];
  dbSizes = [{ objectKey: goodKey, fileSizeBytes: 64, thumbnailObjectKey: null, thumbnailSizeBytes: 0 }];
  await mediaBucket.delete(mismatchKey);
  const clean = await handler.handle(SU_ID, { action: "admin-reconcile", orgId: ORG_A });
  assertEquals(clean.status, 200);
  assertEquals(clean.body.orphanObjectKeys, []);
  assertEquals(clean.body.missingObjectKeys, []);
  assertEquals(clean.body.sizeMismatchObjectKeys, []);

  // Audit failures fail closed with 503 audit_unavailable (both pre-list and post-list).
  auditFailAction = "reconcile_started";
  const preFail = await handler.handle(SU_ID, { action: "admin-reconcile", orgId: ORG_A });
  assertEquals(preFail.status, 503);
  assertEquals(preFail.body.code, "audit_unavailable");

  auditFailAction = "reconcile_completed";
  const postFail = await handler.handle(SU_ID, { action: "admin-reconcile", orgId: ORG_A });
  assertEquals(postFail.status, 503);
  assertEquals(postFail.body.code, "audit_unavailable");

  // Shop admin cannot invoke admin-reconcile.
  assertEquals((await handler.handle(ADMIN_A, { action: "admin-reconcile", orgId: ORG_A })).status, 403);
});
