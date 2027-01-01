import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../data/org_provider.dart';
import '../storage/redacted_storage_errors.dart';

part 'integration_service.g.dart';

/// Explicit non-secret column allowlist for `public.integration_settings`.
///
/// Legacy production databases still contain `smtp_password` on this table;
/// omitting it prevents credential exposure and avoids HTTP 403 / 42501 when
/// column-level `SELECT` on `smtp_password` is revoked (Package B / D5).
const List<String> kIntegrationSettingsPublicColumns = [
  'org_id',
  'type',
  'google_connected',
  'google_email',
  'google_scopes',
  'google_email_enabled',
  'google_calendar_name',
  'google_contact_group_name',
  'smtp_connected',
  'smtp_host',
  'smtp_port',
  'smtp_user',
  'appointment_confirmations_enabled',
  'appointment_reminders_enabled',
  'appointment_reminder_hours',
  'updated_at',
];

final String kIntegrationSettingsPublicSelect =
    kIntegrationSettingsPublicColumns.join(',');

typedef IntegrationSettingsFetcher =
    Future<Map<String, dynamic>?> Function(String orgId, String columns);

typedef IntegrationSettingsUnsubscribe = FutureOr<void> Function();

typedef IntegrationSettingsChangeSubscriber =
    IntegrationSettingsUnsubscribe Function(
      String orgId,
      void Function() onChange,
    );

class GoogleOAuthNotConfiguredException implements Exception {
  final String message;
  const GoogleOAuthNotConfiguredException([
    this.message =
        'Google Workspace OAuth is not configured on this server yet.',
  ]);

  @override
  String toString() => message;
}

class GoogleIntegrationStatus {
  final bool connected;
  final String email;
  final List<String> scopes;
  final bool emailEnabled;
  final String calendarName;
  final String contactGroupName;

  GoogleIntegrationStatus({
    this.connected = false,
    this.email = '',
    this.scopes = const [],
    this.emailEnabled = true,
    this.calendarName = '',
    this.contactGroupName = '',
  });

  factory GoogleIntegrationStatus.fromJson(Map<String, dynamic> json) {
    return GoogleIntegrationStatus(
      connected: json['connected'] as bool? ?? false,
      email: json['email'] as String? ?? '',
      scopes: List<String>.from(json['scopes'] ?? const []),
      emailEnabled: json['emailEnabled'] as bool? ?? true,
      calendarName: json['calendarName'] as String? ?? '',
      contactGroupName: json['contactGroupName'] as String? ?? '',
    );
  }
}

class SmtpIntegrationStatus {
  final bool connected;
  final String host;
  final int port;
  final String user;

  SmtpIntegrationStatus({
    this.connected = false,
    this.host = '',
    this.port = 587,
    this.user = '',
  });

  factory SmtpIntegrationStatus.fromJson(Map<String, dynamic> json) {
    return SmtpIntegrationStatus(
      connected: json['connected'] as bool? ?? false,
      host: json['host'] as String? ?? '',
      port: json['port'] as int? ?? 587,
      user: json['user'] as String? ?? '',
    );
  }
}

class IntegrationConfig {
  final String? type; // 'google' | 'smtp' | null
  final GoogleIntegrationStatus google;
  final SmtpIntegrationStatus smtp;
  final bool appointmentConfirmationsEnabled;
  final bool appointmentRemindersEnabled;
  final int appointmentReminderHours;

  IntegrationConfig({
    this.type,
    required this.google,
    required this.smtp,
    this.appointmentConfirmationsEnabled = true,
    this.appointmentRemindersEnabled = true,
    this.appointmentReminderHours = 24,
  });

  /// Returns `'google'`, `'smtp'`, or `null` matching `send-email` routing.
  String? get activeEmailProvider {
    if (google.connected && google.emailEnabled) return 'google';
    if (smtp.connected) return 'smtp';
    if (!google.connected && !smtp.connected && (type == 'google' || type == 'smtp')) {
      return type;
    }
    return null;
  }

  /// True when an email address uses `@gmail.com` or `@googlemail.com`.
  static bool isGmailAddress(String email) {
    final normalized = email.trim().toLowerCase();
    return normalized.endsWith('@gmail.com') ||
        normalized.endsWith('@googlemail.com');
  }

  factory IntegrationConfig.empty() {
    return IntegrationConfig(
      google: GoogleIntegrationStatus(),
      smtp: SmtpIntegrationStatus(),
    );
  }

  factory IntegrationConfig.fromJson(Map<String, dynamic> json) {
    return IntegrationConfig(
      type: json['type'] as String?,
      google: json['google'] != null
          ? GoogleIntegrationStatus.fromJson(Map<String, dynamic>.from(json['google']))
          : GoogleIntegrationStatus(),
      smtp: json['smtp'] != null
          ? SmtpIntegrationStatus.fromJson(Map<String, dynamic>.from(json['smtp']))
          : SmtpIntegrationStatus(),
      appointmentConfirmationsEnabled:
          json['appointmentConfirmationsEnabled'] as bool? ?? true,
      appointmentRemindersEnabled:
          json['appointmentRemindersEnabled'] as bool? ?? true,
      appointmentReminderHours:
          (json['appointmentReminderHours'] as num?)?.toInt() ?? 24,
    );
  }
}

class GoogleContact {
  final String name;
  final String email;
  final String phone;

  GoogleContact({required this.name, required this.email, required this.phone});

  factory GoogleContact.fromJson(Map<String, dynamic> json) {
    return GoogleContact(
      name: json['name'] as String? ?? '',
      email: json['email'] as String? ?? '',
      phone: json['phone'] as String? ?? '',
    );
  }
}

@riverpod
IntegrationService integrationService(Ref ref) {
  ref.watch(orgIdProvider);
  return IntegrationService(ref);
}

@riverpod
Stream<IntegrationConfig> watchIntegrationConfig(Ref ref) {
  final orgId = ref.watch(orgIdProvider);
  final service = ref.watch(integrationServiceProvider);
  return service.watchConfig(orgId: orgId);
}

class IntegrationService {
  final Ref _ref;
  final IntegrationSettingsFetcher? _fetchConfig;
  final IntegrationSettingsChangeSubscriber? _subscribeChanges;
  final Future<String> Function(String orgId, String redirectUrl)?
  _startGoogleOAuthFn;
  final Future<Map<String, dynamic>> Function(String orgId)?
  _syncAllAppointmentsFn;
  final Future<Map<String, dynamic>> Function(String orgId)?
  _syncAllContactsFn;
  final Future<List<GoogleContact>> Function(String orgId, bool shopGroupOnly)?
  _getGoogleContactsFn;
  final Future<void> Function(String orgId, String target)? _disconnectFn;
  final Future<void> Function(String orgId, bool enabled)?
  _setGoogleEmailEnabledFn;
  final Future<void> Function(
    String orgId,
    bool confirmationsEnabled,
    bool remindersEnabled,
    int reminderHours,
  )?
  _setAppointmentEmailSettingsFn;

  IntegrationService(
    this._ref, {
    IntegrationSettingsFetcher? fetchConfig,
    IntegrationSettingsChangeSubscriber? subscribeChanges,
    Future<String> Function(String orgId, String redirectUrl)?
    startGoogleOAuthFn,
    Future<Map<String, dynamic>> Function(String orgId)? syncAllAppointmentsFn,
    Future<Map<String, dynamic>> Function(String orgId)? syncAllContactsFn,
    Future<List<GoogleContact>> Function(String orgId, bool shopGroupOnly)?
    getGoogleContactsFn,
    Future<void> Function(String orgId, String target)? disconnectFn,
    Future<void> Function(String orgId, bool enabled)? setGoogleEmailEnabledFn,
    Future<void> Function(
      String orgId,
      bool confirmationsEnabled,
      bool remindersEnabled,
      int reminderHours,
    )?
    setAppointmentEmailSettingsFn,
  }) : _fetchConfig = fetchConfig,
       _subscribeChanges = subscribeChanges,
       _startGoogleOAuthFn = startGoogleOAuthFn,
       _syncAllAppointmentsFn = syncAllAppointmentsFn,
       _syncAllContactsFn = syncAllContactsFn,
       _getGoogleContactsFn = getGoogleContactsFn,
       _disconnectFn = disconnectFn,
       _setGoogleEmailEnabledFn = setGoogleEmailEnabledFn,
       _setAppointmentEmailSettingsFn = setAppointmentEmailSettingsFn;

  String get _orgId => _ref.read(orgIdProvider);

  /// Formats Edge Function errors cleanly without leaking raw SDK wrappers
  /// or sensitive URLs/query strings.
  static String formatFunctionError(Object error) {
    if (error is sb.FunctionException) {
      final details = error.details;
      if (details is Map) {
        final msg = details['error'];
        if (msg is String && msg.trim().isNotEmpty) {
          return redactSensitiveUrls(msg.trim());
        }
      }
      final reason = error.reasonPhrase;
      if (reason != null && reason.trim().isNotEmpty) {
        return redactSensitiveUrls('${reason.trim()} (HTTP ${error.status})');
      }
      return 'Request failed (HTTP ${error.status}).';
    }
    final cleaned = error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
    return redactSensitiveUrls(cleaned);
  }

  /// Validates that an OAuth authorization URL returned by the backend points
  /// strictly to Google's HTTPS OAuth endpoint.
  static bool isValidGoogleAuthUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    return uri.scheme == 'https' && uri.host == 'accounts.google.com';
  }

  /// Maps only allowlisted non-secret columns into [IntegrationConfig],
  /// ignoring any unexpected keys (such as legacy `smtp_password`).
  static IntegrationConfig mapRowToConfig(Map<String, dynamic> row) {
    final rawScopes = row['google_scopes'];
    return IntegrationConfig.fromJson({
      'type': row['type'],
      'google': {
        'connected': row['google_connected'],
        'email': row['google_email'],
        'scopes': rawScopes is List
            ? List<String>.from(rawScopes)
            : const <String>[],
        'emailEnabled': row['google_email_enabled'] as bool? ?? true,
        'calendarName': row['google_calendar_name'],
        'contactGroupName': row['google_contact_group_name'],
      },
      'smtp': {
        'connected': row['smtp_connected'],
        'host': row['smtp_host'],
        'port': row['smtp_port'],
        'user': row['smtp_user'],
      },
      'appointmentConfirmationsEnabled':
          row['appointment_confirmations_enabled'] as bool? ?? true,
      'appointmentRemindersEnabled':
          row['appointment_reminders_enabled'] as bool? ?? true,
      'appointmentReminderHours':
          (row['appointment_reminder_hours'] as num?)?.toInt() ?? 24,
    });
  }

  Future<Map<String, dynamic>?> _defaultFetch(
    String orgId,
    String columns,
  ) async {
    final client = sb.Supabase.instance.client;
    return client
        .from('integration_settings')
        .select(columns)
        .eq('org_id', orgId)
        .maybeSingle();
  }

  IntegrationSettingsUnsubscribe _defaultSubscribe(
    String orgId,
    void Function() onChange,
  ) {
    final client = sb.Supabase.instance.client;
    final channel = client
        .channel('integration_settings:$orgId')
        .onPostgresChanges(
          event: sb.PostgresChangeEvent.all,
          schema: 'public',
          table: 'integration_settings',
          filter: sb.PostgresChangeFilter(
            type: sb.PostgresChangeFilterType.eq,
            column: 'org_id',
            value: orgId,
          ),
          callback: (_) => onChange(),
        )
        .subscribe();
    return () => client.removeChannel(channel);
  }

  Stream<IntegrationConfig> watchConfig({String? orgId}) {
    final resolvedOrgId = (orgId ?? _orgId).trim();
    if (resolvedOrgId.isEmpty) {
      return Stream.error(
        StateError('Cannot load integration settings without an active orgId.'),
      );
    }
    if (resolvedOrgId == 'tester') {
      // Treat placeholder 'tester' org as unresolved during cold boot:
      // stay loading without issuing REST queries or Realtime subscriptions.
      return pendingOrgStream<IntegrationConfig>();
    }

    final fetcher = _fetchConfig ?? _defaultFetch;
    final subscriber = _subscribeChanges ?? _defaultSubscribe;

    late final StreamController<IntegrationConfig> controller;
    IntegrationSettingsUnsubscribe? unsubscribe;
    var closed = false;
    var fetchEpoch = 0;

    Future<void> refresh() async {
      final epoch = ++fetchEpoch;
      try {
        final row = await fetcher(
          resolvedOrgId,
          kIntegrationSettingsPublicSelect,
        );
        if (closed || epoch != fetchEpoch) return;
        if (row == null) {
          controller.add(IntegrationConfig.empty());
          return;
        }
        controller.add(mapRowToConfig(row));
      } catch (e, st) {
        if (closed || epoch != fetchEpoch) return;
        controller.addError(e, st);
      }
    }

    controller = StreamController<IntegrationConfig>(
      onListen: () {
        unsubscribe = subscriber(resolvedOrgId, () {
          if (!closed) unawaited(refresh());
        });
        unawaited(refresh());
      },
      onCancel: () async {
        closed = true;
        final cleanup = unsubscribe;
        unsubscribe = null;
        if (cleanup != null) {
          await cleanup();
        }
      },
    );

    return controller.stream;
  }

  Future<void> saveSmtpConfig({
    required String host,
    required int port,
    required String user,
    required String password,
  }) async {
    try {
      final client = sb.Supabase.instance.client;
      await client.functions.invoke('save-smtp-config', body: {
        'orgId': _orgId,
        'host': host,
        'port': port,
        'user': user,
        'password': password,
      });
    } catch (e) {
      throw Exception(formatFunctionError(e));
    }
  }

  Future<void> testSmtpConnection({
    required String host,
    required int port,
    required String user,
    required String password,
  }) async {
    try {
      final client = sb.Supabase.instance.client;
      await client.functions.invoke('test-smtp-connection', body: {
        'orgId': _orgId,
        'host': host,
        'port': port,
        'user': user,
        'password': password,
      });
    } catch (e) {
      throw Exception(formatFunctionError(e));
    }
  }

  Future<String> startGoogleOAuth({required String redirectUrl}) async {
    final custom = _startGoogleOAuthFn;
    if (custom != null) {
      final url = await custom(_orgId, redirectUrl);
      if (!isValidGoogleAuthUrl(url)) {
        throw Exception('Received an invalid Google authorization URL.');
      }
      return url;
    }

    try {
      final client = sb.Supabase.instance.client;
      final res = await client.functions.invoke('auth-google', body: {
        'orgId': _orgId,
        'redirectUrl': redirectUrl,
      });
      final data = res.data;
      if (res.status == 503) {
        throw const GoogleOAuthNotConfiguredException();
      }
      if (res.status >= 400 || data is! Map) {
        final msg = data is Map ? data['error'] : null;
        throw Exception(
          msg is String && msg.isNotEmpty
              ? msg
              : 'Could not start Google Workspace OAuth.',
        );
      }
      final authUrl = data['authUrl'];
      if (authUrl is! String || !isValidGoogleAuthUrl(authUrl)) {
        throw Exception('Received an invalid Google authorization URL.');
      }
      return authUrl;
    } on GoogleOAuthNotConfiguredException {
      rethrow;
    } on sb.FunctionException catch (e) {
      if (e.status == 503) {
        throw const GoogleOAuthNotConfiguredException();
      }
      throw Exception(formatFunctionError(e));
    } catch (e) {
      throw Exception(formatFunctionError(e));
    }
  }

  Future<void> setGoogleEmailEnabled(bool enabled) async {
    final custom = _setGoogleEmailEnabledFn;
    if (custom != null) {
      await custom(_orgId, enabled);
      return;
    }
    try {
      final client = sb.Supabase.instance.client;
      final res = await client.rpc(
        'set_google_email_enabled',
        params: {'p_org_id': _orgId, 'p_enabled': enabled},
      );
      if (res is Map && res['status'] != 'ok') {
        throw Exception('Could not update email setting (${res['status']}).');
      }
    } catch (e) {
      throw Exception(formatFunctionError(e));
    }
  }

  Future<void> setAppointmentEmailSettings({
    required bool confirmationsEnabled,
    required bool remindersEnabled,
    required int reminderHours,
  }) async {
    final custom = _setAppointmentEmailSettingsFn;
    if (custom != null) {
      await custom(_orgId, confirmationsEnabled, remindersEnabled, reminderHours);
      return;
    }
    try {
      final client = sb.Supabase.instance.client;
      final res = await client.rpc(
        'update_appointment_email_settings',
        params: {
          'p_org_id': _orgId,
          'p_confirmations_enabled': confirmationsEnabled,
          'p_reminders_enabled': remindersEnabled,
          'p_reminder_hours': reminderHours,
        },
      );
      if (res is Map && res['status'] != 'ok') {
        throw Exception(
          'Could not update appointment email settings (${res['status']}).',
        );
      }
    } catch (e) {
      throw Exception(formatFunctionError(e));
    }
  }

  Future<void> disconnectIntegration({String target = 'all'}) async {
    final custom = _disconnectFn;
    if (custom != null) {
      await custom(_orgId, target);
      return;
    }
    try {
      final client = sb.Supabase.instance.client;
      await client.functions.invoke('disconnect-integration', body: {
        'orgId': _orgId,
        'target': target,
      });
    } catch (e) {
      throw Exception(formatFunctionError(e));
    }
  }

  Future<List<GoogleContact>> getGoogleContacts({
    bool shopGroupOnly = false,
  }) async {
    final custom = _getGoogleContactsFn;
    if (custom != null) {
      return custom(_orgId, shopGroupOnly);
    }
    try {
      final client = sb.Supabase.instance.client;
      final response = await client.functions.invoke('get-google-contacts', body: {
        'orgId': _orgId,
        'shopGroupOnly': shopGroupOnly,
      });
      final dynamic responseData = response.data;
      final List data = responseData != null && responseData is Map ? (responseData['contacts'] ?? []) : [];
      return data
          .map((item) => GoogleContact.fromJson(Map<String, dynamic>.from(item)))
          .toList();
    } catch (e) {
      throw Exception(formatFunctionError(e));
    }
  }

  Future<Map<String, dynamic>> syncAllAppointments() async {
    final custom = _syncAllAppointmentsFn;
    if (custom != null) {
      return custom(_orgId);
    }
    try {
      final client = sb.Supabase.instance.client;
      final response = await client.functions.invoke('sync-all-appointments', body: {
        'orgId': _orgId,
      });
      final dynamic responseData = response.data;
      if (responseData is Map) {
        return Map<String, dynamic>.from(responseData);
      }
      return {};
    } catch (e) {
      throw Exception(formatFunctionError(e));
    }
  }

  Future<Map<String, dynamic>> syncAllContacts() async {
    final custom = _syncAllContactsFn;
    if (custom != null) {
      return custom(_orgId);
    }
    try {
      final client = sb.Supabase.instance.client;
      final response = await client.functions.invoke('sync-all-contacts', body: {
        'orgId': _orgId,
      });
      final dynamic responseData = response.data;
      if (responseData is Map) {
        return Map<String, dynamic>.from(responseData);
      }
      return {};
    } catch (e) {
      throw Exception(formatFunctionError(e));
    }
  }
}
