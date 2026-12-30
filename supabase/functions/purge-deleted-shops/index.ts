// Edge Function: purge-deleted-shops
// Scheduled purge runner for shops past their 30-day scheduled_delete_at window (Issue #147).
// Protected by INTERNAL_WEBHOOK_SECRET (constant-time check).
// Uses atomic service_role-only RPC `purge_due_organization(p_org_id)` and drains
// durable retries from `pending_auth_user_deletions` (Migration 56).

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { safeJsonResponse } from "../shared/integration_security.ts";
import { handlePurgeDeletedShops } from "./handler.ts";
import type { PendingAuthDeletion, PurgeRpcResponse } from "./handler.ts";

serve(async (req: Request) => {
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!supabaseUrl || !supabaseServiceKey) {
    return safeJsonResponse(503, { error: "Service configuration incomplete." });
  }

  const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);

  return await handlePurgeDeletedShops(req, {
    getEnv: (name) => Deno.env.get(name),
    nowIso: () => new Date().toISOString(),
    listDueOrgs: async (nowIso) => {
      const { data, error } = await supabaseAdmin
        .from("organizations")
        .select("id, name, scheduled_delete_at")
        .eq("status", "pending_delete")
        .lte("scheduled_delete_at", nowIso);
      return { data, error };
    },
    countOrgData: async (orgId) => {
      const [mediaRes, docsRes, scansRes, portfolioRes, usersRes] = await Promise.all([
        supabaseAdmin.from("media_objects").select("id", { count: "exact", head: true }).eq("organization_id", orgId),
        supabaseAdmin.from("client_documents").select("id", { count: "exact", head: true }).eq("organization_id", orgId),
        supabaseAdmin.from("client_id_scans").select("id", { count: "exact", head: true }).eq("organization_id", orgId),
        supabaseAdmin.from("portfolio_items").select("id", { count: "exact", head: true }).eq("organization_id", orgId),
        supabaseAdmin.from("users").select("id", { count: "exact", head: true }).eq("org_id", orgId),
      ]);
      return {
        mediaCount: mediaRes.count ?? 0,
        docCount: docsRes.count ?? 0,
        idScanCount: scansRes.count ?? 0,
        portfolioCount: portfolioRes.count ?? 0,
        userCount: usersRes.count ?? 0,
      };
    },
    purgeOrgAtomic: async (orgId) => {
      const { data, error } = await supabaseAdmin.rpc("purge_due_organization", {
        p_org_id: orgId,
      });
      return { data: (data as PurgeRpcResponse | null) ?? null, error };
    },
    deleteAuthUser: async (userId) => {
      const { error } = await supabaseAdmin.auth.admin.deleteUser(userId);
      return { error };
    },
    countPendingAuthDeletions: async (nowIso) => {
      const { count, error } = await supabaseAdmin
        .from("pending_auth_user_deletions")
        .select("user_id", { count: "exact", head: true })
        .lte("next_attempt_at", nowIso);
      return { count: count ?? 0, error };
    },
    listDueAuthUserDeletions: async (nowIso, limit) => {
      const { data, error } = await supabaseAdmin
        .from("pending_auth_user_deletions")
        .select("user_id, org_id, attempts, next_attempt_at")
        .lte("next_attempt_at", nowIso)
        .order("next_attempt_at", { ascending: true })
        .order("created_at", { ascending: true })
        .limit(limit);
      return { data: (data as PendingAuthDeletion[] | null) ?? null, error };
    },
    markAuthUserDeleted: async (userId) => {
      const { error } = await supabaseAdmin
        .from("pending_auth_user_deletions")
        .delete()
        .eq("user_id", userId);
      return { error };
    },
    recordAuthUserDeleteFailure: async (userId, orgId, attempts, lastError, nextAttemptAtIso) => {
      const { error } = await supabaseAdmin
        .from("pending_auth_user_deletions")
        .upsert(
          {
            user_id: userId,
            org_id: orgId,
            attempts,
            last_error: lastError,
            next_attempt_at: nextAttemptAtIso,
            updated_at: new Date().toISOString(),
          },
          { onConflict: "user_id" },
        );
      return { error };
    },
    logError: (msg) => console.error(msg),
  });
});
