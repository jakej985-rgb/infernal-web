import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/util/error_message_helper.dart';
import '../../data/settings_provider.dart';

final RegExp _dialogEmailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

/// Self-contained Shop Profile dialog that owns and disposes its controllers.
class ShopProfileDialog extends ConsumerStatefulWidget {
  const ShopProfileDialog({
    super.key,
    required this.settings,
    required this.canEdit,
  });

  final ShopSettings? settings;
  final bool canEdit;

  @override
  ConsumerState<ShopProfileDialog> createState() => _ShopProfileDialogState();
}

class _ShopProfileDialogState extends ConsumerState<ShopProfileDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _replyToCtrl = TextEditingController();
  String _currentTz = kDefaultShopTimezone;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl.text = widget.settings?.shopName ?? '';
    _replyToCtrl.text = widget.settings?.replyToEmail ?? '';
    final tz = widget.settings?.timezone ?? kDefaultShopTimezone;
    _currentTz = tz.trim().isEmpty ? kDefaultShopTimezone : tz.trim();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _replyToCtrl.dispose();
    super.dispose();
  }

  List<DropdownMenuItem<String>> _buildTimezoneItems() {
    final hasKnownTz = kCommonShopTimezones.any((e) => e.$1 == _currentTz);
    return <DropdownMenuItem<String>>[
      if (!hasKnownTz)
        DropdownMenuItem<String>(
          value: _currentTz,
          child: Text(
            _currentTz,
            style: const TextStyle(color: InfernalColors.textPrimary),
            overflow: TextOverflow.ellipsis,
          ),
        ),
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
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(localSettingsServiceProvider).updateShopProfile(
            shopName: _nameCtrl.text.trim(),
            timezone: _currentTz,
            replyToEmail: _replyToCtrl.text.trim(),
          );
      if (!mounted) return;
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text('Could not save profile: ${friendlyErrorMessage(e)}'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final canEdit = widget.canEdit;
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: Text(
        canEdit ? 'SHOP PROFILE' : 'SHOP PROFILE (READ-ONLY)',
        style: const TextStyle(letterSpacing: 2, fontWeight: FontWeight.bold),
      ),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameCtrl,
                readOnly: !canEdit,
                decoration: const InputDecoration(labelText: 'Shop Name'),
                style: const TextStyle(color: InfernalColors.textPrimary),
              ),
              const SizedBox(height: InfernalSpacing.md),
              DropdownButtonFormField<String>(
                initialValue: _currentTz,
                isExpanded: true,
                dropdownColor: InfernalColors.surface,
                decoration: const InputDecoration(
                  labelText: 'Studio Timezone',
                ),
                items: _buildTimezoneItems(),
                onChanged: canEdit
                    ? (val) {
                        if (val != null) {
                          setState(() => _currentTz = val);
                        }
                      }
                    : null,
              ),
              const SizedBox(height: InfernalSpacing.md),
              TextFormField(
                controller: _replyToCtrl,
                readOnly: !canEdit,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Reply-To Email (optional)',
                  hintText: 'booking@yourstudio.com',
                ),
                style: const TextStyle(color: InfernalColors.textPrimary),
                validator: (val) {
                  final cleaned = (val ?? '').trim();
                  if (cleaned.isEmpty) return null;
                  if (!_dialogEmailPattern.hasMatch(cleaned)) {
                    return 'Enter a valid email or leave blank.';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(canEdit ? 'CANCEL' : 'CLOSE'),
        ),
        if (canEdit)
          ElevatedButton(
            onPressed: _saving ? null : _save,
            child: const Text('SAVE'),
          ),
      ],
    );
  }
}
