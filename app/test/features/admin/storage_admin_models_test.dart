import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/storage_admin_providers.dart';

void main() {
  group('StorageActivityEntry summaries match the real audit payloads', () {
    test('usage_reconciled reads the SQL keys used_before / used_after', () {
      final entry = StorageActivityEntry(
        id: 'audit-sql',
        orgId: 'shop-a',
        actorRole: 'system',
        action: 'usage_reconciled',
        mediaId: null,
        objectKey: null,
        details: const {
          'used_before': 900,
          'used_after': 850,
          'reserved_before': 100,
          'reserved_after': 0,
        },
        createdAt: DateTime(2026, 12, 24, 17),
      );
      expect(entry.summary, 'Usage reconciled (900 B to 850 B)');
      expect(entry.actionLabel, 'USAGE RECONCILED');
    });

    test('usage_reconciled also reads the Edge Function *_bytes keys', () {
      final entry = StorageActivityEntry(
        id: 'audit-edge',
        orgId: 'shop-a',
        actorRole: 'platform_admin',
        action: 'usage_reconciled',
        mediaId: null,
        objectKey: null,
        details: const {'used_before_bytes': 1200, 'used_after_bytes': 1000},
        createdAt: DateTime(2026, 12, 24, 17),
      );
      expect(entry.summary, 'Usage reconciled (1.2 KB to 1000 B)');
    });

    test(
      'reconcile_completed counts orphan_count, missing_count and cleaned_keys',
      () {
        final entry = StorageActivityEntry(
          id: 'audit-reconcile',
          orgId: 'shop-a',
          actorRole: 'platform_admin',
          action: 'reconcile_completed',
          mediaId: null,
          objectKey: null,
          details: const {
            'storage_check': 'ok',
            'expired_sessions': 2,
            'checked_objects': 7,
            'orphan_count': 1,
            'missing_count': 0,
            'cleaned_keys': ['shops/shop-a/x/original.webp'],
            'reconciled_at': '2026-12-24T17:00:00.000Z',
          },
          createdAt: DateTime(2026, 12, 24, 17),
        );
        expect(entry.summary, 'Reconcile: 1 orphaned, 0 missing, 1 cleaned');
      },
    );

    test('reconcile_completed prefers exact counts over truncated key lists', () {
      final entry = StorageActivityEntry(
        id: 'audit-reconcile-large',
        orgId: 'shop-a',
        actorRole: 'platform_admin',
        action: 'reconcile_completed',
        mediaId: null,
        objectKey: null,
        details: const {
          'storage_check': 'ok',
          'orphan_count': 150,
          'missing_count': 2,
          'size_mismatch_count': 3,
          'orphan_keys': ['only-one-listed'],
          'cleaned_count': 149,
          'cleaned_keys': ['only-one-listed'],
        },
        createdAt: DateTime(2026, 12, 24, 17),
      );
      expect(entry.summary, 'Reconcile: 150 orphaned, 2 missing, 149 cleaned');
    });

    test('upload_finalized and quota changes use the server-side keys', () {
      final finalized = StorageActivityEntry(
        id: 'audit-finalized',
        orgId: 'shop-a',
        actorRole: 'user',
        action: 'upload_finalized',
        mediaId: 'm1',
        objectKey: 'shops/shop-a/portfolio/m1/original.webp',
        details: const {
          'file_size_bytes': 1000,
          'thumbnail_size_bytes': 200,
          'total_size_bytes': 1200,
          'media_category': 'portfolio',
        },
        createdAt: DateTime(2026, 12, 24, 16),
      );
      expect(finalized.summary, 'Upload saved (1.2 KB)');

      final quota = StorageActivityEntry(
        id: 'audit-quota',
        orgId: 'shop-a',
        actorRole: 'platform_admin',
        action: 'quota_updated',
        mediaId: null,
        objectKey: null,
        details: const {
          'old_quota_bytes': 5368709120,
          'new_quota_bytes': 10737418240,
          'used_bytes': 100,
          'reserved_bytes': 0,
        },
        createdAt: DateTime(2026, 12, 24, 16),
      );
      expect(quota.summary, 'Quota changed from 5 GB to 10 GB');
    });
  });

  group('StorageReconcileResult.fromJson', () {
    test('parses the admin-reconcile Edge Function response shape', () {
      final result = StorageReconcileResult.fromJson({
        'status': 'ok',
        'organizationId': 'shop-a',
        'storageCheck': 'ok',
        'expiredSessions': 2,
        'usage': {
          'quotaBytes': 10000,
          'usedBeforeBytes': 99999,
          'usedAfterBytes': 160,
          'reservedBeforeBytes': 50,
          'reservedAfterBytes': 0,
          'reconciledAt': '2026-12-24T17:00:00.000Z',
        },
        'orphanObjectKeys': ['shops/shop-a/portfolio/orphan/original.webp'],
        'missingObjectKeys': ['shops/shop-a/portfolio/m1/thumbnail.webp'],
        'sizeMismatchObjectKeys': ['shops/shop-a/portfolio/m1/original.webp'],
        'sizeMismatches': [
          {
            'key': 'shops/shop-a/portfolio/m1/original.webp',
            'storedBytes': 999,
            'recordedBytes': 120,
          },
        ],
        'cleanedObjectKeys': [],
        'failedCleanupObjectKeys': [],
        'checkedObjectCount': 5,
        'totalActualBytes': 180,
      });

      expect(result.organizationId, 'shop-a');
      expect(result.storageCheck, 'ok');
      expect(result.warning, isNull);
      expect(result.expiredSessions, 2);
      expect(result.quotaBytes, 10000);
      expect(result.usedBeforeBytes, 99999);
      expect(result.usedAfterBytes, 160);
      expect(result.reservedBeforeBytes, 50);
      expect(result.reservedAfterBytes, 0);
      expect(result.orphanObjectKeys, [
        'shops/shop-a/portfolio/orphan/original.webp',
      ]);
      expect(result.missingObjectKeys, [
        'shops/shop-a/portfolio/m1/thumbnail.webp',
      ]);
      expect(result.sizeMismatchObjectKeys, [
        'shops/shop-a/portfolio/m1/original.webp',
      ]);
      expect(result.sizeMismatches, hasLength(1));
      expect(
        result.sizeMismatches.first.key,
        'shops/shop-a/portfolio/m1/original.webp',
      );
      expect(result.sizeMismatches.first.storedBytes, 999);
      expect(result.sizeMismatches.first.recordedBytes, 120);
      expect(result.checkedObjectCount, 5);
      expect(result.totalActualBytes, 180);
      expect(result.reconciledAt, isNotNull);

      final report = result.toReport();
      expect(report.isOk, isTrue);
      expect(report.checkedObjectCount, 5);
      expect(report.totalActualBytes, 180);
      expect(report.usedBeforeBytes, 99999);
      expect(report.usedAfterBytes, 160);
      expect(report.reservedBeforeBytes, 50);
      expect(report.reservedAfterBytes, 0);
      expect(report.orphanTotal, 1);
      expect(report.missingTotal, 1);
      expect(report.sizeMismatchTotal, 1);
      expect(report.sizeMismatches.single.recordedBytes, 120);
      expect(report.hasDiscrepancies, isTrue);
    });

    test('parses a skipped check with warning and empty object lists', () {
      final result = StorageReconcileResult.fromJson({
        'status': 'ok',
        'organizationId': 'shop-b',
        'storageCheck': 'skipped',
        'warning': 'Storage credentials are not configured on the server.',
        'expiredSessions': 0,
        'usage': {
          'quotaBytes': 1000,
          'usedBeforeBytes': 50,
          'usedAfterBytes': 0,
          'reservedBeforeBytes': 0,
          'reservedAfterBytes': 0,
          'reconciledAt': '2026-12-24T17:05:00.000Z',
        },
        'orphanObjectKeys': [],
        'missingObjectKeys': [],
        'cleanedObjectKeys': [],
        'checkedObjectCount': 0,
      });

      expect(result.storageCheck, 'skipped');
      expect(result.warning, contains('credentials'));
      expect(result.orphanObjectKeys, isEmpty);
      expect(result.missingObjectKeys, isEmpty);
      expect(result.checkedObjectCount, 0);
      expect(result.totalActualBytes, isNull);
      final report = result.toReport();
      expect(report.isSkipped, isTrue);
      expect(report.totalActualBytes, isNull);
      expect(report.hasDiscrepancies, isFalse);
    });
  });
}
