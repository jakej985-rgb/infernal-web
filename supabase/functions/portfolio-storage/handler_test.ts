import { assertEquals } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import { encryptSecretGcm } from "../shared/integration_security.ts";
import { encodeBase64 } from "../shared/portfolio/security.ts";
import type { ExternalPortfolioProvider, PortfolioUploadInput } from "../shared/portfolio/types.ts";
import { handlePortfolioStorage, KEY_LABEL } from "./handler.ts";
import type { PortfolioStorageDeps } from "./handler.ts";

const ORIGIN = "https://app.example.com";
const ENC_KEY = "portfolio-storage-test-key-0123456789";
const CLIENT_UUID = "11111111-1111-4111-8111-111111111111";
const ITEM_UUID = "22222222-2222-4222-8222-222222222222";
const CONN_UUID = "33333333-3333-4333-8333-333333333333";

// Valid minimal 1x1 PNG header bytes (magic bytes checked by decodeBase64Image)
const TINY_PNG = new Uint8Array([
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
  0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
]);

function makeEnv(overrides: Record<string, string | undefined> = {}): Record<string, string | undefined> {
  return {
    ALLOWED_ORIGINS: ORIGIN,
    SUPABASE_URL: "https://example.supabase.co",
    SUPABASE_ANON_KEY: "anon-key",
    SUPABASE_SERVICE_ROLE_KEY: "service-key",
    [KEY_LABEL]: ENC_KEY,
    ...overrides,
  };
}

function makeReq(body: unknown, opts: { method?: string; origin?: string | null; auth?: string | null } = {}): Request {
  const headers: Record<string, string> = { "content-type": "application/json" };
  if (opts.origin !== null) headers["Origin"] = opts.origin ?? ORIGIN;
  if (opts.auth !== null) headers["Authorization"] = opts.auth ?? "Bearer jwt";
  return new Request("https://example.supabase.co/functions/v1/portfolio-storage", {
    method: opts.method ?? "POST",
    headers,
    body: opts.method === "OPTIONS" ? undefined : JSON.stringify(body),
  });
}

function makeDeps(
  adapter: ExternalPortfolioProvider,
  envOverrides: Record<string, string | undefined> = {},
  overrides: Partial<PortfolioStorageDeps> = {},
): PortfolioStorageDeps {
  const env = makeEnv(envOverrides);
  return {
    getEnv: (name) => env[name],
    nowIso: () => "2026-12-30T00:00:00.000Z",
    randomUuid: () => ITEM_UUID,
    getAuthUser: async () => ({ user: { id: "user-1" }, error: null }),
    getCallerProfile: async () => ({ data: { org_id: "shop-a", role: "admin", is_deleted: false }, error: null }),
    getOrgStatus: async () => "active",
    listProviderMeta: async () => ({
      data: [{
        id: CONN_UUID,
        provider_type: "google_drive",
        account_label: "studio@example.com",
        folder_id: "folder-old",
        is_default: true,
        last_quota_total_bytes: 1000,
        last_quota_used_bytes: 200,
        last_quota_remaining_bytes: 800,
        last_quota_checked_at: "2026-12-29T00:00:00Z",
        updated_at: "2026-12-29T00:00:00Z",
        created_at: "2026-12-29T00:00:00Z",
      }],
      error: null,
    }),
    listItemStats: async () => ({
      data: [
        { provider_connection_id: CONN_UUID, provider_type: "google_drive", file_size_bytes: 50 },
        { provider_connection_id: null, provider_type: "google_drive", file_size_bytes: 25 },
      ],
      error: null,
    }),
    updateQuota: async () => {},
    findProviderSecret: async () => ({
      data: {
        id: CONN_UUID,
        provider_type: "google_drive",
        folder_id: "folder-old",
        encrypted_config: "",
      },
      error: null,
    }),
    listProviderSecrets: async () => ({ data: [], error: null }),
    updateProviderFolderConfig: async () => {},
    saveS3Provider: async () => ({ data: { status: "ok" }, error: null }),
    setDefaultProvider: async () => ({ data: { status: "ok" }, error: null }),
    disconnectProvider: async () => ({ data: { status: "ok" }, error: null }),
    listPortfolioItems: async () => ({ data: [], error: null }),
    getClientsByIds: async () => ({ data: [] }),
    getClientForUpload: async () => ({
      data: { id: CLIENT_UUID, first_name: "Alex", last_name: "Rivera", is_deleted: false },
      error: null,
    }),
    insertPortfolioItem: async (row) => ({ data: { ...row, created_at: "2026-12-30T00:00:00Z" }, error: null }),
    getPortfolioItemForRead: async () => ({
      data: {
        id: ITEM_UUID,
        organization_id: "shop-a",
        provider_connection_id: CONN_UUID,
        provider_type: "google_drive",
        external_object_id: "ext-1",
        content_type: "image/png",
      },
      error: null,
    }),
    getPortfolioItemForDelete: async () => ({
      data: {
        id: ITEM_UUID,
        organization_id: "shop-a",
        uploaded_by: "user-other",
        provider_connection_id: CONN_UUID,
        provider_type: "google_drive",
        external_object_id: "ext-1",
      },
      error: null,
    }),
    deletePortfolioItemRow: async () => ({ error: null }),
    buildAdapter: () => adapter,
    logError: () => {},
    ...overrides,
  };
}

function makeFakeAdapter(overrides: Partial<ExternalPortfolioProvider> = {}): ExternalPortfolioProvider {
  return {
    providerType: "google_drive",
    testConnection: async () => ({ accountLabel: "studio@example.com", folderId: "folder-new" }),
    upload: async () => ({ externalObjectId: "ext-new", folderId: "folder-new" }),
    download: async () => ({ bytes: TINY_PNG, contentType: "image/png" }),
    deleteObject: async () => {},
    ...overrides,
  };
}

Deno.test("portfolio-storage enforces CORS, JWT, non-su role, and active org status", async () => {
  const deps = makeDeps(makeFakeAdapter());
  assertEquals((await handlePortfolioStorage(makeReq({}, { method: "OPTIONS", origin: "https://evil.example.com" }), deps)).status, 403);
  assertEquals((await handlePortfolioStorage(makeReq({}, { auth: null }), deps)).status, 401);

  const suDeps = makeDeps(makeFakeAdapter(), {}, {
    getCallerProfile: async () => ({ data: { org_id: "ADMIN", role: "su", is_deleted: false }, error: null }),
  });
  assertEquals((await handlePortfolioStorage(makeReq({ action: "status" }), suDeps)).status, 403);

  const suspendedDeps = makeDeps(makeFakeAdapter(), {}, { getOrgStatus: async () => "suspended" });
  assertEquals((await handlePortfolioStorage(makeReq({ action: "status" }), suspendedDeps)).status, 403);
});

Deno.test("portfolio-storage status aggregates per-connection and legacy totals", async () => {
  const deps = makeDeps(makeFakeAdapter());
  const res = await handlePortfolioStorage(makeReq({ action: "status" }), deps);
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.connected, true);
  assertEquals(body.availableOAuth.googleDrive, false);
  assertEquals(body.providers[0].portfolioBytesUsed, 75);
  assertEquals(body.providers[0].portfolioItemCount, 2);
  assertEquals(body.totals.portfolioBytesUsed, 75);
});

Deno.test("portfolio-storage upload validates assetType/client, persists client+stencil, and cleans up on DB failure", async () => {
  const encrypted = await encryptSecretGcm(
    JSON.stringify({ kind: "google_drive", refreshToken: "rt", folderId: "folder-old" }),
    ENC_KEY,
    KEY_LABEL,
  );
  let capturedUpload: PortfolioUploadInput | null = null;
  let folderUpdatedTo = "";
  const deletedObjects: string[] = [];

  const adapter = makeFakeAdapter({
    upload: async (input) => {
      capturedUpload = input;
      return { externalObjectId: "ext-uploaded", folderId: "folder-new" };
    },
    deleteObject: async (objId) => {
      deletedObjects.push(objId);
    },
  });

  const baseOverrides: Partial<PortfolioStorageDeps> = {
    findProviderSecret: async () => ({
      data: { id: CONN_UUID, provider_type: "google_drive", folder_id: "folder-old", encrypted_config: encrypted },
      error: null,
    }),
    updateProviderFolderConfig: async (_cid, _org, folderId) => {
      folderUpdatedTo = folderId;
    },
  };

  // Invalid assetType rejected before adapter upload
  const badType = await handlePortfolioStorage(
    makeReq({ action: "upload", filename: "a.png", dataBase64: encodeBase64(TINY_PNG), assetType: "video" }),
    makeDeps(adapter, {}, baseOverrides),
  );
  assertEquals(badType.status, 400);

  // Cross-org / missing client returns 404 before adapter upload
  const missingClient = await handlePortfolioStorage(
    makeReq({ action: "upload", filename: "a.png", dataBase64: encodeBase64(TINY_PNG), clientId: CLIENT_UUID }),
    makeDeps(adapter, {}, { ...baseOverrides, getClientForUpload: async () => ({ data: null, error: null }) }),
  );
  assertEquals(missingClient.status, 404);

  // Valid client-tagged stencil upload succeeds and persists updated Drive folder_id
  const ok = await handlePortfolioStorage(
    makeReq({
      action: "upload",
      filename: "dragon.png",
      dataBase64: encodeBase64(TINY_PNG),
      clientId: CLIENT_UUID,
      assetType: "stencil",
      title: "Sleeve",
    }),
    makeDeps(adapter, {}, baseOverrides),
  );
  assertEquals(ok.status, 201);
  const okBody = await ok.json();
  assertEquals(okBody.item.clientId, CLIENT_UUID);
  assertEquals(okBody.item.clientName, "Alex Rivera");
  assertEquals(okBody.item.assetType, "stencil");
  assertEquals(capturedUpload!["clientName"], "Alex Rivera");
  assertEquals(capturedUpload!["assetType"], "stencil");
  assertEquals(folderUpdatedTo, "folder-new");

  // DB insert error triggers compensating external deleteObject()
  const failDb = await handlePortfolioStorage(
    makeReq({ action: "upload", filename: "dragon.png", dataBase64: encodeBase64(TINY_PNG) }),
    makeDeps(adapter, {}, {
      ...baseOverrides,
      insertPortfolioItem: async () => ({ data: null, error: new Error("insert_failed") }),
    }),
  );
  assertEquals(failDb.status, 500);
  assertEquals(deletedObjects, ["ext-uploaded"]);
});

Deno.test("portfolio-storage enforces delete authorization and supports list/get-image", async () => {
  const encrypted = await encryptSecretGcm(
    JSON.stringify({ kind: "google_drive", refreshToken: "rt", folderId: "folder-old" }),
    ENC_KEY,
    KEY_LABEL,
  );
  const deletedExternal: string[] = [];
  const deletedRows: string[] = [];
  const adapter = makeFakeAdapter({
    deleteObject: async (id) => {
      deletedExternal.push(id);
    },
  });

  const nonAdminDeps = makeDeps(adapter, {}, {
    getCallerProfile: async () => ({ data: { org_id: "shop-a", role: "artist", is_deleted: false }, error: null }),
    findProviderSecret: async () => ({
      data: { id: CONN_UUID, provider_type: "google_drive", folder_id: "folder-old", encrypted_config: encrypted },
      error: null,
    }),
    deletePortfolioItemRow: async (id) => {
      deletedRows.push(id);
      return { error: null };
    },
  });

  // Artist cannot delete someone else's upload
  assertEquals((await handlePortfolioStorage(makeReq({ action: "delete", itemId: ITEM_UUID }), nonAdminDeps)).status, 403);
  assertEquals(deletedExternal.length, 0);

  // Admin can delete
  const adminDeps = makeDeps(adapter, {}, {
    findProviderSecret: async () => ({
      data: { id: CONN_UUID, provider_type: "google_drive", folder_id: "folder-old", encrypted_config: encrypted },
      error: null,
    }),
    deletePortfolioItemRow: async (id) => {
      deletedRows.push(id);
      return { error: null };
    },
  });
  assertEquals((await handlePortfolioStorage(makeReq({ action: "delete", itemId: ITEM_UUID }), adminDeps)).status, 200);
  assertEquals(deletedExternal, ["ext-1"]);
  assertEquals(deletedRows, [ITEM_UUID]);

  // get-image returns base64
  const imgRes = await handlePortfolioStorage(makeReq({ action: "get-image", itemId: ITEM_UUID }), adminDeps);
  assertEquals(imgRes.status, 200);
  assertEquals((await imgRes.json()).contentType, "image/png");

  // list validates assetType and enriches client names
  const listBad = await handlePortfolioStorage(makeReq({ action: "list", assetType: "bad" }), adminDeps);
  assertEquals(listBad.status, 400);

  const listDeps = makeDeps(adapter, {}, {
    listPortfolioItems: async () => ({
      data: [{
        id: ITEM_UUID,
        organization_id: "shop-a",
        uploaded_by: "user-1",
        provider_connection_id: CONN_UUID,
        provider_type: "google_drive",
        client_id: CLIENT_UUID,
        asset_type: "stencil",
        original_filename: "a.png",
        content_type: "image/png",
        file_size_bytes: 24,
        title: "Flash",
        created_at: "2026-12-30T00:00:00Z",
      }],
      error: null,
    }),
    getClientsByIds: async () => ({ data: [{ id: CLIENT_UUID, first_name: "Alex", last_name: "Rivera" }] }),
  });
  const listRes = await handlePortfolioStorage(makeReq({ action: "list", assetType: "stencil" }), listDeps);
  assertEquals(listRes.status, 200);
  assertEquals((await listRes.json()).items[0].clientName, "Alex Rivera");
});
