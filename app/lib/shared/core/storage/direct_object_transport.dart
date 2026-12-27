import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'redacted_storage_errors.dart';

/// Ephemeral in-memory HTTP transport for private documents and ID scans.
///
/// Guarantees:
///   * Zero persistence (no SharedPreferences, no IndexedDB, no disk cache).
///   * Zero raw URL or upstream exception leakage in thrown errors (V-08).
///   * Does NOT manually set forbidden browser header `Content-Length`; the
///     browser XHR/Fetch stack and Dart IO `http.Client` send the exact byte
///     length automatically from `body`.
class DirectObjectTransport {
  DirectObjectTransport({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  Future<void> putBytes(
    Uri signedUrl,
    Map<String, String> headers,
    Uint8List bytes, {
    int? expectedContentLength,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    if (expectedContentLength != null &&
        bytes.length != expectedContentLength) {
      throw PrivateStorageException(
        code: 'content_length_mismatch',
        message: 'Selected file size does not match upload reservation.',
      );
    }

    // Strip any Content-Length header so web XHR/Fetch does not fail on a
    // forbidden header name while still sending the exact body length.
    final safeHeaders = <String, String>{};
    headers.forEach((key, value) {
      if (key.toLowerCase() != 'content-length') {
        safeHeaders[key] = value;
      }
    });

    try {
      final response = await _client
          .put(signedUrl, headers: safeHeaders, body: bytes)
          .timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final code = switch (response.statusCode) {
          401 || 403 => 'upload_expired',
          409 => 'upload_replayed',
          _ => 'upload_failed',
        };
        final message = switch (response.statusCode) {
          401 || 403 =>
            'Upload authorization expired. Please retry the upload.',
          409 =>
            'This upload authorization was already used. Please retry the upload.',
          _ =>
            'Storage rejected the upload (HTTP ${response.statusCode}). Please try again.',
        };
        throw PrivateStorageException(
          code: code,
          message: message,
          statusCode: response.statusCode,
        );
      }
    } on PrivateStorageException {
      rethrow;
    } on TimeoutException {
      throw PrivateStorageException(
        code: 'network_timeout',
        message: 'Upload timed out. Check your connection and try again.',
      );
    } catch (_) {
      // Never embed Dart's ClientException text — it includes the signed URL!
      throw PrivateStorageException(
        code: 'network_error',
        message:
            'Network error during upload. Check your connection and try again.',
      );
    }
  }

  Future<Uint8List> getBytes(
    Uri signedUrl, {
    required int maxBytes,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    try {
      final response = await _client.get(signedUrl).timeout(timeout);
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw PrivateStorageException(
          code: 'url_expired',
          message: 'This link has expired. Refresh to request a new view link.',
          statusCode: response.statusCode,
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw PrivateStorageException(
          code: 'download_failed',
          message:
              'Could not load the file (HTTP ${response.statusCode}). Try again.',
          statusCode: response.statusCode,
        );
      }
      if (response.bodyBytes.isEmpty) {
        throw PrivateStorageException(
          code: 'empty_response',
          message: 'The downloaded file was empty.',
        );
      }
      if (response.bodyBytes.length > maxBytes) {
        throw PrivateStorageException(
          code: 'file_too_large',
          message: 'The downloaded file exceeded the allowed size limit.',
        );
      }
      return Uint8List.fromList(response.bodyBytes);
    } on PrivateStorageException {
      rethrow;
    } on TimeoutException {
      throw PrivateStorageException(
        code: 'network_timeout',
        message: 'Download timed out. Try again.',
      );
    } catch (_) {
      // Never expose the signed URL inside error text.
      throw PrivateStorageException(
        code: 'network_error',
        message: 'Network error while downloading the file.',
      );
    }
  }
}
