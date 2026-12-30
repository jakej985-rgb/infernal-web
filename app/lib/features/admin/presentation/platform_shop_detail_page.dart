import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/enums.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/byte_size_format.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../../spots/domain/spot_models.dart';
import '../data/platform_admin_providers.dart';
import '../data/storage_admin_providers.dart';
import 'platform_shop_user_actions.dart';
import 'widgets/shop_storage_usage_section.dart';

/// Detail page for one shop, shown to platform admins (role su). It lists the
/// shop info and the shop users, and warns when the shop has no active shop
/// admin. Platform admins can change user roles, deactivate or reactivate
/// users, and run sign-in help actions (password reset, sign out everywhere,
/// unlock sign-in). Shop settings stay read-only here; shop admins edit them
/// in the shop-level screens.
class PlatformShopDetailPage extends ConsumerStatefulWidget {
  const PlatformShopDetailPage({super.key, required this.shop});

  final PlatformShop shop;

  @override
  ConsumerState<PlatformShopDetailPage> createState() =>
      _PlatformShopDetailPageState();
}

class _PlatformShopDetailPageState
    extends ConsumerState<PlatformShopDetailPage> {
  late PlatformShop _shop;
  String? _busyUserId;
  bool _lifecycleBusy = false;

  @override
  void initState() {
    super.initState();
    _shop = widget.shop;
  }

  Future<void> _refresh() async {
    final shopId = _shop.id;
    ref.invalidate(platformShopsProvider);
    ref.invalidate(platformShopSettingsProvider(shopId));
    ref.invalidate(platformShopUsersProvider(shopId));
    ref.invalidate(platformShopDbStatsProvider(shopId));
    ref.invalidate(platformShopStorageProvider(shopId));
    ref.invalidate(platformShopLifecycleEventsProvider(shopId));
    ref.invalidate(storageAdminSnapshotProvider);
    try {
      await Future.wait([
        ref.read(platformShopSettingsProvider(shopId).future),
        ref.read(platformShopUsersProvider(shopId).future),
        ref.read(platformShopDbStatsProvider(shopId).future),
        ref.read(platformShopStorageProvider(shopId).future),
      ]);
    } catch (_) {
      // The providers keep their error state and the page shows it with RETRY.
    }
  }

  Future<void> _runLifecycleAction(String action) async {
    String? reason;
    if (action == 'suspend') {
      final result = await showDialog<String?>(
        context: context,
        builder: (_) => const _SuspendShopDialog(),
      );
      if (result == null) return;
      if (!mounted) return;
      reason = result;
    } else if (action == 'schedule-delete') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => _ScheduleDeleteShopDialog(shopId: _shop.id),
      );
      if (confirmed != true) return;
      if (!mounted) return;
    } else {
      final label = switch (action) {
        'reactivate' => 'REACTIVATE SHOP?',
        'cancel-delete' => 'CANCEL SCHEDULED DELETION?',
        'restore' => 'RESTORE & REACTIVATE SHOP?',
        'detach' => 'DETACH FROM PARENT SHOP?',
        _ => 'CONFIRM ACTION',
      };
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: InfernalColors.surface,
          title: Text(label),
          content: Text(
            action == 'cancel-delete'
                ? 'Cancels the 30-day deletion countdown. The shop will remain suspended.'
                : action == 'detach'
                    ? 'Promotes "${_shop.name.isEmpty ? _shop.id : _shop.name}" to a standalone shop with no parent link. Its data stays completely isolated.'
                    : 'Restores full access for active members of "${_shop.name.isEmpty ? _shop.id : _shop.name}".',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('CONFIRM'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      if (!mounted) return;
    }

    setState(() => _lifecycleBusy = true);
    try {
      final res = await ref
          .read(platformShopActionsProvider)
          .manageShopLifecycle(
            shopId: _shop.id,
            action: action,
            reason: reason,
          );
      if (!mounted) return;
      final nextStatus = res['org_status'] as String? ?? _shop.status;
      final nextSuspendedAt = res['suspended_at'] is String
          ? DateTime.tryParse(res['suspended_at'] as String)?.toLocal()
          : null;
      final nextDeleteAt = res['scheduled_delete_at'] is String
          ? DateTime.tryParse(res['scheduled_delete_at'] as String)?.toLocal()
          : null;
      final nextOrgType = res['org_type'] as String? ?? _shop.orgType;
      final hasParentKey = res.containsKey('parent_org_id');
      final nextParentOrgId = res['parent_org_id'] as String?;
      setState(() {
        _shop = _shop.copyWith(
          status: nextStatus,
          orgType: nextOrgType,
          parentOrgId: nextParentOrgId,
          clearParentOrgId: hasParentKey && nextParentOrgId == null,
          suspendedAt: nextSuspendedAt,
          clearSuspendedAt: nextSuspendedAt == null,
          suspendReason: res['suspend_reason'] as String?,
          clearSuspendReason: res['suspend_reason'] == null,
          scheduledDeleteAt: nextDeleteAt,
          clearScheduledDeleteAt: nextDeleteAt == null,
        );
      });
      await _refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            action == 'detach'
                ? 'Spot detached into standalone shop.'
                : 'Shop status updated to ${nextStatus.toUpperCase()}.',
          ),
          backgroundColor: InfernalColors.success,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not update shop status: $error'),
          backgroundColor: InfernalColors.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _lifecycleBusy = false);
    }
  }

  Future<void> _editSpotCaps() async {
    final result = await showDialog<({int maxSubShops, int maxContractors})>(
      context: context,
      builder: (_) => _EditSpotCapsDialog(
        initialSubShops: _shop.maxSubShops,
        initialContractors: _shop.maxContractors,
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _lifecycleBusy = true);
    try {
      final res = await ref.read(platformShopActionsProvider).updateSpotCaps(
        parentOrgId: _shop.id,
        maxSubShops: result.maxSubShops,
        maxContractors: result.maxContractors,
      );
      if (!mounted) return;
      setState(() {
        _shop = _shop.copyWith(
          maxSubShops: res.maxSubShops,
          maxContractors: res.maxContractors,
        );
      });
      await _refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text('Child spot caps updated.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text('Could not update caps: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _lifecycleBusy = false);
    }
  }

  Future<void> _createChildSpot() async {
    final result = await showDialog<
      ({String spotId, String name, String orgType, String slug})
    >(
      context: context,
      builder: (_) => const _CreateChildSpotDialog(),
    );
    if (result == null || !mounted) return;
    setState(() => _lifecycleBusy = true);
    try {
      await ref.read(platformShopActionsProvider).createChildSpot(
        parentOrgId: _shop.id,
        spotId: result.spotId,
        name: result.name,
        orgType: result.orgType,
        slug: result.slug.isEmpty ? null : result.slug,
      );
      if (!mounted) return;
      await _refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text('Created ${result.orgType} "${result.name}".'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text(
            e.toString().replaceFirst(RegExp(r'^Exception:\s*'), ''),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _lifecycleBusy = false);
    }
  }

  Future<void> _runUserAction(
    PlatformShopUser user,
    ShopUserAction action,
  ) async {
    final spec = shopUserActionSpecs[action]!;
    final confirmed = await confirmShopUserAction(
      context: context,
      action: action,
      user: user,
    );
    if (!confirmed || !mounted) return;

    setState(() => _busyUserId = user.id);
    try {
      final actions = ref.read(platformShopActionsProvider);
      if (spec.authAction != null) {
        await actions.sendAuthHelp(
          userId: user.id,
          action: spec.authAction!,
        );
      } else {
        await actions.updateShopUser(
          userId: user.id,
          role: spec.roleFor!(user),
          isDeleted: spec.isDeletedFor!(user),
        );
      }
      await _refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(spec.successMessage),
          backgroundColor: InfernalColors.success,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      final detail = error is sb.PostgrestException
          ? error.message
          : error.toString().replaceFirst('Exception: ', '');
      final prefix = spec.authAction != null
          ? 'Could not complete sign-in help'
          : 'Could not update user';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$prefix: $detail'),
          backgroundColor: InfernalColors.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyUserId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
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

    final shopId = widget.shop.id;
    final settingsAsync = ref.watch(platformShopSettingsProvider(shopId));
    final usersAsync = ref.watch(platformShopUsersProvider(shopId));
    final dbStatsAsync = ref.watch(platformShopDbStatsProvider(shopId));

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: const Text('SHOP DETAILS'),
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _refresh,
          ),
        ],
      ),
      body: RefreshIndicator(
        color: InfernalColors.blood,
        backgroundColor: InfernalColors.surface,
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(InfernalSpacing.md),
          children: [
            _ShopHeader(shop: _shop),
            if (_shop.id.toUpperCase() != 'ADMIN') ...[
              const SizedBox(height: InfernalSpacing.md),
              _ShopLifecycleSection(
                shop: _shop,
                busy: _lifecycleBusy,
                eventsAsync: ref.watch(
                  platformShopLifecycleEventsProvider(shopId),
                ),
                onAction: _runLifecycleAction,
              ),
              const SizedBox(height: InfernalSpacing.md),
              _SpotHierarchySection(
                shop: _shop,
                busy: _lifecycleBusy,
                allShops:
                    ref.watch(platformShopsProvider).value ??
                    const <PlatformShop>[],
                onEditCaps: _editSpotCaps,
                onCreateChild: _createChildSpot,
                onDetach: () => _runLifecycleAction('detach'),
              ),
            ],
            const SizedBox(height: InfernalSpacing.md),
            ...usersAsync.when(
              data: (users) {
                final activeAdmins =
                    users.where((user) => user.isShopAdmin).length;
                return [
                  if (activeAdmins == 0) ...[
                    const _NoAdminWarning(),
                    const SizedBox(height: InfernalSpacing.md),
                  ],
                  _ShopInfoSection(settingsAsync: settingsAsync),
                  const SizedBox(height: InfernalSpacing.md),
                  _DbTrackerSection(statsAsync: dbStatsAsync),
                  const SizedBox(height: InfernalSpacing.md),
                  ShopStorageUsageSection(
                    shopId: shopId,
                    shopName: widget.shop.name.isEmpty
                        ? widget.shop.id
                        : widget.shop.name,
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  _UsersSection(
                    users: users,
                    activeAdmins: activeAdmins,
                    busyUserId: _busyUserId,
                    onAction: _runUserAction,
                  ),
                ];
              },
              loading: () => const [
                Padding(
                  padding: EdgeInsets.all(InfernalSpacing.xl),
                  child: Center(
                    child: CircularProgressIndicator(color: InfernalColors.blood),
                  ),
                ),
              ],
              error: (error, _) => [
                _LoadError(
                  message: 'Could not load shop users: $error',
                  onRetry: _refresh,
                ),
              ],
            ),
            const SizedBox(height: InfernalSpacing.xl),
          ],
        ),
      ),
    );
  }
}

class _ShopHeader extends StatelessWidget {
  const _ShopHeader({required this.shop});

  final PlatformShop shop;

  @override
  Widget build(BuildContext context) {
    final created = shop.createdAt;
    return NeonPlate(
      color: InfernalColors.blood,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.storefront_outlined,
            color: InfernalColors.blood,
            size: InfernalIconSize.md,
          ),
          const SizedBox(width: InfernalSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  shop.name.isEmpty ? shop.id : shop.name,
                  style: const TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
                const SizedBox(height: InfernalSpacing.xs),
                SelectableText(
                  'Shop ID: ${shop.id}',
                  style: const TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
                if (created != null)
                  Text(
                    'Created ${DateFormat('MMM d, yyyy').format(created)}',
                    style: const TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
          const _Pill(
            label: 'PLATFORM ADMIN',
            color: InfernalColors.gold,
          ),
        ],
      ),
    );
  }
}

class _ShopLifecycleSection extends StatelessWidget {
  const _ShopLifecycleSection({
    required this.shop,
    required this.busy,
    required this.eventsAsync,
    required this.onAction,
  });

  final PlatformShop shop;
  final bool busy;
  final AsyncValue<List<OrganizationLifecycleEvent>> eventsAsync;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final accent = shop.isPendingDelete
        ? InfernalColors.error
        : shop.isSuspended
            ? InfernalColors.warning
            : InfernalColors.gold;
    final events = eventsAsync.value ?? const <OrganizationLifecycleEvent>[];

    return NeonPlate(
      key: const ValueKey('shop-lifecycle-section'),
      color: accent,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(child: _SectionTitle('SHOP LIFECYCLE')),
              _Pill(
                label: shop.isPendingDelete
                    ? 'DELETING IN ${shop.daysUntilDelete ?? 0}d'
                    : shop.status.toUpperCase(),
                color: accent,
              ),
            ],
          ),
          if (shop.isPendingDelete && shop.scheduledDeleteAt != null) ...[
            const SizedBox(height: InfernalSpacing.xs),
            Text(
              'Scheduled permanent deletion: '
              '${DateFormat('MMM d, yyyy').format(shop.scheduledDeleteAt!)}. '
              'External portfolio files (Google Drive, OneDrive, BYO S3/R2) are never deleted.',
              style: const TextStyle(color: InfernalColors.error, fontSize: 12),
            ),
          ] else if (shop.isSuspended) ...[
            const SizedBox(height: InfernalSpacing.xs),
            Text(
              shop.suspendReason != null && shop.suspendReason!.isNotEmpty
                  ? 'Suspended: ${shop.suspendReason}'
                  : 'Shop is inactive until reactivated or scheduled for deletion.',
              style: const TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 12,
              ),
            ),
          ],
          const SizedBox(height: InfernalSpacing.sm),
          Wrap(
            spacing: InfernalSpacing.sm,
            runSpacing: InfernalSpacing.xs,
            children: [
              if (shop.isActive) ...[
                OutlinedButton.icon(
                  key: const ValueKey('shop-suspend-button'),
                  onPressed: busy ? null : () => onAction('suspend'),
                  icon: const Icon(Icons.pause_circle_outline, size: 16),
                  label: const Text('SUSPEND SHOP'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('shop-schedule-delete-button'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: InfernalColors.error,
                    side: const BorderSide(color: InfernalColors.error),
                  ),
                  onPressed: busy ? null : () => onAction('schedule-delete'),
                  icon: const Icon(Icons.delete_outline, size: 16),
                  label: const Text('SCHEDULE DELETE (30 DAYS)'),
                ),
              ] else if (shop.isSuspended) ...[
                ElevatedButton.icon(
                  key: const ValueKey('shop-reactivate-button'),
                  onPressed: busy ? null : () => onAction('reactivate'),
                  icon: const Icon(Icons.play_arrow, size: 16),
                  label: const Text('REACTIVATE SHOP'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('shop-schedule-delete-button'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: InfernalColors.error,
                    side: const BorderSide(color: InfernalColors.error),
                  ),
                  onPressed: busy ? null : () => onAction('schedule-delete'),
                  icon: const Icon(Icons.delete_outline, size: 16),
                  label: const Text('SCHEDULE DELETE (30 DAYS)'),
                ),
              ] else if (shop.isPendingDelete) ...[
                OutlinedButton.icon(
                  key: const ValueKey('shop-cancel-delete-button'),
                  onPressed: busy ? null : () => onAction('cancel-delete'),
                  icon: const Icon(Icons.cancel_outlined, size: 16),
                  label: const Text('CANCEL DELETE'),
                ),
                ElevatedButton.icon(
                  key: const ValueKey('shop-restore-button'),
                  onPressed: busy ? null : () => onAction('restore'),
                  icon: const Icon(Icons.restore, size: 16),
                  label: const Text('RESTORE & REACTIVATE'),
                ),
              ],
            ],
          ),
          if (events.isNotEmpty) ...[
            const SizedBox(height: InfernalSpacing.md),
            const Text(
              'RECENT LIFECYCLE EVENTS',
              style: TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 10,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 4),
            for (final ev in events.take(5))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  '${ev.action} (${ev.previousStatus} → ${ev.nextStatus})'
                  '${ev.reason != null && ev.reason!.isNotEmpty ? ' · ${ev.reason}' : ''}'
                  '${ev.createdAt != null ? ' · ${DateFormat('MMM d, HH:mm').format(ev.createdAt!)}' : ''}',
                  style: const TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 11,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _SuspendShopDialog extends StatefulWidget {
  const _SuspendShopDialog();

  @override
  State<_SuspendShopDialog> createState() => _SuspendShopDialogState();
}

class _SuspendShopDialogState extends State<_SuspendShopDialog> {
  final _reasonCtrl = TextEditingController();

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text('SUSPEND SHOP?'),
      content: TextField(
        key: const ValueKey('suspend-reason-input'),
        controller: _reasonCtrl,
        decoration: const InputDecoration(
          labelText: 'Reason (optional)',
          helperText: 'Data stays preserved until reactivated or deleted.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          key: const ValueKey('confirm-suspend-shop'),
          onPressed: () => Navigator.pop(context, _reasonCtrl.text.trim()),
          child: const Text('SUSPEND'),
        ),
      ],
    );
  }
}

class _ScheduleDeleteShopDialog extends StatefulWidget {
  const _ScheduleDeleteShopDialog({required this.shopId});

  final String shopId;

  @override
  State<_ScheduleDeleteShopDialog> createState() =>
      _ScheduleDeleteShopDialogState();
}

class _ScheduleDeleteShopDialogState extends State<_ScheduleDeleteShopDialog> {
  final _confirmCtrl = TextEditingController();

  @override
  void dispose() {
    _confirmCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final matches = _confirmCtrl.text.trim() == widget.shopId;
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text(
        'SCHEDULE DELETE (30 DAYS)?',
        style: TextStyle(color: InfernalColors.error),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'This immediately suspends the shop and schedules permanent deletion '
            'in 30 days. Type "${widget.shopId}" to confirm.',
            style: const TextStyle(color: InfernalColors.textSecondary),
          ),
          const SizedBox(height: InfernalSpacing.sm),
          TextField(
            key: const ValueKey('schedule-delete-confirm-input'),
            controller: _confirmCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: widget.shopId),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          key: const ValueKey('confirm-schedule-delete-shop'),
          style: ElevatedButton.styleFrom(backgroundColor: InfernalColors.error),
          onPressed: matches ? () => Navigator.pop(context, true) : null,
          child: const Text('SCHEDULE DELETE'),
        ),
      ],
    );
  }
}

class _NoAdminWarning extends StatelessWidget {
  const _NoAdminWarning();

  @override
  Widget build(BuildContext context) {
    return NeonPlate(
      color: InfernalColors.warning,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.warning_amber_rounded,
            color: InfernalColors.warning,
            size: InfernalIconSize.md,
          ),
          SizedBox(width: InfernalSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'NO ACTIVE SHOP ADMIN',
                  style: TextStyle(
                    color: InfernalColors.warning,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    letterSpacing: 1,
                  ),
                ),
                SizedBox(height: InfernalSpacing.xs),
                Text(
                  'This shop has no active shop admin. Shop management is '
                  'locked until an active shop admin exists.',
                  style: TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 13,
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

class _ShopInfoSection extends StatelessWidget {
  const _ShopInfoSection({required this.settingsAsync});

  final AsyncValue<PlatformShopSettings> settingsAsync;

  @override
  Widget build(BuildContext context) {
    return NeonPlate(
      color: InfernalColors.blood,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionTitle('SHOP INFO'),
          const SizedBox(height: InfernalSpacing.sm),
          settingsAsync.when(
            data: (settings) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _InfoRow(
                  label: 'Shop profile name',
                  value: settings.shopName.isEmpty
                      ? 'Not set'
                      : settings.shopName,
                ),
                _InfoRow(
                  label: 'Accent color',
                  value: settings.accentColor.isEmpty
                      ? 'Not set'
                      : settings.accentColor,
                ),
                _InfoRow(
                  label: 'Deposit',
                  value: settings.depositType == 'fixed'
                      ? '${_formatMoney(settings.depositAmount)} (fixed)'
                      : '${_formatNumber(settings.depositAmount)}%',
                ),
                _InfoRow(
                  label: 'Tattoo hourly rate',
                  value: _formatMoney(settings.tattooPerHour),
                ),
                _InfoRow(
                  label: 'Piercing (single)',
                  value: _formatMoney(settings.piercingSingle),
                ),
                _InfoRow(
                  label: 'Piercing (multiple)',
                  value: _formatMoney(settings.piercingMulti),
                ),
                _InfoRow(
                  label: 'Shop minimum',
                  value: _formatMoney(settings.shopMinimumRate),
                ),
                _InfoRow(
                  label: 'Tax rate',
                  value: '${_formatNumber(settings.taxRate * 100)}%',
                ),
              ],
            ),
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: InfernalSpacing.md),
              child: Center(
                child: CircularProgressIndicator(
                  color: InfernalColors.blood,
                  strokeWidth: 2,
                ),
              ),
            ),
            error: (error, _) => Text(
              'Could not load shop settings: $error',
              style: const TextStyle(
                color: InfernalColors.error,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DbTrackerSection extends StatelessWidget {
  const _DbTrackerSection({required this.statsAsync});

  final AsyncValue<PlatformShopDbStats> statsAsync;

  @override
  Widget build(BuildContext context) {
    return NeonPlate(
      color: InfernalColors.arcane,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionTitle('DATABASE USAGE'),
          const SizedBox(height: InfernalSpacing.sm),
          statsAsync.when(
            data: (stats) {
              if (stats.tables.isEmpty) {
                return const Text(
                  'No database records found for this shop.',
                  style: TextStyle(color: InfernalColors.textMuted),
                );
              }
              final rowLabel =
                  stats.totalRows == 1 ? '1 row' : '${stats.totalRows} rows';
              final deletedLabel = stats.totalDeleted == 1
                  ? '1 deleted'
                  : '${stats.totalDeleted} deleted';
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$rowLabel · $deletedLabel · ${formatByteSize(stats.totalBytes)}',
                    style: const TextStyle(
                      color: InfernalColors.textPrimary,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Last activity: ${_formatActivity(stats.lastActivity)}',
                    style: const TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: InfernalSpacing.sm),
                  ...stats.tables.map(
                    (table) => _DbTableRow(stats: table),
                  ),
                ],
              );
            },
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: InfernalSpacing.md),
              child: Center(
                child: CircularProgressIndicator(
                  color: InfernalColors.arcane,
                  strokeWidth: 2,
                ),
              ),
            ),
            error: (error, _) => Text(
              'Could not load database usage: $error',
              style: const TextStyle(
                color: InfernalColors.error,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DbTableRow extends StatelessWidget {
  const _DbTableRow({required this.stats});

  final PlatformShopTableStats stats;

  @override
  Widget build(BuildContext context) {
    final rowLabel = stats.rowCount == 1 ? '1 row' : '${stats.rowCount} rows';
    final countText = stats.deletedCount > 0
        ? '$rowLabel · ${stats.deletedCount} deleted'
        : rowLabel;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Text(
              _dbTableLabel(stats.tableName),
              style: const TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 13,
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  countText,
                  style: const TextStyle(
                    color: InfernalColors.textPrimary,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  formatByteSize(stats.sizeBytes),
                  style: const TextStyle(
                    color: InfernalColors.textMuted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              _formatActivity(stats.lastActivity),
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _dbTableLabel(String tableName) => switch (tableName) {
      'users' => 'Users',
      'clients' => 'Clients',
      'appointments' => 'Appointments',
      'quotes' => 'Quotes',
      'documents' => 'Documents',
      'communications' => 'Communications',
      'inventory' => 'Inventory items',
      'integration_settings' => 'Integration settings',
      'integration_secrets' => 'Integration secrets',
      'integration_delete_events' => 'Integration delete events',
      'email_delivery_claims' => 'Email delivery claims',
      'oauth_state_nonces' => 'OAuth state nonces',
      'organization_storage_usage' => 'Storage usage',
      'storage_providers' => 'Storage providers',
      'storage_audit_logs' => 'Storage audit logs',
      'media_objects' => 'Media objects',
      'media_upload_sessions' => 'Media upload sessions',
      'client_documents' => 'Private documents',
      'document_upload_sessions' => 'Document upload sessions',
      'document_audit_logs' => 'Document audit logs',
      'client_id_scans' => 'ID scans',
      'id_scan_upload_sessions' => 'ID scan upload sessions',
      'id_scan_audit_logs' => 'ID scan audit logs',
      'broker_audit_logs' => 'Broker audit logs',
      'settings' => 'Shop settings',
      _ => tableName,
    };

String _formatActivity(DateTime? time) => time == null
    ? 'No activity'
    : DateFormat('MMM d, yyyy HH:mm').format(time);

class _UsersSection extends StatelessWidget {
  const _UsersSection({
    required this.users,
    required this.activeAdmins,
    required this.busyUserId,
    required this.onAction,
  });

  final List<PlatformShopUser> users;
  final int activeAdmins;
  final String? busyUserId;
  final void Function(PlatformShopUser user, ShopUserAction action) onAction;

  @override
  Widget build(BuildContext context) {
    final adminLabel =
        activeAdmins == 1 ? '1 active shop admin' : '$activeAdmins active shop admins';
    final userLabel = users.length == 1 ? '1 user' : '${users.length} users';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(child: _SectionTitle('SHOP USERS')),
            Text(
              '$userLabel · $adminLabel',
              style: const TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 12,
              ),
            ),
          ],
        ),
        const SizedBox(height: InfernalSpacing.sm),
        if (users.isEmpty)
          const NeonPlate(
            color: InfernalColors.voidColor,
            padding: EdgeInsets.all(InfernalSpacing.md),
            child: Text(
              'No users in this shop.',
              style: TextStyle(color: InfernalColors.textMuted),
            ),
          )
        else
          ...users.map(
            (user) => Padding(
              padding: const EdgeInsets.only(bottom: InfernalSpacing.sm),
              child: _UserCard(
                user: user,
                activeAdmins: activeAdmins,
                busy: busyUserId != null,
                onAction: (action) => onAction(user, action),
              ),
            ),
          ),
      ],
    );
  }
}

class _UserCard extends StatelessWidget {
  const _UserCard({
    required this.user,
    required this.activeAdmins,
    required this.busy,
    required this.onAction,
  });

  final PlatformShopUser user;
  final int activeAdmins;
  final bool busy;
  final void Function(ShopUserAction action) onAction;

  @override
  Widget build(BuildContext context) {
    final name = platformShopUserName(user);
    final details = [
      if (user.email.isNotEmpty) user.email,
      if (user.username.isNotEmpty) '@${user.username}',
    ].join(' · ');
    final color = user.isDeleted
        ? InfernalColors.voidColor
        : user.isShopAdmin
            ? InfernalColors.gold
            : InfernalColors.arcane;
    return NeonPlate(
      color: color,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                user.isShopAdmin
                    ? Icons.shield_outlined
                    : Icons.brush_outlined,
                color: color,
                size: InfernalIconSize.sm,
              ),
              const SizedBox(width: InfernalSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        color: user.isDeleted
                            ? InfernalColors.textMuted
                            : InfernalColors.textPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                    if (details.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        details,
                        style: const TextStyle(
                          color: InfernalColors.textMuted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: InfernalSpacing.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _Pill(label: user.roleLabel, color: color),
                  if (user.isDeleted) ...[
                    const SizedBox(height: InfernalSpacing.xs),
                    const _Pill(
                      label: 'DEACTIVATED',
                      color: InfernalColors.error,
                    ),
                  ],
                ],
              ),
            ],
          ),
          if (user.role != 'su') ...[
            const SizedBox(height: InfernalSpacing.sm),
            ShopUserActionButtons(
              user: user,
              activeAdmins: activeAdmins,
              busy: busy,
              onAction: onAction,
            ),
          ],
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: const TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 13,
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              value,
              style: const TextStyle(
                color: InfernalColors.textPrimary,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: InfernalColors.gold,
        fontSize: 11,
        fontWeight: FontWeight.bold,
        letterSpacing: 1.5,
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.color});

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

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return NeonPlate(
      color: InfernalColors.error,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            message,
            style: const TextStyle(
              color: InfernalColors.error,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: InfernalSpacing.sm),
          ElevatedButton(
            onPressed: onRetry,
            child: const Text('RETRY'),
          ),
        ],
      ),
    );
  }
}

String _formatNumber(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toString();

String _formatMoney(double value) => '\$${_formatNumber(value)}';

class _SpotHierarchySection extends StatelessWidget {
  const _SpotHierarchySection({
    required this.shop,
    required this.busy,
    required this.allShops,
    required this.onEditCaps,
    required this.onCreateChild,
    required this.onDetach,
  });

  final PlatformShop shop;
  final bool busy;
  final List<PlatformShop> allShops;
  final VoidCallback onEditCaps;
  final VoidCallback onCreateChild;
  final VoidCallback onDetach;

  @override
  Widget build(BuildContext context) {
    if (shop.isChildSpot) {
      return NeonPlate(
        key: const ValueKey('shop-parent-spot-section'),
        color: InfernalColors.arcane,
        padding: const EdgeInsets.all(InfernalSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(child: _SectionTitle('LINKED SPOT')),
                _Pill(label: shop.typeLabel, color: InfernalColors.arcane),
              ],
            ),
            const SizedBox(height: InfernalSpacing.xs),
            Text(
              'Parent shop: ${shop.parentOrgId}',
              style: const TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: InfernalSpacing.sm),
            OutlinedButton.icon(
              key: const ValueKey('shop-detach-button'),
              onPressed: busy ? null : onDetach,
              icon: const Icon(Icons.link_off, size: 16),
              label: const Text('DETACH SPOT'),
            ),
          ],
        ),
      );
    }

    final children = allShops
        .where((s) => s.parentOrgId == shop.id)
        .toList();

    return NeonPlate(
      key: const ValueKey('shop-spots-caps-section'),
      color: InfernalColors.arcane,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionTitle('SPOTS & CAPS'),
          const SizedBox(height: InfernalSpacing.xs),
          Text(
            'Sub-shop cap: ${shop.maxSubShops} · Contractor cap: ${shop.maxContractors}',
            style: const TextStyle(
              color: InfernalColors.textSecondary,
              fontSize: 12,
            ),
          ),
          if (children.isNotEmpty) ...[
            const SizedBox(height: InfernalSpacing.sm),
            for (final child in children)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '• ${child.name.isEmpty ? child.id : child.name} (${child.typeLabel}, ${child.status})',
                  style: const TextStyle(
                    color: InfernalColors.textPrimary,
                    fontSize: 12,
                  ),
                ),
              ),
          ],
          const SizedBox(height: InfernalSpacing.sm),
          Wrap(
            spacing: InfernalSpacing.sm,
            runSpacing: InfernalSpacing.xs,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('shop-edit-caps-button'),
                onPressed: busy ? null : onEditCaps,
                icon: const Icon(Icons.tune, size: 16),
                label: const Text('EDIT CAPS'),
              ),
              ElevatedButton.icon(
                key: const ValueKey('shop-create-child-spot-button'),
                onPressed: busy || !shop.isActive ? null : onCreateChild,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('CREATE CHILD SPOT'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EditSpotCapsDialog extends StatefulWidget {
  const _EditSpotCapsDialog({
    required this.initialSubShops,
    required this.initialContractors,
  });

  final int initialSubShops;
  final int initialContractors;

  @override
  State<_EditSpotCapsDialog> createState() => _EditSpotCapsDialogState();
}

class _EditSpotCapsDialogState extends State<_EditSpotCapsDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _subCtrl;
  late final TextEditingController _conCtrl;

  @override
  void initState() {
    super.initState();
    _subCtrl = TextEditingController(text: '${widget.initialSubShops}');
    _conCtrl = TextEditingController(text: '${widget.initialContractors}');
  }

  @override
  void dispose() {
    _subCtrl.dispose();
    _conCtrl.dispose();
    super.dispose();
  }

  String? _validateNonNeg(String? v) {
    final parsed = int.tryParse((v ?? '').trim());
    if (parsed == null || parsed < 0) return 'Enter a whole number >= 0';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text('EDIT CHILD SPOT CAPS'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const ValueKey('cap-sub-shops-input'),
              controller: _subCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Max sub-shops'),
              validator: _validateNonNeg,
            ),
            const SizedBox(height: InfernalSpacing.sm),
            TextFormField(
              key: const ValueKey('cap-contractors-input'),
              controller: _conCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Max contractors'),
              validator: _validateNonNeg,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          key: const ValueKey('cap-save-button'),
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            Navigator.pop(context, (
              maxSubShops: int.parse(_subCtrl.text.trim()),
              maxContractors: int.parse(_conCtrl.text.trim()),
            ));
          },
          child: const Text('SAVE'),
        ),
      ],
    );
  }
}

class _CreateChildSpotDialog extends StatefulWidget {
  const _CreateChildSpotDialog();

  @override
  State<_CreateChildSpotDialog> createState() => _CreateChildSpotDialogState();
}

class _CreateChildSpotDialogState extends State<_CreateChildSpotDialog> {
  final _formKey = GlobalKey<FormState>();
  final _idCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _slugCtrl = TextEditingController();
  String _orgType = 'contractor';

  @override
  void dispose() {
    _idCtrl.dispose();
    _nameCtrl.dispose();
    _slugCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text('CREATE CHILD SPOT'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              key: const ValueKey('child-spot-type-dropdown'),
              initialValue: _orgType,
              dropdownColor: InfernalColors.surface,
              decoration: const InputDecoration(labelText: 'Type'),
              items: const [
                DropdownMenuItem(
                  value: 'contractor',
                  child: Text('Independent Contractor'),
                ),
                DropdownMenuItem(
                  value: 'sub_shop',
                  child: Text('Sub-Shop'),
                ),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _orgType = v);
              },
            ),
            const SizedBox(height: InfernalSpacing.sm),
            TextFormField(
              key: const ValueKey('child-spot-id-input'),
              controller: _idCtrl,
              decoration: const InputDecoration(labelText: 'Spot ID (e.g. booth-1)'),
              validator: (v) {
                final clean = (v ?? '').trim().toLowerCase();
                if (!kSpotIdPattern.hasMatch(clean) || clean == 'admin') {
                  return '2-63 lowercase letters, digits, - or _';
                }
                return null;
              },
            ),
            const SizedBox(height: InfernalSpacing.sm),
            TextFormField(
              key: const ValueKey('child-spot-name-input'),
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Display Name'),
              validator: (v) {
                final clean = (v ?? '').trim();
                if (clean.isEmpty || clean.length > 100) {
                  return 'Name required (max 100 chars)';
                }
                return null;
              },
            ),
            const SizedBox(height: InfernalSpacing.sm),
            TextFormField(
              key: const ValueKey('child-spot-slug-input'),
              controller: _slugCtrl,
              decoration: const InputDecoration(
                labelText: 'Public Slug (optional)',
                prefixText: '/s/',
              ),
              validator: (v) {
                final clean = (v ?? '').trim().toLowerCase();
                if (clean.isEmpty) return null;
                if (!kSpotSlugPattern.hasMatch(clean)) {
                  return 'Lowercase letters, digits, hyphens only';
                }
                return null;
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          key: const ValueKey('child-spot-create-button'),
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            Navigator.pop(context, (
              spotId: _idCtrl.text.trim().toLowerCase(),
              name: _nameCtrl.text.trim(),
              orgType: _orgType,
              slug: _slugCtrl.text.trim().toLowerCase(),
            ));
          },
          child: const Text('CREATE'),
        ),
      ],
    );
  }
}
