import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:infernal_ink_steel/shared/core/services/database_error_reporting_client.dart';

class _ReportedFailure {
  _ReportedFailure({
    required this.method,
    required this.path,
    required this.statusCode,
    required this.responseBody,
  });

  final String method;
  final String path;
  final int statusCode;
  final String responseBody;
}

DatabaseErrorReportingClient _client(
  MockClient inner,
  List<_ReportedFailure> failures,
) {
  return DatabaseErrorReportingClient(
    inner,
    ({
      required String method,
      required String path,
      required int statusCode,
      required String responseBody,
    }) {
      failures.add(
        _ReportedFailure(
          method: method,
          path: path,
          statusCode: statusCode,
          responseBody: responseBody,
        ),
      );
    },
  );
}

void main() {
  group('DatabaseErrorReportingClient', () {
    test('reports an RLS error and preserves the response body', () async {
      const body =
          '{"code":"42501","details":null,"hint":null,'
          '"message":"new row violates row-level security policy for table '
          '\\"requests\\""}';
      final failures = <_ReportedFailure>[];
      final client = _client(
        MockClient((request) async => http.Response(body, 403)),
        failures,
      );

      final response = await client.post(
        Uri.parse(
          'https://example.supabase.co/rest/v1/requests?select=id&id=eq.1',
        ),
      );

      expect(response.statusCode, 403);
      expect(response.body, body);
      expect(failures, hasLength(1));
      expect(failures.single.method, 'POST');
      expect(failures.single.path, '/rest/v1/requests');
      expect(failures.single.statusCode, 403);
      expect(failures.single.responseBody, body);
    });

    test('does not report successful database responses', () async {
      final failures = <_ReportedFailure>[];
      final client = _client(
        MockClient((request) async => http.Response('[]', 200)),
        failures,
      );

      final response = await client.get(
        Uri.parse('https://example.supabase.co/rest/v1/requests'),
      );

      expect(response.statusCode, 200);
      expect(response.body, '[]');
      expect(failures, isEmpty);
    });

    test('ignores failed function and auth requests', () async {
      final failures = <_ReportedFailure>[];
      final client = _client(
        MockClient((request) async => http.Response('{"error":"nope"}', 500)),
        failures,
      );

      final functionResponse = await client.post(
        Uri.parse('https://example.supabase.co/functions/v1/report-crash'),
      );
      final authResponse = await client.post(
        Uri.parse('https://example.supabase.co/auth/v1/token'),
      );

      expect(functionResponse.statusCode, 500);
      expect(authResponse.statusCode, 500);
      expect(failures, isEmpty);
    });

    test('rethrows network failures without reporting them', () async {
      final failures = <_ReportedFailure>[];
      final client = _client(
        MockClient((request) async => throw http.ClientException('offline')),
        failures,
      );

      await expectLater(
        client.get(Uri.parse('https://example.supabase.co/rest/v1/requests')),
        throwsA(isA<http.ClientException>()),
      );

      expect(failures, isEmpty);
    });

    test('keeps the response when reporting throws', () async {
      final inner = MockClient(
        (request) async => http.Response('{"code":"42501"}', 403),
      );
      final client = DatabaseErrorReportingClient(
        inner,
        ({
          required String method,
          required String path,
          required int statusCode,
          required String responseBody,
        }) {
          throw StateError('report failed');
        },
      );

      final response = await client.get(
        Uri.parse('https://example.supabase.co/rest/v1/requests'),
      );

      expect(response.statusCode, 403);
      expect(response.body, '{"code":"42501"}');
    });
  });
}
