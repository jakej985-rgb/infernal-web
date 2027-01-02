import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/router.dart';
import '../../../app/theme/tokens.dart';
import '../../../features/auth/domain/auth_service.dart';
import '../../../features/auth/domain/auth_state.dart';
import '../../../shared/data/infernal_labels_provider.dart';
import '../../../shared/data/org_labels_provider.dart';
import '../../../shared/domain/enums.dart';
import '../../../shared/presentation/widgets/neon_divider.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../spots/presentation/linked_spots_section.dart';
import '../../spots/presentation/public_spot_editor_section.dart';
import '../data/settings_provider.dart';
import 'integrations_page.dart';
import 'widgets/deposits_panel.dart';
import 'widgets/pricing_panel.dart';
import 'widgets/reset_defaults_panel.dart';
import 'widgets/shop_profile_panel.dart';
import 'widgets/studio_terminology_panel.dart';

const double kSettingsDesktopBreakpoint = 900;

String formatDepositSubtitle(ShopSettings? settings) {
  final amount = settings?.depositAmount ?? 0;
  final formatted = amount == amount.roundToDouble()
      ? amount.toInt().toString()
      : amount.toStringAsFixed(2);
  if ((settings?.depositType ?? 'percentage') == 'fixed') {
    return '\$$formatted flat deposit';
  }
  return '$formatted% deposit';
}

class _SettingsNavEntry {
  const _SettingsNavEntry({
    required this.id,
    required this.title,
    required this.icon,
    this.subtitle,
    this.route,
    this.isDestructive = false,
  });

  final String id;
  final String title;
  final IconData icon;
  final String? subtitle;
  final String? route;
  final bool isDestructive;
}

class _SettingsNavGroup {
  const _SettingsNavGroup({
    required this.label,
    required this.accent,
    required this.entries,
  });

  final String label;
  final Color accent;
  final List<_SettingsNavEntry> entries;
}

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key, this.initialSection});

  final String? initialSection;

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  static const Set<String> _validInlineSections = {
    'profile',
    'storefront',
    'terminology',
    'pricing',
    'deposits',
    'integrations',
    'spots',
    'reset',
  };

  late String _selectedSection;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialSection;
    _selectedSection =
        initial != null && _validInlineSections.contains(initial)
            ? initial
            : 'profile';
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.initialSection;
    if (next != oldWidget.initialSection &&
        next != null &&
        _validInlineSections.contains(next)) {
      _selectedSection = next;
    }
  }

  List<_SettingsNavGroup> _buildDesktopGroups({
    required ShopSettings? settings,
    required String labelMode,
    required bool isSystemAdmin,
    required bool canManageOrgSettings,
  }) {
    final canEditSpots = !isSystemAdmin && canManageOrgSettings;
    return [
      _SettingsNavGroup(
        label: 'STUDIO & BRANDING',
        accent: InfernalColors.blood,
        entries: [
          _SettingsNavEntry(
            id: 'profile',
            title: 'Shop Profile',
            subtitle: settings?.shopName ?? 'Name, logo, accent color',
            icon: Icons.business,
          ),
          if (canEditSpots)
            const _SettingsNavEntry(
              id: 'storefront',
              title: 'Public Storefront',
              subtitle: 'URL slug, bio, hours & booking link',
              icon: Icons.public,
            ),
          _SettingsNavEntry(
            id: 'terminology',
            title: 'Studio Terminology',
            subtitle: _getSubtitleForMode(labelMode),
            icon: Icons.auto_awesome,
          ),
        ],
      ),
      _SettingsNavGroup(
        label: 'BOOKING & PAYMENTS',
        accent: InfernalColors.gold,
        entries: [
          const _SettingsNavEntry(
            id: 'pricing',
            title: 'Pricing',
            subtitle: 'Hourly rates, minimums',
            icon: Icons.attach_money,
          ),
          _SettingsNavEntry(
            id: 'deposits',
            title: 'Deposits',
            subtitle: formatDepositSubtitle(settings),
            icon: Icons.payments,
          ),
        ],
      ),
      _SettingsNavGroup(
        label: 'CONNECTIONS',
        accent: InfernalColors.arcane,
        entries: [
          if (isSystemAdmin)
            const _SettingsNavEntry(
              id: 'platform_email',
              title: 'Email Settings',
              subtitle: 'Platform SMTP sender settings',
              icon: Icons.email_outlined,
              route: AppRoutes.platformEmail,
            )
          else
            const _SettingsNavEntry(
              id: 'integrations',
              title: 'Integrations',
              subtitle: 'Google Workspace, SMTP & Portfolio storage',
              icon: Icons.hub_outlined,
            ),
        ],
      ),
      _SettingsNavGroup(
        label: 'TEAM & SPOTS',
        accent: InfernalColors.ember,
        entries: [
          const _SettingsNavEntry(
            id: 'users',
            title: 'User Management',
            subtitle: 'Artists and admins',
            icon: Icons.group,
            route: AppRoutes.adminUsers,
          ),
          if (canEditSpots)
            const _SettingsNavEntry(
              id: 'spots',
              title: 'Linked Spots',
              subtitle: 'Sub-shops & independent contractors',
              icon: Icons.workspaces_outline,
            ),
          const _SettingsNavEntry(
            id: 'status',
            title: 'System Status',
            subtitle: 'Audit logs & machine health',
            icon: Icons.analytics,
            route: AppRoutes.systemStatus,
          ),
        ],
      ),
      if (isSystemAdmin)
        const _SettingsNavGroup(
          label: 'PLATFORM ADMIN',
          accent: InfernalColors.arcane,
          entries: [
            _SettingsNavEntry(
              id: 'admin_shops',
              title: 'Shops',
              icon: Icons.storefront,
              route: AppRoutes.adminShops,
            ),
            _SettingsNavEntry(
              id: 'admin_requests',
              title: 'Shop Requests',
              icon: Icons.reviews,
              route: AppRoutes.adminRequests,
            ),
            _SettingsNavEntry(
              id: 'platform_admins',
              title: 'Platform Admins',
              icon: Icons.shield_outlined,
              route: AppRoutes.platformAdmins,
            ),
            _SettingsNavEntry(
              id: 'admin_storage',
              title: 'Storage',
              icon: Icons.cloud_queue_outlined,
              route: AppRoutes.adminStorage,
            ),
            _SettingsNavEntry(
              id: 'crash_reports',
              title: 'Crash Reports',
              icon: Icons.bug_report_outlined,
              route: AppRoutes.crashReports,
            ),
          ],
        ),
      const _SettingsNavGroup(
        label: 'ADVANCED',
        accent: InfernalColors.voidColor,
        entries: [
          _SettingsNavEntry(
            id: 'reset',
            title: 'Reset to Defaults',
            icon: Icons.restore,
            isDestructive: true,
          ),
        ],
      ),
    ];
  }

  String _effectiveSection(bool isSystemAdmin, bool canManageOrgSettings) {
    final canEditSpots = !isSystemAdmin && canManageOrgSettings;
    if ((_selectedSection == 'storefront' || _selectedSection == 'spots') &&
        !canEditSpots) {
      return 'profile';
    }
    if (_selectedSection == 'integrations' && isSystemAdmin) {
      return 'profile';
    }
    return _selectedSection;
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(shopSettingsProvider);
    final labelMode = ref.watch(labelModeProvider);
    final authState = ref.watch(authServiceProvider).value;
    final user = authState?.maybeWhen(
      authenticated: (user) => user,
      orElse: () => null,
    );
    final isSystemAdmin = user?.role == UserRole.su;
    final canManageOrgSettings = user != null &&
        user.orgId.isNotEmpty &&
        (user.role == UserRole.admin || user.role == UserRole.su);
    final screenWidth = MediaQuery.sizeOf(context).width;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        automaticallyImplyLeading: screenWidth < kSettingsDesktopBreakpoint,
        title: Text(
          UiLabels.get('settings_title', labelMode),
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            color: InfernalColors.textPrimary,
            letterSpacing: 3,
          ),
        ),
        centerTitle: false,
        backgroundColor: InfernalColors.surface,
        elevation: 0,
        leading: screenWidth < 800
            ? IconButton(
                icon: const Icon(Icons.menu),
                onPressed: () => Scaffold.of(context).openDrawer(),
              )
            : null,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: InfernalColors.border),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= kSettingsDesktopBreakpoint) {
            return _buildDesktopSplitLayout(
              context,
              settings: settings,
              labelMode: labelMode,
              isSystemAdmin: isSystemAdmin,
              canManageOrgSettings: canManageOrgSettings,
            );
          }
          return _buildMobileSettingsList(
            context,
            settings: settings,
            labelMode: labelMode,
            isSystemAdmin: isSystemAdmin,
            canManageOrgSettings: canManageOrgSettings,
          );
        },
      ),
    );
  }

  Widget _buildDesktopSplitLayout(
    BuildContext context, {
    required ShopSettings? settings,
    required String labelMode,
    required bool isSystemAdmin,
    required bool canManageOrgSettings,
  }) {
    final activeId = _effectiveSection(isSystemAdmin, canManageOrgSettings);
    final groups = _buildDesktopGroups(
      settings: settings,
      labelMode: labelMode,
      isSystemAdmin: isSystemAdmin,
      canManageOrgSettings: canManageOrgSettings,
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: 256,
          decoration: const BoxDecoration(
            color: InfernalColors.surface,
            border: Border(
              right: BorderSide(color: InfernalColors.border, width: 1),
            ),
          ),
          child: ListView(
            padding: const EdgeInsets.symmetric(
              vertical: InfernalSpacing.md,
              horizontal: InfernalSpacing.sm,
            ),
            children: [
              for (final group in groups) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    InfernalSpacing.sm,
                    InfernalSpacing.md,
                    InfernalSpacing.sm,
                    InfernalSpacing.xs,
                  ),
                  child: Text(
                    group.label,
                    style: TextStyle(
                      color: group.accent == InfernalColors.voidColor
                          ? InfernalColors.textMuted
                          : group.accent,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.5,
                    ),
                  ),
                ),
                for (final entry in group.entries)
                  _DesktopSidebarItem(
                    entry: entry,
                    selected: entry.id == activeId,
                    onTap: () {
                      final route = entry.route;
                      if (route != null) {
                        context.go(route);
                      } else {
                        setState(() => _selectedSection = entry.id);
                      }
                    },
                  ),
              ],
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(InfernalSpacing.xl),
            child: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 780),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!canManageOrgSettings) ...[
                      const _ReadOnlyNotice(),
                      const SizedBox(height: InfernalSpacing.lg),
                    ],
                    _buildDesktopPaneHeading(activeId),
                    const SizedBox(height: InfernalSpacing.md),
                    _buildDesktopPaneBody(
                      activeId,
                      settings: settings,
                      labelMode: labelMode,
                      canManageOrgSettings: canManageOrgSettings,
                    ),
                    const SizedBox(height: InfernalSpacing.xxl),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDesktopPaneHeading(String activeId) {
    final (title, subtitle) = switch (activeId) {
      'storefront' => (
          'Public Storefront',
          'Publish a read-only public page for your shop, sub-shop, or booth.',
        ),
      'terminology' => (
          'Studio Terminology',
          'Choose preset labels or customize navigation terms for your team.',
        ),
      'pricing' => (
          'Pricing',
          'Configure hourly tattoo rates and shop minimums.',
        ),
      'deposits' => (
          'Deposits',
          'Set default percentage or flat-dollar booking deposits.',
        ),
      'integrations' => (
          'Integrations',
          'Connect Google Workspace, SMTP email, and external storage.',
        ),
      'spots' => (
          'Linked Spots',
          'View sub-shops and independent contractors tied to your studio.',
        ),
      'reset' => (
          'Reset to Defaults',
          'Factory reset local studio configuration settings.',
        ),
      _ => (
          'Shop Profile',
          'Update your studio identity displayed across bookings and messages.',
        ),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: InfernalColors.textPrimary,
            fontSize: 22,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: const TextStyle(
            color: InfernalColors.textSecondary,
            fontSize: 13,
          ),
        ),
        const SizedBox(height: InfernalSpacing.md),
        const Divider(height: 1, color: InfernalColors.border),
      ],
    );
  }

  Widget _buildDesktopPaneBody(
    String activeId, {
    required ShopSettings? settings,
    required String labelMode,
    required bool canManageOrgSettings,
  }) {
    return switch (activeId) {
      'storefront' => const PublicSpotEditorSection(),
      'terminology' => StudioTerminologyPanel(
          labelMode: labelMode,
          canEdit: canManageOrgSettings,
        ),
      'pricing' => PricingPanel(
          settings: settings,
          canEdit: canManageOrgSettings,
        ),
      'deposits' => DepositsPanel(
          settings: settings,
          canEdit: canManageOrgSettings,
        ),
      'integrations' => const IntegrationsPage(embedded: true),
      'spots' => const LinkedSpotsSection(),
      'reset' => ResetDefaultsPanel(canEdit: canManageOrgSettings),
      _ => ShopProfilePanel(
          settings: settings,
          canEdit: canManageOrgSettings,
        ),
    };
  }

  Widget _buildMobileSettingsList(
    BuildContext context, {
    required ShopSettings? settings,
    required String labelMode,
    required bool isSystemAdmin,
    required bool canManageOrgSettings,
  }) {
    return ListView(
      padding: const EdgeInsets.all(InfernalSpacing.lg),
      children: [
        const NeonDivider(blurRadius: 10, thickness: 0.5),
        const SizedBox(height: InfernalSpacing.md),
        if (!canManageOrgSettings) ...[
          const _ReadOnlyNotice(),
          const SizedBox(height: InfernalSpacing.lg),
        ],
        _SettingsSection(
          title: 'Studio & Branding',
          icon: Icons.storefront,
          color: InfernalColors.blood,
          items: [
            _SettingsItem(
              title: 'Shop Profile',
              subtitle: settings?.shopName ?? 'Name, logo, accent color',
              icon: Icons.business,
              readOnly: !canManageOrgSettings,
              onTap: () => _showShopProfileDialog(
                context,
                settings,
                canManageOrgSettings,
              ),
            ),
            if (!isSystemAdmin && canManageOrgSettings)
              _SettingsItem(
                title: 'Public Storefront',
                subtitle: 'URL slug, bio, hours & booking link',
                icon: Icons.public,
                onTap: () => context.go(AppRoutes.settingsStorefront),
              ),
            _SettingsItem(
              title: 'Studio Terminology',
              subtitle: _getSubtitleForMode(labelMode),
              icon: Icons.auto_awesome,
              trailing: DropdownButton<String>(
                value: labelMode,
                dropdownColor: InfernalColors.surface,
                underline: const SizedBox(),
                items: const [
                  DropdownMenuItem(
                    value: kLabelModeStandard,
                    child: Text(
                      'Standard',
                      style: TextStyle(color: InfernalColors.textPrimary),
                    ),
                  ),
                  DropdownMenuItem(
                    value: kLabelModeStudio,
                    child: Text(
                      'Studio',
                      style: TextStyle(color: InfernalColors.textPrimary),
                    ),
                  ),
                  DropdownMenuItem(
                    value: kLabelModeInfernal,
                    child: Text(
                      'Infernal',
                      style: TextStyle(color: InfernalColors.textPrimary),
                    ),
                  ),
                  DropdownMenuItem(
                    value: kLabelModeCustom,
                    child: Text(
                      'Custom (Override)',
                      style: TextStyle(color: InfernalColors.gold),
                    ),
                  ),
                ],
                onChanged: (val) {
                  if (val != null) {
                    ref.read(labelModeProvider.notifier).setMode(val);
                  }
                },
              ),
              onTap: () {},
            ),
            if (labelMode == kLabelModeCustom)
              _SettingsItem(
                title: canManageOrgSettings
                    ? 'Edit Custom Labels'
                    : 'View Custom Labels',
                subtitle: canManageOrgSettings
                    ? 'Customize shop terminology'
                    : 'Read-only. Only shop admins can change labels.',
                icon: Icons.edit_note,
                readOnly: !canManageOrgSettings,
                onTap: () => _showCustomLabelsDialog(
                  context,
                  canManageOrgSettings,
                ),
              ),
          ],
        ),
        const SizedBox(height: InfernalSpacing.lg),
        _SettingsSection(
          title: 'Booking & Payments',
          icon: Icons.payments_outlined,
          color: InfernalColors.gold,
          items: [
            _SettingsItem(
              title: 'Pricing',
              subtitle: 'Hourly rates, minimums',
              icon: Icons.attach_money,
              readOnly: !canManageOrgSettings,
              onTap: () => _showPricingDialog(
                context,
                settings,
                canManageOrgSettings,
              ),
            ),
            _SettingsItem(
              title: 'Deposits',
              subtitle: formatDepositSubtitle(settings),
              icon: Icons.payments,
              readOnly: !canManageOrgSettings,
              onTap: () => _showDepositDialog(
                context,
                settings,
                canManageOrgSettings,
              ),
            ),
          ],
        ),
        const SizedBox(height: InfernalSpacing.lg),
        _SettingsSection(
          title: 'Connections',
          icon: Icons.hub_outlined,
          color: InfernalColors.arcane,
          items: [
            _SettingsItem(
              title: isSystemAdmin ? 'Email Settings' : 'Integrations',
              subtitle: isSystemAdmin
                  ? 'Platform SMTP sender settings'
                  : 'Google Workspace, SMTP & Portfolio storage',
              icon: Icons.email_outlined,
              onTap: () => context.go(
                isSystemAdmin
                    ? AppRoutes.platformEmail
                    : AppRoutes.settingsIntegrations,
              ),
            ),
          ],
        ),
        const SizedBox(height: InfernalSpacing.lg),
        _SettingsSection(
          title: 'Team & Spots',
          icon: Icons.group_outlined,
          color: InfernalColors.ember,
          items: [
            _SettingsItem(
              title: 'User Management',
              subtitle: 'Artists and admins',
              icon: Icons.group,
              onTap: () => context.go(AppRoutes.adminUsers),
            ),
            if (!isSystemAdmin && canManageOrgSettings)
              _SettingsItem(
                title: 'Linked Spots',
                subtitle: 'Sub-shops & independent contractors',
                icon: Icons.workspaces_outline,
                onTap: () => context.go(AppRoutes.settingsSpots),
              ),
            _SettingsItem(
              title: 'System Status',
              subtitle: 'Audit logs & machine health',
              icon: Icons.analytics,
              onTap: () => context.go(AppRoutes.systemStatus),
            ),
          ],
        ),
        if (isSystemAdmin) ...[
          const SizedBox(height: InfernalSpacing.lg),
          _SettingsSection(
            title: 'Platform Admin',
            icon: Icons.admin_panel_settings,
            color: InfernalColors.arcane,
            items: [
              _SettingsItem(
                title: 'Shops',
                subtitle: 'View and edit existing shops',
                icon: Icons.storefront,
                onTap: () => context.go(AppRoutes.adminShops),
              ),
              _SettingsItem(
                title: 'Shop Requests',
                subtitle: 'Review & approve new tenant requests',
                icon: Icons.reviews,
                onTap: () => context.go(AppRoutes.adminRequests),
              ),
              _SettingsItem(
                title: 'Platform Admins',
                subtitle: 'App-wide admin team',
                icon: Icons.shield_outlined,
                onTap: () => context.go(AppRoutes.platformAdmins),
              ),
              _SettingsItem(
                title: 'Storage',
                subtitle: 'Media storage quotas, usage and reconciliation',
                icon: Icons.cloud_queue_outlined,
                onTap: () => context.go(AppRoutes.adminStorage),
              ),
              _SettingsItem(
                title: 'Crash Reports',
                subtitle: 'Errors and crashes from the app',
                icon: Icons.bug_report_outlined,
                onTap: () => context.go(AppRoutes.crashReports),
              ),
            ],
          ),
        ],
        const SizedBox(height: InfernalSpacing.lg),
        _SettingsSection(
          title: 'Advanced',
          icon: Icons.tune,
          color: InfernalColors.voidColor,
          items: [
            _SettingsItem(
              title: 'Reset to Defaults',
              subtitle: canManageOrgSettings
                  ? 'Revert all shop settings to factory defaults'
                  : 'Only shop admins can reset shop settings.',
              icon: Icons.restore,
              iconColor: canManageOrgSettings ? InfernalColors.error : null,
              titleColor: canManageOrgSettings ? InfernalColors.error : null,
              readOnly: !canManageOrgSettings,
              onTap: canManageOrgSettings
                  ? () => _showResetConfirmation(context)
                  : null,
            ),
          ],
        ),
        const SizedBox(height: 100),
      ],
    );
  }

  String _getSubtitleForMode(String mode) {
    switch (mode) {
      case kLabelModeStudio:
        return 'Studio terminology active (Studio, Sessions, Canvases)';
      case kLabelModeInfernal:
        return 'Infernal terminology active (Altar, Dark Rites, Bound Souls)';
      case kLabelModeCustom:
        return 'Custom terminology active (Configured by your shop)';
      default:
        return 'Standard terminology active (Home, Calendar, Contacts)';
    }
  }

  void _showCustomLabelsDialog(BuildContext context, bool canEdit) {
    showDialog(
      context: context,
      builder: (ctx) => _CustomLabelsDialog(readOnly: !canEdit),
    );
  }

  void _showShopProfileDialog(
    BuildContext context,
    ShopSettings? settings,
    bool canEdit,
  ) {
    final nameCtrl = TextEditingController(text: settings?.shopName);
    final replyToCtrl = TextEditingController(text: settings?.replyToEmail);
    String currentTz = settings?.timezone ?? kDefaultShopTimezone;
    if (currentTz.trim().isEmpty) currentTz = kDefaultShopTimezone;
    final hasKnownTz = kCommonShopTimezones.any((e) => e.$1 == currentTz);
    final tzItems = <DropdownMenuItem<String>>[
      if (!hasKnownTz)
        DropdownMenuItem<String>(
          value: currentTz,
          child: Text(
            currentTz,
            style: const TextStyle(color: InfernalColors.textPrimary),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      for (final entry in kCommonShopTimezones)
        DropdownMenuItem<String>(
          value: entry.$1,
          child: Text(
            '${entry.$2} — ${entry.$1}',
            style: const TextStyle(color: InfernalColors.textPrimary),
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ];
    final emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: InfernalColors.surface,
          title: Text(
            canEdit ? 'SHOP PROFILE' : 'SHOP PROFILE (READ-ONLY)',
            style: const TextStyle(letterSpacing: 2, fontWeight: FontWeight.bold),
          ),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: nameCtrl,
                    readOnly: !canEdit,
                    decoration: const InputDecoration(labelText: 'Shop Name'),
                    style: const TextStyle(color: InfernalColors.textPrimary),
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  DropdownButtonFormField<String>(
                    initialValue: currentTz,
                    isExpanded: true,
                    dropdownColor: InfernalColors.surface,
                    decoration: const InputDecoration(
                      labelText: 'Studio Timezone',
                    ),
                    items: tzItems,
                    onChanged: canEdit
                        ? (val) {
                            if (val != null) {
                              setDialogState(() => currentTz = val);
                            }
                          }
                        : null,
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  TextFormField(
                    controller: replyToCtrl,
                    readOnly: !canEdit,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Reply-To Email (optional)',
                      hintText: 'booking@yourstudio.com',
                    ),
                    style: const TextStyle(color: InfernalColors.textPrimary),
                    validator: (val) {
                      final cleaned = (val ?? '').trim();
                      if (cleaned.isEmpty) return null;
                      if (!emailPattern.hasMatch(cleaned)) {
                        return 'Enter a valid email or leave blank.';
                      }
                      return null;
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(canEdit ? 'CANCEL' : 'CLOSE'),
            ),
            if (canEdit)
              ElevatedButton(
                onPressed: () {
                  if (!(formKey.currentState?.validate() ?? false)) return;
                  ref.read(localSettingsServiceProvider).updateShopProfile(
                        shopName: nameCtrl.text.trim(),
                        timezone: currentTz,
                        replyToEmail: replyToCtrl.text.trim(),
                      );
                  Navigator.pop(ctx);
                },
                child: const Text('SAVE'),
              ),
          ],
        ),
      ),
    ).whenComplete(() {
      nameCtrl.dispose();
      replyToCtrl.dispose();
    });
  }

  void _showPricingDialog(
    BuildContext context,
    ShopSettings? settings,
    bool canEdit,
  ) {
    final tattooCtrl = TextEditingController(
      text: settings?.tattooPerHour.toString(),
    );
    final minCtrl = TextEditingController(
      text: settings?.shopMinimumRate.toString(),
    );
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: Text(
          canEdit ? 'PRICING CONFIG' : 'PRICING CONFIG (READ-ONLY)',
          style: const TextStyle(letterSpacing: 2, fontWeight: FontWeight.bold),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: tattooCtrl,
              readOnly: !canEdit,
              decoration: const InputDecoration(
                labelText: 'Tattoo Hourly Rate',
              ),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: InfernalSpacing.md),
            TextField(
              controller: minCtrl,
              readOnly: !canEdit,
              decoration: const InputDecoration(labelText: 'Shop Minimum'),
              keyboardType: TextInputType.number,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(canEdit ? 'CANCEL' : 'CLOSE'),
          ),
          if (canEdit)
            ElevatedButton(
              onPressed: () {
                ref.read(localSettingsServiceProvider).updatePricing(
                      tattooPerHour: double.tryParse(tattooCtrl.text),
                      shopMinimumRate: double.tryParse(minCtrl.text),
                    );
                Navigator.pop(ctx);
              },
              child: const Text('SAVE'),
            ),
        ],
      ),
    ).whenComplete(() {
      tattooCtrl.dispose();
      minCtrl.dispose();
    });
  }

  void _showDepositDialog(
    BuildContext context,
    ShopSettings? settings,
    bool canEdit,
  ) {
    final amountCtrl = TextEditingController(
      text: settings?.depositAmount.toString(),
    );
    String currentType = settings?.depositType ?? 'percentage';
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: InfernalColors.surface,
          title: Text(
            canEdit ? 'DEPOSIT CONFIG' : 'DEPOSIT CONFIG (READ-ONLY)',
            style: const TextStyle(letterSpacing: 2, fontWeight: FontWeight.bold),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: currentType,
                dropdownColor: InfernalColors.surface,
                decoration: const InputDecoration(labelText: 'Deposit Type'),
                items: const [
                  DropdownMenuItem(
                    value: 'percentage',
                    child: Text(
                      'Percentage (%)',
                      style: TextStyle(color: InfernalColors.textPrimary),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'fixed',
                    child: Text(
                      'Fixed Amount (\$)',
                      style: TextStyle(color: InfernalColors.textPrimary),
                    ),
                  ),
                ],
                onChanged: canEdit
                    ? (val) {
                        if (val != null) {
                          setDialogState(() => currentType = val);
                        }
                      }
                    : null,
              ),
              const SizedBox(height: InfernalSpacing.md),
              TextField(
                controller: amountCtrl,
                readOnly: !canEdit,
                decoration: const InputDecoration(labelText: 'Amount'),
                keyboardType: TextInputType.number,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(canEdit ? 'CANCEL' : 'CLOSE'),
            ),
            if (canEdit)
              ElevatedButton(
                onPressed: () {
                  ref.read(localSettingsServiceProvider).updateDepositConfig(
                        depositType: currentType,
                        depositAmount: double.tryParse(amountCtrl.text),
                      );
                  Navigator.pop(ctx);
                },
                child: const Text('SAVE'),
              ),
          ],
        ),
      ),
    ).whenComplete(amountCtrl.dispose);
  }

  void _showResetConfirmation(BuildContext context) {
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
}

class _DesktopSidebarItem extends StatelessWidget {
  const _DesktopSidebarItem({
    required this.entry,
    required this.selected,
    required this.onTap,
  });

  final _SettingsNavEntry entry;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = entry.isDestructive
        ? InfernalColors.error
        : (selected
            ? InfernalColors.textPrimary
            : InfernalColors.textSecondary);
    final bg = selected
        ? InfernalColors.blood.withValues(alpha: 0.14)
        : Colors.transparent;

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(InfernalRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(InfernalRadius.md),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: InfernalSpacing.sm,
              vertical: 10,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(InfernalRadius.md),
              border: selected
                  ? const Border(
                      left: BorderSide(color: InfernalColors.blood, width: 3),
                    )
                  : null,
            ),
            child: Row(
              children: [
                Icon(entry.icon, color: fg, size: 18),
                const SizedBox(width: InfernalSpacing.sm),
                Expanded(
                  child: Text(
                    entry.title,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: fg,
                      fontSize: 13,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
                if (entry.route != null)
                  const Icon(
                    Icons.open_in_new,
                    size: 14,
                    color: InfernalColors.textMuted,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({
    required this.title,
    required this.icon,
    required this.items,
    required this.color,
  });

  final String title;
  final IconData icon;
  final List<_SettingsItem> items;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return NeonPlate(
      color: color,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(InfernalSpacing.md),
            child: Row(
              children: [
                Icon(icon, color: color, size: InfernalIconSize.sm),
                const SizedBox(width: InfernalSpacing.sm),
                Text(
                  title.toUpperCase(),
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: InfernalColors.divider),
          ...items,
        ],
      ),
    );
  }
}

class _ReadOnlyNotice extends StatelessWidget {
  const _ReadOnlyNotice();

  @override
  Widget build(BuildContext context) {
    return const NeonPlate(
      color: InfernalColors.arcane,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.lock_outline, color: InfernalColors.arcane, size: 20),
          SizedBox(width: InfernalSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'READ-ONLY ACCESS',
                  style: TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5,
                  ),
                ),
                SizedBox(height: InfernalSpacing.xs),
                Text(
                  'Only shop admins can change the organization and shop '
                  'settings. You can view these settings, but changes are '
                  'disabled for your account.',
                  style: TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsItem extends StatelessWidget {
  const _SettingsItem({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.trailing,
    this.readOnly = false,
    this.iconColor,
    this.titleColor,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool readOnly;
  final Color? iconColor;
  final Color? titleColor;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(
        icon,
        color: iconColor ?? InfernalColors.textSecondary,
        size: 20,
      ),
      title: Text(
        title,
        style: TextStyle(
          color: titleColor ?? InfernalColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(color: InfernalColors.textMuted, fontSize: 13),
      ),
      trailing:
          trailing ??
          Icon(
            readOnly ? Icons.lock_outline : Icons.chevron_right,
            color: InfernalColors.textMuted,
            size: 20,
            semanticLabel: readOnly ? 'Read-only' : null,
          ),
      onTap: onTap,
    );
  }
}

class _CustomLabelsDialog extends ConsumerWidget {
  const _CustomLabelsDialog({required this.readOnly});

  final bool readOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customLabelsAsync = ref.watch(orgLabelsProvider);
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: Text(
        readOnly ? 'CUSTOM LABELS (READ-ONLY)' : 'CUSTOM LABELS',
        style: const TextStyle(letterSpacing: 2, fontWeight: FontWeight.bold),
      ),
      content: customLabelsAsync.when(
        data: (custom) => StudioTerminologyPanel(
          labelMode: kLabelModeCustom,
          canEdit: !readOnly,
        ),
        loading: () => const SizedBox(
          height: 80,
          child: Center(child: CircularProgressIndicator()),
        ),
        error: (e, _) => Text('Error loading labels: $e'),
      ),
    );
  }
}
