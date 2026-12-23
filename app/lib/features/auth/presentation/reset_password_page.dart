import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router.dart';
import '../../../app/theme/tokens.dart';
import '../../../shared/presentation/widgets/neon_divider.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../domain/auth_service.dart';
import '../domain/auth_state.dart';
import '../domain/password_policy.dart';

/// Screen shown after the user opens a Supabase password recovery link.
///
/// Supabase turns the recovery link into a `passwordRecovery` auth event. The
/// user enters a new password here, then is signed out to sign in again.
class ResetPasswordPage extends ConsumerStatefulWidget {
  const ResetPasswordPage({super.key});

  @override
  ConsumerState<ResetPasswordPage> createState() => _ResetPasswordPageState();
}

class _ResetPasswordPageState extends ConsumerState<ResetPasswordPage> {
  final _formKey = GlobalKey<FormState>();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _submitting = false;
  bool _updated = false;
  String? _error;

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _cancelRecovery() async {
    try {
      await ref.read(authServiceProvider.notifier).cancelPasswordRecovery();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
      });
      return;
    }
    if (!mounted) return;
    context.go(AppRoutes.login);
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref
          .read(authServiceProvider.notifier)
          .completePasswordRecovery(_passwordController.text);
      if (!mounted) return;
      setState(() {
        _updated = true;
        _submitting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _submitting = false;
      });
    }
  }

  String? _linkError() {
    final uri = Uri.base;
    final fragment = uri.fragment;
    final fragmentParams = fragment.contains('=')
        ? Uri.splitQueryString(fragment)
        : const <String, String>{};
    final params = {...uri.queryParameters, ...fragmentParams};
    final description = params['error_description'];
    if (description != null && description.trim().isNotEmpty) {
      return description.replaceAll('+', ' ');
    }
    if (params['error_code'] == 'otp_expired') {
      return 'This password reset link has expired.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authServiceProvider);
    final isRecovery =
        authState.value?.maybeWhen(
          passwordRecovery: () => true,
          orElse: () => false,
        ) ??
        false;

    if (_updated) {
      return _messageScaffold(
        icon: Icons.lock_reset,
        color: InfernalColors.success,
        title: 'PASSWORD UPDATED',
        message: 'Your password was changed. Sign in with your new password.',
        buttonLabel: 'GO TO SIGN IN',
        onPressed: () => context.go(AppRoutes.login),
      );
    }

    if (authState.isLoading && !isRecovery) {
      return const Scaffold(
        backgroundColor: InfernalColors.background,
        body: Center(
          child: CircularProgressIndicator(color: InfernalColors.arcane),
        ),
      );
    }

    if (!isRecovery) {
      return _messageScaffold(
        icon: Icons.link_off,
        color: InfernalColors.warning,
        title: 'RESET LINK INVALID',
        message:
            _linkError() ??
            'This password reset link is invalid or has expired. Ask a '
                'platform admin to send a new reset email.',
        buttonLabel: 'BACK TO SIGN IN',
        onPressed: () => context.go(AppRoutes.login),
      );
    }

    return Scaffold(
      backgroundColor: InfernalColors.background,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(InfernalSpacing.xl),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                NeonPlate(
                  color: InfernalColors.gold,
                  padding: const EdgeInsets.all(InfernalSpacing.lg),
                  child: const Icon(
                    Icons.lock_reset,
                    color: InfernalColors.gold,
                    size: 48,
                  ),
                ),
                const SizedBox(height: InfernalSpacing.lg),
                Text(
                  'RESET PASSWORD',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    letterSpacing: 4,
                    color: InfernalColors.gold,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: InfernalSpacing.xs),
                Text(
                  'ENTER A NEW PASSWORD FOR YOUR ACCOUNT',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: InfernalColors.textMuted,
                    letterSpacing: 1.5,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: InfernalSpacing.md),
                const NeonDivider(blurRadius: 15, thickness: 0.5),
                const SizedBox(height: InfernalSpacing.lg),
                Form(
                  key: _formKey,
                  child: Column(
                    children: [
                      TextFormField(
                        controller: _passwordController,
                        obscureText: true,
                        autovalidateMode: AutovalidateMode.onUserInteraction,
                        decoration: const InputDecoration(
                          labelText: 'New Password',
                          prefixIcon: Icon(Icons.lock_outline),
                          helperText:
                              '8+ characters with uppercase, lowercase, and a special character',
                          helperMaxLines: 2,
                        ),
                        validator: PasswordPolicy.validate,
                      ),
                      const SizedBox(height: InfernalSpacing.md),
                      TextFormField(
                        controller: _confirmController,
                        obscureText: true,
                        autovalidateMode: AutovalidateMode.onUserInteraction,
                        decoration: const InputDecoration(
                          labelText: 'Confirm Password',
                          prefixIcon: Icon(Icons.lock_outline),
                        ),
                        validator: (value) {
                          if (value != _passwordController.text) {
                            return 'Passwords do not match';
                          }
                          return null;
                        },
                        onFieldSubmitted: (_) => _submit(),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: InfernalSpacing.md),
                        Text(
                          _error!,
                          style: const TextStyle(color: InfernalColors.error),
                          textAlign: TextAlign.center,
                        ),
                      ],
                      const SizedBox(height: InfernalSpacing.xl),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: _submitting ? null : _submit,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: InfernalSpacing.sm,
                            ),
                            child: _submitting
                                ? const SizedBox(
                                    height: 20,
                                    width: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: InfernalColors.textPrimary,
                                    ),
                                  )
                                : const Text('UPDATE PASSWORD'),
                          ),
                        ),
                      ),
                      const SizedBox(height: InfernalSpacing.md),
                      TextButton(
                        onPressed: _submitting ? null : _cancelRecovery,
                        style: TextButton.styleFrom(
                          foregroundColor: InfernalColors.textMuted,
                        ),
                        child: const Text('BACK TO SIGN IN'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _messageScaffold({
    required IconData icon,
    required Color color,
    required String title,
    required String message,
    required String buttonLabel,
    required VoidCallback onPressed,
  }) {
    return Scaffold(
      backgroundColor: InfernalColors.background,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(InfernalSpacing.xl),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                NeonPlate(
                  color: color,
                  padding: const EdgeInsets.all(InfernalSpacing.lg),
                  child: Icon(icon, color: color, size: 48),
                ),
                const SizedBox(height: InfernalSpacing.lg),
                Text(
                  title,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: color,
                    letterSpacing: 3,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: InfernalSpacing.md),
                Text(
                  message,
                  style: const TextStyle(color: InfernalColors.textMuted),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: InfernalSpacing.xl),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: onPressed,
                    child: Text(buttonLabel),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
