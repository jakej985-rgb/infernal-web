import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/features/settings/data/settings_provider.dart';
import 'package:infernal_ink_steel/features/settings/presentation/linked_spots_page.dart';
import 'package:infernal_ink_steel/features/settings/presentation/settings_page.dart';
import 'package:infernal_ink_steel/features/settings/presentation/storefront_settings_page.dart';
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

Future<void> _pumpPage(
  WidgetTester tester,
  Widget page,
  User user, {
  ShopSettings settings = const ShopSettings(),
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authServiceProvider.overrideWith(() => _FakeAuthService(user)),
        shopSettingsProvider.overrideWithValue(settings),
      ],
      child: MaterialApp(home: page),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpSettings(
  WidgetTester tester,
  User user, {
  ShopSettings settings = const ShopSettings(),
}) =>
    _pumpPage(tester, const SettingsPage(), user, settings: settings);

void _setDesktopViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 1800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('shop settings are read-only for a platform admin with no org', (
    tester,
  ) async {
    _setDesktopViewport(tester);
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
    _setDesktopViewport(tester);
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
    _setDesktopViewport(tester);
    await _pumpSettings(tester, _user(role: UserRole.su, orgId: 'shop-1'));

    expect(find.text('READ-ONLY ACCESS'), findsNothing);

    await tester.ensureVisible(find.text('Shop Profile'));
    await tester.tap(find.text('Shop Profile'));
    await tester.pumpAndSettle();

    expect(find.text('SHOP PROFILE'), findsOneWidget);
    expect(find.text('SAVE'), findsOneWidget);
  });

  testWidgets('groups settings into compact hub without inline spot forms', (
    tester,
  ) async {
    _setDesktopViewport(tester);
    await _pumpSettings(tester, _user(role: UserRole.admin, orgId: 'shop-1'));

    expect(find.text('STUDIO & BRANDING'), findsOneWidget);
    expect(find.text('BOOKING & PAYMENTS'), findsOneWidget);
    expect(find.text('CONNECTIONS'), findsOneWidget);
    expect(find.text('TEAM & SPOTS'), findsOneWidget);
    expect(find.text('ADVANCED'), findsOneWidget);
    expect(find.text('PLATFORM ADMIN'), findsNothing);
    expect(find.text('THEME'), findsNothing);
    expect(find.text('SYSTEM'), findsNothing);
    expect(find.text('Public Storefront'), findsOneWidget);
    expect(find.text('Linked Spots'), findsOneWidget);
    expect(find.text('PUBLIC STOREFRONT PAGE'), findsNothing);
    expect(find.text('SAVE PUBLIC PAGE'), findsNothing);
    expect(find.text('20% deposit'), findsOneWidget);
  });

  testWidgets('splits PLATFORM ADMIN for system admins and hides shop spots', (
    tester,
  ) async {
    _setDesktopViewport(tester);
    await _pumpSettings(tester, _user(role: UserRole.su, orgId: 'shop-1'));

    expect(find.text('PLATFORM ADMIN'), findsOneWidget);
    expect(find.text('Public Storefront'), findsNothing);
    expect(find.text('Linked Spots'), findsNothing);
  });

  testWidgets('sub-pages guard non-shop-admin direct navigation', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      const StorefrontSettingsPage(),
      _user(role: UserRole.su, orgId: ''),
    );
    expect(
      find.textContaining('Only active shop, sub-shop, or contractor admins'),
      findsOneWidget,
    );

    await _pumpPage(
      tester,
      const LinkedSpotsPage(),
      _user(role: UserRole.su, orgId: ''),
    );
    expect(
      find.textContaining('Only active shop admins can view linked sub-shops'),
      findsOneWidget,
    );
  });

  test('formatDepositSubtitle renders human-friendly deposit labels', () {
    expect(
      formatDepositSubtitle(const ShopSettings(depositType: 'percentage', depositAmount: 20)),
      '20% deposit',
    );
    expect(
      formatDepositSubtitle(const ShopSettings(depositType: 'fixed', depositAmount: 50)),
      '\$50 flat deposit',
    );
    expect(
      formatDepositSubtitle(const ShopSettings(depositType: 'fixed', depositAmount: 12.5)),
      '\$12.50 flat deposit',
    );
  });
}
