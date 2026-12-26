import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router.dart';
import '../../../app/theme/tokens.dart';
import '../../../shared/domain/role_permissions.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';

/// Legacy document details route retained only to guide users to the new
/// audited in-memory Private Documents viewer (zero public URLs or Image.network).
class DocumentDetailsPage extends ConsumerWidget {
  final String documentId;
  const DocumentDetailsPage({super.key, required this.documentId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authUser = ref.watch(authServiceProvider).value?.maybeWhen(
          authenticated: (u) => u,
          orElse: () => null,
        );
    if (!RolePermissions.canAccessPrivateDocuments(authUser)) {
      return const Scaffold(
        backgroundColor: InfernalColors.background,
        body: Center(
          child: Text(
            'Access restricted to shop admins.',
            style: TextStyle(color: InfernalColors.textMuted),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: const Text('Private Document'),
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(InfernalSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 48, color: InfernalColors.arcane),
              const SizedBox(height: 12),
              const Text(
                'Documents are now opened through the audited Private Documents viewer.',
                style: TextStyle(color: InfernalColors.textSecondary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () => context.go(AppRoutes.documents),
                child: const Text('GO TO PRIVATE DOCUMENTS'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
