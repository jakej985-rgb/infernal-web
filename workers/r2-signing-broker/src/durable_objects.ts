// Strongly consistent Durable Object implementation for single-use nonce
// consumption and per-(service, org, storageClass) rate limiting.
//
// Why Durable Objects (NOT Workers KV):
//   Workers KV is eventually consistent across Cloudflare colos, so two rapid
//   replayed requests hitting different locations can both succeed. A SQLite-
//   backed Durable Object serializes all operations for a given shard key,
//   guaranteeing linearizable single-use replay rejection globally.

import type { NonceStore, RateLimiter } from "./broker.ts";

export interface SqlCursorLike<T = Record<string, unknown>> {
  toArray(): T[];
}

export interface DurableObjectSqlLike {
  exec<T = Record<string, unknown>>(query: string, ...bindings: unknown[]): SqlCursorLike<T>;
}

export interface DurableObjectStorageLike {
  sql: DurableObjectSqlLike;
  setAlarm(scheduledTime: number): Promise<void>;
  getAlarm(): Promise<number | null>;
}

export interface DurableObjectStateLike {
  storage: DurableObjectStorageLike;
  blockConcurrencyWhile<T>(fn: () => Promise<T>): Promise<T>;
}

export interface DurableObjectStubLike {
  fetch(input: RequestInfo | URL, init?: RequestInit): Promise<Response>;
}

export interface DurableObjectNamespaceLike {
  idFromName(name: string): unknown;
  get(id: unknown): DurableObjectStubLike;
}

export class NonceGuardDurableObject {
  private readonly storage: DurableObjectStorageLike;
  private initialized = false;

  constructor(state: DurableObjectStateLike) {
    this.storage = state.storage;
  }

  private ensureSchema(): void {
    if (this.initialized) return;
    this.storage.sql.exec(
      "CREATE TABLE IF NOT EXISTS nonces (id TEXT PRIMARY KEY, expires_at_ms INTEGER NOT NULL)",
    );
    this.storage.sql.exec(
      "CREATE INDEX IF NOT EXISTS idx_nonces_exp ON nonces(expires_at_ms)",
    );
    this.storage.sql.exec(
      "CREATE TABLE IF NOT EXISTS rate_limits (bucket TEXT PRIMARY KEY, count INTEGER NOT NULL, reset_at_ms INTEGER NOT NULL)",
    );
    this.initialized = true;
  }

  private async ensureAlarm(targetMs: number): Promise<void> {
    const existing = await this.storage.getAlarm();
    if (existing === null || targetMs < existing) {
      await this.storage.setAlarm(targetMs);
    }
  }

  async consume(
    keyId: string,
    nonce: string,
    ttlSeconds: number,
    nowMs: number,
  ): Promise<boolean> {
    this.ensureSchema();
    const id = `${keyId}:${nonce}`;
    const existing = this.storage.sql.exec<{ expires_at_ms: number }>(
      "SELECT expires_at_ms FROM nonces WHERE id = ?",
      id,
    ).toArray();

    if (existing.length > 0 && Number(existing[0].expires_at_ms) > nowMs) {
      return false;
    }

    const expiresAtMs = nowMs + Math.max(1, Math.floor(ttlSeconds)) * 1000;
    this.storage.sql.exec(
      "INSERT INTO nonces (id, expires_at_ms) VALUES (?, ?) ON CONFLICT(id) DO UPDATE SET expires_at_ms = excluded.expires_at_ms",
      id,
      expiresAtMs,
    );
    await this.ensureAlarm(expiresAtMs + 1000);
    return true;
  }

  async allow(
    bucket: string,
    limit: number,
    windowMs: number,
    nowMs: number,
  ): Promise<boolean> {
    this.ensureSchema();
    const existing = this.storage.sql.exec<{ count: number; reset_at_ms: number }>(
      "SELECT count, reset_at_ms FROM rate_limits WHERE bucket = ?",
      bucket,
    ).toArray();

    if (existing.length === 0 || Number(existing[0].reset_at_ms) <= nowMs) {
      const resetAtMs = nowMs + Math.max(1, Math.floor(windowMs));
      this.storage.sql.exec(
        "INSERT INTO rate_limits (bucket, count, reset_at_ms) VALUES (?, 1, ?) ON CONFLICT(bucket) DO UPDATE SET count = 1, reset_at_ms = excluded.reset_at_ms",
        bucket,
        resetAtMs,
      );
      await this.ensureAlarm(resetAtMs + 1000);
      return true;
    }

    const count = Number(existing[0].count);
    const resetAtMs = Number(existing[0].reset_at_ms);
    if (count >= limit) {
      return false;
    }
    this.storage.sql.exec(
      "UPDATE rate_limits SET count = count + 1 WHERE bucket = ?",
      bucket,
    );
    await this.ensureAlarm(resetAtMs + 1000);
    return true;
  }

  async alarm(nowMs = Date.now()): Promise<void> {
    this.ensureSchema();
    this.storage.sql.exec("DELETE FROM nonces WHERE expires_at_ms <= ?", nowMs);
    this.storage.sql.exec("DELETE FROM rate_limits WHERE reset_at_ms <= ?", nowMs);

    const nextNonce = this.storage.sql.exec<{ next_exp: number | null }>(
      "SELECT MIN(expires_at_ms) AS next_exp FROM nonces",
    ).toArray()[0]?.next_exp;
    const nextRate = this.storage.sql.exec<{ next_exp: number | null }>(
      "SELECT MIN(reset_at_ms) AS next_exp FROM rate_limits",
    ).toArray()[0]?.next_exp;

    const candidates = [nextNonce, nextRate]
      .map((v) => (v === null || v === undefined ? NaN : Number(v)))
      .filter((v) => Number.isFinite(v));
    if (candidates.length > 0) {
      await this.storage.setAlarm(Math.min(...candidates) + 1000);
    }
  }

  async fetch(req: Request): Promise<Response> {
    if (req.method !== "POST") {
      return new Response("Method not allowed", { status: 405 });
    }
    const url = new URL(req.url);
    try {
      const parsed = await req.json();
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        return Response.json({ error: "invalid_request_body" }, { status: 400 });
      }
      const body = parsed as Record<string, unknown>;
      // Always use DO-local monotonic wall clock; never trust caller-supplied nowMs over RPC.
      const nowMs = Date.now();
      if (url.pathname === "/consume") {
        const keyId = body.keyId;
        const nonce = body.nonce;
        const ttlSeconds = body.ttlSeconds;
        if (
          typeof keyId !== "string" || keyId.length === 0 || keyId.length > 128 ||
          typeof nonce !== "string" || nonce.length === 0 || nonce.length > 256 ||
          typeof ttlSeconds !== "number" || !Number.isFinite(ttlSeconds) || ttlSeconds <= 0
        ) {
          return Response.json({ error: "invalid_nonce_request" }, { status: 400 });
        }
        const ok = await this.consume(keyId, nonce, ttlSeconds, nowMs);
        return Response.json({ ok });
      }
      if (url.pathname === "/rate-limit") {
        const bucket = body.bucket;
        const limit = body.limit;
        const windowMs = body.windowMs;
        if (
          typeof bucket !== "string" || bucket.length === 0 || bucket.length > 256 ||
          typeof limit !== "number" || !Number.isInteger(limit) || limit <= 0 ||
          typeof windowMs !== "number" || !Number.isFinite(windowMs) || windowMs <= 0
        ) {
          return Response.json({ error: "invalid_rate_limit_request" }, { status: 400 });
        }
        const ok = await this.allow(bucket, limit, windowMs, nowMs);
        return Response.json({ ok });
      }
      return new Response("Not found", { status: 404 });
    } catch {
      return Response.json({ error: "durable_object_error" }, { status: 500 });
    }
  }
}

export class DurableObjectNonceStore implements NonceStore {
  constructor(private readonly namespace: DurableObjectNamespaceLike) {}

  async consume(keyId: string, nonce: string, ttlSeconds: number, nowMs: number): Promise<boolean> {
    // Deterministic shard per (keyId, nonce) spreads load globally while
    // guaranteeing single-use atomic replay rejection.
    const id = this.namespace.idFromName(`nonce:${keyId}:${nonce}`);
    const stub = this.namespace.get(id);
    const res = await stub.fetch("https://nonce-guard.internal/consume", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ keyId, nonce, ttlSeconds }),
    });
    if (!res.ok) throw new Error("nonce_guard_unavailable");
    const data = await res.json() as { ok?: boolean };
    return data.ok === true;
  }
}

export class DurableObjectRateLimiter implements RateLimiter {
  constructor(private readonly namespace: DurableObjectNamespaceLike) {}

  async allow(bucket: string, limit: number, windowMs: number, _nowMs: number): Promise<boolean> {
    const id = this.namespace.idFromName(`rl:${bucket}`);
    const stub = this.namespace.get(id);
    const res = await stub.fetch("https://nonce-guard.internal/rate-limit", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ bucket, limit, windowMs }),
    });
    if (!res.ok) throw new Error("rate_limiter_unavailable");
    const data = await res.json() as { ok?: boolean };
    return data.ok === true;
  }
}

/**
 * Minimal in-memory SQL-like DurableObjectState mock for unit-testing
 * NonceGuardDurableObject logic outside Cloudflare workerd.
 */
export function createFakeDurableObjectState(): DurableObjectStateLike & {
  getScheduledAlarm: () => number | null;
  getRowCounts: () => { nonces: number; rateLimits: number };
} {
  const nonces = new Map<string, number>();
  const rateLimits = new Map<string, { count: number; resetAtMs: number }>();
  let alarmAt: number | null = null;

  const sql: DurableObjectSqlLike = {
    exec<T = Record<string, unknown>>(query: string, ...bindings: unknown[]): SqlCursorLike<T> {
      const q = query.trim();
      if (q.startsWith("CREATE TABLE") || q.startsWith("CREATE INDEX")) {
        return { toArray: () => [] };
      }
      if (q.startsWith("SELECT expires_at_ms FROM nonces WHERE id = ?")) {
        const exp = nonces.get(String(bindings[0]));
        return { toArray: () => (exp !== undefined ? [{ expires_at_ms: exp } as T] : []) };
      }
      if (q.startsWith("INSERT INTO nonces")) {
        nonces.set(String(bindings[0]), Number(bindings[1]));
        return { toArray: () => [] };
      }
      if (q.startsWith("DELETE FROM nonces")) {
        const cutoff = Number(bindings[0]);
        for (const [k, exp] of nonces) if (exp <= cutoff) nonces.delete(k);
        return { toArray: () => [] };
      }
      if (q.startsWith("SELECT MIN(expires_at_ms)")) {
        const vals = [...nonces.values()];
        return { toArray: () => [{ next_exp: vals.length ? Math.min(...vals) : null } as T] };
      }
      if (q.startsWith("SELECT count, reset_at_ms FROM rate_limits WHERE bucket = ?")) {
        const row = rateLimits.get(String(bindings[0]));
        return {
          toArray: () => (row ? [{ count: row.count, reset_at_ms: row.resetAtMs } as T] : []),
        };
      }
      if (q.startsWith("INSERT INTO rate_limits")) {
        rateLimits.set(String(bindings[0]), { count: 1, resetAtMs: Number(bindings[1]) });
        return { toArray: () => [] };
      }
      if (q.startsWith("UPDATE rate_limits SET count = count + 1")) {
        const row = rateLimits.get(String(bindings[0]));
        if (row) row.count += 1;
        return { toArray: () => [] };
      }
      if (q.startsWith("DELETE FROM rate_limits")) {
        const cutoff = Number(bindings[0]);
        for (const [k, v] of rateLimits) if (v.resetAtMs <= cutoff) rateLimits.delete(k);
        return { toArray: () => [] };
      }
      if (q.startsWith("SELECT MIN(reset_at_ms)")) {
        const vals = [...rateLimits.values()].map((v) => v.resetAtMs);
        return { toArray: () => [{ next_exp: vals.length ? Math.min(...vals) : null } as T] };
      }
      throw new Error(`Unsupported fake SQL query: ${q}`);
    },
  };

  return {
    storage: {
      sql,
      async setAlarm(ms: number) {
        alarmAt = ms;
      },
      async getAlarm() {
        return alarmAt;
      },
    },
    async blockConcurrencyWhile<T>(fn: () => Promise<T>): Promise<T> {
      return await fn();
    },
    getScheduledAlarm: () => alarmAt,
    getRowCounts: () => ({ nonces: nonces.size, rateLimits: rateLimits.size }),
  };
}
