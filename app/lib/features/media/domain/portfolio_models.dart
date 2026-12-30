import 'media_models.dart';

/// One connected external-only portfolio provider (BYO S3/R2, Google Drive,
/// or Microsoft OneDrive) plus cached external drive quota & app-tracked usage.
/// Never contains access keys, secret keys, or OAuth tokens.
class PortfolioProviderConnection {
  const PortfolioProviderConnection({
    required this.id,
    required this.providerType,
    this.accountLabel,
    this.folderId,
    this.isDefault = false,
    this.portfolioBytesUsed = 0,
    this.portfolioItemCount = 0,
    this.quotaTotalBytes,
    this.quotaUsedBytes,
    this.quotaRemainingBytes,
    this.quotaCheckedAt,
  });

  final String id;
  final StorageProviderType providerType;
  final String? accountLabel;
  final String? folderId;
  final bool isDefault;
  final int portfolioBytesUsed;
  final int portfolioItemCount;
  final int? quotaTotalBytes;
  final int? quotaUsedBytes;
  final int? quotaRemainingBytes;
  final DateTime? quotaCheckedAt;

  bool get hasDriveQuota =>
      quotaTotalBytes != null && quotaTotalBytes! > 0 && quotaUsedBytes != null;

  double? get quotaUsedRatio =>
      hasDriveQuota ? (quotaUsedBytes! / quotaTotalBytes!).clamp(0.0, 1.0) : null;

  String get displayLabel {
    final label = accountLabel?.trim();
    if (label != null && label.isNotEmpty) {
      return '${providerType.label} ($label)';
    }
    return providerType.label;
  }

  factory PortfolioProviderConnection.fromJson(Map<String, dynamic> json) {
    final rawChecked = json['quotaCheckedAt'];
    return PortfolioProviderConnection(
      id: json['id'] as String? ?? '',
      providerType: StorageProviderType.fromWire(json['providerType']),
      accountLabel: json['accountLabel'] as String?,
      folderId: json['folderId'] as String?,
      isDefault: json['isDefault'] == true,
      portfolioBytesUsed: (json['portfolioBytesUsed'] as num?)?.toInt() ?? 0,
      portfolioItemCount: (json['portfolioItemCount'] as num?)?.toInt() ?? 0,
      quotaTotalBytes: (json['quotaTotalBytes'] as num?)?.toInt(),
      quotaUsedBytes: (json['quotaUsedBytes'] as num?)?.toInt(),
      quotaRemainingBytes: (json['quotaRemainingBytes'] as num?)?.toInt(),
      quotaCheckedAt:
          rawChecked is String ? DateTime.tryParse(rawChecked) : null,
    );
  }
}

/// Aggregate portfolio usage across all connected external providers.
class PortfolioStorageTotals {
  const PortfolioStorageTotals({
    this.connectedCount = 0,
    this.portfolioBytesUsed = 0,
    this.portfolioItemCount = 0,
  });

  final int connectedCount;
  final int portfolioBytesUsed;
  final int portfolioItemCount;

  factory PortfolioStorageTotals.fromJson(Map<String, dynamic> json) {
    return PortfolioStorageTotals(
      connectedCount: (json['connectedCount'] as num?)?.toInt() ?? 0,
      portfolioBytesUsed: (json['portfolioBytesUsed'] as num?)?.toInt() ?? 0,
      portfolioItemCount: (json['portfolioItemCount'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Connection metadata for all external-only portfolio providers of a shop.
class PortfolioStatus {
  const PortfolioStatus({
    required this.connected,
    this.providerType,
    this.accountLabel,
    this.folderId,
    this.googleDriveOAuthAvailable = false,
    this.oneDriveOAuthAvailable = false,
    this.providers = const [],
    this.totals = const PortfolioStorageTotals(),
  });

  static const disconnected = PortfolioStatus(connected: false);

  final bool connected;
  final StorageProviderType? providerType;
  final String? accountLabel;
  final String? folderId;
  final bool googleDriveOAuthAvailable;
  final bool oneDriveOAuthAvailable;
  final List<PortfolioProviderConnection> providers;
  final PortfolioStorageTotals totals;

  PortfolioProviderConnection? get defaultProvider {
    for (final p in providers) {
      if (p.isDefault) return p;
    }
    return providers.isEmpty ? null : providers.first;
  }

  factory PortfolioStatus.fromJson(Map<String, dynamic> json) {
    final oauth = json['availableOAuth'] is Map
        ? json['availableOAuth'] as Map
        : const {};
    final rawType = json['providerType'];
    final rawProviders = json['providers'];
    final providers = rawProviders is List
        ? rawProviders
              .whereType<Map<String, dynamic>>()
              .map(PortfolioProviderConnection.fromJson)
              .toList()
        : const <PortfolioProviderConnection>[];
    final rawTotals = json['totals'];
    final totals = rawTotals is Map<String, dynamic>
        ? PortfolioStorageTotals.fromJson(rawTotals)
        : PortfolioStorageTotals(connectedCount: providers.length);
    return PortfolioStatus(
      connected: json['connected'] == true || providers.isNotEmpty,
      providerType: rawType is String && rawType.isNotEmpty
          ? StorageProviderType.fromWire(rawType)
          : (providers.isNotEmpty ? providers.first.providerType : null),
      accountLabel: json['accountLabel'] as String? ??
          (providers.isNotEmpty ? providers.first.accountLabel : null),
      folderId: json['folderId'] as String? ??
          (providers.isNotEmpty ? providers.first.folderId : null),
      googleDriveOAuthAvailable: oauth['googleDrive'] == true,
      oneDriveOAuthAvailable: oauth['onedrive'] == true,
      providers: providers,
      totals: totals,
    );
  }
}

/// Metadata row for an image stored strictly in a connected external provider.
class PortfolioItem {
  const PortfolioItem({
    required this.id,
    required this.organizationId,
    required this.uploadedBy,
    this.providerConnectionId,
    required this.providerType,
    this.clientId,
    this.clientName,
    this.assetType = 'portfolio',
    required this.originalFilename,
    required this.contentType,
    required this.fileSizeBytes,
    this.title,
    this.createdAt,
  });

  final String id;
  final String organizationId;
  final String uploadedBy;
  final String? providerConnectionId;
  final StorageProviderType providerType;
  final String? clientId;
  final String? clientName;
  final String assetType;
  final String originalFilename;
  final String contentType;
  final int fileSizeBytes;
  final String? title;
  final DateTime? createdAt;

  bool get isStencil => assetType == 'stencil';

  String get displayName =>
      (title != null && title!.trim().isNotEmpty)
          ? title!.trim()
          : originalFilename;

  factory PortfolioItem.fromJson(Map<String, dynamic> json) {
    final rawCreated = json['createdAt'];
    final rawType = (json['assetType'] as String?)?.trim().toLowerCase();
    return PortfolioItem(
      id: json['id'] as String? ?? '',
      organizationId: json['organizationId'] as String? ?? '',
      uploadedBy: json['uploadedBy'] as String? ?? '',
      providerConnectionId: json['providerConnectionId'] as String?,
      providerType: StorageProviderType.fromWire(json['providerType']),
      clientId: json['clientId'] as String?,
      clientName: json['clientName'] as String?,
      assetType: rawType == 'stencil' ? 'stencil' : 'portfolio',
      originalFilename: json['originalFilename'] as String? ?? 'portfolio.webp',
      contentType: json['contentType'] as String? ?? 'image/webp',
      fileSizeBytes: (json['fileSizeBytes'] as num?)?.toInt() ?? 0,
      title: json['title'] as String?,
      createdAt: rawCreated is String ? DateTime.tryParse(rawCreated) : null,
    );
  }
}
