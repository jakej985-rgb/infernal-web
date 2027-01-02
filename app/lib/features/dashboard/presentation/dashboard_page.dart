import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../app/theme/tokens.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/error_message_helper.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../../../shared/domain/enums.dart';
import '../../../shared/domain/role_permissions.dart';
import '../../admin/presentation/platform_dashboard_page.dart';
import '../data/stats_repository.dart';
import 'widgets/action_queue_card.dart';
import 'widgets/metric_card.dart';
import 'widgets/studio_setup_checklist_card.dart';
import '../../../app/router.dart';
import '../../../shared/data/infernal_labels_provider.dart';

class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authAsync = ref.watch(authServiceProvider);
    final authState = authAsync.value;
    final currentUser = authState?.maybeWhen(
      authenticated: (user) => user,
      orElse: () => null,
    );
    // Avoid mounting shop dashboard providers before authentication resolves
    // (prevents cold-boot flashes and unauthenticated PostgREST queries).
    if (authAsync.isLoading || currentUser == null) {
      return const Scaffold(
        backgroundColor: InfernalColors.background,
        body: Center(
          child: CircularProgressIndicator(color: InfernalColors.blood),
        ),
      );
    }
    final isPlatformAdmin = currentUser.role == UserRole.su;
    final isShopAdmin = RolePermissions.isShopAdmin(currentUser);
    final canViewDocs = RolePermissions.canAccessPrivateDocuments(currentUser);
    if (isPlatformAdmin) {
      return const PlatformDashboardPage();
    }

    final statsAsync = ref.watch(dashboardStatsRepositoryProvider);
    final appointmentsAsync = ref.watch(dashboardTodayAppointmentsProvider);
    final useInfernal = ref.watch(labelModeProvider);
    final customLabels = ref.watch(orgLabelsProvider).value;
    final width = MediaQuery.of(context).size.width;
    final contentWidth = width.clamp(0.0, 1180.0);
    final statsCrossAxisCount = contentWidth < 600
        ? 2
        : (contentWidth < 960 ? 3 : 4);
    final statsAspectRatio = contentWidth < 600
        ? 1.3
        : (contentWidth < 960 ? 1.6 : 2.0);
    final actionsCrossAxisCount = (contentWidth / 200).round().clamp(2, 5);
    final actionsAspectRatio = contentWidth < 600 ? 1.4 : 1.8;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(
          UiLabels.get('dashboard_title', useInfernal, customLabels),
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            color: InfernalColors.textPrimary,
            letterSpacing: 3.0,
          ),
        ),
        centerTitle: false,
        backgroundColor: InfernalColors.surface,
        elevation: 0,
        leading: width < 800
            ? IconButton(
                icon: const Icon(Icons.menu),
                onPressed: () => Scaffold.of(context).openDrawer(),
              )
            : null,
        actions: [
          IconButton(
            icon: const Icon(Icons.logout, color: InfernalColors.textMuted),
            tooltip: 'Sign out',
            onPressed: () =>
                ref.read(authServiceProvider.notifier).logout(),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: InfernalColors.border),
        ),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: CustomScrollView(
            slivers: [
              const SliverToBoxAdapter(
                child: SizedBox(height: InfernalSpacing.sm),
              ),
          SliverPadding(
            padding: const EdgeInsets.all(InfernalSpacing.md),
            sliver: statsAsync.when(
              data: (stats) => SliverGrid.count(
                crossAxisCount: statsCrossAxisCount,
                crossAxisSpacing: InfernalSpacing.md,
                mainAxisSpacing: InfernalSpacing.md,
                childAspectRatio: statsAspectRatio,
                children: [
                  MetricCard(
                    label: UiLabels.get('todays_appointments', useInfernal, customLabels),
                    value: stats.todayRituals.toString(),
                    icon: Icons.auto_awesome,
                    color: InfernalColors.blood,
                    onTap: () => context.go(AppRoutes.appointments),
                    onActionTap: () => context.go('${AppRoutes.appointments}/new'),
                  ),
                  MetricCard(
                    label: UiLabels.get('active_clients', useInfernal, customLabels),
                    value: stats.boundSouls.toString(),
                    icon: Icons.people_outline,
                    color: InfernalColors.arcane,
                    onTap: () => context.go(AppRoutes.clients),
                    onActionTap: () => context.go('${AppRoutes.clients}/new'),
                  ),
                  MetricCard(
                    label: UiLabels.get('open_quotes', useInfernal, customLabels),
                    value: stats.openScrolls.toString(),
                    icon: Icons.history_edu,
                    color: InfernalColors.gold,
                    onTap: () => context.go(AppRoutes.quotes),
                    onActionTap: () => context.go('${AppRoutes.quotes}/new'),
                  ),
                  MetricCard(
                    label: UiLabels.get('pending_actions', useInfernal, customLabels),
                    value: stats.pending.toString(),
                    icon: Icons.hourglass_top,
                    color: InfernalColors.voidColor,
                  ),
                ],
              ),
              loading: () => const SliverToBoxAdapter(
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (e, _) => SliverToBoxAdapter(
                child: Text(
                  'Could not load stats: ${friendlyErrorMessage(e)}',
                  style: const TextStyle(color: InfernalColors.error),
                ),
              ),
            ),
          ),
          const SliverToBoxAdapter(child: StudioSetupChecklistCard()),
          const SliverToBoxAdapter(child: ActionQueueCard()),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                InfernalSpacing.md,
                InfernalSpacing.lg,
                InfernalSpacing.md,
                InfernalSpacing.sm,
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.visibility,
                    color: InfernalColors.blood,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    UiLabels.get('timeline_title', useInfernal, customLabels),
                    style: const TextStyle(
                      color: InfernalColors.textPrimary,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.5,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
            ),
          ),
          appointmentsAsync.when(
            data: (appointments) {
              if (appointments.isEmpty) {
                return SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(InfernalSpacing.xl),
                    child: Center(
                      child: Text(
                        UiLabels.get('no_upcoming_appointments', useInfernal, customLabels),
                        style: const TextStyle(
                          color: InfernalColors.textMuted,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ),
                  ),
                );
              }
              return SliverList(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final appt = appointments[index];
                  final timeFmt = DateFormat.jm().format(appt.startTime);
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: InfernalSpacing.md,
                      vertical: 4,
                    ),
                    child: NeonPlate(
                      color: InfernalColors.blood,
                      padding: EdgeInsets.zero,
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: InfernalColors.blood.withValues(
                            alpha: 0.1,
                          ),
                          child: const Icon(
                            Icons.circle,
                            size: 12,
                            color: InfernalColors.blood,
                          ),
                        ),
                        title: Text(
                          appt.clientName,
                          style: const TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        subtitle: Text(
                          '$timeFmt • ${appt.serviceType}',
                          style: const TextStyle(
                            color: InfernalColors.textSecondary,
                          ),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right,
                          color: InfernalColors.textMuted,
                        ),
                        onTap: () =>
                            context.go('${AppRoutes.appointments}/${appt.id}'),
                      ),
                    ),
                  );
                }, childCount: appointments.length),
              );
            },
            loading: () => const SliverToBoxAdapter(
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => SliverToBoxAdapter(
              child: Text(
                'Could not load appointments: ${friendlyErrorMessage(e)}',
                style: const TextStyle(color: InfernalColors.error),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                InfernalSpacing.md,
                InfernalSpacing.xl,
                InfernalSpacing.md,
                InfernalSpacing.md,
              ),
              child: Text(
                UiLabels.get('summoning_grid_title', useInfernal, customLabels),
                style: const TextStyle(
                  color: InfernalColors.textPrimary,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.5,
                  fontSize: 14,
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: InfernalSpacing.md),
            sliver: SliverGrid.count(
              crossAxisCount: actionsCrossAxisCount,
              mainAxisSpacing: InfernalSpacing.md,
              crossAxisSpacing: InfernalSpacing.md,
              childAspectRatio: actionsAspectRatio,
              children: [
                _QuickActionBtn(
                  icon: Icons.inventory_2_outlined,
                  label: UiLabels.get('action_supplies', useInfernal, customLabels),
                  color: InfernalColors.arcane,
                  onTap: () => context.go(AppRoutes.inventory),
                ),
                _QuickActionBtn(
                  icon: Icons.chat_bubble_outline,
                  label: UiLabels.get('action_invocation', useInfernal, customLabels),
                  color: InfernalColors.blood,
                  onTap: () => context.go(AppRoutes.communications),
                ),
                if (canViewDocs)
                  _QuickActionBtn(
                    icon: Icons.folder_open_outlined,
                    label: UiLabels.get('documents', useInfernal, customLabels),
                    color: InfernalColors.arcane,
                    onTap: () => context.go(AppRoutes.documents),
                  ),
                _QuickActionBtn(
                  icon: Icons.build_outlined,
                  label: UiLabels.get('tools', useInfernal, customLabels),
                  color: InfernalColors.textMuted,
                  onTap: () => context.go(AppRoutes.tools),
                ),
                _QuickActionBtn(
                  icon: Icons.analytics_outlined,
                  label: UiLabels.get('stats', useInfernal, customLabels),
                  color: InfernalColors.gold,
                  onTap: () => context.go(AppRoutes.stats),
                ),
                if (isShopAdmin)
                  _QuickActionBtn(
                    icon: Icons.admin_panel_settings,
                    label: 'Admin',
                    color: InfernalColors.blood,
                    onTap: () => context.go(AppRoutes.adminUsers),
                  ),
                _QuickActionBtn(
                  icon: Icons.settings,
                  label: UiLabels.get('settings', useInfernal, customLabels),
                  color: InfernalColors.voidColor,
                  onTap: () => context.go('/settings'),
                ),
              ],
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 100)),
        ],
      ),
        ),
      ),
    );
  }
}

class _QuickActionBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _QuickActionBtn({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return NeonPlate(
      color: color,
      onTap: onTap,
      padding: const EdgeInsets.all(InfernalSpacing.sm),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(height: 8),
          FittedBox(
            child: Text(
              label.toUpperCase(),
              style: const TextStyle(
                color: InfernalColors.textPrimary,
                fontWeight: FontWeight.bold,
                fontSize: 10,
                letterSpacing: 1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
