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

/// Existing shops for platform admins (role su). New and pending shop requests
/// stay on the separate Shop Requests page. Tapping a shop opens the read-only
/// shop detail page.
class PlatformShopsPage extends ConsumerStatefulWidget {
  const PlatformShopsPage({super.key});

  @override
  ConsumerState<PlatformShopsPage> createState() => _PlatformShopsPageState();
}

class _PlatformShopsPageState extends ConsumerState<PlatformShopsPage> {
  Future<void> _refresh() async {
    ref.invalidate(platformShopsProvider);
    ref.invalidate(platformShopDbStatsProvider);
    try {
      await ref.read(platformShopsProvider.future);
    } catch (_) {
      // The provider keeps its error state and the page shows it with RETRY.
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

          return RefreshIndicator(
            color: InfernalColors.blood,
            backgroundColor: InfernalColors.surface,
            onRefresh: _refresh,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(InfernalSpacing.md),
              itemCount: shops.length + 1,
              separatorBuilder: (_, _) =>
                  const SizedBox(height: InfernalSpacing.sm),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(
                      bottom: InfernalSpacing.xs,
                    ),
                    child: Text(
                      shops.length == 1
                          ? '1 existing shop · tap to view'
                          : '${shops.length} existing shops · tap to view',
                      style: const TextStyle(
                        color: InfernalColors.textMuted,
                        fontSize: 12,
                        letterSpacing: 0.5,
                      ),
                    ),
                  );
                }
                final shop = shops[index - 1];
                return _ShopCard(
                  shop: shop,
                  onTap: () => _openShop(shop),
                );
              },
            ),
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

class _ShopCard extends ConsumerWidget {
  const _ShopCard({required this.shop, required this.onTap});

  final PlatformShop shop;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final created = shop.createdAt;
    final dbStatsAsync = ref.watch(platformShopDbStatsProvider(shop.id));
    return NeonPlate(
      color: InfernalColors.blood,
      onTap: onTap,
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
                    fontSize: 16,
                  ),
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
