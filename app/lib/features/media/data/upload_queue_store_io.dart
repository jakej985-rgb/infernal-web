import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'upload_queue_store.dart';

/// Opens the platform file store in the app's private support directory
/// (Android, iOS, macOS, Linux, Windows).
Future<UploadQueueStore> openDefaultUploadQueueStore() async {
  final base = await getApplicationSupportDirectory();
  final root = Directory(
    '${base.path}${Platform.pathSeparator}media_upload_queue',
  );
  return IoUploadQueueStore(root);
}

/// File-based upload queue store. Layout inside [root]:
///   `queue.json`                       task metadata (atomic replace)
///   `blobs/<taskId>/original.webp`     optimized original bytes
///   `blobs/<taskId>/thumbnail.webp`    grid thumbnail bytes
///
/// Images are written as raw bytes, so there is no Base64 expansion, and each
/// file is written to a temporary name and renamed so a crash cannot leave a
/// half-written image in place.
class IoUploadQueueStore implements UploadQueueStore {
  IoUploadQueueStore(this.root);

  final Directory root;

  static const String _tasksFileName = 'queue.json';
  static const String _blobsDirName = 'blobs';
  static const String _tmpSuffix = '.tmp';

  String get _sep => Platform.pathSeparator;

  File get _tasksFile => File('${root.path}$_sep$_tasksFileName');

  Directory get _blobsDir => Directory('${root.path}$_sep$_blobsDirName');

  Directory _taskDir(String taskId) =>
      Directory('${_blobsDir.path}$_sep$taskId');

  File _blobFile(String taskId, String variant) =>
      File('${_taskDir(taskId).path}$_sep$variant.webp');

  @override
  Future<List<Map<String, dynamic>>> loadTasks() async {
    final file = _tasksFile;
    try {
      if (!await file.exists()) return const [];
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final entry in decoded)
          if (entry is Map) Map<String, dynamic>.from(entry),
      ];
    } on FormatException {
      // Unreadable metadata must not crash the app. The queue starts empty;
      // orphaned image files are removed by cleanupOrphanBytes.
      return const [];
    } on FileSystemException catch (error) {
      throw mapUploadQueueIoError(error);
    }
  }

  @override
  Future<void> saveTasks(List<Map<String, dynamic>> tasks) async {
    final encoded = utf8.encode(jsonEncode(tasks));
    await _atomicWrite(_tasksFile, encoded);
  }

  @override
  Future<void> saveBytes(String taskId, String variant, Uint8List bytes) async {
    validateUploadTaskId(taskId);
    validateUploadVariant(variant);
    await _atomicWrite(_blobFile(taskId, variant), bytes);
  }

  @override
  Future<Uint8List?> loadBytes(String taskId, String variant) async {
    validateUploadTaskId(taskId);
    validateUploadVariant(variant);
    final file = _blobFile(taskId, variant);
    try {
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } on FileSystemException catch (error) {
      throw mapUploadQueueIoError(error);
    }
  }

  @override
  Future<void> deleteTaskBytes(String taskId) async {
    validateUploadTaskId(taskId);
    final dir = _taskDir(taskId);
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } on FileSystemException catch (error) {
      throw mapUploadQueueIoError(error);
    }
  }

  @override
  Future<void> cleanupOrphanBytes(Set<String> keepTaskIds) async {
    try {
      final blobs = _blobsDir;
      if (!await blobs.exists()) return;
      await for (final entity in blobs.list(followLinks: false)) {
        final name = entity.uri.pathSegments.lastWhere(
          (segment) => segment.isNotEmpty,
          orElse: () => '',
        );
        if (keepTaskIds.contains(name)) continue;
        if (entity is Directory) {
          await entity.delete(recursive: true);
        } else if (entity is File) {
          await entity.delete();
        }
      }
    } on FileSystemException {
      // Orphan cleanup is best effort; it must never block the queue.
    }
  }

  Future<void> _atomicWrite(File target, List<int> bytes) async {
    File? temp;
    try {
      await target.parent.create(recursive: true);
      temp = File('${target.path}$_tmpSuffix');
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(target.path);
      temp = null;
    } on FileSystemException catch (error) {
      throw mapUploadQueueIoError(error);
    } finally {
      if (temp != null) {
        try {
          if (await temp.exists()) await temp.delete();
        } on FileSystemException {
          // Ignore cleanup failures for the temporary file.
        }
      }
    }
  }
}

/// Maps file system errors to a queue storage error. Out-of-space errors are
/// reported as [UploadQueueStorageException.storageFull].
UploadQueueStorageException mapUploadQueueIoError(FileSystemException error) {
  final code = error.osError?.errorCode;
  final text = '${error.message} ${error.osError?.message ?? ''}'.toLowerCase();
  final full =
      code == 28 || // ENOSPC (Linux, Android, macOS)
      code == 112 || // ERROR_DISK_FULL (Windows)
      text.contains('no space') ||
      text.contains('disk full') ||
      text.contains('quota');
  return UploadQueueStorageException(
    full
        ? 'This device does not have enough local storage to queue the image.'
        : 'Could not save the upload queue on this device.',
    storageFull: full,
  );
}
