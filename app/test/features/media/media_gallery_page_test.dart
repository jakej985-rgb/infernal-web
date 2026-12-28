import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:infernal_ink_steel/features/media/data/media_edge_api.dart';
import 'package:infernal_ink_steel/features/media/data/media_image_picker.dart';
import 'package:infernal_ink_steel/features/media/data/media_providers.dart';
import 'package:infernal_ink_steel/features/media/data/portfolio_storage_service.dart';
import 'package:infernal_ink_steel/features/media/data/upload_queue_controller.dart';
import 'package:infernal_ink_steel/features/media/data/upload_transport.dart';
import 'package:infernal_ink_steel/features/media/domain/media_models.dart';
import 'package:infernal_ink_steel/features/media/presentation/media_gallery_page.dart';
import 'package:infernal_ink_steel/shared/data/org_provider.dart';
import 'package:infernal_ink_steel/shared/util/shared_prefs_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/memory_upload_queue_store.dart';

Uint8List _sampleWebP() {
  final image = img.Image(width: 8, height: 8);
  img.fill(image, color: img.ColorRgb8(200, 60, 60));
  return img.encodeWebP(image, lossless: false, quality: 80);
}

Uint8List _samplePng() {
  final image = img.Image(width: 16, height: 12);
  img.fill(image, color: img.ColorRgb8(60, 60, 200));
  return img.encodePng(image);
}

Map<String, dynamic> _statusJson({
  int used = 100,
  int quota = 1000,
  String warning = 'ok',
  bool uploadsDisabled = false,
}) => {
  'status': 'ok',
  'organizationId': 'shop-a',
  'storageQuotaBytes': quota,
  'storageUsedBytes': used,
  'storageReservedBytes': 0,
  'storageRemainingBytes': quota - used,
  'percentageUsed': (used / quota) * 100,
  'warningLevel': warning,
  'uploadsDisabled': uploadsDisabled,
  'objectCount': 1,
  'providerType': 'cloudflare_r2',
  'providerConfigured': true,
};

Map<String, dynamic> _mediaJson({
  String id = 'm1',
  String name = 'cached-flash.webp',
  String category = 'portfolio',
  String? entityId,
}) => {
  'id': id,
  'organizationId': 'shop-a',
  'uploadedBy': 'user-1',
  'objectKey': 'shops/shop-a/portfolio/$id/original.webp',
  'originalFilename': name,
  'contentType': 'image/webp',
  'fileSizeBytes': 1200,
  'mediaCategory': category,
  'entityId': ?entityId,
  'thumbnailObjectKey': 'shops/shop-a/portfolio/$id/thumbnail.webp',
  'thumbnailSizeBytes': 200,
  'totalSizeBytes': 1400,
  'width': 2560,
  'height': 1440,
  'createdAt': '2026-12-24T12:00:00.000Z',
  'thumbnailUrl': 'https://signed.test/thumb-$id',
};

class _FakeEdgeApi implements MediaEdgeApi {
  _FakeEdgeApi(this.handler);

  Map<String, dynamic> Function(String action, Map<String, dynamic> body)
  handler;
  final List<String> actions = [];
  final List<Map<String, dynamic>> bodies = [];

  @override
  Future<Map<String, dynamic>> invoke(
    String action,
    Map<String, dynamic> body,
  ) async {
    actions.add(action);
    bodies.add({...body, 'action': action});
    return handler(action, body);
  }

  List<Map<String, dynamic>> bodiesFor(String action) =>
      bodies.where((entry) => entry['action'] == action).toList();

  Map<String, dynamic> lastBodyFor(String action) => bodiesFor(action).last;
}

class _FakeTransport implements UploadTransport {
  final List<String> puts = [];
  bool offline = false;

  @override
  Future<void> put(
    Uri url,
    Map<String, String> headers,
    Uint8List bytes, {
    Duration timeout = const Duration(seconds: 120),
  }) async {
    if (offline) {
      throw const StorageException(
        code: 'network_error',
        message: 'You appear to be offline.',
      );
    }
    puts.add(url.toString());
  }
}

class _FakeImagePicker implements MediaImagePicker {
  PickedMediaImage? result;
  int calls = 0;

  @override
  Future<PickedMediaImage?> pickImage() async {
    calls++;
    return result;
  }
}

class _FakePortfolioEdgeApi implements PortfolioEdgeApi {
  _FakePortfolioEdgeApi({
    this.connected = false,
    List<Map<String, dynamic>>? providers,
    List<Map<String, dynamic>>? items,
    Uint8List? imageBytes,
  }) : providers = providers ??
           (connected
               ? [
                   {
                     'id': 'conn-s3',
                     'providerType': 's3_compatible',
                     'accountLabel': 'shop-bucket (acct.r2.cloudflarestorage.com)',
                     'isDefault': true,
                     'portfolioBytesUsed': 0,
                     'portfolioItemCount': 0,
                   },
                 ]
               : []),
       items = items ?? [],
       imageBytes = imageBytes ?? _sampleWebP();

  bool connected;
  final List<Map<String, dynamic>> providers;
  final List<Map<String, dynamic>> items;
  final Uint8List imageBytes;
  final List<String> actions = [];
  final List<Map<String, dynamic>> bodies = [];

  @override
  Future<Map<String, dynamic>> invoke(
    String action,
    Map<String, dynamic> body,
  ) async {
    actions.add(action);
    bodies.add(body);
    switch (action) {
      case 'status':
        final active = providers.isNotEmpty || connected;
        final totalBytes = items.fold<int>(
          0,
          (sum, e) => sum + ((e['fileSizeBytes'] as num?)?.toInt() ?? 0),
        );
        final primary = providers.isEmpty
            ? null
            : providers.firstWhere(
                (p) => p['isDefault'] == true,
                orElse: () => providers.first,
              );
        return {
          'status': 'ok',
          'connected': active,
          'providerType': primary?['providerType'],
          'accountLabel': primary?['accountLabel'],
          'providers': providers,
          'totals': {
            'connectedCount': providers.length,
            'portfolioBytesUsed': totalBytes,
            'portfolioItemCount': items.length,
          },
          'availableOAuth': {'googleDrive': false, 'onedrive': false},
        };
      case 'refresh-quota':
        return invoke('status', const {});
      case 'list':
        return {'status': 'ok', 'items': items};
      case 'upload':
        final targetId = body['connectionId'] as String? ?? 'conn-s3';
        final target = providers.firstWhere(
          (p) => p['id'] == targetId,
          orElse: () => {'providerType': 's3_compatible'},
        );
        final item = {
          'id': 'p-new',
          'organizationId': 'shop-a',
          'uploadedBy': 'user-1',
          'providerConnectionId': targetId,
          'providerType': target['providerType'],
          'originalFilename': body['filename'],
          'contentType': 'image/webp',
          'fileSizeBytes': 123,
          'title': body['title'],
          'createdAt': '2026-12-27T20:00:00.000Z',
        };
        items.add(item);
        return {'status': 'ok', 'item': item};
      case 'get-image':
        return {
          'status': 'ok',
          'contentType': 'image/webp',
          'dataBase64': base64Encode(imageBytes),
        };
      case 'delete':
        items.removeWhere((e) => e['id'] == body['itemId']);
        return {'status': 'ok', 'deleted': true};
      default:
        return {'status': 'ok'};
    }
  }

  @override
  Future<String> startOAuth({
    required String provider,
    required String orgId,
    required String redirectUrl,
  }) async => 'https://oauth.example/start';
}

Future<void> _pumpGallery(
  WidgetTester tester, {
  required SharedPreferences prefs,
  required _FakeEdgeApi api,
  required _FakeTransport transport,
  _FakePortfolioEdgeApi? portfolioApi,
  MemoryUploadQueueStore? store,
  _FakeImagePicker? picker,
  int pageSize = 50,
}) async {
  tester.view.physicalSize = const Size(1000, 1800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        mediaEdgeApiProvider.overrideWithValue(api),
        portfolioEdgeApiProvider.overrideWithValue(
          portfolioApi ?? _FakePortfolioEdgeApi(),
        ),
        portfolioIsSuperAdminProvider.overrideWithValue(false),
        uploadTransportProvider.overrideWithValue(transport),
        uploadQueueStoreProvider.overrideWithValue(
          store ?? MemoryUploadQueueStore(),
        ),
        mediaGalleryPageSizeProvider.overrideWithValue(pageSize),
        if (picker != null) mediaImagePickerProvider.overrideWithValue(picker),
        orgIdProvider.overrideWithValue('shop-a'),
        uploadQueueActorProvider.overrideWithValue('user:1'),
      ],
      child: const MaterialApp(home: MediaGalleryPage()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shows cached media while offline and reports the offline status', (
    tester,
  ) async {
    final thumbnail = _sampleWebP();
    final cachedMedia = MediaObject.fromJson(_mediaJson()).toCacheJson();
    SharedPreferences.setMockInitialValues({
      'media_list_cache_v1_shop-a': jsonEncode([cachedMedia]),
      'media_thumb_cache_v1_shop-a_m1': base64Encode(thumbnail),
    });
    final prefs = await SharedPreferences.getInstance();
    final api = _FakeEdgeApi(
      (action, body) => throw const StorageException(
        code: 'network_error',
        message:
            'You appear to be offline. Check your connection and try again.',
      ),
    );

    await _pumpGallery(
      tester,
      prefs: prefs,
      api: api,
      transport: _FakeTransport(),
    );

    // Cached list + cached thumbnail render without a network connection.
    expect(find.text('cached-flash.webp'), findsOneWidget);
    expect(find.text('PORTFOLIO'), findsOneWidget);
    expect(find.textContaining('Showing cached media'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Image && widget.image is MemoryImage,
      ),
      findsOneWidget,
    );

    // The status card explains that live usage could not be loaded and offers RETRY.
    expect(find.textContaining('Could not load storage usage'), findsOneWidget);
    expect(find.byKey(const ValueKey('storage-status-retry')), findsOneWidget);
    expect(find.text('UPLOAD QUEUE'), findsOneWidget);
  });

  testWidgets(
    'blocks the upload sheet with a clear message when storage is full',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final api = _FakeEdgeApi((action, body) {
        switch (action) {
          case 'storage-status':
            return _statusJson(used: 1000, quota: 1000, warning: 'full');
          case 'list-media':
            return {'status': 'ok', 'media': []};
          default:
            return {'status': 'ok'};
        }
      });

      await _pumpGallery(
        tester,
        prefs: prefs,
        api: api,
        transport: _FakeTransport(),
      );

      expect(find.text('STORAGE USAGE'), findsOneWidget);
      expect(find.text('STORAGE FULL'), findsWidgets);
      expect(find.textContaining('100%'), findsWidgets);
      expect(find.text('NO MEDIA YET'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('media-upload-button')));
      await tester.pumpAndSettle();

      expect(find.text('UPLOAD IMAGE'), findsNothing);
      expect(
        find.textContaining('Storage is full (1000 B of 1000 B used)'),
        findsOneWidget,
      );
    },
  );

  testWidgets('shows a critical (90%) warning banner with usage details', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = _FakeEdgeApi((action, body) {
      switch (action) {
        case 'storage-status':
          return _statusJson(used: 900, quota: 1000, warning: 'critical');
        case 'list-media':
          return {
            'status': 'ok',
            'media': [_mediaJson()],
          };
        default:
          return {'status': 'ok'};
      }
    });

    await _pumpGallery(
      tester,
      prefs: prefs,
      api: api,
      transport: _FakeTransport(),
    );

    expect(find.text('STORAGE ALMOST FULL'), findsOneWidget);
    expect(find.textContaining('90% full'), findsWidgets);
    expect(find.text('USED'), findsOneWidget);
    expect(find.text('900 B of 1000 B'), findsOneWidget);
    expect(find.text('REMAINING'), findsOneWidget);
    expect(find.text('100 B'), findsOneWidget);
    expect(find.text('Cloudflare R2'), findsOneWidget);
  });

  testWidgets(
    'failed queued upload can be retried and then removed from the queue',
    (tester) async {
      final original = _sampleWebP();
      final thumbnail = _sampleWebP();
      final now = DateTime.now().toIso8601String();
      const taskId = 'upload-gallery-1';
      final store = MemoryUploadQueueStore()
        ..tasks = [
          {
            'id': taskId,
            'orgId': 'shop-a',
            'category': 'portfolio',
            'entityId': null,
            'fileName': 'retry-me.webp',
            'width': 8,
            'height': 8,
            'expectedSizeBytes': original.length,
            'thumbnailSizeBytes': thumbnail.length,
            'status': 'failed',
            'error': 'No connection. Waiting to retry automatically.',
            'errorCode': 'network_error',
            'autoRetry': false,
            'attempts': 1,
            'sessionId': null,
            'remoteMediaId': null,
            'replacementMediaId': null,
            'nextRetryAt': null,
            'createdAt': now,
            'updatedAt': now,
          },
        ]
        ..blobs[storeKeyFor(taskId, 'original')] = original
        ..blobs[storeKeyFor(taskId, 'thumbnail')] = thumbnail;
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final transport = _FakeTransport();
      final api = _FakeEdgeApi((action, body) {
        switch (action) {
          case 'storage-status':
            return _statusJson();
          case 'list-media':
            return {'status': 'ok', 'media': []};
          case 'request-upload':
            return {
              'status': 'ok',
              'sessionId': 'session-9',
              'mediaId': '00000000-0000-4000-8000-000000000009',
              'uploadUrl': 'https://r2.test/put/session-9/original',
              'uploadHeaders': {'Content-Type': 'image/webp'},
              'thumbnailUploadUrl': 'https://r2.test/put/session-9/thumbnail',
              'thumbnailUploadHeaders': {'Content-Type': 'image/webp'},
              'mediaCategory': 'portfolio',
            };
          case 'finalize-upload':
            return {
              'status': 'uploaded',
              'mediaId': '00000000-0000-4000-8000-000000000009',
              'fileSizeBytes': original.length,
              'thumbnailSizeBytes': thumbnail.length,
              'totalSizeBytes': original.length + thumbnail.length,
              'alreadyFinalized': false,
            };
          default:
            return {'status': 'ok'};
        }
      });

      await _pumpGallery(
        tester,
        prefs: prefs,
        api: api,
        transport: transport,
        store: store,
      );

      expect(find.text('retry-me.webp'), findsOneWidget);
      expect(find.text('FAILED'), findsOneWidget);
      expect(
        find.text('No connection. Waiting to retry automatically.'),
        findsOneWidget,
      );
      final retryButton = find.byKey(const ValueKey('queue-retry-$taskId'));
      expect(retryButton, findsOneWidget);

      await tester.tap(retryButton);
      await tester.pumpAndSettle();

      expect(transport.puts, [
        'https://r2.test/put/session-9/original',
        'https://r2.test/put/session-9/thumbnail',
      ]);
      expect(find.text('UPLOADED'), findsOneWidget);
      expect(find.text('retry-me.webp'), findsOneWidget);
      // Local files are removed once the server confirms finalization.
      expect(store.blobs, isEmpty);
      // Retries reuse the task id as the idempotency key.
      expect(api.lastBodyFor('request-upload')['idempotencyKey'], taskId);

      final removeButton = find.byKey(const ValueKey('queue-remove-$taskId'));
      expect(removeButton, findsOneWidget);
      await tester.tap(removeButton);
      await tester.pumpAndSettle();
      expect(find.text('retry-me.webp'), findsNothing);
      expect(find.textContaining('No uploads yet'), findsOneWidget);
    },
  );

  testWidgets('loads more media pages on demand and stops at the last page', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = _FakeEdgeApi((action, body) {
      switch (action) {
        case 'storage-status':
          return _statusJson();
        case 'list-media':
          final offset = body['offset'] as int;
          if (offset == 0) {
            return {
              'status': 'ok',
              'media': [
                _mediaJson(id: 'm1', name: 'first.webp'),
                _mediaJson(id: 'm2', name: 'second.webp'),
              ],
            };
          }
          return {
            'status': 'ok',
            'media': [_mediaJson(id: 'm3', name: 'third.webp')],
          };
        default:
          return {'status': 'ok'};
      }
    });

    await _pumpGallery(
      tester,
      prefs: prefs,
      api: api,
      transport: _FakeTransport(),
      pageSize: 2,
    );

    expect(find.text('first.webp'), findsOneWidget);
    expect(find.text('second.webp'), findsOneWidget);
    expect(find.text('third.webp'), findsNothing);
    expect(api.bodiesFor('list-media').single, containsPair('limit', 2));
    expect(api.bodiesFor('list-media').single, containsPair('offset', 0));

    final loadMore = find.byKey(const ValueKey('media-load-more-button'));
    expect(loadMore, findsOneWidget);
    await tester.ensureVisible(loadMore);
    await tester.tap(loadMore);
    await tester.pumpAndSettle();

    final listBodies = api.bodiesFor('list-media');
    expect(listBodies, hasLength(2));
    expect(listBodies.last['offset'], 2);
    expect(find.text('third.webp'), findsOneWidget);
    // The second page had fewer items than the page size, so there is no
    // further page and the button disappears.
    expect(find.byKey(const ValueKey('media-load-more-button')), findsNothing);
  });

  testWidgets('load-more failures keep loaded items and allow a retry', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var failSecondPage = true;
    final api = _FakeEdgeApi((action, body) {
      switch (action) {
        case 'storage-status':
          return _statusJson();
        case 'list-media':
          if (body['offset'] == 0) {
            return {
              'status': 'ok',
              'media': [
                _mediaJson(id: 'm1', name: 'first.webp'),
                _mediaJson(id: 'm2', name: 'second.webp'),
              ],
            };
          }
          if (failSecondPage) {
            throw const StorageException(
              code: 'network_error',
              message: 'You appear to be offline.',
            );
          }
          return {
            'status': 'ok',
            'media': [_mediaJson(id: 'm3', name: 'third.webp')],
          };
        default:
          return {'status': 'ok'};
      }
    });

    await _pumpGallery(
      tester,
      prefs: prefs,
      api: api,
      transport: _FakeTransport(),
      pageSize: 2,
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey('media-load-more-button')),
    );
    await tester.tap(find.byKey(const ValueKey('media-load-more-button')));
    await tester.pumpAndSettle();

    expect(find.text('first.webp'), findsOneWidget);
    expect(find.text('second.webp'), findsOneWidget);
    expect(find.byKey(const ValueKey('media-load-more-error')), findsOneWidget);
    expect(find.text('RETRY LOADING MORE'), findsOneWidget);

    failSecondPage = false;
    await tester.tap(find.byKey(const ValueKey('media-load-more-button')));
    await tester.pumpAndSettle();
    expect(find.text('third.webp'), findsOneWidget);
    expect(find.byKey(const ValueKey('media-load-more-error')), findsNothing);
  });

  testWidgets('category filters are sent to the server', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = _FakeEdgeApi((action, body) {
      switch (action) {
        case 'storage-status':
          return _statusJson();
        case 'list-media':
          if (body['category'] == 'appointment_image') {
            return {
              'status': 'ok',
              'media': [
                _mediaJson(
                  id: 's1',
                  name: 'stencil-ref.webp',
                  category: 'appointment_image',
                ),
              ],
            };
          }
          return {
            'status': 'ok',
            'media': [_mediaJson(id: 'm1', name: 'shop-flash.webp')],
          };
        default:
          return {'status': 'ok'};
      }
    });

    await _pumpGallery(
      tester,
      prefs: prefs,
      api: api,
      transport: _FakeTransport(),
    );

    expect(find.text('shop-flash.webp'), findsOneWidget);
    expect(api.bodiesFor('list-media').single.containsKey('category'), isFalse);
    expect(find.text('Artist portfolio'), findsNothing);
    expect(find.text('Client photo'), findsNothing);

    await tester.tap(find.text('Stencils'));
    await tester.pumpAndSettle();

    expect(api.lastBodyFor('list-media')['category'], 'appointment_image');
    expect(find.text('stencil-ref.webp'), findsOneWidget);
    expect(find.text('shop-flash.webp'), findsNothing);

    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(find.text('shop-flash.webp'), findsOneWidget);
  });

  testWidgets(
    'photo details can queue a replacement upload for the same media',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final transport = _FakeTransport();
      final store = MemoryUploadQueueStore();
      final picker = _FakeImagePicker()
        ..result = PickedMediaImage(
          name: 'replacement.png',
          bytes: _samplePng(),
        );
      final api = _FakeEdgeApi((action, body) {
        switch (action) {
          case 'storage-status':
            return _statusJson();
          case 'list-media':
            return {
              'status': 'ok',
              'media': [
                _mediaJson(category: 'client_photo', entityId: 'client-1'),
              ],
            };
          case 'get-download-url':
            throw const StorageException(
              code: 'network_error',
              message: 'The original image is unavailable offline.',
            );
          case 'request-upload':
            return {
              'status': 'ok',
              'sessionId': 'session-replace',
              'mediaId': '00000000-0000-4000-8000-000000000010',
              'uploadUrl': 'https://r2.test/put/session-replace/original',
              'uploadHeaders': {'Content-Type': 'image/webp'},
              'thumbnailUploadUrl':
                  'https://r2.test/put/session-replace/thumbnail',
              'thumbnailUploadHeaders': {'Content-Type': 'image/webp'},
              'mediaCategory': 'client_photo',
              'replacesMediaId': body['replacesMediaId'],
            };
          case 'finalize-upload':
            return {
              'status': 'uploaded',
              'mediaId': '00000000-0000-4000-8000-000000000010',
              'fileSizeBytes': 100,
              'thumbnailSizeBytes': 20,
              'totalSizeBytes': 120,
              'alreadyFinalized': false,
              'replacesMediaId': 'm1',
            };
          default:
            return {'status': 'ok'};
        }
      });

      await _pumpGallery(
        tester,
        prefs: prefs,
        api: api,
        transport: transport,
        store: store,
        picker: picker,
      );

      await tester.tap(find.byKey(const ValueKey('media-tile-m1')));
      await tester.pumpAndSettle();
      expect(find.text('PHOTO DETAILS'), findsOneWidget);

      final replaceButton = find.byKey(const ValueKey('replace-media-button'));
      await tester.ensureVisible(replaceButton);
      await tester.tap(replaceButton);
      await tester.pumpAndSettle();

      expect(find.text('REPLACE PHOTO?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-replace-media')));
      await tester.pumpAndSettle();

      expect(picker.calls, 1);
      final requestBody = api.lastBodyFor('request-upload');
      expect(requestBody['replacesMediaId'], 'm1');
      expect(requestBody['originalFilename'], 'replacement.png');
      expect(requestBody['category'], 'client_photo');
      expect(requestBody.containsKey('mediaCategory'), isFalse);
      expect(transport.puts, [
        'https://r2.test/put/session-replace/original',
        'https://r2.test/put/session-replace/thumbnail',
      ]);
      expect(store.tasks.single['replacementMediaId'], 'm1');
      expect(store.tasks.single['status'], 'uploaded');
      expect(store.blobs, isEmpty);
      expect(find.text('PHOTO DETAILS'), findsNothing);
      expect(find.text('replacement.png'), findsOneWidget);
      expect(find.textContaining('Added replacement'), findsOneWidget);
    },
  );

  testWidgets('deleting a photo clears cached metadata and thumbnail', (
    tester,
  ) async {
    final thumbnail = _sampleWebP();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var deleted = false;
    final api = _FakeEdgeApi((action, body) {
      switch (action) {
        case 'storage-status':
          return _statusJson();
        case 'list-media':
          return {
            'status': 'ok',
            'media': deleted
                ? [_mediaJson(id: 'm2', name: 'second.webp')]
                : [
                    _mediaJson(id: 'm1', name: 'keep-me.webp'),
                    _mediaJson(id: 'm2', name: 'second.webp'),
                  ],
          };
        case 'get-download-url':
          throw const StorageException(
            code: 'network_error',
            message: 'The original image is unavailable offline.',
          );
        case 'delete-media':
          deleted = true;
          return {
            'status': 'deleted',
            'deleted': true,
            'alreadyDeleted': false,
            'releasedBytes': 1400,
            'mediaId': body['mediaId'],
          };
        default:
          return {'status': 'ok'};
      }
    });

    await _pumpGallery(
      tester,
      prefs: prefs,
      api: api,
      transport: _FakeTransport(),
    );

    // Seed the offline cache, then delete the photo through PHOTO DETAILS.
    await prefs.setString(
      'media_list_cache_v1_shop-a',
      jsonEncode([
        MediaObject.fromJson(
          _mediaJson(id: 'm1', name: 'keep-me.webp'),
        ).toCacheJson(),
      ]),
    );
    await prefs.setString(
      'media_thumb_cache_v1_shop-a_m1',
      base64Encode(thumbnail),
    );
    await tester.tap(find.byKey(const ValueKey('media-tile-m1')));
    await tester.pumpAndSettle();
    final deleteButton = find.byKey(const ValueKey('delete-media-button'));
    await tester.ensureVisible(deleteButton);
    await tester.tap(deleteButton);
    await tester.pumpAndSettle();
    expect(find.text('DELETE PHOTO?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-delete-media')));
    await tester.pumpAndSettle();

    expect(api.lastBodyFor('delete-media')['mediaId'], 'm1');
    expect(find.textContaining('Photo deleted.'), findsOneWidget);
    expect(prefs.getString('media_thumb_cache_v1_shop-a_m1'), isNull);
    final cached =
        jsonDecode(prefs.getString('media_list_cache_v1_shop-a') ?? '[]')
            as List<dynamic>;
    expect(cached.where((item) => (item as Map)['id'] == 'm1'), isEmpty);
    expect(find.text('keep-me.webp'), findsNothing);
    expect(find.text('second.webp'), findsOneWidget);
  });

  testWidgets(
    'upload sheet sends entity ID only for categories that require it',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final picker = _FakeImagePicker()
        ..result = PickedMediaImage(name: 'upload.png', bytes: _samplePng());
      var uploadSequence = 0;
      final api = _FakeEdgeApi((action, body) {
        switch (action) {
          case 'storage-status':
            return _statusJson();
          case 'list-media':
            return {'status': 'ok', 'media': []};
          case 'request-upload':
            uploadSequence++;
            return {
              'status': 'ok',
              'sessionId': 'session-upload-$uploadSequence',
              'mediaId': '00000000-0000-4000-8000-00000000002$uploadSequence',
              'uploadUrl':
                  'https://r2.test/put/session-$uploadSequence/original',
              'uploadHeaders': {'Content-Type': 'image/webp'},
              'thumbnailUploadUrl':
                  'https://r2.test/put/session-$uploadSequence/thumbnail',
              'thumbnailUploadHeaders': {'Content-Type': 'image/webp'},
              'mediaCategory': body['category'],
            };
          case 'finalize-upload':
            return {
              'status': 'uploaded',
              'mediaId': '00000000-0000-4000-8000-00000000002$uploadSequence',
              'fileSizeBytes': 20,
              'thumbnailSizeBytes': 20,
              'totalSizeBytes': 40,
              'alreadyFinalized': false,
            };
          default:
            return {'status': 'ok'};
        }
      });

      await _pumpGallery(
        tester,
        prefs: prefs,
        api: api,
        transport: _FakeTransport(),
        picker: picker,
      );

      Future<void> chooseCategory(String label) async {
        await tester.tap(find.byKey(const ValueKey('upload-category')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      // Stencils require an appointment ID and send it trimmed.
      await tester.tap(find.byKey(const ValueKey('media-upload-button')));
      await tester.pumpAndSettle();
      expect(find.text('UPLOAD IMAGE'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('upload-category')));
      await tester.pumpAndSettle();
      expect(find.text('Artist portfolio'), findsNothing);
      expect(find.text('Client photo'), findsNothing);
      await tester.tap(find.text('Stencils').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('upload-entity-id')),
        '  appt-123  ',
      );
      await tester.tap(find.byKey(const ValueKey('upload-pick-button')));
      await tester.pumpAndSettle();
      final stencilRequest = api.lastBodyFor('request-upload');
      expect(stencilRequest['category'], 'appointment_image');
      expect(stencilRequest.containsKey('mediaCategory'), isFalse);
      expect(stencilRequest['entityId'], 'appt-123');

      // Portfolio requires an external provider and disables upload.
      await tester.tap(find.byKey(const ValueKey('media-upload-button')));
      await tester.pumpAndSettle();
      await chooseCategory('Portfolio');
      expect(find.byKey(const ValueKey('upload-entity-id')), findsNothing);
      expect(
        find.byKey(const ValueKey('portfolio-external-required-notice')),
        findsOneWidget,
      );
      final pickButton = tester.widget<ElevatedButton>(
        find.byKey(const ValueKey('upload-pick-button')),
      );
      expect(pickButton.onPressed, isNull);
    },
  );

  testWidgets('untagged stencil upload omits entityId and supports tag/untag', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final picker = _FakeImagePicker()
      ..result = PickedMediaImage(name: 'stencil.png', bytes: _samplePng());
    final api = _FakeEdgeApi((action, body) {
      switch (action) {
        case 'storage-status':
          return _statusJson();
        case 'list-media':
          return {
            'status': 'ok',
            'media': [
              _mediaJson(
                id: 's1',
                name: 'stencil.webp',
                category: 'appointment_image',
              ),
            ],
          };
        case 'request-upload':
          return {
            'status': 'ok',
            'sessionId': 'session-stencil-untagged',
            'mediaId': '00000000-0000-4000-8000-000000000031',
            'uploadUrl': 'https://r2.test/put/untagged/original',
            'uploadHeaders': {'Content-Type': 'image/webp'},
            'thumbnailUploadUrl': 'https://r2.test/put/untagged/thumbnail',
            'thumbnailUploadHeaders': {'Content-Type': 'image/webp'},
            'mediaCategory': body['category'],
          };
        case 'finalize-upload':
          return {
            'status': 'uploaded',
            'mediaId': '00000000-0000-4000-8000-000000000031',
            'fileSizeBytes': 20,
            'thumbnailSizeBytes': 20,
            'totalSizeBytes': 40,
            'alreadyFinalized': false,
          };
        case 'get-download-url':
          throw const StorageException(
            code: 'network_error',
            message: 'Offline preview skipped in test.',
          );
        case 'tag-media':
          return {
            'status': 'ok',
            'mediaId': body['mediaId'],
            'entityId': body['entityId'],
          };
        default:
          return {'status': 'ok'};
      }
    });

    await _pumpGallery(
      tester,
      prefs: prefs,
      api: api,
      transport: _FakeTransport(),
      picker: picker,
    );

    // Upload a stencil with blank Appointment ID — entityId is omitted.
    await tester.tap(find.byKey(const ValueKey('media-upload-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('upload-category')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stencils').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('upload-pick-button')));
    await tester.pumpAndSettle();
    final uploadReq = api.lastBodyFor('request-upload');
    expect(uploadReq['category'], 'appointment_image');
    expect(uploadReq.containsKey('entityId'), isFalse);

    // Open stencil detail sheet, tag an appointment, then untag it.
    await tester.tap(find.byKey(const ValueKey('media-tile-s1')));
    await tester.pumpAndSettle();
    expect(find.text('Untagged'), findsOneWidget);
    final tagBtn = find.byKey(const ValueKey('tag-media-button'));
    await tester.ensureVisible(tagBtn);
    await tester.tap(tagBtn);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('tag-appointment-input')),
      '  appt-999  ',
    );
    await tester.tap(find.byKey(const ValueKey('tag-appointment-save')));
    await tester.pumpAndSettle();
    expect(api.lastBodyFor('tag-media')['mediaId'], 's1');
    expect(api.lastBodyFor('tag-media')['entityId'], 'appt-999');
    expect(find.text('appt-999'), findsOneWidget);

    await tester.ensureVisible(tagBtn);
    await tester.tap(tagBtn);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('tag-appointment-input')),
      '',
    );
    await tester.tap(find.byKey(const ValueKey('tag-appointment-save')));
    await tester.pumpAndSettle();
    expect(api.lastBodyFor('tag-media')['entityId'], isNull);
    expect(find.text('Untagged'), findsOneWidget);
  });

  testWidgets('replacement uploads are blocked when uploads are disabled', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final picker = _FakeImagePicker()
      ..result = PickedMediaImage(name: 'x.png', bytes: _samplePng());
    final api = _FakeEdgeApi((action, body) {
      switch (action) {
        case 'storage-status':
          return _statusJson(uploadsDisabled: true);
        case 'list-media':
          return {
            'status': 'ok',
            'media': [_mediaJson()],
          };
        case 'get-download-url':
          throw const StorageException(
            code: 'network_error',
            message: 'The original image is unavailable offline.',
          );
        default:
          return {'status': 'ok'};
      }
    });

    await _pumpGallery(
      tester,
      prefs: prefs,
      api: api,
      transport: _FakeTransport(),
      picker: picker,
    );

    await tester.tap(find.byKey(const ValueKey('media-tile-m1')));
    await tester.pumpAndSettle();
    final replaceButton = find.byKey(const ValueKey('replace-media-button'));
    await tester.ensureVisible(replaceButton);
    await tester.tap(replaceButton);
    await tester.pumpAndSettle();

    expect(find.text('REPLACE PHOTO?'), findsNothing);
    expect(picker.calls, 0);
    expect(
      find.textContaining('Uploads are disabled for this shop'),
      findsWidgets,
    );
  });

  testWidgets(
    'connected external portfolio enables Portfolio upload and renders external items',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final picker = _FakeImagePicker()
        ..result = PickedMediaImage(name: 'dragon.png', bytes: _samplePng());
      final api = _FakeEdgeApi((action, body) {
        switch (action) {
          case 'storage-status':
            return _statusJson();
          case 'list-media':
            return {'status': 'ok', 'media': []};
          default:
            return {'status': 'ok'};
        }
      });
      final portfolioApi = _FakePortfolioEdgeApi(connected: true);

      await _pumpGallery(
        tester,
        prefs: prefs,
        api: api,
        portfolioApi: portfolioApi,
        transport: _FakeTransport(),
        picker: picker,
      );

      expect(find.textContaining('PORTFOLIO READY'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('media-upload-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('upload-category')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Portfolio').last);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('portfolio-external-required-notice')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('upload-pick-button')));
      await tester.pumpAndSettle();

      // Must route exclusively through portfolio-storage, never media-storage request-upload.
      expect(portfolioApi.actions.contains('upload'), isTrue);
      expect(api.actions.contains('request-upload'), isFalse);
      expect(find.text('dragon'), findsOneWidget);
    },
  );

  testWidgets(
    'multi-provider portfolio shows storage tracker and lets user pick upload target',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final picker = _FakeImagePicker()
        ..result = PickedMediaImage(name: 'phoenix.png', bytes: _samplePng());
      final api = _FakeEdgeApi((action, body) {
        switch (action) {
          case 'storage-status':
            return _statusJson();
          case 'list-media':
            return {'status': 'ok', 'media': []};
          default:
            return {'status': 'ok'};
        }
      });
      final portfolioApi = _FakePortfolioEdgeApi(
        connected: true,
        providers: [
          {
            'id': 'conn-gd',
            'providerType': 'google_drive',
            'accountLabel': 'studio@example.com',
            'isDefault': true,
            'portfolioBytesUsed': 2048,
            'portfolioItemCount': 2,
            'quotaTotalBytes': 10000,
            'quotaUsedBytes': 2500,
            'quotaRemainingBytes': 7500,
          },
          {
            'id': 'conn-od',
            'providerType': 'onedrive',
            'accountLabel': 'backup@example.com',
            'isDefault': false,
            'portfolioBytesUsed': 1024,
            'portfolioItemCount': 1,
            'quotaTotalBytes': 5000,
            'quotaUsedBytes': 1000,
            'quotaRemainingBytes': 4000,
          },
        ],
      );

      await _pumpGallery(
        tester,
        prefs: prefs,
        api: api,
        portfolioApi: portfolioApi,
        transport: _FakeTransport(),
        picker: picker,
      );

      expect(
        find.byKey(const ValueKey('external-portfolio-storage-tracker')),
        findsOneWidget,
      );
      expect(find.textContaining('Google Drive (studio@example.com)'), findsOneWidget);
      expect(find.textContaining('OneDrive (backup@example.com)'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('media-upload-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('upload-category')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Portfolio').last);
      await tester.pumpAndSettle();

      final selector = find.byKey(const ValueKey('upload-portfolio-provider'));
      expect(selector, findsOneWidget);
      await tester.tap(selector);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('OneDrive (backup@example.com)').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('upload-pick-button')));
      await tester.pumpAndSettle();

      final uploadIdx = portfolioApi.actions.lastIndexOf('upload');
      expect(uploadIdx, isNonNegative);
      expect(portfolioApi.bodies[uploadIdx]['connectionId'], 'conn-od');
      expect(find.text('phoenix'), findsOneWidget);
      expect(api.actions.contains('request-upload'), isFalse);
    },
  );
}

/// Builds the store key used by [MemoryUploadQueueStore] for one image file.
String storeKeyFor(String taskId, String variant) => '$taskId:$variant';
