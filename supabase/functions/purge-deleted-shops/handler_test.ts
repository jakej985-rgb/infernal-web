import { assertEquals } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import {
  computeAuthRetryBackoffMs,
  handlePurgeDeletedShops,
  isAuthUserNotFoundError,
  sanitizeAuthDeleteError,
} from "./handler.ts";
import type {
  PendingAuthDeletion,
  PurgeDeps,
  PurgeDueOrg,
  PurgeRpcResponse,
} from "./handler.ts";

const SECRET = "test-internal-secret-with-plenty-of-entropy-0123456789";
const NOW = "2026-12-28T00:00:00.000Z";

function makeReq(options: {
  method?: string;
  secret?: string | null;
  useBearer?: boolean;
  body?: unknown;
} = {}): Request {
  const headers: Record<string, string> = { "content-type": "application/json" };
  if (options.secret !== null) {
    const val = options.secret ?? SECRET;
    if (options.useBearer) {
      headers["authorization"] = `Bearer ${val}`;
    } else {
      headers["x-internal-secret"] = val;
    }
  }
  const method = options.method ?? "POST";
  return new Request("https://example.supabase.co/functions/v1/purge-deleted-shops", {
    method,
    headers,
    body: method === "GET" || method === "HEAD"
      ? undefined
      : (options.body === undefined ? JSON.stringify({ dryRun: false }) : JSON.stringify(options.body)),
  });
}

interface RecordedFailure {
  userId: string;
  orgId: string;
  attempts: number;
  lastError: string;
  nextAttemptAtIso: string;
}

function makeDeps(
  dueOrgs: PurgeDueOrg[],
  rpcMap: Record<string, { data: PurgeRpcResponse | null; error: unknown }>,
  deletedUsers: string[],
  envSecret: string | null = SECRET,
  options: {
    dueRetries?: PendingAuthDeletion[];
    deleteErrorByUser?: Record<string, unknown>;
    clearedQueue?: string[];
    recordedFailures?: RecordedFailure[];
    logs?: string[];
  } = {},
): PurgeDeps {
  return {
    getEnv: (name) => (name === "INTERNAL_WEBHOOK_SECRET" ? (envSecret ?? undefined) : undefined),
    nowIso: () => NOW,
    listDueOrgs: async () => ({ data: dueOrgs, error: null }),
    countOrgData: async () => ({
      mediaCount: 0,
      docCount: 0,
      idScanCount: 0,
      portfolioCount: 2,
      userCount: 1,
    }),
    purgeOrgAtomic: async (orgId) =>
      rpcMap[orgId] ?? { data: { status: "not_found", org_id: orgId }, error: null },
    deleteAuthUser: async (uid) => {
      const err = options.deleteErrorByUser?.[uid] ?? null;
      if (!err) deletedUsers.push(uid);
      return { error: err };
    },
    countPendingAuthDeletions: async () => ({
      count: options.dueRetries?.length ?? 0,
      error: null,
    }),
    listDueAuthUserDeletions: async () => ({
      data: options.dueRetries ?? [],
      error: null,
    }),
    markAuthUserDeleted: async (uid) => {
      options.clearedQueue?.push(uid);
      return { error: null };
    },
    recordAuthUserDeleteFailure: async (userId, orgId, attempts, lastError, nextAttemptAtIso) => {
      options.recordedFailures?.push({ userId, orgId, attempts, lastError, nextAttemptAtIso });
      return { error: null };
    },
    logError: (msg) => {
      options.logs?.push(msg);
    },
  };
}

Deno.test("purge-deleted-shops rejects non-POST, missing/wrong secret, and unset env", async () => {
  const deleted: string[] = [];
  const deps = makeDeps([], {}, deleted);

  assertEquals((await handlePurgeDeletedShops(makeReq({ method: "GET" }), deps)).status, 405);
  assertEquals((await handlePurgeDeletedShops(makeReq({ secret: null }), deps)).status, 401);
  assertEquals((await handlePurgeDeletedShops(makeReq({ secret: "wrong" }), deps)).status, 401);

  const unsetDeps = makeDeps([], {}, deleted, null);
  assertEquals((await handlePurgeDeletedShops(makeReq(), unsetDeps)).status, 401);
});

Deno.test("purge-deleted-shops defaults to dryRun=true, skips ADMIN org, and reports pending retries without mutating", async () => {
  const deleted: string[] = [];
  const cleared: string[] = [];
  const failures: RecordedFailure[] = [];
  let rpcCalls = 0;
  const deps: PurgeDeps = {
    ...makeDeps(
      [
        { id: "ADMIN", scheduled_delete_at: "2026-01-01T00:00:00Z" },
        { id: "shop-due", scheduled_delete_at: "2026-01-01T00:00:00Z" },
      ],
      {},
      deleted,
      SECRET,
      {
        dueRetries: [{ user_id: "orphan-1", org_id: "shop-old", attempts: 2 }],
        clearedQueue: cleared,
        recordedFailures: failures,
      },
    ),
    purgeOrgAtomic: async () => {
      rpcCalls += 1;
      return { data: { status: "purged" }, error: null };
    },
  };

  const res = await handlePurgeDeletedShops(makeReq({ body: {}, useBearer: true }), deps);
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.dryRun, true);
  assertEquals(body.processed, 1);
  assertEquals(body.pendingAuthUserRetries, 1);
  assertEquals(body.results[0].orgId, "shop-due");
  assertEquals(body.results[0].action, "would_purge");
  assertEquals(rpcCalls, 0);
  assertEquals(deleted.length, 0);
  assertEquals(cleared.length, 0);
  assertEquals(failures.length, 0);
});

Deno.test("purge-deleted-shops deletes auth users ONLY when atomic RPC returns purged and clears queue", async () => {
  const deleted: string[] = [];
  const cleared: string[] = [];
  const deps = makeDeps(
    [
      { id: "ADMIN", scheduled_delete_at: "2026-01-01T00:00:00Z" },
      { id: "shop-children", scheduled_delete_at: "2026-01-01T00:00:00Z" },
      { id: "shop-r2", scheduled_delete_at: "2026-01-01T00:00:00Z" },
      { id: "shop-cancelled", scheduled_delete_at: "2026-01-01T00:00:00Z" },
      { id: "shop-not-due", scheduled_delete_at: "2027-01-01T00:00:00Z" },
      { id: "shop-rpc-fail", scheduled_delete_at: "2026-01-01T00:00:00Z" },
      { id: "shop-ok", scheduled_delete_at: "2026-01-01T00:00:00Z" },
    ],
    {
      "shop-children": {
        data: { status: "skipped_child_orgs_remaining", child_count: 2 },
        error: null,
      },
      "shop-r2": {
        data: { status: "skipped_r2_objects_remaining", media_count: 1, doc_count: 0, id_scan_count: 0 },
        error: null,
      },
      "shop-cancelled": { data: { status: "not_pending_delete", org_status: "suspended" }, error: null },
      "shop-not-due": { data: { status: "not_due" }, error: null },
      "shop-rpc-fail": { data: null, error: new Error("tx_rolled_back") },
      "shop-ok": {
        data: { status: "purged", portfolio_rows_removed: 3, auth_user_ids: ["u1", "u2"] },
        error: null,
      },
    },
    deleted,
    SECRET,
    { clearedQueue: cleared },
  );

  const res = await handlePurgeDeletedShops(makeReq({ body: { dryRun: false } }), deps);
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.processed, 6);
  assertEquals(body.retriedAuthUsers, 0);
  assertEquals(deleted, ["u1", "u2"]);
  assertEquals(cleared, ["u1", "u2"]);

  const byOrg = new Map<string, Record<string, unknown>>(
    body.results.map((r: Record<string, unknown>) => [String(r.orgId), r]),
  );
  assertEquals(byOrg.get("shop-children")?.action, "skipped_child_orgs_remaining");
  assertEquals(byOrg.get("shop-children")?.childCount, 2);
  assertEquals(byOrg.get("shop-r2")?.action, "skipped_r2_objects_remaining");
  assertEquals(byOrg.get("shop-cancelled")?.action, "skipped_not_pending_delete");
  assertEquals(byOrg.get("shop-not-due")?.action, "skipped_not_due");
  assertEquals(byOrg.get("shop-rpc-fail")?.action, "failed_org_purge");
  assertEquals(byOrg.get("shop-ok")?.action, "purged");
  assertEquals(byOrg.get("shop-ok")?.deletedAuthUsers, 2);
  assertEquals(byOrg.get("shop-ok")?.portfolioRowsRemoved, 3);
});

Deno.test("purge-deleted-shops records retry backoff on Auth failure and drains durable retries cleanly", async () => {
  const deleted: string[] = [];
  const cleared: string[] = [];
  const failures: RecordedFailure[] = [];
  const deps = makeDeps(
    [{ id: "shop-fresh", scheduled_delete_at: "2026-01-01T00:00:00Z" }],
    {
      "shop-fresh": {
        data: { status: "purged", portfolio_rows_removed: 0, auth_user_ids: ["u-fail", "u-ok"] },
        error: null,
      },
    },
    deleted,
    SECRET,
    {
      deleteErrorByUser: {
        "u-fail": { status: 503, message: "secret-email@example.com unavailable" },
        "retry-404": { status: 404, code: "user_not_found", message: "User not found" },
        "retry-fail": { status: 500, message: "internal timeout" },
      },
      dueRetries: [
        { user_id: "u-fail", org_id: "shop-fresh", attempts: 0 }, // skipped: already attempted this run
        { user_id: "retry-ok", org_id: "shop-old", attempts: 1 },
        { user_id: "retry-404", org_id: "shop-old", attempts: 2 },
        { user_id: "retry-fail", org_id: "shop-old", attempts: 2 },
      ],
      clearedQueue: cleared,
      recordedFailures: failures,
    },
  );

  const res = await handlePurgeDeletedShops(makeReq({ body: { dryRun: false } }), deps);
  assertEquals(res.status, 200);
  const body = await res.json();

  assertEquals(body.results[0].deletedAuthUsers, 1);
  assertEquals(body.results[0].failedAuthUsers, 1);
  assertEquals(body.retriedAuthUsers, 3);
  assertEquals(body.retrySucceeded, 2);
  assertEquals(body.retryFailed, 1);
  assertEquals(deleted, ["u-ok", "retry-ok"]);
  assertEquals(cleared, ["u-ok", "retry-ok", "retry-404"]);

  assertEquals(failures.length, 2);
  // First failure: attempt 1 -> +5m backoff, sanitized error (no email/PII leaked)
  assertEquals(failures[0], {
    userId: "u-fail",
    orgId: "shop-fresh",
    attempts: 1,
    lastError: "auth_delete_status_503",
    nextAttemptAtIso: "2026-12-28T00:05:00.000Z",
  });
  // Continued retry failure: attempt 3 -> +20m backoff
  assertEquals(failures[1], {
    userId: "retry-fail",
    orgId: "shop-old",
    attempts: 3,
    lastError: "auth_delete_status_500",
    nextAttemptAtIso: "2026-12-28T00:20:00.000Z",
  });
});

Deno.test("purge-deleted-shops retry helper edge cases", () => {
  assertEquals(computeAuthRetryBackoffMs(1), 5 * 60 * 1000);
  assertEquals(computeAuthRetryBackoffMs(2), 10 * 60 * 1000);
  assertEquals(computeAuthRetryBackoffMs(3), 20 * 60 * 1000);
  assertEquals(computeAuthRetryBackoffMs(50), 24 * 60 * 60 * 1000);

  assertEquals(isAuthUserNotFoundError({ status: 404 }), true);
  assertEquals(isAuthUserNotFoundError({ code: "user_not_found" }), true);
  assertEquals(isAuthUserNotFoundError({ message: "Auth user not found" }), true);
  assertEquals(isAuthUserNotFoundError({ status: 500 }), false);

  assertEquals(sanitizeAuthDeleteError({ status: 502 }), "auth_delete_status_502");
  assertEquals(sanitizeAuthDeleteError({ code: "Rate Limit!" }), "auth_delete_rate_limit_");
  assertEquals(sanitizeAuthDeleteError(new Error("alice@shop.com failed")), "auth_delete_failed");
});

Deno.test("purge-deleted-shops duplicate invocation is safe", async () => {
  const deleted: string[] = [];
  const deps = makeDeps(
    [{ id: "shop-gone", scheduled_delete_at: "2026-01-01T00:00:00Z" }],
    { "shop-gone": { data: { status: "not_found" }, error: null } },
    deleted,
  );

  const res = await handlePurgeDeletedShops(makeReq({ body: { dryRun: false } }), deps);
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.results[0].action, "skipped_not_found");
  assertEquals(deleted.length, 0);
});
