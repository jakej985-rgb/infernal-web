/// Application shell with navigation (sidebar/bottom nav)
library;

import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens.dart';
import '../../features/auth/domain/auth_service.dart';
import '../../features/auth/domain/auth_state.dart';
import '../../shared/domain/enums.dart';
import '../../shared/domain/role_permissions.dart';
import '../data/infernal_labels_provider.dart';
import 'command_palette_dialog.dart';

/// Navigation item configuration
class NavItem {
  final String id;
  final String? label;
  final IconData icon;
  final IconData selectedIcon;
  final String route;

  const NavItem({
    required this.id,
    this.label,
    required this.icon,
    required this.selectedIcon,
    required this.route,
  });
}

/// Shop navigation items for shop admins and artists.
const navItems = [
  NavItem(
    id: 'home',
    icon: Icons.dashboard_outlined,
    selectedIcon: Icons.dashboard,
    route: AppRoutes.dashboard,
  ),
  NavItem(
    id: 'calendar',
    icon: Icons.calendar_month_outlined,
    selectedIcon: Icons.calendar_month,
    route: AppRoutes.appointments,
  ),
  NavItem(
    id: 'contacts',
    icon: Icons.people_outline,
    selectedIcon: Icons.people,
    route: AppRoutes.clients,
  ),
  NavItem(
    id: 'quotes',
    icon: Icons.request_quote_outlined,
    selectedIcon: Icons.request_quote,
    route: AppRoutes.quotes,
  ),
  NavItem(
    id: 'documents',
    icon: Icons.folder_open_outlined,
    selectedIcon: Icons.folder,
    route: AppRoutes.documents,
  ),
  NavItem(
    id: 'settings',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
    route: AppRoutes.settings,
  ),
  NavItem(
    id: 'stats',
    icon: Icons.analytics_outlined,
    selectedIcon: Icons.analytics,
    route: AppRoutes.stats,
  ),
  NavItem(
    id: 'tools',
    icon: Icons.build_outlined,
    selectedIcon: Icons.build,
    route: AppRoutes.tools,
  ),
  NavItem(
    id: 'media',
    label: 'Media',
    icon: Icons.photo_library_outlined,
    selectedIcon: Icons.photo_library,
    route: AppRoutes.media,
  ),
];

/// Platform navigation items for platform admins (role su).
const platformNavItems = [
  NavItem(
    id: 'platform_home',
    label: 'Home',
    icon: Icons.dashboard_outlined,
    selectedIcon: Icons.dashboard,
    route: AppRoutes.dashboard,
  ),
  NavItem(
    id: 'platform_shops',
    label: 'Shops',
    icon: Icons.storefront_outlined,
    selectedIcon: Icons.storefront,
    route: AppRoutes.adminShops,
  ),
  NavItem(
    id: 'platform_requests',
    label: 'Shop Requests',
    icon: Icons.assignment_outlined,
    selectedIcon: Icons.assignment,
    route: AppRoutes.adminRequests,
  ),
  NavItem(
    id: 'platform_crashes',
    label: 'Crash Reports',
    icon: Icons.bug_report_outlined,
    selectedIcon: Icons.bug_report,
    route: AppRoutes.crashReports,
  ),
  NavItem(
    id: 'platform_admins',
    label: 'Platform Admins',
    icon: Icons.shield_outlined,
    selectedIcon: Icons.shield,
    route: AppRoutes.platformAdmins,
  ),
  NavItem(
    id: 'platform_storage',
    label: 'Storage',
    icon: Icons.cloud_queue_outlined,
    selectedIcon: Icons.cloud_queue,
    route: AppRoutes.adminStorage,
  ),
  NavItem(
    id: 'platform_settings',
    label: 'Settings',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
    route: AppRoutes.settings,
  ),
];

/// Resolves the selected navigation index for [currentPath], mapping nested
/// utility routes (`/inventory`, `/communications`) under the Tools item.
int resolveNavSelectedIndex(List<NavItem> items, String currentPath) {
  for (int i = 0; i < items.length; i++) {
    final route = items[i].route;
    if (currentPath == route || currentPath.startsWith('$route/')) {
      return i;
    }
  }
  final toolsIdx = items.indexWhere((item) => item.route == AppRoutes.tools);
  if (toolsIdx != -1 &&
      (currentPath.startsWith(AppRoutes.inventory) ||
          currentPath.startsWith(AppRoutes.communications))) {
    return toolsIdx;
  }
  return 0;
}

/// Main app shell that provides consistent navigation
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authServiceProvider).value;
    final currentUser = authState?.maybeWhen(
      authenticated: (user) => user,
      orElse: () => null,
    );
    final isPlatformAdmin = currentUser?.role == UserRole.su;
    final canViewDocs = RolePermissions.canAccessPrivateDocuments(currentUser);
    final items = isPlatformAdmin
        ? platformNavItems
        : navItems
            .where((item) => item.route != AppRoutes.documents || canViewDocs)
            .toList();
    final isWide = MediaQuery.sizeOf(context).width >= 800;
    final currentPath = GoRouterState.of(context).matchedLocation;

    void openPalette() {
      showCommandPalette(
        context,
        isPlatformAdmin: isPlatformAdmin,
        isShopAdmin: RolePermissions.isShopAdmin(currentUser),
        canViewDocs: canViewDocs,
      );
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            openPalette,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): openPalette,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          drawer: isWide
              ? null
              : _AppDrawer(
                  currentPath: currentPath,
                  items: items,
                  onOpenPalette: openPalette,
                ),
          body: isWide
              ? Row(
                  children: [
                    _NavigationRail(
                      currentPath: currentPath,
                      items: items,
                      onOpenPalette: openPalette,
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: child),
                  ],
                )
              : child,
        ),
      ),
    );
  }
}

class _AppDrawer extends ConsumerWidget {
  const _AppDrawer({
    required this.currentPath,
    required this.items,
    required this.onOpenPalette,
  });

  final String currentPath;
  final List<NavItem> items;
  final VoidCallback onOpenPalette;

  int _selectedIndex() => resolveNavSelectedIndex(items, currentPath);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final useInfernal = ref.watch(labelModeProvider);
    final customLabels = ref.watch(orgLabelsProvider).value;
    final appTitle = UiLabels.get('app_title', useInfernal, customLabels);
    final selectedIdx = _selectedIndex();

    return Drawer(
      backgroundColor: InfernalColors.background,
      child: Column(
        children: [
          DrawerHeader(
            decoration: const BoxDecoration(
              color: InfernalColors.surface,
              border: Border(
                bottom: BorderSide(color: InfernalColors.border, width: 1),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: InfernalColors.blood.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(InfernalRadius.md),
                    border: Border.all(color: InfernalColors.blood, width: 2),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(2.0),
                    child: Image.asset(
                      'assets/logo.png',
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
                const SizedBox(width: InfernalSpacing.md),
                Expanded(
                  child: Text(
                    appTitle,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: InfernalColors.blood,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 2.0,
                        ),
                  ),
                ),
              ],
            ),
          ),
          ListTile(
            key: const ValueKey('drawer-quick-search-button'),
            leading: const Icon(Icons.search, color: InfernalColors.gold),
            title: const Text(
              'Quick Search',
              style: TextStyle(color: InfernalColors.textPrimary),
            ),
            subtitle: const Text(
              'Jump to page, action, or client',
              style: TextStyle(color: InfernalColors.textMuted, fontSize: 11),
            ),
            onTap: () {
              Navigator.pop(context);
              onOpenPalette();
            },
          ),
          const Divider(height: 1, color: InfernalColors.border),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: InfernalSpacing.sm),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                final label =
                    item.label ?? UiLabels.get(item.id, useInfernal, customLabels);
                final isSelected = index == selectedIdx;
                return ListTile(
                  leading: Icon(
                    isSelected ? item.selectedIcon : item.icon,
                    color: isSelected ? InfernalColors.blood : InfernalColors.textSecondary,
                  ),
                  title: Text(
                    label,
                    style: TextStyle(
                      color: isSelected ? InfernalColors.blood : InfernalColors.textPrimary,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                  selected: isSelected,
                  selectedTileColor: InfernalColors.blood.withValues(alpha: 0.1),
                  onTap: () {
                    // Close the drawer first
                    Navigator.pop(context);
                    // Navigate to destination
                    context.go(item.route);
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _NavigationRail extends ConsumerWidget {
  const _NavigationRail({
    required this.currentPath,
    required this.items,
    required this.onOpenPalette,
  });

  final String currentPath;
  final List<NavItem> items;
  final VoidCallback onOpenPalette;

  int _selectedIndex() => resolveNavSelectedIndex(items, currentPath);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final useInfernal = ref.watch(labelModeProvider);
    final customLabels = ref.watch(orgLabelsProvider).value;
    final appTitle = UiLabels.get('app_title', useInfernal, customLabels);

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: IntrinsicHeight(
              child: NavigationRail(
                backgroundColor: InfernalColors.surface,
                minWidth: 96,
                useIndicator: true,
                indicatorColor: InfernalColors.blood.withValues(alpha: 0.18),
                selectedIndex: _selectedIndex(),
                onDestinationSelected: (index) => _navigate(context, index),
                labelType: NavigationRailLabelType.all,
                leading: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: InfernalSpacing.lg,
                    horizontal: InfernalSpacing.xs,
                  ),
                  child: Column(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: InfernalColors.blood.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(
                            InfernalRadius.md,
                          ),
                          border: Border.all(
                            color: InfernalColors.blood,
                            width: 2,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(2.0),
                          child: Image.asset(
                            'assets/logo.png',
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                      const SizedBox(height: InfernalSpacing.sm),
                      SizedBox(
                        width: 84,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            appTitle,
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(
                                  color: InfernalColors.textMuted,
                                  letterSpacing: 1.4,
                                ),
                          ),
                        ),
                      ),
                      const SizedBox(height: InfernalSpacing.sm),
                      Tooltip(
                        message: 'Quick jump (Ctrl/Cmd + K)',
                        child: InkWell(
                          key: const ValueKey('rail-command-palette-button'),
                          borderRadius: BorderRadius.circular(
                            InfernalRadius.sm,
                          ),
                          onTap: onOpenPalette,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: InfernalColors.background,
                              borderRadius: BorderRadius.circular(
                                InfernalRadius.sm,
                              ),
                              border: Border.all(color: InfernalColors.border),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.search,
                                  size: 13,
                                  color: InfernalColors.textMuted,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  'Ctrl+K',
                                  style: TextStyle(
                                    color: InfernalColors.textMuted,
                                    fontSize: 10,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                destinations: items.map((item) {
                  final label =
                      item.label ?? UiLabels.get(item.id, useInfernal, customLabels);
                  return NavigationRailDestination(
                    icon: Icon(item.icon),
                    selectedIcon: Icon(item.selectedIcon),
                    label: Text(label),
                  );
                }).toList(),
              ),
            ),
          ),
        );
      },
    );
  }

  void _navigate(BuildContext context, int index) {
    context.go(items[index].route);
  }
}
