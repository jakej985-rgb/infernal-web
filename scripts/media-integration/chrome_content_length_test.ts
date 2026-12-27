// Real Google Chrome verification of SigV4 presigned PUT URLs with signed
// `content-length` against the local isolated versitygw S3 gateway.
//
// Proves:
//   1. Browser fetch() PUT with exact matching body length SUCCEEDS (HTTP 200)
//      without JS manually setting the forbidden Content-Length header.
//   2. Browser fetch() PUT with a mismatched body length FAILS (HTTP 403).
//
// Usage: runs against local 127.0.0.1:59000 versitygw ONLY. Never touches R2.

import { S3CompatibleStorageProvider } from "../../supabase/functions/shared/storage/provider.ts";
import { spawn } from "node:child_process";

const endpoint = Deno.env.get("S3_ENDPOINT") ?? "http://127.0.0.1:59000";
const parsedEndpoint = new URL(endpoint);
if (!["127.0.0.1", "localhost"].includes(parsedEndpoint.hostname)) {
  console.error("Refusing non-local S3 endpoint");
  Deno.exit(2);
}

const provider = new S3CompatibleStorageProvider("s3_compatible", {
  accountId: "local",
  accessKeyId: Deno.env.get("S3_ACCESS_KEY_ID") ?? "test-access-key",
  secretAccessKey: Deno.env.get("S3_SECRET_ACCESS_KEY") ?? "test-secret-key",
  bucket: Deno.env.get("S3_BUCKET") ?? "infernal-id-scans",
  endpoint,
  region: "auto",
  bucketKey: "id_scan",
});

import { presignUrl } from "../../supabase/functions/shared/storage/sigv4.ts";
void provider;

const bucket = Deno.env.get("S3_BUCKET") ?? "infernal-id-scans";
const key = "staging/chrome-cl-test/probe-1";
const expectedLength = 128;
const signed = await presignUrl({
  method: "PUT",
  url: new URL(`${endpoint.replace(/\/+$/, "")}/${bucket}/${key}`),
  credentials: {
    accessKeyId: Deno.env.get("S3_ACCESS_KEY_ID") ?? "test-access-key",
    secretAccessKey: Deno.env.get("S3_SECRET_ACCESS_KEY") ?? "test-secret-key",
    region: "auto",
  },
  expiresSeconds: 180,
  headers: {
    "content-type": "image/jpeg",
    "content-length": String(expectedLength),
  },
  now: new Date(),
});

// Serve a tiny local HTML page that runs fetch(PUT) inside real Google Chrome.
let resolveDone!: (data: { matchStatus: number; mismatchStatus: number; matchError: string | null; mismatchError: string | null }) => void;
const donePromise = new Promise<{ matchStatus: number; mismatchStatus: number; matchError: string | null; mismatchError: string | null }>((res) => {
  resolveDone = res;
});

const server = Deno.serve({ hostname: "127.0.0.1", port: 0 }, async (req) => {
  const url = new URL(req.url);
  if (url.pathname === "/favicon.ico") return new Response(null, { status: 204 });
  if (url.pathname === "/result") {
    const data = await req.json();
    resolveDone(data);
    return new Response("ok");
  }
  console.log("CHROME_PAGE_LOADED", url.pathname);
  const html = `<!doctype html><html><body><script>
    (async () => {
      const target = ${JSON.stringify(signed.url)};
      let matchStatus = 0, mismatchStatus = 0, matchError = null, mismatchError = null;
      try {
        const r1 = await fetch(target, {
          method: "PUT",
          headers: { "Content-Type": "image/jpeg" },
          body: new Uint8Array(${expectedLength}).fill(0x41),
        });
        matchStatus = r1.status;
      } catch (e) { matchError = String(e); }
      try {
        const r2 = await fetch(target, {
          method: "PUT",
          headers: { "Content-Type": "image/jpeg" },
          body: new Uint8Array(${expectedLength + 17}).fill(0x42),
        });
        mismatchStatus = r2.status;
      } catch (e) { mismatchError = String(e); }
      await fetch("/result", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ matchStatus, mismatchStatus, matchError, mismatchError }),
      });
    })();
  </script></body></html>`;
  return new Response(html, { headers: { "Content-Type": "text/html" } });
});

const port = (server.addr as Deno.NetAddr).port;
const chrome = spawn("/usr/bin/google-chrome", [
  "--headless=new",
  "--no-sandbox",
  "--disable-gpu",
  "--disable-dev-shm-usage",
  "--disable-web-security",
  "--user-data-dir=/tmp/infdoc-chrome-cl",
  `http://127.0.0.1:${port}/`,
], { stdio: ["ignore", "pipe", "pipe"] });
chrome.stderr?.on("data", (d) => console.error("CHROME_ERR:", String(d).trim()));
chrome.stdout?.on("data", (d) => console.log("CHROME_OUT:", String(d).trim()));

const timeout = setTimeout(() => {
  chrome.kill("SIGKILL");
  server.shutdown();
  console.error("CHROME_CL_TIMEOUT");
  Deno.exit(1);
}, 20000);

try {
  const result = await donePromise;
  clearTimeout(timeout);
  console.log("CHROME_CL_RESULT", JSON.stringify(result));
  if (result.matchStatus !== 200 || (result.mismatchStatus !== 403 && result.mismatchStatus !== 400)) {
    Deno.exit(1);
  }
} finally {
  chrome.kill("SIGTERM");
  await server.shutdown();
  try {
    await Deno.remove("/tmp/infdoc-chrome-cl", { recursive: true });
  } catch {
    // ignore cleanup error
  }
}
