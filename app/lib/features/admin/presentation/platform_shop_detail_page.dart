import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/enums.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../data/platform_admin_providers.dart';

/// Detail page for one shop, shown to platform admins (role su). It lists the
/// shop info and the shop users, and warns when the shop has no active shop
/// admin. Platform admins can change user roles and deactivate or reactivate
/// users. Shop settings stay read-only here; shop admins edit them in the
/// shop-level screens.
class PlatformShopDetailPage extends ConsumerStatefulWidget {
  const PlatformShopDetailPage({super.key, required this.shop});

  final PlatformShop shop;

  @override
  ConsumerState<PlatformShopDetailPage> createState() =>
      _PlatformShopDetailPageState();
}

class _PlatformShopDetailPageState
    extends ConsumerState<PlatformShopDetailPage> {
  String? _busyUserId;

  Future<void> _refresh() async {
    final shopId = widget.shop.id;
    ref.invalidate(platformShopSettingsProvider(shopId));
    ref.invalidate(platformShopUsersProvider(shopId));
    ref.invalidate(platformShopDbStatsProvider(shopId));
    try {
      await Future.wait([
        ref.read(platformShopSettingsProvider(shopId).future),
        ref.read(platformShopUsersProvider(shopId).future),
        ref.read(platformShopDbStatsProvider(shopId).future),
      ]);
    } catch (_) {
      // The providers keep their error state and the page shows it with RETRY.
    }
  }

  Future<void> _runUserAction(
    PlatformShopUser user,
    _ShopUserAction action,
  ) async {
    final name = _userName(user);
    final authAction = switch (action) {
      _ShopUserAction.resetPassword => 'reset-password',
      _ShopUserAction.signOutEverywhere => 'sign-out-everywhere',
      _ShopUserAction.unlockSignIn => 'unlock-sign-in',
      _ => null,
    };
    final (title, message) = switch (action) {
      _ShopUserAction.makeAdmin => (
          'MAKE SHOP ADMIN?',
          '$name will become a shop admin for this shop.',
        ),
      _ShopUserAction.removeAdmin => (
          'REMOVE SHOP ADMIN?',
          '$name will become an artist and lose shop admin access.',
        ),
      _ShopUserAction.deactivate => (
          'DEACTIVATE USER?',
          '$name will no longer have access to this shop.',
        ),
      _ShopUserAction.reactivate => (
          'REACTIVATE USER?',
          '$name will have access to this shop again.',
        ),
      _ShopUserAction.resetPassword => (
          'SEND PASSWORD RESET?',
          '$name will get a password reset email.',
        ),
      _ShopUserAction.signOutEverywhere => (
          'SIGN OUT EVERYWHERE?',
          '$name will be signed out on all devices.',
        ),
      _ShopUserAction.unlockSignIn => (
          'UNLOCK SIGN-IN?',
          '$name will be able to sign in again. This clears any sign-in ban '
              'or lock on the account.',
        ),
    };

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: Text(
          title,
          style: const TextStyle(
            letterSpacing: 2,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          message,
          style: const TextStyle(color: InfernalColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('CONFIRM'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busyUserId = user.id);
    try {
      final actions = ref.read(platformShopActionsProvider);
      final String successMessage;
      if (authAction != null) {
        await actions.sendAuthHelp(userId: user.id, action: authAction);
        successMessage = switch (action) {
          _ShopUserAction.resetPassword => 'Password reset email sent.',
          _ShopUserAction.signOutEverywhere => 'User signed out everywhere.',
          _ => 'Sign-in unlocked.',
        };
      } else {
        final newRole = switch (action) {
          _ShopUserAction.makeAdmin => 'admin',
          _ShopUserAction.removeAdmin => 'artist',
          _ => _shopRole(user.role),
        };
        final newDeleted = switch (action) {
          _ShopUserAction.deactivate => true,
          _ShopUserAction.reactivate => false,
          _ => user.isDeleted,
        };
        await actions.updateShopUser(
          userId: user.id,
          role: newRole,
          isDeleted: newDeleted,
        );
        successMessage = 'User updated.';
      }
      await _refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(successMessage),
          backgroundColor: InfernalColors.success,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      final detail = error is sb.PostgrestException
          ? error.message
          : error.toString().replaceFirst('Exception: ', '');
      final prefix =
          authAction != null ? 'Could not complete sign-in help' : 'Could not update user';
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
            _ShopHeader(shop: widget.shop),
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
                    '$rowLabel · $deletedLabel',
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
            child: Text(
              countText,
              style: const TextStyle(
                color: InfernalColors.textPrimary,
                fontSize: 13,
              ),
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
      'settings' => 'Shop settings',
      _ => tableName,
    };

String _formatActivity(DateTime? time) => time == null
    ? 'No activity'
    : DateFormat('MMM d, yyyy HH:mm').format(time);

enum _ShopUserAction {
  makeAdmin,
  removeAdmin,
  deactivate,
  reactivate,
  resetPassword,
  signOutEverywhere,
  unlockSignIn,
}

String _userName(PlatformShopUser user) => user.displayName.isEmpty
    ? (user.username.isEmpty ? user.email : user.username)
    : user.displayName;

String _shopRole(String role) => (role == 'admin' || role == 'owner')
    ? 'admin'
    : 'artist';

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
  final void Function(PlatformShopUser user, _ShopUserAction action) onAction;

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
  final void Function(_ShopUserAction action) onAction;

  @override
  Widget build(BuildContext context) {
    final name = _userName(user);
    final details = [
      if (user.email.isNotEmpty) user.email,
      if (user.username.isNotEmpty) '@${user.username}',
    ].join(' · ');
    final color = user.isDeleted
        ? InfernalColors.voidColor
        : user.isShopAdmin
            ? InfernalColors.gold
            : InfernalColors.arcane;
    final editable = user.role != 'su';
    final isAdminRole = user.role == 'admin' || user.role == 'owner';
    final isLastActiveAdmin = user.isShopAdmin && activeAdmins <= 1;
    final actions = <Widget>[
      if (editable && user.role == 'artist' && !user.isDeleted)
        _actionButton(
          label: 'MAKE SHOP ADMIN',
          icon: Icons.shield_outlined,
          color: InfernalColors.gold,
          onPressed: () => onAction(_ShopUserAction.makeAdmin),
        ),
      if (editable && isAdminRole)
        _actionButton(
          label: 'REMOVE SHOP ADMIN',
          icon: Icons.remove_moderator_outlined,
          color: InfernalColors.warning,
          onPressed: isLastActiveAdmin
              ? null
              : () => onAction(_ShopUserAction.removeAdmin),
        ),
      if (editable && !user.isDeleted)
        _actionButton(
          label: 'DEACTIVATE',
          icon: Icons.person_off_outlined,
          color: InfernalColors.error,
          onPressed: isLastActiveAdmin
              ? null
              : () => onAction(_ShopUserAction.deactivate),
        ),
      if (editable && user.isDeleted)
        _actionButton(
          label: 'REACTIVATE',
          icon: Icons.person_add_alt_1_outlined,
          color: InfernalColors.success,
          onPressed: () => onAction(_ShopUserAction.reactivate),
        ),
      if (editable) ...[
        _actionButton(
          label: 'SEND PASSWORD RESET',
          icon: Icons.lock_reset,
          color: InfernalColors.gold,
          onPressed: () => onAction(_ShopUserAction.resetPassword),
        ),
        _actionButton(
          label: 'SIGN OUT EVERYWHERE',
          icon: Icons.logout,
          color: InfernalColors.warning,
          onPressed: () => onAction(_ShopUserAction.signOutEverywhere),
        ),
        _actionButton(
          label: 'UNLOCK SIGN-IN',
          icon: Icons.lock_open_outlined,
          color: InfernalColors.info,
          onPressed: () => onAction(_ShopUserAction.unlockSignIn),
        ),
      ],
    ];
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
          if (actions.isNotEmpty) ...[
            const SizedBox(height: InfernalSpacing.sm),
            if (isLastActiveAdmin)
              const Padding(
                padding: EdgeInsets.only(bottom: InfernalSpacing.xs),
                child: Text(
                  'Last active shop admin. Make another user a shop admin '
                  'first.',
                  style: TextStyle(
                    color: InfernalColors.warning,
                    fontSize: 12,
                  ),
                ),
              ),
            Wrap(
              spacing: InfernalSpacing.sm,
              runSpacing: InfernalSpacing.xs,
              children: actions,
            ),
          ],
        ],
      ),
    );
  }

  Widget _actionButton({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback? onPressed,
  }) {
    final enabled = onPressed != null && !busy;
    return OutlinedButton.icon(
      onPressed: enabled ? onPressed : null,
      icon: Icon(icon, size: 16),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        disabledForegroundColor: InfernalColors.textMuted,
        side: BorderSide(
          color: enabled
              ? color.withValues(alpha: 0.6)
              : InfernalColors.border,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: const Size(0, 34),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          letterSpacing: 1,
        ),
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
