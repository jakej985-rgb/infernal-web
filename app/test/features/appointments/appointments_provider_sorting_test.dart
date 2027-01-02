import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/appointments/data/appointments_provider.dart';
import 'package:infernal_ink_steel/shared/data/interfaces/appointment_service.dart';
import 'package:infernal_ink_steel/shared/domain/appointment.dart';

class _FakeAppointmentService implements AppointmentService {
  _FakeAppointmentService(this.items);

  final List<Appointment> items;

  @override
  Stream<List<Appointment>> watchAppointments() => Stream.value(items);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Appointment _appt(int id, DateTime dateTime, {String status = 'Scheduled'}) =>
    Appointment(
      id: id,
      syncId: 'uuid-$id',
      clientId: 1,
      userId: 1,
      clientName: 'Client $id',
      dateTime: dateTime,
      durationMinutes: 60,
      serviceType: 'Tattoo',
      status: status,
      lastModifiedUtc: dateTime.toUtc(),
    );

void main() {
  test('todaysAppointments sorts chronologically despite descending stream', () async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final items = [
      _appt(3, today.add(const Duration(hours: 17))),
      _appt(2, today.add(const Duration(hours: 13))),
      _appt(1, today.add(const Duration(hours: 9))),
    ];
    final container = ProviderContainer(
      overrides: [
        appointmentServiceProvider.overrideWithValue(
          _FakeAppointmentService(items),
        ),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(todaysAppointmentsProvider, (_, _) {});
    addTearDown(sub.close);
    final result = await container.read(todaysAppointmentsProvider.future);
    expect(result.map((a) => a.id).toList(), [1, 2, 3]);
  });

  test('upcomingAppointments returns earliest 10 in ascending order', () async {
    final now = DateTime.now();
    // Provide 15 future appointments in descending order.
    final items = [
      for (var day = 15; day >= 1; day--)
        _appt(day, now.add(Duration(days: day))),
    ];
    final container = ProviderContainer(
      overrides: [
        appointmentServiceProvider.overrideWithValue(
          _FakeAppointmentService(items),
        ),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(upcomingAppointmentsProvider, (_, _) {});
    addTearDown(sub.close);
    final result = await container.read(upcomingAppointmentsProvider.future);
    expect(result.map((a) => a.id).toList(), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
  });
}
