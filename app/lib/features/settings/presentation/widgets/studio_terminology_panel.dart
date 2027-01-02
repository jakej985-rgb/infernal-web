import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../../app/theme/tokens.dart';
import '../../../../shared/data/infernal_labels_provider.dart';
import '../../../../shared/data/org_labels_provider.dart';
import '../../../../shared/data/org_provider.dart';
import '../../../../shared/presentation/widgets/neon_plate.dart';
import '../../../../shared/util/error_message_helper.dart';

/// Inline terminology selector and optional custom label editor for desktop.
class StudioTerminologyPanel extends ConsumerWidget {
  const StudioTerminologyPanel({
    super.key,
    required this.labelMode,
    required this.canEdit,
  });

  final String labelMode;
  final bool canEdit;

  String _subtitleForMode(String mode) {
    switch (mode) {
      case kLabelModeStudio:
        return 'Studio terminology active (Studio, Sessions, Canvases)';
      case kLabelModeInfernal:
        return 'Infernal terminology active (Altar, Dark Rites, Bound Souls)';
      case kLabelModeCustom:
        return 'Custom terminology active (Configured by your shop)';
      default:
        return 'Standard terminology active (Home, Calendar, Contacts)';
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customLabelsAsync =
        labelMode == kLabelModeCustom ? ref.watch(orgLabelsProvider) : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NeonPlate(
          color: InfernalColors.blood,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'STUDIO TERMINOLOGY',
                style: TextStyle(
                  color: InfernalColors.textPrimary,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: InfernalSpacing.xs),
              Text(
                _subtitleForMode(labelMode),
                style: const TextStyle(
                  color: InfernalColors.textSecondary,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: InfernalSpacing.md),
              DropdownButtonFormField<String>(
                initialValue: labelMode,
                dropdownColor: InfernalColors.surface,
                decoration: const InputDecoration(
                  labelText: 'Terminology Preset',
                ),
                items: const [
                  DropdownMenuItem(
                    value: kLabelModeStandard,
                    child: Text(
                      'Standard',
                      style: TextStyle(color: InfernalColors.textPrimary),
                    ),
                  ),
                  DropdownMenuItem(
                    value: kLabelModeStudio,
                    child: Text(
                      'Studio',
                      style: TextStyle(color: InfernalColors.textPrimary),
                    ),
                  ),
                  DropdownMenuItem(
                    value: kLabelModeInfernal,
                    child: Text(
                      'Infernal',
                      style: TextStyle(color: InfernalColors.textPrimary),
                    ),
                  ),
                  DropdownMenuItem(
                    value: kLabelModeCustom,
                    child: Text(
                      'Custom (Override)',
                      style: TextStyle(color: InfernalColors.gold),
                    ),
                  ),
                ],
                onChanged: (val) {
                  if (val != null) {
                    ref.read(labelModeProvider.notifier).setMode(val);
                  }
                },
              ),
            ],
          ),
        ),
        if (customLabelsAsync != null) ...[
          const SizedBox(height: InfernalSpacing.lg),
          customLabelsAsync.when(
            data: (data) => _CustomLabelsForm(
              initialData: data,
              readOnly: !canEdit,
            ),
            loading: () => const Center(
              child: CircularProgressIndicator(color: InfernalColors.blood),
            ),
            error: (err, _) => NeonPlate(
              color: InfernalColors.error,
              child: Text(
                'Error loading labels: $err',
                style: const TextStyle(color: InfernalColors.textPrimary),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _CustomLabelsForm extends ConsumerStatefulWidget {
  const _CustomLabelsForm({
    required this.initialData,
    required this.readOnly,
  });

  final Map<String, String> initialData;
  final bool readOnly;

  @override
  ConsumerState<_CustomLabelsForm> createState() => _CustomLabelsFormState();
}

class _CustomLabelsFormState extends ConsumerState<_CustomLabelsForm> {
  final _contactsCtrl = TextEditingController();
  final _calendarCtrl = TextEditingController();
  final _quotesCtrl = TextEditingController();
  String? _hydratedKey;
  bool _saving = false;

  @override
  void dispose() {
    _contactsCtrl.dispose();
    _calendarCtrl.dispose();
    _quotesCtrl.dispose();
    super.dispose();
  }

  void _sync() {
    final c = widget.initialData['contacts'] ?? '';
    final cal = widget.initialData['calendar'] ?? '';
    final q = widget.initialData['quotes'] ?? '';
    final key = '$c|$cal|$q';
    if (_hydratedKey == key) return;
    _hydratedKey = key;
    _contactsCtrl.text = c;
    _calendarCtrl.text = cal;
    _quotesCtrl.text = q;
  }

  Future<void> _updateLabels(Map<String, String>? labels) async {
    if (widget.readOnly) return;
    setState(() => _saving = true);
    try {
      final orgId = ref.read(orgIdProvider);
      await sb.Supabase.instance.client
          .from('organizations')
          .update({'labels': labels})
          .eq('id', orgId);
      if (!mounted) return;
      ref.invalidate(orgLabelsProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text(
            labels == null ? 'Custom labels reset.' : 'Custom labels saved.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text('Error: ${friendlyErrorMessage(e)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    _sync();
    return NeonPlate(
      color: InfernalColors.gold,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'CUSTOM LABEL OVERRIDES',
            style: TextStyle(
              color: InfernalColors.textPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 13,
              letterSpacing: 1.5,
            ),
          ),
          const SizedBox(height: InfernalSpacing.md),
          TextField(
            controller: _contactsCtrl,
            readOnly: widget.readOnly,
            decoration: const InputDecoration(labelText: 'Contacts Label'),
            style: const TextStyle(color: InfernalColors.textPrimary),
          ),
          const SizedBox(height: InfernalSpacing.md),
          TextField(
            controller: _calendarCtrl,
            readOnly: widget.readOnly,
            decoration: const InputDecoration(labelText: 'Calendar Label'),
            style: const TextStyle(color: InfernalColors.textPrimary),
          ),
          const SizedBox(height: InfernalSpacing.md),
          TextField(
            controller: _quotesCtrl,
            readOnly: widget.readOnly,
            decoration: const InputDecoration(labelText: 'Quotes Label'),
            style: const TextStyle(color: InfernalColors.textPrimary),
          ),
          if (!widget.readOnly) ...[
            const SizedBox(height: InfernalSpacing.lg),
            Wrap(
              spacing: InfernalSpacing.sm,
              runSpacing: InfernalSpacing.sm,
              children: [
                ElevatedButton(
                  onPressed: _saving
                      ? null
                      : () {
                          final map = {
                            if (_contactsCtrl.text.trim().isNotEmpty)
                              'contacts': _contactsCtrl.text.trim(),
                            if (_calendarCtrl.text.trim().isNotEmpty)
                              'calendar': _calendarCtrl.text.trim(),
                            if (_quotesCtrl.text.trim().isNotEmpty)
                              'quotes': _quotesCtrl.text.trim(),
                          };
                          _updateLabels(map.isEmpty ? null : map);
                        },
                  child: Text(_saving ? 'SAVING...' : 'SAVE LABELS'),
                ),
                OutlinedButton(
                  onPressed: _saving ? null : () => _updateLabels(null),
                  child: const Text('RESET OVERRIDES'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
