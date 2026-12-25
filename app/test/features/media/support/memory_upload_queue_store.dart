import 'dart:typed_data';

import 'package:infernal_ink_steel/features/media/data/upload_queue_store.dart';

/// In-memory stand-in for the persistent upload queue stores. It behaves like
/// a device store: metadata and raw bytes survive controller rebuilds, and
/// failures can be injected to test storage exhaustion handling.
class MemoryUploadQueueStore implements UploadQueueStore {
  List<Map<String, dynamic>> tasks = [];
  final Map<String, Uint8List> blobs = {};
  bool failSaveBytes = false;
  bool failSaveTasks = false;
  bool failLoadBytes = false;
  bool storageFull = true;
  int saveTasksCalls = 0;
  int cleanupCalls = 0;

  String blobKey(String taskId, String variant) => '$taskId:$variant';

  List<String> get blobKeys => blobs.keys.toList()..sort();

  Uint8List? blob(String taskId, String variant) =>
      blobs[blobKey(taskId, variant)];

  @override
  Future<List<Map<String, dynamic>>> loadTasks() async {
    return [for (final task in tasks) Map<String, dynamic>.from(task)];
  }

  @override
  Future<void> saveTasks(List<Map<String, dynamic>> next) async {
    saveTasksCalls++;
    if (failSaveTasks) {
      throw UploadQueueStorageException(
        'Local storage rejected the queue.',
        storageFull: storageFull,
      );
    }
    tasks = [for (final task in next) Map<String, dynamic>.from(task)];
  }

  @override
  Future<void> saveBytes(String taskId, String variant, Uint8List bytes) async {
    if (failSaveBytes) {
      throw UploadQueueStorageException(
        'Local storage rejected the image.',
        storageFull: storageFull,
      );
    }
    blobs[blobKey(taskId, variant)] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List?> loadBytes(String taskId, String variant) async {
    if (failLoadBytes) {
      throw const UploadQueueStorageException('Could not read the image.');
    }
    final bytes = blobs[blobKey(taskId, variant)];
    return bytes == null ? null : Uint8List.fromList(bytes);
  }

  @override
  Future<void> deleteTaskBytes(String taskId) async {
    blobs.remove(blobKey(taskId, 'original'));
    blobs.remove(blobKey(taskId, 'thumbnail'));
  }

  @override
  Future<void> cleanupOrphanBytes(Set<String> keepTaskIds) async {
    cleanupCalls++;
    blobs.removeWhere((key, _) {
      final separator = key.lastIndexOf(':');
      final taskId = separator < 0 ? key : key.substring(0, separator);
      return !keepTaskIds.contains(taskId);
    });
  }
}
