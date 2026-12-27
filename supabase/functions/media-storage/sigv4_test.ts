import { assertEquals, assertMatch, assertStringIncludes } from "jsr:@std/assert@1";
import { presignUrl, sha256Hex, signRequest, uriEncode } from "./sigv4.ts";

const credentials = {
  accessKeyId: "AKIAIOSFODNN7EXAMPLE",
  secretAccessKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
  region: "us-east-1",
  service: "s3",
};

Deno.test("uriEncode follows RFC 3986 and keeps path slashes when asked", () => {
  assertEquals(uriEncode("a b/c~d*e"), "a%20b%2Fc~d%2Ae");
  assertEquals(uriEncode("a b/c~d", false), "a%20b/c~d");
  assertEquals(uriEncode("shops/org-1/portfolio/id/original.webp", false), "shops/org-1/portfolio/id/original.webp");
});

Deno.test("sha256Hex matches the empty payload vector", async () => {
  assertEquals(
    await sha256Hex(new Uint8Array()),
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
  );
});

Deno.test("presignUrl matches the AWS SigV4 GET object example", async () => {
  const signed = await presignUrl({
    method: "GET",
    url: new URL("https://examplebucket.s3.amazonaws.com/test.txt"),
    credentials,
    expiresSeconds: 86400,
    now: new Date("2013-05-24T00:00:00Z"),
  });
  assertStringIncludes(signed.url, "X-Amz-Algorithm=AWS4-HMAC-SHA256");
  assertStringIncludes(
    signed.url,
    "X-Amz-Credential=AKIAIOSFODNN7EXAMPLE%2F20130524%2Fus-east-1%2Fs3%2Faws4_request",
  );
  assertStringIncludes(signed.url, "X-Amz-Date=20130524T000000Z");
  assertStringIncludes(signed.url, "X-Amz-Expires=86400");
  assertStringIncludes(signed.url, "X-Amz-SignedHeaders=host");
  assertEquals(
    signed.url.endsWith(
      "X-Amz-Signature=aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404",
    ),
    true,
    signed.url,
  );
  assertEquals(signed.expiresAt, "2013-05-25T00:00:00.000Z");
});

Deno.test("presigned upload URL signs the content type and expires", async () => {
  const signed = await presignUrl({
    method: "PUT",
    url: new URL("https://acc.r2.cloudflarestorage.com/infernal-media/shops/org-1/portfolio/a/original.webp"),
    headers: { "content-type": "image/webp" },
    credentials: { ...credentials, region: "auto" },
    expiresSeconds: 300,
    now: new Date("2026-01-01T00:00:00Z"),
  });
  assertStringIncludes(signed.url, "X-Amz-SignedHeaders=content-type%3Bhost");
  assertStringIncludes(signed.url, "X-Amz-Expires=300");
  assertMatch(signed.url, /X-Amz-Signature=[0-9a-f]{64}$/);
  assertEquals(signed.expiresAt, "2026-01-01T00:05:00.000Z");
});

Deno.test("presignUrl rejects invalid expiry values", async () => {
  let failed = false;
  try {
    await presignUrl({
      method: "GET",
      url: new URL("https://example.test/x"),
      credentials,
      expiresSeconds: 0,
    });
  } catch (error) {
    failed = /expiry/i.test(String(error));
  }
  assertEquals(failed, true);
});

Deno.test("signRequest adds Authorization, date and payload hash", async () => {
  const headers = await signRequest({
    method: "GET",
    url: new URL("https://acc.r2.cloudflarestorage.com/infernal-media?list-type=2&prefix=shops%2Forg-1%2F"),
    credentials: { ...credentials, region: "auto" },
    now: new Date("2026-01-01T00:00:00Z"),
  });
  assertStringIncludes(headers["Authorization"], "AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20260101/auto/s3/aws4_request");
  assertStringIncludes(headers["Authorization"], "SignedHeaders=host;x-amz-content-sha256;x-amz-date");
  assertEquals(headers["x-amz-date"], "20260101T000000Z");
  assertEquals(headers["x-amz-content-sha256"], await sha256Hex(new Uint8Array()));
});

Deno.test("signRequest keeps extra headers in the signed header list", async () => {
  const headers = await signRequest({
    method: "GET",
    url: new URL("https://acc.r2.cloudflarestorage.com/infernal-media/shops/org-1/a.webp"),
    headers: { Range: "bytes=0-15" },
    credentials: { ...credentials, region: "auto" },
  });
  assertStringIncludes(headers["Authorization"], "SignedHeaders=host;range;x-amz-content-sha256;x-amz-date");
  assertEquals(headers["Range"], "bytes=0-15");
});
