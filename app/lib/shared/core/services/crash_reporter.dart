import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// Best-effort crash reporting to the `report-crash` Edge Function.
///
/// Reports are anonymous when no user is signed in. Failures inside this
/// service are swallowed so a failed report can never trigger another report.
class CrashReporter {
  CrashReporter({required this.appVersion, this.routeProvider});

  final String appVersion;
  final String? Function()? routeProvider;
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
      if (message.isEmpty) return;
      final stackText = stack?.toString() ?? '';
      final key = '$message|${stackText.hashCode}';
      if (_reportedKeys.contains(key) ||
          _reportedKeys.length >= _maxReportsPerSession) {
        return;
      }
      _reportedKeys.add(key);

      await sb.Supabase.instance.client.functions
          .invoke(
            'report-crash',
            body: {
              'errorMessage': _truncate(message, _maxMessageLength),
              'stackTrace': _truncate(stackText, _maxStackLength),
              'appVersion': appVersion,
              'platform': _platformName(),
              'route': _currentRoute(),
            },
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      // Never report errors from the reporter itself.
    }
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
      return route == null ? '' : _truncate(route, 200);
    } catch (_) {
      return '';
    }
  }

  static String _format(Object error, String? context) {
    final text = error.toString().trim();
    if (text.isEmpty) return '';
    if (context == null || context.trim().isEmpty) return text;
    return '${context.trim()}: $text';
  }

  static String _truncate(String value, int maxLength) {
    if (value.length <= maxLength) return value;
    return value.substring(0, maxLength);
  }

  static String _platformName() {
    if (kIsWeb) return 'web';
    return defaultTargetPlatform.name;
  }
}
