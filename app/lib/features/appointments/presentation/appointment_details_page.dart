import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../app/theme/tokens.dart';
import '../data/appointments_provider.dart';
import 'controllers/appointment_controller.dart';
import 'widgets/appointment_status_chip.dart';
import 'widgets/complete_appointment_dialog.dart';
import '../../../app/router.dart';
import '../../../shared/data/infernal_labels_provider.dart';
import '../../../shared/domain/appointment.dart' as domain;
import '../../../shared/domain/enums.dart';
import '../../../shared/util/error_message_helper.dart';


class AppointmentDetailsPage extends ConsumerWidget {
  final String appointmentId;

  const AppointmentDetailsPage({super.key, required this.appointmentId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final useInfernal = ref.watch(labelModeProvider);
    final customLabels = ref.watch(orgLabelsProvider).value;
    final id = int.tryParse(appointmentId);
    if (id == null) {
      return const Scaffold(body: Center(child: Text("Invalid ID")));
    }

    final aptAsync = ref.watch(appointmentDetailProvider(id));

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(UiLabels.get('appointment_details', useInfernal, customLabels)),
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
        actions: [
          IconButton(
            tooltip: 'Edit appointment',
            icon: const Icon(Icons.edit),
            onPressed: () => context.go('${AppRoutes.appointments}/$id/edit'),
          ),
          IconButton(
            tooltip: 'Delete appointment',
            icon: const Icon(Icons.delete, color: InfernalColors.error),
            onPressed: () => _deleteAppointment(context, ref, id, useInfernal, customLabels),
          ),
        ],
      ),
      body: aptAsync.when(
        data: (apt) {
          if (apt == null) {
            return Center(
              child: Text(UiLabels.get('appointment_not_found', useInfernal, customLabels)),
            );
          }
          return SingleChildScrollView(
            padding: const EdgeInsets.all(InfernalSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header (Date/Time)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(InfernalSpacing.lg),
                  decoration: BoxDecoration(
                    color: InfernalColors.surface,
                    borderRadius: BorderRadius.circular(InfernalRadius.md),
                  ),
                  child: Column(
                    children: [
                      Text(
                        DateFormat('EEEE, MMMM d').format(apt.dateTime),
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: InfernalColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: InfernalSpacing.sm),
                      Text(
                        DateFormat('h:mm a').format(apt.dateTime),
                        style: Theme.of(context).textTheme.displayMedium
                            ?.copyWith(
                              color: InfernalColors.blood,
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      const SizedBox(height: InfernalSpacing.md),
                      AppointmentStatusChip(statusString: apt.status),
                    ],
                  ),
                ),
                const SizedBox(height: InfernalSpacing.lg),

                // Client Link
                InkWell(
                  onTap: () =>
                      context.push('${AppRoutes.clients}/${apt.clientId}'),
                  borderRadius: BorderRadius.circular(InfernalRadius.md),
                  child: Container(
                    padding: const EdgeInsets.all(InfernalSpacing.md),
                    decoration: BoxDecoration(
                      color: InfernalColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(InfernalRadius.md),
                      border: Border.all(color: InfernalColors.border),
                    ),
                    child: Row(
                      children: [
                        const CircleAvatar(
                          backgroundColor: InfernalColors.surface,
                          child: Icon(
                            Icons.person,
                            color: InfernalColors.textPrimary,
                          ),
                        ),
                        const SizedBox(width: InfernalSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                AppLabels.client(useInfernal, customLabels),
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: InfernalColors.textSecondary,
                                    ),
                              ),
                              Text(
                                apt.clientName,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: InfernalColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right,
                          color: InfernalColors.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: InfernalSpacing.lg),

                // Info Grid
                _InfoRow(
                  icon: Icons.flash_on,
                  label: 'Service',
                  value: apt.serviceType,
                ),
                const Divider(color: InfernalColors.divider),
                _InfoRow(
                  icon: Icons.timer,
                  label: 'Duration',
                  value: '${apt.durationMinutes} min',
                ),
                const Divider(color: InfernalColors.divider),
                _InfoRow(
                  icon: Icons.category,
                  label: 'Category',
                  value: apt.serviceCategory,
                ),
                if (apt.depositAmount > 0 ||
                    DepositStatus.parse(apt.depositStatus) !=
                        DepositStatus.none) ...[
                  const Divider(color: InfernalColors.divider),
                  _InfoRow(
                    icon: Icons.payments_outlined,
                    label: 'Deposit',
                    value: apt.depositAmount > 0
                        ? '${DepositStatus.parse(apt.depositStatus).displayName}'
                            ' (\$${apt.depositAmount.toStringAsFixed(2)})'
                        : DepositStatus.parse(apt.depositStatus).displayName,
                  ),
                ],
                if (apt.status == 'Completed') ...[
                  const Divider(color: InfernalColors.divider),
                  _InfoRow(
                    icon: Icons.attach_money,
                    label: 'Price Charged',
                    value: '\$${apt.priceCharged.toStringAsFixed(2)}',
                  ),
                  const Divider(color: InfernalColors.divider),
                  _InfoRow(
                    icon: Icons.speed,
                    label: 'Effective Hourly Rate',
                    value: apt.durationMinutes > 0
                        ? '\$${(apt.priceCharged / (apt.durationMinutes / 60.0)).toStringAsFixed(2)}/hr'
                        : '\$0.00/hr',
                  ),
                ],

                const SizedBox(height: InfernalSpacing.lg),

                if (apt.notes != null && apt.notes!.isNotEmpty) ...[
                  Text(
                    "NOTES",
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: InfernalColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: InfernalSpacing.sm),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(InfernalSpacing.md),
                    decoration: BoxDecoration(
                      color: InfernalColors.surface,
                      borderRadius: BorderRadius.circular(InfernalRadius.sm),
                    ),
                    child: Text(
                      apt.notes!,
                      style: const TextStyle(color: InfernalColors.textPrimary),
                    ),
                  ),
                ],

                const SizedBox(height: InfernalSpacing.xl),

                // Status Actions Section
                if (apt.status == 'Scheduled' || apt.status == 'In Progress') ...[
                  Text(
                    "UPDATE STATUS",
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: InfernalColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: InfernalSpacing.sm),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.green.shade800,
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.check),
                          label: const Text('Complete'),
                          onPressed: () => _showCompleteDialog(context, ref, apt),
                        ),
                      ),
                      const SizedBox(width: InfernalSpacing.sm),
                      Expanded(
                        child: ElevatedButton.icon(
                          key: const ValueKey('appt-noshow-button'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.orange.shade800,
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.cancel_presentation),
                          label: const Text('No Show'),
                          onPressed: () => _confirmStatusChange(
                            context,
                            ref,
                            apt,
                            status: 'No Show',
                            title: 'MARK AS NO SHOW?',
                            message:
                                'Mark this appointment with ${apt.clientName} as a no show?',
                          ),
                        ),
                      ),
                      const SizedBox(width: InfernalSpacing.sm),
                      Expanded(
                        child: ElevatedButton.icon(
                          key: const ValueKey('appt-cancel-button'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.red.shade800,
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.cancel),
                          label: const Text('Cancel'),
                          onPressed: () => _confirmStatusChange(
                            context,
                            ref,
                            apt,
                            status: 'Cancelled',
                            title: 'CANCEL APPOINTMENT?',
                            message:
                                'Cancel this appointment with ${apt.clientName}?',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: InfernalSpacing.lg),
                Wrap(
                  spacing: InfernalSpacing.sm,
                  runSpacing: InfernalSpacing.sm,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('appt-rebook-button'),
                      icon: const Icon(Icons.event_repeat, size: 16),
                      label: const Text('Rebook Next Session'),
                      onPressed: () => context.push(
                        '${AppRoutes.appointments}/new?clientId=${apt.clientId}',
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('appt-message-button'),
                      icon: const Icon(Icons.chat_bubble_outline, size: 16),
                      label: const Text('Message Client'),
                      onPressed: () => context.go(AppRoutes.communications),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, s) => Center(child: Text('Error: ${friendlyErrorMessage(e)}')),
      ),
    );
  }

  void _deleteAppointment(
    BuildContext context,
    WidgetRef ref,
    int id,
    String useInfernal, Map<String, String>? customLabels,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: Text(
          UiLabels.get('delete_appointment_title', useInfernal, customLabels),
          style: const TextStyle(color: InfernalColors.textPrimary),
        ),
        content: Text(
          UiLabels.get('delete_appointment_content', useInfernal, customLabels),
          style: const TextStyle(color: InfernalColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Back'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await ref.read(appointmentControllerProvider).deleteAppointment(id);
              if (context.mounted) context.pop();
            },
            child: const Text(
              'Delete',
              style: TextStyle(color: InfernalColors.error),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmStatusChange(
    BuildContext context,
    WidgetRef ref,
    domain.Appointment apt, {
    required String status,
    required String title,
    required String message,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: Text(
          title,
          style: const TextStyle(color: InfernalColors.textPrimary),
        ),
        content: Text(
          message,
          style: const TextStyle(color: InfernalColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: status == 'Cancelled'
                  ? Colors.red.shade800
                  : Colors.orange.shade800,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(status == 'Cancelled' ? 'Cancel Booking' : 'Mark No Show'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await _updateStatus(context, ref, apt, status);
    }
  }

  Future<void> _updateStatus(
    BuildContext context,
    WidgetRef ref,
    domain.Appointment apt,
    String newStatus,
  ) async {
    final updated = apt.copyWith(
      status: newStatus,
      lastModifiedUtc: DateTime.now(),
    );
    try {
      await ref.read(appointmentControllerProvider).updateAppointment(updated);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update status: ${friendlyErrorMessage(e)}')),
        );
      }
    }
  }

  void _showCompleteDialog(
    BuildContext context,
    WidgetRef ref,
    domain.Appointment apt,
  ) {
    showDialog<void>(
      context: context,
      builder: (_) => CompleteAppointmentDialog(
        appointment: apt,
        parentContext: context,
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: InfernalSpacing.sm),
      child: Row(
        children: [
          Icon(icon, color: InfernalColors.textSecondary, size: 20),
          const SizedBox(width: InfernalSpacing.md),
          Text(
            label,
            style: const TextStyle(color: InfernalColors.textSecondary),
          ),
          const Spacer(),
          Text(
            value,
            style: const TextStyle(
              color: InfernalColors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
