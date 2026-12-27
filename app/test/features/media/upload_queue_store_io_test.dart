@TestOn('vm')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/media/data/upload_queue_store.dart';
import 'package:infernal_ink_steel/features/media/data/upload_queue_store_io.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('upload_queue_io_test_');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test(
    'stores metadata and raw WebP files that survive a new store instance',
    () async {
      final store = IoUploadQueueStore(root);
      final now = DateTime.now();
      final rows = [
        {
          'id': 'upload-1',
          'orgId': 'shop-a',
          'category': 'portfolio',
          'status': 'failed',
          'autoRetry': true,
          'nextRetryAt': now.add(const Duration(seconds: 15)).toIso8601String(),
          'replacementMediaId': 'media-old',
          'expectedSizeBytes': 256,
          'thumbnailSizeBytes': 12,
        },
      ];
      final original = Uint8List.fromList(List.generate(256, (i) => i));
      final thumbnail = Uint8List.fromList([
        0x52,
        0x49,
        0x46,
        0x46,
        0x01,
        0x02,
        0x03,
        0x04,
        0x57,
        0x45,
        0x42,
        0x50,
      ]);

      await store.saveTasks(rows);
      await store.saveBytes('upload-1', 'original', original);
      await store.saveBytes('upload-1', 'thumbnail', thumbnail);

      // Files are stored as binary WebP blobs, not Base64 text.
      final originalFile = File(
        '${root.path}${Platform.pathSeparator}blobs${Platform.pathSeparator}upload-1${Platform.pathSeparator}original.webp',
      );
      final thumbnailFile = File(
        '${root.path}${Platform.pathSeparator}blobs${Platform.pathSeparator}upload-1${Platform.pathSeparator}thumbnail.webp',
      );
      expect(await originalFile.exists(), isTrue);
      expect(await thumbnailFile.exists(), isTrue);
      expect(await originalFile.length(), 256);
      expect(await originalFile.readAsBytes(), original);
      expect(await thumbnailFile.readAsBytes(), thumbnail);
      expect(
        File('${root.path}${Platform.pathSeparator}queue.json').existsSync(),
        isTrue,
      );
      // Atomic writes leave no temporary files behind.
      final leftovers = root
          .listSync(recursive: true)
          .where((entity) => entity.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);

      // A new store instance (app restart) reads the same data back.
      final reopened = IoUploadQueueStore(root);
      final loaded = await reopened.loadTasks();
      expect(loaded, hasLength(1));
      expect(loaded.single['id'], 'upload-1');
      expect(loaded.single['replacementMediaId'], 'media-old');
      expect(loaded.single['nextRetryAt'], rows.single['nextRetryAt']);
      expect(await reopened.loadBytes('upload-1', 'original'), original);
      expect(await reopened.loadBytes('upload-1', 'thumbnail'), thumbnail);
      await expectLater(
        reopened.loadBytes('upload-1', 'other'),
        throwsA(isA<UploadQueueStorageException>()),
      );
      expect(await reopened.loadBytes('upload-missing', 'original'), isNull);

      // Overwriting metadata replaces the previous list.
      await reopened.saveTasks(const []);
      expect(await store.loadTasks(), isEmpty);
    },
  );

  test('deletes task files and cleans orphaned files', () async {
    final store = IoUploadQueueStore(root);
    final bytes = Uint8List.fromList([1, 2, 3, 4]);
    await store.saveBytes('keep', 'original', bytes);
    await store.saveBytes('keep', 'thumbnail', bytes);
    await store.saveBytes('orphan', 'original', bytes);
    await store.saveBytes('orphan', 'thumbnail', bytes);

    await store.cleanupOrphanBytes({'keep'});
    expect(await store.loadBytes('keep', 'original'), bytes);
    expect(await store.loadBytes('keep', 'thumbnail'), bytes);
    expect(await store.loadBytes('orphan', 'original'), isNull);
    expect(
      Directory(
        '${root.path}${Platform.pathSeparator}blobs${Platform.pathSeparator}orphan',
      ).existsSync(),
      isFalse,
    );

    // A stray file inside the blobs directory is also removed.
    final stray = File(
      '${root.path}${Platform.pathSeparator}blobs${Platform.pathSeparator}stray.bin',
    );
    await stray.writeAsBytes(bytes);
    await store.cleanupOrphanBytes({'keep'});
    expect(await stray.exists(), isFalse);

    await store.deleteTaskBytes('keep');
    expect(await store.loadBytes('keep', 'original'), isNull);
    expect(await store.loadBytes('keep', 'thumbnail'), isNull);
    // Deleting a task without files is a no-op.
    await store.deleteTaskBytes('keep');
  });

  test('returns an empty queue for malformed or missing metadata', () async {
    final store = IoUploadQueueStore(root);
    expect(await store.loadTasks(), isEmpty);

    await File(
      '${root.path}${Platform.pathSeparator}queue.json',
    ).writeAsString('{not valid json');
    expect(await store.loadTasks(), isEmpty);
    await File(
      '${root.path}${Platform.pathSeparator}queue.json',
    ).writeAsString('{"unexpected": "object"}');
    expect(await store.loadTasks(), isEmpty);

    // Saving recovers the queue file.
    await store.saveTasks([
      {'id': 'upload-2', 'status': 'pending'},
    ]);
    expect((await store.loadTasks()).single['id'], 'upload-2');
  });

  test('rejects unsafe task ids and variants', () async {
    final store = IoUploadQueueStore(root);
    final bytes = Uint8List.fromList([1]);
    for (final badId in ['../escape', 'a/b', '', 'task:1']) {
      await expectLater(
        store.saveBytes(badId, 'original', bytes),
        throwsA(isA<UploadQueueStorageException>()),
      );
      await expectLater(
        store.loadBytes(badId, 'original'),
        throwsA(isA<UploadQueueStorageException>()),
      );
    }
    await expectLater(
      store.saveBytes('safe-id', '../original', bytes),
      throwsA(isA<UploadQueueStorageException>()),
    );
    await expectLater(
      store.deleteTaskBytes('../../etc'),
      throwsA(isA<UploadQueueStorageException>()),
    );
  });

  test('maps disk errors and rejects writes that cannot be completed', () async {
    final full = mapUploadQueueIoError(
      FileSystemException(
        'write failed',
        'queue.json',
        OSError('No space left on device', 28),
      ),
    );
    expect(full.storageFull, isTrue);
    expect(full.message, contains('enough local storage'));

    final diskFullWindows = mapUploadQueueIoError(
      FileSystemException(
        'write failed',
        'queue.json',
        OSError('There is not enough space on the disk', 112),
      ),
    );
    expect(diskFullWindows.storageFull, isTrue);

    final other = mapUploadQueueIoError(
      FileSystemException(
        'permission denied',
        'queue.json',
        OSError('EACCES', 13),
      ),
    );
    expect(other.storageFull, isFalse);

    // A directory can never be replaced by a file: the store raises a queue
    // storage error and removes its temporary file.
    final store = IoUploadQueueStore(root);
    final blocked = Directory(
      '${root.path}${Platform.pathSeparator}blobs${Platform.pathSeparator}task-1${Platform.pathSeparator}original.webp',
    );
    await blocked.create(recursive: true);
    await expectLater(
      store.saveBytes('task-1', 'original', Uint8List.fromList([1, 2, 3])),
      throwsA(
        isA<UploadQueueStorageException>().having(
          (e) => e.storageFull,
          'storageFull',
          isFalse,
        ),
      ),
    );
    final temp = File('${blocked.path}.tmp');
    expect(await temp.exists(), isFalse);
  });
}
