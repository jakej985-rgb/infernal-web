import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme/tokens.dart';
import '../../data/platform_admin_providers.dart';
import '../crash_report_format.dart';
import 'crash_status_chip.dart';

enum _CrashGroupAction { resolve, reopen, delete }

/// One error group with its crash reports.
class CrashGroupCard extends StatelessWidget {
  const CrashGroupCard({
    super.key,
    required this.group,
    required this.alertState,
    required this.onShowDetails,
    required this.onDeleteReport,
    required this.onResolveGroup,
    required this.onReopenGroup,
    required this.onDeleteGroup,
  });

  final CrashReportGroup group;
  final CrashAlertState? alertState;
  final ValueChanged<CrashReport> onShowDetails;
  final ValueChanged<CrashReport> onDeleteReport;
  final VoidCallback onResolveGroup;
  final VoidCallback onReopenGroup;
  final VoidCallback onDeleteGroup;

  String get _versionsLabel {
    final labels = group.affectedVersions.map(crashVersionLabel).toList();
    return labels.isEmpty ? 'unknown' : labels.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final statusColor = group.allResolved
        ? InfernalColors.success
        : InfernalColors.error;
    final countLabel = group.count == 1 ? '1 report' : '${group.count} reports';
    final openLabel = group.allResolved
        ? 'all resolved'
        : '${group.unresolvedCount} open';
    final timeFormat = DateFormat('MMM d, yyyy HH:mm');
    const metaStyle = TextStyle(color: InfernalColors.textMuted, fontSize: 12);
    final hasResolvedReport = group.reports.any((report) => report.resolved);

    return Card(
      color: InfernalColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(InfernalRadius.lg),
        side: BorderSide(color: statusColor.withValues(alpha: 0.3)),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          iconColor: InfernalColors.textSecondary,
          collapsedIconColor: InfernalColors.textMuted,
          leading: Icon(
            group.allResolved
                ? Icons.check_circle_outline
                : Icons.bug_report_outlined,
            color: statusColor,
          ),
          title: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  group.errorMessage.isEmpty
                      ? '(empty error message)'
                      : group.errorMessage,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
              PopupMenuButton<_CrashGroupAction>(
                tooltip: 'Group actions',
                padding: EdgeInsets.zero,
                icon: const Icon(
                  Icons.more_vert,
                  color: InfernalColors.textMuted,
                  size: 20,
                ),
                onSelected: (action) {
                  switch (action) {
                    case _CrashGroupAction.resolve:
                      onResolveGroup();
                    case _CrashGroupAction.reopen:
                      onReopenGroup();
                    case _CrashGroupAction.delete:
                      onDeleteGroup();
                  }
                },
                itemBuilder: (_) => [
                  if (group.unresolvedCount > 0)
                    const PopupMenuItem(
                      value: _CrashGroupAction.resolve,
                      child: Text('Resolve group'),
                    ),
                  if (hasResolvedReport)
                    const PopupMenuItem(
                      value: _CrashGroupAction.reopen,
                      child: Text('Reopen group'),
                    ),
                  const PopupMenuItem(
                    value: _CrashGroupAction.delete,
                    child: Text(
                      'Delete group',
                      style: TextStyle(color: InfernalColors.error),
                    ),
                  ),
                ],
              ),
            ],
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: InfernalSpacing.sm,
                  runSpacing: InfernalSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '$countLabel · $openLabel',
                      style: const TextStyle(
                        color: InfernalColors.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    CrashStatusChip(
                      resolved: group.allResolved,
                      label: group.allResolved ? 'RESOLVED' : 'OPEN',
                    ),
                  ],
                ),
                const SizedBox(height: InfernalSpacing.xs),
                Text('Versions: $_versionsLabel', style: metaStyle),
                Text(
                  'First seen: ${timeFormat.format(group.firstSeen)}',
                  style: metaStyle,
                ),
                Text(
                  'Last seen: ${timeFormat.format(group.lastSeen)}',
                  style: metaStyle,
                ),
                if (alertState != null) ...[
                  const SizedBox(height: InfernalSpacing.xs),
                  if (alertState!.failed)
                    Text(
                      'Alert failed: ${alertState!.lastError ?? 'unknown error'}'
                      '${alertState!.lastAttemptAt == null ? '' : ' · ${timeFormat.format(alertState!.lastAttemptAt!)}'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: InfernalColors.error,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    )
                  else if (alertState!.lastAlertedAt != null)
                    Text(
                      'Last alert: ${timeFormat.format(alertState!.lastAlertedAt!)}',
                      style: metaStyle,
                    ),
                ],
              ],
            ),
          ),
          children: [
            const Divider(height: 1, color: InfernalColors.divider),
            for (var i = 0; i < group.reports.length; i++) ...[
              _CrashOccurrenceTile(
                report: group.reports[i],
                onTap: () => onShowDetails(group.reports[i]),
                onDelete: () => onDeleteReport(group.reports[i]),
              ),
              if (i < group.reports.length - 1)
                const Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: InfernalColors.divider,
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CrashOccurrenceTile extends StatelessWidget {
  const _CrashOccurrenceTile({
    required this.report,
    required this.onTap,
    required this.onDelete,
  });

  final CrashReport report;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final statusColor = report.resolved
        ? InfernalColors.success
        : InfernalColors.error;
    final meta = [
      DateFormat('MMM d, yyyy HH:mm').format(report.createdAt),
      report.platform.isEmpty ? 'unknown platform' : report.platform,
      report.appVersion.isEmpty ? 'unknown version' : 'v${report.appVersion}',
    ].join(' · ');

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: [
            Icon(
              report.resolved
                  ? Icons.check_circle_outline
                  : Icons.bug_report_outlined,
              color: statusColor,
              size: 18,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    meta,
                    style: const TextStyle(
                      color: InfernalColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                  if (report.userEmail != null)
                    Text(
                      'Reporter: ${report.userEmail}',
                      style: const TextStyle(
                        color: InfernalColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: InfernalSpacing.xs),
            CrashStatusChip(resolved: report.resolved),
            IconButton(
              tooltip: 'Delete crash report',
              icon: const Icon(
                Icons.delete_outline,
                color: InfernalColors.textMuted,
                size: 20,
              ),
              onPressed: onDelete,
            ),
          ],
        ),
      ),
    );
  }
}
