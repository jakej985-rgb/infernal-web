import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/features/private_documents/data/private_documents_api.dart';
import 'package:infernal_ink_steel/features/private_documents/data/private_documents_providers.dart';
import 'package:infernal_ink_steel/features/private_documents/domain/private_document_models.dart';
import 'package:infernal_ink_steel/features/private_documents/presentation/private_document_viewer_dialog.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';

Uint8List _tinyPngBytes() {
  final image = img.Image(width: 4, height: 4);
  img.fill(image, color: img.ColorRgb8(20, 120, 200));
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

PrivateDocumentMetadata _doc() => PrivateDocumentMetadata(
      id: '11111111-1111-4111-8111-111111111111',
      clientId: '22222222-2222-4222-8222-222222222222',
      clientDeleted: false,
      appointmentId: null,
      documentType: PrivateDocumentType.consentForm,
      title: 'Signed Consent',
      notes: '',
      originalFilename: 'consent.png',
      contentType: 'image/png',
      fileSizeBytes: 128,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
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

class _FakeDocsApi implements PrivateDocumentsApi {
  @override
  Future<Map<String, dynamic>> invoke(String action, Map<String, dynamic> body) async {
    return {'status': 'ok'};
  }
}

class _DelayedDocsService extends PrivateDocumentsService {
  _DelayedDocsService({
    required this.bytesFactory,
    this.completer,
  }) : super(api: _FakeDocsApi());

  final Uint8List Function() bytesFactory;
  final Completer<void>? completer;
  int fetchCount = 0;

  @override
  Future<({PrivateDocumentDownloadGrant grant, Uint8List bytes})> fetchDocumentBytes(
    String documentId, {
    int maxBytes = 20 * 1024 * 1024,
  }) async {
    fetchCount++;
    if (completer != null) {
      await completer!.future;
    }
    final bytes = bytesFactory();
    return (
      grant: PrivateDocumentDownloadGrant(
        documentId: documentId,
        url: 'https://r2.test/docs/org-a/doc?X-Amz-Signature=sig',
        expiresAt: DateTime.now().toUtc().add(const Duration(seconds: 120)),
        contentType: 'image/png',
        fileSizeBytes: bytes.length,
        originalFilename: 'consent.png',
      ),
      bytes: bytes,
    );
  }
}

void main() {
  testWidgets('A-01: forced logout closes PrivateDocumentViewerDialog, zeroes bytes, and leaves base page intact', (tester) async {
    final png = _tinyPngBytes();
    final fakeAuth = _FakeAuthService(AuthState.authenticated(_user(id: 1, orgId: 'org-a')));
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWith(() => fakeAuth),
        privateDocumentsServiceProvider.overrideWithValue(
          _DelayedDocsService(bytesFactory: () => png),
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
                  builder: (_) => PrivateDocumentViewerDialog(document: _doc()),
                ),
                child: const Text('OPEN_DOC'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN_DOC'));
    await tester.pumpAndSettle();
    expect(find.byType(PrivateDocumentViewerDialog), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);

    fakeAuth.emitState(const AuthState.unauthenticated());
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.byType(PrivateDocumentViewerDialog), findsNothing);
    expect(find.byType(Image), findsNothing);
    expect(find.text('OPEN_DOC'), findsOneWidget);
    expect(png, everyElement(0));
  });

  testWidgets('A-01: account or org switch closes viewer and zeroes bytes', (tester) async {
    for (final switchedUser in [
      _user(id: 2, orgId: 'org-a'),
      _user(id: 1, orgId: 'org-b'),
    ]) {
      final png = _tinyPngBytes();
      final fakeAuth = _FakeAuthService(AuthState.authenticated(_user(id: 1, orgId: 'org-a')));
      final container = ProviderContainer(
        overrides: [
          authServiceProvider.overrideWith(() => fakeAuth),
          privateDocumentsServiceProvider.overrideWithValue(
            _DelayedDocsService(bytesFactory: () => png),
          ),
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
                    builder: (_) => PrivateDocumentViewerDialog(document: _doc()),
                  ),
                  child: const Text('OPEN_DOC'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN_DOC'));
      await tester.pumpAndSettle();
      expect(find.byType(PrivateDocumentViewerDialog), findsOneWidget);

      fakeAuth.emitState(AuthState.authenticated(switchedUser));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.byType(PrivateDocumentViewerDialog), findsNothing);
      expect(png, everyElement(0));
      container.dispose();
    }
  });

  testWidgets('A-01: in-flight fetch completing after logout zeroes bytes and never renders', (tester) async {
    final png = _tinyPngBytes();
    final pendingFetch = Completer<void>();
    final fakeAuth = _FakeAuthService(AuthState.authenticated(_user(id: 1, orgId: 'org-a')));
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWith(() => fakeAuth),
        privateDocumentsServiceProvider.overrideWithValue(
          _DelayedDocsService(bytesFactory: () => png, completer: pendingFetch),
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
                  builder: (_) => PrivateDocumentViewerDialog(document: _doc()),
                ),
                child: const Text('OPEN_DOC'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN_DOC'));
    await tester.pump();
    expect(find.byType(PrivateDocumentViewerDialog), findsOneWidget);

    fakeAuth.emitState(const AuthState.unauthenticated());
    await tester.pump();
    await tester.pump();
    expect(find.byType(PrivateDocumentViewerDialog), findsNothing);

    pendingFetch.complete();
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
    expect(png, everyElement(0));
  });

  testWidgets('A-01: background clears bytes and stays hidden on resume until explicit reload', (tester) async {
    final buffers = <Uint8List>[];
    final fakeAuth = _FakeAuthService(AuthState.authenticated(_user(id: 1, orgId: 'org-a')));
    final service = _DelayedDocsService(
      bytesFactory: () {
        final b = _tinyPngBytes();
        buffers.add(b);
        return b;
      },
    );
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWith(() => fakeAuth),
        privateDocumentsServiceProvider.overrideWithValue(service),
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
                  builder: (_) => PrivateDocumentViewerDialog(document: _doc()),
                ),
                child: const Text('OPEN_DOC'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN_DOC'));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(service.fetchCount, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
    expect(find.text('Cleared while app was inactive.'), findsOneWidget);
    expect(buffers.first, everyElement(0));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
    expect(find.text('RELOAD'), findsOneWidget);

    await tester.tap(find.text('RELOAD'));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(service.fetchCount, 2);
  });
}
