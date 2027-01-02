import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/presentation/widgets/neon_plate.dart';
import '../../../../shared/util/error_message_helper.dart';
import '../../data/settings_provider.dart';

final RegExp _replyToEmailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

/// Inline editor for shop profile fields inside the desktop Settings pane.
class ShopProfilePanel extends ConsumerStatefulWidget {
  const ShopProfilePanel({
    super.key,
    required this.settings,
    required this.canEdit,
  });

  final ShopSettings? settings;
  final bool canEdit;

  @override
  ConsumerState<ShopProfilePanel> createState() => _ShopProfilePanelState();
}

class _ShopProfilePanelState extends ConsumerState<ShopProfilePanel> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _replyToCtrl = TextEditingController();
  String _timezone = kDefaultShopTimezone;
  String? _hydratedKey;
  bool _saving = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _replyToCtrl.dispose();
    super.dispose();
  }

  void _syncFromSettings() {
    final name = widget.settings?.shopName ?? '';
    final tz = widget.settings?.timezone ?? kDefaultShopTimezone;
    final replyTo = widget.settings?.replyToEmail ?? '';
    final key = '$name|$tz|$replyTo';
    if (_hydratedKey == key) return;
    _hydratedKey = key;
    _nameCtrl.text = name;
    _replyToCtrl.text = replyTo;
    _timezone = tz.trim().isEmpty ? kDefaultShopTimezone : tz.trim();
  }

  List<DropdownMenuItem<String>> _buildTimezoneItems() {
    final items = <DropdownMenuItem<String>>[
      for (final entry in kCommonShopTimezones)
        DropdownMenuItem<String>(
          value: entry.$1,
          child: Text(
            '${entry.$2} — ${entry.$1}',
            style: const TextStyle(color: InfernalColors.textPrimary),
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ];
    final known = kCommonShopTimezones.any((entry) => entry.$1 == _timezone);
    if (!known) {
      items.insert(
        0,
        DropdownMenuItem<String>(
          value: _timezone,
          child: Text(
            _timezone,
            style: const TextStyle(color: InfernalColors.textPrimary),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    }
    return items;
  }

  Future<void> _save() async {
    if (!widget.canEdit) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    try {
      final name = _nameCtrl.text.trim();
      final replyTo = _replyToCtrl.text.trim();
      await ref
          .read(localSettingsServiceProvider)
          .updateShopProfile(
            shopName: name,
            timezone: _timezone,
            replyToEmail: replyTo,
          );
      if (!mounted) return;
      _hydratedKey = '$name|$_timezone|$replyTo';
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text('Shop profile saved.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text('Could not save profile: ${friendlyErrorMessage(e)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncFromSettings();
    return NeonPlate(
      color: InfernalColors.blood,
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'SHOP PROFILE',
              style: TextStyle(
                color: InfernalColors.textPrimary,
                fontWeight: FontWeight.bold,
                fontSize: 13,
                letterSpacing: 1.5,
              ),
            ),
            const SizedBox(height: InfernalSpacing.md),
            TextFormField(
              controller: _nameCtrl,
              readOnly: !widget.canEdit,
              decoration: const InputDecoration(
                labelText: 'Shop Name',
                helperText: 'Shown across bookings, emails, and calendar labels.',
              ),
              style: const TextStyle(color: InfernalColors.textPrimary),
            ),
            const SizedBox(height: InfernalSpacing.md),
            DropdownButtonFormField<String>(
              key: ValueKey('profile-tz-$_timezone'),
              initialValue: _timezone,
              isExpanded: true,
              dropdownColor: InfernalColors.surface,
              decoration: const InputDecoration(
                labelText: 'Studio Timezone',
                helperText:
                    'Used for booking confirmations and reminder emails.',
              ),
              items: _buildTimezoneItems(),
              onChanged: widget.canEdit
                  ? (val) {
                      if (val != null) {
                        setState(() => _timezone = val);
                      }
                    }
                  : null,
            ),
            const SizedBox(height: InfernalSpacing.md),
            TextFormField(
              controller: _replyToCtrl,
              readOnly: !widget.canEdit,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Reply-To Email (optional)',
                hintText: 'booking@yourstudio.com',
                helperText: 'Where client replies go on automated emails.',
              ),
              style: const TextStyle(color: InfernalColors.textPrimary),
              validator: (val) {
                final cleaned = (val ?? '').trim();
                if (cleaned.isEmpty) return null;
                if (!_replyToEmailPattern.hasMatch(cleaned)) {
                  return 'Enter a valid email address or leave blank.';
                }
                return null;
              },
            ),
            if (widget.canEdit) ...[
              const SizedBox(height: InfernalSpacing.lg),
              ElevatedButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'SAVING...' : 'SAVE PROFILE'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
