import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/enums.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../data/platform_admin_providers.dart';

/// Read-only detail page for one shop, shown to platform admins (role su).
/// It lists the shop info and the shop users, and warns when the shop has no
/// active shop admin. Shop settings stay read-only here; shop admins edit them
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
                  _UsersSection(users: users, activeAdmins: activeAdmins),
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
            label: 'READ-ONLY',
            color: InfernalColors.textMuted,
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

class _UsersSection extends StatelessWidget {
  const _UsersSection({required this.users, required this.activeAdmins});

  final List<PlatformShopUser> users;
  final int activeAdmins;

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
              child: _UserCard(user: user),
            ),
          ),
      ],
    );
  }
}

class _UserCard extends StatelessWidget {
  const _UserCard({required this.user});

  final PlatformShopUser user;

  @override
  Widget build(BuildContext context) {
    final name = user.displayName.isEmpty
        ? (user.username.isEmpty ? user.email : user.username)
        : user.displayName;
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
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            user.isShopAdmin ? Icons.shield_outlined : Icons.brush_outlined,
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
