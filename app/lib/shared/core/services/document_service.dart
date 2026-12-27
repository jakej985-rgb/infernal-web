import 'dart:async';
import 'dart:typed_data';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../domain/document.dart' as domain;

part 'document_service.g.dart';

@riverpod
DocumentService documentService(Ref ref) {
  return DocumentService();
}

/// Retired legacy public-bucket document service.
///
/// Kept as a fail-closed stub only until the legacy `documents` feature folder
/// is fully removed. Direct Supabase Storage `getPublicUrl()` uploads and
/// hardcoded uploader IDs have been eliminated in favor of the audited
/// `private-documents` and `id-scans` Edge Functions.
class DocumentService {
  Never _retired() => throw UnsupportedError(
    'Legacy public document storage is disabled. '
    'Use PrivateDocumentsService or IdScansService.',
  );

  Stream<List<domain.Document>> watchDocuments() =>
      Stream.error(UnsupportedError('Legacy public document storage is disabled.'));

  Stream<domain.Document?> watchDocumentById(int id) =>
      Stream.error(UnsupportedError('Legacy public document storage is disabled.'));

  Future<void> createDocument(
    domain.Document doc, {
    Uint8List? bytes,
    String? fileName,
    String? contentType,
  }) async => _retired();

  Future<void> updateDocument(
    domain.Document doc, {
    Uint8List? bytes,
    String? fileName,
    String? contentType,
  }) async => _retired();

  Future<void> deleteDocument(int id) async => _retired();
}
