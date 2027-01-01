import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/data/org_provider.dart';
import '../../../shared/domain/client.dart' as client_domain;
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/byte_size_format.dart';
import '../../clients/data/clients_provider.dart';
import '../data/image_optimizer.dart';
import '../data/media_image_picker.dart';
import '../data/media_providers.dart';
import '../data/portfolio_storage_service.dart';
import '../data/upload_queue_controller.dart';
import '../domain/media_models.dart';
import '../domain/portfolio_models.dart';
import '../domain/upload_task.dart';
import 'portfolio_gallery_section.dart';
import 'upload_task_status.dart';

/// Media library for the shop: storage usage with quota warnings, the offline
/// upload queue (retry/cancel), and a grid of stored images with offline
/// previews from the local cache.
class MediaGalleryPage extends ConsumerStatefulWidget {
  const MediaGalleryPage({super.key});

  @override
  ConsumerState<MediaGalleryPage> createState() => _MediaGalleryPageState();
}

class _MediaGalleryPageState extends ConsumerState<MediaGalleryPage> {
  MediaCategory? _filter;
  bool _openingPicker = false;

  Future<void> _refresh() async {
    ref.invalidate(mediaListProvider);
    ref.invalidate(mediaStorageStatusProvider);
    try {
      await ref.read(mediaListProvider(_filter).future);
    } catch (_) {
      // Provider error state is shown inline with RETRY.
    }
    if (!mounted) return;
    try {
      await ref.read(mediaStorageStatusProvider.future);
    } catch (_) {
      // Provider error state is shown inline with RETRY.
    }
  }

  Future<void> _openUploadSheet() async {
    if (_openingPicker) return;
    final status = ref.read(mediaStorageStatusProvider).value;
    if (status != null) {
      if (status.uploadsDisabled) {
        _showMessage(
          'Uploads are disabled for this shop. Ask a platform admin to enable them.',
        );
        return;
      }
      if (status.warningLevel == StorageWarningLevel.full) {
        _showMessage(
          'Storage is full (${formatByteSize(status.usedBytes)} of ${formatByteSize(status.quotaBytes)} used). '
          'Delete photos or ask a platform admin to raise the quota before uploading.',
        );
        return;
      }
    }
    setState(() => _openingPicker = true);
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: InfernalColors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        builder: (_) => const _UploadSheet(),
      );
    } finally {
      if (mounted) setState(() => _openingPicker = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final statusAsync = ref.watch(mediaStorageStatusProvider);
    final mediaAsync = ref.watch(mediaListProvider(_filter));
    final filter = _filter;
    final portfolioStatus = ref.watch(portfolioStatusProvider).asData?.value;
    final portfolioItems = ref.watch(portfolioItemsProvider).asData?.value;
    final hasExternalMatches = (portfolioStatus?.connected ?? false) &&
        portfolioItems != null &&
        filterExternalPortfolioItems(portfolioItems, filter).isNotEmpty;

    // Refresh the gallery and usage numbers when queued uploads finish or
    // reservations are added/released.
    ref.listen<AsyncValue<UploadQueueState>>(uploadQueueProvider, (
      previous,
      next,
    ) {
      final prev = previous?.value;
      final curr = next.value;
      if (prev == null || curr == null) return;
      if (prev.tasks.isEmpty && curr.tasks.isEmpty) return;
      if (prev.uploadedCount != curr.uploadedCount ||
          prev.tasks.length != curr.tasks.length) {
        ref.invalidate(mediaListProvider);
        ref.invalidate(mediaStorageStatusProvider);
      } else if (prev.activeCount != curr.activeCount ||
          prev.failedCount != curr.failedCount) {
        ref.invalidate(mediaStorageStatusProvider);
      }
    });

    final isInitialBothLoading = statusAsync.isLoading && mediaAsync.isLoading;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(
          'MEDIA',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            color: InfernalColors.textPrimary,
            letterSpacing: 3,
          ),
        ),
        centerTitle: false,
        backgroundColor: InfernalColors.surface,
        elevation: 0,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: InfernalColors.border),
        ),
        leading: MediaQuery.sizeOf(context).width < 800
            ? IconButton(
                icon: const Icon(Icons.menu),
                tooltip: 'Open menu',
                onPressed: () => Scaffold.of(context).openDrawer(),
              )
            : null,
        actions: [
          IconButton(
            key: const ValueKey('media-refresh-button'),
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh media',
            onPressed: _refresh,
          ),
          IconButton(
            key: const ValueKey('media-upload-button'),
            icon: const Icon(Icons.add_photo_alternate_outlined),
            tooltip: 'Upload image',
            onPressed: _openingPicker ? null : _openUploadSheet,
          ),
        ],
      ),
      body: RefreshIndicator(
        color: InfernalColors.blood,
        backgroundColor: InfernalColors.surface,
        onRefresh: _refresh,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(InfernalSpacing.md),
              children: [
                if (isInitialBothLoading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: InfernalSpacing.xxl),
                    child: Center(
                      child: CircularProgressIndicator(
                        color: InfernalColors.blood,
                      ),
                    ),
                  )
                else ...[
                  _StorageUsageCard(statusAsync: statusAsync, onRetry: _refresh),
                  const SizedBox(height: InfernalSpacing.md),
                  const _UploadQueuePanel(),
                  const SizedBox(height: InfernalSpacing.md),
                  _CategoryFilterBar(
                    selected: filter,
                    onChanged: (value) => setState(() => _filter = value),
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  PortfolioGallerySection(filter: filter),
                  const SizedBox(height: InfernalSpacing.md),
                  mediaAsync.when(
                    loading: () => const Padding(
                      padding: EdgeInsets.symmetric(vertical: InfernalSpacing.xl),
                      child: Center(
                        child: CircularProgressIndicator(
                          color: InfernalColors.blood,
                        ),
                      ),
                    ),
              error: (error, _) => NeonPlate(
                color: InfernalColors.error,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'COULD NOT LOAD MEDIA',
                      style: TextStyle(
                        color: InfernalColors.error,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.5,
                      ),
                    ),
                    const SizedBox(height: InfernalSpacing.sm),
                    Text(
                      _friendlyError(error),
                      style: const TextStyle(
                        color: InfernalColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: InfernalSpacing.sm),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () =>
                            ref.invalidate(mediaListProvider(_filter)),
                        child: const Text('RETRY'),
                      ),
                    ),
                  ],
                ),
              ),
              data: (gallery) {
                final items = gallery.items;
                final controller = ref.read(
                  mediaListProvider(_filter).notifier,
                );
                if (items.isEmpty) {
                  if (hasExternalMatches) {
                    return const SizedBox.shrink();
                  }
                  return NeonPlate(
                    color: InfernalColors.arcane,
                    child: Column(
                      children: [
                        const Icon(
                          Icons.photo_library_outlined,
                          color: InfernalColors.textMuted,
                          size: 40,
                        ),
                        const SizedBox(height: InfernalSpacing.sm),
                        Text(
                          filter == null
                              ? 'NO MEDIA YET'
                              : 'NO MEDIA IN THIS CATEGORY',
                          style: const TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.5,
                          ),
                        ),
                        const SizedBox(height: InfernalSpacing.xs),
                        Text(
                          filter == null
                              ? 'Upload a stencil with the button above. Portfolio images require an external storage provider.'
                              : 'Choose another category filter or upload a new image.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: InfernalColors.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (gallery.fromCache) ...[
                      Padding(
                        padding: const EdgeInsets.only(
                          bottom: InfernalSpacing.sm,
                        ),
                        child: Text(
                          'Showing cached media from this device. Pull to refresh when you are back online.',
                          style: TextStyle(
                            color: InfernalColors.warning.withValues(
                              alpha: 0.9,
                            ),
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: items.length,
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 240,
                            mainAxisSpacing: InfernalSpacing.sm,
                            crossAxisSpacing: InfernalSpacing.sm,
                            childAspectRatio: 0.92,
                          ),
                      itemBuilder: (context, index) =>
                          _MediaTile(media: items[index]),
                    ),
                    if (gallery.loadMoreError != null) ...[
                      const SizedBox(height: InfernalSpacing.sm),
                      Text(
                        gallery.loadMoreError!,
                        key: const ValueKey('media-load-more-error'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: InfernalColors.error,
                          fontSize: 12,
                        ),
                      ),
                    ],
                    if (gallery.hasMore) ...[
                      const SizedBox(height: InfernalSpacing.md),
                      Center(
                        child: OutlinedButton.icon(
                          key: const ValueKey('media-load-more-button'),
                          onPressed: gallery.loadingMore
                              ? null
                              : () => unawaited(controller.loadMore()),
                          icon: gallery.loadingMore
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.expand_more),
                          label: Text(
                            gallery.loadMoreError != null
                                ? 'RETRY LOADING MORE'
                                : 'LOAD MORE',
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
            ],
            const SizedBox(height: 100),
          ],
        ),
        ),
        ),
      ),
    );
  }
}

class _StorageUsageCard extends StatelessWidget {
  const _StorageUsageCard({required this.statusAsync, required this.onRetry});

  final AsyncValue<StorageStatus> statusAsync;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final status = statusAsync.value;
    final accent = switch (status?.warningLevel) {
      StorageWarningLevel.full => InfernalColors.error,
      StorageWarningLevel.critical => InfernalColors.ember,
      StorageWarningLevel.warning => InfernalColors.warning,
      _ => InfernalColors.arcane,
    };
    return NeonPlate(
      color: accent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.cloud_queue_outlined, color: accent, size: 20),
              const SizedBox(width: InfernalSpacing.sm),
              const Expanded(
                child: Text(
                  'STORAGE USAGE',
                  style: TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5,
                  ),
                ),
              ),
              if (status != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: InfernalSpacing.sm,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(InfernalRadius.pill),
                    border: Border.all(color: accent.withValues(alpha: 0.5)),
                  ),
                  child: Text(
                    status.warningLevel.label.toUpperCase(),
                    style: TextStyle(
                      color: accent,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: InfernalSpacing.md),
          statusAsync.when(
            loading: () => const Center(
              child: Padding(
                padding: EdgeInsets.all(InfernalSpacing.sm),
                child: CircularProgressIndicator(),
              ),
            ),
            error: (error, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Could not load storage usage: ${_friendlyError(error)}',
                  style: const TextStyle(color: InfernalColors.textSecondary),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: const ValueKey('storage-status-retry'),
                    onPressed: onRetry,
                    child: const Text('RETRY'),
                  ),
                ),
              ],
            ),
            data: (status) => _StorageUsageDetails(status: status),
          ),
        ],
      ),
    );
  }
}

class _StorageUsageDetails extends StatelessWidget {
  const _StorageUsageDetails({required this.status});

  final StorageStatus status;

  @override
  Widget build(BuildContext context) {
    final barColor = switch (status.warningLevel) {
      StorageWarningLevel.full => InfernalColors.error,
      StorageWarningLevel.critical => InfernalColors.ember,
      StorageWarningLevel.warning => InfernalColors.warning,
      _ => InfernalColors.success,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (status.warningLevel == StorageWarningLevel.full) ...[
          _StorageBanner(
            color: InfernalColors.error,
            icon: Icons.error_outline,
            title: 'STORAGE FULL',
            message:
                'Storage is full (${status.percentageLabel}). New uploads are blocked until photos are deleted or a platform admin raises the quota. Existing photos are never deleted automatically.',
          ),
          const SizedBox(height: InfernalSpacing.sm),
        ] else if (status.warningLevel == StorageWarningLevel.critical) ...[
          _StorageBanner(
            color: InfernalColors.ember,
            icon: Icons.warning_amber_rounded,
            title: 'STORAGE ALMOST FULL',
            message:
                'Storage is ${status.percentageLabel} full. Delete photos you no longer need or ask a platform admin to raise the quota. Uploads stop at 100%.',
          ),
          const SizedBox(height: InfernalSpacing.sm),
        ] else if (status.warningLevel == StorageWarningLevel.warning) ...[
          _StorageBanner(
            color: InfernalColors.warning,
            icon: Icons.warning_amber_rounded,
            title: 'STORAGE WARNING',
            message:
                'Storage is ${status.percentageLabel} full. Plan ahead so uploads do not fail.',
          ),
          const SizedBox(height: InfernalSpacing.sm),
        ],
        if (status.uploadsDisabled) ...[
          const _StorageBanner(
            color: InfernalColors.error,
            icon: Icons.block,
            title: 'UPLOADS DISABLED',
            message:
                'A platform admin has disabled uploads for this shop. Existing photos stay available.',
          ),
          const SizedBox(height: InfernalSpacing.sm),
        ],
        ClipRRect(
          borderRadius: BorderRadius.circular(InfernalRadius.pill),
          child: LinearProgressIndicator(
            value: status.percentageUsed / 100,
            minHeight: 10,
            backgroundColor: InfernalColors.surfaceVariant,
            valueColor: AlwaysStoppedAnimation<Color>(barColor),
          ),
        ),
        const SizedBox(height: InfernalSpacing.md),
        Wrap(
          spacing: InfernalSpacing.lg,
          runSpacing: InfernalSpacing.sm,
          children: [
            _Metric(
              label: 'USED',
              value:
                  '${formatByteSize(status.usedBytes)} of ${formatByteSize(status.quotaBytes)}',
            ),
            _Metric(label: 'PERCENTAGE', value: status.percentageLabel),
            _Metric(
              label: 'REMAINING',
              value: formatByteSize(status.remainingBytes),
            ),
            _Metric(
              label: 'RESERVED',
              value: formatByteSize(status.reservedBytes),
            ),
            _Metric(label: 'OBJECTS', value: '${status.objectCount}'),
            _Metric(label: 'PROVIDER', value: status.providerType.label),
          ],
        ),
        if (!status.providerConfigured) ...[
          const SizedBox(height: InfernalSpacing.sm),
          const Text(
            'The storage provider is not fully configured on the server yet. Ask a platform admin to finish setup.',
            style: TextStyle(color: InfernalColors.warning, fontSize: 13),
          ),
        ],
      ],
    );
  }
}

class _StorageBanner extends StatelessWidget {
  const _StorageBanner({
    required this.color,
    required this.icon,
    required this.title,
    required this.message,
  });

  final Color color;
  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(InfernalSpacing.sm),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(InfernalRadius.md),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: InfernalSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: const TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 13,
                    height: 1.35,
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

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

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

class _UploadQueuePanel extends ConsumerWidget {
  const _UploadQueuePanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queueAsync = ref.watch(uploadQueueProvider);
    return NeonPlate(
      color: InfernalColors.gold,
      child: queueAsync.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(InfernalSpacing.sm),
          child: Center(child: CircularProgressIndicator()),
        ),
        error: (error, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'UPLOAD QUEUE',
              style: TextStyle(
                color: InfernalColors.textPrimary,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.5,
              ),
            ),
            const SizedBox(height: InfernalSpacing.sm),
            Text(
              'Could not load the upload queue: ${_friendlyError(error)}',
              style: const TextStyle(color: InfernalColors.textSecondary),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => ref.invalidate(uploadQueueProvider),
                child: const Text('RETRY'),
              ),
            ),
          ],
        ),
        data: (queue) {
          final orgId = ref.watch(orgIdProvider);
          final actor = ref.watch(uploadQueueActorProvider);
          final ordered = queue.tasks.reversed
              .where(
                (task) =>
                    task.orgId == orgId &&
                    (actor == null ||
                        task.ownerId.isEmpty ||
                        task.ownerId == actor),
              )
              .toList();
          final activeCount = ordered.where((task) => task.isActive).length;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.cloud_upload_outlined,
                    color: InfernalColors.gold,
                    size: 20,
                  ),
                  const SizedBox(width: InfernalSpacing.sm),
                  const Expanded(
                    child: Text(
                      'UPLOAD QUEUE',
                      style: TextStyle(
                        color: InfernalColors.textPrimary,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ),
                  if (queue.processing || activeCount > 0)
                    Padding(
                      padding: const EdgeInsets.only(right: InfernalSpacing.sm),
                      child: Text(
                        '$activeCount active',
                        style: const TextStyle(
                          color: InfernalColors.gold,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  if (queue.processing)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
              const SizedBox(height: InfernalSpacing.sm),
              if (ordered.isEmpty)
                const Text(
                  'No uploads yet. Images you add while offline wait here and retry safely when the connection returns.',
                  style: TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 13,
                    height: 1.35,
                  ),
                )
              else
                ...ordered.map(
                  (task) => _UploadTaskTile(
                    key: ValueKey('upload-task-${task.id}'),
                    task: task,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _UploadTaskTile extends ConsumerWidget {
  const _UploadTaskTile({super.key, required this.task});

  final UploadTask task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(uploadQueueProvider.notifier);
    final color = UploadTaskStatusStyle.colorFor(task.status);
    final subtitleParts = <String>[
      task.category.label,
      formatByteSize(task.totalSizeBytes),
      if (task.entityId != null) 'ID ${task.entityId}',
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: InfernalSpacing.sm),
      padding: const EdgeInsets.all(InfernalSpacing.sm),
      decoration: BoxDecoration(
        color: InfernalColors.surfaceVariant,
        borderRadius: BorderRadius.circular(InfernalRadius.md),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: task.status == UploadTaskStatus.uploading
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: color,
                    ),
                  )
                : Icon(
                    UploadTaskStatusStyle.iconFor(task.status),
                    color: color,
                    size: 20,
                  ),
          ),
          const SizedBox(width: InfernalSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitleParts.join(' · '),
                  style: const TextStyle(
                    color: InfernalColors.textMuted,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: InfernalSpacing.xs),
                Text(
                  task.status.label.toUpperCase(),
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                    letterSpacing: 1.1,
                  ),
                ),
                if (task.error != null && task.error!.isNotEmpty) ...[
                  const SizedBox(height: InfernalSpacing.xs),
                  Text(
                    task.error!,
                    style: TextStyle(
                      color: task.autoRetry
                          ? InfernalColors.warning
                          : InfernalColors.error,
                      fontSize: 12,
                      height: 1.3,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (task.canRetry)
            IconButton(
              key: ValueKey('queue-retry-${task.id}'),
              icon: const Icon(Icons.refresh, color: InfernalColors.info),
              tooltip: 'Retry upload',
              onPressed: () {
                unawaited(controller.retryTask(task.id));
              },
            ),
          if (task.canCancel)
            IconButton(
              key: ValueKey('queue-cancel-${task.id}'),
              icon: const Icon(Icons.close, color: InfernalColors.error),
              tooltip: 'Cancel upload',
              onPressed: () {
                unawaited(controller.cancelTask(task.id));
              },
            ),
          if (task.canDismiss)
            IconButton(
              key: ValueKey('queue-remove-${task.id}'),
              icon: const Icon(
                Icons.delete_outline,
                color: InfernalColors.textMuted,
              ),
              tooltip: 'Remove from queue',
              onPressed: () {
                unawaited(controller.removeTask(task.id));
              },
            ),
        ],
      ),
    );
  }
}

class _CategoryFilterBar extends StatelessWidget {
  const _CategoryFilterBar({required this.selected, required this.onChanged});

  final MediaCategory? selected;
  final ValueChanged<MediaCategory?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: InfernalSpacing.sm,
      runSpacing: InfernalSpacing.xs,
      children: [
        ChoiceChip(
          label: const Text('All'),
          selected: selected == null,
          onSelected: (_) => onChanged(null),
        ),
        for (final category in MediaCategory.activeCategories)
          ChoiceChip(
            label: Text(category.label),
            selected: selected == category,
            onSelected: (_) => onChanged(category),
          ),
      ],
    );
  }
}

class _MediaTile extends ConsumerWidget {
  const _MediaTile({required this.media});

  final MediaObject media;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cache = ref.watch(mediaCacheProvider);
    return ClipRRect(
      borderRadius: BorderRadius.circular(InfernalRadius.lg),
      child: Material(
        color: InfernalColors.surface,
        child: InkWell(
          key: ValueKey('media-tile-${media.id}'),
          onTap: () => _showMediaDetailSheet(context, media),
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: InfernalColors.border),
              borderRadius: BorderRadius.circular(InfernalRadius.lg),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      FutureBuilder<Uint8List?>(
                        future: cache.loadThumbnail(
                          orgId: media.organizationId,
                          mediaId: media.id,
                          signedUrl: media.thumbnailUrl,
                        ),
                        builder: (context, snapshot) {
                          final bytes = snapshot.data;
                          if (bytes != null) {
                            return Image.memory(
                              bytes,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              errorBuilder: (_, _, _) =>
                                  const _ThumbPlaceholder(),
                            );
                          }
                          if (snapshot.connectionState ==
                              ConnectionState.waiting) {
                            return const ColoredBox(
                              color: InfernalColors.surfaceVariant,
                              child: Center(
                                child: SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              ),
                            );
                          }
                          return const _ThumbPlaceholder();
                        },
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.all(InfernalSpacing.sm),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, Colors.black87],
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                media.mediaCategory.label.toUpperCase(),
                                style: const TextStyle(
                                  color: InfernalColors.gold,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1.1,
                                ),
                              ),
                              Text(
                                media.originalFilename,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ThumbPlaceholder extends StatelessWidget {
  const _ThumbPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: InfernalColors.surfaceVariant,
      child: Center(
        child: Icon(
          Icons.image_outlined,
          color: InfernalColors.textMuted,
          size: 36,
        ),
      ),
    );
  }
}

Future<void> _showMediaDetailSheet(BuildContext context, MediaObject media) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: InfernalColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => _MediaDetailSheet(media: media),
  );
}

class _MediaDetailSheet extends ConsumerStatefulWidget {
  const _MediaDetailSheet({required this.media});

  final MediaObject media;

  @override
  ConsumerState<_MediaDetailSheet> createState() => _MediaDetailSheetState();
}

class _MediaDetailSheetState extends ConsumerState<_MediaDetailSheet> {
  late Future<Uint8List> _originalFuture;
  bool _deleting = false;
  bool _replacing = false;
  bool _tagging = false;
  String? _taggedEntityId;

  @override
  void initState() {
    super.initState();
    _taggedEntityId = widget.media.entityId;
    _originalFuture = _loadOriginal();
  }

  Future<void> _tagAppointment() async {
    if (_tagging || _deleting || _replacing) return;
    final result = await showDialog<String?>(
      context: context,
      builder: (_) => _TagAppointmentDialog(initialValue: _taggedEntityId ?? ''),
    );
    if (result == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _tagging = true);
    try {
      final nextId = result.isEmpty ? null : result;
      await ref
          .read(mediaStorageServiceProvider)
          .tagMedia(widget.media.id, entityId: nextId);
      ref.invalidate(mediaListProvider);
      if (!mounted) return;
      setState(() {
        _taggedEntityId = nextId;
        _tagging = false;
      });
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            nextId == null
                ? 'Stencil untagged from appointment.'
                : 'Stencil tagged to $nextId.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _tagging = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not update tag: ${_friendlyError(error)}'),
        ),
      );
    }
  }

  Future<Uint8List> _loadOriginal() async {
    final service = ref.read(mediaStorageServiceProvider);
    final cache = ref.read(mediaCacheProvider);
    final signed = await service.getDownloadUrl(
      widget.media.id,
      variant: MediaVariant.original,
    );
    final bytes = await cache.fetchSignedBytes(signed.url);
    if (bytes == null) {
      throw const StorageException(
        code: 'network_error',
        message:
            'The original image is unavailable offline. A cached preview is shown when available.',
      );
    }
    return bytes;
  }

  Future<void> _replaceImage() async {
    if (_replacing || _deleting) return;
    final status = ref.read(mediaStorageStatusProvider).value;
    if (status?.uploadsDisabled == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Uploads are disabled for this shop. Ask a platform admin to enable them.',
          ),
        ),
      );
      return;
    }
    if (widget.media.mediaCategory.requiresExternalProvider &&
        (status == null ||
            (status.portfolioExternalRequired &&
                !status.portfolioProviderConfigured))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Portfolio images require an external storage provider (Google Drive, OneDrive, or shop-owned S3-compatible storage).',
          ),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'REPLACE PHOTO?',
          style: TextStyle(color: InfernalColors.textPrimary, letterSpacing: 2),
        ),
        content: Text(
          'Choose a new image for "${widget.media.originalFilename}". The new image is uploaded first; '
          'the old image is removed and its storage is released only after the new upload finishes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            key: const ValueKey('confirm-replace-media'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('CHOOSE IMAGE'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _replacing = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      final picked = await ref.read(mediaImagePickerProvider).pickImage();
      if (picked == null) {
        if (mounted) setState(() => _replacing = false);
        return;
      }
      await ref
          .read(uploadQueueProvider.notifier)
          .enqueueImage(
            bytes: picked.bytes,
            fileName: picked.name,
            category: widget.media.mediaCategory,
            entityId: widget.media.entityId,
            replacesMediaId: widget.media.id,
          );
      if (!mounted) return;
      navigator.pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Added replacement for ${widget.media.originalFilename} to the upload queue.',
          ),
        ),
      );
    } on StorageException catch (error) {
      if (!mounted) return;
      setState(() => _replacing = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not queue the replacement: ${error.message}'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _replacing = false);
      messenger.showSnackBar(
        SnackBar(content: Text('Could not queue the replacement: $error')),
      );
    }
  }

  Future<void> _confirmDelete() async {
    if (_deleting) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'DELETE PHOTO?',
          style: TextStyle(color: InfernalColors.error, letterSpacing: 2),
        ),
        content: Text(
          'This permanently removes "${widget.media.originalFilename}" from storage and frees '
          '${formatByteSize(widget.media.totalSizeBytes)} of quota. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            key: const ValueKey('confirm-delete-media'),
            style: ElevatedButton.styleFrom(
              backgroundColor: InfernalColors.error,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() => _deleting = true);
    try {
      await ref.read(mediaStorageServiceProvider).deleteMedia(widget.media.id);
      await ref
          .read(mediaCacheProvider)
          .removeMedia(widget.media.organizationId, widget.media.id);
      ref.invalidate(mediaListProvider);
      ref.invalidate(mediaStorageStatusProvider);
      if (!mounted) return;
      navigator.pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Photo deleted. ${formatByteSize(widget.media.totalSizeBytes)} freed.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _deleting = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not delete photo: ${_friendlyError(error)}'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = widget.media;
    final cache = ref.watch(mediaCacheProvider);
    final cachedThumb = cache.readThumbnail(media.organizationId, media.id);
    final created = media.createdAt;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(InfernalSpacing.md),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'PHOTO DETAILS',
                      style: TextStyle(
                        color: InfernalColors.textPrimary,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 2,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('media-detail-close'),
                    icon: const Icon(Icons.close),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: InfernalSpacing.sm),
              ClipRRect(
                borderRadius: BorderRadius.circular(InfernalRadius.md),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: FutureBuilder<Uint8List>(
                    future: _originalFuture,
                    builder: (context, snapshot) {
                      if (snapshot.hasData) {
                        return InteractiveViewer(
                          child: Image.memory(
                            snapshot.data!,
                            fit: BoxFit.contain,
                          ),
                        );
                      }
                      if (snapshot.hasError) {
                        return Column(
                          children: [
                            if (cachedThumb != null)
                              Image.memory(
                                cachedThumb,
                                fit: BoxFit.contain,
                                height: 200,
                              )
                            else
                              const SizedBox(
                                height: 140,
                                child: Center(child: _ThumbPlaceholder()),
                              ),
                            const SizedBox(height: InfernalSpacing.xs),
                            Text(
                              _friendlyError(snapshot.error!),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: InfernalColors.warning,
                                fontSize: 12,
                              ),
                            ),
                            TextButton(
                              onPressed: () => setState(() {
                                _originalFuture = _loadOriginal();
                              }),
                              child: const Text('RETRY'),
                            ),
                          ],
                        );
                      }
                      return SizedBox(
                        height: 200,
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (cachedThumb != null)
                                Image.memory(
                                  cachedThumb,
                                  fit: BoxFit.contain,
                                  height: 140,
                                ),
                              const Padding(
                                padding: EdgeInsets.all(InfernalSpacing.sm),
                                child: CircularProgressIndicator(),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: InfernalSpacing.md),
              Text(
                media.originalFilename,
                style: const TextStyle(
                  color: InfernalColors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: InfernalSpacing.sm),
              _DetailRow(label: 'Category', value: media.mediaCategory.label),
              _DetailRow(
                label: 'Size',
                value:
                    '${formatByteSize(media.fileSizeBytes)} + ${formatByteSize(media.thumbnailSizeBytes)} thumbnail '
                    '(${formatByteSize(media.totalSizeBytes)} total)',
              ),
              if (media.width != null && media.height != null)
                _DetailRow(
                  label: 'Dimensions',
                  value: '${media.width} × ${media.height}',
                ),
              if (_taggedEntityId != null ||
                  media.mediaCategory == MediaCategory.appointmentImage)
                _DetailRow(
                  label: 'Appointment',
                  value: _taggedEntityId ?? 'Untagged',
                ),
              if (created != null)
                _DetailRow(
                  label: 'Uploaded',
                  value: DateFormat('MMM d, y · h:mm a').format(created),
                ),
              const SizedBox(height: InfernalSpacing.md),
              if (media.mediaCategory == MediaCategory.appointmentImage) ...[
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('tag-media-button'),
                    onPressed: (_deleting || _replacing || _tagging)
                        ? null
                        : _tagAppointment,
                    icon: _tagging
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.label_outline),
                    label: Text(
                      _taggedEntityId == null
                          ? 'TAG APPOINTMENT'
                          : 'CHANGE APPOINTMENT TAG',
                    ),
                  ),
                ),
                const SizedBox(height: InfernalSpacing.sm),
              ],
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const ValueKey('replace-media-button'),
                  onPressed: (_deleting || _replacing) ? null : _replaceImage,
                  icon: _replacing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.swap_horiz),
                  label: const Text('REPLACE IMAGE'),
                ),
              ),
              const SizedBox(height: InfernalSpacing.sm),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const ValueKey('delete-media-button'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: InfernalColors.error,
                    side: const BorderSide(color: InfernalColors.error),
                  ),
                  onPressed: _deleting ? null : _confirmDelete,
                  icon: _deleting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_outline),
                  label: const Text('DELETE PHOTO'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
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
              style: const TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UploadSheet extends ConsumerStatefulWidget {
  const _UploadSheet();

  @override
  ConsumerState<_UploadSheet> createState() => _UploadSheetState();
}

class _UploadSheetState extends ConsumerState<_UploadSheet> {
  MediaCategory _category = MediaCategory.appointmentImage;
  final TextEditingController _entityController = TextEditingController();
  String? _selectedPortfolioConnId;
  String _selectedPortfolioAssetType = 'portfolio';
  String? _selectedPortfolioClientId;
  String? _error;
  bool _picking = false;

  String? _resolvedPortfolioConnectionId(PortfolioStatus? status) {
    if (status == null || status.providers.isEmpty) return null;
    final selected = _selectedPortfolioConnId;
    if (selected != null && status.providers.any((p) => p.id == selected)) {
      return selected;
    }
    return status.defaultProvider?.id;
  }

  bool get _externalPortfolioConnected =>
      ref.read(portfolioStatusProvider).value?.connected == true;

  bool get _portfolioBlocked {
    if (!_category.requiresExternalProvider) return false;
    if (_externalPortfolioConnected) return false;
    final status = ref.read(mediaStorageStatusProvider).value;
    if (status == null) return true;
    return status.portfolioExternalRequired &&
        !status.portfolioProviderConfigured;
  }

  @override
  void dispose() {
    _entityController.dispose();
    super.dispose();
  }

  Future<void> _pickAndQueue() async {
    if (_picking) return;
    if (_portfolioBlocked) {
      setState(
        () => _error =
            'Connect an external storage provider (Google Drive, OneDrive, or shop-owned S3-compatible storage) before uploading portfolio images.',
      );
      return;
    }
    final entityId = _entityController.text.trim();
    if (_category.requiresEntityId && entityId.isEmpty) {
      setState(
        () => _error = 'Enter the ${_category.entityLabel} for this image.',
      );
      return;
    }
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final picked = await ref.read(mediaImagePickerProvider).pickImage();
      if (picked == null) {
        if (mounted) setState(() => _picking = false);
        return;
      }
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      final navigator = Navigator.of(context);
      if (_category.requiresExternalProvider && _externalPortfolioConnected) {
        final portfolioStatus = ref.read(portfolioStatusProvider).value;
        final targetConnectionId = _resolvedPortfolioConnectionId(
          portfolioStatus,
        );
        final optimized = ref
            .read(imageOptimizerProvider)
            .optimize(picked.bytes, category: MediaCategory.portfolio);
        final dot = picked.name.lastIndexOf('.');
        final stem = dot > 0 ? picked.name.substring(0, dot) : picked.name;
        await ref
            .read(portfolioStorageServiceProvider)
            .uploadImage(
              bytes: optimized.originalBytes,
              filename: '$stem.webp',
              title: stem,
              connectionId: targetConnectionId,
              clientId: _selectedPortfolioClientId,
              assetType: _selectedPortfolioAssetType,
            );
        if (!mounted) return;
        ref.invalidate(portfolioItemsProvider);
        ref.invalidate(portfolioStatusProvider);
        navigator.pop();
        messenger.showSnackBar(
          SnackBar(content: Text('Uploaded ${picked.name} to external portfolio storage.')),
        );
        return;
      }
      await ref
          .read(uploadQueueProvider.notifier)
          .enqueueImage(
            bytes: picked.bytes,
            fileName: picked.name,
            category: _category,
            // Portfolio ignores the hidden entity field; optional stencil IDs
            // are forwarded only when non-empty.
            entityId: (_category.supportsEntityId && entityId.isNotEmpty)
                ? entityId
                : null,
          );
      if (!mounted) return;
      navigator.pop();
      messenger.showSnackBar(
        SnackBar(content: Text('Added ${picked.name} to the upload queue.')),
      );
    } on StorageException catch (error) {
      if (!mounted) return;
      setState(() {
        _picking = false;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _picking = false;
        _error = 'Could not add the image: $error';
      });
    }
  }

  Widget _buildPortfolioClientPicker(
    Stream<List<client_domain.Client>>? clientStream,
  ) {
    if (clientStream == null) {
      return const SizedBox.shrink();
    }
    return StreamBuilder<List<client_domain.Client>>(
      stream: clientStream,
      builder: (context, snapshot) {
        final clients = (snapshot.data ?? const <client_domain.Client>[])
            .where((c) => !c.isDeleted && c.syncId.trim().isNotEmpty)
            .toList()
          ..sort(
            (a, b) => a.fullName.toLowerCase().compareTo(
              b.fullName.toLowerCase(),
            ),
          );
        final selectedValid =
            _selectedPortfolioClientId != null &&
                clients.any((c) => c.syncId == _selectedPortfolioClientId)
            ? _selectedPortfolioClientId
            : null;
        return DropdownButtonFormField<String>(
          key: const ValueKey('upload-portfolio-client'),
          initialValue: selectedValid ?? '',
          isExpanded: true,
          dropdownColor: InfernalColors.surface,
          decoration: const InputDecoration(
            labelText: 'Client (optional)',
            helperText:
                'Folders sort as Clients/<Name - ID>/<Type> or General/<Type>.',
          ),
          items: [
            const DropdownMenuItem(
              value: '',
              child: Text(
                'General (no client)',
                style: TextStyle(color: InfernalColors.textPrimary),
              ),
            ),
            for (final c in clients)
              DropdownMenuItem(
                value: c.syncId,
                child: Text(
                  c.fullName.isNotEmpty
                      ? '${c.fullName} · ${c.syncId.substring(0, c.syncId.length >= 8 ? 8 : c.syncId.length)}'
                      : c.syncId,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: InfernalColors.textPrimary),
                ),
              ),
          ],
          onChanged: _picking
              ? null
              : (value) {
                  setState(() {
                    _selectedPortfolioClientId =
                        (value == null || value.isEmpty) ? null : value;
                  });
                },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final entityLabel = _category.entityLabel;
    Stream<List<client_domain.Client>>? clientStream;
    if (_category == MediaCategory.portfolio) {
      try {
        clientStream = ref.watch(clientServiceProvider).watchClients();
      } catch (_) {
        clientStream = null;
      }
    }
    final status = ref.watch(mediaStorageStatusProvider).value;
    final portfolioStatus = ref.watch(portfolioStatusProvider).value;
    final portfolioProviders =
        portfolioStatus?.providers ?? const <PortfolioProviderConnection>[];
    final effectivePortfolioConnId = _resolvedPortfolioConnectionId(
      portfolioStatus,
    );
    final externalConnected = portfolioStatus?.connected == true;
    final portfolioBlocked =
        _category.requiresExternalProvider &&
        !externalConnected &&
        (status == null ||
            (status.portfolioExternalRequired &&
                !status.portfolioProviderConfigured));
    return Padding(
      padding: EdgeInsets.only(
        left: InfernalSpacing.md,
        right: InfernalSpacing.md,
        top: InfernalSpacing.md,
        bottom: MediaQuery.viewInsetsOf(context).bottom + InfernalSpacing.md,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'UPLOAD IMAGE',
              style: TextStyle(
                color: InfernalColors.blood,
                fontWeight: FontWeight.bold,
                letterSpacing: 2,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: InfernalSpacing.md),
            DropdownButtonFormField<MediaCategory>(
              key: const ValueKey('upload-category'),
              initialValue: _category,
              dropdownColor: InfernalColors.surface,
              decoration: const InputDecoration(labelText: 'Category'),
              items: [
                for (final category in MediaCategory.activeCategories)
                  DropdownMenuItem(
                    value: category,
                    child: Text(
                      category.label,
                      style: const TextStyle(color: InfernalColors.textPrimary),
                    ),
                  ),
              ],
              onChanged: _picking
                  ? null
                  : (value) {
                      if (value == null) return;
                      setState(() {
                        _category = value;
                        _error = null;
                      });
                    },
            ),
            if (_category != MediaCategory.portfolio) ...[
              const SizedBox(height: InfernalSpacing.md),
              TextField(
                key: const ValueKey('upload-entity-id'),
                controller: _entityController,
                enabled: !_picking,
                decoration: InputDecoration(
                  labelText: entityLabel,
                  helperText: _category.requiresEntityId
                      ? 'Required for ${_category.label.toLowerCase()}.'
                      : _category == MediaCategory.appointmentImage
                      ? 'Leave empty to upload now and tag to an appointment later.'
                      : 'Leave empty to file under your own artist ID.',
                ),
              ),
            ] else ...[
              if (portfolioProviders.length > 1) ...[
                const SizedBox(height: InfernalSpacing.md),
                DropdownButtonFormField<String>(
                  key: const ValueKey('upload-portfolio-provider'),
                  initialValue: effectivePortfolioConnId,
                  isExpanded: true,
                  dropdownColor: InfernalColors.surface,
                  decoration: const InputDecoration(
                    labelText: 'Save to provider',
                  ),
                  items: [
                    for (final provider in portfolioProviders)
                      DropdownMenuItem(
                        value: provider.id,
                        child: Text(
                          provider.isDefault
                              ? '${provider.displayLabel} (default)'
                              : provider.displayLabel,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: InfernalColors.textPrimary,
                          ),
                        ),
                      ),
                  ],
                  onChanged: _picking
                      ? null
                      : (value) {
                          if (value == null) return;
                          setState(() {
                            _selectedPortfolioConnId = value;
                            _error = null;
                          });
                        },
                ),
              ],
              if (externalConnected) ...[
                const SizedBox(height: InfernalSpacing.md),
                DropdownButtonFormField<String>(
                  key: const ValueKey('upload-portfolio-asset-type'),
                  initialValue: _selectedPortfolioAssetType,
                  dropdownColor: InfernalColors.surface,
                  decoration: const InputDecoration(
                    labelText: 'Drive folder type',
                    helperText:
                        'Sorts into Portfolio or Stencils inside the client or General folder.',
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'portfolio',
                      child: Text(
                        'Portfolio',
                        style: TextStyle(color: InfernalColors.textPrimary),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'stencil',
                      child: Text(
                        'Stencils',
                        style: TextStyle(color: InfernalColors.textPrimary),
                      ),
                    ),
                  ],
                  onChanged: _picking
                      ? null
                      : (value) {
                          if (value == null) return;
                          setState(() => _selectedPortfolioAssetType = value);
                        },
                ),
                const SizedBox(height: InfernalSpacing.md),
                _buildPortfolioClientPicker(clientStream),
              ],
            ],
            if (portfolioBlocked) ...[
              const SizedBox(height: InfernalSpacing.md),
              Container(
                key: const ValueKey('portfolio-external-required-notice'),
                padding: const EdgeInsets.all(InfernalSpacing.sm),
                decoration: BoxDecoration(
                  color: InfernalColors.warning.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: InfernalColors.warning.withValues(alpha: 0.5),
                  ),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.cloud_off_outlined,
                      color: InfernalColors.warning,
                      size: 18,
                    ),
                    SizedBox(width: InfernalSpacing.xs),
                    Expanded(
                      child: Text(
                        'Portfolio images require an external storage provider (Google Drive, OneDrive, or shop-owned S3-compatible storage). Platform R2 storage is disabled for portfolio images.',
                        style: TextStyle(
                          color: InfernalColors.textPrimary,
                          fontSize: 12,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: InfernalSpacing.md),
            Text(
              portfolioBlocked
                  ? 'External provider connections are not configured for this shop yet. Stencils can still be uploaded privately.'
                  : 'Images are resized and converted to WebP on this device. The best quality copy (up to 2560 px, max 15 MB) and a small grid thumbnail are stored privately for your shop.',
              style: const TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 12,
                height: 1.4,
              ),
            ),
            const SizedBox(height: InfernalSpacing.xs),
            const Text(
              'Offline? The image waits in the upload queue and retries automatically when the connection returns.',
              style: TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 12,
                height: 1.4,
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: InfernalSpacing.sm),
              Text(
                _error!,
                key: const ValueKey('upload-error'),
                style: const TextStyle(
                  color: InfernalColors.error,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: InfernalSpacing.md),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _picking
                      ? null
                      : () => Navigator.of(context).pop(),
                  child: const Text('CANCEL'),
                ),
                const SizedBox(width: InfernalSpacing.sm),
                ElevatedButton.icon(
                  key: const ValueKey('upload-pick-button'),
                  onPressed: (_picking || portfolioBlocked)
                      ? null
                      : _pickAndQueue,
                  icon: _picking
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.photo_library_outlined),
                  label: const Text('CHOOSE IMAGE'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TagAppointmentDialog extends StatefulWidget {
  const _TagAppointmentDialog({required this.initialValue});

  final String initialValue;

  @override
  State<_TagAppointmentDialog> createState() => _TagAppointmentDialogState();
}

class _TagAppointmentDialogState extends State<_TagAppointmentDialog> {
  final _ctrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _ctrl.text = widget.initialValue;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text(
        'TAG APPOINTMENT',
        style: TextStyle(color: InfernalColors.textPrimary, letterSpacing: 2),
      ),
      content: TextField(
        key: const ValueKey('tag-appointment-input'),
        controller: _ctrl,
        decoration: const InputDecoration(
          labelText: 'Appointment ID',
          helperText: 'Leave blank to untag this stencil.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          key: const ValueKey('tag-appointment-save'),
          onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
          child: const Text('SAVE'),
        ),
      ],
    );
  }
}

String _friendlyError(Object error) {
  if (error is StorageException) return error.message;
  final text = error.toString();
  if (text.startsWith('Exception: ')) return text.substring(11);
  return text;
}
