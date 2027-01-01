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

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets(
    'desktop split pane shows inline read-only profile for su with no org',
    (tester) async {
      _setViewport(tester, const Size(1280, 900));
      await _pumpPage(
        tester,
        const SettingsPage(),
        _user(role: UserRole.su, orgId: ''),
      );

      expect(find.text('READ-ONLY ACCESS'), findsOneWidget);
      expect(find.text('Email Settings'), findsOneWidget);
      expect(find.text('Integrations'), findsNothing);
      expect(find.text('PLATFORM ADMIN'), findsOneWidget);
      expect(find.text('SHOP PROFILE'), findsOneWidget);
      expect(find.text('SAVE PROFILE'), findsNothing);
    },
  );

  testWidgets(
    'desktop split pane switches inline panels for shop admin',
    (tester) async {
      _setViewport(tester, const Size(1280, 900));
      await _pumpPage(
        tester,
        const SettingsPage(),
        _user(role: UserRole.admin, orgId: 'shop-1'),
      );

      expect(find.text('READ-ONLY ACCESS'), findsNothing);
      expect(find.text('PLATFORM ADMIN'), findsNothing);
      expect(find.text('STUDIO & BRANDING'), findsOneWidget);
      expect(find.text('BOOKING & PAYMENTS'), findsOneWidget);
      expect(find.text('CONNECTIONS'), findsOneWidget);
      expect(find.text('TEAM & SPOTS'), findsOneWidget);
      expect(find.text('ADVANCED'), findsOneWidget);
      expect(find.text('Public Storefront'), findsOneWidget);
      expect(find.text('Linked Spots'), findsOneWidget);
      expect(find.text('SAVE PROFILE'), findsOneWidget);

      await tester.tap(find.text('Pricing'));
      await tester.pumpAndSettle();
      expect(find.text('PRICING CONFIG'), findsOneWidget);
      expect(find.text('SAVE PRICING'), findsOneWidget);

      await tester.tap(find.text('Deposits'));
      await tester.pumpAndSettle();
      expect(find.text('DEPOSIT CONFIG'), findsOneWidget);
      expect(find.text('SAVE DEPOSITS'), findsOneWidget);

      await tester.tap(find.text('Reset to Defaults'));
      await tester.pumpAndSettle();
      expect(find.text('RESET SHOP SETTINGS'), findsOneWidget);
    },
  );

  testWidgets('mobile layout retains stacked cards and dialogs', (
    tester,
  ) async {
    _setViewport(tester, const Size(500, 1200));
    await _pumpPage(
      tester,
      const SettingsPage(),
      _user(role: UserRole.admin, orgId: 'shop-1'),
    );

    expect(find.text('20% deposit'), findsOneWidget);
    expect(find.text('Integrations'), findsOneWidget);
    expect(find.text('PUBLIC STOREFRONT PAGE'), findsNothing);

    await tester.tap(find.text('Shop Profile'));
    await tester.pumpAndSettle();
    expect(find.text('SHOP PROFILE'), findsOneWidget);
    expect(find.text('SAVE'), findsOneWidget);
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
      formatDepositSubtitle(
        const ShopSettings(depositType: 'percentage', depositAmount: 20),
      ),
      '20% deposit',
    );
    expect(
      formatDepositSubtitle(
        const ShopSettings(depositType: 'fixed', depositAmount: 50),
      ),
      '\$50 flat deposit',
    );
    expect(
      formatDepositSubtitle(
        const ShopSettings(depositType: 'fixed', depositAmount: 12.5),
      ),
      '\$12.50 flat deposit',
    );
  });
}
