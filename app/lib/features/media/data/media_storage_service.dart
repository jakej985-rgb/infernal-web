import '../domain/media_models.dart';
import 'media_edge_api.dart';

/// Provider-agnostic media storage contract used by the Flutter UI and the
/// offline queue. Implementing providers only differ in how the backend signs
/// upload/download URLs; the UI stays free of R2 details.
abstract class MediaStorageProvider {
  StorageProviderType get providerType;

  Future<StorageStatus> storageStatus();

  Future<ReservedUpload> requestUpload({
    required String idempotencyKey,
    required MediaCategory category,
    String? entityId,
    required String filename,
    required int fileSizeBytes,
    required int thumbnailSizeBytes,
    int? width,
    int? height,
    String? replacesMediaId,
  });

  Future<FinalizedMedia> finalizeUpload(String sessionId);

  Future<void> abortUpload(String sessionId, {String? reason});

  Future<List<MediaObject>> listMedia({
    int limit = 100,
    int offset = 0,
    MediaCategory? category,
  });

  Future<SignedMediaUrl> getDownloadUrl(
    String mediaId, {
    MediaVariant variant = MediaVariant.original,
  });

  Future<void> tagMedia(String mediaId, {String? entityId});

  Future<void> deleteMedia(String mediaId);
}

/// Talks to the `media-storage` Edge Function, which owns all provider
/// credentials and signs upload/download URLs server-side.
class EdgeMediaStorageProvider implements MediaStorageProvider {
  EdgeMediaStorageProvider({
    required MediaEdgeApi api,
    required this.providerType,
  }) : _api = api;

  final MediaEdgeApi _api;

  @override
  final StorageProviderType providerType;

  Future<Map<String, dynamic>> _call(
    String action,
    Map<String, dynamic> body,
  ) async {
    try {
      return await _api.invoke(action, body);
    } on StorageException {
      rethrow;
    } catch (error) {
      throw StorageException(
        code: 'invalid_response',
        message: 'The storage service returned an unexpected response: $error',
      );
    }
  }

  @override
  Future<StorageStatus> storageStatus() async {
    final json = await _call('storage-status', const {});
    return StorageStatus.fromJson(_requireMap(json));
  }

  @override
  Future<ReservedUpload> requestUpload({
    required String idempotencyKey,
    required MediaCategory category,
    String? entityId,
    required String filename,
    required int fileSizeBytes,
    required int thumbnailSizeBytes,
    int? width,
    int? height,
    String? replacesMediaId,
  }) async {
    final json = await _call('request-upload', {
      'idempotencyKey': idempotencyKey,
      'category': category.wireValue,
      if (entityId != null && entityId.trim().isNotEmpty)
        'entityId': entityId.trim(),
      'originalFilename': filename,
      'contentType': 'image/webp',
      'thumbnailContentType': 'image/webp',
      'fileSizeBytes': fileSizeBytes,
      'thumbnailSizeBytes': thumbnailSizeBytes,
      'width': ?width,
      'height': ?height,
      'replacesMediaId': ?replacesMediaId,
    });

    final mediaId = json['mediaId'];
    if (mediaId is! String || mediaId.isEmpty) {
      throw const StorageException(
        code: 'invalid_response',
        message: 'The storage service did not return an upload authorization.',
      );
    }
    if (json['status'] == 'completed' || json['alreadyUploaded'] == true) {
      return ReservedUpload(alreadyCompleted: true, mediaId: mediaId);
    }
    final uploadUrl = json['uploadUrl'];
    final thumbUrl = json['thumbnailUploadUrl'];
    final sessionId = json['sessionId'];
    if (uploadUrl is! String ||
        uploadUrl.isEmpty ||
        thumbUrl is! String ||
        thumbUrl.isEmpty ||
        sessionId is! String ||
        sessionId.isEmpty) {
      throw const StorageException(
        code: 'invalid_response',
        message: 'The storage service did not return signed upload URLs.',
      );
    }
    return ReservedUpload(
      sessionId: sessionId,
      mediaId: mediaId,
      uploadUrl: uploadUrl,
      uploadHeaders: _stringMap(json['uploadHeaders'], {
        'Content-Type': 'image/webp',
      }),
      uploadUrlExpiresAt: DateTime.tryParse('${json['uploadUrlExpiresAt']}'),
      thumbnailUploadUrl: thumbUrl,
      thumbnailUploadHeaders: _stringMap(json['thumbnailUploadHeaders'], {
        'Content-Type': 'image/webp',
      }),
      thumbnailUploadUrlExpiresAt: DateTime.tryParse(
        '${json['thumbnailUploadUrlExpiresAt']}',
      ),
      sessionExpiresAt: DateTime.tryParse('${json['sessionExpiresAt']}'),
      objectKey: json['objectKey'] as String?,
      thumbnailObjectKey: json['thumbnailObjectKey'] as String?,
      mediaCategory: json['mediaCategory'] is String
          ? MediaCategory.fromWire(json['mediaCategory'])
          : category,
      replacesMediaId: json['replacesMediaId'] as String?,
      idempotent: json['idempotent'] == true,
    );
  }

  @override
  Future<FinalizedMedia> finalizeUpload(String sessionId) async {
    final json = await _call('finalize-upload', {'sessionId': sessionId});
    final mediaId = json['mediaId'];
    if (mediaId is! String || mediaId.isEmpty) {
      throw const StorageException(
        code: 'invalid_response',
        message: 'The storage service did not confirm the saved image.',
      );
    }
    return FinalizedMedia(
      mediaId: mediaId,
      fileSizeBytes: _int(json['fileSizeBytes']),
      thumbnailSizeBytes: _int(json['thumbnailSizeBytes']),
      totalSizeBytes: _int(json['totalSizeBytes']),
      alreadyFinalized: json['alreadyFinalized'] == true,
      replacesMediaId: json['replacesMediaId'] as String?,
    );
  }

  @override
  Future<void> abortUpload(String sessionId, {String? reason}) async {
    await _call('abort-upload', {'sessionId': sessionId, 'reason': ?reason});
  }

  @override
  Future<List<MediaObject>> listMedia({
    int limit = 100,
    int offset = 0,
    MediaCategory? category,
  }) async {
    final json = await _call('list-media', {
      'limit': limit,
      'offset': offset,
      if (category != null) 'category': category.wireValue,
    });
    final raw = json['media'];
    if (raw is! List) {
      throw const StorageException(
        code: 'invalid_response',
        message: 'The storage service returned an unexpected media list.',
      );
    }
    final items = <MediaObject>[];
    for (final entry in raw) {
      if (entry is Map) {
        items.add(MediaObject.fromJson(Map<String, dynamic>.from(entry)));
      }
    }
    return items;
  }

  @override
  Future<SignedMediaUrl> getDownloadUrl(
    String mediaId, {
    MediaVariant variant = MediaVariant.original,
  }) async {
    final json = await _call('get-download-url', {
      'mediaId': mediaId,
      'variant': variant.wireValue,
    });
    final url = json['url'];
    if (url is! String || url.isEmpty) {
      throw const StorageException(
        code: 'invalid_response',
        message: 'The storage service did not return a download link.',
      );
    }
    return SignedMediaUrl(
      url: url,
      expiresAt: DateTime.tryParse('${json['expiresAt']}'),
      variant: json['variant'] as String? ?? variant.wireValue,
      contentType: json['contentType'] as String? ?? 'image/webp',
      fileSizeBytes: _int(json['fileSizeBytes']),
      originalFilename: json['originalFilename'] as String? ?? '',
    );
  }

  @override
  Future<void> tagMedia(String mediaId, {String? entityId}) async {
    final trimmed = entityId?.trim();
    await _call('tag-media', {
      'mediaId': mediaId,
      'entityId': (trimmed == null || trimmed.isEmpty) ? null : trimmed,
    });
  }

  @override
  Future<void> deleteMedia(String mediaId) async {
    await _call('delete-media', {'mediaId': mediaId});
  }
}

/// Maps a stored provider type to an implementation. Future providers (Google
/// Drive, OneDrive) are added here plus a backend adapter; unsupported types
/// fail clearly instead of pretending to work.
class MediaStorageProviderRegistry {
  MediaStorageProviderRegistry({
    required MediaEdgeApi api,
    Map<StorageProviderType, MediaStorageProvider Function()>? factories,
  }) : _factories = factories ?? defaultFactories(api);

  final Map<StorageProviderType, MediaStorageProvider Function()> _factories;

  static Map<StorageProviderType, MediaStorageProvider Function()>
  defaultFactories(MediaEdgeApi api) => {
    StorageProviderType.cloudflareR2: () => EdgeMediaStorageProvider(
      api: api,
      providerType: StorageProviderType.cloudflareR2,
    ),
    StorageProviderType.s3Compatible: () => EdgeMediaStorageProvider(
      api: api,
      providerType: StorageProviderType.s3Compatible,
    ),
  };

  bool supports(StorageProviderType type) => _factories.containsKey(type);

  MediaStorageProvider resolve(StorageProviderType type) {
    final factory = _factories[type];
    if (factory == null) {
      throw StorageException(
        code: 'provider_unsupported',
        message:
            '${type.label} storage is not available yet. Use Cloudflare R2 or an S3-compatible provider.',
      );
    }
    return factory();
  }
}

/// High-level service used by the UI and the upload queue. It first reads the
/// organization's configured provider from the backend and then delegates to
/// that provider implementation.
class MediaStorageService {
  MediaStorageService({
    required MediaEdgeApi api,
    MediaStorageProviderRegistry? registry,
  }) : _api = api,
       _registry = registry ?? MediaStorageProviderRegistry(api: api);

  final MediaEdgeApi _api;
  final MediaStorageProviderRegistry _registry;
  StorageProviderType? _resolvedType;
  String? _resolvedOrgId;

  bool supports(StorageProviderType type) => _registry.supports(type);

  void clearCache() {
    _resolvedType = null;
    _resolvedOrgId = null;
  }

  Future<StorageStatus> storageStatus() async {
    final json = await _api.invoke('storage-status', const {});
    final StorageStatus status;
    try {
      status = StorageStatus.fromJson(_requireMap(json));
    } on StorageException {
      rethrow;
    } catch (error) {
      throw StorageException(
        code: 'invalid_response',
        message: 'The storage service returned an unexpected response: $error',
      );
    }
    if (_resolvedOrgId != null && _resolvedOrgId != status.organizationId) {
      clearCache();
    }
    _resolvedOrgId = status.organizationId;
    _resolvedType = status.providerType;
    return status;
  }

  Future<MediaStorageProvider> _provider() async {
    final type = _resolvedType ?? (await storageStatus()).providerType;
    return _registry.resolve(type);
  }

  Future<List<MediaObject>> listMedia({
    int limit = 100,
    int offset = 0,
    MediaCategory? category,
  }) async {
    final provider = await _provider();
    return provider.listMedia(limit: limit, offset: offset, category: category);
  }

  Future<ReservedUpload> requestUpload({
    required String idempotencyKey,
    required MediaCategory category,
    String? entityId,
    required String filename,
    required int fileSizeBytes,
    required int thumbnailSizeBytes,
    int? width,
    int? height,
    String? replacesMediaId,
  }) async {
    // The backend decides the provider for the org and rejects unsupported
    // types; resolve locally first so a future provider shows a clear error.
    final provider = await _provider();
    return provider.requestUpload(
      idempotencyKey: idempotencyKey,
      category: category,
      entityId: entityId,
      filename: filename,
      fileSizeBytes: fileSizeBytes,
      thumbnailSizeBytes: thumbnailSizeBytes,
      width: width,
      height: height,
      replacesMediaId: replacesMediaId,
    );
  }

  Future<FinalizedMedia> finalizeUpload(String sessionId) async {
    final provider = await _provider();
    return provider.finalizeUpload(sessionId);
  }

  Future<void> abortUpload(String sessionId, {String? reason}) async {
    final provider = await _provider();
    return provider.abortUpload(sessionId, reason: reason);
  }

  Future<SignedMediaUrl> getDownloadUrl(
    String mediaId, {
    MediaVariant variant = MediaVariant.original,
  }) async {
    final provider = await _provider();
    return provider.getDownloadUrl(mediaId, variant: variant);
  }

  Future<void> tagMedia(String mediaId, {String? entityId}) async {
    final provider = await _provider();
    return provider.tagMedia(mediaId, entityId: entityId);
  }

  Future<void> deleteMedia(String mediaId) async {
    final provider = await _provider();
    return provider.deleteMedia(mediaId);
  }
}

Map<String, dynamic> _requireMap(Map<String, dynamic> json) {
  if (json['status'] == 'ok' || json.containsKey('organizationId')) {
    return json;
  }
  throw const StorageException(
    code: 'invalid_response',
    message: 'The storage service returned an unexpected response.',
  );
}

Map<String, String> _stringMap(Object? value, Map<String, String> fallback) {
  if (value is Map) {
    final result = <String, String>{};
    value.forEach((key, v) {
      if (key is String && v is String) result[key] = v;
    });
    if (result.isNotEmpty) return result;
  }
  return fallback;
}

int _int(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}
