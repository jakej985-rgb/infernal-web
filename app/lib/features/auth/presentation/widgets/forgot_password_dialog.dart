import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/tokens.dart';
import '../../domain/auth_service.dart';

/// Self-service password reset dialog that owns and disposes its email
/// controller across the dialog's exit animation.
class ForgotPasswordDialog extends ConsumerStatefulWidget {
  const ForgotPasswordDialog({super.key, required this.initialEmail});

  final String initialEmail;

  @override
  ConsumerState<ForgotPasswordDialog> createState() =>
      _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends ConsumerState<ForgotPasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  final _emailCtrl = TextEditingController();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _emailCtrl.text = widget.initialEmail;
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _sending = true);
    try {
      await ref
          .read(authServiceProvider.notifier)
          .requestPasswordReset(_emailCtrl.text.trim());
    } catch (_) {
      // Intentionally non-enumerating: avoid confirming whether an email
      // address is registered.
    }
    if (mounted) {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text(
        'RESET PASSWORD',
        style: TextStyle(letterSpacing: 1.5, fontWeight: FontWeight.bold),
      ),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Enter your account email and we will send a password reset link.',
              style: TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: InfernalSpacing.md),
            TextFormField(
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Email',
                prefixIcon: Icon(Icons.email_outlined),
              ),
              validator: (val) {
                final trimmed = (val ?? '').trim();
                if (trimmed.isEmpty || !trimmed.contains('@')) {
                  return 'Enter a valid email address';
                }
                return null;
              },
              onFieldSubmitted: (_) => _sending ? null : _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _sending ? null : () => Navigator.pop(context, false),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          onPressed: _sending ? null : _submit,
          child: Text(_sending ? 'SENDING...' : 'SEND RESET LINK'),
        ),
      ],
    );
  }
}
