import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:infernal_ink_steel/features/media/data/media_cache.dart';
import 'package:infernal_ink_steel/features/media/data/media_edge_api.dart';
import 'package:infernal_ink_steel/features/media/data/media_providers.dart';
import 'package:infernal_ink_steel/features/media/data/upload_queue_controller.dart';
import 'package:infernal_ink_steel/features/media/data/upload_queue_store.dart';
import 'package:infernal_ink_steel/features/media/data/upload_transport.dart';
import 'package:infernal_ink_steel/features/media/domain/media_models.dart';
import 'package:infernal_ink_steel/features/media/domain/upload_task.dart';
import 'package:infernal_ink_steel/shared/data/org_provider.dart';
import 'package:infernal_ink_steel/shared/util/shared_prefs_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/memory_upload_queue_store.dart';

Uint8List _samplePng({int width = 24, int height = 16}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(180, 40, 40));
  img.drawLine(
    image,
    x1: 0,
    y1: 0,
    x2: width - 1,
    y2: height - 1,
    color: img.ColorRgb8(250, 250, 250),
  );
  return img.encodePng(image);
}

/// In-memory stand-in for the `media-storage` Edge Function. It mirrors the
/// server contract that matters for the queue: idempotency keys, session
/// finalization, completion replay and aborts.
class _FakeMediaBackend implements MediaEdgeApi {
  bool offline = false;
  final Map<String, Map<String, dynamic>> sessionsByKey = {};
  final Map<String, Map<String, dynamic>> sessionsById = {};
  final Map<String, Uint8List> transportObjects = {};
  final List<String> requestKeys = [];
  final List<String> finalizedSessions = [];
  final List<String> abortedSessions = [];
  final List<String> deletedMediaIds = [];
  final List<String> actions = [];

  StorageException? nextRequestError;
  bool dropNextFinalizeResponse = false;
  int _counter = 0;

  @override
  Future<Map<String, dynamic>> invoke(
    String action,
    Map<String, dynamic> body,
  ) async {
    actions.add(action);
    if (offline) {
      throw const StorageException(
        code: 'network_error',
        message:
            'You appear to be offline. Check your connection and try again.',
      );
    }
    switch (action) {
      case 'storage-status':
        return {
          'status': 'ok',
          'organizationId': 'shop-a',
          'storageQuotaBytes': 5368709120,
          'storageUsedBytes': 0,
          'storageReservedBytes': 0,
          'storageRemainingBytes': 5368709120,
          'percentageUsed': 0,
          'warningLevel': 'ok',
          'uploadsDisabled': false,
          'objectCount': 0,
          'providerType': 'cloudflare_r2',
          'providerConfigured': true,
        };
      case 'request-upload':
        final key = body['idempotencyKey'] as String;
        requestKeys.add(key);
        final error = nextRequestError;
        if (error != null) {
          nextRequestError = null;
          throw error;
        }
        final existing = sessionsByKey[key];
        if (existing != null) {
          if (existing['status'] == 'completed') {
            return {
              'status': 'completed',
              'alreadyUploaded': true,
              'mediaId': existing['mediaId'],
            };
          }
          return _reservedResponse(existing, idempotent: true);
        }
        _counter++;
        final sessionId = 'session-$_counter';
        final session = <String, dynamic>{
          'sessionId': sessionId,
          'mediaId': 'media-$_counter',
          'key': key,
          'status': 'pending',
          'fileSizeBytes': 0,
          'thumbnailSizeBytes': 0,
          'replacesMediaId': body['replacesMediaId'],
        };
        sessionsByKey[key] = session;
        sessionsById[sessionId] = session;
        return _reservedResponse(session, idempotent: false);
      case 'finalize-upload':
        final sessionId = body['sessionId'] as String;
        finalizedSessions.add(sessionId);
        final session = sessionsById[sessionId];
        if (session == null) {
          throw const StorageException(
            code: 'session_not_found',
            message: 'Upload session was not found.',
          );
        }
        if (session['status'] == 'completed') {
          return finalizeResponse(session, alreadyFinalized: true);
        }
        final original =
            transportObjects['https://r2.test/put/$sessionId/original'];
        final thumbnail =
            transportObjects['https://r2.test/put/$sessionId/thumbnail'];
        if (original == null || thumbnail == null) {
          throw const StorageException(
            code: 'upload_not_found',
            message: 'The uploaded file was not found in storage.',
          );
        }
        session['status'] = 'completed';
        session['fileSizeBytes'] = original.length;
        session['thumbnailSizeBytes'] = thumbnail.length;
        if (dropNextFinalizeResponse) {
          dropNextFinalizeResponse = false;
          throw const StorageException(
            code: 'network_error',
            message: 'The connection dropped before the server replied.',
          );
        }
        return finalizeResponse(session, alreadyFinalized: false);
      case 'abort-upload':
        final sessionId = body['sessionId'] as String;
        abortedSessions.add(sessionId);
        final session = sessionsById[sessionId];
        if (session != null && session['status'] == 'completed') {
          throw const StorageException(
            code: 'already_completed',
            message: 'This upload already finished and cannot be cancelled.',
            statusCode: 409,
          );
        }
        if (session != null) {
          session['status'] = 'cancelled';
        }
        return {'status': 'cancelled', 'releasedBytes': 0};
      case 'delete-media':
        final mediaId = body['mediaId'] as String;
        deletedMediaIds.add(mediaId);
        return {
          'status': 'deleted',
          'deleted': true,
          'releasedBytes': 0,
          'mediaId': mediaId,
        };
      default:
        return {'status': 'ok'};
    }
  }

  Map<String, dynamic> _reservedResponse(
    Map<String, dynamic> session, {
    required bool idempotent,
  }) {
    final id = session['sessionId'] as String;
    return {
      'status': 'ok',
      'sessionId': id,
      'mediaId': session['mediaId'],
      'uploadUrl': 'https://r2.test/put/$id/original',
      'uploadHeaders': {'Content-Type': 'image/webp'},
      'uploadUrlExpiresAt': '2026-12-24T16:30:00.000Z',
      'thumbnailUploadUrl': 'https://r2.test/put/$id/thumbnail',
      'thumbnailUploadHeaders': {'Content-Type': 'image/webp'},
      'thumbnailUploadUrlExpiresAt': '2026-12-24T16:30:00.000Z',
      'sessionExpiresAt': '2026-12-24T16:45:00.000Z',
      'objectKey': 'shops/shop-a/x/${session['mediaId']}/original.webp',
      'thumbnailObjectKey':
          'shops/shop-a/x/${session['mediaId']}/thumbnail.webp',
      'mediaCategory': 'portfolio',
      'replacesMediaId': session['replacesMediaId'],
      'idempotent': idempotent,
    };
  }

  Map<String, dynamic> finalizeResponse(
    Map<String, dynamic> session, {
    required bool alreadyFinalized,
  }) {
    final original = session['fileSizeBytes'] as int;
    final thumbnail = session['thumbnailSizeBytes'] as int;
    return {
      'status': 'uploaded',
      'mediaId': session['mediaId'],
      'fileSizeBytes': original,
      'thumbnailSizeBytes': thumbnail,
      'totalSizeBytes': original + thumbnail,
      'alreadyFinalized': alreadyFinalized,
    };
  }

  int get completedCount =>
      sessionsByKey.values.where((s) => s['status'] == 'completed').length;

  int get requestUploadCount =>
      actions.where((action) => action == 'request-upload').length;
}

class _FakeTransport implements UploadTransport {
  _FakeTransport(this.backend);

  final _FakeMediaBackend backend;
  bool offline = false;
  final List<String> puts = [];

  @override
  Future<void> put(
    Uri url,
    Map<String, String> headers,
    Uint8List bytes, {
    Duration timeout = const Duration(seconds: 120),
  }) async {
    if (offline || backend.offline) {
      throw const StorageException(
        code: 'network_error',
        message: 'You appear to be offline.',
      );
    }
    backend.transportObjects[url.toString()] = bytes;
    puts.add(url.toString());
  }
}

Future<SharedPreferences> _freshPrefs([
  Map<String, Object> initial = const {},
]) async {
  SharedPreferences.setMockInitialValues(initial);
  return SharedPreferences.getInstance();
}

ProviderContainer _createContainer({
  required MemoryUploadQueueStore store,
  required _FakeMediaBackend backend,
  required UploadTransport transport,
  SharedPreferences? prefs,
  UploadRetryPolicy? retryPolicy,
  String orgId = 'shop-a',
  String actor = 'user:1',
}) {
  final container = ProviderContainer(
    overrides: [
      if (prefs != null) sharedPreferencesProvider.overrideWithValue(prefs),
      uploadQueueStoreProvider.overrideWithValue(store),
      mediaEdgeApiProvider.overrideWithValue(backend),
      uploadTransportProvider.overrideWithValue(transport),
      orgIdProvider.overrideWithValue(orgId),
      uploadQueueActorProvider.overrideWithValue(actor),
      if (retryPolicy != null)
        uploadRetryPolicyProvider.overrideWithValue(retryPolicy),
    ],
  );
  return container;
}

class _BlockingTransport implements UploadTransport {
  _BlockingTransport(this.backend);

  final _FakeMediaBackend backend;
  final Completer<void> gate = Completer<void>();
  final Completer<void> started = Completer<void>();
  final List<String> puts = [];

  @override
  Future<void> put(
    Uri url,
    Map<String, String> headers,
    Uint8List bytes, {
    Duration timeout = const Duration(seconds: 120),
  }) async {
    if (!started.isCompleted) started.complete();
    await gate.future;
    backend.transportObjects[url.toString()] = bytes;
    puts.add(url.toString());
  }
}

/// Simulates a device that accepts queue metadata writes until the final
/// "uploaded" transition, which fails as if local storage were full.
class _FailUploadedSaveStore extends MemoryUploadQueueStore {
  bool failUploadedSave = true;

  @override
  Future<void> saveTasks(List<Map<String, dynamic>> next) async {
    if (failUploadedSave && next.any((task) => task['status'] == 'uploaded')) {
      throw const UploadQueueStorageException(
        'Local storage rejected the queue.',
        storageFull: true,
      );
    }
    return super.saveTasks(next);
  }
}

/// Pauses inside [saveBytes] so a test can dispose the container mid-enqueue.
class _BlockingSaveBytesStore extends MemoryUploadQueueStore {
  final Completer<void> started = Completer<void>();
  final Completer<void> gate = Completer<void>();

  @override
  Future<void> saveBytes(String taskId, String variant, Uint8List bytes) async {
    await super.saveBytes(taskId, variant, bytes);
    if (!started.isCompleted) started.complete();
    await gate.future;
  }
}

Future<void> _waitFor(
  ProviderContainer container,
  bool Function(UploadQueueState state) predicate, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    final state = container.read(uploadQueueProvider).value;
    if (state != null && predicate(state)) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  final state = container.read(uploadQueueProvider).value;
  fail(
    'Timed out waiting for upload queue state. Current tasks: '
    '${state?.tasks.map((t) => '${t.id}:${t.status.wireValue}:${t.errorCode}:attempts=${t.attempts}:auto=${t.autoRetry}').toList()}',
  );
}

Future<void> _waitForAbort(
  ProviderContainer container,
  _FakeMediaBackend backend,
  String sessionId,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 4));
  while (DateTime.now().isBefore(deadline)) {
    if (backend.abortedSessions.contains(sessionId)) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Abort for $sessionId was not sent.');
}

Future<void> _waitForDeletion(
  ProviderContainer container,
  _FakeMediaBackend backend,
  String mediaId,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 4));
  while (DateTime.now().isBefore(deadline)) {
    if (backend.deletedMediaIds.contains(mediaId)) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Delete for $mediaId was not sent.');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Offline upload queue persistence', () {
    test(
      'keeps pending uploads and raw image bytes offline, then retries to Uploaded',
      () async {
        final store = MemoryUploadQueueStore();
        final backend = _FakeMediaBackend()..offline = true;
        final transport = _FakeTransport(backend);
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(container.dispose);
        await container.read(uploadQueueProvider.future);
        final controller = container.read(uploadQueueProvider.notifier);

        final task = await controller.enqueueImage(
          bytes: _samplePng(),
          fileName: 'flash.png',
          category: MediaCategory.portfolio,
        );

        expect(task.status, UploadTaskStatus.pending);
        expect(task.orgId, 'shop-a');
        expect(task.expectedSizeBytes, greaterThan(0));
        expect(task.thumbnailSizeBytes, greaterThan(0));
        expect(
          task.totalSizeBytes,
          task.expectedSizeBytes + task.thumbnailSizeBytes,
        );

        // Raw bytes and metadata are stored before any network call. The
        // stored image files are binary WebP, never Base64 text.
        final storedOriginal = store.blob(task.id, 'original');
        final storedThumbnail = store.blob(task.id, 'thumbnail');
        expect(storedOriginal, isNotNull);
        expect(storedThumbnail, isNotNull);
        expect(storedOriginal!.length, task.expectedSizeBytes);
        expect(storedThumbnail!.length, task.thumbnailSizeBytes);
        final header = String.fromCharCodes(storedOriginal.take(4));
        expect(header, 'RIFF');
        expect(store.tasks.single['id'], task.id);
        expect(store.tasks.single['status'], 'pending');

        await _waitFor(
          container,
          (state) => state.tasks.single.status == UploadTaskStatus.failed,
        );
        final failed = container.read(uploadQueueProvider).value!.tasks.single;
        expect(failed.errorCode, 'network_error');
        expect(failed.autoRetry, isTrue);
        expect(failed.attempts, 1);
        expect(failed.nextRetryAt, isNotNull);
        expect(failed.error, contains('No connection'));
        // A failed upload keeps its local bytes for the next retry.
        expect(store.blob(task.id, 'original'), isNotNull);
        expect(backend.requestKeys, isEmpty);
        expect(transport.puts, isEmpty);

        backend.offline = false;
        await controller.retryTask(task.id);
        await _waitFor(
          container,
          (state) => state.tasks.single.status == UploadTaskStatus.uploaded,
        );

        final uploaded = container
            .read(uploadQueueProvider)
            .value!
            .tasks
            .single;
        expect(uploaded.remoteMediaId, isNotNull);
        expect(uploaded.error, isNull);
        expect(uploaded.autoRetry, isFalse);
        expect(uploaded.nextRetryAt, isNull);
        expect(uploaded.canDismiss, isTrue);
        expect(backend.finalizedSessions, hasLength(1));
        expect(backend.completedCount, 1);
        expect(transport.puts, [
          'https://r2.test/put/session-1/original',
          'https://r2.test/put/session-1/thumbnail',
        ]);
        expect(
          backend
              .transportObjects['https://r2.test/put/session-1/original']!
              .length,
          task.expectedSizeBytes,
        );
        expect(
          backend
              .transportObjects['https://r2.test/put/session-1/thumbnail']!
              .length,
          task.thumbnailSizeBytes,
        );
        // Local image files are deleted only after finalization succeeded.
        expect(store.blob(task.id, 'original'), isNull);
        expect(store.blob(task.id, 'thumbnail'), isNull);
        // Metadata stays until the user removes the finished row.
        expect(store.tasks.single['status'], 'uploaded');

        // Running the queue again does not send a duplicate upload.
        await controller.processQueue();
        expect(backend.requestKeys, [task.id]);
        expect(backend.finalizedSessions, hasLength(1));
        expect(transport.puts, hasLength(2));
      },
    );

    test(
      'retries reuse the idempotency key after a transport failure',
      () async {
        final store = MemoryUploadQueueStore();
        final backend = _FakeMediaBackend();
        final transport = _FakeTransport(backend)..offline = true;
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(container.dispose);
        await container.read(uploadQueueProvider.future);
        final controller = container.read(uploadQueueProvider.notifier);

        final task = await controller.enqueueImage(
          bytes: _samplePng(),
          fileName: 'first.png',
          category: MediaCategory.portfolio,
        );
        await _waitFor(
          container,
          (state) =>
              state.tasks.single.status == UploadTaskStatus.failed &&
              state.tasks.single.sessionId != null,
        );
        final failed = container.read(uploadQueueProvider).value!.tasks.single;
        expect(failed.errorCode, 'network_error');
        expect(failed.autoRetry, isTrue);
        expect(backend.requestKeys, [task.id]);
        expect(backend.sessionsByKey, hasLength(1));
        expect(backend.finalizedSessions, isEmpty);

        transport.offline = false;
        await controller.retryTask(task.id);
        await _waitFor(
          container,
          (state) => state.tasks.single.status == UploadTaskStatus.uploaded,
        );
        expect(backend.requestKeys, [task.id, task.id]);
        expect(backend.sessionsByKey, hasLength(1));
        expect(backend.finalizedSessions, hasLength(1));
        expect(transport.puts, hasLength(2));
        expect(
          container.read(uploadQueueProvider).value!.tasks.single.remoteMediaId,
          'media-1',
        );
      },
    );

    test(
      'a lost finalize response is recovered without a second media record',
      () async {
        final store = MemoryUploadQueueStore();
        final backend = _FakeMediaBackend()..dropNextFinalizeResponse = true;
        final transport = _FakeTransport(backend);
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(container.dispose);
        await container.read(uploadQueueProvider.future);
        final controller = container.read(uploadQueueProvider.notifier);

        final task = await controller.enqueueImage(
          bytes: _samplePng(),
          fileName: 'lost-reply.png',
          category: MediaCategory.artistPortfolio,
          entityId: 'artist-7',
        );
        await _waitFor(
          container,
          (state) => state.tasks.single.status == UploadTaskStatus.failed,
        );
        // The server had already finalized; the client only lost the reply.
        expect(backend.completedCount, 1);
        expect(backend.finalizedSessions, hasLength(1));
        // Local bytes are kept because the client did not get confirmation.
        expect(store.blob(task.id, 'original'), isNotNull);

        await controller.retryTask(task.id);
        await _waitFor(
          container,
          (state) => state.tasks.single.status == UploadTaskStatus.uploaded,
        );
        final uploaded = container
            .read(uploadQueueProvider)
            .value!
            .tasks
            .single;
        expect(uploaded.remoteMediaId, 'media-1');
        expect(backend.requestKeys, [task.id, task.id]);
        // Second attempt learned it was already uploaded from request-upload.
        expect(backend.finalizedSessions, hasLength(1));
        expect(backend.completedCount, 1);
        expect(transport.puts, hasLength(2));
        expect(store.blob(task.id, 'original'), isNull);
      },
    );

    test(
      'reports local storage exhaustion on enqueue and leaves no partial files',
      () async {
        final store = MemoryUploadQueueStore()..failSaveBytes = true;
        final backend = _FakeMediaBackend();
        final transport = _FakeTransport(backend);
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(container.dispose);
        await container.read(uploadQueueProvider.future);
        final controller = container.read(uploadQueueProvider.notifier);

        await expectLater(
          controller.enqueueImage(
            bytes: _samplePng(),
            fileName: 'too-large.png',
            category: MediaCategory.portfolio,
          ),
          throwsA(
            isA<StorageException>()
                .having((e) => e.code, 'code', 'local_storage_full')
                .having(
                  (e) => e.message,
                  'message',
                  contains('not have enough local storage'),
                ),
          ),
        );
        expect(store.tasks, isEmpty);
        expect(store.blobs, isEmpty);

        // Failure while saving metadata also cleans the already written files.
        store.failSaveBytes = false;
        store.failSaveTasks = true;
        await expectLater(
          controller.enqueueImage(
            bytes: _samplePng(),
            fileName: 'metadata-fails.png',
            category: MediaCategory.portfolio,
          ),
          throwsA(
            isA<StorageException>().having(
              (e) => e.code,
              'code',
              'local_storage_full',
            ),
          ),
        );
        expect(store.tasks, isEmpty);
        expect(store.blobs, isEmpty);
        expect(backend.requestKeys, isEmpty);
      },
    );

    test(
      'local read failure becomes a non-retryable missing-file failure',
      () async {
        final store = MemoryUploadQueueStore();
        final backend = _FakeMediaBackend();
        final transport = _FakeTransport(backend);
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(container.dispose);
        await container.read(uploadQueueProvider.future);
        final controller = container.read(uploadQueueProvider.notifier);

        await controller.enqueueImage(
          bytes: _samplePng(),
          fileName: 'lost-file.png',
          category: MediaCategory.portfolio,
        );
        // Simulate the device losing the queued file between restarts.
        store.blobs.clear();
        await _waitFor(
          container,
          (state) =>
              state.tasks.single.status == UploadTaskStatus.failed &&
              state.tasks.single.errorCode == 'local_file_missing',
        );
        final failed = container.read(uploadQueueProvider).value!.tasks.single;
        expect(failed.autoRetry, isFalse);
        expect(failed.canRetry, isFalse);
        expect(failed.error, contains('no longer available'));
        expect(backend.requestKeys, isEmpty);
      },
    );
  });

  group('Offline upload queue retry policy', () {
    test(
      'automatic retries use growing backoff and stop after the attempt limit',
      () async {
        final store = MemoryUploadQueueStore();
        final backend = _FakeMediaBackend()..offline = true;
        final transport = _FakeTransport(backend);
        const policy = UploadRetryPolicy(
          backoff: [Duration(milliseconds: 40), Duration(milliseconds: 80)],
          maxAttempts: 3,
        );
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
          retryPolicy: policy,
        );
        addTearDown(container.dispose);
        await container.read(uploadQueueProvider.future);
        final controller = container.read(uploadQueueProvider.notifier);

        final task = await controller.enqueueImage(
          bytes: _samplePng(),
          fileName: 'retry-budget.png',
          category: MediaCategory.portfolio,
        );
        await _waitFor(container, (state) => state.tasks.single.attempts >= 1);
        final first = container.read(uploadQueueProvider).value!.tasks.single;
        final firstWait = first.nextRetryAt!.difference(DateTime.now());
        expect(first.autoRetry, isTrue);
        expect(first.attempts, 1);
        // ~40 ms backoff (allow timer/scheduling slack).
        expect(firstWait.inMilliseconds, greaterThan(0));
        expect(firstWait.inMilliseconds, lessThan(500));

        await _waitFor(container, (state) => state.tasks.single.attempts >= 2);
        final second = container.read(uploadQueueProvider).value!.tasks.single;
        expect(second.autoRetry, isTrue);

        // Third attempt fails and exhausts the automatic retry budget.
        await _waitFor(
          container,
          (state) =>
              state.tasks.single.attempts >= 3 &&
              state.tasks.single.status == UploadTaskStatus.failed,
        );
        final exhausted = container
            .read(uploadQueueProvider)
            .value!
            .tasks
            .single;
        expect(exhausted.attempts, 3);
        expect(exhausted.autoRetry, isFalse);
        expect(exhausted.nextRetryAt, isNull);
        expect(exhausted.errorCode, 'network_error');
        expect(exhausted.error, contains('after 3 attempts'));
        expect(exhausted.canRetry, isTrue);

        // No further automatic attempts happen while offline.
        await Future<void>.delayed(const Duration(milliseconds: 250));
        expect(
          container.read(uploadQueueProvider).value!.tasks.single.attempts,
          3,
        );

        // Manual retry resets the budget and uploads once online.
        backend.offline = false;
        await controller.retryTask(task.id);
        await _waitFor(
          container,
          (state) => state.tasks.single.status == UploadTaskStatus.uploaded,
        );
        final uploaded = container
            .read(uploadQueueProvider)
            .value!
            .tasks
            .single;
        expect(uploaded.attempts, 1);
        expect(backend.requestKeys, [task.id]);
        expect(backend.completedCount, 1);
      },
    );

    test('an automatic retry succeeds when the connection returns', () async {
      final store = MemoryUploadQueueStore();
      final backend = _FakeMediaBackend()..offline = true;
      final transport = _FakeTransport(backend);
      const policy = UploadRetryPolicy(
        backoff: [Duration(milliseconds: 80)],
        maxAttempts: 5,
      );
      final container = _createContainer(
        store: store,
        backend: backend,
        transport: transport,
        retryPolicy: policy,
      );
      addTearDown(container.dispose);
      await container.read(uploadQueueProvider.future);
      final controller = container.read(uploadQueueProvider.notifier);

      final task = await controller.enqueueImage(
        bytes: _samplePng(),
        fileName: 'auto-retry.png',
        category: MediaCategory.portfolio,
      );
      await _waitFor(
        container,
        (state) =>
            state.tasks.single.status == UploadTaskStatus.failed &&
            state.tasks.single.autoRetry,
      );
      backend.offline = false;
      await _waitFor(
        container,
        (state) => state.tasks.single.status == UploadTaskStatus.uploaded,
      );
      final uploaded = container.read(uploadQueueProvider).value!.tasks.single;
      expect(uploaded.attempts, 2);
      expect(backend.requestKeys, [task.id]);
      expect(backend.completedCount, 1);
      expect(store.blob(task.id, 'original'), isNull);
    });

    test('HTTP 429 rate-limit failures are retried automatically', () async {
      final store = MemoryUploadQueueStore();
      final backend = _FakeMediaBackend()
        ..nextRequestError = const StorageException(
          code: 'request_failed',
          message: 'Too many requests.',
          statusCode: 429,
        );
      final transport = _FakeTransport(backend);
      const policy = UploadRetryPolicy(
        backoff: [Duration(hours: 1)],
        maxAttempts: 8,
      );
      final container = _createContainer(
        store: store,
        backend: backend,
        transport: transport,
        retryPolicy: policy,
      );
      addTearDown(container.dispose);
      await container.read(uploadQueueProvider.future);
      final controller = container.read(uploadQueueProvider.notifier);

      final task = await controller.enqueueImage(
        bytes: _samplePng(),
        fileName: 'rate-limit.png',
        category: MediaCategory.portfolio,
      );
      await _waitFor(
        container,
        (state) => state.tasks.single.status == UploadTaskStatus.failed,
      );
      final failed = container.read(uploadQueueProvider).value!.tasks.single;
      expect(failed.errorCode, 'request_failed');
      expect(failed.autoRetry, isTrue);
      expect(failed.nextRetryAt, isNotNull);
      await controller.cancelTask(task.id);
    });
  });

  group('Offline upload queue recovery and cancellation', () {
    test(
      'quota rejection is shown as a non-retryable failure and can be cancelled',
      () async {
        final store = MemoryUploadQueueStore();
        final backend = _FakeMediaBackend()
          ..nextRequestError = const StorageException(
            code: 'quota_exceeded',
            message:
                'This upload needs 1200 bytes but only 100 bytes remain in the shop quota.',
            statusCode: 409,
            quotaBytes: 1000,
            usedBytes: 900,
            reservedBytes: 0,
            requestedBytes: 1200,
            warningLevel: StorageWarningLevel.full,
          );
        final transport = _FakeTransport(backend);
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(container.dispose);
        await container.read(uploadQueueProvider.future);
        final controller = container.read(uploadQueueProvider.notifier);

        final task = await controller.enqueueImage(
          bytes: _samplePng(),
          fileName: 'too-big.png',
          category: MediaCategory.clientPhoto,
          entityId: 'client-3',
        );
        await _waitFor(
          container,
          (state) => state.tasks.single.status == UploadTaskStatus.failed,
        );
        final failed = container.read(uploadQueueProvider).value!.tasks.single;
        expect(failed.errorCode, 'quota_exceeded');
        expect(failed.autoRetry, isFalse);
        expect(failed.nextRetryAt, isNull);
        expect(failed.error, contains('only 100 bytes remain'));
        expect(failed.canCancel, isTrue);

        await controller.cancelTask(task.id);
        final cancelled = container
            .read(uploadQueueProvider)
            .value!
            .tasks
            .single;
        expect(cancelled.status, UploadTaskStatus.cancelled);
        expect(cancelled.errorCode, 'cancelled');
        expect(store.blob(task.id, 'original'), isNull);
        expect(store.blob(task.id, 'thumbnail'), isNull);
        // No server session was created, so there is nothing to abort.
        expect(backend.abortedSessions, isEmpty);

        // Cancelled tasks cannot be retried, but can be removed.
        await controller.retryTask(task.id);
        expect(
          container.read(uploadQueueProvider).value!.tasks.single.status,
          UploadTaskStatus.cancelled,
        );
        await controller.removeTask(task.id);
        expect(container.read(uploadQueueProvider).value!.tasks, isEmpty);
        expect(store.tasks, isEmpty);
      },
    );

    test(
      'cancelling a failed upload aborts its reserved session and frees local bytes',
      () async {
        final store = MemoryUploadQueueStore();
        final backend = _FakeMediaBackend();
        final transport = _FakeTransport(backend)..offline = true;
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(container.dispose);
        await container.read(uploadQueueProvider.future);
        final controller = container.read(uploadQueueProvider.notifier);

        final task = await controller.enqueueImage(
          bytes: _samplePng(),
          fileName: 'cancel-me.png',
          category: MediaCategory.portfolio,
        );
        await _waitFor(
          container,
          (state) =>
              state.tasks.single.status == UploadTaskStatus.failed &&
              state.tasks.single.sessionId != null,
        );
        final sessionId = container
            .read(uploadQueueProvider)
            .value!
            .tasks
            .single
            .sessionId!;

        await controller.cancelTask(task.id);
        await _waitForAbort(container, backend, sessionId);
        final cancelled = container
            .read(uploadQueueProvider)
            .value!
            .tasks
            .single;
        expect(cancelled.status, UploadTaskStatus.cancelled);
        expect(cancelled.sessionId, isNull);
        expect(cancelled.autoRetry, isFalse);
        expect(backend.sessionsById[sessionId]!['status'], 'cancelled');
        expect(store.blob(task.id, 'original'), isNull);
        expect(store.blob(task.id, 'thumbnail'), isNull);
      },
    );

    test(
      'cancelling a failed task whose finalize already committed deletes the finalized media',
      () async {
        final store = MemoryUploadQueueStore();
        final backend = _FakeMediaBackend()..dropNextFinalizeResponse = true;
        final transport = _FakeTransport(backend);
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(container.dispose);
        await container.read(uploadQueueProvider.future);
        final controller = container.read(uploadQueueProvider.notifier);

        final task = await controller.enqueueImage(
          bytes: _samplePng(),
          fileName: 'lost-reply-cancel.png',
          category: MediaCategory.portfolio,
        );
        await _waitFor(
          container,
          (state) =>
              state.tasks.single.status == UploadTaskStatus.failed &&
              state.tasks.single.sessionId != null,
        );
        // The server finalized the upload but the client lost the reply.
        expect(backend.completedCount, 1);
        final sessionId = container
            .read(uploadQueueProvider)
            .value!
            .tasks
            .single
            .sessionId!;

        await controller.cancelTask(task.id);
        await _waitForDeletion(container, backend, 'media-1');
        final cancelled = container
            .read(uploadQueueProvider)
            .value!
            .tasks
            .single;
        expect(cancelled.status, UploadTaskStatus.cancelled);
        expect(cancelled.sessionId, isNull);
        expect(backend.abortedSessions, contains(sessionId));
        expect(backend.deletedMediaIds, contains('media-1'));
        expect(store.blob(task.id, 'original'), isNull);
        expect(store.blob(task.id, 'thumbnail'), isNull);
      },
    );

    test(
      'restores an interrupted Uploading task after a refresh or restart and finishes it once',
      () async {
        final store = MemoryUploadQueueStore();
        final original = _samplePng();
        final thumbnail = _samplePng(width: 8, height: 8);
        const taskId = 'upload-restart-1';
        final now = DateTime.now();
        store.tasks = [
          {
            'id': taskId,
            'orgId': 'shop-a',
            'category': 'portfolio',
            'entityId': null,
            'fileName': 'interrupted.png',
            'width': 24,
            'height': 16,
            'expectedSizeBytes': original.length,
            'thumbnailSizeBytes': thumbnail.length,
            'status': 'uploading',
            'error': null,
            'errorCode': null,
            'autoRetry': false,
            'attempts': 1,
            'sessionId': 'stale-session',
            'remoteMediaId': null,
            'replacementMediaId': null,
            'nextRetryAt': null,
            'createdAt': now.toIso8601String(),
            'updatedAt': now.toIso8601String(),
          },
        ];
        store.blobs[store.blobKey(taskId, 'original')] = original;
        store.blobs[store.blobKey(taskId, 'thumbnail')] = thumbnail;
        final backend = _FakeMediaBackend();
        final transport = _FakeTransport(backend);
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(container.dispose);

        final restored = await container.read(uploadQueueProvider.future);
        expect(restored.tasks.single.status, UploadTaskStatus.pending);
        await _waitFor(
          container,
          (state) => state.tasks.single.status == UploadTaskStatus.uploaded,
        );

        final uploaded = container
            .read(uploadQueueProvider)
            .value!
            .tasks
            .single;
        expect(uploaded.id, taskId);
        expect(uploaded.attempts, 2);
        // The same idempotency key (task id) is sent again after recovery.
        expect(backend.requestKeys, [taskId]);
        expect(backend.finalizedSessions, hasLength(1));
        expect(backend.completedCount, 1);
        expect(store.blob(taskId, 'original'), isNull);
        expect(container.read(uploadQueueProvider).value!.tasks, hasLength(1));
      },
    );

    test(
      'survives a full app restart, resumes pending work and never duplicates it',
      () async {
        final store = MemoryUploadQueueStore();
        final backend = _FakeMediaBackend()..offline = true;
        final transport = _FakeTransport(backend);
        final first = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        await first.read(uploadQueueProvider.future);
        final task = await first
            .read(uploadQueueProvider.notifier)
            .enqueueImage(
              bytes: _samplePng(),
              fileName: 'restart-pending.png',
              category: MediaCategory.portfolio,
            );
        await _waitFor(
          first,
          (state) => state.tasks.single.status == UploadTaskStatus.failed,
        );
        // The app is killed while the task is waiting for an automatic retry.
        first.dispose();
        expect(store.tasks.single['id'], task.id);
        expect(store.blob(task.id, 'original'), isNotNull);

        // After "restart" the task is due again and uploads once.
        final dueRow = {...store.tasks.single};
        dueRow['status'] = 'pending';
        dueRow['autoRetry'] = false;
        dueRow['nextRetryAt'] = null;
        store.tasks = [dueRow];
        backend.offline = false;
        final second = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(second.dispose);
        await second.read(uploadQueueProvider.future);
        await _waitFor(
          second,
          (state) => state.tasks.single.status == UploadTaskStatus.uploaded,
        );
        expect(store.tasks.single['status'], 'uploaded');
        expect(backend.requestKeys, [task.id]);
        expect(backend.completedCount, 1);
        second.dispose();

        // A third start sees the finished upload and sends nothing.
        final third = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(third.dispose);
        final finalState = await third.read(uploadQueueProvider.future);
        expect(finalState.tasks.single.status, UploadTaskStatus.uploaded);
        await third.read(uploadQueueProvider.notifier).processQueue();
        expect(backend.requestKeys, [task.id]);
        expect(backend.finalizedSessions, hasLength(1));
      },
    );

    test(
      'restored failed tasks wait for their backoff time before auto-retrying',
      () async {
        final store = MemoryUploadQueueStore();
        final original = _samplePng();
        final thumbnail = _samplePng(width: 8, height: 8);
        const taskId = 'upload-backoff-restore';
        final now = DateTime.now();
        store.tasks = [
          {
            'id': taskId,
            'orgId': 'shop-a',
            'category': 'portfolio',
            'entityId': null,
            'fileName': 'waiting.png',
            'width': 24,
            'height': 16,
            'expectedSizeBytes': original.length,
            'thumbnailSizeBytes': thumbnail.length,
            'status': 'failed',
            'error': 'No connection. Waiting to retry automatically.',
            'errorCode': 'network_error',
            'autoRetry': true,
            'attempts': 1,
            'sessionId': null,
            'remoteMediaId': null,
            'replacementMediaId': null,
            'nextRetryAt': now
                .add(const Duration(milliseconds: 300))
                .toIso8601String(),
            'createdAt': now.toIso8601String(),
            'updatedAt': now.toIso8601String(),
          },
        ];
        store.blobs[store.blobKey(taskId, 'original')] = original;
        store.blobs[store.blobKey(taskId, 'thumbnail')] = thumbnail;
        final backend = _FakeMediaBackend();
        final transport = _FakeTransport(backend);
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(container.dispose);
        await container.read(uploadQueueProvider.future);
        await Future<void>.delayed(const Duration(milliseconds: 80));
        // Not due yet: no request was sent while waiting for the backoff.
        expect(backend.requestUploadCount, 0);
        await _waitFor(
          container,
          (state) => state.tasks.single.status == UploadTaskStatus.uploaded,
        );
        expect(backend.requestKeys, [taskId]);
        expect(backend.completedCount, 1);
      },
    );

    test(
      'cleans up orphaned and finished local files when the queue opens',
      () async {
        final store = MemoryUploadQueueStore();
        final now = DateTime.now().toIso8601String();
        Map<String, dynamic> task(
          String id,
          String status, {
          String errorCode = 'network_error',
          bool autoRetry = false,
        }) => {
          'id': id,
          'orgId': 'shop-a',
          'category': 'portfolio',
          'entityId': null,
          'fileName': '$id.png',
          'width': 8,
          'height': 8,
          'expectedSizeBytes': 10,
          'thumbnailSizeBytes': 4,
          'status': status,
          'error': null,
          'errorCode': errorCode,
          'autoRetry': autoRetry,
          'attempts': 1,
          'sessionId': null,
          'remoteMediaId': status == 'uploaded' ? 'media-9' : null,
          'replacementMediaId': null,
          'nextRetryAt': null,
          'createdAt': now,
          'updatedAt': now,
        };
        store.tasks = [
          task('task-keep', 'failed', errorCode: 'quota_exceeded'),
          task('task-uploaded', 'uploaded'),
          task('task-cancelled', 'cancelled', errorCode: 'cancelled'),
        ];
        final bytes = Uint8List.fromList([1, 2, 3, 4]);
        for (final id in [
          'task-keep',
          'task-uploaded',
          'task-cancelled',
          'task-orphan',
        ]) {
          store.blobs[store.blobKey(id, 'original')] = bytes;
          store.blobs[store.blobKey(id, 'thumbnail')] = bytes;
        }
        final backend = _FakeMediaBackend();
        final transport = _FakeTransport(backend);
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(container.dispose);

        final state = await container.read(uploadQueueProvider.future);
        expect(state.tasks, hasLength(3));
        expect(store.cleanupCalls, 1);
        expect(store.blobKeys, ['task-keep:original', 'task-keep:thumbnail']);
        // Failed (non-auto-retry) tasks stay queued until the user acts.
        expect(backend.requestUploadCount, 0);
      },
    );

    test(
      'rejects client photos without an entity id and unreadable files before queueing',
      () async {
        final store = MemoryUploadQueueStore();
        final backend = _FakeMediaBackend();
        final transport = _FakeTransport(backend);
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(container.dispose);
        await container.read(uploadQueueProvider.future);
        final controller = container.read(uploadQueueProvider.notifier);

        await expectLater(
          controller.enqueueImage(
            bytes: _samplePng(),
            fileName: 'client.png',
            category: MediaCategory.clientPhoto,
          ),
          throwsA(
            isA<StorageException>().having(
              (e) => e.code,
              'code',
              'entity_id_required',
            ),
          ),
        );
        await expectLater(
          controller.enqueueImage(
            bytes: Uint8List.fromList([1, 2, 3, 4]),
            fileName: 'broken.png',
            category: MediaCategory.portfolio,
          ),
          throwsA(
            isA<StorageException>()
                .having((e) => e.code, 'code', 'invalid_image')
                .having(
                  (e) => e.message,
                  'message',
                  contains('not a supported image'),
                ),
          ),
        );
        expect(container.read(uploadQueueProvider).value!.tasks, isEmpty);
        expect(store.blobs, isEmpty);
        expect(backend.requestKeys, isEmpty);
      },
    );
  });

  group('Offline upload queue identity, in-flight cancel and persist recovery', () {
    test(
      'cancelling an in-flight Uploading task aborts its session and cleans local files',
      () async {
        final store = MemoryUploadQueueStore();
        final backend = _FakeMediaBackend();
        final transport = _BlockingTransport(backend);
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(container.dispose);
        await container.read(uploadQueueProvider.future);
        final controller = container.read(uploadQueueProvider.notifier);

        final task = await controller.enqueueImage(
          bytes: _samplePng(),
          fileName: 'in-flight.png',
          category: MediaCategory.portfolio,
        );
        await transport.started.future;
        await _waitFor(
          container,
          (state) =>
              state.tasks.single.status == UploadTaskStatus.uploading &&
              state.tasks.single.sessionId != null,
        );
        final sessionId = container
            .read(uploadQueueProvider)
            .value!
            .tasks
            .single
            .sessionId!;
        expect(
          container.read(uploadQueueProvider).value!.tasks.single.canCancel,
          isTrue,
        );

        await controller.cancelTask(task.id);
        transport.gate.complete();
        await _waitFor(
          container,
          (state) => state.tasks.single.status == UploadTaskStatus.cancelled,
        );
        await _waitForAbort(container, backend, sessionId);
        expect(backend.finalizedSessions, isEmpty);
        expect(backend.completedCount, 0);
        expect(backend.sessionsById[sessionId]!['status'], 'cancelled');
        expect(store.blob(task.id, 'original'), isNull);
        expect(store.blob(task.id, 'thumbnail'), isNull);
      },
    );

    test(
      'drops queued uploads from another account or shop on open and never auto-uploads them',
      () async {
        final store = MemoryUploadQueueStore();
        final bytes = Uint8List.fromList([1, 2, 3, 4]);
        final now = DateTime.now().toIso8601String();
        Map<String, dynamic> row(String id, String orgId, String ownerId) => {
          'id': id,
          'orgId': orgId,
          'ownerId': ownerId,
          'category': 'portfolio',
          'entityId': null,
          'fileName': '$id.png',
          'width': 8,
          'height': 8,
          'expectedSizeBytes': 10,
          'thumbnailSizeBytes': 4,
          'status': 'pending',
          'error': null,
          'errorCode': null,
          'autoRetry': false,
          'attempts': 0,
          'sessionId': null,
          'remoteMediaId': null,
          'replacementMediaId': null,
          'nextRetryAt': null,
          'createdAt': now,
          'updatedAt': now,
        };
        store.tasks = [
          row('task-other-user', 'shop-a', 'user:1'),
          row('task-other-shop', 'shop-b', 'user:1'),
        ];
        for (final id in ['task-other-user', 'task-other-shop']) {
          store.blobs[store.blobKey(id, 'original')] = bytes;
          store.blobs[store.blobKey(id, 'thumbnail')] = bytes;
        }
        final backend = _FakeMediaBackend();
        final transport = _FakeTransport(backend);
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
          actor: 'user:2',
          orgId: 'shop-a',
        );
        addTearDown(container.dispose);

        final state = await container.read(uploadQueueProvider.future);
        expect(state.tasks, isEmpty);
        expect(store.tasks, isEmpty);
        expect(store.blobs, isEmpty);
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(backend.requestKeys, isEmpty);
        expect(backend.requestUploadCount, 0);
        expect(transport.puts, isEmpty);
      },
    );

    test(
      'keeps local bytes when saving Uploaded metadata fails and recovers idempotently after restart',
      () async {
        final store = _FailUploadedSaveStore();
        final backend = _FakeMediaBackend();
        final transport = _FakeTransport(backend);
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        await container.read(uploadQueueProvider.future);
        final task = await container
            .read(uploadQueueProvider.notifier)
            .enqueueImage(
              bytes: _samplePng(),
              fileName: 'persist-fail.png',
              category: MediaCategory.portfolio,
            );
        await _waitFor(
          container,
          (state) => state.tasks.single.status == UploadTaskStatus.uploaded,
        );
        expect(store.blob(task.id, 'original'), isNotNull);
        expect(store.blob(task.id, 'thumbnail'), isNotNull);
        expect(store.tasks.single['status'], isNot('uploaded'));
        expect(backend.completedCount, 1);
        expect(backend.finalizedSessions, hasLength(1));
        expect(transport.puts, hasLength(2));
        container.dispose();

        // Restart after storage pressure clears: the persisted task replays
        // finalize idempotently, saves Uploaded, and only then drops the bytes.
        store.failUploadedSave = false;
        final second = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );
        addTearDown(second.dispose);
        final reloaded = await second.read(uploadQueueProvider.future);
        expect(reloaded.tasks.single.id, task.id);
        await _waitFor(
          second,
          (state) => state.tasks.single.status == UploadTaskStatus.uploaded,
        );
        expect(store.tasks.single['status'], 'uploaded');
        expect(store.blobs, isEmpty);
        expect(backend.completedCount, 1);
        expect(backend.finalizedSessions, hasLength(1));
        expect(transport.puts, hasLength(2));
        // Both the original request and the idempotent replay reuse the same key.
        expect(backend.requestKeys, [task.id, task.id]);
      },
    );

    test('due persisted retry yields to the event loop and succeeds', () async {
      final store = MemoryUploadQueueStore();
      final bytes = Uint8List.fromList([1, 2, 3, 4]);
      final now = DateTime.now();
      store.tasks = [
        {
          'id': 'due-retry-1',
          'orgId': 'shop-a',
          'ownerId': 'user:1',
          'category': 'portfolio',
          'entityId': null,
          'fileName': 'due-retry.webp',
          'width': 8,
          'height': 8,
          'expectedSizeBytes': bytes.length,
          'thumbnailSizeBytes': bytes.length,
          'status': 'failed',
          'error': 'Offline',
          'errorCode': 'network_error',
          'autoRetry': true,
          'attempts': 1,
          'sessionId': null,
          'remoteMediaId': null,
          'replacementMediaId': null,
          'nextRetryAt': now
              .subtract(const Duration(seconds: 10))
              .toIso8601String(),
          'createdAt': now.toIso8601String(),
          'updatedAt': now.toIso8601String(),
        },
      ];
      store.blobs[store.blobKey('due-retry-1', 'original')] = bytes;
      store.blobs[store.blobKey('due-retry-1', 'thumbnail')] = bytes;

      final backend = _FakeMediaBackend();
      final transport = _FakeTransport(backend);
      final container = _createContainer(
        store: store,
        backend: backend,
        transport: transport,
      );
      addTearDown(container.dispose);

      await container.read(uploadQueueProvider.future);
      await Future<void>.microtask(() {});
      expect(backend.requestKeys, isEmpty);

      await _waitFor(
        container,
        (state) => state.tasks.single.status == UploadTaskStatus.uploaded,
      );
      final uploaded = container.read(uploadQueueProvider).value!.tasks.single;
      expect(uploaded.attempts, 2);
      expect(backend.requestKeys, ['due-retry-1']);
      expect(backend.completedCount, 1);
      expect(store.blobs, isEmpty);
    });

    test(
      'due persisted retry does not start processQueue if disposed before the event-loop turn',
      () async {
        final store = MemoryUploadQueueStore();
        final bytes = Uint8List.fromList([1, 2, 3, 4]);
        final now = DateTime.now();
        store.tasks = [
          {
            'id': 'due-retry-disposed',
            'orgId': 'shop-a',
            'ownerId': 'user:1',
            'category': 'portfolio',
            'entityId': null,
            'fileName': 'due-retry-disposed.webp',
            'width': 8,
            'height': 8,
            'expectedSizeBytes': bytes.length,
            'thumbnailSizeBytes': bytes.length,
            'status': 'failed',
            'error': 'Offline',
            'errorCode': 'network_error',
            'autoRetry': true,
            'attempts': 1,
            'sessionId': null,
            'remoteMediaId': null,
            'replacementMediaId': null,
            'nextRetryAt': now
                .subtract(const Duration(seconds: 10))
                .toIso8601String(),
            'createdAt': now.toIso8601String(),
            'updatedAt': now.toIso8601String(),
          },
        ];
        store.blobs[store.blobKey('due-retry-disposed', 'original')] = bytes;
        store.blobs[store.blobKey('due-retry-disposed', 'thumbnail')] = bytes;

        final backend = _FakeMediaBackend();
        final transport = _FakeTransport(backend);
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );

        await container.read(uploadQueueProvider.future);
        container.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(backend.requestKeys, isEmpty);
        expect(transport.puts, isEmpty);
      },
    );

    test(
      'enqueueImage discards saved bytes and throws queue_closed if disposed during saveBytes',
      () async {
        final store = _BlockingSaveBytesStore();
        final backend = _FakeMediaBackend();
        final transport = _FakeTransport(backend);
        final container = _createContainer(
          store: store,
          backend: backend,
          transport: transport,
        );

        await container.read(uploadQueueProvider.future);
        final enqueueFuture = container
            .read(uploadQueueProvider.notifier)
            .enqueueImage(
              bytes: _samplePng(),
              fileName: 'disposed-mid-save.png',
              category: MediaCategory.portfolio,
            );
        await store.started.future;
        container.dispose();
        store.gate.complete();

        await expectLater(
          enqueueFuture,
          throwsA(
            isA<StorageException>().having(
              (error) => error.code,
              'code',
              'queue_closed',
            ),
          ),
        );
        expect(store.blobs, isEmpty);
        expect(backend.requestKeys, isEmpty);
        expect(transport.puts, isEmpty);
      },
    );
  });

  group('Offline media cache', () {
    MediaObject media(String id) => MediaObject(
      id: id,
      organizationId: 'shop-a',
      uploadedBy: 'user-1',
      providerId: 'provider-1',
      objectKey: 'shops/shop-a/portfolio/$id/original.webp',
      originalFilename: '$id.webp',
      contentType: 'image/webp',
      fileSizeBytes: 1000,
      mediaCategory: MediaCategory.portfolio,
      entityId: null,
      thumbnailObjectKey: 'shops/shop-a/portfolio/$id/thumbnail.webp',
      thumbnailSizeBytes: 200,
      totalSizeBytes: 1200,
      width: 2560,
      height: 1440,
      createdAt: DateTime.utc(2026, 12, 24, 12),
      updatedAt: DateTime.utc(2026, 12, 24, 12),
      thumbnailUrl: 'https://signed.test/thumb-$id',
      thumbnailUrlExpiresAt: DateTime.utc(2026, 12, 24, 12, 5),
    );

    test(
      'cached metadata and thumbnails remain viewable without a connection',
      () async {
        final prefs = await _freshPrefs();
        final thumbnailBytes = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
        var downloads = 0;
        final onlineClient = MockClient((request) async {
          downloads++;
          return http.Response.bytes(thumbnailBytes, 200);
        });
        final onlineCache = MediaCache(prefs: prefs, client: onlineClient);
        await onlineCache.writeList('shop-a', [media('m1'), media('m2')]);

        final loaded = await onlineCache.loadThumbnail(
          orgId: 'shop-a',
          mediaId: 'm1',
          signedUrl: 'https://signed.test/thumb-m1',
        );
        expect(loaded, thumbnailBytes);
        expect(downloads, 1);

        // A second call uses the cached copy instead of downloading again.
        await onlineCache.loadThumbnail(
          orgId: 'shop-a',
          mediaId: 'm1',
          signedUrl: 'https://signed.test/thumb-m1',
        );
        expect(downloads, 1);

        // Offline device: list and thumbnails come from SharedPreferences.
        final offlineClient = MockClient((request) async {
          throw http.ClientException('Failed host lookup', request.url);
        });
        final offlineCache = MediaCache(prefs: prefs, client: offlineClient);
        final cachedList = offlineCache.readList('shop-a');
        expect(cachedList, isNotNull);
        expect(cachedList!.map((m) => m.id), ['m1', 'm2']);
        expect(cachedList.first.thumbnailUrl, isNull);
        expect(cachedList.first.totalSizeBytes, 1200);
        expect(cachedList.first.mediaCategory, MediaCategory.portfolio);

        final cachedThumb = await offlineCache.loadThumbnail(
          orgId: 'shop-a',
          mediaId: 'm1',
          signedUrl: 'https://signed.test/thumb-m1-reissued',
        );
        expect(cachedThumb, thumbnailBytes);

        // Originals are never cached; an offline fetch returns null.
        expect(
          await offlineCache.fetchSignedBytes('https://signed.test/original'),
          isNull,
        );
        // Existing cached list survives a re-read with a fresh cache object.
        expect(MediaCache(prefs: prefs).readList('shop-a'), hasLength(2));
      },
    );

    test(
      'caches newly downloaded thumbnails and ignores broken local data',
      () async {
        final prefs = await _freshPrefs({
          'media_list_cache_v1_shop-a': 'not-json',
        });
        final bytes = Uint8List.fromList(List.generate(16, (i) => i));
        final cache = MediaCache(
          prefs: prefs,
          client: MockClient(
            (request) async => http.Response.bytes(bytes, 200),
          ),
        );
        expect(cache.readList('shop-a'), isNull);
        expect(cache.readThumbnail('shop-a', 'm1'), isNull);

        final fetched = await cache.loadThumbnail(
          orgId: 'shop-a',
          mediaId: 'm1',
          signedUrl: 'https://signed.test/m1',
        );
        expect(fetched, bytes);
        expect(cache.readThumbnail('shop-a', 'm1'), bytes);

        await prefs.setString('media_thumb_cache_v1_shop-a_m2', '%%%broken%%%');
        expect(cache.readThumbnail('shop-a', 'm2'), isNull);
      },
    );

    test('removeMedia clears cached metadata and thumbnail after deletion', () async {
      final prefs = await _freshPrefs();
      final cache = MediaCache(
        prefs: prefs,
        client: MockClient(
          (request) async => http.Response.bytes(const [1, 2, 3], 200),
        ),
      );
      await cache.writeList('shop-a', [media('m1'), media('m2')]);
      await cache.loadThumbnail(
        orgId: 'shop-a',
        mediaId: 'm1',
        signedUrl: 'https://signed.test/thumb-m1',
      );
      expect(cache.readThumbnail('shop-a', 'm1'), isNotNull);

      await cache.removeMedia('shop-a', 'm1');
      expect(cache.readList('shop-a')!.map((item) => item.id), ['m2']);
      expect(cache.readThumbnail('shop-a', 'm1'), isNull);
    });
  });
}
