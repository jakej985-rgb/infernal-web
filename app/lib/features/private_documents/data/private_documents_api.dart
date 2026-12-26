import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../shared/core/storage/direct_object_transport.dart';
import '../../../shared/core/storage/redacted_storage_errors.dart';
import '../domain/private_document_models.dart';

abstract class PrivateDocumentsApi {
  Future<Map<String, dynamic>> invoke(String action, Map<String, dynamic> body);
}

class SupabasePrivateDocumentsApi implements PrivateDocumentsApi {
  const SupabasePrivateDocumentsApi();

  @override
  Future<Map<String, dynamic>> invoke(
    String action,
    Map<String, dynamic> body,
  ) async {
    try {
      final response = await sb.Supabase.instance.client.functions.invoke(
        'private-documents',
        body: {'action': action, ...body},
      );
      final data = response.data;
      if (data is Map) return Map<String, dynamic>.from(data);
      throw PrivateStorageException(
        code: 'invalid_response',
        message: 'Private documents service returned an unexpected response.',
      );
    } on PrivateStorageException {
      rethrow;
    } on sb.FunctionException catch (error) {
      String code = 'request_failed';
      String message = 'Private document request failed.';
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
        message: 'Could not reach the private documents service.',
      );
    }
  }
}

/// Client service for the `private-documents` Edge Function.
/// Zero persistent caching, zero `MediaCache`, zero `UploadQueueStore`.
class PrivateDocumentsService {
  PrivateDocumentsService({
    required PrivateDocumentsApi api,
    DirectObjectTransport? transport,
  }) : _api = api,
       _transport = transport ?? DirectObjectTransport();

  final PrivateDocumentsApi _api;
  final DirectObjectTransport _transport;

  Future<List<PrivateDocumentMetadata>> listDocuments({
    String? clientId,
    String? appointmentId,
    PrivateDocumentType? documentType,
    int limit = 50,
    int offset = 0,
  }) async {
    final json = await _api.invoke('list-documents', {
      if (clientId != null && clientId.trim().isNotEmpty)
        'clientId': clientId.trim(),
      if (appointmentId != null && appointmentId.trim().isNotEmpty)
        'appointmentId': appointmentId.trim(),
      if (documentType != null) 'documentType': documentType.wireValue,
      'limit': limit,
      'offset': offset,
    });
    final raw = json['documents'];
    if (raw is! List) {
      throw PrivateStorageException(
        code: 'invalid_response',
        message: 'Unexpected document listing payload.',
      );
    }
    return [
      for (final item in raw)
        if (item is Map)
          PrivateDocumentMetadata.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  Future<PrivateDocumentUploadReservation> requestUpload({
    required String clientId,
    String? appointmentId,
    required PrivateDocumentType documentType,
    required String title,
    String notes = '',
    required String filename,
    required String contentType,
    required int fileSizeBytes,
    required String idempotencyKey,
  }) async {
    final json = await _api.invoke('request-upload', {
      'clientId': clientId,
      if (appointmentId != null && appointmentId.trim().isNotEmpty)
        'appointmentId': appointmentId.trim(),
      'documentType': documentType.wireValue,
      'title': title,
      'notes': notes,
      'filename': filename,
      'contentType': contentType,
      'fileSizeBytes': fileSizeBytes,
      'idempotencyKey': idempotencyKey,
    });
    final docId = json['documentId'];
    if (docId is! String || docId.isEmpty) {
      throw PrivateStorageException(
        code: 'invalid_response',
        message: 'Upload reservation did not return a document ID.',
      );
    }
    if (json['status'] == 'completed' || json['alreadyUploaded'] == true) {
      return PrivateDocumentUploadReservation(
        alreadyCompleted: true,
        documentId: docId,
      );
    }
    final url = json['uploadUrl'];
    final sessionId = json['sessionId'];
    if (url is! String || url.isEmpty || sessionId is! String || sessionId.isEmpty) {
      throw PrivateStorageException(
        code: 'invalid_response',
        message: 'Upload reservation did not return a valid upload URL.',
      );
    }
    final rawHeaders = json['uploadHeaders'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      rawHeaders.forEach((k, v) {
        if (k is String && v is String) headers[k] = v;
      });
    }
    return PrivateDocumentUploadReservation(
      documentId: docId,
      sessionId: sessionId,
      uploadUrl: url,
      uploadHeaders: headers.isEmpty ? {'Content-Type': contentType} : headers,
      signedContentLengthBytes: json['signedContentLengthBytes'] is int
          ? json['signedContentLengthBytes'] as int
          : fileSizeBytes,
      uploadUrlExpiresAt: DateTime.tryParse('${json['uploadUrlExpiresAt']}'),
    );
  }

  Future<String> uploadInMemory({
    required String clientId,
    String? appointmentId,
    required PrivateDocumentType documentType,
    required String title,
    String notes = '',
    required String filename,
    required String contentType,
    required Uint8List bytes,
    required String idempotencyKey,
    void Function(double progress)? onProgress,
  }) async {
    onProgress?.call(0.1);
    final reserved = await requestUpload(
      clientId: clientId,
      appointmentId: appointmentId,
      documentType: documentType,
      title: title,
      notes: notes,
      filename: filename,
      contentType: contentType,
      fileSizeBytes: bytes.length,
      idempotencyKey: idempotencyKey,
    );
    if (reserved.alreadyCompleted) {
      onProgress?.call(1.0);
      return reserved.documentId;
    }

    onProgress?.call(0.35);
    final sessionId = reserved.sessionId!;
    try {
      await _transport.putBytes(
        Uri.parse(reserved.uploadUrl!),
        reserved.uploadHeaders,
        bytes,
        expectedContentLength: reserved.signedContentLengthBytes ?? bytes.length,
      );
      onProgress?.call(0.8);
      final finalized = await _api.invoke('finalize-upload', {
        'sessionId': sessionId,
      });
      onProgress?.call(1.0);
      return finalized['documentId'] as String? ?? reserved.documentId;
    } catch (_) {
      try {
        await _api.invoke('abort-upload', {
          'sessionId': sessionId,
          'reason': 'Client upload failed or interrupted.',
        });
      } catch (_) {
        // Best-effort abort; server expires stale sessions.
      }
      rethrow;
    }
  }

  Future<PrivateDocumentDownloadGrant> getDownloadUrl(String documentId) async {
    final json = await _api.invoke('get-download-url', {
      'documentId': documentId,
    });
    final url = json['url'];
    if (url is! String || url.isEmpty) {
      throw PrivateStorageException(
        code: 'invalid_response',
        message: 'Server did not return a download link.',
      );
    }
    return PrivateDocumentDownloadGrant(
      documentId: json['documentId'] as String? ?? documentId,
      url: url,
      contentType: json['contentType'] as String? ?? 'application/octet-stream',
      fileSizeBytes: json['fileSizeBytes'] is num
          ? (json['fileSizeBytes'] as num).toInt()
          : 0,
      originalFilename: json['originalFilename'] as String? ?? 'document',
      expiresAt: DateTime.tryParse('${json['expiresAt']}'),
    );
  }

  /// Requests an audited short-lived URL and downloads bytes directly into
  /// memory without persisting the signed URL or file content.
  Future<({PrivateDocumentDownloadGrant grant, Uint8List bytes})>
  fetchDocumentBytes(String documentId, {int maxBytes = 20 * 1024 * 1024}) async {
    final grant = await getDownloadUrl(documentId);
    final bytes = await _transport.getBytes(
      Uri.parse(grant.url),
      maxBytes: maxBytes,
    );
    return (grant: grant, bytes: bytes);
  }

  Future<void> deleteDocument(String documentId, {String? reason}) async {
    await _api.invoke('delete-document', {
      'documentId': documentId,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    });
  }

  Future<PrivateDocumentMetadata> updateMetadata({
    required String documentId,
    String? title,
    String? notes,
    PrivateDocumentType? documentType,
  }) async {
    final json = await _api.invoke('update-metadata', {
      'documentId': documentId,
      'title': ?title,
      'notes': ?notes,
      if (documentType != null) 'documentType': documentType.wireValue,
    });
    final rawDoc = json['document'];
    if (rawDoc is Map) {
      return PrivateDocumentMetadata.fromJson(
        Map<String, dynamic>.from(rawDoc),
      );
    }
    throw PrivateStorageException(
      code: 'invalid_response',
      message: 'Server did not return updated metadata.',
    );
  }
}
