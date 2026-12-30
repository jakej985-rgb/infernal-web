import 'package:flutter/material.dart';

import '../../../../app/theme/tokens.dart';

/// Modal dialog for updating `platform_settings.max_total_active_orgs`.
class GlobalOrgCapDialog extends StatefulWidget {
  const GlobalOrgCapDialog({super.key, required this.currentCap});

  final int? currentCap;

  @override
  State<GlobalOrgCapDialog> createState() => _GlobalOrgCapDialogState();
}

class _GlobalOrgCapDialogState extends State<GlobalOrgCapDialog> {
  final _formKey = GlobalKey<FormState>();
  final _capController = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.currentCap != null) {
      _capController.text = '${widget.currentCap}';
    }
  }

  @override
  void dispose() {
    _capController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text('GLOBAL ACTIVE ORG CAP'),
      content: Form(
        key: _formKey,
        child: TextFormField(
          key: const ValueKey('global-org-cap-input'),
          controller: _capController,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Max total active orgs (blank = unlimited)',
          ),
          validator: (v) {
            final raw = (v ?? '').trim();
            if (raw.isEmpty) return null;
            final parsed = int.tryParse(raw);
            if (parsed == null || parsed < 0) {
              return 'Enter a whole number >= 0 or leave blank.';
            }
            return null;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          key: const ValueKey('global-org-cap-save'),
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            final raw = _capController.text.trim();
            Navigator.pop(context, (
              cleared: raw.isEmpty,
              cap: raw.isEmpty ? null : int.parse(raw),
            ));
          },
          child: const Text('SAVE'),
        ),
      ],
    );
  }
}
