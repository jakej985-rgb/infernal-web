// Microsoft OneDrive portfolio adapter using Graph `Files.ReadWrite.AppFolder`.
// Keeps 100% of portfolio files inside the shop's own OneDrive app folder.

import {
  buildPortfolioFileName,
  buildPortfolioFolderSegments,
  extensionForContentType,
} from "./security.ts";
import { PortfolioAdapterError } from "./types.ts";
import type {
  ExternalPortfolioProvider,
  FetchLike,
  OAuthClientCredentials,
  OneDrivePortfolioConfig,
  PortfolioDownloadedImage,
  PortfolioTestResult,
  PortfolioUploadInput,
  PortfolioUploadResult,
} from "./types.ts";

const SAFE_ONEDRIVE_ID_REGEX = /^[A-Za-z0-9!_-]{4,256}$/;

function assertOneDriveId(id: string): string {
  const trimmed = id.trim();
  if (!SAFE_ONEDRIVE_ID_REGEX.test(trimmed)) {
    throw new PortfolioAdapterError("Invalid OneDrive item ID.", 400, "invalid_object_key");
  }
  return trimmed;
}

export class OneDrivePortfolioAdapter implements ExternalPortfolioProvider {
  readonly providerType = "onedrive" as const;
  private readonly config: OneDrivePortfolioConfig;
  private readonly oauth: OAuthClientCredentials;
  private readonly fetchFn: FetchLike;
  private cachedAccessToken: string | null = null;

  constructor(
    config: OneDrivePortfolioConfig,
    oauth: OAuthClientCredentials,
    fetchFn: FetchLike = fetch,
  ) {
    if (!config.refreshToken.trim()) {
      throw new PortfolioAdapterError(
        "Microsoft OneDrive refresh token is missing; reconnect the provider.",
        401,
        "reconnect_required",
      );
    }
    this.config = config;
    this.oauth = oauth;
    this.fetchFn = fetchFn;
  }

  private async accessToken(): Promise<string> {
    if (this.cachedAccessToken) return this.cachedAccessToken;
    const res = await this.fetchFn(
      "https://login.microsoftonline.com/common/oauth2/v2.0/token",
      {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({
          client_id: this.oauth.clientId,
          client_secret: this.oauth.clientSecret,
          refresh_token: this.config.refreshToken,
          grant_type: "refresh_token",
          scope: "offline_access User.Read Files.ReadWrite.AppFolder",
        }),
      },
    );
    if (!res.ok) {
      throw new PortfolioAdapterError(
        "OneDrive authorization expired; reconnect Microsoft OneDrive in Integrations.",
        401,
        "reconnect_required",
      );
    }
    const data = await res.json();
    const token = typeof data.access_token === "string" ? data.access_token : "";
    if (!token) {
      throw new PortfolioAdapterError("OneDrive token response was empty.", 502, "external_auth_failed");
    }
    this.cachedAccessToken = token;
    return token;
  }

  async testConnection(): Promise<PortfolioTestResult> {
    const token = await this.accessToken();
    const [meRes, driveRes] = await Promise.all([
      this.fetchFn("https://graph.microsoft.com/v1.0/me?$select=mail,userPrincipalName", {
        headers: { Authorization: `Bearer ${token}` },
      }),
      this.fetchFn("https://graph.microsoft.com/v1.0/me/drive?$select=id,quota", {
        headers: { Authorization: `Bearer ${token}` },
      }),
    ]);
    let quota = {
      totalBytes: null as number | null,
      usedBytes: null as number | null,
      remainingBytes: null as number | null,
    };
    if (driveRes.ok) {
      const drive = await driveRes.json();
      const q = drive?.quota;
      const rawTotal = q?.total !== undefined ? Number(q.total) : NaN;
      const rawUsed = q?.used !== undefined ? Number(q.used) : NaN;
      const rawRemaining = q?.remaining !== undefined ? Number(q.remaining) : NaN;
      const totalBytes = Number.isFinite(rawTotal) && rawTotal >= 0 ? Math.trunc(rawTotal) : null;
      const usedBytes = Number.isFinite(rawUsed) && rawUsed >= 0 ? Math.trunc(rawUsed) : null;
      const remainingBytes = Number.isFinite(rawRemaining) && rawRemaining >= 0
        ? Math.trunc(rawRemaining)
        : (totalBytes !== null && usedBytes !== null ? Math.max(0, totalBytes - usedBytes) : null);
      quota = { totalBytes, usedBytes, remainingBytes };
    } else {
      const appRootRes = await this.fetchFn(
        "https://graph.microsoft.com/v1.0/me/drive/special/approot?$select=id,name",
        { headers: { Authorization: `Bearer ${token}` } },
      );
      if (!appRootRes.ok) {
        throw new PortfolioAdapterError(
          `OneDrive AppFolder probe failed (${appRootRes.status}).`,
          appRootRes.status === 401 ? 401 : 502,
          "external_probe_failed",
        );
      }
    }
    const me = meRes.ok ? await meRes.json() : {};
    const email = (typeof me?.mail === "string" && me.mail) ||
      (typeof me?.userPrincipalName === "string" && me.userPrincipalName) ||
      this.config.accountEmail ||
      "Microsoft OneDrive";
    return {
      accountLabel: email,
      folderId: this.config.folderName,
      quota,
    };
  }

  async upload(input: PortfolioUploadInput): Promise<PortfolioUploadResult> {
    const token = await this.accessToken();
    const ext = extensionForContentType(input.contentType);
    const folder = (this.config.folderName || input.orgId).replace(/[^A-Za-z0-9_-]/g, "_");
    const segments = buildPortfolioFolderSegments({
      clientId: input.clientId,
      clientName: input.clientName,
      assetType: input.assetType,
    });
    const fileName = buildPortfolioFileName({
      id: input.id,
      clientId: input.clientId,
      clientName: input.clientName,
      title: input.title,
      uploadDate: input.uploadDate,
      ext,
    });
    const encodedPath = [folder, ...segments, fileName].map(encodeURIComponent).join("/");
    const res = await this.fetchFn(
      `https://graph.microsoft.com/v1.0/me/drive/special/approot:/${encodedPath}:/content`,
      {
        method: "PUT",
        headers: {
          Authorization: `Bearer ${token}`,
          "Content-Type": input.contentType,
        },
        body: input.bytes as unknown as BodyInit,
      },
    );
    if (!res.ok) {
      throw new PortfolioAdapterError(
        `Failed to upload portfolio image to OneDrive (${res.status}).`,
        502,
        "external_upload_failed",
      );
    }
    const data = await res.json();
    const itemId = typeof data?.id === "string" ? data.id : "";
    return {
      externalObjectId: assertOneDriveId(itemId),
      folderId: folder,
    };
  }

  async download(externalObjectId: string): Promise<PortfolioDownloadedImage> {
    const itemId = assertOneDriveId(externalObjectId);
    const token = await this.accessToken();
    const res = await this.fetchFn(
      `https://graph.microsoft.com/v1.0/me/drive/items/${encodeURIComponent(itemId)}/content`,
      { headers: { Authorization: `Bearer ${token}` } },
    );
    if (res.status === 404) {
      throw new PortfolioAdapterError("Portfolio image not found in OneDrive.", 404, "not_found");
    }
    if (!res.ok) {
      throw new PortfolioAdapterError(
        `Failed to load portfolio image from OneDrive (${res.status}).`,
        502,
        "external_download_failed",
      );
    }
    const bytes = new Uint8Array(await res.arrayBuffer());
    const contentType = res.headers.get("content-type")?.split(";")[0]?.trim() ||
      "application/octet-stream";
    return { bytes, contentType };
  }

  async deleteObject(externalObjectId: string): Promise<void> {
    const itemId = assertOneDriveId(externalObjectId);
    const token = await this.accessToken();
    const res = await this.fetchFn(
      `https://graph.microsoft.com/v1.0/me/drive/items/${encodeURIComponent(itemId)}`,
      {
        method: "DELETE",
        headers: { Authorization: `Bearer ${token}` },
      },
    );
    if (res.status === 404) return;
    if (!res.ok) {
      throw new PortfolioAdapterError(
        `Failed to delete portfolio image from OneDrive (${res.status}).`,
        502,
        "external_delete_failed",
      );
    }
  }
}
