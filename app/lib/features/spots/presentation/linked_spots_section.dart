import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../data/spots_provider.dart';
import '../domain/spot_models.dart';

/// Narrow summary section shown only to parent shop admins.
/// Displays spot name, type, status, and optional `/s/:slug` link — never
/// clients, documents, ID scans, appointments, or external drive data.
class LinkedSpotsSection extends ConsumerWidget {
  const LinkedSpotsSection({super.key});

  Color _statusColor(String status) => switch (status) {
    'active' => InfernalColors.success,
    'pending_delete' => InfernalColors.error,
    _ => InfernalColors.warning,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spotsAsync = ref.watch(myChildOrgsProvider);

    return spotsAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (spots) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.hub_outlined,
                  color: InfernalColors.arcane,
                  size: 18,
                ),
                const SizedBox(width: InfernalSpacing.xs),
                const Text(
                  'LINKED SPOTS',
                  style: TextStyle(
                    color: InfernalColors.arcane,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    letterSpacing: 1.8,
                  ),
                ),
              ],
            ),
            const SizedBox(height: InfernalSpacing.xs),
            const Text(
              'Sub-shops and independent contractors keep their own isolated clients, documents, ID scans, and external drives.',
              style: TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 11,
              ),
            ),
            const SizedBox(height: InfernalSpacing.sm),
            if (spots.isEmpty)
              const NeonPlate(
                key: ValueKey('linked-spots-empty'),
                color: InfernalColors.border,
                padding: EdgeInsets.all(InfernalSpacing.md),
                child: Text(
                  'No sub-shops or independent contractors linked yet.',
                  style: TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
              )
            else
              ...spots.map((spot) => _buildSpotRow(context, spot)),
          ],
        );
      },
    );
  }

  Widget _buildSpotRow(BuildContext context, ChildOrgSummary spot) {
    final color = _statusColor(spot.status);
    final slugPath = spot.slug != null ? '/s/${spot.slug}' : null;

    return Padding(
      padding: const EdgeInsets.only(bottom: InfernalSpacing.sm),
      child: NeonPlate(
        key: ValueKey('linked-spot-${spot.id}'),
        color: color,
        padding: const EdgeInsets.symmetric(
          horizontal: InfernalSpacing.md,
          vertical: InfernalSpacing.sm,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    spot.name,
                    style: const TextStyle(
                      color: InfernalColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: InfernalSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        spot.typeLabel,
                        style: const TextStyle(
                          color: InfernalColors.textSecondary,
                          fontSize: 11,
                        ),
                      ),
                      Text(
                        '· ${spot.status.replaceAll('_', ' ')}',
                        style: TextStyle(
                          color: color,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (slugPath != null)
                        Text(
                          '· $slugPath',
                          style: const TextStyle(
                            color: InfernalColors.arcane,
                            fontSize: 11,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            if (slugPath != null && spot.isActive) ...[
              IconButton(
                key: ValueKey('linked-spot-copy-${spot.id}'),
                tooltip: 'Copy public link',
                icon: const Icon(
                  Icons.copy_outlined,
                  size: 18,
                  color: InfernalColors.textSecondary,
                ),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: slugPath));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Copied $slugPath')),
                  );
                },
              ),
              IconButton(
                key: ValueKey('linked-spot-open-${spot.id}'),
                tooltip: 'View public spot page',
                icon: const Icon(
                  Icons.open_in_new,
                  size: 18,
                  color: InfernalColors.arcane,
                ),
                onPressed: () => context.go(slugPath),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
