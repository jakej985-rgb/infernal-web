import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../shared/data/org_provider.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../domain/media_models.dart';
import '../domain/upload_task.dart';
import 'image_optimizer.dart';
import 'media_providers.dart';
import 'upload_queue_store.dart';
import 'upload_transport.dart';
import '../../../shared/core/storage/redacted_storage_errors.dart';

/// Retry settings for the offline queue. A failed network upload is retried
/// automatically with a growing delay, a limited number of times. After that
/// the task stays Failed until the user taps Retry.
class UploadRetryPolicy {
  const UploadRetryPolicy({
    this.backoff = defaultBackoff,
    this.maxAttempts = 8,
  });

  /// Delay before each automatic retry. The last entry repeats.
  final List<Duration> backoff;

  /// Maximum attempts (including the first try) before automatic retries stop.
  final int maxAttempts;

  static const List<Duration> defaultBackoff = [
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 45),
    Duration(seconds: 120),
    Duration(seconds: 300),
    Duration(seconds: 600),
    Duration(seconds: 1800),
  ];

  Duration delayForAttempt(int attempt) {
    if (backoff.isEmpty) return Duration.zero;
    final index = (attempt - 1).clamp(0, backoff.length - 1);
    return backoff[index];
  }
}

/// Bounded exponential backoff for automatic upload retries.
final uploadRetryPolicyProvider = Provider<UploadRetryPolicy>(
  (ref) => const UploadRetryPolicy(),
);

/// Local identity of the signed-in user, used to scope persisted queue tasks
/// to the account that created them. Null when nobody is signed in.
final uploadQueueActorProvider = Provider<String?>((ref) {
  final auth = ref.watch(authServiceProvider).value;
  return auth?.maybeMap(
    authenticated: (s) => 'user:${s.user.id}',
    orElse: () => null,
  );
});

/// State of the offline upload queue.
class UploadQueueState {
  final List<UploadTask> tasks;
  final bool processing;

  const UploadQueueState({this.tasks = const [], this.processing = false});

  UploadQueueState copyWith({List<UploadTask>? tasks, bool? processing}) {
    return UploadQueueState(
      tasks: tasks ?? this.tasks,
      processing: processing ?? this.processing,
    );
  }

  int get activeCount => tasks.where((task) => task.isActive).length;

  int get pendingCount =>
      tasks.where((task) => task.status == UploadTaskStatus.pending).length;

  int get failedCount =>
      tasks.where((task) => task.status == UploadTaskStatus.failed).length;

  int get uploadedCount =>
      tasks.where((task) => task.status == UploadTaskStatus.uploaded).length;

  bool get hasAutoRetry => tasks.any(
    (task) => task.autoRetry && task.status != UploadTaskStatus.uploaded,
  );
}

/// Manages the offline-first upload queue. Images are optimized and stored
/// locally as raw WebP files (IndexedDB on web, private app files on mobile)
/// before anything is sent. Each task keeps one idempotency key for its whole
/// life, so retries and app restarts never create duplicate media records or
/// double count quota.
class UploadQueueController extends AsyncNotifier<UploadQueueState> {
  Timer? _retryTimer;
  bool _running = false;
  bool _rerunRequested = false;
  bool _disposed = false;
  Future<void> _mutationTail = Future<void>.value();

  /// Serializes read-modify-write queue mutations so concurrent UI actions and
  /// the upload loop cannot overwrite each other's task list snapshot.
  Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _mutationTail = _mutationTail.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  bool _matchesCurrentOwner(UploadTask task) {
    final orgId = ref.read(orgIdProvider);
    final actor = ref.read(uploadQueueActorProvider);
    if (task.orgId != orgId) return false;
    if (task.ownerId.isNotEmpty && actor != null && task.ownerId != actor) {
      return false;
    }
    return true;
  }

  bool _isCancelled(String taskId) =>
      _find(_current.tasks, taskId)?.status == UploadTaskStatus.cancelled;

  Future<void> _abortQuietly(String? sessionId) async {
    if (_disposed || sessionId == null) return;
    final service = ref.read(mediaStorageServiceProvider);
    try {
      await service.abortUpload(sessionId, reason: 'cancelled');
    } on StorageException catch (error) {
      if (error.code == 'already_completed') {
        // Finalize committed on the server but the reply was lost. Abort
        // cannot cancel a completed upload, so remove the finalized media
        // instead of leaving an orphaned photo behind a cancelled task.
        try {
          final finalized = await service.finalizeUpload(sessionId);
          await service.deleteMedia(finalized.mediaId);
        } catch (_) {
          // Best effort; the photo can still be deleted from the gallery.
        }
        return;
      }
      // The server reservation expires on its own if this best-effort abort
      // cannot reach the Edge Function.
    } catch (_) {
      // The server reservation expires on its own if this best-effort abort
      // cannot reach the Edge Function.
    }
  }

  /// Drops all queued tasks and binary bytes on logout or account change (V-10).
  Future<void> clearForAccountChange() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (_disposed) return;
    final store = ref.read(uploadQueueStoreProvider);
    final existing = state.value?.tasks ?? const <UploadTask>[];
    await _serialized(() async {
      if (_disposed) return;
      try {
        await store.saveTasks(const []);
      } catch (_) {}
      for (final task in existing) {
        try {
          await store.deleteTaskBytes(task.id);
        } catch (_) {}
      }
      try {
        await store.cleanupOrphanBytes(const <String>{});
      } catch (_) {}
      if (!_disposed) {
        state = const AsyncData(UploadQueueState());
      }
    });
  }

  /// Drops tasks queued under a different organization or account (for
  /// example after logout or a shop switch) so they are never uploaded under
  /// the wrong identity and never leak into another user's queue.
  Future<bool> _purgeForeignTasks() async {
    if (_disposed) return false;
    final foreign = _current.tasks.where((task) => !_matchesCurrentOwner(task)).toList();
    if (foreign.isEmpty) return false;
    await _serialized(() async {
      if (_disposed) return;
      final remaining = _current.tasks
          .where((task) => _matchesCurrentOwner(task))
          .toList();
      await _persist(remaining);
    });
    if (_disposed) return false;
    final store = ref.read(uploadQueueStoreProvider);
    for (final task in foreign) {
      await _discardBytes(store, task.id);
      unawaited(_abortQuietly(task.sessionId));
    }
    return true;
  }

  @override
  Future<UploadQueueState> build() async {
    final store = ref.watch(uploadQueueStoreProvider);
    ref.onDispose(() {
      _disposed = true;
      _retryTimer?.cancel();
      _retryTimer = null;
    });

    final actor = ref.read(uploadQueueActorProvider);
    final currentOrgId = ref.read(orgIdProvider);
    final rows = await store.loadTasks();
    var changed = false;
    final tasks = <UploadTask>[];
    for (final row in rows) {
      var task = UploadTask.fromJson(row);
      if (task.id.isEmpty) {
        changed = true;
        continue;
      }
      // Tasks from another shop or account are discarded on open so a shared
      // device never auto-uploads them under the next signed-in user.
      final foreign = task.orgId != currentOrgId ||
          (actor != null && task.ownerId.isNotEmpty && task.ownerId != actor);
      if (foreign) {
        changed = true;
        await _discardBytes(store, task.id);
        unawaited(_abortQuietly(task.sessionId));
        continue;
      }
      if (task.ownerId.isEmpty && actor != null) {
        task = task.copyWith(ownerId: actor);
        changed = true;
      }
      // An upload interrupted by a refresh or app restart goes back to
      // Pending. Reusing the same idempotency key makes the next attempt safe:
      // the server returns the existing session or the completed media id.
      if (task.status == UploadTaskStatus.uploading) {
        task = task.copyWith(
          status: UploadTaskStatus.pending,
          autoRetry: false,
          error: null,
          errorCode: null,
          nextRetryAt: null,
          updatedAt: DateTime.now(),
        );
        changed = true;
      }
      tasks.add(task);
    }

    // Clean up local image files that no unfinished task needs anymore:
    // finished/cancelled tasks and files left behind by an old crash.
    final idsToKeep = <String>{};
    for (final task in tasks) {
      if (task.status == UploadTaskStatus.uploaded ||
          task.status == UploadTaskStatus.cancelled) {
        try {
          await store.deleteTaskBytes(task.id);
        } on UploadQueueStorageException {
          // Best effort; orphan cleanup below tries again.
        }
      } else {
        idsToKeep.add(task.id);
      }
    }
    try {
      await store.cleanupOrphanBytes(idsToKeep);
    } on UploadQueueStorageException {
      // Best effort; never block queue recovery.
    }

    if (changed && !_disposed) {
      try {
        await store.saveTasks(tasks.map((task) => task.toJson()).toList());
      } on UploadQueueStorageException {
        // Keep the recovered tasks in memory even if the metadata rewrite
        // fails; the next state change retries the save.
      }
    }
    if (_disposed) return UploadQueueState(tasks: const []);

    final initial = UploadQueueState(tasks: List.unmodifiable(tasks));
    _scheduleNextRetry(tasks);
    return initial;
  }

  UploadQueueState get _current => state.value ?? const UploadQueueState();

  /// Waits for the initial load when called from a microtask started by
  /// [build], so `state.value` is available before processing starts.
  Future<bool> _ensureReady() async {
    if (_disposed) return false;
    if (state.value != null) return true;
    try {
      await future;
    } catch (_) {
      return false;
    }
    return !_disposed && state.value != null;
  }

  Future<bool> _persist(
    List<UploadTask> tasks, {
    bool rethrowErrors = false,
  }) async {
    if (_disposed) return false;
    var saved = true;
    try {
      await ref
          .read(uploadQueueStoreProvider)
          .saveTasks(tasks.map((task) => task.toJson()).toList());
    } on UploadQueueStorageException {
      saved = false;
      if (rethrowErrors) rethrow;
      // Keep the in-memory state moving. Server-side idempotency makes a
      // later replay safe even if this metadata write was lost.
    }
    if (_disposed) return false;
    state = AsyncData(_current.copyWith(tasks: List.unmodifiable(tasks)));
    return saved;
  }

  UploadTask? _find(List<UploadTask> tasks, String id) {
    for (final task in tasks) {
      if (task.id == id) return task;
    }
    return null;
  }

  Future<bool> _updateTask(
    String id,
    UploadTask Function(UploadTask task) update, {
    bool rethrowErrors = false,
  }) {
    if (_disposed) return Future.value(false);
    return _serialized(() async {
      if (_disposed) return false;
      final tasks = [..._current.tasks];
      final index = tasks.indexWhere((task) => task.id == id);
      if (index < 0) return false;
      tasks[index] = update(tasks[index]);
      return await _persist(tasks, rethrowErrors: rethrowErrors);
    });
  }

  /// Optimizes the picked image, keeps the bytes locally and adds a Pending
  /// task. Processing starts right away; if the device is offline the task
  /// moves to Failed (auto-retry) and resumes with backoff when the connection
  /// returns.
  Future<UploadTask> enqueueImage({
    required Uint8List bytes,
    required String fileName,
    required MediaCategory category,
    String? entityId,
    String? replacesMediaId,
  }) async {
    final trimmedEntity = entityId?.trim();
    if (category.requiresEntityId &&
        (trimmedEntity == null || trimmedEntity.isEmpty)) {
      throw StorageException(
        code: 'entity_id_required',
        message: 'Enter the ${category.entityLabel} for this image.',
      );
    }

    final OptimizedImage optimized;
    try {
      optimized = ref
          .read(imageOptimizerProvider)
          .optimize(bytes, category: category);
    } on ImageOptimizationException catch (error) {
      throw StorageException(code: 'invalid_image', message: error.message);
    }

    final store = ref.read(uploadQueueStoreProvider);
    final id = 'upload-${const Uuid().v4()}';
    try {
      await store.saveBytes(id, 'original', optimized.originalBytes);
      await store.saveBytes(id, 'thumbnail', optimized.thumbnailBytes);
    } on UploadQueueStorageException catch (error) {
      await _discardBytes(store, id);
      throw StorageException(
        code: 'local_storage_full',
        message: error.storageFull
            ? 'This device does not have enough local storage to queue the image. Free some storage or remove queued uploads and try again.'
            : 'Could not save the image on this device. Try again.',
      );
    }

    if (_disposed) {
      await _discardBytes(store, id);
      throw const StorageException(
        code: 'queue_closed',
        message: 'The upload queue was closed before the image was saved.',
      );
    }

    final now = DateTime.now();
    final actor = ref.read(uploadQueueActorProvider);
    if (actor == null) {
      await _discardBytes(store, id);
      throw const StorageException(
        code: 'not_authenticated',
        message: 'Sign in again to queue this upload.',
      );
    }
    final task = UploadTask(
      id: id,
      orgId: ref.read(orgIdProvider),
      ownerId: actor,
      category: category,
      entityId: (trimmedEntity == null || trimmedEntity.isEmpty)
          ? null
          : trimmedEntity,
      fileName: fileName.trim().isEmpty ? 'image.webp' : fileName.trim(),
      width: optimized.width,
      height: optimized.height,
      expectedSizeBytes: optimized.originalBytes.length,
      thumbnailSizeBytes: optimized.thumbnailBytes.length,
      status: UploadTaskStatus.pending,
      error: null,
      errorCode: null,
      autoRetry: false,
      attempts: 0,
      sessionId: null,
      remoteMediaId: null,
      replacementMediaId: replacesMediaId,
      nextRetryAt: null,
      createdAt: now,
      updatedAt: now,
    );

    // Wait for build to finish so state has a value before we append.
    await future;
    if (_disposed) {
      await _discardBytes(store, id);
      throw const StorageException(
        code: 'queue_closed',
        message: 'The upload queue was closed before the image was saved.',
      );
    }
    await _purgeForeignTasks();
    try {
      await _serialized(() async {
        if (_disposed) return;
        final tasks = [..._current.tasks, task];
        await _persist(tasks, rethrowErrors: true);
      });
    } on UploadQueueStorageException catch (error) {
      await _discardBytes(store, id);
      throw StorageException(
        code: 'local_storage_full',
        message: error.storageFull
            ? 'This device does not have enough local storage to queue the image. Free some storage or remove queued uploads and try again.'
            : 'Could not save the upload queue on this device. Try again.',
      );
    }
    _scheduleNextRetry(_current.tasks);
    return task;
  }

  Future<void> _discardBytes(UploadQueueStore store, String taskId) async {
    try {
      await store.deleteTaskBytes(taskId);
    } on UploadQueueStorageException {
      // Best effort cleanup of a partial save.
    }
  }

  /// Processes every Pending task and every Failed task that is due for an
  /// automatic retry. Only one run is active at a time.
  Future<void> processQueue() async {
    if (_disposed) return;
    if (_running) {
      _rerunRequested = true;
      return;
    }
    if (!await _ensureReady()) return;
    if (_disposed) return;
    if (ref.read(uploadQueueActorProvider) == null) return;
    if (_running) {
      _rerunRequested = true;
      return;
    }
    _running = true;
    try {
      await _purgeForeignTasks();
      final ids = [for (final task in _current.tasks) task.id];
      if (ids.isNotEmpty) {
        state = AsyncData(_current.copyWith(processing: true));
      }
      for (final id in ids) {
        if (_disposed) return;
        final task = _find(_current.tasks, id);
        if (task == null) continue;
        final now = DateTime.now();
        final due =
            task.status == UploadTaskStatus.pending ||
            (task.status == UploadTaskStatus.failed &&
                task.autoRetry &&
                (task.nextRetryAt == null || !task.nextRetryAt!.isAfter(now)));
        final processable = _matchesCurrentOwner(task) && due;
        if (!processable) continue;
        await _processTask(task);
      }
    } finally {
      _running = false;
      if (!_disposed) {
        state = AsyncData(_current.copyWith(processing: false));
        _scheduleNextRetry(_current.tasks);
        if (_rerunRequested) {
          _rerunRequested = false;
          unawaited(Future<void>.delayed(Duration.zero, processQueue));
        }
      }
    }
  }

  Future<void> _processTask(UploadTask task) async {
    final store = ref.read(uploadQueueStoreProvider);
    final service = ref.read(mediaStorageServiceProvider);
    final transport = ref.read(uploadTransportProvider);

    await _updateTask(
      task.id,
      (current) => current.copyWith(
        status: UploadTaskStatus.uploading,
        autoRetry: false,
        error: null,
        errorCode: null,
        nextRetryAt: null,
        attempts: current.attempts + 1,
        updatedAt: DateTime.now(),
      ),
    );

    try {
      final original = await store.loadBytes(task.id, 'original');
      final thumbnail = await store.loadBytes(task.id, 'thumbnail');
      if (original == null || thumbnail == null) {
        throw const StorageException(
          code: 'local_file_missing',
          message:
              'The local image is no longer available. Remove this upload and choose the image again.',
        );
      }

      final reserved = await service.requestUpload(
        idempotencyKey: task.id,
        category: task.category,
        entityId: task.entityId,
        filename: task.fileName,
        fileSizeBytes: original.length,
        thumbnailSizeBytes: thumbnail.length,
        width: task.width,
        height: task.height,
        replacesMediaId: task.replacementMediaId,
      );

      if (_isCancelled(task.id)) {
        if (!reserved.alreadyCompleted && reserved.sessionId != null) {
          await _abortQuietly(reserved.sessionId);
        }
        return;
      }
      if (reserved.alreadyCompleted) {
        await _markUploaded(task.id, reserved.mediaId);
        return;
      }

      final sessionId = reserved.sessionId!;
      await _updateTask(
        task.id,
        (current) =>
            current.copyWith(sessionId: sessionId, updatedAt: DateTime.now()),
      );
      if (_isCancelled(task.id)) {
        await _abortQuietly(sessionId);
        return;
      }

      await transport.put(
        Uri.parse(reserved.uploadUrl!),
        reserved.uploadHeaders,
        original,
      );
      if (_isCancelled(task.id)) {
        await _abortQuietly(sessionId);
        return;
      }
      await transport.put(
        Uri.parse(reserved.thumbnailUploadUrl!),
        reserved.thumbnailUploadHeaders,
        thumbnail,
      );
      if (_isCancelled(task.id)) {
        await _abortQuietly(sessionId);
        return;
      }

      final finalized = await service.finalizeUpload(sessionId);
      await _markUploaded(task.id, finalized.mediaId);
    } on StorageException catch (error) {
      await _markFailed(task.id, error);
    } catch (error) {
      if (isNetworkFailure(error)) {
        await _markFailed(
          task.id,
          const StorageException(
            code: 'network_error',
            message:
                'You appear to be offline. The upload will retry when the connection returns.',
          ),
        );
      } else {
        await _markFailed(
          task.id,
          StorageException(
            code: 'upload_failed',
            message: 'Upload failed: ${redactSensitiveUrls(error.toString())}',
          ),
        );
      }
    }
  }

  Future<void> _markUploaded(String taskId, String mediaId) async {
    if (_disposed) return;
    final store = ref.read(uploadQueueStoreProvider);
    final currentTask = _find(_current.tasks, taskId);
    if (currentTask == null) return;
    if (currentTask.status == UploadTaskStatus.cancelled) {
      // Cancel won the race while finalize was in flight. Remove the media
      // that just finalized and keep the task Cancelled.
      try {
        await ref.read(mediaStorageServiceProvider).deleteMedia(mediaId);
      } catch (_) {
        // Best effort; the user can delete it from the gallery if needed.
      }
      await _discardBytes(store, taskId);
      return;
    }
    final saved = await _updateTask(
      taskId,
      (current) => current.copyWith(
        status: UploadTaskStatus.uploaded,
        autoRetry: false,
        error: null,
        errorCode: null,
        nextRetryAt: null,
        remoteMediaId: mediaId,
        sessionId: null,
        updatedAt: DateTime.now(),
      ),
    );
    if (_disposed) return;
    // Only delete local bytes once the uploaded metadata is safely persisted.
    // If the metadata write failed (for example storage full), keep the bytes
    // so a restart can replay finalize idempotently.
    if (!saved) return;
    // The server confirmed finalization; local image files are no longer
    // needed. The queue row stays visible until the user removes it.
    try {
      await store.deleteTaskBytes(taskId);
    } on UploadQueueStorageException {
      // Keeping stale local bytes is harmless; orphan cleanup removes them.
    }
  }

  Future<void> _markFailed(String taskId, StorageException error) async {
    if (_disposed) return;
    final policy = ref.read(uploadRetryPolicyProvider);
    final task = _find(_current.tasks, taskId);
    if (task == null) return;
    if (task.status == UploadTaskStatus.cancelled ||
        task.status == UploadTaskStatus.uploaded) {
      return;
    }
    final attempts = task.attempts;
    final canAutoRetry =
        error.isRetryable &&
        error.code != 'local_file_missing' &&
        attempts < policy.maxAttempts;
    final now = DateTime.now();
    final nextRetryAt = canAutoRetry
        ? now.add(policy.delayForAttempt(attempts))
        : null;
    final message = canAutoRetry
        ? 'No connection. Waiting to retry automatically.'
        : error.isRetryable
        ? 'Could not upload after $attempts attempts. Tap Retry to try again.'
        : error.message;
    await _updateTask(
      taskId,
      (current) => current.copyWith(
        status: UploadTaskStatus.failed,
        autoRetry: canAutoRetry,
        nextRetryAt: nextRetryAt,
        error: message,
        errorCode: error.code,
        updatedAt: now,
      ),
    );
  }

  /// Manual retry for a failed upload. Reuses the same idempotency key and
  /// starts a fresh automatic retry budget.
  Future<void> retryTask(String taskId) async {
    if (_disposed) return;
    final task = _find(_current.tasks, taskId);
    if (task == null || task.status != UploadTaskStatus.failed) return;
    await _updateTask(
      taskId,
      (current) => current.copyWith(
        status: UploadTaskStatus.pending,
        autoRetry: false,
        error: null,
        errorCode: null,
        nextRetryAt: null,
        attempts: 0,
        updatedAt: DateTime.now(),
      ),
    );
    _scheduleNextRetry(_current.tasks);
  }

  /// Cancels a Pending, Failed or in-flight Uploading task, releases its server
  /// reservation when a session exists, and deletes the local image files.
  /// An in-flight upload stops at the next step; if it finalized in the race
  /// window the newly created media is deleted best effort.
  Future<void> cancelTask(String taskId) async {
    if (_disposed) return;
    final task = _find(_current.tasks, taskId);
    if (task == null || !task.canCancel) return;
    final sessionId = task.sessionId;
    await _updateTask(
      taskId,
      (current) => current.copyWith(
        status: UploadTaskStatus.cancelled,
        autoRetry: false,
        nextRetryAt: null,
        error: 'Upload cancelled. The local copy was removed.',
        errorCode: 'cancelled',
        sessionId: null,
        updatedAt: DateTime.now(),
      ),
    );
    if (_disposed) return;
    final store = ref.read(uploadQueueStoreProvider);
    try {
      await store.deleteTaskBytes(taskId);
    } on UploadQueueStorageException {
      // Best effort local cleanup; orphan cleanup removes leftovers.
    }
    if (sessionId != null) {
      // Server side abort releases the reservation and removes any objects.
      unawaited(_abortQuietly(sessionId));
    }
    _scheduleNextRetry(_current.tasks);
  }

  /// Removes a finished (Uploaded/Cancelled/Failed) task row from the queue.
  Future<void> removeTask(String taskId) async {
    if (_disposed) return;
    final task = _find(_current.tasks, taskId);
    if (task == null || task.status == UploadTaskStatus.uploading) return;
    await _serialized(() async {
      if (_disposed) return;
      final tasks = [..._current.tasks]..removeWhere((t) => t.id == taskId);
      await _persist(tasks);
    });
    if (_disposed) return;
    try {
      await ref.read(uploadQueueStoreProvider).deleteTaskBytes(taskId);
    } on UploadQueueStorageException {
      // Best effort local cleanup.
    }
    _scheduleNextRetry(_current.tasks);
  }

  /// Schedules one timer for the earliest pending automatic retry and starts
  /// processing when a task is due now. Replaces a fixed polling timer.
  void _scheduleNextRetry(List<UploadTask> tasks) {
    if (_disposed) return;
    final now = DateTime.now();
    DateTime? earliest;
    var hasDue = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    // Signed-out or other-identity tasks must never schedule processing: a
    // skipped Pending task would otherwise re-queue itself forever.
    if (ref.read(uploadQueueActorProvider) == null) return;
    for (final task in tasks) {
      if (!_matchesCurrentOwner(task)) continue;
      if (task.status == UploadTaskStatus.pending) {
        hasDue = true;
        continue;
      }
      if (task.status == UploadTaskStatus.failed && task.autoRetry) {
        final at = task.nextRetryAt;
        if (at == null || !at.isAfter(now)) {
          hasDue = true;
        } else if (earliest == null || at.isBefore(earliest)) {
          earliest = at;
        }
      }
    }
    if (earliest != null) {
      _retryTimer = Timer(earliest.difference(now), () {
        _retryTimer = null;
        if (!_disposed) unawaited(processQueue());
      });
    }
    if (hasDue && !_running) {
      unawaited(
        Future<void>.delayed(Duration.zero, () {
          if (!_disposed) unawaited(processQueue());
        }),
      );
    }
  }
}
