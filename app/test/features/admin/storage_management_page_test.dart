import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/shop_storage_models.dart';
import 'package:infernal_ink_steel/features/admin/data/storage_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/presentation/storage_management_page.dart';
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

User _user({required UserRole role, String orgId = ''}) {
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

ShopStorageSummary _shop({
  required String orgId,
  required String shopName,
  int quotaBytes = 1000,
  int usedBytes = 0,
  int reservedBytes = 0,
  int objectCount = 0,
  int failedUploadCount = 0,
  bool uploadsDisabled = false,
  DateTime? lastReconciledAt,
  int lastOrphanCount = 0,
  int lastMissingCount = 0,
  int lastCleanedCount = 0,
  DateTime? lastReconcileAt,
}) {
  return ShopStorageSummary(
    orgId: orgId,
    shopName: shopName,
    quotaBytes: quotaBytes,
    usedBytes: usedBytes,
    reservedBytes: reservedBytes,
    objectCount: objectCount,
    failedUploadCount: failedUploadCount,
    uploadsDisabled: uploadsDisabled,
    lastReconciledAt: lastReconciledAt,
    providerType: StorageProviderType.cloudflareR2,
    providerActive: true,
    lastOrphanCount: lastOrphanCount,
    lastMissingCount: lastMissingCount,
    lastCleanedCount: lastCleanedCount,
    lastReconcileAt: lastReconcileAt,
  );
}

class _FakeStorageAdminActions extends StorageAdminActions {
  _FakeStorageAdminActions(this.snapshot);

  StorageAdminSnapshot snapshot;
  final List<(String, int)> quotaCalls = [];
  final List<(String, bool)> toggleCalls = [];
  final List<(String, bool)> reconcileCalls = [];
  StorageReconcileResult Function(String orgId, bool cleanup)? reconcileResult;
  Object? quotaError;
  Object? reconcileError;
  int fetchCount = 0;

  @override
  Future<StorageAdminSnapshot> fetchSnapshot() async {
    fetchCount++;
    return snapshot;
  }

  StorageAdminSnapshot _replaceShop(ShopStorageSummary updated) {
    return StorageAdminSnapshot(
      maxActiveShops: snapshot.maxActiveShops,
      initialStorageQuotaBytes: snapshot.initialStorageQuotaBytes,
      shops: [
        for (final shop in snapshot.shops)
          if (shop.orgId == updated.orgId) updated else shop,
      ],
      failedUploads: snapshot.failedUploads,
      activity: snapshot.activity,
    );
  }

  @override
  Future<void> setQuota(String orgId, int quotaBytes) async {
    final error = quotaError;
    if (error != null) throw error;
    quotaCalls.add((orgId, quotaBytes));
    final shop = snapshot.shops.firstWhere((s) => s.orgId == orgId);
    snapshot = _replaceShop(
      _shop(
        orgId: shop.orgId,
        shopName: shop.shopName,
        quotaBytes: quotaBytes,
        usedBytes: shop.usedBytes,
        reservedBytes: shop.reservedBytes,
        objectCount: shop.objectCount,
        failedUploadCount: shop.failedUploadCount,
        uploadsDisabled: shop.uploadsDisabled,
        lastReconciledAt: shop.lastReconciledAt,
        lastOrphanCount: shop.lastOrphanCount,
        lastMissingCount: shop.lastMissingCount,
        lastCleanedCount: shop.lastCleanedCount,
        lastReconcileAt: shop.lastReconcileAt,
      ),
    );
  }

  @override
  Future<void> setUploadsDisabled(String orgId, bool disabled) async {
    toggleCalls.add((orgId, disabled));
    final shop = snapshot.shops.firstWhere((s) => s.orgId == orgId);
    snapshot = _replaceShop(
      _shop(
        orgId: shop.orgId,
        shopName: shop.shopName,
        quotaBytes: shop.quotaBytes,
        usedBytes: shop.usedBytes,
        reservedBytes: shop.reservedBytes,
        objectCount: shop.objectCount,
        failedUploadCount: shop.failedUploadCount,
        uploadsDisabled: disabled,
        lastReconciledAt: shop.lastReconciledAt,
        lastOrphanCount: shop.lastOrphanCount,
        lastMissingCount: shop.lastMissingCount,
        lastCleanedCount: shop.lastCleanedCount,
        lastReconcileAt: shop.lastReconcileAt,
      ),
    );
  }

  @override
  Future<StorageReconcileResult> reconcile(
    String orgId, {
    bool cleanupOrphans = false,
  }) async {
    final error = reconcileError;
    if (error != null) throw error;
    reconcileCalls.add((orgId, cleanupOrphans));
    final builder = reconcileResult;
    if (builder != null) return builder(orgId, cleanupOrphans);
    return StorageReconcileResult(
      organizationId: orgId,
      storageCheck: 'ok',
      warning: null,
      expiredSessions: 0,
      quotaBytes: 1000,
      usedBeforeBytes: 850,
      usedAfterBytes: 850,
      reservedBeforeBytes: 0,
      reservedAfterBytes: 0,
      orphanObjectKeys: const [],
      missingObjectKeys: const [],
      cleanedObjectKeys: const [],
      failedCleanupObjectKeys: const [],
      checkedObjectCount: 2,
      reconciledAt: DateTime(2026, 12, 24, 17),
    );
  }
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
        objectCount: 2,
        failedUploadCount: 1,
        lastReconciledAt: DateTime(2026, 12, 24, 15),
        lastOrphanCount: 1,
        lastMissingCount: 0,
        lastCleanedCount: 0,
        lastReconcileAt: DateTime(2026, 12, 24, 15, 5),
      ),
      _shop(
        orgId: 'shop-b',
        shopName: 'Night Owl Tattoo',
        quotaBytes: 2000,
        usedBytes: 2000,
        objectCount: 0,
        uploadsDisabled: true,
      ),
    ],
    failedUploads: [
      FailedUploadSummary(
        id: 'sess-failed',
        orgId: 'shop-a',
        userId: 'user-1',
        mediaCategory: 'portfolio',
        objectKey: 'shops/shop-a/portfolio/m1/original.webp',
        originalFilename: 'bad-upload.webp',
        status: 'failed',
        failureReason: 'Stored file was not valid WebP content.',
        expectedSizeBytes: 1200,
        actualSizeBytes: null,
        createdAt: DateTime(2026, 12, 24, 14, 30),
      ),
    ],
    activity: [
      StorageActivityEntry(
        id: 'audit-1',
        orgId: 'shop-a',
        actorRole: 'artist',
        action: 'upload_finalized',
        mediaId: 'm1',
        objectKey: 'shops/shop-a/portfolio/m1/original.webp',
        details: const {'total_size_bytes': 1200},
        createdAt: DateTime(2026, 12, 24, 14),
      ),
      StorageActivityEntry(
        id: 'audit-2',
        orgId: 'shop-b',
        actorRole: 'platform_admin',
        action: 'quota_updated',
        mediaId: null,
        objectKey: null,
        details: const {
          'old_quota_bytes': 5368709120,
          'new_quota_bytes': 10737418240,
        },
        createdAt: DateTime(2026, 12, 24, 13),
      ),
    ],
  );
}

Future<_FakeStorageAdminActions> _pumpPage(
  WidgetTester tester, {
  required User user,
  _FakeStorageAdminActions? actions,
}) async {
  tester.view.physicalSize = const Size(1400, 3600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final fake = actions ?? _FakeStorageAdminActions(_snapshot());
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authServiceProvider.overrideWith(() => _FakeAuthService(user)),
        storageAdminActionsProvider.overrideWithValue(fake),
      ],
      child: const MaterialApp(home: StorageManagementPage()),
    ),
  );
  await tester.pumpAndSettle();
  return fake;
}

void main() {
  testWidgets('shows ACCESS DENIED to shop admins and artists', (tester) async {
    final actions = _FakeStorageAdminActions(_snapshot());
    await _pumpPage(
      tester,
      user: _user(role: UserRole.admin, orgId: 'shop-a'),
      actions: actions,
    );

    expect(find.text('ACCESS DENIED: PLATFORM ADMIN ONLY'), findsOneWidget);
    expect(find.text('STORAGE OVERVIEW'), findsNothing);
    expect(actions.fetchCount, 0);
  });

  testWidgets('shows totals, warnings, shops, failed uploads and activity', (
    tester,
  ) async {
    await _pumpPage(tester, user: _user(role: UserRole.su));

    expect(find.text('STORAGE MANAGEMENT'), findsOneWidget);
    expect(find.text('STORAGE OVERVIEW'), findsOneWidget);
    expect(find.text('2 of 5 shops'), findsOneWidget);
    expect(find.text('TOTAL USED'), findsOneWidget);
    expect(find.text('TOTAL QUOTA'), findsOneWidget);
    expect(find.text('PERCENTAGE'), findsWidgets);
    expect(find.text('REMAINING'), findsWidgets);
    expect(find.text('MEDIA OBJECTS'), findsWidgets);
    expect(find.text('DEFAULT SHOP QUOTA'), findsOneWidget);

    // Totals: 2850 used of 3000 quota = 95%.
    expect(find.text('2.8 KB'), findsOneWidget);
    expect(find.text('2.9 KB'), findsOneWidget);
    expect(find.text('95%'), findsWidgets);

    // Warnings for both shops (85% warning, 100% full).
    expect(find.text('STORAGE WARNINGS'), findsOneWidget);
    expect(find.textContaining('Storage full (100%)'), findsWidgets);
    expect(find.textContaining('80% used (85%)'), findsWidgets);

    // Per-shop cards.
    expect(find.text('Ink & Steel'), findsWidgets);
    expect(find.text('Night Owl Tattoo'), findsWidgets);
    expect(find.text('UPLOADS DISABLED'), findsOneWidget);
    expect(
      find.textContaining('1 orphaned, 0 missing, 0 cleaned'),
      findsOneWidget,
    );

    // Failed upload review.
    expect(find.text('FAILED & STALLED UPLOADS'), findsOneWidget);
    expect(find.text('bad-upload.webp'), findsOneWidget);
    expect(
      find.text('Stored file was not valid WebP content.'),
      findsOneWidget,
    );
    expect(find.text('FAILED'), findsOneWidget);

    // Activity feed with readable summaries.
    expect(find.text('UPLOAD ACTIVITY'), findsOneWidget);
    expect(find.text('Upload saved (1.2 KB)'), findsOneWidget);
    expect(find.text('Quota changed from 5 GB to 10 GB'), findsOneWidget);
  });

  testWidgets('platform admin can raise a shop quota in GiB', (tester) async {
    final actions = await _pumpPage(tester, user: _user(role: UserRole.su));

    final quotaButton = find.byKey(
      const ValueKey('storage-quota-button-shop-a'),
    );
    await tester.ensureVisible(quotaButton);
    await tester.tap(quotaButton);
    await tester.pumpAndSettle();

    expect(find.text('QUOTA · INK & STEEL'), findsOneWidget);
    final input = find.byKey(const ValueKey('quota-input'));
    await tester.enterText(input, '10');
    await tester.tap(find.byKey(const ValueKey('quota-save-button')));
    await tester.pumpAndSettle();

    expect(actions.quotaCalls, [('shop-a', 10737418240)]);
    expect(actions.fetchCount, greaterThanOrEqualTo(2));
    expect(find.text('10 GB'), findsWidgets);
    expect(find.text('STORAGE OVERVIEW'), findsOneWidget);
  });

  testWidgets('invalid quota input is rejected before calling the server', (
    tester,
  ) async {
    final actions = await _pumpPage(tester, user: _user(role: UserRole.su));

    final quotaButton = find.byKey(
      const ValueKey('storage-quota-button-shop-a'),
    );
    await tester.ensureVisible(quotaButton);
    await tester.tap(quotaButton);
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('quota-input')), '0');
    await tester.tap(find.byKey(const ValueKey('quota-save-button')));
    await tester.pumpAndSettle();

    expect(find.text('Enter a positive number of GiB.'), findsOneWidget);
    expect(actions.quotaCalls, isEmpty);

    // Non-finite numeric input is rejected without crashing.
    for (final invalid in ['NaN', 'Infinity', '-Infinity']) {
      await tester.enterText(
        find.byKey(const ValueKey('quota-input')),
        invalid,
      );
      await tester.tap(find.byKey(const ValueKey('quota-save-button')));
      await tester.pumpAndSettle();
      expect(find.text('Enter a positive number of GiB.'), findsOneWidget);
      expect(actions.quotaCalls, isEmpty);
    }
    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();
  });

  testWidgets('quota errors are shown to the admin', (tester) async {
    final actions = _FakeStorageAdminActions(_snapshot())
      ..quotaError = Exception('Quota cannot be lower than current usage.');
    await _pumpPage(
      tester,
      user: _user(role: UserRole.su),
      actions: actions,
    );

    final quotaButton = find.byKey(
      const ValueKey('storage-quota-button-shop-a'),
    );
    await tester.ensureVisible(quotaButton);
    await tester.tap(quotaButton);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('quota-input')), '2');
    await tester.tap(find.byKey(const ValueKey('quota-save-button')));
    await tester.pumpAndSettle();

    expect(actions.quotaCalls, isEmpty);
    expect(
      find.text('Action failed: Quota cannot be lower than current usage.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'platform admin can disable uploads for a shop after confirming',
    (tester) async {
      final actions = await _pumpPage(tester, user: _user(role: UserRole.su));

      final toggleButton = find.byKey(
        const ValueKey('storage-uploads-toggle-shop-a'),
      );
      await tester.ensureVisible(toggleButton);
      await tester.tap(toggleButton);
      await tester.pumpAndSettle();

      expect(find.text('DISABLE UPLOADS · INK & STEEL'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-disable-uploads')));
      await tester.pumpAndSettle();

      expect(actions.toggleCalls, [('shop-a', true)]);
      // Now shop A also shows the disabled state and an ENABLE action.
      expect(find.text('UPLOADS DISABLED'), findsNWidgets(2));
      expect(find.text('ENABLE UPLOADS'), findsNWidgets(2));
    },
  );

  testWidgets('reconcile reviews orphaned objects and can clean them up', (
    tester,
  ) async {
    final actions = _FakeStorageAdminActions(_snapshot())
      ..reconcileResult = (orgId, cleanup) => StorageReconcileResult(
        organizationId: orgId,
        storageCheck: 'ok',
        warning: cleanup ? null : 'Orphaned objects found.',
        expiredSessions: 2,
        quotaBytes: 1000,
        usedBeforeBytes: 850,
        usedAfterBytes: cleanup ? 820 : 850,
        reservedBeforeBytes: 25,
        reservedAfterBytes: 0,
        orphanObjectKeys: cleanup
            ? const []
            : const ['shops/shop-a/portfolio/m9/original.webp'],
        missingObjectKeys: const [],
        cleanedObjectKeys: cleanup
            ? const ['shops/shop-a/portfolio/m9/original.webp']
            : const [],
        failedCleanupObjectKeys: const [],
        checkedObjectCount: 7,
        reconciledAt: DateTime(2026, 12, 24, 17),
      );
    await _pumpPage(
      tester,
      user: _user(role: UserRole.su),
      actions: actions,
    );

    final reconcileButton = find.byKey(
      const ValueKey('storage-reconcile-button-shop-a'),
    );
    await tester.ensureVisible(reconcileButton);
    await tester.tap(reconcileButton);
    await tester.pumpAndSettle();

    expect(find.text('RECONCILE · INK & STEEL'), findsOneWidget);
    expect(find.text('Storage listing OK'), findsOneWidget);
    expect(find.text('Orphaned objects found.'), findsOneWidget);
    expect(
      find.text('shops/shop-a/portfolio/m9/original.webp'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('cleanup-orphans-button')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('cleanup-orphans-button')));
    await tester.pumpAndSettle();

    // Deleting orphans requires a separate confirmation before the cleanup call.
    expect(find.text('DELETE ORPHANED OBJECTS?'), findsOneWidget);
    expect(actions.reconcileCalls, [('shop-a', false)]);
    await tester.tap(find.byKey(const ValueKey('confirm-cleanup-orphans')));
    await tester.pumpAndSettle();

    expect(actions.reconcileCalls, [('shop-a', false), ('shop-a', true)]);
    // The second dialog reports the cleanup result.
    expect(find.text('RECONCILE · INK & STEEL'), findsOneWidget);
    expect(find.text('CLEANED OBJECT KEYS'), findsOneWidget);
    expect(
      find.text('shops/shop-a/portfolio/m9/original.webp'),
      findsOneWidget,
    );
    await tester.tap(find.text('CLOSE'));
    await tester.pumpAndSettle();
    expect(find.text('RECONCILE · INK & STEEL'), findsNothing);
    expect(actions.fetchCount, greaterThanOrEqualTo(3));
  });

  testWidgets('reconcile errors are shown and surfaces skipped storage checks', (
    tester,
  ) async {
    final actions = _FakeStorageAdminActions(_snapshot())
      ..reconcileResult = (orgId, cleanup) => const StorageReconcileResult(
        organizationId: 'shop-a',
        storageCheck: 'skipped',
        warning: 'Storage credentials are not configured.',
        expiredSessions: 0,
        quotaBytes: 1000,
        usedBeforeBytes: 900,
        usedAfterBytes: 850,
        reservedBeforeBytes: 0,
        reservedAfterBytes: 0,
        orphanObjectKeys: [],
        missingObjectKeys: [],
        cleanedObjectKeys: [],
        failedCleanupObjectKeys: [],
        checkedObjectCount: 0,
        reconciledAt: null,
      );
    await _pumpPage(
      tester,
      user: _user(role: UserRole.su),
      actions: actions,
    );

    final reconcileButton = find.byKey(
      const ValueKey('storage-reconcile-button-shop-a'),
    );
    await tester.ensureVisible(reconcileButton);
    await tester.tap(reconcileButton);
    await tester.pumpAndSettle();

    expect(
      find.text('Skipped (storage provider not available)'),
      findsOneWidget,
    );
    expect(
      find.text('Storage credentials are not configured.'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Storage listing did not complete, so stored objects were not compared.',
      ),
      findsOneWidget,
    );
    expect(find.text('Not checked'), findsNWidgets(3));
    expect(find.text('TOTAL ACTUAL BYTES'), findsOneWidget);
    expect(find.text('Not available'), findsOneWidget);
    expect(
      find.text(
        'No orphaned, missing or mismatched objects found. Database usage matches storage.',
      ),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('cleanup-orphans-button')), findsNothing);
    await tester.tap(find.text('CLOSE'));
    await tester.pumpAndSettle();
  });

  testWidgets('reconcile results report size mismatches without claiming a match', (
    tester,
  ) async {
    final actions = _FakeStorageAdminActions(_snapshot())
      ..reconcileResult = (orgId, cleanup) => const StorageReconcileResult(
        organizationId: 'shop-a',
        storageCheck: 'ok',
        warning: null,
        expiredSessions: 0,
        quotaBytes: 1000,
        usedBeforeBytes: 850,
        usedAfterBytes: 850,
        reservedBeforeBytes: 0,
        reservedAfterBytes: 0,
        orphanObjectKeys: [],
        missingObjectKeys: [],
        sizeMismatchObjectKeys: ['shops/shop-a/portfolio/m1/original.webp'],
        sizeMismatches: [
          ShopStorageSizeMismatch(
            key: 'shops/shop-a/portfolio/m1/original.webp',
            storedBytes: 2000,
            recordedBytes: 120,
          ),
        ],
        cleanedObjectKeys: [],
        failedCleanupObjectKeys: [],
        checkedObjectCount: 3,
        totalActualBytes: 2000,
        reconciledAt: null,
      );
    await _pumpPage(
      tester,
      user: _user(role: UserRole.su),
      actions: actions,
    );

    final reconcileButton = find.byKey(
      const ValueKey('storage-reconcile-button-shop-a'),
    );
    await tester.ensureVisible(reconcileButton);
    await tester.tap(reconcileButton);
    await tester.pumpAndSettle();

    expect(find.text('Storage listing OK'), findsOneWidget);
    expect(find.text('SIZE MISMATCHES'), findsOneWidget);
    expect(
      find.textContaining('stored 2 KB, recorded 120 B'),
      findsOneWidget,
    );
    expect(
      find.text(
        'No orphaned, missing or mismatched objects found. Database usage matches storage.',
      ),
      findsNothing,
    );
    await tester.tap(find.text('CLOSE'));
    await tester.pumpAndSettle();
  });

  testWidgets('quota dialog rejects unchanged and over-limit values', (
    tester,
  ) async {
    final base = _snapshot();
    final actions = _FakeStorageAdminActions(
      StorageAdminSnapshot(
        maxActiveShops: base.maxActiveShops,
        initialStorageQuotaBytes: base.initialStorageQuotaBytes,
        shops: [
          _shop(
            orgId: 'shop-a',
            shopName: 'Ink & Steel',
            quotaBytes: 5368709120,
            usedBytes: 536870912,
          ),
          ...base.shops.where((shop) => shop.orgId != 'shop-a'),
        ],
        failedUploads: base.failedUploads,
        activity: base.activity,
      ),
    );
    await _pumpPage(
      tester,
      user: _user(role: UserRole.su),
      actions: actions,
    );

    final quotaButton = find.byKey(
      const ValueKey('storage-quota-button-shop-a'),
    );
    await tester.ensureVisible(quotaButton);
    await tester.tap(quotaButton);
    await tester.pumpAndSettle();

    final input = find.byKey(const ValueKey('quota-input'));
    await tester.enterText(input, '5');
    await tester.tap(find.byKey(const ValueKey('quota-save-button')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a different quota.'), findsOneWidget);

    await tester.enterText(input, '1048577');
    await tester.tap(find.byKey(const ValueKey('quota-save-button')));
    await tester.pumpAndSettle();
    expect(find.text('Quota cannot exceed 1 PiB.'), findsOneWidget);
    expect(actions.quotaCalls, isEmpty);
    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();
  });
}
