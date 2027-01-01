import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/presentation/widgets/neon_plate.dart';
import '../../data/settings_provider.dart';

/// Inline editor for studio booking deposit rules.
class DepositsPanel extends ConsumerStatefulWidget {
  const DepositsPanel({
    super.key,
    required this.settings,
    required this.canEdit,
  });

  final ShopSettings? settings;
  final bool canEdit;

  @override
  ConsumerState<DepositsPanel> createState() => _DepositsPanelState();
}

class _DepositsPanelState extends ConsumerState<DepositsPanel> {
  final _amountCtrl = TextEditingController();
  String _currentType = 'percentage';
  String? _hydratedKey;
  bool _saving = false;

  @override
  void dispose() {
    _amountCtrl.dispose();
    super.dispose();
  }

  void _syncFromSettings() {
    final s = widget.settings;
    final key = '${s?.depositType}|${s?.depositAmount}';
    if (_hydratedKey == key) return;
    _hydratedKey = key;
    _currentType = s?.depositType ?? 'percentage';
    _amountCtrl.text = s?.depositAmount.toString() ?? '';
  }

  Future<void> _save() async {
    if (!widget.canEdit) return;
    setState(() => _saving = true);
    try {
      await ref.read(localSettingsServiceProvider).updateDepositConfig(
            depositType: _currentType,
            depositAmount: double.tryParse(_amountCtrl.text.trim()),
          );
      if (!mounted) return;
      _hydratedKey =
          '$_currentType|${double.tryParse(_amountCtrl.text.trim())}';
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text('Deposit configuration saved.'),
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
            'DEPOSIT CONFIG',
            style: TextStyle(
              color: InfernalColors.textPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 13,
              letterSpacing: 1.5,
            ),
          ),
          const SizedBox(height: InfernalSpacing.md),
          DropdownButtonFormField<String>(
            initialValue: _currentType,
            dropdownColor: InfernalColors.surface,
            decoration: const InputDecoration(labelText: 'Deposit Type'),
            items: const [
              DropdownMenuItem(
                value: 'percentage',
                child: Text(
                  'Percentage (%)',
                  style: TextStyle(color: InfernalColors.textPrimary),
                ),
              ),
              DropdownMenuItem(
                value: 'fixed',
                child: Text(
                  'Fixed Amount (\$)',
                  style: TextStyle(color: InfernalColors.textPrimary),
                ),
              ),
            ],
            onChanged: widget.canEdit
                ? (val) {
                    if (val != null) setState(() => _currentType = val);
                  }
                : null,
          ),
          const SizedBox(height: InfernalSpacing.md),
          TextField(
            controller: _amountCtrl,
            readOnly: !widget.canEdit,
            decoration: InputDecoration(
              labelText: 'Amount',
              prefixText: _currentType == 'fixed' ? '\$ ' : null,
              suffixText: _currentType == 'percentage' ? '%' : null,
            ),
            keyboardType: TextInputType.number,
            style: const TextStyle(color: InfernalColors.textPrimary),
          ),
          if (widget.canEdit) ...[
            const SizedBox(height: InfernalSpacing.lg),
            ElevatedButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'SAVING...' : 'SAVE DEPOSITS'),
            ),
          ],
        ],
      ),
    );
  }
}
