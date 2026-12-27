import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/appointments/data/appointments_provider.dart';
import 'package:infernal_ink_steel/features/clients/data/clients_provider.dart';
import 'package:infernal_ink_steel/features/communications/data/communications_provider.dart';
import 'package:infernal_ink_steel/features/inventory/data/inventory_provider.dart';
import 'package:infernal_ink_steel/features/quotes/data/quotes_provider.dart';
import 'package:infernal_ink_steel/features/settings/data/settings_provider.dart';
import 'package:infernal_ink_steel/shared/core/services/communication_service.dart';
import 'package:infernal_ink_steel/shared/core/services/integration_service.dart';
import 'package:infernal_ink_steel/shared/core/services/inventory_service.dart'
    as inv_srv;
import 'package:infernal_ink_steel/shared/core/services/quote_service.dart';
import 'package:infernal_ink_steel/shared/core/services/settings_service.dart';
import 'package:infernal_ink_steel/shared/core/services/user_service.dart';
import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:infernal_ink_steel/shared/data/org_provider.dart';
import 'package:infernal_ink_steel/shared/util/shared_prefs_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pump() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  test('isUnresolvedOrgId detects empty, whitespace, and tester sentinel', () {
    expect(isUnresolvedOrgId(''), isTrue);
    expect(isUnresolvedOrgId('   '), isTrue);
    expect(isUnresolvedOrgId('tester'), isTrue);
    expect(isUnresolvedOrgId('  tester  '), isTrue);
    expect(isUnresolvedOrgId('staging-shop-a'), isFalse);
    expect(isUnresolvedOrgId('tester-shop'), isFalse);
  });

  test('pendingOrgStream emits nothing and closes cleanly on cancel', () async {
    final events = <int>[];
    final errors = <Object>[];
    var done = false;

    final sub = pendingOrgStream<int>().listen(
      events.add,
      onError: errors.add,
      onDone: () => done = true,
    );
    await _pump();
    expect(events, isEmpty);
    expect(errors, isEmpty);
    expect(done, isFalse);

    await sub.cancel();
  });

  for (final unresolved in ['tester', '  tester  ', '']) {
    test(
      'all org-scoped services avoid Supabase when orgId is "$unresolved"',
      () async {
        // Supabase.instance is intentionally uninitialized in this unit test,
        // so any attempt to hit PostgREST or Realtime would throw synchronously.
        SharedPreferences.setMockInitialValues({
          'settings_tester_shop_name': 'Should Never Load',
        });
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            orgIdProvider.overrideWith((ref) => unresolved),
          ],
        );
        addTearDown(container.dispose);

        final clientsSub = container.listen(filteredClientsProvider, (_, _) {});
        final apptsSub = container.listen(allAppointmentsProvider, (_, _) {});
        final quotesSub = container.listen(filteredQuotesProvider, (_, _) {});
        final invSub = container.listen(inventoryItemsProvider, (_, _) {});
        final commsSub = container.listen(communicationsProvider, (_, _) {});
        final settingsState = container.read(shopSettingsProvider);
        final labelsSub = container.listen(orgLabelsProvider, (_, _) {});

        final userStreamSub = container
            .read(userServiceProvider)
            .watchUsers(orgId: unresolved)
            .listen((_) {});
        final settingsStreamSub = container
            .read(settingsServiceProvider)
            .watchSettings(orgId: unresolved)
            .listen((_) {});
        final quoteStreamSub = container
            .read(quoteServiceProvider)
            .watchQuotes(orgId: unresolved)
            .listen((_) {});
        final invStreamSub = container
            .read(inv_srv.inventoryServiceProvider)
            .watchInventoryItems(orgId: unresolved)
            .listen((_) {});
        final commsStreamSub = container
            .read(communicationServiceProvider)
            .watchCommunications(orgId: unresolved)
            .listen((_) {});

        await _pump();

        expect(clientsSub.read().isLoading, isTrue);
        expect(clientsSub.read().hasError, isFalse);
        expect(apptsSub.read().isLoading, isTrue);
        expect(apptsSub.read().hasError, isFalse);
        expect(quotesSub.read().isLoading, isTrue);
        expect(quotesSub.read().hasError, isFalse);
        expect(invSub.read().isLoading, isTrue);
        expect(invSub.read().hasError, isFalse);
        expect(commsSub.read().isLoading, isTrue);
        expect(commsSub.read().hasError, isFalse);
        expect(settingsState.shopName, 'Infernal Ink & Steel');
        expect(labelsSub.read().requireValue, isEmpty);

        // IntegrationService preserves StateError for empty orgId and stays
        // pending for placeholder 'tester'.
        if (unresolved.trim().isEmpty) {
          final errors = <Object>[];
          final intSub = container
              .read(integrationServiceProvider)
              .watchConfig(orgId: unresolved)
              .listen((_) {}, onError: errors.add);
          await _pump();
          expect(errors.single, isA<StateError>());
          await intSub.cancel();
        } else {
          final intSub = container.listen(
            watchIntegrationConfigProvider,
            (_, _) {},
          );
          await _pump();
          expect(intSub.read().isLoading, isTrue);
          expect(intSub.read().hasError, isFalse);
          intSub.close();
        }

        await userStreamSub.cancel();
        await settingsStreamSub.cancel();
        await quoteStreamSub.cancel();
        await invStreamSub.cancel();
        await commsStreamSub.cancel();
        clientsSub.close();
        apptsSub.close();
        quotesSub.close();
        invSub.close();
        commsSub.close();
        labelsSub.close();
      },
    );
  }
}
