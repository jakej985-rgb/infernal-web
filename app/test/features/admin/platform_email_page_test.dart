import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/platform_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/presentation/platform_email_page.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';

class _FakeAuthService extends AuthService {
  _FakeAuthService(this.role);

  final UserRole role;

  @override
  FutureOr<AuthState> build() {
    return AuthState.authenticated(
      User(
        id: 1,
        username: 'root',
        displayName: 'Platform Admin',
        role: role,
        email: 'admin.ink.steel@gmail.com',
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      ),
    );
  }
}

typedef _SmtpCall = ({
  String host,
  int port,
  String user,
  String password,
});

class _FakePlatformEmailActions extends PlatformEmailActions {
  _FakePlatformEmailActions({this.config = const PlatformEmailConfig()});

  PlatformEmailConfig config;
  final List<_SmtpCall> saved = [];
  final List<_SmtpCall> tested = [];
  int disconnectCalls = 0;

  @override
  Future<PlatformEmailConfig> fetchConfig() async => config;

  @override
  Future<void> saveSmtpConfig({
    required String host,
    required int port,
    required String user,
    required String password,
  }) async {
    saved.add((host: host, port: port, user: user, password: password));
  }

  @override
  Future<void> testSmtpConnection({
    required String host,
    required int port,
    required String user,
    required String password,
  }) async {
    tested.add((host: host, port: port, user: user, password: password));
  }

  @override
  Future<void> disconnect() async {
    disconnectCalls += 1;
    config = const PlatformEmailConfig();
  }
}

Future<_FakePlatformEmailActions> _pumpPage(
  WidgetTester tester, {
  PlatformEmailConfig config = const PlatformEmailConfig(),
  UserRole role = UserRole.su,
  _FakePlatformEmailActions? actions,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final fake = actions ?? _FakePlatformEmailActions(config: config);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authServiceProvider.overrideWith(() => _FakeAuthService(role)),
        platformEmailConfigProvider.overrideWith((ref) async => fake.config),
        platformEmailActionsProvider.overrideWithValue(fake),
      ],
      child: const MaterialApp(home: PlatformEmailPage()),
    ),
  );
  await tester.pumpAndSettle();
  return fake;
}

void main() {
  testWidgets('blocks non platform admins', (tester) async {
    await _pumpPage(tester, role: UserRole.admin);

    expect(
      find.text('ACCESS DENIED: PLATFORM ADMIN ONLY'),
      findsOneWidget,
    );
    expect(find.text('EMAIL SETTINGS'), findsNothing);
  });

  testWidgets('shows SMTP setup, system email default and Google coming soon', (
    tester,
  ) async {
    await _pumpPage(tester);

    expect(find.text('EMAIL SETTINGS'), findsOneWidget);
    expect(find.text('SYSTEM DEFAULT'), findsOneWidget);
    expect(find.text('System email app'), findsOneWidget);
    expect(
      find.text(
        'No SMTP or Google connection is set up. Emails open in the system '
        'email app on your device.',
      ),
      findsOneWidget,
    );
    expect(find.text('CONFIGURE SMTP SERVER'), findsOneWidget);
    expect(find.text('COMING SOON'), findsOneWidget);
    expect(find.text('NOT SET UP YET'), findsOneWidget);
    expect(
      find.text(
        'Google connection is not set up yet. This option is coming soon.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('saves SMTP settings from the form', (tester) async {
    final actions = await _pumpPage(tester);

    await tester.tap(find.text('CONFIGURE SMTP SERVER'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(
        TextFormField,
        'Host Server (e.g. smtp.example.com)',
      ),
      'smtp.example.test',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Port (e.g. 587 or 465)'),
      '465',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Authentication User / Email'),
      'sender@example.test',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Authentication Password'),
      'Secret123!',
    );

    await tester.tap(find.text('SAVE SMTP'));
    await tester.pumpAndSettle();

    expect(actions.saved, hasLength(1));
    expect(actions.saved.single.host, 'smtp.example.test');
    expect(actions.saved.single.port, 465);
    expect(actions.saved.single.user, 'sender@example.test');
    expect(actions.saved.single.password, 'Secret123!');
    expect(actions.tested, isEmpty);
    expect(find.text('SMTP server saved.'), findsOneWidget);
  });

  testWidgets('tests the SMTP connection from the form', (tester) async {
    final actions = await _pumpPage(tester);

    await tester.tap(find.text('CONFIGURE SMTP SERVER'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(
        TextFormField,
        'Host Server (e.g. smtp.example.com)',
      ),
      'smtp.example.test',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Authentication User / Email'),
      'sender@example.test',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Authentication Password'),
      'Secret123!',
    );

    await tester.tap(find.text('TEST CONNECTION'));
    await tester.pumpAndSettle();

    expect(actions.tested, hasLength(1));
    expect(actions.tested.single.port, 587);
    expect(actions.saved, isEmpty);
    expect(
      find.text('SMTP connection verified. Test email sent.'),
      findsOneWidget,
    );
  });

  testWidgets('shows connected SMTP details and disconnects', (tester) async {
    final actions = await _pumpPage(
      tester,
      config: const PlatformEmailConfig(
        type: 'smtp',
        smtpConnected: true,
        smtpHost: 'smtp.example.test',
        smtpPort: 587,
        smtpUser: 'sender@example.test',
      ),
    );

    expect(find.text('SMTP CONNECTED'), findsOneWidget);
    expect(find.text('SMTP server'), findsOneWidget);
    expect(find.text('smtp.example.test'), findsOneWidget);
    expect(find.text('587'), findsOneWidget);
    expect(find.text('sender@example.test'), findsOneWidget);

    await tester.tap(find.text('DISCONNECT SMTP SERVER'));
    await tester.pumpAndSettle();
    expect(find.text('DISCONNECT SMTP?'), findsOneWidget);

    await tester.tap(find.text('DISCONNECT'));
    await tester.pumpAndSettle();

    expect(actions.disconnectCalls, 1);
    expect(find.text('System email app'), findsOneWidget);
    expect(
      find.text('SMTP server disconnected. System email is the default.'),
      findsOneWidget,
    );
  });

  testWidgets('UPDATE / TEST SMTP pre-fills fields and keeps password blank', (
    tester,
  ) async {
    final actions = await _pumpPage(
      tester,
      config: const PlatformEmailConfig(
        type: 'smtp',
        smtpConnected: true,
        smtpHost: 'smtp.example.test',
        smtpPort: 465,
        smtpUser: 'admin@example.test',
      ),
    );

    await tester.tap(
      find.byKey(const ValueKey('platform-smtp-update-test-button')),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Stored passwords are never sent back to the browser.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextFormField>(
            find.widgetWithText(
              TextFormField,
              'Host Server (e.g. smtp.example.com)',
            ),
          )
          .controller
          ?.text,
      'smtp.example.test',
    );
    expect(
      tester
          .widget<TextFormField>(
            find.widgetWithText(TextFormField, 'Port (e.g. 587 or 465)'),
          )
          .controller
          ?.text,
      '465',
    );
    expect(
      tester
          .widget<TextFormField>(
            find.widgetWithText(TextFormField, 'Authentication User / Email'),
          )
          .controller
          ?.text,
      'admin@example.test',
    );
    expect(
      tester
          .widget<TextFormField>(
            find.widgetWithText(TextFormField, 'Authentication Password'),
          )
          .controller
          ?.text,
      isEmpty,
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Authentication Password'),
      'NewSecret123!',
    );
    await tester.tap(find.text('SAVE SMTP'));
    await tester.pumpAndSettle();

    expect(actions.saved, hasLength(1));
    expect(actions.saved.single.host, 'smtp.example.test');
    expect(actions.saved.single.port, 465);
    expect(actions.saved.single.user, 'admin@example.test');
    expect(actions.saved.single.password, 'NewSecret123!');
  });
}
