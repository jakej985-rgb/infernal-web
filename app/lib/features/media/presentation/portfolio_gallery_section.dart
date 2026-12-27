import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/byte_size_format.dart';
import '../data/portfolio_storage_service.dart';
import '../domain/portfolio_models.dart';

/// Displays portfolio images stored exclusively in the shop's connected
/// external provider (BYO S3/R2, Google Drive, or Microsoft OneDrive).
/// Images load via `portfolio-storage` bytes as `MemoryImage`, keeping CSP tight.
class PortfolioGallerySection extends ConsumerWidget {
  const PortfolioGallerySection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statusAsync = ref.watch(portfolioStatusProvider);
    return statusAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (status) {
        if (!status.connected) return const SizedBox.shrink();
        final itemsAsync = ref.watch(portfolioItemsProvider);
        return itemsAsync.when(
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
            if (items.isEmpty) {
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
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'PORTFOLIO · ${status.providerType?.label.toUpperCase() ?? 'EXTERNAL'}',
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
                  itemCount: items.length,
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 220,
                    crossAxisSpacing: InfernalSpacing.sm,
                    mainAxisSpacing: InfernalSpacing.sm,
                    childAspectRatio: 0.9,
                  ),
                  itemBuilder: (context, index) =>
                      _PortfolioItemTile(item: items[index]),
                ),
              ],
            );
          },
        );
      },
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: bytesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => const Center(
                child: Icon(
                  Icons.broken_image_outlined,
                  color: InfernalColors.textMuted,
                ),
              ),
              data: (bytes) => Image.memory(bytes, fit: BoxFit.cover),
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
                        formatByteSize(item.fileSizeBytes),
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
    );
  }
}
