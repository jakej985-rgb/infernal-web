import { assertEquals, assertRejects, assertThrows } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import { GoogleDrivePortfolioAdapter } from "./google_drive_adapter.ts";
import { OneDrivePortfolioAdapter } from "./onedrive_adapter.ts";
import { S3PortfolioAdapter } from "./s3_adapter.ts";
import {
  buildPortfolioFileName,
  buildPortfolioFolderSegments,
  decodeBase64Image,
  detectPortfolioImageType,
  encodeBase64,
  normalizePortfolioAssetType,
  sanitizeDriveLabel,
  validateExternalS3Endpoint,
  validateS3BucketName,
  validateS3Prefix,
} from "./security.ts";

const PNG_BYTES = new Uint8Array([
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
  0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
]);

Deno.test("SSRF guard rejects non-HTTPS, credentials, loopback, private IP, and metadata endpoints", () => {
  assertEquals(
    validateExternalS3Endpoint("https://abc123.r2.cloudflarestorage.com/"),
    "https://abc123.r2.cloudflarestorage.com",
  );
  assertEquals(
    validateExternalS3Endpoint("https://s3.us-east-2.amazonaws.com"),
    "https://s3.us-east-2.amazonaws.com",
  );

  for (const bad of [
    "http://s3.us-east-1.amazonaws.com",
    "https://user:pass@s3.us-east-1.amazonaws.com",
    "https://s3.us-east-1.amazonaws.com?foo=bar",
    "https://localhost/bucket",
    "https://127.0.0.1",
    "https://169.254.169.254",
    "https://10.0.0.1",
    "https://192.168.1.5",
    "https://172.16.0.1",
    "https://100.64.0.1",
    "https://[::1]",
    "https://[fd00::1]",
    "https://[fe80::1]",
    "https://metadata.google.internal",
    "https://storage.local",
  ]) {
    assertThrows(() => validateExternalS3Endpoint(bad), Error, undefined, `Expected reject: ${bad}`);
  }
});

Deno.test("bucket, prefix, and image magic-byte validation", () => {
  assertEquals(validateS3BucketName("shop-portfolio-1"), "shop-portfolio-1");
  assertThrows(() => validateS3BucketName("INVALID"));
  assertThrows(() => validateS3BucketName("bad..bucket"));

  assertEquals(validateS3Prefix("/studio/portfolio/"), "studio/portfolio");
  assertThrows(() => validateS3Prefix("../escape"));

  assertEquals(detectPortfolioImageType(PNG_BYTES), "image/png");
  assertEquals(detectPortfolioImageType(new TextEncoder().encode("<svg>evil</svg>")), null);

  const decoded = decodeBase64Image(`data:image/png;base64,${encodeBase64(PNG_BYTES)}`);
  assertEquals(decoded.contentType, "image/png");
  assertEquals(decoded.bytes.length, PNG_BYTES.length);
  assertThrows(() => decodeBase64Image(encodeBase64(new TextEncoder().encode("<html>bad</html>"))));
});

Deno.test("S3PortfolioAdapter probes, uploads, downloads, and deletes with SigV4", async () => {
  const calls: Array<{ method: string; url: string; hasAuth: boolean }> = [];
  const adapter = new S3PortfolioAdapter(
    {
      kind: "s3_compatible",
      endpoint: "https://acct.r2.cloudflarestorage.com",
      region: "auto",
      bucket: "my-shop-portfolio",
      prefix: "portfolio",
      accessKeyId: "TEST_ACCESS_KEY_ID",
      secretAccessKey: "TEST_SECRET_VALUE",
    },
    (input, init) => {
      const headers = new Headers(init?.headers);
      calls.push({
        method: init?.method ?? "GET",
        url: String(input),
        hasAuth: (headers.get("authorization") ?? "").startsWith("AWS4-HMAC-SHA256"),
      });
      if (init?.method === "GET" && String(input).includes("list-type=2")) {
        return Promise.resolve(new Response("<ListBucketResult></ListBucketResult>", { status: 200 }));
      }
      if (init?.method === "PUT") {
        return Promise.resolve(new Response("", { status: 200 }));
      }
      if (init?.method === "GET") {
        return Promise.resolve(
          new Response(PNG_BYTES, { status: 200, headers: { "content-type": "image/png" } }),
        );
      }
      return Promise.resolve(new Response(null, { status: 204 }));
    },
  );

  const probe = await adapter.testConnection();
  assertEquals(probe.accountLabel, "my-shop-portfolio (acct.r2.cloudflarestorage.com)");
  const uploaded = await adapter.upload({
    id: "00000000-0000-4000-8000-000000000001",
    orgId: "shop-a",
    filename: "flash.png",
    contentType: "image/png",
    bytes: PNG_BYTES,
    clientId: "9f3c12a4-0000-4000-8000-000000000002",
    clientName: "John Smith",
    assetType: "stencil",
    uploadDate: "2026-12-29",
  });
  assertEquals(
    uploaded.externalObjectId,
    "portfolio/shops/shop-a/portfolio/Clients/John Smith - 9f3c12a4/Stencils/John Smith - 2026-12-29_00000000.png",
  );
  const downloaded = await adapter.download(uploaded.externalObjectId);
  assertEquals(downloaded.contentType, "image/png");
  assertEquals(downloaded.bytes.length, PNG_BYTES.length);
  await adapter.deleteObject(uploaded.externalObjectId);
  assertEquals(calls.every((c) => c.hasAuth), true);
  assertEquals(calls.map((c) => c.method), ["GET", "PUT", "GET", "DELETE"]);
});

Deno.test("GoogleDrivePortfolioAdapter refreshes token, reuses folders, nests client/stencil, uploads, downloads, deletes", async () => {
  const seen: string[] = [];
  const createdFolders: Array<{ name: string; parents?: string[] }> = [];
  let createdCount = 0;
  let uploadedMeta: { name?: string; parents?: string[] } = {};
  const adapter = new GoogleDrivePortfolioAdapter(
    { kind: "google_drive", refreshToken: "rt-google", accountEmail: "shop@example.com" },
    { clientId: "cid", clientSecret: "csec" },
    async (input, init) => {
      const url = String(input);
      seen.push(`${init?.method ?? "GET"} ${url}`);
      if (url.includes("oauth2.googleapis.com/token")) {
        return Response.json({ access_token: "tok-g" });
      }
      if (url.includes("/about")) {
        return Response.json({
          user: { emailAddress: "shop@example.com" },
          storageQuota: { limit: "16106127360", usage: "1073741824" },
        });
      }
      if (url.includes("/drive/v3/files?q=")) {
        // Simulate existing root org folder found on lookup so reconnect never duplicates.
        if (decodeURIComponent(url).includes("Infernal Portfolio - shop-a")) {
          return Response.json({ files: [{ id: "folder_root_1" }] });
        }
        return Response.json({ files: [] });
      }
      if (url.includes("/drive/v3/files?fields=id")) {
        const body = JSON.parse(String(init?.body ?? "{}"));
        createdFolders.push({ name: body.name, parents: body.parents });
        createdCount += 1;
        return Response.json({ id: `folder_child_${createdCount}` });
      }
      if (url.includes("/upload/drive/v3/files")) {
        const raw = String(init?.body ?? "");
        const m = raw.match(/Content-Type: application\/json; charset=UTF-8\r\n\r\n([^\r\n]+)/);
        if (m) uploadedMeta = JSON.parse(m[1]);
        return Response.json({ id: "file_98765" });
      }
      if (url.includes("alt=media")) {
        return new Response(PNG_BYTES, { status: 200, headers: { "content-type": "image/png" } });
      }
      return new Response(null, { status: 204 });
    },
  );

  const probe = await adapter.testConnection();
  assertEquals(probe.accountLabel, "shop@example.com");
  assertEquals(probe.quota?.totalBytes, 16106127360);
  assertEquals(probe.quota?.usedBytes, 1073741824);
  assertEquals(probe.quota?.remainingBytes, 15032385536);
  const up = await adapter.upload({
    id: "00000000-0000-4000-8000-000000000001",
    orgId: "shop-a",
    filename: "piece.png",
    contentType: "image/png",
    bytes: PNG_BYTES,
    clientId: "9f3c12a4-0000-4000-8000-000000000002",
    clientName: "Jane O'Brien",
    assetType: "portfolio",
    uploadDate: "2026-12-29",
  });
  // Root folder was reused rather than duplicated.
  assertEquals(up.folderId, "folder_root_1");
  assertEquals(createdFolders.map((f) => f.name), [
    "Clients",
    "Jane O'Brien - 9f3c12a4",
    "Portfolio",
  ]);
  assertEquals(createdFolders[0].parents, ["folder_root_1"]);
  assertEquals(uploadedMeta.name, "Jane O'Brien - 2026-12-29_00000000.png");
  assertEquals(uploadedMeta.parents, ["folder_child_3"]);
  assertEquals(up.externalObjectId, "file_98765");
  assertEquals((await adapter.download(up.externalObjectId)).bytes.length, PNG_BYTES.length);
  await adapter.deleteObject(up.externalObjectId);
  assertEquals(seen.some((s) => s.includes("oauth2.googleapis.com/token")), true);
});

Deno.test("OneDrivePortfolioAdapter uses nested AppFolder path and rejects malformed IDs", async () => {
  let putUrl = "";
  const adapter = new OneDrivePortfolioAdapter(
    { kind: "onedrive", refreshToken: "rt-ms", folderName: "shop-a" },
    { clientId: "cid", clientSecret: "csec" },
    (input, init) => {
      const url = String(input);
      if (url.includes("login.microsoftonline.com")) {
        return Promise.resolve(Response.json({ access_token: "tok-ms" }));
      }
      if (url.includes("/v1.0/me?")) {
        return Promise.resolve(Response.json({ mail: "studio@example.com" }));
      }
      if (url.includes("/v1.0/me/drive?")) {
        return Promise.resolve(Response.json({
          id: "drv_1",
          quota: { total: 5368709120, used: 536870912, remaining: 4831838208 },
        }));
      }
      if (init?.method === "PUT") {
        putUrl = url;
        return Promise.resolve(Response.json({ id: "01ITEMID12345" }));
      }
      if (url.endsWith("/content")) {
        return Promise.resolve(
          new Response(PNG_BYTES, { status: 200, headers: { "content-type": "image/png" } }),
        );
      }
      return Promise.resolve(new Response(null, { status: 204 }));
    },
  );

  const probe = await adapter.testConnection();
  assertEquals(probe.accountLabel, "studio@example.com");
  assertEquals(probe.quota?.totalBytes, 5368709120);
  assertEquals(probe.quota?.usedBytes, 536870912);
  assertEquals(probe.quota?.remainingBytes, 4831838208);
  const up = await adapter.upload({
    id: "abcdef12-0000-4000-8000-000000000002",
    orgId: "shop-a",
    filename: "piece.png",
    contentType: "image/png",
    bytes: PNG_BYTES,
    clientId: "9f3c12a4-0000-4000-8000-000000000002",
    clientName: "John Smith",
    assetType: "stencil",
    uploadDate: "2026-12-29",
  });
  assertEquals(
    putUrl,
    "https://graph.microsoft.com/v1.0/me/drive/special/approot:/shop-a/Clients/John%20Smith%20-%209f3c12a4/Stencils/John%20Smith%20-%202026-12-29_abcdef12.png:/content",
  );
  assertEquals(up.externalObjectId, "01ITEMID12345");
  assertEquals((await adapter.download(up.externalObjectId)).bytes.length, PNG_BYTES.length);
  await adapter.deleteObject(up.externalObjectId);
  await assertRejects(() => adapter.download("../../etc/passwd"));
});

Deno.test("readable folder & filename helpers sanitize traversal chars and avoid collisions", () => {
  assertEquals(sanitizeDriveLabel("  John / ../ Smith: * ", "Client"), "John Smith");
  assertEquals(normalizePortfolioAssetType(undefined), "portfolio");
  assertEquals(normalizePortfolioAssetType("STENCIL"), "stencil");
  assertEquals(normalizePortfolioAssetType("bad"), null);
  assertEquals(
    buildPortfolioFolderSegments({ clientId: "9f3c12a4-xxxx", clientName: "John Smith", assetType: "stencil" }),
    ["Clients", "John Smith - 9f3c12a4", "Stencils"],
  );
  assertEquals(
    buildPortfolioFolderSegments({ assetType: "portfolio" }),
    ["General", "Portfolio"],
  );
  assertEquals(
    buildPortfolioFileName({
      id: "a82d9c1f-1111-2222-3333-444455556666",
      clientId: "9f3c12a4-xxxx",
      clientName: "John Smith",
      uploadDate: "2026-12-29",
      ext: "webp",
    }),
    "John Smith - 2026-12-29_a82d9c1f.webp",
  );
  assertEquals(
    buildPortfolioFileName({
      id: "e55a1198-1111-2222-3333-444455556666",
      title: "Dragon / Sleeve",
      uploadDate: "2026-12-29",
      ext: "webp",
    }),
    "Dragon Sleeve - 2026-12-29_e55a1198.webp",
  );
});
