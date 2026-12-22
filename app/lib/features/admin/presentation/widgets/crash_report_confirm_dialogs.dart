import 'package:flutter/material.dart';

import '../../../../app/theme/tokens.dart';

/// Shows a destructive action confirmation dialog with CANCEL and DELETE.
Future<bool> confirmCrashAction(
  BuildContext context, {
  required String title,
  required String message,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: Text(
        title,
        style: const TextStyle(
          color: InfernalColors.error,
          fontWeight: FontWeight.bold,
        ),
      ),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: InfernalColors.error,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('DELETE'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// Asks for the retention window in days. Returns null when cancelled.
Future<int?> showCrashRetentionDialog(BuildContext context) {
  return showDialog<int>(
    context: context,
    builder: (_) => const _RetentionDialog(),
  );
}

class _RetentionDialog extends StatefulWidget {
  const _RetentionDialog();

  @override
  State<_RetentionDialog> createState() => _RetentionDialogState();
}

class _RetentionDialogState extends State<_RetentionDialog> {
  final TextEditingController _controller = TextEditingController(text: '30');
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final days = int.tryParse(_controller.text.trim());
    if (days == null || days < 1 || days > 3650) {
      setState(() {
        _errorText = 'Enter a whole number of days from 1 to 3650.';
      });
      return;
    }
    Navigator.pop(context, days);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text('CLEAN UP OLD RESOLVED'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Delete resolved crash reports older than this many days:',
          ),
          const SizedBox(height: InfernalSpacing.sm),
          TextField(
            controller: _controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'Days',
              errorText: _errorText,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(onPressed: _submit, child: const Text('NEXT')),
      ],
    );
  }
}
