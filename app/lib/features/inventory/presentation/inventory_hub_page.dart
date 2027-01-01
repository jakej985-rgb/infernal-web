import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/inventory.dart' as domain;
import '../../../shared/domain/role_permissions.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../data/inventory_provider.dart';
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
  String _selectedCategory = 'ALL'; // 'ALL', 'LOW', or category name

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
      } else if (_selectedCategory != 'ALL') {
        if (item.category.trim().toLowerCase() !=
            _selectedCategory.toLowerCase()) {
          return false;
        }
      }
      if (q.isEmpty) return true;
      return item.name.toLowerCase().contains(q) ||
          item.category.toLowerCase().contains(q) ||
          (item.supplier ?? '').toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final inventoryItemsAsync = ref.watch(inventoryItemsProvider);
    final authUser = ref.watch(authServiceProvider).value?.maybeWhen(
      authenticated: (u) => u,
      orElse: () => null,
    );
    final isShopAdmin = RolePermissions.isShopAdmin(authUser);

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: const Text(
          'INVENTORY',
          style: TextStyle(letterSpacing: 3),
        ),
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
            'Error loading inventory: $err',
            style: const TextStyle(color: InfernalColors.error),
          ),
        ),
        data: (items) {
          final filtered = _filterItems(items);
          final lowCount = items
              .where((i) => i.stockQuantity <= i.minimumQuantity)
              .length;

          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: ListView(
                padding: const EdgeInsets.all(InfernalSpacing.md),
                children: [
                  const InventorySupplyPolicyCard(),
                  const SizedBox(height: InfernalSpacing.md),
                  TextField(
                    key: const ValueKey('inventory-search-field'),
                    controller: _searchCtrl,
                    style: const TextStyle(
                      color: InfernalColors.textPrimary,
                      fontSize: 13,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Search supplies, category, or supplier...',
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
                        _categoryChip('ALL', 'All (${items.length})'),
                        const SizedBox(width: 6),
                        _categoryChip('LOW', 'Low Stock ($lowCount)'),
                        for (final cat in kInventoryCategories) ...[
                          const SizedBox(width: 6),
                          _categoryChip(cat, cat),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  if (filtered.isEmpty)
                    _buildEmptyState(items.isEmpty)
                  else
                    _buildSupplyGrid(
                      context,
                      filtered,
                      isShopAdmin: isShopAdmin,
                    ),
                ],
              ),
            ),
          );
        },
      ),
      floatingActionButton: isShopAdmin
          ? FloatingActionButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const InventoryFormPage(),
                ),
              ),
              backgroundColor: InfernalColors.blood,
              child: const Icon(Icons.add),
            )
          : null,
    );
  }

  Widget _categoryChip(String value, String label) {
    final selected = _selectedCategory == value;
    return ChoiceChip(
      key: ValueKey('inventory-filter-$value'),
      label: Text(label, style: const TextStyle(fontSize: 11)),
      selected: selected,
      visualDensity: VisualDensity.compact,
      selectedColor: InfernalColors.blood.withValues(alpha: 0.25),
      side: BorderSide(
        color: selected ? InfernalColors.blood : InfernalColors.border,
      ),
      onSelected: (_) => setState(() => _selectedCategory = value),
    );
  }

  Widget _buildEmptyState(bool noItemsAtAll) {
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
              noItemsAtAll ? 'NO SUPPLIES YET' : 'NO MATCHING SUPPLIES',
              style: const TextStyle(
                color: InfernalColors.textPrimary,
                letterSpacing: 2,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: InfernalSpacing.xs),
            Text(
              noItemsAtAll
                  ? 'Add needles, ink, gloves, and other studio supplies to track stock.'
                  : 'Try another category filter or search term.',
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
        maxCrossAxisExtent: 260,
        mainAxisSpacing: InfernalSpacing.md,
        crossAxisSpacing: InfernalSpacing.md,
        childAspectRatio: 0.92,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        final bool isLow = item.stockQuantity <= item.minimumQuantity;

        return NeonPlate(
          color: isLow ? InfernalColors.error : InfernalColors.arcane,
          child: InkWell(
            onTap: isShopAdmin
                ? () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => InventoryFormPage(item: item),
                      ),
                    )
                : null,
            onLongPress:
                isShopAdmin ? () => _confirmDeletion(context, item) : null,
            child: Padding(
              padding: const EdgeInsets.all(InfernalSpacing.sm),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    isLow
                        ? Icons.warning_amber_rounded
                        : Icons.inventory_2_outlined,
                    color: isLow ? InfernalColors.error : InfernalColors.arcane,
                    size: 30,
                  ),
                  const SizedBox(height: InfernalSpacing.sm),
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
                  if (item.supplier != null &&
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
                  .read(inventoryServiceProvider.notifier)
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
