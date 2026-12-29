// Handler for purge-deleted-shops (Issue #147 / F-003 atomic purge).
// Protected by INTERNAL_WEBHOOK_SECRET (constant-time check).
// Defaults to dryRun = true unless { "dryRun": false } is explicitly supplied.
// Delegates all DB deletions to the atomic `purge_due_organization(p_org_id)` RPC
// and only deletes returned non-su auth users after a successful DB purge commit.

import { safeJsonResponse, safeTextResponse } from "../shared/integration_security.ts";

export interface PurgeDueOrg {
  id: string;
  name?: string | null;
  scheduled_delete_at?: string | null;
}

export interface PurgeOrgCounts {
  mediaCount: number;
  docCount: number;
  idScanCount: number;
  portfolioCount: number;
  userCount: number;
}

export interface PurgeRpcResponse {
  status: string;
  org_id?: string;
  org_status?: string;
  scheduled_delete_at?: string | null;
  media_count?: number;
  doc_count?: number;
  id_scan_count?: number;
  portfolio_rows_removed?: number;
  auth_user_ids?: string[];
}

export interface PurgeDeps {
  getEnv: (name: string) => string | undefined;
  nowIso: () => string;
  listDueOrgs: (nowIso: string) => Promise<{ data: PurgeDueOrg[] | null; error: unknown }>;
  countOrgData: (orgId: string) => Promise<PurgeOrgCounts>;
  purgeOrgAtomic: (orgId: string) => Promise<{ data: PurgeRpcResponse | null; error: unknown }>;
  deleteAuthUser: (userId: string) => Promise<{ error: unknown }>;
  logError?: (msg: string) => void;
}

export function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length || a.length === 0) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

export async function handlePurgeDeletedShops(
  req: Request,
  deps: PurgeDeps,
): Promise<Response> {
  if (req.method !== "POST") {
    return safeTextResponse(405, "Method not allowed.");
  }

  const expectedSecret = (deps.getEnv("INTERNAL_WEBHOOK_SECRET") ?? "").trim();
  const providedSecret = (
    req.headers.get("x-internal-secret") ??
    (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "")
  ).trim();

  if (!expectedSecret || !constantTimeEqual(providedSecret, expectedSecret)) {
    return safeJsonResponse(401, { error: "Unauthorized." });
  }

  let dryRun = true;
  try {
    const parsed = await req.json();
    if (parsed && typeof parsed === "object" && (parsed as { dryRun?: unknown }).dryRun === false) {
      dryRun = false;
    }
  } catch {
    dryRun = true;
  }

  const nowIso = deps.nowIso();
  const { data: dueOrgs, error: dueErr } = await deps.listDueOrgs(nowIso);
  if (dueErr) {
    deps.logError?.("purge-deleted-shops: failed to query pending deletions");
    return safeJsonResponse(500, { error: "Failed to query pending deletions." });
  }

  const results: Array<Record<string, unknown>> = [];

  for (const org of dueOrgs ?? []) {
    const orgId = String(org.id ?? "").trim();
    if (!orgId || orgId.toUpperCase() === "ADMIN") continue;

    if (dryRun) {
      const counts = await deps.countOrgData(orgId);
      results.push({
        orgId,
        scheduledDeleteAt: org.scheduled_delete_at ?? null,
        action: "would_purge",
        mediaCount: counts.mediaCount,
        docCount: counts.docCount,
        idScanCount: counts.idScanCount,
        portfolioCount: counts.portfolioCount,
        userCount: counts.userCount,
      });
      continue;
    }

    const { data: rpcRes, error: rpcErr } = await deps.purgeOrgAtomic(orgId);
    if (rpcErr || !rpcRes || typeof rpcRes.status !== "string") {
      deps.logError?.(`purge-deleted-shops: atomic purge RPC failed for org=${orgId}`);
      results.push({ orgId, action: "failed_org_purge" });
      continue;
    }

    if (rpcRes.status === "skipped_r2_objects_remaining") {
      results.push({
        orgId,
        action: "skipped_r2_objects_remaining",
        mediaCount: rpcRes.media_count ?? 0,
        docCount: rpcRes.doc_count ?? 0,
        idScanCount: rpcRes.id_scan_count ?? 0,
      });
      continue;
    }

    if (rpcRes.status !== "purged") {
      results.push({ orgId, action: `skipped_${rpcRes.status}` });
      continue;
    }

    // Only delete auth users AFTER the atomic database purge has committed.
    const authUserIds = Array.isArray(rpcRes.auth_user_ids)
      ? rpcRes.auth_user_ids.filter((id): id is string => typeof id === "string" && id.trim().length > 0)
      : [];
    let deletedAuthUsers = 0;
    let failedAuthUsers = 0;
    for (const userId of authUserIds) {
      const { error: delUserErr } = await deps.deleteAuthUser(userId);
      if (delUserErr) {
        failedAuthUsers += 1;
        deps.logError?.(`purge-deleted-shops: failed to delete auth user for org=${orgId}`);
      } else {
        deletedAuthUsers += 1;
      }
    }

    results.push({
      orgId,
      action: "purged",
      deletedAuthUsers,
      failedAuthUsers,
      portfolioRowsRemoved: rpcRes.portfolio_rows_removed ?? 0,
    });
  }

  return safeJsonResponse(200, {
    status: "ok",
    dryRun,
    processed: results.length,
    results,
  });
}
