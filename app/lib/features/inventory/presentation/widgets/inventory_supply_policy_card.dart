import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/presentation/widgets/neon_plate.dart';
import '../../data/inventory_supply_policy_provider.dart';
import '../../domain/inventory_categories.dart';

/// Displays the host shop's supply policy to contractors/sub-shops and lets
/// shop admins declare whether the shop supplies full inventory, selected
/// categories and subcategories (e.g. Ink -> Black / Liner only), or none.
class InventorySupplyPolicyCard extends ConsumerStatefulWidget {
  const InventorySupplyPolicyCard({
    super.key,
    this.onAddUncoveredItem,
  });

  final void Function(String category, String? subcategory)? onAddUncoveredItem;

  @override
  ConsumerState<InventorySupplyPolicyCard> createState() =>
      _InventorySupplyPolicyCardState();
}

class _InventorySupplyPolicyCardState
    extends ConsumerState<InventorySupplyPolicyCard> {
  final _notesCtrl = TextEditingController();
  InventorySupplyMode _mode = InventorySupplyMode.none;
  Set<String> _categories = {};
  final Map<String, Set<String>> _subcategories = {};
  String? _hydratedKey;
  bool _saving = false;
  bool _expanded = false;

  @override
  void dispose() {
    _notesCtrl.dispose();
    super.dispose();
  }

  void _hydrate(InventorySupplyPolicyState state) {
    final subParts =
        state.suppliedSubcategories.entries
            .map((e) => '${e.key}=[${e.value.join(',')}]')
            .toList()
          ..sort();
    final key =
        '${state.orgId}|${state.mode.dbValue}|'
        '${state.suppliedCategories.join(',')}|${subParts.join(';')}|'
        '${state.notes ?? ''}';
    if (_hydratedKey == key) return;
    _hydratedKey = key;
    _mode = state.mode;
    _categories = state.suppliedCategories.toSet();
    _subcategories
      ..clear()
      ..addEntries(
        state.suppliedSubcategories.entries
            .where((e) => e.value.isNotEmpty)
            .map((e) => MapEntry(e.key, e.value.toSet())),
      );
    _notesCtrl.text = state.notes ?? '';
  }

  Map<String, List<String>> _subcategoriesPayload() {
    final payload = <String, List<String>>{};
    for (final cat in _categories) {
      final subs = _subcategories[cat];
      if (subs != null && subs.isNotEmpty) {
        payload[cat] = subs.toList()..sort();
      }
    }
    return payload;
  }

  List<String> _subcategoryOptionsFor(String category) {
    final presets = categorySpecFor(category).subcategories;
    final saved = _subcategories[category] ?? const <String>{};
    final lowerPresets = presets.map((s) => s.toLowerCase()).toSet();
    final extras =
        saved.where((s) => !lowerPresets.contains(s.toLowerCase())).toList()
          ..sort();
    return [...presets, ...extras];
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await ref.read(inventorySupplyPolicyActionsProvider).updatePolicy(
            mode: _mode,
            suppliedCategories: _mode == InventorySupplyMode.partial
                ? _categories.toList()
                : const [],
            suppliedSubcategories: _mode == InventorySupplyMode.partial
                ? _subcategoriesPayload()
                : const {},
            notes: _notesCtrl.text,
          );
      if (!mounted) return;
      _hydratedKey = null;
      ref.invalidate(inventorySupplyPolicyProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text('Supply policy saved for contractors.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text(msg),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final policyAsync = ref.watch(inventorySupplyPolicyProvider);

    return policyAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (state) {
        if (state == null) return const SizedBox.shrink();
        _hydrate(state);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (state.parentPolicy != null) ...[
              _buildParentBanner(state.parentPolicy!),
              const SizedBox(height: InfernalSpacing.sm),
            ],
            if (state.canEdit)
              _buildShopEditor(state)
            else if (state.parentPolicy == null)
              _buildReadOnlyBanner(state),
          ],
        );
      },
    );
  }

  String _coveredChipLabel(
    String category,
    Map<String, List<String>> subcategories,
  ) {
    final lower = category.trim().toLowerCase();
    for (final entry in subcategories.entries) {
      if (entry.key.trim().toLowerCase() == lower && entry.value.isNotEmpty) {
        return '$category (${entry.value.join(', ')})';
      }
    }
    return category;
  }

  Widget _buildParentBanner(ParentInventorySupplyPolicy policy) {
    final uncoveredCats = policy.mode == InventorySupplyMode.partial
        ? kInventoryCategories
            .where((c) => c != 'Other' && !policy.coversCategory(c))
            .toList()
        : const <String>[];
    final uncoveredSubs = <(String, String)>[
      if (policy.mode == InventorySupplyMode.partial)
        for (final cat in policy.suppliedCategories)
          for (final sub in policy.uncoveredSubcategoriesFor(cat)) (cat, sub),
    ];

    return NeonPlate(
      key: const ValueKey('host-supply-policy-banner'),
      color: InfernalColors.gold,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.storefront_outlined,
                color: InfernalColors.gold,
                size: 18,
              ),
              const SizedBox(width: InfernalSpacing.xs),
              Expanded(
                child: Text(
                  '${policy.parentName.toUpperCase()} SUPPLY POLICY',
                  style: const TextStyle(
                    color: InfernalColors.gold,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    letterSpacing: 1.4,
                  ),
                ),
              ),
              _modeChip(policy.mode),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            policy.mode.description,
            style: const TextStyle(
              color: InfernalColors.textSecondary,
              fontSize: 12,
            ),
          ),
          if (policy.mode == InventorySupplyMode.partial &&
              policy.suppliedCategories.isNotEmpty) ...[
            const SizedBox(height: InfernalSpacing.xs),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final cat in policy.suppliedCategories)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      _coveredChipLabel(cat, policy.suppliedSubcategories),
                      style: const TextStyle(fontSize: 11),
                    ),
                    backgroundColor: InfernalColors.surfaceElevated,
                    side: const BorderSide(color: InfernalColors.border),
                  ),
              ],
            ),
          ],
          if ((uncoveredCats.isNotEmpty || uncoveredSubs.isNotEmpty) &&
              widget.onAddUncoveredItem != null) ...[
            const SizedBox(height: InfernalSpacing.xs),
            const Text(
              'Not provided — tap to track in My Supplies:',
              style: TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 11,
              ),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final cat in uncoveredCats)
                  ActionChip(
                    key: ValueKey('track-uncovered-$cat'),
                    visualDensity: VisualDensity.compact,
                    avatar: const Icon(Icons.add, size: 14),
                    label: Text(cat, style: const TextStyle(fontSize: 11)),
                    backgroundColor: InfernalColors.surface,
                    side: BorderSide(
                      color: InfernalColors.gold.withValues(alpha: 0.45),
                    ),
                    onPressed: () => widget.onAddUncoveredItem!(cat, null),
                  ),
                for (final (cat, sub) in uncoveredSubs)
                  ActionChip(
                    key: ValueKey('track-uncovered-$cat-$sub'),
                    visualDensity: VisualDensity.compact,
                    avatar: const Icon(Icons.add, size: 14),
                    label: Text(
                      '$cat: $sub',
                      style: const TextStyle(fontSize: 11),
                    ),
                    backgroundColor: InfernalColors.surface,
                    side: BorderSide(
                      color: InfernalColors.gold.withValues(alpha: 0.45),
                    ),
                    onPressed: () => widget.onAddUncoveredItem!(cat, sub),
                  ),
              ],
            ),
          ] else if (policy.mode == InventorySupplyMode.none &&
              widget.onAddUncoveredItem != null) ...[
            const SizedBox(height: InfernalSpacing.xs),
            ActionChip(
              key: const ValueKey('track-uncovered-default'),
              visualDensity: VisualDensity.compact,
              avatar: const Icon(Icons.add, size: 14),
              label: const Text(
                'Track your items in My Supplies',
                style: TextStyle(fontSize: 11),
              ),
              backgroundColor: InfernalColors.surface,
              side: BorderSide(
                color: InfernalColors.gold.withValues(alpha: 0.45),
              ),
              onPressed: () =>
                  widget.onAddUncoveredItem!(kInventoryCategories.first, null),
            ),
          ],
          if (policy.notes != null) ...[
            const SizedBox(height: InfernalSpacing.xs),
            Text(
              policy.notes!,
              style: const TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 12,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildReadOnlyBanner(InventorySupplyPolicyState state) {
    return NeonPlate(
      key: const ValueKey('shop-supply-policy-readonly'),
      color: InfernalColors.arcane,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.info_outline,
                color: InfernalColors.arcane,
                size: 18,
              ),
              const SizedBox(width: InfernalSpacing.xs),
              const Expanded(
                child: Text(
                  'SHOP SUPPLY POLICY',
                  style: TextStyle(
                    color: InfernalColors.arcane,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    letterSpacing: 1.4,
                  ),
                ),
              ),
              _modeChip(state.mode),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            state.mode.description,
            style: const TextStyle(
              color: InfernalColors.textSecondary,
              fontSize: 12,
            ),
          ),
          if (state.mode == InventorySupplyMode.partial &&
              state.suppliedCategories.isNotEmpty) ...[
            const SizedBox(height: InfernalSpacing.xs),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final cat in state.suppliedCategories)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      _coveredChipLabel(cat, state.suppliedSubcategories),
                      style: const TextStyle(fontSize: 11),
                    ),
                    backgroundColor: InfernalColors.surfaceElevated,
                    side: const BorderSide(color: InfernalColors.border),
                  ),
              ],
            ),
          ],
          if (state.notes != null) ...[
            const SizedBox(height: InfernalSpacing.xs),
            Text(
              state.notes!,
              style: const TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 12,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSubcategoryPickers() {
    final catsWithSubcats = [
      for (final cat in kInventoryCategories)
        if (_categories.contains(cat) &&
            _subcategoryOptionsFor(cat).isNotEmpty)
          cat,
    ];
    if (catsWithSubcats.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: InfernalSpacing.sm),
        const Text(
          'Optional: narrow which subcategories the shop supplies '
          '(leave on All to cover the whole category)',
          style: TextStyle(color: InfernalColors.textSecondary, fontSize: 11),
        ),
        const SizedBox(height: 6),
        for (final cat in catsWithSubcats) _buildCategorySubcatRow(cat),
      ],
    );
  }

  Widget _buildCategorySubcatRow(String cat) {
    final options = _subcategoryOptionsFor(cat);
    final selected = _subcategories[cat] ?? const <String>{};
    final allSelected = selected.isEmpty;

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(InfernalSpacing.sm),
      decoration: BoxDecoration(
        color: InfernalColors.surface,
        borderRadius: BorderRadius.circular(InfernalRadius.sm),
        border: Border.all(color: InfernalColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                cat,
                style: const TextStyle(
                  color: InfernalColors.textPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                allSelected
                    ? 'All $cat supplied'
                    : '${selected.length} of ${options.length} supplied',
                style: TextStyle(
                  color: allSelected
                      ? InfernalColors.textMuted
                      : InfernalColors.gold,
                  fontSize: 10,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              FilterChip(
                key: ValueKey('supply-subcat-$cat-ALL'),
                visualDensity: VisualDensity.compact,
                label: const Text('All', style: TextStyle(fontSize: 10)),
                selected: allSelected,
                onSelected: _saving
                    ? null
                    : (_) => setState(() => _subcategories.remove(cat)),
              ),
              for (final sub in options)
                FilterChip(
                  key: ValueKey('supply-subcat-$cat-$sub'),
                  visualDensity: VisualDensity.compact,
                  label: Text(sub, style: const TextStyle(fontSize: 10)),
                  selected: selected.contains(sub),
                  onSelected: _saving
                      ? null
                      : (checked) => setState(() {
                            final set = _subcategories.putIfAbsent(
                              cat,
                              () => <String>{},
                            );
                            if (checked) {
                              set.add(sub);
                            } else {
                              set.remove(sub);
                              if (set.isEmpty) {
                                _subcategories.remove(cat);
                              }
                            }
                          }),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildShopEditor(InventorySupplyPolicyState state) {
    return NeonPlate(
      key: const ValueKey('shop-supply-policy-editor'),
      color: InfernalColors.gold,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              key: const ValueKey('supply-policy-expand-toggle'),
              borderRadius: BorderRadius.circular(InfernalRadius.sm),
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.assignment_outlined,
                          color: InfernalColors.gold,
                          size: 18,
                        ),
                        const SizedBox(width: InfernalSpacing.xs),
                        const Expanded(
                          child: Text(
                            'CONTRACTOR SUPPLY POLICY',
                            style: TextStyle(
                              color: InfernalColors.gold,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                              letterSpacing: 1.4,
                            ),
                          ),
                        ),
                        _modeChip(state.mode),
                        const SizedBox(width: 4),
                        Icon(
                          _expanded ? Icons.expand_less : Icons.expand_more,
                          color: InfernalColors.textMuted,
                          size: 20,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      state.mode == InventorySupplyMode.partial &&
                              state.suppliedCategories.isNotEmpty
                          ? 'Supplies: ${formatSuppliedCategoriesSummary(
                              state.suppliedCategories,
                              state.suppliedSubcategories,
                            )}'
                          : state.mode.description,
                      style: const TextStyle(
                        color: InfernalColors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_expanded) ...[
            const SizedBox(height: InfernalSpacing.sm),
            Wrap(
              spacing: InfernalSpacing.xs,
              runSpacing: InfernalSpacing.xs,
              children: [
                for (final mode in InventorySupplyMode.values)
                  ChoiceChip(
                    key: ValueKey('supply-mode-${mode.dbValue}'),
                    label: Text(
                      mode.label,
                      style: const TextStyle(fontSize: 12),
                    ),
                    selected: _mode == mode,
                    onSelected: _saving
                        ? null
                        : (_) => setState(() => _mode = mode),
                  ),
              ],
            ),
            if (_mode == InventorySupplyMode.partial) ...[
              const SizedBox(height: InfernalSpacing.sm),
              const Text(
                'Which categories does the shop stock for contractors?',
                style: TextStyle(
                  color: InfernalColors.textSecondary,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final cat in kInventoryCategories)
                    FilterChip(
                      key: ValueKey('supply-cat-$cat'),
                      label: Text(cat, style: const TextStyle(fontSize: 11)),
                      selected: _categories.contains(cat),
                      onSelected: _saving
                          ? null
                          : (selected) => setState(() {
                                if (selected) {
                                  _categories.add(cat);
                                } else {
                                  _categories.remove(cat);
                                  _subcategories.remove(cat);
                                }
                              }),
                    ),
                ],
              ),
              _buildSubcategoryPickers(),
            ],
            const SizedBox(height: InfernalSpacing.sm),
            TextField(
              key: const ValueKey('supply-policy-notes'),
              controller: _notesCtrl,
              maxLines: 2,
              maxLength: 500,
              style: const TextStyle(
                color: InfernalColors.textPrimary,
                fontSize: 13,
              ),
              decoration: const InputDecoration(
                labelText: 'Supply notes for contractors (optional)',
                hintText:
                    'e.g. Black ink & gloves in back cabinet; bring color ink.',
                labelStyle: TextStyle(fontSize: 12),
              ),
            ),
            const SizedBox(height: InfernalSpacing.sm),
            Align(
              alignment: Alignment.centerRight,
              child: ElevatedButton.icon(
                key: const ValueKey('supply-policy-save'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: InfernalColors.gold,
                  foregroundColor: Colors.black,
                ),
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.black,
                        ),
                      )
                    : const Icon(Icons.save_outlined, size: 16),
                label: const Text(
                  'SAVE POLICY',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _modeChip(InventorySupplyMode mode) {
    final color = switch (mode) {
      InventorySupplyMode.full => InfernalColors.success,
      InventorySupplyMode.partial => InfernalColors.gold,
      InventorySupplyMode.none => InfernalColors.textMuted,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        mode.label.toUpperCase(),
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}
