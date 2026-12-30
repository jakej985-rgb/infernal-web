import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/byte_size_format.dart';
import '../data/portfolio_storage_service.dart';
import '../domain/media_models.dart';
import '../domain/portfolio_models.dart';

/// Filters external drive items to match the active gallery category chip.
List<PortfolioItem> filterExternalPortfolioItems(
  List<PortfolioItem> items,
  MediaCategory? filter,
) {
  if (filter == null) return items;
  if (filter == MediaCategory.portfolio) {
    return items.where((item) => !item.isStencil).toList();
  }
  if (filter == MediaCategory.appointmentImage) {
    return items.where((item) => item.isStencil).toList();
  }
  return const [];
}

/// Displays external portfolio storage usage (per drive & total) plus all
/// portfolio and stencil images stored across the shop's connected external providers.
class PortfolioGallerySection extends ConsumerStatefulWidget {
  const PortfolioGallerySection({super.key, this.filter});

  final MediaCategory? filter;

  @override
  ConsumerState<PortfolioGallerySection> createState() =>
      _PortfolioGallerySectionState();
}

class _PortfolioGallerySectionState
    extends ConsumerState<PortfolioGallerySection> {
  bool _refreshing = false;

  Future<void> _refreshQuota() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await ref.read(portfolioStorageServiceProvider).refreshQuota();
      if (!mounted) return;
      ref.invalidate(portfolioStatusProvider);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final statusAsync = ref.watch(portfolioStatusProvider);
    return statusAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (status) {
        if (!status.connected) return const SizedBox.shrink();
        final itemsAsync = ref.watch(portfolioItemsProvider);
        final isStencilFilter = widget.filter == MediaCategory.appointmentImage;
        final showTracker = widget.filter == null ||
            widget.filter == MediaCategory.portfolio;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showTracker) ...[
              _buildStorageTracker(status),
              const SizedBox(height: InfernalSpacing.md),
            ],
            itemsAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.symmetric(vertical: InfernalSpacing.md),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (e, _) => NeonPlate(
                color: InfernalColors.error,
                child: Text(
                  'Could not load external portfolio: $e',
                  style: const TextStyle(color: InfernalColors.textPrimary),
                ),
              ),
              data: (items) {
                final visible = filterExternalPortfolioItems(items, widget.filter);
                if (visible.isEmpty) {
                  if (isStencilFilter || items.isNotEmpty) {
                    return const SizedBox.shrink();
                  }
                  return NeonPlate(
                    color: InfernalColors.arcane,
                    child: Column(
                      children: [
                        const Icon(
                          Icons.cloud_done_outlined,
                          color: InfernalColors.success,
                          size: 32,
                        ),
                        const SizedBox(height: InfernalSpacing.sm),
                        Text(
                          '${status.providerType?.label.toUpperCase() ?? 'EXTERNAL'} PORTFOLIO READY',
                          style: const TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.5,
                          ),
                        ),
                        const SizedBox(height: InfernalSpacing.xs),
                        const Text(
                          'Click Upload and choose Portfolio to add images straight to your external storage provider.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: InfernalColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  );
                }
                final sectionTitle = isStencilFilter ? 'STENCILS' : 'PORTFOLIO';
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$sectionTitle · ${visible.length} '
                      '${visible.length == 1 ? 'ITEM' : 'ITEMS'} · '
                      '${status.totals.connectedCount} '
                      '${status.totals.connectedCount == 1 ? 'DRIVE' : 'DRIVES'}',
                      style: const TextStyle(
                        color: InfernalColors.arcane,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                        letterSpacing: 1.8,
                      ),
                    ),
                    const SizedBox(height: InfernalSpacing.sm),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: visible.length,
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 220,
                            crossAxisSpacing: InfernalSpacing.sm,
                            mainAxisSpacing: InfernalSpacing.sm,
                            childAspectRatio: 0.9,
                          ),
                      itemBuilder: (context, index) =>
                          _PortfolioItemTile(item: visible[index]),
                    ),
                  ],
                );
              },
            ),
          ],
        );
      },
    );
  }

  Widget _buildStorageTracker(PortfolioStatus status) {
    final providers = status.providers;
    return NeonPlate(
      key: const ValueKey('external-portfolio-storage-tracker'),
      color: InfernalColors.arcane,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.cloud_outlined,
                color: InfernalColors.arcane,
                size: 18,
              ),
              const SizedBox(width: InfernalSpacing.xs),
              const Expanded(
                child: Text(
                  'EXTERNAL PORTFOLIO STORAGE',
                  style: TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    letterSpacing: 1.6,
                  ),
                ),
              ),
              Text(
                '${formatByteSize(status.totals.portfolioBytesUsed)} · '
                '${status.totals.portfolioItemCount} '
                '${status.totals.portfolioItemCount == 1 ? 'img' : 'imgs'}',
                style: const TextStyle(
                  color: InfernalColors.textSecondary,
                  fontSize: 11,
                ),
              ),
              IconButton(
                key: const ValueKey('external-storage-refresh-button'),
                tooltip: 'Refresh external drive quota',
                onPressed: _refreshing ? null : _refreshQuota,
                icon: _refreshing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 16),
              ),
            ],
          ),
          for (final conn in providers) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    conn.displayLabel,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: InfernalColors.textPrimary,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  conn.hasDriveQuota
                      ? '${formatByteSize(conn.quotaUsedBytes!)} / '
                            '${formatByteSize(conn.quotaTotalBytes!)}'
                      : formatByteSize(conn.portfolioBytesUsed),
                  style: const TextStyle(
                    color: InfernalColors.textMuted,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
            if (conn.quotaUsedRatio != null) ...[
              const SizedBox(height: 3),
              LinearProgressIndicator(
                value: conn.quotaUsedRatio,
                backgroundColor: InfernalColors.surfaceElevated,
                valueColor: AlwaysStoppedAnimation<Color>(
                  conn.quotaUsedRatio! >= 0.9
                      ? InfernalColors.error
                      : conn.quotaUsedRatio! >= 0.8
                      ? InfernalColors.warning
                      : InfernalColors.success,
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _PortfolioItemTile extends ConsumerStatefulWidget {
  const _PortfolioItemTile({required this.item});

  final PortfolioItem item;

  @override
  ConsumerState<_PortfolioItemTile> createState() => _PortfolioItemTileState();
}

class _PortfolioItemTileState extends ConsumerState<_PortfolioItemTile> {
  Future<void> _confirmDelete() async {
    final item = widget.item;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'DELETE PORTFOLIO IMAGE?',
          style: TextStyle(color: InfernalColors.textPrimary, letterSpacing: 1.5),
        ),
        content: Text(
          'Removes ${item.displayName} from your external storage provider.',
          style: const TextStyle(color: InfernalColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: InfernalColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    if (!mounted) return;
    await ref.read(portfolioStorageServiceProvider).deleteItem(item.id);
    if (!mounted) return;
    ref.invalidate(portfolioItemsProvider);
    ref.invalidate(portfolioStatusProvider);
  }

  Future<void> _openViewer() async {
    final item = widget.item;
    await showDialog<void>(
      context: context,
      builder: (ctx) => _PortfolioViewerDialog(
        item: item,
        onDelete: () {
          Navigator.of(ctx).pop();
          _confirmDelete();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final bytesAsync = ref.watch(portfolioImageBytesProvider(item.id));
    return Container(
      key: ValueKey('portfolio-tile-${item.id}'),
      decoration: BoxDecoration(
        color: InfernalColors.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: InfernalColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('portfolio-tile-tap-${item.id}'),
          onTap: _openViewer,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    bytesAsync.when(
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (_, _) => const Center(
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: InfernalColors.textMuted,
                        ),
                      ),
                      data: (bytes) => Image.memory(bytes, fit: BoxFit.cover),
                    ),
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: InfernalColors.background.withValues(alpha: 0.8),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          item.providerType.label,
                          style: const TextStyle(
                            color: InfernalColors.textPrimary,
                            fontSize: 9,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: InfernalColors.textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            [
                              if (item.clientName != null &&
                                  item.clientName!.trim().isNotEmpty)
                                item.clientName!.trim(),
                              if (item.isStencil) 'Stencil',
                              formatByteSize(item.fileSizeBytes),
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: InfernalColors.textMuted,
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: ValueKey('portfolio-delete-${item.id}'),
                      tooltip: 'Delete portfolio image',
                      icon: const Icon(
                        Icons.delete_outline,
                        size: 18,
                        color: InfernalColors.error,
                      ),
                      onPressed: _confirmDelete,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PortfolioViewerDialog extends ConsumerWidget {
  const _PortfolioViewerDialog({
    required this.item,
    required this.onDelete,
  });

  final PortfolioItem item;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytesAsync = ref.watch(portfolioImageBytesProvider(item.id));
    final clientLabel = (item.clientName != null && item.clientName!.trim().isNotEmpty)
        ? item.clientName!.trim()
        : 'General (no client)';
    final typeLabel = item.isStencil ? 'Stencil' : 'Portfolio';

    return Dialog(
      key: ValueKey('portfolio-viewer-${item.id}'),
      backgroundColor: InfernalColors.surface,
      insetPadding: const EdgeInsets.all(InfernalSpacing.md),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: InfernalColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 760),
        child: Padding(
          padding: const EdgeInsets.all(InfernalSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: InfernalColors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('portfolio-viewer-close'),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, color: InfernalColors.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: InfernalSpacing.sm),
              Flexible(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    color: InfernalColors.background,
                    constraints: const BoxConstraints(minHeight: 220),
                    child: bytesAsync.when(
                      loading: () => const Center(child: CircularProgressIndicator()),
                      error: (e, _) => Center(
                        child: Padding(
                          padding: const EdgeInsets.all(InfernalSpacing.md),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.broken_image_outlined,
                                color: InfernalColors.error,
                                size: 36,
                              ),
                              const SizedBox(height: InfernalSpacing.xs),
                              Text(
                                'Could not load full image: $e',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: InfernalColors.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      data: (bytes) => InteractiveViewer(
                        minScale: 0.5,
                        maxScale: 4.0,
                        child: Center(
                          child: Image.memory(bytes, fit: BoxFit.contain),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: InfernalSpacing.md),
              Wrap(
                spacing: InfernalSpacing.sm,
                runSpacing: InfernalSpacing.xs,
                children: [
                  _ViewerMetaChip(label: 'Provider', value: item.providerType.label),
                  _ViewerMetaChip(label: 'Type', value: typeLabel),
                  _ViewerMetaChip(label: 'Client', value: clientLabel),
                  _ViewerMetaChip(label: 'Size', value: formatByteSize(item.fileSizeBytes)),
                ],
              ),
              const SizedBox(height: InfernalSpacing.xs),
              Text(
                '${item.originalFilename} · ${item.contentType}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: InfernalColors.textMuted,
                  fontSize: 11,
                ),
              ),
              const SizedBox(height: InfernalSpacing.md),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton.icon(
                    key: const ValueKey('portfolio-viewer-delete'),
                    onPressed: onDelete,
                    icon: const Icon(
                      Icons.delete_outline,
                      size: 18,
                      color: InfernalColors.error,
                    ),
                    label: const Text(
                      'DELETE',
                      style: TextStyle(color: InfernalColors.error),
                    ),
                  ),
                  const SizedBox(width: InfernalSpacing.sm),
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('CLOSE'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ViewerMetaChip extends StatelessWidget {
  const _ViewerMetaChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: InfernalColors.surfaceElevated,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: InfernalColors.border),
      ),
      child: Text(
        '$label: $value',
        style: const TextStyle(
          color: InfernalColors.textSecondary,
          fontSize: 11,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}
