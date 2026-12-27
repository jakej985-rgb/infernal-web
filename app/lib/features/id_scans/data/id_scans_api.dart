import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../shared/core/storage/direct_object_transport.dart';
import '../../../shared/core/storage/file_magic_validator.dart';
import '../../../shared/core/storage/redacted_storage_errors.dart';
import '../../../shared/core/storage/sensitive_image_sanitizer.dart';
import '../domain/id_scan_models.dart';

abstract class IdScansApi {
  Future<Map<String, dynamic>> invoke(String action, Map<String, dynamic> body);
}

class SupabaseIdScansApi implements IdScansApi {
  const SupabaseIdScansApi();

  @override
  Future<Map<String, dynamic>> invoke(
    String action,
    Map<String, dynamic> body,
  ) async {
    try {
      final response = await sb.Supabase.instance.client.functions.invoke(
        'id-scans',
        body: {'action': action, ...body},
      );
      final data = response.data;
      if (data is Map) return Map<String, dynamic>.from(data);
      throw PrivateStorageException(
        code: 'invalid_response',
        message: 'ID scan service returned an unexpected response.',
      );
    } on PrivateStorageException {
      rethrow;
    } on sb.FunctionException catch (error) {
      String code = 'request_failed';
      String message = 'ID scan request failed.';
      final details = error.details;
      if (details is Map) {
        if (details['code'] is String) code = details['code'] as String;
        if (details['error'] is String) message = details['error'] as String;
      }
      throw PrivateStorageException(
        code: code,
        message: message,
        statusCode: error.status,
      );
    } catch (_) {
      throw PrivateStorageException(
        code: 'network_error',
        message: 'Could not reach the ID scan service.',
      );
    }
  }
}

/// Strictly ephemeral in-memory ID-scan service.
///
/// NEVER touches:
///   * SharedPreferences
///   * IndexedDB / UploadQueueStore
///   * MediaCache
///   * IdMapper
///   * Disk caches or persistent thumbnails
class IdScansService {
  IdScansService({
    required IdScansApi api,
    DirectObjectTransport? transport,
  }) : _api = api,
       _transport = transport ?? DirectObjectTransport();

  final IdScansApi _api;
  final DirectObjectTransport _transport;

  Future<List<IdScanMetadata>> listIdScans({
    String? clientId,
    bool includeDeletedClients = true,
    int limit = 50,
    int offset = 0,
  }) async {
    final json = await _api.invoke('list-id-scans', {
      if (clientId != null && clientId.trim().isNotEmpty)
        'clientId': clientId.trim(),
      'includeDeletedClients': includeDeletedClients,
      'limit': limit,
      'offset': offset,
    });
    final raw = json['idScans'];
    if (raw is! List) {
      throw PrivateStorageException(
        code: 'invalid_response',
        message: 'Unexpected ID scan listing payload.',
      );
    }
    return [
      for (final item in raw)
        if (item is Map)
          IdScanMetadata.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  /// Validates magic bytes, strips EXIF/GPS metadata in memory, uploads via
  /// Content-Length-signed URL (180s TTL), finalizes, and zeroes buffers.
  /// No original filename is sent to the server (D8/privacy minimization).
  Future<String> uploadInMemory({
    required String clientId,
    required IdDocumentType idDocumentType,
    required IdScanSide scanSide,
    required Uint8List rawBytes,
    required String idempotencyKey,
    DateTime? retentionExpiresAt,
    bool stripExif = true,
    void Function(double progress)? onProgress,
  }) async {
    if (rawBytes.isEmpty) {
      throw PrivateStorageException(
        code: 'empty_file',
        message: 'Selected image file is empty.',
      );
    }
    if (rawBytes.length > FileMagicValidator.maxIdScanBytes) {
      throw PrivateStorageException(
        code: 'file_too_large',
        message: 'ID scans must be 10 MiB or smaller.',
      );
    }

    final detectedMime = FileMagicValidator.detectMimeType(
      rawBytes,
      allowPdf: false,
    );
    if (detectedMime == null ||
        !FileMagicValidator.idScanMimeTypes.contains(detectedMime)) {
      throw PrivateStorageException(
        code: 'unsupported_media_type',
        message: 'ID scans only accept JPEG, PNG, or WebP images (no PDF/HEIC).',
      );
    }

    Uint8List? working;
    String contentType = detectedMime;
    try {
      onProgress?.call(0.1);
      if (stripExif) {
        final sanitized = SensitiveImageSanitizer.stripMetadata(
          inputBytes: rawBytes,
          detectedMime: detectedMime,
          maxOutputBytes: FileMagicValidator.maxIdScanBytes,
        );
        working = sanitized.bytes;
        contentType = sanitized.contentType;
      } else {
        working = Uint8List.fromList(rawBytes);
      }

      onProgress?.call(0.25);
      final reserved = await _api.invoke('request-upload', {
        'clientId': clientId,
        'idDocumentType': idDocumentType.wireValue,
        'scanSide': scanSide.wireValue,
        'contentType': contentType,
        'fileSizeBytes': working.length,
        'idempotencyKey': idempotencyKey,
        if (retentionExpiresAt != null)
          'retentionExpiresAt': retentionExpiresAt.toUtc().toIso8601String(),
      });

      final idScanId = reserved['idScanId'];
      if (idScanId is! String || idScanId.isEmpty) {
        throw PrivateStorageException(
          code: 'invalid_response',
          message: 'ID scan reservation failed.',
        );
      }
      if (reserved['status'] == 'completed' ||
          reserved['alreadyUploaded'] == true) {
        onProgress?.call(1.0);
        return idScanId;
      }

      final url = reserved['uploadUrl'];
      final sessionId = reserved['sessionId'];
      if (url is! String ||
          url.isEmpty ||
          sessionId is! String ||
          sessionId.isEmpty) {
        throw PrivateStorageException(
          code: 'invalid_response',
          message: 'ID scan reservation did not return upload authorization.',
        );
      }
      final headers = <String, String>{};
      final rawHeaders = reserved['uploadHeaders'];
      if (rawHeaders is Map) {
        rawHeaders.forEach((k, v) {
          if (k is String && v is String) headers[k] = v;
        });
      }
      if (headers.isEmpty) headers['Content-Type'] = contentType;

      onProgress?.call(0.45);
      try {
        await _transport.putBytes(
          Uri.parse(url),
          headers,
          working,
          expectedContentLength: reserved['signedContentLengthBytes'] is int
              ? reserved['signedContentLengthBytes'] as int
              : working.length,
        );
        onProgress?.call(0.8);
        final finalized = await _api.invoke('finalize-upload', {
          'sessionId': sessionId,
        });
        onProgress?.call(1.0);
        return finalized['idScanId'] as String? ?? idScanId;
      } catch (_) {
        try {
          await _api.invoke('abort-upload', {
            'sessionId': sessionId,
            'reason': 'Client ID scan upload interrupted.',
          });
        } catch (_) {
          // Best-effort abort; server expires stale sessions.
        }
        rethrow;
      }
    } finally {
      SensitiveImageSanitizer.zeroBuffer(working);
    }
  }

  Future<IdScanDownloadGrant> getDownloadUrl(String idScanId) async {
    final json = await _api.invoke('get-download-url', {'idScanId': idScanId});
    final url = json['url'];
    if (url is! String || url.isEmpty) {
      throw PrivateStorageException(
        code: 'invalid_response',
        message: 'Server did not return an ID scan download link.',
      );
    }
    return IdScanDownloadGrant(
      idScanId: json['idScanId'] as String? ?? idScanId,
      url: url,
      contentType: json['contentType'] as String? ?? 'image/jpeg',
      fileSizeBytes: json['fileSizeBytes'] is num
          ? (json['fileSizeBytes'] as num).toInt()
          : 0,
      expiresAt: DateTime.tryParse('${json['expiresAt']}'),
    );
  }

  Future<({IdScanDownloadGrant grant, Uint8List bytes})> fetchIdScanBytes(
    String idScanId,
  ) async {
    final grant = await getDownloadUrl(idScanId);
    final bytes = await _transport.getBytes(
      Uri.parse(grant.url),
      maxBytes: FileMagicValidator.maxIdScanBytes,
    );
    return (grant: grant, bytes: bytes);
  }

  Future<void> deleteIdScan(String idScanId, {String? reason}) async {
    await _api.invoke('delete-id-scan', {
      'idScanId': idScanId,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    });
  }

  Future<void> setLegalHold({
    required String idScanId,
    required bool legalHold,
    required String reason,
  }) async {
    await _api.invoke('set-legal-hold', {
      'idScanId': idScanId,
      'legalHold': legalHold,
      'reason': reason,
    });
  }
}
