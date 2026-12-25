import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../shared/util/byte_size_format.dart';
import '../../media/domain/media_models.dart'
    show StorageProviderType, StorageWarningLevel, computeStorageWarningLevel;
import 'shop_storage_models.dart';

/// One shop's media storage state for the platform admin Storage page.
class ShopStorageSummary {
  final String orgId;
  final String shopName;
  final int quotaBytes;
  final int usedBytes;
  final int reservedBytes;
  final int objectCount;
  final int failedUploadCount;
  final bool uploadsDisabled;
  final DateTime? lastReconciledAt;
  final StorageProviderType providerType;
  final bool providerActive;
  final int lastOrphanCount;
  final int lastMissingCount;
  final int lastCleanedCount;
  final DateTime? lastReconcileAt;

  const ShopStorageSummary({
    required this.orgId,
    required this.shopName,
    required this.quotaBytes,
    required this.usedBytes,
    required this.reservedBytes,
    required this.objectCount,
    required this.failedUploadCount,
    required this.uploadsDisabled,
    required this.lastReconciledAt,
    required this.providerType,
    required this.providerActive,
    this.lastOrphanCount = 0,
    this.lastMissingCount = 0,
    this.lastCleanedCount = 0,
    this.lastReconcileAt,
  });

  int get remainingBytes {
    final remaining = quotaBytes - usedBytes - reservedBytes;
    return remaining < 0 ? 0 : remaining;
  }

  double get percentageUsed {
    if (quotaBytes <= 0) return 100;
    final value = (usedBytes / quotaBytes) * 100;
    return value.clamp(0, 100).toDouble();
  }

  String get percentageLabel {
    final rounded = percentageUsed.toStringAsFixed(1);
    final text = rounded.endsWith('.0')
        ? rounded.substring(0, rounded.length - 2)
        : rounded;
    return '$text%';
  }

  StorageWarningLevel get warningLevel =>
      computeStorageWarningLevel(usedBytes, quotaBytes);
}

class FailedUploadSummary {
  final String id;
  final String orgId;
  final String? userId;
  final String mediaCategory;
  final String objectKey;
  final String originalFilename;
  final String status;
  final String? failureReason;
  final int expectedSizeBytes;
  final int? actualSizeBytes;
  final DateTime? createdAt;

  const FailedUploadSummary({
    required this.id,
    required this.orgId,
    required this.userId,
    required this.mediaCategory,
    required this.objectKey,
    required this.originalFilename,
    required this.status,
    required this.failureReason,
    required this.expectedSizeBytes,
    required this.actualSizeBytes,
    required this.createdAt,
  });

  String get statusLabel => switch (status) {
    'failed' => 'FAILED',
    'expired' => 'EXPIRED',
    'cancelled' => 'CANCELLED',
    _ => status.toUpperCase(),
  };
}

class StorageActivityEntry {
  final String id;
  final String orgId;
  final String? actorRole;
  final String action;
  final String? mediaId;
  final String? objectKey;
  final Map<String, dynamic> details;
  final DateTime? createdAt;

  const StorageActivityEntry({
    required this.id,
    required this.orgId,
    required this.actorRole,
    required this.action,
    required this.mediaId,
    required this.objectKey,
    required this.details,
    required this.createdAt,
  });

  String get summary {
    final d = details;
    String bytes(String key) {
      final value = _intOrNull(d[key]) ?? 0;
      return formatByteSize(value);
    }

    String count(String key) {
      final numeric = _intOrNull(d[key]);
      if (numeric != null) return '$numeric';
      final value = d[key];
      if (value is List) return '${value.length}';
      return '0';
    }

    switch (action) {
      case 'upload_reserved':
        return 'Upload started (${_categoryLabel(d['media_category'])}, ${bytes('expected_size_bytes')})';
      case 'upload_finalized':
        final size =
            _intOrNull(d['total_size_bytes']) ??
            _intOrNull(d['actual_size_bytes']) ??
            _intOrNull(d['file_size_bytes']) ??
            0;
        return 'Upload saved (${formatByteSize(size)})';
      case 'upload_failed':
        return 'Upload failed (${_categoryLabel(d['media_category'])})';
      case 'upload_cancelled':
        return 'Upload cancelled (${bytes('released_bytes')} released)';
      case 'upload_expired':
        return 'Upload session expired (${bytes('released_bytes')} released)';
      case 'upload_rejected_quota':
        return 'Upload rejected: storage quota reached';
      case 'media_deleted':
        return 'Photo deleted (${bytes('released_bytes')} released)';
      case 'media_replaced':
        return 'Photo replaced (${bytes('released_bytes')} released)';
      case 'usage_reconciled':
        // SQL logs used_before/used_after; the Edge Function logs *_bytes.
        final before =
            _intOrNull(d['used_before_bytes']) ??
            _intOrNull(d['used_before']) ??
            0;
        final after =
            _intOrNull(d['used_after_bytes']) ??
            _intOrNull(d['used_after']) ??
            0;
        return 'Usage reconciled (${formatByteSize(before)} to ${formatByteSize(after)})';
      case 'quota_updated':
        return 'Quota changed from ${bytes('old_quota_bytes')} to ${bytes('new_quota_bytes')}';
      case 'uploads_toggled':
        return d['new_uploads_disabled'] == true
            ? 'Uploads disabled for this shop'
            : 'Uploads enabled for this shop';
      case 'platform_settings_updated':
        return 'Platform shop/storage defaults updated';
      case 'reconcile_completed':
        // Prefer exact counts because audit key lists are truncated to 100.
        final cleaned =
            _intOrNull(d['cleaned_count']) ??
            (d['cleaned_keys'] is List
                ? (d['cleaned_keys'] as List).length
                : 0);
        return 'Reconcile: ${count('orphan_count')} orphaned, ${count('missing_count')} missing, $cleaned cleaned';
      case 'storage_cleanup_failed':
      case 'replacement_cleanup_failed':
      case 'delete_storage_failed':
        return 'Storage cleanup failed (will need a reconcile)';
      default:
        return action.replaceAll('_', ' ');
    }
  }

  String get actionLabel => switch (action) {
    'upload_reserved' => 'UPLOAD STARTED',
    'upload_finalized' => 'UPLOAD SAVED',
    'upload_failed' => 'UPLOAD FAILED',
    'upload_cancelled' => 'UPLOAD CANCELLED',
    'upload_expired' => 'UPLOAD EXPIRED',
    'upload_rejected_quota' => 'QUOTA REJECTED',
    'media_deleted' => 'PHOTO DELETED',
    'media_replaced' => 'PHOTO REPLACED',
    'usage_reconciled' => 'USAGE RECONCILED',
    'quota_updated' => 'QUOTA UPDATED',
    'uploads_toggled' => 'UPLOADS TOGGLED',
    'platform_settings_updated' => 'PLATFORM SETTINGS',
    'reconcile_completed' => 'RECONCILE',
    'storage_cleanup_failed' => 'CLEANUP FAILED',
    'replacement_cleanup_failed' => 'CLEANUP FAILED',
    'delete_storage_failed' => 'DELETE FAILED',
    _ => action.replaceAll('_', ' ').toUpperCase(),
  };
}

class StorageAdminSnapshot {
  final int maxActiveShops;
  final int initialStorageQuotaBytes;
  final List<ShopStorageSummary> shops;
  final List<FailedUploadSummary> failedUploads;
  final List<StorageActivityEntry> activity;

  const StorageAdminSnapshot({
    required this.maxActiveShops,
    required this.initialStorageQuotaBytes,
    required this.shops,
    required this.failedUploads,
    required this.activity,
  });

  int get activeShopCount => shops.length;
  int get totalUsedBytes =>
      shops.fold<int>(0, (sum, shop) => sum + shop.usedBytes);
  int get totalReservedBytes =>
      shops.fold<int>(0, (sum, shop) => sum + shop.reservedBytes);
  int get totalQuotaBytes =>
      shops.fold<int>(0, (sum, shop) => sum + shop.quotaBytes);
  int get totalObjectCount =>
      shops.fold<int>(0, (sum, shop) => sum + shop.objectCount);

  double get percentageUsed {
    if (totalQuotaBytes <= 0) return 100;
    return ((totalUsedBytes / totalQuotaBytes) * 100).clamp(0, 100).toDouble();
  }

  String get percentageLabel {
    final rounded = percentageUsed.toStringAsFixed(1);
    final text = rounded.endsWith('.0')
        ? rounded.substring(0, rounded.length - 2)
        : rounded;
    return '$text%';
  }

  List<ShopStorageSummary> get shopsWithWarnings => shops
      .where((shop) => shop.warningLevel != StorageWarningLevel.ok)
      .toList();

  String shopNameFor(String orgId) {
    for (final shop in shops) {
      if (shop.orgId == orgId) return shop.shopName;
    }
    return orgId;
  }
}

class StorageReconcileResult {
  final String organizationId;
  final String storageCheck;
  final String? warning;
  final int expiredSessions;
  final int quotaBytes;
  final int usedBeforeBytes;
  final int usedAfterBytes;
  final int reservedBeforeBytes;
  final int reservedAfterBytes;
  final List<String> orphanObjectKeys;
  final List<String> missingObjectKeys;
  final List<String> sizeMismatchObjectKeys;
  final List<ShopStorageSizeMismatch> sizeMismatches;
  final List<String> cleanedObjectKeys;
  final List<String> failedCleanupObjectKeys;
  final int checkedObjectCount;
  final int? totalActualBytes;
  final DateTime? reconciledAt;

  const StorageReconcileResult({
    required this.organizationId,
    required this.storageCheck,
    required this.warning,
    required this.expiredSessions,
    required this.quotaBytes,
    required this.usedBeforeBytes,
    required this.usedAfterBytes,
    required this.reservedBeforeBytes,
    required this.reservedAfterBytes,
    required this.orphanObjectKeys,
    required this.missingObjectKeys,
    required this.cleanedObjectKeys,
    required this.failedCleanupObjectKeys,
    required this.checkedObjectCount,
    required this.reconciledAt,
    this.sizeMismatchObjectKeys = const [],
    this.sizeMismatches = const [],
    this.totalActualBytes,
  });

  factory StorageReconcileResult.fromJson(Map<String, dynamic> json) {
    final usage = json['usage'] is Map
        ? Map<String, dynamic>.from(json['usage'] as Map)
        : const <String, dynamic>{};
    List<String> keys(Object? value) =>
        value is List ? value.whereType<String>().toList() : const <String>[];
    final mismatchDetails = <ShopStorageSizeMismatch>[];
    final rawMismatches = json['sizeMismatches'];
    if (rawMismatches is List) {
      for (final item in rawMismatches) {
        if (item is Map) {
          mismatchDetails.add(
            ShopStorageSizeMismatch.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }
    var mismatchKeys = keys(json['sizeMismatchObjectKeys']);
    if (mismatchKeys.isEmpty && mismatchDetails.isNotEmpty) {
      mismatchKeys = [for (final item in mismatchDetails) item.key];
    }
    return StorageReconcileResult(
      organizationId: json['organizationId'] as String? ?? '',
      storageCheck: json['storageCheck'] as String? ?? 'skipped',
      warning: json['warning'] as String?,
      expiredSessions: _intOrNull(json['expiredSessions']) ?? 0,
      quotaBytes: _intOrNull(usage['quotaBytes']) ?? 0,
      usedBeforeBytes: _intOrNull(usage['usedBeforeBytes']) ?? 0,
      usedAfterBytes: _intOrNull(usage['usedAfterBytes']) ?? 0,
      reservedBeforeBytes: _intOrNull(usage['reservedBeforeBytes']) ?? 0,
      reservedAfterBytes: _intOrNull(usage['reservedAfterBytes']) ?? 0,
      orphanObjectKeys: keys(json['orphanObjectKeys']),
      missingObjectKeys: keys(json['missingObjectKeys']),
      sizeMismatchObjectKeys: mismatchKeys,
      sizeMismatches: mismatchDetails,
      cleanedObjectKeys: keys(json['cleanedObjectKeys']),
      failedCleanupObjectKeys: keys(json['failedCleanupObjectKeys']),
      checkedObjectCount: _intOrNull(json['checkedObjectCount']) ?? 0,
      totalActualBytes: _intOrNull(json['totalActualBytes']),
      reconciledAt: _parseTime(usage['reconciledAt']),
    );
  }

  /// Converts the live Edge Function response into the same report model used
  /// for saved reconciliation audit rows.
  ShopReconciliationReport toReport() => ShopReconciliationReport(
    storageCheck: storageCheck,
    warning:
        warning ??
        (storageCheck == 'skipped'
            ? 'Storage check was skipped.'
            : storageCheck == 'list_failed'
            ? 'Storage listing failed; database usage was still repaired.'
            : null),
    reconciledAt: reconciledAt,
    checkedObjectCount: checkedObjectCount,
    totalActualBytes: totalActualBytes,
    usedBeforeBytes: usedBeforeBytes,
    usedAfterBytes: usedAfterBytes,
    reservedBeforeBytes: reservedBeforeBytes,
    reservedAfterBytes: reservedAfterBytes,
    expiredSessions: expiredSessions,
    orphanObjectKeys: orphanObjectKeys,
    missingObjectKeys: missingObjectKeys,
    sizeMismatchObjectKeys: sizeMismatchObjectKeys,
    sizeMismatches: sizeMismatches,
    cleanedObjectKeys: cleanedObjectKeys,
    failedCleanupObjectKeys: failedCleanupObjectKeys,
    orphanCount: orphanObjectKeys.length,
    missingCount: missingObjectKeys.length,
    sizeMismatchCount: sizeMismatchObjectKeys.isNotEmpty
        ? sizeMismatchObjectKeys.length
        : sizeMismatches.length,
    cleanedCount: cleanedObjectKeys.length,
    failedCleanupCount: failedCleanupObjectKeys.length,
  );
}

/// Platform-admin storage operations. Reads go through RLS (platform admins
/// can select all rows); quota and upload-toggle changes call the audited SQL
/// RPCs from migration 34; reconcile calls the `media-storage` Edge Function.
class StorageAdminActions {
  const StorageAdminActions();

  Future<StorageAdminSnapshot> fetchSnapshot() async {
    final client = sb.Supabase.instance.client;

    final settingsRow = await client
        .from('platform_settings')
        .select('max_active_shops, initial_storage_quota_bytes')
        .eq('id', 1)
        .maybeSingle();
    final orgRows = await client
        .from('organizations')
        .select('id, name')
        .order('created_at', ascending: true);
    final usageRows = await client
        .from('organization_storage_usage')
        .select(
          'organization_id, storage_quota_bytes, storage_used_bytes, '
          'storage_reserved_bytes, uploads_disabled, last_reconciled_at',
        );
    final providerRows = await client
        .from('storage_providers')
        .select('id, organization_id, provider_type, is_active');
    // PostgreSQL aggregates finalized media per shop/category so the
    // platform overview does not download every media row.
    final aggregateRows = _rows(
      await client.rpc('platform_storage_aggregates'),
    );
    final sessionRows = await client
        .from('media_upload_sessions')
        .select(
          'id, organization_id, user_id, media_category, object_key, '
          'original_filename, status, failure_reason, expected_size_bytes, '
          'actual_size_bytes, created_at',
        )
        .inFilter('status', ['failed', 'expired', 'cancelled'])
        .order('created_at', ascending: false)
        .limit(50);
    final auditRows = await client
        .from('storage_audit_logs')
        .select(
          'id, organization_id, actor_role, action, media_id, object_key, '
          'details, created_at',
        )
        .order('created_at', ascending: false)
        .limit(60);

    final orgs = _rows(orgRows);
    final usageByOrg = <String, Map<String, dynamic>>{};
    for (final row in _rows(usageRows)) {
      final orgId = row['organization_id'];
      if (orgId is String) usageByOrg[orgId] = row;
    }

    final objectCountByOrg = <String, int>{};
    for (final row in aggregateRows) {
      final orgId = row['organization_id'];
      if (orgId is String) {
        objectCountByOrg[orgId] =
            (objectCountByOrg[orgId] ?? 0) +
            (_intOrNull(row['media_item_count']) ?? 0);
      }
    }

    final providersByOrg = <String, Map<String, dynamic>>{};
    for (final row in _rows(providerRows)) {
      final orgId = row['organization_id'];
      if (orgId is String && row['is_active'] == true) {
        providersByOrg[orgId] = row;
      }
    }

    final failedUploads = <FailedUploadSummary>[];
    final failedCountByOrg = <String, int>{};
    for (final row in _rows(sessionRows)) {
      final orgId = row['organization_id'] as String? ?? '';
      failedCountByOrg[orgId] = (failedCountByOrg[orgId] ?? 0) + 1;
      failedUploads.add(
        FailedUploadSummary(
          id: row['id'] as String? ?? '',
          orgId: orgId,
          userId: row['user_id'] as String?,
          mediaCategory: row['media_category'] as String? ?? 'portfolio',
          objectKey: row['object_key'] as String? ?? '',
          originalFilename: row['original_filename'] as String? ?? 'image',
          status: row['status'] as String? ?? 'failed',
          failureReason: row['failure_reason'] as String?,
          expectedSizeBytes: _intOrNull(row['expected_size_bytes']) ?? 0,
          actualSizeBytes: _intOrNull(row['actual_size_bytes']),
          createdAt: _parseTime(row['created_at']),
        ),
      );
    }

    final activity = <StorageActivityEntry>[];
    final reconcileByOrg = <String, Map<String, dynamic>>{};
    final reconcileTimeByOrg = <String, DateTime?>{};
    for (final row in _rows(auditRows)) {
      final details = _map(row['details']);
      final entry = StorageActivityEntry(
        id: row['id']?.toString() ?? '',
        orgId: row['organization_id'] as String? ?? '',
        actorRole: row['actor_role'] as String?,
        action: row['action'] as String? ?? '',
        mediaId: row['media_id'] as String?,
        objectKey: row['object_key'] as String?,
        details: details,
        createdAt: _parseTime(row['created_at']),
      );
      activity.add(entry);
      if (entry.action == 'reconcile_completed' &&
          entry.orgId.isNotEmpty &&
          !reconcileByOrg.containsKey(entry.orgId)) {
        // Only a successful storage check verifies stored objects; skipped or
        // failed listings must not look like a clean check on the shop card.
        final storageCheck = details['storage_check'];
        if (storageCheck == null || storageCheck == 'ok') {
          reconcileByOrg[entry.orgId] = details;
          // Older audit rows may not carry reconciled_at; fall back to the log time.
          reconcileTimeByOrg[entry.orgId] =
              _parseTime(details['reconciled_at']) ?? entry.createdAt;
        }
      }
    }

    final shops = <ShopStorageSummary>[];
    for (final org in orgs) {
      final orgId = org['id'] as String? ?? '';
      if (orgId.isEmpty) continue;
      final usage = usageByOrg[orgId] ?? const <String, dynamic>{};
      final provider = providersByOrg[orgId];
      final reconcile = reconcileByOrg[orgId];
      shops.add(
        ShopStorageSummary(
          orgId: orgId,
          shopName: (org['name'] as String?)?.trim().isNotEmpty == true
              ? org['name'] as String
              : orgId,
          quotaBytes: _intOrNull(usage['storage_quota_bytes']) ?? 0,
          usedBytes: _intOrNull(usage['storage_used_bytes']) ?? 0,
          reservedBytes: _intOrNull(usage['storage_reserved_bytes']) ?? 0,
          objectCount: objectCountByOrg[orgId] ?? 0,
          failedUploadCount: failedCountByOrg[orgId] ?? 0,
          uploadsDisabled: usage['uploads_disabled'] == true,
          lastReconciledAt: _parseTime(usage['last_reconciled_at']),
          providerType: StorageProviderType.fromWire(
            provider?['provider_type'],
          ),
          providerActive: provider != null,
          lastOrphanCount:
              _intOrNull(reconcile?['orphan_count']) ??
              (reconcile?['orphan_keys'] is List
                  ? (reconcile!['orphan_keys'] as List).length
                  : 0),
          lastMissingCount:
              _intOrNull(reconcile?['missing_count']) ??
              (reconcile?['missing_keys'] is List
                  ? (reconcile!['missing_keys'] as List).length
                  : 0),
          lastCleanedCount:
              _intOrNull(reconcile?['cleaned_count']) ??
              (reconcile?['cleaned_keys'] is List
                  ? (reconcile!['cleaned_keys'] as List).length
                  : 0),
          lastReconcileAt: reconcileTimeByOrg[orgId],
        ),
      );
    }

    return StorageAdminSnapshot(
      maxActiveShops: _intOrNull(settingsRow?['max_active_shops']) ?? 1,
      initialStorageQuotaBytes:
          _intOrNull(settingsRow?['initial_storage_quota_bytes']) ?? 5368709120,
      shops: shops,
      failedUploads: failedUploads,
      activity: activity,
    );
  }

  /// Loads one shop's storage tracker from PostgreSQL only. No R2 request is
  /// made here; running [reconcile] is the only action that lists R2 objects.
  Future<ShopStorageDetails> fetchShopStorage(String orgId) async {
    final client = sb.Supabase.instance.client;
    final usageFuture = client
        .from('organization_storage_usage')
        .select(
          'organization_id, storage_quota_bytes, storage_used_bytes, '
          'storage_reserved_bytes, uploads_disabled, last_reconciled_at',
        )
        .eq('organization_id', orgId)
        .maybeSingle();
    final aggregatesFuture = client.rpc(
      'platform_storage_aggregates',
      params: {'p_organization_id': orgId},
    );
    final sessionsFuture = client
        .from('media_upload_sessions')
        .select('status, expires_at')
        .eq('organization_id', orgId)
        .inFilter('status', ['pending', 'uploaded']);
    final auditFuture = client
        .from('storage_audit_logs')
        .select('action, details, created_at')
        .eq('organization_id', orgId)
        .eq('action', 'reconcile_completed')
        .order('created_at', ascending: false)
        .limit(30);

    final results = await Future.wait<dynamic>([
      usageFuture,
      aggregatesFuture,
      sessionsFuture,
      auditFuture,
    ]);
    final usage = results[0];
    final usageRow = usage is Map ? Map<String, dynamic>.from(usage) : null;
    if (usageRow == null) {
      return ShopStorageDetails(orgId: orgId, hasUsageRecord: false);
    }
    return ShopStorageDetails.fromAggregates(
      orgId: orgId,
      usageRow: usageRow,
      categoryRows: _rows(results[1]),
      pendingSessionRows: _rows(results[2]),
      auditRows: _rows(results[3]),
    );
  }

  Future<void> setQuota(String orgId, int quotaBytes) async {
    try {
      await sb.Supabase.instance.client.rpc(
        'platform_set_storage_quota',
        params: {'p_org_id': orgId, 'p_quota_bytes': quotaBytes},
      );
    } on sb.PostgrestException catch (error) {
      throw Exception(error.message);
    } catch (error) {
      throw Exception(_errorMessage(error));
    }
  }

  Future<void> setUploadsDisabled(String orgId, bool disabled) async {
    try {
      await sb.Supabase.instance.client.rpc(
        'platform_set_organization_uploads_disabled',
        params: {'p_org_id': orgId, 'p_disabled': disabled},
      );
    } on sb.PostgrestException catch (error) {
      throw Exception(error.message);
    } catch (error) {
      throw Exception(_errorMessage(error));
    }
  }

  Future<StorageReconcileResult> reconcile(
    String orgId, {
    bool cleanupOrphans = false,
  }) async {
    try {
      final response = await sb.Supabase.instance.client.functions.invoke(
        'media-storage',
        body: {
          'action': 'admin-reconcile',
          'orgId': orgId,
          'cleanupOrphans': cleanupOrphans,
        },
      );
      final data = response.data;
      if (data is Map) {
        return StorageReconcileResult.fromJson(Map<String, dynamic>.from(data));
      }
      throw Exception('The storage service returned an unexpected response.');
    } catch (error) {
      throw Exception(_errorMessage(error));
    }
  }
}

final storageAdminActionsProvider = Provider<StorageAdminActions>(
  (ref) => const StorageAdminActions(),
);

final storageAdminSnapshotProvider = FutureProvider<StorageAdminSnapshot>(
  (ref) => ref.watch(storageAdminActionsProvider).fetchSnapshot(),
);

/// PostgreSQL-backed R2 storage tracker for one shop on Platform Admin Shop
/// Details. Refreshing it does not call R2.
final platformShopStorageProvider =
    FutureProvider.family<ShopStorageDetails, String>(
      (ref, orgId) =>
          ref.watch(storageAdminActionsProvider).fetchShopStorage(orgId),
    );

String _categoryLabel(Object? category) => switch (category) {
  'portfolio' => 'Portfolio',
  'artist_portfolio' => 'Artist portfolio',
  'client_photo' => 'Client photo',
  'appointment_image' => 'Appointment image',
  _ => 'Media',
};

List<Map<String, dynamic>> _rows(Object? data) {
  if (data is! List) return const [];
  return [
    for (final row in data)
      if (row is Map) Map<String, dynamic>.from(row),
  ];
}

Map<String, dynamic> _map(Object? value) {
  if (value is Map) return Map<String, dynamic>.from(value);
  return const {};
}

int? _intOrNull(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

DateTime? _parseTime(Object? value) {
  if (value is String && value.isNotEmpty) {
    return DateTime.tryParse(value)?.toLocal();
  }
  return null;
}

String _errorMessage(Object error) {
  try {
    final dynamic details = (error as dynamic).details;
    if (details is Map && details['error'] is String) {
      return details['error'] as String;
    }
    if (details is String && details.trim().startsWith('{')) {
      final match = RegExp(r'"error"\s*:\s*"([^"]+)"').firstMatch(details);
      if (match != null) return match.group(1)!;
    }
    if (details is String && details.isNotEmpty) {
      return details;
    }
  } catch (_) {
    // Fall through to the generic message below.
  }
  return error.toString();
}
