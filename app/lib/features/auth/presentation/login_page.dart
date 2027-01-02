import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router.dart';
import '../../../app/theme/tokens.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/presentation/widgets/neon_divider.dart';
import '../../../shared/util/app_version_helper.dart';
import '../../../shared/util/error_message_helper.dart';
import '../domain/auth_service.dart';
import '../domain/auth_state.dart';

/// Login page implementing local authentication
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLoading = false;
  bool _obscurePassword = true;
  final _focusNode = FocusNode();
  int _tapCount = 0;

  @override
  void dispose() {
    _focusNode.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _login() {
    if (_formKey.currentState!.validate()) {
      ref
          .read(authServiceProvider.notifier)
          .login(_usernameController.text, _passwordController.text);
    }
  }

  Future<void> _showForgotPasswordDialog() async {
    final messenger = ScaffoldMessenger.of(context);
    final submitted = await showDialog<bool>(
      context: context,
      builder: (_) => _ForgotPasswordDialog(
        initialEmail: _usernameController.text.trim(),
      ),
    );
    if (submitted == true && mounted) {
      messenger.showSnackBar(
        const SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text(
            'If an account exists for that email, a reset link has been sent.',
          ),
        ),
      );
    }
  }

  void _handleKeyPress(KeyEvent event) {
    if (event is KeyDownEvent) {
      final isControlPressed = HardwareKeyboard.instance.isControlPressed;
      final isShiftPressed = HardwareKeyboard.instance.isShiftPressed;
      if (isControlPressed && isShiftPressed && event.logicalKey == LogicalKeyboardKey.keyR) {
        resetApp();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<AuthState>>(authServiceProvider, (previous, next) {
      next.when(
        data: (authState) {
          authState.maybeWhen(
            authenticated: (user) {
              if (mounted) {
                context.go(AppRoutes.dashboard);
              }
            },
            error: (message) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'Sign-in failed: ${friendlyErrorMessage(message)}',
                    ),
                    backgroundColor: InfernalColors.error,
                  ),
                );
              }
            },
            orElse: () {},
          );

          setState(() {
            _isLoading = authState.maybeWhen(
              loading: () => true,
              orElse: () => false,
            );
          });
        },
        error: (error, stack) {
          setState(() => _isLoading = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Sign-in failed: ${friendlyErrorMessage(error)}'),
              backgroundColor: InfernalColors.error,
            ),
          );
        },
        loading: () {
          setState(() => _isLoading = true);
        },
      );
    });

    return KeyboardListener(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyPress,
      child: Scaffold(
        backgroundColor: InfernalColors.background,
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(InfernalSpacing.xl),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Logo with Glow (with 5-tap hidden reset)
                  GestureDetector(
                    onTap: () {
                      _tapCount++;
                      if (_tapCount >= 5) {
                        _tapCount = 0;
                        resetApp();
                      }
                    },
                    child: NeonPlate(
                      color: InfernalColors.blood,
                      padding: const EdgeInsets.all(4.0),
                      child: Image.asset(
                        'assets/logo.png',
                        width: 160,
                        height: 160,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  const SizedBox(height: InfernalSpacing.xl),

                  // Title
                  Text(
                    'INFERNAL INK',
                    style: Theme.of(context).textTheme.displaySmall?.copyWith(
                      letterSpacing: 8,
                      color: InfernalColors.blood,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  Text(
                    '& STEEL SUITE',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      letterSpacing: 4,
                      color: InfernalColors.textPrimary,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  const NeonDivider(blurRadius: 20, thickness: 0.5),
                  const SizedBox(height: InfernalSpacing.md),
                  Text(
                    'SIGN IN TO YOUR STUDIO',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: InfernalColors.textMuted,
                      letterSpacing: 2,
                    ),
                  ),
                  const SizedBox(height: InfernalSpacing.xxl),

                  // Login form
                  Form(
                    key: _formKey,
                    child: Column(
                      children: [
                        TextFormField(
                          controller: _usernameController,
                          decoration: const InputDecoration(
                            labelText: 'Email',
                            prefixIcon: Icon(Icons.person_outline),
                          ),
                          validator: (value) => value == null || value.isEmpty
                              ? 'Email required'
                              : null,
                          onFieldSubmitted: (_) => _login(),
                        ),
                        const SizedBox(height: InfernalSpacing.md),
                        TextFormField(
                          controller: _passwordController,
                          obscureText: _obscurePassword,
                          decoration: InputDecoration(
                            labelText: 'Password',
                            prefixIcon: const Icon(Icons.lock_outline),
                            suffixIcon: IconButton(
                              tooltip: _obscurePassword
                                  ? 'Show password'
                                  : 'Hide password',
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                              onPressed: () {
                                setState(() {
                                  _obscurePassword = !_obscurePassword;
                                });
                              },
                            ),
                          ),
                          validator: (value) => value == null || value.isEmpty
                              ? 'Password required'
                              : null,
                          onFieldSubmitted: (_) => _login(),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed:
                                _isLoading ? null : _showForgotPasswordDialog,
                            style: TextButton.styleFrom(
                              foregroundColor: InfernalColors.textSecondary,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 4,
                              ),
                            ),
                            child: const Text('Forgot password?'),
                          ),
                        ),
                        const SizedBox(height: InfernalSpacing.md),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: _isLoading ? null : _login,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: InfernalSpacing.sm,
                              ),
                              child: _isLoading
                                  ? const SizedBox(
                                      height: 20,
                                      width: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: InfernalColors.textPrimary,
                                      ),
                                    )
                                  : const Text('SIGN IN'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: InfernalSpacing.lg),
                  TextButton(
                    onPressed: _isLoading ? null : () => context.go(AppRoutes.register),
                    style: TextButton.styleFrom(
                      foregroundColor: InfernalColors.arcane,
                    ),
                    child: const Text('REGISTER A NEW STUDIO'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ForgotPasswordDialog extends ConsumerStatefulWidget {
  const _ForgotPasswordDialog({required this.initialEmail});

  final String initialEmail;

  @override
  ConsumerState<_ForgotPasswordDialog> createState() =>
      _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends ConsumerState<_ForgotPasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _emailCtrl;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _emailCtrl = TextEditingController(text: widget.initialEmail);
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
