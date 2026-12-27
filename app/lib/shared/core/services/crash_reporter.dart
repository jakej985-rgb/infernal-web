import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../storage/redacted_storage_errors.dart';

typedef CrashReportSender = Future<void> Function(Map<String, dynamic> body);

const int _maxDatabaseFieldLength = 600;
const int _maxDatabaseBodyLength = 16000;

/// SQLSTATEs for expected business-rule errors shown as normal UI messages.
/// They are not crashes or security errors, so they do not use crash quota.
const Set<String> _ignoredDatabaseCodes = {
  'P0001', // raise_exception
  'P0002', // no_data_found
  '22023', // invalid_parameter_value
  '23514', // check_violation
  'PGRST116', // single() found no rows
};

({String message, String code, String hint})? _parseDatabaseError(
  String? responseBody,
) {
  final raw = responseBody?.trim() ?? '';
  if (raw.isEmpty || raw.length > _maxDatabaseBodyLength) return null;
  Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;
  return (
    message: _databaseField(decoded['message']),
    code: _databaseField(decoded['code']),
    hint: _databaseField(decoded['hint']),
  );
}

/// Formats a failed PostgREST response into a crash report message.
///
/// RLS violations, for example, report code 42501. PostgREST `details` is
/// left out on purpose because constraint errors can contain row values.
String formatDatabaseErrorMessage({
  required String method,
  required String path,
  required int statusCode,
  String? responseBody,
}) {
  final trimmedMethod = method.trim();
  final requestMethod = trimmedMethod.isEmpty
      ? 'REQUEST'
      : trimmedMethod.toUpperCase();
  final trimmedPath = redactSensitiveUrls(path.trim());
  final requestPath = _truncateText(
    trimmedPath.isEmpty ? '/' : trimmedPath,
    200,
  );
  final request = '$requestMethod $requestPath';
  final base = 'Database error on $request (HTTP $statusCode)';
  final parsed = _parseDatabaseError(responseBody);
  if (parsed == null) return base;

  final parts = <String>[
    if (parsed.message.isNotEmpty) parsed.message,
    if (parsed.code.isNotEmpty) 'code ${parsed.code}',
    if (parsed.hint.isNotEmpty) 'hint: ${parsed.hint}',
  ];
  if (parts.isEmpty) return base;
  return redactSensitiveUrls('$base: ${parts.join('; ')}');
}

String _databaseField(Object? value) {
  if (value == null) return '';
  final text = value.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  return _truncateText(text, _maxDatabaseFieldLength);
}

String _truncateText(String value, int maxLength) {
  if (value.length <= maxLength) return value;
  return value.substring(0, maxLength);
}

/// Best-effort crash reporting to the `report-crash` Edge Function.
///
/// Reports are anonymous when no user is signed in. Failures inside this
/// service are swallowed so a failed report can never trigger another report.
class CrashReporter {
  CrashReporter({
    required this.appVersion,
    this.routeProvider,
    CrashReportSender? sender,
  }) : _sender = sender;

  final String appVersion;
  final String? Function()? routeProvider;
  final CrashReportSender? _sender;
  final Set<String> _reportedKeys = <String>{};

  static const int _maxReportsPerSession = 20;
  static const int _maxMessageLength = 4000;
  static const int _maxStackLength = 20000;

  Future<void> report(
    Object error,
    StackTrace? stack, {
    String? context,
  }) async {
    try {
      if (_isTransientRealtimeError(error)) {
        debugPrint('Transient realtime error (not reported): $error');
        return;
      }
      final message = _format(error, context);
      await _reportMessage(message, stack?.toString() ?? '');
    } catch (_) {
      // Never report errors from the reporter itself.
    }
  }

  /// Reports a failed database request, even when the app catches the error.
  Future<void> reportDatabaseFailure({
    required String method,
    required String path,
    required int statusCode,
    String? responseBody,
  }) async {
    try {
      if (statusCode < 500) {
        final code = _parseDatabaseError(responseBody)?.code ?? '';
        if (_ignoredDatabaseCodes.contains(code)) return;
      }
      final message = formatDatabaseErrorMessage(
        method: method,
        path: path,
        statusCode: statusCode,
        responseBody: responseBody,
      );
      await _reportMessage(message, '');
    } catch (_) {
      // Never report errors from the reporter itself.
    }
  }

  Future<void> _reportMessage(String message, String stackText) async {
    if (message.isEmpty) return;
    final key = '$message|${stackText.hashCode}';
    if (_reportedKeys.contains(key) ||
        _reportedKeys.length >= _maxReportsPerSession) {
      return;
    }
    _reportedKeys.add(key);

    final body = {
      'errorMessage': _truncateText(message, _maxMessageLength),
      'stackTrace': _truncateText(stackText, _maxStackLength),
      'appVersion': appVersion,
      'platform': _platformName(),
      'route': _currentRoute(),
    };
    final sender = _sender;
    if (sender != null) {
      await sender(body).timeout(const Duration(seconds: 10));
      return;
    }
    await sb.Supabase.instance.client.functions
        .invoke('report-crash', body: body)
        .timeout(const Duration(seconds: 10));
  }

  /// Realtime channel/WebSocket drops are recoverable; don't report them.
  static bool _isTransientRealtimeError(Object error) {
    final type = error.runtimeType.toString();
    if (type == 'RealtimeSubscribeException' ||
        type == 'WebSocketChannelException') {
      return true;
    }
    final text = error.toString();
    return text.contains('RealtimeSubscribeStatus.channelError') ||
        text.contains('WebSocketChannelException');
  }

  String _currentRoute() {
    try {
      final route = routeProvider?.call();
      return route == null
          ? ''
          : _truncateText(redactSensitiveUrls(route), 200);
    } catch (_) {
      return '';
    }
  }

  static String _format(Object error, String? context) {
    final text = redactSensitiveUrls(error.toString().trim());
    if (text.isEmpty) return '';
    if (context == null || context.trim().isEmpty) return text;
    return '${redactSensitiveUrls(context.trim())}: $text';
  }

  static String _platformName() {
    if (kIsWeb) return 'web';
    return defaultTargetPlatform.name;
  }
}
