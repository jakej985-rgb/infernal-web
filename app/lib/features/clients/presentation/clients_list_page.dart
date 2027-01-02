import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/tokens.dart';
import '../data/clients_provider.dart';
import 'widgets/client_status_chip.dart';
import '../../../shared/data/infernal_labels_provider.dart';
import '../../../shared/core/services/integration_service.dart';
import '../../../shared/presentation/widgets/external_sync_menu_button.dart';
import '../../../shared/presentation/widgets/google_contacts_modal.dart';
import '../../../app/router.dart';
import '../../../shared/util/error_message_helper.dart';

class ClientsListPage extends ConsumerWidget {
  const ClientsListPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clientsAsync = ref.watch(filteredClientsWithLifecycleProvider);
    final useInfernal = ref.watch(labelModeProvider);
    final customLabels = ref.watch(orgLabelsProvider).value;
    final intConfig = ref.watch(watchIntegrationConfigProvider).asData?.value;
    final googleConnected =
        intConfig != null &&
        (intConfig.type == 'google' || intConfig.google.connected);

    final syncActions = <ExternalSyncAction>[
      if (googleConnected) ...[
        ExternalSyncAction(
          id: 'google_contacts_push',
          label: 'Push all to Google Contacts',
          subtitle: intConfig.google.contactGroupName.isNotEmpty
              ? intConfig.google.contactGroupName
              : 'Sync under shop label',
          icon: Icons.cloud_upload_outlined,
          onRun: (ctx) async {
            try {
              final res = await ref
                  .read(integrationServiceProvider)
                  .syncAllContacts();
              if (!ctx.mounted) return;
              final synced = res['synced'] ?? 0;
              final failed = res['failed'] ?? 0;
              ScaffoldMessenger.of(ctx).showSnackBar(
                SnackBar(
                  backgroundColor:
                      failed == 0 ? InfernalColors.success : InfernalColors.gold,
                  content: Text(
                    'Synced $synced contact(s) to Google Contacts'
                    '${failed != 0 ? " ($failed failed)" : ""}.',
                  ),
                ),
              );
            } catch (e) {
              if (!ctx.mounted) return;
              ScaffoldMessenger.of(ctx).showSnackBar(
                SnackBar(
                  backgroundColor: InfernalColors.error,
                  content: Text('Sync failed: ${friendlyErrorMessage(e)}'),
                ),
              );
            }
          },
        ),
        ExternalSyncAction(
          id: 'google_contacts_view',
          label: 'View Google Contacts',
          subtitle: 'Browse contacts in shop label',
          icon: Icons.contacts_outlined,
          onRun: (ctx) async {
            await showDialog<void>(
              context: ctx,
              builder: (_) => GoogleContactsModal(
                service: ref.read(integrationServiceProvider),
                contactGroupName: intConfig.google.contactGroupName,
              ),
            );
          },
        ),
      ],
    ];

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(
          UiLabels.get('contacts', useInfernal, customLabels),
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            color: InfernalColors.textPrimary,
            letterSpacing: 3,
          ),
        ),
        centerTitle: false,
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
        elevation: 0,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: InfernalColors.border),
        ),
        leading: MediaQuery.sizeOf(context).width < 800
            ? IconButton(
                icon: const Icon(Icons.menu),
                onPressed: () => Scaffold.of(context).openDrawer(),
              )
            : null,
        actions: [
          ExternalSyncMenuButton(
            actions: syncActions,
            tooltip: 'Sync contacts',
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: InfernalColors.blood,
        foregroundColor: InfernalColors.textPrimary,
        child: const Icon(Icons.person_add),
        onPressed: () => context.go('${AppRoutes.clients}/new'),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(InfernalSpacing.md),
            child: TextField(
              style: const TextStyle(color: InfernalColors.textPrimary),
              decoration: InputDecoration(
                hintText: UiLabels.get('search_placeholder', useInfernal, customLabels),
                hintStyle: const TextStyle(color: InfernalColors.textMuted),
                prefixIcon: const Icon(
                  Icons.search,
                  color: InfernalColors.textMuted,
                ),
                filled: true,
                fillColor: InfernalColors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(InfernalRadius.md),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: (val) =>
                  ref.read(clientSearchQueryProvider.notifier).set(val),
            ),
          ),
          Expanded(
            child: clientsAsync.when(
              data: (clients) {
                if (clients.isEmpty) {
                  return Center(
                    child: Text(
                      UiLabels.get('no_clients_found', useInfernal, customLabels),
                      style: const TextStyle(color: InfernalColors.textMuted),
                    ),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.symmetric(
                    horizontal: InfernalSpacing.md,
                    vertical: InfernalSpacing.sm,
                  ),
                  itemCount: clients.length,
                  separatorBuilder: (_, index) =>
                      const SizedBox(height: InfernalSpacing.sm),
                  itemBuilder: (ctx, idx) {
                    final entry = clients[idx];
                    final client = entry.client;
                    return Card(
                      color: InfernalColors.surface,
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: InfernalColors.voidColor,
                          foregroundColor: InfernalColors.textPrimary,
                          child: Text(
                            client.firstName.isNotEmpty
                                ? client.firstName[0].toUpperCase()
                                : '?',
                          ),
                        ),
                        title: Text(
                          client.fullName,
                          style: const TextStyle(
                            color: InfernalColors.textPrimary,
                          ),
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4.0),
                          child: Row(
                            children: [
                              ClientStatusChip(lifecycle: entry.lifecycle),
                              if (client.phone.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    client.phone,
                                    style: const TextStyle(
                                      color: InfernalColors.textSecondary,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right,
                          color: InfernalColors.textMuted,
                        ),
                        onTap: () =>
                            context.go('${AppRoutes.clients}/${client.id}'),
                      ),
                    );
                  },
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, s) => Center(
                child: Text(
                  'Error: ${friendlyErrorMessage(e)}',
                  style: const TextStyle(color: InfernalColors.error),
                ),
              ),
            ),
          ),
        ],
          ),
        ),
      ),
    );
  }
}
