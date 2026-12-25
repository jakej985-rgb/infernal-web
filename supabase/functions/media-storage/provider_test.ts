import { assertEquals, assertStringIncludes, assertThrows } from "jsr:@std/assert@1";
import { createProviderRegistry, loadR2Config, S3CompatibleStorageProvider, StorageProviderError } from "./provider.ts";

const envMap: Record<string, string> = {
  R2_ACCOUNT_ID: "ed2576400ca84224f92d2ef3fbea5a19",
  R2_ACCESS_KEY_ID: "test-access-key",
  R2_SECRET_ACCESS_KEY: "test-secret-key",
  R2_BUCKET_NAME: "infernal-media",
};
const env = (name: string) => envMap[name];

Deno.test("loadR2Config returns null until all required secrets exist", () => {
  assertEquals(loadR2Config(() => undefined), null);
  assertEquals(loadR2Config((name) => (name === "R2_ACCOUNT_ID" ? "acc" : undefined)), null);
  const config = loadR2Config(env);
  assertEquals(config?.endpoint, "https://ed2576400ca84224f92d2ef3fbea5a19.r2.cloudflarestorage.com");
  assertEquals(config?.bucket, "infernal-media");
});

Deno.test("loadR2Config rejects a non-https endpoint", () => {
  assertThrows(
    () => loadR2Config((name) => (name === "R2_ENDPOINT" ? "http://insecure.example" : env(name))),
    StorageProviderError,
  );
});

Deno.test("registry resolves Cloudflare R2 and leaves future providers as extension points", () => {
  const missing = createProviderRegistry(() => undefined);
  assertEquals(missing.configured, false);
  assertEquals(missing.get("cloudflare_r2"), null);

  const registry = createProviderRegistry(env);
  assertEquals(registry.configured, true);
  const r2 = registry.get("cloudflare_r2");
  assertEquals(r2 instanceof S3CompatibleStorageProvider, true);
  assertEquals(r2?.providerType, "cloudflare_r2");
  assertEquals(registry.get("s3_compatible") instanceof S3CompatibleStorageProvider, true);
  assertEquals(registry.get("google_drive"), null);
  assertEquals(registry.get("onedrive"), null);
});

Deno.test("R2 upload URL is presigned with signed content type", async () => {
  const config = loadR2Config(env)!;
  const provider = new S3CompatibleStorageProvider("cloudflare_r2", config);
  const signed = await provider.createUploadUrl(
    "shops/shop-one/portfolio/abc/original.webp",
    "image/webp",
    300,
    new Date("2026-01-01T00:00:00Z"),
  );
  assertStringIncludes(signed.url, "https://ed2576400ca84224f92d2ef3fbea5a19.r2.cloudflarestorage.com/infernal-media/shops/shop-one/portfolio/abc/original.webp?");
  assertStringIncludes(signed.url, "X-Amz-SignedHeaders=content-type%3Bhost");
  assertStringIncludes(signed.url, "X-Amz-Expires=300");
  assertEquals(signed.expiresAt, "2026-01-01T00:05:00.000Z");
});

Deno.test("R2 provider rejects traversal keys before signing", async () => {
  const config = loadR2Config(env)!;
  const provider = new S3CompatibleStorageProvider("cloudflare_r2", config);
  let failed = false;
  try {
    await provider.createDownloadUrl("../other/object.webp", 60);
  } catch (error) {
    failed = error instanceof StorageProviderError;
  }
  assertEquals(failed, true);
});

Deno.test("R2 provider handles 404 metadata and delete as missing object", async () => {
  const config = loadR2Config(env)!;
  const calls: Array<{ url: string; method: string }> = [];
  const fakeFetch = (async (input: RequestInfo | URL, init?: RequestInit) => {
    calls.push({ url: String(input), method: init?.method ?? "GET" });
    return new Response(null, { status: 404 });
  }) as typeof fetch;
  const provider = new S3CompatibleStorageProvider("cloudflare_r2", config, fakeFetch);
  assertEquals(await provider.headObject("shops/shop-one/portfolio/abc/original.webp"), null);
  assertEquals(await provider.readPrefix("shops/shop-one/portfolio/abc/original.webp", 16), null);
  await provider.deleteObject("shops/shop-one/portfolio/abc/original.webp");
  assertEquals(calls.map((c) => c.method), ["HEAD", "GET", "DELETE"]);
  assertEquals(calls[0].url.includes("/infernal-media/shops/shop-one/portfolio/abc/original.webp"), true);
});

Deno.test("R2 copyObject signs an encoded conditional copy to the final key", async () => {
  const config = loadR2Config(env)!;
  const calls: Array<{ method: string; url: string; headers: Headers }> = [];
  const fakeFetch = (async (input: RequestInfo | URL, init?: RequestInit) => {
    calls.push({ method: init?.method ?? "GET", url: String(input), headers: new Headers(init?.headers) });
    return new Response("<CopyObjectResult><ETag>\"abc\"</ETag></CopyObjectResult>", { status: 200 });
  }) as typeof fetch;
  const provider = new S3CompatibleStorageProvider("cloudflare_r2", config, fakeFetch);
  await provider.copyObject(
    "shops/shop-one/.staging/session-1/original.webp",
    "shops/shop-one/portfolio/abc/original.webp",
    { ifMatchEtag: '"etag-1"', contentType: "image/webp" },
  );
  assertEquals(calls.length, 1);
  assertEquals(calls[0].method, "PUT");
  assertEquals(calls[0].url, "https://ed2576400ca84224f92d2ef3fbea5a19.r2.cloudflarestorage.com/infernal-media/shops/shop-one/portfolio/abc/original.webp");
  assertEquals(
    calls[0].headers.get("x-amz-copy-source"),
    "/infernal-media/shops/shop-one/.staging/session-1/original.webp",
  );
  assertEquals(calls[0].headers.get("x-amz-copy-source-if-match"), '"etag-1"');
  assertEquals(calls[0].headers.get("x-amz-metadata-directive"), "REPLACE");
  assertEquals(calls[0].headers.get("content-type"), "image/webp");
  assertEquals(String(calls[0].headers.get("authorization")).includes("SignedHeaders="), true);
});

Deno.test("R2 copyObject maps precondition failures and embedded errors", async () => {
  const config = loadR2Config(env)!;
  const preconditionProvider = new S3CompatibleStorageProvider(
    "cloudflare_r2",
    config,
    (async () => new Response("", { status: 412 })) as typeof fetch,
  );
  let preconditionFailed = false;
  try {
    await preconditionProvider.copyObject("shops/a/.staging/s/original.webp", "shops/a/p/x/original.webp");
  } catch (error) {
    preconditionFailed = error instanceof StorageProviderError && error.code === "copy_precondition_failed";
  }
  assertEquals(preconditionFailed, true);

  const embeddedErrorProvider = new S3CompatibleStorageProvider(
    "cloudflare_r2",
    config,
    (async () => new Response("<Error><Code>InternalError</Code></Error>", { status: 200 })) as typeof fetch,
  );
  let embeddedFailed = false;
  try {
    await embeddedErrorProvider.copyObject("shops/a/.staging/s/original.webp", "shops/a/p/x/original.webp");
  } catch (error) {
    embeddedFailed = error instanceof StorageProviderError && error.code === "storage_copy_failed";
  }
  assertEquals(embeddedFailed, true);
});

Deno.test("R2 listObjects parses ListObjectsV2 and paginates", async () => {
  const config = loadR2Config(env)!;
  const pages = [
    `<?xml version="1.0"?><ListBucketResult><IsTruncated>true</IsTruncated><NextContinuationToken>tok+1</NextContinuationToken><Contents><Key>shops/shop-one/a.webp</Key><LastModified>2026-01-01T00:00:00.000Z</LastModified><Size>12</Size></Contents></ListBucketResult>`,
    `<?xml version="1.0"?><ListBucketResult><IsTruncated>false</IsTruncated><Contents><Key>shops/shop-one/b&amp;c.webp</Key><LastModified>2026-01-02T00:00:00.000Z</LastModified><Size>34</Size></Contents></ListBucketResult>`,
  ];
  let index = 0;
  const fakeFetch = (async () => new Response(pages[index++], { status: 200 })) as typeof fetch;
  const provider = new S3CompatibleStorageProvider("cloudflare_r2", config, fakeFetch);
  const objects = await provider.listObjects("shops/shop-one/");
  assertEquals(objects.length, 2);
  assertEquals(objects[0], {
    key: "shops/shop-one/a.webp",
    size: 12,
    lastModified: "2026-01-01T00:00:00.000Z",
  });
  assertEquals(objects[1].key, "shops/shop-one/b&c.webp");
});

Deno.test("R2 listObjects fails closed when truncated without a continuation token", async () => {
  const config = loadR2Config(env)!;
  const xml =
    `<?xml version="1.0"?><ListBucketResult><IsTruncated>true</IsTruncated><Contents><Key>shops/shop-one/a.webp</Key><Size>12</Size></Contents></ListBucketResult>`;
  const provider = new S3CompatibleStorageProvider(
    "cloudflare_r2",
    config,
    (async () => new Response(xml, { status: 200 })) as typeof fetch,
  );
  let code = "";
  try {
    await provider.listObjects("shops/shop-one/");
  } catch (error) {
    if (error instanceof StorageProviderError) code = error.code;
  }
  assertEquals(code, "storage_list_incomplete");
});
