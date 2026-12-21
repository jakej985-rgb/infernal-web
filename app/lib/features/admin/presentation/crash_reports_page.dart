import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/enums.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../data/platform_admin_providers.dart';

/// Received crash reports. Visible to platform admins (role su) only.
class CrashReportsPage extends ConsumerWidget {
  const CrashReportsPage({super.key});

  Future<void> _showDetails(
    BuildContext context,
    WidgetRef ref,
    CrashReport report,
  ) async {
    final action = await showDialog<_CrashReportAction>(
      context: context,
      builder: (_) => _CrashReportDialog(report: report),
    );
    if (action == null || !context.mounted) return;
    ref.invalidate(crashReportsProvider);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          action == _CrashReportAction.deleted
              ? 'Crash report deleted.'
              : 'Crash report updated.',
        ),
        backgroundColor: InfernalColors.success,
      ),
    );
  }

  Future<void> _deleteReport(
    BuildContext context,
    WidgetRef ref,
    CrashReport report,
  ) async {
    final confirmed = await _confirmDelete(
      context,
      _shortMessage(report.errorMessage),
    );
    if (!confirmed || !context.mounted) return;
    try {
      await deleteCrashReport(report.id);
      if (!context.mounted) return;
      ref.invalidate(crashReportsProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Crash report deleted.'),
          backgroundColor: InfernalColors.success,
        ),
      );
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not delete crash report: $error'),
          backgroundColor: InfernalColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authServiceProvider).value;
    final isPlatformAdmin =
        authState?.maybeWhen(
          authenticated: (user) => user.role == UserRole.su,
          orElse: () => false,
        ) ??
        false;

    if (!isPlatformAdmin) {
      return const Scaffold(
        backgroundColor: InfernalColors.background,
        body: Center(
          child: Text(
            'ACCESS DENIED: PLATFORM ADMIN ONLY',
            style: TextStyle(color: InfernalColors.error, letterSpacing: 2),
          ),
        ),
      );
    }

    final reportsAsync = ref.watch(crashReportsProvider);
    final isNarrow = MediaQuery.sizeOf(context).width < 800;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: const Text('CRASH REPORTS'),
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
        leading: isNarrow
            ? IconButton(
                tooltip: 'Open navigation menu',
                icon: const Icon(Icons.menu),
                onPressed: () => Scaffold.of(context).openDrawer(),
              )
            : null,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(crashReportsProvider),
          ),
        ],
      ),
      body: reportsAsync.when(
        data: (reports) {
          if (reports.isEmpty) {
            return const Center(
              child: Text(
                'No crash reports received.',
                style: TextStyle(color: InfernalColors.textMuted),
              ),
            );
          }

          final groups = groupCrashReports(reports);
          final groupLabel = groups.length == 1
              ? '1 error group'
              : '${groups.length} error groups';
          final reportLabel = reports.length == 1
              ? '1 report'
              : '${reports.length} reports';

          return RefreshIndicator(
            color: InfernalColors.blood,
            backgroundColor: InfernalColors.surface,
            onRefresh: () async {
              ref.invalidate(crashReportsProvider);
              try {
                await ref.read(crashReportsProvider.future);
              } catch (_) {
                // The error state shows the failure with a retry button.
              }
            },
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1100),
                child: ListView.separated(
                  padding: const EdgeInsets.all(InfernalSpacing.md),
                  itemCount: groups.length + 1,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: InfernalSpacing.sm),
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return Text(
                        '$groupLabel · $reportLabel',
                        style: const TextStyle(
                          color: InfernalColors.textMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      );
                    }

                    final group = groups[index - 1];
                    return _CrashGroupCard(
                      key: PageStorageKey<String>(group.errorMessage),
                      group: group,
                      onShowDetails: (report) =>
                          _showDetails(context, ref, report),
                      onDeleteReport: (report) =>
                          _deleteReport(context, ref, report),
                    );
                  },
                ),
              ),
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => Center(
          child: Padding(
            padding: const EdgeInsets.all(InfernalSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline,
                  color: InfernalColors.error,
                  size: InfernalIconSize.lg,
                ),
                const SizedBox(height: InfernalSpacing.sm),
                Text(
                  'Could not load crash reports: $error',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: InfernalColors.error),
                ),
                const SizedBox(height: InfernalSpacing.md),
                OutlinedButton(
                  onPressed: () => ref.invalidate(crashReportsProvider),
                  child: const Text('RETRY'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CrashGroupCard extends StatelessWidget {
  const _CrashGroupCard({
    super.key,
    required this.group,
    required this.onShowDetails,
    required this.onDeleteReport,
  });

  final CrashReportGroup group;
  final ValueChanged<CrashReport> onShowDetails;
  final ValueChanged<CrashReport> onDeleteReport;

  String get _versionsLabel {
    final labels = group.affectedVersions
        .map((version) => version.trim().isEmpty ? 'unknown' : 'v$version')
        .toList();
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
          title: Text(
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
                    _StatusChip(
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
            _StatusChip(resolved: report.resolved),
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

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.resolved, this.label});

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

class _CrashReportDialog extends ConsumerStatefulWidget {
  const _CrashReportDialog({required this.report});

  final CrashReport report;

  @override
  ConsumerState<_CrashReportDialog> createState() => _CrashReportDialogState();
}

class _CrashReportDialogState extends ConsumerState<_CrashReportDialog> {
  late bool _resolved;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _resolved = widget.report.resolved;
  }

  Future<void> _toggleResolved() async {
    if (_isSaving) return;
    final next = !_resolved;
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await setCrashReportResolved(widget.report.id, next);
      if (mounted) Navigator.pop(context, _CrashReportAction.updated);
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _error = error.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _deleteReport() async {
    if (_isSaving) return;
    final confirmed = await _confirmDelete(
      context,
      _shortMessage(widget.report.errorMessage),
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await deleteCrashReport(widget.report.id);
      if (mounted) Navigator.pop(context, _CrashReportAction.deleted);
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _error = error.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    return PopScope(
      canPop: !_isSaving,
      child: AlertDialog(
        backgroundColor: InfernalColors.surface,
        insetPadding: const EdgeInsets.symmetric(
          horizontal: InfernalSpacing.md,
          vertical: InfernalSpacing.lg,
        ),
        title: Row(
          children: [
            const Expanded(
              child: Text(
                'CRASH REPORT',
                style: TextStyle(letterSpacing: 2, fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(width: InfernalSpacing.sm),
            _StatusChip(resolved: _resolved),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _DetailRow(
                  label: 'Received',
                  value: DateFormat(
                    'MMM d, yyyy HH:mm:ss',
                  ).format(report.createdAt),
                ),
                _DetailRow(
                  label: 'App version',
                  value: report.appVersion.isEmpty
                      ? 'Unknown'
                      : report.appVersion,
                ),
                _DetailRow(
                  label: 'Platform',
                  value: report.platform.isEmpty ? 'Unknown' : report.platform,
                ),
                _DetailRow(
                  label: 'Route',
                  value: report.route.isEmpty ? 'Unknown' : report.route,
                ),
                _DetailRow(
                  label: 'Reporter',
                  value: report.userEmail ?? 'Not signed in',
                ),
                const SizedBox(height: InfernalSpacing.md),
                const _SectionLabel('ERROR MESSAGE'),
                const SizedBox(height: InfernalSpacing.xs),
                SelectableText(
                  report.errorMessage.isEmpty ? '(empty)' : report.errorMessage,
                  style: const TextStyle(
                    color: InfernalColors.textPrimary,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: InfernalSpacing.md),
                const _SectionLabel('STACK TRACE'),
                const SizedBox(height: InfernalSpacing.xs),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(InfernalSpacing.sm),
                  decoration: BoxDecoration(
                    color: InfernalColors.background,
                    borderRadius: BorderRadius.circular(InfernalRadius.md),
                    border: Border.all(color: InfernalColors.divider),
                  ),
                  child: SelectableText(
                    report.stackTrace.isEmpty
                        ? 'No stack trace recorded.'
                        : report.stackTrace,
                    style: const TextStyle(
                      color: InfernalColors.textSecondary,
                      fontSize: 11,
                      fontFamily: 'monospace',
                      height: 1.4,
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: InfernalSpacing.md),
                  Text(
                    _error!,
                    style: const TextStyle(
                      color: InfernalColors.error,
                      fontSize: 13,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _isSaving ? null : () => Navigator.pop(context),
            child: const Text('CLOSE'),
          ),
          TextButton(
            onPressed: _isSaving ? null : _deleteReport,
            child: const Text(
              'DELETE',
              style: TextStyle(color: InfernalColors.error),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _resolved
                  ? InfernalColors.textMuted
                  : InfernalColors.success,
              foregroundColor: Colors.white,
            ),
            onPressed: _isSaving ? null : _toggleResolved,
            child: _isSaving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(_resolved ? 'REOPEN' : 'MARK RESOLVED'),
          ),
        ],
      ),
    );
  }
}

enum _CrashReportAction { updated, deleted }

Future<bool> _confirmDelete(BuildContext context, String message) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text(
        'DELETE CRASH REPORT?',
        style: TextStyle(
          color: InfernalColors.error,
          fontWeight: FontWeight.bold,
        ),
      ),
      content: Text('Permanently remove "$message"? This cannot be undone.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: InfernalColors.error,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('DELETE'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

String _shortMessage(String message) {
  final trimmed = message.trim();
  if (trimmed.isEmpty) return 'this report';
  return trimmed.length <= 60 ? trimmed : '${trimmed.substring(0, 60)}...';
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label.toUpperCase(),
              style: const TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 1,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: InfernalColors.textMuted,
        fontSize: 11,
        fontWeight: FontWeight.bold,
        letterSpacing: 1.5,
      ),
    );
  }
}
