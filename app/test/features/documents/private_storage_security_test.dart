import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:infernal_ink_steel/features/id_scans/data/id_scans_api.dart';
import 'package:infernal_ink_steel/features/id_scans/domain/id_scan_models.dart';
import 'package:infernal_ink_steel/features/media/data/media_cache.dart';
import 'package:infernal_ink_steel/features/media/data/upload_transport.dart';
import 'package:infernal_ink_steel/shared/cache/id_mapper.dart';
import 'package:infernal_ink_steel/shared/core/services/crash_reporter.dart';
import 'package:infernal_ink_steel/shared/core/storage/direct_object_transport.dart';
import 'package:infernal_ink_steel/shared/core/storage/file_magic_validator.dart';
import 'package:infernal_ink_steel/shared/core/storage/redacted_storage_errors.dart';
import 'package:infernal_ink_steel/shared/core/storage/sensitive_image_sanitizer.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/role_permissions.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';

Uint8List _tinyJpegBytes() {
  final image = img.Image(width: 8, height: 8);
  img.fill(image, color: img.ColorRgb8(120, 40, 200));
  return Uint8List.fromList(img.encodeJpg(image, quality: 90));
}

User _user(UserRole role, {String orgId = 'org-a'}) => User(
      id: 1,
      username: role.name,
      email: '${role.name}@example.com',
      displayName: role.name,
      orgId: orgId,
      passwordHash: '',
      role: role,
      hourlyRate: 0,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

class _FakeIdScansApi implements IdScansApi {
  final List<String> actions = [];
  final List<Map<String, dynamic>> bodies = [];

  @override
  Future<Map<String, dynamic>> invoke(
    String action,
    Map<String, dynamic> body,
  ) async {
    actions.add(action);
    bodies.add(body);
    if (action == 'request-upload') {
      return {
        'status': 'ok',
        'sessionId': '00000000-0000-4000-8000-000000000001',
        'idScanId': '00000000-0000-4000-8000-000000000002',
        'uploadUrl':
            'https://r2.test/staging/org-a/00000000-0000-4000-8000-000000000001?X-Amz-Signature=topsecret',
        'uploadHeaders': {'Content-Type': 'image/jpeg'},
        'signedContentLengthBytes': body['fileSizeBytes'],
        'uploadUrlExpiresAt': DateTime.now()
            .toUtc()
            .add(const Duration(seconds: 180))
            .toIso8601String(),
      };
    }
    if (action == 'finalize-upload') {
      return {
        'status': 'uploaded',
        'idScanId': '00000000-0000-4000-8000-000000000002',
      };
    }
    return {'status': 'ok'};
  }
}

void main() {
  test('redactSensitiveUrls strips R2 signatures, query params, and JWTs', () {
    const raw =
        'ClientException: https://abc.r2.cloudflarestorage.com/o/org/id?X-Amz-Signature=leak123&X-Amz-Credential=cred '
        'Bearer eyJhbGciOiJIUzI1NiJ9.abcdefghijkl.mnopqrstuvwx';
    final clean = redactSensitiveUrls(raw);
    expect(clean, isNot(contains('leak123')));
    expect(clean, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
    expect(clean, contains('[REDACTED_STORAGE_URL]'));
  });

  test('UploadTransport and DirectObjectTransport redact signed URLs on error', () async {
    final signed = Uri.parse(
      'https://abc.r2.cloudflarestorage.com/staging/org/s1?X-Amz-Signature=supersecret',
    );
    final failingClient = MockClient(
      (_) async => throw http.ClientException('boom', signed),
    );

    final mediaTransport = HttpUploadTransport(client: failingClient);
    await expectLater(
      () => mediaTransport.put(signed, {'Content-Type': 'image/webp'}, Uint8List(4)),
      throwsA(predicate<Object>((e) => !e.toString().contains('supersecret'))),
    );

    final direct = DirectObjectTransport(client: failingClient);
    await expectLater(
      () => direct.putBytes(signed, {'Content-Type': 'image/jpeg', 'Content-Length': '4'}, Uint8List(4)),
      throwsA(predicate<Object>((e) => !e.toString().contains('supersecret'))),
    );
  });

  test('DirectObjectTransport strips manual Content-Length header on PUT', () async {
    Map<String, String>? capturedHeaders;
    final client = MockClient((req) async {
      capturedHeaders = req.headers;
      return http.Response('', 200);
    });
    final transport = DirectObjectTransport(client: client);
    await transport.putBytes(
      Uri.parse('https://r2.test/staging/a/b'),
      {'Content-Type': 'image/jpeg', 'Content-Length': '4'},
      Uint8List.fromList([1, 2, 3, 4]),
      expectedContentLength: 4,
    );
    expect(capturedHeaders?.containsKey('Content-Length'), isFalse);
    expect(capturedHeaders?['Content-Type'], 'image/jpeg');
  });

  test('CrashReporter redacts signed URLs before invoking sender', () async {
    Map<String, dynamic>? sent;
    final reporter = CrashReporter(
      appVersion: '1.0.0',
      routeProvider: () => '/view?token=abc123',
      sender: (body) async => sent = body,
    );
    await reporter.report(
      'Failed PUT https://acc.r2.cloudflarestorage.com/x?X-Amz-Signature=secret999',
      null,
      context: 'upload',
    );
    expect(sent, isNotNull);
    expect(sent!['errorMessage'], isNot(contains('secret999')));
    expect(sent!['route'], isNot(contains('abc123')));
  });

  test('FileMagicValidator rejects HEIC, unknown bytes, and PDF unless enabled', () {
    final heic = Uint8List.fromList([
      0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70,
      0x68, 0x65, 0x69, 0x63, 0x00, 0x00, 0x00, 0x00,
    ]);
    final pdf = Uint8List.fromList(utf8.encode('%PDF-1.7\n1 0 obj\n%%EOF\n'));
    expect(FileMagicValidator.detectMimeType(heic), isNull);
    expect(FileMagicValidator.detectMimeType(pdf, allowPdf: false), isNull);
    expect(FileMagicValidator.detectMimeType(pdf, allowPdf: true), 'application/pdf');
    expect(FileMagicValidator.detectMimeType(_tinyJpegBytes()), 'image/jpeg');
  });

  test('RolePermissions strictly restricts documents and ID scans to shop admin', () {
    expect(RolePermissions.canAccessPrivateDocuments(_user(UserRole.admin)), isTrue);
    expect(RolePermissions.canAccessIdScans(_user(UserRole.admin)), isTrue);
    expect(RolePermissions.canAccessPrivateDocuments(_user(UserRole.artist)), isFalse);
    expect(RolePermissions.canAccessIdScans(_user(UserRole.artist)), isFalse);
    expect(RolePermissions.canAccessPrivateDocuments(_user(UserRole.su, orgId: '')), isFalse);
    expect(RolePermissions.canAccessIdScans(_user(UserRole.su, orgId: 'org-a')), isFalse);
    expect(RolePermissions.canAccessIdScans(_user(UserRole.admin, orgId: '')), isFalse);
  });

  test('IdScansService uploads in memory, sends zero filenames, and writes zero SharedPreferences', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = _FakeIdScansApi();
    final transport = DirectObjectTransport(
      client: MockClient((req) async {
        expect(req.bodyBytes.isNotEmpty, isTrue);
        return http.Response('', 200);
      }),
    );
    final service = IdScansService(api: api, transport: transport);
    final id = await service.uploadInMemory(
      clientId: '11111111-1111-4111-8111-111111111111',
      idDocumentType: IdDocumentType.passport,
      scanSide: IdScanSide.single,
      rawBytes: _tinyJpegBytes(),
      idempotencyKey: 'idscan:test-12345678',
    );
    expect(id, '00000000-0000-4000-8000-000000000002');
    expect(api.actions, ['request-upload', 'finalize-upload']);
    expect(api.bodies.first.containsKey('filename'), isFalse);
    expect(api.bodies.first.containsKey('originalFilename'), isFalse);
    expect(prefs.getKeys(), isEmpty);
  });

  test('SensitiveImageSanitizer zeroes buffers and MediaCache/IdMapper clear cleanly', () async {
    final buf = Uint8List.fromList([1, 2, 3, 4, 5]);
    SensitiveImageSanitizer.zeroBuffer(buf);
    expect(buf, everyElement(0));

    SharedPreferences.setMockInitialValues({
      'media_list_cache_v1_org-a': '[]',
      'media_thumb_cache_v1_org-a_m1': 'AAAA',
      'id_mapper_mappings': jsonEncode({
        'client': {'11111111-1111-4111-8111-111111111111': 1},
        'document': {'22222222-2222-4222-8222-222222222222': 2},
      }),
    });
    final prefs = await SharedPreferences.getInstance();
    final mapper = IdMapper(prefs);
    expect(mapper.getId('document', '22222222-2222-4222-8222-222222222222'), isNull);
    expect(mapper.getId('client', '11111111-1111-4111-8111-111111111111'), 1);

    final cache = MediaCache(prefs: prefs);
    await cache.clearAll();
    expect(prefs.getKeys().where((k) => k.startsWith('media_')), isEmpty);

    await mapper.clear();
    expect(mapper.getId('client', '11111111-1111-4111-8111-111111111111'), isNull);
  });
}
