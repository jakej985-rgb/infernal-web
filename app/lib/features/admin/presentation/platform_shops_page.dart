import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/enums.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/byte_size_format.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../data/platform_admin_providers.dart';
import 'platform_shop_detail_page.dart';

enum _ShopSort {
  newestFirst('Newest first'),
  largestDatabase('Largest database first'),
  smallestDatabase('Smallest database first');

  const _ShopSort(this.label);

  final String label;
}

enum _ShopStatusFilter {
  all('All'),
  active('Active'),
  suspended('Suspended'),
  pendingDelete('Pending Delete');

  const _ShopStatusFilter(this.label);

  final String label;
}

/// Existing shops for platform admins (role su). New and pending shop requests
/// stay on the separate Shop Requests page. Tapping a shop opens the read-only
/// shop detail page. The list can be sorted by total database size.
class PlatformShopsPage extends ConsumerStatefulWidget {
  const PlatformShopsPage({super.key});

  @override
  ConsumerState<PlatformShopsPage> createState() => _PlatformShopsPageState();
}

class _PlatformShopsPageState extends ConsumerState<PlatformShopsPage> {
  final ScrollController _scrollController = ScrollController();
  _ShopSort _sort = _ShopSort.newestFirst;
  _ShopStatusFilter _statusFilter = _ShopStatusFilter.all;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _setSort(_ShopSort value) {
    if (value == _sort) return;
    setState(() => _sort = value);
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  Future<void> _refresh() async {
    ref.invalidate(platformShopsProvider);
    ref.invalidate(platformShopDbStatsProvider);
    try {
      await ref.read(platformShopsProvider.future);
    } catch (_) {
      // The provider keeps its error state and the page shows it with RETRY.
    }
  }

  Future<void> _editGlobalOrgCap(int? currentCap) async {
    final result = await showDialog<({bool cleared, int? cap})>(
      context: context,
      builder: (_) => _GlobalOrgCapDialog(currentCap: currentCap),
    );
    if (result == null || !mounted) return;
    final parsed = result.cleared ? null : result.cap;
    try {
      await ref.read(platformShopActionsProvider).updateGlobalOrgCap(parsed);
      if (!mounted) return;
      ref.invalidate(platformGlobalOrgCapProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text(
            parsed == null
                ? 'Global active org cap cleared (unlimited).'
                : 'Global active org cap set to $parsed.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text('Could not update global cap: $e'),
        ),
      );
    }
  }

  Future<void> _openShop(PlatformShop shop) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlatformShopDetailPage(shop: shop),
      ),
    );
    if (!mounted) return;
    await _refresh();
  }

  List<PlatformShop> _orderedShops(
    List<PlatformShop> shops,
    Map<String, AsyncValue<PlatformShopDbStats>> statsByShop,
  ) {
    if (_sort == _ShopSort.newestFirst) return shops;
    int? sizeOf(PlatformShop shop) {
      final stats = statsByShop[shop.id];
      if (stats == null || stats.hasError) return null;
      return stats.value?.totalBytes;
    }

    final entries = shops.indexed.toList();
    entries.sort((a, b) {
      final aSize = sizeOf(a.$2);
      final bSize = sizeOf(b.$2);
      if (aSize != null && bSize == null) return -1;
      if (aSize == null && bSize != null) return 1;
      if (aSize != null && bSize != null && aSize != bSize) {
        return _sort == _ShopSort.largestDatabase
            ? bSize.compareTo(aSize)
            : aSize.compareTo(bSize);
      }
      return a.$1.compareTo(b.$1);
    });
    return [for (final (_, shop) in entries) shop];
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

    final shopsAsync = ref.watch(platformShopsProvider);
    final globalCapAsync = ref.watch(platformGlobalOrgCapProvider);
    final statsByShop = <String, AsyncValue<PlatformShopDbStats>>{};
    if (_sort != _ShopSort.newestFirst) {
      for (final shop in shopsAsync.value ?? const <PlatformShop>[]) {
        statsByShop[shop.id] = ref.watch(platformShopDbStatsProvider(shop.id));
      }
    }
    final isNarrow = MediaQuery.sizeOf(context).width < 800;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: const Text('SHOPS'),
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
        centerTitle: true,
        leading: isNarrow
            ? IconButton(
                tooltip: 'Open navigation menu',
                icon: const Icon(Icons.menu),
                onPressed: () => Scaffold.of(context).openDrawer(),
              )
            : null,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _refresh,
          ),
        ],
      ),
      body: shopsAsync.when(
        data: (shops) {
          if (shops.isEmpty) {
            return const Center(
              child: Text(
                'No shops found.',
                style: TextStyle(color: InfernalColors.textMuted),
              ),
            );
          }

          final filteredShops = shops.where((shop) => switch (_statusFilter) {
            _ShopStatusFilter.all => true,
            _ShopStatusFilter.active => shop.isActive,
            _ShopStatusFilter.suspended => shop.isSuspended,
            _ShopStatusFilter.pendingDelete => shop.isPendingDelete,
          }).toList();
          final orderedShops = _orderedShops(filteredShops, statsByShop);
          return Column(
            children: [
              globalCapAsync.when(
                data: (cap) => _GlobalOrgCapBar(
                  cap: cap,
                  onEdit: () => _editGlobalOrgCap(cap),
                ),
                loading: () => const SizedBox.shrink(),
                error: (_, _) => const SizedBox.shrink(),
              ),
              _ShopFilterBar(
                filter: _statusFilter,
                onFilterChanged: (value) =>
                    setState(() => _statusFilter = value),
              ),
              if (orderedShops.length > 1)
                _ShopSortBar(sort: _sort, onChanged: _setSort),
              if (orderedShops.isEmpty)
                const Expanded(
                  child: Center(
                    child: Text(
                      'No shops match this status filter.',
                      style: TextStyle(color: InfernalColors.textMuted),
                    ),
                  ),
                )
              else
                Expanded(
                child: RefreshIndicator(
                  color: InfernalColors.blood,
                  backgroundColor: InfernalColors.surface,
                  onRefresh: _refresh,
                  child: ListView.separated(
                    controller: _scrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(InfernalSpacing.md),
                    itemCount: orderedShops.length + 1,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: InfernalSpacing.sm),
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return Padding(
                          padding: const EdgeInsets.only(
                            bottom: InfernalSpacing.xs,
                          ),
                          child: Text(
                            orderedShops.length == 1
                                ? '1 existing shop · tap to view'
                                : '${orderedShops.length} existing shops · '
                                    'tap to view',
                            style: const TextStyle(
                              color: InfernalColors.textMuted,
                              fontSize: 12,
                              letterSpacing: 0.5,
                            ),
                          ),
                        );
                      }
                      final shop = orderedShops[index - 1];
                      return _ShopCard(
                        key: ValueKey(shop.id),
                        shop: shop,
                        onTap: () => _openShop(shop),
                      );
                    },
                  ),
                ),
              ),
            ],
          );
        },
        loading: () => const Center(
          child: CircularProgressIndicator(color: InfernalColors.blood),
        ),
        error: (error, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(InfernalSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Could not load shops: $error',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: InfernalColors.error),
                ),
                const SizedBox(height: InfernalSpacing.md),
                ElevatedButton(
                  onPressed: _refresh,
                  child: const Text('RETRY'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GlobalOrgCapDialog extends StatefulWidget {
  const _GlobalOrgCapDialog({required this.currentCap});

  final int? currentCap;

  @override
  State<_GlobalOrgCapDialog> createState() => _GlobalOrgCapDialogState();
}

class _GlobalOrgCapDialogState extends State<_GlobalOrgCapDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(
      text: widget.currentCap != null ? '${widget.currentCap}' : '',
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text('GLOBAL ACTIVE ORG CAP'),
      content: Form(
        key: _formKey,
        child: TextFormField(
          key: const ValueKey('global-org-cap-input'),
          controller: _ctrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Max total active orgs (blank = unlimited)',
          ),
          validator: (v) {
            final raw = (v ?? '').trim();
            if (raw.isEmpty) return null;
            final parsed = int.tryParse(raw);
            if (parsed == null || parsed < 0) {
              return 'Enter a whole number >= 0 or leave blank.';
            }
            return null;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          key: const ValueKey('global-org-cap-save'),
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            final raw = _ctrl.text.trim();
            Navigator.pop(context, (
              cleared: raw.isEmpty,
              cap: raw.isEmpty ? null : int.parse(raw),
            ));
          },
          child: const Text('SAVE'),
        ),
      ],
    );
  }
}

class _GlobalOrgCapBar extends StatelessWidget {
  const _GlobalOrgCapBar({required this.cap, required this.onEdit});

  final int? cap;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        InfernalSpacing.md,
        InfernalSpacing.md,
        InfernalSpacing.md,
        0,
      ),
      child: NeonPlate(
        key: const ValueKey('global-org-cap-card'),
        color: InfernalColors.arcane,
        padding: const EdgeInsets.symmetric(
          horizontal: InfernalSpacing.md,
          vertical: InfernalSpacing.sm,
        ),
        child: Row(
          children: [
            const Icon(
              Icons.shield_outlined,
              size: 18,
              color: InfernalColors.arcane,
            ),
            const SizedBox(width: InfernalSpacing.sm),
            Expanded(
              child: Text(
                cap == null
                    ? 'Global active org cap: Unlimited'
                    : 'Global active org cap: $cap total active orgs',
                style: const TextStyle(
                  color: InfernalColors.textPrimary,
                  fontSize: 12,
                ),
              ),
            ),
            TextButton(
              key: const ValueKey('global-org-cap-edit'),
              onPressed: onEdit,
              child: const Text('EDIT CAP'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShopFilterBar extends StatelessWidget {
  const _ShopFilterBar({
    required this.filter,
    required this.onFilterChanged,
  });

  final _ShopStatusFilter filter;
  final ValueChanged<_ShopStatusFilter> onFilterChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        InfernalSpacing.md,
        InfernalSpacing.md,
        InfernalSpacing.md,
        0,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: InfernalSpacing.xs,
          runSpacing: InfernalSpacing.xs,
          children: [
            for (final option in _ShopStatusFilter.values)
              ChoiceChip(
                key: ValueKey('shops-filter-${option.name}'),
                label: Text(option.label),
                selected: filter == option,
                onSelected: (_) => onFilterChanged(option),
              ),
          ],
        ),
      ),
    );
  }
}

class _ShopSortBar extends StatelessWidget {
  const _ShopSortBar({required this.sort, required this.onChanged});

  final _ShopSort sort;
  final ValueChanged<_ShopSort> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        InfernalSpacing.md,
        InfernalSpacing.md,
        InfernalSpacing.md,
        0,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Row(
            children: [
              const Text(
                'SORT',
                style: TextStyle(
                  color: InfernalColors.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(width: InfernalSpacing.sm),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: InfernalSpacing.sm,
                  ),
                  decoration: BoxDecoration(
                    color: InfernalColors.surface,
                    borderRadius: BorderRadius.circular(InfernalRadius.md),
                    border: Border.all(color: InfernalColors.divider),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<_ShopSort>(
                      key: const Key('shops-sort-dropdown'),
                      value: sort,
                      isDense: true,
                      isExpanded: true,
                      dropdownColor: InfernalColors.surface,
                      borderRadius: BorderRadius.circular(InfernalRadius.md),
                      style: const TextStyle(
                        color: InfernalColors.textPrimary,
                        fontSize: 13,
                      ),
                      items: [
                        for (final option in _ShopSort.values)
                          DropdownMenuItem<_ShopSort>(
                            value: option,
                            child: Text(option.label),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) onChanged(value);
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShopCard extends ConsumerWidget {
  const _ShopCard({super.key, required this.shop, required this.onTap});

  final PlatformShop shop;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final created = shop.createdAt;
    final dbStatsAsync = ref.watch(platformShopDbStatsProvider(shop.id));
    final accent = shop.isPendingDelete
        ? InfernalColors.error
        : shop.isSuspended
            ? InfernalColors.warning
            : InfernalColors.blood;
    return NeonPlate(
      color: accent,
      onTap: onTap,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.storefront_outlined,
            color: accent,
            size: InfernalIconSize.md,
          ),
          const SizedBox(width: InfernalSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        shop.name.isEmpty ? shop.id : shop.name,
                        style: const TextStyle(
                          color: InfernalColors.textPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    if (shop.isChildSpot)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: InfernalColors.arcane.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: InfernalColors.arcane),
                          ),
                          child: Text(
                            '${shop.typeLabel} · ${shop.parentOrgId}',
                            style: const TextStyle(
                              color: InfernalColors.arcane,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ),
                      ),
                    if (shop.isSuspended || shop.isPendingDelete)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: accent),
                        ),
                        child: Text(
                          shop.isPendingDelete
                              ? 'DELETING IN ${shop.daysUntilDelete ?? 0}d'
                              : 'SUSPENDED',
                          style: TextStyle(
                            color: accent,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: InfernalSpacing.xs),
                Text(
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
                const SizedBox(height: InfernalSpacing.xs),
                _buildDbSize(dbStatsAsync),
                const SizedBox(height: InfernalSpacing.sm),
                const Text(
                  'VIEW SHOP',
                  style: TextStyle(
                    color: InfernalColors.gold,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: InfernalSpacing.sm),
          const Icon(
            Icons.chevron_right,
            color: InfernalColors.textMuted,
            size: 20,
          ),
        ],
      ),
    );
  }

  Widget _buildDbSize(AsyncValue<PlatformShopDbStats> statsAsync) {
    if (statsAsync.hasError) {
      return const Text(
        'Database size: unavailable',
        style: TextStyle(color: InfernalColors.textMuted, fontSize: 12),
      );
    }
    final stats = statsAsync.value;
    if (stats == null) {
      return const Text(
        'Database size: loading...',
        style: TextStyle(color: InfernalColors.textMuted, fontSize: 12),
      );
    }
    return Text(
      'Database size: ${formatByteSize(stats.totalBytes)}',
      style: const TextStyle(
        color: InfernalColors.arcane,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}
