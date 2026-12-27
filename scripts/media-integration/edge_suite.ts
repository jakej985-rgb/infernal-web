// End-to-end integration checks for the media-storage Edge Function against a
// real local PostgreSQL + PostgREST + S3-compatible storage server.
//
// The real handler.ts, supabase_store.ts (via supabase-js -> PostgREST -> the
// migrated database) and S3CompatibleStorageProvider (SigV4 presigned URLs to
// versitygw) are used. No mocks are involved.
//
// Safety: refuses to run against a non-local database or storage endpoint.
// Usage:
//   DATABASE_URL=postgres://postgres:postgres@127.0.0.1:55432/infernal_test \
//   SUPABASE_URL=http://127.0.0.1:3003 SUPABASE_SERVICE_ROLE_KEY=... \
//   S3_ENDPOINT=http://127.0.0.1:59000 S3_BUCKET=infernal-media \
//   S3_ACCESS_KEY_ID=test-access-key S3_SECRET_ACCESS_KEY=test-secret-key \
//     deno run --node-modules-dir=auto --allow-net --allow-env --allow-read \
//       scripts/media-integration/edge_suite.ts

import pg from "npm:pg@8";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { createMediaHandler } from "../../supabase/functions/media-storage/handler.ts";
import { createSupabaseMediaStore } from "../../supabase/functions/media-storage/supabase_store.ts";
import { S3CompatibleStorageProvider } from "../../supabase/functions/media-storage/provider.ts";

const env = (name: string, fallback = "") => (Deno.env.get(name) ?? fallback).trim();

const databaseUrl = env("DATABASE_URL", "postgres://postgres:postgres@127.0.0.1:55432/infernal_test");
const supabaseUrl = env("SUPABASE_URL", "http://127.0.0.1:3003");
const serviceKey = env("SUPABASE_SERVICE_ROLE_KEY");
const s3Endpoint = env("S3_ENDPOINT", "http://127.0.0.1:59000");
const s3Bucket = env("S3_BUCKET", "infernal-media");
const s3AccessKey = env("S3_ACCESS_KEY_ID", "test-access-key");
const s3SecretKey = env("S3_SECRET_ACCESS_KEY", "test-secret-key");

function isLocal(hostname: string): boolean {
  return ["localhost", "127.0.0.1", "::1"].includes(hostname);
}
if (
  !isLocal(new URL(databaseUrl).hostname) ||
  !isLocal(new URL(s3Endpoint).hostname) ||
  !isLocal(new URL(supabaseUrl).hostname)
) {
  console.error("Refusing to run: database, Supabase and S3 endpoints must all be localhost test services.");
  Deno.exit(2);
}
if (!serviceKey) {
  console.error("SUPABASE_SERVICE_ROLE_KEY is required (local test service-role JWT).");
  Deno.exit(2);
}

const QUOTA_5G = 5368709120;
const SU = "00000000-0000-4000-8000-0000000000a1";
const ADMIN_A = "00000000-0000-4000-8000-0000000000a2";
const ARTIST_A = "00000000-0000-4000-8000-0000000000a3";
const ARTIST_A2 = "00000000-0000-4000-8000-0000000000a4";
const ADMIN_B = "00000000-0000-4000-8000-0000000000a5";
const ARTIST_B = "00000000-0000-4000-8000-0000000000a6";
const NO_ORG = "00000000-0000-4000-8000-0000000000a7";
const MISSING_USER = "00000000-0000-4000-8000-0000000000ff";

const db = new pg.Client({ connectionString: databaseUrl });
await db.connect();

const supabase = createClient(supabaseUrl, serviceKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const store = createSupabaseMediaStore(supabase);
const provider = new S3CompatibleStorageProvider("cloudflare_r2", {
  accountId: "local-test",
  accessKeyId: s3AccessKey,
  secretAccessKey: s3SecretKey,
  bucket: s3Bucket,
  endpoint: s3Endpoint,
  bucketKey: "private_media",
});
const registry = {
  configured: true,
  get: (type: string, bucketKey?: string) => {
    if (type !== "cloudflare_r2" && type !== "s3_compatible") return null;
    if (!bucketKey || bucketKey === "private_media") return provider;
    return null; // Never exposes private_document or id_scan buckets.
  },
};
const handler = createMediaHandler({ store, providers: registry });

let passed = 0;
let failed = 0;
const failures: string[] = [];
function check(name: string, condition: boolean, detail = "") {
  if (condition) {
    passed++;
    console.log(`PASS ${name}`);
  } else {
    failed++;
    failures.push(name);
    console.log(`FAIL ${name}${detail ? ` — ${detail}` : ""}`);
  }
}
function brief(value: unknown, max = 500): string {
  const text = JSON.stringify(value) ?? String(value);
  return text.length > max ? `${text.slice(0, max)}…` : text;
}

function webp(total: number, fill = 0x41): Uint8Array {
  if (total < 20) throw new Error("WebP test bytes need at least 20 bytes");
  const bytes = new Uint8Array(total).fill(fill);
  bytes.set([0x52, 0x49, 0x46, 0x46], 0); // RIFF
  new DataView(bytes.buffer).setUint32(4, total - 8, true);
  bytes.set([0x57, 0x45, 0x42, 0x50], 8); // WEBP
  bytes.set([0x56, 0x50, 0x38, 0x20], 12); // "VP8 "
  new DataView(bytes.buffer).setUint32(16, total - 20, true);
  return bytes;
}

const PNG_BYTES = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01]);

async function deletePrefix(prefix: string) {
  const objects = await provider.listObjects(prefix);
  for (const object of objects) await provider.deleteObject(object.key);
}

async function resetDatabase() {
  // storage_audit_logs is append-only (migration 36 trigger); never delete rows.
  await db.query(`
    DELETE FROM public.media_upload_sessions;
    DELETE FROM public.media_objects;
    DELETE FROM public.organization_storage_usage;
    DELETE FROM public.storage_providers;
    DELETE FROM public.users;
    DELETE FROM public.organizations;
    DELETE FROM auth.users;
    UPDATE public.platform_settings
    SET max_active_shops = 10, initial_storage_quota_bytes = ${QUOTA_5G},
        default_storage_provider = 'cloudflare_r2', updated_at = now()
    WHERE id = 1;
  `);
  await db.query("INSERT INTO public.organizations (id, name) VALUES ('org-a', 'Shop A'), ('org-b', 'Shop B')");
  for (const [id, email] of [
    [SU, "su@test.local"],
    [ADMIN_A, "admin-a@test.local"],
    [ARTIST_A, "artist-a@test.local"],
    [ARTIST_A2, "artist-a2@test.local"],
    [ADMIN_B, "admin-b@test.local"],
    [ARTIST_B, "artist-b@test.local"],
    [NO_ORG, "no-org@test.local"],
  ] as const) {
    await db.query("INSERT INTO auth.users (id, email) VALUES ($1, $2)", [id, email]);
  }
  await db.query(
    `INSERT INTO public.users (id, org_id, email, role) VALUES
      ($1, NULL, 'su@test.local', 'su'),
      ($2, 'org-a', 'admin-a@test.local', 'admin'),
      ($3, 'org-a', 'artist-a@test.local', 'artist'),
      ($4, 'org-a', 'artist-a2@test.local', 'artist'),
      ($5, 'org-b', 'admin-b@test.local', 'admin'),
      ($6, 'org-b', 'artist-b@test.local', 'artist'),
      ($7, NULL, 'no-org@test.local', 'artist')`,
    [SU, ADMIN_A, ARTIST_A, ARTIST_A2, ADMIN_B, ARTIST_B, NO_ORG],
  );
}

async function usage(org: string) {
  const result = await db.query(
    "SELECT storage_quota_bytes, storage_used_bytes, storage_reserved_bytes, uploads_disabled FROM public.organization_storage_usage WHERE organization_id = $1",
    [org],
  );
  const row = result.rows[0] ?? {};
  return {
    quota: Number(row.storage_quota_bytes ?? -1),
    used: Number(row.storage_used_bytes ?? -1),
    reserved: Number(row.storage_reserved_bytes ?? -1),
    disabled: row.uploads_disabled as boolean,
  };
}

async function resetOrg(org: string, quota = QUOTA_5G) {
  await deletePrefix(`shops/${org}/`);
  await db.query("DELETE FROM public.media_upload_sessions WHERE organization_id = $1", [org]);
  await db.query("DELETE FROM public.media_objects WHERE organization_id = $1", [org]);
  await db.query(
    `UPDATE public.organization_storage_usage
     SET storage_quota_bytes = $2, storage_used_bytes = 0, storage_reserved_bytes = 0,
         uploads_disabled = false, last_reconciled_at = NULL, updated_at = now()
     WHERE organization_id = $1`,
    [org, quota],
  );
}

async function platformSetQuota(org: string, bytes: number) {
  const client = new pg.Client({ connectionString: databaseUrl });
  await client.connect();
  try {
    await client.query("BEGIN");
    await client.query("SET LOCAL ROLE authenticated");
    await client.query("SELECT set_config('request.jwt.claims', $1, true)", [
      JSON.stringify({ sub: SU, role: "authenticated" }),
    ]);
    const result = await client.query("SELECT public.platform_set_storage_quota($1, $2) AS result", [org, bytes]);
    if (result.rows[0].result?.status !== "ok") throw new Error(`quota update failed: ${brief(result.rows[0].result)}`);
    await client.query("COMMIT");
  } catch (error) {
    try { await client.query("ROLLBACK"); } catch (_) { /* ignore */ }
    throw error;
  } finally {
    await client.end();
  }
}

type UploadSpec = {
  original: Uint8Array;
  thumb: Uint8Array;
  declaredOriginal?: number;
  declaredThumb?: number;
  idempotencyKey?: string;
  filename?: string;
  category?: string;
  entityId?: string;
  replacesMediaId?: string;
};

async function requestUpload(userId: string, spec: UploadSpec) {
  const idempotencyKey = spec.idempotencyKey ?? `upload:${crypto.randomUUID()}`;
  const response = await handler.handle(userId, {
    action: "request-upload",
    category: spec.category ?? "portfolio",
    contentType: "image/webp",
    fileSizeBytes: spec.declaredOriginal ?? spec.original.length,
    thumbnailSizeBytes: spec.declaredThumb ?? spec.thumb.length,
    idempotencyKey,
    filename: spec.filename ?? "test.webp",
    width: 100,
    height: 100,
    ...(spec.entityId ? { entityId: spec.entityId } : {}),
    ...(spec.replacesMediaId ? { replacesMediaId: spec.replacesMediaId } : {}),
  });
  return { response, idempotencyKey };
}

async function putBytes(url: string, bytes: Uint8Array, headers: Record<string, string>) {
  const response = await fetch(url, { method: "PUT", headers, body: bytes });
  return response.status;
}

function keyFromPresignedUrl(url: string): string {
  const pathname = new URL(url).pathname;
  const raw = pathname.replace(/^\/[^/]+\//, "");
  return decodeURIComponent(raw);
}

async function uploadAndFinalize(userId: string, spec: UploadSpec) {
  const request = await requestUpload(userId, spec);
  if (request.response.status !== 200) return { request, putStatus: [] as number[], finalize: null };
  const body = request.response.body;
  const headers = (body.uploadHeaders as Record<string, string>) ?? { "Content-Type": "image/webp" };
  const thumbHeaders = (body.thumbnailUploadHeaders as Record<string, string>) ?? headers;
  const putStatus = [
    await putBytes(String(body.uploadUrl), spec.original, headers),
    await putBytes(String(body.thumbnailUploadUrl), spec.thumb, thumbHeaders),
  ];
  const finalize = await handler.handle(userId, { action: "finalize-upload", sessionId: body.sessionId });
  return { request, putStatus, finalize };
}

async function statusFor(userId: string, body: Record<string, unknown> = {}) {
  return await handler.handle(userId, { action: "storage-status", ...body });
}

try {
  await resetDatabase();
  await deletePrefix("shops/");

  // -------------------------------------------------------------------------
  // A. Initial 5 GiB quota, one shop scope, provider configuration
  // -------------------------------------------------------------------------
  const initialStatusB = await statusFor(ARTIST_B);
  check(
    "new shop starts with the 5 GiB quota through the real RPC stack",
    initialStatusB.status === 200 &&
      initialStatusB.body.storageQuotaBytes === QUOTA_5G &&
      initialStatusB.body.storageUsedBytes === 0 &&
      initialStatusB.body.warningLevel === "ok" &&
      initialStatusB.body.providerType === "cloudflare_r2" &&
      initialStatusB.body.providerConfigured === true,
    brief(initialStatusB),
  );
  const maskedStatusB = await statusFor(ARTIST_B, { orgId: "org-a" });
  check(
    "non-platform user cannot read another shop's storage status via orgId",
    maskedStatusB.status === 200 && maskedStatusB.body.organizationId === "org-b",
    brief(maskedStatusB),
  );

  // -------------------------------------------------------------------------
  // B. Happy path, exact Content-Length signing (V-05), signed URLs and downloads
  // -------------------------------------------------------------------------
  await resetOrg("org-a");
  const happyOriginal = webp(700);
  const happyThumb = webp(60);
  const happy = await uploadAndFinalize(ARTIST_A, {
    original: happyOriginal,
    thumb: happyThumb,
    declaredOriginal: 700,
    declaredThumb: 60,
    filename: "../../evil/My Photo (final).webp",
  });
  check(
    "request-upload and both presigned PUTs succeed (exact signed Content-Length)",
    happy.request.response.status === 200 && happy.putStatus.join(",") === "200,200" &&
      happy.request.response.body.signedContentLengthBytes === 700 &&
      happy.request.response.body.signedThumbnailContentLengthBytes === 60,
    brief({ request: happy.request.response, putStatus: happy.putStatus }),
  );
  const mismatchPut = await putBytes(
    String(happy.request.response.body.uploadUrl),
    webp(710),
    (happy.request.response.body.uploadHeaders as Record<string, string>) ?? { "Content-Type": "image/webp" },
  );
  check("V-05: presigned PUT rejects mismatched Content-Length at storage layer", mismatchPut === 403, `status=${mismatchPut}`);
  const happyReq = happy.request.response.body;
  const happyFin = happy.finalize;
  const mediaId = String(happyFin?.body.mediaId ?? "");
  const objectKey = String(happyReq.objectKey ?? "");
  const thumbKey = String(happyReq.thumbnailObjectKey ?? "");
  check(
    "object keys use the organization-scoped layout and never the user filename",
    /^shops\/org-a\/portfolio\/[0-9a-f-]{36}\/original\.webp$/.test(objectKey) &&
      /^shops\/org-a\/portfolio\/[0-9a-f-]{36}\/thumbnail\.webp$/.test(thumbKey) &&
      !objectKey.includes("evil") && !objectKey.includes("My Photo"),
    `${objectKey} / ${thumbKey}`,
  );
  check(
    "finalize uses actual stored object sizes, not declared sizes",
    happyFin?.status === 200 && happyFin.body.status === "uploaded" &&
      happyFin.body.fileSizeBytes === 700 && happyFin.body.thumbnailSizeBytes === 60 &&
      happyFin.body.totalSizeBytes === 760 && happyFin.body.alreadyFinalized === false,
    brief(happyFin),
  );
  const dbMedia = await db.query("SELECT original_filename, file_size_bytes, thumbnail_size_bytes, total_size_bytes FROM public.media_objects WHERE id = $1", [mediaId]);
  const usageAfterHappy = await usage("org-a");
  const headOrig = await provider.headObject(objectKey);
  const headThumb = await provider.headObject(thumbKey);
  check(
    "PostgreSQL accounting matches actual S3 object sizes (700 + 60 = 760)",
    usageAfterHappy.used === 760 && usageAfterHappy.reserved === 0 &&
      Number(dbMedia.rows[0]?.file_size_bytes) === 700 && Number(dbMedia.rows[0]?.thumbnail_size_bytes) === 60 &&
      headOrig?.contentLength === 700 && headOrig?.contentType === "image/webp" &&
      headThumb?.contentLength === 60 && headThumb?.contentType === "image/webp" &&
      dbMedia.rows[0]?.original_filename === "My Photo (final).webp",
    brief({ usageAfterHappy, db: dbMedia.rows[0], headOrig, headThumb }),
  );
  const statusAfterHappy = await statusFor(ARTIST_A);
  check(
    "storage-status reports one object and exact used bytes",
    statusAfterHappy.status === 200 && statusAfterHappy.body.objectCount === 1 &&
      statusAfterHappy.body.storageUsedBytes === 760 && statusAfterHappy.body.storageRemainingBytes === QUOTA_5G - 760,
    brief(statusAfterHappy),
  );

  const downloadResponse = await handler.handle(ARTIST_A, { action: "get-download-url", mediaId, variant: "original" });
  const download = downloadResponse.body;
  const downloadUrl = String(download.url ?? "");
  const downloadUrlParsed = new URL(downloadUrl);
  check(
    "signed download URL is short-lived (300 seconds) and uses SigV4 parameters",
    downloadResponse.status === 200 && downloadUrlParsed.searchParams.get("X-Amz-Expires") === "300" &&
      downloadUrlParsed.searchParams.has("X-Amz-Signature") && downloadUrlParsed.searchParams.has("X-Amz-Credential") &&
      download.fileSizeBytes === 700,
    brief(download),
  );
  const uploadUrlParsed = new URL(String(happyReq.uploadUrl));
  check(
    "presigned upload URLs expire after 300 seconds",
    uploadUrlParsed.searchParams.get("X-Amz-Expires") === "300" &&
      new URL(String(happyReq.thumbnailUploadUrl)).searchParams.get("X-Amz-Expires") === "300",
    brief({ uploadUrl: happyReq.uploadUrl }),
  );
  const getOriginal = await fetch(downloadUrl);
  const gotBytes = new Uint8Array(await getOriginal.arrayBuffer());
  check(
    "presigned download returns the exact uploaded original",
    getOriginal.status === 200 && gotBytes.length === 700 && gotBytes[0] === 0x52 && gotBytes[11] === 0x50,
    `status=${getOriginal.status} length=${gotBytes.length}`,
  );
  const happyStagingOriginal = keyFromPresignedUrl(String(happyReq.uploadUrl));
  const happyStagingThumbnail = keyFromPresignedUrl(String(happyReq.thumbnailUploadUrl));
  check(
    "upload URLs target staging keys, not the final media keys, and staging is cleaned after finalize",
    happyStagingOriginal.startsWith(`shops/org-a/.staging/${happyReq.sessionId}/`) &&
      happyStagingThumbnail.startsWith(`shops/org-a/.staging/${happyReq.sessionId}/`) &&
      happyStagingOriginal !== objectKey && happyStagingThumbnail !== thumbKey &&
      (await provider.headObject(happyStagingOriginal)) === null &&
      (await provider.headObject(happyStagingThumbnail)) === null,
    brief({ happyStagingOriginal, happyStagingThumbnail, objectKey, thumbKey }),
  );
  const thumbDownload = await handler.handle(ARTIST_A, { action: "get-download-url", mediaId, variant: "thumbnail" });
  const getThumb = await fetch(String(thumbDownload.body.url ?? ""));
  const gotThumb = new Uint8Array(await getThumb.arrayBuffer());
  check(
    "thumbnail download variant returns the stored thumbnail",
    thumbDownload.status === 200 && getThumb.status === 200 && gotThumb.length === 60 && thumbDownload.body.fileSizeBytes === 60,
    brief({ thumbDownload: thumbDownload.body, status: getThumb.status, length: gotThumb.length }),
  );

  // Bucket privacy and signature tampering.
  const unsignedUrl = `${s3Endpoint}/${s3Bucket}/${objectKey}`;
  const unsignedGet = await fetch(unsignedUrl);
  check("bucket is private: unsigned GET is rejected", unsignedGet.status === 403, `status=${unsignedGet.status}`);
  const tampered = new URL(downloadUrl);
  const sig = tampered.searchParams.get("X-Amz-Signature") ?? "";
  tampered.searchParams.set("X-Amz-Signature", (sig[0] === "a" ? "b" : "a") + sig.slice(1));
  const tamperedGet = await fetch(tampered.toString());
  check("tampered download signature is rejected", tamperedGet.status === 403, `status=${tamperedGet.status}`);
  const tamperedPath = new URL(downloadUrl);
  tamperedPath.pathname = tamperedPath.pathname.replace("/original.webp", "/thumbnail.webp");
  const tamperedPathGet = await fetch(tamperedPath.toString());
  check("rewriting the object path of a signed URL is rejected", tamperedPathGet.status === 403, `status=${tamperedPathGet.status}`);

  // Unsigned / tampered upload URL behavior.
  const unsignedPut = await fetch(`${s3Endpoint}/${s3Bucket}/shops/org-a/portfolio/unsigned/original.webp`, {
    method: "PUT", headers: { "Content-Type": "image/webp" }, body: webp(30),
  });
  check("unsigned upload PUT is rejected", unsignedPut.status === 403, `status=${unsignedPut.status}`);

  // Real expiry: 1-second presigned URLs created directly with the provider.
  const shortDownload = await provider.createDownloadUrl(objectKey, 1);
  const shortUpload = await provider.createUploadUrl(thumbKey, "image/webp", 1);
  await new Promise((resolve) => setTimeout(resolve, 2300));
  const expiredGet = await fetch(shortDownload.url);
  const expiredPut = await fetch(shortUpload.url, {
    method: "PUT", headers: { "Content-Type": "image/webp" }, body: webp(60),
  });
  check(
    "expired presigned download and upload URLs are rejected",
    expiredGet.status === 403 && expiredPut.status === 403,
    `download=${expiredGet.status} upload=${expiredPut.status}`,
  );

  // Idempotency and replay behavior.
  const replayRequest = await requestUpload(ARTIST_A, {
    original: happyOriginal,
    thumb: happyThumb,
    declaredOriginal: 700,
    declaredThumb: 60,
    idempotencyKey: happy.request.idempotencyKey,
  });
  check(
    "re-requesting a completed upload is reported as already uploaded and does not reserve again",
    replayRequest.response.status === 200 && replayRequest.response.body.status === "completed" &&
      replayRequest.response.body.alreadyUploaded === true && replayRequest.response.body.mediaId === mediaId &&
      (await usage("org-a")).reserved === 0 && (await usage("org-a")).used === 760,
    brief(replayRequest.response),
  );
  const replayFinalize = await handler.handle(ARTIST_A, {
    action: "finalize-upload", sessionId: happyReq.sessionId,
  });
  check(
    "replayed finalize is idempotent and keeps the stored sizes",
    replayFinalize.status === 200 && replayFinalize.body.alreadyFinalized === true &&
      replayFinalize.body.fileSizeBytes === 700 && replayFinalize.body.thumbnailSizeBytes === 60 &&
      (await usage("org-a")).used === 760,
    brief(replayFinalize),
  );
  // Security: V-05 blocks oversized re-PUT with 403, and even an exact-size re-PUT
  // only writes to the staging key without altering finalized objects or quota.
  const oversizeReuseStatus = await putBytes(String(happyReq.uploadUrl), webp(2_000_000), happyReq.uploadHeaders);
  const overWriteStatus = await putBytes(String(happyReq.uploadUrl), webp(700), happyReq.uploadHeaders);
  const headAfterOverwrite = await provider.headObject(objectKey);
  const headThumbAfterOverwrite = await provider.headObject(thumbKey);
  const usageAfterOverwrite = await usage("org-a");
  check(
    "reusing a still-valid upload URL rejects oversized PUT (403) and exact-size PUT cannot alter finalized media",
    oversizeReuseStatus === 403 &&
      overWriteStatus === 200 &&
      (await provider.headObject(happyStagingOriginal))?.contentLength === 700 &&
      headAfterOverwrite?.contentLength === 700 && headAfterOverwrite?.contentType === "image/webp" &&
      headThumbAfterOverwrite?.contentLength === 60 &&
      usageAfterOverwrite.used === 760,
    brief({ oversizeReuseStatus, overWriteStatus, headAfterOverwrite, headThumbAfterOverwrite, usageAfterOverwrite }),
  );
  const overwriteReconcile = await handler.handle(SU, {
    action: "admin-reconcile", orgId: "org-a", cleanupOrphans: true, graceHours: 0,
  });
  check(
    "reconcile removes the re-created staging orphan and keeps finalized media and accounting intact",
    overwriteReconcile.status === 200 && overwriteReconcile.body.storageCheck === "ok" &&
      (overwriteReconcile.body.cleanedObjectKeys as string[]).includes(happyStagingOriginal) &&
      (overwriteReconcile.body.orphanObjectKeys as string[]).includes(happyStagingOriginal) &&
      !(overwriteReconcile.body.orphanObjectKeys as string[]).includes(objectKey) &&
      (overwriteReconcile.body.sizeMismatchObjectKeys as string[]).length === 0 &&
      (await provider.headObject(happyStagingOriginal)) === null &&
      (await provider.headObject(objectKey))?.contentLength === 700 &&
      (await usage("org-a")).used === 760,
    brief(overwriteReconcile.body),
  );

  // Pending idempotent request returns the same session and fresh URLs.
  const pendingSpec: UploadSpec = { original: webp(120), thumb: webp(20), idempotencyKey: "upload:idem-pending-1" };
  const pendingFirst = await requestUpload(ARTIST_A, pendingSpec);
  const pendingSecond = await requestUpload(ARTIST_A, pendingSpec);
  check(
    "retrying a pending request with the same idempotency key returns the same session without double reservation",
    pendingFirst.response.status === 200 && pendingSecond.response.status === 200 &&
      pendingSecond.response.body.sessionId === pendingFirst.response.body.sessionId &&
      pendingSecond.response.body.idempotent === true &&
      (await usage("org-a")).reserved === 140 && (await usage("org-a")).used === 760,
    brief({ first: pendingFirst.response.body, second: pendingSecond.response.body, usage: await usage("org-a") }),
  );
  // Clean up the pending session through abort.
  const abortPending = await handler.handle(ARTIST_A, {
    action: "abort-upload", sessionId: pendingFirst.response.body.sessionId, reason: "test cleanup",
  });
  check(
    "abort-upload cancels a pending session and releases its reservation",
    abortPending.status === 200 && abortPending.body.status === "cancelled" &&
      abortPending.body.releasedBytes === 140 && (await usage("org-a")).reserved === 0,
    brief(abortPending),
  );

  // -------------------------------------------------------------------------
  // C. Content validation, missing objects, oversize objects
  // -------------------------------------------------------------------------
  await resetOrg("org-a");
  // Wrong Content-Type on PUT is rejected by the storage server (signed header).
  const wrongTypeReq = await requestUpload(ARTIST_A, { original: webp(64), thumb: webp(20) });
  const wrongTypePut = await fetch(String(wrongTypeReq.response.body.uploadUrl), {
    method: "PUT", headers: { "Content-Type": "text/html" }, body: webp(64),
  });
  check(
    "presigned upload rejects a different Content-Type (signed header)",
    wrongTypeReq.response.status === 200 && wrongTypePut.status === 403,
    `status=${wrongTypePut.status}`,
  );
  await handler.handle(ARTIST_A, { action: "abort-upload", sessionId: wrongTypeReq.response.body.sessionId });

  // Invalid magic bytes uploaded as image/webp.
  const badMagicReq = await requestUpload(ARTIST_A, { original: PNG_BYTES, thumb: webp(20) });
  const badMagicBody = badMagicReq.response.body;
  await putBytes(String(badMagicBody.uploadUrl), PNG_BYTES, badMagicBody.uploadHeaders);
  await putBytes(String(badMagicBody.thumbnailUploadUrl), webp(20), badMagicBody.thumbnailUploadHeaders);
  const badMagicFin = await handler.handle(ARTIST_A, { action: "finalize-upload", sessionId: badMagicBody.sessionId });
  check(
    "non-WebP content is rejected at finalize and its objects are deleted",
    badMagicFin.status === 415 && badMagicFin.body.code === "invalid_image_content" &&
      (await provider.headObject(String(badMagicBody.objectKey))) === null &&
      (await provider.headObject(String(badMagicBody.thumbnailObjectKey))) === null &&
      (await usage("org-a")).reserved === 0 && (await usage("org-a")).used === 0,
    brief(badMagicFin),
  );

  // Correct magic, wrong RIFF size (structurally invalid WebP).
  const badStructBytes = webp(64);
  badStructBytes[4] = (badStructBytes[4] + 1) & 0xff;
  const badStructReq = await requestUpload(ARTIST_A, { original: badStructBytes, thumb: webp(20) });
  const badStructBody = badStructReq.response.body;
  await putBytes(String(badStructBody.uploadUrl), badStructBytes, badStructBody.uploadHeaders);
  await putBytes(String(badStructBody.thumbnailUploadUrl), webp(20), badStructBody.thumbnailUploadHeaders);
  const badStructFin = await handler.handle(ARTIST_A, { action: "finalize-upload", sessionId: badStructBody.sessionId });
  check(
    "WebP with mismatched RIFF size is rejected at finalize and objects are deleted",
    badStructFin.status === 415 && badStructFin.body.code === "invalid_image_content" &&
      (await provider.headObject(String(badStructBody.objectKey))) === null &&
      (await provider.headObject(String(badStructBody.thumbnailObjectKey))) === null &&
      (await usage("org-a")).reserved === 0,
    brief(badStructFin),
  );

  // Finalize without uploading any object.
  const missingReq = await requestUpload(ARTIST_A, { original: webp(100), thumb: webp(20) });
  const missingFin = await handler.handle(ARTIST_A, { action: "finalize-upload", sessionId: missingReq.response.body.sessionId });
  const missingUsage = await usage("org-a");
  check(
    "finalize without a valid object is rejected and releases the reservation",
    missingFin.status === 409 && missingFin.body.code === "upload_not_found" &&
      missingUsage.used === 0 && missingUsage.reserved === 0,
    brief({ missingFin, missingUsage }),
  );
  // Finalize with only the original uploaded.
  const partialReq = await requestUpload(ARTIST_A, { original: webp(100), thumb: webp(20) });
  await putBytes(String(partialReq.response.body.uploadUrl), webp(100), partialReq.response.body.uploadHeaders);
  const partialFin = await handler.handle(ARTIST_A, { action: "finalize-upload", sessionId: partialReq.response.body.sessionId });
  check(
    "finalize with a missing thumbnail is rejected, deletes the partial object and releases the reservation",
    partialFin.status === 409 && partialFin.body.code === "upload_not_found" &&
      (await provider.headObject(String(partialReq.response.body.objectKey))) === null &&
      (await usage("org-a")).reserved === 0 && (await usage("org-a")).used === 0,
    brief(partialFin),
  );

  // Oversized thumbnail (V-05: signed Content-Length blocks > declared size at storage PUT).
  const oversizedReq = await requestUpload(ARTIST_A, {
    original: webp(100), thumb: webp(20), declaredOriginal: 100, declaredThumb: 20,
  });
  const oversizedBody = oversizedReq.response.body;
  const bigThumb = webp(1024 * 1024 + 1);
  const bigPut = await putBytes(String(oversizedBody.thumbnailUploadUrl), bigThumb, oversizedBody.thumbnailUploadHeaders);
  await putBytes(String(oversizedBody.uploadUrl), webp(100), oversizedBody.uploadHeaders);
  const oversizedFin = await handler.handle(ARTIST_A, { action: "finalize-upload", sessionId: oversizedBody.sessionId });
  check(
    "V-05: oversized thumbnail PUT (>1 MiB vs signed 20 bytes) is rejected by storage (403) and finalize releases reservation",
    bigPut === 403 && oversizedFin.status === 409 && oversizedFin.body.code === "upload_not_found" &&
      (await provider.headObject(String(oversizedBody.objectKey))) === null &&
      (await provider.headObject(String(oversizedBody.thumbnailObjectKey))) === null &&
      (await usage("org-a")).reserved === 0,
    brief({ bigPut, oversizedFin }),
  );

  // -------------------------------------------------------------------------
  // D. Quota boundaries through the Edge Function (small quota, real bytes)
  // -------------------------------------------------------------------------
  await resetOrg("org-a");
  await platformSetQuota("org-a", 1500);
  const exact = await uploadAndFinalize(ARTIST_A, { original: webp(1300), thumb: webp(200) });
  const exactUsage = await usage("org-a");
  const exactStatus = await statusFor(ARTIST_A);
  check(
    "upload that brings usage exactly to the quota succeeds",
    exact.finalize?.status === 200 && exact.finalize.body.totalSizeBytes === 1500 &&
      exactUsage.used === 1500 && exactUsage.quota === 1500 &&
      exactStatus.body.warningLevel === "full" && exactStatus.body.percentageUsed === 100,
    brief({ finalize: exact.finalize, exactUsage, status: exactStatus.body }),
  );
  const overReq = await requestUpload(ARTIST_A, { original: webp(20), thumb: webp(20), declaredOriginal: 1, declaredThumb: 1 });
  check(
    "upload that exceeds the quota is rejected at request-upload",
    overReq.response.status === 409 && overReq.response.body.code === "quota_exceeded" &&
      overReq.response.body.warningLevel === "full" && (await usage("org-a")).reserved === 0,
    brief(overReq.response),
  );

  // V-05: Attempted upload larger than reserved/signed Content-Length is blocked at storage PUT.
  await resetOrg("org-a", 1000);
  const overFinalReq = await requestUpload(ARTIST_A, {
    original: webp(700), thumb: webp(400), declaredOriginal: 100, declaredThumb: 20,
  });
  const overFinalBody = overFinalReq.response.body;
  const overOrigPut = await putBytes(String(overFinalBody.uploadUrl), webp(700), overFinalBody.uploadHeaders);
  const overThumbPut = await putBytes(String(overFinalBody.thumbnailUploadUrl), webp(400), overFinalBody.thumbnailUploadHeaders);
  const overFinal = await handler.handle(ARTIST_A, { action: "finalize-upload", sessionId: overFinalBody.sessionId });
  const overFinalUsage = await usage("org-a");
  check(
    "V-05: PUT larger than reserved/signed Content-Length is rejected (403) and finalize releases reservation",
    overOrigPut === 403 && overThumbPut === 403 &&
      overFinal.status === 409 && overFinal.body.code === "upload_not_found" &&
      (await provider.headObject(String(overFinalBody.objectKey))) === null &&
      (await provider.headObject(String(overFinalBody.thumbnailObjectKey))) === null &&
      overFinalUsage.used === 0 && overFinalUsage.reserved === 0,
    brief({ overOrigPut, overThumbPut, overFinal, overFinalUsage }),
  );

  // Two concurrent Edge requests competing for the remaining quota.
  await resetOrg("org-a", 1500);
  const concurrentSpec = () => ({ original: webp(1000), thumb: webp(100) });
  const [raceA, raceB] = await Promise.all([
    requestUpload(ARTIST_A, concurrentSpec()),
    requestUpload(ARTIST_A, concurrentSpec()),
  ]);
  const raceResults = [raceA.response, raceB.response];
  const raceOk = raceResults.find((r) => r.status === 200);
  const raceRejected = raceResults.find((r) => r.status === 409);
  check(
    "two concurrent uploads competing for the remaining quota: one is accepted, one gets quota_exceeded",
    Boolean(raceOk) && Boolean(raceRejected) && raceRejected?.body.code === "quota_exceeded" &&
      (await usage("org-a")).reserved === 1100,
    brief({ raceResults, usage: await usage("org-a") }),
  );
  if (raceOk) {
    const winnerBody = raceOk.body;
    await putBytes(String(winnerBody.uploadUrl), webp(1000), winnerBody.uploadHeaders);
    await putBytes(String(winnerBody.thumbnailUploadUrl), webp(100), winnerBody.thumbnailUploadHeaders);
    const winnerFin = await handler.handle(ARTIST_A, { action: "finalize-upload", sessionId: winnerBody.sessionId });
    const raceUsage = await usage("org-a");
    check(
      "winning concurrent upload finalizes and accounts its actual bytes",
      winnerFin.status === 200 && raceUsage.used === 1100 && raceUsage.reserved === 0,
      brief({ winnerFin, raceUsage }),
    );
  }

  // Warning thresholds 80% / 90% / 100%.
  await resetOrg("org-a", 1000);
  const w80 = await uploadAndFinalize(ARTIST_A, { original: webp(760), thumb: webp(40) });
  const s80 = await statusFor(ARTIST_A);
  const w90 = await uploadAndFinalize(ARTIST_A, { original: webp(80), thumb: webp(20) });
  const s90 = await statusFor(ARTIST_A);
  const w100 = await uploadAndFinalize(ARTIST_A, { original: webp(80), thumb: webp(20) });
  const s100 = await statusFor(ARTIST_A);
  check(
    "usage warnings: 80% warning, 90% critical, 100% full",
    w80.finalize?.status === 200 && s80.body.warningLevel === "warning" && s80.body.percentageUsed === 80 &&
      w90.finalize?.status === 200 && s90.body.warningLevel === "critical" && s90.body.percentageUsed === 90 &&
      w100.finalize?.status === 200 && s100.body.warningLevel === "full" && s100.body.percentageUsed === 100 &&
      s100.body.storageUsedBytes === 1000,
    brief({ s80: s80.body, s90: s90.body, s100: s100.body }),
  );
  const fullReq = await requestUpload(ARTIST_A, { original: webp(30), thumb: webp(20) });
  check("uploads are rejected once the quota is full", fullReq.response.status === 409 && fullReq.response.body.code === "quota_exceeded", brief(fullReq.response));

  // -------------------------------------------------------------------------
  // E. Cancellation, uploads disabled, expired session
  // -------------------------------------------------------------------------
  await resetOrg("org-a");
  const cancelReq = await requestUpload(ARTIST_A, { original: webp(300), thumb: webp(30) });
  const cancelBody = cancelReq.response.body;
  await putBytes(String(cancelBody.uploadUrl), webp(300), cancelBody.uploadHeaders);
  await putBytes(String(cancelBody.thumbnailUploadUrl), webp(30), cancelBody.thumbnailUploadHeaders);
  const cancelFin = await handler.handle(ARTIST_A, { action: "abort-upload", sessionId: cancelBody.sessionId, reason: "Cancelled from upload queue" });
  const cancelAgain = await handler.handle(ARTIST_A, { action: "abort-upload", sessionId: cancelBody.sessionId });
  check(
    "cancelling an upload deletes uploaded objects and releases the reservation",
    cancelFin.status === 200 && cancelFin.body.status === "cancelled" && cancelFin.body.releasedBytes === 330 &&
      (await provider.headObject(String(cancelBody.objectKey))) === null &&
      (await provider.headObject(String(cancelBody.thumbnailObjectKey))) === null &&
      (await usage("org-a")).reserved === 0,
    brief({ cancelFin, cancelAgain }),
  );
  check(
    "repeated cancel is idempotent and releases 0 bytes",
    cancelAgain.status === 200 && cancelAgain.body.status === "cancelled" && cancelAgain.body.releasedBytes === 0,
    brief(cancelAgain),
  );

  await db.query("UPDATE public.organization_storage_usage SET uploads_disabled = true WHERE organization_id = 'org-a'");
  const disabledReq = await requestUpload(ARTIST_A, { original: webp(30), thumb: webp(20) });
  check(
    "uploads disabled by a platform admin blocks new reservations",
    disabledReq.response.status === 403 && disabledReq.response.body.code === "uploads_disabled" &&
      (await usage("org-a")).reserved === 0,
    brief(disabledReq.response),
  );
  await db.query("UPDATE public.organization_storage_usage SET uploads_disabled = false WHERE organization_id = 'org-a'");

  const expReq = await requestUpload(ARTIST_A, { original: webp(200), thumb: webp(20) });
  const expBody = expReq.response.body;
  await putBytes(String(expBody.uploadUrl), webp(200), expBody.uploadHeaders);
  await putBytes(String(expBody.thumbnailUploadUrl), webp(20), expBody.thumbnailUploadHeaders);
  await db.query("UPDATE public.media_upload_sessions SET expires_at = now() - interval '1 minute' WHERE id = $1", [expBody.sessionId]);
  const expFin = await handler.handle(ARTIST_A, { action: "finalize-upload", sessionId: expBody.sessionId });
  const expRow = await db.query("SELECT status FROM public.media_upload_sessions WHERE id = $1", [expBody.sessionId]);
  check(
    "expired upload authorization cannot be finalized and its objects are cleaned up",
    expFin.status === 409 && expFin.body.code === "invalid_session_state" && expFin.body.sessionStatus === "expired" &&
      expRow.rows[0].status === "expired" && (await usage("org-a")).reserved === 0 &&
      (await provider.headObject(String(expBody.objectKey))) === null &&
      (await provider.headObject(String(expBody.thumbnailObjectKey))) === null,
    brief({ expFin, status: expRow.rows[0].status, usage: await usage("org-a") }),
  );

  // -------------------------------------------------------------------------
  // F. Replacement uploads and deletion
  // -------------------------------------------------------------------------
  await resetOrg("org-a");
  const oldUpload = await uploadAndFinalize(ARTIST_A, { original: webp(700), thumb: webp(60) });
  const oldMediaId = String(oldUpload.finalize?.body.mediaId ?? "");
  const oldKey = String(oldUpload.request.response.body.objectKey ?? "");
  const oldThumbKey = String(oldUpload.request.response.body.thumbnailObjectKey ?? "");
  check("fixture for replacement uploaded", oldUpload.finalize?.status === 200 && (await usage("org-a")).used === 760, brief(oldUpload.finalize));

  const larger = await uploadAndFinalize(ARTIST_A, {
    original: webp(900), thumb: webp(90), replacesMediaId: oldMediaId,
  });
  const largerFin = larger.finalize;
  const largerMediaId = String(largerFin?.body.mediaId ?? "");
  const largerKey = String(larger.request.response.body.objectKey ?? "");
  const largerThumbKey = String(larger.request.response.body.thumbnailObjectKey ?? "");
  const afterLarger = await usage("org-a");
  const rowsAfterLarger = await db.query("SELECT id FROM public.media_objects WHERE organization_id = 'org-a'");
  check(
    "larger replacement replaces the old photo, deletes old objects and accounts the new size",
    largerFin?.status === 200 && largerFin.body.replacesMediaId === oldMediaId && largerFin.body.totalSizeBytes === 990 &&
      afterLarger.used === 990 && afterLarger.reserved === 0 &&
      rowsAfterLarger.rows.length === 1 && rowsAfterLarger.rows[0].id === largerMediaId &&
      (await provider.headObject(oldKey)) === null && (await provider.headObject(oldThumbKey)) === null &&
      (await provider.headObject(largerKey))?.contentLength === 900,
    brief({ largerFin, afterLarger, rowsAfterLarger: rowsAfterLarger.rows }),
  );
  const smaller = await uploadAndFinalize(ARTIST_A, {
    original: webp(400), thumb: webp(50), replacesMediaId: largerMediaId,
  });
  check(
    "smaller replacement lowers used bytes to the new object size",
    smaller.finalize?.status === 200 && (await usage("org-a")).used === 450 &&
      (await provider.headObject(largerKey)) === null,
    brief({ finalize: smaller.finalize, usage: await usage("org-a") }),
  );
  const currentMediaId = String(smaller.finalize?.body.mediaId ?? "");
  const pendingReplacement = await requestUpload(ARTIST_A, {
    original: webp(100), thumb: webp(20), declaredOriginal: 100, declaredThumb: 10, replacesMediaId: currentMediaId,
  });
  const rivalReplacement = await requestUpload(ARTIST_A, {
    original: webp(100), thumb: webp(20), declaredOriginal: 100, declaredThumb: 10, replacesMediaId: currentMediaId,
  });
  check(
    "second replacement of the same photo while one is pending is rejected",
    pendingReplacement.response.status === 200 && rivalReplacement.response.status === 409 &&
      rivalReplacement.response.body.code === "replacement_in_progress" &&
      (await usage("org-a")).reserved === 110,
    brief({ pending: pendingReplacement.response.status, rival: rivalReplacement.response }),
  );
  await handler.handle(ARTIST_A, { action: "abort-upload", sessionId: pendingReplacement.response.body.sessionId, reason: "cleanup" });
  const missingReplacement = await requestUpload(ARTIST_A, {
    original: webp(100), thumb: webp(20), replacesMediaId: crypto.randomUUID(),
  });
  check(
    "replacement of a missing photo returns 404 replacement_not_found",
    missingReplacement.response.status === 404 && missingReplacement.response.body.code === "replacement_not_found",
    brief(missingReplacement.response),
  );

  // Delete the current photo.
  const beforeDelete = await usage("org-a");
  const delResponse = await handler.handle(ARTIST_A, { action: "delete-media", mediaId: currentMediaId });
  const afterDelete = await usage("org-a");
  const delHead = await provider.headObject(String(smaller.request.response.body.objectKey));
  const statusAfterDelete = await statusFor(ARTIST_A);
  check(
    "delete-media removes objects, releases exact bytes and records the deletion",
    beforeDelete.used === 450 && delResponse.status === 200 && delResponse.body.deleted === true &&
      delResponse.body.releasedBytes === 450 && afterDelete.used === 0 && afterDelete.reserved === 0 &&
      delHead === null && statusAfterDelete.body.objectCount === 0,
    brief({ delResponse, beforeDelete, afterDelete, delHead, status: statusAfterDelete.body }),
  );
  const auditDelete = await db.query("SELECT count(*)::int AS n FROM public.storage_audit_logs WHERE organization_id = 'org-a' AND action = 'media_deleted' AND media_id = $1", [currentMediaId]);
  check("media deletion is written to the audit log", auditDelete.rows[0].n === 1, brief(auditDelete.rows[0]));
  // M1: Hard-deleted media returns 404 (indistinguishable from missing / cross-org).
  const delAgain = await handler.handle(ARTIST_A, { action: "delete-media", mediaId: currentMediaId });
  const delMissing = await handler.handle(ARTIST_A, { action: "delete-media", mediaId: crypto.randomUUID() });
  check(
    "M1: deleting already-deleted media returns 404 indistinguishable from missing media",
    delAgain.status === 404 && delAgain.body.code === "media_not_found" &&
      delAgain.status === delMissing.status && JSON.stringify(delAgain.body) === JSON.stringify(delMissing.body),
    brief({ delAgain, delMissing }),
  );

  // -------------------------------------------------------------------------
  // G. Cross-organization access prevention
  // -------------------------------------------------------------------------
  await resetOrg("org-a");
  await resetOrg("org-b");
  const mediaA = await uploadAndFinalize(ARTIST_A, { original: webp(500), thumb: webp(50) });
  const mediaAId = String(mediaA.finalize?.body.mediaId ?? "");
  const keyA = String(mediaA.request.response.body.objectKey ?? "");
  const mediaB = await uploadAndFinalize(ARTIST_B, { original: webp(300), thumb: webp(30) });
  const mediaBId = String(mediaB.finalize?.body.mediaId ?? "");
  const usageABefore = await usage("org-a");
  check("cross-org fixtures created", mediaA.finalize?.status === 200 && mediaB.finalize?.status === 200);

  const listB = await handler.handle(ARTIST_B, { action: "list-media", limit: 50, offset: 0 });
  const listBIds = (listB.body.media as Array<Record<string, unknown>> ?? []).map((m) => m.id);
  check(
    "list-media only returns the caller's own shop media",
    listB.status === 200 && listB.body.organizationId === "org-b" &&
      listBIds.includes(mediaBId) && !listBIds.includes(mediaAId),
    brief({ organizationId: listB.body.organizationId, ids: listBIds }),
  );
  const crossDownload = await handler.handle(ARTIST_B, { action: "get-download-url", mediaId: mediaAId });
  check("shop B cannot sign a download for shop A media", crossDownload.status === 404, brief(crossDownload));
  const crossDelete = await handler.handle(ARTIST_B, { action: "delete-media", mediaId: mediaAId });
  const missingDeleteB = await handler.handle(ARTIST_B, { action: "delete-media", mediaId: crypto.randomUUID() });
  const usageAAfter = await usage("org-a");
  check(
    "shop B cannot delete shop A media, probe existence, or change its quota accounting",
    crossDelete.status === 404 && JSON.stringify(crossDelete.body) === JSON.stringify(missingDeleteB.body) &&
      (await provider.headObject(keyA)) !== null &&
      usageAAfter.used === usageABefore.used && usageAAfter.reserved === 0,
    brief({ crossDelete, missingDeleteB, usageAAfter }),
  );

  const pendingA = await requestUpload(ARTIST_A, { original: webp(200), thumb: webp(20), declaredOriginal: 200, declaredThumb: 20 });
  const pendingAId = pendingA.response.body.sessionId;
  const reservedA = (await usage("org-a")).reserved;
  const crossFinalize = await handler.handle(ARTIST_B, { action: "finalize-upload", sessionId: pendingAId });
  const crossAbort = await handler.handle(ARTIST_B, { action: "abort-upload", sessionId: pendingAId });
  const pendingRow = await db.query("SELECT status FROM public.media_upload_sessions WHERE id = $1", [pendingAId]);
  check(
    "shop B cannot finalize or abort shop A's upload session",
    crossFinalize.status === 404 && crossFinalize.body.code === "session_not_found" &&
      crossAbort.status === 404 && crossAbort.body.code === "session_not_found" &&
      pendingRow.rows[0].status === "pending" && reservedA === 220 &&
      (await usage("org-a")).reserved === 220,
    brief({ crossFinalize, crossAbort, status: pendingRow.rows[0].status, reservedA }),
  );
  await handler.handle(ARTIST_A, { action: "abort-upload", sessionId: pendingAId, reason: "cleanup" });

  const crossReplace = await requestUpload(ARTIST_B, {
    original: webp(100), thumb: webp(20), declaredOriginal: 100, declaredThumb: 10, replacesMediaId: mediaAId,
  });
  check(
    "shop B cannot replace shop A media",
    crossReplace.response.status === 404 && crossReplace.response.body.code === "replacement_not_found" &&
      (await usage("org-b")).reserved === 0,
    brief(crossReplace.response),
  );
  const orgBReserveBefore = (await usage("org-b")).reserved;
  check("failed cross-org replacement leaves no reservation", orgBReserveBefore === 0);

  // Unlinked / unknown / deleted callers.
  const noOrgStatus = await statusFor(NO_ORG);
  const noOrgUpload = await requestUpload(NO_ORG, { original: webp(30), thumb: webp(20) });
  const unknownCaller = await statusFor(MISSING_USER);
  check(
    "users without a shop or without an active account cannot upload or read storage",
    noOrgStatus.status === 403 && noOrgStatus.body.code === "organization_missing" &&
      noOrgUpload.response.status === 403 && noOrgUpload.response.body.code === "organization_missing" &&
      unknownCaller.status === 403 && unknownCaller.body.code === "account_inactive",
    brief({ noOrgStatus, noOrgUpload: noOrgUpload.response, unknownCaller }),
  );
  await db.query("UPDATE public.users SET is_deleted = true WHERE id = $1", [ARTIST_A2]);
  const deletedCaller = await statusFor(ARTIST_A2);
  await db.query("UPDATE public.users SET is_deleted = false WHERE id = $1", [ARTIST_A2]);
  check("deactivated account cannot use storage actions", deletedCaller.status === 403 && deletedCaller.body.code === "account_inactive", brief(deletedCaller));

  // Non-member user with a shop id in the body cannot read that shop as platform admin.
  const adminBMasked = await statusFor(ADMIN_B, { orgId: "org-a" });
  check(
    "shop admin cannot select another shop via storage-status orgId",
    adminBMasked.status === 200 && adminBMasked.body.organizationId === "org-b",
    brief(adminBMasked),
  );

  // Non-platform admin cannot reconcile.
  const reconcileDenied = await handler.handle(ADMIN_A, { action: "admin-reconcile", orgId: "org-a" });
  check("shop admin cannot run reconciliation", reconcileDenied.status === 403 && reconcileDenied.body.code === "platform_admin_only", brief(reconcileDenied));

  // V-06: Platform su is denied on content actions while retaining status + reconcile.
  const suUploadDenied = await requestUpload(SU, { original: webp(40), thumb: webp(20) });
  const suListDenied = await handler.handle(SU, { action: "list-media", limit: 10, offset: 0 });
  const suDownloadDenied = await handler.handle(SU, { action: "get-download-url", mediaId: mediaAId });
  const suDeleteDenied = await handler.handle(SU, { action: "delete-media", mediaId: mediaAId });
  const suStatusAllowed = await statusFor(SU, { orgId: "org-a" });
  check(
    "V-06: platform su denied upload/list/download/delete but allowed storage-status",
    suUploadDenied.response.status === 403 && suUploadDenied.response.body.code === "platform_admin_denied" &&
      suListDenied.status === 403 && suListDenied.body.code === "platform_admin_denied" &&
      suDownloadDenied.status === 403 && suDownloadDenied.body.code === "platform_admin_denied" &&
      suDeleteDenied.status === 403 && suDeleteDenied.body.code === "platform_admin_denied" &&
      suStatusAllowed.status === 200 && suStatusAllowed.body.organizationId === "org-a",
    brief({ suUploadDenied: suUploadDenied.response, suListDenied, suDownloadDenied, suDeleteDenied, suStatusAllowed }),
  );

  // V-04: Another artist in the same shop cannot replace ARTIST_A's media.
  const rivalArtistReplace = await requestUpload(ARTIST_A2, {
    original: webp(100), thumb: webp(20), declaredOriginal: 100, declaredThumb: 20, replacesMediaId: mediaAId,
  });
  check(
    "V-04: same-shop non-owner artist cannot replace another artist's media",
    rivalArtistReplace.response.status === 403 && rivalArtistReplace.response.body.code === "replacement_not_allowed",
    brief(rivalArtistReplace.response),
  );

  // -------------------------------------------------------------------------
  // H. Orphan cleanup and reconciliation (PostgREST capped at 2 rows locally)
  // -------------------------------------------------------------------------
  await resetOrg("org-a");
  const recUploads = [
    await uploadAndFinalize(ARTIST_A, { original: webp(110), thumb: webp(20) }),
    await uploadAndFinalize(ARTIST_A, { original: webp(120), thumb: webp(25) }),
    await uploadAndFinalize(ARTIST_A, { original: webp(140), thumb: webp(20) }),
  ];
  const activeKeys: string[] = [];
  for (const upload of recUploads) {
    activeKeys.push(
      String(upload.request.response.body.objectKey),
      String(upload.request.response.body.thumbnailObjectKey),
    );
  }
  const recPending = await requestUpload(ARTIST_A, { original: webp(200), thumb: webp(20), declaredOriginal: 200, declaredThumb: 20 });
  const recPendingBody = recPending.response.body;
  await putBytes(String(recPendingBody.uploadUrl), webp(200), recPendingBody.uploadHeaders);
  await putBytes(String(recPendingBody.thumbnailUploadUrl), webp(20), recPendingBody.thumbnailUploadHeaders);
  const pendingKeys = [
    keyFromPresignedUrl(String(recPendingBody.uploadUrl)),
    keyFromPresignedUrl(String(recPendingBody.thumbnailUploadUrl)),
  ];
  const orphanKey = "shops/org-a/portfolio/orphan-test/original.webp";
  const orphanUrl = await provider.createUploadUrl(orphanKey, "image/webp", 120);
  const orphanPut = await fetch(orphanUrl.url, { method: "PUT", headers: { "Content-Type": "image/webp" }, body: webp(50) });
  await new Promise((resolve) => setTimeout(resolve, 1200));
  await db.query("UPDATE public.organization_storage_usage SET storage_used_bytes = 99999, storage_reserved_bytes = 777 WHERE organization_id = 'org-a'");
  const reconcile = await handler.handle(SU, {
    action: "admin-reconcile", orgId: "org-a", cleanupOrphans: true, graceHours: 0,
  });
  const usageAfterReconcile = await usage("org-a");
  const orphanKeys = (reconcile.body.orphanObjectKeys as string[]) ?? [];
  const cleanedKeys = (reconcile.body.cleanedObjectKeys as string[]) ?? [];
  check(
    "reconcile repairs corrupted usage from media rows and active reservations and reports total actual bytes",
    orphanPut.status === 200 && reconcile.status === 200 && reconcile.body.storageCheck === "ok" &&
      usageAfterReconcile.used === 435 && usageAfterReconcile.reserved === 220 &&
      reconcile.body.totalActualBytes === 705,
    brief({ reconcile: reconcile.body, usageAfterReconcile, orphanPut: orphanPut.status }),
  );
  check(
    "reconcile lists only the real orphan as an orphan (all active media and in-flight objects are protected despite the PostgREST row cap)",
    orphanKeys.length === 1 && orphanKeys[0] === orphanKey && orphanKeys.every((key) => !activeKeys.includes(key) && !pendingKeys.includes(key)),
    brief({ orphanKeys, activeKeys, pendingKeys }),
  );
  check(
    "orphan cleanup removes only the stale orphan object",
    cleanedKeys.length === 1 && cleanedKeys[0] === orphanKey &&
      (await provider.headObject(orphanKey)) === null &&
      (await usage("org-a")).used === 435 && (await usage("org-a")).reserved === 220,
    brief({ cleanedKeys, head: await provider.headObject(orphanKey) }),
  );
  let activeObjectsIntact = true;
  for (const key of [...activeKeys, ...pendingKeys]) {
    if ((await provider.headObject(key)) === null) activeObjectsIntact = false;
  }
  check("all finalized media objects and in-flight upload objects still exist after cleanup", activeObjectsIntact);
  const finalizeAfterReconcile = await handler.handle(ARTIST_A, { action: "finalize-upload", sessionId: recPendingBody.sessionId });
  const statusFinal = await statusFor(ARTIST_A);
  const reconcileAudit = await db.query("SELECT count(*)::int AS n FROM public.storage_audit_logs WHERE organization_id = 'org-a' AND action = 'reconcile_completed'");
  check(
    "in-flight upload can still be finalized after reconciliation and cleanup",
    finalizeAfterReconcile.status === 200 && finalizeAfterReconcile.body.totalSizeBytes === 220 &&
      statusFinal.body.storageUsedBytes === 655 && statusFinal.body.objectCount === 4 &&
      reconcileAudit.rows[0].n >= 1,
    brief({ finalizeAfterReconcile, status: statusFinal.body, reconcileAudit: reconcileAudit.rows[0] }),
  );

  // Out-of-band overwrite of a finalized object (requires storage credentials,
  // impossible through the API) is reported by reconcile and not auto-deleted.
  const tamperedKey = String(recUploads[0].request.response.body.objectKey);
  const tamperUrl = await provider.createUploadUrl(tamperedKey, "image/webp", 60);
  const tamperStatus = await putBytes(tamperUrl.url, webp(999), { "Content-Type": "image/webp" });
  const tamperReconcile = await handler.handle(SU, {
    action: "admin-reconcile", orgId: "org-a", cleanupOrphans: true, graceHours: 0,
  });
  const tamperMismatches = (tamperReconcile.body.sizeMismatches as Array<Record<string, unknown>>) ?? [];
  check(
    "reconcile detects stored object size mismatches against PostgreSQL accounting without deleting media",
    tamperStatus === 200 && tamperReconcile.status === 200 &&
      tamperReconcile.body.totalActualBytes === 1544 &&
      (tamperReconcile.body.sizeMismatchObjectKeys as string[]).includes(tamperedKey) &&
      tamperMismatches.some((m) => m.key === tamperedKey && m.storedBytes === 999 && m.recordedBytes === 110) &&
      !(tamperReconcile.body.cleanedObjectKeys as string[]).includes(tamperedKey) &&
      (await provider.headObject(tamperedKey)) !== null,
    brief({ tamperStatus, reconcile: tamperReconcile.body }),
  );

  // -------------------------------------------------------------------------
  // I. Provider not configured fails closed; audit log actions
  // -------------------------------------------------------------------------
  const unconfiguredHandler = createMediaHandler({
    store,
    providers: { configured: false, get: () => null },
  });
  const reservedBeforeUnconfigured = (await usage("org-a")).reserved;
  const unconfigured = await unconfiguredHandler.handle(ARTIST_A, {
    action: "request-upload",
    category: "portfolio",
    contentType: "image/webp",
    fileSizeBytes: 50,
    thumbnailSizeBytes: 10,
    idempotencyKey: "upload:unconfigured",
    filename: "x.webp",
    width: 10,
    height: 10,
  });
  check(
    "request-upload fails closed with 503 provider_unavailable when storage is not configured",
    unconfigured.status === 503 && unconfigured.body.code === "provider_unavailable" &&
      (await usage("org-a")).reserved === reservedBeforeUnconfigured,
    brief(unconfigured),
  );

  const auditActionsResult = await db.query("SELECT DISTINCT action FROM public.storage_audit_logs");
  const auditActions = new Set(auditActionsResult.rows.map((row: { action: string }) => row.action));
  const requiredActions = [
    "upload_reserved",
    "upload_finalized",
    "upload_cancelled",
    "media_deleted",
    "media_replaced",
    "quota_updated",
    "reconcile_completed",
    "download_url_issued",
    "media_list_viewed",
  ];
  check(
    "audit log records reservations, finalizes, cancellations, deletes, replacements, quota changes, reconciles, downloads and list views",
    requiredActions.every((action) => auditActions.has(action)),
    `missing: ${requiredActions.filter((action) => !auditActions.has(action)).join(",")}`,
  );

  console.log(`\nEDGE_RESULTS passed=${passed} failed=${failed}`);
  if (failed > 0) {
    console.error("Failed checks:\n" + failures.map((name) => ` - ${name}`).join("\n"));
    Deno.exit(1);
  }
} catch (error) {
  console.error("Edge suite crashed:", error);
  Deno.exit(1);
} finally {
  await db.end();
}
