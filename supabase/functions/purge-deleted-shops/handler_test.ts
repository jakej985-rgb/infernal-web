import { assertEquals } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import { handlePurgeDeletedShops } from "./handler.ts";
import type { PurgeDeps, PurgeDueOrg, PurgeRpcResponse } from "./handler.ts";

const SECRET = "test-internal-secret-with-plenty-of-entropy-0123456789";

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

function makeDeps(
  dueOrgs: PurgeDueOrg[],
  rpcMap: Record<string, { data: PurgeRpcResponse | null; error: unknown }>,
  deletedUsers: string[],
  envSecret: string | null = SECRET,
): PurgeDeps {
  return {
    getEnv: (name) => (name === "INTERNAL_WEBHOOK_SECRET" ? (envSecret ?? undefined) : undefined),
    nowIso: () => "2026-12-28T00:00:00.000Z",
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
      deletedUsers.push(uid);
      return { error: null };
    },
    logError: () => {},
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

Deno.test("purge-deleted-shops defaults to dryRun=true and skips ADMIN org", async () => {
  const deleted: string[] = [];
  let rpcCalls = 0;
  const deps: PurgeDeps = {
    ...makeDeps(
      [
        { id: "ADMIN", scheduled_delete_at: "2026-01-01T00:00:00Z" },
        { id: "shop-due", scheduled_delete_at: "2026-01-01T00:00:00Z" },
      ],
      {},
      deleted,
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
  assertEquals(body.results[0].orgId, "shop-due");
  assertEquals(body.results[0].action, "would_purge");
  assertEquals(rpcCalls, 0);
  assertEquals(deleted.length, 0);
});

Deno.test("purge-deleted-shops deletes auth users ONLY when atomic RPC returns purged", async () => {
  const deleted: string[] = [];
  const deps = makeDeps(
    [
      { id: "ADMIN", scheduled_delete_at: "2026-01-01T00:00:00Z" },
      { id: "shop-r2", scheduled_delete_at: "2026-01-01T00:00:00Z" },
      { id: "shop-cancelled", scheduled_delete_at: "2026-01-01T00:00:00Z" },
      { id: "shop-not-due", scheduled_delete_at: "2027-01-01T00:00:00Z" },
      { id: "shop-rpc-fail", scheduled_delete_at: "2026-01-01T00:00:00Z" },
      { id: "shop-ok", scheduled_delete_at: "2026-01-01T00:00:00Z" },
    ],
    {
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
  );

  const res = await handlePurgeDeletedShops(makeReq({ body: { dryRun: false } }), deps);
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.processed, 5);
  assertEquals(deleted, ["u1", "u2"]);

  const byOrg = new Map<string, Record<string, unknown>>(
    body.results.map((r: Record<string, unknown>) => [String(r.orgId), r]),
  );
  assertEquals(byOrg.get("shop-r2")?.action, "skipped_r2_objects_remaining");
  assertEquals(byOrg.get("shop-cancelled")?.action, "skipped_not_pending_delete");
  assertEquals(byOrg.get("shop-not-due")?.action, "skipped_not_due");
  assertEquals(byOrg.get("shop-rpc-fail")?.action, "failed_org_purge");
  assertEquals(byOrg.get("shop-ok")?.action, "purged");
  assertEquals(byOrg.get("shop-ok")?.deletedAuthUsers, 2);
  assertEquals(byOrg.get("shop-ok")?.portfolioRowsRemoved, 3);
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
