import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/spots/domain/spot_models.dart';

void main() {
  test('PublicSpotProfile parses publicInquiriesEnabled with default true', () {
    final defaulted = PublicSpotProfile.fromJson({
      'slug': 'ink-steel',
      'display_name': 'Ink & Steel',
      'org_type': 'shop',
    });
    expect(defaulted.publicInquiriesEnabled, isTrue);

    final disabled = PublicSpotProfile.fromJson({
      'slug': 'ink-steel',
      'display_name': 'Ink & Steel',
      'org_type': 'shop',
      'public_inquiries_enabled': false,
    });
    expect(disabled.publicInquiriesEnabled, isFalse);
  });

  test('EditableSpotProfile parses publicInquiriesEnabled with default true', () {
    final defaulted = EditableSpotProfile.fromJson({
      'org_id': 'shop-a',
      'org_type': 'shop',
      'slug': 'ink-steel',
    });
    expect(defaulted.publicInquiriesEnabled, isTrue);

    final disabled = EditableSpotProfile.fromJson({
      'org_id': 'shop-a',
      'org_type': 'shop',
      'slug': 'ink-steel',
      'public_inquiries_enabled': false,
    });
    expect(disabled.publicInquiriesEnabled, isFalse);
  });

  test('SpotInquiry trims optional fields cleanly', () {
    final inquiry = SpotInquiry.fromJson({
      'id': 'inq-1',
      'org_id': 'shop-a',
      'client_name': 'Ada',
      'client_email': 'ada@example.com',
      'client_phone': '   ',
      'placement': 'Forearm',
      'style': 'Blackwork',
      'description': 'Fine line compass',
      'status': 'new',
      'converted_quote_id': 'quote-uuid-1',
      'created_at': '2026-12-31T12:00:00Z',
    });
    expect(inquiry.clientPhone, isNull);
    expect(inquiry.style, 'Blackwork');
    expect(inquiry.status, 'new');
    expect(inquiry.convertedQuoteId, 'quote-uuid-1');
  });
}
