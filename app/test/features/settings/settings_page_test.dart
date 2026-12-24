import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/features/settings/data/settings_provider.dart';
import 'package:infernal_ink_steel/features/settings/presentation/settings_page.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';
import 'package:infernal_ink_steel/shared/util/shared_prefs_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuthService extends AuthService {
  _FakeAuthService(this.user);

  final User user;

  @override
  FutureOr<AuthState> build() => AuthState.authenticated(user);
}

User _user({required UserRole role, required String orgId}) {
  return User(
    id: 1,
    username: 'tester',
    displayName: 'Test User',
    role: role,
    orgId: orgId,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );
}

Future<void> _pumpSettings(WidgetTester tester, User user) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authServiceProvider.overrideWith(() => _FakeAuthService(user)),
        shopSettingsProvider.overrideWithValue(const ShopSettings()),
      ],
      child: const MaterialApp(home: SettingsPage()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shop settings are read-only for a platform admin with no org', (
    tester,
  ) async {
    await _pumpSettings(tester, _user(role: UserRole.su, orgId: ''));

    expect(find.text('READ-ONLY ACCESS'), findsOneWidget);
    expect(find.text('Email Settings'), findsOneWidget);
    expect(find.text('Integrations'), findsNothing);

    await tester.ensureVisible(find.text('Shop Profile'));
    await tester.tap(find.text('Shop Profile'));
    await tester.pumpAndSettle();

    expect(find.text('SHOP PROFILE (READ-ONLY)'), findsOneWidget);
    expect(find.text('SAVE'), findsNothing);
    expect(find.text('CLOSE'), findsOneWidget);
  });

  testWidgets('shop settings are editable for a shop admin with an org', (
    tester,
  ) async {
    await _pumpSettings(tester, _user(role: UserRole.admin, orgId: 'shop-1'));

    expect(find.text('READ-ONLY ACCESS'), findsNothing);
    expect(find.text('Integrations'), findsOneWidget);

    await tester.ensureVisible(find.text('Shop Profile'));
    await tester.tap(find.text('Shop Profile'));
    await tester.pumpAndSettle();

    expect(find.text('SHOP PROFILE'), findsOneWidget);
    expect(find.text('SAVE'), findsOneWidget);
  });

  testWidgets('shop settings stay editable for a platform admin with an org', (
    tester,
  ) async {
    await _pumpSettings(tester, _user(role: UserRole.su, orgId: 'shop-1'));

    expect(find.text('READ-ONLY ACCESS'), findsNothing);

    await tester.ensureVisible(find.text('Shop Profile'));
    await tester.tap(find.text('Shop Profile'));
    await tester.pumpAndSettle();

    expect(find.text('SHOP PROFILE'), findsOneWidget);
    expect(find.text('SAVE'), findsOneWidget);
  });
}
