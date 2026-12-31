import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../shared/domain/enums.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../../spots/domain/spot_models.dart';
import '../domain/shop_invite.dart';

/// Data shown on the platform admin dashboard and crash reports screen.

class PlatformShop {
  final String id;
  final String name;
  final String status;
  final String orgType;
  final String? parentOrgId;
  final String? slug;
  final int maxSubShops;
  final int maxContractors;
  final DateTime? suspendedAt;
  final String? suspendReason;
  final DateTime? deleteRequestedAt;
  final DateTime? scheduledDeleteAt;
  final DateTime? createdAt;

  const PlatformShop({
    required this.id,
    required this.name,
    this.status = 'active',
    this.orgType = 'shop',
    this.parentOrgId,
    this.slug,
    this.maxSubShops = 0,
    this.maxContractors = 0,
    this.suspendedAt,
    this.suspendReason,
    this.deleteRequestedAt,
    this.scheduledDeleteAt,
    this.createdAt,
  });

  bool get isActive => status == 'active';
  bool get isSuspended => status == 'suspended';
  bool get isPendingDelete => status == 'pending_delete';
  bool get isChildSpot => parentOrgId != null && parentOrgId!.isNotEmpty;
  bool get isStandaloneShop => orgType == 'shop' && !isChildSpot;

  String get typeLabel => switch (orgType) {
    'sub_shop' => 'SUB-SHOP',
    'contractor' => 'CONTRACTOR',
    _ => 'SHOP',
  };

  int? get daysUntilDelete {
    final target = scheduledDeleteAt;
    if (target == null) return null;
    final diff = target.difference(DateTime.now()).inHours;
    if (diff <= 0) return 0;
    return (diff + 23) ~/ 24;
  }

  PlatformShop copyWith({
    String? status,
    String? orgType,
    String? parentOrgId,
    bool clearParentOrgId = false,
    String? slug,
    int? maxSubShops,
    int? maxContractors,
    DateTime? suspendedAt,
    bool clearSuspendedAt = false,
    String? suspendReason,
    bool clearSuspendReason = false,
    DateTime? deleteRequestedAt,
    bool clearDeleteRequestedAt = false,
    DateTime? scheduledDeleteAt,
    bool clearScheduledDeleteAt = false,
  }) => PlatformShop(
    id: id,
    name: name,
    status: status ?? this.status,
    orgType: orgType ?? this.orgType,
    parentOrgId: clearParentOrgId ? null : (parentOrgId ?? this.parentOrgId),
    slug: slug ?? this.slug,
    maxSubShops: maxSubShops ?? this.maxSubShops,
    maxContractors: maxContractors ?? this.maxContractors,
    suspendedAt: clearSuspendedAt ? null : (suspendedAt ?? this.suspendedAt),
    suspendReason: clearSuspendReason
        ? null
        : (suspendReason ?? this.suspendReason),
    deleteRequestedAt: clearDeleteRequestedAt
        ? null
        : (deleteRequestedAt ?? this.deleteRequestedAt),
    scheduledDeleteAt: clearScheduledDeleteAt
        ? null
        : (scheduledDeleteAt ?? this.scheduledDeleteAt),
    createdAt: createdAt,
  );
}

class OrganizationLifecycleEvent {
  final String id;
  final String action;
  final String previousStatus;
  final String nextStatus;
  final String? reason;
  final DateTime? scheduledDeleteAt;
  final DateTime? createdAt;

  const OrganizationLifecycleEvent({
    required this.id,
    required this.action,
    required this.previousStatus,
    required this.nextStatus,
    this.reason,
    this.scheduledDeleteAt,
    this.createdAt,
  });

  factory OrganizationLifecycleEvent.fromRow(Map<String, dynamic> row) {
    return OrganizationLifecycleEvent(
      id: row['id']?.toString() ?? '',
      action: row['action'] as String? ?? '',
      previousStatus: row['previous_status'] as String? ?? '',
      nextStatus: row['next_status'] as String? ?? '',
      reason: row['reason'] as String?,
      scheduledDeleteAt: _parseTime(row['scheduled_delete_at']),
      createdAt: _parseTime(row['created_at']),
    );
  }
}

class MyOrgStatus {
  final String orgId;
  final String name;
  final String status;
  final String? suspendReason;
  final DateTime? suspendedAt;
  final DateTime? scheduledDeleteAt;

  const MyOrgStatus({
    required this.orgId,
    required this.name,
    required this.status,
    this.suspendReason,
    this.suspendedAt,
    this.scheduledDeleteAt,
  });

  bool get isInactive => status != 'active';
  bool get isPendingDelete => status == 'pending_delete';

  factory MyOrgStatus.fromJson(Map<String, dynamic> json) {
    return MyOrgStatus(
      orgId: json['org_id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      status: json['status'] as String? ?? 'active',
      suspendReason: json['suspend_reason'] as String?,
      suspendedAt: _parseTime(json['suspended_at']),
      scheduledDeleteAt: _parseTime(json['scheduled_delete_at']),
    );
  }
}

/// Editable shop settings shown on the platform admin Shops page.
class PlatformShopSettings {
  final String shopName;
  final String accentColor;
  final String depositType;
  final double depositAmount;
  final double tattooPerHour;
  final double piercingSingle;
  final double piercingMulti;
  final double shopMinimumRate;
  final double taxRate;

  const PlatformShopSettings({
    this.shopName = '',
    this.accentColor = '#FF0000',
    this.depositType = 'percentage',
    this.depositAmount = 20,
    this.tattooPerHour = 150,
    this.piercingSingle = 50,
    this.piercingMulti = 80,
    this.shopMinimumRate = 80,
    this.taxRate = 0.08,
  });

  factory PlatformShopSettings.fromRow(Map<String, dynamic> row) {
    final depositType = row['deposit_type'];
    return PlatformShopSettings(
      shopName: row['shop_name'] as String? ?? '',
      accentColor: row['accent_color'] as String? ?? '#FF0000',
      depositType: depositType == 'fixed' ? 'fixed' : 'percentage',
      depositAmount: (row['deposit_amount'] as num?)?.toDouble() ?? 20,
      tattooPerHour: (row['tattoo_per_hour'] as num?)?.toDouble() ?? 150,
      piercingSingle: (row['piercing_single'] as num?)?.toDouble() ?? 50,
      piercingMulti: (row['piercing_multi'] as num?)?.toDouble() ?? 80,
      shopMinimumRate:
          (row['shop_minimum_rate'] as num?)?.toDouble() ?? 80,
      taxRate: (row['tax_rate'] as num?)?.toDouble() ?? 0.08,
    );
  }

}

/// One user profile in a shop, shown read-only on the platform admin shop
/// detail page.
class PlatformShopUser {
  final String id;
  final String email;
  final String username;
  final String displayName;
  final String role;
  final bool isDeleted;

  const PlatformShopUser({
    required this.id,
    this.email = '',
    this.username = '',
    this.displayName = '',
    this.role = 'artist',
    this.isDeleted = false,
  });

  factory PlatformShopUser.fromRow(Map<String, dynamic> row) {
    final email = row['email'];
    final username = row['username'];
    final displayName = row['display_name'];
    final role = row['role'];
    return PlatformShopUser(
      id: row['id']?.toString() ?? '',
      email: email is String ? email : '',
      username: username is String ? username : '',
      displayName: displayName is String ? displayName : '',
      role: role is String && role.isNotEmpty ? role.toLowerCase() : 'artist',
      isDeleted: row['is_deleted'] as bool? ?? false,
    );
  }

  /// True when this user can manage the shop right now.
  bool get isShopAdmin =>
      !isDeleted && (role == 'admin' || role == 'owner');

  String get roleLabel => switch (role) {
        'admin' || 'owner' => 'SHOP ADMIN',
        'su' => 'PLATFORM ADMIN',
        _ => 'ARTIST',
      };
}

/// Row counts and stored size for one org-scoped table in a shop.
class PlatformShopTableStats {
  final String tableName;
  final int rowCount;
  final int sizeBytes;
  final int deletedCount;
  final DateTime? lastActivity;

  const PlatformShopTableStats({
    required this.tableName,
    this.rowCount = 0,
    this.sizeBytes = 0,
    this.deletedCount = 0,
    this.lastActivity,
  });

  factory PlatformShopTableStats.fromJson(Map<String, dynamic> json) {
    final name = json['table_name'];
    return PlatformShopTableStats(
      tableName: name is String ? name : '',
      rowCount: (json['row_count'] as num?)?.toInt() ?? 0,
      sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
      deletedCount: (json['deleted_count'] as num?)?.toInt() ?? 0,
      lastActivity: _parseTime(json['last_activity']),
    );
  }
}

/// Database usage for one shop, from platform_shop_db_stats (migrations 25,
/// 30 and 32).
class PlatformShopDbStats {
  final List<PlatformShopTableStats> tables;
  final int totalRows;
  final int totalBytes;
  final int totalDeleted;
  final DateTime? lastActivity;

  const PlatformShopDbStats({
    this.tables = const [],
    this.totalRows = 0,
    this.totalBytes = 0,
    this.totalDeleted = 0,
    this.lastActivity,
  });

  factory PlatformShopDbStats.fromJson(Map<String, dynamic> json) {
    final rawTables = json['tables'];
    final tables = <PlatformShopTableStats>[];
    if (rawTables is List) {
      for (final item in rawTables) {
        if (item is Map) {
          tables.add(
            PlatformShopTableStats.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }
    return PlatformShopDbStats(
      tables: tables,
      totalRows: (json['total_rows'] as num?)?.toInt() ?? 0,
      totalBytes: (json['total_bytes'] as num?)?.toInt() ?? 0,
      totalDeleted: (json['total_deleted'] as num?)?.toInt() ?? 0,
      lastActivity: _parseTime(json['last_activity']),
    );
  }
}

class PlatformShopRequest {
  final String id;
  final String shopName;
  final String email;
  final String displayName;
  final String status;
  final DateTime? requestedAt;
  final DateTime? approvedAt;

  const PlatformShopRequest({
    required this.id,
    required this.shopName,
    required this.email,
    required this.displayName,
    required this.status,
    this.requestedAt,
    this.approvedAt,
  });

  bool get isExpired => isShopInviteExpired(
        status: status,
        approvedAt: approvedAt,
        requestedAt: requestedAt,
      );

  String get displayStatus => isExpired ? 'expired' : status;

  bool get isOpen =>
      status == 'pending' || (status == 'approved' && !isExpired);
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
      .select(
        'id, name, status, org_type, parent_org_id, slug, '
        'max_sub_shops, max_contractors, suspended_at, suspend_reason, '
        'delete_requested_at, scheduled_delete_at, created_at',
      )
      .order('created_at', ascending: false);
  return rows.map((row) {
    final data = Map<String, dynamic>.from(row);
    return PlatformShop(
      id: data['id'] as String? ?? '',
      name: data['name'] as String? ?? '',
      status: data['status'] as String? ?? 'active',
      orgType: data['org_type'] as String? ?? 'shop',
      parentOrgId: data['parent_org_id'] as String?,
      slug: data['slug'] as String?,
      maxSubShops: (data['max_sub_shops'] as num?)?.toInt() ?? 0,
      maxContractors: (data['max_contractors'] as num?)?.toInt() ?? 0,
      suspendedAt: _parseTime(data['suspended_at']),
      suspendReason: data['suspend_reason'] as String?,
      deleteRequestedAt: _parseTime(data['delete_requested_at']),
      scheduledDeleteAt: _parseTime(data['scheduled_delete_at']),
      createdAt: _parseTime(data['created_at']),
    );
  }).toList();
});

/// Caller-scoped shop status for the Shop Inactive screen (Migration 53).
/// Returns `null` when unauthenticated or signed in as platform admin (`su`)
/// so `/login` never issues unauthenticated RPC calls.
final myOrgStatusProvider = FutureProvider<MyOrgStatus?>((ref) async {
  final auth = ref.watch(authServiceProvider).value;
  final user = auth?.maybeWhen(
    authenticated: (u) => u,
    orElse: () => null,
  );
  if (user == null || user.role == UserRole.su) return null;
  final res = await sb.Supabase.instance.client.rpc('get_my_org_status');
  if (res is Map) {
    return MyOrgStatus.fromJson(Map<String, dynamic>.from(res));
  }
  return null;
});

/// Reads shop settings and updates shop users for the platform admin shop
/// detail page. RLS allows platform admins to read any shop settings (migration
/// 22). User writes run through platform_update_shop_user (migration 26).
class PlatformShopActions {
  const PlatformShopActions();

  Future<PlatformShopSettings> fetchSettings(String shopId) async {
    final row = await sb.Supabase.instance.client
        .from('settings')
        .select(
          'org_id, shop_name, accent_color, deposit_type, deposit_amount, '
          'tattoo_per_hour, piercing_single, piercing_multi, '
          'shop_minimum_rate, tax_rate',
        )
        .eq('org_id', shopId)
        .maybeSingle();
    return row == null
        ? const PlatformShopSettings()
        : PlatformShopSettings.fromRow(Map<String, dynamic>.from(row));
  }

  /// Makes a shop user an admin or an artist, and/or deactivates or
  /// reactivates the user. Runs through platform_update_shop_user (migration
  /// 26), which blocks removing the last active shop admin.
  Future<void> updateShopUser({
    required String userId,
    required String role,
    required bool isDeleted,
  }) async {
    await sb.Supabase.instance.client.rpc(
      'platform_update_shop_user',
      params: {
        'p_user_id': userId,
        'p_role': role,
        'p_is_deleted': isDeleted,
      },
    );
  }

  /// Runs a sign-in help action for a shop user through the
  /// shop-user-auth-help Edge Function (reset-password, sign-out-everywhere or
  /// unlock-sign-in). The function checks platform admin access itself.
  Future<void> sendAuthHelp({
    required String userId,
    required String action,
  }) async {
    try {
      await sb.Supabase.instance.client.functions.invoke(
        'shop-user-auth-help',
        body: {'userId': userId, 'action': action},
      );
    } catch (e) {
      throw Exception(_functionErrorMessage(e));
    }
  }

  /// Updates an organization's lifecycle status through the
  /// `manage-shop-lifecycle` Edge Function (suspend, reactivate,
  /// schedule-delete, cancel-delete, restore).
  Future<Map<String, dynamic>> manageShopLifecycle({
    required String shopId,
    required String action,
    String? reason,
  }) async {
    try {
      final res = await sb.Supabase.instance.client.functions.invoke(
        'manage-shop-lifecycle',
        body: {
          'orgId': shopId,
          'action': action,
          if (reason != null && reason.trim().isNotEmpty)
            'reason': reason.trim(),
        },
      );
      if (res.data is Map) {
        return Map<String, dynamic>.from(res.data as Map);
      }
      return const {};
    } catch (e) {
      throw Exception(_functionErrorMessage(e));
    }
  }

  /// Fetches recent lifecycle events for one shop.
  Future<List<OrganizationLifecycleEvent>> fetchLifecycleEvents(
    String shopId,
  ) async {
    try {
      final res = await sb.Supabase.instance.client.functions.invoke(
        'manage-shop-lifecycle',
        body: {'orgId': shopId, 'action': 'list-events'},
      );
      final raw = res.data is Map ? (res.data as Map)['events'] : null;
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((r) => OrganizationLifecycleEvent.fromRow(Map<String, dynamic>.from(r)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Reads the optional global active-org safety cap (`platform_settings.max_total_active_orgs`).
  Future<int?> fetchGlobalOrgCap() async {
    final res = await sb.Supabase.instance.client.rpc(
      'platform_get_global_org_cap',
    );
    if (res is num) return res.toInt();
    return null;
  }

  /// Updates `platform_settings.max_total_active_orgs` (`null` = unlimited).
  Future<int?> updateGlobalOrgCap(int? maxTotalActiveOrgs) async {
    final res = await sb.Supabase.instance.client.rpc(
      'platform_update_global_org_cap',
      params: {'p_max_total_active_orgs': maxTotalActiveOrgs},
    );
    if (res is! Map) {
      throw Exception('Unexpected response updating global cap.');
    }
    final data = Map<String, dynamic>.from(res);
    final status = data['status'] as String? ?? 'error';
    if (status != 'ok') {
      throw Exception(spotRpcErrorMessage(status, data['message'] as String?));
    }
    final cap = data['max_total_active_orgs'];
    return cap is num ? cap.toInt() : null;
  }

  /// Updates a parent standalone shop's `max_sub_shops` and `max_contractors` caps.
  Future<({int maxSubShops, int maxContractors})> updateSpotCaps({
    required String parentOrgId,
    required int maxSubShops,
    required int maxContractors,
  }) async {
    final res = await sb.Supabase.instance.client.rpc(
      'platform_update_spot_caps',
      params: {
        'p_parent_org_id': parentOrgId,
        'p_max_sub_shops': maxSubShops,
        'p_max_contractors': maxContractors,
      },
    );
    if (res is! Map) {
      throw Exception('Unexpected response updating spot caps.');
    }
    final data = Map<String, dynamic>.from(res);
    final status = data['status'] as String? ?? 'error';
    if (status != 'ok') {
      throw Exception(spotRpcErrorMessage(status, data['message'] as String?));
    }
    return (
      maxSubShops: (data['max_sub_shops'] as num?)?.toInt() ?? maxSubShops,
      maxContractors:
          (data['max_contractors'] as num?)?.toInt() ?? maxContractors,
    );
  }

  /// Creates an isolated child `sub_shop` or `contractor` under an active parent shop.
  Future<Map<String, dynamic>> createChildSpot({
    required String parentOrgId,
    required String spotId,
    required String name,
    required String orgType,
    String? slug,
  }) async {
    final res = await sb.Supabase.instance.client.rpc(
      'platform_create_child_spot',
      params: {
        'p_parent_org_id': parentOrgId,
        'p_spot_id': spotId.trim().toLowerCase(),
        'p_name': name.trim(),
        'p_org_type': orgType,
        'p_slug': slug?.trim().toLowerCase(),
      },
    );
    if (res is! Map) {
      throw Exception('Unexpected response creating child spot.');
    }
    final data = Map<String, dynamic>.from(res);
    final status = data['status'] as String? ?? 'error';
    if (status != 'ok') {
      throw Exception(spotRpcErrorMessage(status, data['message'] as String?));
    }
    return data;
  }
}

/// Optional global active-org safety cap shown on `/admin/shops`.
final platformGlobalOrgCapProvider = FutureProvider<int?>(
  (ref) => ref.read(platformShopActionsProvider).fetchGlobalOrgCap(),
);

/// Lifecycle audit events for one shop, newest first.
final platformShopLifecycleEventsProvider =
    FutureProvider.family<List<OrganizationLifecycleEvent>, String>(
      (ref, shopId) =>
          ref.read(platformShopActionsProvider).fetchLifecycleEvents(shopId),
    );

String _functionErrorMessage(Object error) {
  try {
    final dynamic details = (error as dynamic).details;
    if (details is Map && details['error'] is String) {
      return details['error'] as String;
    }
    if (details is String && details.isNotEmpty) {
      return details;
    }
  } catch (parseError) {
    return error.toString();
  }
  return error.toString();
}

/// Shop actions. The shop detail page reads this provider so tests can replace
/// it.
final platformShopActionsProvider =
    Provider<PlatformShopActions>((ref) => const PlatformShopActions());

/// Read-only settings for one shop.
final platformShopSettingsProvider =
    FutureProvider.family<PlatformShopSettings, String>((ref, shopId) =>
        ref.read(platformShopActionsProvider).fetchSettings(shopId));

/// Users in one shop, readable by platform admins through RLS (migration 24).
/// Active shop admins come first, deactivated users come last.
final platformShopUsersProvider =
    FutureProvider.family<List<PlatformShopUser>, String>((ref, shopId) async {
  final rows = await sb.Supabase.instance.client
      .from('users')
      .select('id, email, username, display_name, role, is_deleted')
      .eq('org_id', shopId);
  final users = rows
      .map((row) => PlatformShopUser.fromRow(Map<String, dynamic>.from(row)))
      .toList();
  users.sort((a, b) {
    if (a.isDeleted != b.isDeleted) return a.isDeleted ? 1 : -1;
    if (a.isShopAdmin != b.isShopAdmin) return a.isShopAdmin ? -1 : 1;
    final aName = (a.displayName.isNotEmpty ? a.displayName : a.username)
        .toLowerCase();
    final bName = (b.displayName.isNotEmpty ? b.displayName : b.username)
        .toLowerCase();
    return aName.compareTo(bName);
  });
  return users;
});

/// Database usage for one shop: row counts, stored sizes and deleted row
/// counts per org-scoped table, plus the newest activity date. Readable by
/// platform admins through the platform_shop_db_stats RPC (migrations 25,
/// 30 and 32).
final platformShopDbStatsProvider =
    FutureProvider.family<PlatformShopDbStats, String>((ref, shopId) async {
  final data = await sb.Supabase.instance.client.rpc(
    'platform_shop_db_stats',
    params: {'p_org_id': shopId},
  );
  if (data is Map) {
    return PlatformShopDbStats.fromJson(Map<String, dynamic>.from(data));
  }
  return const PlatformShopDbStats();
});

/// Shop requests, newest first. Readable by platform admins through RLS.
/// Claimed requests are hidden because the shop is now on the Shops page.
final platformShopRequestsProvider =
    FutureProvider<List<PlatformShopRequest>>((ref) async {
  final rows = await sb.Supabase.instance.client
      .from('requests')
      .select('id, shop_name, email, display_name, status, requested_at, approved_at')
      .neq('status', claimedShopRequestStatus)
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
      approvedAt: _parseTime(data['approved_at']),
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

/// Platform admin email sender settings from platform_email_settings
/// (migration 31). When no SMTP server is connected, invite emails open in the
/// system email app. Google is coming soon and is not set up yet.
class PlatformEmailConfig {
  final String? type;
  final bool smtpConnected;
  final String smtpHost;
  final int smtpPort;
  final String smtpUser;
  final bool googleConnected;

  const PlatformEmailConfig({
    this.type,
    this.smtpConnected = false,
    this.smtpHost = '',
    this.smtpPort = 587,
    this.smtpUser = '',
    this.googleConnected = false,
  });

  bool get smtpReady =>
      smtpConnected && type == 'smtp' && smtpHost.isNotEmpty;

  factory PlatformEmailConfig.fromRow(Map<String, dynamic> row) {
    final type = row['type'];
    return PlatformEmailConfig(
      type: type is String && type.isNotEmpty ? type : null,
      smtpConnected: row['smtp_connected'] as bool? ?? false,
      smtpHost: row['smtp_host'] as String? ?? '',
      smtpPort: (row['smtp_port'] as num?)?.toInt() ?? 587,
      smtpUser: row['smtp_user'] as String? ?? '',
      googleConnected: row['google_connected'] as bool? ?? false,
    );
  }
}

/// Result of a platform email send attempt. When [sent] is false, the app
/// opens the system email app ([fallback] is 'system').
class PlatformEmailSendResult {
  final bool sent;
  final String fallback;
  final String? error;

  const PlatformEmailSendResult({
    required this.sent,
    this.fallback = 'system',
    this.error,
  });
}

/// Saves and tests platform SMTP settings and sends platform admin email
/// through the platform-email Edge Function. The function checks platform
/// admin access itself.
class PlatformEmailActions {
  const PlatformEmailActions();

  Future<PlatformEmailConfig> fetchConfig() async {
    final row = await sb.Supabase.instance.client
        .from('platform_email_settings')
        .select(
          'type, smtp_connected, smtp_host, smtp_port, smtp_user, '
          'google_connected',
        )
        .eq('id', 1)
        .maybeSingle();
    return row == null
        ? const PlatformEmailConfig()
        : PlatformEmailConfig.fromRow(Map<String, dynamic>.from(row));
  }

  Future<void> saveSmtpConfig({
    required String host,
    required int port,
    required String user,
    required String password,
  }) async {
    await _invoke('save-smtp', {
      'host': host,
      'port': port,
      'user': user,
      'password': password,
    });
  }

  Future<void> testSmtpConnection({
    required String host,
    required int port,
    required String user,
    required String password,
  }) async {
    await _invoke('test-smtp', {
      'host': host,
      'port': port,
      'user': user,
      'password': password,
    });
  }

  Future<void> disconnect() async {
    await _invoke('disconnect', const {});
  }

  Future<PlatformEmailSendResult> sendEmail({
    required String to,
    required String subject,
    required String text,
  }) async {
    final data = await _invoke('send', {
      'to': to,
      'subject': subject,
      'text': text,
    });
    final fallback = data['fallback'];
    final error = data['error'];
    return PlatformEmailSendResult(
      sent: data['sent'] == true,
      fallback: fallback is String && fallback.isNotEmpty
          ? fallback
          : 'system',
      error: error is String && error.isNotEmpty ? error : null,
    );
  }

  Future<Map<String, dynamic>> _invoke(
    String action,
    Map<String, dynamic> body,
  ) async {
    try {
      final response = await sb.Supabase.instance.client.functions.invoke(
        'platform-email',
        body: {'action': action, ...body},
      );
      final data = response.data;
      return data is Map
          ? Map<String, dynamic>.from(data)
          : <String, dynamic>{};
    } catch (e) {
      throw Exception(_functionErrorMessage(e));
    }
  }
}

final platformEmailActionsProvider =
    Provider<PlatformEmailActions>((ref) => const PlatformEmailActions());

/// Current platform email sender configuration, readable by platform admins
/// through RLS (migration 31).
final platformEmailConfigProvider =
    FutureProvider<PlatformEmailConfig>((ref) =>
        ref.read(platformEmailActionsProvider).fetchConfig());
