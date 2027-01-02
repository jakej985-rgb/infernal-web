import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/dashboard/presentation/widgets/action_queue_card.dart';

void main() {
  test('ActionQueueSummary.hasItems reflects pending counts', () {
    const empty = ActionQueueSummary(
      unpaidDepositCount: 0,
      unpaidDepositTotal: 0,
      newInquiryCount: 0,
      todaySessionCount: 0,
    );
    expect(empty.hasItems, isFalse);

    const active = ActionQueueSummary(
      unpaidDepositCount: 2,
      unpaidDepositTotal: 250,
      newInquiryCount: 0,
      todaySessionCount: 0,
    );
    expect(active.hasItems, isTrue);

    const failedEmails = ActionQueueSummary(
      unpaidDepositCount: 0,
      unpaidDepositTotal: 0,
      newInquiryCount: 0,
      todaySessionCount: 0,
      failedEmailCount: 1,
    );
    expect(failedEmails.hasItems, isTrue);
  });
}
