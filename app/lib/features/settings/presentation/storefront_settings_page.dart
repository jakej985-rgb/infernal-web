import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/enums.dart';
import '../../../shared/presentation/widgets/neon_divider.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../../spots/presentation/public_spot_editor_section.dart';

/// Dedicated sub-page for managing the shop/sub-shop/contractor public
/// storefront at `/s/:slug`, keeping the main `/settings` hub compact.
class StorefrontSettingsPage extends ConsumerWidget {
  const StorefrontSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authServiceProvider).value;
    final user = authState?.maybeWhen(
      authenticated: (user) => user,
      orElse: () => null,
    );
    final canEdit = user != null &&
        user.orgId.isNotEmpty &&
        user.role == UserRole.admin;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: const Text(
          'PUBLIC STOREFRONT',
          style: TextStyle(
            color: InfernalColors.blood,
            letterSpacing: 3,
            fontSize: 16,
          ),
        ),
        centerTitle: true,
        backgroundColor: InfernalColors.surface,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(InfernalSpacing.lg),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const NeonDivider(blurRadius: 10, thickness: 0.5),
                const SizedBox(height: InfernalSpacing.md),
                const Text(
                  'Publish a read-only public page for your shop, sub-shop, '
                  'or booth.',
                  style: TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: InfernalSpacing.lg),
                if (canEdit)
                  const PublicSpotEditorSection()
                else
                  const NeonPlate(
                    color: InfernalColors.arcane,
                    child: Text(
                      'Only active shop, sub-shop, or contractor admins can '
                      'edit a public storefront page.',
                      style: TextStyle(
                        color: InfernalColors.textSecondary,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ),
                const SizedBox(height: 100),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
