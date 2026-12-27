import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/media/data/media_edge_api.dart';
import 'package:infernal_ink_steel/features/media/data/media_storage_service.dart';
import 'package:infernal_ink_steel/features/media/domain/media_models.dart';

class _FakeEdgeApi implements MediaEdgeApi {
  _FakeEdgeApi(this.handler);

  final Map<String, dynamic> Function(String action, Map<String, dynamic> body)
  handler;
  final List<String> actions = [];
  final List<Map<String, dynamic>> bodies = [];

  @override
  Future<Map<String, dynamic>> invoke(
    String action,
    Map<String, dynamic> body,
  ) async {
    actions.add(action);
    bodies.add(body);
    return handler(action, body);
  }
}

Map<String, dynamic> _statusJson({
  String providerType = 'cloudflare_r2',
  int quota = 1000,
  int used = 300,
  String warning = 'ok',
}) => {
  'status': 'ok',
  'organizationId': 'shop-a',
  'storageQuotaBytes': quota,
  'storageUsedBytes': used,
  'storageReservedBytes': 40,
  'storageRemainingBytes': quota - used - 40,
  'percentageUsed': (used / quota) * 100,
  'warningLevel': warning,
  'uploadsDisabled': false,
  'lastReconciledAt': null,
  'objectCount': 2,
  'providerType': providerType,
  'providerConfigured': true,
};

class _FakeProvider implements MediaStorageProvider {
  _FakeProvider(this.providerType);

  @override
  final StorageProviderType providerType;

  int listCalls = 0;
  int deleteCalls = 0;
  int downloadCalls = 0;

  @override
  Future<StorageStatus> storageStatus() async =>
      StorageStatus.fromJson(_statusJson());

  int? lastListLimit;
  int? lastListOffset;
  MediaCategory? lastListCategory;

  @override
  Future<List<MediaObject>> listMedia({
    int limit = 100,
    int offset = 0,
    MediaCategory? category,
  }) async {
    listCalls++;
    lastListLimit = limit;
    lastListOffset = offset;
    lastListCategory = category;
    return const [];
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
  }) async => ReservedUpload(
    sessionId: 'session-$idempotencyKey',
    mediaId: 'media-$idempotencyKey',
    uploadUrl: 'https://upload.test/original',
    uploadHeaders: const {'Content-Type': 'image/webp'},
    thumbnailUploadUrl: 'https://upload.test/thumbnail',
    thumbnailUploadHeaders: const {'Content-Type': 'image/webp'},
    objectKey: 'shops/shop-a/x/original.webp',
    mediaCategory: category,
  );

  @override
  Future<FinalizedMedia> finalizeUpload(String sessionId) async =>
      const FinalizedMedia(
        mediaId: 'media-1',
        fileSizeBytes: 10,
        thumbnailSizeBytes: 5,
        totalSizeBytes: 15,
        alreadyFinalized: false,
      );

  @override
  Future<void> abortUpload(String sessionId, {String? reason}) async {}

  @override
  Future<SignedMediaUrl> getDownloadUrl(
    String mediaId, {
    MediaVariant variant = MediaVariant.original,
  }) async {
    downloadCalls++;
    return SignedMediaUrl(
      url: 'https://download.test/$mediaId?sig=abc',
      expiresAt: DateTime.utc(2026, 1, 1, 0, 5),
      variant: variant.wireValue,
      contentType: 'image/webp',
      fileSizeBytes: 10,
      originalFilename: 'image.webp',
    );
  }

  @override
  Future<void> deleteMedia(String mediaId) async {
    deleteCalls++;
  }

  @override
  Future<void> tagMedia(String mediaId, {String? entityId}) async {}
}

void main() {
  group('StorageWarningLevel', () {
    test('warns at 80%, is critical at 90% and full at 100%', () {
      const quota = 1000;
      expect(computeStorageWarningLevel(0, quota), StorageWarningLevel.ok);
      expect(computeStorageWarningLevel(799, quota), StorageWarningLevel.ok);
      expect(
        computeStorageWarningLevel(800, quota),
        StorageWarningLevel.warning,
      );
      expect(
        computeStorageWarningLevel(899, quota),
        StorageWarningLevel.warning,
      );
      expect(
        computeStorageWarningLevel(900, quota),
        StorageWarningLevel.critical,
      );
      expect(
        computeStorageWarningLevel(999, quota),
        StorageWarningLevel.critical,
      );
      expect(computeStorageWarningLevel(1000, quota), StorageWarningLevel.full);
      expect(computeStorageWarningLevel(1001, quota), StorageWarningLevel.full);
      expect(computeStorageWarningLevel(0, 0), StorageWarningLevel.full);
    });

    test('parses the server storage status payload', () {
      final status = StorageStatus.fromJson(
        _statusJson(quota: 1000, used: 800, warning: 'warning'),
      );
      expect(status.organizationId, 'shop-a');
      expect(status.quotaBytes, 1000);
      expect(status.usedBytes, 800);
      expect(status.reservedBytes, 40);
      expect(status.remainingBytes, 160);
      expect(status.percentageUsed, 80);
      expect(status.percentageLabel, '80%');
      expect(status.warningLevel, StorageWarningLevel.warning);
      expect(status.objectCount, 2);
      expect(status.providerType, StorageProviderType.cloudflareR2);
      expect(status.providerConfigured, isTrue);
      expect(status.uploadsDisabled, isFalse);
    });
  });

  group('EdgeMediaStorageProvider', () {
    test(
      'sends the exact request-upload contract and parses signed URLs',
      () async {
        final api = _FakeEdgeApi(
          (action, body) => {
            'status': 'ok',
            'sessionId': 'session-1',
            'mediaId': 'media-1',
            'uploadUrl': 'https://r2.test/put/original',
            'uploadHeaders': {'Content-Type': 'image/webp'},
            'uploadUrlExpiresAt': '2026-12-24T16:30:00.000Z',
            'thumbnailUploadUrl': 'https://r2.test/put/thumb',
            'thumbnailUploadHeaders': {'Content-Type': 'image/webp'},
            'thumbnailUploadUrlExpiresAt': '2026-12-24T16:30:00.000Z',
            'sessionExpiresAt': '2026-12-24T16:45:00.000Z',
            'objectKey': 'shops/shop-a/portfolio/media-1/original.webp',
            'thumbnailObjectKey':
                'shops/shop-a/portfolio/media-1/thumbnail.webp',
            'mediaCategory': 'portfolio',
            'idempotent': false,
          },
        );
        final provider = EdgeMediaStorageProvider(
          api: api,
          providerType: StorageProviderType.cloudflareR2,
        );

        final reserved = await provider.requestUpload(
          idempotencyKey: 'upload-123',
          category: MediaCategory.portfolio,
          filename: 'flash.webp',
          fileSizeBytes: 1200,
          thumbnailSizeBytes: 300,
          width: 2560,
          height: 1440,
        );

        expect(reserved.sessionId, 'session-1');
        expect(reserved.mediaId, 'media-1');
        expect(reserved.uploadUrl, 'https://r2.test/put/original');
        expect(reserved.uploadHeaders, {'Content-Type': 'image/webp'});
        expect(reserved.thumbnailUploadUrl, 'https://r2.test/put/thumb');
        expect(reserved.alreadyCompleted, isFalse);

        final body = api.bodies.single;
        expect(api.actions.single, 'request-upload');
        expect(body['idempotencyKey'], 'upload-123');
        expect(body['category'], 'portfolio');
        expect(body.containsKey('mediaCategory'), isFalse);
        expect(body['contentType'], 'image/webp');
        expect(body['thumbnailContentType'], 'image/webp');
        expect(body['fileSizeBytes'], 1200);
        expect(body['thumbnailSizeBytes'], 300);
        expect(body.containsKey('entityId'), isFalse);
      },
    );

    test(
      'sends every supported media category in the canonical category field',
      () async {
        final api = _FakeEdgeApi(
          (action, body) => {
            'status': 'completed',
            'alreadyUploaded': true,
            'mediaId': 'media-${body['category']}',
          },
        );
        final provider = EdgeMediaStorageProvider(
          api: api,
          providerType: StorageProviderType.cloudflareR2,
        );

        for (final category in MediaCategory.values) {
          await provider.requestUpload(
            idempotencyKey: 'upload-${category.wireValue}',
            category: category,
            entityId:
                category == MediaCategory.clientPhoto ||
                    category == MediaCategory.appointmentImage
                ? 'entity-1'
                : null,
            filename: 'flash.webp',
            fileSizeBytes: 1200,
            thumbnailSizeBytes: 300,
          );
          final body = api.bodies.last;
          expect(api.actions.last, 'request-upload');
          expect(body['category'], category.wireValue);
          expect(body.containsKey('mediaCategory'), isFalse);
        }
      },
    );

    test(
      'sends pagination and category filters through the Edge API',
      () async {
        final api = _FakeEdgeApi(
          (action, body) => {'status': 'ok', 'media': []},
        );
        final provider = EdgeMediaStorageProvider(
          api: api,
          providerType: StorageProviderType.cloudflareR2,
        );

        await provider.listMedia(
          limit: 25,
          offset: 50,
          category: MediaCategory.clientPhoto,
        );
        final first = api.bodies.single;
        expect(first['limit'], 25);
        expect(first['offset'], 50);
        expect(first['category'], 'client_photo');

        await provider.listMedia(limit: 10, offset: 0);
        expect(api.bodies.last['limit'], 10);
        expect(api.bodies.last['offset'], 0);
        expect(api.bodies.last.containsKey('category'), isFalse);
      },
    );

    test('treats an already-completed idempotent request as success', () async {
      final api = _FakeEdgeApi(
        (action, body) => {
          'status': 'completed',
          'alreadyUploaded': true,
          'mediaId': 'media-existing',
        },
      );
      final provider = EdgeMediaStorageProvider(
        api: api,
        providerType: StorageProviderType.cloudflareR2,
      );

      final reserved = await provider.requestUpload(
        idempotencyKey: 'upload-123',
        category: MediaCategory.clientPhoto,
        entityId: 'client-9',
        filename: 'ref.webp',
        fileSizeBytes: 100,
        thumbnailSizeBytes: 20,
      );

      expect(reserved.alreadyCompleted, isTrue);
      expect(reserved.mediaId, 'media-existing');
      expect(reserved.uploadUrl, isNull);
      expect(api.bodies.single['entityId'], 'client-9');
    });

    test(
      'finalizes, lists, signs downloads and deletes through the Edge API',
      () async {
        final api = _FakeEdgeApi((action, body) {
          switch (action) {
            case 'finalize-upload':
              return {
                'status': 'uploaded',
                'mediaId': 'media-1',
                'fileSizeBytes': 1200,
                'thumbnailSizeBytes': 300,
                'totalSizeBytes': 1500,
                'alreadyFinalized': false,
              };
            case 'list-media':
              return {
                'status': 'ok',
                'media': [
                  {
                    'id': 'media-1',
                    'organizationId': 'shop-a',
                    'uploadedBy': 'user-1',
                    'objectKey': 'shops/shop-a/portfolio/media-1/original.webp',
                    'originalFilename': 'flash.webp',
                    'contentType': 'image/webp',
                    'fileSizeBytes': 1200,
                    'mediaCategory': 'portfolio',
                    'thumbnailObjectKey':
                        'shops/shop-a/portfolio/media-1/thumbnail.webp',
                    'thumbnailSizeBytes': 300,
                    'totalSizeBytes': 1500,
                    'createdAt': '2026-12-24T16:00:00.000Z',
                    'thumbnailUrl': 'https://signed.test/thumb',
                  },
                ],
              };
            case 'get-download-url':
              return {
                'status': 'ok',
                'mediaId': body['mediaId'],
                'variant': body['variant'],
                'url': 'https://signed.test/original?sig=1',
                'expiresAt': '2026-12-24T16:10:00.000Z',
                'contentType': 'image/webp',
                'fileSizeBytes': 1200,
                'originalFilename': 'flash.webp',
              };
            case 'delete-media':
              return {
                'status': 'deleted',
                'deleted': true,
                'releasedBytes': 1500,
                'mediaId': body['mediaId'],
              };
            case 'abort-upload':
              return {'status': 'cancelled', 'releasedBytes': 1500};
            default:
              return {'status': 'ok'};
          }
        });
        final provider = EdgeMediaStorageProvider(
          api: api,
          providerType: StorageProviderType.cloudflareR2,
        );

        final finalized = await provider.finalizeUpload('session-1');
        expect(finalized.mediaId, 'media-1');
        expect(finalized.totalSizeBytes, 1500);
        expect(api.bodies.first['sessionId'], 'session-1');

        final listed = await provider.listMedia(limit: 50);
        expect(listed, hasLength(1));
        expect(listed.single.totalSizeBytes, 1500);
        expect(listed.single.mediaCategory, MediaCategory.portfolio);
        expect(listed.single.thumbnailUrl, 'https://signed.test/thumb');

        final download = await provider.getDownloadUrl(
          'media-1',
          variant: MediaVariant.thumbnail,
        );
        expect(download.url, 'https://signed.test/original?sig=1');
        expect(download.variant, 'thumbnail');

        await provider.deleteMedia('media-1');
        await provider.abortUpload('session-2', reason: 'cancelled');
        expect(api.actions, [
          'finalize-upload',
          'list-media',
          'get-download-url',
          'delete-media',
          'abort-upload',
        ]);
        expect(api.bodies.last['reason'], 'cancelled');
      },
    );

    test(
      'supports R2 and S3-compatible providers but rejects unsupported ones clearly',
      () async {
        final api = _FakeEdgeApi((action, body) => _statusJson());
        final registry = MediaStorageProviderRegistry(api: api);

        expect(registry.supports(StorageProviderType.cloudflareR2), isTrue);
        expect(registry.supports(StorageProviderType.s3Compatible), isTrue);
        expect(registry.supports(StorageProviderType.googleDrive), isFalse);
        expect(registry.supports(StorageProviderType.oneDrive), isFalse);
        expect(
          registry.resolve(StorageProviderType.cloudflareR2).providerType,
          StorageProviderType.cloudflareR2,
        );
        expect(
          registry.resolve(StorageProviderType.s3Compatible).providerType,
          StorageProviderType.s3Compatible,
        );
        expect(
          () => registry.resolve(StorageProviderType.googleDrive),
          throwsA(
            isA<StorageException>()
                .having((e) => e.code, 'code', 'provider_unsupported')
                .having((e) => e.message, 'message', contains('Google Drive')),
          ),
        );
        expect(
          () => registry.resolve(StorageProviderType.oneDrive),
          throwsA(
            isA<StorageException>().having(
              (e) => e.code,
              'code',
              'provider_unsupported',
            ),
          ),
        );
      },
    );
  });

  group('MediaStorageService provider abstraction', () {
    test(
      'resolves the provider reported by the backend and delegates calls',
      () async {
        final api = _FakeEdgeApi((action, body) => _statusJson());
        final fakeR2 = _FakeProvider(StorageProviderType.cloudflareR2);
        final service = MediaStorageService(
          api: api,
          registry: MediaStorageProviderRegistry(
            api: api,
            factories: {StorageProviderType.cloudflareR2: () => fakeR2},
          ),
        );

        final status = await service.storageStatus();
        expect(status.providerType, StorageProviderType.cloudflareR2);
        expect(fakeR2.listCalls, 0);

        await service.listMedia(
          limit: 30,
          offset: 60,
          category: MediaCategory.clientPhoto,
        );
        await service.getDownloadUrl('media-1');
        await service.deleteMedia('media-1');
        expect(fakeR2.listCalls, 1);
        expect(fakeR2.lastListLimit, 30);
        expect(fakeR2.lastListOffset, 60);
        expect(fakeR2.lastListCategory, MediaCategory.clientPhoto);
        expect(fakeR2.downloadCalls, 1);
        expect(fakeR2.deleteCalls, 1);
        // Only one storage-status call was needed to resolve the provider.
        expect(api.actions.where((a) => a == 'storage-status').length, 1);
      },
    );

    test(
      'fails future provider types with a clear unsupported error before uploading',
      () async {
        final api = _FakeEdgeApi(
          (action, body) => _statusJson(providerType: 'google_drive'),
        );
        final service = MediaStorageService(api: api);

        expect(
          () => service.requestUpload(
            idempotencyKey: 'upload-1',
            category: MediaCategory.portfolio,
            filename: 'a.webp',
            fileSizeBytes: 10,
            thumbnailSizeBytes: 2,
          ),
          throwsA(
            isA<StorageException>().having(
              (e) => e.code,
              'code',
              'provider_unsupported',
            ),
          ),
        );
      },
    );
  });
}
