import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/settings/presentation/integrations_page.dart';
import 'package:infernal_ink_steel/shared/core/services/integration_service.dart';
import 'package:infernal_ink_steel/shared/data/org_provider.dart';

Future<void> _pump() => Future<void>.delayed(Duration.zero);

void main() {
  test('public column allowlist omits all credential fields', () {
    expect(kIntegrationSettingsPublicColumns, [
      'org_id',
      'type',
      'google_connected',
      'google_email',
      'google_scopes',
      'smtp_connected',
      'smtp_host',
      'smtp_port',
      'smtp_user',
      'updated_at',
    ]);
    expect(kIntegrationSettingsPublicSelect.contains('*'), isFalse);
    expect(kIntegrationSettingsPublicSelect.contains('smtp_password'), isFalse);
    expect(kIntegrationSettingsPublicSelect.contains('secret'), isFalse);
    expect(kIntegrationSettingsPublicSelect.contains('token'), isFalse);
  });

  test('mapRowToConfig ignores smtp_password and unexpected secret keys', () {
    final config = IntegrationService.mapRowToConfig({
      'org_id': 'staging-shop-a',
      'type': 'smtp',
      'google_connected': false,
      'google_email': null,
      'google_scopes': null,
      'smtp_connected': true,
      'smtp_host': 'smtp.example.invalid',
      'smtp_port': 587,
      'smtp_user': 'mailer@example.invalid',
      'smtp_password': 'MUST_NOT_ENTER_MODEL',
      'google_refresh_token': 'MUST_NOT_ENTER_MODEL',
      'updated_at': '2026-12-27T00:00:00Z',
    });

    expect(config.type, 'smtp');
    expect(config.smtp.connected, isTrue);
    expect(config.smtp.host, 'smtp.example.invalid');
    expect(config.smtp.port, 587);
    expect(config.smtp.user, 'mailer@example.invalid');
    expect(config.google.connected, isFalse);
    expect(config.google.scopes, isEmpty);
  });

  test(
    'watchConfig fetches explicit projection, reacts to Realtime, scopes org, and unsubscribes on cancel',
    () async {
      final calls = <({String orgId, String columns})>[];
      void Function()? triggerChange;
      var subscribedOrg = '';
      var unsubscribed = false;
      var fetchCount = 0;

      final container = ProviderContainer(
        overrides: [
          orgIdProvider.overrideWith((ref) => 'staging-shop-a'),
          integrationServiceProvider.overrideWith(
            (ref) => IntegrationService(
              ref,
              fetchConfig: (orgId, columns) async {
                calls.add((orgId: orgId, columns: columns));
                fetchCount++;
                return {
                  'org_id': orgId,
                  'type': 'smtp',
                  'google_connected': false,
                  'google_email': null,
                  'google_scopes': <String>[],
                  'smtp_connected': true,
                  'smtp_host': fetchCount == 1
                      ? 'smtp1.shop-a.invalid'
                      : 'smtp2.shop-a.invalid',
                  'smtp_port': 587,
                  'smtp_user': 'ops@shop-a.invalid',
                  'updated_at': '2026-12-27T00:00:00Z',
                };
              },
              subscribeChanges: (orgId, onChange) {
                subscribedOrg = orgId;
                triggerChange = onChange;
                return () {
                  unsubscribed = true;
                };
              },
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(watchIntegrationConfigProvider, (_, _) {});
      await _pump();
      await _pump();

      expect(subscribedOrg, 'staging-shop-a');
      expect(calls.single.orgId, 'staging-shop-a');
      expect(calls.single.columns, kIntegrationSettingsPublicSelect);
      expect(sub.read().requireValue.smtp.host, 'smtp1.shop-a.invalid');

      triggerChange!();
      await _pump();
      await _pump();

      expect(calls.length, 2);
      expect(calls.last.columns, kIntegrationSettingsPublicSelect);
      expect(sub.read().requireValue.smtp.host, 'smtp2.shop-a.invalid');

      sub.close();
      await _pump();
      expect(unsubscribed, isTrue);
    },
  );

  test(
    'watchConfig propagates fetch errors and rejects empty orgId without swallowing',
    () async {
      final container = ProviderContainer(
        overrides: [
          orgIdProvider.overrideWith((ref) => 'staging-shop-a'),
          integrationServiceProvider.overrideWith(
            (ref) => IntegrationService(
              ref,
              fetchConfig: (_, _) async => throw StateError('42501 denied'),
              subscribeChanges: (_, _) => () {},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(watchIntegrationConfigProvider, (_, _) {});
      await _pump();
      await _pump();
      expect(sub.read().hasError, isTrue);
      expect(sub.read().error.toString(), contains('42501 denied'));

      final emptyStream = container
          .read(integrationServiceProvider)
          .watchConfig(orgId: '   ');
      await expectLater(emptyStream.first, throwsA(isA<StateError>()));
    },
  );

  test(
    'watchConfig ignores late fetch completing after stream cancellation',
    () async {
      final pending = Completer<Map<String, dynamic>?>();
      var emitted = false;
      final container = ProviderContainer(
        overrides: [
          orgIdProvider.overrideWith((ref) => 'staging-shop-a'),
          integrationServiceProvider.overrideWith(
            (ref) => IntegrationService(
              ref,
              fetchConfig: (_, _) => pending.future,
              subscribeChanges: (_, _) => () {},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final stream = container.read(integrationServiceProvider).watchConfig();
      final sub = stream.listen((_) => emitted = true);
      await sub.cancel();
      pending.complete({'org_id': 'staging-shop-a', 'smtp_connected': true});
      await _pump();
      expect(emitted, isFalse);
    },
  );

  testWidgets('IntegrationsPage renders explicit-projection config normally', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orgIdProvider.overrideWith((ref) => 'staging-shop-a'),
          integrationServiceProvider.overrideWith(
            (ref) => IntegrationService(
              ref,
              fetchConfig: (orgId, columns) async {
                expect(columns, kIntegrationSettingsPublicSelect);
                return {
                  'org_id': orgId,
                  'type': 'smtp',
                  'google_connected': false,
                  'google_email': null,
                  'google_scopes': <String>[],
                  'smtp_connected': true,
                  'smtp_host': 'smtp.shop-a.invalid',
                  'smtp_port': 587,
                  'smtp_user': 'studio@shop-a.invalid',
                  'updated_at': '2026-12-27T00:00:00Z',
                };
              },
              subscribeChanges: (_, _) => () {},
            ),
          ),
        ],
        child: const MaterialApp(home: IntegrationsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('COMMUNICATION GATEWAYS'), findsOneWidget);
    expect(find.textContaining('smtp.shop-a.invalid'), findsOneWidget);
  });
}
