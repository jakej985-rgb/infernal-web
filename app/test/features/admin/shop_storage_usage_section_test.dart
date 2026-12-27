import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/shop_storage_models.dart';
import 'package:infernal_ink_steel/features/admin/data/storage_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/presentation/widgets/shop_storage_usage_section.dart';

const int _kib = 1024;
const int _mib = 1024 * _kib;
const int _gib = 1024 * _mib;

const ShopStorageCategoryBreakdown _baseCategories =
    ShopStorageCategoryBreakdown(
      portfolioBytes: 600 * _mib,
      artistPortfolioBytes: 150 * _mib,
      clientPhotoBytes: 50 * _mib,
      appointmentImageBytes: 40 * _mib,
      otherBytes: 34 * _mib,
      thumbnailBytes: 150 * _mib,
      portfolioCount: 3,
      artistPortfolioCount: 1,
      clientPhotoCount: 1,
      appointmentImageCount: 1,
      otherCount: 0,
      thumbnailCount: 2,
      mediaItemCount: 6,
    );

ShopStorageDetails _cleanDetails({DateTime? verifiedAt}) {
  final at = verifiedAt ?? DateTime.now().subtract(const Duration(days: 1));
  final report = ShopReconciliationReport(
    storageCheck: 'ok',
    reconciledAt: at,
    checkedObjectCount: 8,
    totalActualBytes: _gib,
    usedBeforeBytes: _gib,
    usedAfterBytes: _gib,
    reservedBeforeBytes: _gib,
    reservedAfterBytes: _gib,
    expiredSessions: 0,
    orphanCount: 0,
    missingCount: 0,
    sizeMismatchCount: 0,
  );
  return ShopStorageDetails(
    orgId: 'shop-a',
    quotaBytes: 5 * _gib,
    usedBytes: _gib,
    reservedBytes: _gib,
    categories: _baseCategories,
    pendingUploadCount: 2,
    lastReport: report,
    lastVerifiedReport: report,
    lastSuccessfulReconcileAt: at,
  );
}

ShopStorageDetails _copyDetails(
  ShopStorageDetails source, {
  int? quotaBytes,
  int? usedBytes,
  int? reservedBytes,
  bool? uploadsDisabled,
  ShopStorageCategoryBreakdown? categories,
  int? pendingUploadCount,
  ShopReconciliationReport? lastReport,
  ShopReconciliationReport? lastVerifiedReport,
  DateTime? lastSuccessfulReconcileAt,
  bool clearLastReport = false,
  bool clearLastVerifiedReport = false,
}) {
  return ShopStorageDetails(
    orgId: source.orgId,
    hasUsageRecord: source.hasUsageRecord,
    quotaBytes: quotaBytes ?? source.quotaBytes,
    usedBytes: usedBytes ?? source.usedBytes,
    reservedBytes: reservedBytes ?? source.reservedBytes,
    uploadsDisabled: uploadsDisabled ?? source.uploadsDisabled,
    categories: categories ?? source.categories,
    pendingUploadCount: pendingUploadCount ?? source.pendingUploadCount,
    lastReport: clearLastReport ? null : lastReport ?? source.lastReport,
    lastVerifiedReport: clearLastVerifiedReport
        ? null
        : lastVerifiedReport ?? source.lastVerifiedReport,
    lastSuccessfulReconcileAt: clearLastVerifiedReport
        ? null
        : lastSuccessfulReconcileAt ?? source.lastSuccessfulReconcileAt,
  );
}

ShopStorageDetails _thresholdDetails(int usedBytes, {int quotaBytes = 1000}) {
  return ShopStorageDetails(
    orgId: 'shop-a',
    quotaBytes: quotaBytes,
    usedBytes: usedBytes,
    categories: ShopStorageCategoryBreakdown(
      portfolioBytes: usedBytes,
      portfolioCount: usedBytes > 0 ? 1 : 0,
      mediaItemCount: usedBytes > 0 ? 1 : 0,
    ),
    pendingUploadCount: 0,
  );
}

class _FakeShopStorageActions extends StorageAdminActions {
  _FakeShopStorageActions(this.details);

  ShopStorageDetails details;
  Future<ShopStorageDetails> Function()? fetchHandler;
  Object? fetchError;
  Object? quotaError;
  Object? reconcileError;
  StorageReconcileResult Function(String orgId, bool cleanup)? reconcileResult;
  int fetchCount = 0;
  final List<({String orgId, int quotaBytes})> quotaCalls = [];
  final List<({String orgId, bool cleanup})> reconcileCalls = [];

  @override
  Future<ShopStorageDetails> fetchShopStorage(String orgId) async {
    fetchCount++;
    final handler = fetchHandler;
    if (handler != null) return handler();
    final error = fetchError;
    if (error != null) throw error;
    return details;
  }

  @override
  Future<void> setQuota(String orgId, int quotaBytes) async {
    final error = quotaError;
    if (error != null) throw error;
    quotaCalls.add((orgId: orgId, quotaBytes: quotaBytes));
    details = _copyDetails(details, quotaBytes: quotaBytes);
  }

  @override
  Future<StorageReconcileResult> reconcile(
    String orgId, {
    bool cleanupOrphans = false,
  }) async {
    final error = reconcileError;
    if (error != null) throw error;
    reconcileCalls.add((orgId: orgId, cleanup: cleanupOrphans));
    final builder = reconcileResult;
    if (builder != null) return builder(orgId, cleanupOrphans);
    return StorageReconcileResult(
      organizationId: orgId,
      storageCheck: 'ok',
      warning: null,
      expiredSessions: 0,
      quotaBytes: 5 * _gib,
      usedBeforeBytes: _gib,
      usedAfterBytes: _gib,
      reservedBeforeBytes: _gib,
      reservedAfterBytes: _gib,
      orphanObjectKeys: const [],
      missingObjectKeys: const [],
      cleanedObjectKeys: const [],
      failedCleanupObjectKeys: const [],
      checkedObjectCount: 8,
      totalActualBytes: _gib,
      reconciledAt: DateTime.now(),
    );
  }
}

Future<_FakeShopStorageActions> _pumpSection(
  WidgetTester tester,
  _FakeShopStorageActions actions, {
  Size size = const Size(1080, 2800),
  bool settle = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [storageAdminActionsProvider.overrideWithValue(actions)],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: const ShopStorageUsageSection(
              shopId: 'shop-a',
              shopName: 'Ink & Steel',
            ),
          ),
        ),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  return actions;
}

Finder _inKey(String key, String text) =>
    find.descendant(of: find.byKey(ValueKey(key)), matching: find.text(text));

Finder _inKeyContaining(String key, String text) => find.descendant(
  of: find.byKey(ValueKey(key)),
  matching: find.textContaining(text),
);

void main() {
  testWidgets(
    'shows quota, usage, remaining, categories, objects and pending reservations',
    (tester) async {
      final actions = _FakeShopStorageActions(_cleanDetails());
      await _pumpSection(tester, actions);

      expect(find.text('R2 STORAGE USAGE'), findsOneWidget);
      expect(find.text('1 GB / 5 GB'), findsOneWidget);
      expect(find.text('Database-accounted finalized media'), findsOneWidget);
      expect(find.text('20% used'), findsOneWidget);
      expect(find.text('3 GB remaining'), findsOneWidget);
      expect(find.text('1 GB reserved'), findsOneWidget);
      expect(find.text('NORMAL'), findsOneWidget);
      final progress = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(progress.value, closeTo(0.2, 0.0001));

      for (final entry in {
        'Portfolio images': ('600 MB', '3 items'),
        'Artist images': ('150 MB', '1 item'),
        'Client photos': ('50 MB', '1 item'),
        'Appointment photos': ('40 MB', '1 item'),
        'Private documents': ('0 B', '0 items'),
        'Client ID scans': ('0 B', '0 items'),
        'Other media': ('34 MB', '0 items'),
        'Thumbnails': ('150 MB', '2 thumbnails'),
      }.entries) {
        final key = 'shop-storage-category-${entry.key}';
        expect(find.text(entry.key), findsOneWidget);
        expect(_inKey(key, entry.value.$1), findsOneWidget);
        expect(_inKey(key, entry.value.$2), findsOneWidget);
      }
      expect(
        find.textContaining('Category rows show original file sizes'),
        findsOneWidget,
      );

      expect(
        _inKey('shop-storage-total-objects', 'Total objects'),
        findsOneWidget,
      );
      expect(_inKey('shop-storage-total-objects', '8'), findsOneWidget);
      expect(
        _inKey('shop-storage-total-objects', '6 media items + 2 thumbnails'),
        findsOneWidget,
      );
      expect(
        _inKey('shop-storage-pending-uploads', 'Pending uploads'),
        findsOneWidget,
      );
      expect(_inKey('shop-storage-pending-uploads', '2'), findsOneWidget);
      expect(
        _inKeyContaining('shop-storage-pending-uploads', '1 GB reserved'),
        findsOneWidget,
      );

      expect(find.text('Last successful reconciliation'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('shop-storage-verification-pill')),
        findsOneWidget,
      );
      expect(
        _inKey('shop-storage-verification-pill', 'CURRENT'),
        findsOneWidget,
      );
      expect(find.textContaining('Verification is current'), findsOneWidget);
      expect(_inKey('shop-storage-missing-count', '0'), findsOneWidget);
      expect(_inKey('shop-storage-orphaned-count', '0'), findsOneWidget);
      expect(_inKey('shop-storage-mismatch-count', '0'), findsOneWidget);
      expect(
        find.text('No discrepancies found in the last successful R2 check.'),
        findsOneWidget,
      );

      expect(
        find.byKey(const ValueKey('shop-storage-refresh')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shop-storage-reconcile')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shop-storage-view-results')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shop-storage-change-quota')),
        findsOneWidget,
      );
      expect(
        find.textContaining('Pending reservations, temporary staging'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'shows 80 percent warning, 90 percent critical and 100 percent full states',
    (tester) async {
      await _pumpSection(
        tester,
        _FakeShopStorageActions(_thresholdDetails(800)),
      );
      expect(find.text('WARNING'), findsOneWidget);
      expect(find.text('80% used'), findsOneWidget);
      expect(find.textContaining('warning threshold: 80%'), findsOneWidget);

      await _pumpSection(
        tester,
        _FakeShopStorageActions(_thresholdDetails(900)),
      );
      expect(find.text('CRITICAL'), findsOneWidget);
      expect(find.text('90% used'), findsOneWidget);
      expect(find.textContaining('critical threshold: 90%'), findsOneWidget);

      await _pumpSection(
        tester,
        _FakeShopStorageActions(_thresholdDetails(1000)),
      );
      expect(find.text('FULL'), findsOneWidget);
      expect(find.text('100% used'), findsOneWidget);
      expect(
        find.textContaining(
          'Additional uploads are blocked until stored media is deleted or a '
          'platform admin increases the quota.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('shows overdue verification and latest failed check', (
    tester,
  ) async {
    final failedReport = ShopReconciliationReport(
      storageCheck: 'list_failed',
      warning: 'Could not list stored objects for the orphan check.',
      reconciledAt: DateTime.now().subtract(const Duration(hours: 1)),
      usedAfterBytes: _gib,
    );
    final details = _copyDetails(
      _cleanDetails(),
      lastReport: failedReport,
      clearLastVerifiedReport: true,
    );
    await _pumpSection(tester, _FakeShopStorageActions(details));

    expect(find.text('Never'), findsOneWidget);
    expect(_inKey('shop-storage-verification-pill', 'OVERDUE'), findsOneWidget);
    expect(find.textContaining('Verification is overdue'), findsOneWidget);
    expect(
      find.text(
        'Latest storage check failed: Could not list stored objects for the '
        'orphan check.',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('No successful R2 verification yet'),
      findsOneWidget,
    );
    // View Results stays available for the failed attempt even though no
    // successful verification was recorded.
    final viewButton = find.byKey(const ValueKey('shop-storage-view-results'));
    expect(tester.widget<OutlinedButton>(viewButton).onPressed, isNotNull);
  });

  testWidgets('shows discrepancies and saved reconciliation results', (
    tester,
  ) async {
    final at = DateTime.now().subtract(const Duration(hours: 2));
    final report = ShopReconciliationReport(
      storageCheck: 'ok',
      reconciledAt: at,
      checkedObjectCount: 5,
      totalActualBytes: 180,
      usedBeforeBytes: 200,
      usedAfterBytes: 160,
      reservedAfterBytes: 0,
      expiredSessions: 2,
      orphanObjectKeys: const ['shops/shop-a/orphan/original.webp'],
      orphanCount: 1,
      missingObjectKeys: const ['shops/shop-a/missing/thumb.webp'],
      missingCount: 1,
      sizeMismatchObjectKeys: const ['shops/shop-a/mismatch/original.webp'],
      sizeMismatchCount: 1,
      sizeMismatches: const [
        ShopStorageSizeMismatch(
          key: 'shops/shop-a/mismatch/original.webp',
          storedBytes: 999,
          recordedBytes: 120,
        ),
      ],
      cleanedObjectKeys: const [],
      failedCleanupObjectKeys: const ['shops/shop-a/failed/original.webp'],
      failedCleanupCount: 1,
    );
    final details = ShopStorageDetails(
      orgId: 'shop-a',
      quotaBytes: 5 * _gib,
      usedBytes: 160,
      reservedBytes: 0,
      categories: const ShopStorageCategoryBreakdown(
        portfolioBytes: 160,
        portfolioCount: 1,
        mediaItemCount: 1,
      ),
      pendingUploadCount: 0,
      lastReport: report,
      lastVerifiedReport: report,
      lastSuccessfulReconcileAt: at,
    );
    await _pumpSection(tester, _FakeShopStorageActions(details));

    expect(_inKey('shop-storage-missing-count', '1'), findsOneWidget);
    expect(_inKey('shop-storage-orphaned-count', '1'), findsOneWidget);
    expect(_inKey('shop-storage-mismatch-count', '1'), findsOneWidget);
    expect(
      find.textContaining('From the last successful R2 check'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('shop-storage-view-results')));
    await tester.pumpAndSettle();

    expect(find.text('RECONCILIATION RESULT'), findsOneWidget);
    expect(find.text('Ink & Steel'), findsWidgets);
    expect(find.text('Storage check: Storage listing OK'), findsOneWidget);
    expect(find.text('OBJECTS INSPECTED'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    expect(find.text('TOTAL ACTUAL BYTES'), findsOneWidget);
    expect(find.text('180 B'), findsOneWidget);
    expect(find.text('DATABASE-ACCOUNTED BYTES'), findsOneWidget);
    expect(find.text('160 B (was 200 B)'), findsOneWidget);
    expect(find.text('MISSING OBJECTS'), findsOneWidget);
    expect(find.text('ORPHANED OBJECTS'), findsOneWidget);
    expect(find.text('SIZE MISMATCHES'), findsWidgets);
    expect(find.text('EXPIRED UPLOAD SESSIONS CLEANED UP'), findsOneWidget);
    expect(find.text('CLEANUP FAILURES'), findsOneWidget);
    expect(find.text('shops/shop-a/orphan/original.webp'), findsOneWidget);
    expect(find.text('shops/shop-a/missing/thumb.webp'), findsOneWidget);
    expect(find.text('shops/shop-a/mismatch/original.webp'), findsOneWidget);
    expect(find.text('Stored 999 B · Recorded 120 B'), findsOneWidget);
    expect(find.text('shops/shop-a/failed/original.webp'), findsOneWidget);
    // Saved results are read-only; only a fresh reconcile flow can clean up.
    expect(
      find.byKey(const ValueKey('shop-storage-cleanup-orphans')),
      findsNothing,
    );
    await tester.tap(find.text('CLOSE'));
    await tester.pumpAndSettle();
    expect(find.text('RECONCILIATION RESULT'), findsNothing);
  });

  testWidgets(
    'reconcile shows results and orphan deletion requires confirmation',
    (tester) async {
      final actions = _FakeShopStorageActions(_cleanDetails())
        ..reconcileResult = (orgId, cleanup) {
          if (!cleanup) {
            return StorageReconcileResult(
              organizationId: orgId,
              storageCheck: 'ok',
              warning: null,
              expiredSessions: 2,
              quotaBytes: 5 * _gib,
              usedBeforeBytes: 99999,
              usedAfterBytes: _gib,
              reservedBeforeBytes: _gib,
              reservedAfterBytes: _gib,
              orphanObjectKeys: const ['shops/shop-a/orphan/original.webp'],
              missingObjectKeys: const ['shops/shop-a/missing/thumb.webp'],
              sizeMismatchObjectKeys: const [
                'shops/shop-a/mismatch/original.webp',
              ],
              sizeMismatches: const [
                ShopStorageSizeMismatch(
                  key: 'shops/shop-a/mismatch/original.webp',
                  storedBytes: 999,
                  recordedBytes: 120,
                ),
              ],
              cleanedObjectKeys: const [],
              failedCleanupObjectKeys: const [],
              checkedObjectCount: 7,
              totalActualBytes: 180,
              reconciledAt: DateTime.now(),
            );
          }
          return StorageReconcileResult(
            organizationId: orgId,
            storageCheck: 'ok',
            warning: null,
            expiredSessions: 0,
            quotaBytes: 5 * _gib,
            usedBeforeBytes: _gib,
            usedAfterBytes: _gib,
            reservedBeforeBytes: _gib,
            reservedAfterBytes: _gib,
            orphanObjectKeys: const [],
            missingObjectKeys: const ['shops/shop-a/missing/thumb.webp'],
            sizeMismatchObjectKeys: const [
              'shops/shop-a/mismatch/original.webp',
            ],
            sizeMismatches: const [
              ShopStorageSizeMismatch(
                key: 'shops/shop-a/mismatch/original.webp',
                storedBytes: 999,
                recordedBytes: 120,
              ),
            ],
            cleanedObjectKeys: const ['shops/shop-a/orphan/original.webp'],
            failedCleanupObjectKeys: const [
              'shops/shop-a/failed/original.webp',
            ],
            checkedObjectCount: 6,
            totalActualBytes: 150,
            reconciledAt: DateTime.now(),
          );
        };
      await _pumpSection(tester, actions);

      await tester.tap(find.byKey(const ValueKey('shop-storage-reconcile')));
      await tester.pumpAndSettle();

      expect(find.text('RECONCILIATION RESULT'), findsOneWidget);
      expect(find.text('OBJECTS INSPECTED'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      expect(find.text('TOTAL ACTUAL BYTES'), findsOneWidget);
      expect(find.text('180 B'), findsOneWidget);
      expect(find.text('DATABASE-ACCOUNTED BYTES'), findsOneWidget);
      expect(find.textContaining('1 GB (was'), findsOneWidget);
      expect(find.text('180 B'), findsOneWidget);
      expect(find.text('MISSING OBJECTS'), findsOneWidget);
      expect(find.text('ORPHANED OBJECTS'), findsOneWidget);
      expect(find.text('SIZE MISMATCHES'), findsWidgets);
      expect(find.text('EXPIRED UPLOAD SESSIONS CLEANED UP'), findsOneWidget);
      expect(find.text('CLEANUP FAILURES'), findsOneWidget);
      expect(find.text('2'), findsWidgets);
      expect(find.text('Stored 999 B · Recorded 120 B'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('shop-storage-cleanup-orphans')),
        findsOneWidget,
      );

      // Selecting cleanup opens a confirmation; cancelling deletes nothing.
      await tester.tap(
        find.byKey(const ValueKey('shop-storage-cleanup-orphans')),
      );
      await tester.pumpAndSettle();
      expect(find.text('DELETE ORPHANED OBJECTS?'), findsOneWidget);
      expect(
        find.textContaining(
          'Only objects that are not referenced by finalized media or active '
          'upload sessions',
        ),
        findsOneWidget,
      );
      expect(actions.reconcileCalls, [(orgId: 'shop-a', cleanup: false)]);
      await tester.tap(find.text('CANCEL'));
      await tester.pumpAndSettle();
      expect(actions.reconcileCalls, [(orgId: 'shop-a', cleanup: false)]);
      expect(find.text('DELETE ORPHANED OBJECTS?'), findsNothing);

      // Running reconcile again and confirming deletes orphans with cleanup=true
      // and shows cleaned objects plus cleanup failures.
      await tester.tap(find.byKey(const ValueKey('shop-storage-reconcile')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('shop-storage-cleanup-orphans')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('shop-storage-confirm-cleanup')),
      );
      await tester.pumpAndSettle();

      expect(actions.reconcileCalls, [
        (orgId: 'shop-a', cleanup: false),
        (orgId: 'shop-a', cleanup: false),
        (orgId: 'shop-a', cleanup: true),
      ]);
      expect(find.text('RECONCILIATION RESULT'), findsOneWidget);
      expect(find.text('CLEANED ORPHANED OBJECTS'), findsOneWidget);
      expect(find.text('CLEANED OBJECT KEYS'), findsOneWidget);
      expect(find.text('shops/shop-a/orphan/original.webp'), findsOneWidget);
      expect(find.text('FAILED CLEANUP KEYS'), findsOneWidget);
      expect(find.text('shops/shop-a/failed/original.webp'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('shop-storage-cleanup-orphans')),
        findsNothing,
      );
      expect(actions.fetchCount, greaterThanOrEqualTo(3));
      await tester.tap(find.text('CLOSE'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('shows a skipped reconciliation result without false success', (
    tester,
  ) async {
    final actions = _FakeShopStorageActions(_cleanDetails())
      ..reconcileResult = (orgId, cleanup) => StorageReconcileResult(
        organizationId: orgId,
        storageCheck: 'skipped',
        warning: 'Storage credentials are not configured on the server.',
        expiredSessions: 0,
        quotaBytes: 5 * _gib,
        usedBeforeBytes: 500,
        usedAfterBytes: 400,
        reservedBeforeBytes: 0,
        reservedAfterBytes: 0,
        orphanObjectKeys: const [],
        missingObjectKeys: const [],
        cleanedObjectKeys: const [],
        failedCleanupObjectKeys: const [],
        checkedObjectCount: 0,
        totalActualBytes: null,
        reconciledAt: DateTime.now(),
      );
    await _pumpSection(tester, actions);

    await tester.tap(find.byKey(const ValueKey('shop-storage-reconcile')));
    await tester.pumpAndSettle();

    expect(find.text('RECONCILIATION RESULT'), findsOneWidget);
    expect(
      find.text('Storage check: Skipped (storage provider not available)'),
      findsOneWidget,
    );
    expect(
      find.text('Storage credentials are not configured on the server.'),
      findsOneWidget,
    );
    expect(find.text('Not available'), findsOneWidget);
    expect(find.text('400 B (was 500 B)'), findsOneWidget);
    expect(
      find.textContaining('R2 objects were not fully verified'),
      findsOneWidget,
    );
    expect(
      find.text('No missing, orphaned or size-mismatched objects found.'),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('shop-storage-cleanup-orphans')),
      findsNothing,
    );
    await tester.tap(find.text('CLOSE'));
    await tester.pumpAndSettle();
  });

  testWidgets('shows reconcile failure and refreshes the displayed state', (
    tester,
  ) async {
    final actions = _FakeShopStorageActions(_cleanDetails())
      ..reconcileError = Exception('storage service unavailable');
    await _pumpSection(tester, actions);
    expect(actions.fetchCount, 1);

    await tester.tap(find.byKey(const ValueKey('shop-storage-reconcile')));
    await tester.pumpAndSettle();

    expect(
      find.text('Reconcile failed: storage service unavailable'),
      findsOneWidget,
    );
    expect(find.text('RECONCILIATION RESULT'), findsNothing);
    expect(actions.reconcileCalls, isEmpty);
    expect(actions.fetchCount, greaterThanOrEqualTo(2));
  });

  testWidgets('refresh reloads usage without calling reconcile', (
    tester,
  ) async {
    final actions = _FakeShopStorageActions(_cleanDetails());
    await _pumpSection(tester, actions);
    expect(find.text('1 GB / 5 GB'), findsOneWidget);
    expect(actions.fetchCount, 1);

    actions.details = _copyDetails(actions.details, quotaBytes: 10 * _gib);
    await tester.tap(find.byKey(const ValueKey('shop-storage-refresh')));
    await tester.pumpAndSettle();

    expect(actions.fetchCount, 2);
    expect(find.text('1 GB / 10 GB'), findsOneWidget);
    expect(actions.reconcileCalls, isEmpty);
    expect(actions.quotaCalls, isEmpty);
  });

  testWidgets('quota change validates, confirms, updates and refreshes', (
    tester,
  ) async {
    final actions = _FakeShopStorageActions(_cleanDetails());
    await _pumpSection(tester, actions);

    await tester.tap(find.byKey(const ValueKey('shop-storage-change-quota')));
    await tester.pumpAndSettle();
    expect(find.text('CHANGE STORAGE QUOTA'), findsOneWidget);
    final input = find.byKey(const ValueKey('shop-storage-quota-input'));
    expect(tester.widget<TextField>(input).controller!.text, '5');

    await tester.enterText(input, '0');
    await tester.tap(find.byKey(const ValueKey('shop-storage-quota-continue')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a positive number of GiB.'), findsOneWidget);
    expect(actions.quotaCalls, isEmpty);
    expect(find.text('CONFIRM QUOTA CHANGE?'), findsNothing);

    // Non-finite numeric input is rejected without crashing.
    for (final invalid in ['NaN', 'Infinity', '-Infinity']) {
      await tester.enterText(input, invalid);
      await tester.tap(
        find.byKey(const ValueKey('shop-storage-quota-continue')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Enter a positive number of GiB.'), findsOneWidget);
      expect(find.text('CONFIRM QUOTA CHANGE?'), findsNothing);
      expect(actions.quotaCalls, isEmpty);
    }

    await tester.enterText(input, '10');
    await tester.tap(find.byKey(const ValueKey('shop-storage-quota-continue')));
    await tester.pumpAndSettle();
    expect(find.text('CONFIRM QUOTA CHANGE?'), findsOneWidget);
    expect(find.text('10 GB'), findsOneWidget);
    expect(find.text('Accounted usage'.toUpperCase()), findsOneWidget);
    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();
    expect(actions.quotaCalls, isEmpty);
    expect(find.text('1 GB / 5 GB'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('shop-storage-change-quota')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('shop-storage-quota-input')),
      '10',
    );
    await tester.tap(find.byKey(const ValueKey('shop-storage-quota-continue')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shop-storage-confirm-quota')));
    await tester.pumpAndSettle();

    expect(actions.quotaCalls, [(orgId: 'shop-a', quotaBytes: 10 * _gib)]);
    expect(actions.fetchCount, greaterThanOrEqualTo(2));
    expect(find.text('Storage quota updated to 10 GB.'), findsOneWidget);
    expect(find.text('1 GB / 10 GB'), findsOneWidget);
  });

  testWidgets(
    'quota update errors are shown without refreshing to a fake value',
    (tester) async {
      final actions = _FakeShopStorageActions(_cleanDetails())
        ..quotaError = Exception('platform admin only');
      await _pumpSection(tester, actions);

      await tester.tap(find.byKey(const ValueKey('shop-storage-change-quota')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('shop-storage-quota-input')),
        '10',
      );
      await tester.tap(
        find.byKey(const ValueKey('shop-storage-quota-continue')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('shop-storage-confirm-quota')),
      );
      await tester.pumpAndSettle();

      expect(actions.quotaCalls, isEmpty);
      expect(
        find.text('Quota update failed: platform admin only'),
        findsOneWidget,
      );
      expect(find.text('1 GB / 5 GB'), findsOneWidget);
    },
  );

  testWidgets('supports loading, error, retry and empty states', (
    tester,
  ) async {
    final completer = Completer<ShopStorageDetails>();
    final loadingActions = _FakeShopStorageActions(_cleanDetails())
      ..fetchHandler = () => completer.future;
    await _pumpSection(tester, loadingActions, settle: false);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('1 GB / 5 GB'), findsNothing);
    completer.complete(_cleanDetails());
    await tester.pumpAndSettle();
    expect(find.text('1 GB / 5 GB'), findsOneWidget);

    final errorActions = _FakeShopStorageActions(_cleanDetails())
      ..fetchError = Exception('database unavailable');
    await _pumpSection(tester, errorActions);
    expect(
      find.text('Could not load R2 storage usage: database unavailable'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('shop-storage-retry')), findsOneWidget);
    errorActions.fetchError = null;
    await tester.tap(find.byKey(const ValueKey('shop-storage-retry')));
    await tester.pumpAndSettle();
    // Riverpod 3 may also auto-retry a failed provider before the manual RETRY.
    expect(errorActions.fetchCount, greaterThanOrEqualTo(2));
    expect(find.text('1 GB / 5 GB'), findsOneWidget);

    final emptyActions = _FakeShopStorageActions(
      const ShopStorageDetails(orgId: 'shop-a', hasUsageRecord: false),
    );
    await _pumpSection(tester, emptyActions);
    expect(
      find.text('No R2 storage record found for this shop yet.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('shop-storage-refresh')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('shop-storage-change-quota')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('shop-storage-reconcile')), findsNothing);
    expect(
      find.byKey(const ValueKey('shop-storage-view-results')),
      findsNothing,
    );
  });

  testWidgets('renders without overflow on a narrow Android layout', (
    tester,
  ) async {
    final actions = _FakeShopStorageActions(_cleanDetails());
    await _pumpSection(tester, actions, size: const Size(360, 800));
    expect(tester.takeException(), isNull);
    expect(find.text('R2 STORAGE USAGE'), findsOneWidget);
    expect(find.text('1 GB / 5 GB'), findsOneWidget);
    for (final key in const [
      'shop-storage-refresh',
      'shop-storage-reconcile',
      'shop-storage-view-results',
      'shop-storage-change-quota',
    ]) {
      final finder = find.byKey(ValueKey(key));
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      expect(finder, findsOneWidget);
      expect(tester.getSize(finder).height, greaterThan(0));
      expect(tester.takeException(), isNull);
    }
  });
}
