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
import 'package:infernal_ink_steel/features/auth/presentation/shop_inactive_page.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';

class _SuAuthService extends AuthService {
  @override
  FutureOr<AuthState> build() => AuthState.authenticated(
    User(
      id: 1,
      username: 'su',
      displayName: 'Platform Admin',
      role: UserRole.su,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    ),
  );
}

class _FakeStorageActions extends StorageAdminActions {
  @override
  Future<ShopStorageDetails> fetchShopStorage(String orgId) async =>
      ShopStorageDetails(orgId: orgId, hasUsageRecord: false);
}

class _FakeLifecycleActions extends PlatformShopActions {
  final List<({String shopId, String action, String? reason})> calls = [];

  @override
  Future<PlatformShopSettings> fetchSettings(String shopId) async =>
      const PlatformShopSettings();

  @override
  Future<List<OrganizationLifecycleEvent>> fetchLifecycleEvents(
    String shopId,
  ) async => [
    OrganizationLifecycleEvent(
      id: 'ev-1',
      action: 'suspend',
      previousStatus: 'active',
      nextStatus: 'suspended',
      reason: 'Non-payment',
      createdAt: DateTime(2026, 12, 28),
    ),
  ];

  @override
  Future<Map<String, dynamic>> manageShopLifecycle({
    required String shopId,
    required String action,
    String? reason,
  }) async {
    calls.add((shopId: shopId, action: action, reason: reason));
    final nextStatus = switch (action) {
      'suspend' || 'cancel-delete' => 'suspended',
      'schedule-delete' => 'pending_delete',
      _ => 'active',
    };
    return {
      'status': 'ok',
      'org_id': shopId,
      'org_status': nextStatus,
      if (nextStatus == 'suspended')
        'suspended_at': DateTime(2026, 12, 28).toUtc().toIso8601String(),
      if (reason != null && reason.isNotEmpty) 'suspend_reason': reason,
      if (nextStatus == 'pending_delete')
        'scheduled_delete_at':
            DateTime.now().add(const Duration(days: 30)).toUtc().toIso8601String(),
    };
  }
}

void main() {
  testWidgets('filters shops by lifecycle status and shows badges', (
    tester,
  ) async {
    final shops = [
      const PlatformShop(id: 'shop-active', name: 'Active Ink'),
      const PlatformShop(
        id: 'shop-susp',
        name: 'Paused Ink',
        status: 'suspended',
      ),
      PlatformShop(
        id: 'shop-del',
        name: 'Closing Ink',
        status: 'pending_delete',
        scheduledDeleteAt: DateTime.now().add(const Duration(days: 12)),
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWith(_SuAuthService.new),
          platformShopsProvider.overrideWith((ref) async => shops),
          platformShopActionsProvider.overrideWithValue(_FakeLifecycleActions()),
          platformShopDbStatsProvider.overrideWith(
            (ref, _) async => const PlatformShopDbStats(),
          ),
        ],
        child: const MaterialApp(home: PlatformShopsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Active Ink'), findsOneWidget);
    expect(find.text('Paused Ink'), findsOneWidget);
    expect(find.text('Closing Ink'), findsOneWidget);
    expect(find.text('SUSPENDED'), findsOneWidget);
    expect(find.textContaining('DELETING IN'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('shops-filter-suspended')));
    await tester.pumpAndSettle();
    expect(find.text('Paused Ink'), findsOneWidget);
    expect(find.text('Active Ink'), findsNothing);
    expect(find.text('Closing Ink'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('shops-filter-pendingDelete')));
    await tester.pumpAndSettle();
    expect(find.text('Closing Ink'), findsOneWidget);
    expect(find.text('Paused Ink'), findsNothing);
  });

  testWidgets('suspends, schedules 30d delete with typed ID, and cancels delete', (
    tester,
  ) async {
    final actions = _FakeLifecycleActions();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWith(_SuAuthService.new),
          platformShopActionsProvider.overrideWithValue(actions),
          platformShopUsersProvider.overrideWith((ref, _) async => const []),
          platformShopDbStatsProvider.overrideWith(
            (ref, _) async => const PlatformShopDbStats(),
          ),
          storageAdminActionsProvider.overrideWithValue(_FakeStorageActions()),
        ],
        child: const MaterialApp(
          home: PlatformShopDetailPage(
            shop: PlatformShop(id: 'mystic', name: 'Mystic'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Suspend with reason.
    await tester.tap(find.byKey(const ValueKey('shop-suspend-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('suspend-reason-input')),
      'Billing overdue',
    );
    await tester.tap(find.byKey(const ValueKey('confirm-suspend-shop')));
    await tester.pumpAndSettle();
    expect(actions.calls.last.action, 'suspend');
    expect(actions.calls.last.reason, 'Billing overdue');
    expect(
      find.byKey(const ValueKey('shop-reactivate-button')),
      findsOneWidget,
    );

    // Schedule delete requires exact shop.id typed.
    await tester.tap(find.byKey(const ValueKey('shop-schedule-delete-button')));
    await tester.pumpAndSettle();
    final confirmBtn = tester.widget<ElevatedButton>(
      find.byKey(const ValueKey('confirm-schedule-delete-shop')),
    );
    expect(confirmBtn.onPressed, isNull);
    await tester.enterText(
      find.byKey(const ValueKey('schedule-delete-confirm-input')),
      'mystic',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-schedule-delete-shop')));
    await tester.pumpAndSettle();
    expect(actions.calls.last.action, 'schedule-delete');
    expect(
      find.byKey(const ValueKey('shop-cancel-delete-button')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('shop-restore-button')), findsOneWidget);

    // Cancel delete returns to suspended.
    await tester.tap(find.byKey(const ValueKey('shop-cancel-delete-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRM'));
    await tester.pumpAndSettle();
    expect(actions.calls.last.action, 'cancel-delete');
    expect(
      find.byKey(const ValueKey('shop-reactivate-button')),
      findsOneWidget,
    );
  });

  testWidgets('hides lifecycle controls for protected ADMIN org', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWith(_SuAuthService.new),
          platformShopActionsProvider.overrideWithValue(_FakeLifecycleActions()),
          platformShopUsersProvider.overrideWith((ref, _) async => const []),
          platformShopDbStatsProvider.overrideWith(
            (ref, _) async => const PlatformShopDbStats(),
          ),
          storageAdminActionsProvider.overrideWithValue(_FakeStorageActions()),
        ],
        child: const MaterialApp(
          home: PlatformShopDetailPage(
            shop: PlatformShop(id: 'ADMIN', name: 'Admin Sanctum'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('shop-lifecycle-section')), findsNothing);
  });

  testWidgets('ShopInactivePage renders suspended and pending-delete notices', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ShopInactivePage(
            orgStatus: MyOrgStatus(
              orgId: 'mystic',
              name: 'Mystic Ink',
              status: 'pending_delete',
              suspendReason: 'Account closed',
              scheduledDeleteAt: DateTime(2027, 1, 27),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SHOP SCHEDULED FOR DELETION'), findsOneWidget);
    expect(find.text('Mystic Ink'), findsOneWidget);
    expect(find.textContaining('Jan 27, 2027'), findsOneWidget);
    expect(find.text('Reason: Account closed'), findsOneWidget);
    expect(find.byKey(const ValueKey('shop-inactive-signout')), findsOneWidget);
  });
}
