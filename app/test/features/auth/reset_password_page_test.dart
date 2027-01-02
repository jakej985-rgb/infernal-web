import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/app/app.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/features/auth/presentation/reset_password_page.dart';

class _RecoveryAuthService extends AuthService {
  _RecoveryAuthService({this.recovery = true});

  final bool recovery;
  String? updatedPassword;
  int cancelCalls = 0;

  @override
  FutureOr<AuthState> build() {
    return recovery
        ? const AuthState.passwordRecovery()
        : const AuthState.unauthenticated();
  }

  @override
  Future<void> completePasswordRecovery(String password) async {
    updatedPassword = password;
    state = const AsyncValue.data(AuthState.unauthenticated());
  }

  @override
  Future<void> cancelPasswordRecovery() async {
    cancelCalls += 1;
    state = const AsyncValue.data(AuthState.unauthenticated());
  }
}

Future<void> _pumpPage(WidgetTester tester, _RecoveryAuthService auth) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [authServiceProvider.overrideWith(() => auth)],
      child: const MaterialApp(home: ResetPasswordPage()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the password form during a recovery session', (
    tester,
  ) async {
    final auth = _RecoveryAuthService();
    await _pumpPage(tester, auth);

    expect(find.text('RESET PASSWORD'), findsOneWidget);
    expect(find.text('UPDATE PASSWORD'), findsOneWidget);
  });

  testWidgets('updates the password and shows the success panel', (
    tester,
  ) async {
    final auth = _RecoveryAuthService();
    await _pumpPage(tester, auth);

    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(2));
    await tester.enterText(fields.at(0), 'NewPass123!');
    await tester.enterText(fields.at(1), 'NewPass123!');
    await tester.tap(find.text('UPDATE PASSWORD'));
    await tester.pumpAndSettle();

    expect(auth.updatedPassword, 'NewPass123!');
    expect(find.text('PASSWORD UPDATED'), findsOneWidget);
    expect(
      find.textContaining('Sign in with your new password'),
      findsOneWidget,
    );
  });

  testWidgets('rejects a password shorter than 8 characters', (tester) async {
    final auth = _RecoveryAuthService();
    await _pumpPage(tester, auth);

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Abc1!xy');
    await tester.enterText(fields.at(1), 'Abc1!xy');
    await tester.tap(find.text('UPDATE PASSWORD'));
    await tester.pumpAndSettle();

    expect(find.text('Password must be at least 8 characters'), findsOneWidget);
    expect(auth.updatedPassword, isNull);
  });

  testWidgets('rejects a password without uppercase, lowercase, or special', (
    tester,
  ) async {
    final auth = _RecoveryAuthService();
    await _pumpPage(tester, auth);

    final fields = find.byType(TextFormField);

    await tester.enterText(fields.at(0), 'abcdefg1!');
    await tester.enterText(fields.at(1), 'abcdefg1!');
    await tester.tap(find.text('UPDATE PASSWORD'));
    await tester.pumpAndSettle();
    expect(
      find.text('Password must include an uppercase letter'),
      findsOneWidget,
    );
    expect(auth.updatedPassword, isNull);

    await tester.enterText(fields.at(0), 'ABCDEFG1!');
    await tester.enterText(fields.at(1), 'ABCDEFG1!');
    await tester.tap(find.text('UPDATE PASSWORD'));
    await tester.pumpAndSettle();
    expect(
      find.text('Password must include a lowercase letter'),
      findsOneWidget,
    );
    expect(auth.updatedPassword, isNull);

    await tester.enterText(fields.at(0), 'Abcdefg1');
    await tester.enterText(fields.at(1), 'Abcdefg1');
    await tester.tap(find.text('UPDATE PASSWORD'));
    await tester.pumpAndSettle();
    expect(
      find.text('Password must include a special character'),
      findsOneWidget,
    );
    expect(auth.updatedPassword, isNull);
  });

  testWidgets('accepts a valid password without a digit', (tester) async {
    final auth = _RecoveryAuthService();
    await _pumpPage(tester, auth);

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Abcdefg!');
    await tester.enterText(fields.at(1), 'Abcdefg!');
    await tester.tap(find.text('UPDATE PASSWORD'));
    await tester.pumpAndSettle();

    expect(auth.updatedPassword, 'Abcdefg!');
    expect(find.text('PASSWORD UPDATED'), findsOneWidget);
  });

  testWidgets(
    'shows an expired or invalid message without a recovery session',
    (tester) async {
      final auth = _RecoveryAuthService(recovery: false);
      await _pumpPage(tester, auth);

      expect(find.text('RESET LINK INVALID'), findsOneWidget);
      expect(find.textContaining('invalid or has expired'), findsOneWidget);
      expect(find.text('UPDATE PASSWORD'), findsNothing);
    },
  );

  testWidgets('cancels recovery and returns to the sign-in screen', (
    tester,
  ) async {
    final auth = _RecoveryAuthService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWith(() => auth)],
        child: const InfernalApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('RESET PASSWORD'), findsOneWidget);
    await tester.tap(find.text('BACK TO SIGN IN'));
    await tester.pumpAndSettle();

    expect(auth.cancelCalls, 1);
    expect(find.text('SIGN IN TO YOUR STUDIO'), findsOneWidget);
    expect(find.text('RESET PASSWORD'), findsNothing);
  });
}
