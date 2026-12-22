import 'package:flutter/material.dart';

import '../../../../app/theme/tokens.dart';

class CrashStatusChip extends StatelessWidget {
  const CrashStatusChip({super.key, required this.resolved, this.label});

  final bool resolved;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final color = resolved ? InfernalColors.success : InfernalColors.error;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: InfernalSpacing.sm,
        vertical: 4,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(InfernalRadius.pill),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label ?? (resolved ? 'RESOLVED' : 'NEW'),
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.bold,
          letterSpacing: 1,
        ),
      ),
    );
  }
}
