import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../app/router.dart';
import '../../../app/theme/tokens.dart';
import '../../../shared/domain/enums.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/byte_size_format.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../../media/domain/media_models.dart' show StorageWarningLevel;
import '../data/platform_admin_providers.dart';
import '../data/storage_admin_providers.dart';

/// Home dashboard for platform admins (role su): shop management, crash reports
/// and platform settings. Shop admins and artists keep the shop dashboard.
class PlatformDashboardPage extends ConsumerWidget {
  const PlatformDashboardPage({super.key});

  Future<void> _refresh(WidgetRef ref) async {
    ref.invalidate(platformShopsProvider);
    ref.invalidate(platformShopRequestsProvider);
    ref.invalidate(crashReportsProvider);
    ref.invalidate(storageAdminSnapshotProvider);
    try {
      await Future.wait([
        ref.read(platformShopsProvider.future),
        ref.read(platformShopRequestsProvider.future),
        ref.read(crashReportsProvider.future),
        ref.read(storageAdminSnapshotProvider.future),
      ]);
    } catch (_) {
      // The providers keep their error state and the page shows it with RETRY.
      // Swallow the error here so a failed refresh is not reported as a crash.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authServiceProvider).value;
    final isPlatformAdmin = authState?.maybeWhen(
          authenticated: (user) => user.role == UserRole.su,
          orElse: () => false,
        ) ??
        false;

    if (!isPlatformAdmin) {
      return const Scaffold(
        backgroundColor: InfernalColors.background,
        body: Center(
          child: Text(
            'ACCESS DENIED: PLATFORM ADMIN ONLY',
            style: TextStyle(color: InfernalColors.error, letterSpacing: 2),
          ),
        ),
      );
    }

    final shopsAsync = ref.watch(platformShopsProvider);
    final requestsAsync = ref.watch(platformShopRequestsProvider);
    final reportsAsync = ref.watch(crashReportsProvider);
    final storageAsync = ref.watch(storageAdminSnapshotProvider);

    final shops = shopsAsync.value ?? const <PlatformShop>[];
    final requests = requestsAsync.value ?? const <PlatformShopRequest>[];
    final reports = reportsAsync.value ?? const <CrashReport>[];
    final openRequests = requests.where((request) => request.isOpen).toList();
    final unresolvedReports =
        reports.where((report) => !report.resolved).toList();
    final isLoading = shopsAsync.isLoading ||
        requestsAsync.isLoading ||
        reportsAsync.isLoading;
    final loadError = shopsAsync.error ?? requestsAsync.error ?? reportsAsync.error;

    final width = MediaQuery.sizeOf(context).width;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(
          'PLATFORM OVERVIEW',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: InfernalColors.blood,
                fontWeight: FontWeight.bold,
                letterSpacing: 3,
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
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh, color: InfernalColors.textMuted),
            onPressed: () {
              _refresh(ref);
            },
          ),
          IconButton(
            tooltip: 'Log out',
            icon: const Icon(Icons.logout, color: InfernalColors.textMuted),
            onPressed: () => ref.read(authServiceProvider.notifier).logout(),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: InfernalColors.blood,
        backgroundColor: InfernalColors.surface,
        onRefresh: () => _refresh(ref),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(InfernalSpacing.md),
          children: [
            if (loadError != null) ...[
              NeonPlate(
                color: InfernalColors.error,
                child: Row(
                  children: [
                    const Icon(
                      Icons.error_outline,
                      color: InfernalColors.error,
                      size: 18,
                    ),
                    const SizedBox(width: InfernalSpacing.sm),
                    Expanded(
                      child: Text(
                        'Could not load platform data: $loadError',
                        style: const TextStyle(
                          color: InfernalColors.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        _refresh(ref);
                      },
                      child: const Text('RETRY'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: InfernalSpacing.md),
            ],
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 780 ? 3 : 1;
                final cardWidth = columns == 1
                    ? constraints.maxWidth
                    : (constraints.maxWidth -
                            InfernalSpacing.md * (columns - 1)) /
                        columns;
                return Wrap(
                  spacing: InfernalSpacing.md,
                  runSpacing: InfernalSpacing.md,
                  children: [
                    SizedBox(
                      width: cardWidth,
                      child: _StatCard(
                        label: 'SHOPS',
                        value: '${shops.length}',
                        icon: Icons.storefront,
                        color: InfernalColors.blood,
                        loading: shopsAsync.isLoading && !shopsAsync.hasValue,
                        onTap: () => context.go(AppRoutes.adminShops),
                      ),
                    ),
                    SizedBox(
                      width: cardWidth,
                      child: _StatCard(
                        label: 'OPEN SHOP REQUESTS',
                        value: '${openRequests.length}',
                        icon: Icons.assignment_outlined,
                        color: InfernalColors.gold,
                        loading:
                            requestsAsync.isLoading && !requestsAsync.hasValue,
                        onTap: () => context.go(AppRoutes.adminRequests),
                      ),
                    ),
                    SizedBox(
                      width: cardWidth,
                      child: _StatCard(
                        label: 'UNRESOLVED CRASHES',
                        value: '${unresolvedReports.length}',
                        icon: Icons.bug_report_outlined,
                        color: InfernalColors.ember,
                        loading:
                            reportsAsync.isLoading && !reportsAsync.hasValue,
                        onTap: () => context.go(AppRoutes.crashReports),
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: InfernalSpacing.lg),
            _DashboardSection(
              title: 'Shop Management',
              icon: Icons.storefront,
              color: InfernalColors.blood,
              actionLabel: 'ALL SHOPS',
              onAction: () => context.go(AppRoutes.adminShops),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isLoading
                        ? 'Loading shops...'
                        : '${shops.length} shops across the app · '
                            '${openRequests.length} open requests',
                    style: const TextStyle(
                      color: InfernalColors.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  Row(
                    children: [
                      const Expanded(
                        child: _SubHeading('RECENT SHOP REQUESTS'),
                      ),
                      TextButton(
                        onPressed: () => context.go(AppRoutes.adminRequests),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: InfernalSpacing.sm,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text(
                          'REVIEW REQUESTS',
                          style: TextStyle(
                            color: InfernalColors.gold,
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                            letterSpacing: 1,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: InfernalSpacing.xs),
                  if (requests.isEmpty)
                    const _EmptyLine('No shop requests received yet.')
                  else
                    ...requests.take(5).map(
                          (request) => _RequestRow(
                            request: request,
                            onTap: () => context.go(AppRoutes.adminRequests),
                          ),
                        ),
                  const SizedBox(height: InfernalSpacing.md),
                  const _SubHeading('SHOPS'),
                  const SizedBox(height: InfernalSpacing.xs),
                  if (shops.isEmpty)
                    const _EmptyLine('No shops found yet.')
                  else
                    ...shops.take(5).map(
                          (shop) => _ShopRow(
                            shop: shop,
                            onTap: () => context.go(AppRoutes.adminShops),
                          ),
                        ),
                  if (shops.length > 5)
                    Padding(
                      padding: const EdgeInsets.only(top: InfernalSpacing.xs),
                      child: Text(
                        '+ ${shops.length - 5} more shops',
                        style: const TextStyle(
                          color: InfernalColors.textMuted,
                          fontSize: 12,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: InfernalSpacing.lg),
            _DashboardSection(
              title: 'R2 Storage',
              icon: Icons.cloud_outlined,
              color: InfernalColors.arcane,
              actionLabel: 'STORAGE',
              onAction: () => context.go(AppRoutes.adminStorage),
              child: _PlatformStorageSummary(
                storageAsync: storageAsync,
                onRetry: () => ref.invalidate(storageAdminSnapshotProvider),
              ),
            ),
            const SizedBox(height: InfernalSpacing.lg),
            _DashboardSection(
              title: 'Crash Reports',
              icon: Icons.bug_report_outlined,
              color: InfernalColors.ember,
              actionLabel: 'VIEW ALL',
              onAction: () => context.go(AppRoutes.crashReports),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isLoading
                        ? 'Loading crash reports...'
                        : '${unresolvedReports.length} unresolved · '
                            '${reports.length} total',
                    style: const TextStyle(
                      color: InfernalColors.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  if (reports.isEmpty)
                    const _EmptyLine('No crash reports received yet.')
                  else
                    ...reports.take(5).map((report) => _CrashRow(report: report)),
                ],
              ),
            ),
            const SizedBox(height: InfernalSpacing.lg),
            _DashboardSection(
              title: 'Platform Settings',
              icon: Icons.admin_panel_settings_outlined,
              color: InfernalColors.arcane,
              childPadding: EdgeInsets.zero,
              child: Column(
                children: [
                  _ShortcutTile(
                    title: 'Platform Admins',
                    subtitle: 'App-wide admin team',
                    icon: Icons.shield_outlined,
                    onTap: () => context.go(AppRoutes.platformAdmins),
                  ),
                  _ShortcutTile(
                    title: 'Email Settings',
                    subtitle: 'SMTP sender and system email',
                    icon: Icons.mark_email_read_outlined,
                    onTap: () => context.go(AppRoutes.platformEmail),
                  ),
                  _ShortcutTile(
                    title: 'System Status',
                    subtitle: 'Audit logs & machine health',
                    icon: Icons.analytics,
                    onTap: () => context.go(AppRoutes.systemStatus),
                  ),
                  _ShortcutTile(
                    title: 'Settings',
                    subtitle: 'App and shop settings',
                    icon: Icons.settings,
                    onTap: () => context.go(AppRoutes.settings),
                  ),
                ],
              ),
            ),
            const SizedBox(height: InfernalSpacing.xl),
          ],
        ),
      ),
    );
  }
}

Color _requestStatusColor(String status) => switch (status.toLowerCase()) {
      'pending' => InfernalColors.warning,
      'approved' => InfernalColors.info,
      'expired' => InfernalColors.warning,
      'claimed' => InfernalColors.success,
      'rejected' => InfernalColors.error,
      _ => InfernalColors.textMuted,
    };

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    this.onTap,
    this.loading = false,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return NeonPlate(
      color: color,
      onTap: onTap,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: Row(
        children: [
          Icon(icon, color: color, size: InfernalIconSize.lg),
          const SizedBox(width: InfernalSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 2),
                if (loading)
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: color),
                  )
                else
                  Text(
                    value,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          color: InfernalColors.textPrimary,
                          fontWeight: FontWeight.bold,
                        ),
                  ),
              ],
            ),
          ),
          if (onTap != null)
            const Icon(
              Icons.chevron_right,
              color: InfernalColors.textMuted,
              size: 20,
            ),
        ],
      ),
    );
  }
}

class _DashboardSection extends StatelessWidget {
  const _DashboardSection({
    required this.title,
    required this.icon,
    required this.color,
    required this.child,
    this.childPadding = const EdgeInsets.all(InfernalSpacing.md),
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final IconData icon;
  final Color color;
  final Widget child;
  final EdgeInsetsGeometry childPadding;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return NeonPlate(
      color: color,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              InfernalSpacing.md,
              InfernalSpacing.sm,
              InfernalSpacing.sm,
              InfernalSpacing.sm,
            ),
            child: Row(
              children: [
                Icon(icon, color: color, size: InfernalIconSize.sm),
                const SizedBox(width: InfernalSpacing.sm),
                Expanded(
                  child: Text(
                    title.toUpperCase(),
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: InfernalColors.textPrimary,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.5,
                        ),
                  ),
                ),
                if (onAction != null)
                  TextButton(
                    onPressed: onAction,
                    child: Text(
                      actionLabel ?? 'VIEW ALL',
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1, color: InfernalColors.divider),
          Padding(padding: childPadding, child: child),
        ],
      ),
    );
  }
}

class _SubHeading extends StatelessWidget {
  const _SubHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: InfernalColors.textMuted,
        fontSize: 11,
        fontWeight: FontWeight.bold,
        letterSpacing: 1.5,
      ),
    );
  }
}

class _EmptyLine extends StatelessWidget {
  const _EmptyLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: InfernalSpacing.xs),
      child: Text(
        text,
        style: const TextStyle(color: InfernalColors.textMuted, fontSize: 13),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(InfernalRadius.pill),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.bold,
          letterSpacing: 1,
        ),
      ),
    );
  }
}

class _RequestRow extends StatelessWidget {
  const _RequestRow({required this.request, this.onTap});

  final PlatformShopRequest request;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = _requestStatusColor(request.displayStatus);
    final details = [request.displayName, request.email]
        .where((value) => value.trim().isNotEmpty)
        .join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          ),
          const SizedBox(width: InfernalSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  request.shopName,
                  style: const TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (details.isNotEmpty)
                  Text(
                    details,
                    style: const TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: InfernalSpacing.sm),
          _StatusPill(label: request.displayStatus.toUpperCase(), color: color),
        ],
        ),
      ),
    );
  }
}

class _ShopRow extends StatelessWidget {
  const _ShopRow({required this.shop, this.onTap});

  final PlatformShop shop;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
        children: [
          const Icon(
            Icons.storefront_outlined,
            color: InfernalColors.textSecondary,
            size: 18,
          ),
          const SizedBox(width: InfernalSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  shop.name.isEmpty ? shop.id : shop.name,
                  style: const TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (shop.createdAt != null)
                  Text(
                    'Created ${DateFormat('MMM d, yyyy').format(shop.createdAt!)}',
                    style: const TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
          const Icon(
            Icons.chevron_right,
            color: InfernalColors.textMuted,
            size: 18,
          ),
        ],
        ),
      ),
    );
  }
}

class _CrashRow extends StatelessWidget {
  const _CrashRow({required this.report});

  final CrashReport report;

  @override
  Widget build(BuildContext context) {
    final color =
        report.resolved ? InfernalColors.success : InfernalColors.error;
    final meta = [
      DateFormat('MMM d, HH:mm').format(report.createdAt),
      report.platform.isEmpty ? 'unknown platform' : report.platform,
      report.appVersion.isEmpty ? 'unknown version' : 'v${report.appVersion}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              report.resolved
                  ? Icons.check_circle_outline
                  : Icons.error_outline,
              color: color,
              size: 18,
            ),
          ),
          const SizedBox(width: InfernalSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  report.errorMessage,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  meta,
                  style: const TextStyle(
                    color: InfernalColors.textMuted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: InfernalSpacing.sm),
          _StatusPill(
            label: report.resolved ? 'RESOLVED' : 'NEW',
            color: color,
          ),
        ],
      ),
    );
  }
}

class _ShortcutTile extends StatelessWidget {
  const _ShortcutTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: InfernalColors.textSecondary, size: 20),
      title: Text(
        title,
        style: const TextStyle(
          color: InfernalColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(color: InfernalColors.textMuted, fontSize: 13),
      ),
      trailing: const Icon(
        Icons.chevron_right,
        color: InfernalColors.textMuted,
        size: 20,
      ),
      onTap: onTap,
    );
  }
}

class _PlatformStorageSummary extends StatelessWidget {
  const _PlatformStorageSummary({
    required this.storageAsync,
    required this.onRetry,
  });

  final AsyncValue<StorageAdminSnapshot> storageAsync;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return storageAsync.when(
      loading: () => const Row(
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: InfernalColors.arcane,
            ),
          ),
          SizedBox(width: InfernalSpacing.sm),
          Text(
            'Loading storage summary...',
            style: TextStyle(color: InfernalColors.textSecondary, fontSize: 13),
          ),
        ],
      ),
      error: (error, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Could not load storage summary: ${_storageErrorText(error)}',
            style: const TextStyle(
              color: InfernalColors.error,
              fontSize: 13,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: onRetry,
              child: const Text('RETRY'),
            ),
          ),
        ],
      ),
      data: (snapshot) {
        if (!snapshot.schemaAvailable) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                snapshot.unavailableReason ??
                    defaultStorageSchemaUnavailableMessage,
                style: const TextStyle(
                  color: InfernalColors.textSecondary,
                  fontSize: 13,
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: onRetry,
                  child: const Text('RETRY'),
                ),
              ),
            ],
          );
        }
        final approaching = snapshot.shopsWithWarnings;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: InfernalSpacing.lg,
              runSpacing: InfernalSpacing.sm,
              children: [
                _StorageMetric(
                  label: 'TOTAL R2 USED',
                  value: formatByteSize(snapshot.totalUsedBytes),
                ),
                _StorageMetric(
                  label: 'ALLOCATED QUOTAS',
                  value: formatByteSize(snapshot.totalQuotaBytes),
                ),
                _StorageMetric(
                  label: 'ACTIVE SHOPS',
                  value: '${snapshot.activeShopCount}',
                ),
                _StorageMetric(
                  label: 'TOTAL MEDIA OBJECTS',
                  value: '${snapshot.totalObjectCount}',
                ),
                _StorageMetric(
                  label: 'SHOPS APPROACHING QUOTA',
                  value: '${approaching.length}',
                  valueColor: approaching.isEmpty
                      ? null
                      : InfernalColors.warning,
                ),
              ],
            ),
            const SizedBox(height: InfernalSpacing.sm),
            if (approaching.isEmpty)
              const Text(
                'No shops are approaching their storage quotas (80% or more).',
                style: TextStyle(
                  color: InfernalColors.textMuted,
                  fontSize: 12,
                ),
              )
            else
              for (final shop in approaching.take(5))
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          shop.shopName,
                          style: const TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      const SizedBox(width: InfernalSpacing.sm),
                      Text(
                        '${_storageWarningLabel(shop.warningLevel)} · '
                        '${shop.percentageLabel} · '
                        '${formatByteSize(shop.remainingBytes)} left',
                        style: TextStyle(
                          color: _storageWarningColor(shop.warningLevel),
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
            if (approaching.length > 5)
              Text(
                '+ ${approaching.length - 5} more shops approaching quota',
                style: const TextStyle(
                  color: InfernalColors.textMuted,
                  fontSize: 12,
                ),
              ),
            const SizedBox(height: InfernalSpacing.sm),
            const Text(
              'Based on PostgreSQL accounting of finalized media. Pending '
              'reservations, temporary staging objects and orphaned R2 objects '
              'are excluded, so these totals are not Cloudflare billing-level '
              'bucket usage.',
              style: TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 11,
                height: 1.35,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StorageMetric extends StatelessWidget {
  const _StorageMetric({required this.label, required this.value, this.valueColor});

  final String label;
  final String value;
  final Color? valueColor;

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
            fontWeight: FontWeight.w600,
            letterSpacing: 1.2,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            color: valueColor ?? InfernalColors.textPrimary,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

String _storageWarningLabel(StorageWarningLevel level) => switch (level) {
  StorageWarningLevel.ok => 'Normal',
  StorageWarningLevel.warning => 'Warning',
  StorageWarningLevel.critical => 'Critical',
  StorageWarningLevel.full => 'Full',
};

Color _storageWarningColor(StorageWarningLevel level) => switch (level) {
  StorageWarningLevel.ok => InfernalColors.success,
  StorageWarningLevel.warning => InfernalColors.warning,
  StorageWarningLevel.critical => InfernalColors.ember,
  StorageWarningLevel.full => InfernalColors.error,
};

String _storageErrorText(Object error) {
  final text = error.toString();
  if (text.startsWith('Exception: ')) return text.substring(11);
  return text;
}
