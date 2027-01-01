import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/quote.dart';

void main() {
  group('DepositStatus', () {
    test('parses valid values case-insensitively and falls back safely', () {
      expect(DepositStatus.parse('paid'), DepositStatus.paid);
      expect(DepositStatus.parse(' PENDING '), DepositStatus.pending);
      expect(DepositStatus.parse('Waived'), DepositStatus.waived);
      expect(DepositStatus.parse('refunded'), DepositStatus.refunded);
      expect(DepositStatus.parse('none'), DepositStatus.none);
      expect(
        DepositStatus.parse('bogus', fallback: DepositStatus.pending),
        DepositStatus.pending,
      );
      expect(DepositStatus.parse(null), DepositStatus.none);
    });

    test('dbValue and displayName match schema constraints', () {
      expect(
        DepositStatus.values.map((s) => s.dbValue),
        ['none', 'pending', 'paid', 'waived', 'refunded'],
      );
      expect(DepositStatus.paid.displayName, 'Paid');
      expect(DepositStatus.pending.displayName, 'Pending');
    });
  });

  group('Quote conversion getter', () {
    test('reports isConverted based on convertedAppointmentUuid', () {
      final base = Quote(
        id: 1,
        artistId: 2,
        createdAt: DateTime(2026, 12, 31),
      );
      expect(base.isConverted, isFalse);
      expect(base.depositStatus, 'pending');
      expect(base.depositAmountPaid, 0.0);

      final converted = base.copyWith(
        convertedAppointmentUuid: '11111111-1111-4111-8111-111111111111',
      );
      expect(converted.isConverted, isTrue);
    });
  });
}
