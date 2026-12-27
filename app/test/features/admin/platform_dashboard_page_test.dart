import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/platform_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/data/storage_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/presentation/platform_dashboard_page.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/features/media/domain/media_models.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';

class _FakeAuthService extends AuthService {
  _FakeAuthService(this.user);

  final User user;

  @override
  FutureOr<AuthState> build() => AuthState.authenticated(user);
}

User _platformAdmin() => User(
  id: 1,
  username: 'tester',
  displayName: 'Platform Admin',
  role: UserRole.su,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

ShopStorageSummary _shop({
  required String orgId,
  required String shopName,
  required int quotaBytes,
  required int usedBytes,
  int reservedBytes = 0,
  int objectCount = 0,
}) {
  return ShopStorageSummary(
    orgId: orgId,
    shopName: shopName,
    quotaBytes: quotaBytes,
    usedBytes: usedBytes,
    reservedBytes: reservedBytes,
    objectCount: objectCount,
    failedUploadCount: 0,
    uploadsDisabled: false,
    lastReconciledAt: null,
    providerType: StorageProviderType.cloudflareR2,
    providerActive: true,
  );
}

StorageAdminSnapshot _snapshot() {
  return StorageAdminSnapshot(
    maxActiveShops: 5,
    initialStorageQuotaBytes: 5368709120,
    shops: [
      _shop(
        orgId: 'shop-a',
        shopName: 'Ink & Steel',
        quotaBytes: 1000,
        usedBytes: 850,
        reservedBytes: 25,
        objectCount: 3,
      ),
      _shop(
        orgId: 'shop-b',
        shopName: 'Night Owl Tattoo',
        quotaBytes: 2000,
        usedBytes: 2000,
        objectCount: 4,
      ),
    ],
    failedUploads: const [],
    activity: const [],
  );
}

Future<void> _pumpDashboard(
  WidgetTester tester, {
  Future<StorageAdminSnapshot> Function()? loadStorage,
}) async {
  tester.view.physicalSize = const Size(1400, 3200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authServiceProvider.overrideWith(() => _FakeAuthService(_platformAdmin())),
        platformShopsProvider.overrideWith(
          (ref) async => const [
            PlatformShop(id: 'shop-a', name: 'Ink & Steel'),
            PlatformShop(id: 'shop-b', name: 'Night Owl Tattoo'),
          ],
        ),
        platformShopRequestsProvider.overrideWith((ref) async => const []),
        crashReportsProvider.overrideWith((ref) async => const []),
        storageAdminSnapshotProvider.overrideWith(
          (ref) => loadStorage != null ? loadStorage() : Future.value(_snapshot()),
        ),
      ],
      child: const MaterialApp(home: PlatformDashboardPage()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows a compact platform-wide R2 storage summary', (tester) async {
    await _pumpDashboard(tester);

    expect(find.text('R2 STORAGE'), findsOneWidget);
    expect(find.text('TOTAL R2 USED'), findsOneWidget);
    expect(find.text('2.8 KB'), findsOneWidget);
    expect(find.text('ALLOCATED QUOTAS'), findsOneWidget);
    expect(find.text('2.9 KB'), findsOneWidget);
    expect(find.text('ACTIVE SHOPS'), findsOneWidget);
    expect(find.text('TOTAL MEDIA OBJECTS'), findsOneWidget);
    expect(find.text('7'), findsWidgets);
    expect(find.text('SHOPS APPROACHING QUOTA'), findsOneWidget);
    expect(find.text('2'), findsWidgets);

    expect(find.text('Ink & Steel'), findsWidgets);
    expect(find.textContaining('Warning · 85%'), findsOneWidget);
    expect(find.textContaining('Full · 100%'), findsOneWidget);
    expect(find.textContaining('125 B left'), findsOneWidget);
    expect(find.textContaining('0 B left'), findsOneWidget);

    expect(
      find.textContaining('Pending reservations, temporary staging objects'),
      findsOneWidget,
    );
    expect(
      find.textContaining('not Cloudflare billing-level bucket usage'),
      findsOneWidget,
    );
  });

  testWidgets('shows a local storage summary error without hiding the dashboard', (
    tester,
  ) async {
    await _pumpDashboard(
      tester,
      loadStorage: () async => throw Exception('storage summary failed'),
    );

    expect(find.text('R2 STORAGE'), findsOneWidget);
    expect(
      find.text('Could not load storage summary: storage summary failed'),
      findsOneWidget,
    );
    expect(find.text('RETRY'), findsOneWidget);
    expect(find.text('SHOP MANAGEMENT'), findsOneWidget);
    expect(find.text('Could not load platform data:'), findsNothing);
  });
}
