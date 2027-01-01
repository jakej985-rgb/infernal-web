import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;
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
      'google_email_enabled',
      'google_calendar_name',
      'google_contact_group_name',
      'smtp_connected',
      'smtp_host',
      'smtp_port',
      'smtp_user',
      'appointment_confirmations_enabled',
      'appointment_reminders_enabled',
      'appointment_reminder_hours',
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
      'google_calendar_name': 'Alex Booth',
      'google_contact_group_name': 'Alex Booth Label',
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
    expect(config.google.calendarName, 'Alex Booth');
    expect(config.google.contactGroupName, 'Alex Booth Label');
  });

  test('formatFunctionError extracts clean details.error and redacts URLs', () {
    expect(
      IntegrationService.formatFunctionError(
        FunctionException(
          status: 403,
          details: {'error': 'Google People API access denied.'},
        ),
      ),
      'Google People API access denied.',
    );
    expect(
      IntegrationService.formatFunctionError(
        FunctionException(
          status: 502,
          reasonPhrase: 'Bad Gateway',
        ),
      ),
      'Bad Gateway (HTTP 502)',
    );
    expect(
      IntegrationService.formatFunctionError(
        Exception('Failed with https://example.com?token=secret123'),
      ),
      isNot(contains('secret123')),
    );
  });

  test('isValidGoogleAuthUrl enforces https://accounts.google.com', () {
    expect(
      IntegrationService.isValidGoogleAuthUrl(
        'https://accounts.google.com/o/oauth2/v2/auth?client_id=abc',
      ),
      isTrue,
    );
    expect(
      IntegrationService.isValidGoogleAuthUrl(
        'http://accounts.google.com/o/oauth2/v2/auth',
      ),
      isFalse,
    );
    expect(
      IntegrationService.isValidGoogleAuthUrl('https://evil.example.com/auth'),
      isFalse,
    );
    expect(IntegrationService.isValidGoogleAuthUrl('javascript:alert(1)'), isFalse);
  });

  testWidgets(
    'IntegrationsPage disconnected Google card shows Connect and handles 503',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            orgIdProvider.overrideWith((ref) => 'staging-shop-a'),
            integrationServiceProvider.overrideWith(
              (ref) => IntegrationService(
                ref,
                fetchConfig: (orgId, columns) async => {
                  'org_id': orgId,
                  'type': 'smtp',
                  'google_connected': false,
                  'smtp_connected': true,
                  'smtp_host': 'smtp.shop-a.invalid',
                  'smtp_port': 587,
                  'smtp_user': 'studio@shop-a.invalid',
                },
                subscribeChanges: (_, _) => () {},
                startGoogleOAuthFn: (_, _) async =>
                    throw const GoogleOAuthNotConfiguredException(),
              ),
            ),
          ],
          child: const MaterialApp(home: IntegrationsPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('COMING SOON'), findsNothing);
      expect(find.text('GOOGLE WORKSPACE'), findsOneWidget);
      expect(
        find.text(
          'Your custom SMTP (studio@shop-a.invalid) will stay active for email; Gmail email stays unchecked by default.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('google-connect-button')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('google-not-configured-banner')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'IntegrationsPage connected Google card shows labels, syncs appointments, filters contacts, and disconnects',
    (tester) async {
      var syncCalls = 0;
      var disconnectCalls = 0;
      final contactFilterCalls = <bool>[];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            orgIdProvider.overrideWith((ref) => 'staging-shop-a'),
            integrationServiceProvider.overrideWith(
              (ref) => IntegrationService(
                ref,
                fetchConfig: (orgId, columns) async => {
                  'org_id': orgId,
                  'type': 'google',
                  'google_connected': true,
                  'google_email': 'studio@example.com',
                  'google_scopes': [
                    'https://www.googleapis.com/auth/gmail.send',
                    'https://www.googleapis.com/auth/calendar',
                    'https://www.googleapis.com/auth/contacts',
                  ],
                  'google_calendar_name': 'Alex Booth',
                  'google_contact_group_name': 'Alex Booth',
                  'smtp_connected': false,
                },
                subscribeChanges: (_, _) => () {},
                syncAllAppointmentsFn: (orgId) async {
                  syncCalls++;
                  expect(orgId, 'staging-shop-a');
                  return {
                    'success': true,
                    'synced': 3,
                    'failed': 0,
                    'calendarName': 'Alex Booth',
                  };
                },
                getGoogleContactsFn: (orgId, shopGroupOnly) async {
                  expect(orgId, 'staging-shop-a');
                  contactFilterCalls.add(shopGroupOnly);
                  if (shopGroupOnly) {
                    return [
                      GoogleContact(
                        name: 'Shop Client',
                        email: 'client@example.com',
                        phone: '555-0100',
                      ),
                    ];
                  }
                  return [
                    GoogleContact(
                      name: 'Shop Client',
                      email: 'client@example.com',
                      phone: '555-0100',
                    ),
                    GoogleContact(
                      name: 'Personal Friend',
                      email: 'friend@example.com',
                      phone: '',
                    ),
                  ];
                },
                disconnectFn: (orgId, target) async {
                  disconnectCalls++;
                  expect(orgId, 'staging-shop-a');
                  expect(target, 'google');
                },
              ),
            ),
          ],
          child: const MaterialApp(home: IntegrationsPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('studio@example.com'), findsOneWidget);
      expect(find.text('Alex Booth'), findsNWidgets(2));
      expect(find.text('GMAIL'), findsOneWidget);
      expect(find.text('CALENDAR'), findsOneWidget);
      expect(find.text('CONTACTS'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('google-sync-appointments-button')),
      );
      await tester.pumpAndSettle();
      expect(syncCalls, 1);
      expect(
        find.text('Synced 3 appointments to Alex Booth.'),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('google-contacts-preview-button')),
      );
      await tester.pumpAndSettle();
      expect(contactFilterCalls, [true]);
      expect(find.text('Shop Client'), findsOneWidget);
      expect(find.text('Personal Friend'), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey('google-contacts-shop-only-switch')),
      );
      await tester.pumpAndSettle();
      expect(contactFilterCalls, [true, false]);
      expect(find.text('Personal Friend'), findsOneWidget);

      await tester.tap(find.text('CLOSE'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('google-disconnect-button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('google-disconnect-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('DISCONNECT'));
      await tester.pumpAndSettle();
      expect(disconnectCalls, 1);
    },
  );

  test('isGmailAddress and activeEmailProvider match email toggle rules', () {
    expect(IntegrationConfig.isGmailAddress('shop@gmail.com'), isTrue);
    expect(IntegrationConfig.isGmailAddress('SHOP@GoogleMail.com '), isTrue);
    expect(IntegrationConfig.isGmailAddress('hello@inkandsteel.xyz'), isFalse);

    final bothGmailOn = IntegrationService.mapRowToConfig({
      'type': 'google',
      'google_connected': true,
      'google_email_enabled': true,
      'smtp_connected': true,
      'smtp_user': 'hello@inkandsteel.xyz',
    });
    expect(bothGmailOn.activeEmailProvider, 'google');

    final bothGmailOff = IntegrationService.mapRowToConfig({
      'type': 'smtp',
      'google_connected': true,
      'google_email_enabled': false,
      'smtp_connected': true,
      'smtp_user': 'hello@inkandsteel.xyz',
    });
    expect(bothGmailOff.activeEmailProvider, 'smtp');

    final neitherActive = IntegrationService.mapRowToConfig({
      'type': 'google',
      'google_connected': true,
      'google_email_enabled': false,
      'smtp_connected': false,
    });
    expect(neitherActive.activeEmailProvider, isNull);
  });

  testWidgets(
    'IntegrationsPage shows Gmail toggle alongside connected SMTP and switches cleanly',
    (tester) async {
      final toggleCalls = <bool>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            orgIdProvider.overrideWith((ref) => 'staging-shop-a'),
            integrationServiceProvider.overrideWith(
              (ref) => IntegrationService(
                ref,
                fetchConfig: (orgId, columns) async => {
                  'org_id': orgId,
                  'type': 'google',
                  'google_connected': true,
                  'google_email': 'studio@gmail.com',
                  'google_email_enabled': true,
                  'google_scopes': ['https://www.googleapis.com/auth/gmail.send'],
                  'smtp_connected': true,
                  'smtp_host': 'smtp.custom.invalid',
                  'smtp_port': 587,
                  'smtp_user': 'hello@custom.invalid',
                },
                subscribeChanges: (_, _) => () {},
                setGoogleEmailEnabledFn: (orgId, enabled) async {
                  expect(orgId, 'staging-shop-a');
                  toggleCalls.add(enabled);
                },
              ),
            ),
          ],
          child: const MaterialApp(home: IntegrationsPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('PAUSED (GMAIL ON)'), findsOneWidget);
      expect(find.text('hello@custom.invalid'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('google-email-enabled-checkbox')),
      );
      await tester.pumpAndSettle();
      expect(toggleCalls, [false]);
      expect(
        find.text(
          'Outbound email switched to SMTP. Google Calendar & Contacts stay synced.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'AppointmentEmailsCard renders toggles and persists lead time updates',
    (tester) async {
      final calls = <({bool confirm, bool remind, int hours})>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            orgIdProvider.overrideWith((ref) => 'staging-shop-a'),
            integrationServiceProvider.overrideWith(
              (ref) => IntegrationService(
                ref,
                fetchConfig: (orgId, columns) async => {
                  'org_id': orgId,
                  'type': 'smtp',
                  'google_connected': false,
                  'smtp_connected': true,
                  'smtp_host': 'smtp.custom.invalid',
                  'smtp_port': 587,
                  'smtp_user': 'hello@custom.invalid',
                  'appointment_confirmations_enabled': true,
                  'appointment_reminders_enabled': true,
                  'appointment_reminder_hours': 24,
                },
                subscribeChanges: (_, _) => () {},
                setAppointmentEmailSettingsFn: (
                  orgId,
                  confirm,
                  remind,
                  hours,
                ) async {
                  expect(orgId, 'staging-shop-a');
                  calls.add((confirm: confirm, remind: remind, hours: hours));
                },
              ),
            ),
          ],
          child: const MaterialApp(home: IntegrationsPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('APPOINTMENT EMAILS'), findsOneWidget);
      final toggle = find.byKey(const ValueKey('appt-confirmations-toggle'));
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(calls, [(confirm: false, remind: true, hours: 24)]);
    },
  );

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

    expect(find.text('INTEGRATIONS'), findsOneWidget);
    expect(find.textContaining('smtp.shop-a.invalid'), findsOneWidget);
  });

  test(
    'watchConfig treats placeholder tester org as unresolved and transitions cleanly to Shop A and Shop B',
    () async {
      final calls = <({String orgId, String columns})>[];
      final subscribedOrgs = <String>[];
      final unsubscribedOrgs = <String>[];
      final activeOrg = _OrgHolder('tester');

      final container = ProviderContainer(
        overrides: [
          orgIdProvider.overrideWith((ref) {
            activeOrg.attach(ref);
            return activeOrg.current;
          }),
          integrationServiceProvider.overrideWith(
            (ref) => IntegrationService(
              ref,
              fetchConfig: (orgId, columns) async {
                calls.add((orgId: orgId, columns: columns));
                return {
                  'org_id': orgId,
                  'type': 'smtp',
                  'google_connected': false,
                  'google_email': null,
                  'google_scopes': <String>[],
                  'smtp_connected': true,
                  'smtp_host': 'smtp.$orgId.invalid',
                  'smtp_port': 587,
                  'smtp_user': 'ops@$orgId.invalid',
                  'smtp_password': 'MUST_NOT_LEAK',
                  'google_refresh_token': 'MUST_NOT_LEAK',
                  'updated_at': '2026-12-27T00:00:00Z',
                };
              },
              subscribeChanges: (orgId, onChange) {
                subscribedOrgs.add(orgId);
                return () {
                  unsubscribedOrgs.add(orgId);
                };
              },
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      // Placeholder 'tester' org stays loading with zero fetches and zero subscriptions.
      final sub = container.listen(watchIntegrationConfigProvider, (_, _) {});
      await _pump();
      await _pump();
      expect(sub.read().isLoading, isTrue);
      expect(sub.read().hasError, isFalse);
      expect(calls, isEmpty);
      expect(subscribedOrgs, isEmpty);

      // Transition to Shop A: explicit 10-column projection, settled Shop A subscription.
      activeOrg.set('staging-shop-a');
      await _pump();
      await _pump();
      await _pump();
      expect(calls.length, 1);
      expect(calls.single.orgId, 'staging-shop-a');
      expect(calls.single.columns, kIntegrationSettingsPublicSelect);
      expect(subscribedOrgs, ['staging-shop-a']);
      final shopAConfig = sub.read().requireValue;
      expect(shopAConfig.type, 'smtp');
      expect(shopAConfig.smtp.connected, isTrue);
      expect(shopAConfig.smtp.host, 'smtp.staging-shop-a.invalid');
      expect(shopAConfig.smtp.port, 587);
      expect(shopAConfig.smtp.user, 'ops@staging-shop-a.invalid');
      expect(shopAConfig.google.connected, isFalse);
      expect(shopAConfig.google.email, isEmpty);
      expect(shopAConfig.google.scopes, isEmpty);
      expect(calls.single.columns, isNot(contains('smtp_password')));
      expect(calls.single.columns, isNot(contains('refresh_token')));

      // Transition to Shop B: Shop A subscription unsubscribed, Shop B fetched & settled.
      activeOrg.set('staging-shop-b');
      await _pump();
      await _pump();
      await _pump();
      expect(unsubscribedOrgs, ['staging-shop-a']);
      expect(subscribedOrgs, ['staging-shop-a', 'staging-shop-b']);
      expect(calls.length, 2);
      expect(calls.last.orgId, 'staging-shop-b');
      expect(calls.last.columns, kIntegrationSettingsPublicSelect);
      final shopBConfig = sub.read().requireValue;
      expect(shopBConfig.smtp.host, 'smtp.staging-shop-b.invalid');
      expect(shopBConfig.smtp.user, 'ops@staging-shop-b.invalid');
      expect(shopBConfig.smtp.host, isNot(contains('staging-shop-a')));
      expect(calls.last.columns, isNot(contains('smtp_password')));
      expect(calls.last.columns, isNot(contains('refresh_token')));

      // Also verify direct watchConfig(orgId: 'tester') emits nothing and cancels cleanly.
      final directTesterSub = container
          .read(integrationServiceProvider)
          .watchConfig(orgId: '  tester  ')
          .listen((_) => fail('tester stream must not emit'));
      await _pump();
      await directTesterSub.cancel();
      expect(calls.length, 2);

      // Empty orgId still fails closed with StateError.
      await expectLater(
        container.read(integrationServiceProvider).watchConfig(orgId: '').first,
        throwsA(isA<StateError>()),
      );

      sub.close();
      await _pump();
      expect(unsubscribedOrgs, ['staging-shop-a', 'staging-shop-b']);
    },
  );
}

class _OrgHolder {
  _OrgHolder(this.current);
  String current;
  Ref? _ref;

  void attach(Ref ref) {
    _ref = ref;
  }

  void set(String next) {
    current = next;
    _ref?.invalidateSelf();
  }
}
