// Edge Function: portfolio-oauth
// Handles OAuth connect & callback for external shop portfolio providers:
//   - Google Drive (`drive.file` app-managed folder only)
//   - Microsoft OneDrive (`Files.ReadWrite.AppFolder` only)
//
// Gateway verify_jwt = false ONLY so Google/Microsoft redirect callbacks can
// reach Step 2; Step 1 enforces Bearer JWT + active shop admin + CORS, and
// Step 2 enforces provider-bound HMAC-SHA256 state + atomic one-time
// oauth_state_nonces consumption + active initiator re-verification.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  buildIntegrationCorsHeaders,
  encryptSecretGcm,
  fetchOrganizationStatus,
  isAllowedRedirectUrl,
  isAuthorizedShopCaller,
  isOriginAllowed,
  isSafeOrgId,
  parseAllowedOrigins,
  safeJsonResponse,
  safeTextResponse,
  SECURITY_RESPONSE_HEADERS,
  sha256Hex,
  signOAuthState,
  verifyOAuthState,
} from "../shared/integration_security.ts";

type OAuthPortfolioProvider = "google_drive" | "onedrive";

const KEY_LABEL = "PORTFOLIO_ENCRYPTION_KEY";

function parseProvider(raw: string | null | undefined): OAuthPortfolioProvider | null {
  if (raw === "google_drive" || raw === "onedrive") return raw;
  return null;
}

function providerEnv(provider: OAuthPortfolioProvider) {
  if (provider === "google_drive") {
    return {
      clientId: (Deno.env.get("GOOGLE_DRIVE_CLIENT_ID") ?? "").trim(),
      clientSecret: (Deno.env.get("GOOGLE_DRIVE_CLIENT_SECRET") ?? "").trim(),
      configured: Boolean(
        (Deno.env.get("GOOGLE_DRIVE_CLIENT_ID") ?? "").trim() &&
          (Deno.env.get("GOOGLE_DRIVE_CLIENT_SECRET") ?? "").trim(),
      ),
    };
  }
  return {
    clientId: (Deno.env.get("ONEDRIVE_CLIENT_ID") ?? "").trim(),
    clientSecret: (Deno.env.get("ONEDRIVE_CLIENT_SECRET") ?? "").trim(),
    configured: Boolean(
      (Deno.env.get("ONEDRIVE_CLIENT_ID") ?? "").trim() &&
        (Deno.env.get("ONEDRIVE_CLIENT_SECRET") ?? "").trim(),
    ),
  };
}

function providerStateSecret(baseSecret: string, provider: OAuthPortfolioProvider): string {
  // Bind HMAC verification secret to the provider so a Google Drive state token
  // can never be replayed against the OneDrive callback (and vice versa).
  return `${baseSecret}:${provider}`;
}

function parseProviderFromPath(pathname: string): OAuthPortfolioProvider | null {
  const clean = pathname.replace(/\/+$/, "");
  if (clean.endsWith("/portfolio-oauth/google_drive")) return "google_drive";
  if (clean.endsWith("/portfolio-oauth/onedrive")) return "onedrive";
  return null;
}

function buildCallbackUri(supabaseUrl: string, provider: OAuthPortfolioProvider): string {
  const override = (Deno.env.get("PORTFOLIO_OAUTH_CALLBACK_BASE_URL") ?? "").trim();
  const base = (override || supabaseUrl).replace(/\/+$/, "");
  const parsed = new URL(base);
  const isLocal = parsed.hostname === "127.0.0.1" || parsed.hostname === "localhost";
  if (parsed.protocol !== "https:" && !isLocal) {
    throw new Error("OAuth callback base URL must use HTTPS.");
  }
  // Microsoft Entra ID forbids query strings in Web Redirect URIs, so OneDrive
  // uses a clean path segment while Google Drive keeps ?provider=google_drive
  // for backward compatibility with already-registered OAuth clients.
  if (provider === "onedrive") {
    return `${parsed.origin}/functions/v1/portfolio-oauth/onedrive`;
  }
  return `${parsed.origin}/functions/v1/portfolio-oauth?provider=${provider}`;
}

serve(async (req: Request) => {
  const allowedOrigins = parseAllowedOrigins(Deno.env.get("ALLOWED_ORIGINS"));
  const corsHeaders = buildIntegrationCorsHeaders(req, allowedOrigins, "GET, POST, OPTIONS");

  if (req.method === "OPTIONS") {
    if (!isOriginAllowed(req, allowedOrigins)) {
      return safeTextResponse(403, "Origin not allowed.");
    }
    return new Response("ok", { headers: { ...corsHeaders, ...SECURITY_RESPONSE_HEADERS } });
  }
  if (req.method !== "GET" && req.method !== "POST") {
    return safeTextResponse(405, "Method not allowed.", corsHeaders);
  }

  const url = new URL(req.url);
  const code = url.searchParams.get("code");
  const stateStr = url.searchParams.get("state");

  const baseStateSecret = (Deno.env.get("PORTFOLIO_OAUTH_STATE_SECRET") ?? "").trim();
  const encryptionKey = (Deno.env.get(KEY_LABEL) ?? "").trim();
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

  if (!supabaseUrl || !supabaseAnonKey || !supabaseServiceKey) {
    return safeTextResponse(503, "Service configuration is incomplete.", corsHeaders);
  }
  if (baseStateSecret.length < 32 || encryptionKey.length < 16) {
    return safeTextResponse(503, "Portfolio OAuth secrets are not configured on the server.", corsHeaders);
  }

  const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);

  // --- Step 1: Authenticated OAuth initiation (POST JSON) ---
  if (!code) {
    if (req.method !== "POST") {
      return safeTextResponse(405, "Use POST to initiate portfolio OAuth.", corsHeaders);
    }
    if (!isOriginAllowed(req, allowedOrigins)) {
      return safeJsonResponse(403, { error: "Origin not allowed." }, corsHeaders);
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

    const provider = parseProvider(typeof body.provider === "string" ? body.provider : null);
    const orgId = typeof body.orgId === "string" ? body.orgId.trim() : "";
    const redirectUrlRaw = typeof body.redirectUrl === "string" ? body.redirectUrl.trim() : "";

    if (!provider) {
      return safeJsonResponse(400, { error: "Invalid portfolio OAuth provider." }, corsHeaders);
    }
    if (!isSafeOrgId(orgId)) {
      return safeJsonResponse(400, { error: "Missing or invalid orgId." }, corsHeaders);
    }
    if (redirectUrlRaw && !isAllowedRedirectUrl(redirectUrlRaw, allowedOrigins)) {
      return safeJsonResponse(400, { error: "Redirect destination is not allowed." }, corsHeaders);
    }

    const creds = providerEnv(provider);
    if (!creds.configured) {
      return safeJsonResponse(
        503,
        { error: `${provider === "google_drive" ? "Google Drive" : "Microsoft OneDrive"} OAuth is not yet configured on the server.` },
        corsHeaders,
      );
    }

    const { data: callerProfile, error: profileError } = await supabaseAdmin
      .from("users")
      .select("org_id, role, is_deleted")
      .eq("id", user.id)
      .maybeSingle();
    const orgStatus = await fetchOrganizationStatus(supabaseAdmin, orgId);
    if (profileError || !isAuthorizedShopCaller(callerProfile, orgId, ["admin"], orgStatus)) {
      return safeJsonResponse(403, { error: "Forbidden." }, corsHeaders);
    }

    const nonce = crypto.randomUUID().replaceAll("-", "") + crypto.randomUUID().replaceAll("-", "");
    const nowMs = Date.now();
    const ttlSeconds = 600;
    const expiresAtIso = new Date(nowMs + ttlSeconds * 1000).toISOString();
    const nonceHash = await sha256Hex(nonce);

    const { data: issueRes, error: issueErr } = await supabaseAdmin.rpc(
      "issue_oauth_state_nonce",
      {
        p_nonce_hash: nonceHash,
        p_org_id: orgId,
        p_user_id: user.id,
        p_expires_at: expiresAtIso,
      },
    );
    if (issueErr || !issueRes || (issueRes as { status?: string }).status !== "ok") {
      return safeJsonResponse(500, { error: "Failed to initialize OAuth session." }, corsHeaders);
    }

    const signedState = await signOAuthState(
      { orgId, userId: user.id, redirectUrl: redirectUrlRaw, nonce },
      providerStateSecret(baseStateSecret, provider),
      nowMs,
      ttlSeconds,
    );

    const callbackUri = buildCallbackUri(supabaseUrl, provider);
    const authUrl = provider === "google_drive"
      ? "https://accounts.google.com/o/oauth2/v2/auth?" +
        new URLSearchParams({
          client_id: creds.clientId,
          redirect_uri: callbackUri,
          response_type: "code",
          scope: "openid email https://www.googleapis.com/auth/drive.file",
          access_type: "offline",
          prompt: "consent",
          state: signedState,
        })
      : "https://login.microsoftonline.com/common/oauth2/v2.0/authorize?" +
        new URLSearchParams({
          client_id: creds.clientId,
          redirect_uri: callbackUri,
          response_type: "code",
          scope: "offline_access User.Read Files.ReadWrite.AppFolder",
          prompt: "consent",
          state: signedState,
        });

    return safeJsonResponse(200, { authUrl }, corsHeaders);
  }

  // --- Step 2: OAuth callback (GET only) ---
  if (req.method !== "GET") {
    return safeTextResponse(405, "Method not allowed.");
  }
  const provider =
    parseProvider(url.searchParams.get("provider")) ??
    parseProviderFromPath(url.pathname);
  if (!provider || !stateStr) {
    return safeTextResponse(400, "Missing OAuth provider or state parameter.");
  }
  const creds = providerEnv(provider);
  if (!creds.configured) {
    return safeTextResponse(503, "Portfolio OAuth provider is not configured.");
  }

  const verifiedState = await verifyOAuthState(
    stateStr,
    providerStateSecret(baseStateSecret, provider),
    allowedOrigins,
    Date.now(),
  );
  if (!verifiedState.ok) {
    return safeTextResponse(400, verifiedState.message);
  }
  const { orgId, userId, redirectUrl, nonce } = verifiedState.payload;

  const nonceHash = await sha256Hex(nonce);
  const { data: consumeRes, error: consumeErr } = await supabaseAdmin.rpc(
    "consume_oauth_state_nonce",
    { p_nonce_hash: nonceHash, p_org_id: orgId, p_user_id: userId },
  );
  if (consumeErr || !consumeRes || (consumeRes as { status?: string }).status !== "ok") {
    return safeTextResponse(400, "Invalid, expired, or already used OAuth state.");
  }

  const { data: initiatorProfile, error: initErr } = await supabaseAdmin
    .from("users")
    .select("org_id, role, is_deleted")
    .eq("id", userId)
    .maybeSingle();
  const orgStatus = await fetchOrganizationStatus(supabaseAdmin, orgId);
  if (initErr || !isAuthorizedShopCaller(initiatorProfile, orgId, ["admin"], orgStatus)) {
    return safeTextResponse(403, "OAuth initiator is no longer authorized for this organization.");
  }

  try {
    const callbackUri = buildCallbackUri(supabaseUrl, provider);
    let refreshToken = "";
    let accountEmail = "";

    if (provider === "google_drive") {
      const tokenRes = await fetch("https://oauth2.googleapis.com/token", {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({
          code,
          client_id: creds.clientId,
          client_secret: creds.clientSecret,
          redirect_uri: callbackUri,
          grant_type: "authorization_code",
        }),
      });
      if (!tokenRes.ok) throw new Error(`google_token_${tokenRes.status}`);
      const tokens = await tokenRes.json();
      const accessToken = typeof tokens.access_token === "string" ? tokens.access_token : "";
      refreshToken = typeof tokens.refresh_token === "string" ? tokens.refresh_token : "";
      if (!accessToken || !refreshToken) throw new Error("missing_refresh_token");
      const profileRes = await fetch("https://www.googleapis.com/oauth2/v2/userinfo", {
        headers: { Authorization: `Bearer ${accessToken}` },
      });
      if (profileRes.ok) {
        const info = await profileRes.json();
        accountEmail = typeof info.email === "string" ? info.email : "";
      }
    } else {
      const tokenRes = await fetch(
        "https://login.microsoftonline.com/common/oauth2/v2.0/token",
        {
          method: "POST",
          headers: { "Content-Type": "application/x-www-form-urlencoded" },
          body: new URLSearchParams({
            code,
            client_id: creds.clientId,
            client_secret: creds.clientSecret,
            redirect_uri: callbackUri,
            grant_type: "authorization_code",
            scope: "offline_access User.Read Files.ReadWrite.AppFolder",
          }),
        },
      );
      if (!tokenRes.ok) throw new Error(`onedrive_token_${tokenRes.status}`);
      const tokens = await tokenRes.json();
      const accessToken = typeof tokens.access_token === "string" ? tokens.access_token : "";
      refreshToken = typeof tokens.refresh_token === "string" ? tokens.refresh_token : "";
      if (!accessToken || !refreshToken) throw new Error("missing_refresh_token");
      const profileRes = await fetch(
        "https://graph.microsoft.com/v1.0/me?$select=mail,userPrincipalName",
        { headers: { Authorization: `Bearer ${accessToken}` } },
      );
      if (profileRes.ok) {
        const info = await profileRes.json();
        accountEmail = (typeof info.mail === "string" && info.mail) ||
          (typeof info.userPrincipalName === "string" && info.userPrincipalName) ||
          "";
      }
    }

    const payload = provider === "google_drive"
      ? { kind: "google_drive", refreshToken, accountEmail }
      : { kind: "onedrive", refreshToken, folderName: orgId, accountEmail };
    const encrypted = await encryptSecretGcm(JSON.stringify(payload), encryptionKey, KEY_LABEL);

    const { data: saveRes, error: saveErr } = await supabaseAdmin.rpc(
      "set_shop_portfolio_provider",
      {
        p_org_id: orgId,
        p_provider_type: provider,
        p_account_label: accountEmail || provider,
        p_folder_id: provider === "onedrive" ? orgId : null,
        p_encrypted_config: encrypted,
        p_actor_id: userId,
        p_configuration: {
          account_label: accountEmail || provider,
        },
        p_set_default: false,
      },
    );
    if (saveErr || !saveRes || (saveRes as { status?: string }).status !== "ok") {
      throw new Error("save_provider_failed");
    }

    if (redirectUrl && isAllowedRedirectUrl(redirectUrl, allowedOrigins)) {
      const dest = new URL(redirectUrl);
      dest.searchParams.set("portfolio", "connected");
      dest.searchParams.set("provider", provider);
      return new Response(null, {
        status: 302,
        headers: { ...SECURITY_RESPONSE_HEADERS, Location: dest.toString() },
      });
    }
    return safeTextResponse(200, "External portfolio provider connected. You may close this window.");
  } catch (error) {
    console.error("portfolio-oauth callback failed:", error instanceof Error ? error.name : "unknown");
    return safeTextResponse(502, "Failed to connect external portfolio provider.");
  }
});
