import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/util/error_message_helper.dart';
import '../../data/settings_provider.dart';

String formatCleanNumber(double? value) {
  if (value == null) return '';
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toString();
}

/// Self-contained Pricing Config dialog exposing tattoo, piercing, and tax fields.
class PricingDialog extends ConsumerStatefulWidget {
  const PricingDialog({
    super.key,
    required this.settings,
    required this.canEdit,
  });

  final ShopSettings? settings;
  final bool canEdit;

  @override
  ConsumerState<PricingDialog> createState() => _PricingDialogState();
}

class _PricingDialogState extends ConsumerState<PricingDialog> {
  final _formKey = GlobalKey<FormState>();
  final _tattooCtrl = TextEditingController();
  final _minCtrl = TextEditingController();
  final _piercingSingleCtrl = TextEditingController();
  final _piercingMultiCtrl = TextEditingController();
  final _taxRateCtrl = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final s = widget.settings;
    _tattooCtrl.text = formatCleanNumber(s?.tattooPerHour);
    _minCtrl.text = formatCleanNumber(s?.shopMinimumRate);
    _piercingSingleCtrl.text = formatCleanNumber(s?.piercingSingle);
    _piercingMultiCtrl.text = formatCleanNumber(s?.piercingMulti);
    final taxPct = s != null ? (s.taxRate * 100.0) : null;
    _taxRateCtrl.text = taxPct != null
        ? (taxPct == taxPct.roundToDouble()
              ? taxPct.toInt().toString()
              : taxPct.toStringAsFixed(2))
        : '';
  }

  @override
  void dispose() {
    _tattooCtrl.dispose();
    _minCtrl.dispose();
    _piercingSingleCtrl.dispose();
    _piercingMultiCtrl.dispose();
    _taxRateCtrl.dispose();
    super.dispose();
  }

  String? _validateNonNegative(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return null;
    final parsed = double.tryParse(trimmed);
    if (parsed == null || parsed < 0) return 'Enter 0 or more';
    return null;
  }

  String? _validateTaxPct(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return null;
    final parsed = double.tryParse(trimmed);
    if (parsed == null || parsed < 0 || parsed > 100) {
      return 'Enter 0 to 100';
    }
    return null;
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final taxPct = double.tryParse(_taxRateCtrl.text.trim());
    try {
      await ref.read(localSettingsServiceProvider).updatePricing(
            tattooPerHour: double.tryParse(_tattooCtrl.text.trim()),
            shopMinimumRate: double.tryParse(_minCtrl.text.trim()),
            piercingSingle: double.tryParse(_piercingSingleCtrl.text.trim()),
            piercingMulti: double.tryParse(_piercingMultiCtrl.text.trim()),
            taxRate: taxPct != null ? taxPct / 100.0 : null,
          );
      if (!mounted) return;
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text('Could not save pricing: ${friendlyErrorMessage(e)}'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final canEdit = widget.canEdit;
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: Text(
        canEdit ? 'PRICING CONFIG' : 'PRICING CONFIG (READ-ONLY)',
        style: const TextStyle(letterSpacing: 2, fontWeight: FontWeight.bold),
      ),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _tattooCtrl,
                readOnly: !canEdit,
                decoration: const InputDecoration(
                  labelText: 'Tattoo Hourly Rate',
                  prefixText: '\$ ',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: _validateNonNegative,
              ),
              const SizedBox(height: InfernalSpacing.md),
              TextFormField(
                controller: _minCtrl,
                readOnly: !canEdit,
                decoration: const InputDecoration(
                  labelText: 'Shop Minimum',
                  prefixText: '\$ ',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: _validateNonNegative,
              ),
              const SizedBox(height: InfernalSpacing.md),
              TextFormField(
                controller: _piercingSingleCtrl,
                readOnly: !canEdit,
                decoration: const InputDecoration(
                  labelText: 'Single Piercing',
                  prefixText: '\$ ',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: _validateNonNegative,
              ),
              const SizedBox(height: InfernalSpacing.md),
              TextFormField(
                controller: _piercingMultiCtrl,
                readOnly: !canEdit,
                decoration: const InputDecoration(
                  labelText: 'Multi Piercing',
                  prefixText: '\$ ',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: _validateNonNegative,
              ),
              const SizedBox(height: InfernalSpacing.md),
              TextFormField(
                controller: _taxRateCtrl,
                readOnly: !canEdit,
                decoration: const InputDecoration(
                  labelText: 'Tax Rate (%)',
                  suffixText: '%',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: _validateTaxPct,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(canEdit ? 'CANCEL' : 'CLOSE'),
        ),
        if (canEdit)
          ElevatedButton(
            onPressed: _saving ? null : _save,
            child: const Text('SAVE'),
          ),
      ],
    );
  }
}
