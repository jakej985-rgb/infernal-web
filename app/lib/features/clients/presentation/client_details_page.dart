import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/tokens.dart';
import '../data/clients_provider.dart';
import 'widgets/client_status_chip.dart';
import '../../../shared/data/infernal_labels_provider.dart';
import '../../../app/router.dart';
import '../../../shared/domain/role_permissions.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../../id_scans/presentation/id_scans_section.dart';
import '../../private_documents/presentation/private_documents_section.dart';


class ClientDetailsPage extends ConsumerWidget {
  final String clientId;

  const ClientDetailsPage({super.key, required this.clientId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = int.tryParse(clientId);
    if (id == null) {
      return const Scaffold(body: Center(child: Text("Invalid ID")));
    }

    final clientAsync = ref.watch(clientDetailProvider(id));
    final lifecycleAsync = ref.watch(clientLifecycleProvider(id));
    final useInfernal = ref.watch(labelModeProvider);

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(UiLabels.get('client_details', useInfernal, ref.watch(orgLabelsProvider).value)),
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
        actions: [
          IconButton(
            icon: const Icon(Icons.edit),
            onPressed: () => context.go('${AppRoutes.clients}/$id/edit'),
          ),
          IconButton(
            icon: const Icon(Icons.delete, color: InfernalColors.error),
            onPressed: () => _deleteClient(context, ref, id),
          ),
        ],
      ),
      body: clientAsync.when(
        data: (client) {
          if (client == null) {
            return const Center(child: Text("Soul not found"));
          }
          return SingleChildScrollView(
            child: Column(
              children: [
                // Header
                Container(
                  padding: const EdgeInsets.all(InfernalSpacing.lg),
                  color: InfernalColors.surface,
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 30,
                        backgroundColor: InfernalColors.blood,
                        child: Text(
                          client.firstName.isNotEmpty ? client.firstName[0] : '?',
                          style: const TextStyle(
                            fontSize: 24,
                            color: InfernalColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: InfernalSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              client.fullName,
                              style: Theme.of(context).textTheme.headlineSmall
                                  ?.copyWith(
                                    color: InfernalColors.textPrimary,
                                    fontWeight: FontWeight.bold,
                                  ),
                            ),
                            const SizedBox(height: 4),
                            lifecycleAsync.maybeWhen(
                              data: (lifecycle) => lifecycle == null
                                  ? const SizedBox.shrink()
                                  : ClientStatusChip(lifecycle: lifecycle),
                              orElse: () => const SizedBox.shrink(),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: InfernalSpacing.md),
                // Info
                ListTile(
                  leading: const Icon(
                    Icons.email,
                    color: InfernalColors.textSecondary,
                  ),
                  title: Text(
                    client.email.isEmpty ? 'No email' : client.email,
                    style: const TextStyle(color: InfernalColors.textPrimary),
                  ),
                ),
                const Divider(color: InfernalColors.divider, height: 1),
                ListTile(
                  leading: const Icon(
                    Icons.phone,
                    color: InfernalColors.textSecondary,
                  ),
                  title: Text(
                    client.phone.isEmpty ? 'No phone' : client.phone,
                    style: const TextStyle(color: InfernalColors.textPrimary),
                  ),
                ),
                const Divider(color: InfernalColors.divider, height: 1),
                ListTile(
                  leading: const Icon(
                    Icons.note,
                    color: InfernalColors.textSecondary,
                  ),
                  title: Text(
                    client.notes.isEmpty ? 'No notes' : client.notes,
                    style: const TextStyle(color: InfernalColors.textPrimary),
                  ),
                ),
                const Divider(color: InfernalColors.divider, height: 1),
                
                const SizedBox(height: InfernalSpacing.lg),
                Consumer(
                  builder: (context, ref, _) {
                    final authUser = ref.watch(authServiceProvider).value?.maybeWhen(
                          authenticated: (u) => u,
                          orElse: () => null,
                        );
                    if (!RolePermissions.canAccessPrivateDocuments(authUser)) {
                      return const SizedBox.shrink();
                    }
                    if (client.syncId.trim().isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(horizontal: InfernalSpacing.md),
                        child: Text(
                          'Client record must finish syncing before uploading private documents or ID scans.',
                          style: TextStyle(color: InfernalColors.textMuted, fontSize: 12),
                        ),
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        PrivateDocumentsSection(clientId: client.syncId),
                        const SizedBox(height: InfernalSpacing.lg),
                        const Divider(color: InfernalColors.divider, height: 1),
                        const SizedBox(height: InfernalSpacing.lg),
                        IdScansSection(clientId: client.syncId),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 40),
              ],
            ),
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

  void _deleteClient(BuildContext context, WidgetRef ref, int id) {
    final useInfernal = ref.read(labelModeProvider);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: Text(
          UiLabels.get('delete_client_title', useInfernal, ref.read(orgLabelsProvider).value),
          style: const TextStyle(color: InfernalColors.textPrimary),
        ),
        content: Text(
          UiLabels.get('delete_client_content', useInfernal, ref.read(orgLabelsProvider).value),
          style: const TextStyle(color: InfernalColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await ref.read(clientServiceProvider).deleteClient(id);
              if (context.mounted) context.pop();
            },
            child: Text(
              UiLabels.get('delete_client_action', useInfernal, ref.read(orgLabelsProvider).value),
              style: const TextStyle(color: InfernalColors.error),
            ),
          ),
        ],
      ),
    );
  }
}
