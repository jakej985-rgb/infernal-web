import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/inventory.dart' as domain;
import '../../../shared/domain/role_permissions.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/error_message_helper.dart';
import '../../../shared/util/url_launcher_helper.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../data/inventory_provider.dart';
import '../data/inventory_supply_policy_provider.dart';
import '../domain/inventory_categories.dart';
import 'inventory_form_page.dart';
import 'widgets/inventory_supply_policy_card.dart';

class InventoryHubPage extends ConsumerStatefulWidget {
  const InventoryHubPage({super.key});

  @override
  ConsumerState<InventoryHubPage> createState() => _InventoryHubPageState();
}

class _InventoryHubPageState extends ConsumerState<InventoryHubPage> {
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';
  String _activeTab = 'shop'; // 'shop' or 'independent'
  String _selectedCategory = 'ALL'; // 'ALL', 'LOW', 'EXPIRING', or category
  String _selectedSubcategory = 'ALL';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<domain.InventoryItem> _filterItems(List<domain.InventoryItem> items) {
    final q = _searchQuery.trim().toLowerCase();
    return items.where((item) {
      if (_selectedCategory == 'LOW') {
        if (item.stockQuantity > item.minimumQuantity) return false;
      } else if (_selectedCategory == 'EXPIRING') {
        if (!isExpiringSoon(item.expiresAt)) return false;
      } else if (_selectedCategory != 'ALL') {
        if (item.category.trim().toLowerCase() !=
            _selectedCategory.toLowerCase()) {
          return false;
        }
        if (_selectedSubcategory != 'ALL' &&
            (item.subcategory ?? '').trim().toLowerCase() !=
                _selectedSubcategory.toLowerCase()) {
          return false;
        }
      }
      if (q.isEmpty) return true;
      final attrsText = item.attributes.values.join(' ').toLowerCase();
      return item.name.toLowerCase().contains(q) ||
          item.category.toLowerCase().contains(q) ||
          (item.subcategory ?? '').toLowerCase().contains(q) ||
          (item.brand ?? '').toLowerCase().contains(q) ||
          (item.supplier ?? '').toLowerCase().contains(q) ||
          (item.lotNumber ?? '').toLowerCase().contains(q) ||
          attrsText.contains(q);
    }).toList();
  }

  List<HostSharedSupplyItem> _filterHostItems(
    List<HostSharedSupplyItem> items,
  ) {
    final q = _searchQuery.trim().toLowerCase();
    return items.where((item) {
      if (_selectedCategory == 'LOW') {
        if (!item.lowStock && item.inStock) return false;
      } else if (_selectedCategory != 'ALL' &&
          _selectedCategory != 'EXPIRING') {
        if (item.category.trim().toLowerCase() !=
            _selectedCategory.toLowerCase()) {
          return false;
        }
        if (_selectedSubcategory != 'ALL' &&
            (item.subcategory ?? '').trim().toLowerCase() !=
                _selectedSubcategory.toLowerCase()) {
          return false;
        }
      }
      if (q.isEmpty) return true;
      final attrsText = item.attributes.values.join(' ').toLowerCase();
      return item.name.toLowerCase().contains(q) ||
          item.category.toLowerCase().contains(q) ||
          (item.subcategory ?? '').toLowerCase().contains(q) ||
          (item.brand ?? '').toLowerCase().contains(q) ||
          attrsText.contains(q);
    }).toList();
  }

  void _openAddForm({
    String? category,
    String? subcategory,
    String? suppliedBy,
  }) {
    final initialCat =
        category ??
        (kInventoryCategories.contains(_selectedCategory)
            ? _selectedCategory
            : null);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => InventoryFormPage(
          initialCategory: initialCat,
          initialSubcategory: subcategory,
          initialSuppliedBy: suppliedBy ?? _activeTab,
        ),
      ),
    );
  }

  void _jumpToAddIndependent(String category, String? subcategory) {
    setState(() {
      _activeTab = 'independent';
      _selectedCategory = category;
      _selectedSubcategory = subcategory ?? 'ALL';
    });
    _openAddForm(
      category: category,
      subcategory: subcategory,
      suppliedBy: 'independent',
    );
  }

  void _openReorderLink(String url) {
    try {
      openExternalUrl(url);
    } on UnsupportedError catch (_) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.surfaceElevated,
          content: Text('Reorder link: $url'),
        ),
      );
    }
  }

  String _formatDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  @override
  Widget build(BuildContext context) {
    final inventoryItemsAsync = ref.watch(inventoryItemsProvider);
    final policy = ref.watch(inventorySupplyPolicyProvider).value;
    final isChildSpot = policy?.isChildSpot ?? false;
    final hostSuppliesAsync = isChildSpot
        ? ref.watch(hostSharedSuppliesProvider)
        : null;
    final authUser = ref
        .watch(authServiceProvider)
        .value
        ?.maybeWhen(authenticated: (u) => u, orElse: () => null);
    final isShopAdmin = RolePermissions.isShopAdmin(authUser);

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        leading: MediaQuery.sizeOf(context).width < 800
            ? IconButton(
                key: const ValueKey('inventory-drawer-button'),
                icon: const Icon(Icons.menu),
                tooltip: 'Open menu',
                onPressed: () => Scaffold.of(context).openDrawer(),
              )
            : null,
        title: const Text('INVENTORY', style: TextStyle(letterSpacing: 3)),
        centerTitle: false,
        backgroundColor: InfernalColors.surface,
        elevation: 0,
      ),
      body: inventoryItemsAsync.when(
        loading: () => const Center(
          child: CircularProgressIndicator(color: InfernalColors.blood),
        ),
        error: (err, _) => Center(
          child: Text(
            'Could not load inventory: ${friendlyErrorMessage(err)}',
            style: const TextStyle(color: InfernalColors.error),
          ),
        ),
        data: (allItems) {
          final shopOwnItems = allItems
              .where((i) => i.suppliedBy != 'independent')
              .toList();
          final independentItems = allItems
              .where((i) => i.suppliedBy == 'independent')
              .toList();
          final showHostCatalog = isChildSpot && _activeTab == 'shop';
          final activeOwnItems = _activeTab == 'independent'
              ? independentItems
              : shopOwnItems;
          final hostItems =
              hostSuppliesAsync?.value ?? const <HostSharedSupplyItem>[];
          final activeCategorySpec =
              kInventoryCategories.contains(_selectedCategory)
              ? categorySpecFor(_selectedCategory)
              : null;

          final lowCount = showHostCatalog
              ? hostItems.where((i) => !i.inStock || i.lowStock).length
              : activeOwnItems
                    .where((i) => i.stockQuantity <= i.minimumQuantity)
                    .length;
          final expiringCount = showHostCatalog
              ? 0
              : activeOwnItems
                    .where((i) => isExpiringSoon(i.expiresAt))
                    .length;
          final totalTabCount = showHostCatalog
              ? hostItems.length
              : activeOwnItems.length;

          final shopTabCount = isChildSpot
              ? hostItems.length
              : shopOwnItems.length;

          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: ListView(
                padding: const EdgeInsets.all(InfernalSpacing.md),
                children: [
                  InventorySupplyPolicyCard(
                    onAddUncoveredItem: isShopAdmin && isChildSpot
                        ? _jumpToAddIndependent
                        : null,
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  _buildSourceToggle(
                    isChildSpot: isChildSpot,
                    shopCount: shopTabCount,
                    independentCount: independentItems.length,
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  TextField(
                    key: const ValueKey('inventory-search-field'),
                    controller: _searchCtrl,
                    style: const TextStyle(
                      color: InfernalColors.textPrimary,
                      fontSize: 13,
                    ),
                    decoration: InputDecoration(
                      hintText: showHostCatalog
                          ? 'Search host shop supplies, brand, or size...'
                          : 'Search supplies, brand, lot, or supplier...',
                      hintStyle: const TextStyle(
                        color: InfernalColors.textMuted,
                        fontSize: 12,
                      ),
                      prefixIcon: const Icon(Icons.search, size: 18),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close, size: 16),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _searchQuery = '');
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: InfernalColors.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(
                          InfernalRadius.pill,
                        ),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: (val) => setState(() => _searchQuery = val),
                  ),
                  const SizedBox(height: InfernalSpacing.sm),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _categoryChip('ALL', 'All ($totalTabCount)'),
                        const SizedBox(width: 6),
                        _categoryChip('LOW', 'Low Stock ($lowCount)'),
                        if (!showHostCatalog) ...[
                          const SizedBox(width: 6),
                          _categoryChip(
                            'EXPIRING',
                            'Expiring Soon ($expiringCount)',
                          ),
                        ],
                        for (final cat in kInventoryCategories) ...[
                          const SizedBox(width: 6),
                          _categoryChip(cat, cat),
                        ],
                      ],
                    ),
                  ),
                  if (activeCategorySpec != null &&
                      activeCategorySpec.subcategories.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _subcategoryChip('ALL', 'All $_selectedCategory'),
                          for (final sub in activeCategorySpec.subcategories)
                            ...[
                              const SizedBox(width: 6),
                              _subcategoryChip(sub, sub),
                            ],
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: InfernalSpacing.md),
                  if (showHostCatalog)
                    _buildHostSuppliesSection(
                      hostSuppliesAsync!,
                      policy!,
                      shopOwnItems,
                      isShopAdmin: isShopAdmin,
                    )
                  else ...[
                    Builder(
                      builder: (context) {
                        final filtered = _filterItems(activeOwnItems);
                        if (filtered.isEmpty) {
                          return _buildEmptyState(
                            activeOwnItems.isEmpty,
                            isIndependent: _activeTab == 'independent',
                          );
                        }
                        return _buildSupplyGrid(
                          context,
                          filtered,
                          isShopAdmin: isShopAdmin,
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
      floatingActionButton: isShopAdmin
          ? FloatingActionButton(
              onPressed: () => _openAddForm(
                suppliedBy: isChildSpot ? 'independent' : _activeTab,
              ),
              backgroundColor: InfernalColors.blood,
              child: const Icon(Icons.add),
            )
          : null,
    );
  }

  Widget _buildSourceToggle({
    required bool isChildSpot,
    required int shopCount,
    required int independentCount,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        ChoiceChip(
          key: const ValueKey('inventory-tab-shop'),
          avatar: const Icon(Icons.storefront_outlined, size: 15),
          label: Text(
            isChildSpot
                ? 'Host Shop ($shopCount)'
                : 'Shop Supplied ($shopCount)',
            style: const TextStyle(fontSize: 12),
          ),
          selected: _activeTab == 'shop',
          selectedColor: InfernalColors.gold.withValues(alpha: 0.22),
          side: BorderSide(
            color: _activeTab == 'shop'
                ? InfernalColors.gold
                : InfernalColors.border,
          ),
          onSelected: (_) => setState(() {
            _activeTab = 'shop';
            _selectedCategory = 'ALL';
            _selectedSubcategory = 'ALL';
          }),
        ),
        ChoiceChip(
          key: const ValueKey('inventory-tab-independent'),
          avatar: const Icon(Icons.backpack_outlined, size: 15),
          label: Text(
            'My Supplies ($independentCount)',
            style: const TextStyle(fontSize: 12),
          ),
          selected: _activeTab == 'independent',
          selectedColor: InfernalColors.arcane.withValues(alpha: 0.25),
          side: BorderSide(
            color: _activeTab == 'independent'
                ? InfernalColors.arcane
                : InfernalColors.border,
          ),
          onSelected: (_) => setState(() {
            _activeTab = 'independent';
            _selectedCategory = 'ALL';
            _selectedSubcategory = 'ALL';
          }),
        ),
      ],
    );
  }

  Widget _categoryChip(String value, String label) {
    final selected = _selectedCategory == value;
    final activeColor = value == 'EXPIRING'
        ? InfernalColors.gold
        : InfernalColors.blood;
    return ChoiceChip(
      key: ValueKey('inventory-filter-$value'),
      label: Text(label, style: const TextStyle(fontSize: 11)),
      selected: selected,
      visualDensity: VisualDensity.compact,
      selectedColor: activeColor.withValues(alpha: 0.25),
      side: BorderSide(color: selected ? activeColor : InfernalColors.border),
      onSelected: (_) => setState(() {
        _selectedCategory = value;
        _selectedSubcategory = 'ALL';
      }),
    );
  }

  Widget _subcategoryChip(String value, String label) {
    final selected = _selectedSubcategory == value;
    return ChoiceChip(
      key: ValueKey('inventory-subfilter-$value'),
      label: Text(label, style: const TextStyle(fontSize: 10)),
      selected: selected,
      visualDensity: VisualDensity.compact,
      selectedColor: InfernalColors.arcane.withValues(alpha: 0.28),
      side: BorderSide(
        color: selected ? InfernalColors.arcane : InfernalColors.border,
      ),
      onSelected: (_) => setState(() => _selectedSubcategory = value),
    );
  }

  Widget _buildHostSuppliesSection(
    AsyncValue<List<HostSharedSupplyItem>> hostSuppliesAsync,
    InventorySupplyPolicyState policy,
    List<domain.InventoryItem> ownShopTagged, {
    required bool isShopAdmin,
  }) {
    final parentMode = policy.parentPolicy?.mode ?? InventorySupplyMode.none;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (parentMode == InventorySupplyMode.none)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: InfernalSpacing.xl),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.inventory_2_outlined,
                    size: 48,
                    color: InfernalColors.textMuted,
                  ),
                  const SizedBox(height: InfernalSpacing.sm),
                  const Text(
                    'HOST SHOP DOES NOT SUPPLY INVENTORY',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: InfernalColors.textPrimary,
                      letterSpacing: 1.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: InfernalSpacing.xs),
                  const Text(
                    'Track needles, ink, gloves, and other gear in My Supplies.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: InfernalColors.textMuted),
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  OutlinedButton.icon(
                    onPressed: () =>
                        setState(() => _activeTab = 'independent'),
                    icon: const Icon(Icons.backpack_outlined, size: 16),
                    label: const Text('OPEN MY SUPPLIES'),
                  ),
                ],
              ),
            ),
          )
        else
          hostSuppliesAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(InfernalSpacing.xl),
              child: Center(
                child: CircularProgressIndicator(color: InfernalColors.gold),
              ),
            ),
            error: (err, _) => Padding(
              padding: const EdgeInsets.all(InfernalSpacing.md),
              child: Text(
                'Could not load host shop supplies: ${friendlyErrorMessage(err)}',
                style: const TextStyle(color: InfernalColors.error),
              ),
            ),
            data: (hostItems) {
              final filtered = _filterHostItems(hostItems);
              if (filtered.isEmpty) {
                return _buildEmptyState(
                  hostItems.isEmpty,
                  isHostCatalog: true,
                );
              }
              return _buildHostSupplyGrid(filtered);
            },
          ),
        if (ownShopTagged.isNotEmpty) ...[
          const SizedBox(height: InfernalSpacing.lg),
          const Text(
            'YOUR OWN SHOP-TAGGED ITEMS',
            style: TextStyle(
              color: InfernalColors.textMuted,
              fontSize: 11,
              letterSpacing: 1.4,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          _buildSupplyGrid(
            context,
            _filterItems(ownShopTagged),
            isShopAdmin: isShopAdmin,
          ),
        ],
      ],
    );
  }

  Widget _buildHostSupplyGrid(List<HostSharedSupplyItem> items) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 270,
        mainAxisSpacing: InfernalSpacing.md,
        crossAxisSpacing: InfernalSpacing.md,
        mainAxisExtent: 224,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        final isOut = !item.inStock;
        final isLow = item.inStock && item.lowStock;
        final statusColor = isOut
            ? InfernalColors.error
            : (isLow ? InfernalColors.gold : InfernalColors.success);
        final statusText = isOut
            ? 'OUT OF STOCK'
            : (isLow ? 'LOW STOCK' : 'IN STOCK');
        final summary = formatInventorySpecSummary(
          brand: item.brand,
          subcategory: item.subcategory,
          attributes: item.attributes,
        );

        return NeonPlate(
          key: ValueKey('host-supply-${item.id}'),
          color: statusColor,
          child: Padding(
            padding: const EdgeInsets.all(InfernalSpacing.sm),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  isOut
                      ? Icons.remove_shopping_cart_outlined
                      : Icons.storefront_outlined,
                  color: statusColor,
                  size: 26,
                ),
                const SizedBox(height: InfernalSpacing.xs),
                Text(
                  item.name.toUpperCase(),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  item.category,
                  style: const TextStyle(
                    color: InfernalColors.textMuted,
                    fontSize: 11,
                  ),
                ),
                if (summary.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    summary,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: InfernalColors.textSecondary,
                      fontSize: 10,
                    ),
                  ),
                ],
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(InfernalRadius.pill),
                  ),
                  child: Text(
                    statusText,
                    style: TextStyle(
                      color: statusColor,
                      fontWeight: FontWeight.bold,
                      fontSize: 10,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildEmptyState(
    bool noItemsAtAll, {
    bool isIndependent = false,
    bool isHostCatalog = false,
  }) {
    final title = noItemsAtAll
        ? (isHostCatalog
              ? 'NO SHARED SHOP ITEMS YET'
              : (isIndependent ? 'NO PERSONAL SUPPLIES YET' : 'NO SUPPLIES YET'))
        : 'NO MATCHING SUPPLIES';
    final subtitle = noItemsAtAll
        ? (isHostCatalog
              ? 'Your host shop has not posted items in their supplied categories yet.'
              : (isIndependent
                    ? 'Track needles, ink, gloves, and gear the shop does not provide.'
                    : 'Add needles, ink, gloves, and other studio supplies to track stock.'))
        : 'Try another category filter or search term.';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: InfernalSpacing.xxl),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.inventory_2_outlined,
              size: 56,
              color: InfernalColors.textMuted,
            ),
            const SizedBox(height: InfernalSpacing.md),
            Text(
              title,
              style: const TextStyle(
                color: InfernalColors.textPrimary,
                letterSpacing: 2,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: InfernalSpacing.xs),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(color: InfernalColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSupplyGrid(
    BuildContext context,
    List<domain.InventoryItem> items, {
    required bool isShopAdmin,
  }) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 270,
        mainAxisSpacing: InfernalSpacing.md,
        crossAxisSpacing: InfernalSpacing.md,
        mainAxisExtent: 264,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        final isLow = item.stockQuantity <= item.minimumQuantity;
        final isExpiring = isExpiringSoon(item.expiresAt);
        final isExpired = isExpiredDate(item.expiresAt);
        final summary = formatInventorySpecSummary(
          brand: item.brand,
          subcategory: item.subcategory,
          attributes: item.attributes,
        );
        final hasReorderUrl =
            isShopAdmin &&
            item.reorderUrl != null &&
            item.reorderUrl!.trim().isNotEmpty;
        final plateColor = isLow
            ? InfernalColors.error
            : (isExpired
                  ? InfernalColors.error
                  : (isExpiring ? InfernalColors.gold : InfernalColors.arcane));

        return NeonPlate(
          color: plateColor,
          child: InkWell(
            onTap: isShopAdmin
                ? () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => InventoryFormPage(item: item),
                    ),
                  )
                : null,
            onLongPress: isShopAdmin
                ? () => _confirmDeletion(context, item)
                : null,
            child: Padding(
              padding: const EdgeInsets.all(InfernalSpacing.sm),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      if (isExpiring)
                        _smallBadge(
                          isExpired
                              ? 'EXPIRED ${_formatDate(item.expiresAt!)}'
                              : 'EXP ${_formatDate(item.expiresAt!)}',
                          isExpired
                              ? InfernalColors.error
                              : InfernalColors.gold,
                        )
                      else
                        const SizedBox.shrink(),
                      if (hasReorderUrl)
                        IconButton(
                          key: ValueKey('inventory-reorder-${item.id}'),
                          tooltip: 'Open reorder link',
                          padding: EdgeInsets.zero,
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints.tightFor(
                            width: 24,
                            height: 24,
                          ),
                          icon: const Icon(
                            Icons.open_in_new,
                            size: 15,
                            color: InfernalColors.arcane,
                          ),
                          onPressed: () =>
                              _openReorderLink(item.reorderUrl!.trim()),
                        ),
                    ],
                  ),
                  Icon(
                    isLow
                        ? Icons.warning_amber_rounded
                        : Icons.inventory_2_outlined,
                    color: plateColor,
                    size: 26,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    item.name.toUpperCase(),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: InfernalColors.textPrimary,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.category,
                    style: const TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 11,
                    ),
                  ),
                  if (summary.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      summary,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: InfernalColors.textSecondary,
                        fontSize: 10,
                      ),
                    ),
                  ],
                  if (isShopAdmin && item.unitCost != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      '\$${item.unitCost!.toStringAsFixed(2)} / ${item.unit}',
                      style: const TextStyle(
                        color: InfernalColors.gold,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ] else if (item.supplier != null &&
                      item.supplier!.trim().isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      item.supplier!.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: InfernalColors.textSecondary,
                        fontSize: 10,
                      ),
                    ),
                  ],
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: (isLow
                              ? InfernalColors.error
                              : InfernalColors.arcane)
                          .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(InfernalRadius.pill),
                    ),
                    child: Text(
                      isLow
                          ? 'LOW · ${item.stockQuantity} ${item.unit}'
                          : '${item.stockQuantity} ${item.unit}',
                      style: TextStyle(
                        color: isLow
                            ? InfernalColors.error
                            : InfernalColors.arcane,
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _smallBadge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 9,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.4,
        ),
      ),
    );
  }

  void _confirmDeletion(BuildContext context, domain.InventoryItem item) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text('DELETE ITEM?'),
        content: Text('Remove ${item.name} from inventory?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('CANCEL'),
          ),
          TextButton(
            onPressed: () async {
              await ref
                  .read(inventoryActionsProvider.notifier)
                  .deleteItem(item.id);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text(
              'DELETE',
              style: TextStyle(color: InfernalColors.error),
            ),
          ),
        ],
      ),
    );
  }
}
