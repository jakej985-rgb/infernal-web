import 'package:flutter/material.dart';

import '../../../../app/theme/tokens.dart';

/// Modal dialog for updating a standalone shop's `max_sub_shops` and
/// `max_contractors` caps.
class EditSpotCapsDialog extends StatefulWidget {
  const EditSpotCapsDialog({
    super.key,
    required this.initialSubShops,
    required this.initialContractors,
  });

  final int initialSubShops;
  final int initialContractors;

  @override
  State<EditSpotCapsDialog> createState() => _EditSpotCapsDialogState();
}

class _EditSpotCapsDialogState extends State<EditSpotCapsDialog> {
  final _formKey = GlobalKey<FormState>();
  final _subShopsController = TextEditingController();
  final _contractorsController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _subShopsController.text = '${widget.initialSubShops}';
    _contractorsController.text = '${widget.initialContractors}';
  }

  @override
  void dispose() {
    _subShopsController.dispose();
    _contractorsController.dispose();
    super.dispose();
  }

  String? _validateNonNeg(String? v) {
    final parsed = int.tryParse((v ?? '').trim());
    if (parsed == null || parsed < 0) return 'Enter a whole number >= 0';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text('EDIT CHILD SPOT CAPS'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const ValueKey('cap-sub-shops-input'),
              controller: _subShopsController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Max sub-shops'),
              validator: _validateNonNeg,
            ),
            const SizedBox(height: InfernalSpacing.sm),
            TextFormField(
              key: const ValueKey('cap-contractors-input'),
              controller: _contractorsController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Max contractors'),
              validator: _validateNonNeg,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          key: const ValueKey('cap-save-button'),
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            Navigator.pop(context, (
              maxSubShops: int.parse(_subShopsController.text.trim()),
              maxContractors: int.parse(_contractorsController.text.trim()),
            ));
          },
          child: const Text('SAVE'),
        ),
      ],
    );
  }
}
