import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../admin/data/platform_admin_providers.dart';
import '../domain/auth_service.dart';

/// Shown to signed-in shop members when their organization is suspended or
/// scheduled for deletion (Issue #147). All shop data access is blocked
/// server-side via RLS; this screen explains why and provides Sign Out.
class ShopInactivePage extends ConsumerWidget {
  const ShopInactivePage({super.key, this.orgStatus});

  final MyOrgStatus? orgStatus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = orgStatus ?? ref.watch(myOrgStatusProvider).value;
    final isPendingDelete = status?.isPendingDelete == true;
    final accent = isPendingDelete
        ? InfernalColors.error
        : InfernalColors.warning;
    final scheduled = status?.scheduledDeleteAt;
    final shopName = (status != null && status.name.isNotEmpty)
        ? status.name
        : (status?.orgId ?? 'Your shop');

    return Scaffold(
      backgroundColor: InfernalColors.background,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(InfernalSpacing.lg),
            child: NeonPlate(
              color: accent,
              padding: const EdgeInsets.all(InfernalSpacing.lg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isPendingDelete
                        ? Icons.delete_outline
                        : Icons.pause_circle_outline,
                    color: accent,
                    size: 48,
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  Text(
                    isPendingDelete
                        ? 'SHOP SCHEDULED FOR DELETION'
                        : 'SHOP SUSPENDED',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: accent,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      letterSpacing: 2,
                    ),
                  ),
                  const SizedBox(height: InfernalSpacing.sm),
                  Text(
                    shopName,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: InfernalColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: InfernalSpacing.sm),
                  Text(
                    isPendingDelete
                        ? 'Access to this shop is locked while deletion is pending.'
                        : 'Access to this shop has been temporarily suspended by a platform administrator. Your data is preserved until reactivated.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: InfernalColors.textSecondary,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                  if (scheduled != null) ...[
                    const SizedBox(height: InfernalSpacing.sm),
                    Text(
                      'Scheduled permanent deletion: '
                      '${DateFormat('MMM d, yyyy').format(scheduled)}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: InfernalColors.error,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  if (status?.suspendReason != null &&
                      status!.suspendReason!.trim().isNotEmpty) ...[
                    const SizedBox(height: InfernalSpacing.sm),
                    Text(
                      'Reason: ${status.suspendReason}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: InfernalColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  const SizedBox(height: InfernalSpacing.lg),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const ValueKey('shop-inactive-signout'),
                      onPressed: () =>
                          ref.read(authServiceProvider.notifier).logout(),
                      icon: const Icon(Icons.logout, size: 18),
                      label: const Text('SIGN OUT'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
