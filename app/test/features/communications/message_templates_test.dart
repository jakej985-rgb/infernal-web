import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/communications/domain/message_templates.dart';

void main() {
  test('quick message templates provide expected core presets', () {
    final ids = kQuickMessageTemplates.map((t) => t.id).toSet();
    expect(ids, containsAll(['bring_id', 'reschedule', 'aftercare', 'deposit']));
  });

  test('buildSmsLaunchUri sanitizes phone numbers and handles empty phone', () {
    expect(buildSmsLaunchUri(phone: '   ', body: 'hi'), isNull);
    final uri = buildSmsLaunchUri(phone: '(555) 123-4567', body: 'See you soon');
    expect(uri, isNotNull);
    expect(uri!.scheme, 'sms');
    expect(uri.path, '5551234567');
    expect(uri.queryParameters['body'], 'See you soon');
  });
}
