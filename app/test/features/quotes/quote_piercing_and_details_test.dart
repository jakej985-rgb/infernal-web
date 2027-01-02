import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/clients/data/clients_provider.dart';
import 'package:infernal_ink_steel/features/quotes/data/quotes_provider.dart';
import 'package:infernal_ink_steel/features/quotes/presentation/quote_details_page.dart';
import 'package:infernal_ink_steel/features/quotes/presentation/quote_form_page.dart';
import 'package:infernal_ink_steel/features/settings/data/settings_provider.dart';
import 'package:infernal_ink_steel/shared/data/infernal_labels_provider.dart';
import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:infernal_ink_steel/shared/domain/client.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/quote.dart';

Quote _makeQuote({
  int id = 1,
  int? clientId,
  String placement = 'Forearm',
  String style = 'Piercing',
  double width = 0,
  double height = 0,
  double priceLow = 65,
  double priceHigh = 65,
  double deposit = 20,
}) {
  return Quote(
    id: id,
    clientId: clientId,
    artistId: 1,
    placement: placement,
    style: style,
    width: width,
    height: height,
    priceLow: priceLow,
    priceHigh: priceHigh,
    recommendedDeposit: deposit,
    createdAt: DateTime(2027, 1, 2),
  );
}

Client _makeClient({String email = 'ada@example.com'}) => Client(
  id: 7,
  firstName: 'Ada',
  lastName: 'Lovelace',
  middleName: '',
  phone: '555-0100',
  email: email,
  notes: '',
  visits: 1,
  photoPath: '',
  status: ClientStatus.bound,
  createdAt: DateTime(2026, 1, 1),
  lastModifiedUtc: DateTime(2026, 1, 1),
  lastModifiedBy: 'test',
  isDeleted: false,
  syncId: 'client-uuid-7',
);

class _FakeLabelMode extends LabelModeNotifier {
  @override
  String build() => kLabelModeStandard;
}

void main() {
  test('detectQuotePricingMode infers mode cleanly', () {
    expect(
      detectQuotePricingMode(_makeQuote(style: 'Piercing', width: 0, height: 0)),
      QuotePricingMode.piercing,
    );
    expect(
      detectQuotePricingMode(_makeQuote(style: 'Flash', width: 0, height: 0)),
      QuotePricingMode.flatRate,
    );
    expect(
      detectQuotePricingMode(_makeQuote(style: 'Traditional', width: 4, height: 5)),
      QuotePricingMode.tattooHourly,
    );
  });

  test('calculateTattooHourlyQuote honors shop rate, floor, and deposit type', () {
    const pctSettings = ShopSettings(
      tattooPerHour: 200,
      shopMinimumRate: 120,
      depositType: 'percentage',
      depositAmount: 25,
    );
    final calc = calculateTattooHourlyQuote(
      width: 4,
      height: 5,
      averageComplexity: 3,
      settings: pctSettings,
    );
    expect(calc.priceLow, greaterThan(calc.hoursLow * 200));
    expect(calc.deposit, closeTo(calc.priceLow * 0.25, 0.01));

    const fixedSettings = ShopSettings(
      tattooPerHour: 100,
      shopMinimumRate: 500,
      depositType: 'fixed',
      depositAmount: 75,
    );
    final floored = calculateTattooHourlyQuote(
      width: 1,
      height: 1,
      averageComplexity: 1,
      settings: fixedSettings,
    );
    expect(floored.priceLow, 500);
    expect(floored.priceHigh, 500);
    expect(floored.deposit, 75);
  });

  testWidgets('QuoteDetailsPage hides complexity for 0x0 quote and shows client email action', (
    tester,
  ) async {
    final quote = _makeQuote(clientId: 7, placement: 'Septum', style: 'Piercing');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          labelModeProvider.overrideWith(_FakeLabelMode.new),
          orgLabelsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          quoteDetailProvider(1).overrideWith((ref) => Stream.value(quote)),
          clientDetailProvider(7).overrideWith((ref) => Stream.value(_makeClient())),
        ],
        child: const MaterialApp(home: QuoteDetailsPage(quoteId: '1')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Complexity Factors'), findsNothing);
    expect(find.text('0.0" x 0.0"'), findsNothing);
    expect(find.text('\$65'), findsOneWidget);
    expect(find.byKey(const ValueKey('quote-client-card')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('quote-email-estimate-button')),
      findsOneWidget,
    );
  });

  testWidgets('QuoteDetailsPage hides EMAIL ESTIMATE when client has no email', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final quote = _makeQuote(
      clientId: 7,
      placement: 'Forearm',
      style: 'Neo-Trad',
      width: 4,
      height: 6,
      priceLow: 400,
      priceHigh: 520,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          labelModeProvider.overrideWith(_FakeLabelMode.new),
          orgLabelsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          quoteDetailProvider(1).overrideWith((ref) => Stream.value(quote)),
          clientDetailProvider(7).overrideWith(
            (ref) => Stream.value(_makeClient(email: '')),
          ),
        ],
        child: const MaterialApp(home: QuoteDetailsPage(quoteId: '1')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Complexity Factors'), findsOneWidget);
    expect(find.text('\$400 - \$520'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('quote-email-estimate-button')),
      findsNothing,
    );
  });
}
