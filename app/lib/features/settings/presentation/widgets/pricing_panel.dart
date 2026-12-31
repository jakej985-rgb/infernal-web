import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/presentation/widgets/neon_plate.dart';
import '../../data/settings_provider.dart';

/// Inline editor for studio hourly rates and shop minimums.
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
  final _tattooCtrl = TextEditingController();
  final _minCtrl = TextEditingController();
  String? _hydratedKey;
  bool _saving = false;

  @override
  void dispose() {
    _tattooCtrl.dispose();
    _minCtrl.dispose();
    super.dispose();
  }

  void _syncFromSettings() {
    final s = widget.settings;
    final key = '${s?.tattooPerHour}|${s?.shopMinimumRate}';
    if (_hydratedKey == key) return;
    _hydratedKey = key;
    _tattooCtrl.text = s?.tattooPerHour.toString() ?? '';
    _minCtrl.text = s?.shopMinimumRate.toString() ?? '';
  }

  Future<void> _save() async {
    if (!widget.canEdit) return;
    setState(() => _saving = true);
    try {
      await ref.read(localSettingsServiceProvider).updatePricing(
            tattooPerHour: double.tryParse(_tattooCtrl.text.trim()),
            shopMinimumRate: double.tryParse(_minCtrl.text.trim()),
          );
      if (!mounted) return;
      _hydratedKey =
          '${double.tryParse(_tattooCtrl.text.trim())}|${double.tryParse(_minCtrl.text.trim())}';
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text('Pricing settings saved.'),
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
          TextField(
            controller: _tattooCtrl,
            readOnly: !widget.canEdit,
            decoration: const InputDecoration(
              labelText: 'Tattoo Hourly Rate',
              prefixText: '\$ ',
            ),
            keyboardType: TextInputType.number,
            style: const TextStyle(color: InfernalColors.textPrimary),
          ),
          const SizedBox(height: InfernalSpacing.md),
          TextField(
            controller: _minCtrl,
            readOnly: !widget.canEdit,
            decoration: const InputDecoration(
              labelText: 'Shop Minimum',
              prefixText: '\$ ',
            ),
            keyboardType: TextInputType.number,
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
    );
  }
}
