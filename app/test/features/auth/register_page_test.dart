import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/features/auth/presentation/register_page.dart';

class _ClaimAuthService extends AuthService {
  String? claimedPassword;

  @override
  FutureOr<AuthState> build() {
    return const AuthState.unauthenticated();
  }

  @override
  Future<Map<String, dynamic>?> getShopRequest(
    String requestId,
    String inviteToken,
  ) async {
    return {
      'status': 'approved',
      'email': 'owner@example.com',
      'shopName': 'Claim Test Shop',
      'shopId': 'claim-test-shop',
      'displayName': 'Claim Test Owner',
    };
  }

  @override
  Future<void> claimShopRequest({
    required String requestId,
    required String inviteToken,
    required String password,
  }) async {
    claimedPassword = password;
  }
}

Future<_ClaimAuthService> _pumpClaimPage(WidgetTester tester) async {
  final auth = _ClaimAuthService();
  final router = GoRouter(
    initialLocation: '/register/claim?id=req-1&token=invite-token',
    routes: [
      GoRoute(
        path: '/register',
        builder: (context, state) => const RegisterPage(),
      ),
      GoRoute(
        path: '/register/claim',
        builder: (context, state) => const RegisterPage(),
      ),
      GoRoute(
        path: '/login',
        builder: (context, state) =>
            const Scaffold(body: Center(child: Text('LOGIN STUB'))),
      ),
      GoRoute(
        path: '/home',
        builder: (context, state) =>
            const Scaffold(body: Center(child: Text('HOME STUB'))),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [authServiceProvider.overrideWith(() => auth)],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return auth;
}

Future<void> _tapSubmit(WidgetTester tester) async {
  final submit = find.text('INITIALIZE SHOP');
  await tester.ensureVisible(submit);
  await tester.pumpAndSettle();
  await tester.tap(submit);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('claim screen shows strength meter, rules and confirm field', (
    tester,
  ) async {
    await _pumpClaimPage(tester);

    expect(find.text('CLAIM YOUR SANCTUM'), findsOneWidget);
    expect(find.text('Set Password'), findsOneWidget);
    expect(find.text('Confirm Password'), findsOneWidget);
    expect(find.text('One special character'), findsNothing);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Set Password'),
      'abc',
    );
    await tester.pump();

    expect(find.text('WEAK'), findsOneWidget);
    expect(find.text('At least 8 characters'), findsOneWidget);
    expect(find.text('One uppercase letter'), findsOneWidget);
    expect(find.text('One lowercase letter'), findsOneWidget);
    expect(find.text('One special character'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Set Password'),
      'Abcdef1!',
    );
    await tester.pump();

    expect(find.text('STRONG'), findsOneWidget);
  });

  testWidgets('confirm password shows a live match and mismatch indicator', (
    tester,
  ) async {
    await _pumpClaimPage(tester);

    final passwordField = find.widgetWithText(TextFormField, 'Set Password');
    final confirmField = find.widgetWithText(TextFormField, 'Confirm Password');

    await tester.enterText(passwordField, 'Abcdef1!');
    await tester.enterText(confirmField, 'Abcdef1?');
    await tester.pump();

    expect(find.text('Passwords do not match'), findsOneWidget);

    await tester.enterText(confirmField, 'Abcdef1!');
    await tester.pump();

    expect(find.text('Passwords match'), findsOneWidget);
    expect(find.text('Passwords do not match'), findsNothing);

    await tester.enterText(passwordField, 'Abcdef2!');
    await tester.pump();

    expect(find.text('Passwords do not match'), findsOneWidget);

    await tester.enterText(passwordField, 'Abcdef1!');
    await tester.pump();

    expect(find.text('Passwords match'), findsOneWidget);
  });

  testWidgets('claim form rejects a weak password and sends a valid one', (
    tester,
  ) async {
    final auth = await _pumpClaimPage(tester);

    final passwordField = find.widgetWithText(TextFormField, 'Set Password');
    final confirmField = find.widgetWithText(TextFormField, 'Confirm Password');

    await tester.enterText(passwordField, 'password');
    await tester.enterText(confirmField, 'password');
    await _tapSubmit(tester);

    expect(
      find.text('Password must include an uppercase letter'),
      findsOneWidget,
    );
    expect(auth.claimedPassword, isNull);

    await tester.enterText(passwordField, 'Password!');
    await tester.pump();
    expect(
      find.text('Password must include an uppercase letter'),
      findsNothing,
    );

    await tester.enterText(confirmField, 'Password!');
    await tester.enterText(passwordField, 'Abcdef1!');
    await tester.enterText(confirmField, 'Abcdef1?');
    await _tapSubmit(tester);

    expect(find.text('Passwords do not match'), findsOneWidget);
    expect(find.text('Passwords must match'), findsOneWidget);
    expect(auth.claimedPassword, isNull);

    await tester.enterText(confirmField, 'Abcdef1!');
    await tester.pump();
    expect(find.text('Passwords do not match'), findsNothing);
    expect(find.text('Passwords must match'), findsNothing);
    expect(find.text('Passwords match'), findsOneWidget);

    await _tapSubmit(tester);

    expect(auth.claimedPassword, 'Abcdef1!');
  });
}
