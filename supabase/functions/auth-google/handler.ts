// Pure handler for auth-google (F-010 testability extraction).
// Handles authenticated Google OAuth initiation and one-time HMAC-state callback.

import {
  buildIntegrationCorsHeaders,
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

export interface AuthGoogleDeps {
  getEnv: (name: string) => string | undefined;
  nowMs: () => number;
  randomNonce: () => string;
  getAuthUser: (authHeader: string) => Promise<{ user: { id: string } | null; error: unknown }>;
  getUserProfile: (
    userId: string,
  ) => Promise<{ data: { org_id: string | null; role: string | null; is_deleted: boolean | null } | null; error: unknown }>;
  getOrgStatus: (orgId: string) => Promise<string | null>;
  issueNonce: (params: {
    p_nonce_hash: string;
    p_org_id: string;
    p_user_id: string;
    p_expires_at: string;
  }) => Promise<{ data: { status?: string } | null; error: unknown }>;
  consumeNonce: (params: {
    p_nonce_hash: string;
    p_org_id: string;
    p_user_id: string;
  }) => Promise<{ data: { status?: string } | null; error: unknown }>;
  saveIntegration: (params: {
    p_org_id: string;
    p_google_email: string;
    p_google_scopes: string[];
    p_access_token: string;
    p_refresh_token: string | null;
    p_expiry_date: number;
  }) => Promise<{ data: { status?: string } | null; error: unknown }>;
  fetchFn: typeof fetch;
  logError?: (msg: string) => void;
}

export async function handleAuthGoogle(
  req: Request,
  deps: AuthGoogleDeps,
): Promise<Response> {
  const allowedOrigins = parseAllowedOrigins(deps.getEnv("ALLOWED_ORIGINS"));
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

  const clientId = deps.getEnv("GOOGLE_CLIENT_ID");
  const clientSecret = deps.getEnv("GOOGLE_CLIENT_SECRET");
  const stateSecret = deps.getEnv("GOOGLE_OAUTH_STATE_SECRET");
  const redirectUri = deps.getEnv("GOOGLE_REDIRECT_URI") || `${url.origin}/functions/v1/auth-google`;
  const supabaseUrl = deps.getEnv("SUPABASE_URL") ?? "";
  const supabaseAnonKey = deps.getEnv("SUPABASE_ANON_KEY") ?? "";
  const supabaseServiceKey = deps.getEnv("SUPABASE_SERVICE_ROLE_KEY") ?? "";

  if (!clientId || !clientSecret || !stateSecret || stateSecret.trim().length < 32) {
    return safeTextResponse(503, "Google OAuth is not fully configured on the server.", corsHeaders);
  }
  if (!supabaseUrl || !supabaseAnonKey || !supabaseServiceKey) {
    return safeTextResponse(503, "Service configuration is incomplete.", corsHeaders);
  }

  // --- Step 1: Authenticated OAuth Initiation ---
  if (!code) {
    if (!isOriginAllowed(req, allowedOrigins)) {
      return safeJsonResponse(403, { error: "Origin not allowed." }, corsHeaders);
    }
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return safeJsonResponse(401, { error: "Missing Authorization header." }, corsHeaders);
    }

    const { user, error: userError } = await deps.getAuthUser(authHeader);
    if (userError || !user) {
      return safeJsonResponse(401, { error: "Unauthorized." }, corsHeaders);
    }

    let orgId: unknown = url.searchParams.get("orgId");
    let redirectUrlRaw = url.searchParams.get("redirectUrl") || "";
    if (req.method === "POST") {
      try {
        const body = await req.json();
        if (!body || typeof body !== "object" || Array.isArray(body)) {
          return safeJsonResponse(400, { error: "Invalid request body." }, corsHeaders);
        }
        orgId = (body as Record<string, unknown>).orgId;
        const r = (body as Record<string, unknown>).redirectUrl;
        redirectUrlRaw = typeof r === "string" ? r.trim() : "";
      } catch {
        return safeJsonResponse(400, { error: "Invalid JSON body." }, corsHeaders);
      }
    }

    if (!isSafeOrgId(orgId)) {
      return safeJsonResponse(400, { error: "Missing or invalid orgId." }, corsHeaders);
    }
    if (redirectUrlRaw && !isAllowedRedirectUrl(redirectUrlRaw, allowedOrigins)) {
      return safeJsonResponse(400, { error: "Redirect destination is not allowed." }, corsHeaders);
    }

    const { data: callerProfile, error: profileError } = await deps.getUserProfile(user.id);
    const orgStatus = await deps.getOrgStatus(orgId);
    if (profileError || !isAuthorizedShopCaller(callerProfile, orgId, ["admin"], orgStatus)) {
      return safeJsonResponse(403, { error: "Forbidden." }, corsHeaders);
    }

    const nonce = deps.randomNonce();
    const nowMs = deps.nowMs();
    const ttlSeconds = 600;
    const expiresAtIso = new Date(nowMs + ttlSeconds * 1000).toISOString();
    const nonceHash = await sha256Hex(nonce);

    const { data: issueRes, error: issueErr } = await deps.issueNonce({
      p_nonce_hash: nonceHash,
      p_org_id: orgId,
      p_user_id: user.id,
      p_expires_at: expiresAtIso,
    });
    if (issueErr || !issueRes || issueRes.status !== "ok") {
      deps.logError?.("auth-google nonce issue failed");
      return safeJsonResponse(500, { error: "Failed to initialize OAuth session." }, corsHeaders);
    }

    const signedState = await signOAuthState(
      { orgId, userId: user.id, redirectUrl: redirectUrlRaw, nonce },
      stateSecret,
      nowMs,
      ttlSeconds,
    );

    const scopes = [
      "openid",
      "email",
      "profile",
      "https://www.googleapis.com/auth/gmail.send",
      "https://www.googleapis.com/auth/calendar",
      "https://www.googleapis.com/auth/contacts",
    ];

    const authUrl =
      "https://accounts.google.com/o/oauth2/v2/auth?" +
      new URLSearchParams({
        client_id: clientId,
        redirect_uri: redirectUri,
        response_type: "code",
        scope: scopes.join(" "),
        access_type: "offline",
        prompt: "consent",
        state: signedState,
      });

    if (req.method === "POST") {
      return safeJsonResponse(200, { authUrl }, corsHeaders);
    }
    return new Response(null, {
      status: 302,
      headers: { ...SECURITY_RESPONSE_HEADERS, Location: authUrl },
    });
  }

  // --- Step 2: OAuth Callback (GET only; must carry valid one-time HMAC-signed state) ---
  if (req.method !== "GET") {
    return safeTextResponse(405, "Method not allowed.");
  }
  if (!stateStr) {
    return safeTextResponse(400, "Missing OAuth state parameter.");
  }

  const verifiedState = await verifyOAuthState(stateStr, stateSecret, allowedOrigins, deps.nowMs());
  if (!verifiedState.ok) {
    return safeTextResponse(400, verifiedState.message);
  }
  const { orgId, userId, redirectUrl, nonce } = verifiedState.payload;

  const nonceHash = await sha256Hex(nonce);
  const { data: consumeRes, error: consumeErr } = await deps.consumeNonce({
    p_nonce_hash: nonceHash,
    p_org_id: orgId,
    p_user_id: userId,
  });
  if (consumeErr || !consumeRes || consumeRes.status !== "ok") {
    return safeTextResponse(400, "Invalid, expired, or already used OAuth state.");
  }

  const { data: initiatorProfile, error: initProfileError } = await deps.getUserProfile(userId);
  const orgStatus = await deps.getOrgStatus(orgId);
  if (initProfileError || !isAuthorizedShopCaller(initiatorProfile, orgId, ["admin"], orgStatus)) {
    return safeTextResponse(403, "OAuth initiator is no longer authorized for this organization.");
  }

  try {
    const tokenRes = await deps.fetchFn("https://oauth2.googleapis.com/token", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        code,
        client_id: clientId,
        client_secret: clientSecret,
        redirect_uri: redirectUri,
        grant_type: "authorization_code",
      }),
    });

    if (!tokenRes.ok) {
      throw new Error(`Token exchange failed (${tokenRes.status}).`);
    }

    const tokens = await tokenRes.json();
    const accessToken = typeof tokens.access_token === "string" ? tokens.access_token : "";
    const refreshToken = typeof tokens.refresh_token === "string" ? tokens.refresh_token : "";
    const expiresIn = typeof tokens.expires_in === "number" ? tokens.expires_in : 0;
    if (!accessToken || !Number.isFinite(expiresIn) || expiresIn <= 0) {
      throw new Error("Invalid OAuth token response.");
    }
    const expiryDate = deps.nowMs() + expiresIn * 1000;

    const userInfoRes = await deps.fetchFn("https://www.googleapis.com/oauth2/v2/userinfo", {
      headers: { Authorization: `Bearer ${accessToken}` },
    });
    if (!userInfoRes.ok) {
      throw new Error("Failed to retrieve Google account profile.");
    }
    const userInfo = await userInfoRes.json();
    const email = typeof userInfo.email === "string" ? userInfo.email : "";

    const scopes = typeof tokens.scope === "string"
      ? tokens.scope.split(" ").map((s: string) => s.trim()).filter(Boolean)
      : [];
    const { data: saveRes, error: saveError } = await deps.saveIntegration({
      p_org_id: orgId,
      p_google_email: email,
      p_google_scopes: scopes,
      p_access_token: accessToken,
      p_refresh_token: refreshToken || null,
      p_expiry_date: Math.trunc(expiryDate),
    });
    if (saveError || !saveRes || saveRes.status !== "ok") {
      throw new Error("Failed to store integration atomically.");
    }

    if (redirectUrl) {
      const targetUrl = new URL(redirectUrl);
      targetUrl.searchParams.set("google_connected", "true");
      return new Response(null, {
        status: 302,
        headers: { ...SECURITY_RESPONSE_HEADERS, Location: targetUrl.toString() },
      });
    }
    return new Response(
      "Google Account connected successfully. You may close this tab and return to the app.",
      {
        status: 200,
        headers: { ...SECURITY_RESPONSE_HEADERS, "Content-Type": "text/plain; charset=utf-8" },
      },
    );
  } catch (err) {
    deps.logError?.(`auth-google callback failed: ${err instanceof Error ? err.name : "unknown_error"}`);
    return safeTextResponse(500, "Google authentication failed.");
  }
}
