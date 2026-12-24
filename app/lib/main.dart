/// Infernal Ink & Steel Suite - Main entry point
///
/// A tattoo shop management application ported from C#/ASP.NET Core to Flutter.
library;

import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'app/app.dart';
import 'shared/config/app_version.dart';
import 'shared/config/supabase_config.dart';
import 'shared/core/services/crash_reporter.dart';
import 'shared/core/services/database_error_reporting_client.dart';
import 'shared/util/shared_prefs_provider.dart';
import 'shared/util/app_version_helper.dart';
import 'shared/util/url_helper.dart';

// Cache-reset marker for web builds. Keep this unchanged across deploys to
// avoid signing everyone out. Bump it only when cached web state must be
// cleared. This is separate from the app version shown in crash reports.
const String webCacheVersion = '1.0.3';

void main() async {
  final crashReporter = CrashReporter(
    appVersion: AppVersion.value,
    routeProvider: _currentRoute,
  );
  _installCrashReporting(crashReporter);

  await runZonedGuarded<Future<void>>(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      handleHashRedirect();
      usePathUrlStrategy();

      final supabaseConfigError = SupabaseConfig.configurationError;
      if (supabaseConfigError == null) {
        try {
          await Supabase.initialize(
            url: SupabaseConfig.url,
            publishableKey: SupabaseConfig.key,
            httpClient: DatabaseErrorReportingClient(
              http.Client(),
              ({
                required String method,
                required String path,
                required int statusCode,
                required String responseBody,
              }) {
                unawaited(
                  crashReporter.reportDatabaseFailure(
                    method: method,
                    path: path,
                    statusCode: statusCode,
                    responseBody: responseBody,
                  ),
                );
              },
            ),
          );
        } catch (e) {
          debugPrint('Supabase initialization failed: $e');
        }
      } else {
        debugPrint('Supabase initialization skipped: $supabaseConfigError');
      }

      // Clear stale web cache state only when the cache marker changes.
      await checkWebCacheVersion(webCacheVersion);

      final prefs = await SharedPreferences.getInstance();

      runApp(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: const InfernalApp(),
        ),
      );
    },
    (error, stack) {
      unawaited(crashReporter.report(error, stack, context: 'zone'));
    },
  );
}

/// Sends Flutter framework, uncaught platform and zone errors to the reporter.
void _installCrashReporting(CrashReporter reporter) {
  final previousOnError = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    previousOnError?.call(details);
    unawaited(
      reporter.report(
        details.exception,
        details.stack,
        context: details.library ?? 'flutter',
      ),
    );
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    unawaited(reporter.report(error, stack, context: 'uncaught'));
    return true;
  };
}

String _currentRoute() {
  final uri = Uri.base;
  if (uri.fragment.isNotEmpty) {
    return '/${uri.fragment.replaceFirst(RegExp(r'^/+'), '')}';
  }
  return uri.path.isEmpty ? '/' : uri.path;
}
