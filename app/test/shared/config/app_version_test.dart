import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _repoPath(String relative) {
  return File('app/pubspec.yaml').existsSync() ? relative : '../$relative';
}

void main() {
  test('read_app_version.sh matches app/pubspec.yaml', () async {
    final pubspec = File(_repoPath('app/pubspec.yaml'));
    final versionLine = pubspec
        .readAsLinesSync()
        .firstWhere((line) => line.startsWith('version:'));
    final expected = versionLine
        .replaceFirst('version:', '')
        .trim()
        .split('+')
        .first;

    final result = await Process.run(
      'bash',
      [_repoPath('scripts/read_app_version.sh')],
    );

    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect((result.stdout as String).trim(), expected);
  });

  test('deploy build scripts inject resolved APP_VERSION', () {
    final vercelScript = File(_repoPath('build-vercel.sh')).readAsStringSync();
    expect(
      vercelScript,
      contains('resolve_build_version.sh'),
      reason: 'build-vercel.sh must resolve the release version',
    );
    expect(
      vercelScript,
      contains('--dart-define=APP_VERSION'),
      reason: 'build-vercel.sh must pass APP_VERSION to flutter build web',
    );
    expect(
      vercelScript,
      contains('build/web/version.json'),
      reason: 'build-vercel.sh must align version.json with APP_VERSION',
    );

    for (final script in [
      'scripts/build_web_release.sh',
      'scripts/test_password_reset_e2e.sh',
    ]) {
      final text = File(_repoPath(script)).readAsStringSync();
      expect(
        text,
        contains('read_app_version.sh'),
        reason: '$script must read the version from app/pubspec.yaml',
      );
      expect(
        text,
        contains('--dart-define=APP_VERSION'),
        reason: '$script must pass APP_VERSION to flutter build web',
      );
    }
  });
}
