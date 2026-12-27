import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/appointments/data/appointments_provider.dart';
import 'package:infernal_ink_steel/features/clients/data/clients_provider.dart';
import 'package:infernal_ink_steel/shared/data/org_provider.dart';

void main() {
  test(
    'clientServiceProvider and appointmentServiceProvider rebuild when orgId changes',
    () async {
      final orgNotifier = _FakeOrgNotifier('tester');
      final container = ProviderContainer(
        overrides: [orgIdProvider.overrideWith((ref) => orgNotifier.value)],
      );
      addTearDown(container.dispose);

      final initialClients = container.read(clientServiceProvider);
      final initialAppointments = container.read(appointmentServiceProvider);

      orgNotifier.value = 'staging-shop-a';
      container.invalidate(orgIdProvider);

      final updatedClients = container.read(clientServiceProvider);
      final updatedAppointments = container.read(appointmentServiceProvider);

      expect(identical(initialClients, updatedClients), isFalse);
      expect(identical(initialAppointments, updatedAppointments), isFalse);
    },
  );
}

class _FakeOrgNotifier {
  _FakeOrgNotifier(this.value);
  String value;
}
