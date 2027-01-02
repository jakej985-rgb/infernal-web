import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router.dart';
import '../../../app/theme/tokens.dart';
import '../../../shared/domain/client.dart' as domain;
import '../../../shared/domain/communication.dart';
import '../../../shared/presentation/widgets/neon_divider.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/error_message_helper.dart';
import '../../../shared/util/url_launcher_helper.dart';
import '../../clients/data/clients_provider.dart';
import '../data/communications_provider.dart';
import '../domain/conversation_threads.dart';
import '../domain/message_templates.dart';

class CommunicationsHubPage extends ConsumerStatefulWidget {
  const CommunicationsHubPage({super.key});

  @override
  ConsumerState<CommunicationsHubPage> createState() =>
      _CommunicationsHubPageState();
}

class _CommunicationsHubPageState extends ConsumerState<CommunicationsHubPage> {
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _subjectController = TextEditingController();
  final TextEditingController _messageController = TextEditingController();

  String _searchQuery = '';
  String _typeFilter = 'ALL';
  String _selectedType = 'SMS';
  String? _selectedThreadKey;
  domain.Client? _draftClient;
  bool _mobileShowingThread = false;
  final Set<int> _retryingIds = {};

  @override
  void dispose() {
    _searchController.dispose();
    _subjectController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  domain.Client? _resolveClientById(List<domain.Client> clients, int? id) {
    if (id == null) return null;
    for (final client in clients) {
      if (client.id == id) return client;
    }
    return null;
  }

  Future<void> _retryFailedEmail(CommunicationRitual ritual) async {
    if (_retryingIds.contains(ritual.id)) return;
    setState(() => _retryingIds.add(ritual.id));
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(communicationsServiceProvider.notifier)
          .sendCommunication(
            CommunicationRitual(
              id: 0,
              clientId: ritual.clientId,
              clientName: ritual.clientName,
              type: 'Email',
              direction: 'OUTBOUND',
              subject: ritual.subject,
              content: ritual.content,
              sentAt: DateTime.now(),
              status: 'PENDING',
            ),
          );
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('Retry queued for delivery.')),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text('Could not retry email: ${friendlyErrorMessage(e)}'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _retryingIds.remove(ritual.id));
      }
    }
  }

  Future<void> _sendMessage({
    required domain.Client? recipient,
    required String fallbackName,
    required String activeThreadKey,
  }) async {
    final content = _messageController.text.trim();
    if (content.isEmpty) return;

    final subject =
        _selectedType == 'Email' ? _subjectController.text.trim() : '';
    final clientName = recipient != null
        ? '${recipient.firstName} ${recipient.lastName}'.trim()
        : fallbackName;

    final ritual = CommunicationRitual(
      id: 0,
      clientId: recipient?.id,
      clientName: clientName.isEmpty ? kUnassignedThreadLabel : clientName,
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
    if (!mounted) return;
    _subjectController.clear();
    _messageController.clear();
    setState(() {
      _selectedThreadKey = activeThreadKey;
      _draftClient = recipient;
    });
  }

  void _selectThread(ConversationThread thread, List<domain.Client> clients) {
    setState(() {
      _selectedThreadKey = thread.key;
      _draftClient = _resolveClientById(clients, thread.clientId);
      _mobileShowingThread = true;
    });
  }

  Future<void> _openClientPicker() async {
    final picked = await showModalBottomSheet<domain.Client>(
      context: context,
      isScrollControlled: true,
      backgroundColor: InfernalColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(InfernalRadius.lg),
        ),
      ),
      builder: (_) => const _ClientPickerSheet(),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _draftClient = picked;
      _selectedThreadKey = threadKeyForClient(
        clientId: picked.id,
        clientName: '${picked.firstName} ${picked.lastName}',
      );
      _mobileShowingThread = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final communicationsAsync = ref.watch(communicationsProvider);
    final clients = ref.watch(allClientsProvider).asData?.value ?? const [];
    final isWide = MediaQuery.sizeOf(context).width >= 800;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        leading: !isWide
            ? (_mobileShowingThread
                  ? IconButton(
                      key: const ValueKey('comms-mobile-back'),
                      icon: const Icon(Icons.arrow_back),
                      tooltip: 'Back to conversations',
                      onPressed: () =>
                          setState(() => _mobileShowingThread = false),
                    )
                  : IconButton(
                      key: const ValueKey('comms-drawer-button'),
                      icon: const Icon(Icons.menu),
                      tooltip: 'Open menu',
                      onPressed: () => Scaffold.of(context).openDrawer(),
                    ))
            : null,
        title: const Text(
          'COMMUNICATIONS',
          style: TextStyle(letterSpacing: 3),
        ),
        centerTitle: false,
        backgroundColor: InfernalColors.surface,
        elevation: 0,
        actions: [
          IconButton(
            key: const ValueKey('comms-new-message-button'),
            tooltip: 'New message to client',
            icon: const Icon(Icons.edit_square, color: InfernalColors.gold),
            onPressed: _openClientPicker,
          ),
        ],
      ),
      body: Column(
        children: [
          const NeonDivider(blurRadius: 8),
          Expanded(
            child: communicationsAsync.when(
              loading: () => const Center(
                child: CircularProgressIndicator(color: InfernalColors.blood),
              ),
              error: (err, _) => Center(
                child: Text(
                  'Could not load messages: ${friendlyErrorMessage(err)}',
                  style: const TextStyle(color: InfernalColors.error),
                ),
              ),
              data: (rituals) {
                final threads = groupCommunicationThreads(
                  rituals,
                  searchQuery: _searchQuery,
                  typeFilter: _typeFilter,
                );
                final activeDraftKey = _draftClient != null
                    ? threadKeyForClient(
                        clientId: _draftClient!.id,
                        clientName:
                            '${_draftClient!.firstName} ${_draftClient!.lastName}',
                      )
                    : null;

                ConversationThread? activeThread;
                if (_selectedThreadKey != null) {
                  for (final t in threads) {
                    if (t.key == _selectedThreadKey) {
                      activeThread = t;
                      break;
                    }
                  }
                }
                if (activeThread == null &&
                    activeDraftKey == null &&
                    isWide &&
                    threads.isNotEmpty) {
                  activeThread = threads.first;
                }

                final recipient = activeThread != null
                    ? _resolveClientById(clients, activeThread.clientId)
                    : _draftClient;
                final activeKey =
                    activeThread?.key ?? activeDraftKey ?? kUnassignedThreadKey;
                final activeName = activeThread?.displayName ??
                    (recipient != null
                        ? '${recipient.firstName} ${recipient.lastName}'.trim()
                        : kUnassignedThreadLabel);
                final activeClientId = activeThread?.clientId ?? recipient?.id;

                final sidebar = _buildSidebar(
                  threads: threads,
                  clients: clients,
                  activeKey: activeThread?.key ?? activeDraftKey,
                  draftClient:
                      activeThread == null && activeDraftKey != null
                          ? _draftClient
                          : null,
                );
                final threadPane = _buildThreadPane(
                  activeThread: activeThread,
                  recipient: recipient,
                  activeKey: activeKey,
                  activeName: activeName,
                  activeClientId: activeClientId,
                  hasAnySelection:
                      activeThread != null || activeDraftKey != null,
                );

                if (isWide) {
                  return Row(
                    children: [
                      SizedBox(width: 310, child: sidebar),
                      const VerticalDivider(
                        width: 1,
                        color: InfernalColors.border,
                      ),
                      Expanded(child: threadPane),
                    ],
                  );
                }
                return _mobileShowingThread ? threadPane : sidebar;
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSidebar({
    required List<ConversationThread> threads,
    required List<domain.Client> clients,
    required String? activeKey,
    required domain.Client? draftClient,
  }) {
    return Material(
      color: InfernalColors.surface,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(InfernalSpacing.sm),
            child: Column(
              children: [
                TextField(
                  key: const ValueKey('comms-thread-search'),
                  controller: _searchController,
                  style: const TextStyle(
                    color: InfernalColors.textPrimary,
                    fontSize: 13,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Search clients or messages...',
                    hintStyle: const TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 12,
                    ),
                    prefixIcon: const Icon(
                      Icons.search,
                      size: 18,
                      color: InfernalColors.textMuted,
                    ),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: InfernalColors.background,
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(InfernalRadius.pill),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (val) => setState(() => _searchQuery = val),
                ),
                const SizedBox(height: InfernalSpacing.xs),
                Row(
                  children: [
                    _buildFilterChip('ALL', 'All', 'comms-filter-all'),
                    const SizedBox(width: InfernalSpacing.xs),
                    _buildFilterChip('SMS', 'SMS', 'comms-filter-sms'),
                    const SizedBox(width: InfernalSpacing.xs),
                    _buildFilterChip('Email', 'Email', 'comms-filter-email'),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: InfernalColors.divider),
          Expanded(
            child: threads.isEmpty && draftClient == null
                ? _buildEmptySidebar()
                : ListView(
                    children: [
                      if (draftClient != null)
                        _buildDraftTile(draftClient, activeKey),
                      for (final thread in threads)
                        _buildThreadTile(
                          thread: thread,
                          isSelected: thread.key == activeKey,
                          onTap: () => _selectThread(thread, clients),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String value, String label, String keyName) {
    final selected = _typeFilter == value;
    return ChoiceChip(
      key: ValueKey(keyName),
      label: Text(label, style: const TextStyle(fontSize: 11)),
      selected: selected,
      visualDensity: VisualDensity.compact,
      selectedColor: InfernalColors.blood.withValues(alpha: 0.25),
      side: BorderSide(
        color: selected ? InfernalColors.blood : InfernalColors.border,
      ),
      onSelected: (_) => setState(() => _typeFilter = value),
    );
  }

  Widget _buildEmptySidebar() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(InfernalSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.forum_outlined,
              size: 40,
              color: InfernalColors.textMuted.withValues(alpha: 0.4),
            ),
            const SizedBox(height: InfernalSpacing.sm),
            const Text(
              'NO MESSAGES YET',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: InfernalColors.textMuted,
                letterSpacing: 1.8,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: InfernalSpacing.sm),
            TextButton.icon(
              onPressed: _openClientPicker,
              icon: const Icon(Icons.person_add_outlined, size: 16),
              label: const Text('Start a chat'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDraftTile(domain.Client client, String? activeKey) {
    final name = '${client.firstName} ${client.lastName}'.trim();
    final key = threadKeyForClient(clientId: client.id, clientName: name);
    final selected = activeKey == key;
    return ListTile(
      key: ValueKey('comms-draft-tile-$key'),
      selected: selected,
      selectedTileColor: InfernalColors.blood.withValues(alpha: 0.14),
      leading: _buildAvatar(name, isUnassigned: false),
      title: Text(
        name.isEmpty ? 'New client' : name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: InfernalColors.textPrimary,
          fontWeight: FontWeight.w600,
          fontSize: 14,
        ),
      ),
      subtitle: const Text(
        'New conversation',
        maxLines: 1,
        style: TextStyle(color: InfernalColors.gold, fontSize: 12),
      ),
      onTap: () => setState(() {
        _selectedThreadKey = key;
        _draftClient = client;
        _mobileShowingThread = true;
      }),
    );
  }

  Widget _buildThreadTile({
    required ConversationThread thread,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final latest = thread.latestMessage;
    final prefix = latest.direction == 'OUTBOUND' ? 'You: ' : '';
    final preview = latest.subject.isNotEmpty
        ? '$prefix${latest.subject} — ${latest.content}'
        : '$prefix${latest.content}';
    final channelIcon =
        latest.type == 'Email' ? Icons.email_outlined : Icons.sms_outlined;

    return ListTile(
      key: ValueKey('comms-thread-tile-${thread.key}'),
      selected: isSelected,
      selectedTileColor: InfernalColors.blood.withValues(alpha: 0.14),
      leading: _buildAvatar(
        thread.displayName,
        isUnassigned: thread.isUnassigned,
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(
              thread.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isSelected
                    ? InfernalColors.textPrimary
                    : InfernalColors.textPrimary.withValues(alpha: 0.9),
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                fontSize: 14,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            formatThreadTimestamp(thread.latestAt),
            style: const TextStyle(
              color: InfernalColors.textMuted,
              fontSize: 11,
            ),
          ),
        ],
      ),
      subtitle: Row(
        children: [
          Icon(channelIcon, size: 12, color: InfernalColors.textMuted),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              preview,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
      onTap: onTap,
    );
  }

  Widget _buildThreadPane({
    required ConversationThread? activeThread,
    required domain.Client? recipient,
    required String activeKey,
    required String activeName,
    required int? activeClientId,
    required bool hasAnySelection,
  }) {
    if (!hasAnySelection) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(InfernalSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.chat_bubble_outline,
                size: 48,
                color: InfernalColors.textMuted.withValues(alpha: 0.35),
              ),
              const SizedBox(height: InfernalSpacing.md),
              const Text(
                'Select a client thread or start a new message.',
                style: TextStyle(color: InfernalColors.textSecondary),
              ),
              const SizedBox(height: InfernalSpacing.md),
              OutlinedButton.icon(
                onPressed: _openClientPicker,
                icon: const Icon(Icons.person_add_outlined, size: 16),
                label: const Text('CHOOSE CLIENT'),
              ),
            ],
          ),
        ),
      );
    }

    final isUnassigned = activeKey == kUnassignedThreadKey;
    final messages = activeThread?.messages ?? const <CommunicationRitual>[];
    final subtitle = isUnassigned
        ? 'Legacy messages sent without a selected client'
        : '${messages.length} ${messages.length == 1 ? 'message' : 'messages'}';

    return Column(
      children: [
        _buildThreadHeader(
          name: activeName,
          subtitle: subtitle,
          clientId: activeClientId,
          isUnassigned: isUnassigned,
        ),
        const Divider(height: 1, color: InfernalColors.divider),
        Expanded(
          child: messages.isEmpty
              ? Center(
                  child: Text(
                    'Start a conversation with $activeName.',
                    style: const TextStyle(color: InfernalColors.textMuted),
                  ),
                )
              : _buildMessageList(messages, activeName),
        ),
        _buildComposer(
          recipient: recipient,
          activeThreadKey: activeKey,
          activeName: activeName,
        ),
      ],
    );
  }

  Widget _buildThreadHeader({
    required String name,
    required String subtitle,
    required int? clientId,
    required bool isUnassigned,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: InfernalSpacing.md,
        vertical: InfernalSpacing.sm,
      ),
      color: InfernalColors.surfaceElevated,
      child: Row(
        children: [
          _buildAvatar(name, isUnassigned: isUnassigned),
          const SizedBox(width: InfernalSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: InfernalColors.textMuted,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          if (clientId != null)
            IconButton(
              tooltip: 'Open client profile',
              icon: const Icon(
                Icons.open_in_new,
                size: 18,
                color: InfernalColors.gold,
              ),
              onPressed: () => context.push('${AppRoutes.clients}/$clientId'),
            ),
          TextButton.icon(
            onPressed: _openClientPicker,
            icon: const Icon(Icons.swap_horiz, size: 16),
            label: const Text('Switch', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageList(
    List<CommunicationRitual> messages,
    String threadName,
  ) {
    return ListView.builder(
      padding: const EdgeInsets.all(InfernalSpacing.md),
      reverse: true,
      itemCount: messages.length,
      itemBuilder: (context, index) {
        final ritual = messages[messages.length - 1 - index];
        final isOut = ritual.direction == 'OUTBOUND';
        final label = isOut
            ? 'YOU → $threadName'
            : threadName.toUpperCase();

        return Padding(
          padding: const EdgeInsets.only(bottom: InfernalSpacing.md),
          child: Row(
            mainAxisAlignment:
                isOut ? MainAxisAlignment.end : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (!isOut) ...[
                _buildAvatar(threadName, isUnassigned: false),
                const SizedBox(width: InfernalSpacing.sm),
              ],
              Flexible(
                child: NeonPlate(
                  color: isOut ? InfernalColors.blood : InfernalColors.arcane,
                  padding: const EdgeInsets.all(InfernalSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            label,
                            style: const TextStyle(
                              color: InfernalColors.textPrimary,
                              fontWeight: FontWeight.bold,
                              fontSize: 10,
                            ),
                          ),
                          Text(
                            '${ritual.type} · ${ritual.status}',
                            style: const TextStyle(
                              color: InfernalColors.textMuted,
                              fontSize: 9,
                            ),
                          ),
                          Text(
                            formatThreadTimestamp(ritual.sentAt),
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
                      if (isOut && ritual.type.toLowerCase() == 'email') ...[
                        if (ritual.status.toUpperCase() == 'FAILED') ...[
                          const SizedBox(height: InfernalSpacing.xs),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              key: ValueKey('comm-retry-${ritual.id}'),
                              style: TextButton.styleFrom(
                                foregroundColor: InfernalColors.gold,
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: _retryingIds.contains(ritual.id)
                                  ? null
                                  : () => _retryFailedEmail(ritual),
                              icon: const Icon(Icons.refresh, size: 14),
                              label: Text(
                                _retryingIds.contains(ritual.id)
                                    ? 'RETRYING...'
                                    : 'RETRY',
                              ),
                            ),
                          ),
                        ] else if (ritual.status.toUpperCase() ==
                            'UNCERTAIN') ...[
                          const SizedBox(height: InfernalSpacing.xs),
                          const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.warning_amber_rounded,
                                size: 14,
                                color: InfernalColors.warning,
                              ),
                              SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  'Delivery uncertain — check your Sent folder before resending.',
                                  style: TextStyle(
                                    color: InfernalColors.warning,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              if (isOut) ...[
                const SizedBox(width: InfernalSpacing.sm),
                _buildAvatar('Me', isUnassigned: false),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildAvatar(String name, {required bool isUnassigned}) {
    return CircleAvatar(
      radius: 18,
      backgroundColor: InfernalColors.surfaceElevated,
      child: isUnassigned
          ? const Icon(
              Icons.person_off_outlined,
              size: 16,
              color: InfernalColors.textMuted,
            )
          : Text(
              name.isEmpty ? '?' : name[0].toUpperCase(),
              style: const TextStyle(
                color: InfernalColors.blood,
                fontWeight: FontWeight.bold,
              ),
            ),
    );
  }

  Widget _buildComposer({
    required domain.Client? recipient,
    required String activeThreadKey,
    required String activeName,
  }) {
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
                  if (recipient != null && recipient.phone.trim().isNotEmpty)
                    TextButton.icon(
                      key: const ValueKey('comm-open-sms-app'),
                      onPressed: () {
                        final uri = buildSmsLaunchUri(
                          phone: recipient.phone,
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
              DropdownButton<String>(
                value: _selectedType,
                dropdownColor: InfernalColors.surface,
                underline: const SizedBox(),
                icon: Icon(
                  _selectedType == 'Email'
                      ? Icons.email_outlined
                      : Icons.sms_outlined,
                  color: InfernalColors.blood,
                  size: 20,
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'SMS',
                    child: Text(
                      'SMS',
                      style: TextStyle(
                        color: InfernalColors.textPrimary,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'Email',
                    child: Text(
                      'Email',
                      style: TextStyle(
                        color: InfernalColors.textPrimary,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _selectedType = val);
                  }
                },
              ),
              const SizedBox(width: InfernalSpacing.sm),
              Expanded(
                child: TextField(
                  controller: _messageController,
                  decoration: InputDecoration(
                    hintText: _selectedType == 'Email'
                        ? 'Write an email to $activeName...'
                        : 'Write an SMS to $activeName...',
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
                  onSubmitted: (_) => _sendMessage(
                    recipient: recipient,
                    fallbackName: activeName,
                    activeThreadKey: activeThreadKey,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('comms-send-button'),
                icon: const Icon(Icons.send, color: InfernalColors.arcane),
                onPressed: () => _sendMessage(
                  recipient: recipient,
                  fallbackName: activeName,
                  activeThreadKey: activeThreadKey,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ClientPickerSheet extends ConsumerStatefulWidget {
  const _ClientPickerSheet();

  @override
  ConsumerState<_ClientPickerSheet> createState() => _ClientPickerSheetState();
}

class _ClientPickerSheetState extends ConsumerState<_ClientPickerSheet> {
  final _queryCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clientsAsync = ref.watch(allClientsProvider);
    final q = _query.trim().toLowerCase();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(InfernalSpacing.md),
          child: TextField(
            controller: _queryCtrl,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Search clients...',
              prefixIcon: Icon(Icons.search, color: InfernalColors.blood),
            ),
            onChanged: (val) => setState(() => _query = val),
          ),
        ),
        Expanded(
          child: clientsAsync.when(
            loading: () => const Center(
              child: CircularProgressIndicator(color: InfernalColors.blood),
            ),
            error: (err, _) => Center(
              child: Text(
                'Could not load clients: ${friendlyErrorMessage(err)}',
              ),
            ),
            data: (clients) {
              final filtered = q.isEmpty
                  ? clients
                  : clients.where((c) {
                      final name = '${c.firstName} ${c.lastName}'.toLowerCase();
                      return name.contains(q) ||
                          c.email.toLowerCase().contains(q) ||
                          c.phone.toLowerCase().contains(q);
                    }).toList();
              if (filtered.isEmpty) {
                return const Center(
                  child: Text(
                    'No matching clients.',
                    style: TextStyle(color: InfernalColors.textMuted),
                  ),
                );
              }
              return ListView.builder(
                itemCount: filtered.length,
                itemBuilder: (context, index) {
                  final client = filtered[index];
                  return ListTile(
                    title: Text(
                      '${client.firstName} ${client.lastName}'.trim(),
                      style: const TextStyle(color: InfernalColors.textPrimary),
                    ),
                    subtitle: Text(
                      client.phone.isNotEmpty ? client.phone : client.email,
                      style: const TextStyle(color: InfernalColors.textMuted),
                    ),
                    onTap: () => Navigator.pop(context, client),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
