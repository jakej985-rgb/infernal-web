import 'dart:typed_data';

/// Storage backend types the platform can use. The Flutter UI never talks to a
/// provider directly; it only knows these labels and goes through the signed
/// Edge Function workflow.
enum StorageProviderType {
  cloudflareR2('cloudflare_r2', 'Cloudflare R2'),
  googleDrive('google_drive', 'Google Drive'),
  oneDrive('onedrive', 'Microsoft OneDrive'),
  s3Compatible('s3_compatible', 'S3-compatible storage');

  const StorageProviderType(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static StorageProviderType fromWire(Object? value) {
    for (final type in StorageProviderType.values) {
      if (type.wireValue == value) return type;
    }
    return StorageProviderType.cloudflareR2;
  }
}

/// Where a media object belongs in the shop.
///
/// Legacy wire values (`artist_portfolio`, `client_photo`) remain parsable so
/// older rows never crash, while the UI offers only [activeCategories]:
/// `Portfolio` and `Stencils`.
enum MediaCategory {
  portfolio('portfolio', 'Portfolio'),
  artistPortfolio('artist_portfolio', 'Artist portfolio'),
  clientPhoto('client_photo', 'Client photo'),
  appointmentImage('appointment_image', 'Stencils');

  const MediaCategory(this.wireValue, this.label);

  /// Categories shown in gallery filters and new-upload forms.
  static const List<MediaCategory> activeCategories = [
    MediaCategory.portfolio,
    MediaCategory.appointmentImage,
  ];

  final String wireValue;
  final String label;

  /// Client photos require a record ID; stencils may be uploaded untagged and
  /// tagged to an appointment later.
  bool get requiresEntityId => this == MediaCategory.clientPhoto;

  /// Whether the upload sheet should show the entity ID field.
  bool get supportsEntityId =>
      this == MediaCategory.clientPhoto ||
      this == MediaCategory.appointmentImage;

  /// Portfolio images must be stored in a connected external provider, never
  /// on platform Cloudflare R2.
  bool get requiresExternalProvider =>
      this == MediaCategory.portfolio ||
      this == MediaCategory.artistPortfolio;

  String get entityLabel => switch (this) {
    MediaCategory.clientPhoto => 'Client ID',
    MediaCategory.appointmentImage => 'Appointment ID (optional)',
    _ => 'Artist ID (optional)',
  };

  static MediaCategory fromWire(Object? value) {
    for (final category in MediaCategory.values) {
      if (category.wireValue == value) return category;
    }
    return MediaCategory.portfolio;
  }
}

/// Storage usage warning thresholds, shared by server and UI.
enum StorageWarningLevel {
  ok('ok', 'OK'),
  warning('warning', '80% used'),
  critical('critical', '90% used'),
  full('full', 'Storage full');

  const StorageWarningLevel(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static StorageWarningLevel fromWire(Object? value) {
    for (final level in StorageWarningLevel.values) {
      if (level.wireValue == value) return level;
    }
    return StorageWarningLevel.ok;
  }
}

/// Mirrors the SQL `storage_warning_level` function: 80% warns, 90% is
/// critical, and 100% (or any use at/over quota) blocks uploads.
StorageWarningLevel computeStorageWarningLevel(int usedBytes, int quotaBytes) {
  if (quotaBytes <= 0) return StorageWarningLevel.full;
  if (usedBytes >= quotaBytes) return StorageWarningLevel.full;
  final ratio = usedBytes / quotaBytes;
  if (ratio >= 0.9) return StorageWarningLevel.critical;
  if (ratio >= 0.8) return StorageWarningLevel.warning;
  return StorageWarningLevel.ok;
}

/// Error type for every media storage failure so the UI and queue can show a
/// clear message and decide whether a retry is safe.
class StorageException implements Exception {
  final String code;
  final String message;
  final int? statusCode;
  final int? quotaBytes;
  final int? usedBytes;
  final int? reservedBytes;
  final int? requestedBytes;
  final int? replaceReleaseBytes;
  final StorageWarningLevel? warningLevel;

  const StorageException({
    required this.code,
    required this.message,
    this.statusCode,
    this.quotaBytes,
    this.usedBytes,
    this.reservedBytes,
    this.requestedBytes,
    this.replaceReleaseBytes,
    this.warningLevel,
  });

  bool get isQuotaExceeded => code == 'quota_exceeded';
  bool get isUploadsDisabled => code == 'uploads_disabled';
  bool get isNetworkError =>
      code == 'network_error' || code == 'storage_unavailable';

  /// Only failures that can succeed once the connection returns are retried
  /// automatically. Validation and quota failures wait for the user.
  bool get isRetryable =>
      isNetworkError ||
      statusCode == 408 ||
      statusCode == 429 ||
      (statusCode != null && statusCode! >= 500);

  @override
  String toString() => message;
}

/// Storage usage and quota for one organization, from `storage-status`.
class StorageStatus {
  final String organizationId;
  final int quotaBytes;
  final int usedBytes;
  final int reservedBytes;
  final int remainingBytes;
  final double percentageUsed;
  final StorageWarningLevel warningLevel;
  final bool uploadsDisabled;
  final DateTime? lastReconciledAt;
  final int objectCount;
  final StorageProviderType providerType;
  final bool providerConfigured;
  final bool portfolioExternalRequired;
  final bool portfolioProviderConfigured;

  const StorageStatus({
    required this.organizationId,
    required this.quotaBytes,
    required this.usedBytes,
    required this.reservedBytes,
    required this.remainingBytes,
    required this.percentageUsed,
    required this.warningLevel,
    required this.uploadsDisabled,
    required this.lastReconciledAt,
    required this.objectCount,
    required this.providerType,
    required this.providerConfigured,
    this.portfolioExternalRequired = true,
    this.portfolioProviderConfigured = false,
  });

  factory StorageStatus.fromJson(Map<String, dynamic> json) {
    final quotaBytes = _asInt(json['storageQuotaBytes'] ?? json['quotaBytes']);
    final usedBytes = _asInt(json['storageUsedBytes'] ?? json['usedBytes']);
    final reservedBytes = _asInt(
      json['storageReservedBytes'] ?? json['reservedBytes'],
    );
    final remaining =
        json['storageRemainingBytes'] ??
        json['remainingBytes'] ??
        (quotaBytes - usedBytes - reservedBytes);
    final rawPercent = json['percentageUsed'];
    final percentage = rawPercent is num
        ? rawPercent.toDouble()
        : (quotaBytes <= 0 ? 100.0 : (usedBytes / quotaBytes) * 100);
    return StorageStatus(
      organizationId: _asString(
        json['organizationId'] ?? json['organization_id'],
      ),
      quotaBytes: quotaBytes,
      usedBytes: usedBytes,
      reservedBytes: reservedBytes,
      remainingBytes: _asInt(remaining).clamp(0, quotaBytes),
      percentageUsed: percentage.clamp(0, 100).toDouble(),
      warningLevel: json['warningLevel'] != null
          ? StorageWarningLevel.fromWire(json['warningLevel'])
          : computeStorageWarningLevel(usedBytes, quotaBytes),
      uploadsDisabled:
          (json['uploadsDisabled'] ?? json['uploads_disabled']) == true,
      lastReconciledAt: _parseTime(
        json['lastReconciledAt'] ?? json['last_reconciled_at'],
      ),
      objectCount: _asInt(json['objectCount'] ?? json['object_count']),
      providerType: StorageProviderType.fromWire(
        json['providerType'] ?? json['provider_type'],
      ),
      providerConfigured:
          (json['providerConfigured'] ?? json['provider_configured']) == true,
      portfolioExternalRequired:
          (json['portfolioExternalRequired'] ??
              json['portfolio_external_required'] ??
              true) ==
          true,
      portfolioProviderConfigured:
          (json['portfolioProviderConfigured'] ??
              json['portfolio_provider_configured']) ==
          true,
    );
  }

  /// Percentage shown in the UI with one decimal at most.
  String get percentageLabel {
    final rounded = percentageUsed.toStringAsFixed(1);
    final text = rounded.endsWith('.0')
        ? rounded.substring(0, rounded.length - 2)
        : rounded;
    return '$text%';
  }
}

/// Metadata for one stored image pair (original + thumbnail). Binaries live in
/// the storage provider, never in PostgreSQL.
class MediaObject {
  final String id;
  final String organizationId;
  final String? uploadedBy;
  final String? providerId;
  final String objectKey;
  final String originalFilename;
  final String contentType;
  final int fileSizeBytes;
  final MediaCategory mediaCategory;
  final String? entityId;
  final String? thumbnailObjectKey;
  final int thumbnailSizeBytes;
  final int totalSizeBytes;
  final int? width;
  final int? height;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final String? thumbnailUrl;
  final DateTime? thumbnailUrlExpiresAt;

  const MediaObject({
    required this.id,
    required this.organizationId,
    required this.uploadedBy,
    required this.providerId,
    required this.objectKey,
    required this.originalFilename,
    required this.contentType,
    required this.fileSizeBytes,
    required this.mediaCategory,
    required this.entityId,
    required this.thumbnailObjectKey,
    required this.thumbnailSizeBytes,
    required this.totalSizeBytes,
    required this.width,
    required this.height,
    required this.createdAt,
    required this.updatedAt,
    required this.thumbnailUrl,
    required this.thumbnailUrlExpiresAt,
  });

  factory MediaObject.fromJson(Map<String, dynamic> json) {
    final fileSize = _asInt(json['fileSizeBytes'] ?? json['file_size_bytes']);
    final thumbSize = _asInt(
      json['thumbnailSizeBytes'] ?? json['thumbnail_size_bytes'],
    );
    final rawTotal = json['totalSizeBytes'] ?? json['total_size_bytes'];
    return MediaObject(
      id: _asString(json['id']),
      organizationId: _asString(
        json['organizationId'] ?? json['organization_id'],
      ),
      uploadedBy: _asNullableString(json['uploadedBy'] ?? json['uploaded_by']),
      providerId: _asNullableString(json['providerId'] ?? json['provider_id']),
      objectKey: _asString(json['objectKey'] ?? json['object_key']),
      originalFilename: _asString(
        json['originalFilename'] ?? json['original_filename'],
      ),
      contentType: _asString(json['contentType'] ?? json['content_type']),
      fileSizeBytes: fileSize,
      mediaCategory: MediaCategory.fromWire(
        json['mediaCategory'] ?? json['media_category'],
      ),
      entityId: _asNullableString(json['entityId'] ?? json['entity_id']),
      thumbnailObjectKey: _asNullableString(
        json['thumbnailObjectKey'] ?? json['thumbnail_object_key'],
      ),
      thumbnailSizeBytes: thumbSize,
      totalSizeBytes: rawTotal == null
          ? fileSize + thumbSize
          : _asInt(rawTotal),
      width: (json['width'] as num?)?.toInt(),
      height: (json['height'] as num?)?.toInt(),
      createdAt: _parseTime(json['createdAt'] ?? json['created_at']),
      updatedAt: _parseTime(json['updatedAt'] ?? json['updated_at']),
      thumbnailUrl: _asNullableString(json['thumbnailUrl']),
      thumbnailUrlExpiresAt: _parseTime(json['thumbnailUrlExpiresAt']),
    );
  }

  /// Metadata-only JSON for the offline cache. Signed URLs are short-lived and
  /// are never persisted.
  Map<String, dynamic> toCacheJson() => {
    'id': id,
    'organizationId': organizationId,
    'uploadedBy': uploadedBy,
    'providerId': providerId,
    'objectKey': objectKey,
    'originalFilename': originalFilename,
    'contentType': contentType,
    'fileSizeBytes': fileSizeBytes,
    'mediaCategory': mediaCategory.wireValue,
    'entityId': entityId,
    'thumbnailObjectKey': thumbnailObjectKey,
    'thumbnailSizeBytes': thumbnailSizeBytes,
    'totalSizeBytes': totalSizeBytes,
    'width': width,
    'height': height,
    'createdAt': createdAt?.toIso8601String(),
    'updatedAt': updatedAt?.toIso8601String(),
  };

  factory MediaObject.fromCacheJson(Map<String, dynamic> json) =>
      MediaObject.fromJson({...json, 'thumbnailUrl': null});
}

/// Result of resizing + WebP encoding on the device.
class OptimizedImage {
  final Uint8List originalBytes;
  final Uint8List thumbnailBytes;
  final int width;
  final int height;
  final int thumbnailWidth;
  final int thumbnailHeight;
  final String contentType;

  const OptimizedImage({
    required this.originalBytes,
    required this.thumbnailBytes,
    required this.width,
    required this.height,
    required this.thumbnailWidth,
    required this.thumbnailHeight,
    required this.contentType,
  });
}

/// Signed upload authorization returned by the backend after quota
/// reservation. The client uploads with a direct HTTP PUT to these URLs.
class ReservedUpload {
  final bool alreadyCompleted;
  final String? sessionId;
  final String mediaId;
  final String? uploadUrl;
  final Map<String, String> uploadHeaders;
  final DateTime? uploadUrlExpiresAt;
  final String? thumbnailUploadUrl;
  final Map<String, String> thumbnailUploadHeaders;
  final DateTime? thumbnailUploadUrlExpiresAt;
  final DateTime? sessionExpiresAt;
  final String? objectKey;
  final String? thumbnailObjectKey;
  final MediaCategory? mediaCategory;
  final String? replacesMediaId;
  final bool idempotent;

  const ReservedUpload({
    this.alreadyCompleted = false,
    this.sessionId,
    required this.mediaId,
    this.uploadUrl,
    this.uploadHeaders = const {},
    this.uploadUrlExpiresAt,
    this.thumbnailUploadUrl,
    this.thumbnailUploadHeaders = const {},
    this.thumbnailUploadUrlExpiresAt,
    this.sessionExpiresAt,
    this.objectKey,
    this.thumbnailObjectKey,
    this.mediaCategory,
    this.replacesMediaId,
    this.idempotent = false,
  });
}

/// Result of finalizing an upload after the server verified actual object
/// sizes and content.
class FinalizedMedia {
  final String mediaId;
  final int fileSizeBytes;
  final int thumbnailSizeBytes;
  final int totalSizeBytes;
  final bool alreadyFinalized;
  final String? replacesMediaId;

  const FinalizedMedia({
    required this.mediaId,
    required this.fileSizeBytes,
    required this.thumbnailSizeBytes,
    required this.totalSizeBytes,
    required this.alreadyFinalized,
    this.replacesMediaId,
  });
}

/// Short-lived signed download URL for protected media.
class SignedMediaUrl {
  final String url;
  final DateTime? expiresAt;
  final String variant;
  final String contentType;
  final int fileSizeBytes;
  final String originalFilename;

  const SignedMediaUrl({
    required this.url,
    required this.expiresAt,
    required this.variant,
    required this.contentType,
    required this.fileSizeBytes,
    required this.originalFilename,
  });
}

/// Download variants supported by `get-download-url`.
enum MediaVariant {
  original('original'),
  thumbnail('thumbnail');

  const MediaVariant(this.wireValue);

  final String wireValue;
}

int _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}

String _asString(Object? value) => value is String ? value : '';

String? _asNullableString(Object? value) {
  if (value is String && value.isNotEmpty) return value;
  return null;
}

DateTime? _parseTime(Object? value) {
  if (value is String && value.isNotEmpty) {
    return DateTime.tryParse(value)?.toLocal();
  }
  return null;
}
