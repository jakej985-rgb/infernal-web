import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router.dart';
import '../../../app/theme/tokens.dart';

/// Descriptor for one external calendar/contacts sync action (Google today;
/// Microsoft 365 / Apple iCloud drop straight in as additional entries).
class ExternalSyncAction {
  const ExternalSyncAction({
    required this.id,
    required this.label,
    required this.icon,
    required this.onRun,
    this.subtitle,
  });

  final String id;
  final String label;
  final IconData icon;
  final String? subtitle;
  final Future<void> Function(BuildContext context) onRun;
}

/// Provider-agnostic header Sync menu button shared by Calendar and Contacts.
class ExternalSyncMenuButton extends StatefulWidget {
  const ExternalSyncMenuButton({
    super.key,
    required this.actions,
    this.tooltip = 'Sync with connected providers',
  });

  final List<ExternalSyncAction> actions;
  final String tooltip;

  @override
  State<ExternalSyncMenuButton> createState() => _ExternalSyncMenuButtonState();
}

class _ExternalSyncMenuButtonState extends State<ExternalSyncMenuButton> {
  bool _running = false;

  Future<void> _handleSelect(String value) async {
    if (value == '__manage__') {
      if (mounted) context.go(AppRoutes.settingsIntegrations);
      return;
    }
    final match = widget.actions.where((a) => a.id == value).firstOrNull;
    if (match == null || _running) return;
    setState(() => _running = true);
    try {
      await match.onRun(context);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_running) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 14),
        child: Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: InfernalColors.gold,
            ),
          ),
        ),
      );
    }

    return PopupMenuButton<String>(
      key: const ValueKey('external-sync-menu-button'),
      tooltip: widget.tooltip,
      color: InfernalColors.surface,
      icon: const Icon(Icons.sync),
      onSelected: _handleSelect,
      itemBuilder: (ctx) => [
        if (widget.actions.isEmpty)
          const PopupMenuItem<String>(
            enabled: false,
            value: '__empty__',
            child: Text(
              'No sync providers connected yet',
              style: TextStyle(color: InfernalColors.textMuted, fontSize: 12),
            ),
          ),
        for (final action in widget.actions)
          PopupMenuItem<String>(
            value: action.id,
            child: Row(
              children: [
                Icon(action.icon, size: 18, color: InfernalColors.gold),
                const SizedBox(width: InfernalSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        action.label,
                        style: const TextStyle(
                          color: InfernalColors.textPrimary,
                          fontSize: 13,
                        ),
                      ),
                      if (action.subtitle != null)
                        Text(
                          action.subtitle!,
                          style: const TextStyle(
                            color: InfernalColors.textMuted,
                            fontSize: 11,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(
          value: '__manage__',
          child: Row(
            children: [
              Icon(
                Icons.settings_outlined,
                size: 16,
                color: InfernalColors.textSecondary,
              ),
              SizedBox(width: InfernalSpacing.sm),
              Text(
                'Manage connections…',
                style: TextStyle(
                  color: InfernalColors.textSecondary,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
