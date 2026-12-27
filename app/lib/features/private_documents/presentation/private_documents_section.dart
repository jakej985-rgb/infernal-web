import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/core/storage/file_magic_validator.dart';
import '../../../shared/core/storage/redacted_storage_errors.dart';
import '../../../shared/core/storage/sensitive_image_sanitizer.dart';
import '../../../shared/domain/role_permissions.dart';
import '../../../shared/util/byte_size_format.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../data/private_documents_providers.dart';
import '../domain/private_document_models.dart';
import 'private_document_viewer_dialog.dart';

/// Admin-only client-linked private documents section (consent forms, waivers,
/// aftercare, intake, custom). Direct in-memory upload — zero persistent queue.
class PrivateDocumentsSection extends ConsumerStatefulWidget {
  const PrivateDocumentsSection({super.key, required this.clientId});

  final String clientId;

  @override
  ConsumerState<PrivateDocumentsSection> createState() =>
      _PrivateDocumentsSectionState();
}

class _PrivateDocumentsSectionState
    extends ConsumerState<PrivateDocumentsSection> {
  bool _uploading = false;
  double _progress = 0;
  String? _statusError;

  Future<void> _uploadDocument() async {
    if (_uploading) return;
    setState(() => _statusError = null);

    final type = await showDialog<PrivateDocumentType>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'Select Document Type',
          style: TextStyle(color: InfernalColors.textPrimary),
        ),
        children: [
          for (final t in PrivateDocumentType.values)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(t),
              child: Text(
                t.label,
                style: const TextStyle(color: InfernalColors.textPrimary),
              ),
            ),
        ],
      ),
    );
    if (type == null || !mounted) return;

    final titleCtrl = TextEditingController(text: type.label);
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'Document Title',
          style: TextStyle(color: InfernalColors.textPrimary),
        ),
        content: TextField(
          controller: titleCtrl,
          maxLength: 200,
          style: const TextStyle(color: InfernalColors.textPrimary),
          decoration: const InputDecoration(labelText: 'Title'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(titleCtrl.text.trim()),
            child: const Text('CHOOSE FILE'),
          ),
        ],
      ),
    );
    titleCtrl.dispose();
    if (title == null || title.isEmpty || !mounted) return;

    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
      withData: true,
    );
    if (picked == null || picked.files.isEmpty || !mounted) return;
    final file = picked.files.first;
    final raw = file.bytes;
    if (raw == null || raw.isEmpty) {
      setState(() => _statusError = 'Could not read the selected file bytes.');
      return;
    }

    final working = Uint8List.fromList(raw);
    try {
      if (working.length > FileMagicValidator.maxPrivateDocBytes) {
        setState(() => _statusError = 'Document exceeds the 20 MiB limit.');
        return;
      }
      final mime = FileMagicValidator.detectMimeType(working, allowPdf: false);
      if (mime == null) {
        setState(
          () => _statusError =
              'Unsupported file format. Upload a JPEG, PNG, or WebP image (HEIC and PDF are disabled).',
        );
        return;
      }

      setState(() {
        _uploading = true;
        _progress = 0.05;
      });

      await ref.read(privateDocumentsServiceProvider).uploadInMemory(
            clientId: widget.clientId,
            documentType: type,
            title: title,
            filename: file.name,
            contentType: mime,
            bytes: working,
            idempotencyKey: 'doc:${const Uuid().v4()}',
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
          );
      if (!mounted) return;
      ref.invalidate(privateDocumentsListProvider(widget.clientId));
    } on PrivateStorageException catch (e) {
      if (mounted) setState(() => _statusError = e.message);
    } catch (_) {
      if (mounted) setState(() => _statusError = 'Document upload failed.');
    } finally {
      SensitiveImageSanitizer.zeroBuffer(working);
      if (mounted) {
        setState(() {
          _uploading = false;
          _progress = 0;
        });
      }
    }
  }

  Future<void> _confirmDelete(PrivateDocumentMetadata doc) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'Delete private document?',
          style: TextStyle(color: InfernalColors.error),
        ),
        content: Text(
          'Permanently delete "${doc.title}"? This action is audited and cannot be undone.',
          style: const TextStyle(color: InfernalColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: InfernalColors.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref
          .read(privateDocumentsServiceProvider)
          .deleteDocument(doc.id, reason: 'Manual deletion by shop admin');
      if (!mounted) return;
      ref.invalidate(privateDocumentsListProvider(widget.clientId));
    } on PrivateStorageException catch (e) {
      if (mounted) setState(() => _statusError = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authServiceProvider).value;
    final user = auth?.maybeMap(
      authenticated: (s) => s.user,
      orElse: () => null,
    );
    if (!RolePermissions.canAccessPrivateDocuments(user)) {
      return const SizedBox.shrink();
    }

    final docsAsync = ref.watch(privateDocumentsListProvider(widget.clientId));

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: InfernalSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'PRIVATE DOCUMENTS',
                style: TextStyle(
                  color: InfernalColors.textSecondary,
                  fontSize: 11,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              IconButton(
                tooltip: 'Upload private document',
                icon: const Icon(
                  Icons.upload_file,
                  color: InfernalColors.arcane,
                  size: 20,
                ),
                onPressed: _uploading ? null : _uploadDocument,
              ),
            ],
          ),
          if (_uploading) ...[
            LinearProgressIndicator(
              value: _progress,
              backgroundColor: InfernalColors.surface,
              color: InfernalColors.arcane,
            ),
            const SizedBox(height: 8),
          ],
          if (_statusError != null) ...[
            Text(
              _statusError!,
              style: const TextStyle(color: InfernalColors.error, fontSize: 12),
            ),
            const SizedBox(height: 8),
          ],
          docsAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Text(
              redactSensitiveUrls(e.toString()),
              style: const TextStyle(color: InfernalColors.error, fontSize: 12),
            ),
            data: (docs) {
              if (docs.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'No private documents uploaded.',
                    style: TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 13,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                );
              }
              return Column(
                children: [
                  for (final doc in docs)
                    Card(
                      color: InfernalColors.surface,
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: const Icon(
                          Icons.description_outlined,
                          color: InfernalColors.arcane,
                        ),
                        title: Text(
                          doc.title,
                          style: const TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          '${doc.documentType.label} • ${formatByteSize(doc.fileSizeBytes)}',
                          style: const TextStyle(
                            color: InfernalColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                        trailing: IconButton(
                          tooltip: 'Delete document',
                          icon: const Icon(
                            Icons.delete_outline,
                            color: InfernalColors.error,
                          ),
                          onPressed: () => _confirmDelete(doc),
                        ),
                        onTap: () => showDialog<void>(
                          context: context,
                          builder: (_) =>
                              PrivateDocumentViewerDialog(document: doc),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
