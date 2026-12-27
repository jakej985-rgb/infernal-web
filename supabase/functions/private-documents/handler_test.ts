import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import type { SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2";
import type { StorageProvider } from "../shared/storage/provider.ts";
import type { BucketRegistry, StorageProviderRowLike } from "../shared/storage/routing.ts";
import { createPrivateDocumentsHandler } from "./handler.ts";
import { createSupabasePrivateDocumentStore } from "./supabase_store.ts";
import type {
  CallerProfile,
  DocumentAuditEntry,
  DocumentRow,
  DocumentSessionRow,
  PrivateDocumentStore,
  ReserveDocumentInput,
} from "./store.ts";

const ORG_A = "org-alpha";
const ORG_B = "org-beta";
const CLIENT_A = "11111111-1111-4111-8111-111111111111";
const ADMIN_A = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const ARTIST_A = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const SU_ID = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const ADMIN_B = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";

function validJpeg(size = 128): Uint8Array {
  const bytes = new Uint8Array(size).fill(0x22);
  bytes.set([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10], 0);
  bytes.set([0xff, 0xd9], size - 2);
  return bytes;
}

class FakeBucket implements StorageProvider {
  readonly providerType = "cloudflare_r2";
  readonly objects = new Map<string, { bytes: Uint8Array; contentType: string; etag: string }>();
  lastPutOptions: Record<string, unknown> | undefined;
  lastGetOptions: Record<string, unknown> | undefined;
  lastGetTtl = 0;

  constructor(readonly bucketKey: string) {}

  put(key: string, bytes: Uint8Array, contentType = "image/jpeg") {
    this.objects.set(key, { bytes, contentType, etag: `"etag-${bytes.length}"` });
  }

  async createUploadUrl(key: string, _ct: string, ttl: number, now = new Date(), opts?: { contentLengthBytes?: number }) {
    this.lastPutOptions = { key, ttl, ...opts };
    return {
      url: `https://r2.fake/${this.bucketKey}/${key}?X-Amz-Signature=put`,
      expiresAt: new Date(now.getTime() + ttl * 1000).toISOString(),
    };
  }

  async createDownloadUrl(key: string, ttl: number, now = new Date(), opts?: Record<string, unknown>) {
    this.lastGetTtl = ttl;
    this.lastGetOptions = opts;
    return {
      url: `https://r2.fake/${this.bucketKey}/${key}?X-Amz-Signature=get`,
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
    return [...this.objects.entries()].map(([key, v]) => ({ key, size: v.bytes.length, lastModified: null }));
  }
}

function setup(opts: { allowPdf?: boolean; failAudit?: boolean } = {}) {
  const bucket = new FakeBucket("private_document");
  const drainingBucket = new FakeBucket("r2_docs_old");
  const registry: BucketRegistry = {
    get: (_t, key) => (key === "private_document" ? bucket : key === "r2_docs_old" ? drainingBucket : null),
  };
  const profiles = new Map<string, CallerProfile>([
    [ADMIN_A, { id: ADMIN_A, orgId: ORG_A, role: "admin", isDeleted: false }],
    [ARTIST_A, { id: ARTIST_A, orgId: ORG_A, role: "artist", isDeleted: false }],
    [SU_ID, { id: SU_ID, orgId: null, role: "su", isDeleted: false }],
    [ADMIN_B, { id: ADMIN_B, orgId: ORG_B, role: "admin", isDeleted: false }],
  ]);
  const providers = new Map<string, StorageProviderRowLike>([
    ["prov-active", {
      id: "prov-active",
      organizationId: ORG_A,
      providerType: "cloudflare_r2",
      storageClass: "private_document",
      bucketKey: "private_document",
      isActive: true,
      allowNewUploads: true,
      decommissionedAt: null,
    }],
    ["prov-old", {
      id: "prov-old",
      organizationId: ORG_A,
      providerType: "cloudflare_r2",
      storageClass: "private_document",
      bucketKey: "r2_docs_old",
      isActive: false,
      allowNewUploads: false,
      decommissionedAt: null,
    }],
  ]);
  const sessions = new Map<string, DocumentSessionRow>();
  const docs = new Map<string, DocumentRow>();
  const audits: DocumentAuditEntry[] = [];
  let seq = 0;

  const store: PrivateDocumentStore = {
    async getCallerProfile(id) {
      return profiles.get(id) ?? null;
    },
    async verifyClient(orgId, clientId) {
      return { exists: orgId === ORG_A && clientId === CLIENT_A, isDeleted: false };
    },
    async verifyAppointment() {
      return { exists: false, isDeleted: false, clientId: null };
    },
    async getActiveRoute(orgId) {
      return orgId === ORG_A ? providers.get("prov-active")! : null;
    },
    async getProviderById(orgId, id) {
      const p = providers.get(id);
      return p && p.organizationId === orgId ? p : null;
    },
    async reserveUpload(input: ReserveDocumentInput) {
      const existing = [...sessions.values()].find((s) => s.idempotencyKey === input.idempotencyKey && s.organizationId === input.organizationId);
      if (existing) {
        if (existing.requestFingerprint !== input.requestFingerprint) return { status: "idempotency_conflict" };
        if (existing.status === "completed") return { status: "completed", document_id: existing.documentId };
        return { status: "idempotent", session_id: existing.id, document_id: existing.documentId, staging_object_key: existing.stagingObjectKey, provider_id: existing.providerId, provider_type: existing.providerType, bucket_key: existing.bucketKey, object_key: existing.objectKey };
      }
      const sid = `00000000-0000-4000-8000-${String(++seq).padStart(12, "0")}`;
      const row: DocumentSessionRow = {
        id: sid,
        organizationId: input.organizationId,
        clientId: input.clientId,
        appointmentId: input.appointmentId,
        userId: input.actorId,
        providerId: "prov-active",
        providerType: "cloudflare_r2",
        storageClass: "private_document",
        bucketKey: "private_document",
        documentId: input.documentId,
        objectKey: input.objectKey,
        stagingObjectKey: `staging/${input.organizationId}/${sid}`,
        originalFilename: input.originalFilename,
        title: input.title,
        notes: input.notes,
        documentType: input.documentType,
        contentType: input.contentType,
        expectedSizeBytes: input.expectedSizeBytes,
        actualSizeBytes: null,
        status: "pending",
        finalizingToken: null,
        idempotencyKey: input.idempotencyKey,
        requestFingerprint: input.requestFingerprint,
        expiresAt: input.expiresAt,
        createdAt: new Date().toISOString(),
        updatedAt: new Date().toISOString(),
      };
      sessions.set(sid, row);
      return { status: "ok", session_id: sid, document_id: row.documentId, staging_object_key: row.stagingObjectKey, expires_at: row.expiresAt, document_type: row.documentType };
    },
    async getSession(id) {
      return sessions.get(id) ?? null;
    },
    async beginFinalize(id) {
      const s = sessions.get(id);
      if (!s) return { status: "session_not_found" };
      if (s.status === "completed") return { status: "completed", document_id: s.documentId, actual_size_bytes: s.actualSizeBytes };
      if (s.status === "finalizing") return { status: "finalizing" };
      if (s.status !== "pending") return { status: "invalid_state", session_status: s.status };
      s.status = "finalizing";
      s.finalizingToken = "tok-1";
      return { status: "claimed", finalizing_token: "tok-1" };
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
      docs.set(s.documentId, {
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
        createdAt: new Date().toISOString(),
        updatedAt: new Date().toISOString(),
      });
      return { status: "ok", document_id: s.documentId };
    },
    async failUpload(id, _actor, _reason, status) {
      const s = sessions.get(id);
      if (!s) return { status: "session_not_found" };
      if (s.status === "completed") return { status: "completed" };
      if (s.status === "finalizing") return { status: "finalizing" };
      s.status = status;
      return { status: "ok", released_bytes: s.expectedSizeBytes };
    },
    async expireSessions() {
      return 0;
    },
    async getDocument(id) {
      return docs.get(id) ?? null;
    },
    async listDocuments(orgId) {
      return [...docs.values()].filter((d) => d.organizationId === orgId && d.status === "active");
    },
    async beginDelete(id, orgId) {
      const d = docs.get(id);
      if (!d || d.organizationId !== orgId) return { status: "not_found" };
      if (d.status === "deleted") return { status: "already_deleted" };
      d.status = "pending_storage_delete";
      return { status: "ok", provider_id: d.providerId, provider_type: d.providerType, bucket_key: d.bucketKey, object_key: d.objectKey };
    },
    async confirmStorageDeleted(id) {
      const d = docs.get(id)!;
      d.status = "deleted";
      return { status: "ok", released_bytes: d.fileSizeBytes };
    },
    async updateMetadata() {
      return { status: "not_found" };
    },
    async logAuditOrThrow(entry) {
      if (opts.failAudit && entry.action === "download_authorized") {
        throw new Error("audit_down");
      }
      audits.push(entry);
    },
  };

  const handler = createPrivateDocumentsHandler({
    store,
    registry,
    allowPdf: opts.allowPdf ?? false,
    now: () => new Date("2026-12-25T18:00:00Z"),
  });
  return { handler, bucket, drainingBucket, sessions, docs, audits };
}

Deno.test("private-documents enforces admin-only role, disables PDF by default, and rejects forbidden fields", async () => {
  const { handler } = setup();
  const baseReq = {
    action: "request-upload",
    clientId: CLIENT_A,
    documentType: "consent_form",
    title: "Signed Waiver",
    filename: "waiver.jpg",
    contentType: "image/jpeg",
    fileSizeBytes: 128,
    idempotencyKey: "doc-idem-12345678",
  };
  assertEquals((await handler.handle(ARTIST_A, baseReq)).status, 403);
  assertEquals((await handler.handle(SU_ID, baseReq)).status, 403);
  assertEquals((await handler.handle(ADMIN_A, { ...baseReq, contentType: "application/pdf" })).status, 415);
  assertEquals((await handler.handle(ADMIN_A, { ...baseReq, providerId: "evil" })).status, 400);
});

Deno.test("private-documents upload, abort race guard, metadata redaction, fail-closed audit, and cross-org 404", async () => {
  const { handler, bucket, sessions, audits } = setup();
  const res = await handler.handle(ADMIN_A, {
    action: "request-upload",
    clientId: CLIENT_A,
    documentType: "waiver",
    title: "Waiver",
    filename: "waiver.jpg",
    contentType: "image/jpeg",
    fileSizeBytes: 128,
    idempotencyKey: "doc-upload-12345678",
  });
  assertEquals(res.status, 200);
  const sid = res.body.sessionId as string;
  const docId = res.body.documentId as string;
  assertEquals(bucket.lastPutOptions?.contentLengthBytes, 128);

  const session = sessions.get(sid)!;
  bucket.put(session.stagingObjectKey, validJpeg(128), "image/jpeg");

  // Finalize succeeds and blocks subsequent abort.
  const fin = await handler.handle(ADMIN_A, { action: "finalize-upload", sessionId: sid });
  assertEquals(fin.status, 200);
  const abort = await handler.handle(ADMIN_A, { action: "abort-upload", sessionId: sid });
  assertEquals(abort.status, 409);

  // List omits objectKey/providerId/bucketKey/signed URLs.
  const list = await handler.handle(ADMIN_A, { action: "list-documents" });
  assertEquals(list.status, 200);
  const listStr = JSON.stringify(list.body);
  assertEquals(listStr.includes("objectKey"), false);
  assertEquals(listStr.includes("providerId"), false);
  assertEquals(listStr.includes("X-Amz-"), false);

  // Cross-org download returns 404 (not 403) so existence is hidden.
  const xorg = await handler.handle(ADMIN_B, { action: "get-download-url", documentId: docId });
  assertEquals(xorg.status, 404);

  // Download logs audit before returning signed URL.
  const dl = await handler.handle(ADMIN_A, { action: "get-download-url", documentId: docId });
  assertEquals(dl.status, 200);
  assertEquals(bucket.lastGetTtl, 120);
  assertEquals(audits.some((a) => a.action === "download_authorized"), true);
});

Deno.test("private-documents fails closed when download audit write fails", async () => {
  const { handler, docs } = setup({ failAudit: true });
  const docId = "55555555-5555-4555-8555-555555555555";
  docs.set(docId, {
    id: docId,
    organizationId: ORG_A,
    clientId: CLIENT_A,
    clientDeleted: false,
    appointmentId: null,
    uploadedBy: ADMIN_A,
    providerId: "prov-old",
    providerType: "cloudflare_r2",
    storageClass: "private_document",
    bucketKey: "r2_docs_old",
    objectKey: `docs/${ORG_A}/${docId}`,
    originalFilename: "old.jpg",
    title: "Old",
    notes: "",
    documentType: "consent_form",
    accessScope: "admin_only",
    contentType: "image/jpeg",
    fileSizeBytes: 128,
    sha256Hex: null,
    status: "active",
    createdAt: new Date().toISOString(),
    updatedAt: new Date().toISOString(),
  });
  let threw = false;
  try {
    await handler.handle(ADMIN_A, { action: "get-download-url", documentId: docId });
  } catch {
    threw = true;
  }
  assertEquals(threw, true);
});

Deno.test("M1: private-documents abort and delete return indistinguishable 404 for nonexistent and cross-org IDs", async () => {
  const { handler } = setup();
  const req = await handler.handle(ADMIN_A, {
    action: "request-upload",
    clientId: CLIENT_A,
    documentType: "waiver",
    title: "Waiver",
    filename: "waiver.jpg",
    contentType: "image/jpeg",
    fileSizeBytes: 128,
    idempotencyKey: "doc-m1-oracle-1234",
  });
  const sidA = req.body.sessionId as string;
  const missingId = "99999999-9999-4999-8999-999999999999";

  const abortMissing = await handler.handle(ADMIN_B, { action: "abort-upload", sessionId: missingId });
  const abortCrossOrg = await handler.handle(ADMIN_B, { action: "abort-upload", sessionId: sidA });
  assertEquals(abortMissing.status, 404);
  assertEquals(abortCrossOrg.status, abortMissing.status);
  assertEquals(abortCrossOrg.body, abortMissing.body);

  const deleteMissing = await handler.handle(ADMIN_B, { action: "delete-document", documentId: missingId });
  const deleteCrossOrg = await handler.handle(ADMIN_B, { action: "delete-document", documentId: req.body.documentId as string });
  assertEquals(deleteMissing.status, 404);
  assertEquals(deleteCrossOrg.status, deleteMissing.status);
  assertEquals(deleteCrossOrg.body, deleteMissing.body);
});

Deno.test("A-03: verifyAppointment fails closed on 42703, RLS, transient, and malformed responses", async () => {
  const apptId = "77777777-7777-4777-8777-777777777777";
  const otherClientId = "88888888-8888-4888-8888-888888888888";

  const makeStore = (result: { data: unknown; error: { code?: string; message?: string } | null }) => {
    const fakeClient = {
      from() {
        return {
          select() {
            return {
              eq() {
                return {
                  eq() {
                    return {
                      maybeSingle: async () => result,
                    };
                  },
                };
              },
            };
          },
        };
      },
    } as unknown as SupabaseClient;
    return createSupabasePrivateDocumentStore(fakeClient);
  };

  // Valid appointment bound to CLIENT_A.
  const ok = await makeStore({
    data: { id: apptId, org_id: ORG_A, is_deleted: false, client_id: CLIENT_A.toUpperCase() },
    error: null,
  }).verifyAppointment(ORG_A, apptId);
  assertEquals(ok, { exists: true, isDeleted: false, clientId: CLIENT_A });

  // Cross-client appointment returns the actual owning clientId.
  const crossClient = await makeStore({
    data: { id: apptId, org_id: ORG_A, is_deleted: false, client_id: otherClientId },
    error: null,
  }).verifyAppointment(ORG_A, apptId);
  assertEquals(crossClient.clientId, otherClientId);

  // Undefined-column 42703, RLS 42501, and transient errors all fail closed.
  for (const err of [
    { code: "42703", message: "column client_id does not exist" },
    { code: "42501", message: "permission denied" },
    { code: "08006", message: "connection failure" },
  ]) {
    await assertRejects(() => makeStore({ data: null, error: err }).verifyAppointment(ORG_A, apptId));
  }

  // Malformed rows fail closed.
  for (const badData of [
    { id: apptId, org_id: ORG_B, is_deleted: false, client_id: CLIENT_A },
    { id: "wrong-id", org_id: ORG_A, is_deleted: false, client_id: CLIENT_A },
    { id: apptId, org_id: ORG_A, is_deleted: false, client_id: "not-a-uuid" },
    [],
  ]) {
    await assertRejects(() => makeStore({ data: badData, error: null }).verifyAppointment(ORG_A, apptId));
  }
});

Deno.test("A-10: private-documents rejects empty finalizing_token after claim", async () => {
  const bucket = new FakeBucket("private_document");
  const registry: BucketRegistry = { get: () => bucket };
  const sid = "00000000-0000-4000-8000-000000000099";
  let copyCalled = false;
  bucket.copyObject = async () => {
    copyCalled = true;
  };
  const session: DocumentSessionRow = {
    id: sid,
    organizationId: ORG_A,
    clientId: CLIENT_A,
    appointmentId: null,
    userId: ADMIN_A,
    providerId: "prov-active",
    providerType: "cloudflare_r2",
    storageClass: "private_document",
    bucketKey: "private_document",
    documentId: "55555555-5555-4555-8555-555555555555",
    objectKey: `docs/${ORG_A}/55555555-5555-4555-8555-555555555555`,
    stagingObjectKey: `staging/${ORG_A}/${sid}`,
    originalFilename: "a.jpg",
    title: "A",
    notes: "",
    documentType: "waiver",
    contentType: "image/jpeg",
    expectedSizeBytes: 128,
    actualSizeBytes: null,
    status: "pending",
    finalizingToken: null,
    idempotencyKey: "empty-tok-123456",
    requestFingerprint: "fp",
    expiresAt: "2099-01-01T00:00:00Z",
    createdAt: "2026-12-25T18:00:00Z",
    updatedAt: "2026-12-25T18:00:00Z",
  };
  const store = {
    ...({} as PrivateDocumentStore),
    getCallerProfile: async () => ({ id: ADMIN_A, orgId: ORG_A, role: "admin", isDeleted: false }),
    getSession: async () => session,
    beginFinalize: async () => ({ status: "claimed", finalizing_token: "" }),
  };
  const handler = createPrivateDocumentsHandler({ store, registry });
  const res = await handler.handle(ADMIN_A, { action: "finalize-upload", sessionId: sid });
  assertEquals(res.status, 409);
  assertEquals(copyCalled, false);
});
