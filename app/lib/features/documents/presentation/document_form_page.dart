import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router.dart';
import '../../../app/theme/tokens.dart';
import '../../../shared/domain/role_permissions.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';

/// Legacy upload route replaced by client-scoped in-memory upload sections
/// (`PrivateDocumentsSection` and `IdScansSection` on Client Details).
class DocumentFormPage extends ConsumerWidget {
  final String? documentId;
  final int? preSelectedClientId;
  const DocumentFormPage({super.key, this.documentId, this.preSelectedClientId});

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
        title: const Text('Upload Private Document'),
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(InfernalSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.security_outlined, size: 48, color: InfernalColors.arcane),
              const SizedBox(height: 12),
              const Text(
                'Private documents and ID scans are uploaded directly from the client profile.',
                style: TextStyle(color: InfernalColors.textSecondary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () => context.go(
                  preSelectedClientId != null
                      ? '${AppRoutes.clients}/$preSelectedClientId'
                      : AppRoutes.clients,
                ),
                child: const Text('OPEN CLIENTS'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
