import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../domain/media_models.dart';
import 'upload_transport.dart';

/// Transport boundary for the `media-storage` Edge Function. Tests replace
/// this with an in-memory fake; the real app uses Supabase Functions.
abstract class MediaEdgeApi {
  Future<Map<String, dynamic>> invoke(String action, Map<String, dynamic> body);
}

class SupabaseMediaEdgeApi implements MediaEdgeApi {
  const SupabaseMediaEdgeApi();

  @override
  Future<Map<String, dynamic>> invoke(
    String action,
    Map<String, dynamic> body,
  ) async {
    try {
      final response = await sb.Supabase.instance.client.functions.invoke(
        'media-storage',
        body: {'action': action, ...body},
      );
      final data = response.data;
      if (data is Map) return Map<String, dynamic>.from(data);
      if (data is String && data.isNotEmpty) {
        final decoded = jsonDecode(data);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      }
      throw const StorageException(
        code: 'invalid_response',
        message: 'The storage service returned an unexpected response.',
      );
    } on StorageException {
      rethrow;
    } catch (error) {
      final details = _readMember(error, 'details');
      Map<String, dynamic>? detailMap;
      if (details is Map) {
        detailMap = Map<String, dynamic>.from(details);
      } else if (details is String && details.trim().startsWith('{')) {
        try {
          final decoded = jsonDecode(details);
          if (decoded is Map) detailMap = Map<String, dynamic>.from(decoded);
        } catch (_) {
          // Ignore malformed error bodies and fall back to the status code.
        }
      }
      final status = _readInt(error, 'status');
      if (detailMap != null) {
        throw _exceptionFromDetails(detailMap, status);
      }
      if (isNetworkFailure(error)) {
        throw const StorageException(
          code: 'network_error',
          message:
              'You appear to be offline. Check your connection and try again.',
        );
      }
      if (status == 401) {
        throw const StorageException(
          code: 'unauthorized',
          message: 'Your session expired. Sign in again to manage media.',
          statusCode: 401,
        );
      }
      throw StorageException(
        code: (status ?? 0) >= 500 ? 'server_error' : 'request_failed',
        message: status != null && status > 0
            ? 'The storage service could not complete the request (HTTP $status).'
            : 'Could not reach the storage service. Check your connection and try again.',
        statusCode: status,
      );
    }
  }
}

StorageException _exceptionFromDetails(
  Map<String, dynamic> details,
  int? status,
) {
  final code = details['code'] is String
      ? details['code'] as String
      : _fallbackCode(status);
  final message = details['error'] is String
      ? details['error'] as String
      : _fallbackMessage(code);
  return StorageException(
    code: code,
    message: message,
    statusCode: status,
    quotaBytes: _toIntOrNull(details['quotaBytes']),
    usedBytes: _toIntOrNull(details['usedBytes']),
    reservedBytes: _toIntOrNull(details['reservedBytes']),
    requestedBytes: _toIntOrNull(details['requestedBytes']),
    replaceReleaseBytes: _toIntOrNull(details['replaceReleaseBytes']),
    warningLevel: details['warningLevel'] is String
        ? StorageWarningLevel.fromWire(details['warningLevel'])
        : null,
  );
}

String _fallbackCode(int? status) {
  final code = status ?? 0;
  if (code >= 500) {
    return code == 501
        ? 'provider_unsupported'
        : code == 503
        ? 'storage_unavailable'
        : 'server_error';
  }
  return switch (code) {
    400 => 'bad_request',
    401 => 'unauthorized',
    403 => 'not_allowed',
    404 => 'not_found',
    409 => 'conflict',
    413 => 'file_too_large',
    415 => 'unsupported_media_type',
    _ => 'request_failed',
  };
}

String _fallbackMessage(String code) => switch (code) {
  'quota_exceeded' => 'There is not enough storage space left for this upload.',
  'uploads_disabled' =>
    'Uploads are disabled for this shop. Ask a platform admin for help.',
  'provider_unsupported' =>
    'This storage provider is not available yet. Use Cloudflare R2 or an S3-compatible provider.',
  'provider_unavailable' || 'storage_unavailable' =>
    'Storage is not available right now. Try again shortly.',
  'provider_not_configured' =>
    'No storage provider is configured for this shop yet.',
  'network_error' =>
    'You appear to be offline. Check your connection and try again.',
  'not_allowed' => 'You do not have permission to do that.',
  'upload_failed' => 'The upload could not be saved. Try again.',
  _ => 'The storage service could not complete the request.',
};

Object? _readMember(Object error, String name) {
  try {
    return switch (name) {
      'details' => (error as dynamic).details,
      'status' => (error as dynamic).status,
      _ => null,
    };
  } catch (_) {
    return null;
  }
}

int? _readInt(Object error, String name) {
  final value = _readMember(error, name);
  if (value is int) return value;
  if (value is num) return value.toInt();
  return null;
}

int? _toIntOrNull(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}
