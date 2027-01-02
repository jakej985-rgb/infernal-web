import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/clients/data/clients_provider.dart';
import 'package:infernal_ink_steel/features/quotes/data/quotes_provider.dart';
import 'package:infernal_ink_steel/features/quotes/presentation/quotes_list_page.dart';
import 'package:infernal_ink_steel/shared/data/infernal_labels_provider.dart';
import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:infernal_ink_steel/shared/domain/client.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/quote.dart';

class _FakeLabelMode extends LabelModeNotifier {
  @override
  String build() => kLabelModeStandard;
}

Client _client(int id, String first, String last) => Client(
  id: id,
  firstName: first,
  lastName: last,
  middleName: '',
  phone: '',
  email: '$first@example.com'.toLowerCase(),
  notes: '',
  visits: 0,
  photoPath: '',
  status: ClientStatus.bound,
  createdAt: DateTime(2026, 1, 1),
  lastModifiedUtc: DateTime(2026, 1, 1),
  lastModifiedBy: 'test',
  isDeleted: false,
  syncId: 'c-$id',
);

Quote _quote({
  required int id,
  required int clientId,
  required String placement,
  required double low,
  required double high,
  String depositStatus = 'pending',
  String? convertedUuid,
}) => Quote(
  id: id,
  clientId: clientId,
  artistId: 1,
  placement: placement,
  style: 'Custom',
  priceLow: low,
  priceHigh: high,
  depositStatus: depositStatus,
  convertedAppointmentUuid: convertedUuid,
  createdAt: DateTime(2027, 1, 1),
);

void main() {
  test('formatQuotePriceLabel prints single flat price when low == high', () {
    expect(formatQuotePriceLabel(65, 65), '\$65');
    expect(formatQuotePriceLabel(200, 350), '\$200 - \$350');
  });

  testWidgets('QuotesListPage displays client names, filters by status, and searches by client', (
    tester,
  ) async {
    final quotes = [
      _quote(id: 1, clientId: 10, placement: 'Septum', low: 65, high: 65),
      _quote(
        id: 2,
        clientId: 20,
        placement: 'Half Sleeve',
        low: 800,
        high: 1000,
        depositStatus: 'paid',
      ),
      _quote(
        id: 3,
        clientId: 10,
        placement: 'Back Piece',
        low: 1500,
        high: 2000,
        convertedUuid: 'appt-uuid-3',
      ),
    ];
    final clients = [
      _client(10, 'Ada', 'Lovelace'),
      _client(20, 'Grace', 'Hopper'),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          labelModeProvider.overrideWith(_FakeLabelMode.new),
          orgLabelsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          allQuotesProvider.overrideWith((ref) => Stream.value(quotes)),
          allClientsProvider.overrideWith((ref) => Stream.value(clients)),
        ],
        child: const MaterialApp(home: QuotesListPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Ada Lovelace'), findsNWidgets(2));
    expect(find.text('Grace Hopper'), findsOneWidget);
    expect(find.text('\$65'), findsOneWidget);
    expect(find.text('BOOKED'), findsOneWidget);
    expect(find.text('DEPOSIT PAID'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('quote-filter-booked')));
    await tester.pumpAndSettle();
    expect(find.text('Back Piece'), findsOneWidget);
    expect(find.text('Septum'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('quote-filter-all')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'grace');
    await tester.pumpAndSettle();
    expect(find.text('Half Sleeve'), findsOneWidget);
    expect(find.text('Septum'), findsNothing);
  });
}
