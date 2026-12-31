import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/enums.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/byte_size_format.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../../media/domain/media_models.dart' show StorageWarningLevel;
import '../data/storage_admin_providers.dart';

const int _bytesPerGiB = 1073741824;
const int _maxQuotaBytes = 1125899906842624; // 1 PiB

/// Platform-admin storage management: usage and quota per shop, warning
/// thresholds, failed/orphaned upload review, quota changes, upload toggles and
/// usage reconciliation. Ordinary shop users never reach this screen (the page
/// shows ACCESS DENIED and the RPCs reject non-platform-admin callers).
class StorageManagementPage extends ConsumerStatefulWidget {
  const StorageManagementPage({super.key});

  @override
  ConsumerState<StorageManagementPage> createState() =>
      _StorageManagementPageState();
}

class _StorageManagementPageState extends ConsumerState<StorageManagementPage> {
  String? _busyShopId;
  bool _reconcileBusy = false;

  Future<void> _refresh() async {
    ref.invalidate(storageAdminSnapshotProvider);
    try {
      await ref.read(storageAdminSnapshotProvider.future);
    } catch (_) {
      // The provider keeps its error state and the page shows it with RETRY.
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _runAction(
    String shopId,
    Future<void> Function() action,
    String successMessage,
  ) async {
    if (_busyShopId != null) return;
    setState(() => _busyShopId = shopId);
    try {
      await action();
      if (!mounted) return;
      _snack(successMessage);
      await _refresh();
    } catch (error) {
      if (mounted) _snack('Action failed: ${_errorText(error)}');
    } finally {
      if (mounted) setState(() => _busyShopId = null);
    }
  }

  Future<void> _editQuota(ShopStorageSummary shop) async {
    final bytes = await showDialog<int>(
      context: context,
      builder: (_) => _QuotaDialog(shop: shop),
    );
    if (bytes == null || !mounted) return;
    final actions = ref.read(storageAdminActionsProvider);
    await _runAction(
      shop.orgId,
      () => actions.setQuota(shop.orgId, bytes),
      'Storage quota for ${shop.shopName} set to ${formatByteSize(bytes)}.',
    );
  }

  Future<void> _toggleUploads(ShopStorageSummary shop) async {
    final disabling = !shop.uploadsDisabled;
    if (disabling) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: InfernalColors.surface,
          title: Text(
            'DISABLE UPLOADS · ${shop.shopName}'.toUpperCase(),
            style: const TextStyle(
              color: InfernalColors.error,
              letterSpacing: 1.5,
              fontSize: 15,
            ),
          ),
          content: const Text(
            'Shop members will not be able to upload new media until uploads are enabled again. Existing photos stay available and can still be viewed and deleted.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              key: const ValueKey('confirm-disable-uploads'),
              style: ElevatedButton.styleFrom(
                backgroundColor: InfernalColors.error,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('DISABLE'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    final actions = ref.read(storageAdminActionsProvider);
    await _runAction(
      shop.orgId,
      () => actions.setUploadsDisabled(shop.orgId, disabling),
      disabling
          ? 'Uploads disabled for ${shop.shopName}.'
          : 'Uploads enabled for ${shop.shopName}.',
    );
  }

  Future<void> _reconcile(
    ShopStorageSummary shop, {
    bool cleanupOrphans = false,
  }) async {
    if (_reconcileBusy) return;
    setState(() {
      _reconcileBusy = true;
      _busyShopId = shop.orgId;
    });
    final StorageReconcileResult result;
    try {
      result = await ref
          .read(storageAdminActionsProvider)
          .reconcile(shop.orgId, cleanupOrphans: cleanupOrphans);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _reconcileBusy = false;
        _busyShopId = null;
      });
      _snack('Reconcile failed: ${_errorText(error)}');
      return;
    }
    if (!mounted) return;
    // Stop the spinner before showing the result dialog so the page behind it
    // is idle while the admin reads the report.
    setState(() {
      _reconcileBusy = false;
      _busyShopId = null;
    });
    final shouldCleanup = await _showReconcileResult(
      shop,
      result,
      cleanupOrphans,
    );
    if (!mounted) return;
    await _refresh();
    if (shouldCleanup == true && mounted) {
      final confirmed = await _confirmOrphanCleanup(shop, result);
      if (confirmed == true && mounted) {
        await _reconcile(shop, cleanupOrphans: true);
      }
    }
  }

  Future<bool?> _confirmOrphanCleanup(
    ShopStorageSummary shop,
    StorageReconcileResult result,
  ) {
    final count = result.orphanObjectKeys.length;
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
          'Delete $count orphaned R2 $noun for ${shop.shopName}?\n\n'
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
            key: const ValueKey('confirm-cleanup-orphans'),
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

  Future<bool?> _showReconcileResult(
    ShopStorageSummary shop,
    StorageReconcileResult result,
    bool cleanedAlready,
  ) {
    final checkLabel = switch (result.storageCheck) {
      'ok' => 'Storage listing OK',
      'list_failed' =>
        'Storage listing FAILED (database usage was still repaired)',
      _ => 'Skipped (storage provider not available)',
    };
    final checkOk = result.storageCheck == 'ok';
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: Text(
          'RECONCILE · ${shop.shopName}'.toUpperCase(),
          style: const TextStyle(letterSpacing: 1.5, fontSize: 16),
        ),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ResultRow(label: 'Storage check', value: checkLabel),
                if (result.warning != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 4),
                    child: Text(
                      result.warning!,
                      style: const TextStyle(
                        color: InfernalColors.warning,
                        fontSize: 12,
                      ),
                    ),
                  ),
                _ResultRow(
                  label: 'Expired sessions',
                  value: '${result.expiredSessions}',
                ),
                _ResultRow(
                  label: 'Used',
                  value:
                      '${formatByteSize(result.usedBeforeBytes)} → ${formatByteSize(result.usedAfterBytes)}',
                ),
                _ResultRow(
                  label: 'Reserved',
                  value:
                      '${formatByteSize(result.reservedBeforeBytes)} → ${formatByteSize(result.reservedAfterBytes)}',
                ),
                _ResultRow(
                  label: 'Checked objects',
                  value: '${result.checkedObjectCount}',
                ),
                _ResultRow(
                  label: 'Total actual bytes',
                  value: result.totalActualBytes == null
                      ? 'Not available'
                      : formatByteSize(result.totalActualBytes!),
                ),
                _ResultRow(
                  label: 'Orphaned objects',
                  value: checkOk
                      ? '${result.orphanObjectKeys.length}'
                      : 'Not checked',
                  valueColor: !checkOk
                      ? InfernalColors.textMuted
                      : result.orphanObjectKeys.isEmpty
                      ? InfernalColors.success
                      : InfernalColors.warning,
                ),
                _ResultRow(
                  label: 'Missing objects',
                  value: checkOk
                      ? '${result.missingObjectKeys.length}'
                      : 'Not checked',
                  valueColor: !checkOk
                      ? InfernalColors.textMuted
                      : result.missingObjectKeys.isEmpty
                      ? InfernalColors.success
                      : InfernalColors.error,
                ),
                _ResultRow(
                  label: 'Size mismatches',
                  value: checkOk
                      ? '${result.sizeMismatchObjectKeys.length}'
                      : 'Not checked',
                  valueColor: !checkOk
                      ? InfernalColors.textMuted
                      : result.sizeMismatchObjectKeys.isEmpty
                      ? InfernalColors.success
                      : InfernalColors.warning,
                ),
                if (cleanedAlready) ...[
                  _ResultRow(
                    label: 'Cleaned orphans',
                    value: '${result.cleanedObjectKeys.length}',
                    valueColor: InfernalColors.success,
                  ),
                  if (result.failedCleanupObjectKeys.isNotEmpty)
                    _ResultRow(
                      label: 'Failed cleanup',
                      value: '${result.failedCleanupObjectKeys.length}',
                      valueColor: InfernalColors.error,
                    ),
                ],
                if (result.orphanObjectKeys.isNotEmpty) ...[
                  const SizedBox(height: InfernalSpacing.sm),
                  const Text(
                    'ORPHANED OBJECT KEYS',
                    style: TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  _KeyList(keys: result.orphanObjectKeys),
                ],
                if (result.missingObjectKeys.isNotEmpty) ...[
                  const SizedBox(height: InfernalSpacing.sm),
                  const Text(
                    'MISSING OBJECT KEYS (database rows without a stored file)',
                    style: TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  _KeyList(keys: result.missingObjectKeys),
                ],
                if (result.sizeMismatches.isNotEmpty) ...[
                  const SizedBox(height: InfernalSpacing.sm),
                  const Text(
                    'SIZE MISMATCHES (stored vs recorded bytes)',
                    style: TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final mismatch in result.sizeMismatches)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text(
                        '${mismatch.key} — stored '
                        '${formatByteSize(mismatch.storedBytes)}, recorded '
                        '${formatByteSize(mismatch.recordedBytes)}',
                        style: const TextStyle(
                          color: InfernalColors.warning,
                          fontSize: 11,
                        ),
                      ),
                    ),
                ] else if (result.sizeMismatchObjectKeys.isNotEmpty) ...[
                  const SizedBox(height: InfernalSpacing.sm),
                  const Text(
                    'SIZE MISMATCH KEYS',
                    style: TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  _KeyList(keys: result.sizeMismatchObjectKeys),
                ],
                if (cleanedAlready && result.cleanedObjectKeys.isNotEmpty) ...[
                  const SizedBox(height: InfernalSpacing.sm),
                  const Text(
                    'CLEANED OBJECT KEYS',
                    style: TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  _KeyList(keys: result.cleanedObjectKeys),
                ],
                if (!checkOk)
                  const Padding(
                    padding: EdgeInsets.only(top: InfernalSpacing.sm),
                    child: Text(
                      'Storage listing did not complete, so stored objects were not compared.',
                      style: TextStyle(
                        color: InfernalColors.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                  )
                else if (result.orphanObjectKeys.isEmpty &&
                    result.missingObjectKeys.isEmpty &&
                    result.sizeMismatchObjectKeys.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: InfernalSpacing.sm),
                    child: Text(
                      'No orphaned, missing or mismatched objects found. Database usage matches storage.',
                      style: TextStyle(
                        color: InfernalColors.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CLOSE'),
          ),
          if (!cleanedAlready && result.orphanObjectKeys.isNotEmpty)
            ElevatedButton(
              key: const ValueKey('cleanup-orphans-button'),
              style: ElevatedButton.styleFrom(
                backgroundColor: InfernalColors.warning,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('CLEAN UP ORPHANS'),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authServiceProvider).value;
    final isPlatformAdmin =
        authState?.maybeWhen(
          authenticated: (user) => user.role == UserRole.su,
          orElse: () => false,
        ) ??
        false;

    if (!isPlatformAdmin) {
      return const Scaffold(
        backgroundColor: InfernalColors.background,
        body: Center(
          child: Text(
            'ACCESS DENIED: PLATFORM ADMIN ONLY',
            style: TextStyle(color: InfernalColors.error, letterSpacing: 2),
          ),
        ),
      );
    }

    final snapshotAsync = ref.watch(storageAdminSnapshotProvider);
    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(
          'STORAGE MANAGEMENT',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            color: InfernalColors.blood,
            letterSpacing: 3,
            fontWeight: FontWeight.bold,
          ),
        ),
        centerTitle: false,
        backgroundColor: InfernalColors.surface,
        elevation: 0,
        leading: MediaQuery.sizeOf(context).width < 800
            ? IconButton(
                icon: const Icon(Icons.menu),
                tooltip: 'Open menu',
                onPressed: () => Scaffold.of(context).openDrawer(),
              )
            : null,
        actions: [
          IconButton(
            key: const ValueKey('storage-admin-refresh'),
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh storage data',
            onPressed: _refresh,
          ),
        ],
      ),
      body: snapshotAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => ListView(
          padding: const EdgeInsets.all(InfernalSpacing.md),
          children: [
            NeonPlate(
              color: InfernalColors.error,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'COULD NOT LOAD STORAGE DATA',
                    style: TextStyle(
                      color: InfernalColors.error,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.5,
                    ),
                  ),
                  const SizedBox(height: InfernalSpacing.sm),
                  Text(
                    _errorText(error),
                    style: const TextStyle(color: InfernalColors.textSecondary),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _refresh,
                      child: const Text('RETRY'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        data: (snapshot) => !snapshot.schemaAvailable
            ? ListView(
                padding: const EdgeInsets.all(InfernalSpacing.md),
                children: [
                  NeonPlate(
                    color: InfernalColors.textMuted,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'R2 STORAGE NOT ENABLED',
                          style: TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.5,
                          ),
                        ),
                        const SizedBox(height: InfernalSpacing.sm),
                        Text(
                          snapshot.unavailableReason ??
                              defaultStorageSchemaUnavailableMessage,
                          style: const TextStyle(
                            color: InfernalColors.textSecondary,
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: _refresh,
                            child: const Text('RETRY'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              )
            : RefreshIndicator(
          color: InfernalColors.blood,
          backgroundColor: InfernalColors.surface,
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(InfernalSpacing.md),
            children: [
              _OverviewCard(snapshot: snapshot),
              if (snapshot.shopsWithWarnings.isNotEmpty) ...[
                const SizedBox(height: InfernalSpacing.md),
                _WarningsCard(shops: snapshot.shopsWithWarnings),
              ],
              const SizedBox(height: InfernalSpacing.lg),
              const _SectionTitle(
                title: 'SHOPS',
                icon: Icons.storefront_outlined,
              ),
              const SizedBox(height: InfernalSpacing.sm),
              if (snapshot.shops.isEmpty)
                const _EmptyCard(
                  message: 'No shops exist on this platform yet.',
                )
              else
                ...snapshot.shops.map(
                  (shop) => Padding(
                    padding: const EdgeInsets.only(bottom: InfernalSpacing.md),
                    child: _ShopStorageCard(
                      shop: shop,
                      busy: _busyShopId == shop.orgId,
                      reconcileSpinner:
                          _reconcileBusy && _busyShopId == shop.orgId,
                      onEditQuota: () => _editQuota(shop),
                      onToggleUploads: () => _toggleUploads(shop),
                      onReconcile: () => _reconcile(shop),
                    ),
                  ),
                ),
              const SizedBox(height: InfernalSpacing.md),
              const _SectionTitle(
                title: 'FAILED & STALLED UPLOADS',
                icon: Icons.report_problem_outlined,
              ),
              const SizedBox(height: InfernalSpacing.sm),
              _FailedUploadsCard(
                uploads: snapshot.failedUploads,
                shopNameFor: snapshot.shopNameFor,
              ),
              const SizedBox(height: InfernalSpacing.lg),
              const _SectionTitle(
                title: 'UPLOAD ACTIVITY',
                icon: Icons.history,
              ),
              const SizedBox(height: InfernalSpacing.sm),
              _ActivityCard(
                entries: snapshot.activity,
                shopNameFor: snapshot.shopNameFor,
              ),
              const SizedBox(height: 100),
            ],
          ),
        ),
      ),
    );
  }
}

String _formatGiB(int bytes) {
  final gib = bytes / _bytesPerGiB;
  if (gib == gib.roundToDouble()) return gib.toStringAsFixed(0);
  return gib.toStringAsFixed(2);
}

String _formatDateTime(DateTime? value) {
  if (value == null) return 'Never';
  return DateFormat('MMM d, y · h:mm a').format(value);
}

String _errorText(Object error) {
  final text = error.toString();
  if (text.startsWith('Exception: ')) return text.substring(11);
  return text;
}

Color _warningColor(StorageWarningLevel level) => switch (level) {
  StorageWarningLevel.full => InfernalColors.error,
  StorageWarningLevel.critical => InfernalColors.ember,
  StorageWarningLevel.warning => InfernalColors.warning,
  StorageWarningLevel.ok => InfernalColors.success,
};

/// Owns the quota text controller so it is disposed only after the dialog's
/// exit animation finishes.
class _QuotaDialog extends StatefulWidget {
  const _QuotaDialog({required this.shop});

  final ShopStorageSummary shop;

  @override
  State<_QuotaDialog> createState() => _QuotaDialogState();
}

class _QuotaDialogState extends State<_QuotaDialog> {
  late final TextEditingController _controller;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: _formatGiB(widget.shop.quotaBytes),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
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
    if (nextBytes == widget.shop.quotaBytes) {
      setState(() => _validationError = 'Enter a different quota.');
      return;
    }
    Navigator.pop(context, nextBytes);
  }

  @override
  Widget build(BuildContext context) {
    final shop = widget.shop;
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: Text(
        'QUOTA · ${shop.shopName}'.toUpperCase(),
        style: const TextStyle(letterSpacing: 1.5, fontSize: 16),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Storage quota in GiB (1 GiB = 1024 × 1024 × 1024 bytes).',
            style: TextStyle(color: InfernalColors.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: InfernalSpacing.sm),
          TextField(
            key: const ValueKey('quota-input'),
            controller: _controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Quota (GiB)',
              errorText: _validationError,
              helperText:
                  'Current: ${formatByteSize(shop.quotaBytes)} (${shop.quotaBytes} bytes)',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          key: const ValueKey('quota-save-button'),
          onPressed: _save,
          child: const Text('SAVE'),
        ),
      ],
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({required this.snapshot});

  final StorageAdminSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final totalRemaining =
        (snapshot.totalQuotaBytes -
                snapshot.totalUsedBytes -
                snapshot.totalReservedBytes)
            .clamp(0, snapshot.totalQuotaBytes);
    return NeonPlate(
      color: InfernalColors.arcane,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.storage_outlined,
                color: InfernalColors.arcane,
                size: 20,
              ),
              const SizedBox(width: InfernalSpacing.sm),
              const Expanded(
                child: Text(
                  'STORAGE OVERVIEW',
                  style: TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5,
                  ),
                ),
              ),
              Text(
                '${snapshot.activeShopCount} of ${snapshot.maxActiveShops} shops',
                style: const TextStyle(
                  color: InfernalColors.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: InfernalSpacing.md),
          ClipRRect(
            borderRadius: BorderRadius.circular(InfernalRadius.pill),
            child: LinearProgressIndicator(
              value: snapshot.percentageUsed / 100,
              minHeight: 10,
              backgroundColor: InfernalColors.surfaceVariant,
              valueColor: AlwaysStoppedAnimation<Color>(
                snapshot.percentageUsed >= 90
                    ? InfernalColors.ember
                    : snapshot.percentageUsed >= 80
                    ? InfernalColors.warning
                    : InfernalColors.success,
              ),
            ),
          ),
          const SizedBox(height: InfernalSpacing.md),
          Wrap(
            spacing: InfernalSpacing.lg,
            runSpacing: InfernalSpacing.sm,
            children: [
              _AdminMetric(
                label: 'TOTAL USED',
                value: formatByteSize(snapshot.totalUsedBytes),
              ),
              _AdminMetric(
                label: 'TOTAL QUOTA',
                value: formatByteSize(snapshot.totalQuotaBytes),
              ),
              _AdminMetric(
                label: 'PERCENTAGE',
                value: snapshot.percentageLabel,
              ),
              _AdminMetric(
                label: 'REMAINING',
                value: formatByteSize(totalRemaining),
              ),
              _AdminMetric(
                label: 'RESERVED',
                value: formatByteSize(snapshot.totalReservedBytes),
              ),
              _AdminMetric(
                label: 'MEDIA OBJECTS',
                value: '${snapshot.totalObjectCount}',
              ),
              _AdminMetric(
                label: 'DEFAULT SHOP QUOTA',
                value: formatByteSize(snapshot.initialStorageQuotaBytes),
              ),
            ],
          ),
          if (snapshot.maxActiveShops > 0 &&
              snapshot.activeShopCount >= snapshot.maxActiveShops) ...[
            const SizedBox(height: InfernalSpacing.sm),
            const Text(
              'The active shop limit is reached. New shops cannot be created until a platform admin raises max_active_shops (platform_update_platform_settings).',
              style: TextStyle(color: InfernalColors.warning, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

class _WarningsCard extends StatelessWidget {
  const _WarningsCard({required this.shops});

  final List<ShopStorageSummary> shops;

  @override
  Widget build(BuildContext context) {
    return NeonPlate(
      color: InfernalColors.warning,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                color: InfernalColors.warning,
                size: 20,
              ),
              const SizedBox(width: InfernalSpacing.sm),
              const Expanded(
                child: Text(
                  'STORAGE WARNINGS',
                  style: TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: InfernalSpacing.sm),
          for (final shop in shops)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      shop.shopName,
                      style: const TextStyle(
                        color: InfernalColors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    '${shop.warningLevel.label} (${shop.percentageLabel}) · ${formatByteSize(shop.remainingBytes)} left',
                    style: TextStyle(
                      color: _warningColor(shop.warningLevel),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ShopStorageCard extends StatelessWidget {
  const _ShopStorageCard({
    required this.shop,
    required this.busy,
    required this.reconcileSpinner,
    required this.onEditQuota,
    required this.onToggleUploads,
    required this.onReconcile,
  });

  final ShopStorageSummary shop;
  final bool busy;
  final bool reconcileSpinner;
  final VoidCallback onEditQuota;
  final VoidCallback onToggleUploads;
  final VoidCallback onReconcile;

  @override
  Widget build(BuildContext context) {
    final accent = _warningColor(shop.warningLevel);
    return NeonPlate(
      color: accent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.storefront,
                color: InfernalColors.textSecondary,
                size: 20,
              ),
              const SizedBox(width: InfernalSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      shop.shopName,
                      style: const TextStyle(
                        color: InfernalColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      shop.orgId,
                      style: const TextStyle(
                        color: InfernalColors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              if (shop.uploadsDisabled)
                const _Pill(
                  label: 'UPLOADS DISABLED',
                  color: InfernalColors.error,
                ),
              const SizedBox(width: InfernalSpacing.xs),
              _Pill(
                label:
                    '${shop.warningLevel.label.toUpperCase()} · ${shop.percentageLabel}',
                color: accent,
              ),
            ],
          ),
          const SizedBox(height: InfernalSpacing.md),
          ClipRRect(
            borderRadius: BorderRadius.circular(InfernalRadius.pill),
            child: LinearProgressIndicator(
              value: shop.percentageUsed / 100,
              minHeight: 8,
              backgroundColor: InfernalColors.surfaceVariant,
              valueColor: AlwaysStoppedAnimation<Color>(accent),
            ),
          ),
          const SizedBox(height: InfernalSpacing.md),
          Wrap(
            spacing: InfernalSpacing.lg,
            runSpacing: InfernalSpacing.sm,
            children: [
              _AdminMetric(
                label: 'USED',
                value: formatByteSize(shop.usedBytes),
              ),
              _AdminMetric(
                label: 'QUOTA',
                value: formatByteSize(shop.quotaBytes),
              ),
              _AdminMetric(label: 'PERCENTAGE', value: shop.percentageLabel),
              _AdminMetric(
                label: 'REMAINING',
                value: formatByteSize(shop.remainingBytes),
              ),
              _AdminMetric(
                label: 'RESERVED',
                value: formatByteSize(shop.reservedBytes),
              ),
              _AdminMetric(
                label: 'MEDIA OBJECTS',
                value: '${shop.objectCount}',
              ),
              _AdminMetric(
                label: 'FAILED UPLOADS',
                value: '${shop.failedUploadCount}',
              ),
              _AdminMetric(
                label: 'PROVIDER',
                value: shop.providerActive
                    ? shop.providerType.label
                    : '${shop.providerType.label} (not active)',
              ),
              _AdminMetric(
                label: 'LAST RECONCILED',
                value: _formatDateTime(shop.lastReconciledAt),
              ),
            ],
          ),
          if (shop.lastReconcileAt != null) ...[
            const SizedBox(height: InfernalSpacing.sm),
            Text(
              'Last storage check (${_formatDateTime(shop.lastReconcileAt)}): '
              '${shop.lastOrphanCount} orphaned, ${shop.lastMissingCount} missing, '
              '${shop.lastCleanedCount} cleaned.',
              style: TextStyle(
                color: shop.lastOrphanCount > 0 || shop.lastMissingCount > 0
                    ? InfernalColors.warning
                    : InfernalColors.textMuted,
                fontSize: 12,
              ),
            ),
          ],
          const SizedBox(height: InfernalSpacing.md),
          Wrap(
            spacing: InfernalSpacing.sm,
            runSpacing: InfernalSpacing.sm,
            children: [
              OutlinedButton.icon(
                key: ValueKey('storage-quota-button-${shop.orgId}'),
                onPressed: busy ? null : onEditQuota,
                icon: const Icon(Icons.tune, size: 16),
                label: const Text('EDIT QUOTA'),
              ),
              OutlinedButton.icon(
                key: ValueKey('storage-uploads-toggle-${shop.orgId}'),
                onPressed: busy ? null : onToggleUploads,
                icon: Icon(
                  shop.uploadsDisabled
                      ? Icons.cloud_done_outlined
                      : Icons.block,
                  size: 16,
                ),
                label: Text(
                  shop.uploadsDisabled ? 'ENABLE UPLOADS' : 'DISABLE UPLOADS',
                ),
              ),
              OutlinedButton.icon(
                key: ValueKey('storage-reconcile-button-${shop.orgId}'),
                onPressed: busy ? null : onReconcile,
                icon: reconcileSpinner
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync, size: 16),
                label: const Text('RECONCILE'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FailedUploadsCard extends StatelessWidget {
  const _FailedUploadsCard({required this.uploads, required this.shopNameFor});

  final List<FailedUploadSummary> uploads;
  final String Function(String orgId) shopNameFor;

  @override
  Widget build(BuildContext context) {
    return NeonPlate(
      color: InfernalColors.ember,
      child: uploads.isEmpty
          ? const Text(
              'No failed, expired or cancelled upload sessions.',
              style: TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 13,
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final upload in uploads)
                  Container(
                    margin: const EdgeInsets.only(bottom: InfernalSpacing.sm),
                    padding: const EdgeInsets.all(InfernalSpacing.sm),
                    decoration: BoxDecoration(
                      color: InfernalColors.surfaceVariant,
                      borderRadius: BorderRadius.circular(InfernalRadius.md),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          upload.status == 'expired'
                              ? Icons.timer_off_outlined
                              : upload.status == 'cancelled'
                              ? Icons.cancel_outlined
                              : Icons.error_outline,
                          color: upload.status == 'failed'
                              ? InfernalColors.error
                              : InfernalColors.textMuted,
                          size: 20,
                        ),
                        const SizedBox(width: InfernalSpacing.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      upload.originalFilename,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: InfernalColors.textPrimary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  _Pill(
                                    label: upload.statusLabel,
                                    color: upload.status == 'failed'
                                        ? InfernalColors.error
                                        : InfernalColors.textMuted,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${shopNameFor(upload.orgId)} · ${upload.mediaCategory.replaceAll('_', ' ')} · '
                                '${formatByteSize(upload.expectedSizeBytes)}',
                                style: const TextStyle(
                                  color: InfernalColors.textMuted,
                                  fontSize: 12,
                                ),
                              ),
                              if (upload.failureReason != null &&
                                  upload.failureReason!.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  upload.failureReason!,
                                  style: const TextStyle(
                                    color: InfernalColors.textSecondary,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 2),
                              Text(
                                _formatDateTime(upload.createdAt),
                                style: const TextStyle(
                                  color: InfernalColors.textMuted,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({required this.entries, required this.shopNameFor});

  final List<StorageActivityEntry> entries;
  final String Function(String orgId) shopNameFor;

  @override
  Widget build(BuildContext context) {
    return NeonPlate(
      color: InfernalColors.gold,
      child: entries.isEmpty
          ? const Text(
              'No upload activity recorded yet.',
              style: TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 13,
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final entry in entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: InfernalSpacing.sm),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          margin: const EdgeInsets.only(top: 5),
                          decoration: const BoxDecoration(
                            color: InfernalColors.gold,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: InfernalSpacing.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                entry.actionLabel,
                                style: const TextStyle(
                                  color: InfernalColors.gold,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1.1,
                                ),
                              ),
                              Text(
                                entry.summary,
                                style: const TextStyle(
                                  color: InfernalColors.textPrimary,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                '${entry.orgId.isEmpty ? 'Platform' : shopNameFor(entry.orgId)} · '
                                '${_formatDateTime(entry.createdAt)}'
                                '${entry.actorRole != null ? ' · ${entry.actorRole}' : ''}',
                                style: const TextStyle(
                                  color: InfernalColors.textMuted,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.icon});

  final String title;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: InfernalColors.textSecondary, size: 18),
        const SizedBox(width: InfernalSpacing.sm),
        Text(
          title,
          style: const TextStyle(
            color: InfernalColors.textSecondary,
            fontWeight: FontWeight.bold,
            letterSpacing: 2,
            fontSize: 12,
          ),
        ),
      ],
    );
  }
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return NeonPlate(
      color: InfernalColors.arcane,
      child: Text(
        message,
        style: const TextStyle(
          color: InfernalColors.textSecondary,
          fontSize: 13,
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(InfernalRadius.pill),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _AdminMetric extends StatelessWidget {
  const _AdminMetric({required this.label, required this.value});

  final String label;
  final String value;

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
            letterSpacing: 1.2,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: const TextStyle(
            color: InfernalColors.textPrimary,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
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
          SizedBox(
            width: 130,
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
          Expanded(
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

class _KeyList extends StatelessWidget {
  const _KeyList({required this.keys});

  final List<String> keys;

  @override
  Widget build(BuildContext context) {
    final shown = keys.take(12).toList();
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
          if (keys.length > shown.length)
            Text(
              '+ ${keys.length - shown.length} more',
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
