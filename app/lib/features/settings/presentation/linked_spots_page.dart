import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/enums.dart';
import '../../../shared/presentation/widgets/neon_divider.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../../spots/presentation/linked_spots_section.dart';

/// Dedicated sub-page listing linked sub-shops and independent contractors
/// for parent shop admins, keeping the main `/settings` hub compact.
class LinkedSpotsPage extends ConsumerWidget {
  const LinkedSpotsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authServiceProvider).value;
    final user = authState?.maybeWhen(
      authenticated: (user) => user,
      orElse: () => null,
    );
    final canView = user != null &&
        user.orgId.isNotEmpty &&
        user.role == UserRole.admin;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: const Text(
          'LINKED SPOTS',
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
                const SizedBox(height: InfernalSpacing.lg),
                if (canView)
                  const LinkedSpotsSection()
                else
                  const NeonPlate(
                    color: InfernalColors.arcane,
                    child: Text(
                      'Only active shop admins can view linked sub-shops and '
                      'independent contractors.',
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
