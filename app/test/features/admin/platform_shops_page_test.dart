import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/platform_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/presentation/platform_shops_page.dart';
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
        username: 'tester',
        displayName: 'Test User',
        role: role,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      ),
    );
  }
}

class _FakeShopActions extends PlatformShopActions {
  _FakeShopActions([Map<String, PlatformShopSettings>? initial])
      : settings = {...?initial};

  final Map<String, PlatformShopSettings> settings;
  final List<
    ({
      String shopId,
      String organizationName,
      PlatformShopSettings settings,
    })
  > saves = [];
  bool failSave = false;

  @override
  Future<PlatformShopSettings> fetchSettings(String shopId) async =>
      settings[shopId] ?? const PlatformShopSettings();

  @override
  Future<void> saveShop({
    required String shopId,
    required String organizationName,
    required PlatformShopSettings settings,
  }) async {
    if (failSave) throw Exception('save failed');
    saves.add((
      shopId: shopId,
      organizationName: organizationName,
      settings: settings,
    ));
    this.settings[shopId] = settings;
  }
}

final _shops = [
  PlatformShop(
    id: 'mystic',
    name: 'Mystic',
    createdAt: DateTime(2026, 1, 2),
  ),
  PlatformShop(
    id: 'test-shop',
    name: 'TEST',
    createdAt: DateTime(2026, 1, 1),
  ),
];

Future<void> _pumpPage(
  WidgetTester tester, {
  required _FakeShopActions actions,
  UserRole role = UserRole.su,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authServiceProvider.overrideWith(() => _FakeAuthService(role)),
        platformShopsProvider.overrideWith((ref) async => _shops),
        platformShopActionsProvider.overrideWithValue(actions),
      ],
      child: const MaterialApp(home: PlatformShopsPage()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('blocks non platform admins', (tester) async {
    await _pumpPage(
      tester,
      actions: _FakeShopActions(),
      role: UserRole.admin,
    );

    expect(
      find.text('ACCESS DENIED: PLATFORM ADMIN ONLY'),
      findsOneWidget,
    );
    expect(find.text('Mystic'), findsNothing);
  });

  testWidgets('lists existing shops and opens the editor with settings', (
    tester,
  ) async {
    final actions = _FakeShopActions({
      'mystic': const PlatformShopSettings(
        shopName: 'Mystic Ink',
        accentColor: '#00FF00',
        tattooPerHour: 200,
      ),
    });
    await _pumpPage(tester, actions: actions);

    expect(find.text('Mystic'), findsOneWidget);
    expect(find.text('TEST'), findsOneWidget);
    expect(find.text('Shop ID: mystic'), findsOneWidget);
    expect(find.text('VIEW / EDIT SHOP'), findsNWidgets(2));

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();

    expect(find.text('EDIT SHOP'), findsOneWidget);
    expect(find.text('Mystic Ink'), findsOneWidget);
    expect(find.text('200'), findsOneWidget);
  });

  testWidgets('saves edited shop details and settings', (tester) async {
    final actions = _FakeShopActions();
    await _pumpPage(tester, actions: actions);

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Shop Name'),
      'Mystic Tattoo',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Shop Profile Name'),
      'Mystic Ink Studio',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Accent Color (hex)'),
      '#112233',
    );
    final taxField = find.widgetWithText(TextFormField, 'Tax Rate');
    await tester.ensureVisible(taxField);
    await tester.enterText(taxField, '0.10');
    await tester.pumpAndSettle();

    await tester.tap(find.text('SAVE SHOP'));
    await tester.pumpAndSettle();

    expect(actions.saves.length, 1);
    final saved = actions.saves.single;
    expect(saved.shopId, 'mystic');
    expect(saved.organizationName, 'Mystic Tattoo');
    expect(saved.settings.shopName, 'Mystic Ink Studio');
    expect(saved.settings.accentColor, '#112233');
    expect(saved.settings.taxRate, 0.10);
    expect(find.text('EDIT SHOP'), findsNothing);
    expect(find.text('Shop updated.'), findsOneWidget);
  });

  testWidgets('keeps the editor open when save fails', (tester) async {
    final actions = _FakeShopActions()..failSave = true;
    await _pumpPage(tester, actions: actions);

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Shop Name'),
      'Mystic Tattoo',
    );
    await tester.tap(find.text('SAVE SHOP'));
    await tester.pumpAndSettle();

    expect(find.text('EDIT SHOP'), findsOneWidget);
    expect(find.text('save failed'), findsOneWidget);
    expect(find.text('SAVE SHOP'), findsOneWidget);
  });
}
