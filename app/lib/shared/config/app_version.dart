/// App release version injected at build time.
///
/// Build scripts pass `--dart-define=APP_VERSION=<version>` (Vercel resolves
/// `max(app/pubspec.yaml, latest stable tag)` and auto-increments patch on
/// untagged `main` builds to match `release.yml`). Local builds without that
/// flag return an empty value, so crash reports show an unknown version instead
/// of a stale hardcoded value.
abstract final class AppVersion {
  static const String _injected = String.fromEnvironment('APP_VERSION');

  /// The release version, for example `1.0.17`.
  static String get value => _injected.trim();
}
