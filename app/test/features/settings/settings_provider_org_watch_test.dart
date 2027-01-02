import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/settings/data/settings_provider.dart';
import 'package:infernal_ink_steel/shared/core/services/settings_service.dart';
import 'package:infernal_ink_steel/shared/data/org_provider.dart';
import 'package:infernal_ink_steel/shared/util/shared_prefs_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _OrgHolder {
  _OrgHolder(this.value);
  String value;
}

class _TrackedSettingsStream {
  _TrackedSettingsStream(this.orgId, {bool broadcast = false}) {
    if (broadcast) {
      controller = StreamController<SettingsSnapshot>.broadcast(
        onCancel: () => cancelled = true,
      );
    } else {
      controller = StreamController<SettingsSnapshot>(
        onCancel: () => cancelled = true,
      );
    }
  }

  final String orgId;
  late final StreamController<SettingsSnapshot> controller;
  bool cancelled = false;
}

class _FakeSettingsService extends SettingsService {
  _FakeSettingsService(super.ref, this.calls, {this.broadcast = false});

  final List<_TrackedSettingsStream> calls;
  final bool broadcast;

  @override
  Stream<SettingsSnapshot> watchSettings({String? orgId}) {
    final tracked = _TrackedSettingsStream(
      orgId ?? '<missing>',
      broadcast: broadcast,
    );
    calls.add(tracked);
    return tracked.controller.stream;
  }
}

SettingsSnapshot _settingsSnapshot(String shopName) => SettingsSnapshot(
  exists: true,
  dataMap: {
    'settings': {
      'shopName': shopName,
      'logoPath': '',
      'accentColor': '#FF0000',
      'timezone': 'America/New_York',
      'replyToEmail': 'hello@studio.test',
      'depositType': 'percentage',
      'depositAmount': 25.0,
      'tattooPerHour': 175.0,
      'piercingSingle': 50.0,
      'piercingMulti': 80.0,
      'shopMinimumRate': 80.0,
      'taxRate': 0.08,
    },
  },
);

Future<void> _pump() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

Future<void> _switchOrg(
  ProviderContainer container,
  _OrgHolder holder,
  String next,
) async {
  holder.value = next;
  container.invalidate(orgIdProvider);
  await _pump();
}

void main() {
  test('settingsServiceProvider rebuilds across org transitions', () {
    final holder = _OrgHolder('tester');
    final container = ProviderContainer(
      overrides: [orgIdProvider.overrideWith((ref) => holder.value)],
    );
    addTearDown(container.dispose);

    final s0 = container.read(settingsServiceProvider);
    holder.value = 'staging-shop-a';
    container.invalidate(orgIdProvider);
    final s1 = container.read(settingsServiceProvider);
    holder.value = 'staging-shop-b';
    container.invalidate(orgIdProvider);
    final s2 = container.read(settingsServiceProvider);

    expect(identical(s0, s1), isFalse);
    expect(identical(s1, s2), isFalse);
  });

  test(
    'shopSettingsProvider isolates org cache, cancels stale streams, and handles missing rows/empty org/disposal',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final holder = _OrgHolder('tester');
      final calls = <_TrackedSettingsStream>[];
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          orgIdProvider.overrideWith((ref) => holder.value),
          settingsServiceProvider.overrideWith(
            (ref) => _FakeSettingsService(ref, calls),
          ),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(shopSettingsProvider, (_, _) {});
      await _pump();

      expect(sub.read().shopName, 'Infernal Ink & Steel');
      expect(calls, isEmpty);

      // Resolve staging-shop-a and emit custom settings.
      await _switchOrg(container, holder, 'staging-shop-a');
      expect(calls.map((c) => c.orgId).toList(), ['staging-shop-a']);
      calls[0].controller.add(_settingsSnapshot('Shop A Studio'));
      await _pump();
      expect(sub.read().shopName, 'Shop A Studio');
      expect(
        prefs.getString('settings_staging-shop-a_shop_name'),
        'Shop A Studio',
      );
      expect(prefs.getString('settings_shop_name'), isNull);

      // Switch to staging-shop-b: must NOT expose Shop A Studio while loading or when absent.
      await _switchOrg(container, holder, 'staging-shop-b');
      expect(calls[0].cancelled, isTrue);
      expect(sub.read().shopName, 'Infernal Ink & Steel');

      calls[1].controller.add(SettingsSnapshot(exists: false));
      await _pump();
      expect(sub.read().shopName, 'Infernal Ink & Steel');

      calls[1].controller.add(_settingsSnapshot('Shop B Studio'));
      await _pump();
      expect(sub.read().shopName, 'Shop B Studio');
      expect(
        prefs.getString('settings_staging-shop-b_shop_name'),
        'Shop B Studio',
      );

      // Switch back to staging-shop-a: restores only Shop A's scoped cache immediately.
      await _switchOrg(container, holder, 'staging-shop-a');
      expect(calls[1].cancelled, isTrue);
      expect(sub.read().shopName, 'Shop A Studio');

      // Switch to shop-less platform admin (''): cancels stream and returns defaults.
      await _switchOrg(container, holder, '');
      expect(calls[2].cancelled, isTrue);
      expect(sub.read().shopName, 'Infernal Ink & Steel');
      expect(calls.length, 3);

      // Dispose and recreate on staging-shop-b.
      sub.close();
      holder.value = 'staging-shop-b';
      container.invalidate(orgIdProvider);
      final recreated = container.listen(shopSettingsProvider, (_, _) {});
      addTearDown(recreated.close);
      await _pump();
      expect(recreated.read().shopName, 'Shop B Studio');
      expect(calls.last.orgId, 'staging-shop-b');
      expect(calls.length, 4);
    },
  );

  test(
    'shopSettingsProvider ignores late callbacks from previous org and handles stream errors safely',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final holder = _OrgHolder('staging-shop-a');
      final calls = <_TrackedSettingsStream>[];
      final zoneErrors = <Object>[];

      await runZonedGuarded(
        () async {
          final container = ProviderContainer(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              orgIdProvider.overrideWith((ref) => holder.value),
              settingsServiceProvider.overrideWith(
                (ref) => _FakeSettingsService(ref, calls, broadcast: true),
              ),
            ],
          );
          addTearDown(container.dispose);

          final sub = container.listen(shopSettingsProvider, (_, _) {});
          addTearDown(sub.close);
          await _pump();

          calls[0].controller.add(_settingsSnapshot('Shop A Studio'));
          await _pump();
          expect(sub.read().shopName, 'Shop A Studio');

          // Switch to staging-shop-b and force a late event from Shop A's controller.
          await _switchOrg(container, holder, 'staging-shop-b');
          calls[1].controller.add(_settingsSnapshot('Shop B Studio'));
          await _pump();
          expect(sub.read().shopName, 'Shop B Studio');

          calls[0].controller.add(_settingsSnapshot('Shop A LATE OVERWRITE'));
          await _pump();
          expect(sub.read().shopName, 'Shop B Studio');
          expect(
            prefs.getString('settings_staging-shop-b_shop_name'),
            'Shop B Studio',
          );

          // Transient stream error on active org must not throw uncaught zone error.
          calls[1].controller.addError(StateError('settings-stream-blip'));
          await _pump();
          expect(sub.read().shopName, 'Shop B Studio');
        },
        (error, stack) {
          zoneErrors.add(error);
        },
      );

      expect(zoneErrors, isEmpty);
    },
  );
}
