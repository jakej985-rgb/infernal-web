// Google Drive portfolio adapter using minimal `drive.file` scope.
// Uses an app-managed folder inside the shop's own Google Drive so zero
// portfolio bytes ever touch platform Cloudflare R2 or public Google links.

import {
  buildPortfolioFileName,
  buildPortfolioFolderSegments,
  encodeBase64,
  extensionForContentType,
} from "./security.ts";
import { PortfolioAdapterError } from "./types.ts";
import type {
  ExternalPortfolioProvider,
  FetchLike,
  GoogleDrivePortfolioConfig,
  OAuthClientCredentials,
  PortfolioDownloadedImage,
  PortfolioTestResult,
  PortfolioUploadInput,
  PortfolioUploadResult,
} from "./types.ts";

const DRIVE_FOLDER_MIME = "application/vnd.google-apps.folder";
const SAFE_DRIVE_ID_REGEX = /^[A-Za-z0-9_-]{4,256}$/;

function assertDriveId(id: string): string {
  const trimmed = id.trim();
  if (!SAFE_DRIVE_ID_REGEX.test(trimmed)) {
    throw new PortfolioAdapterError("Invalid Google Drive file ID.", 400, "invalid_object_key");
  }
  return trimmed;
}

function escapeDriveQueryValue(value: string): string {
  return value.replaceAll("\\", "\\\\").replaceAll("'", "\\'");
}

export class GoogleDrivePortfolioAdapter implements ExternalPortfolioProvider {
  readonly providerType = "google_drive" as const;
  private readonly config: GoogleDrivePortfolioConfig;
  private readonly oauth: OAuthClientCredentials;
  private readonly fetchFn: FetchLike;
  private cachedAccessToken: string | null = null;

  constructor(
    config: GoogleDrivePortfolioConfig,
    oauth: OAuthClientCredentials,
    fetchFn: FetchLike = fetch,
  ) {
    if (!config.refreshToken.trim()) {
      throw new PortfolioAdapterError(
        "Google Drive refresh token is missing; reconnect the provider.",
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
    const res = await this.fetchFn("https://oauth2.googleapis.com/token", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        client_id: this.oauth.clientId,
        client_secret: this.oauth.clientSecret,
        refresh_token: this.config.refreshToken,
        grant_type: "refresh_token",
      }),
    });
    if (!res.ok) {
      throw new PortfolioAdapterError(
        "Google Drive authorization expired; reconnect Google Drive in Integrations.",
        401,
        "reconnect_required",
      );
    }
    const data = await res.json();
    const token = typeof data.access_token === "string" ? data.access_token : "";
    if (!token) {
      throw new PortfolioAdapterError("Google Drive token response was empty.", 502, "external_auth_failed");
    }
    this.cachedAccessToken = token;
    return token;
  }

  private async findOrCreateFolder(
    folderName: string,
    parentId: string | null,
    token: string,
  ): Promise<string> {
    const clauses = [
      `name = '${escapeDriveQueryValue(folderName)}'`,
      `mimeType = '${DRIVE_FOLDER_MIME}'`,
      "trashed = false",
    ];
    if (parentId) {
      clauses.push(`'${escapeDriveQueryValue(parentId)}' in parents`);
    }
    const q = encodeURIComponent(clauses.join(" and "));
    const lookupRes = await this.fetchFn(
      `https://www.googleapis.com/drive/v3/files?q=${q}&fields=files(id,name)&pageSize=1`,
      { headers: { Authorization: `Bearer ${token}` } },
    );
    if (lookupRes.ok) {
      const found = await lookupRes.json();
      const firstId = Array.isArray(found?.files) && typeof found.files[0]?.id === "string"
        ? found.files[0].id
        : "";
      if (SAFE_DRIVE_ID_REGEX.test(firstId)) {
        return firstId;
      }
    }

    const createPayload: Record<string, unknown> = {
      name: folderName,
      mimeType: DRIVE_FOLDER_MIME,
    };
    if (parentId) {
      createPayload.parents = [parentId];
    }
    const res = await this.fetchFn("https://www.googleapis.com/drive/v3/files?fields=id", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(createPayload),
    });
    if (!res.ok) {
      throw new PortfolioAdapterError(
        `Failed to create Google Drive portfolio folder (${res.status}).`,
        502,
        "external_folder_failed",
      );
    }
    const data = await res.json();
    const folderId = typeof data.id === "string" ? data.id : "";
    if (!SAFE_DRIVE_ID_REGEX.test(folderId)) {
      throw new PortfolioAdapterError("Google Drive returned an invalid folder ID.", 502, "external_folder_failed");
    }
    return folderId;
  }

  private async ensureFolder(orgId: string, token: string): Promise<string> {
    if (this.config.folderId && SAFE_DRIVE_ID_REGEX.test(this.config.folderId)) {
      return this.config.folderId;
    }
    return await this.findOrCreateFolder(`Infernal Portfolio - ${orgId}`, null, token);
  }

  private async ensureNestedFolder(
    rootFolderId: string,
    segments: string[],
    token: string,
  ): Promise<string> {
    let parentId = rootFolderId;
    for (const segment of segments) {
      parentId = await this.findOrCreateFolder(segment, parentId, token);
    }
    return parentId;
  }

  async testConnection(): Promise<PortfolioTestResult> {
    const token = await this.accessToken();
    const res = await this.fetchFn(
      "https://www.googleapis.com/drive/v3/about?fields=user(emailAddress),storageQuota(limit,usage,usageInDrive)",
      { headers: { Authorization: `Bearer ${token}` } },
    );
    if (!res.ok) {
      throw new PortfolioAdapterError(
        `Google Drive check failed (${res.status}).`,
        res.status === 401 ? 401 : 502,
        "external_probe_failed",
      );
    }
    const data = await res.json();
    const email = typeof data?.user?.emailAddress === "string"
      ? data.user.emailAddress
      : this.config.accountEmail || "Google Drive";
    const sq = data?.storageQuota;
    const rawLimit = sq?.limit !== undefined ? Number(sq.limit) : NaN;
    const rawUsage = sq?.usage !== undefined ? Number(sq.usage) : NaN;
    const totalBytes = Number.isFinite(rawLimit) && rawLimit >= 0 ? Math.trunc(rawLimit) : null;
    const usedBytes = Number.isFinite(rawUsage) && rawUsage >= 0 ? Math.trunc(rawUsage) : null;
    const remainingBytes = totalBytes !== null && usedBytes !== null
      ? Math.max(0, totalBytes - usedBytes)
      : null;
    return {
      accountLabel: email,
      folderId: this.config.folderId,
      quota: { totalBytes, usedBytes, remainingBytes },
    };
  }

  async upload(input: PortfolioUploadInput): Promise<PortfolioUploadResult> {
    const token = await this.accessToken();
    const rootFolderId = await this.ensureFolder(input.orgId, token);
    const segments = buildPortfolioFolderSegments({
      clientId: input.clientId,
      clientName: input.clientName,
      assetType: input.assetType,
    });
    const targetFolderId = await this.ensureNestedFolder(rootFolderId, segments, token);
    const ext = extensionForContentType(input.contentType);
    const displayFileName = buildPortfolioFileName({
      id: input.id,
      clientId: input.clientId,
      clientName: input.clientName,
      title: input.title,
      uploadDate: input.uploadDate,
      ext,
    });
    const boundary = `infernal_${input.id.replaceAll("-", "")}`;
    const metadata = JSON.stringify({
      name: displayFileName,
      parents: [targetFolderId],
    });
    const base64Body = encodeBase64(input.bytes);
    const body =
      `--${boundary}\r\n` +
      `Content-Type: application/json; charset=UTF-8\r\n\r\n` +
      `${metadata}\r\n` +
      `--${boundary}\r\n` +
      `Content-Type: ${input.contentType}\r\n` +
      `Content-Transfer-Encoding: base64\r\n\r\n` +
      `${base64Body}\r\n` +
      `--${boundary}--\r\n`;

    const res = await this.fetchFn(
      "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id",
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${token}`,
          "Content-Type": `multipart/related; boundary=${boundary}`,
        },
        body,
      },
    );
    if (!res.ok) {
      throw new PortfolioAdapterError(
        `Failed to upload portfolio image to Google Drive (${res.status}).`,
        502,
        "external_upload_failed",
      );
    }
    const data = await res.json();
    const fileId = typeof data.id === "string" ? data.id : "";
    return {
      externalObjectId: assertDriveId(fileId),
      folderId: rootFolderId,
    };
  }

  async download(externalObjectId: string): Promise<PortfolioDownloadedImage> {
    const fileId = assertDriveId(externalObjectId);
    const token = await this.accessToken();
    const res = await this.fetchFn(
      `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(fileId)}?alt=media`,
      { headers: { Authorization: `Bearer ${token}` } },
    );
    if (res.status === 404) {
      throw new PortfolioAdapterError("Portfolio image not found in Google Drive.", 404, "not_found");
    }
    if (!res.ok) {
      throw new PortfolioAdapterError(
        `Failed to load portfolio image from Google Drive (${res.status}).`,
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
    const fileId = assertDriveId(externalObjectId);
    const token = await this.accessToken();
    const res = await this.fetchFn(
      `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(fileId)}`,
      {
        method: "DELETE",
        headers: { Authorization: `Bearer ${token}` },
      },
    );
    if (res.status === 404) return;
    if (!res.ok) {
      throw new PortfolioAdapterError(
        `Failed to delete portfolio image from Google Drive (${res.status}).`,
        502,
        "external_delete_failed",
      );
    }
  }
}
