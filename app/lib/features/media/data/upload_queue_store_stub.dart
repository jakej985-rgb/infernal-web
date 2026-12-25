import 'upload_queue_store.dart';

/// Fallback for platforms without an IndexedDB or file-based implementation.
Future<UploadQueueStore> openDefaultUploadQueueStore() {
  throw UnsupportedError(
    'The offline upload queue is not supported on this platform.',
  );
}
