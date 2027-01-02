import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router.dart';
import '../../../../app/theme/tokens.dart';
import '../../../../shared/core/services/integration_service.dart';
import '../../../../shared/domain/role_permissions.dart';
import '../../../../shared/presentation/widgets/neon_plate.dart';
import '../../../../shared/util/shared_prefs_provider.dart';
import '../../../auth/domain/auth_service.dart';
import '../../../auth/domain/auth_state.dart';
import '../../../media/data/portfolio_storage_service.dart';
import '../../../settings/data/settings_provider.dart';
import '../../../spots/data/spots_provider.dart';

class _SetupStep {
  const _SetupStep({
    required this.title,
    required this.subtitle,
    required this.route,
    required this.done,
  });

  final String title;
  final String subtitle;
  final String route;
  final bool done;
}

/// Admin-only, dismissible onboarding checklist on the studio dashboard.
class StudioSetupChecklistCard extends ConsumerStatefulWidget {
  const StudioSetupChecklistCard({super.key});

  static String dismissedKey(String orgId) => 'studio_setup_dismissed_$orgId';

  @override
  ConsumerState<StudioSetupChecklistCard> createState() =>
      _StudioSetupChecklistCardState();
}

class _StudioSetupChecklistCardState
    extends ConsumerState<StudioSetupChecklistCard> {
  Future<void> _dismiss(String orgId) async {
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setBool(StudioSetupChecklistCard.dismissedKey(orgId), true);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authServiceProvider).value;
    final user = authState?.maybeWhen(
      authenticated: (u) => u,
      orElse: () => null,
    );
    if (user == null || !RolePermissions.isShopAdmin(user)) {
      return const SizedBox.shrink();
    }
    final orgId = user.orgId.trim();
    if (orgId.isEmpty) return const SizedBox.shrink();

    final prefs = ref.watch(sharedPreferencesProvider);
    if (prefs.getBool(StudioSetupChecklistCard.dismissedKey(orgId)) == true) {
      return const SizedBox.shrink();
    }

    final settings = ref.watch(shopSettingsProvider);
    final intConfig = ref.watch(watchIntegrationConfigProvider).asData?.value;
    final portfolio = ref.watch(portfolioStatusProvider).asData?.value;
    final spotProfile = ref.watch(mySpotProfileProvider).asData?.value;

    final shopNameConfigured = settings.shopName.trim().isNotEmpty &&
        settings.shopName.trim() != 'Infernal Ink & Steel' &&
        settings.timezone.trim().isNotEmpty;
    final emailOrCalendarConnected = intConfig != null &&
        (intConfig.google.connected || intConfig.smtp.connected);
    final portfolioConnected = portfolio?.connected == true;
    final publicSlug = spotProfile?.slug?.trim() ?? '';
    final publicPageReady = publicSlug.isNotEmpty;

    final steps = <_SetupStep>[
      _SetupStep(
        title: 'Set shop name & timezone',
        subtitle: 'Used across bookings, confirmations, and reminders.',
        route: AppRoutes.settings,
        done: shopNameConfigured,
      ),
      _SetupStep(
        title: 'Connect email or calendar',
        subtitle: 'Enable Google Workspace or SMTP email delivery.',
        route: AppRoutes.settingsIntegrations,
        done: emailOrCalendarConnected,
      ),
      _SetupStep(
        title: 'Connect portfolio storage',
        subtitle: 'Link Drive, OneDrive, or BYO S3/R2 for artwork.',
        route: AppRoutes.settingsIntegrations,
        done: portfolioConnected,
      ),
      _SetupStep(
        title: 'Publish your booking page',
        subtitle: 'Set a /s/slug URL so clients can send inquiries.',
        route: AppRoutes.settingsStorefront,
        done: publicPageReady,
      ),
    ];

    final completedCount = steps.where((s) => s.done).length;
    if (completedCount == steps.length) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        InfernalSpacing.md,
        0,
        InfernalSpacing.md,
        InfernalSpacing.md,
      ),
      child: NeonPlate(
        key: const ValueKey('studio-setup-checklist-card'),
        color: InfernalColors.gold,
        padding: const EdgeInsets.all(InfernalSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.checklist_rounded,
                  color: InfernalColors.gold,
                  size: 18,
                ),
                const SizedBox(width: InfernalSpacing.xs),
                const Expanded(
                  child: Text(
                    'STUDIO SETUP CHECKLIST',
                    style: TextStyle(
                      color: InfernalColors.textPrimary,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      letterSpacing: 1.5,
                    ),
                  ),
                ),
                Text(
                  '$completedCount of ${steps.length} complete',
                  style: const TextStyle(
                    color: InfernalColors.gold,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: InfernalSpacing.xs),
                TextButton(
                  onPressed: () => _dismiss(orgId),
                  style: TextButton.styleFrom(
                    foregroundColor: InfernalColors.textMuted,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('DISMISS'),
                ),
              ],
            ),
            const SizedBox(height: InfernalSpacing.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: completedCount / steps.length,
                backgroundColor: InfernalColors.border,
                color: InfernalColors.gold,
                minHeight: 5,
              ),
            ),
            const SizedBox(height: InfernalSpacing.sm),
            for (final step in steps)
              InkWell(
                borderRadius: BorderRadius.circular(InfernalRadius.sm),
                onTap: () => context.go(step.route),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      children: [
                        Icon(
                          step.done
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                          size: 18,
                          color: step.done
                              ? InfernalColors.success
                              : InfernalColors.textMuted,
                        ),
                        const SizedBox(width: InfernalSpacing.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                step.title,
                                style: TextStyle(
                                  color: step.done
                                      ? InfernalColors.textMuted
                                      : InfernalColors.textPrimary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  decoration: step.done
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                              Text(
                                step.subtitle,
                                style: const TextStyle(
                                  color: InfernalColors.textSecondary,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: InfernalColors.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
