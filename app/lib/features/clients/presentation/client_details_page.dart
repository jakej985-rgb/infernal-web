import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../app/theme/tokens.dart';
import '../data/clients_provider.dart';
import 'widgets/client_status_chip.dart';
import '../../../shared/data/infernal_labels_provider.dart';
import '../../../shared/util/error_message_helper.dart';
import '../../../app/router.dart';
import '../../../shared/domain/role_permissions.dart';
import '../../appointments/data/appointments_provider.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../../../shared/domain/communication.dart';
import '../../communications/data/communications_provider.dart';
import '../../id_scans/presentation/id_scans_section.dart';
import '../../private_documents/presentation/private_documents_section.dart';
import '../../quotes/data/quotes_provider.dart';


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
    final customLabels = ref.watch(orgLabelsProvider).value;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(UiLabels.get('client_details', useInfernal, ref.watch(orgLabelsProvider).value)),
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
        actions: [
          IconButton(
            tooltip: 'Edit contact',
            icon: const Icon(Icons.edit),
            onPressed: () => context.go('${AppRoutes.clients}/$id/edit'),
          ),
          IconButton(
            tooltip: 'Delete contact',
            icon: const Icon(Icons.delete, color: InfernalColors.error),
            onPressed: () => _deleteClient(context, ref, id),
          ),
        ],
      ),
      body: clientAsync.when(
        data: (client) {
          if (client == null) {
            return Center(
              child: Text(
                '${AppLabels.client(useInfernal, customLabels)} not found',
              ),
            );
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
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    InfernalSpacing.md,
                    InfernalSpacing.md,
                    InfernalSpacing.md,
                    0,
                  ),
                  child: Wrap(
                    spacing: InfernalSpacing.sm,
                    runSpacing: InfernalSpacing.sm,
                    children: [
                      ElevatedButton.icon(
                        key: const ValueKey('client-book-appointment-button'),
                        icon: const Icon(Icons.event_outlined, size: 16),
                        label: const Text('Book Appointment'),
                        onPressed: () => context.push(
                          '${AppRoutes.appointments}/new?clientId=$id',
                        ),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey('client-new-quote-button'),
                        icon: const Icon(Icons.request_quote_outlined, size: 16),
                        label: const Text('New Quote'),
                        onPressed: () => context.push(
                          '${AppRoutes.quotes}/new?clientId=$id',
                        ),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey('client-message-button'),
                        icon: const Icon(Icons.chat_bubble_outline, size: 16),
                        label: const Text('Message'),
                        onPressed: () {
                          final trimmedEmail = client.email.trim();
                          if (trimmedEmail.isNotEmpty) {
                            _showQuickEmailSheet(
                              context,
                              ref,
                              clientId: client.id,
                              clientName: client.fullName,
                              clientEmail: trimmedEmail,
                            );
                          } else {
                            context.go(AppRoutes.communications);
                          }
                        },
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
                  trailing: client.email.trim().isEmpty
                      ? null
                      : OutlinedButton.icon(
                          key: const ValueKey('client-quick-email-button'),
                          icon: const Icon(Icons.send_outlined, size: 16),
                          label: const Text('EMAIL'),
                          onPressed: () => _showQuickEmailSheet(
                            context,
                            ref,
                            clientId: client.id,
                            clientName: client.fullName,
                            clientEmail: client.email.trim(),
                          ),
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
                const SizedBox(height: InfernalSpacing.md),
                _ClientSessionsSection(clientId: id),
                const SizedBox(height: InfernalSpacing.md),
                _ClientQuotesSection(clientId: id),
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
            'Could not load client: ${friendlyErrorMessage(e)}',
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

class _ClientSessionsSection extends ConsumerWidget {
  const _ClientSessionsSection({required this.clientId});

  final int clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final apptsAsync = ref.watch(allAppointmentsProvider);
    return apptsAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (appts) {
        final matching = appts
            .where((a) => !a.isDeleted && a.clientId == clientId)
            .toList()
          ..sort((a, b) => b.dateTime.compareTo(a.dateTime));
        final visible = matching.take(5).toList();
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: InfernalSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'SESSIONS',
                style: TextStyle(
                  color: InfernalColors.gold,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: InfernalSpacing.xs),
              if (visible.isEmpty)
                const Text(
                  'No sessions booked yet.',
                  style: TextStyle(
                    color: InfernalColors.textMuted,
                    fontSize: 13,
                  ),
                )
              else
                for (final appt in visible)
                  Card(
                    color: InfernalColors.surface,
                    margin: const EdgeInsets.only(bottom: InfernalSpacing.xs),
                    child: ListTile(
                      dense: true,
                      leading: const Icon(
                        Icons.event,
                        color: InfernalColors.blood,
                        size: 18,
                      ),
                      title: Text(
                        appt.serviceType,
                        style: const TextStyle(
                          color: InfernalColors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        '${DateFormat('MMM d, y • h:mm a').format(appt.dateTime)} — ${appt.status}',
                        style: const TextStyle(
                          color: InfernalColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                      trailing: const Icon(
                        Icons.chevron_right,
                        color: InfernalColors.textMuted,
                        size: 18,
                      ),
                      onTap: () =>
                          context.go('${AppRoutes.appointments}/${appt.id}'),
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }
}

class _ClientQuotesSection extends ConsumerWidget {
  const _ClientQuotesSection({required this.clientId});

  final int clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quotesAsync = ref.watch(allQuotesProvider);
    return quotesAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (quotes) {
        final matching = quotes.where((q) => q.clientId == clientId).toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        final visible = matching.take(5).toList();
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: InfernalSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'QUOTES',
                style: TextStyle(
                  color: InfernalColors.arcane,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: InfernalSpacing.xs),
              if (visible.isEmpty)
                const Text(
                  'No quotes created yet.',
                  style: TextStyle(
                    color: InfernalColors.textMuted,
                    fontSize: 13,
                  ),
                )
              else
                for (final q in visible)
                  Card(
                    color: InfernalColors.surface,
                    margin: const EdgeInsets.only(bottom: InfernalSpacing.xs),
                    child: ListTile(
                      dense: true,
                      leading: const Icon(
                        Icons.request_quote,
                        color: InfernalColors.arcane,
                        size: 18,
                      ),
                      title: Text(
                        q.placement.trim().isEmpty ? q.style : q.placement,
                        style: const TextStyle(
                          color: InfernalColors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        q.priceLow == q.priceHigh
                            ? '\$${q.priceLow.toStringAsFixed(0)} — ${DateFormat('MMM d, y').format(q.createdAt)}'
                            : '\$${q.priceLow.toStringAsFixed(0)}–\$${q.priceHigh.toStringAsFixed(0)} — ${DateFormat('MMM d, y').format(q.createdAt)}',
                        style: const TextStyle(
                          color: InfernalColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                      trailing: const Icon(
                        Icons.chevron_right,
                        color: InfernalColors.textMuted,
                        size: 18,
                      ),
                      onTap: () => context.go('${AppRoutes.quotes}/${q.id}'),
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }
}

Future<void> _showQuickEmailSheet(
  BuildContext context,
  WidgetRef ref, {
  required int clientId,
  required String clientName,
  required String clientEmail,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: InfernalColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => _QuickEmailSheet(
      parentContext: context,
      clientId: clientId,
      clientName: clientName,
      clientEmail: clientEmail,
    ),
  );
}

class _QuickEmailSheet extends ConsumerStatefulWidget {
  const _QuickEmailSheet({
    required this.parentContext,
    required this.clientId,
    required this.clientName,
    required this.clientEmail,
  });

  final BuildContext parentContext;
  final int clientId;
  final String clientName;
  final String clientEmail;

  @override
  ConsumerState<_QuickEmailSheet> createState() => _QuickEmailSheetState();
}

class _QuickEmailSheetState extends ConsumerState<_QuickEmailSheet> {
  final _subjectCtrl = TextEditingController();
  final _bodyCtrl = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _subjectCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final message = _bodyCtrl.text.trim();
    if (message.isEmpty) return;
    setState(() => _sending = true);
    final messenger = ScaffoldMessenger.of(widget.parentContext);
    final navigator = Navigator.of(context);
    try {
      await ref
          .read(communicationsServiceProvider.notifier)
          .sendCommunication(
            CommunicationRitual(
              id: 0,
              clientId: widget.clientId,
              clientName: widget.clientName,
              type: 'Email',
              direction: 'OUTBOUND',
              subject: _subjectCtrl.text.trim(),
              content: message,
              sentAt: DateTime.now(),
              status: 'PENDING',
            ),
          );
      if (!mounted) return;
      navigator.pop();
      messenger.showSnackBar(
        const SnackBar(content: Text('Email queued for delivery.')),
      );
    } catch (error) {
      if (mounted) {
        setState(() => _sending = false);
      }
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not send email: ${friendlyErrorMessage(error)}'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: InfernalSpacing.md,
        right: InfernalSpacing.md,
        top: InfernalSpacing.md,
        bottom: MediaQuery.viewInsetsOf(context).bottom + InfernalSpacing.md,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'EMAIL ${widget.clientName.toUpperCase()}',
            style: const TextStyle(
              color: InfernalColors.blood,
              fontWeight: FontWeight.bold,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            widget.clientEmail,
            style: const TextStyle(
              color: InfernalColors.textMuted,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: InfernalSpacing.md),
          TextField(
            key: const ValueKey('quick-email-subject'),
            controller: _subjectCtrl,
            maxLength: 200,
            decoration: const InputDecoration(
              labelText: 'Subject (optional)',
              counterText: '',
            ),
          ),
          const SizedBox(height: InfernalSpacing.sm),
          TextField(
            key: const ValueKey('quick-email-body'),
            controller: _bodyCtrl,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Message'),
          ),
          const SizedBox(height: InfernalSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _sending ? null : () => Navigator.pop(context),
                child: const Text('CANCEL'),
              ),
              const SizedBox(width: InfernalSpacing.sm),
              ElevatedButton.icon(
                key: const ValueKey('quick-email-send'),
                onPressed: _sending ? null : _send,
                icon: _sending
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send),
                label: const Text('SEND'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
