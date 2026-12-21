import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/platform_admin_providers.dart';

CrashReport _report({
  required String id,
  required String errorMessage,
  required DateTime createdAt,
  String appVersion = '1.0.4',
  bool resolved = false,
}) {
  return CrashReport(
    id: id,
    createdAt: createdAt,
    appVersion: appVersion,
    platform: 'web',
    route: '/home',
    userEmail: null,
    errorMessage: errorMessage,
    stackTrace: '',
    resolved: resolved,
  );
}

void main() {
  group('groupCrashReports', () {
    test('groups by trimmed error and sums counts and versions', () {
      final reports = [
        _report(
          id: 'newest',
          errorMessage: 'Boom',
          createdAt: DateTime.utc(2026, 12, 21, 12),
          appVersion: '1.0.5',
        ),
        _report(
          id: 'other',
          errorMessage: 'Different failure',
          createdAt: DateTime.utc(2026, 12, 21, 11),
        ),
        _report(
          id: 'oldest',
          errorMessage: ' Boom ',
          createdAt: DateTime.utc(2026, 12, 20, 9),
          appVersion: '1.0.4',
          resolved: true,
        ),
      ];

      final groups = groupCrashReports(reports);

      expect(groups.length, 2);
      expect(groups.first.errorMessage, 'Boom');
      expect(groups.first.count, 2);
      expect(groups.first.unresolvedCount, 1);
      expect(groups.first.allResolved, false);
      expect(groups.first.affectedVersions, ['1.0.5', '1.0.4']);
      expect(groups.first.firstSeen, DateTime.utc(2026, 12, 20, 9));
      expect(groups.first.lastSeen, DateTime.utc(2026, 12, 21, 12));
      expect(groups.last.errorMessage, 'Different failure');
    });

    test('keeps duplicate versions once and marks resolved groups', () {
      final reports = [
        _report(
          id: 'a',
          errorMessage: 'Boom',
          createdAt: DateTime.utc(2026, 12, 21, 12),
          resolved: true,
        ),
        _report(
          id: 'b',
          errorMessage: 'Boom',
          createdAt: DateTime.utc(2026, 12, 21, 10),
          resolved: true,
        ),
      ];

      final group = groupCrashReports(reports).single;

      expect(group.count, 2);
      expect(group.unresolvedCount, 0);
      expect(group.allResolved, true);
      expect(group.affectedVersions, ['1.0.4']);
    });
  });
}
