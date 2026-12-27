import { assertEquals, assertThrows } from "jsr:@std/assert@1";
import {
  ApiError,
  buildObjectKeys,
  canAccessMediaContent,
  canAccessOrganization,
  canDeleteMedia,
  canManageUploadSession,
  isShopMemberOf,
  isWebpBytes,
  isValidWebpObject,
  MAX_FILE_SIZE_BYTES,
  parseRequestUploadPayload,
  percentageUsed,
  sanitizeFilename,
  warningLevel,
} from "./validation.ts";

const ORG = "shop-one";
const MEDIA = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";

function basePayload(overrides: Record<string, unknown> = {}) {
  return {
    category: "portfolio",
    contentType: "image/webp",
    fileSizeBytes: 1200,
    thumbnailSizeBytes: 200,
    idempotencyKey: "upload:12345678-1234-4123-8123-123456789012",
    filename: "../../secret/My Photo (final).webp",
    ...overrides,
  };
}

Deno.test("object keys follow the recommended organization-scoped layout", () => {
  assertEquals(buildObjectKeys({ category: "portfolio", organizationId: ORG, mediaId: MEDIA }), {
    objectKey: `shops/${ORG}/portfolio/${MEDIA}/original.webp`,
    thumbnailObjectKey: `shops/${ORG}/portfolio/${MEDIA}/thumbnail.webp`,
    entityId: null,
  });
  const artist = buildObjectKeys({
    category: "artist_portfolio",
    organizationId: ORG,
    mediaId: MEDIA,
    entityId: "artist-7",
  });
  assertEquals(artist.objectKey, `shops/${ORG}/artists/artist-7/${MEDIA}.webp`);
  assertEquals(artist.thumbnailObjectKey, `shops/${ORG}/artists/artist-7/${MEDIA}_thumb.webp`);

  const client = buildObjectKeys({
    category: "client_photo",
    organizationId: ORG,
    mediaId: MEDIA,
    entityId: "0b6f0a7e-1111-4222-8333-444455556666",
  });
  assertEquals(client.objectKey, `shops/${ORG}/clients/0b6f0a7e-1111-4222-8333-444455556666/${MEDIA}.webp`);

  const appointment = buildObjectKeys({
    category: "appointment_image",
    organizationId: ORG,
    mediaId: MEDIA,
    entityId: "appt-42",
  });
  assertEquals(appointment.objectKey, `shops/${ORG}/appointments/appt-42/${MEDIA}.webp`);

  const untaggedStencil = buildObjectKeys({
    category: "appointment_image",
    organizationId: ORG,
    mediaId: MEDIA,
  });
  assertEquals(untaggedStencil.objectKey, `shops/${ORG}/stencils/${MEDIA}.webp`);
  assertEquals(untaggedStencil.thumbnailObjectKey, `shops/${ORG}/stencils/${MEDIA}_thumb.webp`);
  assertEquals(untaggedStencil.entityId, null);
});

Deno.test("object keys never use user filenames and reject traversal", () => {
  const keys = buildObjectKeys({ category: "portfolio", organizationId: ORG, mediaId: MEDIA });
  assertEquals(keys.objectKey.includes(".."), false);
  const badOrg = () => buildObjectKeys({ category: "portfolio", organizationId: "../other", mediaId: MEDIA });
  assertThrows(badOrg, ApiError);
  const badEntity = () =>
    buildObjectKeys({ category: "client_photo", organizationId: ORG, mediaId: MEDIA, entityId: "../x" });
  assertThrows(badEntity, ApiError);
  assertThrows(() =>
    buildObjectKeys({ category: "artist_portfolio", organizationId: ORG, mediaId: MEDIA, entityId: "a/b" })
  );
});

Deno.test("client and appointment photos require an entity id", () => {
  assertThrows(() => parseRequestUploadPayload(basePayload({ category: "client_photo" })), ApiError);
  const stencil = parseRequestUploadPayload(basePayload({ category: "appointment_image" }));
  assertEquals(stencil.entityId, null);
  const ok = parseRequestUploadPayload(basePayload({ category: "client_photo", entityId: "client-9" }));
  assertEquals(ok.entityId, "client-9");
});

Deno.test("request payload validation accepts every canonical media category", () => {
  const cases: Array<Record<string, unknown>> = [
    { category: "portfolio" },
    { category: "artist_portfolio" },
    { category: "client_photo", entityId: "client-9" },
    { category: "appointment_image", entityId: "appointment-7" },
  ];
  for (const testCase of cases) {
    const parsed = parseRequestUploadPayload(basePayload(testCase));
    assertEquals(parsed.category, testCase.category);
  }
});

Deno.test("request payload validation rejects missing, malformed and unsupported categories", () => {
  const { category: _removed, ...missing } = basePayload();
  const legacyFieldOnly = { ...missing, mediaCategory: "portfolio" };
  const malformed: unknown[] = [
    null,
    "",
    " ",
    " portfolio ",
    "PORTFOLIO",
    "avatar",
    7,
    true,
    ["portfolio"],
    { category: "portfolio" },
  ];
  for (const category of malformed) {
    let error: unknown;
    try {
      parseRequestUploadPayload(basePayload({ category }));
    } catch (caught) {
      error = caught;
    }
    if (!(error instanceof ApiError)) {
      throw new Error(`Expected ApiError for category ${JSON.stringify(category)}`);
    }
    assertEquals(error.status, 400);
    assertEquals(error.code, "invalid_category");
  }
  assertThrows(
    () => parseRequestUploadPayload(missing),
    ApiError,
    "Media type is not supported.",
  );
  assertThrows(
    () => parseRequestUploadPayload(legacyFieldOnly),
    ApiError,
    "not accepted for this action",
  );
});

Deno.test("filenames are sanitized for display only", () => {
  assertEquals(sanitizeFilename("../../secret/My Photo (final).webp"), "My Photo (final).webp");
  assertEquals(sanitizeFilename("bad\u0000name\\..\\x.webp"), "x.webp");
  assertEquals(sanitizeFilename("", "fallback.webp"), "fallback.webp");
  assertEquals(sanitizeFilename("a..b.webp"), "ab.webp");
});

Deno.test("request payload validation rejects bad types and sizes", () => {
  const ok = parseRequestUploadPayload(basePayload());
  assertEquals(ok.contentType, "image/webp");
  assertEquals(ok.filename, "My Photo (final).webp");

  for (const bad of [
    { contentType: "image/svg+xml" },
    { contentType: "text/html" },
    { thumbnailContentType: "image/jpeg" },
    { category: "avatar" },
    { fileSizeBytes: 0 },
    { fileSizeBytes: -1 },
    { fileSizeBytes: 1.5 },
    { fileSizeBytes: MAX_FILE_SIZE_BYTES + 1 },
    { thumbnailSizeBytes: 0 },
    { thumbnailSizeBytes: 2 * 1024 * 1024 },
    { idempotencyKey: "short" },
    { idempotencyKey: "bad key with spaces" },
    { width: 0 },
    { height: 999999 },
    { replacesMediaId: "not-a-uuid" },
    { entityId: "../evil" },
  ]) {
    assertThrows(() => parseRequestUploadPayload(basePayload(bad)), ApiError, undefined, JSON.stringify(bad));
  }
});

Deno.test("WebP signature check accepts valid headers and rejects other content", () => {
  const valid = new Uint8Array(20);
  valid.set([0x52, 0x49, 0x46, 0x46], 0); // RIFF
  valid.set([0x57, 0x45, 0x42, 0x50], 8); // WEBP
  assertEquals(isWebpBytes(valid), true);

  const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0]);
  assertEquals(isWebpBytes(png), false);
  assertEquals(isWebpBytes(new Uint8Array([0x52, 0x49, 0x46, 0x46])), false);
  assertEquals(isWebpBytes(null), false);
});

Deno.test("WebP structure check validates RIFF size and bitstream chunk", () => {
  function container(size: number, chunk = "VP8 ", riffSize = size - 8): Uint8Array {
    const bytes = new Uint8Array(size).fill(0x41);
    bytes.set([0x52, 0x49, 0x46, 0x46], 0);
    bytes[4] = riffSize & 0xff;
    bytes[5] = (riffSize >>> 8) & 0xff;
    bytes[6] = (riffSize >>> 16) & 0xff;
    bytes[7] = (riffSize >>> 24) & 0xff;
    bytes.set([0x57, 0x45, 0x42, 0x50], 8);
    for (let i = 0; i < 4; i++) bytes[12 + i] = chunk.charCodeAt(i);
    return bytes;
  }

  for (const chunk of ["VP8 ", "VP8L", "VP8X"]) {
    const bytes = container(64, chunk);
    assertEquals(isValidWebpObject(bytes, 64), true, chunk);
    assertEquals(isValidWebpObject(bytes.slice(0, 16), 64), true, `${chunk} prefix`);
  }
  // Size field must equal stored size - 8 (rejects truncated/extended objects).
  assertEquals(isValidWebpObject(container(64), 65), false);
  assertEquals(isValidWebpObject(container(64), 63), false);
  assertEquals(isValidWebpObject(container(64), 19), false);
  // Only real image bitstream chunks are accepted.
  assertEquals(isValidWebpObject(container(64, "EXIF"), 64), false);
  assertEquals(isValidWebpObject(container(64, "JUNK"), 64), false);
  // Non-WebP signatures and short prefixes are rejected.
  assertions();
  function assertions() {
    const png = new Uint8Array(32);
    png.set([0x89, 0x50, 0x4e, 0x47], 0);
    assertEquals(isValidWebpObject(png, 32), false);
    assertEquals(isValidWebpObject(container(64).slice(0, 12), 64), false);
    assertEquals(isValidWebpObject(null, 64), false);
    assertEquals(isValidWebpObject(undefined, 64), false);
    assertEquals(isValidWebpObject(container(20), 20), true);
    assertEquals(isValidWebpObject(container(19), 19), false);
  }
});

Deno.test("warning levels match the 80/90/100 percent thresholds", () => {
  const quota = 1000;
  assertEquals(warningLevel(0, quota), "ok");
  assertEquals(warningLevel(799, quota), "ok");
  assertEquals(warningLevel(800, quota), "warning");
  assertEquals(warningLevel(899, quota), "warning");
  assertEquals(warningLevel(900, quota), "critical");
  assertEquals(warningLevel(999, quota), "critical");
  assertEquals(warningLevel(1000, quota), "full");
  assertEquals(warningLevel(1200, quota), "full");
  assertEquals(warningLevel(0, 0), "full");
  assertEquals(warningLevel(5 * 1024 ** 3, 5368709120), "full");
  assertEquals(warningLevel(4294967296, 5368709120), "warning");
  assertEquals(percentageUsed(536870912, 5368709120), 10);
  assertEquals(percentageUsed(10, 0), 100);
});

Deno.test("organization and ownership checks block cross-organization access", () => {
  const artistA = { id: "artist-a", orgId: "org-a", role: "artist", isDeleted: false };
  const adminA = { id: "admin-a", orgId: "org-a", role: "admin", isDeleted: false };
  const artistB = { id: "artist-b", orgId: "org-b", role: "artist", isDeleted: false };
  const platformAdmin = { id: "su", orgId: null, role: "su", isDeleted: false };
  const deleted = { id: "x", orgId: "org-a", role: "admin", isDeleted: true };

  assertEquals(canAccessOrganization(artistA, "org-a"), true);
  assertEquals(canAccessOrganization(artistA, "org-b"), false);
  assertEquals(canAccessOrganization(artistB, "org-a"), false);
  assertEquals(canAccessOrganization(platformAdmin, "org-a"), true);
  assertEquals(canAccessOrganization(deleted, "org-a"), false);

  const session = { organizationId: "org-a", userId: "artist-a" };
  assertEquals(canManageUploadSession(artistA, session), true);
  assertEquals(canManageUploadSession(adminA, session), true);
  assertEquals(canManageUploadSession(artistB, session), false);
  assertEquals(canManageUploadSession(platformAdmin, session), false);

  const media = { organizationId: "org-a", uploadedBy: "artist-a" };
  assertEquals(canDeleteMedia(artistA, media), true);
  assertEquals(canDeleteMedia(adminA, media), true);
  assertEquals(canDeleteMedia(artistB, media), false);
  assertEquals(canDeleteMedia({ ...artistA, id: "artist-other" }, media), false);
  assertEquals(canDeleteMedia(platformAdmin, media), false);
});

Deno.test("A-02: isShopMemberOf and canAccessMediaContent allow only active admin/artist in target org", () => {
  assertEquals(isShopMemberOf({ id: "1", orgId: "org-a", role: "admin", isDeleted: false }, "org-a"), true);
  assertEquals(isShopMemberOf({ id: "2", orgId: "org-a", role: "artist", isDeleted: false }, "org-a"), true);
  assertEquals(isShopMemberOf({ id: "3", orgId: "org-a", role: " ADMIN ", isDeleted: false }, "org-a"), true);
  assertEquals(canAccessMediaContent({ id: "2", orgId: "org-a", role: "Artist", isDeleted: false }, "org-a"), true);

  for (const deniedRole of ["su", "owner", "viewer", "pending", "", "   ", "manager", "guest"]) {
    assertEquals(
      isShopMemberOf({ id: "x", orgId: "org-a", role: deniedRole, isDeleted: false }, "org-a"),
      false,
      `role=${JSON.stringify(deniedRole)}`,
    );
    assertEquals(
      canAccessMediaContent({ id: "x", orgId: "org-a", role: deniedRole, isDeleted: false }, "org-a"),
      false,
      `canAccess role=${JSON.stringify(deniedRole)}`,
    );
  }

  assertEquals(isShopMemberOf({ id: "4", orgId: "org-a", role: "admin", isDeleted: true }, "org-a"), false);
  assertEquals(isShopMemberOf({ id: "5", orgId: "org-a", role: "artist", isDeleted: true }, "org-a"), false);
  assertEquals(isShopMemberOf({ id: "6", orgId: "org-b", role: "admin", isDeleted: false }, "org-a"), false);
  assertEquals(isShopMemberOf({ id: "7", orgId: "org-b", role: "artist", isDeleted: false }, "org-a"), false);
  assertEquals(isShopMemberOf({ id: "8", orgId: null, role: "admin", isDeleted: false }, "org-a"), false);
});
