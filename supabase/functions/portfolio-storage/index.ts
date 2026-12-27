// Edge Function: portfolio-storage
// Manages external-only shop portfolio storage (BYO S3/R2, Google Drive, OneDrive).
// ZERO portfolio bytes ever touch platform Cloudflare R2.
//
// Actions (POST JSON, verify_jwt = true):
//   - status:          active shop member; returns non-secret provider metadata + OAuth availability.
//   - list:            active shop member; returns org-scoped portfolio_items rows.
//   - upload:          active shop member; validates magic bytes (<= 8 MiB) & writes to external provider only.
//   - get-image:       active shop member; proxies bytes from external provider (keeps CSP tight).
//   - delete:          uploader or shop admin; deletes external object + portfolio_items row.
//   - test-s3:         shop admin; SSRF-checked SigV4 probe without persisting credentials.
//   - connect-s3:      shop admin; probes + AES-256-GCM encrypts + calls set_shop_portfolio_provider.
//   - test-connection: shop admin; decrypts stored credentials & probes external provider.
//   - disconnect:      shop admin; calls disconnect_shop_portfolio_provider.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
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
} from "../shared/portfolio/types.ts";

const KEY_LABEL = "PORTFOLIO_ENCRYPTION_KEY";

function oauthCreds(prefix: "GOOGLE_DRIVE" | "ONEDRIVE"): OAuthClientCredentials | null {
  const clientId = (Deno.env.get(`${prefix}_CLIENT_ID`) ?? "").trim();
  const clientSecret = (Deno.env.get(`${prefix}_CLIENT_SECRET`) ?? "").trim();
  if (!clientId || !clientSecret) return null;
  return { clientId, clientSecret };
}

function buildAdapter(config: ExternalPortfolioConfig): ExternalPortfolioProvider {
  switch (config.kind) {
    case "s3_compatible":
      return new S3PortfolioAdapter(config);
    case "google_drive": {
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
    case "onedrive": {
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
  }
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
  if (!isSafeOrgId(orgId) || role === "su" || !isAuthorizedShopCaller(callerProfile, orgId, ["admin", "artist", "member", "staff"])) {
    return safeJsonResponse(403, { error: "Shop membership required for portfolio storage." }, corsHeaders);
  }
  const isAdmin = role === "admin";

  const availableOAuth = {
    googleDrive: oauthCreds("GOOGLE_DRIVE") !== null,
    onedrive: oauthCreds("ONEDRIVE") !== null,
  };

  async function loadConnectedAdapter() {
    if (encryptionKey.length < 16) {
      throw new PortfolioAdapterError(
        "Portfolio encryption key is not configured on the server.",
        503,
        "encryption_not_configured",
      );
    }
    const { data: secretRow, error: secretErr } = await supabaseAdmin
      .from("portfolio_provider_secrets")
      .select("provider_type, account_label, folder_id, encrypted_config")
      .eq("organization_id", orgId)
      .maybeSingle();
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
    const adapter = buildAdapter(config);
    return { secretRow, config, adapter };
  }

  try {
    switch (action) {
      case "status": {
        const { data: row, error } = await supabaseAdmin
          .from("portfolio_provider_secrets")
          .select("provider_type, account_label, folder_id, updated_at")
          .eq("organization_id", orgId)
          .maybeSingle();
        if (error) {
          return safeJsonResponse(500, { error: "Failed to load portfolio status." }, corsHeaders);
        }
        return safeJsonResponse(200, {
          status: "ok",
          connected: Boolean(row),
          providerType: row?.provider_type ?? null,
          accountLabel: row?.account_label ?? null,
          folderId: row?.folder_id ?? null,
          updatedAt: row?.updated_at ?? null,
          availableOAuth,
        }, corsHeaders);
      }

      case "test-s3": {
        if (!isAdmin) {
          return safeJsonResponse(403, { error: "Shop admin permission required." }, corsHeaders);
        }
        const cfg = parseS3Body(body);
        const adapter = new S3PortfolioAdapter({ kind: "s3_compatible", ...cfg });
        const probe = await adapter.testConnection();
        return safeJsonResponse(200, {
          status: "ok",
          accountLabel: probe.accountLabel,
          folderId: probe.folderId ?? null,
        }, corsHeaders);
      }

      case "connect-s3": {
        if (!isAdmin) {
          return safeJsonResponse(403, { error: "Shop admin permission required." }, corsHeaders);
        }
        if (encryptionKey.length < 16) {
          return safeJsonResponse(503, { error: "Portfolio encryption key is not configured." }, corsHeaders);
        }
        const cfg = parseS3Body(body);
        const adapter = new S3PortfolioAdapter({ kind: "s3_compatible", ...cfg });
        const probe = await adapter.testConnection();
        const encrypted = await encryptSecretGcm(
          JSON.stringify({ kind: "s3_compatible", ...cfg }),
          encryptionKey,
          KEY_LABEL,
        );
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
          },
        );
        if (rpcErr || !rpcRes || (rpcRes as { status?: string }).status !== "ok") {
          return safeJsonResponse(500, { error: "Failed to save portfolio provider." }, corsHeaders);
        }
        return safeJsonResponse(200, {
          status: "ok",
          providerType: "s3_compatible",
          accountLabel: probe.accountLabel,
          folderId: cfg.prefix || null,
        }, corsHeaders);
      }

      case "test-connection": {
        if (!isAdmin) {
          return safeJsonResponse(403, { error: "Shop admin permission required." }, corsHeaders);
        }
        const { adapter } = await loadConnectedAdapter();
        const probe = await adapter.testConnection();
        return safeJsonResponse(200, {
          status: "ok",
          accountLabel: probe.accountLabel,
          folderId: probe.folderId ?? null,
        }, corsHeaders);
      }

      case "disconnect": {
        if (!isAdmin) {
          return safeJsonResponse(403, { error: "Shop admin permission required." }, corsHeaders);
        }
        const { data: rpcRes, error: rpcErr } = await supabaseAdmin.rpc(
          "disconnect_shop_portfolio_provider",
          { p_org_id: orgId, p_actor_id: user.id },
        );
        if (rpcErr || !rpcRes || (rpcRes as { status?: string }).status !== "ok") {
          return safeJsonResponse(500, { error: "Failed to disconnect portfolio provider." }, corsHeaders);
        }
        return safeJsonResponse(200, { status: "ok", connected: false }, corsHeaders);
      }

      case "list": {
        const limit = Math.min(200, Math.max(1, Number(body.limit ?? 100) || 100));
        const offset = Math.max(0, Number(body.offset ?? 0) || 0);
        const { data: items, error } = await supabaseAdmin
          .from("portfolio_items")
          .select(
            "id, organization_id, uploaded_by, provider_type, original_filename, content_type, file_size_bytes, title, created_at",
          )
          .eq("organization_id", orgId)
          .order("created_at", { ascending: false })
          .range(offset, offset + limit - 1);
        if (error) {
          return safeJsonResponse(500, { error: "Failed to list portfolio items." }, corsHeaders);
        }
        return safeJsonResponse(200, {
          status: "ok",
          items: (items ?? []).map((row) => ({
            id: row.id,
            organizationId: row.organization_id,
            uploadedBy: row.uploaded_by,
            providerType: row.provider_type,
            originalFilename: row.original_filename,
            contentType: row.content_type,
            fileSizeBytes: Number(row.file_size_bytes),
            title: row.title,
            createdAt: row.created_at,
          })),
        }, corsHeaders);
      }

      case "upload": {
        const decoded = decodeBase64Image(body.dataBase64);
        const filename = sanitizePortfolioFilename(body.filename);
        const rawTitle = typeof body.title === "string" ? body.title.trim().slice(0, 200) : "";
        const { secretRow, config, adapter } = await loadConnectedAdapter();
        const itemId = crypto.randomUUID();
        const uploaded = await adapter.upload({
          id: itemId,
          orgId,
          filename,
          contentType: decoded.contentType,
          bytes: decoded.bytes,
        });

        // Persist newly created Drive folderId so subsequent uploads share the folder.
        if (
          config.kind === "google_drive" &&
          uploaded.folderId &&
          uploaded.folderId !== secretRow.folder_id
        ) {
          const nextEncrypted = await encryptSecretGcm(
            JSON.stringify({ ...config, folderId: uploaded.folderId }),
            encryptionKey,
            KEY_LABEL,
          );
          await supabaseAdmin
            .from("portfolio_provider_secrets")
            .update({ folder_id: uploaded.folderId, encrypted_config: nextEncrypted, updated_at: new Date().toISOString() })
            .eq("organization_id", orgId);
        }

        const { data: inserted, error: insertErr } = await supabaseAdmin
          .from("portfolio_items")
          .insert({
            id: itemId,
            organization_id: orgId,
            uploaded_by: user.id,
            provider_type: adapter.providerType,
            external_object_id: uploaded.externalObjectId,
            original_filename: filename,
            content_type: decoded.contentType,
            file_size_bytes: decoded.bytes.length,
            title: rawTitle || null,
          })
          .select(
            "id, organization_id, uploaded_by, provider_type, original_filename, content_type, file_size_bytes, title, created_at",
          )
          .single();

        if (insertErr || !inserted) {
          // Best-effort rollback in the external provider to avoid orphaned objects.
          await adapter.deleteObject(uploaded.externalObjectId).catch(() => {});
          return safeJsonResponse(500, { error: "Failed to record portfolio image." }, corsHeaders);
        }

        return safeJsonResponse(201, {
          status: "ok",
          item: {
            id: inserted.id,
            organizationId: inserted.organization_id,
            uploadedBy: inserted.uploaded_by,
            providerType: inserted.provider_type,
            originalFilename: inserted.original_filename,
            contentType: inserted.content_type,
            fileSizeBytes: Number(inserted.file_size_bytes),
            title: inserted.title,
            createdAt: inserted.created_at,
          },
        }, corsHeaders);
      }

      case "get-image": {
        if (!isUuid(body.itemId)) {
          return safeJsonResponse(400, { error: "Invalid portfolio item ID." }, corsHeaders);
        }
        const itemId = String(body.itemId).trim().toLowerCase();
        const { data: item, error: itemErr } = await supabaseAdmin
          .from("portfolio_items")
          .select("id, organization_id, provider_type, external_object_id, content_type")
          .eq("id", itemId)
          .eq("organization_id", orgId)
          .maybeSingle();
        if (itemErr || !item) {
          return safeJsonResponse(404, { error: "Portfolio item not found." }, corsHeaders);
        }
        const { adapter } = await loadConnectedAdapter();
        if (adapter.providerType !== item.provider_type) {
          return safeJsonResponse(
            409,
            { error: "This item belongs to a previously connected portfolio provider." },
            corsHeaders,
          );
        }
        const downloaded = await adapter.download(String(item.external_object_id));
        return safeJsonResponse(200, {
          status: "ok",
          contentType: item.content_type || downloaded.contentType,
          dataBase64: encodeBase64(downloaded.bytes),
        }, corsHeaders);
      }

      case "delete": {
        if (!isUuid(body.itemId)) {
          return safeJsonResponse(400, { error: "Invalid portfolio item ID." }, corsHeaders);
        }
        const itemId = String(body.itemId).trim().toLowerCase();
        const { data: item, error: itemErr } = await supabaseAdmin
          .from("portfolio_items")
          .select("id, organization_id, uploaded_by, provider_type, external_object_id")
          .eq("id", itemId)
          .eq("organization_id", orgId)
          .maybeSingle();
        if (itemErr || !item) {
          return safeJsonResponse(404, { error: "Portfolio item not found." }, corsHeaders);
        }
        if (!isAdmin && item.uploaded_by !== user.id) {
          return safeJsonResponse(403, { error: "Only the uploader or a shop admin can delete this item." }, corsHeaders);
        }
        const { adapter } = await loadConnectedAdapter();
        if (adapter.providerType === item.provider_type) {
          await adapter.deleteObject(String(item.external_object_id));
        }
        const { error: delErr } = await supabaseAdmin
          .from("portfolio_items")
          .delete()
          .eq("id", itemId)
          .eq("organization_id", orgId);
        if (delErr) {
          return safeJsonResponse(500, { error: "Failed to delete portfolio record." }, corsHeaders);
        }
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
