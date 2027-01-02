import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/appointments/presentation/appointment_form_page.dart';

void main() {
  test('defaultDurationForService maps studio services to realistic durations', () {
    expect(defaultDurationForService('Piercing'), 30);
    expect(defaultDurationForService('Consultation'), 30);
    expect(defaultDurationForService('Touch-up'), 60);
    expect(defaultDurationForService('Tattoo'), 120);
    expect(defaultDurationForService('Unknown'), 120);
  });
}
