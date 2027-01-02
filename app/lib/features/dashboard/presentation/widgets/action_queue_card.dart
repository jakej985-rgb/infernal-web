import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../../app/router.dart';
import '../../../../app/theme/tokens.dart';
import '../../../../shared/presentation/widgets/neon_plate.dart';
import '../../../appointments/data/appointments_provider.dart';
import '../../../communications/data/communications_provider.dart';
import '../../../spots/data/spots_provider.dart';
import '../../data/stats_repository.dart';

class ActionQueueSummary {
  const ActionQueueSummary({
    required this.unpaidDepositCount,
    required this.unpaidDepositTotal,
    required this.newInquiryCount,
    required this.todaySessionCount,
    this.failedEmailCount = 0,
  });

  final int unpaidDepositCount;
  final double unpaidDepositTotal;
  final int newInquiryCount;
  final int todaySessionCount;
  final int failedEmailCount;

  bool get hasItems =>
      unpaidDepositCount > 0 ||
      newInquiryCount > 0 ||
      todaySessionCount > 0 ||
      failedEmailCount > 0;
}

/// Compact studio action queue shown on `/home` surfacing unpaid deposits,
/// new public `/s/:slug` inquiries, and today's scheduled sessions.
class ActionQueueCard extends ConsumerWidget {
  const ActionQueueCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appts = ref.watch(allAppointmentsProvider).asData?.value ?? const [];
    final inquiries = ref.watch(spotInquiriesProvider).asData?.value ?? const [];
    final today =
        ref.watch(dashboardTodayAppointmentsProvider).asData?.value ?? const [];
    final comms = ref.watch(communicationsProvider).asData?.value ?? const [];

    int unpaidCount = 0;
    double unpaidTotal = 0;
    for (final a in appts) {
      final cancelled = a.status.toLowerCase() == 'cancelled';
      if (!cancelled &&
          a.depositStatus.toLowerCase() == 'pending' &&
          a.depositAmount > 0) {
        unpaidCount++;
        unpaidTotal += a.depositAmount;
      }
    }
    final newInquiries =
        inquiries.where((i) => i.status.toLowerCase() == 'new').length;
    final failedEmails = comms.where((m) {
      final status = m.status.toUpperCase();
      return !m.isDeleted &&
          m.type.toLowerCase() == 'email' &&
          m.direction.toUpperCase() == 'OUTBOUND' &&
          (status == 'FAILED' || status == 'UNCERTAIN');
    }).length;
    final summary = ActionQueueSummary(
      unpaidDepositCount: unpaidCount,
      unpaidDepositTotal: unpaidTotal,
      newInquiryCount: newInquiries,
      todaySessionCount: today.length,
      failedEmailCount: failedEmails,
    );

    if (!summary.hasItems) {
      return const SizedBox.shrink();
    }

    final currency = NumberFormat.currency(symbol: '\$', decimalDigits: 0);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: InfernalSpacing.md),
      child: NeonPlate(
        key: const ValueKey('dashboard-action-queue'),
        color: InfernalColors.gold,
        padding: const EdgeInsets.all(InfernalSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.bolt_outlined, color: InfernalColors.gold, size: 18),
                SizedBox(width: InfernalSpacing.xs),
                Text(
                  'ACTION QUEUE',
                  style: TextStyle(
                    color: InfernalColors.gold,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            const SizedBox(height: InfernalSpacing.sm),
            Wrap(
              spacing: InfernalSpacing.sm,
              runSpacing: InfernalSpacing.sm,
              children: [
                if (summary.unpaidDepositCount > 0)
                  _QueueChip(
                    key: const ValueKey('queue-unpaid-deposits'),
                    icon: Icons.hourglass_bottom_outlined,
                    color: InfernalColors.gold,
                    label:
                        '${summary.unpaidDepositCount} unpaid deposit'
                        '${summary.unpaidDepositCount == 1 ? '' : 's'} '
                        '(${currency.format(summary.unpaidDepositTotal)})',
                    onTap: () => context.go(AppRoutes.appointments),
                  ),
                if (summary.newInquiryCount > 0)
                  _QueueChip(
                    key: const ValueKey('queue-new-inquiries'),
                    icon: Icons.inbox_outlined,
                    color: InfernalColors.arcane,
                    label:
                        '${summary.newInquiryCount} new inquir'
                        '${summary.newInquiryCount == 1 ? 'y' : 'ies'}',
                    onTap: () => context.go(AppRoutes.quotes),
                  ),
                if (summary.todaySessionCount > 0)
                  _QueueChip(
                    key: const ValueKey('queue-today-sessions'),
                    icon: Icons.today_outlined,
                    color: InfernalColors.blood,
                    label:
                        '${summary.todaySessionCount} session'
                        '${summary.todaySessionCount == 1 ? '' : 's'} today',
                    onTap: () => context.go(AppRoutes.appointments),
                  ),
                if (summary.failedEmailCount > 0)
                  _QueueChip(
                    key: const ValueKey('queue-failed-emails'),
                    icon: Icons.mark_email_unread_outlined,
                    color: InfernalColors.error,
                    label:
                        '${summary.failedEmailCount} failed email'
                        '${summary.failedEmailCount == 1 ? '' : 's'}',
                    onTap: () => context.go(AppRoutes.communications),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _QueueChip extends StatelessWidget {
  const _QueueChip({
    super.key,
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      avatar: Icon(icon, size: 16, color: color),
      label: Text(
        label,
        style: const TextStyle(
          color: InfernalColors.textPrimary,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
      backgroundColor: InfernalColors.surfaceElevated,
      side: BorderSide(color: color.withValues(alpha: 0.5)),
      onPressed: onTap,
    );
  }
}
