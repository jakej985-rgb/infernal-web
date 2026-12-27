import { assertEquals, assertThrows } from "jsr:@std/assert@1";
import {
  buildSafeContentDisposition,
  isValidJpegHeader,
  isValidJpegTail,
  isValidPdfHeader,
  isValidPdfTail,
  isValidPngHeader,
  isValidPngTail,
  sanitizeFilename,
  validateObjectHeaderAndTail,
} from "./file_validation.ts";
import {
  isAllowedClassBinding,
  isAllowedNewUploadBinding,
  resolveProviderForExistingObject,
  resolveProviderForNewUpload,
} from "./routing.ts";
import type { BucketRegistry, StorageProviderRowLike } from "./routing.ts";
import type { StorageProvider } from "./provider.ts";
import {
  buildCorsHeaders,
  isOriginAllowed,
  parseAllowedOrigins,
  redactSensitiveUrls,
  validateStrictObjectKeys,
} from "./security_utils.ts";
import { isAllowedRedirectUrl } from "../integration_security.ts";

function fakeProvider(bucketKey: string): StorageProvider {
  return {
    providerType: "cloudflare_r2",
    bucketKey,
    createUploadUrl: async () => ({ url: "https://x", expiresAt: "2026-12-25T00:00:00Z" }),
    createDownloadUrl: async () => ({ url: "https://y", expiresAt: "2026-12-25T00:00:00Z" }),
    headObject: async () => null,
    readPrefix: async () => null,
    readRange: async () => null,
    copyObject: async () => {},
    deleteObject: async () => {},
    listObjects: async () => [],
  };
}

function makeRegistry(keys: string[]): BucketRegistry {
  const map = new Map(keys.map((k) => [k, fakeProvider(k)]));
  return {
    get: (type, bucketKey) =>
      type === "cloudflare_r2" || type === "s3_compatible" ? map.get(bucketKey) ?? null : null,
    listBucketKeys: () => [...map.keys()],
  };
}

Deno.test("storage-class routing matrix prevents sensitive classes from misrouting", () => {
  assertEquals(isAllowedClassBinding("portfolio", "google_drive", "portfolio_external"), true);
  assertEquals(isAllowedClassBinding("portfolio", "onedrive", "ext_portfolio_ms"), true);
  assertEquals(isAllowedClassBinding("portfolio", "s3_compatible", "ext_portfolio_shop"), true);
  assertEquals(isAllowedClassBinding("portfolio", "external_image", "portfolio_external"), false);
  // Existing legacy portfolio objects on platform R2 remain readable...
  assertEquals(isAllowedClassBinding("portfolio", "cloudflare_r2", "private_media"), true);
  // ...but NEW portfolio uploads may never route to platform R2.
  assertEquals(isAllowedNewUploadBinding("portfolio", "cloudflare_r2", "private_media"), false);
  assertEquals(isAllowedNewUploadBinding("portfolio", "cloudflare_r2", "r2_media_alt"), false);
  assertEquals(isAllowedNewUploadBinding("portfolio", "google_drive", "portfolio_external"), true);
  assertEquals(isAllowedNewUploadBinding("portfolio", "onedrive", "ext_portfolio_ms"), true);
  assertEquals(isAllowedNewUploadBinding("portfolio", "s3_compatible", "ext_portfolio_shop"), true);
  assertEquals(isAllowedClassBinding("private_media", "cloudflare_r2", "private_media"), true);
  assertEquals(isAllowedClassBinding("private_media", "google_drive", "portfolio_external"), false);
  assertEquals(isAllowedClassBinding("private_document", "cloudflare_r2", "private_document"), true);
  assertEquals(isAllowedClassBinding("private_document", "cloudflare_r2", "private_media"), false);
  assertEquals(isAllowedClassBinding("id_scan", "cloudflare_r2", "id_scan"), true);
  assertEquals(isAllowedClassBinding("id_scan", "cloudflare_r2", "private_document"), false);
  assertEquals(isAllowedClassBinding("id_scan", "google_drive", "portfolio_external"), false);

  const registry = makeRegistry(["private_media"]);
  const r2PortfolioRow: StorageProviderRowLike = {
    id: "prov-port",
    organizationId: "org-1",
    providerType: "cloudflare_r2",
    storageClass: "portfolio",
    bucketKey: "private_media",
    isActive: true,
    allowNewUploads: true,
    decommissionedAt: null,
  };
  const blocked = resolveProviderForNewUpload(registry, r2PortfolioRow, "portfolio");
  assertEquals(blocked.ok, false);
  if (!blocked.ok) {
    assertEquals(blocked.status, 403);
    assertEquals(blocked.code, "external_provider_required");
  }
});

Deno.test("resolveProviderForExistingObject resolves draining provider and rejects cross-org mismatch", () => {
  const registry = makeRegistry(["r2_docs_old", "private_document"]);
  const drainingRow: StorageProviderRowLike = {
    id: "prov-old",
    organizationId: "org-1",
    providerType: "cloudflare_r2",
    storageClass: "private_document",
    bucketKey: "r2_docs_old",
    isActive: false,
    allowNewUploads: false,
    decommissionedAt: null,
  };
  const newRes = resolveProviderForNewUpload(registry, drainingRow, "private_document");
  assertEquals(newRes.ok, false);

  const oldRes = resolveProviderForExistingObject(
    registry,
    {
      organizationId: "org-1",
      storageClass: "private_document",
      providerId: "prov-old",
      providerType: "cloudflare_r2",
      bucketKey: "r2_docs_old",
      objectKey: "docs/org-1/doc-1",
    },
    drainingRow,
  );
  assertEquals(oldRes.ok, true);
  if (oldRes.ok) assertEquals(oldRes.bucketKey, "r2_docs_old");

  const crossOrg = resolveProviderForExistingObject(
    registry,
    {
      organizationId: "org-2",
      storageClass: "private_document",
      providerId: "prov-old",
      providerType: "cloudflare_r2",
      bucketKey: "r2_docs_old",
      objectKey: "docs/org-2/doc-1",
    },
    drainingRow,
  );
  assertEquals(crossOrg.ok, false);

  const decommissioned: StorageProviderRowLike = {
    ...drainingRow,
    decommissionedAt: "2026-12-01T00:00:00Z",
  };
  const decRes = resolveProviderForExistingObject(
    registry,
    {
      organizationId: "org-1",
      storageClass: "private_document",
      providerId: "prov-old",
      providerType: "cloudflare_r2",
      bucketKey: "r2_docs_old",
      objectKey: "docs/org-1/doc-1",
    },
    decommissioned,
  );
  assertEquals(decRes.ok, false);
  if (!decRes.ok) assertEquals(decRes.status, 410);
});

Deno.test("structural header+tail validation catches polyglots and HEIC", () => {
  const validJpegHead = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10]);
  const validJpegTail = new Uint8Array([0x11, 0x22, 0xff, 0xd9]);
  const polyglotJpegTail = new Uint8Array([0xff, 0xd9, 0x3c, 0x73, 0x63, 0x72]);
  assertEquals(isValidJpegHeader(validJpegHead), true);
  assertEquals(isValidJpegTail(validJpegTail), true);
  assertEquals(isValidJpegTail(polyglotJpegTail), false);
  assertEquals(validateObjectHeaderAndTail("image/jpeg", 100, validJpegHead, polyglotJpegTail), false);

  const pngHead = new Uint8Array([
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
    0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x00, 0x10,
    0x08, 0x02,
  ]);
  const pngTail = new Uint8Array([
    0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
  ]);
  assertEquals(isValidPngHeader(pngHead), true);
  assertEquals(isValidPngTail(pngTail), true);
  assertEquals(validateObjectHeaderAndTail("image/png", 120, pngHead, pngTail), true);

  const pdfHead = new TextEncoder().encode("%PDF-1.7\n");
  const pdfTail = new TextEncoder().encode("\nstartxref\n0\n%%EOF\n");
  assertEquals(isValidPdfHeader(pdfHead), true);
  assertEquals(isValidPdfTail(pdfTail), true);

  const heic = new Uint8Array([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63, 0, 0, 0, 0]);
  assertEquals(validateObjectHeaderAndTail("image/heic", 100, heic, heic), false);
});

Deno.test("filename sanitization, Content-Disposition, CORS allowlist, strict keys, and URL redaction", () => {
  assertEquals(sanitizeFilename("../../evil\r\nname.jpg"), "evilname.jpg");
  const disp = buildSafeContentDisposition('foo";\r\nbar.jpg', "image/jpeg");
  assertEquals(disp.includes("\r") || disp.includes("\n"), false);
  const opaque = buildSafeContentDisposition("alice-passport.jpg", "image/jpeg", "id-scan-front");
  assertEquals(opaque, 'attachment; filename="id-scan-front.jpg"');

  const origins = parseAllowedOrigins("https://app.example.com,*,http://localhost:3000/");
  assertEquals(origins, ["https://app.example.com", "http://localhost:3000"]);
  // A-04: missing/empty/wildcard/invalid/path/non-HTTPS-non-loopback fail closed.
  assertEquals(parseAllowedOrigins(undefined), []);
  assertEquals(parseAllowedOrigins(""), []);
  assertEquals(parseAllowedOrigins("   "), []);
  assertEquals(parseAllowedOrigins("*"), []);
  assertEquals(parseAllowedOrigins("https://*.example.com"), []);
  assertEquals(parseAllowedOrigins("https://user:pass@app.example.com"), []);
  assertEquals(parseAllowedOrigins("https://app.example.com/path"), []);
  assertEquals(parseAllowedOrigins("https://app.example.com?q=1"), []);
  assertEquals(parseAllowedOrigins("http://public.example.com"), []);
  assertEquals(parseAllowedOrigins("not-a-url"), []);
  assertEquals(
    isOriginAllowed(new Request("https://x", { headers: { Origin: "https://app.example.com" } }), []),
    false,
  );
  assertEquals(
    isOriginAllowed(new Request("https://x", { headers: { Origin: "http://localhost:3000" } }), []),
    false,
  );
  assertEquals(isOriginAllowed(new Request("https://x"), []), true);
  assertEquals(isAllowedRedirectUrl("https://app.example.com/settings", []), false);
  assertEquals(isAllowedRedirectUrl("http://localhost:3000/settings", []), false);
  assertEquals(isAllowedRedirectUrl("https://app.example.com/settings", origins), true);
  const allowedHeaders = buildCorsHeaders(new Request("https://x", { headers: { Origin: "https://app.example.com" } }), origins);
  assertEquals(allowedHeaders["Access-Control-Allow-Origin"], "https://app.example.com");
  const blockedHeaders = buildCorsHeaders(new Request("https://x", { headers: { Origin: "https://evil.example" } }), origins);
  assertEquals(blockedHeaders["Access-Control-Allow-Origin"], undefined);

  assertEquals(validateStrictObjectKeys({ providerId: "x" }, new Set(["action"]))?.code, "forbidden_field");
  assertEquals(validateStrictObjectKeys({ unknownKey: 1 }, new Set(["action"]))?.code, "unexpected_field");

  const leaked = "ClientException with https://abc.r2.cloudflarestorage.com/o/org/id?X-Amz-Signature=supersecret Bearer eyJhbGciOiJIUzI1NiJ9.abcdefghijkl.mnopqrstuvwx";
  const redacted = redactSensitiveUrls(leaked);
  assertEquals(redacted.includes("supersecret"), false);
  assertEquals(redacted.includes("eyJhbGciOiJIUzI1NiJ9"), false);
  assertEquals(redacted.includes("[REDACTED_STORAGE_URL]"), true);
});

Deno.test("static secret isolation guard across storage Edge Functions", async () => {
  const stripComments = (src: string) =>
    src.replace(/\/\*[\s\S]*?\*\//g, "").replace(/^\s*\/\/.*$/gm, "");
  const read = async (rel: string) =>
    stripComments(await Deno.readTextFile(new URL(`../../${rel}`, import.meta.url)));
  const mediaProvider = await read("media-storage/provider.ts");
  assertEquals(mediaProvider.includes("R2_DOCS"), false);
  assertEquals(mediaProvider.includes("R2_ID_SCANS"), false);

  const docsRegistry = await read("private-documents/registry.ts");
  assertEquals(docsRegistry.includes("R2_ID_SCANS"), false);
  assertEquals(docsRegistry.includes('"R2"'), false);

  const idRegistry = await read("id-scans/registry.ts");
  assertEquals(idRegistry.includes("R2_DOCS"), false);
  assertEquals(idRegistry.includes('"R2"'), false);
  void assertThrows;
});
