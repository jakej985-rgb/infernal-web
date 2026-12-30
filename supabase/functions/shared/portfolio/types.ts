// Shared contracts for external-only shop portfolio storage adapters.
// Portfolio bytes live exclusively in the shop's connected external provider
// (BYO S3/R2, Google Drive, or Microsoft OneDrive) — never on platform R2.

export type ExternalPortfolioProviderType =
  | "s3_compatible"
  | "google_drive"
  | "onedrive";

export type PortfolioImageContentType =
  | "image/webp"
  | "image/jpeg"
  | "image/png";

export type PortfolioAssetType = "portfolio" | "stencil";

export const MAX_PORTFOLIO_UPLOAD_BYTES = 8 * 1024 * 1024; // 8 MiB

export type FetchLike = (
  input: RequestInfo | URL,
  init?: RequestInit,
) => Promise<Response>;

export type S3PortfolioConfig = {
  kind: "s3_compatible";
  endpoint: string;
  region: string;
  bucket: string;
  prefix: string;
  accessKeyId: string;
  secretAccessKey: string;
};

export type GoogleDrivePortfolioConfig = {
  kind: "google_drive";
  refreshToken: string;
  folderId?: string;
  accountEmail?: string;
};

export type OneDrivePortfolioConfig = {
  kind: "onedrive";
  refreshToken: string;
  folderName?: string;
  accountEmail?: string;
};

export type ExternalPortfolioConfig =
  | S3PortfolioConfig
  | GoogleDrivePortfolioConfig
  | OneDrivePortfolioConfig;

export type OAuthClientCredentials = {
  clientId: string;
  clientSecret: string;
};

export type PortfolioUploadInput = {
  id: string;
  orgId: string;
  filename: string;
  contentType: PortfolioImageContentType;
  bytes: Uint8Array;
  clientId?: string | null;
  clientName?: string | null;
  assetType?: PortfolioAssetType;
  title?: string | null;
  uploadDate?: string; // YYYY-MM-DD (UTC)
};

export type PortfolioUploadResult = {
  externalObjectId: string;
  folderId?: string;
};

export type PortfolioDownloadedImage = {
  bytes: Uint8Array;
  contentType: string;
};

export type PortfolioQuota = {
  totalBytes: number | null;
  usedBytes: number | null;
  remainingBytes: number | null;
};

export type PortfolioTestResult = {
  accountLabel: string;
  folderId?: string;
  quota?: PortfolioQuota;
};

export interface ExternalPortfolioProvider {
  readonly providerType: ExternalPortfolioProviderType;
  testConnection(): Promise<PortfolioTestResult>;
  upload(input: PortfolioUploadInput): Promise<PortfolioUploadResult>;
  download(externalObjectId: string): Promise<PortfolioDownloadedImage>;
  deleteObject(externalObjectId: string): Promise<void>;
}

export class PortfolioAdapterError extends Error {
  readonly status: number;
  readonly code: string;

  constructor(message: string, status = 502, code = "external_provider_error") {
    super(message);
    this.name = "PortfolioAdapterError";
    this.status = status;
    this.code = code;
  }
}
