import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  buildIntegrationCorsHeaders,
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

  const clientId = Deno.env.get("GOOGLE_CLIENT_ID");
  const clientSecret = Deno.env.get("GOOGLE_CLIENT_SECRET");
  const stateSecret = Deno.env.get("GOOGLE_OAUTH_STATE_SECRET");
  const redirectUri = Deno.env.get("GOOGLE_REDIRECT_URI") || `${url.origin}/functions/v1/auth-google`;
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

  if (!clientId || !clientSecret || !stateSecret || stateSecret.trim().length < 32) {
    return safeTextResponse(503, "Google OAuth is not fully configured on the server.", corsHeaders);
  }
  if (!supabaseUrl || !supabaseAnonKey || !supabaseServiceKey) {
    return safeTextResponse(503, "Service configuration is incomplete.", corsHeaders);
  }

  const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);

  // --- Step 1: Authenticated OAuth Initiation ---
  // Supports POST JSON { orgId, redirectUrl } -> { authUrl } (preferred for
  // browser clients so Bearer JWTs are never placed in query strings) or GET
  // with Authorization header -> 302 redirect.
  if (!code) {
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
      console.error("auth-google nonce issue failed");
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

  const verifiedState = await verifyOAuthState(stateStr, stateSecret, allowedOrigins, Date.now());
  if (!verifiedState.ok) {
    return safeTextResponse(400, verifiedState.message);
  }
  const { orgId, userId, redirectUrl, nonce } = verifiedState.payload;

  // Atomically consume the one-time nonce BEFORE initiator check or token
  // exchange so concurrent callbacks cannot race and failed callbacks never
  // make a consumed state reusable.
  const nonceHash = await sha256Hex(nonce);
  const { data: consumeRes, error: consumeErr } = await supabaseAdmin.rpc(
    "consume_oauth_state_nonce",
    {
      p_nonce_hash: nonceHash,
      p_org_id: orgId,
      p_user_id: userId,
    },
  );
  if (consumeErr || !consumeRes || (consumeRes as { status?: string }).status !== "ok") {
    return safeTextResponse(400, "Invalid, expired, or already used OAuth state.");
  }

  // Re-verify the initiating user is still an active admin of the target org
  // before attaching external OAuth tokens to the shop.
  const { data: initiatorProfile, error: initProfileError } = await supabaseAdmin
    .from("users")
    .select("org_id, role, is_deleted")
    .eq("id", userId)
    .maybeSingle();

  const orgStatus = await fetchOrganizationStatus(supabaseAdmin, orgId);
  if (initProfileError || !isAuthorizedShopCaller(initiatorProfile, orgId, ["admin"], orgStatus)) {
    return safeTextResponse(403, "OAuth initiator is no longer authorized for this organization.");
  }

  try {
    const tokenRes = await fetch("https://oauth2.googleapis.com/token", {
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
    const expiryDate = Date.now() + expiresIn * 1000;

    const userInfoRes = await fetch("https://www.googleapis.com/oauth2/v2/userinfo", {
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
    const { data: saveRes, error: saveError } = await supabaseAdmin.rpc(
      "set_shop_google_integration",
      {
        p_org_id: orgId,
        p_google_email: email,
        p_google_scopes: scopes,
        p_access_token: accessToken,
        p_refresh_token: refreshToken || null,
        p_expiry_date: Math.trunc(expiryDate),
      },
    );
    if (saveError || !saveRes || (saveRes as { status?: string }).status !== "ok") {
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
    console.error("auth-google callback failed:", err instanceof Error ? err.name : "unknown_error");
    return safeTextResponse(500, "Google authentication failed.");
  }
});
