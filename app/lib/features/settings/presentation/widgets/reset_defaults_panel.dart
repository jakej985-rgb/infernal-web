import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/presentation/widgets/neon_plate.dart';
import '../../data/settings_provider.dart';

/// Destructive factory-reset panel rendered in the desktop Settings pane.
class ResetDefaultsPanel extends ConsumerWidget {
  const ResetDefaultsPanel({super.key, required this.canEdit});

  final bool canEdit;

  void _confirmReset(BuildContext context, WidgetRef ref) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'RESET SETTINGS?',
          style: TextStyle(
            color: InfernalColors.error,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: const Text(
          'This will revert all shop configuration to factory defaults. '
          'This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: InfernalColors.blood,
            ),
            onPressed: () {
              ref.read(localSettingsServiceProvider).resetToDefaults();
              Navigator.pop(ctx);
            },
            child: const Text('RESET'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return NeonPlate(
      color: InfernalColors.error,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.restore, color: InfernalColors.error, size: 20),
              SizedBox(width: InfernalSpacing.sm),
              Text(
                'RESET TO DEFAULTS',
                style: TextStyle(
                  color: InfernalColors.error,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  letterSpacing: 1.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: InfernalSpacing.sm),
          Text(
            canEdit
                ? 'Revert shop profile, pricing, and deposit settings back to '
                    'factory defaults. Connected integrations are unaffected.'
                : 'Only shop admins can reset shop settings.',
            style: const TextStyle(
              color: InfernalColors.textSecondary,
              fontSize: 13,
              height: 1.4,
            ),
          ),
          if (canEdit) ...[
            const SizedBox(height: InfernalSpacing.lg),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: InfernalColors.error.withValues(alpha: 0.14),
                side: const BorderSide(
                  color: InfernalColors.error,
                  width: 0.6,
                ),
              ),
              icon: const Icon(
                Icons.restore,
                color: InfernalColors.error,
                size: 16,
              ),
              label: const Text(
                'RESET SHOP SETTINGS',
                style: TextStyle(
                  color: InfernalColors.textPrimary,
                  letterSpacing: 1.2,
                  fontSize: 12,
                ),
              ),
              onPressed: () => _confirmReset(context, ref),
            ),
          ],
        ],
      ),
    );
  }
}
