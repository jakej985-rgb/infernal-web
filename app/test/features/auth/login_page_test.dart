import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/features/auth/presentation/login_page.dart';

class _FakeLoginAuthService extends AuthService {
  String? lastResetEmail;
  bool throwOnReset = false;

  @override
  FutureOr<AuthState> build() => const AuthState.unauthenticated();

  @override
  Future<void> requestPasswordReset(String email) async {
    lastResetEmail = email;
    if (throwOnReset) {
      throw Exception('rate limit');
    }
  }
}

void main() {
  testWidgets('password visibility toggles and forgot password stays non-enumerating', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeAuth = _FakeLoginAuthService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWith(() => fakeAuth)],
        child: const MaterialApp(home: LoginPage()),
      ),
    );
    await tester.pumpAndSettle();

    // Initially obscured; tap eye icon to reveal.
    final passwordField = find.widgetWithText(TextFormField, 'Password');
    expect(
      tester.widget<EditableText>(
        find.descendant(of: passwordField, matching: find.byType(EditableText)),
      ).obscureText,
      isTrue,
    );
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(
      tester.widget<EditableText>(
        find.descendant(of: passwordField, matching: find.byType(EditableText)),
      ).obscureText,
      isFalse,
    );

    // Open Forgot password dialog and submit even if backend throws.
    fakeAuth.throwOnReset = true;
    final forgotBtn = find.text('Forgot password?');
    await tester.ensureVisible(forgotBtn);
    await tester.tap(forgotBtn);
    await tester.pumpAndSettle();
    expect(find.text('RESET PASSWORD'), findsOneWidget);

    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextFormField),
      ),
      'artist@example.com',
    );
    await tester.tap(find.text('SEND RESET LINK'));
    await tester.pumpAndSettle();

    expect(fakeAuth.lastResetEmail, 'artist@example.com');
    expect(
      find.text(
        'If an account exists for that email, a reset link has been sent.',
      ),
      findsOneWidget,
    );
  });
}
