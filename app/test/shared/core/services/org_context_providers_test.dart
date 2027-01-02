import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/user_management_provider.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/features/communications/data/communications_provider.dart';
import 'package:infernal_ink_steel/features/inventory/data/inventory_provider.dart';
import 'package:infernal_ink_steel/features/quotes/data/quotes_provider.dart';
import 'package:infernal_ink_steel/shared/core/services/communication_service.dart';
import 'package:infernal_ink_steel/shared/core/services/integration_service.dart';
import 'package:infernal_ink_steel/shared/core/services/inventory_service.dart'
    as inv_srv;
import 'package:infernal_ink_steel/shared/core/services/quote_service.dart';
import 'package:infernal_ink_steel/shared/core/services/user_service.dart';
import 'package:infernal_ink_steel/shared/data/org_provider.dart';
import 'package:infernal_ink_steel/shared/domain/communication.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/inventory.dart';
import 'package:infernal_ink_steel/shared/domain/quote.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';

class _OrgHolder {
  _OrgHolder(this.value);
  String value;
}

class _TrackedStream<T> {
  _TrackedStream(this.orgId) {
    controller = StreamController<T>(onCancel: () => cancelled = true);
  }

  final String orgId;
  late final StreamController<T> controller;
  bool cancelled = false;
}

class _FakeAuthService extends AuthService {
  _FakeAuthService(this._holder);

  final _OrgHolder _holder;

  @override
  FutureOr<AuthState> build() {
    // Mirrors auth_service.dart:48 to catch any circular dependency with userServiceProvider.
    ref.watch(userServiceProvider);
    final orgId = _holder.value;
    if (orgId == 'tester') {
      return const AuthState.unauthenticated();
    }
    return AuthState.authenticated(
      User(
        id: 1,
        username: 'admin-$orgId',
        displayName: 'Admin $orgId',
        role: orgId.isEmpty ? UserRole.su : UserRole.admin,
        orgId: orgId,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      ),
    );
  }
}

class _FakeInventoryService extends inv_srv.InventoryService {
  _FakeInventoryService(super.ref, this.calls);

  final List<_TrackedStream<List<InventoryItem>>> calls;

  @override
  Stream<List<InventoryItem>> watchInventoryItems({String? orgId}) {
    final tracked = _TrackedStream<List<InventoryItem>>(orgId ?? '<missing>');
    calls.add(tracked);
    return tracked.controller.stream;
  }
}

class _FakeIntegrationService extends IntegrationService {
  _FakeIntegrationService(super.ref, this.calls);

  final List<_TrackedStream<IntegrationConfig>> calls;

  @override
  Stream<IntegrationConfig> watchConfig({String? orgId}) {
    final tracked = _TrackedStream<IntegrationConfig>(orgId ?? '<missing>');
    calls.add(tracked);
    return tracked.controller.stream;
  }
}

class _FakeQuoteService extends QuoteService {
  _FakeQuoteService(super.ref, this.calls);

  final List<_TrackedStream<List<Quote>>> calls;

  @override
  Stream<List<Quote>> watchQuotes({String? orgId}) {
    final tracked = _TrackedStream<List<Quote>>(orgId ?? '<missing>');
    calls.add(tracked);
    return tracked.controller.stream;
  }
}

class _FakeCommunicationService extends CommunicationService {
  _FakeCommunicationService(super.ref, this.calls);

  final List<_TrackedStream<List<CommunicationRitual>>> calls;

  @override
  Stream<List<CommunicationRitual>> watchCommunications({
    String? orgId,
    int limit = 300,
  }) {
    final tracked = _TrackedStream<List<CommunicationRitual>>(
      orgId ?? '<missing>',
    );
    calls.add(tracked);
    return tracked.controller.stream;
  }
}

class _FakeUserService extends UserService {
  _FakeUserService(super.ref, this.calls);

  final List<_TrackedStream<List<User>>> calls;

  @override
  Stream<List<User>> watchUsers({String? orgId}) {
    final tracked = _TrackedStream<List<User>>(orgId ?? '<missing>');
    calls.add(tracked);
    return tracked.controller.stream;
  }
}

Future<void> _pump() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

InventoryItem _item(String name) => InventoryItem(
  id: 1,
  name: name,
  category: 'Ink',
  stockQuantity: 5,
  minimumQuantity: 1,
  unit: 'btl',
  lastOrderedAt: null,
  updatedAt: DateTime(2026, 1, 1),
);

IntegrationConfig _smtpConfig(String host) => IntegrationConfig(
  type: 'smtp',
  google: GoogleIntegrationStatus(),
  smtp: SmtpIntegrationStatus(connected: true, host: host, user: 'ops@$host'),
);

Quote _quote(String placement) => Quote(
  id: 1,
  artistId: 1,
  placement: placement,
  style: 'Blackwork',
  createdAt: DateTime(2026, 1, 1),
);

CommunicationRitual _comm(String content) => CommunicationRitual(
  id: 1,
  clientId: 1,
  clientName: 'Client',
  type: 'SMS',
  direction: 'OUTBOUND',
  content: content,
  sentAt: DateTime(2026, 1, 1),
);

User _shopUser(String orgId) => User(
  id: 1,
  username: 'artist-$orgId',
  email: 'artist@$orgId.test',
  displayName: 'Artist $orgId',
  orgId: orgId,
  role: UserRole.artist,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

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
  test(
    'non-circular service providers rebuild across org transitions while userServiceProvider stays stable',
    () async {
      final holder = _OrgHolder('tester');
      final container = ProviderContainer(
        overrides: [orgIdProvider.overrideWith((ref) => holder.value)],
      );
      addTearDown(container.dispose);

      final inv0 = container.read(inv_srv.inventoryServiceProvider);
      final int0 = container.read(integrationServiceProvider);
      final quo0 = container.read(quoteServiceProvider);
      final com0 = container.read(communicationServiceProvider);
      final usr0 = container.read(userServiceProvider);

      holder.value = 'staging-shop-a';
      container.invalidate(orgIdProvider);

      final inv1 = container.read(inv_srv.inventoryServiceProvider);
      final int1 = container.read(integrationServiceProvider);
      final quo1 = container.read(quoteServiceProvider);
      final com1 = container.read(communicationServiceProvider);
      final usr1 = container.read(userServiceProvider);

      holder.value = 'staging-shop-b';
      container.invalidate(orgIdProvider);

      final inv2 = container.read(inv_srv.inventoryServiceProvider);
      final int2 = container.read(integrationServiceProvider);
      final quo2 = container.read(quoteServiceProvider);
      final com2 = container.read(communicationServiceProvider);
      final usr2 = container.read(userServiceProvider);

      expect(identical(inv0, inv1), isFalse);
      expect(identical(inv1, inv2), isFalse);
      expect(identical(int0, int1), isFalse);
      expect(identical(int1, int2), isFalse);
      expect(identical(quo0, quo1), isFalse);
      expect(identical(quo1, quo2), isFalse);
      expect(identical(com0, com1), isFalse);
      expect(identical(com1, com2), isFalse);

      // userServiceProvider must not watch orgIdProvider because authServiceProvider watches it.
      expect(identical(usr0, usr1), isTrue);
      expect(identical(usr1, usr2), isTrue);
    },
  );

  test(
    'authServiceProvider -> userServiceProvider + orgIdProvider -> authServiceProvider initializes without a cycle',
    () async {
      final holder = _OrgHolder('tester');
      final calls = <_TrackedStream<List<User>>>[];
      final container = ProviderContainer(
        overrides: [
          authServiceProvider.overrideWith(() => _FakeAuthService(holder)),
          userServiceProvider.overrideWith((ref) => _FakeUserService(ref, calls)),
        ],
      );
      addTearDown(container.dispose);

      container.listen(authServiceProvider, (_, _) {});
      final sub = container.listen(allUsersProvider, (_, _) {});

      await _pump();
      expect(container.read(orgIdProvider), '');
      expect(calls.map((c) => c.orgId).toList(), ['']);

      // Auth resolves to staging-shop-a.
      holder.value = 'staging-shop-a';
      container.invalidate(authServiceProvider);
      await _pump();

      expect(container.read(orgIdProvider), 'staging-shop-a');
      expect(calls[0].cancelled, isTrue);
      expect(calls.map((c) => c.orgId).toList(), ['', 'staging-shop-a']);

      calls[1].controller.add([_shopUser('staging-shop-a')]);
      await _pump();
      expect(sub.read().requireValue.single.orgId, 'staging-shop-a');

      // Org switches to staging-shop-b.
      holder.value = 'staging-shop-b';
      container.invalidate(authServiceProvider);
      await _pump();

      expect(container.read(orgIdProvider), 'staging-shop-b');
      expect(calls[1].cancelled, isTrue);
      expect(calls.map((c) => c.orgId).toList(), [
        '',
        'staging-shop-a',
        'staging-shop-b',
      ]);
      expect(sub.read().isLoading, isTrue);

      calls[2].controller.add([_shopUser('staging-shop-b')]);
      await _pump();
      expect(sub.read().requireValue.single.orgId, 'staging-shop-b');

      // Stream error surfaces cleanly as AsyncError.
      calls[2].controller.addError(StateError('users-stream-failed'));
      await _pump();
      expect(sub.read().hasError, isTrue);

      // Disposal cancels the active stream; re-listening creates a fresh one.
      sub.close();
      await _pump();
      expect(calls[2].cancelled, isTrue);

      final recreated = container.listen(allUsersProvider, (_, _) {});
      addTearDown(recreated.close);
      await _pump();
      expect(calls.last.orgId, 'staging-shop-b');
      expect(calls.length, 4);
    },
  );

  test(
    'inventoryItemsProvider transitions orgs, switches back, cancels stale streams, and surfaces errors',
    () async {
      final holder = _OrgHolder('tester');
      final calls = <_TrackedStream<List<InventoryItem>>>[];
      final container = ProviderContainer(
        overrides: [
          orgIdProvider.overrideWith((ref) => holder.value),
          inv_srv.inventoryServiceProvider.overrideWith(
            (ref) => _FakeInventoryService(ref, calls),
          ),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(inventoryItemsProvider, (_, _) {});
      await _pump();

      expect(sub.read().isLoading, isTrue);
      expect(calls.map((c) => c.orgId).toList(), ['tester']);

      await _switchOrg(container, holder, 'staging-shop-a');
      expect(calls[0].cancelled, isTrue);
      calls[1].controller.add([_item('Shop A Ink')]);
      await _pump();
      expect(sub.read().requireValue.map((i) => i.name).toList(), [
        'Shop A Ink',
      ]);

      await _switchOrg(container, holder, 'staging-shop-b');
      expect(calls[1].cancelled, isTrue);
      expect(sub.read().isLoading, isTrue);
      calls[2].controller.add([_item('Shop B Needles')]);
      await _pump();
      expect(sub.read().requireValue.map((i) => i.name).toList(), [
        'Shop B Needles',
      ]);

      // Switch back to staging-shop-a.
      await _switchOrg(container, holder, 'staging-shop-a');
      expect(calls[2].cancelled, isTrue);
      expect(calls.last.orgId, 'staging-shop-a');
      expect(sub.read().isLoading, isTrue);

      calls[3].controller.addError(StateError('inventory-failed'));
      await _pump();
      expect(sub.read().hasError, isTrue);

      sub.close();
      await _pump();
      expect(calls[3].cancelled, isTrue);
    },
  );

  test(
    'watchIntegrationConfigProvider transitions orgs, switches back, cancels stale streams, and surfaces errors',
    () async {
      final holder = _OrgHolder('tester');
      final calls = <_TrackedStream<IntegrationConfig>>[];
      final container = ProviderContainer(
        overrides: [
          orgIdProvider.overrideWith((ref) => holder.value),
          integrationServiceProvider.overrideWith(
            (ref) => _FakeIntegrationService(ref, calls),
          ),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(watchIntegrationConfigProvider, (_, _) {});
      await _pump();

      expect(sub.read().isLoading, isTrue);
      expect(calls.map((c) => c.orgId).toList(), ['tester']);

      await _switchOrg(container, holder, 'staging-shop-a');
      expect(calls[0].cancelled, isTrue);
      calls[1].controller.add(_smtpConfig('smtp.shop-a.test'));
      await _pump();
      expect(sub.read().requireValue.smtp.host, 'smtp.shop-a.test');

      await _switchOrg(container, holder, 'staging-shop-b');
      expect(calls[1].cancelled, isTrue);
      expect(sub.read().isLoading, isTrue);
      calls[2].controller.add(_smtpConfig('smtp.shop-b.test'));
      await _pump();
      expect(sub.read().requireValue.smtp.host, 'smtp.shop-b.test');

      await _switchOrg(container, holder, 'staging-shop-a');
      expect(calls[2].cancelled, isTrue);
      expect(calls.last.orgId, 'staging-shop-a');
      expect(sub.read().isLoading, isTrue);

      calls[3].controller.addError(StateError('integration-failed'));
      await _pump();
      expect(sub.read().hasError, isTrue);

      sub.close();
      await _pump();
      expect(calls[3].cancelled, isTrue);
    },
  );

  test(
    'filteredQuotesProvider transitions orgs, switches back, cancels stale streams, and surfaces errors',
    () async {
      final holder = _OrgHolder('tester');
      final calls = <_TrackedStream<List<Quote>>>[];
      final container = ProviderContainer(
        overrides: [
          orgIdProvider.overrideWith((ref) => holder.value),
          quoteServiceProvider.overrideWith(
            (ref) => _FakeQuoteService(ref, calls),
          ),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(filteredQuotesProvider, (_, _) {});
      await _pump();

      expect(sub.read().isLoading, isTrue);
      expect(calls.map((c) => c.orgId).toList(), ['tester']);

      await _switchOrg(container, holder, 'staging-shop-a');
      expect(calls[0].cancelled, isTrue);
      calls[1].controller.add([_quote('Shop A Forearm')]);
      await _pump();
      expect(sub.read().requireValue.map((q) => q.placement).toList(), [
        'Shop A Forearm',
      ]);

      await _switchOrg(container, holder, 'staging-shop-b');
      expect(calls[1].cancelled, isTrue);
      expect(sub.read().isLoading, isTrue);
      calls[2].controller.add([_quote('Shop B Sleeve')]);
      await _pump();
      expect(sub.read().requireValue.map((q) => q.placement).toList(), [
        'Shop B Sleeve',
      ]);

      await _switchOrg(container, holder, 'staging-shop-a');
      expect(calls[2].cancelled, isTrue);
      expect(calls.last.orgId, 'staging-shop-a');
      expect(sub.read().isLoading, isTrue);

      calls[3].controller.addError(StateError('quotes-failed'));
      await _pump();
      expect(sub.read().hasError, isTrue);

      sub.close();
      await _pump();
      expect(calls[3].cancelled, isTrue);
    },
  );

  test(
    'communicationsProvider transitions orgs, switches back, cancels stale streams, and surfaces errors',
    () async {
      final holder = _OrgHolder('tester');
      final calls = <_TrackedStream<List<CommunicationRitual>>>[];
      final container = ProviderContainer(
        overrides: [
          orgIdProvider.overrideWith((ref) => holder.value),
          communicationServiceProvider.overrideWith(
            (ref) => _FakeCommunicationService(ref, calls),
          ),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(communicationsProvider, (_, _) {});
      await _pump();

      expect(sub.read().isLoading, isTrue);
      expect(calls.map((c) => c.orgId).toList(), ['tester']);

      await _switchOrg(container, holder, 'staging-shop-a');
      expect(calls[0].cancelled, isTrue);
      calls[1].controller.add([_comm('Shop A Message')]);
      await _pump();
      expect(sub.read().requireValue.map((m) => m.content).toList(), [
        'Shop A Message',
      ]);

      await _switchOrg(container, holder, 'staging-shop-b');
      expect(calls[1].cancelled, isTrue);
      expect(sub.read().isLoading, isTrue);
      calls[2].controller.add([_comm('Shop B Message')]);
      await _pump();
      expect(sub.read().requireValue.map((m) => m.content).toList(), [
        'Shop B Message',
      ]);

      await _switchOrg(container, holder, 'staging-shop-a');
      expect(calls[2].cancelled, isTrue);
      expect(calls.last.orgId, 'staging-shop-a');
      expect(sub.read().isLoading, isTrue);

      calls[3].controller.addError(StateError('communications-failed'));
      await _pump();
      expect(sub.read().hasError, isTrue);

      sub.close();
      await _pump();
      expect(calls[3].cancelled, isTrue);
    },
  );
}
