import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

typedef DatabaseFailureCallback = void Function({
  required String method,
  required String path,
  required int statusCode,
  required String responseBody,
});

/// HTTP client wrapper that reports failed PostgREST requests.
///
/// Database errors such as RLS violations are often caught and shown in the
/// UI. Reporting them here sends them to the crash report page even when the
/// app handles the exception.
class DatabaseErrorReportingClient extends http.BaseClient {
  DatabaseErrorReportingClient(this._inner, this._onDatabaseFailure);

  final http.Client _inner;
  final DatabaseFailureCallback _onDatabaseFailure;

  static bool _isDatabasePath(Uri url) {
    final path = url.path;
    return path == '/rest/v1' || path.startsWith('/rest/v1/');
  }

  void _notify({
    required String method,
    required String path,
    required int statusCode,
    required String responseBody,
  }) {
    try {
      _onDatabaseFailure(
        method: method,
        path: path,
        statusCode: statusCode,
        responseBody: responseBody,
      );
    } catch (_) {
      // Reporting must never change the database response.
    }
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!_isDatabasePath(request.url)) {
      return _inner.send(request);
    }

    final response = await _inner.send(request);
    if (response.statusCode < 400) {
      return response;
    }

    final bytes = await response.stream.toBytes();
    _notify(
      method: request.method,
      path: request.url.path,
      statusCode: response.statusCode,
      responseBody: utf8.decode(bytes, allowMalformed: true),
    );

    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      response.statusCode,
      contentLength: bytes.length,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  @override
  void close() {
    _inner.close();
  }
}
