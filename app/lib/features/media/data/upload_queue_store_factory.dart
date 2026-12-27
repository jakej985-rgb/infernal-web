import 'dart:typed_data';

import 'upload_queue_store.dart';
import 'upload_queue_store_stub.dart'
    if (dart.library.js_interop) 'upload_queue_store_web.dart'
    if (dart.library.io) 'upload_queue_store_io.dart'
    as platform;

/// Opens the platform upload queue store: IndexedDB on Flutter Web and private
/// app files on Android, iOS and desktop.
Future<UploadQueueStore> openDefaultUploadQueueStore() =>
    platform.openDefaultUploadQueueStore();

/// Opens the platform store once on first use and then reuses it. Keeping the
/// provider synchronous lets tests and widgets share one store instance.
class LazyDefaultUploadQueueStore implements UploadQueueStore {
  Future<UploadQueueStore>? _store;

  Future<UploadQueueStore> get _resolved =>
      _store ??= openDefaultUploadQueueStore();

  @override
  Future<List<Map<String, dynamic>>> loadTasks() async =>
      (await _resolved).loadTasks();

  @override
  Future<void> saveTasks(List<Map<String, dynamic>> tasks) async =>
      (await _resolved).saveTasks(tasks);

  @override
  Future<void> saveBytes(
    String taskId,
    String variant,
    Uint8List bytes,
  ) async => (await _resolved).saveBytes(taskId, variant, bytes);

  @override
  Future<Uint8List?> loadBytes(String taskId, String variant) async =>
      (await _resolved).loadBytes(taskId, variant);

  @override
  Future<void> deleteTaskBytes(String taskId) async =>
      (await _resolved).deleteTaskBytes(taskId);

  @override
  Future<void> cleanupOrphanBytes(Set<String> keepTaskIds) async =>
      (await _resolved).cleanupOrphanBytes(keepTaskIds);
}
