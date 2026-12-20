import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/enums.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../data/user_management_provider.dart';

/// App-wide platform admin team. Visible to platform admins (role su) only.
class PlatformAdminsPage extends ConsumerWidget {
  const PlatformAdminsPage({super.key});

  Future<void> _showAddDialog(BuildContext context, WidgetRef ref) async {
    final added = await showDialog<bool>(
      context: context,
      builder: (_) => const _AddPlatformAdminDialog(),
    );
    if (added != true || !context.mounted) return;
    ref.invalidate(platformAdminsProvider);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Platform admin added.'),
        backgroundColor: InfernalColors.success,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authServiceProvider).value;
    final isPlatformAdmin = authState?.maybeWhen(
          authenticated: (user) => user.role == UserRole.su,
          orElse: () => false,
        ) ??
        false;

    if (!isPlatformAdmin) {
      return const Scaffold(
        backgroundColor: InfernalColors.background,
        body: Center(
          child: Text(
            'ACCESS DENIED: PLATFORM ADMIN ONLY',
            style: TextStyle(color: InfernalColors.error, letterSpacing: 2),
          ),
        ),
      );
    }

    final adminsAsync = ref.watch(platformAdminsProvider);

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: const Text('PLATFORM ADMINS'),
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: InfernalColors.gold,
        foregroundColor: Colors.black,
        icon: const Icon(Icons.shield_outlined),
        label: const Text('ADD PLATFORM ADMIN'),
        onPressed: () => _showAddDialog(context, ref),
      ),
      body: adminsAsync.when(
        data: (admins) {
          if (admins.isEmpty) {
            return const Center(
              child: Text(
                'No platform admins found.',
                style: TextStyle(color: InfernalColors.textMuted),
              ),
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.all(InfernalSpacing.md),
            itemCount: admins.length,
            separatorBuilder: (_, _) =>
                const SizedBox(height: InfernalSpacing.sm),
            itemBuilder: (ctx, idx) {
              final admin = admins[idx];
              return Card(
                color: InfernalColors.surface,
                child: ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: InfernalColors.gold,
                    child: Icon(
                      Icons.shield,
                      color: Colors.black,
                      size: 20,
                    ),
                  ),
                  title: Text(
                    admin.displayName.isEmpty
                        ? admin.username
                        : admin.displayName,
                    style: const TextStyle(
                      color: InfernalColors.textPrimary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: Text(
                    admin.email.isNotEmpty ? admin.email : admin.username,
                    style: const TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 12,
                    ),
                  ),
                  trailing: const Text(
                    'PLATFORM ADMIN',
                    style: TextStyle(
                      color: InfernalColors.gold,
                      fontWeight: FontWeight.bold,
                      fontSize: 10,
                      letterSpacing: 1,
                    ),
                  ),
                ),
              );
            },
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, s) => Center(
          child: Text(
            'Error: $e',
            style: const TextStyle(color: InfernalColors.error),
          ),
        ),
      ),
    );
  }
}

class _AddPlatformAdminDialog extends ConsumerStatefulWidget {
  const _AddPlatformAdminDialog();

  @override
  ConsumerState<_AddPlatformAdminDialog> createState() =>
      _AddPlatformAdminDialogState();
}

class _AddPlatformAdminDialogState
    extends ConsumerState<_AddPlatformAdminDialog> {
  final _formKey = GlobalKey<FormState>();
  final _emailCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _isSubmitting = false;
  String? _error;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _nameCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSubmitting || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    try {
      await ref.read(userManagementServiceProvider).createPlatformAdmin(
            email: _emailCtrl.text,
            password: _passwordCtrl.text,
            displayName: _nameCtrl.text,
          );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isSubmitting,
      child: AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'ADD PLATFORM ADMIN',
          style: TextStyle(letterSpacing: 2, fontWeight: FontWeight.bold),
        ),
        content: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _emailCtrl,
                  style: const TextStyle(color: InfernalColors.textPrimary),
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Email Address',
                  ),
                  validator: (value) {
                    final email = value?.trim() ?? '';
                    if (email.isEmpty) return 'Email required';
                    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
                      return 'Enter a valid email address';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: InfernalSpacing.md),
                TextFormField(
                  controller: _nameCtrl,
                  style: const TextStyle(color: InfernalColors.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Display Name',
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Display name required'
                      : null,
                ),
                const SizedBox(height: InfernalSpacing.md),
                TextFormField(
                  controller: _passwordCtrl,
                  obscureText: true,
                  style: const TextStyle(color: InfernalColors.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Password',
                    helperText: 'At least 8 characters',
                  ),
                  validator: (value) {
                    if (value == null || value.isEmpty) {
                      return 'Password required';
                    }
                    if (value.length < 8) {
                      return 'Password must be at least 8 characters';
                    }
                    return null;
                  },
                ),
                if (_error != null) ...[
                  const SizedBox(height: InfernalSpacing.md),
                  Text(
                    _error!,
                    style: const TextStyle(
                      color: InfernalColors.error,
                      fontSize: 13,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _isSubmitting ? null : () => Navigator.pop(context, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: _isSubmitting ? null : _submit,
            child: _isSubmitting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('ADD ADMIN'),
          ),
        ],
      ),
    );
  }
}
