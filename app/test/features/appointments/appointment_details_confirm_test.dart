import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/appointments/data/appointments_provider.dart';
import 'package:infernal_ink_steel/features/appointments/presentation/appointment_details_page.dart';
import 'package:infernal_ink_steel/shared/data/infernal_labels_provider.dart';
import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:infernal_ink_steel/shared/domain/appointment.dart';

class _FakeLabelMode extends LabelModeNotifier {
  @override
  String build() => kLabelModeStandard;
}

void main() {
  testWidgets('Cancel and No Show prompt confirmation before mutating', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final apt = Appointment(
      id: 42,
      syncId: 'appt-42',
      clientId: 7,
      userId: 1,
      clientName: 'Ada Lovelace',
      dateTime: DateTime(2027, 7, 1, 14, 0),
      durationMinutes: 120,
      serviceType: 'Tattoo',
      status: 'Scheduled',
      lastModifiedUtc: DateTime.utc(2027, 1, 1),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          labelModeProvider.overrideWith(_FakeLabelMode.new),
          orgLabelsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          appointmentDetailProvider(42).overrideWith((ref) => Stream.value(apt)),
        ],
        child: const MaterialApp(home: AppointmentDetailsPage(appointmentId: '42')),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('appt-cancel-button')));
    await tester.pumpAndSettle();
    expect(find.text('CANCEL APPOINTMENT?'), findsOneWidget);
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('appt-noshow-button')));
    await tester.pumpAndSettle();
    expect(find.text('MARK AS NO SHOW?'), findsOneWidget);
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
  });
}
