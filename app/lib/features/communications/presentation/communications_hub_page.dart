import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/theme/tokens.dart';
import '../../../shared/presentation/widgets/neon_divider.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/url_launcher_helper.dart';
import '../data/communications_provider.dart';
import '../domain/message_templates.dart';
import '../../clients/data/clients_provider.dart';
import '../../../../shared/domain/client.dart' as domain;
import '../../../../shared/domain/communication.dart';

class CommunicationsHubPage extends ConsumerStatefulWidget {
  const CommunicationsHubPage({super.key});

  @override
  ConsumerState<CommunicationsHubPage> createState() =>
      _CommunicationsHubPageState();
}

class _CommunicationsHubPageState extends ConsumerState<CommunicationsHubPage> {
  final TextEditingController _subjectController = TextEditingController();
  final TextEditingController _messageController = TextEditingController();
  domain.Client? _selectedClient;
  String _selectedType = 'SMS';
  bool _filterBySelectedClient = false;

  @override
  void dispose() {
    _subjectController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _sendInvocation() async {
    if (_messageController.text.isEmpty) return;

    final content = _messageController.text;
    final subject = _selectedType == 'Email'
        ? _subjectController.text.trim()
        : '';
    final clientName = _selectedClient != null
        ? '${_selectedClient!.firstName} ${_selectedClient!.lastName}'
        : 'Unknown Soul';

    final ritual = CommunicationRitual(
      id: 0,
      clientId: _selectedClient?.id,
      clientName: clientName,
      type: _selectedType,
      direction: 'OUTBOUND',
      subject: subject,
      content: content,
      sentAt: DateTime.now(),
      status: _selectedType == 'Email' ? 'PENDING' : 'SENT',
    );

    await ref
        .read(communicationsServiceProvider.notifier)
        .sendCommunication(ritual);
    _subjectController.clear();
    _messageController.clear();
    setState(() {
      _selectedClient = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final communicationsAsync = ref.watch(communicationsProvider);

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: const Text(
          'COMMUNICATIONS',
          style: TextStyle(letterSpacing: 3),
        ),
        centerTitle: false,
        backgroundColor: InfernalColors.surface,
        elevation: 0,
      ),
      body: Column(
        children: [
          const NeonDivider(blurRadius: 8),
          Expanded(
            child: communicationsAsync.when(
              data: (rituals) {
                final filtered = _filterBySelectedClient &&
                        _selectedClient != null
                    ? rituals
                        .where((r) => r.clientId == _selectedClient!.id)
                        .toList()
                    : rituals;
                return filtered.isEmpty
                    ? _buildEmptyState()
                    : _buildRitualList(filtered);
              },
              loading: () => const Center(
                child: CircularProgressIndicator(color: InfernalColors.blood),
              ),
              error: (err, stack) => Center(
                child: Text(
                  'Ritual error: $err',
                  style: const TextStyle(color: InfernalColors.error),
                ),
              ),
            ),
          ),
          if (_selectedClient != null) _buildRecipientIndicator(),
          _buildRitualComposer(),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.auto_fix_high,
            size: 64,
            color: InfernalColors.textMuted.withValues(alpha: 0.3),
          ),
          const SizedBox(height: InfernalSpacing.md),
          const Text(
            'NO RECENT INVOCATIONS',
            style: TextStyle(color: InfernalColors.textMuted, letterSpacing: 2),
          ),
        ],
      ),
    );
  }

  Widget _buildRitualList(List<CommunicationRitual> rituals) {
    return ListView.builder(
      padding: const EdgeInsets.all(InfernalSpacing.md),
      reverse: true, // Show latest at bottom
      itemCount: rituals.length,
      itemBuilder: (context, index) {
        final ritual = rituals[rituals.length - 1 - index];
        final isOut = ritual.direction == 'OUTBOUND';

        return Padding(
          padding: const EdgeInsets.only(bottom: InfernalSpacing.md),
          child: Row(
            mainAxisAlignment: !isOut
                ? MainAxisAlignment.start
                : MainAxisAlignment.end,
            children: [
              if (!isOut) _buildAvatar(ritual.clientName),
              const SizedBox(width: InfernalSpacing.sm),
              Flexible(
                child: NeonPlate(
                  color: !isOut ? InfernalColors.arcane : InfernalColors.blood,
                  padding: const EdgeInsets.all(InfernalSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            !isOut ? ritual.clientName : 'ME',
                            style: const TextStyle(
                              color: InfernalColors.textPrimary,
                              fontWeight: FontWeight.bold,
                              fontSize: 10,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _formatTime(ritual.sentAt),
                            style: const TextStyle(
                              color: InfernalColors.textMuted,
                              fontSize: 9,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      if (ritual.subject.isNotEmpty) ...[
                        Text(
                          ritual.subject,
                          style: const TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 2),
                      ],
                      Text(
                        ritual.content,
                        style: const TextStyle(
                          color: InfernalColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: InfernalSpacing.sm),
              if (isOut) _buildAvatar('Me'),
            ],
          ),
        );
      },
    );
  }

  String _formatTime(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    return '${dt.day}/${dt.month}';
  }

  Widget _buildAvatar(String name) {
    return CircleAvatar(
      radius: 18,
      backgroundColor: InfernalColors.surfaceElevated,
      child: Text(
        name.isEmpty ? '?' : name[0].toUpperCase(),
        style: const TextStyle(
          color: InfernalColors.blood,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildRecipientIndicator() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: InfernalColors.surfaceElevated,
      child: Row(
        children: [
          const Icon(Icons.person_pin, color: InfernalColors.arcane, size: 16),
          const SizedBox(width: 8),
          Text(
            'TO: ${_selectedClient!.firstName} ${_selectedClient!.lastName}'
                .toUpperCase(),
            style: const TextStyle(
              color: InfernalColors.arcane,
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
          const Spacer(),
          FilterChip(
            label: const Text('Filter', style: TextStyle(fontSize: 10)),
            selected: _filterBySelectedClient,
            onSelected: (val) =>
                setState(() => _filterBySelectedClient = val),
          ),
          const SizedBox(width: InfernalSpacing.xs),
          IconButton(
            icon: const Icon(
              Icons.close,
              size: 16,
              color: InfernalColors.textMuted,
            ),
            onPressed: () => setState(() {
              _selectedClient = null;
              _filterBySelectedClient = false;
            }),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
        ],
      ),
    );
  }

  Widget _buildRitualComposer() {
    return Container(
      padding: const EdgeInsets.all(InfernalSpacing.md),
      decoration: const BoxDecoration(
        color: InfernalColors.surface,
        border: Border(top: BorderSide(color: InfernalColors.divider)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final tpl in kQuickMessageTemplates)
                    Padding(
                      padding: const EdgeInsets.only(right: InfernalSpacing.xs),
                      child: ActionChip(
                        key: ValueKey('comm-template-${tpl.id}'),
                        label: Text(
                          tpl.label,
                          style: const TextStyle(fontSize: 11),
                        ),
                        backgroundColor: InfernalColors.surfaceElevated,
                        side: const BorderSide(color: InfernalColors.border),
                        onPressed: () {
                          setState(() {
                            if (_selectedType == 'Email') {
                              _subjectController.text = tpl.subject;
                            }
                            _messageController.text = tpl.body;
                          });
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: InfernalSpacing.xs),
          if (_selectedType == 'SMS')
            Padding(
              padding: const EdgeInsets.only(bottom: InfernalSpacing.xs),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Logs message in studio history (automated SMS gateway '
                      'not configured yet).',
                      style: TextStyle(
                        color: InfernalColors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  if (_selectedClient != null &&
                      _selectedClient!.phone.trim().isNotEmpty)
                    TextButton.icon(
                      key: const ValueKey('comm-open-sms-app'),
                      onPressed: () {
                        final uri = buildSmsLaunchUri(
                          phone: _selectedClient!.phone,
                          body: _messageController.text,
                        );
                        if (uri == null) return;
                        try {
                          openUrl(uri.toString());
                        } on UnsupportedError {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'SMS launch is not supported on this platform.',
                              ),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.open_in_new, size: 14),
                      label: const Text(
                        'OPEN SMS APP',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                ],
              ),
            ),
          if (_selectedType == 'Email') ...[
            TextField(
              key: const ValueKey('comm-email-subject'),
              controller: _subjectController,
              maxLength: 200,
              decoration: InputDecoration(
                hintText: 'Subject (optional)',
                counterText: '',
                hintStyle: const TextStyle(color: InfernalColors.textMuted),
                filled: true,
                fillColor: InfernalColors.background,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(InfernalRadius.pill),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
              ),
              style: const TextStyle(
                color: InfernalColors.textPrimary,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: InfernalSpacing.sm),
          ],
          Row(
            children: [
          IconButton(
            icon: const Icon(
              Icons.person_add_outlined,
              color: InfernalColors.blood,
            ),
            onPressed: _showClientPicker,
          ),
          const SizedBox(width: InfernalSpacing.xs),
          DropdownButton<String>(
            value: _selectedType,
            dropdownColor: InfernalColors.surface,
            underline: const SizedBox(),
            icon: Icon(
              _selectedType == 'Email' ? Icons.email_outlined : Icons.sms_outlined,
              color: InfernalColors.blood,
              size: 20,
            ),
            items: const [
              DropdownMenuItem(
                value: 'SMS',
                child: Text('SMS', style: TextStyle(color: InfernalColors.textPrimary, fontSize: 11)),
              ),
              DropdownMenuItem(
                value: 'Email',
                child: Text('Email', style: TextStyle(color: InfernalColors.textPrimary, fontSize: 11)),
              ),
            ],
            onChanged: (val) {
              if (val != null) {
                setState(() {
                  _selectedType = val;
                });
              }
            },
          ),
          const SizedBox(width: InfernalSpacing.sm),
          Expanded(
            child: TextField(
              controller: _messageController,
              decoration: InputDecoration(
                hintText: _selectedType == 'Email' ? 'Inscribe thy email...' : 'Speak thy SMS invocation...',
                hintStyle: const TextStyle(color: InfernalColors.textMuted),
                filled: true,
                fillColor: InfernalColors.background,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(InfernalRadius.pill),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              ),
              style: const TextStyle(color: InfernalColors.textPrimary),
              onSubmitted: (_) => _sendInvocation(),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.send, color: InfernalColors.arcane),
            onPressed: _sendInvocation,
          ),
            ],
          ),
        ],
      ),
    );
  }

  void _showClientPicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: InfernalColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(InfernalRadius.lg),
        ),
      ),
      builder: (context) {
        return Consumer(
          builder: (context, ref, _) {
            final clientsAsync = ref.watch(filteredClientsProvider);
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(InfernalSpacing.md),
                  child: TextField(
                    decoration: const InputDecoration(
                      hintText: 'Search for a soul...',
                      prefixIcon: Icon(
                        Icons.search,
                        color: InfernalColors.blood,
                      ),
                    ),
                    onChanged: (val) =>
                        ref.read(clientSearchQueryProvider.notifier).set(val),
                  ),
                ),
                Expanded(
                  child: clientsAsync.when(
                    data: (clients) => ListView.builder(
                      itemCount: clients.length,
                      itemBuilder: (context, index) {
                        final client = clients[index];
                        return ListTile(
                          title: Text(
                            '${client.firstName} ${client.lastName}',
                            style: const TextStyle(
                              color: InfernalColors.textPrimary,
                            ),
                          ),
                          subtitle: Text(
                            client.phone,
                            style: const TextStyle(
                              color: InfernalColors.textMuted,
                            ),
                          ),
                          onTap: () {
                            setState(() => _selectedClient = client);
                            Navigator.pop(context);
                          },
                        );
                      },
                    ),
                    loading: () => const Center(
                      child: CircularProgressIndicator(
                        color: InfernalColors.blood,
                      ),
                    ),
                    error: (err, _) => Center(child: Text('Error: $err')),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
