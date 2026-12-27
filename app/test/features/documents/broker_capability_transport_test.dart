import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:infernal_ink_steel/features/media/data/upload_transport.dart';
import 'package:infernal_ink_steel/features/media/domain/media_models.dart';
import 'package:infernal_ink_steel/features/media/domain/upload_task.dart';
import 'package:infernal_ink_steel/shared/core/storage/direct_object_transport.dart';
import 'package:infernal_ink_steel/shared/core/storage/redacted_storage_errors.dart';

void main() {
  final capPutUrl = Uri.parse(
    'https://infernal-r2-signing-broker-staging.jakej985.workers.dev/v1/cap/put?t=eyJvcCI6InB1dCJ9.deadbeef',
  );
  final capGetUrl = Uri.parse(
    'https://infernal-r2-signing-broker-staging.jakej985.workers.dev/v1/cap/get?t=eyJvcCI6ImdldCJ9.cafebabe',
  );

  test('DirectObjectTransport maps broker 401/403 expired and 409 replay cleanly without leaking token', () async {
    final putExpired = DirectObjectTransport(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({'error': 'expired', 'code': 'capability_token_expired'}),
          401,
        ),
      ),
    );
    await expectLater(
      () => putExpired.putBytes(
        capPutUrl,
        {'Content-Type': 'image/jpeg', 'Content-Length': '4'},
        Uint8List(4),
      ),
      throwsA(
        isA<PrivateStorageException>()
            .having((e) => e.code, 'code', 'upload_expired')
            .having((e) => e.statusCode, 'statusCode', 401)
            .having((e) => e.isExpiredUrl, 'isExpiredUrl', isTrue)
            .having((e) => e.message, 'redacted', isNot(contains('deadbeef'))),
      ),
    );

    final putReplay = DirectObjectTransport(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({'error': 'replayed', 'code': 'capability_replayed'}),
          409,
        ),
      ),
    );
    await expectLater(
      () => putReplay.putBytes(capPutUrl, {'Content-Type': 'image/jpeg'}, Uint8List(4)),
      throwsA(
        isA<PrivateStorageException>()
            .having((e) => e.code, 'code', 'upload_replayed')
            .having((e) => e.statusCode, 'statusCode', 409)
            .having((e) => e.message, 'redacted', isNot(contains('deadbeef'))),
      ),
    );

    final getExpired = DirectObjectTransport(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({'error': 'expired', 'code': 'capability_token_expired'}),
          401,
        ),
      ),
    );
    await expectLater(
      () => getExpired.getBytes(capGetUrl, maxBytes: 1024),
      throwsA(
        isA<PrivateStorageException>()
            .having((e) => e.code, 'code', 'url_expired')
            .having((e) => e.statusCode, 'statusCode', 401)
            .having((e) => e.isExpiredUrl, 'isExpiredUrl', isTrue)
            .having((e) => e.message, 'redacted', isNot(contains('cafebabe'))),
      ),
    );
  });

  test('HttpUploadTransport strips Content-Length and marks broker 401/403/409 non-retryable', () async {
    Map<String, String>? seenHeaders;
    final okTransport = HttpUploadTransport(
      client: MockClient((req) async {
        seenHeaders = req.headers;
        return http.Response(jsonEncode({'status': 'ok'}), 200);
      }),
    );
    await okTransport.put(
      capPutUrl,
      {'Content-Type': 'image/webp', 'Content-Length': '8'},
      Uint8List(8),
    );
    expect(seenHeaders?.containsKey('Content-Length'), isFalse);
    expect(seenHeaders?.containsKey('content-length'), isFalse);
    expect(seenHeaders?['Content-Type'], 'image/webp');

    for (final entry in [(401, 'upload_expired'), (403, 'upload_expired'), (409, 'upload_replayed')]) {
      final t = HttpUploadTransport(
        client: MockClient((_) async => http.Response('{}', entry.$1)),
      );
      await expectLater(
        () => t.put(capPutUrl, {'Content-Type': 'image/webp'}, Uint8List(4)),
        throwsA(
          isA<StorageException>()
              .having((e) => e.code, 'code', entry.$2)
              .having((e) => e.statusCode, 'statusCode', entry.$1)
              .having((e) => e.isRetryable, 'isRetryable', isFalse)
              .having((e) => e.message, 'redacted', isNot(contains('deadbeef'))),
        ),
      );
    }
  });

  test('redactSensitiveUrls redacts broker capability query tokens', () {
    final cleaned = redactSensitiveUrls('PUT $capPutUrl failed');
    expect(cleaned, isNot(contains('deadbeef')));
    expect(cleaned, isNot(contains('eyJvcCI6InB1dCJ9')));
    expect(cleaned, contains('?[REDACTED]'));
  });

  test('UploadTask.toJson never persists capability URLs, headers, or expiry tokens', () {
    final now = DateTime.utc(2026, 12, 26, 20);
    final task = UploadTask(
      id: 'upload-1234',
      orgId: 'staging-shop-a',
      ownerId: 'user:admin-a',
      category: MediaCategory.clientPhoto,
      entityId: '11111111-1111-4111-8111-111111111111',
      fileName: 'photo.webp',
      width: 100,
      height: 100,
      expectedSizeBytes: 512,
      thumbnailSizeBytes: 128,
      status: UploadTaskStatus.pending,
      error: null,
      errorCode: null,
      autoRetry: false,
      attempts: 0,
      sessionId: null,
      remoteMediaId: null,
      replacementMediaId: null,
      nextRetryAt: null,
      createdAt: now,
      updatedAt: now,
    );
    final json = task.toJson();
    expect(json.keys, isNot(contains('uploadUrl')));
    expect(json.keys, isNot(contains('thumbnailUploadUrl')));
    expect(json.keys, isNot(contains('uploadHeaders')));
    expect(json.keys, isNot(contains('uploadUrlExpiresAt')));
    expect(json.keys, isNot(contains('capabilityToken')));
  });
}
