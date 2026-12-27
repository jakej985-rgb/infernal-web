// Cloudflare Worker entrypoint for the V-12 R2 capability-URL broker.
//
// Default `fetch()` delegates directly to the validated `createWorkerFetch()`
// runtime, which fails closed with HTTP 503 whenever required secrets,
// native R2 bucket bindings, the SQLite-backed NonceGuardDurableObject
// binding, or the HTTPS durable audit writer configuration are missing or
// invalid.
//
// Note: Local Deno unit tests use deterministic mocks and do NOT prove live
// Cloudflare `workerd` isolate memory, real R2 streaming/conditional writes,
// multi-POP Durable Object behavior, or browser CORS.

import {
  createR2CapabilityBroker,
  validateCallerServiceConfigs,
  type CallerServiceConfig,
  type R2BucketLike,
  type StorageClass,
} from "./broker.ts";
import {
  createLogAuditAdapter,
  HttpDurableAuditSink,
  QueueAuditSink,
  type AuditSink,
  type QueueBindingLike,
} from "./audit.ts";
import {
  DurableObjectNonceStore,
  DurableObjectRateLimiter,
  NonceGuardDurableObject,
  type DurableObjectNamespaceLike,
} from "./durable_objects.ts";

export { NonceGuardDurableObject };

export interface BrokerEnv {
  BROKER_HMAC_KEYS_JSON?: string;
  CAPABILITY_SIGNING_SECRET?: string;
  ALLOWED_ORIGINS?: string;
  WORKER_ORIGIN?: string;
  CORP_POLICY?: string;
  ALLOW_PRIVATE_DOC_PDF?: string;
  BUCKET_MEDIA?: R2BucketLike;
  BUCKET_DOCS?: R2BucketLike;
  BUCKET_ID_SCANS?: R2BucketLike;
  NONCE_GUARD?: DurableObjectNamespaceLike;
  AUDIT_QUEUE?: QueueBindingLike;
  AUDIT_WRITER_URL?: string;
  AUDIT_WRITER_AUTH_TOKEN?: string;
}

export interface WorkerRuntimeOptions {
  /** Injects a confirmed durable AuditSink (e.g., HttpDurableAuditSink or test sink). */
  auditSink?: AuditSink;
  /** Optional custom fetch for HttpDurableAuditSink created from env. */
  auditFetch?: typeof fetch;
  /** Must remain false unless an explicit queue consumer SLA is approved. */
  allowQueueAuditOnly?: boolean;
  now?: () => Date;
}

const SECURITY_HEADERS = {
  "Content-Type": "application/json",
  "Cache-Control": "no-store",
  "X-Content-Type-Options": "nosniff",
  "Referrer-Policy": "no-referrer",
};

function errorResponse(status: number, error: string, code: string): Response {
  return new Response(JSON.stringify({ error, code }), { status, headers: SECURITY_HEADERS });
}

function parseKeys(raw: string | undefined): CallerServiceConfig[] | null {
  if (!raw || !raw.trim()) return null;
  try {
    return validateCallerServiceConfigs(JSON.parse(raw));
  } catch {
    return null;
  }
}

function parseAllowedOrigins(raw: string | undefined): string[] {
  if (!raw) return [];
  const parts = raw.split(",").map((part) => part.trim()).filter(Boolean);
  if (parts.length === 0) return [];
  const out: string[] = [];
  for (const part of parts) {
    const trimmed = part.replace(/\/+$/, "");
    if (!trimmed || trimmed.includes("*")) return [];
    try {
      const u = new URL(trimmed);
      const isLocal = u.hostname === "localhost" || u.hostname === "127.0.0.1";
      const validProto = u.protocol === "https:" || (u.protocol === "http:" && isLocal);
      if (!validProto || u.username || u.password || u.search || u.hash || (u.pathname !== "/" && u.pathname !== "")) {
        return [];
      }
      if (!out.includes(u.origin)) out.push(u.origin);
    } catch {
      return [];
    }
  }
  return out;
}

/**
 * Fully wired, locally testable Worker request handler. Fails closed with 503
 * whenever required secrets, R2 bindings, Durable Object binding, or a durable
 * AuditSink are absent.
 */
export function createWorkerFetch(options: WorkerRuntimeOptions = {}) {
  return async (req: Request, env: BrokerEnv): Promise<Response> => {
    const keys = parseKeys(env.BROKER_HMAC_KEYS_JSON);
    const capSecret = (env.CAPABILITY_SIGNING_SECRET ?? "").trim();
    const allowedOrigins = parseAllowedOrigins(env.ALLOWED_ORIGINS);
    if (!keys || capSecret.length < 32 || allowedOrigins.length === 0) {
      return errorResponse(503, "Signing broker is not configured.", "broker_unconfigured");
    }

    if (!env.BUCKET_MEDIA || !env.BUCKET_DOCS || !env.BUCKET_ID_SCANS) {
      return errorResponse(503, "Required R2 bucket bindings are missing.", "missing_r2_binding");
    }
    if (!env.NONCE_GUARD) {
      return errorResponse(503, "Required Durable Object binding is missing.", "missing_do_binding");
    }

    let auditSink: AuditSink | null = options.auditSink ?? null;
    if (!auditSink && env.AUDIT_WRITER_URL && env.AUDIT_WRITER_AUTH_TOKEN) {
      const writerToken = env.AUDIT_WRITER_AUTH_TOKEN.trim();
      // Enforce secret independence: audit writer token must never reuse
      // CAPABILITY_SIGNING_SECRET or any broker HMAC secret.
      if (writerToken === capSecret || keys.some((k) => k.secret === writerToken)) {
        return errorResponse(503, "Audit writer secret must be independent from broker secrets.", "invalid_audit_config");
      }
      try {
        auditSink = new HttpDurableAuditSink({
          endpointUrl: env.AUDIT_WRITER_URL.trim(),
          authToken: writerToken,
          fetchImpl: options.auditFetch,
        });
      } catch {
        return errorResponse(503, "Durable audit writer configuration is invalid.", "invalid_audit_config");
      }
    }
    if (!auditSink && env.AUDIT_QUEUE && options.allowQueueAuditOnly === true) {
      auditSink = new QueueAuditSink(env.AUDIT_QUEUE);
    }
    if (!auditSink) {
      return errorResponse(503, "Durable audit sink is not configured.", "missing_audit_sink");
    }

    try {
      const url = new URL(req.url);
      if (req.method === "GET" && url.pathname === "/healthz") {
        return new Response(JSON.stringify({ status: "ok" }), { status: 200, headers: SECURITY_HEADERS });
      }

      const buckets: Record<StorageClass, R2BucketLike> = {
        portfolio: env.BUCKET_MEDIA,
        private_media: env.BUCKET_MEDIA,
        private_document: env.BUCKET_DOCS,
        id_scan: env.BUCKET_ID_SCANS,
      };

      const corpPolicy = env.CORP_POLICY === "cross-origin" ? "cross-origin" : "same-site";
      const broker = createR2CapabilityBroker({
        keys,
        buckets,
        capabilitySecret: capSecret,
        workerOrigin: (env.WORKER_ORIGIN ?? url.origin).replace(/\/+$/, ""),
        allowedOrigins,
        nonces: new DurableObjectNonceStore(env.NONCE_GUARD),
        rateLimiter: new DurableObjectRateLimiter(env.NONCE_GUARD),
        logAudit: createLogAuditAdapter(auditSink, {
          requireDurable: options.allowQueueAuditOnly !== true,
        }),
        allowPrivateDocPdf: env.ALLOW_PRIVATE_DOC_PDF === "true",
        corpPolicy,
        now: options.now,
      });

      return await broker.handle(req);
    } catch (err) {
      const msg = err instanceof Error ? err.message : "";
      if (msg === "nonce_guard_unavailable" || msg === "rate_limiter_unavailable") {
        return errorResponse(503, "Replay protection service unavailable.", "replay_guard_unavailable");
      }
      return errorResponse(500, "Internal server error.", "internal_error");
    }
  };
}

const defaultWorkerFetch = createWorkerFetch();

export default {
  async fetch(req: Request, env: BrokerEnv): Promise<Response> {
    return await defaultWorkerFetch(req, env);
  },
};
