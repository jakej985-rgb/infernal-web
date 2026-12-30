// Edge Function: portfolio-storage
// Manages multiple external-only shop portfolio providers simultaneously
// (BYO S3/R2, Google Drive, Microsoft OneDrive) plus external storage tracking.
// ZERO portfolio bytes ever touch platform Cloudflare R2.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { fetchOrganizationStatus, isUuid } from "../shared/integration_security.ts";
import { handlePortfolioStorage } from "./handler.ts";
import type { ClientNameRow, SecretRowMeta, SecretRowWithConfig } from "./handler.ts";

const SECRET_COLS =
  "id, provider_type, account_label, folder_id, is_default, " +
  "last_quota_total_bytes, last_quota_used_bytes, last_quota_remaining_bytes, " +
  "last_quota_checked_at, updated_at, created_at";

const ITEM_COLS =
  "id, organization_id, uploaded_by, provider_connection_id, provider_type, " +
  "client_id, asset_type, original_filename, content_type, file_size_bytes, title, created_at";

serve(async (req: Request) => {
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const supabaseAdmin = supabaseUrl && supabaseServiceKey
    ? createClient(supabaseUrl, supabaseServiceKey)
    : null;

  return await handlePortfolioStorage(req, {
    getEnv: (name) => Deno.env.get(name),
    nowIso: () => new Date().toISOString(),
    randomUuid: () => crypto.randomUUID(),
    getAuthUser: async (authHeader) => {
      const supabaseClient = createClient(supabaseUrl, supabaseAnonKey, {
        global: { headers: { Authorization: authHeader } },
      });
      const { data: { user }, error } = await supabaseClient.auth.getUser();
      return { user, error };
    },
    getCallerProfile: async (userId) => {
      const { data, error } = await supabaseAdmin!
        .from("users")
        .select("org_id, role, is_deleted")
        .eq("id", userId)
        .maybeSingle();
      return { data, error };
    },
    getOrgStatus: (orgId) => fetchOrganizationStatus(supabaseAdmin!, orgId),
    listProviderMeta: async (orgId) => {
      const { data, error } = await supabaseAdmin!
        .from("portfolio_provider_secrets")
        .select(SECRET_COLS)
        .eq("organization_id", orgId)
        .order("is_default", { ascending: false })
        .order("created_at", { ascending: true });
      return { data: (data as unknown as SecretRowMeta[] | null) ?? null, error };
    },
    listItemStats: async (orgId) => {
      const { data, error } = await supabaseAdmin!
        .from("portfolio_items")
        .select("provider_connection_id, provider_type, file_size_bytes")
        .eq("organization_id", orgId);
      return {
        data: (data as Array<{
          provider_connection_id?: string | null;
          provider_type?: string | null;
          file_size_bytes?: number | null;
        }> | null) ?? null,
        error,
      };
    },
    updateQuota: async (connectionId, orgId, quota, checkedAtIso) => {
      await supabaseAdmin!
        .from("portfolio_provider_secrets")
        .update({
          last_quota_total_bytes: quota.totalBytes,
          last_quota_used_bytes: quota.usedBytes,
          last_quota_remaining_bytes: quota.remainingBytes,
          last_quota_checked_at: checkedAtIso,
        })
        .eq("id", connectionId)
        .eq("organization_id", orgId);
    },
    findProviderSecret: async (orgId, opts) => {
      let query = supabaseAdmin!
        .from("portfolio_provider_secrets")
        .select("id, provider_type, account_label, folder_id, is_default, encrypted_config")
        .eq("organization_id", orgId);
      if (opts.connectionId && isUuid(opts.connectionId)) {
        query = query.eq("id", opts.connectionId.trim().toLowerCase());
      } else if (opts.providerType) {
        query = query.eq("provider_type", opts.providerType).order("is_default", { ascending: false });
      } else {
        query = query.order("is_default", { ascending: false }).order("created_at", { ascending: true });
      }
      const { data, error } = await query.limit(1);
      return { data: (data?.[0] as unknown as SecretRowWithConfig | undefined) ?? null, error };
    },
    listProviderSecrets: async (orgId, connectionId) => {
      let query = supabaseAdmin!
        .from("portfolio_provider_secrets")
        .select("id, provider_type, encrypted_config")
        .eq("organization_id", orgId);
      if (connectionId) query = query.eq("id", connectionId);
      const { data, error } = await query;
      return { data: (data as unknown as SecretRowWithConfig[] | null) ?? null, error };
    },
    updateProviderFolderConfig: async (connectionId, orgId, folderId, encryptedConfig, updatedAtIso) => {
      await supabaseAdmin!
        .from("portfolio_provider_secrets")
        .update({
          folder_id: folderId,
          encrypted_config: encryptedConfig,
          updated_at: updatedAtIso,
        })
        .eq("id", connectionId)
        .eq("organization_id", orgId);
    },
    saveS3Provider: async (params) => {
      const { data, error } = await supabaseAdmin!.rpc("set_shop_portfolio_provider", params);
      return { data: (data as { status?: string } | null) ?? null, error };
    },
    setDefaultProvider: async (params) => {
      const { data, error } = await supabaseAdmin!.rpc("set_default_portfolio_provider", params);
      return { data: (data as { status?: string } | null) ?? null, error };
    },
    disconnectProvider: async (params) => {
      const { data, error } = await supabaseAdmin!.rpc("disconnect_shop_portfolio_provider", params);
      return { data: (data as { status?: string } | null) ?? null, error };
    },
    listPortfolioItems: async (params) => {
      let query = supabaseAdmin!
        .from("portfolio_items")
        .select(ITEM_COLS)
        .eq("organization_id", params.orgId)
        .order("created_at", { ascending: false })
        .range(params.offset, params.offset + params.limit - 1);
      if (params.connectionId) query = query.eq("provider_connection_id", params.connectionId);
      if (params.clientId) query = query.eq("client_id", params.clientId);
      if (params.assetType) query = query.eq("asset_type", params.assetType);
      const { data, error } = await query;
      return { data: (data as unknown as Array<Record<string, unknown>> | null) ?? null, error };
    },
    getClientsByIds: async (orgId, clientIds) => {
      const { data } = await supabaseAdmin!
        .from("clients")
        .select("id, first_name, middle_name, last_name")
        .eq("org_id", orgId)
        .in("id", clientIds);
      return { data: (data as ClientNameRow[] | null) ?? null };
    },
    getClientForUpload: async (orgId, clientId) => {
      const { data, error } = await supabaseAdmin!
        .from("clients")
        .select("id, first_name, middle_name, last_name, is_deleted")
        .eq("id", clientId)
        .eq("org_id", orgId)
        .maybeSingle();
      return { data: (data as ClientNameRow | null) ?? null, error };
    },
    insertPortfolioItem: async (row) => {
      const { data, error } = await supabaseAdmin!
        .from("portfolio_items")
        .insert(row)
        .select(ITEM_COLS)
        .single();
      return { data: (data as unknown as Record<string, unknown> | null) ?? null, error };
    },
    getPortfolioItemForRead: async (itemId, orgId) => {
      const { data, error } = await supabaseAdmin!
        .from("portfolio_items")
        .select("id, organization_id, provider_connection_id, provider_type, external_object_id, content_type")
        .eq("id", itemId)
        .eq("organization_id", orgId)
        .maybeSingle();
      return { data: (data as unknown as Record<string, unknown> | null) ?? null, error };
    },
    getPortfolioItemForDelete: async (itemId, orgId) => {
      const { data, error } = await supabaseAdmin!
        .from("portfolio_items")
        .select("id, organization_id, uploaded_by, provider_connection_id, provider_type, external_object_id")
        .eq("id", itemId)
        .eq("organization_id", orgId)
        .maybeSingle();
      return { data: (data as unknown as Record<string, unknown> | null) ?? null, error };
    },
    deletePortfolioItemRow: async (itemId, orgId) => {
      const { error } = await supabaseAdmin!
        .from("portfolio_items")
        .delete()
        .eq("id", itemId)
        .eq("organization_id", orgId);
      return { error };
    },
    logError: (msg) => console.error(msg),
  });
});
