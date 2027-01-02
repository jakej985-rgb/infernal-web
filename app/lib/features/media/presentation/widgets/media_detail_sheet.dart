import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/util/byte_size_format.dart';
import '../../data/media_image_picker.dart';
import '../../data/media_providers.dart';
import '../../domain/media_models.dart';
import 'media_storage_header.dart';

Future<void> showMediaDetailSheet(BuildContext context, MediaObject media) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: InfernalColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => _MediaDetailSheet(media: media),
  );
}

class _MediaDetailSheet extends ConsumerStatefulWidget {
  const _MediaDetailSheet({required this.media});

  final MediaObject media;

  @override
  ConsumerState<_MediaDetailSheet> createState() => _MediaDetailSheetState();
}

class _MediaDetailSheetState extends ConsumerState<_MediaDetailSheet> {
  late Future<Uint8List> _originalFuture;
  bool _deleting = false;
  bool _replacing = false;
  bool _tagging = false;
  String? _taggedEntityId;

  @override
  void initState() {
    super.initState();
    _taggedEntityId = widget.media.entityId;
    _originalFuture = _loadOriginal();
  }

  Future<void> _tagAppointment() async {
    if (_tagging || _deleting || _replacing) return;
    final result = await showDialog<String?>(
      context: context,
      builder: (_) => _TagAppointmentDialog(initialValue: _taggedEntityId ?? ''),
    );
    if (result == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _tagging = true);
    try {
      final nextId = result.isEmpty ? null : result;
      await ref
          .read(mediaStorageServiceProvider)
          .tagMedia(widget.media.id, entityId: nextId);
      ref.invalidate(mediaListProvider);
      if (!mounted) return;
      setState(() {
        _taggedEntityId = nextId;
        _tagging = false;
      });
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            nextId == null
                ? 'Stencil untagged from appointment.'
                : 'Stencil tagged to $nextId.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _tagging = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not update tag: ${mediaFriendlyError(error)}'),
        ),
      );
    }
  }

  Future<Uint8List> _loadOriginal() async {
    final service = ref.read(mediaStorageServiceProvider);
    final cache = ref.read(mediaCacheProvider);
    final signed = await service.getDownloadUrl(
      widget.media.id,
      variant: MediaVariant.original,
    );
    final bytes = await cache.fetchSignedBytes(signed.url);
    if (bytes == null) {
      throw const StorageException(
        code: 'network_error',
        message:
            'The original image is unavailable offline. A cached preview is shown when available.',
      );
    }
    return bytes;
  }

  Future<void> _replaceImage() async {
    if (_replacing || _deleting) return;
    final status = ref.read(mediaStorageStatusProvider).value;
    if (status?.uploadsDisabled == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Uploads are disabled for this shop. Ask a platform admin to enable them.',
          ),
        ),
      );
      return;
    }
    if (widget.media.mediaCategory.requiresExternalProvider &&
        (status == null ||
            (status.portfolioExternalRequired &&
                !status.portfolioProviderConfigured))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Portfolio images require an external storage provider (Google Drive, OneDrive, or shop-owned S3-compatible storage).',
          ),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'REPLACE PHOTO?',
          style: TextStyle(color: InfernalColors.textPrimary, letterSpacing: 2),
        ),
        content: Text(
          'Choose a new image for "${widget.media.originalFilename}". The new image is uploaded first; '
          'the old image is removed and its storage is released only after the new upload finishes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            key: const ValueKey('confirm-replace-media'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('CHOOSE IMAGE'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _replacing = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      final picked = await ref.read(mediaImagePickerProvider).pickImage();
      if (picked == null) {
        if (mounted) setState(() => _replacing = false);
        return;
      }
      await ref
          .read(uploadQueueProvider.notifier)
          .enqueueImage(
            bytes: picked.bytes,
            fileName: picked.name,
            category: widget.media.mediaCategory,
            entityId: widget.media.entityId,
            replacesMediaId: widget.media.id,
          );
      if (!mounted) return;
      navigator.pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Added replacement for ${widget.media.originalFilename} to the upload queue.',
          ),
        ),
      );
    } on StorageException catch (error) {
      if (!mounted) return;
      setState(() => _replacing = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not queue the replacement: ${error.message}'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _replacing = false);
      messenger.showSnackBar(
        SnackBar(content: Text('Could not queue the replacement: $error')),
      );
    }
  }

  Future<void> _confirmDelete() async {
    if (_deleting) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'DELETE PHOTO?',
          style: TextStyle(color: InfernalColors.error, letterSpacing: 2),
        ),
        content: Text(
          'This permanently removes "${widget.media.originalFilename}" from storage and frees '
          '${formatByteSize(widget.media.totalSizeBytes)} of quota. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            key: const ValueKey('confirm-delete-media'),
            style: ElevatedButton.styleFrom(
              backgroundColor: InfernalColors.error,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() => _deleting = true);
    try {
      await ref.read(mediaStorageServiceProvider).deleteMedia(widget.media.id);
      await ref
          .read(mediaCacheProvider)
          .removeMedia(widget.media.organizationId, widget.media.id);
      ref.invalidate(mediaListProvider);
      ref.invalidate(mediaStorageStatusProvider);
      if (!mounted) return;
      navigator.pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Photo deleted. ${formatByteSize(widget.media.totalSizeBytes)} freed.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _deleting = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not delete photo: ${mediaFriendlyError(error)}'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = widget.media;
    final cache = ref.watch(mediaCacheProvider);
    final cachedThumb = cache.readThumbnail(media.organizationId, media.id);
    final created = media.createdAt;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(InfernalSpacing.md),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'PHOTO DETAILS',
                      style: TextStyle(
                        color: InfernalColors.textPrimary,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 2,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('media-detail-close'),
                    icon: const Icon(Icons.close),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: InfernalSpacing.sm),
              ClipRRect(
                borderRadius: BorderRadius.circular(InfernalRadius.md),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: FutureBuilder<Uint8List>(
                    future: _originalFuture,
                    builder: (context, snapshot) {
                      if (snapshot.hasData) {
                        return InteractiveViewer(
                          child: Image.memory(
                            snapshot.data!,
                            fit: BoxFit.contain,
                          ),
                        );
                      }
                      if (snapshot.hasError) {
                        return Column(
                          children: [
                            if (cachedThumb != null)
                              Image.memory(
                                cachedThumb,
                                fit: BoxFit.contain,
                                height: 200,
                              )
                            else
                              const SizedBox(
                                height: 140,
                                child: Center(child: MediaThumbPlaceholder()),
                              ),
                            const SizedBox(height: InfernalSpacing.xs),
                            Text(
                              mediaFriendlyError(snapshot.error!),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: InfernalColors.warning,
                                fontSize: 12,
                              ),
                            ),
                            TextButton(
                              onPressed: () => setState(() {
                                _originalFuture = _loadOriginal();
                              }),
                              child: const Text('RETRY'),
                            ),
                          ],
                        );
                      }
                      return SizedBox(
                        height: 200,
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (cachedThumb != null)
                                Image.memory(
                                  cachedThumb,
                                  fit: BoxFit.contain,
                                  height: 140,
                                ),
                              const Padding(
                                padding: EdgeInsets.all(InfernalSpacing.sm),
                                child: CircularProgressIndicator(),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: InfernalSpacing.md),
              Text(
                media.originalFilename,
                style: const TextStyle(
                  color: InfernalColors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: InfernalSpacing.sm),
              _DetailRow(label: 'Category', value: media.mediaCategory.label),
              _DetailRow(
                label: 'Size',
                value:
                    '${formatByteSize(media.fileSizeBytes)} + ${formatByteSize(media.thumbnailSizeBytes)} thumbnail '
                    '(${formatByteSize(media.totalSizeBytes)} total)',
              ),
              if (media.width != null && media.height != null)
                _DetailRow(
                  label: 'Dimensions',
                  value: '${media.width} × ${media.height}',
                ),
              if (_taggedEntityId != null ||
                  media.mediaCategory == MediaCategory.appointmentImage)
                _DetailRow(
                  label: 'Appointment',
                  value: _taggedEntityId ?? 'Untagged',
                ),
              if (created != null)
                _DetailRow(
                  label: 'Uploaded',
                  value: DateFormat('MMM d, y · h:mm a').format(created),
                ),
              const SizedBox(height: InfernalSpacing.md),
              if (media.mediaCategory == MediaCategory.appointmentImage) ...[
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('tag-media-button'),
                    onPressed: (_deleting || _replacing || _tagging)
                        ? null
                        : _tagAppointment,
                    icon: _tagging
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.label_outline),
                    label: Text(
                      _taggedEntityId == null
                          ? 'TAG APPOINTMENT'
                          : 'CHANGE APPOINTMENT TAG',
                    ),
                  ),
                ),
                const SizedBox(height: InfernalSpacing.sm),
              ],
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const ValueKey('replace-media-button'),
                  onPressed: (_deleting || _replacing) ? null : _replaceImage,
                  icon: _replacing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.swap_horiz),
                  label: const Text('REPLACE IMAGE'),
                ),
              ),
              const SizedBox(height: InfernalSpacing.sm),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const ValueKey('delete-media-button'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: InfernalColors.error,
                    side: const BorderSide(color: InfernalColors.error),
                  ),
                  onPressed: _deleting ? null : _confirmDelete,
                  icon: _deleting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_outline),
                  label: const Text('DELETE PHOTO'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label.toUpperCase(),
              style: const TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.1,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TagAppointmentDialog extends StatefulWidget {
  const _TagAppointmentDialog({required this.initialValue});

  final String initialValue;

  @override
  State<_TagAppointmentDialog> createState() => _TagAppointmentDialogState();
}

class _TagAppointmentDialogState extends State<_TagAppointmentDialog> {
  final _ctrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _ctrl.text = widget.initialValue;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text(
        'TAG APPOINTMENT',
        style: TextStyle(color: InfernalColors.textPrimary, letterSpacing: 2),
      ),
      content: TextField(
        key: const ValueKey('tag-appointment-input'),
        controller: _ctrl,
        decoration: const InputDecoration(
          labelText: 'Appointment ID',
          helperText: 'Leave blank to untag this stencil.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          key: const ValueKey('tag-appointment-save'),
          onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
          child: const Text('SAVE'),
        ),
      ],
    );
  }
}
