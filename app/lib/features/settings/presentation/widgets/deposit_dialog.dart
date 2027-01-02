import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/util/error_message_helper.dart';
import '../../data/settings_provider.dart';

/// Self-contained Deposit Config dialog that owns and disposes its controller.
class DepositDialog extends ConsumerStatefulWidget {
  const DepositDialog({
    super.key,
    required this.settings,
    required this.canEdit,
  });

  final ShopSettings? settings;
  final bool canEdit;

  @override
  ConsumerState<DepositDialog> createState() => _DepositDialogState();
}

class _DepositDialogState extends ConsumerState<DepositDialog> {
  final _amountCtrl = TextEditingController();
  String _currentType = 'percentage';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _amountCtrl.text = widget.settings?.depositAmount.toString() ?? '';
    _currentType = widget.settings?.depositType ?? 'percentage';
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(localSettingsServiceProvider).updateDepositConfig(
            depositType: _currentType,
            depositAmount: double.tryParse(_amountCtrl.text.trim()),
          );
      if (!mounted) return;
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text('Could not save deposit: ${friendlyErrorMessage(e)}'),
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
        canEdit ? 'DEPOSIT CONFIG' : 'DEPOSIT CONFIG (READ-ONLY)',
        style: const TextStyle(letterSpacing: 2, fontWeight: FontWeight.bold),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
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
            onChanged: canEdit
                ? (val) {
                    if (val != null) {
                      setState(() => _currentType = val);
                    }
                  }
                : null,
          ),
          const SizedBox(height: InfernalSpacing.md),
          TextField(
            controller: _amountCtrl,
            readOnly: !canEdit,
            decoration: const InputDecoration(labelText: 'Amount'),
            keyboardType: TextInputType.number,
          ),
        ],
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
