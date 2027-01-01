import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/shared/core/services/calendar_feed_service.dart';

void main() {
  test('CalendarFeedMetadata parses inactive and active payloads', () {
    final inactive = CalendarFeedMetadata.fromResponse({
      'active': false,
      'feed': null,
    });
    expect(inactive.active, isFalse);
    expect(inactive.label, isNull);
    expect(inactive.lastAccessedAt, isNull);

    final active = CalendarFeedMetadata.fromResponse({
      'active': true,
      'feed': {
        'label': 'Main Studio Feed',
        'last_accessed_at': '2026-12-31T18:00:00Z',
        'created_at': '2026-12-31T17:00:00Z',
      },
    });
    expect(active.active, isTrue);
    expect(active.label, 'Main Studio Feed');
    expect(active.lastAccessedAt, isNotNull);
    expect(active.createdAt, isNotNull);
  });
}
