import { assertEquals } from "jsr:@std/assert@1";
import type { StorageProvider } from "../shared/storage/provider.ts";
import type { BucketRegistry, StorageProviderRowLike } from "../shared/storage/routing.ts";
import { createIdScansHandler } from "./handler.ts";
import type {
  CallerProfile,
  IdScanAuditEntry,
  IdScanRow,
  IdScanSessionRow,
  IdScanStore,
  ReserveIdScanInput,
} from "./store.ts";

const ORG_A = "org-alpha";
const ORG_B = "org-beta";
const CLIENT_A = "11111111-1111-4111-8111-111111111111";
const CLIENT_DEL = "22222222-2222-4222-8222-222222222222";
const ADMIN_A = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const ARTIST_A = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const SU_ID = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const ADMIN_B = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";
const DELETED_ADMIN = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee";

function validJpeg(size = 128): Uint8Array {
  const bytes = new Uint8Array(size).fill(0x33);
  bytes.set([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10], 0);
  bytes.set([0xff, 0xd9], size - 2);
  return bytes;
}

class FakeIdBucket implements StorageProvider {
  readonly providerType = "cloudflare_r2";
  readonly objects = new Map<string, { bytes: Uint8Array; contentType: string; etag: string }>();
  lastPutTtl = 0;
  lastGetTtl = 0;
  lastPutLength: number | undefined;
  signedGetCount = 0;

  constructor(readonly bucketKey: string) {}

  put(key: string, bytes: Uint8Array, contentType = "image/jpeg") {
    this.objects.set(key, { bytes, contentType, etag: `"etag-${bytes.length}"` });
  }

  async createUploadUrl(key: string, _ct: string, ttl: number, now = new Date(), opts?: { contentLengthBytes?: number }) {
    this.lastPutTtl = ttl;
    this.lastPutLength = opts?.contentLengthBytes;
    return {
      url: `https://r2.id.fake/${key}?X-Amz-Signature=put-id`,
      expiresAt: new Date(now.getTime() + ttl * 1000).toISOString(),
    };
  }

  async createDownloadUrl(key: string, ttl: number, now = new Date()) {
    this.signedGetCount += 1;
    this.lastGetTtl = ttl;
    return {
      url: `https://r2.id.fake/${key}?X-Amz-Signature=get-id`,
      expiresAt: new Date(now.getTime() + ttl * 1000).toISOString(),
    };
  }

  async headObject(key: string) {
    const obj = this.objects.get(key);
    return obj ? { contentLength: obj.bytes.length, contentType: obj.contentType, etag: obj.etag, lastModified: null } : null;
  }

  async readPrefix(key: string, n: number) {
    const obj = this.objects.get(key);
    return obj ? obj.bytes.slice(0, n) : null;
  }

  async readRange(key: string, start: number, end: number) {
    const obj = this.objects.get(key);
    return obj ? obj.bytes.slice(start, end + 1) : null;
  }

  async copyObject(src: string, dst: string, opts?: { contentType?: string }) {
    const obj = this.objects.get(src);
    if (!obj) throw new Error("missing source");
    this.objects.set(dst, { ...obj, contentType: opts?.contentType ?? obj.contentType });
  }

  async deleteObject(key: string) {
    this.objects.delete(key);
  }

  async listObjects() {
    return [];
  }
}

function setup(opts: { failDownloadAudit?: boolean } = {}) {
  const bucket = new FakeIdBucket("id_scan");
  const registry: BucketRegistry = {
    get: (_t, key) => (key === "id_scan" ? bucket : null),
  };
  const profiles = new Map<string, CallerProfile>([
    [ADMIN_A, { id: ADMIN_A, orgId: ORG_A, role: "admin", isDeleted: false }],
    [ARTIST_A, { id: ARTIST_A, orgId: ORG_A, role: "artist", isDeleted: false }],
    [SU_ID, { id: SU_ID, orgId: null, role: "su", isDeleted: false }],
    [ADMIN_B, { id: ADMIN_B, orgId: ORG_B, role: "admin", isDeleted: false }],
    [DELETED_ADMIN, { id: DELETED_ADMIN, orgId: ORG_A, role: "admin", isDeleted: true }],
  ]);
  const route: StorageProviderRowLike = {
    id: "prov-id",
    organizationId: ORG_A,
    providerType: "cloudflare_r2",
    storageClass: "id_scan",
    bucketKey: "id_scan",
    isActive: true,
    allowNewUploads: true,
    decommissionedAt: null,
  };
  const sessions = new Map<string, IdScanSessionRow>();
  const scans = new Map<string, IdScanRow>();
  const audits: IdScanAuditEntry[] = [];
  let seq = 0;

  const store: IdScanStore = {
    async getCallerProfile(id) {
      return profiles.get(id) ?? null;
    },
    async verifyClient(orgId, clientId) {
      if (orgId === ORG_A && clientId === CLIENT_A) return { exists: true, isDeleted: false };
      if (orgId === ORG_A && clientId === CLIENT_DEL) return { exists: true, isDeleted: true };
      return { exists: false, isDeleted: false };
    },
    async getActiveRoute(orgId) {
      return orgId === ORG_A ? route : null;
    },
    async getProviderById(orgId, id) {
      return orgId === ORG_A && id === route.id ? route : null;
    },
    async reserveUpload(input: ReserveIdScanInput) {
      const sid = `00000000-0000-4000-9000-${String(++seq).padStart(12, "0")}`;
      const row: IdScanSessionRow = {
        id: sid,
        organizationId: input.organizationId,
        clientId: input.clientId,
        userId: input.actorId,
        providerId: route.id,
        providerType: route.providerType,
        storageClass: "id_scan",
        bucketKey: "id_scan",
        idScanId: input.idScanId,
        objectKey: input.objectKey,
        stagingObjectKey: `staging/${input.organizationId}/${sid}`,
        idDocumentType: input.idDocumentType,
        scanSide: input.scanSide,
        contentType: input.contentType,
        expectedSizeBytes: input.expectedSizeBytes,
        actualSizeBytes: null,
        retentionExpiresAt: input.retentionExpiresAt,
        status: "pending",
        finalizingToken: null,
        idempotencyKey: input.idempotencyKey,
        requestFingerprint: input.requestFingerprint,
        expiresAt: input.expiresAt,
        createdAt: new Date().toISOString(),
        updatedAt: new Date().toISOString(),
      };
      sessions.set(sid, row);
      return { status: "ok", session_id: sid, id_scan_id: row.idScanId, staging_object_key: row.stagingObjectKey, expires_at: row.expiresAt };
    },
    async getSession(id) {
      return sessions.get(id) ?? null;
    },
    async beginFinalize(id) {
      const s = sessions.get(id);
      if (!s) return { status: "session_not_found" };
      if (s.status !== "pending") return { status: "invalid_state", session_status: s.status };
      s.status = "finalizing";
      s.finalizingToken = "id-tok-1";
      return { status: "claimed", finalizing_token: "id-tok-1" };
    },
    async releaseFinalizeLock(id, token) {
      const s = sessions.get(id);
      if (s && s.finalizingToken === token) {
        s.status = "pending";
        s.finalizingToken = null;
      }
      return { status: "released" };
    },
    async finalizeUpload(id, _actor, size, token) {
      const s = sessions.get(id)!;
      if (s.finalizingToken !== token) return { status: "invalid_state" };
      s.status = "completed";
      s.actualSizeBytes = size;
      s.finalizingToken = null;
      scans.set(s.idScanId, {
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
        createdAt: new Date().toISOString(),
        updatedAt: new Date().toISOString(),
      });
      return { status: "ok", id_scan_id: s.idScanId };
    },
    async failUpload(id, _actor, _reason, status) {
      const s = sessions.get(id)!;
      if (s.status === "completed") return { status: "completed" };
      s.status = status;
      return { status: "ok", released_bytes: s.expectedSizeBytes };
    },
    async getIdScan(id) {
      return scans.get(id) ?? null;
    },
    async listIdScans(orgId) {
      return [...scans.values()].filter((s) => s.organizationId === orgId && s.status === "active");
    },
    async beginDelete(id, orgId) {
      const s = scans.get(id);
      if (!s || s.organizationId !== orgId) return { status: "not_found" };
      if (s.legalHold) return { status: "legal_hold_active" };
      s.status = "pending_storage_delete";
      return { status: "ok", provider_id: s.providerId, provider_type: s.providerType, bucket_key: s.bucketKey, object_key: s.objectKey };
    },
    async confirmStorageDeleted(id) {
      const s = scans.get(id)!;
      s.status = "deleted";
      return { status: "ok", released_bytes: s.fileSizeBytes };
    },
    async setLegalHold(id, orgId, _actor, hold, reason) {
      const s = scans.get(id);
      if (!s || s.organizationId !== orgId) return { status: "not_found" };
      s.legalHold = hold;
      s.legalHoldReason = reason;
      return { status: "ok", id_scan_id: id };
    },
    async updateRetention(id, orgId, _actor, ret) {
      const s = scans.get(id);
      if (!s || s.organizationId !== orgId) return { status: "not_found" };
      s.retentionExpiresAt = ret;
      return { status: "ok", id_scan_id: id };
    },
    async logAuditOrThrow(entry) {
      if (opts.failDownloadAudit && entry.action === "download_authorized") {
        throw new Error("audit_down");
      }
      audits.push(entry);
    },
  };

  const handler = createIdScansHandler({ store, registry, now: () => new Date("2026-12-25T18:00:00Z") });
  return { handler, bucket, sessions, scans, audits };
}

Deno.test("id-scans denies artist, platform su, deleted admin, PDF, >10 MiB, and forbidden PII/thumbnail fields", async () => {
  const { handler } = setup();
  const valid = {
    action: "request-upload",
    clientId: CLIENT_A,
    idDocumentType: "drivers_license",
    scanSide: "front",
    contentType: "image/jpeg",
    fileSizeBytes: 128,
    idempotencyKey: "idscan-idem-12345678",
  };
  assertEquals((await handler.handle(ARTIST_A, valid)).status, 403);
  assertEquals((await handler.handle(SU_ID, valid)).status, 403);
  assertEquals((await handler.handle(DELETED_ADMIN, valid)).status, 403);
  assertEquals((await handler.handle(ADMIN_A, { ...valid, clientId: CLIENT_DEL })).status, 409);
  assertEquals((await handler.handle(ADMIN_A, { ...valid, contentType: "application/pdf" })).status, 415);
  assertEquals((await handler.handle(ADMIN_A, { ...valid, contentType: "image/heic" })).status, 415);
  assertEquals((await handler.handle(ADMIN_A, { ...valid, fileSizeBytes: 10 * 1024 * 1024 + 1 })).status, 413);
  assertEquals((await handler.handle(ADMIN_A, { ...valid, filename: "alice-dl.jpg" })).status, 400);
  assertEquals((await handler.handle(ADMIN_A, { ...valid, idNumber: "D12345" })).status, 400);
  assertEquals((await handler.handle(ADMIN_A, { ...valid, thumbnailSizeBytes: 500 })).status, 400);
  assertEquals((await handler.handle(ADMIN_A, { ...valid, breakGlass: true })).status, 400);
});

Deno.test("id-scans enforces opaque keys, 180s/60s TTLs, legal hold, cross-org 404, and redacted metadata", async () => {
  const { handler, bucket, sessions, scans, audits } = setup();
  const res = await handler.handle(ADMIN_A, {
    action: "request-upload",
    clientId: CLIENT_A,
    idDocumentType: "passport",
    scanSide: "single",
    contentType: "image/jpeg",
    fileSizeBytes: 128,
    idempotencyKey: "idscan-ok-12345678",
  });
  assertEquals(res.status, 200);
  assertEquals(bucket.lastPutTtl, 180);
  assertEquals(bucket.lastPutLength, 128);
  const sid = res.body.sessionId as string;
  const scanId = res.body.idScanId as string;
  const s = sessions.get(sid)!;
  assertEquals(s.objectKey, `o/${ORG_A}/${scanId}`);
  assertEquals(s.objectKey.includes(CLIENT_A), false);

  bucket.put(s.stagingObjectKey, validJpeg(128), "image/jpeg");
  assertEquals((await handler.handle(ADMIN_A, { action: "finalize-upload", sessionId: sid })).status, 200);

  // List omits objectKey, bucketKey, providerId, signed URLs.
  const list = await handler.handle(ADMIN_A, { action: "list-id-scans" });
  assertEquals(list.status, 200);
  const raw = JSON.stringify(list.body);
  assertEquals(raw.includes("objectKey"), false);
  assertEquals(raw.includes("o/org-alpha"), false);
  assertEquals(raw.includes("X-Amz-"), false);

  // Cross-org returns 404.
  assertEquals((await handler.handle(ADMIN_B, { action: "get-download-url", idScanId: scanId })).status, 404);

  // Download TTL is 60s and audit row precedes signing.
  const dl = await handler.handle(ADMIN_A, { action: "get-download-url", idScanId: scanId });
  assertEquals(dl.status, 200);
  assertEquals(bucket.lastGetTtl, 60);
  assertEquals(audits.some((a) => a.action === "download_authorized"), true);

  // Legal hold blocks manual deletion until released.
  assertEquals((await handler.handle(ADMIN_A, { action: "set-legal-hold", idScanId: scanId, legalHold: true, reason: "Pending inquiry" })).status, 200);
  assertEquals((await handler.handle(ADMIN_A, { action: "delete-id-scan", idScanId: scanId })).status, 409);
  assertEquals(scans.get(scanId)?.status, "active");

  assertEquals((await handler.handle(ADMIN_A, { action: "set-legal-hold", idScanId: scanId, legalHold: false, reason: "Inquiry closed" })).status, 200);
  assertEquals((await handler.handle(ADMIN_A, { action: "delete-id-scan", idScanId: scanId })).status, 200);
  assertEquals(scans.get(scanId)?.status, "deleted");
});

Deno.test("id-scans never invokes createDownloadUrl when audit insert fails", async () => {
  const { handler, bucket, scans } = setup({ failDownloadAudit: true });
  const scanId = "66666666-6666-4666-8666-666666666666";
  scans.set(scanId, {
    id: scanId,
    organizationId: ORG_A,
    clientId: CLIENT_A,
    clientDeleted: false,
    uploadedBy: ADMIN_A,
    providerId: "prov-id",
    providerType: "cloudflare_r2",
    storageClass: "id_scan",
    bucketKey: "id_scan",
    objectKey: `o/${ORG_A}/${scanId}`,
    idDocumentType: "government_id",
    scanSide: "front",
    contentType: "image/jpeg",
    fileSizeBytes: 128,
    sha256Hex: null,
    status: "active",
    retentionExpiresAt: null,
    legalHold: false,
    legalHoldReason: null,
    legalHoldSetAt: null,
    legalHoldSetBy: null,
    createdAt: new Date().toISOString(),
    updatedAt: new Date().toISOString(),
  });
  let threw = false;
  try {
    await handler.handle(ADMIN_A, { action: "get-download-url", idScanId: scanId });
  } catch {
    threw = true;
  }
  assertEquals(threw, true);
  assertEquals(bucket.signedGetCount, 0);
});

Deno.test("M1: id-scans abort and delete return indistinguishable 404 for nonexistent and cross-org IDs", async () => {
  const { handler, bucket, sessions } = setup();
  const req = await handler.handle(ADMIN_A, {
    action: "request-upload",
    clientId: CLIENT_A,
    idDocumentType: "passport",
    scanSide: "single",
    contentType: "image/jpeg",
    fileSizeBytes: 128,
    idempotencyKey: "idscan-m1-oracle-12",
  });
  const sidA = req.body.sessionId as string;
  const scanIdA = req.body.idScanId as string;
  const s = sessions.get(sidA)!;
  bucket.put(s.stagingObjectKey, validJpeg(128), "image/jpeg");
  const missingId = "99999999-9999-4999-8999-999999999999";

  const abortMissing = await handler.handle(ADMIN_B, { action: "abort-upload", sessionId: missingId });
  const abortCrossOrg = await handler.handle(ADMIN_B, { action: "abort-upload", sessionId: sidA });
  assertEquals(abortMissing.status, 404);
  assertEquals(abortCrossOrg.status, abortMissing.status);
  assertEquals(abortCrossOrg.body, abortMissing.body);

  assertEquals((await handler.handle(ADMIN_A, { action: "finalize-upload", sessionId: sidA })).status, 200);
  const deleteMissing = await handler.handle(ADMIN_B, { action: "delete-id-scan", idScanId: missingId });
  const deleteCrossOrg = await handler.handle(ADMIN_B, { action: "delete-id-scan", idScanId: scanIdA });
  assertEquals(deleteMissing.status, 404);
  assertEquals(deleteCrossOrg.status, deleteMissing.status);
  assertEquals(deleteCrossOrg.body, deleteMissing.body);
});

Deno.test("A-10: id-scans rejects empty finalizing_token after claim", async () => {
  const bucket = new FakeIdBucket("id_scan");
  const registry: BucketRegistry = { get: () => bucket };
  const sid = "00000000-0000-4000-9000-000000000099";
  let copyCalled = false;
  bucket.copyObject = async () => {
    copyCalled = true;
  };
  const session: IdScanSessionRow = {
    id: sid,
    organizationId: ORG_A,
    clientId: CLIENT_A,
    userId: ADMIN_A,
    providerId: "prov-id",
    providerType: "cloudflare_r2",
    storageClass: "id_scan",
    bucketKey: "id_scan",
    idScanId: "66666666-6666-4666-8666-666666666666",
    objectKey: `o/${ORG_A}/66666666-6666-4666-8666-666666666666`,
    stagingObjectKey: `staging/${ORG_A}/${sid}`,
    idDocumentType: "passport",
    scanSide: "single",
    contentType: "image/jpeg",
    expectedSizeBytes: 128,
    actualSizeBytes: null,
    retentionExpiresAt: null,
    status: "pending",
    finalizingToken: null,
    idempotencyKey: "id-empty-tok-1234",
    requestFingerprint: "fp",
    expiresAt: "2099-01-01T00:00:00Z",
    createdAt: "2026-12-25T18:00:00Z",
    updatedAt: "2026-12-25T18:00:00Z",
  };
  const store = {
    ...({} as IdScanStore),
    getCallerProfile: async () => ({ id: ADMIN_A, orgId: ORG_A, role: "admin", isDeleted: false }),
    getSession: async () => session,
    beginFinalize: async () => ({ status: "claimed", finalizing_token: "" }),
  };
  const handler = createIdScansHandler({ store, registry });
  const res = await handler.handle(ADMIN_A, { action: "finalize-upload", sessionId: sid });
  assertEquals(res.status, 409);
  assertEquals(copyCalled, false);
});
