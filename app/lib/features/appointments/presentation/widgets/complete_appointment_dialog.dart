import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/domain/appointment.dart' as domain;
import '../../../../shared/util/error_message_helper.dart';
import '../controllers/appointment_controller.dart';

/// Self-contained completion dialog that owns and disposes its controllers.
class CompleteAppointmentDialog extends ConsumerStatefulWidget {
  const CompleteAppointmentDialog({
    super.key,
    required this.appointment,
    required this.parentContext,
  });

  final domain.Appointment appointment;
  final BuildContext parentContext;

  @override
  ConsumerState<CompleteAppointmentDialog> createState() =>
      _CompleteAppointmentDialogState();
}

class _CompleteAppointmentDialogState
    extends ConsumerState<CompleteAppointmentDialog> {
  final _priceCtrl = TextEditingController();
  final _durationCtrl = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final apt = widget.appointment;
    _priceCtrl.text =
        apt.priceCharged > 0 ? apt.priceCharged.toStringAsFixed(2) : '';
    _durationCtrl.text = apt.durationMinutes.toString();
  }

  @override
  void dispose() {
    _priceCtrl.dispose();
    _durationCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _saving = true);
    final apt = widget.appointment;
    final price = double.tryParse(_priceCtrl.text.trim()) ?? 0.0;
    final duration =
        int.tryParse(_durationCtrl.text.trim()) ?? apt.durationMinutes;
    final updated = apt.copyWith(
      status: 'Completed',
      priceCharged: price,
      finalPrice: price,
      durationMinutes: duration,
      lastModifiedUtc: DateTime.now(),
    );
    final messenger = ScaffoldMessenger.of(widget.parentContext);
    try {
      await ref.read(appointmentControllerProvider).updateAppointment(updated);
      if (!mounted) return;
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Could not complete appointment: ${friendlyErrorMessage(e)}',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text(
        'Complete Appointment',
        style: TextStyle(color: InfernalColors.textPrimary),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Enter final pricing and actual time spent on this appointment.',
            style: TextStyle(
              color: InfernalColors.textSecondary,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: InfernalSpacing.md),
          TextField(
            controller: _priceCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: const TextStyle(color: InfernalColors.textPrimary),
            decoration: const InputDecoration(
              labelText: r'Price Charged ($)',
              labelStyle: TextStyle(color: InfernalColors.textSecondary),
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(color: InfernalColors.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: BorderSide(color: InfernalColors.blood),
              ),
            ),
          ),
          const SizedBox(height: InfernalSpacing.md),
          TextField(
            controller: _durationCtrl,
            keyboardType: TextInputType.number,
            style: const TextStyle(color: InfernalColors.textPrimary),
            decoration: const InputDecoration(
              labelText: 'Time Spent (minutes)',
              labelStyle: TextStyle(color: InfernalColors.textSecondary),
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(color: InfernalColors.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: BorderSide(color: InfernalColors.blood),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text(
            'Cancel',
            style: TextStyle(color: InfernalColors.textSecondary),
          ),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.green.shade800,
            foregroundColor: Colors.white,
          ),
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Saving...' : 'Complete'),
        ),
      ],
    );
  }
}
