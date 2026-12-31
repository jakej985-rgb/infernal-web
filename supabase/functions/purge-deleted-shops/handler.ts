// Handler for purge-deleted-shops (Issue #147 / F-003 atomic purge + durable auth retry queue).
// Protected by INTERNAL_WEBHOOK_SECRET (constant-time check).
// Defaults to dryRun = true unless { "dryRun": false } is explicitly supplied.
// Delegates all DB deletions to the atomic `purge_due_organization(p_org_id)` RPC
// (which atomically enqueues non-su auth user IDs in `pending_auth_user_deletions`)
// and deletes auth users only after a successful DB purge commit, retrying any due
// queued deletions on subsequent runs with exponential backoff.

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
  child_count?: number;
  media_count?: number;
  doc_count?: number;
  id_scan_count?: number;
  portfolio_rows_removed?: number;
  auth_user_ids?: string[];
}

export interface PendingAuthDeletion {
  user_id: string;
  org_id: string;
  attempts: number;
  next_attempt_at?: string | null;
}

export interface PurgeDeps {
  getEnv: (name: string) => string | undefined;
  nowIso: () => string;
  listDueOrgs: (nowIso: string) => Promise<{ data: PurgeDueOrg[] | null; error: unknown }>;
  countOrgData: (orgId: string) => Promise<PurgeOrgCounts>;
  purgeOrgAtomic: (orgId: string) => Promise<{ data: PurgeRpcResponse | null; error: unknown }>;
  deleteAuthUser: (userId: string) => Promise<{ error: unknown }>;
  countPendingAuthDeletions: (nowIso: string) => Promise<{ count: number; error: unknown }>;
  listDueAuthUserDeletions: (
    nowIso: string,
    limit: number,
  ) => Promise<{ data: PendingAuthDeletion[] | null; error: unknown }>;
  markAuthUserDeleted: (userId: string) => Promise<{ error: unknown }>;
  recordAuthUserDeleteFailure: (
    userId: string,
    orgId: string,
    attempts: number,
    lastError: string,
    nextAttemptAtIso: string,
  ) => Promise<{ error: unknown }>;
  logError?: (msg: string) => void;
}

const RETRY_BATCH_LIMIT = 50;
const BASE_BACKOFF_MS = 5 * 60 * 1000;
const MAX_BACKOFF_MS = 24 * 60 * 60 * 1000;

export function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length || a.length === 0) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

export function computeAuthRetryBackoffMs(attempts: number): number {
  const safeAttempts = Math.max(1, Math.trunc(attempts));
  return Math.min(MAX_BACKOFF_MS, BASE_BACKOFF_MS * (2 ** Math.min(safeAttempts - 1, 10)));
}

export function isAuthUserNotFoundError(err: unknown): boolean {
  if (!err || typeof err !== "object") return false;
  const record = err as { status?: unknown; code?: unknown; message?: unknown };
  if (record.status === 404) return true;
  if (typeof record.code === "string" && record.code.toLowerCase() === "user_not_found") {
    return true;
  }
  if (typeof record.message === "string" && /user\s+not\s+found/i.test(record.message)) {
    return true;
  }
  return false;
}

export function sanitizeAuthDeleteError(err: unknown): string {
  if (err && typeof err === "object") {
    const record = err as { status?: unknown; code?: unknown };
    if (typeof record.status === "number" && Number.isFinite(record.status)) {
      return `auth_delete_status_${Math.trunc(record.status)}`;
    }
    if (typeof record.code === "string") {
      const cleaned = record.code.trim().toLowerCase().replace(/[^a-z0-9_:-]/g, "_").slice(0, 64);
      if (cleaned) return `auth_delete_${cleaned}`;
    }
  }
  return "auth_delete_failed";
}

function nextAttemptIsoFrom(nowIso: string, attempts: number): string {
  const baseMs = Date.parse(nowIso);
  const effectiveNow = Number.isFinite(baseMs) ? baseMs : Date.now();
  return new Date(effectiveNow + computeAuthRetryBackoffMs(attempts)).toISOString();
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
  const attemptedUserIds = new Set<string>();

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

    if (rpcRes.status === "skipped_child_orgs_remaining") {
      results.push({
        orgId,
        action: "skipped_child_orgs_remaining",
        childCount: rpcRes.child_count ?? 0,
      });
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
    // The RPC already persisted these IDs in `pending_auth_user_deletions`.
    const authUserIds = Array.isArray(rpcRes.auth_user_ids)
      ? rpcRes.auth_user_ids.filter((id): id is string => typeof id === "string" && id.trim().length > 0)
      : [];
    let deletedAuthUsers = 0;
    let failedAuthUsers = 0;
    for (const userId of authUserIds) {
      attemptedUserIds.add(userId);
      const { error: delUserErr } = await deps.deleteAuthUser(userId);
      if (!delUserErr || isAuthUserNotFoundError(delUserErr)) {
        deletedAuthUsers += 1;
        const { error: ackErr } = await deps.markAuthUserDeleted(userId);
        if (ackErr) {
          deps.logError?.(`purge-deleted-shops: failed to clear deletion queue for org=${orgId}`);
        }
      } else {
        failedAuthUsers += 1;
        const errCode = sanitizeAuthDeleteError(delUserErr);
        const { error: qErr } = await deps.recordAuthUserDeleteFailure(
          userId,
          orgId,
          1,
          errCode,
          nextAttemptIsoFrom(nowIso, 1),
        );
        if (qErr) {
          deps.logError?.(`purge-deleted-shops: failed to record retry backoff for org=${orgId}`);
        }
        deps.logError?.(`purge-deleted-shops: failed to delete auth user for org=${orgId} (${errCode})`);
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

  if (dryRun) {
    const { count, error: pendingErr } = await deps.countPendingAuthDeletions(nowIso);
    if (pendingErr) {
      deps.logError?.("purge-deleted-shops: failed to count pending auth deletions");
    }
    return safeJsonResponse(200, {
      status: "ok",
      dryRun: true,
      processed: results.length,
      pendingAuthUserRetries: pendingErr ? 0 : count,
      results,
    });
  }

  let retriedAuthUsers = 0;
  let retrySucceeded = 0;
  let retryFailed = 0;
  const { data: dueRetries, error: retryListErr } = await deps.listDueAuthUserDeletions(
    nowIso,
    RETRY_BATCH_LIMIT,
  );
  if (retryListErr) {
    deps.logError?.("purge-deleted-shops: failed to query pending auth deletion retries");
  } else {
    for (const item of dueRetries ?? []) {
      const userId = String(item.user_id ?? "").trim();
      const orgId = String(item.org_id ?? "").trim();
      if (!userId || attemptedUserIds.has(userId)) continue;
      attemptedUserIds.add(userId);
      retriedAuthUsers += 1;

      const { error: delUserErr } = await deps.deleteAuthUser(userId);
      if (!delUserErr || isAuthUserNotFoundError(delUserErr)) {
        retrySucceeded += 1;
        const { error: ackErr } = await deps.markAuthUserDeleted(userId);
        if (ackErr) {
          deps.logError?.(`purge-deleted-shops: failed to clear retried deletion queue for org=${orgId}`);
        }
      } else {
        retryFailed += 1;
        const nextAttempts = Math.max(0, Math.trunc(Number(item.attempts) || 0)) + 1;
        const errCode = sanitizeAuthDeleteError(delUserErr);
        const { error: qErr } = await deps.recordAuthUserDeleteFailure(
          userId,
          orgId,
          nextAttempts,
          errCode,
          nextAttemptIsoFrom(nowIso, nextAttempts),
        );
        if (qErr) {
          deps.logError?.(`purge-deleted-shops: failed to update retry backoff for org=${orgId}`);
        }
        deps.logError?.(
          `purge-deleted-shops: auth deletion retry failed for org=${orgId} attempt=${nextAttempts} (${errCode})`,
        );
      }
    }
  }

  return safeJsonResponse(200, {
    status: "ok",
    dryRun: false,
    processed: results.length,
    retriedAuthUsers,
    retrySucceeded,
    retryFailed,
    results,
  });
}
