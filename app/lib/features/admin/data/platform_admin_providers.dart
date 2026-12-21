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

/// Crash reports, newest first. Readable by platform admins through RLS.
final crashReportsProvider = FutureProvider<List<CrashReport>>((ref) async {
  final rows = await sb.Supabase.instance.client
      .from('crash_reports')
      .select(
        'id, created_at, app_version, platform, route, user_email, '
        'error_message, stack_trace, resolved',
      )
      .order('created_at', ascending: false);
  return rows
      .map((row) => CrashReport.fromRow(Map<String, dynamic>.from(row)))
      .toList();
});

/// Marks a crash report resolved or reopens it. RLS allows platform admins only.
Future<void> setCrashReportResolved(String id, bool resolved) async {
  await sb.Supabase.instance.client.from('crash_reports').update({
    'resolved': resolved,
    'resolved_at': resolved ? DateTime.now().toUtc().toIso8601String() : null,
  }).eq('id', id);
}

/// Deletes a crash report. RLS allows platform admins only.
Future<void> deleteCrashReport(String id) async {
  await sb.Supabase.instance.client.from('crash_reports').delete().eq('id', id);
}
