import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/core/storage/redacted_storage_errors.dart';
import '../../../shared/core/storage/sensitive_image_sanitizer.dart';
import '../../../shared/domain/role_permissions.dart';
import '../../../shared/util/byte_size_format.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../data/id_scans_providers.dart';
import '../domain/id_scan_models.dart';
import 'id_scan_viewer_dialog.dart';

/// Admin-only, restricted client ID-scan section.
/// Zero persistence, zero thumbnails, zero queue, JPEG/PNG/WebP <= 10 MiB only.
class IdScansSection extends ConsumerStatefulWidget {
  const IdScansSection({super.key, required this.clientId});

  final String clientId;

  @override
  ConsumerState<IdScansSection> createState() => _IdScansSectionState();
}

class _IdScansSectionState extends ConsumerState<IdScansSection> {
  bool _uploading = false;
  double _progress = 0;
  String? _statusError;

  Future<void> _uploadScan() async {
    if (_uploading) return;
    setState(() => _statusError = null);

    final docType = await showDialog<IdDocumentType>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'Select ID Type',
          style: TextStyle(color: InfernalColors.textPrimary),
        ),
        children: [
          for (final t in IdDocumentType.values)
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
    if (docType == null || !mounted) return;

    final side = await showDialog<IdScanSide>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'Select Side',
          style: TextStyle(color: InfernalColors.textPrimary),
        ),
        children: [
          for (final s in IdScanSide.values)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(s),
              child: Text(
                s.label,
                style: const TextStyle(color: InfernalColors.textPrimary),
              ),
            ),
        ],
      ),
    );
    if (side == null || !mounted) return;

    // withData: true keeps selected bytes in memory only; we never persist or
    // queue ID scans and never delete arbitrary user files outside temp scope.
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
      withData: true,
    );
    if (picked == null || picked.files.isEmpty || !mounted) return;
    final raw = picked.files.first.bytes;
    if (raw == null || raw.isEmpty) {
      setState(() => _statusError = 'Could not read selected image in memory.');
      return;
    }

    final working = Uint8List.fromList(raw);
    try {
      setState(() {
        _uploading = true;
        _progress = 0.05;
      });
      await ref.read(idScansServiceProvider).uploadInMemory(
            clientId: widget.clientId,
            idDocumentType: docType,
            scanSide: side,
            rawBytes: working,
            idempotencyKey: 'idscan:${const Uuid().v4()}',
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
          );
      if (!mounted) return;
      ref.invalidate(idScansListProvider(widget.clientId));
    } on PrivateStorageException catch (e) {
      if (mounted) setState(() => _statusError = e.message);
    } catch (_) {
      if (mounted) setState(() => _statusError = 'ID scan upload failed.');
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

  Future<void> _confirmDelete(IdScanMetadata scan) async {
    if (scan.legalHold) {
      setState(
        () => _statusError =
            'This ID scan is under legal hold and cannot be deleted.',
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'Delete ID scan?',
          style: TextStyle(color: InfernalColors.error),
        ),
        content: const Text(
          'Permanently delete this ID scan binary? An immutable audit tombstone is retained. This cannot be undone.',
          style: TextStyle(color: InfernalColors.textSecondary),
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
          .read(idScansServiceProvider)
          .deleteIdScan(scan.id, reason: 'Manual deletion by shop admin');
      if (!mounted) return;
      ref.invalidate(idScansListProvider(widget.clientId));
    } on PrivateStorageException catch (e) {
      if (mounted) setState(() => _statusError = e.message);
    }
  }

  Future<void> _toggleLegalHold(IdScanMetadata scan) async {
    final reasonCtrl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: Text(
          scan.legalHold ? 'Release Legal Hold' : 'Place Legal Hold',
          style: const TextStyle(color: InfernalColors.textPrimary),
        ),
        content: TextField(
          controller: reasonCtrl,
          maxLength: 500,
          style: const TextStyle(color: InfernalColors.textPrimary),
          decoration: const InputDecoration(labelText: 'Audit reason (min 3 chars)'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(reasonCtrl.text.trim()),
            child: const Text('CONFIRM'),
          ),
        ],
      ),
    );
    reasonCtrl.dispose();
    if (reason == null || reason.length < 3 || !mounted) return;
    try {
      await ref.read(idScansServiceProvider).setLegalHold(
            idScanId: scan.id,
            legalHold: !scan.legalHold,
            reason: reason,
          );
      if (!mounted) return;
      ref.invalidate(idScansListProvider(widget.clientId));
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
    if (!RolePermissions.canAccessIdScans(user)) {
      return const SizedBox.shrink();
    }

    final scansAsync = ref.watch(idScansListProvider(widget.clientId));

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: InfernalSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'CLIENT ID SCANS (RESTRICTED)',
                style: TextStyle(
                  color: InfernalColors.blood,
                  fontSize: 11,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              IconButton(
                tooltip: 'Upload ID scan (in-memory only)',
                icon: const Icon(
                  Icons.add_moderator_outlined,
                  color: InfernalColors.blood,
                  size: 20,
                ),
                onPressed: _uploading ? null : _uploadScan,
              ),
            ],
          ),
          if (_uploading) ...[
            LinearProgressIndicator(
              value: _progress,
              backgroundColor: InfernalColors.surface,
              color: InfernalColors.blood,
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
          scansAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Text(
              redactSensitiveUrls(e.toString()),
              style: const TextStyle(color: InfernalColors.error, fontSize: 12),
            ),
            data: (scans) {
              if (scans.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'No ID scans stored. JPEG/PNG/WebP up to 10 MiB (no PDF/HEIC).',
                    style: TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                );
              }
              return Column(
                children: [
                  for (final scan in scans)
                    Card(
                      color: InfernalColors.surface,
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: Icon(
                          scan.legalHold ? Icons.gavel : Icons.badge_outlined,
                          color: InfernalColors.blood,
                        ),
                        title: Text(
                          '${scan.idDocumentType.label} (${scan.scanSide.label})',
                          style: const TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          '${formatByteSize(scan.fileSizeBytes)}'
                          '${scan.legalHold ? " • LEGAL HOLD" : ""}',
                          style: const TextStyle(
                            color: InfernalColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: scan.legalHold
                                  ? 'Release legal hold'
                                  : 'Place legal hold',
                              icon: Icon(
                                scan.legalHold
                                    ? Icons.lock
                                    : Icons.lock_open_outlined,
                                color: InfernalColors.gold,
                              ),
                              onPressed: () => _toggleLegalHold(scan),
                            ),
                            IconButton(
                              tooltip: 'Delete ID scan',
                              icon: Icon(
                                Icons.delete_outline,
                                color: scan.legalHold
                                    ? InfernalColors.textMuted
                                    : InfernalColors.error,
                              ),
                              onPressed: scan.legalHold
                                  ? null
                                  : () => _confirmDelete(scan),
                            ),
                          ],
                        ),
                        onTap: () => showDialog<void>(
                          context: context,
                          builder: (_) => IdScanViewerDialog(scan: scan),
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
