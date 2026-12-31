import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/presentation/widgets/neon_plate.dart';
import '../../data/settings_provider.dart';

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
  final _nameCtrl = TextEditingController();
  String? _hydratedName;
  bool _saving = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _syncFromSettings() {
    final name = widget.settings?.shopName ?? '';
    if (_hydratedName == name) return;
    _hydratedName = name;
    _nameCtrl.text = name;
  }

  Future<void> _save() async {
    if (!widget.canEdit) return;
    setState(() => _saving = true);
    try {
      await ref
          .read(localSettingsServiceProvider)
          .updateShopProfile(shopName: _nameCtrl.text.trim());
      if (!mounted) return;
      _hydratedName = _nameCtrl.text.trim();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text('Shop profile saved.'),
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
          TextField(
            controller: _nameCtrl,
            readOnly: !widget.canEdit,
            decoration: const InputDecoration(
              labelText: 'Shop Name',
              helperText: 'Shown across bookings, emails, and calendar labels.',
            ),
            style: const TextStyle(color: InfernalColors.textPrimary),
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
    );
  }
}
