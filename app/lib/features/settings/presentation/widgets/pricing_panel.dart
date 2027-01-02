import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/presentation/widgets/neon_plate.dart';
import '../../../../shared/util/error_message_helper.dart';
import '../../data/settings_provider.dart';
import 'pricing_dialog.dart';

/// Inline editor for studio hourly rates, minimums, piercing prices, and tax.
class PricingPanel extends ConsumerStatefulWidget {
  const PricingPanel({
    super.key,
    required this.settings,
    required this.canEdit,
  });

  final ShopSettings? settings;
  final bool canEdit;

  @override
  ConsumerState<PricingPanel> createState() => _PricingPanelState();
}

class _PricingPanelState extends ConsumerState<PricingPanel> {
  final _formKey = GlobalKey<FormState>();
  final _tattooCtrl = TextEditingController();
  final _minCtrl = TextEditingController();
  final _piercingSingleCtrl = TextEditingController();
  final _piercingMultiCtrl = TextEditingController();
  final _taxRateCtrl = TextEditingController();
  String? _hydratedKey;
  bool _saving = false;

  @override
  void dispose() {
    _tattooCtrl.dispose();
    _minCtrl.dispose();
    _piercingSingleCtrl.dispose();
    _piercingMultiCtrl.dispose();
    _taxRateCtrl.dispose();
    super.dispose();
  }

  String _formatTaxPct(double? rate) {
    if (rate == null) return '';
    final pct = rate * 100.0;
    return pct == pct.roundToDouble()
        ? pct.toInt().toString()
        : pct.toStringAsFixed(2);
  }

  void _syncFromSettings() {
    final s = widget.settings;
    final key =
        '${s?.tattooPerHour}|${s?.shopMinimumRate}|'
        '${s?.piercingSingle}|${s?.piercingMulti}|${s?.taxRate}';
    if (_hydratedKey == key) return;
    _hydratedKey = key;
    _tattooCtrl.text = formatCleanNumber(s?.tattooPerHour);
    _minCtrl.text = formatCleanNumber(s?.shopMinimumRate);
    _piercingSingleCtrl.text = formatCleanNumber(s?.piercingSingle);
    _piercingMultiCtrl.text = formatCleanNumber(s?.piercingMulti);
    _taxRateCtrl.text = _formatTaxPct(s?.taxRate);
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
    if (!widget.canEdit) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    try {
      final tattoo = double.tryParse(_tattooCtrl.text.trim());
      final min = double.tryParse(_minCtrl.text.trim());
      final pSingle = double.tryParse(_piercingSingleCtrl.text.trim());
      final pMulti = double.tryParse(_piercingMultiCtrl.text.trim());
      final taxPct = double.tryParse(_taxRateCtrl.text.trim());
      final taxRate = taxPct != null ? taxPct / 100.0 : null;
      await ref.read(localSettingsServiceProvider).updatePricing(
            tattooPerHour: tattoo,
            shopMinimumRate: min,
            piercingSingle: pSingle,
            piercingMulti: pMulti,
            taxRate: taxRate,
          );
      if (!mounted) return;
      _hydratedKey = '$tattoo|$min|$pSingle|$pMulti|$taxRate';
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text('Pricing settings saved.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text('Could not save pricing: ${friendlyErrorMessage(e)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncFromSettings();
    return NeonPlate(
      color: InfernalColors.gold,
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'PRICING CONFIG',
              style: TextStyle(
                color: InfernalColors.textPrimary,
                fontWeight: FontWeight.bold,
                fontSize: 13,
                letterSpacing: 1.5,
              ),
            ),
            const SizedBox(height: InfernalSpacing.md),
            TextFormField(
              controller: _tattooCtrl,
              readOnly: !widget.canEdit,
              decoration: const InputDecoration(
                labelText: 'Tattoo Hourly Rate',
                prefixText: '\$ ',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: _validateNonNegative,
              style: const TextStyle(color: InfernalColors.textPrimary),
            ),
            const SizedBox(height: InfernalSpacing.md),
            TextFormField(
              controller: _minCtrl,
              readOnly: !widget.canEdit,
              decoration: const InputDecoration(
                labelText: 'Shop Minimum',
                prefixText: '\$ ',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: _validateNonNegative,
              style: const TextStyle(color: InfernalColors.textPrimary),
            ),
            const SizedBox(height: InfernalSpacing.md),
            TextFormField(
              controller: _piercingSingleCtrl,
              readOnly: !widget.canEdit,
              decoration: const InputDecoration(
                labelText: 'Single Piercing',
                prefixText: '\$ ',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: _validateNonNegative,
              style: const TextStyle(color: InfernalColors.textPrimary),
            ),
            const SizedBox(height: InfernalSpacing.md),
            TextFormField(
              controller: _piercingMultiCtrl,
              readOnly: !widget.canEdit,
              decoration: const InputDecoration(
                labelText: 'Multi Piercing',
                prefixText: '\$ ',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: _validateNonNegative,
              style: const TextStyle(color: InfernalColors.textPrimary),
            ),
            const SizedBox(height: InfernalSpacing.md),
            TextFormField(
              controller: _taxRateCtrl,
              readOnly: !widget.canEdit,
              decoration: const InputDecoration(
                labelText: 'Tax Rate (%)',
                suffixText: '%',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: _validateTaxPct,
              style: const TextStyle(color: InfernalColors.textPrimary),
            ),
            if (widget.canEdit) ...[
              const SizedBox(height: InfernalSpacing.lg),
              ElevatedButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'SAVING...' : 'SAVE PRICING'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
