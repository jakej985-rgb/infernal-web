import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'upload_queue_store.dart';

/// Opens the browser IndexedDB upload queue store (Flutter Web).
Future<UploadQueueStore> openDefaultUploadQueueStore() async {
  return IndexedDbUploadQueueStore();
}

/// Browser IndexedDB store for the offline upload queue.
///
/// Metadata is saved in the `meta` object store and the raw WebP bytes are
/// saved as typed arrays in the `blobs` object store. IndexedDB stores binary
/// data natively (no Base64, no localStorage size limit) and keeps it across
/// page refreshes and browser restarts.
class IndexedDbUploadQueueStore implements UploadQueueStore {
  IndexedDbUploadQueueStore({this.databaseName = defaultDatabaseName});

  static const String defaultDatabaseName = 'infernal_media_upload_queue';
  static const int _databaseVersion = 1;
  static const String _metaStore = 'meta';
  static const String _blobStore = 'blobs';
  static const String _tasksKey = 'tasks';
  static const Duration _openTimeout = Duration(seconds: 10);

  final String databaseName;

  web.IDBDatabase? _database;
  Future<web.IDBDatabase>? _opening;

  Future<web.IDBDatabase> _open() {
    final existing = _database;
    if (existing != null) return Future.value(existing);
    final inFlight = _opening;
    if (inFlight != null) return inFlight;
    final opening = _openDatabase();
    _opening = opening;
    opening.then(
      (db) {
        _database = db;
        _opening = null;
      },
      onError: (_) {
        _opening = null;
      },
    );
    return opening;
  }

  Future<web.IDBDatabase> _openDatabase() {
    final completer = Completer<web.IDBDatabase>();
    final web.IDBOpenDBRequest request;
    try {
      request = web.window.indexedDB.open(databaseName, _databaseVersion);
    } catch (_) {
      return Future.error(
        const UploadQueueStorageException(
          'Local upload storage is not available in this browser.',
        ),
      );
    }

    request.onupgradeneeded = ((web.Event _) {
      final db = request.result as web.IDBDatabase;
      if (!db.objectStoreNames.contains(_metaStore)) {
        db.createObjectStore(_metaStore);
      }
      if (!db.objectStoreNames.contains(_blobStore)) {
        db.createObjectStore(_blobStore);
      }
    }).toJS;

    request.onsuccess = ((web.Event _) {
      final db = request.result as web.IDBDatabase;
      // Close this connection if another tab needs to upgrade the database.
      db.onversionchange = ((web.Event _) {
        db.close();
        if (identical(_database, db)) {
          _database = null;
          _opening = null;
        }
      }).toJS;
      if (!completer.isCompleted) completer.complete(db);
    }).toJS;

    request.onerror = ((web.Event _) {
      if (!completer.isCompleted) {
        completer.completeError(_mapError(request.error));
      }
    }).toJS;

    return completer.future.timeout(
      _openTimeout,
      onTimeout: () => throw const UploadQueueStorageException(
        'Local upload storage took too long to open. Close other tabs and try again.',
      ),
    );
  }

  UploadQueueStorageException _mapError(web.DOMException? error) {
    if (error != null && error.name == 'QuotaExceededError') {
      return const UploadQueueStorageException(
        'This browser does not have enough local storage to queue the image.',
        storageFull: true,
      );
    }
    return const UploadQueueStorageException(
      'Could not access the local upload queue in this browser.',
    );
  }

  String _blobKey(String taskId, String variant) => '$taskId:$variant';

  @override
  Future<List<Map<String, dynamic>>> loadTasks() async {
    final raw = await _readString(_metaStore, _tasksKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final entry in decoded)
          if (entry is Map) Map<String, dynamic>.from(entry),
      ];
    } on FormatException {
      return const [];
    }
  }

  @override
  Future<void> saveTasks(List<Map<String, dynamic>> tasks) async {
    await _write(_metaStore, _tasksKey, jsonEncode(tasks).toJS);
  }

  @override
  Future<void> saveBytes(String taskId, String variant, Uint8List bytes) async {
    validateUploadTaskId(taskId);
    validateUploadVariant(variant);
    await _write(_blobStore, _blobKey(taskId, variant), bytes.toJS);
  }

  @override
  Future<Uint8List?> loadBytes(String taskId, String variant) async {
    validateUploadTaskId(taskId);
    validateUploadVariant(variant);
    final value = await _readValue(_blobStore, _blobKey(taskId, variant));
    if (value == null) return null;
    try {
      final array = value as JSUint8Array;
      return Uint8List.fromList(array.toDart);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> deleteTaskBytes(String taskId) async {
    validateUploadTaskId(taskId);
    await _delete(_blobStore, _blobKey(taskId, 'original'));
    await _delete(_blobStore, _blobKey(taskId, 'thumbnail'));
  }

  @override
  Future<void> cleanupOrphanBytes(Set<String> keepTaskIds) async {
    try {
      final keys = await _allKeys(_blobStore);
      for (final key in keys) {
        final separator = key.lastIndexOf(':');
        final taskId = separator < 0 ? key : key.substring(0, separator);
        if (keepTaskIds.contains(taskId)) continue;
        await _delete(_blobStore, key);
      }
    } on UploadQueueStorageException {
      // Orphan cleanup is best effort; it must never block the queue.
    }
  }

  Future<JSAny?> _readValue(String storeName, String key) async {
    final db = await _open();
    final tx = db.transaction(storeName.toJS, 'readonly');
    final store = tx.objectStore(storeName);
    final request = store.get(key.toJS);
    final completer = Completer<JSAny?>();
    request.onsuccess = ((web.Event _) {
      if (!completer.isCompleted) completer.complete(request.result);
    }).toJS;
    request.onerror = ((web.Event _) {
      if (!completer.isCompleted) {
        completer.completeError(_mapError(request.error));
      }
    }).toJS;
    return await completer.future;
  }

  Future<String?> _readString(String storeName, String key) async {
    final value = await _readValue(storeName, key);
    if (value == null) return null;
    try {
      return (value as JSString).toDart;
    } catch (_) {
      return null;
    }
  }

  Future<void> _write(String storeName, String key, JSAny? value) async {
    final db = await _open();
    final tx = db.transaction(storeName.toJS, 'readwrite');
    final completer = Completer<void>();
    web.DOMException? requestError;
    tx.oncomplete = ((web.Event _) {
      if (!completer.isCompleted) completer.complete();
    }).toJS;
    tx.onabort = ((web.Event _) {
      if (!completer.isCompleted) {
        completer.completeError(_mapError(requestError ?? tx.error));
      }
    }).toJS;
    final store = tx.objectStore(storeName);
    final request = store.put(value, key.toJS);
    request.onerror = ((web.Event _) {
      requestError = request.error;
    }).toJS;
    await completer.future;
  }

  Future<void> _delete(String storeName, String key) async {
    final db = await _open();
    final tx = db.transaction(storeName.toJS, 'readwrite');
    final completer = Completer<void>();
    web.DOMException? requestError;
    tx.oncomplete = ((web.Event _) {
      if (!completer.isCompleted) completer.complete();
    }).toJS;
    tx.onabort = ((web.Event _) {
      if (!completer.isCompleted) {
        completer.completeError(_mapError(requestError ?? tx.error));
      }
    }).toJS;
    final store = tx.objectStore(storeName);
    final request = store.delete(key.toJS);
    request.onerror = ((web.Event _) {
      requestError = request.error;
    }).toJS;
    await completer.future;
  }

  Future<List<String>> _allKeys(String storeName) async {
    final db = await _open();
    final tx = db.transaction(storeName.toJS, 'readonly');
    final store = tx.objectStore(storeName);
    final request = store.getAllKeys();
    final completer = Completer<List<String>>();
    request.onsuccess = ((web.Event _) {
      try {
        final raw = request.result as JSArray<JSAny?>;
        final keys = <String>[];
        for (final item in raw.toDart) {
          if (item != null) keys.add((item as JSString).toDart);
        }
        if (!completer.isCompleted) completer.complete(keys);
      } catch (error) {
        if (!completer.isCompleted) {
          completer.completeError(
            const UploadQueueStorageException(
              'Could not read the local upload queue in this browser.',
            ),
          );
        }
      }
    }).toJS;
    request.onerror = ((web.Event _) {
      if (!completer.isCompleted) {
        completer.completeError(_mapError(request.error));
      }
    }).toJS;
    return await completer.future;
  }
}
