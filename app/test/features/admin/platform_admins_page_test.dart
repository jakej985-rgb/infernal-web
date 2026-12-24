import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/user_management_provider.dart';
import 'package:infernal_ink_steel/features/admin/presentation/platform_admins_page.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';

class _SuAuthService extends AuthService {
  @override
  FutureOr<AuthState> build() {
    return AuthState.authenticated(
      User(
        id: 1,
        username: 'root',
        displayName: 'Platform Admin',
        role: UserRole.su,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      ),
    );
  }
}

typedef _AdminCall = ({String email, String password, String displayName});

class _FakeUserManagementService extends UserManagementService {
  // ignore: use_super_parameters
  _FakeUserManagementService(Ref ref, this.calls) : super(ref);

  final List<_AdminCall> calls;

  @override
  Future<void> createPlatformAdmin({
    required String email,
    required String password,
    required String displayName,
  }) async {
    calls.add((email: email, password: password, displayName: displayName));
  }
}

Future<List<_AdminCall>> _pumpPage(WidgetTester tester) async {
  final calls = <_AdminCall>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authServiceProvider.overrideWith(() => _SuAuthService()),
        platformAdminsProvider.overrideWith((ref) async => const <User>[]),
        userManagementServiceProvider.overrideWith(
          (ref) => _FakeUserManagementService(ref, calls),
        ),
      ],
      child: const MaterialApp(home: PlatformAdminsPage()),
    ),
  );
  await tester.pumpAndSettle();
  return calls;
}

void main() {
  testWidgets('add platform admin dialog checks the password rule', (
    tester,
  ) async {
    final calls = await _pumpPage(tester);

    await tester.tap(find.text('ADD PLATFORM ADMIN'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email Address'),
      'new-admin@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Display Name'),
      'New Admin',
    );
    final passwordField = find.widgetWithText(TextFormField, 'Password');

    await tester.enterText(passwordField, 'password1!');
    await tester.pump();
    expect(
      find.text('Password must include an uppercase letter'),
      findsOneWidget,
    );

    await tester.enterText(passwordField, 'PASSWORD1!');
    await tester.pump();
    expect(
      find.text('Password must include a lowercase letter'),
      findsOneWidget,
    );

    await tester.enterText(passwordField, 'Password1');
    await tester.pump();
    expect(
      find.text('Password must include a special character'),
      findsOneWidget,
    );

    await tester.enterText(passwordField, 'short');
    await tester.pump();
    expect(find.text('Password must be at least 8 characters'), findsOneWidget);

    await tester.tap(find.text('ADD ADMIN'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);

    await tester.enterText(passwordField, 'Password1!');
    await tester.pump();
    await tester.tap(find.text('ADD ADMIN'));
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    expect(calls.single.email, 'new-admin@example.com');
    expect(calls.single.password, 'Password1!');
    expect(calls.single.displayName, 'New Admin');
  });
}
