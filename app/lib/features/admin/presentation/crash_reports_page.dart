import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/enums.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../data/platform_admin_providers.dart';
import 'crash_report_format.dart';
import 'widgets/crash_group_card.dart';
import 'widgets/crash_report_confirm_dialogs.dart';
import 'widgets/crash_report_details_dialog.dart';
import 'widgets/crash_report_filters.dart';

/// Received crash reports. Visible to platform admins (role su) only.
class CrashReportsPage extends ConsumerStatefulWidget {
  const CrashReportsPage({super.key});

  @override
  ConsumerState<CrashReportsPage> createState() => _CrashReportsPageState();
}

class _CrashReportsPageState extends ConsumerState<CrashReportsPage> {
  final TextEditingController _searchController = TextEditingController();
  String _statusFilter = crashAllFilterValue;
  String? _versionFilter;
  String? _platformFilter;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _invalidate() {
    ref.invalidate(crashReportsProvider);
    ref.invalidate(crashAlertStatesProvider);
  }

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError
            ? InfernalColors.error
            : InfernalColors.success,
      ),
    );
  }

  Future<void> _showDetails(CrashReport report) async {
    final action = await showDialog<CrashReportDialogAction>(
      context: context,
      builder: (_) => CrashReportDialog(report: report),
    );
    if (action == null || !mounted) return;
    _invalidate();
    _showSnackBar(
      action == CrashReportDialogAction.deleted
          ? 'Crash report deleted.'
          : 'Crash report updated.',
    );
  }

  Future<void> _deleteReport(CrashReport report) async {
    final confirmed = await confirmCrashAction(
      context,
      title: 'DELETE CRASH REPORT?',
      message:
          'Permanently remove "${shortCrashMessage(report.errorMessage)}"? '
          'This cannot be undone.',
    );
    if (!confirmed || !mounted) return;
    try {
      await ref.read(crashReportActionsProvider).delete(report.id);
      if (!mounted) return;
      _invalidate();
      _showSnackBar('Crash report deleted.');
    } catch (error) {
      _showSnackBar('Could not delete crash report: $error', isError: true);
    }
  }

  Future<void> _setGroupResolved(CrashReportGroup group, bool resolved) async {
    final ids = group.reports.map((report) => report.id).toList();
    try {
      await ref
          .read(crashReportActionsProvider)
          .setGroupResolved(ids, resolved);
      if (!mounted) return;
      _invalidate();
      _showSnackBar(
        resolved ? 'Error group resolved.' : 'Error group reopened.',
      );
    } catch (error) {
      _showSnackBar('Could not update error group: $error', isError: true);
    }
  }

  Future<void> _deleteGroup(CrashReportGroup group) async {
    final label = shortCrashMessage(group.errorMessage);
    final confirmed = await confirmCrashAction(
      context,
      title: 'DELETE ERROR GROUP?',
      message: group.count == 1
          ? 'Permanently remove "$label"? This cannot be undone.'
          : 'Permanently remove all ${group.count} reports in "$label"? '
                'This cannot be undone.',
    );
    if (!confirmed || !mounted) return;
    final ids = group.reports.map((report) => report.id).toList();
    try {
      await ref.read(crashReportActionsProvider).deleteGroup(ids);
      if (!mounted) return;
      _invalidate();
      _showSnackBar('Error group deleted.');
    } catch (error) {
      _showSnackBar('Could not delete error group: $error', isError: true);
    }
  }

  Future<void> _pruneOldResolved() async {
    final days = await showCrashRetentionDialog(context);
    if (days == null || !mounted) return;
    final confirmed = await confirmCrashAction(
      context,
      title: 'DELETE OLD RESOLVED REPORTS?',
      message:
          'Permanently remove resolved crash reports older than $days '
          '${days == 1 ? 'day' : 'days'}? This cannot be undone.',
    );
    if (!confirmed || !mounted) return;
    final cutoff = DateTime.now().subtract(Duration(days: days));
    try {
      final count = await ref
          .read(crashReportActionsProvider)
          .deleteResolvedBefore(cutoff);
      if (!mounted) return;
      _invalidate();
      _showSnackBar(
        count == 1
            ? 'Deleted 1 old resolved crash report.'
            : 'Deleted $count old resolved crash reports.',
      );
    } catch (error) {
      _showSnackBar('Could not clean up crash reports: $error', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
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
    final alertStates =
        ref.watch(crashAlertStatesProvider).value ??
        const <String, CrashAlertState>{};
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
            onPressed: _invalidate,
          ),
          PopupMenuButton<String>(
            tooltip: 'More actions',
            icon: const Icon(Icons.more_vert),
            onSelected: (value) {
              if (value == 'prune') _pruneOldResolved();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'prune',
                child: Text('Clean up old resolved'),
              ),
            ],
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

          final allGroups = groupCrashReports(reports);
          final versionLabels =
              reports
                  .map((report) => crashVersionLabel(report.appVersion))
                  .toSet()
                ..remove(crashAllFilterValue);
          final sortedVersions = versionLabels.toList()..sort();
          final platformLabels =
              reports
                  .map((report) => crashPlatformLabel(report.platform))
                  .toSet()
                ..remove(crashAllFilterValue);
          final sortedPlatforms = platformLabels.toList()..sort();

          final versionFilter =
              _versionFilter != null && sortedVersions.contains(_versionFilter)
              ? _versionFilter
              : null;
          final platformFilter =
              _platformFilter != null &&
                  sortedPlatforms.contains(_platformFilter)
              ? _platformFilter
              : null;
          final query = _searchController.text.trim().toLowerCase();

          final groups = allGroups.where((group) {
            if (query.isNotEmpty &&
                !group.errorMessage.toLowerCase().contains(query)) {
              return false;
            }
            if (_statusFilter == crashStatusOpen && group.allResolved) {
              return false;
            }
            if (_statusFilter == crashStatusResolved && !group.allResolved) {
              return false;
            }
            if (versionFilter != null &&
                !group.affectedVersions.any(
                  (version) => crashVersionLabel(version) == versionFilter,
                )) {
              return false;
            }
            if (platformFilter != null &&
                !group.reports.any(
                  (report) =>
                      crashPlatformLabel(report.platform) == platformFilter,
                )) {
              return false;
            }
            return true;
          }).toList();

          final groupLabel = groups.length == 1
              ? '1 error group'
              : '${groups.length} error groups';
          final reportCount = groups.fold<int>(
            0,
            (sum, group) => sum + group.count,
          );
          final reportLabel = reportCount == 1
              ? '1 report'
              : '$reportCount reports';
          final hasActiveFilters =
              query.isNotEmpty ||
              _statusFilter != crashAllFilterValue ||
              versionFilter != null ||
              platformFilter != null;
          final headerText = groups.isEmpty
              ? 'No error groups match the filters.'
              : '${hasActiveFilters ? 'Filtered · ' : ''}$groupLabel · $reportLabel';

          return Column(
            children: [
              CrashReportFilterBar(
                searchController: _searchController,
                statusFilter: _statusFilter,
                versionFilter: versionFilter ?? crashAllFilterValue,
                platformFilter: platformFilter ?? crashAllFilterValue,
                versionLabels: sortedVersions,
                platformLabels: sortedPlatforms,
                showClearFilters: hasActiveFilters,
                onSearchChanged: () => setState(() {}),
                onStatusChanged: (value) =>
                    setState(() => _statusFilter = value),
                onVersionChanged: (value) => setState(
                  () => _versionFilter = value == crashAllFilterValue
                      ? null
                      : value,
                ),
                onPlatformChanged: (value) => setState(
                  () => _platformFilter = value == crashAllFilterValue
                      ? null
                      : value,
                ),
                onClearFilters: () {
                  _searchController.clear();
                  setState(() {
                    _statusFilter = crashAllFilterValue;
                    _versionFilter = null;
                    _platformFilter = null;
                  });
                },
              ),
              Expanded(
                child: RefreshIndicator(
                  color: InfernalColors.blood,
                  backgroundColor: InfernalColors.surface,
                  onRefresh: () async {
                    _invalidate();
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
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(InfernalSpacing.md),
                        itemCount: groups.length + 1,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: InfernalSpacing.sm),
                        itemBuilder: (context, index) {
                          if (index == 0) {
                            return Text(
                              headerText,
                              style: const TextStyle(
                                color: InfernalColors.textMuted,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            );
                          }

                          final group = groups[index - 1];
                          return CrashGroupCard(
                            key: PageStorageKey<String>(group.errorMessage),
                            group: group,
                            alertState: alertStates[group.errorMessage],
                            onShowDetails: _showDetails,
                            onDeleteReport: _deleteReport,
                            onResolveGroup: () =>
                                _setGroupResolved(group, true),
                            onReopenGroup: () =>
                                _setGroupResolved(group, false),
                            onDeleteGroup: () => _deleteGroup(group),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ],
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
                  onPressed: _invalidate,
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
