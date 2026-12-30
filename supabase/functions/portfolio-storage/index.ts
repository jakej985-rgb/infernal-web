// Edge Function: portfolio-storage
// Manages multiple external-only shop portfolio providers simultaneously
// (BYO S3/R2, Google Drive, Microsoft OneDrive) plus external storage tracking.
// ZERO portfolio bytes ever touch platform Cloudflare R2.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  buildIntegrationCorsHeaders,
  decryptSecretGcm,
  encryptSecretGcm,
  fetchOrganizationStatus,
  isAuthorizedShopCaller,
  isOriginAllowed,
  isSafeOrgId,
  isUuid,
  parseAllowedOrigins,
  safeJsonResponse,
  safeTextResponse,
  SECURITY_RESPONSE_HEADERS,
} from "../shared/integration_security.ts";
import { GoogleDrivePortfolioAdapter } from "../shared/portfolio/google_drive_adapter.ts";
import { OneDrivePortfolioAdapter } from "../shared/portfolio/onedrive_adapter.ts";
import { S3PortfolioAdapter } from "../shared/portfolio/s3_adapter.ts";
import {
  decodeBase64Image,
  encodeBase64,
  normalizePortfolioAssetType,
  sanitizePortfolioFilename,
  validateExternalS3Endpoint,
  validateS3BucketName,
  validateS3Prefix,
  validateS3Region,
} from "../shared/portfolio/security.ts";
import { PortfolioAdapterError } from "../shared/portfolio/types.ts";
import type {
  ExternalPortfolioConfig,
  ExternalPortfolioProvider,
  OAuthClientCredentials,
  PortfolioQuota,
} from "../shared/portfolio/types.ts";

const KEY_LABEL = "PORTFOLIO_ENCRYPTION_KEY";
const SECRET_COLS =
  "id, provider_type, account_label, folder_id, is_default, " +
  "last_quota_total_bytes, last_quota_used_bytes, last_quota_remaining_bytes, " +
  "last_quota_checked_at, updated_at, created_at";

type SecretRowMeta = {
  id: string;
  provider_type: string;
  account_label: string | null;
  folder_id: string | null;
  is_default: boolean;
  last_quota_total_bytes: number | null;
  last_quota_used_bytes: number | null;
  last_quota_remaining_bytes: number | null;
  last_quota_checked_at: string | null;
  updated_at: string | null;
  created_at: string | null;
};

function oauthCreds(prefix: "GOOGLE_DRIVE" | "ONEDRIVE"): OAuthClientCredentials | null {
  const clientId = (Deno.env.get(`${prefix}_CLIENT_ID`) ?? "").trim();
  const clientSecret = (Deno.env.get(`${prefix}_CLIENT_SECRET`) ?? "").trim();
  if (!clientId || !clientSecret) return null;
  return { clientId, clientSecret };
}

function buildAdapter(config: ExternalPortfolioConfig): ExternalPortfolioProvider {
  if (config.kind === "s3_compatible") return new S3PortfolioAdapter(config);
  if (config.kind === "google_drive") {
    const creds = oauthCreds("GOOGLE_DRIVE");
    if (!creds) {
      throw new PortfolioAdapterError(
        "Google Drive OAuth is not configured on the server.",
        503,
        "oauth_not_configured",
      );
    }
    return new GoogleDrivePortfolioAdapter(config, creds);
  }
  const creds = oauthCreds("ONEDRIVE");
  if (!creds) {
    throw new PortfolioAdapterError(
      "Microsoft OneDrive OAuth is not configured on the server.",
      503,
      "oauth_not_configured",
    );
  }
  return new OneDrivePortfolioAdapter(config, creds);
}

function parseS3Body(body: Record<string, unknown>) {
  const endpoint = validateExternalS3Endpoint(body.endpoint);
  const region = validateS3Region(body.region);
  const bucket = validateS3BucketName(body.bucket);
  const prefix = validateS3Prefix(body.prefix);
  const accessKeyId = typeof body.accessKeyId === "string" ? body.accessKeyId.trim() : "";
  const secretAccessKey = typeof body.secretAccessKey === "string" ? body.secretAccessKey.trim() : "";
  if (!accessKeyId || accessKeyId.length > 256 || !secretAccessKey || secretAccessKey.length > 512) {
    throw new PortfolioAdapterError(
      "Access key ID and secret access key are required.",
      400,
      "invalid_credentials",
    );
  }
  return { endpoint, region, bucket, prefix, accessKeyId, secretAccessKey };
}

function optNum(val: unknown): number | null {
  if (val === null || val === undefined) return null;
  const n = Number(val);
  return Number.isFinite(n) && n >= 0 ? Math.trunc(n) : null;
}

serve(async (req: Request) => {
  const allowedOrigins = parseAllowedOrigins(Deno.env.get("ALLOWED_ORIGINS"));
  const corsHeaders = buildIntegrationCorsHeaders(req, allowedOrigins, "POST, OPTIONS");

  if (req.method === "OPTIONS") {
    if (!isOriginAllowed(req, allowedOrigins)) {
      return safeTextResponse(403, "Origin not allowed.");
    }
    return new Response("ok", { headers: { ...corsHeaders, ...SECURITY_RESPONSE_HEADERS } });
  }
  if (req.method !== "POST") {
    return safeTextResponse(405, "Method not allowed.", corsHeaders);
  }
  if (!isOriginAllowed(req, allowedOrigins)) {
    return safeJsonResponse(403, { error: "Origin not allowed." }, corsHeaders);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const encryptionKey = (Deno.env.get(KEY_LABEL) ?? "").trim();

  if (!supabaseUrl || !supabaseAnonKey || !supabaseServiceKey) {
    return safeJsonResponse(503, { error: "Service configuration incomplete." }, corsHeaders);
  }

  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return safeJsonResponse(401, { error: "Missing Authorization header." }, corsHeaders);
  }

  const supabaseClient = createClient(supabaseUrl, supabaseAnonKey, {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: { user }, error: userError } = await supabaseClient.auth.getUser();
  if (userError || !user) {
    return safeJsonResponse(401, { error: "Unauthorized." }, corsHeaders);
  }

  let body: Record<string, unknown>;
  try {
    const parsed = await req.json();
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return safeJsonResponse(400, { error: "Invalid request body." }, corsHeaders);
    }
    body = parsed as Record<string, unknown>;
  } catch {
    return safeJsonResponse(400, { error: "Invalid JSON body." }, corsHeaders);
  }

  const action = typeof body.action === "string" ? body.action.trim() : "";
  const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);

  const { data: callerProfile, error: profileError } = await supabaseAdmin
    .from("users")
    .select("org_id, role, is_deleted")
    .eq("id", user.id)
    .maybeSingle();

  if (profileError || !callerProfile || callerProfile.is_deleted === true) {
    return safeJsonResponse(403, { error: "Forbidden." }, corsHeaders);
  }
  const orgId = typeof callerProfile.org_id === "string" ? callerProfile.org_id.trim() : "";
  const role = typeof callerProfile.role === "string" ? callerProfile.role.trim().toLowerCase() : "";
  const orgStatus = await fetchOrganizationStatus(supabaseAdmin, orgId);
  const allowedShop = isAuthorizedShopCaller(
    callerProfile,
    orgId,
    ["admin", "artist", "member", "staff"],
    orgStatus,
  );
  if (!isSafeOrgId(orgId) || role === "su" || !allowedShop) {
    return safeJsonResponse(403, { error: "Active shop membership required for portfolio storage." }, corsHeaders);
  }
  const isAdmin = role === "admin";

  const availableOAuth = {
    googleDrive: oauthCreds("GOOGLE_DRIVE") !== null,
    onedrive: oauthCreds("ONEDRIVE") !== null,
  };

  async function buildStatusPayload() {
    const [{ data: rows, error: rowsErr }, { data: itemStats, error: statsErr }] = await Promise.all([
      supabaseAdmin
        .from("portfolio_provider_secrets")
        .select(SECRET_COLS)
        .eq("organization_id", orgId)
        .order("is_default", { ascending: false })
        .order("created_at", { ascending: true }),
      supabaseAdmin
        .from("portfolio_items")
        .select("provider_connection_id, provider_type, file_size_bytes")
        .eq("organization_id", orgId),
    ]);
    if (rowsErr || statsErr) {
      throw new PortfolioAdapterError("Failed to load portfolio status.", 500, "db_error");
    }
    const list = (rows ?? []) as unknown as SecretRowMeta[];
    const bytesByConn = new Map<string, number>();
    const countByConn = new Map<string, number>();
    const bytesByType = new Map<string, number>();
    const countByType = new Map<string, number>();
    let totalBytes = 0;
    let totalCount = 0;

    for (const item of itemStats ?? []) {
      const sz = optNum(item.file_size_bytes) ?? 0;
      totalBytes += sz;
      totalCount += 1;
      const cid = typeof item.provider_connection_id === "string" ? item.provider_connection_id : "";
      if (cid) {
        bytesByConn.set(cid, (bytesByConn.get(cid) ?? 0) + sz);
        countByConn.set(cid, (countByConn.get(cid) ?? 0) + 1);
      } else {
        const pt = String(item.provider_type ?? "");
        bytesByType.set(pt, (bytesByType.get(pt) ?? 0) + sz);
        countByType.set(pt, (countByType.get(pt) ?? 0) + 1);
      }
    }

    const countedLegacyTypes = new Set<string>();
    const providers = list.map((row) => {
      const legacyBytes = countedLegacyTypes.has(row.provider_type)
        ? 0
        : (bytesByType.get(row.provider_type) ?? 0);
      const legacyCount = countedLegacyTypes.has(row.provider_type)
        ? 0
        : (countByType.get(row.provider_type) ?? 0);
      countedLegacyTypes.add(row.provider_type);
      return {
        id: row.id,
        providerType: row.provider_type,
        accountLabel: row.account_label,
        folderId: row.folder_id,
        isDefault: row.is_default === true,
        portfolioBytesUsed: (bytesByConn.get(row.id) ?? 0) + legacyBytes,
        portfolioItemCount: (countByConn.get(row.id) ?? 0) + legacyCount,
        quotaTotalBytes: optNum(row.last_quota_total_bytes),
        quotaUsedBytes: optNum(row.last_quota_used_bytes),
        quotaRemainingBytes: optNum(row.last_quota_remaining_bytes),
        quotaCheckedAt: row.last_quota_checked_at,
        updatedAt: row.updated_at,
      };
    });

    const primary = providers.find((p) => p.isDefault) ?? providers[0] ?? null;
    return {
      status: "ok",
      connected: providers.length > 0,
      providerType: primary?.providerType ?? null,
      accountLabel: primary?.accountLabel ?? null,
      folderId: primary?.folderId ?? null,
      updatedAt: primary?.updatedAt ?? null,
      availableOAuth,
      providers,
      totals: {
        connectedCount: providers.length,
        portfolioBytesUsed: totalBytes,
        portfolioItemCount: totalCount,
      },
    };
  }

  async function saveQuota(connectionId: string, quota?: PortfolioQuota) {
    if (!quota) return;
    await supabaseAdmin
      .from("portfolio_provider_secrets")
      .update({
        last_quota_total_bytes: quota.totalBytes,
        last_quota_used_bytes: quota.usedBytes,
        last_quota_remaining_bytes: quota.remainingBytes,
        last_quota_checked_at: new Date().toISOString(),
      })
      .eq("id", connectionId)
      .eq("organization_id", orgId);
  }

  async function loadAdapter(opts: { connectionId?: string | null; providerType?: string | null } = {}) {
    if (encryptionKey.length < 16) {
      throw new PortfolioAdapterError(
        "Portfolio encryption key is not configured on the server.",
        503,
        "encryption_not_configured",
      );
    }
    let query = supabaseAdmin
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

    const { data: rows, error: secretErr } = await query.limit(1);
    if (secretErr) {
      throw new PortfolioAdapterError("Failed to read portfolio configuration.", 500, "db_error");
    }
    const secretRow = rows?.[0];
    if (!secretRow) {
      throw new PortfolioAdapterError(
        "Connect an external portfolio provider in Settings → Integrations first.",
        409,
        "external_provider_required",
      );
    }
    const decrypted = await decryptSecretGcm(
      String(secretRow.encrypted_config),
      encryptionKey,
      KEY_LABEL,
    );
    const config = JSON.parse(decrypted) as ExternalPortfolioConfig;
    return { secretRow, config, adapter: buildAdapter(config) };
  }

  try {
    switch (action) {
      case "status": {
        return safeJsonResponse(200, await buildStatusPayload(), corsHeaders);
      }

      case "test-s3": {
        if (!isAdmin) return safeJsonResponse(403, { error: "Shop admin permission required." }, corsHeaders);
        const cfg = parseS3Body(body);
        const probe = await new S3PortfolioAdapter({ kind: "s3_compatible", ...cfg }).testConnection();
        return safeJsonResponse(200, {
          status: "ok",
          accountLabel: probe.accountLabel,
          folderId: probe.folderId ?? null,
        }, corsHeaders);
      }

      case "connect-s3": {
        if (!isAdmin) return safeJsonResponse(403, { error: "Shop admin permission required." }, corsHeaders);
        if (encryptionKey.length < 16) {
          return safeJsonResponse(503, { error: "Portfolio encryption key is not configured." }, corsHeaders);
        }
        const cfg = parseS3Body(body);
        const probe = await new S3PortfolioAdapter({ kind: "s3_compatible", ...cfg }).testConnection();
        const encrypted = await encryptSecretGcm(
          JSON.stringify({ kind: "s3_compatible", ...cfg }),
          encryptionKey,
          KEY_LABEL,
        );
        const setDefault = typeof body.setDefault === "boolean" ? body.setDefault : false;
        const { data: rpcRes, error: rpcErr } = await supabaseAdmin.rpc(
          "set_shop_portfolio_provider",
          {
            p_org_id: orgId,
            p_provider_type: "s3_compatible",
            p_account_label: probe.accountLabel,
            p_folder_id: cfg.prefix || null,
            p_encrypted_config: encrypted,
            p_actor_id: user.id,
            p_configuration: {
              bucket: cfg.bucket,
              region: cfg.region,
              endpoint_host: new URL(cfg.endpoint).hostname,
              prefix: cfg.prefix,
            },
            p_set_default: setDefault,
          },
        );
        if (rpcErr || !rpcRes || (rpcRes as { status?: string }).status !== "ok") {
          return safeJsonResponse(500, { error: "Failed to save portfolio provider." }, corsHeaders);
        }
        return safeJsonResponse(200, await buildStatusPayload(), corsHeaders);
      }

      case "set-default": {
        if (!isAdmin) return safeJsonResponse(403, { error: "Shop admin permission required." }, corsHeaders);
        if (!isUuid(body.connectionId)) {
          return safeJsonResponse(400, { error: "Invalid provider connection ID." }, corsHeaders);
        }
        const { data: rpcRes, error: rpcErr } = await supabaseAdmin.rpc(
          "set_default_portfolio_provider",
          {
            p_org_id: orgId,
            p_connection_id: String(body.connectionId).trim().toLowerCase(),
            p_actor_id: user.id,
          },
        );
        if (rpcErr || !rpcRes || (rpcRes as { status?: string }).status !== "ok") {
          return safeJsonResponse(404, { error: "Portfolio provider connection not found." }, corsHeaders);
        }
        return safeJsonResponse(200, await buildStatusPayload(), corsHeaders);
      }

      case "test-connection": {
        if (!isAdmin) return safeJsonResponse(403, { error: "Shop admin permission required." }, corsHeaders);
        const connId = isUuid(body.connectionId) ? String(body.connectionId) : null;
        const { secretRow, adapter } = await loadAdapter({ connectionId: connId });
        const probe = await adapter.testConnection();
        await saveQuota(String(secretRow.id), probe.quota);
        return safeJsonResponse(200, {
          status: "ok",
          connectionId: secretRow.id,
          accountLabel: probe.accountLabel,
          folderId: probe.folderId ?? null,
          quota: probe.quota ?? null,
        }, corsHeaders);
      }

      case "refresh-quota": {
        if (encryptionKey.length < 16) {
          return safeJsonResponse(503, { error: "Portfolio encryption key is not configured." }, corsHeaders);
        }
        const targetId = isUuid(body.connectionId) ? String(body.connectionId).trim().toLowerCase() : null;
        let query = supabaseAdmin
          .from("portfolio_provider_secrets")
          .select("id, provider_type, encrypted_config")
          .eq("organization_id", orgId);
        if (targetId) query = query.eq("id", targetId);
        const { data: rows, error: rowsErr } = await query;
        if (rowsErr) return safeJsonResponse(500, { error: "Failed to load providers." }, corsHeaders);

        for (const row of rows ?? []) {
          try {
            const decrypted = await decryptSecretGcm(String(row.encrypted_config), encryptionKey, KEY_LABEL);
            const adapter = buildAdapter(JSON.parse(decrypted) as ExternalPortfolioConfig);
            const probe = await adapter.testConnection();
            await saveQuota(String(row.id), probe.quota);
          } catch {
            // Keep prior cached snapshot if one provider is temporarily unreachable.
          }
        }
        return safeJsonResponse(200, await buildStatusPayload(), corsHeaders);
      }

      case "disconnect": {
        if (!isAdmin) return safeJsonResponse(403, { error: "Shop admin permission required." }, corsHeaders);
        const connId = isUuid(body.connectionId) ? String(body.connectionId).trim().toLowerCase() : null;
        const { data: rpcRes, error: rpcErr } = await supabaseAdmin.rpc(
          "disconnect_shop_portfolio_provider",
          { p_org_id: orgId, p_actor_id: user.id, p_connection_id: connId },
        );
        if (rpcErr || !rpcRes || (rpcRes as { status?: string }).status !== "ok") {
          return safeJsonResponse(500, { error: "Failed to disconnect portfolio provider." }, corsHeaders);
        }
        return safeJsonResponse(200, await buildStatusPayload(), corsHeaders);
      }

      case "list": {
        const limit = Math.min(200, Math.max(1, Number(body.limit ?? 100) || 100));
        const offset = Math.max(0, Number(body.offset ?? 0) || 0);
        let query = supabaseAdmin
          .from("portfolio_items")
          .select(
            "id, organization_id, uploaded_by, provider_connection_id, provider_type, " +
            "client_id, asset_type, original_filename, content_type, file_size_bytes, title, created_at",
          )
          .eq("organization_id", orgId)
          .order("created_at", { ascending: false })
          .range(offset, offset + limit - 1);
        if (isUuid(body.connectionId)) {
          query = query.eq("provider_connection_id", String(body.connectionId).trim().toLowerCase());
        }
        if (isUuid(body.clientId)) {
          query = query.eq("client_id", String(body.clientId).trim().toLowerCase());
        }
        if (body.assetType !== undefined && body.assetType !== null && body.assetType !== "") {
          const parsedType = normalizePortfolioAssetType(body.assetType);
          if (!parsedType) {
            return safeJsonResponse(400, { error: "Invalid assetType; use 'portfolio' or 'stencil'." }, corsHeaders);
          }
          query = query.eq("asset_type", parsedType);
        }
        const { data: items, error } = await query;
        if (error) return safeJsonResponse(500, { error: "Failed to list portfolio items." }, corsHeaders);
        const rows = (items ?? []) as unknown as Array<Record<string, unknown>>;
        const clientIds = Array.from(
          new Set(
            rows
              .map((r) => (typeof r.client_id === "string" ? r.client_id : ""))
              .filter((id) => isUuid(id)),
          ),
        );
        const clientNames = new Map<string, string>();
        if (clientIds.length > 0) {
          const { data: clientRows } = await supabaseAdmin
            .from("clients")
            .select("id, first_name, middle_name, last_name")
            .eq("org_id", orgId)
            .in("id", clientIds);
          for (const c of (clientRows ?? []) as Array<Record<string, unknown>>) {
            const full = [c.first_name, c.middle_name, c.last_name]
              .map((p) => (typeof p === "string" ? p.trim() : ""))
              .filter(Boolean)
              .join(" ");
            if (typeof c.id === "string" && full) clientNames.set(c.id, full);
          }
        }
        return safeJsonResponse(200, {
          status: "ok",
          items: rows.map((row) => {
            const cid = typeof row.client_id === "string" ? row.client_id : null;
            return {
              id: row.id,
              organizationId: row.organization_id,
              uploadedBy: row.uploaded_by,
              providerConnectionId: row.provider_connection_id ?? null,
              providerType: row.provider_type,
              clientId: cid,
              clientName: cid ? (clientNames.get(cid) ?? null) : null,
              assetType: row.asset_type === "stencil" ? "stencil" : "portfolio",
              originalFilename: row.original_filename,
              contentType: row.content_type,
              fileSizeBytes: Number(row.file_size_bytes),
              title: row.title,
              createdAt: row.created_at,
            };
          }),
        }, corsHeaders);
      }

      case "upload": {
        const decoded = decodeBase64Image(body.dataBase64);
        const filename = sanitizePortfolioFilename(body.filename);
        const rawTitle = typeof body.title === "string" ? body.title.trim().slice(0, 200) : "";
        const assetType = normalizePortfolioAssetType(body.assetType);
        if (!assetType) {
          return safeJsonResponse(400, { error: "Invalid assetType; use 'portfolio' or 'stencil'." }, corsHeaders);
        }
        let clientId: string | null = null;
        let clientName: string | null = null;
        if (body.clientId !== undefined && body.clientId !== null && body.clientId !== "") {
          if (!isUuid(body.clientId)) {
            return safeJsonResponse(400, { error: "Invalid client ID." }, corsHeaders);
          }
          const targetClientId = String(body.clientId).trim().toLowerCase();
          const { data: clientRow, error: clientErr } = await supabaseAdmin
            .from("clients")
            .select("id, first_name, middle_name, last_name, is_deleted")
            .eq("id", targetClientId)
            .eq("org_id", orgId)
            .maybeSingle();
          if (clientErr || !clientRow || clientRow.is_deleted === true) {
            return safeJsonResponse(404, { error: "Client not found in this shop." }, corsHeaders);
          }
          clientId = targetClientId;
          clientName = [clientRow.first_name, clientRow.middle_name, clientRow.last_name]
            .map((p) => (typeof p === "string" ? p.trim() : ""))
            .filter(Boolean)
            .join(" ") || "Client";
        }
        const targetConnId = isUuid(body.connectionId) ? String(body.connectionId) : null;
        const { secretRow, config, adapter } = await loadAdapter({ connectionId: targetConnId });
        const itemId = crypto.randomUUID();
        const uploaded = await adapter.upload({
          id: itemId,
          orgId,
          filename,
          contentType: decoded.contentType,
          bytes: decoded.bytes,
          clientId,
          clientName,
          assetType,
          title: rawTitle || null,
          uploadDate: new Date().toISOString().slice(0, 10),
        });

        if (config.kind === "google_drive" && uploaded.folderId && uploaded.folderId !== secretRow.folder_id) {
          const nextEncrypted = await encryptSecretGcm(
            JSON.stringify({ ...config, folderId: uploaded.folderId }),
            encryptionKey,
            KEY_LABEL,
          );
          await supabaseAdmin
            .from("portfolio_provider_secrets")
            .update({
              folder_id: uploaded.folderId,
              encrypted_config: nextEncrypted,
              updated_at: new Date().toISOString(),
            })
            .eq("id", secretRow.id)
            .eq("organization_id", orgId);
        }

        const { data: inserted, error: insertErr } = await supabaseAdmin
          .from("portfolio_items")
          .insert({
            id: itemId,
            organization_id: orgId,
            uploaded_by: user.id,
            provider_connection_id: secretRow.id,
            provider_type: adapter.providerType,
            external_object_id: uploaded.externalObjectId,
            client_id: clientId,
            asset_type: assetType,
            original_filename: filename,
            content_type: decoded.contentType,
            file_size_bytes: decoded.bytes.length,
            title: rawTitle || null,
          })
          .select(
            "id, organization_id, uploaded_by, provider_connection_id, provider_type, " +
            "client_id, asset_type, original_filename, content_type, file_size_bytes, title, created_at",
          )
          .single();

        if (insertErr || !inserted) {
          await adapter.deleteObject(uploaded.externalObjectId).catch(() => {});
          return safeJsonResponse(500, { error: "Failed to record portfolio image." }, corsHeaders);
        }
        const row = inserted as unknown as Record<string, unknown>;
        return safeJsonResponse(201, {
          status: "ok",
          item: {
            id: row.id,
            organizationId: row.organization_id,
            uploadedBy: row.uploaded_by,
            providerConnectionId: row.provider_connection_id ?? null,
            providerType: row.provider_type,
            clientId: row.client_id ?? null,
            clientName,
            assetType: row.asset_type === "stencil" ? "stencil" : "portfolio",
            originalFilename: row.original_filename,
            contentType: row.content_type,
            fileSizeBytes: Number(row.file_size_bytes),
            title: row.title,
            createdAt: row.created_at,
          },
        }, corsHeaders);
      }

      case "get-image": {
        if (!isUuid(body.itemId)) return safeJsonResponse(400, { error: "Invalid portfolio item ID." }, corsHeaders);
        const itemId = String(body.itemId).trim().toLowerCase();
        const { data: item, error: itemErr } = await supabaseAdmin
          .from("portfolio_items")
          .select("id, organization_id, provider_connection_id, provider_type, external_object_id, content_type")
          .eq("id", itemId)
          .eq("organization_id", orgId)
          .maybeSingle();
        if (itemErr || !item) return safeJsonResponse(404, { error: "Portfolio item not found." }, corsHeaders);

        const { adapter } = await loadAdapter({
          connectionId: typeof item.provider_connection_id === "string" ? item.provider_connection_id : null,
          providerType: String(item.provider_type),
        });
        const downloaded = await adapter.download(String(item.external_object_id));
        return safeJsonResponse(200, {
          status: "ok",
          contentType: item.content_type || downloaded.contentType,
          dataBase64: encodeBase64(downloaded.bytes),
        }, corsHeaders);
      }

      case "delete": {
        if (!isUuid(body.itemId)) return safeJsonResponse(400, { error: "Invalid portfolio item ID." }, corsHeaders);
        const itemId = String(body.itemId).trim().toLowerCase();
        const { data: item, error: itemErr } = await supabaseAdmin
          .from("portfolio_items")
          .select(
            "id, organization_id, uploaded_by, provider_connection_id, provider_type, external_object_id",
          )
          .eq("id", itemId)
          .eq("organization_id", orgId)
          .maybeSingle();
        if (itemErr || !item) return safeJsonResponse(404, { error: "Portfolio item not found." }, corsHeaders);
        if (!isAdmin && item.uploaded_by !== user.id) {
          return safeJsonResponse(403, { error: "Only the uploader or a shop admin can delete this item." }, corsHeaders);
        }
        const { adapter } = await loadAdapter({
          connectionId: typeof item.provider_connection_id === "string" ? item.provider_connection_id : null,
          providerType: String(item.provider_type),
        });
        await adapter.deleteObject(String(item.external_object_id));
        const { error: delErr } = await supabaseAdmin
          .from("portfolio_items")
          .delete()
          .eq("id", itemId)
          .eq("organization_id", orgId);
        if (delErr) return safeJsonResponse(500, { error: "Failed to delete portfolio record." }, corsHeaders);
        return safeJsonResponse(200, { status: "ok", deleted: true }, corsHeaders);
      }

      default:
        return safeJsonResponse(400, { error: "Unknown portfolio storage action." }, corsHeaders);
    }
  } catch (error) {
    if (error instanceof PortfolioAdapterError) {
      return safeJsonResponse(error.status, { error: error.message, code: error.code }, corsHeaders);
    }
    console.error("portfolio-storage failed:", error instanceof Error ? error.name : "unknown_error");
    return safeJsonResponse(502, { error: "External portfolio storage request failed." }, corsHeaders);
  }
});
