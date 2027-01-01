import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/data/org_provider.dart';

class CalendarFeedMetadata {
  const CalendarFeedMetadata({
    required this.active,
    this.label,
    this.lastAccessedAt,
    this.createdAt,
  });

  final bool active;
  final String? label;
  final DateTime? lastAccessedAt;
  final DateTime? createdAt;

  factory CalendarFeedMetadata.fromResponse(Map<String, dynamic> data) {
    final feed = data['feed'];
    final map = feed is Map ? Map<String, dynamic>.from(feed) : null;
    return CalendarFeedMetadata(
      active: data['active'] == true,
      label: map?['label'] as String?,
      lastAccessedAt: map?['last_accessed_at'] is String
          ? DateTime.tryParse(map!['last_accessed_at'] as String)?.toLocal()
          : null,
      createdAt: map?['created_at'] is String
          ? DateTime.tryParse(map!['created_at'] as String)?.toLocal()
          : null,
    );
  }
}

class CalendarFeedService {
  const CalendarFeedService(this._ref);
  final Ref _ref;

  String get _orgId => _ref.read(orgIdProvider);

  Future<Map<String, dynamic>> _invoke(String action) async {
    final res = await Supabase.instance.client.functions.invoke(
      'manage-calendar-feed',
      body: {'orgId': _orgId, 'action': action},
    );
    if (res.status < 200 || res.status >= 300 || res.data is! Map) {
      final err = res.data is Map ? res.data['error'] : null;
      throw Exception(err is String ? err : 'Calendar feed request failed.');
    }
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<CalendarFeedMetadata> fetchStatus() async {
    final data = await _invoke('status');
    return CalendarFeedMetadata.fromResponse(data);
  }

  Future<({CalendarFeedMetadata metadata, String feedUrl})> rotate() async {
    final data = await _invoke('rotate');
    final feedUrl = data['feedUrl'] as String? ?? '';
    if (feedUrl.isEmpty) {
      throw Exception('Missing feed URL from server.');
    }
    return (
      metadata: CalendarFeedMetadata.fromResponse(data),
      feedUrl: feedUrl,
    );
  }

  Future<void> revoke() async {
    await _invoke('revoke');
  }
}

final calendarFeedServiceProvider = Provider<CalendarFeedService>((ref) {
  ref.watch(orgIdProvider);
  return CalendarFeedService(ref);
});

final calendarFeedStatusProvider =
    FutureProvider.autoDispose<CalendarFeedMetadata>((ref) {
  final orgId = ref.watch(orgIdProvider).trim();
  if (isUnresolvedOrgId(orgId)) {
    return Future.value(const CalendarFeedMetadata(active: false));
  }
  return ref.read(calendarFeedServiceProvider).fetchStatus();
});
