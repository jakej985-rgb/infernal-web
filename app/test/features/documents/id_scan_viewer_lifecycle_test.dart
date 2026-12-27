import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/features/id_scans/data/id_scans_api.dart';
import 'package:infernal_ink_steel/features/id_scans/data/id_scans_providers.dart';
import 'package:infernal_ink_steel/features/id_scans/domain/id_scan_models.dart';
import 'package:infernal_ink_steel/features/id_scans/presentation/id_scan_viewer_dialog.dart';
import 'package:infernal_ink_steel/shared/core/storage/direct_object_transport.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';

Uint8List _tinyPngBytes() {
  final image = img.Image(width: 4, height: 4);
  img.fill(image, color: img.ColorRgb8(200, 10, 10));
  return Uint8List.fromList(img.encodePng(image));
}

User _user({required int id, required String orgId, UserRole role = UserRole.admin}) =>
    User(
      id: id,
      username: 'u$id',
      email: 'u$id@example.com',
      displayName: 'User $id',
      orgId: orgId,
      passwordHash: '',
      role: role,
      hourlyRate: 0,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

IdScanMetadata _scan() => IdScanMetadata(
      id: '11111111-1111-4111-8111-111111111111',
      clientId: '22222222-2222-4222-8222-222222222222',
      clientDeleted: false,
      idDocumentType: IdDocumentType.passport,
      scanSide: IdScanSide.single,
      contentType: 'image/png',
      fileSizeBytes: 128,
      retentionExpiresAt: null,
      legalHold: false,
      legalHoldReason: null,
      createdAt: DateTime.utc(2026),
    );

class _FakeAuthService extends AuthService {
  _FakeAuthService(this._initial);
  final AuthState _initial;

  @override
  FutureOr<AuthState> build() => _initial;

  void emitState(AuthState next) {
    state = AsyncValue.data(next);
  }
}

class _FakeIdScansApi implements IdScansApi {
  @override
  Future<Map<String, dynamic>> invoke(String action, Map<String, dynamic> body) async {
    return {
      'status': 'ok',
      'downloadUrl': 'https://r2.test/o/org-a/scan?X-Amz-Signature=sig',
      'expiresAt': DateTime.now().toUtc().add(const Duration(seconds: 60)).toIso8601String(),
    };
  }
}

class _DelayedIdScansService extends IdScansService {
  _DelayedIdScansService({
    required this.bytesToReturn,
    this.completer,
  }) : super(
          api: _FakeIdScansApi(),
          transport: DirectObjectTransport(
            client: MockClient((_) async => http.Response.bytes(bytesToReturn, 200)),
          ),
        );

  final Uint8List bytesToReturn;
  final Completer<void>? completer;

  @override
  Future<({IdScanDownloadGrant grant, Uint8List bytes})> fetchIdScanBytes(
    String idScanId,
  ) async {
    if (completer != null) {
      await completer!.future;
    }
    return (
      grant: IdScanDownloadGrant(
        idScanId: idScanId,
        url: 'https://r2.test/o/org-a/scan?X-Amz-Signature=sig',
        expiresAt: DateTime.now().toUtc().add(const Duration(seconds: 60)),
        contentType: 'image/png',
        fileSizeBytes: bytesToReturn.length,
      ),
      bytes: bytesToReturn,
    );
  }
}

void main() {
  testWidgets('M3: forced logout while IdScanViewerDialog is open zeroes bytes, evicts image, and closes dialog', (tester) async {
    final png = _tinyPngBytes();
    final fakeAuth = _FakeAuthService(AuthState.authenticated(_user(id: 1, orgId: 'org-a')));
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWith(() => fakeAuth),
        idScansServiceProvider.overrideWithValue(_DelayedIdScansService(bytesToReturn: png)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => IdScanViewerDialog(scan: _scan()),
                ),
                child: const Text('OPEN_SCAN'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN_SCAN'));
    await tester.pumpAndSettle();
    expect(find.byType(IdScanViewerDialog), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);

    // Force logout / token expiry.
    fakeAuth.emitState(const AuthState.unauthenticated());
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.byType(IdScanViewerDialog), findsNothing);
    expect(find.byType(Image), findsNothing);
    expect(find.text('OPEN_SCAN'), findsOneWidget);
    expect(png, everyElement(0));
  });

  testWidgets('M3: account or org switch closes viewer and zeroes bytes', (tester) async {
    for (final switchedUser in [
      _user(id: 2, orgId: 'org-a'),
      _user(id: 1, orgId: 'org-b'),
    ]) {
      final png = _tinyPngBytes();
      final fakeAuth = _FakeAuthService(AuthState.authenticated(_user(id: 1, orgId: 'org-a')));
      final container = ProviderContainer(
        overrides: [
          authServiceProvider.overrideWith(() => fakeAuth),
          idScansServiceProvider.overrideWithValue(_DelayedIdScansService(bytesToReturn: png)),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => IdScanViewerDialog(scan: _scan()),
                  ),
                  child: const Text('OPEN_SCAN'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN_SCAN'));
      await tester.pumpAndSettle();
      expect(find.byType(IdScanViewerDialog), findsOneWidget);

      fakeAuth.emitState(AuthState.authenticated(switchedUser));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.byType(IdScanViewerDialog), findsNothing);
      expect(png, everyElement(0));
      container.dispose();
    }
  });

  testWidgets('M3: in-flight fetch completing after logout zeroes bytes and never renders', (tester) async {
    final png = _tinyPngBytes();
    final pendingFetch = Completer<void>();
    final fakeAuth = _FakeAuthService(AuthState.authenticated(_user(id: 1, orgId: 'org-a')));
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWith(() => fakeAuth),
        idScansServiceProvider.overrideWithValue(
          _DelayedIdScansService(bytesToReturn: png, completer: pendingFetch),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => IdScanViewerDialog(scan: _scan()),
                ),
                child: const Text('OPEN_SCAN'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN_SCAN'));
    await tester.pump();
    expect(find.byType(IdScanViewerDialog), findsOneWidget);

    fakeAuth.emitState(const AuthState.unauthenticated());
    await tester.pump();
    await tester.pump();
    expect(find.byType(IdScanViewerDialog), findsNothing);

    pendingFetch.complete();
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
    expect(png, everyElement(0));
  });
}
