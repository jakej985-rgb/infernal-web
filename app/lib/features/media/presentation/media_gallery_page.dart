import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/client.dart' as client_domain;
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/byte_size_format.dart';
import '../../clients/data/clients_provider.dart';
import '../data/image_optimizer.dart';
import '../data/media_image_picker.dart';
import '../data/media_providers.dart';
import '../data/portfolio_storage_service.dart';
import '../data/upload_queue_controller.dart';
import '../domain/media_models.dart';
import '../domain/portfolio_models.dart';
import 'portfolio_gallery_section.dart';
import 'widgets/media_detail_sheet.dart';
import 'widgets/media_storage_header.dart';

/// Media library for the shop: storage usage with quota warnings, the offline
/// upload queue (retry/cancel), and a grid of stored images with offline
/// previews from the local cache.
class MediaGalleryPage extends ConsumerStatefulWidget {
  const MediaGalleryPage({super.key});

  @override
  ConsumerState<MediaGalleryPage> createState() => _MediaGalleryPageState();
}

class _MediaGalleryPageState extends ConsumerState<MediaGalleryPage> {
  MediaCategory? _filter;
  bool _openingPicker = false;

  Future<void> _refresh() async {
    ref.invalidate(mediaListProvider);
    ref.invalidate(mediaStorageStatusProvider);
    try {
      await ref.read(mediaListProvider(_filter).future);
    } catch (_) {
      // Provider error state is shown inline with RETRY.
    }
    if (!mounted) return;
    try {
      await ref.read(mediaStorageStatusProvider.future);
    } catch (_) {
      // Provider error state is shown inline with RETRY.
    }
  }

  Future<void> _openUploadSheet() async {
    if (_openingPicker) return;
    final status = ref.read(mediaStorageStatusProvider).value;
    if (status != null) {
      if (status.uploadsDisabled) {
        _showMessage(
          'Uploads are disabled for this shop. Ask a platform admin to enable them.',
        );
        return;
      }
      if (status.warningLevel == StorageWarningLevel.full) {
        _showMessage(
          'Storage is full (${formatByteSize(status.usedBytes)} of ${formatByteSize(status.quotaBytes)} used). '
          'Delete photos or ask a platform admin to raise the quota before uploading.',
        );
        return;
      }
    }
    setState(() => _openingPicker = true);
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: InfernalColors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        builder: (_) => const _UploadSheet(),
      );
    } finally {
      if (mounted) setState(() => _openingPicker = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final statusAsync = ref.watch(mediaStorageStatusProvider);
    final mediaAsync = ref.watch(mediaListProvider(_filter));
    final filter = _filter;
    final portfolioStatus = ref.watch(portfolioStatusProvider).asData?.value;
    final portfolioItems = ref.watch(portfolioItemsProvider).asData?.value;
    final hasExternalMatches = (portfolioStatus?.connected ?? false) &&
        portfolioItems != null &&
        filterExternalPortfolioItems(portfolioItems, filter).isNotEmpty;

    // Refresh the gallery and usage numbers when queued uploads finish or
    // reservations are added/released.
    ref.listen<AsyncValue<UploadQueueState>>(uploadQueueProvider, (
      previous,
      next,
    ) {
      final prev = previous?.value;
      final curr = next.value;
      if (prev == null || curr == null) return;
      if (prev.tasks.isEmpty && curr.tasks.isEmpty) return;
      if (prev.uploadedCount != curr.uploadedCount ||
          prev.tasks.length != curr.tasks.length) {
        ref.invalidate(mediaListProvider);
        ref.invalidate(mediaStorageStatusProvider);
      } else if (prev.activeCount != curr.activeCount ||
          prev.failedCount != curr.failedCount) {
        ref.invalidate(mediaStorageStatusProvider);
      }
    });

    final isInitialBothLoading = statusAsync.isLoading && mediaAsync.isLoading;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(
          'MEDIA',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            color: InfernalColors.textPrimary,
            letterSpacing: 3,
          ),
        ),
        centerTitle: false,
        backgroundColor: InfernalColors.surface,
        elevation: 0,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: InfernalColors.border),
        ),
        leading: MediaQuery.sizeOf(context).width < 800
            ? IconButton(
                icon: const Icon(Icons.menu),
                tooltip: 'Open menu',
                onPressed: () => Scaffold.of(context).openDrawer(),
              )
            : null,
        actions: [
          IconButton(
            key: const ValueKey('media-refresh-button'),
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh media',
            onPressed: _refresh,
          ),
          IconButton(
            key: const ValueKey('media-upload-button'),
            icon: const Icon(Icons.add_photo_alternate_outlined),
            tooltip: 'Upload image',
            onPressed: _openingPicker ? null : _openUploadSheet,
          ),
        ],
      ),
      body: RefreshIndicator(
        color: InfernalColors.blood,
        backgroundColor: InfernalColors.surface,
        onRefresh: _refresh,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(InfernalSpacing.md),
              children: [
                if (isInitialBothLoading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: InfernalSpacing.xxl),
                    child: Center(
                      child: CircularProgressIndicator(
                        color: InfernalColors.blood,
                      ),
                    ),
                  )
                else ...[
                  MediaStorageUsageCard(statusAsync: statusAsync, onRetry: _refresh),
                  const SizedBox(height: InfernalSpacing.md),
                  const MediaUploadQueuePanel(),
                  const SizedBox(height: InfernalSpacing.md),
                  _CategoryFilterBar(
                    selected: filter,
                    onChanged: (value) => setState(() => _filter = value),
                  ),
                  const SizedBox(height: InfernalSpacing.md),
                  PortfolioGallerySection(filter: filter),
                  const SizedBox(height: InfernalSpacing.md),
                  mediaAsync.when(
                    loading: () => const Padding(
                      padding: EdgeInsets.symmetric(vertical: InfernalSpacing.xl),
                      child: Center(
                        child: CircularProgressIndicator(
                          color: InfernalColors.blood,
                        ),
                      ),
                    ),
              error: (error, _) => NeonPlate(
                color: InfernalColors.error,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'COULD NOT LOAD MEDIA',
                      style: TextStyle(
                        color: InfernalColors.error,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.5,
                      ),
                    ),
                    const SizedBox(height: InfernalSpacing.sm),
                    Text(
                      mediaFriendlyError(error),
                      style: const TextStyle(
                        color: InfernalColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: InfernalSpacing.sm),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () =>
                            ref.invalidate(mediaListProvider(_filter)),
                        child: const Text('RETRY'),
                      ),
                    ),
                  ],
                ),
              ),
              data: (gallery) {
                final items = gallery.items;
                final controller = ref.read(
                  mediaListProvider(_filter).notifier,
                );
                if (items.isEmpty) {
                  if (hasExternalMatches) {
                    return const SizedBox.shrink();
                  }
                  return NeonPlate(
                    color: InfernalColors.arcane,
                    child: Column(
                      children: [
                        const Icon(
                          Icons.photo_library_outlined,
                          color: InfernalColors.textMuted,
                          size: 40,
                        ),
                        const SizedBox(height: InfernalSpacing.sm),
                        Text(
                          filter == null
                              ? 'NO MEDIA YET'
                              : 'NO MEDIA IN THIS CATEGORY',
                          style: const TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.5,
                          ),
                        ),
                        const SizedBox(height: InfernalSpacing.xs),
                        Text(
                          filter == null
                              ? 'Upload a stencil with the button above. Portfolio images require an external storage provider.'
                              : 'Choose another category filter or upload a new image.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: InfernalColors.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (gallery.fromCache) ...[
                      Padding(
                        padding: const EdgeInsets.only(
                          bottom: InfernalSpacing.sm,
                        ),
                        child: Text(
                          'Showing cached media from this device. Pull to refresh when you are back online.',
                          style: TextStyle(
                            color: InfernalColors.warning.withValues(
                              alpha: 0.9,
                            ),
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: items.length,
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 240,
                            mainAxisSpacing: InfernalSpacing.sm,
                            crossAxisSpacing: InfernalSpacing.sm,
                            childAspectRatio: 0.92,
                          ),
                      itemBuilder: (context, index) =>
                          _MediaTile(media: items[index]),
                    ),
                    if (gallery.loadMoreError != null) ...[
                      const SizedBox(height: InfernalSpacing.sm),
                      Text(
                        gallery.loadMoreError!,
                        key: const ValueKey('media-load-more-error'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: InfernalColors.error,
                          fontSize: 12,
                        ),
                      ),
                    ],
                    if (gallery.hasMore) ...[
                      const SizedBox(height: InfernalSpacing.md),
                      Center(
                        child: OutlinedButton.icon(
                          key: const ValueKey('media-load-more-button'),
                          onPressed: gallery.loadingMore
                              ? null
                              : () => unawaited(controller.loadMore()),
                          icon: gallery.loadingMore
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.expand_more),
                          label: Text(
                            gallery.loadMoreError != null
                                ? 'RETRY LOADING MORE'
                                : 'LOAD MORE',
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
            ],
            const SizedBox(height: 100),
          ],
        ),
        ),
        ),
      ),
    );
  }
}



class _CategoryFilterBar extends StatelessWidget {
  const _CategoryFilterBar({required this.selected, required this.onChanged});

  final MediaCategory? selected;
  final ValueChanged<MediaCategory?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: InfernalSpacing.sm,
      runSpacing: InfernalSpacing.xs,
      children: [
        ChoiceChip(
          label: const Text('All'),
          selected: selected == null,
          onSelected: (_) => onChanged(null),
        ),
        for (final category in MediaCategory.activeCategories)
          ChoiceChip(
            label: Text(category.label),
            selected: selected == category,
            onSelected: (_) => onChanged(category),
          ),
      ],
    );
  }
}

class _MediaTile extends ConsumerWidget {
  const _MediaTile({required this.media});

  final MediaObject media;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cache = ref.watch(mediaCacheProvider);
    return ClipRRect(
      borderRadius: BorderRadius.circular(InfernalRadius.lg),
      child: Material(
        color: InfernalColors.surface,
        child: InkWell(
          key: ValueKey('media-tile-${media.id}'),
          onTap: () => showMediaDetailSheet(context, media),
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: InfernalColors.border),
              borderRadius: BorderRadius.circular(InfernalRadius.lg),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      FutureBuilder<Uint8List?>(
                        future: cache.loadThumbnail(
                          orgId: media.organizationId,
                          mediaId: media.id,
                          signedUrl: media.thumbnailUrl,
                        ),
                        builder: (context, snapshot) {
                          final bytes = snapshot.data;
                          if (bytes != null) {
                            return Image.memory(
                              bytes,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              errorBuilder: (_, _, _) =>
                                  const MediaThumbPlaceholder(),
                            );
                          }
                          if (snapshot.connectionState ==
                              ConnectionState.waiting) {
                            return const ColoredBox(
                              color: InfernalColors.surfaceVariant,
                              child: Center(
                                child: SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              ),
                            );
                          }
                          return const MediaThumbPlaceholder();
                        },
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.all(InfernalSpacing.sm),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, Colors.black87],
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                media.mediaCategory.label.toUpperCase(),
                                style: const TextStyle(
                                  color: InfernalColors.gold,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1.1,
                                ),
                              ),
                              Text(
                                media.originalFilename,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}



class _UploadSheet extends ConsumerStatefulWidget {
  const _UploadSheet();

  @override
  ConsumerState<_UploadSheet> createState() => _UploadSheetState();
}

class _UploadSheetState extends ConsumerState<_UploadSheet> {
  MediaCategory _category = MediaCategory.appointmentImage;
  final TextEditingController _entityController = TextEditingController();
  String? _selectedPortfolioConnId;
  String _selectedPortfolioAssetType = 'portfolio';
  String? _selectedPortfolioClientId;
  String? _error;
  bool _picking = false;

  String? _resolvedPortfolioConnectionId(PortfolioStatus? status) {
    if (status == null || status.providers.isEmpty) return null;
    final selected = _selectedPortfolioConnId;
    if (selected != null && status.providers.any((p) => p.id == selected)) {
      return selected;
    }
    return status.defaultProvider?.id;
  }

  bool get _externalPortfolioConnected =>
      ref.read(portfolioStatusProvider).value?.connected == true;

  bool get _portfolioBlocked {
    if (!_category.requiresExternalProvider) return false;
    if (_externalPortfolioConnected) return false;
    final status = ref.read(mediaStorageStatusProvider).value;
    if (status == null) return true;
    return status.portfolioExternalRequired &&
        !status.portfolioProviderConfigured;
  }

  @override
  void dispose() {
    _entityController.dispose();
    super.dispose();
  }

  Future<void> _pickAndQueue() async {
    if (_picking) return;
    if (_portfolioBlocked) {
      setState(
        () => _error =
            'Connect an external storage provider (Google Drive, OneDrive, or shop-owned S3-compatible storage) before uploading portfolio images.',
      );
      return;
    }
    final entityId = _entityController.text.trim();
    if (_category.requiresEntityId && entityId.isEmpty) {
      setState(
        () => _error = 'Enter the ${_category.entityLabel} for this image.',
      );
      return;
    }
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final picked = await ref.read(mediaImagePickerProvider).pickImage();
      if (picked == null) {
        if (mounted) setState(() => _picking = false);
        return;
      }
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      final navigator = Navigator.of(context);
      if (_category.requiresExternalProvider && _externalPortfolioConnected) {
        final portfolioStatus = ref.read(portfolioStatusProvider).value;
        final targetConnectionId = _resolvedPortfolioConnectionId(
          portfolioStatus,
        );
        final optimized = ref
            .read(imageOptimizerProvider)
            .optimize(picked.bytes, category: MediaCategory.portfolio);
        final dot = picked.name.lastIndexOf('.');
        final stem = dot > 0 ? picked.name.substring(0, dot) : picked.name;
        await ref
            .read(portfolioStorageServiceProvider)
            .uploadImage(
              bytes: optimized.originalBytes,
              filename: '$stem.webp',
              title: stem,
              connectionId: targetConnectionId,
              clientId: _selectedPortfolioClientId,
              assetType: _selectedPortfolioAssetType,
            );
        if (!mounted) return;
        ref.invalidate(portfolioItemsProvider);
        ref.invalidate(portfolioStatusProvider);
        navigator.pop();
        messenger.showSnackBar(
          SnackBar(content: Text('Uploaded ${picked.name} to external portfolio storage.')),
        );
        return;
      }
      await ref
          .read(uploadQueueProvider.notifier)
          .enqueueImage(
            bytes: picked.bytes,
            fileName: picked.name,
            category: _category,
            // Portfolio ignores the hidden entity field; optional stencil IDs
            // are forwarded only when non-empty.
            entityId: (_category.supportsEntityId && entityId.isNotEmpty)
                ? entityId
                : null,
          );
      if (!mounted) return;
      navigator.pop();
      messenger.showSnackBar(
        SnackBar(content: Text('Added ${picked.name} to the upload queue.')),
      );
    } on StorageException catch (error) {
      if (!mounted) return;
      setState(() {
        _picking = false;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _picking = false;
        _error = 'Could not add the image: $error';
      });
    }
  }

  Widget _buildPortfolioClientPicker(
    Stream<List<client_domain.Client>>? clientStream,
  ) {
    if (clientStream == null) {
      return const SizedBox.shrink();
    }
    return StreamBuilder<List<client_domain.Client>>(
      stream: clientStream,
      builder: (context, snapshot) {
        final clients = (snapshot.data ?? const <client_domain.Client>[])
            .where((c) => !c.isDeleted && c.syncId.trim().isNotEmpty)
            .toList()
          ..sort(
            (a, b) => a.fullName.toLowerCase().compareTo(
              b.fullName.toLowerCase(),
            ),
          );
        final selectedValid =
            _selectedPortfolioClientId != null &&
                clients.any((c) => c.syncId == _selectedPortfolioClientId)
            ? _selectedPortfolioClientId
            : null;
        return DropdownButtonFormField<String>(
          key: const ValueKey('upload-portfolio-client'),
          initialValue: selectedValid ?? '',
          isExpanded: true,
          dropdownColor: InfernalColors.surface,
          decoration: const InputDecoration(
            labelText: 'Client (optional)',
            helperText:
                'Folders sort as Clients/<Name - ID>/<Type> or General/<Type>.',
          ),
          items: [
            const DropdownMenuItem(
              value: '',
              child: Text(
                'General (no client)',
                style: TextStyle(color: InfernalColors.textPrimary),
              ),
            ),
            for (final c in clients)
              DropdownMenuItem(
                value: c.syncId,
                child: Text(
                  c.fullName.isNotEmpty
                      ? '${c.fullName} · ${c.syncId.substring(0, c.syncId.length >= 8 ? 8 : c.syncId.length)}'
                      : c.syncId,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: InfernalColors.textPrimary),
                ),
              ),
          ],
          onChanged: _picking
              ? null
              : (value) {
                  setState(() {
                    _selectedPortfolioClientId =
                        (value == null || value.isEmpty) ? null : value;
                  });
                },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final entityLabel = _category.entityLabel;
    Stream<List<client_domain.Client>>? clientStream;
    if (_category == MediaCategory.portfolio) {
      try {
        clientStream = ref.watch(clientServiceProvider).watchClients();
      } catch (_) {
        clientStream = null;
      }
    }
    final status = ref.watch(mediaStorageStatusProvider).value;
    final portfolioStatus = ref.watch(portfolioStatusProvider).value;
    final portfolioProviders =
        portfolioStatus?.providers ?? const <PortfolioProviderConnection>[];
    final effectivePortfolioConnId = _resolvedPortfolioConnectionId(
      portfolioStatus,
    );
    final externalConnected = portfolioStatus?.connected == true;
    final portfolioBlocked =
        _category.requiresExternalProvider &&
        !externalConnected &&
        (status == null ||
            (status.portfolioExternalRequired &&
                !status.portfolioProviderConfigured));
    return Padding(
      padding: EdgeInsets.only(
        left: InfernalSpacing.md,
        right: InfernalSpacing.md,
        top: InfernalSpacing.md,
        bottom: MediaQuery.viewInsetsOf(context).bottom + InfernalSpacing.md,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'UPLOAD IMAGE',
              style: TextStyle(
                color: InfernalColors.blood,
                fontWeight: FontWeight.bold,
                letterSpacing: 2,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: InfernalSpacing.md),
            DropdownButtonFormField<MediaCategory>(
              key: const ValueKey('upload-category'),
              initialValue: _category,
              dropdownColor: InfernalColors.surface,
              decoration: const InputDecoration(labelText: 'Category'),
              items: [
                for (final category in MediaCategory.activeCategories)
                  DropdownMenuItem(
                    value: category,
                    child: Text(
                      category.label,
                      style: const TextStyle(color: InfernalColors.textPrimary),
                    ),
                  ),
              ],
              onChanged: _picking
                  ? null
                  : (value) {
                      if (value == null) return;
                      setState(() {
                        _category = value;
                        _error = null;
                      });
                    },
            ),
            if (_category != MediaCategory.portfolio) ...[
              const SizedBox(height: InfernalSpacing.md),
              TextField(
                key: const ValueKey('upload-entity-id'),
                controller: _entityController,
                enabled: !_picking,
                decoration: InputDecoration(
                  labelText: entityLabel,
                  helperText: _category.requiresEntityId
                      ? 'Required for ${_category.label.toLowerCase()}.'
                      : _category == MediaCategory.appointmentImage
                      ? 'Leave empty to upload now and tag to an appointment later.'
                      : 'Leave empty to file under your own artist ID.',
                ),
              ),
            ] else ...[
              if (portfolioProviders.length > 1) ...[
                const SizedBox(height: InfernalSpacing.md),
                DropdownButtonFormField<String>(
                  key: const ValueKey('upload-portfolio-provider'),
                  initialValue: effectivePortfolioConnId,
                  isExpanded: true,
                  dropdownColor: InfernalColors.surface,
                  decoration: const InputDecoration(
                    labelText: 'Save to provider',
                  ),
                  items: [
                    for (final provider in portfolioProviders)
                      DropdownMenuItem(
                        value: provider.id,
                        child: Text(
                          provider.isDefault
                              ? '${provider.displayLabel} (default)'
                              : provider.displayLabel,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: InfernalColors.textPrimary,
                          ),
                        ),
                      ),
                  ],
                  onChanged: _picking
                      ? null
                      : (value) {
                          if (value == null) return;
                          setState(() {
                            _selectedPortfolioConnId = value;
                            _error = null;
                          });
                        },
                ),
              ],
              if (externalConnected) ...[
                const SizedBox(height: InfernalSpacing.md),
                DropdownButtonFormField<String>(
                  key: const ValueKey('upload-portfolio-asset-type'),
                  initialValue: _selectedPortfolioAssetType,
                  dropdownColor: InfernalColors.surface,
                  decoration: const InputDecoration(
                    labelText: 'Drive folder type',
                    helperText:
                        'Sorts into Portfolio or Stencils inside the client or General folder.',
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'portfolio',
                      child: Text(
                        'Portfolio',
                        style: TextStyle(color: InfernalColors.textPrimary),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'stencil',
                      child: Text(
                        'Stencils',
                        style: TextStyle(color: InfernalColors.textPrimary),
                      ),
                    ),
                  ],
                  onChanged: _picking
                      ? null
                      : (value) {
                          if (value == null) return;
                          setState(() => _selectedPortfolioAssetType = value);
                        },
                ),
                const SizedBox(height: InfernalSpacing.md),
                _buildPortfolioClientPicker(clientStream),
              ],
            ],
            if (portfolioBlocked) ...[
              const SizedBox(height: InfernalSpacing.md),
              Container(
                key: const ValueKey('portfolio-external-required-notice'),
                padding: const EdgeInsets.all(InfernalSpacing.sm),
                decoration: BoxDecoration(
                  color: InfernalColors.warning.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: InfernalColors.warning.withValues(alpha: 0.5),
                  ),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.cloud_off_outlined,
                      color: InfernalColors.warning,
                      size: 18,
                    ),
                    SizedBox(width: InfernalSpacing.xs),
                    Expanded(
                      child: Text(
                        'Portfolio images require an external storage provider (Google Drive, OneDrive, or shop-owned S3-compatible storage). Platform R2 storage is disabled for portfolio images.',
                        style: TextStyle(
                          color: InfernalColors.textPrimary,
                          fontSize: 12,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: InfernalSpacing.md),
            Text(
              portfolioBlocked
                  ? 'External provider connections are not configured for this shop yet. Stencils can still be uploaded privately.'
                  : 'Images are resized and converted to WebP on this device. The best quality copy (up to 2560 px, max 15 MB) and a small grid thumbnail are stored privately for your shop.',
              style: const TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 12,
                height: 1.4,
              ),
            ),
            const SizedBox(height: InfernalSpacing.xs),
            const Text(
              'Offline? The image waits in the upload queue and retries automatically when the connection returns.',
              style: TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 12,
                height: 1.4,
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: InfernalSpacing.sm),
              Text(
                _error!,
                key: const ValueKey('upload-error'),
                style: const TextStyle(
                  color: InfernalColors.error,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: InfernalSpacing.md),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _picking
                      ? null
                      : () => Navigator.of(context).pop(),
                  child: const Text('CANCEL'),
                ),
                const SizedBox(width: InfernalSpacing.sm),
                ElevatedButton.icon(
                  key: const ValueKey('upload-pick-button'),
                  onPressed: (_picking || portfolioBlocked)
                      ? null
                      : _pickAndQueue,
                  icon: _picking
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.photo_library_outlined),
                  label: const Text('CHOOSE IMAGE'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

