import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import '../../../shared/data/org_provider.dart';
import '../../../shared/data/org_labels_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../features/auth/domain/auth_service.dart';
import '../../../features/auth/domain/auth_state.dart';
import '../../../shared/domain/enums.dart';

import '../../../app/router.dart';
import '../../../app/theme/tokens.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/presentation/widgets/neon_divider.dart';
import '../data/settings_provider.dart';
import '../../../shared/data/infernal_labels_provider.dart';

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

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(shopSettingsProvider);
    final labelMode = ref.watch(labelModeProvider);
    final authState = ref.watch(authServiceProvider).value;
    final user = authState?.maybeWhen(
      authenticated: (user) => user,
      orElse: () => null,
    );
    final isSystemAdmin = user?.role == UserRole.su;
    // Platform admins with no shop (org_id is null) cannot pass the org-scoped
    // settings RLS policies, so their shop settings stay read-only.
    final canManageOrgSettings = user != null &&
        user.orgId.isNotEmpty &&
        (user.role == UserRole.admin || user.role == UserRole.su);

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(
          UiLabels.get('settings_title', labelMode),
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            color: InfernalColors.blood,
            letterSpacing: 4,
          ),
        ),
        centerTitle: true,
        backgroundColor: InfernalColors.surface,
        elevation: 0,
        leading: MediaQuery.sizeOf(context).width < 800
            ? IconButton(
                icon: const Icon(Icons.menu),
                onPressed: () => Scaffold.of(context).openDrawer(),
              )
            : null,
      ),
      body: _buildSettingsList(
        context,
        ref,
        settings,
        labelMode,
        isSystemAdmin,
        canManageOrgSettings,
      ),
    );
  }

  Widget _buildSettingsList(
    BuildContext context,
    WidgetRef ref,
    ShopSettings? settings,
    String labelMode,
    bool isSystemAdmin,
    bool canManageOrgSettings,
  ) {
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
                ref,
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
                    : 'Read-only. Only shop admins can change organization labels.',
                icon: Icons.edit_note,
                readOnly: !canManageOrgSettings,
                onTap: () => _showCustomLabelsDialog(
                  context,
                  ref,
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
                ref,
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
                ref,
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
                  ? () => _showResetConfirmation(context, ref)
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

  void _showCustomLabelsDialog(
    BuildContext context,
    WidgetRef ref,
    bool canEdit,
  ) {
    final customLabelsAsync = ref.watch(orgLabelsProvider);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: Text(
          canEdit ? 'CUSTOM LABELS' : 'CUSTOM LABELS (READ-ONLY)',
          style: const TextStyle(letterSpacing: 2, fontWeight: FontWeight.bold),
        ),
        content: customLabelsAsync.when(
          data: (custom) => _CustomLabelsEditor(
            initialData: custom,
            ref: ref,
            readOnly: !canEdit,
          ),
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Text('Error loading labels: $e'),
        ),
      ),
    );
  }

  void _showShopProfileDialog(
    BuildContext context,
    WidgetRef ref,
    ShopSettings? settings,
    bool canEdit,
  ) {
    final nameCtrl = TextEditingController(text: settings?.shopName);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: Text(
          canEdit ? 'SHOP PROFILE' : 'SHOP PROFILE (READ-ONLY)',
          style: const TextStyle(letterSpacing: 2, fontWeight: FontWeight.bold),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              readOnly: !canEdit,
              decoration: const InputDecoration(labelText: 'Shop Name'),
              style: const TextStyle(color: InfernalColors.textPrimary),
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
                ref
                    .read(localSettingsServiceProvider)
                    .updateShopProfile(shopName: nameCtrl.text);
                Navigator.pop(ctx);
              },
              child: const Text('SAVE'),
            ),
        ],
      ),
    );
  }

  void _showPricingDialog(
    BuildContext context,
    WidgetRef ref,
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
          canEdit ? 'PRICING SETTINGS' : 'PRICING SETTINGS (READ-ONLY)',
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
                ref
                    .read(localSettingsServiceProvider)
                    .updatePricing(
                      tattooPerHour: double.tryParse(tattooCtrl.text),
                      shopMinimumRate: double.tryParse(minCtrl.text),
                    );
                Navigator.pop(ctx);
              },
              child: const Text('SAVE'),
            ),
        ],
      ),
    );
  }

  void _showDepositDialog(
    BuildContext context,
    WidgetRef ref,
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
        builder: (ctx, setState) => AlertDialog(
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
                    ? (val) => setState(() => currentType = val!)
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
                  ref
                      .read(localSettingsServiceProvider)
                      .updateDepositConfig(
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
    );
  }

  void _showResetConfirmation(BuildContext context, WidgetRef ref) {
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
          'This will revert all shop configuration to factory defaults. This action cannot be undone.',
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
                  'Only shop admins can change the organization and shop settings. You can view these settings, but changes are disabled for your account.',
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

class _CustomLabelsEditor extends StatefulWidget {
  final Map<String, String> initialData;
  final WidgetRef ref;
  final bool readOnly;
  const _CustomLabelsEditor({
    required this.initialData,
    required this.ref,
    this.readOnly = false,
  });

  @override
  State<_CustomLabelsEditor> createState() => _CustomLabelsEditorState();
}

class _CustomLabelsEditorState extends State<_CustomLabelsEditor> {
  late final TextEditingController _contactsCtrl;
  late final TextEditingController _calendarCtrl;
  late final TextEditingController _quotesCtrl;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _contactsCtrl = TextEditingController(text: widget.initialData['contacts'] ?? '');
    _calendarCtrl = TextEditingController(text: widget.initialData['calendar'] ?? '');
    _quotesCtrl = TextEditingController(text: widget.initialData['quotes'] ?? '');
  }

  @override
  void dispose() {
    _contactsCtrl.dispose();
    _calendarCtrl.dispose();
    _quotesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (widget.readOnly) return;
    setState(() => _isSaving = true);
    try {
      final orgId = widget.ref.read(orgIdProvider);
      final client = sb.Supabase.instance.client;

      final labels = {
        if (_contactsCtrl.text.isNotEmpty) 'contacts': _contactsCtrl.text,
        if (_calendarCtrl.text.isNotEmpty) 'calendar': _calendarCtrl.text,
        if (_quotesCtrl.text.isNotEmpty) 'quotes': _quotesCtrl.text,
      };

      await client.from('organizations').update({
        'labels': labels.isEmpty ? null : labels,
      }).eq('id', orgId);
      
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _reset() async {
    if (widget.readOnly) return;
    setState(() => _isSaving = true);
    try {
      final orgId = widget.ref.read(orgIdProvider);
      final client = sb.Supabase.instance.client;
      await client.from('organizations').update({
        'labels': null,
      }).eq('id', orgId);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _contactsCtrl,
            readOnly: widget.readOnly,
            style: const TextStyle(color: InfernalColors.textPrimary),
            decoration: const InputDecoration(labelText: 'Contacts / Clients', hintText: 'Collectors'),
          ),
          const SizedBox(height: InfernalSpacing.md),
          TextField(
            controller: _calendarCtrl,
            readOnly: widget.readOnly,
            style: const TextStyle(color: InfernalColors.textPrimary),
            decoration: const InputDecoration(labelText: 'Calendar / Appointments', hintText: 'Bookings'),
          ),
          const SizedBox(height: InfernalSpacing.md),
          TextField(
            controller: _quotesCtrl,
            readOnly: widget.readOnly,
            style: const TextStyle(color: InfernalColors.textPrimary),
            decoration: const InputDecoration(labelText: 'Quotes / Estimates', hintText: 'Estimates'),
          ),
          const SizedBox(height: InfernalSpacing.lg),
          if (widget.readOnly)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('CLOSE'),
              ),
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: _isSaving ? null : _reset,
                  child: const Text('RESET', style: TextStyle(color: InfernalColors.error)),
                ),
                Row(
                  children: [
                    TextButton(
                      onPressed: _isSaving ? null : () => Navigator.pop(context),
                      child: const Text('CANCEL'),
                    ),
                    ElevatedButton(
                      onPressed: _isSaving ? null : _save,
                      child: _isSaving 
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('SAVE'),
                    ),
                  ],
                ),
              ],
            ),
        ],
      ),
    );
  }
}
