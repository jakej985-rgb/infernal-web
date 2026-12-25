@TestOn('browser')
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/media/data/upload_queue_store.dart';
import 'package:infernal_ink_steel/features/media/data/upload_queue_store_web.dart';

String _databaseName(String label) =>
    'infernal_test_${label}_${DateTime.now().microsecondsSinceEpoch}';

Map<String, dynamic> _taskRow(
  String id, {
  String status = 'pending',
  String? nextRetryAt,
}) {
  final now = DateTime.now().toIso8601String();
  return {
    'id': id,
    'orgId': 'shop-a',
    'category': 'portfolio',
    'entityId': null,
    'fileName': '$id.webp',
    'width': 2560,
    'height': 1440,
    'expectedSizeBytes': 256,
    'thumbnailSizeBytes': 12,
    'status': status,
    'error': null,
    'errorCode': null,
    'autoRetry': status == 'failed',
    'attempts': 1,
    'sessionId': 'session-1',
    'remoteMediaId': null,
    'replacementMediaId': 'media-old',
    'nextRetryAt': nextRetryAt,
    'createdAt': now,
    'updatedAt': now,
  };
}

void main() {
  test(
    'device storage in IndexedDB returns empty before anything is saved',
    () async {
      final store = IndexedDbUploadQueueStore(
        databaseName: _databaseName('empty'),
      );
      expect(await store.loadTasks(), isEmpty);
      expect(await store.loadBytes('upload-1', 'original'), isNull);
      await store.deleteTaskBytes('upload-1');
    },
  );

  test(
    'metadata and raw image bytes survive a page refresh (new store instance)',
    () async {
      final name = _databaseName('refresh');
      final store = IndexedDbUploadQueueStore(databaseName: name);
      final nextRetry = DateTime.now()
          .add(const Duration(seconds: 30))
          .toIso8601String();
      final rows = [
        _taskRow('upload-1', status: 'failed', nextRetryAt: nextRetry),
        _taskRow('upload-2'),
      ];
      // Every byte value including zero and 0xFF survives unchanged.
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

      // A fresh instance opens the same IndexedDB database, as after a
      // browser refresh or tab restart.
      final reopened = IndexedDbUploadQueueStore(databaseName: name);
      final loaded = await reopened.loadTasks();
      expect(loaded.map((row) => row['id']), ['upload-1', 'upload-2']);
      expect(loaded.first['status'], 'failed');
      expect(loaded.first['nextRetryAt'], nextRetry);
      expect(loaded.first['replacementMediaId'], 'media-old');
      expect(loaded.first['autoRetry'], isTrue);
      expect(await reopened.loadBytes('upload-1', 'original'), original);
      expect(await reopened.loadBytes('upload-1', 'thumbnail'), thumbnail);
      expect(await reopened.loadBytes('upload-missing', 'original'), isNull);
      await expectLater(
        reopened.loadBytes('upload-1', 'other'),
        throwsA(isA<UploadQueueStorageException>()),
      );

      // Overwriting the task list persists across another reopen.
      await reopened.saveTasks([_taskRow('upload-3', status: 'uploaded')]);
      final third = IndexedDbUploadQueueStore(databaseName: name);
      final updated = await third.loadTasks();
      expect(updated.map((row) => row['id']), ['upload-3']);
      expect(updated.single['status'], 'uploaded');
    },
  );

  test('deletes task bytes and cleans orphaned blobs', () async {
    final store = IndexedDbUploadQueueStore(
      databaseName: _databaseName('cleanup'),
    );
    final a = Uint8List.fromList([1, 2, 3]);
    final b = Uint8List.fromList([4, 5, 6]);
    await store.saveBytes('keep', 'original', a);
    await store.saveBytes('keep', 'thumbnail', b);
    await store.saveBytes('orphan', 'original', a);
    await store.saveBytes('orphan', 'thumbnail', b);

    await store.cleanupOrphanBytes({'keep'});
    expect(await store.loadBytes('keep', 'original'), a);
    expect(await store.loadBytes('keep', 'thumbnail'), b);
    expect(await store.loadBytes('orphan', 'original'), isNull);
    expect(await store.loadBytes('orphan', 'thumbnail'), isNull);

    await store.deleteTaskBytes('keep');
    expect(await store.loadBytes('keep', 'original'), isNull);
    expect(await store.loadBytes('keep', 'thumbnail'), isNull);
    // Deleting missing keys is a no-op.
    await store.deleteTaskBytes('keep');
  });

  test('rejects unsafe task ids', () async {
    final store = IndexedDbUploadQueueStore(databaseName: _databaseName('ids'));
    for (final badId in ['', 'a:b', '../x', 'task/1', 'x' * 101]) {
      await expectLater(
        store.saveBytes(badId, 'original', Uint8List.fromList([1])),
        throwsA(isA<UploadQueueStorageException>()),
      );
      await expectLater(
        store.loadBytes(badId, 'original'),
        throwsA(isA<UploadQueueStorageException>()),
      );
    }
  });
}
