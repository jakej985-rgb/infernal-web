import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/inventory.dart' as domain;
import '../../../shared/presentation/labels/infernal_labels.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../data/inventory_provider.dart';
import '../domain/inventory_categories.dart';

class InventoryFormPage extends ConsumerStatefulWidget {
  final domain.InventoryItem? item;

  const InventoryFormPage({super.key, this.item});

  @override
  ConsumerState<InventoryFormPage> createState() => _InventoryFormPageState();
}

class _InventoryFormPageState extends ConsumerState<InventoryFormPage> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _nameController;
  late TextEditingController _categoryController;
  late TextEditingController _stockController;
  late TextEditingController _minStockController;
  late TextEditingController _unitController;
  late TextEditingController _supplierController;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.item?.name ?? '');
    _categoryController = TextEditingController(
      text: widget.item?.category ?? kInventoryCategories.first,
    );
    _stockController = TextEditingController(
      text: widget.item?.stockQuantity.toString() ?? '0',
    );
    _minStockController = TextEditingController(
      text: widget.item?.minimumQuantity.toString() ?? '0',
    );
    _unitController = TextEditingController(text: widget.item?.unit ?? 'pcs');
    _supplierController = TextEditingController(
      text: widget.item?.supplier ?? '',
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _categoryController.dispose();
    _stockController.dispose();
    _minStockController.dispose();
    _unitController.dispose();
    _supplierController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final name = _nameController.text.trim();
    final category = _categoryController.text.trim();
    final stock = double.tryParse(_stockController.text.trim()) ?? 0.0;
    final minStock = double.tryParse(_minStockController.text.trim()) ?? 0.0;
    final unit = _unitController.text.trim();
    final supplier = _supplierController.text.trim().isEmpty
        ? null
        : _supplierController.text.trim();

    if (widget.item == null) {
      final item = domain.InventoryItem(
        id: 0,
        name: name,
        category: category,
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

    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final useInfernal = ref.watch(labelModeProvider);
    final customLabels = ref.watch(orgLabelsProvider).value;
    final isEditing = widget.item != null;
    final activeCategory = _categoryController.text.trim();

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(
          isEditing ? 'EDIT ITEM' : 'ADD INVENTORY ITEM',
          style: const TextStyle(letterSpacing: 2),
        ),
        backgroundColor: InfernalColors.surface,
        centerTitle: false,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(InfernalSpacing.lg),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildField(
                AppLabels.name(useInfernal, customLabels).toUpperCase(),
                _nameController,
                Icons.inventory_2_outlined,
              ),
              const SizedBox(height: InfernalSpacing.md),
              const Text(
                'CATEGORY PRESETS',
                style: TextStyle(
                  color: InfernalColors.textMuted,
                  fontSize: 11,
                  letterSpacing: 1.4,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final cat in kInventoryCategories)
                    ChoiceChip(
                      key: ValueKey('inventory-form-cat-$cat'),
                      label: Text(cat, style: const TextStyle(fontSize: 11)),
                      selected:
                          activeCategory.toLowerCase() == cat.toLowerCase(),
                      onSelected: (_) => setState(() {
                        _categoryController.text = cat;
                      }),
                    ),
                ],
              ),
              const SizedBox(height: InfernalSpacing.sm),
              _buildField(
                AppLabels.category(useInfernal, customLabels).toUpperCase(),
                _categoryController,
                Icons.category_outlined,
              ),
              const SizedBox(height: InfernalSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: _buildField(
                      'STOCK LEVEL',
                      _stockController,
                      Icons.numbers,
                      isNumber: true,
                    ),
                  ),
                  const SizedBox(width: InfernalSpacing.md),
                  Expanded(
                    child: _buildField(
                      'UNIT (oz, pcs, box)',
                      _unitController,
                      Icons.straighten,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: InfernalSpacing.md),
              _buildField(
                'MINIMUM LEVEL (Low Stock Warning)',
                _minStockController,
                Icons.warning_amber_rounded,
                isNumber: true,
              ),
              const SizedBox(height: InfernalSpacing.md),
              _buildField(
                'SUPPLIER (Optional)',
                _supplierController,
                Icons.business_outlined,
                isRequired: false,
              ),
              const SizedBox(height: InfernalSpacing.xl),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton(
                  onPressed: _save,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: InfernalColors.blood,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(InfernalRadius.md),
                    ),
                  ),
                  child: Text(isEditing ? 'SAVE CHANGES' : 'ADD ITEM'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildField(
    String label,
    TextEditingController controller,
    IconData icon, {
    bool isNumber = false,
    bool isRequired = true,
  }) {
    return NeonPlate(
      color: InfernalColors.arcane,
      padding: const EdgeInsets.symmetric(
        horizontal: InfernalSpacing.md,
        vertical: 4,
      ),
      child: TextFormField(
        controller: controller,
        keyboardType: isNumber
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        style: const TextStyle(color: InfernalColors.textPrimary),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(
            color: InfernalColors.textMuted,
            fontSize: 12,
          ),
          icon: Icon(icon, color: InfernalColors.blood),
          border: InputBorder.none,
        ),
        validator: isRequired
            ? (value) =>
                (value == null || value.trim().isEmpty)
                    ? 'Field cannot be empty'
                    : null
            : null,
      ),
    );
  }
}
