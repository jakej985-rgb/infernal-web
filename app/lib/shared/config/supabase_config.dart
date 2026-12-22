import 'dart:convert';

/// Build-time Supabase settings for the current build.
///
/// Pass values when you build or run the web app:
///
/// ```bash
/// flutter build web --release \
///   --dart-define=SUPABASE_URL=https://your-project.supabase.co \
///   --dart-define=SUPABASE_PUBLISHABLE_KEY=your-publishable-key
/// ```
///
/// `SUPABASE_ANON_KEY` is also accepted for older build commands.
/// Production, rc, and nightly builds each receive their own values.
abstract final class SupabaseConfig {
  static const String _url = String.fromEnvironment('SUPABASE_URL');

  static const String _publishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );

  static const String _anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  /// Build-time Supabase project URL.
  static String get url => _url.trim();

  /// Publishable key, or the older anon key name when set.
  static String get key {
    final publishable = _publishableKey.trim();
    if (publishable.isNotEmpty) return publishable;
    return _anonKey.trim();
  }

  /// Returns a short message when the build-time settings are missing or bad.
  static String? get configurationError => validate(url: url, key: key);

  /// Checks that a Supabase URL and client key are present and usable.
  static String? validate({required String url, required String key}) {
    final trimmedUrl = url.trim();
    if (trimmedUrl.isEmpty) {
      return 'SUPABASE_URL is missing.';
    }
    final uri = Uri.tryParse(trimmedUrl);
    final isLocal = uri?.host == 'localhost' || uri?.host == '127.0.0.1';
    final hasValidScheme =
        uri?.scheme == 'https' || (uri?.scheme == 'http' && isLocal);
    if (uri == null || uri.host.isEmpty || !hasValidScheme) {
      return 'SUPABASE_URL must be an https URL.';
    }
    final trimmedKey = key.trim();
    if (trimmedKey.isEmpty) {
      return 'Set SUPABASE_PUBLISHABLE_KEY or SUPABASE_ANON_KEY.';
    }
    if (_isSecretKey(trimmedKey)) {
      return 'Use the publishable or anon key, not a secret or service role key.';
    }
    return null;
  }

  static bool _isSecretKey(String key) {
    if (key.startsWith('sb_secret_')) return true;
    final parts = key.split('.');
    if (parts.length != 3) return false;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final decoded = utf8.decode(base64Url.decode(normalized));
      final payload = jsonDecode(decoded);
      if (payload is Map) {
        final role = payload['role'];
        return role == 'service_role' || role == 'supabase_admin';
      }
    } catch (_) {
      // Not a readable JWT. The presence check above still applies.
    }
    return false;
  }
}
