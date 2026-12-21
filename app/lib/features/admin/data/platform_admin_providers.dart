import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// Data shown on the platform admin dashboard and crash reports screen.

class PlatformShop {
  final String id;
  final String name;
  final DateTime? createdAt;

  const PlatformShop({required this.id, required this.name, this.createdAt});
}

class PlatformShopRequest {
  final String id;
  final String shopName;
  final String email;
  final String displayName;
  final String status;
  final DateTime? requestedAt;

  const PlatformShopRequest({
    required this.id,
    required this.shopName,
    required this.email,
    required this.displayName,
    required this.status,
    this.requestedAt,
  });

  bool get isOpen => status == 'pending' || status == 'approved';
}

class CrashReport {
  final String id;
  final DateTime createdAt;
  final String appVersion;
  final String platform;
  final String route;
  final String? userEmail;
  final String errorMessage;
  final String stackTrace;
  final bool resolved;

  const CrashReport({
    required this.id,
    required this.createdAt,
    required this.appVersion,
    required this.platform,
    required this.route,
    required this.userEmail,
    required this.errorMessage,
    required this.stackTrace,
    required this.resolved,
  });

  factory CrashReport.fromRow(Map<String, dynamic> row) {
    final email = row['user_email'];
    return CrashReport(
      id: row['id'] as String? ?? '',
      createdAt:
          DateTime.tryParse(row['created_at'] as String? ?? '')?.toLocal() ??
          DateTime.now(),
      appVersion: row['app_version'] as String? ?? '',
      platform: row['platform'] as String? ?? '',
      route: row['route'] as String? ?? '',
      userEmail: email is String && email.isNotEmpty ? email : null,
      errorMessage: row['error_message'] as String? ?? '',
      stackTrace: row['stack_trace'] as String? ?? '',
      resolved: row['resolved'] as bool? ?? false,
    );
  }
}

/// One error message with all matching crash reports.
class CrashReportGroup {
  final String errorMessage;
  final List<CrashReport> reports;
  final List<String> affectedVersions;
  final DateTime firstSeen;
  final DateTime lastSeen;

  const CrashReportGroup({
    required this.errorMessage,
    required this.reports,
    required this.affectedVersions,
    required this.firstSeen,
    required this.lastSeen,
  });

  int get count => reports.length;

  int get unresolvedCount => reports.where((report) => !report.resolved).length;

  bool get allResolved => unresolvedCount == 0;
}

/// Groups crash reports by trimmed error message, newest group first.
List<CrashReportGroup> groupCrashReports(List<CrashReport> reports) {
  final byError = <String, List<CrashReport>>{};
  for (final report in reports) {
    final key = report.errorMessage.trim();
    byError.putIfAbsent(key, () => []).add(report);
  }

  final groups = <CrashReportGroup>[];
  for (final entry in byError.entries) {
    final grouped = entry.value;
    var firstSeen = grouped.first.createdAt;
    var lastSeen = grouped.first.createdAt;
    final versions = <String>[];
    for (final report in grouped) {
      if (report.createdAt.isBefore(firstSeen)) firstSeen = report.createdAt;
      if (report.createdAt.isAfter(lastSeen)) lastSeen = report.createdAt;
      if (!versions.contains(report.appVersion)) {
        versions.add(report.appVersion);
      }
    }
    groups.add(
      CrashReportGroup(
        errorMessage: entry.key,
        reports: grouped,
        affectedVersions: versions,
        firstSeen: firstSeen,
        lastSeen: lastSeen,
      ),
    );
  }

  groups.sort((a, b) {
    final byLastSeen = b.lastSeen.compareTo(a.lastSeen);
    if (byLastSeen != 0) return byLastSeen;
    return a.errorMessage.compareTo(b.errorMessage);
  });
  return groups;
}

DateTime? _parseTime(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toLocal() : null;

/// All shops, newest first. Readable by platform admins through RLS.
final platformShopsProvider = FutureProvider<List<PlatformShop>>((ref) async {
  final rows = await sb.Supabase.instance.client
      .from('organizations')
      .select('id, name, created_at')
      .order('created_at', ascending: false);
  return rows.map((row) {
    final data = Map<String, dynamic>.from(row);
    return PlatformShop(
      id: data['id'] as String? ?? '',
      name: data['name'] as String? ?? '',
      createdAt: _parseTime(data['created_at']),
    );
  }).toList();
});

/// Shop requests, newest first. Readable by platform admins through RLS.
final platformShopRequestsProvider =
    FutureProvider<List<PlatformShopRequest>>((ref) async {
  final rows = await sb.Supabase.instance.client
      .from('requests')
      .select('id, shop_name, email, display_name, status, requested_at')
      .order('requested_at', ascending: false);
  return rows.map((row) {
    final data = Map<String, dynamic>.from(row);
    return PlatformShopRequest(
      id: data['id'] as String? ?? '',
      shopName: data['shop_name'] as String? ?? '',
      email: data['email'] as String? ?? '',
      displayName: data['display_name'] as String? ?? '',
      status: data['status'] as String? ?? 'pending',
      requestedAt: _parseTime(data['requested_at']),
    );
  }).toList();
});

/// Last alert result for one crash error group.
class CrashAlertState {
  final String errorMessage;
  final DateTime? lastAlertedAt;
  final DateTime? lastAttemptAt;
  final String? lastStatus;
  final String? lastError;

  const CrashAlertState({
    required this.errorMessage,
    this.lastAlertedAt,
    this.lastAttemptAt,
    this.lastStatus,
    this.lastError,
  });

  bool get failed => lastStatus == 'failed';

  factory CrashAlertState.fromRow(Map<String, dynamic> row) {
    final error = row['error_message'];
    final status = row['last_status'];
    final lastError = row['last_error'];
    return CrashAlertState(
      errorMessage: error is String ? error.trim() : '',
      lastAlertedAt: _parseTime(row['last_alerted_at']),
      lastAttemptAt: _parseTime(row['last_attempt_at']),
      lastStatus: status is String && status.isNotEmpty ? status : null,
      lastError: lastError is String && lastError.isNotEmpty ? lastError : null,
    );
  }
}

/// Crash reports without stack traces, newest first. Readable by platform
/// admins through RLS. Load the stack trace with [fetchCrashReport] when a
/// report is opened.
final crashReportsProvider = FutureProvider<List<CrashReport>>((ref) async {
  final rows = await sb.Supabase.instance.client
      .from('crash_reports')
      .select(
        'id, created_at, app_version, platform, route, user_email, '
        'error_message, resolved',
      )
      .order('created_at', ascending: false);
  return rows
      .map((row) => CrashReport.fromRow(Map<String, dynamic>.from(row)))
      .toList();
});

/// Crash alert state per error group, keyed by trimmed error message.
/// Readable by platform admins through RLS. Writes are service role only.
final crashAlertStatesProvider =
    FutureProvider<Map<String, CrashAlertState>>((ref) async {
  final rows = await sb.Supabase.instance.client
      .from('crash_alert_state')
      .select(
        'error_message, last_alerted_at, last_attempt_at, last_status, '
        'last_error',
      )
      .not('error_message', 'is', null);
  final states = <String, CrashAlertState>{};
  for (final row in rows) {
    final state = CrashAlertState.fromRow(Map<String, dynamic>.from(row));
    if (state.errorMessage.isNotEmpty) states[state.errorMessage] = state;
  }
  return states;
});

/// Loads one full crash report, including its stack trace.
Future<CrashReport> fetchCrashReport(String id) async {
  final row = await sb.Supabase.instance.client
      .from('crash_reports')
      .select(
        'id, created_at, app_version, platform, route, user_email, '
        'error_message, stack_trace, resolved',
      )
      .eq('id', id)
      .single();
  return CrashReport.fromRow(Map<String, dynamic>.from(row));
}

/// Marks a crash report resolved or reopens it. RLS allows platform admins only.
Future<void> setCrashReportResolved(String id, bool resolved) =>
    setCrashReportsResolved([id], resolved);

/// Marks several crash reports resolved or reopens them.
Future<void> setCrashReportsResolved(
  Iterable<String> ids,
  bool resolved,
) async {
  final list = ids.toList();
  if (list.isEmpty) return;
  await sb.Supabase.instance.client.from('crash_reports').update({
    'resolved': resolved,
    'resolved_at': resolved ? DateTime.now().toUtc().toIso8601String() : null,
  }).inFilter('id', list);
}

/// Deletes a crash report. RLS allows platform admins only.
Future<void> deleteCrashReport(String id) => deleteCrashReports([id]);

/// Deletes several crash reports.
Future<void> deleteCrashReports(Iterable<String> ids) async {
  final list = ids.toList();
  if (list.isEmpty) return;
  await sb.Supabase.instance.client
      .from('crash_reports')
      .delete()
      .inFilter('id', list);
}

/// Deletes resolved crash reports resolved before [cutoff].
/// Returns the number of deleted reports.
Future<int> deleteResolvedCrashReportsBefore(DateTime cutoff) async {
  final rows = await sb.Supabase.instance.client
      .from('crash_reports')
      .delete()
      .eq('resolved', true)
      .lt('resolved_at', cutoff.toUtc().toIso8601String())
      .select('id');
  return rows.length;
}

/// Crash report actions. Pages read this provider so tests can replace it.
class CrashReportActions {
  const CrashReportActions();

  Future<CrashReport> fetchFull(String id) => fetchCrashReport(id);

  Future<void> setResolved(String id, bool resolved) =>
      setCrashReportResolved(id, resolved);

  Future<void> delete(String id) => deleteCrashReport(id);

  Future<void> setGroupResolved(Iterable<String> ids, bool resolved) =>
      setCrashReportsResolved(ids, resolved);

  Future<void> deleteGroup(Iterable<String> ids) => deleteCrashReports(ids);

  Future<int> deleteResolvedBefore(DateTime cutoff) =>
      deleteResolvedCrashReportsBefore(cutoff);
}

final crashReportActionsProvider =
    Provider<CrashReportActions>((ref) => const CrashReportActions());
