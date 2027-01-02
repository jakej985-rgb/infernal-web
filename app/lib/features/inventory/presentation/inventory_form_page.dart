import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/inventory.dart' as domain;
import '../../../shared/presentation/labels/infernal_labels.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/error_message_helper.dart';
import '../data/inventory_provider.dart';
import '../domain/inventory_categories.dart';

class InventoryFormPage extends ConsumerStatefulWidget {
  final domain.InventoryItem? item;
  final String? initialCategory;
  final String? initialSubcategory;
  final String? initialSuppliedBy;

  const InventoryFormPage({
    super.key,
    this.item,
    this.initialCategory,
    this.initialSubcategory,
    this.initialSuppliedBy,
  });

  @override
  ConsumerState<InventoryFormPage> createState() => _InventoryFormPageState();
}

class _InventoryFormPageState extends ConsumerState<InventoryFormPage> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _nameController;
  late TextEditingController _brandController;
  late TextEditingController _categoryController;
  late TextEditingController _subcategoryController;
  late TextEditingController _stockController;
  late TextEditingController _minStockController;
  late TextEditingController _unitController;
  late TextEditingController _supplierController;
  late TextEditingController _lotController;
  late TextEditingController _unitCostController;
  late TextEditingController _reorderUrlController;
  late TextEditingController _notesController;
  final Map<String, TextEditingController> _attrControllers = {};

  late String _suppliedBy;
  DateTime? _expiresAt;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    final defaultSuppliedBy =
        item?.suppliedBy ??
        (widget.initialSuppliedBy == 'independent' ? 'independent' : 'shop');
    _suppliedBy = defaultSuppliedBy == 'independent' ? 'independent' : 'shop';

    _nameController = TextEditingController(text: item?.name ?? '');
    _brandController = TextEditingController(text: item?.brand ?? '');
    _categoryController = TextEditingController(
      text: item?.category ?? widget.initialCategory ?? kInventoryCategories.first,
    );
    _subcategoryController = TextEditingController(
      text: item?.subcategory ?? widget.initialSubcategory ?? '',
    );
    _stockController = TextEditingController(
      text: item?.stockQuantity.toString() ?? '0',
    );
    _minStockController = TextEditingController(
      text: item?.minimumQuantity.toString() ?? '0',
    );
    _unitController = TextEditingController(text: item?.unit ?? 'pcs');
    _supplierController = TextEditingController(text: item?.supplier ?? '');
    _lotController = TextEditingController(text: item?.lotNumber ?? '');
    _unitCostController = TextEditingController(
      text: item?.unitCost != null ? item!.unitCost!.toStringAsFixed(2) : '',
    );
    _reorderUrlController = TextEditingController(text: item?.reorderUrl ?? '');
    _notesController = TextEditingController(text: item?.notes ?? '');
    _expiresAt = item?.expiresAt;

    if (item != null) {
      for (final entry in item.attributes.entries) {
        _attrControllers[entry.key] = TextEditingController(text: entry.value);
      }
    }
  }

  TextEditingController _attrControllerFor(String key) {
    return _attrControllers.putIfAbsent(key, TextEditingController.new);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _brandController.dispose();
    _categoryController.dispose();
    _subcategoryController.dispose();
    _stockController.dispose();
    _minStockController.dispose();
    _unitController.dispose();
    _supplierController.dispose();
    _lotController.dispose();
    _unitCostController.dispose();
    _reorderUrlController.dispose();
    _notesController.dispose();
    for (final ctrl in _attrControllers.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  String? _optText(String raw) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  String _formatDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<void> _pickExpiryDate() async {
    final initial = _expiresAt ?? DateTime.now().add(const Duration(days: 180));
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2045),
    );
    if (!mounted || picked == null) return;
    setState(() => _expiresAt = picked);
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    final name = _nameController.text.trim();
    final category = _categoryController.text.trim();
    final spec = categorySpecFor(category);
    final attributes = <String, String>{};
    for (final attr in spec.attributes) {
      final val = _attrControllers[attr.key]?.text.trim() ?? '';
      if (val.isNotEmpty) {
        attributes[attr.key] = val;
      }
    }

    final stock = double.tryParse(_stockController.text.trim()) ?? 0.0;
    final minStock = double.tryParse(_minStockController.text.trim()) ?? 0.0;
    final unitCostRaw = _unitCostController.text.trim();
    final unitCost = unitCostRaw.isEmpty ? null : double.tryParse(unitCostRaw);
    final unit = _unitController.text.trim();
    final supplier = _optText(_supplierController.text);
    final brand = _optText(_brandController.text);
    final subcategory = _optText(_subcategoryController.text);
    final lotNumber = _optText(_lotController.text);
    final reorderUrl = _optText(_reorderUrlController.text);
    final notes = _optText(_notesController.text);

    try {
      if (widget.item == null) {
        final item = domain.InventoryItem(
          id: 0,
          name: name,
          category: category,
          subcategory: subcategory,
          brand: brand,
          attributes: attributes,
          suppliedBy: _suppliedBy,
          lotNumber: lotNumber,
          expiresAt: _expiresAt,
          unitCost: unitCost,
          notes: notes,
          reorderUrl: reorderUrl,
          stockQuantity: stock,
          minimumQuantity: minStock,
          unit: unit,
          supplier: supplier,
          lastOrderedAt: null,
          updatedAt: DateTime.now(),
        );
        await ref.read(inventoryServiceProvider.notifier).addItem(item);
      } else {
        final updatedItem = widget.item!.copyWith(
          name: name,
          category: category,
          subcategory: subcategory,
          brand: brand,
          attributes: attributes,
          suppliedBy: _suppliedBy,
          lotNumber: lotNumber,
          expiresAt: _expiresAt,
          unitCost: unitCost,
          notes: notes,
          reorderUrl: reorderUrl,
          stockQuantity: stock,
          minimumQuantity: minStock,
          unit: unit,
          supplier: supplier,
          updatedAt: DateTime.now(),
        );
        await ref
            .read(inventoryServiceProvider.notifier)
            .updateItem(updatedItem);
      }
      if (!mounted) return;
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      final msg = friendlyErrorMessage(e);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text('Could not save item: $msg'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmDelete() async {
    final item = widget.item;
    if (item == null || _saving) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text('DELETE ITEM?'),
        content: Text('Remove ${item.name} from inventory?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'DELETE',
              style: TextStyle(color: InfernalColors.error),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await ref.read(inventoryServiceProvider.notifier).deleteItem(item.id);
      if (!mounted) return;
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text('Could not delete item: ${friendlyErrorMessage(e)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final useInfernal = ref.watch(labelModeProvider);
    final customLabels = ref.watch(orgLabelsProvider).value;
    final isEditing = widget.item != null;
    final activeCategory = _categoryController.text.trim();
    final spec = categorySpecFor(activeCategory);

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(
          isEditing ? 'EDIT ITEM' : 'ADD INVENTORY ITEM',
          style: const TextStyle(letterSpacing: 2),
        ),
        backgroundColor: InfernalColors.surface,
        centerTitle: false,
        actions: [
          if (isEditing)
            IconButton(
              key: const ValueKey('inventory-form-delete'),
              tooltip: 'Delete item',
              icon: const Icon(
                Icons.delete_outline,
                color: InfernalColors.error,
              ),
              onPressed: _saving ? null : _confirmDelete,
            ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(InfernalSpacing.lg),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _sectionLabel('SUPPLY OWNERSHIP'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        key: const ValueKey('inventory-form-supplied-shop'),
                        label: const Text(
                          'Shop Supplied',
                          style: TextStyle(fontSize: 12),
                        ),
                        selected: _suppliedBy == 'shop',
                        onSelected: _saving
                            ? null
                            : (_) => setState(() => _suppliedBy = 'shop'),
                      ),
                      ChoiceChip(
                        key: const ValueKey(
                          'inventory-form-supplied-independent',
                        ),
                        label: const Text(
                          'Independent / My Supplies',
                          style: TextStyle(fontSize: 12),
                        ),
                        selected: _suppliedBy == 'independent',
                        onSelected: _saving
                            ? null
                            : (_) =>
                                  setState(() => _suppliedBy = 'independent'),
                      ),
                    ],
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  _buildField(
                    AppLabels.name(useInfernal, customLabels).toUpperCase(),
                    _nameController,
                    Icons.inventory_2_outlined,
                    fieldKey: const ValueKey('inventory-form-name'),
                  ),
                  const SizedBox(height: InfernalSpacing.sm),
                  _buildField(
                    'BRAND (Optional)',
                    _brandController,
                    Icons.sell_outlined,
                    fieldKey: const ValueKey('inventory-form-brand'),
                    isRequired: false,
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  _sectionLabel('CATEGORY PRESETS'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final cat in kInventoryCategories)
                        ChoiceChip(
                          key: ValueKey('inventory-form-cat-$cat'),
                          label: Text(
                            cat,
                            style: const TextStyle(fontSize: 11),
                          ),
                          selected:
                              activeCategory.toLowerCase() == cat.toLowerCase(),
                          onSelected: (_) => setState(() {
                            if (_categoryController.text.trim().toLowerCase() !=
                                cat.toLowerCase()) {
                              _categoryController.text = cat;
                              _subcategoryController.clear();
                            }
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: InfernalSpacing.sm),
                  _buildField(
                    AppLabels.category(useInfernal, customLabels).toUpperCase(),
                    _categoryController,
                    Icons.category_outlined,
                    fieldKey: const ValueKey('inventory-form-category'),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  _sectionLabel('SUBCATEGORY & TYPE'),
                  if (spec.subcategories.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final sub in spec.subcategories)
                          ChoiceChip(
                            key: ValueKey('inventory-form-subcat-$sub'),
                            label: Text(
                              sub,
                              style: const TextStyle(fontSize: 11),
                            ),
                            selected:
                                _subcategoryController.text
                                    .trim()
                                    .toLowerCase() ==
                                sub.toLowerCase(),
                            onSelected: (selected) => setState(() {
                              _subcategoryController.text = selected ? sub : '';
                            }),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: InfernalSpacing.sm),
                  _buildField(
                    'SUBCATEGORY (Optional)',
                    _subcategoryController,
                    Icons.label_outline,
                    fieldKey: const ValueKey('inventory-form-subcategory'),
                    isRequired: false,
                    onChanged: (_) => setState(() {}),
                  ),
                  if (spec.attributes.isNotEmpty) ...[
                    const SizedBox(height: InfernalSpacing.md),
                    _sectionLabel('SPECS & ATTRIBUTES'),
                    const SizedBox(height: 6),
                    for (final attr in spec.attributes) ...[
                      _buildAttributeField(attr),
                      const SizedBox(height: InfernalSpacing.sm),
                    ],
                  ],
                  const SizedBox(height: InfernalSpacing.sm),
                  Row(
                    children: [
                      Expanded(
                        child: _buildField(
                          'STOCK LEVEL',
                          _stockController,
                          Icons.numbers,
                          fieldKey: const ValueKey('inventory-form-stock'),
                          isNumber: true,
                        ),
                      ),
                      const SizedBox(width: InfernalSpacing.md),
                      Expanded(
                        child: _buildField(
                          'UNIT (oz, pcs, box)',
                          _unitController,
                          Icons.straighten,
                          fieldKey: const ValueKey('inventory-form-unit'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: InfernalSpacing.sm),
                  _buildField(
                    'MINIMUM LEVEL (Low Stock Warning)',
                    _minStockController,
                    Icons.warning_amber_rounded,
                    fieldKey: const ValueKey('inventory-form-min-stock'),
                    isNumber: true,
                  ),
                  const SizedBox(height: InfernalSpacing.sm),
                  _buildField(
                    'SUPPLIER (Optional)',
                    _supplierController,
                    Icons.business_outlined,
                    fieldKey: const ValueKey('inventory-form-supplier'),
                    isRequired: false,
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  Row(
                    children: [
                      _sectionLabel('LOT & EXPIRATION'),
                      if (spec.emphasizeLotExpiry) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: InfernalColors.gold.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: InfernalColors.gold.withValues(alpha: 0.5),
                            ),
                          ),
                          child: const Text(
                            'RECOMMENDED',
                            style: TextStyle(
                              color: InfernalColors.gold,
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: _buildField(
                          'LOT NUMBER (Optional)',
                          _lotController,
                          Icons.qr_code_2_outlined,
                          fieldKey: const ValueKey('inventory-form-lot'),
                          isRequired: false,
                          plateColor: spec.emphasizeLotExpiry
                              ? InfernalColors.gold
                              : InfernalColors.arcane,
                        ),
                      ),
                      const SizedBox(width: InfernalSpacing.md),
                      Expanded(
                        child: _buildExpiryPicker(spec.emphasizeLotExpiry),
                      ),
                    ],
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  _sectionLabel('COST, REORDER & NOTES'),
                  const SizedBox(height: 6),
                  _buildField(
                    'UNIT COST (\$ — Admin Only)',
                    _unitCostController,
                    Icons.attach_money,
                    fieldKey: const ValueKey('inventory-form-unit-cost'),
                    isNumber: true,
                    isRequired: false,
                    validator: (value) {
                      final raw = value?.trim() ?? '';
                      if (raw.isEmpty) return null;
                      final parsed = double.tryParse(raw);
                      if (parsed == null || parsed < 0) {
                        return 'Enter a valid amount (0 or higher)';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: InfernalSpacing.sm),
                  _buildField(
                    'REORDER LINK (https://, Optional)',
                    _reorderUrlController,
                    Icons.link,
                    fieldKey: const ValueKey('inventory-form-reorder-url'),
                    isRequired: false,
                    validator: (value) {
                      final raw = value?.trim() ?? '';
                      if (raw.isEmpty) return null;
                      if (raw.length > 500) {
                        return 'URL must be 500 characters or fewer';
                      }
                      if (!kInventoryReorderUrlPattern.hasMatch(raw)) {
                        return 'Enter a valid https:// URL';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: InfernalSpacing.sm),
                  _buildField(
                    'NOTES (Optional)',
                    _notesController,
                    Icons.notes_outlined,
                    fieldKey: const ValueKey('inventory-form-notes'),
                    isRequired: false,
                    maxLines: 3,
                    maxLength: 1000,
                  ),
                  const SizedBox(height: InfernalSpacing.xl),
                  SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: ElevatedButton(
                      key: const ValueKey('inventory-form-save'),
                      onPressed: _saving ? null : _save,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: InfernalColors.blood,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            InfernalRadius.md,
                          ),
                        ),
                      ),
                      child: _saving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(isEditing ? 'SAVE CHANGES' : 'ADD ITEM'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionLabel(String text) {
    return Text(
      text,
      style: const TextStyle(
        color: InfernalColors.textMuted,
        fontSize: 11,
        letterSpacing: 1.4,
        fontWeight: FontWeight.bold,
      ),
    );
  }

  Widget _buildAttributeField(InventoryAttributeSpec attr) {
    final ctrl = _attrControllerFor(attr.key);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (attr.presets.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final preset in attr.presets)
                ChoiceChip(
                  key: ValueKey('inventory-form-attr-${attr.key}-$preset'),
                  label: Text(preset, style: const TextStyle(fontSize: 11)),
                  visualDensity: VisualDensity.compact,
                  selected: ctrl.text.trim().toLowerCase() ==
                      preset.toLowerCase(),
                  onSelected: (selected) => setState(() {
                    ctrl.text = selected ? preset : '';
                  }),
                ),
            ],
          ),
          const SizedBox(height: 4),
        ],
        _buildField(
          attr.label.toUpperCase(),
          ctrl,
          Icons.tune,
          fieldKey: ValueKey('inventory-form-attr-${attr.key}'),
          hintText: attr.hint,
          isRequired: false,
          onChanged: attr.presets.isNotEmpty ? (_) => setState(() {}) : null,
        ),
      ],
    );
  }

  Widget _buildExpiryPicker(bool emphasize) {
    final hasExpiry = _expiresAt != null;
    final expiring = isExpiringSoon(_expiresAt);
    final plateColor = expiring
        ? InfernalColors.error
        : (emphasize ? InfernalColors.gold : InfernalColors.arcane);
    return NeonPlate(
      color: plateColor,
      padding: const EdgeInsets.symmetric(
        horizontal: InfernalSpacing.md,
        vertical: 10,
      ),
      child: Row(
        children: [
          Icon(Icons.event_outlined, color: plateColor, size: 20),
          const SizedBox(width: InfernalSpacing.sm),
          Expanded(
            child: InkWell(
              key: const ValueKey('inventory-form-expires-picker'),
              onTap: _pickExpiryDate,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'EXPIRES (Optional)',
                    style: TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 10,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    hasExpiry ? _formatDate(_expiresAt!) : 'Select date',
                    style: TextStyle(
                      color: hasExpiry
                          ? InfernalColors.textPrimary
                          : InfernalColors.textMuted,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (hasExpiry)
            IconButton(
              key: const ValueKey('inventory-form-expires-clear'),
              icon: const Icon(Icons.close, size: 16),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              onPressed: () => setState(() => _expiresAt = null),
            ),
        ],
      ),
    );
  }

  Widget _buildField(
    String label,
    TextEditingController controller,
    IconData icon, {
    Key? fieldKey,
    String? hintText,
    bool isNumber = false,
    bool isRequired = true,
    int maxLines = 1,
    int? maxLength,
    Color plateColor = InfernalColors.arcane,
    ValueChanged<String>? onChanged,
    FormFieldValidator<String>? validator,
  }) {
    return NeonPlate(
      color: plateColor,
      padding: const EdgeInsets.symmetric(
        horizontal: InfernalSpacing.md,
        vertical: 4,
      ),
      child: TextFormField(
        key: fieldKey,
        controller: controller,
        maxLines: maxLines,
        maxLength: maxLength,
        onChanged: onChanged,
        keyboardType: isNumber
            ? const TextInputType.numberWithOptions(decimal: true)
            : (maxLines > 1 ? TextInputType.multiline : TextInputType.text),
        style: const TextStyle(color: InfernalColors.textPrimary),
        decoration: InputDecoration(
          labelText: label,
          hintText: hintText,
          labelStyle: const TextStyle(
            color: InfernalColors.textMuted,
            fontSize: 12,
          ),
          icon: Icon(icon, color: InfernalColors.blood),
          border: InputBorder.none,
          counterStyle: const TextStyle(
            color: InfernalColors.textMuted,
            fontSize: 10,
          ),
        ),
        validator:
            validator ??
            (isRequired
                ? (value) => (value == null || value.trim().isEmpty)
                      ? 'Field cannot be empty'
                      : null
                : null),
      ),
    );
  }
}
