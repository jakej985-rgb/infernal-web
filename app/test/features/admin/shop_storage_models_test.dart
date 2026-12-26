import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/shop_storage_models.dart';
import 'package:infernal_ink_steel/features/media/domain/media_models.dart';

Map<String, dynamic> _usageRow({
  int quota = 5000,
  int used = 0,
  int reserved = 0,
  bool uploadsDisabled = false,
}) {
  return {
    'organization_id': 'shop-a',
    'storage_quota_bytes': quota,
    'storage_used_bytes': used,
    'storage_reserved_bytes': reserved,
    'uploads_disabled': uploadsDisabled,
    'last_reconciled_at': null,
  };
}

Map<String, dynamic> _mediaRow(
  String category,
  int fileSize, {
  int thumbnailSize = 0,
  String? thumbnailKey,
}) {
  return {
    'media_category': category,
    'file_size_bytes': fileSize,
    'thumbnail_size_bytes': thumbnailSize,
    'thumbnail_object_key': thumbnailKey,
  };
}

Map<String, dynamic> _auditRow({
  required String check,
  required DateTime at,
  Map<String, dynamic>? details,
}) {
  return {
    'action': 'reconcile_completed',
    'details': {
      'storage_check': check,
      'reconciled_at': at.toIso8601String(),
      ...?details,
    },
    'created_at': at.toIso8601String(),
  };
}

ShopStorageDetails _rowDetails({
  Map<String, dynamic>? usage,
  List<Map<String, dynamic>> media = const [],
  List<Map<String, dynamic>> sessions = const [],
  List<Map<String, dynamic>> audits = const [],
  DateTime? now,
}) {
  return ShopStorageDetails.fromRows(
    orgId: 'shop-a',
    usageRow: usage ?? _usageRow(),
    mediaRows: media,
    pendingSessionRows: sessions,
    auditRows: audits,
    now: now,
  );
}

void main() {
  group('ShopStorageDetails quota, percentage and warning thresholds', () {
    test('calculates percentage, remaining and normal state', () {
      const details = ShopStorageDetails(
        orgId: 'shop-a',
        quotaBytes: 1000,
        usedBytes: 500,
        reservedBytes: 100,
      );
      expect(details.hasUsageRecord, isTrue);
      expect(details.percentageUsed, 50);
      expect(details.percentageLabel, '50%');
      expect(details.remainingBytes, 400);
      expect(details.warningLevel, StorageWarningLevel.ok);
      expect(details.warningStatusLabel, 'Normal');
    });

    test('matches the 80 / 90 / 100 percent thresholds', () {
      ShopStorageDetails at(int used, {int quota = 1000}) =>
          ShopStorageDetails(orgId: 'shop-a', quotaBytes: quota, usedBytes: used);

      expect(at(799).warningLevel, StorageWarningLevel.ok);
      expect(at(799).warningStatusLabel, 'Normal');
      expect(at(800).warningLevel, StorageWarningLevel.warning);
      expect(at(800).warningStatusLabel, 'Warning');
      expect(at(899).warningLevel, StorageWarningLevel.warning);
      expect(at(900).warningLevel, StorageWarningLevel.critical);
      expect(at(900).warningStatusLabel, 'Critical');
      expect(at(999).warningLevel, StorageWarningLevel.critical);
      expect(at(1000).warningLevel, StorageWarningLevel.full);
      expect(at(1000).warningStatusLabel, 'Full');
      expect(at(1200).warningLevel, StorageWarningLevel.full);
      expect(at(1200).percentageUsed, 100);
      expect(at(0, quota: 0).warningLevel, StorageWarningLevel.full);
    });

    test('reservations reduce remaining capacity but not used percentage', () {
      const details = ShopStorageDetails(
        orgId: 'shop-a',
        quotaBytes: 1000,
        usedBytes: 700,
        reservedBytes: 250,
      );
      expect(details.percentageUsed, 70);
      expect(details.percentageLabel, '70%');
      expect(details.remainingBytes, 50);
      expect(details.warningLevel, StorageWarningLevel.ok);

      const overReserved = ShopStorageDetails(
        orgId: 'shop-a',
        quotaBytes: 1000,
        usedBytes: 700,
        reservedBytes: 400,
      );
      expect(overReserved.remainingBytes, 0);
    });
  });

  group('ShopStorageDetails category accounting', () {
    test('aggregates existing media categories plus other media and thumbnails', () {
      final details = _rowDetails(
        usage: _usageRow(quota: 2000, used: 1060),
        media: [
          _mediaRow('portfolio', 600, thumbnailSize: 50, thumbnailKey: 't1'),
          _mediaRow('artist_portfolio', 200, thumbnailSize: 20, thumbnailKey: 't2'),
          _mediaRow('client_photo', 100),
          _mediaRow('appointment_image', 50, thumbnailSize: 10, thumbnailKey: 't3'),
          _mediaRow('legacy_scan', 30),
        ],
      );

      final c = details.categories;
      expect(c.portfolioBytes, 600);
      expect(c.artistPortfolioBytes, 200);
      expect(c.clientPhotoBytes, 100);
      expect(c.appointmentImageBytes, 50);
      expect(c.otherBytes, 30);
      expect(c.thumbnailBytes, 80);
      expect(c.originalBytes, 980);
      expect(c.totalBytes, 1060);
      expect(c.mediaItemCount, 5);
      expect(c.thumbnailCount, 3);
      expect(c.storedObjectCount, 8);
      expect(details.mediaItemCount, 5);
      expect(details.thumbnailCount, 3);
      expect(details.storedObjectCount, 8);
      expect(details.breakdownMatchesUsage, isTrue);
      expect(details.breakdownDifferenceBytes, 0);

      final rows = c.rows;
      expect(rows.map((row) => row.label).toList(), [
        'Portfolio images',
        'Artist images',
        'Client photos',
        'Appointment photos',
        'Private documents',
        'Client ID scans',
        'Other media',
        'Thumbnails',
      ]);
      expect(rows.map((row) => row.bytes).toList(), [
        600,
        200,
        100,
        50,
        0,
        0,
        30,
        80,
      ]);
      // The rows add up to the existing total_size_bytes accounting without
      // counting thumbnails twice.
      expect(rows.fold<int>(0, (sum, row) => sum + row.bytes), 1060);
      expect(rows[0].countLabel, '1 item');
      expect(rows[6].label, 'Other media');
      expect(rows[7].countLabel, '3 thumbnails');
      expect(rows[7].isThumbnail, isTrue);
    });

    test(
      'aggregates RPC rows give the same totals without double counting',
      () {
        final details = ShopStorageDetails.fromAggregates(
          orgId: 'shop-a',
          usageRow: _usageRow(quota: 2000, used: 1060),
          categoryRows: const [
            {
              'organization_id': 'shop-a',
              'media_category': 'portfolio',
              'media_item_count': 1,
              'original_bytes': 600,
              'thumbnail_bytes': 50,
              'thumbnail_object_count': 1,
            },
            {
              'organization_id': 'shop-a',
              'media_category': 'artist_portfolio',
              'media_item_count': 1,
              'original_bytes': 200,
              'thumbnail_bytes': 20,
              'thumbnail_object_count': 1,
            },
            {
              'organization_id': 'shop-a',
              'media_category': 'client_photo',
              'media_item_count': 1,
              'original_bytes': 100,
              'thumbnail_bytes': 0,
              'thumbnail_object_count': 0,
            },
            {
              'organization_id': 'shop-a',
              'media_category': 'appointment_image',
              'media_item_count': 1,
              'original_bytes': 50,
              'thumbnail_bytes': 10,
              'thumbnail_object_count': 1,
            },
            {
              'organization_id': 'shop-a',
              'media_category': 'legacy_scan',
              'media_item_count': 1,
              'original_bytes': 30,
              'thumbnail_bytes': 0,
              'thumbnail_object_count': 0,
            },
          ],
          pendingSessionRows: const [],
          auditRows: const [],
        );

        final c = details.categories;
        expect(c.portfolioBytes, 600);
        expect(c.artistPortfolioBytes, 200);
        expect(c.clientPhotoBytes, 100);
        expect(c.appointmentImageBytes, 50);
        expect(c.otherBytes, 30);
        expect(c.thumbnailBytes, 80);
        expect(c.totalBytes, 1060);
        expect(c.mediaItemCount, 5);
        expect(c.thumbnailCount, 3);
        expect(c.storedObjectCount, 8);
        expect(details.breakdownMatchesUsage, isTrue);
        expect(
          c.rows.map((row) => row.bytes).toList(),
          [600, 200, 100, 50, 0, 0, 30, 80],
        );
      },
    );

    test('counts a thumbnail object when only its key or bytes are present', () {
      final details = _rowDetails(
        usage: _usageRow(quota: 2000, used: 130),
        media: [
          _mediaRow('portfolio', 100, thumbnailKey: 'key-only'),
          _mediaRow('portfolio', 20, thumbnailSize: 10),
        ],
      );
      expect(details.categories.portfolioBytes, 120);
      expect(details.categories.thumbnailBytes, 10);
      expect(details.categories.thumbnailCount, 2);
      expect(details.categories.storedObjectCount, 4);
      expect(details.categories.totalBytes, 130);
    });

    test('reports a breakdown mismatch against the usage counter', () {
      final details = _rowDetails(
        usage: _usageRow(quota: 2000, used: 2000),
        media: [_mediaRow('portfolio', 1060)],
      );
      expect(details.breakdownMatchesUsage, isFalse);
      expect(details.breakdownDifferenceBytes, 940);
    });

    test('returns the empty state when no usage row exists', () {
      final details = ShopStorageDetails.fromRows(
        orgId: 'shop-a',
        usageRow: null,
        mediaRows: const [],
        pendingSessionRows: const [],
        auditRows: const [],
      );
      expect(details.hasUsageRecord, isFalse);
      expect(details.categories.rows, hasLength(8));
      expect(details.categories.totalBytes, 0);
    });
  });

  group('ShopStorageDetails pending upload reservations', () {
    test('counts only unexpired pending and uploaded sessions', () {
      final now = DateTime.utc(2026, 12, 24, 12);
      final details = _rowDetails(
        usage: _usageRow(quota: 5000, used: 1000, reserved: 500),
        sessions: [
          {
            'status': 'pending',
            'expires_at': now.add(const Duration(minutes: 10)).toIso8601String(),
          },
          {
            'status': 'uploaded',
            'expires_at': now.add(const Duration(minutes: 5)).toIso8601String(),
          },
          {
            'status': 'pending',
            'expires_at': now.subtract(const Duration(minutes: 1)).toIso8601String(),
          },
          {
            'status': 'completed',
            'expires_at': now.add(const Duration(minutes: 10)).toIso8601String(),
          },
        ],
        now: now,
      );
      expect(details.pendingUploadCount, 2);
      expect(details.reservedBytes, 500);
      expect(details.usedBytes, 1000);
    });
  });

  group('ShopStorageDetails reconciliation verification and discrepancies', () {
    final now = DateTime.utc(2026, 12, 24, 18);
    final verifiedAt = DateTime.utc(2026, 12, 22, 10);
    final failedAt = DateTime.utc(2026, 12, 24, 17);

    test('separates latest attempt from the last successful R2 verification', () {
      final details = _rowDetails(
        usage: _usageRow(quota: 5000, used: 500),
        audits: [
          _auditRow(
            check: 'list_failed',
            at: failedAt,
            details: {
              'reason': 'Could not list stored objects for the orphan check.',
              'expired_sessions': 1,
              'used_after_bytes': 500,
              'reserved_after_bytes': 0,
            },
          ),
          _auditRow(
            check: 'ok',
            at: verifiedAt,
            details: {
              'checked_objects': 7,
              'total_actual_bytes': 1234,
              'used_before_bytes': 600,
              'used_after_bytes': 500,
              'reserved_after_bytes': 0,
              'expired_sessions': 2,
              'orphan_count': 2,
              'orphan_keys': ['shops/shop-a/orphan-1'],
              'missing_count': 1,
              'missing_keys': ['shops/shop-a/missing-1'],
              'size_mismatch_count': 2,
              'size_mismatch_keys': ['shops/shop-a/mismatch-1', 'shops/shop-a/mismatch-2'],
              'size_mismatch_details': [
                {
                  'key': 'shops/shop-a/mismatch-1',
                  'storedBytes': 999,
                  'recordedBytes': 120,
                },
                {
                  'key': 'shops/shop-a/mismatch-2',
                  'storedBytes': 40,
                  'recordedBytes': 60,
                },
              ],
              'cleaned_count': 1,
              'cleaned_keys': ['shops/shop-a/cleaned-1'],
              'failed_cleanup_count': 1,
              'failed_cleanup_keys': ['shops/shop-a/failed-1'],
            },
          ),
        ],
        now: now,
      );

      expect(details.lastReport, isNotNull);
      expect(details.lastReport!.storageCheck, 'list_failed');
      expect(details.lastReport!.isOk, isFalse);
      expect(details.lastReport!.isFailed, isTrue);
      expect(details.lastReport!.warning, contains('Could not list'));
      expect(details.latestAttemptIssue, isTrue);

      final verified = details.lastVerifiedReport!;
      expect(verified.isOk, isTrue);
      expect(verified.reconciledAt!.toUtc(), verifiedAt);
      expect(verified.checkedObjectCount, 7);
      expect(verified.totalActualBytes, 1234);
      expect(verified.usedBeforeBytes, 600);
      expect(verified.usedAfterBytes, 500);
      expect(verified.reservedAfterBytes, 0);
      expect(verified.expiredSessions, 2);
      expect(verified.orphanTotal, 2);
      expect(verified.orphanObjectKeys, hasLength(1));
      expect(verified.missingTotal, 1);
      expect(verified.missingObjectKeys, ['shops/shop-a/missing-1']);
      expect(verified.sizeMismatchTotal, 2);
      expect(verified.sizeMismatchObjectKeys, hasLength(2));
      expect(verified.sizeMismatches, hasLength(2));
      expect(verified.sizeMismatches.first.storedBytes, 999);
      expect(verified.sizeMismatches.first.recordedBytes, 120);
      expect(verified.cleanedTotal, 1);
      expect(verified.failedCleanupTotal, 1);
      expect(verified.hasDiscrepancies, isTrue);

      expect(details.lastSuccessfulReconcileAt!.toUtc(), verifiedAt);
      expect(details.verificationStatus(now), ShopVerificationStatus.current);
      expect(
        details.verificationStatus(now.add(const Duration(days: 2))),
        ShopVerificationStatus.current,
      );
      expect(
        details.verificationStatus(verifiedAt.add(const Duration(days: 7))),
        ShopVerificationStatus.current,
      );
      expect(
        details.verificationStatus(
          verifiedAt.add(const Duration(days: 7, milliseconds: 1)),
        ),
        ShopVerificationStatus.overdue,
      );
    });

    test('shows overdue when no successful R2 check exists', () {
      final details = _rowDetails(
        usage: _usageRow(quota: 5000, used: 0),
        audits: [
          _auditRow(check: 'skipped', at: failedAt, details: {
            'reason': 'provider_unavailable',
          }),
        ],
      );
      expect(details.lastReport!.isSkipped, isTrue);
      expect(details.lastReport!.isOk, isFalse);
      expect(details.lastReport!.warning, 'provider_unavailable');
      expect(details.lastVerifiedReport, isNull);
      expect(details.lastSuccessfulReconcileAt, isNull);
      expect(details.verificationStatus(now), ShopVerificationStatus.overdue);
      expect(details.latestAttemptIssue, isTrue);
    });

    test('no reports means overdue and no successful verification', () {
      final details = _rowDetails(usage: _usageRow(quota: 5000, used: 0));
      expect(details.lastReport, isNull);
      expect(details.lastVerifiedReport, isNull);
      expect(details.latestAttemptIssue, isFalse);
      expect(details.verificationStatus(now), ShopVerificationStatus.overdue);
    });

    test('parses audit details without new fields for older log entries', () {
      final report = ShopReconciliationReport.fromAuditDetails(
        {
          'storage_check': 'ok',
          'orphan_keys': ['shops/shop-a/orphan'],
          'missing_keys': ['shops/shop-a/missing'],
        },
        createdAt: verifiedAt,
      );
      expect(report.isOk, isTrue);
      expect(report.reconciledAt!.toUtc(), verifiedAt);
      expect(report.orphanTotal, 1);
      expect(report.missingTotal, 1);
      expect(report.sizeMismatchTotal, 0);
      expect(report.totalActualBytes, isNull);
      expect(report.usedAfterBytes, isNull);
      expect(report.hasDiscrepancies, isTrue);
    });

    test('reports no discrepancies for a clean successful check', () {
      final report = ShopReconciliationReport.fromAuditDetails({
        'storage_check': 'ok',
        'orphan_count': 0,
        'missing_count': 0,
        'size_mismatch_count': 0,
      });
      expect(report.hasDiscrepancies, isFalse);
    });
  });
}
