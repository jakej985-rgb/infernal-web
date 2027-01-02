import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/data/org_provider.dart';
import '../../../../shared/presentation/widgets/neon_plate.dart';
import '../../../../shared/util/byte_size_format.dart';
import '../../data/media_providers.dart';
import '../../data/upload_queue_controller.dart';
import '../../domain/media_models.dart';
import '../../domain/upload_task.dart';
import '../upload_task_status.dart';

class MediaStorageUsageCard extends StatelessWidget {
  const MediaStorageUsageCard({
    super.key,
    required this.statusAsync,
    required this.onRetry,
  });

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
                  'Could not load storage usage: ${mediaFriendlyError(error)}',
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

class MediaUploadQueuePanel extends ConsumerWidget {
  const MediaUploadQueuePanel({super.key});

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
              'Could not load the upload queue: ${mediaFriendlyError(error)}',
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

class MediaThumbPlaceholder extends StatelessWidget {
  const MediaThumbPlaceholder({super.key});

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

String mediaFriendlyError(Object error) {
  if (error is StorageException) return error.message;
  final text = error.toString();
  if (text.startsWith('Exception: ')) return text.substring(11);
  return text;
}
