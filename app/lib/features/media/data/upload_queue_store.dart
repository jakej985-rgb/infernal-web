import 'dart:typed_data';

/// Raised when the local upload queue cannot read or write its storage.
/// [storageFull] is true when the device or browser refused the write because
/// the local storage quota is exhausted.
class UploadQueueStorageException implements Exception {
  const UploadQueueStorageException(this.message, {this.storageFull = false});

  final String message;
  final bool storageFull;

  @override
  String toString() => message;
}

/// Persistent storage for the offline upload queue.
///
/// Task metadata (including the stable idempotency key and the session id) is
/// stored separately from the raw optimized WebP bytes, so images are never
/// wrapped in Base64 and never count against small key/value stores.
/// Implementations:
///   * `IndexedDbUploadQueueStore` on Flutter Web (browser IndexedDB).
///   * `IoUploadQueueStore` on Android, iOS and desktop (private app files).
abstract class UploadQueueStore {
  /// Returns the persisted queue rows. Returns an empty list when nothing has
  /// been saved yet or when the metadata is unreadable.
  Future<List<Map<String, dynamic>>> loadTasks();

  /// Persists the full queue metadata list.
  Future<void> saveTasks(List<Map<String, dynamic>> tasks);

  /// Stores the original or thumbnail WebP bytes for one task. [variant] is
  /// `original` or `thumbnail`.
  Future<void> saveBytes(String taskId, String variant, Uint8List bytes);

  /// Returns the stored bytes, or null when the file is missing or unreadable.
  Future<Uint8List?> loadBytes(String taskId, String variant);

  /// Removes both stored image files for one task.
  Future<void> deleteTaskBytes(String taskId);

  /// Removes stored image files that do not belong to any task in
  /// [keepTaskIds]. Used to clean up after crashes or cancelled uploads.
  Future<void> cleanupOrphanBytes(Set<String> keepTaskIds);
}

final RegExp _safeTaskId = RegExp(r'^[A-Za-z0-9_-]{1,100}$');

/// Task ids become part of storage keys and file names, so only safe ids are
/// accepted.
void validateUploadTaskId(String taskId) {
  if (!_safeTaskId.hasMatch(taskId)) {
    throw const UploadQueueStorageException('Invalid upload task id.');
  }
}

void validateUploadVariant(String variant) {
  if (variant != 'original' && variant != 'thumbnail') {
    throw const UploadQueueStorageException('Invalid upload image variant.');
  }
}
