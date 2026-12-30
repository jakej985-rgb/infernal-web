// Pure handler for portfolio-storage (F-010 testability extraction).
// Manages multiple external-only shop portfolio providers (BYO S3/R2, Google Drive,
// Microsoft OneDrive) plus client/asset-type tagged uploads.

import {
  buildIntegrationCorsHeaders,
  decryptSecretGcm,
  encryptSecretGcm,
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

export const KEY_LABEL = "PORTFOLIO_ENCRYPTION_KEY";

export interface SecretRowMeta {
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
}

export interface SecretRowWithConfig {
  id: string;
  provider_type: string;
  account_label?: string | null;
  folder_id?: string | null;
  is_default?: boolean;
  encrypted_config: string;
}

export interface ClientNameRow {
  id: string;
  first_name?: string | null;
  middle_name?: string | null;
  last_name?: string | null;
  is_deleted?: boolean | null;
}

export interface PortfolioStorageDeps {
  getEnv: (name: string) => string | undefined;
  nowIso: () => string;
  randomUuid: () => string;
  getAuthUser: (authHeader: string) => Promise<{ user: { id: string } | null; error: unknown }>;
  getCallerProfile: (
    userId: string,
  ) => Promise<{ data: { org_id: string | null; role: string | null; is_deleted: boolean | null } | null; error: unknown }>;
  getOrgStatus: (orgId: string) => Promise<string | null>;
  listProviderMeta: (orgId: string) => Promise<{ data: SecretRowMeta[] | null; error: unknown }>;
  listItemStats: (orgId: string) => Promise<{
    data: Array<{ provider_connection_id?: string | null; provider_type?: string | null; file_size_bytes?: number | null }> | null;
    error: unknown;
  }>;
  updateQuota: (connectionId: string, orgId: string, quota: PortfolioQuota, checkedAtIso: string) => Promise<void>;
  findProviderSecret: (
    orgId: string,
    opts: { connectionId?: string | null; providerType?: string | null },
  ) => Promise<{ data: SecretRowWithConfig | null; error: unknown }>;
  listProviderSecrets: (
    orgId: string,
    connectionId: string | null,
  ) => Promise<{ data: SecretRowWithConfig[] | null; error: unknown }>;
  updateProviderFolderConfig: (
    connectionId: string,
    orgId: string,
    folderId: string,
    encryptedConfig: string,
    updatedAtIso: string,
  ) => Promise<void>;
  saveS3Provider: (params: {
    p_org_id: string;
    p_provider_type: string;
    p_account_label: string;
    p_folder_id: string | null;
    p_encrypted_config: string;
    p_actor_id: string;
    p_configuration: Record<string, unknown>;
    p_set_default: boolean;
  }) => Promise<{ data: { status?: string } | null; error: unknown }>;
  setDefaultProvider: (params: {
    p_org_id: string;
    p_connection_id: string;
    p_actor_id: string;
  }) => Promise<{ data: { status?: string } | null; error: unknown }>;
  disconnectProvider: (params: {
    p_org_id: string;
    p_actor_id: string;
    p_connection_id: string | null;
  }) => Promise<{ data: { status?: string } | null; error: unknown }>;
  listPortfolioItems: (params: {
    orgId: string;
    limit: number;
    offset: number;
    connectionId: string | null;
    clientId: string | null;
    assetType: "portfolio" | "stencil" | null;
  }) => Promise<{ data: Array<Record<string, unknown>> | null; error: unknown }>;
  getClientsByIds: (orgId: string, clientIds: string[]) => Promise<{ data: ClientNameRow[] | null }>;
  getClientForUpload: (orgId: string, clientId: string) => Promise<{ data: ClientNameRow | null; error: unknown }>;
  insertPortfolioItem: (
    row: Record<string, unknown>,
  ) => Promise<{ data: Record<string, unknown> | null; error: unknown }>;
  getPortfolioItemForRead: (
    itemId: string,
    orgId: string,
  ) => Promise<{ data: Record<string, unknown> | null; error: unknown }>;
  getPortfolioItemForDelete: (
    itemId: string,
    orgId: string,
  ) => Promise<{ data: Record<string, unknown> | null; error: unknown }>;
  deletePortfolioItemRow: (itemId: string, orgId: string) => Promise<{ error: unknown }>;
  buildAdapter?: (config: ExternalPortfolioConfig, getEnv: (name: string) => string | undefined) => ExternalPortfolioProvider;
  logError?: (msg: string) => void;
}

function oauthCreds(
  getEnv: (name: string) => string | undefined,
  prefix: "GOOGLE_DRIVE" | "ONEDRIVE",
): OAuthClientCredentials | null {
  const clientId = (getEnv(`${prefix}_CLIENT_ID`) ?? "").trim();
  const clientSecret = (getEnv(`${prefix}_CLIENT_SECRET`) ?? "").trim();
  if (!clientId || !clientSecret) return null;
  return { clientId, clientSecret };
}

function defaultBuildAdapter(
  config: ExternalPortfolioConfig,
  getEnv: (name: string) => string | undefined,
): ExternalPortfolioProvider {
  if (config.kind === "s3_compatible") return new S3PortfolioAdapter(config);
  if (config.kind === "google_drive") {
    const creds = oauthCreds(getEnv, "GOOGLE_DRIVE");
    if (!creds) {
      throw new PortfolioAdapterError(
        "Google Drive OAuth is not configured on the server.",
        503,
        "oauth_not_configured",
      );
    }
    return new GoogleDrivePortfolioAdapter(config, creds);
  }
  const creds = oauthCreds(getEnv, "ONEDRIVE");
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

function formatClientName(c: ClientNameRow): string {
  return [c.first_name, c.middle_name, c.last_name]
    .map((p) => (typeof p === "string" ? p.trim() : ""))
    .filter(Boolean)
    .join(" ");
}

export async function handlePortfolioStorage(
  req: Request,
  deps: PortfolioStorageDeps,
): Promise<Response> {
  const allowedOrigins = parseAllowedOrigins(deps.getEnv("ALLOWED_ORIGINS"));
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

  const supabaseUrl = deps.getEnv("SUPABASE_URL") ?? "";
  const supabaseAnonKey = deps.getEnv("SUPABASE_ANON_KEY") ?? "";
  const supabaseServiceKey = deps.getEnv("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const encryptionKey = (deps.getEnv(KEY_LABEL) ?? "").trim();

  if (!supabaseUrl || !supabaseAnonKey || !supabaseServiceKey) {
    return safeJsonResponse(503, { error: "Service configuration incomplete." }, corsHeaders);
  }

  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return safeJsonResponse(401, { error: "Missing Authorization header." }, corsHeaders);
  }

  const { user, error: userError } = await deps.getAuthUser(authHeader);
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
  const { data: callerProfile, error: profileError } = await deps.getCallerProfile(user.id);

  if (profileError || !callerProfile || callerProfile.is_deleted === true) {
    return safeJsonResponse(403, { error: "Forbidden." }, corsHeaders);
  }
  const orgId = typeof callerProfile.org_id === "string" ? callerProfile.org_id.trim() : "";
  const role = typeof callerProfile.role === "string" ? callerProfile.role.trim().toLowerCase() : "";
  const orgStatus = await deps.getOrgStatus(orgId);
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
  const makeAdapter = deps.buildAdapter ?? defaultBuildAdapter;

  const availableOAuth = {
    googleDrive: oauthCreds(deps.getEnv, "GOOGLE_DRIVE") !== null,
    onedrive: oauthCreds(deps.getEnv, "ONEDRIVE") !== null,
  };

  async function buildStatusPayload() {
    const [{ data: rows, error: rowsErr }, { data: itemStats, error: statsErr }] = await Promise.all([
      deps.listProviderMeta(orgId),
      deps.listItemStats(orgId),
    ]);
    if (rowsErr || statsErr) {
      throw new PortfolioAdapterError("Failed to load portfolio status.", 500, "db_error");
    }
    const list = rows ?? [];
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
    await deps.updateQuota(connectionId, orgId, quota, deps.nowIso());
  }

  async function loadAdapter(opts: { connectionId?: string | null; providerType?: string | null } = {}) {
    if (encryptionKey.length < 16) {
      throw new PortfolioAdapterError(
        "Portfolio encryption key is not configured on the server.",
        503,
        "encryption_not_configured",
      );
    }
    const { data: secretRow, error: secretErr } = await deps.findProviderSecret(orgId, opts);
    if (secretErr) {
      throw new PortfolioAdapterError("Failed to read portfolio configuration.", 500, "db_error");
    }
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
    return { secretRow, config, adapter: makeAdapter(config, deps.getEnv) };
  }

  try {
    switch (action) {
      case "status": {
        return safeJsonResponse(200, await buildStatusPayload(), corsHeaders);
      }

      case "test-s3": {
        if (!isAdmin) return safeJsonResponse(403, { error: "Shop admin permission required." }, corsHeaders);
        const cfg = parseS3Body(body);
        const adapter = makeAdapter({ kind: "s3_compatible", ...cfg }, deps.getEnv);
        const probe = await adapter.testConnection();
        return safeJsonResponse(200, {
          status: "ok",
          accountLabel: probe.accountLabel,
          folderId: probe.folderId ?? null,
        }, corsHeaders);
      }

      case "connect-s3": {
        if (!isAdmin) return safeJsonResponse(403, { error: "Shop admin permission required." }, corsHeaders);
        if (encryptionKey.length < 16) {
          return safeJsonResponse(503, { error: "Portfolio encryption key is not configured on the server." }, corsHeaders);
        }
        const cfg = parseS3Body(body);
        const adapter = makeAdapter({ kind: "s3_compatible", ...cfg }, deps.getEnv);
        const probe = await adapter.testConnection();
        const encrypted = await encryptSecretGcm(
          JSON.stringify({ kind: "s3_compatible", ...cfg }),
          encryptionKey,
          KEY_LABEL,
        );
        const setDefault = typeof body.setDefault === "boolean" ? body.setDefault : false;
        const { data: rpcRes, error: rpcErr } = await deps.saveS3Provider({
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
        });
        if (rpcErr || !rpcRes || rpcRes.status !== "ok") {
          return safeJsonResponse(500, { error: "Failed to save portfolio provider." }, corsHeaders);
        }
        return safeJsonResponse(200, await buildStatusPayload(), corsHeaders);
      }

      case "set-default": {
        if (!isAdmin) return safeJsonResponse(403, { error: "Shop admin permission required." }, corsHeaders);
        if (!isUuid(body.connectionId)) {
          return safeJsonResponse(400, { error: "Invalid provider connection ID." }, corsHeaders);
        }
        const { data: rpcRes, error: rpcErr } = await deps.setDefaultProvider({
          p_org_id: orgId,
          p_connection_id: String(body.connectionId).trim().toLowerCase(),
          p_actor_id: user.id,
        });
        if (rpcErr || !rpcRes || rpcRes.status !== "ok") {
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
        const { data: rows, error: rowsErr } = await deps.listProviderSecrets(orgId, targetId);
        if (rowsErr) return safeJsonResponse(500, { error: "Failed to load providers." }, corsHeaders);

        for (const row of rows ?? []) {
          try {
            const decrypted = await decryptSecretGcm(String(row.encrypted_config), encryptionKey, KEY_LABEL);
            const adapter = makeAdapter(JSON.parse(decrypted) as ExternalPortfolioConfig, deps.getEnv);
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
        const { data: rpcRes, error: rpcErr } = await deps.disconnectProvider({
          p_org_id: orgId,
          p_actor_id: user.id,
          p_connection_id: connId,
        });
        if (rpcErr || !rpcRes || rpcRes.status !== "ok") {
          return safeJsonResponse(500, { error: "Failed to disconnect portfolio provider." }, corsHeaders);
        }
        return safeJsonResponse(200, await buildStatusPayload(), corsHeaders);
      }

      case "list": {
        const limit = Math.min(200, Math.max(1, Number(body.limit ?? 100) || 100));
        const offset = Math.max(0, Number(body.offset ?? 0) || 0);
        let assetType: "portfolio" | "stencil" | null = null;
        if (body.assetType !== undefined && body.assetType !== null && body.assetType !== "") {
          const parsedType = normalizePortfolioAssetType(body.assetType);
          if (!parsedType) {
            return safeJsonResponse(400, { error: "Invalid assetType; use 'portfolio' or 'stencil'." }, corsHeaders);
          }
          assetType = parsedType;
        }
        const { data: items, error } = await deps.listPortfolioItems({
          orgId,
          limit,
          offset,
          connectionId: isUuid(body.connectionId) ? String(body.connectionId).trim().toLowerCase() : null,
          clientId: isUuid(body.clientId) ? String(body.clientId).trim().toLowerCase() : null,
          assetType,
        });
        if (error) return safeJsonResponse(500, { error: "Failed to list portfolio items." }, corsHeaders);
        const rows = items ?? [];
        const clientIds = Array.from(
          new Set(
            rows
              .map((r) => (typeof r.client_id === "string" ? r.client_id : ""))
              .filter((id) => isUuid(id)),
          ),
        );
        const clientNames = new Map<string, string>();
        if (clientIds.length > 0) {
          const { data: clientRows } = await deps.getClientsByIds(orgId, clientIds);
          for (const c of clientRows ?? []) {
            const full = formatClientName(c);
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
          const { data: clientRow, error: clientErr } = await deps.getClientForUpload(orgId, targetClientId);
          if (clientErr || !clientRow || clientRow.is_deleted) {
            return safeJsonResponse(404, { error: "Client not found in this shop." }, corsHeaders);
          }
          clientId = targetClientId;
          clientName = formatClientName(clientRow) || "Client";
        }
        const targetConnId = isUuid(body.connectionId) ? String(body.connectionId) : null;
        const { secretRow, config, adapter } = await loadAdapter({ connectionId: targetConnId });
        const itemId = deps.randomUuid();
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
          uploadDate: deps.nowIso().slice(0, 10),
        });

        if (config.kind === "google_drive" && uploaded.folderId && uploaded.folderId !== secretRow.folder_id) {
          const nextEncrypted = await encryptSecretGcm(
            JSON.stringify({ ...config, folderId: uploaded.folderId }),
            encryptionKey,
            KEY_LABEL,
          );
          await deps.updateProviderFolderConfig(
            secretRow.id,
            orgId,
            uploaded.folderId,
            nextEncrypted,
            deps.nowIso(),
          );
        }

        const { data: inserted, error: insertErr } = await deps.insertPortfolioItem({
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
        });

        if (insertErr || !inserted) {
          await adapter.deleteObject(uploaded.externalObjectId).catch(() => {});
          return safeJsonResponse(500, { error: "Failed to record portfolio image." }, corsHeaders);
        }
        return safeJsonResponse(201, {
          status: "ok",
          item: {
            id: inserted.id,
            organizationId: inserted.organization_id,
            uploadedBy: inserted.uploaded_by,
            providerConnectionId: inserted.provider_connection_id ?? null,
            providerType: inserted.provider_type,
            clientId: inserted.client_id ?? null,
            clientName,
            assetType: inserted.asset_type === "stencil" ? "stencil" : "portfolio",
            originalFilename: inserted.original_filename,
            contentType: inserted.content_type,
            fileSizeBytes: Number(inserted.file_size_bytes),
            title: inserted.title,
            createdAt: inserted.created_at,
          },
        }, corsHeaders);
      }

      case "get-image": {
        if (!isUuid(body.itemId)) return safeJsonResponse(400, { error: "Invalid portfolio item ID." }, corsHeaders);
        const itemId = String(body.itemId).trim().toLowerCase();
        const { data: item, error: itemErr } = await deps.getPortfolioItemForRead(itemId, orgId);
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
        const { data: item, error: itemErr } = await deps.getPortfolioItemForDelete(itemId, orgId);
        if (itemErr || !item) return safeJsonResponse(404, { error: "Portfolio item not found." }, corsHeaders);
        if (!isAdmin && item.uploaded_by !== user.id) {
          return safeJsonResponse(403, { error: "Only the uploader or a shop admin can delete this item." }, corsHeaders);
        }
        const { adapter } = await loadAdapter({
          connectionId: typeof item.provider_connection_id === "string" ? item.provider_connection_id : null,
          providerType: String(item.provider_type),
        });
        await adapter.deleteObject(String(item.external_object_id));
        const { error: delErr } = await deps.deletePortfolioItemRow(itemId, orgId);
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
    deps.logError?.(`portfolio-storage failed: ${error instanceof Error ? error.name : "unknown_error"}`);
    return safeJsonResponse(502, { error: "External portfolio storage request failed." }, corsHeaders);
  }
}
