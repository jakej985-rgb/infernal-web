import 'media_models.dart';

/// Connection metadata for a shop's external-only portfolio provider.
/// Never contains access keys, secret keys, or OAuth tokens.
class PortfolioStatus {
  const PortfolioStatus({
    required this.connected,
    this.providerType,
    this.accountLabel,
    this.folderId,
    this.googleDriveOAuthAvailable = false,
    this.oneDriveOAuthAvailable = false,
  });

  static const disconnected = PortfolioStatus(connected: false);

  final bool connected;
  final StorageProviderType? providerType;
  final String? accountLabel;
  final String? folderId;
  final bool googleDriveOAuthAvailable;
  final bool oneDriveOAuthAvailable;

  factory PortfolioStatus.fromJson(Map<String, dynamic> json) {
    final oauth = json['availableOAuth'] is Map
        ? json['availableOAuth'] as Map
        : const {};
    final rawType = json['providerType'];
    return PortfolioStatus(
      connected: json['connected'] == true,
      providerType: rawType is String && rawType.isNotEmpty
          ? StorageProviderType.fromWire(rawType)
          : null,
      accountLabel: json['accountLabel'] as String?,
      folderId: json['folderId'] as String?,
      googleDriveOAuthAvailable: oauth['googleDrive'] == true,
      oneDriveOAuthAvailable: oauth['onedrive'] == true,
    );
  }
}

/// Metadata row for an image stored strictly in the shop's external provider.
class PortfolioItem {
  const PortfolioItem({
    required this.id,
    required this.organizationId,
    required this.uploadedBy,
    required this.providerType,
    required this.originalFilename,
    required this.contentType,
    required this.fileSizeBytes,
    this.title,
    this.createdAt,
  });

  final String id;
  final String organizationId;
  final String uploadedBy;
  final StorageProviderType providerType;
  final String originalFilename;
  final String contentType;
  final int fileSizeBytes;
  final String? title;
  final DateTime? createdAt;

  String get displayName =>
      (title != null && title!.trim().isNotEmpty)
          ? title!.trim()
          : originalFilename;

  factory PortfolioItem.fromJson(Map<String, dynamic> json) {
    final rawCreated = json['createdAt'];
    return PortfolioItem(
      id: json['id'] as String? ?? '',
      organizationId: json['organizationId'] as String? ?? '',
      uploadedBy: json['uploadedBy'] as String? ?? '',
      providerType: StorageProviderType.fromWire(json['providerType']),
      originalFilename: json['originalFilename'] as String? ?? 'portfolio.webp',
      contentType: json['contentType'] as String? ?? 'image/webp',
      fileSizeBytes: (json['fileSizeBytes'] as num?)?.toInt() ?? 0,
      title: json['title'] as String?,
      createdAt: rawCreated is String ? DateTime.tryParse(rawCreated) : null,
    );
  }
}
