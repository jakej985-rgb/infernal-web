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
  'smtp_connected',
  'smtp_host',
  'smtp_port',
  'smtp_user',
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

class GoogleIntegrationStatus {
  final bool connected;
  final String email;
  final List<String> scopes;

  GoogleIntegrationStatus({
    this.connected = false,
    this.email = '',
    this.scopes = const [],
  });

  factory GoogleIntegrationStatus.fromJson(Map<String, dynamic> json) {
    return GoogleIntegrationStatus(
      connected: json['connected'] as bool? ?? false,
      email: json['email'] as String? ?? '',
      scopes: List<String>.from(json['scopes'] ?? const []),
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

  IntegrationConfig({
    this.type,
    required this.google,
    required this.smtp,
  });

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

  IntegrationService(
    this._ref, {
    IntegrationSettingsFetcher? fetchConfig,
    IntegrationSettingsChangeSubscriber? subscribeChanges,
  }) : _fetchConfig = fetchConfig,
       _subscribeChanges = subscribeChanges;

  String get _orgId => _ref.read(orgIdProvider);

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
      },
      'smtp': {
        'connected': row['smtp_connected'],
        'host': row['smtp_host'],
        'port': row['smtp_port'],
        'user': row['smtp_user'],
      },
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
      late final StreamController<IntegrationConfig> pending;
      pending = StreamController<IntegrationConfig>(
        onCancel: () {
          if (!pending.isClosed) {
            return pending.close();
          }
          return null;
        },
      );
      return pending.stream;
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
      throw Exception(redactSensitiveUrls(e.toString()));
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
      throw Exception(redactSensitiveUrls(e.toString()));
    }
  }

  Future<void> disconnectIntegration() async {
    try {
      final client = sb.Supabase.instance.client;
      await client.functions.invoke('disconnect-integration', body: {
        'orgId': _orgId,
      });
    } catch (e) {
      throw Exception(redactSensitiveUrls(e.toString()));
    }
  }

  Future<List<GoogleContact>> getGoogleContacts() async {
    try {
      final client = sb.Supabase.instance.client;
      final response = await client.functions.invoke('get-google-contacts', body: {
        'orgId': _orgId,
      });
      final dynamic responseData = response.data;
      final List data = responseData != null && responseData is Map ? (responseData['contacts'] ?? []) : [];
      return data
          .map((item) => GoogleContact.fromJson(Map<String, dynamic>.from(item)))
          .toList();
    } catch (e) {
      throw Exception(redactSensitiveUrls(e.toString()));
    }
  }

  Future<Map<String, dynamic>> syncAllAppointments() async {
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
      throw Exception(redactSensitiveUrls(e.toString()));
    }
  }
}
