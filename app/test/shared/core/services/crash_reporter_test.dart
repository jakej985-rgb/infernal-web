import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/shared/core/services/crash_reporter.dart';

void main() {
  group('formatDatabaseErrorMessage', () {
    test('includes the RLS message and SQLSTATE code', () {
      final message = formatDatabaseErrorMessage(
        method: 'post',
        path: '/rest/v1/requests',
        statusCode: 403,
        responseBody:
            '{"code":"42501","details":null,"hint":null,'
            '"message":"new row violates row-level security policy for table '
            '\\"requests\\""}',
      );

      expect(
        message,
        'Database error on POST /rest/v1/requests (HTTP 403): '
        'new row violates row-level security policy for table "requests"; '
        'code 42501',
      );
    });

    test('includes hint and leaves out details that may hold row values', () {
      final message = formatDatabaseErrorMessage(
        method: 'POST',
        path: '/rest/v1/users',
        statusCode: 409,
        responseBody:
            '{"code":"23505",'
            '"message":"duplicate key value violates unique constraint",'
            '"details":"Key (email)=(secret@example.com) already exists.",'
            '"hint":"Use another email."}',
      );

      expect(
        message,
        'Database error on POST /rest/v1/users (HTTP 409): '
        'duplicate key value violates unique constraint; code 23505; '
        'hint: Use another email.',
      );
      expect(message, isNot(contains('secret@example.com')));
      expect(message, isNot(contains('details:')));
    });

    test('falls back to the HTTP summary for non-JSON bodies', () {
      final message = formatDatabaseErrorMessage(
        method: 'GET',
        path: '/rest/v1/crash_reports',
        statusCode: 500,
        responseBody: '<html>Server error</html>',
      );

      expect(
        message,
        'Database error on GET /rest/v1/crash_reports (HTTP 500)',
      );
    });
  });

  group('CrashReporter.reportDatabaseFailure', () {
    test('sends the formatted database error as a crash report', () async {
      final sent = <Map<String, dynamic>>[];
      final reporter = CrashReporter(
        appVersion: '1.0.16',
        routeProvider: () => '/admin/requests',
        sender: (body) async {
          sent.add(body);
        },
      );

      await reporter.reportDatabaseFailure(
        method: 'POST',
        path: '/rest/v1/requests',
        statusCode: 403,
        responseBody:
            '{"code":"42501","message":"new row violates row-level security '
            'policy for table \\"requests\\""}',
      );

      expect(sent, hasLength(1));
      expect(
        sent.single['errorMessage'],
        'Database error on POST /rest/v1/requests (HTTP 403): '
        'new row violates row-level security policy for table "requests"; '
        'code 42501',
      );
      expect(sent.single['stackTrace'], '');
      expect(sent.single['appVersion'], '1.0.16');
      expect(sent.single['route'], '/admin/requests');
      expect(sent.single['platform'], isNotEmpty);
    });

    test('deduplicates the same database error', () async {
      final sent = <Map<String, dynamic>>[];
      final reporter = CrashReporter(
        appVersion: '1.0.16',
        sender: (body) async {
          sent.add(body);
        },
      );

      await reporter.reportDatabaseFailure(
        method: 'POST',
        path: '/rest/v1/requests',
        statusCode: 403,
        responseBody: '{"code":"42501","message":"denied"}',
      );
      await reporter.reportDatabaseFailure(
        method: 'POST',
        path: '/rest/v1/requests',
        statusCode: 403,
        responseBody: '{"code":"42501","message":"denied"}',
      );

      expect(sent, hasLength(1));
    });

    test('skips expected business-rule errors', () async {
      final sent = <Map<String, dynamic>>[];
      final reporter = CrashReporter(
        appVersion: '1.0.16',
        sender: (body) async {
          sent.add(body);
        },
      );

      await reporter.reportDatabaseFailure(
        method: 'POST',
        path: '/rest/v1/rpc/platform_update_shop_user_role',
        statusCode: 400,
        responseBody:
            '{"code":"23514","message":"Cannot remove the last active shop '
            'admin."}',
      );

      expect(sent, isEmpty);
    });
  });
}
