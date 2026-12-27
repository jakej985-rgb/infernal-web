// Pure Web Crypto AWS Signature Version 4 signing for S3-compatible APIs
// (Cloudflare R2 and local S3 gateways).
//
// Zero environment reads. Supports header-signed requests (HEAD, GET, PUT,
// DELETE, list) and query-string presigned URLs with explicit queryParams
// overrides (e.g. response-content-disposition, response-cache-control) and
// strict rejection of colliding x-amz-* parameter overrides.

export type AwsCredentials = {
  accessKeyId: string;
  secretAccessKey: string;
  region?: string;
  service?: string;
};

export type SignedUrl = {
  url: string;
  expiresAt: string;
};

const encoder = new TextEncoder();
const EMPTY_SHA256 =
  "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855";

function toHex(bytes: Uint8Array | ArrayBuffer): string {
  const view = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  let out = "";
  for (const byte of view) out += byte.toString(16).padStart(2, "0");
  return out;
}

/** RFC 3986 percent-encoding, as required by SigV4. */
export function uriEncode(value: string, encodeSlash = true): string {
  let out = "";
  for (const byte of encoder.encode(value)) {
    const ch = String.fromCharCode(byte);
    if (/[A-Za-z0-9\-_.~]/.test(ch)) {
      out += ch;
    } else if (ch === "/" && !encodeSlash) {
      out += ch;
    } else {
      out += "%" + byte.toString(16).toUpperCase().padStart(2, "0");
    }
  }
  return out;
}

export async function sha256Hex(data: string | Uint8Array): Promise<string> {
  const bytes = typeof data === "string" ? encoder.encode(data) : data;
  const digest = await crypto.subtle.digest("SHA-256", bytes as BufferSource);
  return toHex(digest);
}

async function hmacSha256(
  key: Uint8Array | string,
  data: string,
): Promise<Uint8Array> {
  const keyBytes = typeof key === "string" ? encoder.encode(key) : key;
  const cryptoKey = await crypto.subtle.importKey(
    "raw",
    keyBytes as BufferSource,
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "HMAC",
    cryptoKey,
    encoder.encode(data) as BufferSource,
  );
  return new Uint8Array(signature);
}

function formatAmzDate(date: Date): string {
  return date.toISOString().replace(/[:-]|\.\d{3}/g, "");
}

function canonicalQuery(entries: Array<[string, string]>): string {
  return entries
    .map(([key, value]) => [uriEncode(key), uriEncode(value)] as [string, string])
    .sort((a, b) => {
      if (a[0] !== b[0]) return a[0] < b[0] ? -1 : 1;
      if (a[1] !== b[1]) return a[1] < b[1] ? -1 : 1;
      return 0;
    })
    .map(([key, value]) => `${key}=${value}`)
    .join("&");
}

function canonicalHeaders(
  headers: Record<string, string>,
): { signedHeaders: string; value: string } {
  return Object.keys(headers)
    .sort()
    .reduce(
      (acc, name) => {
        const value = headers[name].trim().replace(/\s+/g, " ");
        acc.value += `${name}:${value}\n`;
        acc.signedHeaders = acc.signedHeaders ? `${acc.signedHeaders};${name}` : name;
        return acc;
      },
      { signedHeaders: "", value: "" },
    );
}

async function signingKey(
  secretAccessKey: string,
  dateStamp: string,
  region: string,
  service: string,
): Promise<Uint8Array> {
  const kDate = await hmacSha256("AWS4" + secretAccessKey, dateStamp);
  const kRegion = await hmacSha256(kDate, region);
  const kService = await hmacSha256(kRegion, service);
  return await hmacSha256(kService, "aws4_request");
}

function credentialScope(
  dateStamp: string,
  region: string,
  service: string,
): string {
  return `${dateStamp}/${region}/${service}/aws4_request`;
}

async function signatureFor(
  canonicalRequest: string,
  amzDate: string,
  dateStamp: string,
  region: string,
  service: string,
  secretAccessKey: string,
): Promise<string> {
  const scope = credentialScope(dateStamp, region, service);
  const stringToSign = [
    "AWS4-HMAC-SHA256",
    amzDate,
    scope,
    await sha256Hex(canonicalRequest),
  ].join("\n");
  const key = await signingKey(secretAccessKey, dateStamp, region, service);
  return toHex(await hmacSha256(key, stringToSign));
}

export type SignRequestInput = {
  method: string;
  url: URL;
  headers?: Record<string, string>;
  body?: Uint8Array;
  credentials: AwsCredentials;
  now?: Date;
};

/** Signs a request with the Authorization header. Returns headers for fetch. */
export async function signRequest(
  input: SignRequestInput,
): Promise<Record<string, string>> {
  const now = input.now ?? new Date();
  const amzDate = formatAmzDate(now);
  const dateStamp = amzDate.slice(0, 8);
  const region = input.credentials.region ?? "auto";
  const service = input.credentials.service ?? "s3";

  const provided: Record<string, string> = {};
  for (const [key, value] of Object.entries(input.headers ?? {})) {
    provided[key.toLowerCase()] = String(value).trim();
  }

  const payloadHash = await sha256Hex(input.body ?? new Uint8Array());
  const headersForSigning: Record<string, string> = {
    ...provided,
    host: input.url.host,
    "x-amz-content-sha256": payloadHash,
    "x-amz-date": amzDate,
  };

  const { signedHeaders, value: headersValue } = canonicalHeaders(headersForSigning);
  const queryEntries: Array<[string, string]> = [];
  input.url.searchParams.forEach((value, key) => queryEntries.push([key, value]));

  const canonicalRequest = [
    input.method.toUpperCase(),
    input.url.pathname || "/",
    canonicalQuery(queryEntries),
    headersValue,
    signedHeaders,
    payloadHash,
  ].join("\n");

  const signature = await signatureFor(
    canonicalRequest,
    amzDate,
    dateStamp,
    region,
    service,
    input.credentials.secretAccessKey,
  );

  const scope = credentialScope(dateStamp, region, service);
  const result: Record<string, string> = {};
  for (const [key, value] of Object.entries(input.headers ?? {})) {
    result[key] = String(value);
  }
  result["x-amz-content-sha256"] = payloadHash;
  result["x-amz-date"] = amzDate;
  result["Authorization"] =
    `AWS4-HMAC-SHA256 Credential=${input.credentials.accessKeyId}/${scope}, ` +
    `SignedHeaders=${signedHeaders}, Signature=${signature}`;
  return result;
}

export type PresignInput = {
  method: string;
  url: URL;
  headers?: Record<string, string>;
  queryParams?: Record<string, string>;
  credentials: AwsCredentials;
  expiresSeconds: number;
  now?: Date;
};

/** Creates a short-lived presigned URL with SigV4 query parameters. */
export async function presignUrl(input: PresignInput): Promise<SignedUrl> {
  if (!Number.isInteger(input.expiresSeconds) || input.expiresSeconds < 1 || input.expiresSeconds > 604800) {
    throw new Error("Presigned URL expiry must be between 1 and 604800 seconds.");
  }

  const now = input.now ?? new Date();
  const amzDate = formatAmzDate(now);
  const dateStamp = amzDate.slice(0, 8);
  const region = input.credentials.region ?? "auto";
  const service = input.credentials.service ?? "s3";
  const scope = credentialScope(dateStamp, region, service);

  const headersForSigning: Record<string, string> = { host: input.url.host };
  for (const [key, value] of Object.entries(input.headers ?? {})) {
    headersForSigning[key.toLowerCase()] = String(value).trim();
  }
  const { signedHeaders, value: headersValue } = canonicalHeaders(headersForSigning);

  const queryEntries: Array<[string, string]> = [];
  input.url.searchParams.forEach((value, key) => {
    if (key.toLowerCase().startsWith("x-amz-")) {
      throw new Error(`Reserved SigV4 query parameter cannot be overridden: ${key}`);
    }
    queryEntries.push([key, value]);
  });
  for (const [key, value] of Object.entries(input.queryParams ?? {})) {
    if (key.toLowerCase().startsWith("x-amz-")) {
      throw new Error(`Reserved SigV4 query parameter cannot be overridden: ${key}`);
    }
    queryEntries.push([key, String(value)]);
  }

  queryEntries.push(
    ["X-Amz-Algorithm", "AWS4-HMAC-SHA256"],
    ["X-Amz-Credential", `${input.credentials.accessKeyId}/${scope}`],
    ["X-Amz-Date", amzDate],
    ["X-Amz-Expires", String(input.expiresSeconds)],
    ["X-Amz-SignedHeaders", signedHeaders],
  );

  const canonicalRequest = [
    input.method.toUpperCase(),
    input.url.pathname || "/",
    canonicalQuery(queryEntries),
    headersValue,
    signedHeaders,
    "UNSIGNED-PAYLOAD",
  ].join("\n");

  const signature = await signatureFor(
    canonicalRequest,
    amzDate,
    dateStamp,
    region,
    service,
    input.credentials.secretAccessKey,
  );

  const query = `${canonicalQuery(queryEntries)}&X-Amz-Signature=${signature}`;
  return {
    url: `${input.url.origin}${input.url.pathname || "/"}?${query}`,
    expiresAt: new Date(now.getTime() + input.expiresSeconds * 1000).toISOString(),
  };
}

export { EMPTY_SHA256 };
