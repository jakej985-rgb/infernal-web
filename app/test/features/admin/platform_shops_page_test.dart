import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/platform_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/data/shop_storage_models.dart';
import 'package:infernal_ink_steel/features/admin/data/storage_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/presentation/platform_shop_detail_page.dart';
import 'package:infernal_ink_steel/features/admin/presentation/platform_shops_page.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';
import 'package:infernal_ink_steel/shared/presentation/widgets/neon_plate.dart';
import 'package:infernal_ink_steel/shared/util/byte_size_format.dart';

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

class _FakeShopStorageActions extends StorageAdminActions {
  _FakeShopStorageActions({this.details});

  final ShopStorageDetails? details;
  int fetchCount = 0;

  @override
  Future<ShopStorageDetails> fetchShopStorage(String orgId) async {
    fetchCount++;
    return details ?? ShopStorageDetails(orgId: orgId, hasUsageRecord: false);
  }
}

class _FakeShopActions extends PlatformShopActions {
  _FakeShopActions([Map<String, PlatformShopSettings>? initial])
    : settings = {...?initial};

  final Map<String, PlatformShopSettings> settings;
  final List<({String userId, String role, bool isDeleted})> userUpdates = [];
  final List<({String userId, String action})> authHelpCalls = [];
  bool failUserUpdate = false;
  bool failAuthHelp = false;

  @override
  Future<PlatformShopSettings> fetchSettings(String shopId) async =>
      settings[shopId] ?? const PlatformShopSettings();

  @override
  Future<void> updateShopUser({
    required String userId,
    required String role,
    required bool isDeleted,
  }) async {
    if (failUserUpdate) throw Exception('update failed');
    userUpdates.add((userId: userId, role: role, isDeleted: isDeleted));
  }

  @override
  Future<void> sendAuthHelp({
    required String userId,
    required String action,
  }) async {
    if (failAuthHelp) throw Exception('help failed');
    authHelpCalls.add((userId: userId, action: action));
  }

  @override
  Future<List<OrganizationLifecycleEvent>> fetchLifecycleEvents(
    String shopId,
  ) async => const [];
}

Finder _inUserCard(String name, String text) => find.descendant(
  of: find
      .ancestor(of: find.text(name), matching: find.byType(NeonPlate))
      .first,
  matching: find.text(text),
);

Finder _inShopCard(String name, String text) => find.descendant(
  of: find
      .ancestor(of: find.text(name), matching: find.byType(NeonPlate))
      .first,
  matching: find.text(text),
);

final _shops = [
  PlatformShop(id: 'mystic', name: 'Mystic', createdAt: DateTime(2026, 1, 2)),
  PlatformShop(id: 'test-shop', name: 'TEST', createdAt: DateTime(2026, 1, 1)),
];

final _twoAdminUsers = [
  PlatformShopUser(
    id: 'a1',
    email: 'boss1@mystic.example',
    username: 'boss1',
    displayName: 'Boss One',
    role: 'admin',
  ),
  PlatformShopUser(
    id: 'a2',
    email: 'boss2@mystic.example',
    username: 'boss2',
    displayName: 'Boss Two',
    role: 'admin',
  ),
  PlatformShopUser(
    id: 'a3',
    email: 'artist3@mystic.example',
    username: 'artist3',
    displayName: 'Artist Three',
    role: 'artist',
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
  List<PlatformShop>? shops,
  Map<String, List<PlatformShopUser>> usersByShop = const {},
  Map<String, PlatformShopDbStats> dbStatsByShop = const {},
  Set<String> failingDbStats = const {},
  Future<PlatformShopDbStats> Function(String shopId)? loadDbStats,
  UserRole role = UserRole.su,
  _FakeShopStorageActions? storageActions,
}) async {
  final storage = storageActions ?? _FakeShopStorageActions();
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authServiceProvider.overrideWith(() => _FakeAuthService(role)),
        platformShopsProvider.overrideWith((ref) async => shops ?? _shops),
        platformShopActionsProvider.overrideWithValue(actions),
        platformShopUsersProvider.overrideWith(
          (ref, shopId) async => usersByShop[shopId] ?? const [],
        ),
        platformShopDbStatsProvider.overrideWith((ref, shopId) async {
          if (failingDbStats.contains(shopId)) {
            throw Exception('stats failed');
          }
          final loader = loadDbStats;
          if (loader != null) return loader(shopId);
          return dbStatsByShop[shopId] ?? const PlatformShopDbStats();
        }),
        storageAdminActionsProvider.overrideWithValue(storage),
      ],
      child: const MaterialApp(home: PlatformShopsPage()),
    ),
  );
  await tester.pumpAndSettle();
}

double _shopTop(WidgetTester tester, String name) =>
    tester.getTopLeft(find.text(name)).dy;

void _expectShopOrder(WidgetTester tester, List<String> names) {
  for (var i = 0; i < names.length - 1; i++) {
    expect(
      _shopTop(tester, names[i]),
      lessThan(_shopTop(tester, names[i + 1])),
    );
  }
}

Future<void> _selectShopSort(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const Key('shops-sort-dropdown')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('blocks non platform admins', (tester) async {
    await _pumpPage(tester, actions: _FakeShopActions(), role: UserRole.admin);

    expect(find.text('ACCESS DENIED: PLATFORM ADMIN ONLY'), findsOneWidget);
    expect(find.text('Mystic'), findsNothing);
  });

  testWidgets('lists existing shops and opens the shop detail page', (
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
            PlatformShopTableStats(tableName: 'appointments', rowCount: 0),
            PlatformShopTableStats(
              tableName: 'clients',
              rowCount: 5,
              sizeBytes: 2048,
              lastActivity: DateTime(2026, 1, 3, 10, 30),
            ),
            PlatformShopTableStats(
              tableName: 'users',
              rowCount: 3,
              sizeBytes: 5 * 1024 * 1024,
              deletedCount: 1,
              lastActivity: DateTime(2026, 1, 4, 12, 0),
            ),
          ],
          totalRows: 8,
          totalBytes: 5 * 1024 * 1024 + 2048,
          totalDeleted: 1,
          lastActivity: DateTime(2026, 1, 4, 12, 0),
        ),
      },
    );

    expect(find.text('Mystic'), findsOneWidget);
    expect(find.text('TEST'), findsOneWidget);
    expect(find.text('Shop ID: mystic'), findsOneWidget);
    expect(_inShopCard('Mystic', 'Database size: 5 MB'), findsOneWidget);
    expect(_inShopCard('TEST', 'Database size: 0 B'), findsOneWidget);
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
    expect(find.text('PLATFORM ADMIN'), findsOneWidget);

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

    // Database usage panel shows row counts, sizes, deleted rows and activity.
    expect(find.text('DATABASE USAGE'), findsOneWidget);
    expect(find.text('8 rows · 1 deleted · 5 MB'), findsOneWidget);
    expect(find.textContaining('Last activity: '), findsWidgets);
    expect(find.text('Appointments'), findsOneWidget);
    expect(find.text('Clients'), findsOneWidget);
    expect(find.text('Users'), findsOneWidget);
    expect(find.text('0 B'), findsOneWidget);
    expect(find.text('5 rows'), findsOneWidget);
    expect(find.text('2 KB'), findsOneWidget);
    expect(find.text('3 rows · 1 deleted'), findsOneWidget);
    expect(find.text('5 MB'), findsOneWidget);
    expect(find.text('No activity'), findsOneWidget);

    // R2 storage usage section sits below database usage.
    expect(find.text('DATABASE USAGE'), findsOneWidget);
    expect(find.text('R2 STORAGE USAGE'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('R2 STORAGE USAGE')).dy,
      greaterThan(tester.getTopLeft(find.text('DATABASE USAGE')).dy),
    );
    expect(
      find.text('No R2 storage record found for this shop yet.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'shows live R2 storage usage on Shop Details and refreshes it with the page',
    (tester) async {
      const gib = 1024 * 1024 * 1024;
      final storageActions = _FakeShopStorageActions(
        details: ShopStorageDetails(
          orgId: 'mystic',
          quotaBytes: 5 * gib,
          usedBytes: gib,
          reservedBytes: 512 * 1024 * 1024,
          categories: const ShopStorageCategoryBreakdown(
            portfolioBytes: gib,
            portfolioCount: 1,
            mediaItemCount: 1,
          ),
          pendingUploadCount: 1,
        ),
      );
      await _pumpPage(
        tester,
        actions: _FakeShopActions(),
        usersByShop: {'mystic': _mysticUsers},
        storageActions: storageActions,
      );

      await tester.tap(find.text('Mystic'));
      await tester.pumpAndSettle();

      expect(find.text('SHOP DETAILS'), findsOneWidget);
      expect(find.text('R2 STORAGE USAGE'), findsOneWidget);
      expect(find.text('1 GB / 5 GB'), findsOneWidget);
      expect(find.text('Database-accounted finalized media'), findsOneWidget);
      expect(find.text('20% used'), findsOneWidget);
      expect(find.text('512 MB reserved'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('shop-storage-change-quota')),
        findsOneWidget,
      );
      expect(storageActions.fetchCount, 1);

      // Page refresh reloads the PostgreSQL-backed card without triggering R2.
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(storageActions.fetchCount, 2);
      expect(find.text('1 GB / 5 GB'), findsOneWidget);
    },
  );

  testWidgets('sorts shops by total database size in both directions', (
    tester,
  ) async {
    final shops = [
      PlatformShop(id: 'alpha', name: 'Alpha', createdAt: DateTime(2026, 1, 3)),
      PlatformShop(id: 'bravo', name: 'Bravo', createdAt: DateTime(2026, 1, 2)),
      PlatformShop(
        id: 'charlie',
        name: 'Charlie',
        createdAt: DateTime(2026, 1, 1),
      ),
    ];
    await _pumpPage(
      tester,
      actions: _FakeShopActions(),
      shops: shops,
      dbStatsByShop: {
        'alpha': const PlatformShopDbStats(totalBytes: 1024 * 1024),
        'bravo': const PlatformShopDbStats(totalBytes: 5 * 1024 * 1024),
        'charlie': const PlatformShopDbStats(totalBytes: 2048),
      },
    );

    // Newest first by default.
    _expectShopOrder(tester, ['Alpha', 'Bravo', 'Charlie']);

    await _selectShopSort(tester, 'Largest database first');
    _expectShopOrder(tester, ['Bravo', 'Alpha', 'Charlie']);
    expect(_inShopCard('Bravo', 'Database size: 5 MB'), findsOneWidget);

    // Refresh keeps the selected sort.
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('Largest database first'), findsOneWidget);
    _expectShopOrder(tester, ['Bravo', 'Alpha', 'Charlie']);

    // Returning from shop detail keeps the selected sort.
    await tester.tap(find.text('Bravo'));
    await tester.pumpAndSettle();
    expect(find.text('SHOP DETAILS'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Largest database first'), findsOneWidget);
    _expectShopOrder(tester, ['Bravo', 'Alpha', 'Charlie']);

    await _selectShopSort(tester, 'Smallest database first');
    _expectShopOrder(tester, ['Charlie', 'Alpha', 'Bravo']);

    await _selectShopSort(tester, 'Newest first');
    _expectShopOrder(tester, ['Alpha', 'Bravo', 'Charlie']);
  });

  testWidgets('keeps shops without a database size at the end of size sorts', (
    tester,
  ) async {
    final pending = Completer<PlatformShopDbStats>();
    final shops = [
      PlatformShop(id: 'tiny', name: 'Tiny', createdAt: DateTime(2026, 1, 4)),
      PlatformShop(id: 'huge', name: 'Huge', createdAt: DateTime(2026, 1, 3)),
      PlatformShop(
        id: 'broken',
        name: 'Broken',
        createdAt: DateTime(2026, 1, 2),
      ),
      PlatformShop(
        id: 'pending',
        name: 'Pending',
        createdAt: DateTime(2026, 1, 1),
      ),
    ];
    await _pumpPage(
      tester,
      actions: _FakeShopActions(),
      shops: shops,
      failingDbStats: {'broken'},
      loadDbStats: (shopId) {
        if (shopId == 'pending') return pending.future;
        final bytes = switch (shopId) {
          'huge' => 9 * 1024 * 1024,
          'tiny' => 1024,
          _ => 0,
        };
        return Future.value(PlatformShopDbStats(totalBytes: bytes));
      },
    );

    expect(_inShopCard('Broken', 'Database size: unavailable'), findsOneWidget);
    expect(_inShopCard('Pending', 'Database size: loading...'), findsOneWidget);

    await _selectShopSort(tester, 'Largest database first');
    _expectShopOrder(tester, ['Huge', 'Tiny', 'Broken', 'Pending']);

    pending.complete(const PlatformShopDbStats(totalBytes: 20 * 1024 * 1024));
    await tester.pumpAndSettle();
    _expectShopOrder(tester, ['Pending', 'Huge', 'Tiny', 'Broken']);

    await _selectShopSort(tester, 'Smallest database first');
    _expectShopOrder(tester, ['Tiny', 'Huge', 'Pending', 'Broken']);
  });

  testWidgets('scrolls to the top when the sort changes', (tester) async {
    final shops = [
      for (var i = 1; i <= 25; i++)
        PlatformShop(
          id: 'shop-$i',
          name: 'Shop $i',
          createdAt: DateTime(2026, 1, 26 - i),
        ),
    ];
    await _pumpPage(
      tester,
      actions: _FakeShopActions(),
      shops: shops,
      dbStatsByShop: {
        for (var i = 1; i <= 25; i++)
          'shop-$i': PlatformShopDbStats(totalBytes: i * 1024 * 1024),
      },
    );

    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ListView>(find.byType(ListView)).controller!.offset,
      greaterThan(0),
    );

    await _selectShopSort(tester, 'Largest database first');
    expect(
      tester.widget<ListView>(find.byType(ListView)).controller!.offset,
      0,
    );
    _expectShopOrder(tester, ['Shop 25', 'Shop 24']);
  });

  testWidgets('shows unavailable when a shop database size fails to load', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      actions: _FakeShopActions(),
      failingDbStats: {'mystic'},
    );

    expect(_inShopCard('Mystic', 'Database size: unavailable'), findsOneWidget);
    expect(_inShopCard('TEST', 'Database size: 0 B'), findsOneWidget);
  });

  testWidgets('shows loading while shop database size loads', (tester) async {
    final mysticStats = Completer<PlatformShopDbStats>();
    await _pumpPage(
      tester,
      actions: _FakeShopActions(),
      loadDbStats: (shopId) => shopId == 'mystic'
          ? mysticStats.future
          : Future.value(const PlatformShopDbStats(totalBytes: 1024)),
    );

    expect(_inShopCard('Mystic', 'Database size: loading...'), findsOneWidget);
    expect(_inShopCard('TEST', 'Database size: 1 KB'), findsOneWidget);

    mysticStats.complete(const PlatformShopDbStats(totalBytes: 1536));
    await tester.pumpAndSettle();
    expect(_inShopCard('Mystic', 'Database size: 1.5 KB'), findsOneWidget);
  });

  testWidgets('reloads shop database sizes on refresh and after shop detail', (
    tester,
  ) async {
    var loads = 0;
    const sizes = [1024, 2048, 3072];
    await _pumpPage(
      tester,
      actions: _FakeShopActions(),
      loadDbStats: (shopId) async {
        if (shopId != 'mystic') return const PlatformShopDbStats();
        final size = sizes[loads < sizes.length ? loads : sizes.length - 1];
        loads += 1;
        return PlatformShopDbStats(totalBytes: size);
      },
    );

    expect(_inShopCard('Mystic', 'Database size: 1 KB'), findsOneWidget);
    expect(loads, 1);

    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(_inShopCard('Mystic', 'Database size: 2 KB'), findsOneWidget);
    expect(loads, 2);

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();
    expect(find.text('SHOP DETAILS'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(_inShopCard('Mystic', 'Database size: 3 KB'), findsOneWidget);
    expect(loads, 3);
  });

  test('formats database byte sizes', () {
    expect(formatByteSize(0), '0 B');
    expect(formatByteSize(512), '512 B');
    expect(formatByteSize(1024), '1 KB');
    expect(formatByteSize(1536), '1.5 KB');
    expect(formatByteSize(5 * 1024 * 1024), '5 MB');
    expect(formatByteSize(2 * 1024 * 1024 * 1024), '2 GB');
    expect(formatByteSize(1536 * 1024 * 1024 * 1024), '1.5 TB');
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

  testWidgets('blocks non platform admins on the detail page and R2 controls', (
    tester,
  ) async {
    final actions = _FakeShopActions();
    final storageActions = _FakeShopStorageActions();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWith(
            () => _FakeAuthService(UserRole.admin),
          ),
          platformShopActionsProvider.overrideWithValue(actions),
          platformShopUsersProvider.overrideWith(
            (ref, shopId) async => _mysticUsers,
          ),
          platformShopDbStatsProvider.overrideWith(
            (ref, shopId) async => const PlatformShopDbStats(),
          ),
          storageAdminActionsProvider.overrideWithValue(storageActions),
        ],
        child: MaterialApp(
          home: PlatformShopDetailPage(
            shop: PlatformShop(id: 'mystic', name: 'Mystic'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ACCESS DENIED: PLATFORM ADMIN ONLY'), findsOneWidget);
    expect(find.text('SHOP DETAILS'), findsNothing);
    expect(find.text('R2 STORAGE USAGE'), findsNothing);
    expect(find.byKey(const ValueKey('shop-storage-reconcile')), findsNothing);
    expect(
      find.byKey(const ValueKey('shop-storage-change-quota')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('shop-storage-view-results')),
      findsNothing,
    );
    expect(storageActions.fetchCount, 0);
  });

  testWidgets('makes an artist a shop admin after confirm', (tester) async {
    final actions = _FakeShopActions();
    await _pumpPage(
      tester,
      actions: actions,
      usersByShop: {'mystic': _mysticUsers},
    );

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();

    await tester.tap(_inUserCard('Ink Artist', 'MAKE SHOP ADMIN'));
    await tester.pumpAndSettle();
    expect(find.text('MAKE SHOP ADMIN?'), findsOneWidget);
    expect(find.textContaining('will become a shop admin'), findsOneWidget);

    await tester.tap(find.text('CONFIRM'));
    await tester.pumpAndSettle();

    expect(actions.userUpdates.length, 1);
    expect(actions.userUpdates.single.userId, 'u2');
    expect(actions.userUpdates.single.role, 'admin');
    expect(actions.userUpdates.single.isDeleted, false);
    expect(find.text('User updated.'), findsOneWidget);
  });

  testWidgets('cancels a user action without an update', (tester) async {
    final actions = _FakeShopActions();
    await _pumpPage(
      tester,
      actions: actions,
      usersByShop: {'mystic': _mysticUsers},
    );

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();

    await tester.tap(_inUserCard('Ink Artist', 'MAKE SHOP ADMIN'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();

    expect(actions.userUpdates, isEmpty);
    expect(find.text('User updated.'), findsNothing);
  });

  testWidgets('removes a shop admin when another active admin remains', (
    tester,
  ) async {
    final actions = _FakeShopActions();
    await _pumpPage(
      tester,
      actions: actions,
      usersByShop: {'mystic': _twoAdminUsers},
    );

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();

    await tester.tap(_inUserCard('Boss Two', 'REMOVE SHOP ADMIN'));
    await tester.pumpAndSettle();
    expect(find.text('REMOVE SHOP ADMIN?'), findsOneWidget);

    await tester.tap(find.text('CONFIRM'));
    await tester.pumpAndSettle();

    expect(actions.userUpdates.length, 1);
    expect(actions.userUpdates.single.userId, 'a2');
    expect(actions.userUpdates.single.role, 'artist');
    expect(actions.userUpdates.single.isDeleted, false);
  });

  testWidgets('deactivates a user after confirm', (tester) async {
    final actions = _FakeShopActions();
    await _pumpPage(
      tester,
      actions: actions,
      usersByShop: {'mystic': _twoAdminUsers},
    );

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();

    await tester.tap(_inUserCard('Artist Three', 'DEACTIVATE'));
    await tester.pumpAndSettle();
    expect(find.text('DEACTIVATE USER?'), findsOneWidget);

    await tester.tap(find.text('CONFIRM'));
    await tester.pumpAndSettle();

    expect(actions.userUpdates.length, 1);
    expect(actions.userUpdates.single.userId, 'a3');
    expect(actions.userUpdates.single.role, 'artist');
    expect(actions.userUpdates.single.isDeleted, true);
  });

  testWidgets('reactivates a deactivated user after confirm', (tester) async {
    final actions = _FakeShopActions();
    await _pumpPage(
      tester,
      actions: actions,
      usersByShop: {'mystic': _mysticUsers},
    );

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();

    await tester.tap(_inUserCard('Old Manager', 'REACTIVATE'));
    await tester.pumpAndSettle();
    expect(find.text('REACTIVATE USER?'), findsOneWidget);

    await tester.tap(find.text('CONFIRM'));
    await tester.pumpAndSettle();

    expect(actions.userUpdates.length, 1);
    expect(actions.userUpdates.single.userId, 'u3');
    expect(actions.userUpdates.single.role, 'admin');
    expect(actions.userUpdates.single.isDeleted, false);
  });

  testWidgets('blocks removing or deactivating the last active shop admin', (
    tester,
  ) async {
    final actions = _FakeShopActions();
    await _pumpPage(
      tester,
      actions: actions,
      usersByShop: {'mystic': _mysticUsers},
    );

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Last active shop admin.'), findsOneWidget);
    final removeButton = tester.widget<OutlinedButton>(
      find
          .ancestor(
            of: _inUserCard('Mystic Owner', 'REMOVE SHOP ADMIN'),
            matching: find.byType(OutlinedButton),
          )
          .first,
    );
    expect(removeButton.onPressed, isNull);
    final deactivateButton = tester.widget<OutlinedButton>(
      find
          .ancestor(
            of: _inUserCard('Mystic Owner', 'DEACTIVATE'),
            matching: find.byType(OutlinedButton),
          )
          .first,
    );
    expect(deactivateButton.onPressed, isNull);
    expect(actions.userUpdates, isEmpty);
  });

  testWidgets('sends a password reset for a shop user after confirm', (
    tester,
  ) async {
    final actions = _FakeShopActions();
    await _pumpPage(
      tester,
      actions: actions,
      usersByShop: {'mystic': _mysticUsers},
    );

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();

    await tester.tap(_inUserCard('Ink Artist', 'SEND PASSWORD RESET'));
    await tester.pumpAndSettle();
    expect(find.text('SEND PASSWORD RESET?'), findsOneWidget);
    expect(find.textContaining('password reset email'), findsOneWidget);

    await tester.tap(find.text('CONFIRM'));
    await tester.pumpAndSettle();

    expect(actions.authHelpCalls.length, 1);
    expect(actions.authHelpCalls.single.userId, 'u2');
    expect(actions.authHelpCalls.single.action, 'reset-password');
    expect(actions.userUpdates, isEmpty);
    expect(find.text('Password reset email sent.'), findsOneWidget);
  });

  testWidgets('signs a shop user out everywhere after confirm', (tester) async {
    final actions = _FakeShopActions();
    await _pumpPage(
      tester,
      actions: actions,
      usersByShop: {'mystic': _mysticUsers},
    );

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();

    await tester.tap(_inUserCard('Ink Artist', 'SIGN OUT EVERYWHERE'));
    await tester.pumpAndSettle();
    expect(find.text('SIGN OUT EVERYWHERE?'), findsOneWidget);

    await tester.tap(find.text('CONFIRM'));
    await tester.pumpAndSettle();

    expect(actions.authHelpCalls.length, 1);
    expect(actions.authHelpCalls.single.userId, 'u2');
    expect(actions.authHelpCalls.single.action, 'sign-out-everywhere');
    expect(find.text('User signed out everywhere.'), findsOneWidget);
  });

  testWidgets('unlocks sign-in for a shop user after confirm', (tester) async {
    final actions = _FakeShopActions();
    await _pumpPage(
      tester,
      actions: actions,
      usersByShop: {'mystic': _mysticUsers},
    );

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();

    await tester.tap(_inUserCard('Old Manager', 'UNLOCK SIGN-IN'));
    await tester.pumpAndSettle();
    expect(find.text('UNLOCK SIGN-IN?'), findsOneWidget);

    await tester.tap(find.text('CONFIRM'));
    await tester.pumpAndSettle();

    expect(actions.authHelpCalls.length, 1);
    expect(actions.authHelpCalls.single.userId, 'u3');
    expect(actions.authHelpCalls.single.action, 'unlock-sign-in');
    expect(find.text('Sign-in unlocked.'), findsOneWidget);
  });

  testWidgets('shows an error when a sign-in help action fails', (
    tester,
  ) async {
    final actions = _FakeShopActions()..failAuthHelp = true;
    await _pumpPage(
      tester,
      actions: actions,
      usersByShop: {'mystic': _mysticUsers},
    );

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();

    await tester.tap(_inUserCard('Ink Artist', 'SEND PASSWORD RESET'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRM'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Could not complete sign-in help: help failed'),
      findsOneWidget,
    );
  });

  testWidgets('shows an error when a user update fails', (tester) async {
    final actions = _FakeShopActions()..failUserUpdate = true;
    await _pumpPage(
      tester,
      actions: actions,
      usersByShop: {'mystic': _mysticUsers},
    );

    await tester.tap(find.text('Mystic'));
    await tester.pumpAndSettle();

    await tester.tap(_inUserCard('Ink Artist', 'MAKE SHOP ADMIN'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRM'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Could not update user: update failed'),
      findsOneWidget,
    );
    expect(find.text('User updated.'), findsNothing);
  });
}
