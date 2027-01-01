import '../../../shared/domain/communication.dart';

const String kUnassignedThreadKey = 'unassigned';
const String kUnassignedThreadLabel = 'Unassigned';

/// Returns the canonical thread key for a client ID or legacy client name.
String threadKeyForClient({int? clientId, String? clientName}) {
  if (clientId != null) {
    return 'client:$clientId';
  }
  final normalized = (clientName ?? '').trim().toLowerCase();
  if (normalized.isEmpty ||
      normalized == 'unknown soul' ||
      normalized == 'unassigned') {
    return kUnassignedThreadKey;
  }
  return 'name:$normalized';
}

/// Returns the display label for a thread based on client metadata.
String threadDisplayName({int? clientId, String? clientName}) {
  final trimmed = (clientName ?? '').trim();
  final lower = trimmed.toLowerCase();
  if (trimmed.isEmpty || lower == 'unknown soul' || lower == 'unassigned') {
    return kUnassignedThreadLabel;
  }
  return trimmed;
}

/// Groups all messages belonging to one client (or Unassigned legacy logs).
class ConversationThread {
  const ConversationThread({
    required this.key,
    required this.clientId,
    required this.displayName,
    required this.messages,
  });

  final String key;
  final int? clientId;
  final String displayName;

  /// Chronologically ordered oldest → newest for chat rendering.
  final List<CommunicationRitual> messages;

  CommunicationRitual get latestMessage => messages.last;

  DateTime get latestAt => latestMessage.sentAt;

  bool get isUnassigned => key == kUnassignedThreadKey;
}

/// Groups [rituals] into Messenger-style threads sorted by most recent message.
///
/// Applies [typeFilter] (`ALL`, `SMS`, or `Email`) before grouping and matches
/// [searchQuery] against thread display name, subject, and message contents.
List<ConversationThread> groupCommunicationThreads(
  List<CommunicationRitual> rituals, {
  String searchQuery = '',
  String typeFilter = 'ALL',
}) {
  final normalizedType = typeFilter.trim().toUpperCase();
  final query = searchQuery.trim().toLowerCase();

  final buckets = <String, List<CommunicationRitual>>{};
  final clientIds = <String, int?>{};
  final names = <String, String>{};

  for (final ritual in rituals) {
    if (normalizedType != 'ALL' &&
        ritual.type.trim().toUpperCase() != normalizedType) {
      continue;
    }
    final key = threadKeyForClient(
      clientId: ritual.clientId,
      clientName: ritual.clientName,
    );
    buckets.putIfAbsent(key, () => []).add(ritual);
    clientIds[key] ??= ritual.clientId;
    final candidateName = threadDisplayName(
      clientId: ritual.clientId,
      clientName: ritual.clientName,
    );
    if (!names.containsKey(key) ||
        (names[key] == kUnassignedThreadLabel &&
            candidateName != kUnassignedThreadLabel)) {
      names[key] = candidateName;
    }
  }

  final threads = <ConversationThread>[];
  for (final entry in buckets.entries) {
    final sorted = [...entry.value]
      ..sort((a, b) => a.sentAt.compareTo(b.sentAt));
    final displayName = names[entry.key] ?? kUnassignedThreadLabel;

    if (query.isNotEmpty) {
      final matchesName = displayName.toLowerCase().contains(query);
      final matchesMessage = sorted.any(
        (m) =>
            m.content.toLowerCase().contains(query) ||
            m.subject.toLowerCase().contains(query),
      );
      if (!matchesName && !matchesMessage) {
        continue;
      }
    }

    threads.add(
      ConversationThread(
        key: entry.key,
        clientId: clientIds[entry.key],
        displayName: displayName,
        messages: sorted,
      ),
    );
  }

  threads.sort((a, b) => b.latestAt.compareTo(a.latestAt));
  return threads;
}

/// Compact timestamp suitable for thread list rows and message bubbles.
String formatThreadTimestamp(DateTime dt, {DateTime? now}) {
  final ref = now ?? DateTime.now();
  final diff = ref.difference(dt);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inHours < 1) return '${diff.inMinutes}m';
  if (diff.inDays < 1) return '${diff.inHours}h';
  if (diff.inDays < 7) return '${diff.inDays}d';
  return '${dt.month}/${dt.day}';
}
