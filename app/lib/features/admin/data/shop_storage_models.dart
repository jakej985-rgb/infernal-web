import '../../media/domain/media_models.dart'
    show StorageWarningLevel, computeStorageWarningLevel;

/// A successful R2 verification older than this is shown as overdue on the
/// Shop Details storage tracker. Reconciliation itself is manual, so this is
/// an operator prompt rather than an automatic enforcement mechanism.
const Duration storageVerificationOverdueAfter = Duration(days: 7);

/// Counts and byte sizes for one 80/90/100% storage warning state.
class ShopStorageSizeMismatch {
  final String key;
  final int storedBytes;
  final int recordedBytes;

  const ShopStorageSizeMismatch({
    required this.key,
    required this.storedBytes,
    required this.recordedBytes,
  });

  factory ShopStorageSizeMismatch.fromJson(Map<String, dynamic> json) {
    return ShopStorageSizeMismatch(
      key: json['key'] as String? ?? '',
      storedBytes: _intOrNull(json['storedBytes'] ?? json['stored_bytes']) ?? 0,
      recordedBytes:
          _intOrNull(json['recordedBytes'] ?? json['recorded_bytes']) ?? 0,
    );
  }
}

/// One reconciliation attempt, built either from the live `admin-reconcile`
/// response or from a saved `storage_audit_logs` row.
class ShopReconciliationReport {
  final String storageCheck;
  final String? warning;
  final DateTime? reconciledAt;
  final int checkedObjectCount;
  final int? totalActualBytes;
  final int? usedBeforeBytes;
  final int? usedAfterBytes;
  final int? reservedBeforeBytes;
  final int? reservedAfterBytes;
  final int expiredSessions;
  final List<String> orphanObjectKeys;
  final List<String> missingObjectKeys;
  final List<String> sizeMismatchObjectKeys;
  final List<ShopStorageSizeMismatch> sizeMismatches;
  final List<String> cleanedObjectKeys;
  final List<String> failedCleanupObjectKeys;
  final int? orphanCount;
  final int? missingCount;
  final int? sizeMismatchCount;
  final int? cleanedCount;
  final int? failedCleanupCount;

  const ShopReconciliationReport({
    required this.storageCheck,
    this.warning,
    this.reconciledAt,
    this.checkedObjectCount = 0,
    this.totalActualBytes,
    this.usedBeforeBytes,
    this.usedAfterBytes,
    this.reservedBeforeBytes,
    this.reservedAfterBytes,
    this.expiredSessions = 0,
    this.orphanObjectKeys = const [],
    this.missingObjectKeys = const [],
    this.sizeMismatchObjectKeys = const [],
    this.sizeMismatches = const [],
    this.cleanedObjectKeys = const [],
    this.failedCleanupObjectKeys = const [],
    this.orphanCount,
    this.missingCount,
    this.sizeMismatchCount,
    this.cleanedCount,
    this.failedCleanupCount,
  });

  factory ShopReconciliationReport.fromAuditDetails(
    Map<String, dynamic> details, {
    DateTime? createdAt,
  }) {
    final mismatches = <ShopStorageSizeMismatch>[];
    final rawMismatches = details['size_mismatch_details'];
    if (rawMismatches is List) {
      for (final item in rawMismatches) {
        if (item is Map) {
          mismatches.add(
            ShopStorageSizeMismatch.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }
    var mismatchKeys = _stringList(details['size_mismatch_keys']);
    if (mismatchKeys.isEmpty) {
      mismatchKeys = _stringList(
        details['size_mismatch_object_keys'] ??
            details['sizeMismatchObjectKeys'],
      );
    }
    if (mismatchKeys.isEmpty && mismatches.isNotEmpty) {
      mismatchKeys = [for (final item in mismatches) item.key];
    }
    final check = details['storage_check'];
    final warning = details['warning'] ?? details['reason'];
    final reconciled =
        _parseTime(details['reconciled_at']) ?? _parseTime(createdAt);
    return ShopReconciliationReport(
      storageCheck: check is String && check.isNotEmpty ? check : 'unknown',
      warning: warning is String && warning.isNotEmpty ? warning : null,
      reconciledAt: reconciled,
      checkedObjectCount:
          _intOrNull(details['checked_objects'] ?? details['checked_object_count']) ??
          0,
      totalActualBytes: _intOrNull(
        details['total_actual_bytes'] ?? details['totalActualBytes'],
      ),
      usedBeforeBytes: _intOrNull(
        details['used_before_bytes'] ?? details['used_before'],
      ),
      usedAfterBytes: _intOrNull(
        details['used_after_bytes'] ?? details['used_after'],
      ),
      reservedBeforeBytes: _intOrNull(
        details['reserved_before_bytes'] ?? details['reserved_before'],
      ),
      reservedAfterBytes: _intOrNull(
        details['reserved_after_bytes'] ?? details['reserved_after'],
      ),
      expiredSessions: _intOrNull(details['expired_sessions']) ?? 0,
      orphanObjectKeys: _stringList(details['orphan_keys']),
      missingObjectKeys: _stringList(details['missing_keys']),
      sizeMismatchObjectKeys: mismatchKeys,
      sizeMismatches: mismatches,
      cleanedObjectKeys: _stringList(details['cleaned_keys']),
      failedCleanupObjectKeys: _stringList(details['failed_cleanup_keys']),
      orphanCount: _intOrNull(details['orphan_count']),
      missingCount: _intOrNull(details['missing_count']),
      sizeMismatchCount: _intOrNull(details['size_mismatch_count']),
      cleanedCount: _intOrNull(details['cleaned_count']),
      failedCleanupCount: _intOrNull(details['failed_cleanup_count']),
    );
  }

  bool get isOk => storageCheck == 'ok';
  bool get isFailed => storageCheck == 'list_failed';
  bool get isSkipped => storageCheck == 'skipped';

  /// Counts prefer explicit audit counts because key lists are truncated at
  /// 100 entries in the audit log.
  int get orphanTotal => orphanCount ?? orphanObjectKeys.length;
  int get missingTotal => missingCount ?? missingObjectKeys.length;
  int get sizeMismatchTotal =>
      sizeMismatchCount ??
      (sizeMismatchObjectKeys.isNotEmpty
          ? sizeMismatchObjectKeys.length
          : sizeMismatches.length);
  int get cleanedTotal => cleanedCount ?? cleanedObjectKeys.length;
  int get failedCleanupTotal =>
      failedCleanupCount ?? failedCleanupObjectKeys.length;

  bool get hasDiscrepancies =>
      isOk &&
      (orphanTotal > 0 || missingTotal > 0 || sizeMismatchTotal > 0);
}

/// Per-category accounting from finalized `media_objects` rows.
///
/// Category byte values hold original file sizes only; [thumbnailBytes] holds
/// all thumbnails separately so the two sets add up to the existing
/// `total_size_bytes` accounting without double counting.
class ShopStorageCategoryBreakdown {
  final int portfolioBytes;
  final int artistPortfolioBytes;
  final int clientPhotoBytes;
  final int appointmentImageBytes;
  final int privateDocumentBytes;
  final int idScanBytes;
  final int otherBytes;
  final int thumbnailBytes;
  final int portfolioCount;
  final int artistPortfolioCount;
  final int clientPhotoCount;
  final int appointmentImageCount;
  final int privateDocumentCount;
  final int idScanCount;
  final int otherCount;
  final int thumbnailCount;
  final int mediaItemCount;

  const ShopStorageCategoryBreakdown({
    this.portfolioBytes = 0,
    this.artistPortfolioBytes = 0,
    this.clientPhotoBytes = 0,
    this.appointmentImageBytes = 0,
    this.privateDocumentBytes = 0,
    this.idScanBytes = 0,
    this.otherBytes = 0,
    this.thumbnailBytes = 0,
    this.portfolioCount = 0,
    this.artistPortfolioCount = 0,
    this.clientPhotoCount = 0,
    this.appointmentImageCount = 0,
    this.privateDocumentCount = 0,
    this.idScanCount = 0,
    this.otherCount = 0,
    this.thumbnailCount = 0,
    this.mediaItemCount = 0,
  });

  /// Builds the breakdown from finalized `media_objects` rows (tests and
  /// fallback paths).
  factory ShopStorageCategoryBreakdown.fromRows(
    List<Map<String, dynamic>> mediaRows,
  ) {
    var portfolioBytes = 0;
    var artistBytes = 0;
    var clientBytes = 0;
    var appointmentBytes = 0;
    var otherBytes = 0;
    var thumbnailBytes = 0;
    var portfolioCount = 0;
    var artistCount = 0;
    var clientCount = 0;
    var appointmentCount = 0;
    var otherCount = 0;
    var thumbnailCount = 0;
    var mediaItemCount = 0;

    for (final row in mediaRows) {
      final category = row['media_category'] as String? ?? '';
      final fileBytes = _intOrNull(row['file_size_bytes']) ?? 0;
      final thumbBytes = _intOrNull(row['thumbnail_size_bytes']) ?? 0;
      final thumbKey = row['thumbnail_object_key'];
      final hasThumbnail =
          thumbBytes > 0 || (thumbKey is String && thumbKey.isNotEmpty);
      mediaItemCount++;
      if (hasThumbnail) thumbnailCount++;
      thumbnailBytes += thumbBytes;
      switch (category) {
        case 'portfolio':
          portfolioBytes += fileBytes;
          portfolioCount++;
          break;
        case 'artist_portfolio':
          artistBytes += fileBytes;
          artistCount++;
          break;
        case 'client_photo':
          clientBytes += fileBytes;
          clientCount++;
          break;
        case 'appointment_image':
          appointmentBytes += fileBytes;
          appointmentCount++;
          break;
        default:
          otherBytes += fileBytes;
          otherCount++;
          break;
      }
    }

    return ShopStorageCategoryBreakdown(
      portfolioBytes: portfolioBytes,
      artistPortfolioBytes: artistBytes,
      clientPhotoBytes: clientBytes,
      appointmentImageBytes: appointmentBytes,
      otherBytes: otherBytes,
      thumbnailBytes: thumbnailBytes,
      portfolioCount: portfolioCount,
      artistPortfolioCount: artistCount,
      clientPhotoCount: clientCount,
      appointmentImageCount: appointmentCount,
      otherCount: otherCount,
      thumbnailCount: thumbnailCount,
      mediaItemCount: mediaItemCount,
    );
  }

  /// Builds the breakdown from `platform_storage_aggregates` RPC rows.
  ///
  /// Each row already contains original bytes, thumbnail bytes and counts for
  /// one organization/category, so no media rows are loaded into Flutter.
  factory ShopStorageCategoryBreakdown.fromAggregates(
    List<Map<String, dynamic>> aggregateRows,
  ) {
    var portfolioBytes = 0;
    var artistBytes = 0;
    var clientBytes = 0;
    var appointmentBytes = 0;
    var privateDocBytes = 0;
    var idScanBytes = 0;
    var otherBytes = 0;
    var thumbnailBytes = 0;
    var portfolioCount = 0;
    var artistCount = 0;
    var clientCount = 0;
    var appointmentCount = 0;
    var privateDocCount = 0;
    var idScanCount = 0;
    var otherCount = 0;
    var thumbnailCount = 0;
    var mediaItemCount = 0;

    for (final row in aggregateRows) {
      final category = row['media_category'] as String? ?? '';
      final original = _intOrNull(row['original_bytes']) ?? 0;
      final thumbBytes = _intOrNull(row['thumbnail_bytes']) ?? 0;
      final itemCount = _intOrNull(row['media_item_count']) ?? 0;
      final thumbCount = _intOrNull(row['thumbnail_object_count']) ?? 0;
      thumbnailBytes += thumbBytes;
      thumbnailCount += thumbCount;
      mediaItemCount += itemCount;
      switch (category) {
        case 'portfolio':
          portfolioBytes += original;
          portfolioCount += itemCount;
          break;
        case 'artist_portfolio':
          artistBytes += original;
          artistCount += itemCount;
          break;
        case 'client_photo':
          clientBytes += original;
          clientCount += itemCount;
          break;
        case 'appointment_image':
          appointmentBytes += original;
          appointmentCount += itemCount;
          break;
        case 'private_document':
          privateDocBytes += original;
          privateDocCount += itemCount;
          break;
        case 'id_scan':
          idScanBytes += original;
          idScanCount += itemCount;
          break;
        default:
          otherBytes += original;
          otherCount += itemCount;
          break;
      }
    }

    return ShopStorageCategoryBreakdown(
      portfolioBytes: portfolioBytes,
      artistPortfolioBytes: artistBytes,
      clientPhotoBytes: clientBytes,
      appointmentImageBytes: appointmentBytes,
      privateDocumentBytes: privateDocBytes,
      idScanBytes: idScanBytes,
      otherBytes: otherBytes,
      thumbnailBytes: thumbnailBytes,
      portfolioCount: portfolioCount,
      artistPortfolioCount: artistCount,
      clientPhotoCount: clientCount,
      appointmentImageCount: appointmentCount,
      privateDocumentCount: privateDocCount,
      idScanCount: idScanCount,
      otherCount: otherCount,
      thumbnailCount: thumbnailCount,
      mediaItemCount: mediaItemCount,
    );
  }

  int get originalBytes =>
      portfolioBytes +
      artistPortfolioBytes +
      clientPhotoBytes +
      appointmentImageBytes +
      privateDocumentBytes +
      idScanBytes +
      otherBytes;

  int get totalBytes => originalBytes + thumbnailBytes;

  /// Finalized R2 objects: one original per media item plus any thumbnails.
  int get storedObjectCount => mediaItemCount + thumbnailCount;

  List<ShopStorageCategoryRow> get rows => [
    ShopStorageCategoryRow(
      label: 'Portfolio images',
      bytes: portfolioBytes,
      itemCount: portfolioCount,
      isThumbnail: false,
    ),
    ShopStorageCategoryRow(
      label: 'Artist images',
      bytes: artistPortfolioBytes,
      itemCount: artistPortfolioCount,
      isThumbnail: false,
    ),
    ShopStorageCategoryRow(
      label: 'Client photos',
      bytes: clientPhotoBytes,
      itemCount: clientPhotoCount,
      isThumbnail: false,
    ),
    ShopStorageCategoryRow(
      label: 'Appointment photos',
      bytes: appointmentImageBytes,
      itemCount: appointmentImageCount,
      isThumbnail: false,
    ),
    ShopStorageCategoryRow(
      label: 'Private documents',
      bytes: privateDocumentBytes,
      itemCount: privateDocumentCount,
      isThumbnail: false,
    ),
    ShopStorageCategoryRow(
      label: 'Client ID scans',
      bytes: idScanBytes,
      itemCount: idScanCount,
      isThumbnail: false,
    ),
    ShopStorageCategoryRow(
      label: 'Other media',
      bytes: otherBytes,
      itemCount: otherCount,
      isThumbnail: false,
    ),
    ShopStorageCategoryRow(
      label: 'Thumbnails',
      bytes: thumbnailBytes,
      itemCount: thumbnailCount,
      isThumbnail: true,
    ),
  ];
}

class ShopStorageCategoryRow {
  final String label;
  final int bytes;
  final int itemCount;
  final bool isThumbnail;

  const ShopStorageCategoryRow({
    required this.label,
    required this.bytes,
    required this.itemCount,
    required this.isThumbnail,
  });

  String get countLabel {
    if (isThumbnail) {
      return '$itemCount ${itemCount == 1 ? 'thumbnail' : 'thumbnails'}';
    }
    return '$itemCount ${itemCount == 1 ? 'item' : 'items'}';
  }
}

/// Fast Shop Details storage view. All values come from PostgreSQL rows;
/// loading this never scans the R2 bucket. A bucket listing only happens when
/// a platform admin explicitly runs reconciliation.
class ShopStorageDetails {
  final String orgId;
  final bool schemaAvailable;
  final String? unavailableReason;
  final bool hasUsageRecord;
  final int quotaBytes;
  final int usedBytes;
  final int reservedBytes;
  final bool uploadsDisabled;
  final ShopStorageCategoryBreakdown categories;
  final int pendingUploadCount;
  final ShopReconciliationReport? lastReport;
  final ShopReconciliationReport? lastVerifiedReport;
  final DateTime? lastSuccessfulReconcileAt;

  const ShopStorageDetails({
    required this.orgId,
    this.schemaAvailable = true,
    this.unavailableReason,
    this.hasUsageRecord = true,
    this.quotaBytes = 0,
    this.usedBytes = 0,
    this.reservedBytes = 0,
    this.uploadsDisabled = false,
    this.categories = const ShopStorageCategoryBreakdown(),
    this.pendingUploadCount = 0,
    this.lastReport,
    this.lastVerifiedReport,
    this.lastSuccessfulReconcileAt,
  });

  const ShopStorageDetails.unavailable({
    required this.orgId,
    String? reason,
  }) : schemaAvailable = false,
       unavailableReason =
           reason ??
           'R2 storage is not enabled in this environment yet (migrations 33–39 not applied).',
       hasUsageRecord = false,
       quotaBytes = 0,
       usedBytes = 0,
       reservedBytes = 0,
       uploadsDisabled = false,
       categories = const ShopStorageCategoryBreakdown(),
       pendingUploadCount = 0,
       lastReport = null,
       lastVerifiedReport = null,
       lastSuccessfulReconcileAt = null;

  factory ShopStorageDetails.fromRows({
    required String orgId,
    required Map<String, dynamic>? usageRow,
    required List<Map<String, dynamic>> mediaRows,
    required List<Map<String, dynamic>> pendingSessionRows,
    required List<Map<String, dynamic>> auditRows,
    DateTime? now,
  }) {
    if (usageRow == null) {
      return ShopStorageDetails(orgId: orgId, hasUsageRecord: false);
    }
    return _fromParts(
      orgId: orgId,
      usageRow: usageRow,
      categories: ShopStorageCategoryBreakdown.fromRows(mediaRows),
      pendingSessionRows: pendingSessionRows,
      auditRows: auditRows,
      now: now,
    );
  }

  /// Builds the tracker from aggregated `platform_storage_aggregates` RPC
  /// rows so large shops do not load every media row into Flutter.
  factory ShopStorageDetails.fromAggregates({
    required String orgId,
    required Map<String, dynamic>? usageRow,
    required List<Map<String, dynamic>> categoryRows,
    required List<Map<String, dynamic>> pendingSessionRows,
    required List<Map<String, dynamic>> auditRows,
    DateTime? now,
  }) {
    if (usageRow == null) {
      return ShopStorageDetails(orgId: orgId, hasUsageRecord: false);
    }
    return _fromParts(
      orgId: orgId,
      usageRow: usageRow,
      categories: ShopStorageCategoryBreakdown.fromAggregates(categoryRows),
      pendingSessionRows: pendingSessionRows,
      auditRows: auditRows,
      now: now,
    );
  }

  static ShopStorageDetails _fromParts({
    required String orgId,
    required Map<String, dynamic> usageRow,
    required ShopStorageCategoryBreakdown categories,
    required List<Map<String, dynamic>> pendingSessionRows,
    required List<Map<String, dynamic>> auditRows,
    DateTime? now,
  }) {
    final clock = (now ?? DateTime.now()).toUtc();

    var pendingUploadCount = 0;
    for (final row in pendingSessionRows) {
      final status = row['status'];
      if (status != 'pending' && status != 'uploaded' && status != 'finalizing') {
        continue;
      }
      final count = _intOrNull(row['session_count']);
      if (count != null) {
        pendingUploadCount += count;
        continue;
      }
      final expiresAt = _parseTime(row['expires_at']);
      if (expiresAt == null || expiresAt.toUtc().isAfter(clock)) {
        pendingUploadCount++;
      }
    }

    final reports = <ShopReconciliationReport>[];
    for (final row in auditRows) {
      final action = row['action'];
      if (action is String &&
          action.isNotEmpty &&
          action != 'reconcile_completed') {
        continue;
      }
      final rawDetails = row['details'];
      if (rawDetails is! Map) continue;
      final details = Map<String, dynamic>.from(rawDetails);
      final report = ShopReconciliationReport.fromAuditDetails(
        details,
        createdAt: _parseTime(row['created_at']),
      );
      reports.add(report);
    }
    reports.sort((a, b) {
      final aTime = a.reconciledAt;
      final bTime = b.reconciledAt;
      if (aTime == null && bTime == null) return 0;
      if (aTime == null) return 1;
      if (bTime == null) return -1;
      return bTime.compareTo(aTime);
    });
    ShopReconciliationReport? lastReport;
    if (reports.isNotEmpty) lastReport = reports.first;
    ShopReconciliationReport? lastVerifiedReport;
    for (final report in reports) {
      if (report.isOk) {
        lastVerifiedReport = report;
        break;
      }
    }

    return ShopStorageDetails(
      orgId: orgId,
      hasUsageRecord: true,
      quotaBytes: _intOrNull(usageRow['storage_quota_bytes']) ?? 0,
      usedBytes: _intOrNull(usageRow['storage_used_bytes']) ?? 0,
      reservedBytes: _intOrNull(usageRow['storage_reserved_bytes']) ?? 0,
      uploadsDisabled: usageRow['uploads_disabled'] == true,
      categories: categories,
      pendingUploadCount: pendingUploadCount,
      lastReport: lastReport,
      lastVerifiedReport: lastVerifiedReport,
      lastSuccessfulReconcileAt: lastVerifiedReport?.reconciledAt,
    );
  }

  int get remainingBytes {
    final remaining = quotaBytes - usedBytes - reservedBytes;
    return remaining < 0 ? 0 : remaining;
  }

  double get percentageUsed {
    if (quotaBytes <= 0) return 100;
    return ((usedBytes / quotaBytes) * 100).clamp(0, 100).toDouble();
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

  String get warningStatusLabel => switch (warningLevel) {
    StorageWarningLevel.ok => 'Normal',
    StorageWarningLevel.warning => 'Warning',
    StorageWarningLevel.critical => 'Critical',
    StorageWarningLevel.full => 'Full',
  };

  int get storedObjectCount => categories.storedObjectCount;

  int get mediaItemCount => categories.mediaItemCount;

  int get thumbnailCount => categories.thumbnailCount;

  bool get breakdownMatchesUsage => categories.totalBytes == usedBytes;

  int get breakdownDifferenceBytes => (usedBytes - categories.totalBytes).abs();

  bool get latestAttemptIssue =>
      lastReport != null && lastReport!.storageCheck != 'ok';

  ShopVerificationStatus verificationStatus(DateTime now) {
    final last = lastSuccessfulReconcileAt;
    if (last == null) return ShopVerificationStatus.overdue;
    final age = now.toUtc().difference(last.toUtc());
    if (age.isNegative) return ShopVerificationStatus.current;
    return age > storageVerificationOverdueAfter
        ? ShopVerificationStatus.overdue
        : ShopVerificationStatus.current;
  }
}

enum ShopVerificationStatus { current, overdue }

List<String> _stringList(Object? value) {
  if (value is! List) return const [];
  return [
    for (final item in value)
      if (item is String && item.isNotEmpty) item,
  ];
}

int? _intOrNull(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

DateTime? _parseTime(Object? value) {
  if (value is DateTime) return value.toLocal();
  if (value is String && value.isNotEmpty) {
    return DateTime.tryParse(value)?.toLocal();
  }
  return null;
}
