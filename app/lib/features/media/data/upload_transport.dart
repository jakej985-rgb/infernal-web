import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../domain/media_models.dart';
import '../../../shared/core/storage/redacted_storage_errors.dart';

/// Performs the direct, signed HTTP PUT to the storage provider.
abstract class UploadTransport {
  Future<void> put(
    Uri url,
    Map<String, String> headers,
    Uint8List bytes, {
    Duration timeout = const Duration(seconds: 120),
  });
}

class HttpUploadTransport implements UploadTransport {
  HttpUploadTransport({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  @override
  Future<void> put(
    Uri url,
    Map<String, String> headers,
    Uint8List bytes, {
    Duration timeout = const Duration(seconds: 120),
  }) async {
    // Strip any Content-Length header so web XHR/Fetch never rejects a
    // forbidden header name while sending the exact byte length from body.
    final safeHeaders = <String, String>{};
    headers.forEach((key, value) {
      if (key.toLowerCase() != 'content-length') {
        safeHeaders[key] = value;
      }
    });
    try {
      final response = await _client
          .put(url, headers: safeHeaders, body: bytes)
          .timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final code = switch (response.statusCode) {
          401 || 403 => 'upload_expired',
          409 => 'upload_replayed',
          _ => 'upload_failed',
        };
        final message = switch (response.statusCode) {
          401 || 403 =>
            'Upload authorization expired. Retry to request a fresh upload link.',
          409 =>
            'This upload authorization was already used. Retry to request a fresh upload link.',
          _ =>
            'Storage rejected the upload (HTTP ${response.statusCode}). Try again.',
        };
        throw StorageException(
          code: code,
          message: message,
          statusCode: response.statusCode,
        );
      }
    } on StorageException {
      rethrow;
    } on TimeoutException {
      throw const StorageException(
        code: 'network_error',
        message:
            'The connection timed out. The upload will retry when you are back online.',
      );
    } catch (error) {
      if (isNetworkFailure(error)) {
        throw const StorageException(
          code: 'network_error',
          message:
              'You appear to be offline. The upload will retry when the connection returns.',
        );
      }
      throw StorageException(
        code: 'upload_failed',
        message: 'Could not send the upload: ${redactSensitiveUrls(error.toString())}',
      );
    }
  }
}

/// Returns true for exceptions that mean the device could not reach the
/// network, so the queue knows a retry is safe later.
bool isNetworkFailure(Object error) {
  if (error is TimeoutException) return true;
  final text = error.toString().toLowerCase();
  return text.contains('clientexception') ||
      text.contains('socketexception') ||
      text.contains('failed host lookup') ||
      text.contains('xmlhttprequest error') ||
      text.contains('networkerror') ||
      text.contains('network image load failed') ||
      text.contains('connection refused') ||
      text.contains('connection reset') ||
      text.contains('connection closed') ||
      text.contains('connection terminated') ||
      text.contains('err_internet_disconnected') ||
      text.contains('offline');
}

final uploadTransportProvider = Provider<UploadTransport>(
  (ref) => HttpUploadTransport(),
);
