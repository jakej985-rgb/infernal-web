import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/platform_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/presentation/platform_shop_detail_page.dart';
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

  @override
  Future<PlatformShopSettings> fetchSettings(String shopId) async =>
      settings[shopId] ?? const PlatformShopSettings();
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

final _mysticUsers = [
  PlatformShopUser(
    id: 'u1',
    email: 'owner@mystic.example',
    username: 'owner',
    displayName: 'Mystic Owner',
    role: 'admin',
  ),
  PlatformShopUser(
    id: 'u2',
    email: 'artist@mystic.example',
    username: 'artist',
    displayName: 'Ink Artist',
    role: 'artist',
  ),
  PlatformShopUser(
    id: 'u3',
    email: 'gone@mystic.example',
    username: 'gone',
    displayName: 'Old Manager',
    role: 'admin',
    isDeleted: true,
  ),
];

Future<void> _pumpPage(
  WidgetTester tester, {
  required _FakeShopActions actions,
  Map<String, List<PlatformShopUser>> usersByShop = const {},
  Map<String, PlatformShopDbStats> dbStatsByShop = const {},
  UserRole role = UserRole.su,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authServiceProvider.overrideWith(() => _FakeAuthService(role)),
        platformShopsProvider.overrideWith((ref) async => _shops),
        platformShopActionsProvider.overrideWithValue(actions),
        platformShopUsersProvider.overrideWith(
          (ref, shopId) async => usersByShop[shopId] ?? const [],
        ),
        platformShopDbStatsProvider.overrideWith(
          (ref, shopId) async =>
              dbStatsByShop[shopId] ?? const PlatformShopDbStats(),
        ),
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

  testWidgets('lists existing shops and opens a read-only detail page', (
    tester,
  ) async {
    final actions = _FakeShopActions({
      'mystic': const PlatformShopSettings(
        shopName: 'Mystic Ink',
        accentColor: '#00FF00',
        tattooPerHour: 200,
        taxRate: 0.08,
      ),
    });
    await _pumpPage(
      tester,
      actions: actions,
      usersByShop: {'mystic': _mysticUsers},
      dbStatsByShop: {
        'mystic': PlatformShopDbStats(
          tables: [
            PlatformShopTableStats(
              tableName: 'appointments',
              rowCount: 0,
            ),
            PlatformShopTableStats(
              tableName: 'clients',
              rowCount: 5,
              lastActivity: DateTime(2026, 1, 3, 10, 30),
            ),
            PlatformShopTableStats(
              tableName: 'users',
              rowCount: 3,
              deletedCount: 1,
              lastActivity: DateTime(2026, 1, 4, 12, 0),
            ),
          ],
          totalRows: 8,
          totalDeleted: 1,
          lastActivity: DateTime(2026, 1, 4, 12, 0),
        ),
      },
    );

    expect(find.text('Mystic'), findsOneWidget);
    expect(find.text('TEST'), findsOneWidget);
    expect(find.text('Shop ID: mystic'), findsOneWidget);
    expect(find.text('VIEW SHOP'), findsNWidgets(2));
    expect(find.text('VIEW / EDIT SHOP'), findsNothing);

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();

    // Shop info and settings are shown read-only: no editor, no form fields.
    expect(find.text('SHOP DETAILS'), findsOneWidget);
    expect(find.text('EDIT SHOP'), findsNothing);
    expect(find.text('SAVE SHOP'), findsNothing);
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('Shop ID: mystic'), findsOneWidget);
    expect(find.text('Mystic Ink'), findsOneWidget);
    expect(find.text('#00FF00'), findsOneWidget);
    expect(find.text('\$200'), findsOneWidget);
    expect(find.text('8%'), findsOneWidget);
    expect(find.text('READ-ONLY'), findsOneWidget);

    // Shop users are listed with their roles and status.
    expect(find.text('SHOP USERS'), findsOneWidget);
    expect(find.text('Mystic Owner'), findsOneWidget);
    expect(find.text('Ink Artist'), findsOneWidget);
    expect(find.text('Old Manager'), findsOneWidget);
    expect(find.text('owner@mystic.example · @owner'), findsOneWidget);
    expect(find.text('SHOP ADMIN'), findsNWidgets(2));
    expect(find.text('ARTIST'), findsOneWidget);
    expect(find.text('DEACTIVATED'), findsOneWidget);
    expect(find.text('3 users · 1 active shop admin'), findsOneWidget);
    expect(find.text('NO ACTIVE SHOP ADMIN'), findsNothing);

    // Database usage panel shows row counts, deleted rows and activity.
    expect(find.text('DATABASE USAGE'), findsOneWidget);
    expect(find.text('8 rows · 1 deleted'), findsOneWidget);
    expect(find.textContaining('Last activity: '), findsWidgets);
    expect(find.text('Appointments'), findsOneWidget);
    expect(find.text('Clients'), findsOneWidget);
    expect(find.text('Users'), findsOneWidget);
    expect(find.text('5 rows'), findsOneWidget);
    expect(find.text('3 rows · 1 deleted'), findsOneWidget);
    expect(find.text('No activity'), findsOneWidget);
  });

  testWidgets('warns when a shop has no active shop admin', (tester) async {
    final actions = _FakeShopActions();
    await _pumpPage(
      tester,
      actions: actions,
      usersByShop: {
        'test-shop': [
          PlatformShopUser(
            id: 'u1',
            email: 'artist@test.example',
            username: 'artist',
            displayName: 'Only Artist',
            role: 'artist',
          ),
          PlatformShopUser(
            id: 'u2',
            email: 'fired@test.example',
            username: 'fired',
            displayName: 'Fired Manager',
            role: 'admin',
            isDeleted: true,
          ),
        ],
      },
    );

    await tester.tap(find.text('TEST'));
    await tester.pumpAndSettle();

    expect(find.text('NO ACTIVE SHOP ADMIN'), findsOneWidget);
    expect(
      find.textContaining('This shop has no active shop admin.'),
      findsOneWidget,
    );
    expect(find.text('Only Artist'), findsOneWidget);
    expect(find.text('Fired Manager'), findsOneWidget);
    expect(find.text('2 users · 0 active shop admins'), findsOneWidget);
  });

  testWidgets('shows an empty users message when the shop has no users', (
    tester,
  ) async {
    await _pumpPage(tester, actions: _FakeShopActions());

    await tester.tap(find.text('TEST'));
    await tester.pumpAndSettle();

    expect(find.text('No users in this shop.'), findsOneWidget);
    expect(find.text('NO ACTIVE SHOP ADMIN'), findsOneWidget);
    expect(
      find.text('No database records found for this shop.'),
      findsOneWidget,
    );
  });

  testWidgets('blocks non platform admins on the detail page', (tester) async {
    final actions = _FakeShopActions();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider
              .overrideWith(() => _FakeAuthService(UserRole.admin)),
          platformShopActionsProvider.overrideWithValue(actions),
          platformShopUsersProvider.overrideWith(
            (ref, shopId) async => _mysticUsers,
          ),
          platformShopDbStatsProvider.overrideWith(
            (ref, shopId) async => const PlatformShopDbStats(),
          ),
        ],
        child: MaterialApp(
          home: PlatformShopDetailPage(
            shop: PlatformShop(id: 'mystic', name: 'Mystic'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('ACCESS DENIED: PLATFORM ADMIN ONLY'),
      findsOneWidget,
    );
    expect(find.text('SHOP DETAILS'), findsNothing);
  });
}
