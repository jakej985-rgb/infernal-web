import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/core/services/integration_service.dart';
import '../../../../shared/presentation/widgets/neon_plate.dart';

const List<int> kReminderHourOptions = [2, 12, 24, 48];

/// Per-shop toggles for automatic booking confirmation & appointment reminder
/// emails (dispatched through the existing communications -> send-email flow).
class AppointmentEmailsCard extends ConsumerStatefulWidget {
  const AppointmentEmailsCard({super.key, required this.config});

  final IntegrationConfig config;

  @override
  ConsumerState<AppointmentEmailsCard> createState() =>
      _AppointmentEmailsCardState();
}

class _AppointmentEmailsCardState extends ConsumerState<AppointmentEmailsCard> {
  bool _saving = false;

  Future<void> _update({
    required bool confirmationsEnabled,
    required bool remindersEnabled,
    required int reminderHours,
  }) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await ref
          .read(integrationServiceProvider)
          .setAppointmentEmailSettings(
            confirmationsEnabled: confirmationsEnabled,
            remindersEnabled: remindersEnabled,
            reminderHours: reminderHours,
          );
      if (!mounted) return;
      ref.invalidate(watchIntegrationConfigProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Appointment email settings saved.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text(msg),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = widget.config;
    final hasEmailProvider =
        (config.google.connected && config.google.emailEnabled) ||
            config.smtp.connected;
    final hours = kReminderHourOptions.contains(config.appointmentReminderHours)
        ? config.appointmentReminderHours
        : 24;

    return NeonPlate(
      key: const ValueKey('appointment-emails-card'),
      color: InfernalColors.gold,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.mark_email_read_outlined,
                color: InfernalColors.gold,
                size: 18,
              ),
              const SizedBox(width: InfernalSpacing.xs),
              const Expanded(
                child: Text(
                  'APPOINTMENT EMAILS',
                  style: TextStyle(
                    color: InfernalColors.gold,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    letterSpacing: 1.8,
                  ),
                ),
              ),
              if (_saving)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: InfernalSpacing.xs),
          Text(
            hasEmailProvider
                ? 'Sent automatically via your active email provider '
                    '(logged in Communications).'
                : 'Connect Gmail (with email enabled) or SMTP above before '
                    'automatic emails can be delivered.',
            style: const TextStyle(
              color: InfernalColors.textMuted,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: InfernalSpacing.xs),
          SwitchListTile(
            key: const ValueKey('appt-confirmations-toggle'),
            contentPadding: EdgeInsets.zero,
            activeThumbColor: InfernalColors.gold,
            title: const Text(
              'Booking confirmation emails',
              style: TextStyle(color: InfernalColors.textPrimary, fontSize: 13),
            ),
            subtitle: const Text(
              'Email clients when a future appointment is booked, rescheduled, or cancelled.',
              style: TextStyle(color: InfernalColors.textMuted, fontSize: 11),
            ),
            value: config.appointmentConfirmationsEnabled,
            onChanged: _saving || !hasEmailProvider
                ? null
                : (val) => _update(
                      confirmationsEnabled: val,
                      remindersEnabled: config.appointmentRemindersEnabled,
                      reminderHours: hours,
                    ),
          ),
          SwitchListTile(
            key: const ValueKey('appt-reminders-toggle'),
            contentPadding: EdgeInsets.zero,
            activeThumbColor: InfernalColors.gold,
            title: const Text(
              'Automatic reminder emails',
              style: TextStyle(color: InfernalColors.textPrimary, fontSize: 13),
            ),
            subtitle: const Text(
              'Automatically send a reminder before each scheduled session.',
              style: TextStyle(color: InfernalColors.textMuted, fontSize: 11),
            ),
            value: config.appointmentRemindersEnabled,
            onChanged: _saving || !hasEmailProvider
                ? null
                : (val) => _update(
                      confirmationsEnabled:
                          config.appointmentConfirmationsEnabled,
                      remindersEnabled: val,
                      reminderHours: hours,
                    ),
          ),
          const SizedBox(height: InfernalSpacing.xs),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Reminder lead time',
                  style: TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ),
              DropdownButton<int>(
                key: const ValueKey('appt-reminder-hours-dropdown'),
                value: hours,
                dropdownColor: InfernalColors.surface,
                items: [
                  for (final h in kReminderHourOptions)
                    DropdownMenuItem(
                      value: h,
                      child: Text(
                        '$h hours before',
                        style: const TextStyle(
                          color: InfernalColors.textPrimary,
                          fontSize: 12,
                        ),
                      ),
                    ),
                ],
                onChanged: _saving ||
                        !hasEmailProvider ||
                        !config.appointmentRemindersEnabled
                    ? null
                    : (val) {
                        if (val == null) return;
                        _update(
                          confirmationsEnabled:
                              config.appointmentConfirmationsEnabled,
                          remindersEnabled: config.appointmentRemindersEnabled,
                          reminderHours: val,
                        );
                      },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
