import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme/tokens.dart';
import '../../data/platform_admin_providers.dart';
import '../crash_report_format.dart';
import 'crash_report_confirm_dialogs.dart';
import 'crash_status_chip.dart';

enum CrashReportDialogAction { updated, deleted }

/// Full view of one crash report with resolve, reopen and delete actions.
class CrashReportDialog extends ConsumerStatefulWidget {
  const CrashReportDialog({super.key, required this.report});

  final CrashReport report;

  @override
  ConsumerState<CrashReportDialog> createState() => _CrashReportDialogState();
}

class _CrashReportDialogState extends ConsumerState<CrashReportDialog> {
  late bool _resolved;
  bool _isSaving = false;
  String? _error;
  Future<CrashReport>? _fullReport;

  @override
  void initState() {
    super.initState();
    _resolved = widget.report.resolved;
    // List rows leave out the stack trace. Load the full report when opened.
    if (widget.report.stackTrace.isEmpty) {
      _fullReport = ref
          .read(crashReportActionsProvider)
          .fetchFull(widget.report.id);
    }
  }

  Future<void> _toggleResolved() async {
    if (_isSaving) return;
    final next = !_resolved;
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await ref
          .read(crashReportActionsProvider)
          .setResolved(widget.report.id, next);
      if (mounted) Navigator.pop(context, CrashReportDialogAction.updated);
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
    final confirmed = await confirmCrashAction(
      context,
      title: 'DELETE CRASH REPORT?',
      message:
          'Permanently remove "${shortCrashMessage(widget.report.errorMessage)}"? '
          'This cannot be undone.',
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await ref.read(crashReportActionsProvider).delete(widget.report.id);
      if (mounted) Navigator.pop(context, CrashReportDialogAction.deleted);
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _error = error.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Widget _buildStackTrace(CrashReport report) {
    if (report.stackTrace.isNotEmpty) {
      return _StackTraceBox(trace: report.stackTrace);
    }
    return FutureBuilder<CrashReport>(
      future: _fullReport,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const _StackTraceBox(
            trace: '',
            message: 'Loading stack trace...',
          );
        }
        if (snapshot.hasError) {
          return _StackTraceBox(
            trace: '',
            message: 'Could not load stack trace: ${snapshot.error}',
            isError: true,
          );
        }
        return _StackTraceBox(trace: snapshot.data?.stackTrace ?? '');
      },
    );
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
            CrashStatusChip(resolved: _resolved),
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
                _buildStackTrace(report),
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

class _StackTraceBox extends StatelessWidget {
  const _StackTraceBox({
    required this.trace,
    this.message,
    this.isError = false,
  });

  final String trace;
  final String? message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final text =
        message ?? (trace.isEmpty ? 'No stack trace recorded.' : trace);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(InfernalSpacing.sm),
      decoration: BoxDecoration(
        color: InfernalColors.background,
        borderRadius: BorderRadius.circular(InfernalRadius.md),
        border: Border.all(color: InfernalColors.divider),
      ),
      child: SelectableText(
        text,
        style: TextStyle(
          color: isError ? InfernalColors.error : InfernalColors.textSecondary,
          fontSize: 11,
          fontFamily: 'monospace',
          height: 1.4,
        ),
      ),
    );
  }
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
