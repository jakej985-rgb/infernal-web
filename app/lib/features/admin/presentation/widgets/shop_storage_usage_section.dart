import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/presentation/widgets/neon_plate.dart';
import '../../../../shared/util/byte_size_format.dart';
import '../../../media/domain/media_models.dart' show StorageWarningLevel;
import '../../data/shop_storage_models.dart';
import '../../data/storage_admin_providers.dart';

const int _bytesPerGiB = 1073741824;
const int _maxQuotaBytes = 1125899906842624; // 1 PiB

enum _ReconcileDialogAction { cleanup }

/// R2 storage usage section shown directly below Database Usage on Platform
/// Admin Shop Details. The fast display reads PostgreSQL accounting only;
/// reconciliation is the one action that lists the R2 bucket, and orphan
/// deletion always requires a separate confirmation.
class ShopStorageUsageSection extends ConsumerStatefulWidget {
  const ShopStorageUsageSection({
    super.key,
    required this.shopId,
    required this.shopName,
  });

  final String shopId;
  final String shopName;

  @override
  ConsumerState<ShopStorageUsageSection> createState() =>
      _ShopStorageUsageSectionState();
}

class _ShopStorageUsageSectionState
    extends ConsumerState<ShopStorageUsageSection> {
  String? _busy;

  Future<void> _reloadStorage() async {
    ref.invalidate(platformShopStorageProvider(widget.shopId));
    try {
      await ref.read(platformShopStorageProvider(widget.shopId).future);
    } catch (_) {
      // The provider keeps its error state and the section shows RETRY.
    }
  }

  void _invalidatePlatformSnapshot() {
    ref.invalidate(storageAdminSnapshotProvider);
  }

  Future<void> _refresh() async {
    if (_busy != null) return;
    setState(() => _busy = 'refresh');
    _invalidatePlatformSnapshot();
    try {
      await _reloadStorage();
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  void _snack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: isError ? InfernalColors.error : null,
        ),
      );
  }

  Future<void> _runReconcile({bool cleanupOrphans = false}) async {
    if (_busy != null) return;
    setState(() => _busy = 'reconcile');
    final StorageReconcileResult result;
    try {
      result = await ref
          .read(storageAdminActionsProvider)
          .reconcile(widget.shopId, cleanupOrphans: cleanupOrphans);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = null);
      _snack('Reconcile failed: ${_plainError(error)}', isError: true);
      await _reloadStorage();
      if (mounted) _invalidatePlatformSnapshot();
      return;
    }
    if (!mounted) return;
    setState(() => _busy = null);
    final report = result.toReport();
    final action = await _showReportDialog(
      report,
      allowCleanup: !cleanupOrphans,
    );
    await _reloadStorage();
    if (mounted) _invalidatePlatformSnapshot();
    if (action == _ReconcileDialogAction.cleanup && mounted) {
      final confirmed = await _confirmOrphanCleanup(report);
      if (confirmed == true && mounted) {
        await _runReconcile(cleanupOrphans: true);
      }
    }
  }

  Future<void> _editQuota(ShopStorageDetails details) async {
    if (_busy != null || !details.hasUsageRecord) return;
    final nextBytes = await showDialog<int>(
      context: context,
      builder: (_) =>
          _ShopQuotaDialog(shopName: widget.shopName, details: details),
    );
    if (nextBytes == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _QuotaConfirmDialog(
        shopName: widget.shopName,
        details: details,
        nextQuotaBytes: nextBytes,
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = 'quota');
    try {
      await ref
          .read(storageAdminActionsProvider)
          .setQuota(widget.shopId, nextBytes);
      if (!mounted) return;
      setState(() => _busy = null);
      _snack('Storage quota updated to ${formatByteSize(nextBytes)}.');
      await _reloadStorage();
      if (mounted) _invalidatePlatformSnapshot();
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = null);
      _snack('Quota update failed: ${_plainError(error)}', isError: true);
    }
  }

  Future<void> _showSavedResult(ShopReconciliationReport report) async {
    await _showReportDialog(report, allowCleanup: false);
  }

  Future<_ReconcileDialogAction?> _showReportDialog(
    ShopReconciliationReport report, {
    required bool allowCleanup,
  }) {
    return showDialog<_ReconcileDialogAction>(
      context: context,
      builder: (_) => _ReconcileResultDialog(
        shopName: widget.shopName,
        report: report,
        allowCleanup: allowCleanup,
      ),
    );
  }

  Future<bool?> _confirmOrphanCleanup(ShopReconciliationReport report) {
    final count = report.orphanTotal;
    final noun = count == 1 ? 'object' : 'objects';
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'DELETE ORPHANED OBJECTS?',
          style: TextStyle(
            color: InfernalColors.error,
            letterSpacing: 1.5,
            fontSize: 15,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'Delete $count orphaned R2 $noun for ${widget.shopName}?\n\n'
          'Only objects that are not referenced by finalized media or active '
          'upload sessions, and are older than the 24-hour grace period, are '
          'deleted. Finalized media, missing records and size mismatches are '
          'not modified. This action cannot be undone.',
          style: const TextStyle(
            color: InfernalColors.textSecondary,
            fontSize: 13,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            key: const ValueKey('shop-storage-confirm-cleanup'),
            style: ElevatedButton.styleFrom(
              backgroundColor: InfernalColors.error,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final storageAsync = ref.watch(platformShopStorageProvider(widget.shopId));
    final details = storageAsync.value;
    final showPill =
        details != null && details.schemaAvailable && details.hasUsageRecord;
    return NeonPlate(
      color: InfernalColors.arcane,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(child: _SectionTitle('R2 STORAGE USAGE')),
              if (showPill) ...[
                const SizedBox(width: InfernalSpacing.sm),
                _StatusPill(
                  label: details.warningStatusLabel.toUpperCase(),
                  color: _warningColor(details.warningLevel),
                ),
              ],
            ],
          ),
          const SizedBox(height: InfernalSpacing.sm),
          storageAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: InfernalSpacing.md),
              child: Center(
                child: CircularProgressIndicator(
                  color: InfernalColors.arcane,
                  strokeWidth: 2,
                ),
              ),
            ),
            error: (error, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Could not load R2 storage usage: ${_plainError(error)}',
                  style: const TextStyle(
                    color: InfernalColors.error,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: InfernalSpacing.sm),
                OutlinedButton(
                  key: const ValueKey('shop-storage-retry'),
                  onPressed: _busy == null ? _refresh : null,
                  child: const Text('RETRY'),
                ),
              ],
            ),
            data: (details) {
              if (!details.schemaAvailable) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      details.unavailableReason ??
                          defaultStorageSchemaUnavailableMessage,
                      style: const TextStyle(
                        color: InfernalColors.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: InfernalSpacing.sm),
                    OutlinedButton(
                      key: const ValueKey('shop-storage-retry'),
                      onPressed: _busy == null ? _refresh : null,
                      child: const Text('RETRY'),
                    ),
                  ],
                );
              }
              if (!details.hasUsageRecord) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'No R2 storage record found for this shop yet.',
                      style: TextStyle(
                        color: InfernalColors.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: InfernalSpacing.sm),
                    OutlinedButton.icon(
                      key: const ValueKey('shop-storage-refresh'),
                      onPressed: _busy == null ? _refresh : null,
                      icon: _busy == 'refresh'
                          ? const _ButtonSpinner()
                          : const Icon(Icons.refresh, size: 16),
                      label: const Text('REFRESH', maxLines: 1),
                    ),
                  ],
                );
              }
              return _ShopStorageContent(
                details: details,
                busy: _busy,
                onRefresh: _refresh,
                onReconcile: () => _runReconcile(),
                onViewResults: details.lastReport == null
                    ? null
                    : () => _showSavedResult(details.lastReport!),
                onEditQuota: () => _editQuota(details),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ShopStorageContent extends StatelessWidget {
  const _ShopStorageContent({
    required this.details,
    required this.busy,
    required this.onRefresh,
    required this.onReconcile,
    required this.onViewResults,
    required this.onEditQuota,
  });

  final ShopStorageDetails details;
  final String? busy;
  final VoidCallback onRefresh;
  final VoidCallback onReconcile;
  final VoidCallback? onViewResults;
  final VoidCallback onEditQuota;

  @override
  Widget build(BuildContext context) {
    final accent = _warningColor(details.warningLevel);
    final now = DateTime.now();
    final verification = details.verificationStatus(now);
    final verified = details.lastVerifiedReport;
    final verifiedAt = verified?.reconciledAt;
    final lastReport = details.lastReport;
    final lastSuccessful = details.lastSuccessfulReconcileAt;
    final isCurrent = verification == ShopVerificationStatus.current;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            '${formatByteSize(details.usedBytes)} / '
            '${formatByteSize(details.quotaBytes)}',
            style: const TextStyle(
              color: InfernalColors.textPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 20,
            ),
          ),
        ),
        const SizedBox(height: 2),
        const Text(
          'Database-accounted finalized media',
          style: TextStyle(
            color: InfernalColors.textMuted,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: InfernalSpacing.sm),
        ClipRRect(
          borderRadius: BorderRadius.circular(InfernalRadius.pill),
          child: LinearProgressIndicator(
            value: details.percentageUsed / 100,
            minHeight: 10,
            backgroundColor: InfernalColors.surfaceVariant,
            valueColor: AlwaysStoppedAnimation<Color>(accent),
          ),
        ),
        const SizedBox(height: InfernalSpacing.sm),
        Wrap(
          spacing: InfernalSpacing.md,
          runSpacing: InfernalSpacing.xs,
          children: [
            Text(
              '${details.percentageLabel} used',
              style: const TextStyle(
                color: InfernalColors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              '${formatByteSize(details.remainingBytes)} remaining',
              style: const TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 13,
              ),
            ),
            if (details.reservedBytes > 0)
              Text(
                '${formatByteSize(details.reservedBytes)} reserved',
                style: const TextStyle(
                  color: InfernalColors.textMuted,
                  fontSize: 12,
                ),
              ),
          ],
        ),
        if (details.warningLevel != StorageWarningLevel.ok) ...[
          const SizedBox(height: InfernalSpacing.sm),
          _WarningBanner(
            color: accent,
            icon: details.warningLevel == StorageWarningLevel.full
                ? Icons.error_outline
                : Icons.warning_amber_rounded,
            message: _warningMessage(details),
          ),
        ],
        if (details.uploadsDisabled) ...[
          const SizedBox(height: InfernalSpacing.sm),
          const _WarningBanner(
            color: InfernalColors.error,
            icon: Icons.block,
            message: 'Uploads are disabled for this shop by a platform admin.',
          ),
        ],
        if (!details.breakdownMatchesUsage) ...[
          const SizedBox(height: InfernalSpacing.sm),
          _WarningBanner(
            color: InfernalColors.warning,
            icon: Icons.warning_amber_rounded,
            message:
                'Category rows differ from database-accounted finalized media '
                'by ${formatByteSize(details.breakdownDifferenceBytes)}. '
                'Run reconciliation to repair PostgreSQL accounting.',
          ),
        ],
        const SizedBox(height: InfernalSpacing.md),
        const _SubHeading('CATEGORY BREAKDOWN'),
        const SizedBox(height: InfernalSpacing.xs),
        if (details.mediaItemCount == 0)
          const Padding(
            padding: EdgeInsets.only(bottom: InfernalSpacing.xs),
            child: Text(
              'No finalized media stored yet.',
              style: TextStyle(color: InfernalColors.textMuted, fontSize: 12),
            ),
          ),
        for (final row in details.categories.rows)
          _CategoryRow(
            key: ValueKey('shop-storage-category-${row.label}'),
            row: row,
          ),
        const SizedBox(height: InfernalSpacing.xs),
        const Text(
          'Category rows show original file sizes; thumbnails are listed '
          'separately. Together they equal database-accounted finalized media.',
          style: TextStyle(color: InfernalColors.textMuted, fontSize: 11),
        ),
        const SizedBox(height: InfernalSpacing.md),
        _StatRow(
          key: const ValueKey('shop-storage-total-objects'),
          label: 'Total objects',
          value: '${details.storedObjectCount}',
          helper:
              '${details.mediaItemCount} media items + '
              '${details.thumbnailCount} thumbnails',
        ),
        _StatRow(
          key: const ValueKey('shop-storage-pending-uploads'),
          label: 'Pending uploads',
          value: '${details.pendingUploadCount}',
          helper:
              '${formatByteSize(details.reservedBytes)} reserved for active '
              'uploads; not finalized media',
        ),
        const SizedBox(height: InfernalSpacing.md),
        const _SubHeading('RECONCILIATION'),
        const SizedBox(height: InfernalSpacing.xs),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Last successful reconciliation',
                    style: TextStyle(
                      color: InfernalColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    lastSuccessful == null
                        ? 'Never'
                        : _formatDateTime(lastSuccessful),
                    style: const TextStyle(
                      color: InfernalColors.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: InfernalSpacing.sm),
            _StatusPill(
              key: const ValueKey('shop-storage-verification-pill'),
              label: isCurrent ? 'CURRENT' : 'OVERDUE',
              color: isCurrent
                  ? InfernalColors.success
                  : InfernalColors.warning,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          isCurrent
              ? 'Verification is current (last successful R2 check is within '
                    '${storageVerificationOverdueAfter.inDays} days).'
              : lastSuccessful == null
              ? 'Verification is overdue. No successful R2 reconciliation has '
                    'been recorded.'
              : 'Verification is overdue (last successful R2 check was more '
                    'than ${storageVerificationOverdueAfter.inDays} days ago).',
          style: const TextStyle(color: InfernalColors.textMuted, fontSize: 11),
        ),
        if (lastReport != null && !lastReport.isOk) ...[
          const SizedBox(height: InfernalSpacing.xs),
          Text(
            _attemptMessage(lastReport),
            style: const TextStyle(
              color: InfernalColors.warning,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: InfernalSpacing.sm),
        if (verified != null) ...[
          Wrap(
            spacing: InfernalSpacing.lg,
            runSpacing: InfernalSpacing.sm,
            children: [
              _DiscrepancyMetric(
                key: const ValueKey('shop-storage-missing-count'),
                label: 'MISSING',
                count: verified.missingTotal,
                color: verified.missingTotal > 0
                    ? InfernalColors.error
                    : InfernalColors.success,
              ),
              _DiscrepancyMetric(
                key: const ValueKey('shop-storage-orphaned-count'),
                label: 'ORPHANED',
                count: verified.orphanTotal,
                color: verified.orphanTotal > 0
                    ? InfernalColors.warning
                    : InfernalColors.success,
              ),
              _DiscrepancyMetric(
                key: const ValueKey('shop-storage-mismatch-count'),
                label: 'SIZE MISMATCHES',
                count: verified.sizeMismatchTotal,
                color: verified.sizeMismatchTotal > 0
                    ? InfernalColors.ember
                    : InfernalColors.success,
              ),
            ],
          ),
          if (!verified.hasDiscrepancies)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'No discrepancies found in the last successful R2 check.',
                style: TextStyle(color: InfernalColors.success, fontSize: 11),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'From the last successful R2 check'
                '${verifiedAt != null ? ' · ${_formatDateTime(verifiedAt)}' : ''}. '
                'Run reconciliation to review and clean up orphaned objects.',
                style: const TextStyle(
                  color: InfernalColors.textMuted,
                  fontSize: 11,
                ),
              ),
            ),
        ] else
          const Text(
            'No successful R2 verification yet. Run reconciliation to check '
            'stored objects against database accounting.',
            style: TextStyle(color: InfernalColors.textMuted, fontSize: 12),
          ),
        const SizedBox(height: InfernalSpacing.md),
        Wrap(
          spacing: InfernalSpacing.sm,
          runSpacing: InfernalSpacing.sm,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('shop-storage-refresh'),
              onPressed: busy == null ? onRefresh : null,
              icon: busy == 'refresh'
                  ? const _ButtonSpinner()
                  : const Icon(Icons.refresh, size: 16),
              label: const Text('REFRESH', maxLines: 1),
            ),
            OutlinedButton.icon(
              key: const ValueKey('shop-storage-reconcile'),
              onPressed: busy == null ? onReconcile : null,
              icon: busy == 'reconcile'
                  ? const _ButtonSpinner()
                  : const Icon(Icons.sync, size: 16),
              label: const Text('RECONCILE', maxLines: 1),
            ),
            OutlinedButton.icon(
              key: const ValueKey('shop-storage-view-results'),
              onPressed: busy == null && onViewResults != null
                  ? onViewResults
                  : null,
              icon: const Icon(Icons.fact_check_outlined, size: 16),
              label: const Text('VIEW RESULTS', maxLines: 1),
            ),
            OutlinedButton.icon(
              key: const ValueKey('shop-storage-change-quota'),
              onPressed: busy == null ? onEditQuota : null,
              icon: busy == 'quota'
                  ? const _ButtonSpinner()
                  : const Icon(Icons.tune, size: 16),
              label: const Text('CHANGE QUOTA', maxLines: 1),
            ),
          ],
        ),
        const SizedBox(height: InfernalSpacing.sm),
        const Text(
          'Pending reservations, temporary staging objects and orphaned objects '
          'are not counted as finalized media. Reconciliation only deletes '
          'orphaned objects after confirmation; finalized media and size '
          'mismatches are never deleted automatically.',
          style: TextStyle(color: InfernalColors.textMuted, fontSize: 11),
        ),
      ],
    );
  }
}

String _warningMessage(ShopStorageDetails details) =>
    switch (details.warningLevel) {
      StorageWarningLevel.ok => '',
      StorageWarningLevel.warning =>
        'Storage usage is ${details.percentageLabel} of the allocated quota '
            '(warning threshold: 80%).',
      StorageWarningLevel.critical =>
        'Storage usage is ${details.percentageLabel} of the allocated quota '
            '(critical threshold: 90%).',
      StorageWarningLevel.full =>
        'Storage is full (${details.percentageLabel} used). Additional uploads '
            'are blocked until stored media is deleted or a platform admin '
            'increases the quota.',
    };

Color _warningColor(StorageWarningLevel level) => switch (level) {
  StorageWarningLevel.full => InfernalColors.error,
  StorageWarningLevel.critical => InfernalColors.ember,
  StorageWarningLevel.warning => InfernalColors.warning,
  StorageWarningLevel.ok => InfernalColors.success,
};

String _attemptMessage(ShopReconciliationReport report) {
  final prefix = switch (report.storageCheck) {
    'list_failed' => 'Latest storage check failed',
    'skipped' => 'Latest storage check was skipped',
    _ => 'Latest storage check did not verify R2',
  };
  final warning = report.warning;
  if (warning != null && warning.isNotEmpty) return '$prefix: $warning';
  return '$prefix.';
}

String _formatDateTime(DateTime value) =>
    DateFormat('MMM d, y · h:mm a').format(value);

String _plainError(Object error) {
  final text = error.toString();
  if (text.startsWith('Exception: ')) return text.substring(11);
  return text;
}

String _formatGiB(int bytes) {
  final gib = bytes / _bytesPerGiB;
  if (gib == gib.roundToDouble()) return gib.toStringAsFixed(0);
  final text = gib.toStringAsFixed(2);
  return text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: InfernalColors.gold,
        fontSize: 11,
        fontWeight: FontWeight.bold,
        letterSpacing: 1.5,
      ),
    );
  }
}

class _SubHeading extends StatelessWidget {
  const _SubHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: InfernalColors.textMuted,
        fontSize: 10,
        fontWeight: FontWeight.bold,
        letterSpacing: 1.2,
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({super.key, required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(InfernalRadius.pill),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.bold,
          letterSpacing: 1,
        ),
      ),
    );
  }
}

class _WarningBanner extends StatelessWidget {
  const _WarningBanner({
    required this.color,
    required this.icon,
    required this.message,
  });

  final Color color;
  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(InfernalSpacing.sm),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(InfernalRadius.md),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: InfernalSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: color, fontSize: 12, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({super.key, required this.row});

  final ShopStorageCategoryRow row;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.label,
                  style: const TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
                Text(
                  row.countLabel,
                  style: const TextStyle(
                    color: InfernalColors.textMuted,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: InfernalSpacing.sm),
          Text(
            formatByteSize(row.bytes),
            maxLines: 1,
            softWrap: false,
            style: const TextStyle(
              color: InfernalColors.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({
    super.key,
    required this.label,
    required this.value,
    this.helper,
  });

  final String label;
  final String value;
  final String? helper;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
                if (helper != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Text(
                      helper!,
                      style: const TextStyle(
                        color: InfernalColors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: InfernalSpacing.sm),
          Text(
            value,
            maxLines: 1,
            softWrap: false,
            style: const TextStyle(
              color: InfernalColors.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _DiscrepancyMetric extends StatelessWidget {
  const _DiscrepancyMetric({
    super.key,
    required this.label,
    required this.count,
    required this.color,
  });

  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: InfernalColors.textMuted,
            fontSize: 10,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.1,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          '$count',
          style: TextStyle(
            color: color,
            fontSize: 15,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }
}

class _ButtonSpinner extends StatelessWidget {
  const _ButtonSpinner();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 14,
      height: 14,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
  }
}

class _ShopQuotaDialog extends StatefulWidget {
  const _ShopQuotaDialog({required this.shopName, required this.details});

  final String shopName;
  final ShopStorageDetails details;

  @override
  State<_ShopQuotaDialog> createState() => _ShopQuotaDialogState();
}

class _ShopQuotaDialogState extends State<_ShopQuotaDialog> {
  late final TextEditingController _controller;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: _formatGiB(widget.details.quotaBytes),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _next() {
    final parsed = double.tryParse(
      _controller.text.trim().replaceAll(',', '.'),
    );
    if (parsed == null || !parsed.isFinite || parsed <= 0) {
      setState(() => _validationError = 'Enter a positive number of GiB.');
      return;
    }
    final nextBytes = (parsed * _bytesPerGiB).round();
    if (nextBytes <= 0) {
      setState(() => _validationError = 'Quota must be at least 1 byte.');
      return;
    }
    if (nextBytes > _maxQuotaBytes) {
      setState(() => _validationError = 'Quota cannot exceed 1 PiB.');
      return;
    }
    if (nextBytes == widget.details.quotaBytes) {
      setState(() => _validationError = 'Enter a different quota.');
      return;
    }
    Navigator.pop(context, nextBytes);
  }

  @override
  Widget build(BuildContext context) {
    final details = widget.details;
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text(
        'CHANGE STORAGE QUOTA',
        style: TextStyle(letterSpacing: 1.5, fontSize: 16),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.shopName,
              style: const TextStyle(
                color: InfernalColors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Current quota: ${formatByteSize(details.quotaBytes)}\n'
              'Accounted usage: ${formatByteSize(details.usedBytes)}\n'
              'Reserved: ${formatByteSize(details.reservedBytes)}\n'
              'Remaining: ${formatByteSize(details.remainingBytes)}',
              style: const TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: InfernalSpacing.sm),
            const Text(
              'Storage quota in GiB (1 GiB = 1024 × 1024 × 1024 bytes). '
              'Changing the quota does not change stored media.',
              style: TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: InfernalSpacing.sm),
            TextField(
              key: const ValueKey('shop-storage-quota-input'),
              controller: _controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Quota (GiB)',
                errorText: _validationError,
                helperText:
                    'Current: ${formatByteSize(details.quotaBytes)} '
                    '(${details.quotaBytes} bytes)',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          key: const ValueKey('shop-storage-quota-continue'),
          onPressed: _next,
          child: const Text('CONTINUE'),
        ),
      ],
    );
  }
}

class _QuotaConfirmDialog extends StatelessWidget {
  const _QuotaConfirmDialog({
    required this.shopName,
    required this.details,
    required this.nextQuotaBytes,
  });

  final String shopName;
  final ShopStorageDetails details;
  final int nextQuotaBytes;

  @override
  Widget build(BuildContext context) {
    final committed = details.usedBytes + details.reservedBytes;
    final remaining = nextQuotaBytes > committed
        ? nextQuotaBytes - committed
        : 0;
    final belowCommitted = nextQuotaBytes < committed;
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text(
        'CONFIRM QUOTA CHANGE?',
        style: TextStyle(letterSpacing: 1.5, fontSize: 15),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              shopName,
              style: const TextStyle(
                color: InfernalColors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: InfernalSpacing.sm),
            _ResultRow(
              label: 'Current quota',
              value: formatByteSize(details.quotaBytes),
            ),
            _ResultRow(
              label: 'New quota',
              value: formatByteSize(nextQuotaBytes),
              valueColor: InfernalColors.gold,
            ),
            _ResultRow(
              label: 'Accounted usage',
              value: formatByteSize(details.usedBytes),
            ),
            _ResultRow(
              label: 'Reserved',
              value: formatByteSize(details.reservedBytes),
            ),
            _ResultRow(
              label: 'Remaining after change',
              value: formatByteSize(remaining),
            ),
            if (belowCommitted) ...[
              const SizedBox(height: InfernalSpacing.sm),
              const Text(
                'The new quota is below current accounted usage plus pending '
                'reservations. Additional uploads will be blocked until usage '
                'is reduced or the quota is increased.',
                style: TextStyle(
                  color: InfernalColors.warning,
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ],
            const SizedBox(height: InfernalSpacing.sm),
            const Text(
              'This updates the shop quota through the audited platform admin '
              'RPC. It does not modify stored media.',
              style: TextStyle(color: InfernalColors.textMuted, fontSize: 11),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          key: const ValueKey('shop-storage-confirm-quota'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('SAVE QUOTA'),
        ),
      ],
    );
  }
}

class _ReconcileResultDialog extends StatelessWidget {
  const _ReconcileResultDialog({
    required this.shopName,
    required this.report,
    required this.allowCleanup,
  });

  final String shopName;
  final ShopReconciliationReport report;
  final bool allowCleanup;

  @override
  Widget build(BuildContext context) {
    final checkLabel = switch (report.storageCheck) {
      'ok' => 'Storage listing OK',
      'list_failed' => 'Storage listing failed (database usage was repaired)',
      'skipped' => 'Skipped (storage provider not available)',
      _ => 'Check status not recorded',
    };
    final checkColor = report.isOk
        ? InfernalColors.success
        : report.isFailed
        ? InfernalColors.error
        : InfernalColors.warning;
    final canCleanup = allowCleanup && report.orphanTotal > 0;
    final noDiscrepancies =
        report.isOk &&
        report.missingTotal == 0 &&
        report.orphanTotal == 0 &&
        report.sizeMismatchTotal == 0;
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text(
        'RECONCILIATION RESULT',
        style: TextStyle(letterSpacing: 1.5, fontSize: 16),
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                shopName,
                style: const TextStyle(
                  color: InfernalColors.textPrimary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Storage check: $checkLabel',
                style: TextStyle(
                  color: checkColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (report.reconciledAt != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    _formatDateTime(report.reconciledAt!),
                    style: const TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 11,
                    ),
                  ),
                ),
              if (report.warning != null && report.warning!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    report.warning!,
                    style: const TextStyle(
                      color: InfernalColors.warning,
                      fontSize: 12,
                    ),
                  ),
                ),
              const SizedBox(height: InfernalSpacing.sm),
              _ResultRow(
                label: 'Objects inspected',
                value: '${report.checkedObjectCount}',
              ),
              _ResultRow(
                label: 'Total actual bytes',
                value: report.totalActualBytes == null
                    ? 'Not available'
                    : formatByteSize(report.totalActualBytes!),
                valueColor: report.totalActualBytes == null
                    ? InfernalColors.textMuted
                    : null,
              ),
              _ResultRow(
                label: 'Database-accounted bytes',
                value: report.usedAfterBytes == null
                    ? 'Not available'
                    : _accountedValue(report),
              ),
              _ResultRow(
                label: 'Missing objects',
                value: '${report.missingTotal}',
                valueColor: report.missingTotal > 0
                    ? InfernalColors.error
                    : InfernalColors.success,
              ),
              _ResultRow(
                label: 'Orphaned objects',
                value: '${report.orphanTotal}',
                valueColor: report.orphanTotal > 0
                    ? InfernalColors.warning
                    : InfernalColors.success,
              ),
              _ResultRow(
                label: 'Size mismatches',
                value: '${report.sizeMismatchTotal}',
                valueColor: report.sizeMismatchTotal > 0
                    ? InfernalColors.ember
                    : InfernalColors.success,
              ),
              _ResultRow(
                label: 'Expired upload sessions cleaned up',
                value: '${report.expiredSessions}',
              ),
              _ResultRow(
                label: 'Cleanup failures',
                value: '${report.failedCleanupTotal}',
                valueColor: report.failedCleanupTotal > 0
                    ? InfernalColors.error
                    : InfernalColors.success,
              ),
              if (report.cleanedTotal > 0)
                _ResultRow(
                  label: 'Cleaned orphaned objects',
                  value: '${report.cleanedTotal}',
                  valueColor: InfernalColors.success,
                ),
              if (report.reservedAfterBytes != null)
                _ResultRow(
                  label: 'Reserved bytes after',
                  value: formatByteSize(report.reservedAfterBytes!),
                ),
              if (report.sizeMismatchTotal > 0) ...[
                const SizedBox(height: InfernalSpacing.sm),
                const _ResultSectionLabel('SIZE MISMATCHES'),
                const SizedBox(height: 4),
                if (report.sizeMismatches.isEmpty)
                  _KeyList(
                    keys: report.sizeMismatchObjectKeys,
                    totalCount: report.sizeMismatchTotal,
                  )
                else
                  _MismatchList(report: report),
              ],
              if (report.orphanTotal > 0) ...[
                const SizedBox(height: InfernalSpacing.sm),
                const _ResultSectionLabel('ORPHANED OBJECT KEYS'),
                const SizedBox(height: 4),
                _KeyList(
                  keys: report.orphanObjectKeys,
                  totalCount: report.orphanTotal,
                ),
              ],
              if (report.missingTotal > 0) ...[
                const SizedBox(height: InfernalSpacing.sm),
                const _ResultSectionLabel(
                  'MISSING OBJECT KEYS (database rows without a stored file)',
                ),
                const SizedBox(height: 4),
                _KeyList(
                  keys: report.missingObjectKeys,
                  totalCount: report.missingTotal,
                ),
              ],
              if (report.cleanedTotal > 0) ...[
                const SizedBox(height: InfernalSpacing.sm),
                const _ResultSectionLabel('CLEANED OBJECT KEYS'),
                const SizedBox(height: 4),
                _KeyList(
                  keys: report.cleanedObjectKeys,
                  totalCount: report.cleanedTotal,
                ),
              ],
              if (report.failedCleanupTotal > 0) ...[
                const SizedBox(height: InfernalSpacing.sm),
                const _ResultSectionLabel('FAILED CLEANUP KEYS'),
                const SizedBox(height: 4),
                _KeyList(
                  keys: report.failedCleanupObjectKeys,
                  totalCount: report.failedCleanupTotal,
                ),
              ],
              if (noDiscrepancies)
                const Padding(
                  padding: EdgeInsets.only(top: InfernalSpacing.sm),
                  child: Text(
                    'No missing, orphaned or size-mismatched objects found.',
                    style: TextStyle(
                      color: InfernalColors.success,
                      fontSize: 13,
                    ),
                  ),
                ),
              if (!report.isOk)
                const Padding(
                  padding: EdgeInsets.only(top: InfernalSpacing.sm),
                  child: Text(
                    'R2 objects were not fully verified. Database usage was '
                    'still checked and repaired where possible.',
                    style: TextStyle(
                      color: InfernalColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ),
              if (canCleanup)
                const Padding(
                  padding: EdgeInsets.only(top: InfernalSpacing.sm),
                  child: Text(
                    'Deleting orphaned objects requires confirmation. Active '
                    'uploads and finalized media are never deleted; size '
                    'mismatches are only reported.',
                    style: TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 11,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CLOSE'),
        ),
        if (canCleanup)
          ElevatedButton(
            key: const ValueKey('shop-storage-cleanup-orphans'),
            style: ElevatedButton.styleFrom(
              backgroundColor: InfernalColors.warning,
            ),
            onPressed: () =>
                Navigator.pop(context, _ReconcileDialogAction.cleanup),
            child: const Text('DELETE ORPHANS', maxLines: 1),
          ),
      ],
    );
  }
}

String _accountedValue(ShopReconciliationReport report) {
  final after = formatByteSize(report.usedAfterBytes!);
  final before = report.usedBeforeBytes;
  if (before != null && before != report.usedAfterBytes) {
    return '$after (was ${formatByteSize(before)})';
  }
  return after;
}

class _ResultSectionLabel extends StatelessWidget {
  const _ResultSectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: InfernalColors.textMuted,
        fontSize: 10,
        fontWeight: FontWeight.bold,
        letterSpacing: 1.1,
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.label, required this.value, this.valueColor});

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 3,
            child: Text(
              label.toUpperCase(),
              style: const TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.1,
              ),
            ),
          ),
          const SizedBox(width: InfernalSpacing.sm),
          Expanded(
            flex: 2,
            child: Text(
              value,
              style: TextStyle(
                color: valueColor ?? InfernalColors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MismatchList extends StatelessWidget {
  const _MismatchList({required this.report});

  final ShopReconciliationReport report;

  @override
  Widget build(BuildContext context) {
    final shown = report.sizeMismatches.take(12).toList();
    final remaining = report.sizeMismatchTotal - shown.length;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(InfernalSpacing.sm),
      decoration: BoxDecoration(
        color: InfernalColors.surfaceVariant,
        borderRadius: BorderRadius.circular(InfernalRadius.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final mismatch in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    mismatch.key,
                    style: const TextStyle(
                      color: InfernalColors.textSecondary,
                      fontSize: 11,
                      fontFamily: 'monospace',
                    ),
                  ),
                  Text(
                    'Stored ${formatByteSize(mismatch.storedBytes)} · '
                    'Recorded ${formatByteSize(mismatch.recordedBytes)}',
                    style: const TextStyle(
                      color: InfernalColors.ember,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          if (remaining > 0)
            Text(
              '+ $remaining more',
              style: const TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 11,
              ),
            ),
        ],
      ),
    );
  }
}

class _KeyList extends StatelessWidget {
  const _KeyList({required this.keys, this.totalCount});

  final List<String> keys;
  final int? totalCount;

  @override
  Widget build(BuildContext context) {
    final shown = keys.take(12).toList();
    final total = totalCount ?? keys.length;
    final remaining = total - shown.length;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(InfernalSpacing.sm),
      decoration: BoxDecoration(
        color: InfernalColors.surfaceVariant,
        borderRadius: BorderRadius.circular(InfernalRadius.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final key in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                key,
                style: const TextStyle(
                  color: InfernalColors.textSecondary,
                  fontSize: 11,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          if (remaining > 0)
            Text(
              '+ $remaining more',
              style: const TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 11,
              ),
            ),
          if (shown.isEmpty)
            const Text(
              'Key list not recorded in this audit entry.',
              style: TextStyle(color: InfernalColors.textMuted, fontSize: 11),
            ),
        ],
      ),
    );
  }
}
