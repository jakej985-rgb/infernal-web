import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/data/org_provider.dart';
import '../../../shared/util/shared_prefs_provider.dart';
import '../domain/media_models.dart';
import 'media_cache.dart';
import 'media_edge_api.dart';
import 'media_storage_service.dart';
import 'upload_queue_controller.dart';
import 'upload_queue_store.dart';
import 'upload_queue_store_factory.dart';

/// Transport to the `media-storage` Edge Function.
final mediaEdgeApiProvider = Provider<MediaEdgeApi>(
  (ref) => const SupabaseMediaEdgeApi(),
);

/// Provider-agnostic media storage service. The concrete provider (Cloudflare
/// R2 today, S3-compatible or future providers later) is resolved from the
/// organization's server-side configuration.
final mediaStorageServiceProvider = Provider<MediaStorageService>((ref) {
  ref.watch(orgIdProvider);
  return MediaStorageService(api: ref.watch(mediaEdgeApiProvider));
});

/// Offline cache for media metadata and small thumbnails.
final mediaCacheProvider = Provider<MediaCache>(
  (ref) => MediaCache(prefs: ref.watch(sharedPreferencesProvider)),
);

/// Current storage quota/usage for the signed-in user's organization.
final mediaStorageStatusProvider = FutureProvider.autoDispose<StorageStatus>((
  ref,
) {
  ref.watch(orgIdProvider);
  final service = ref.watch(mediaStorageServiceProvider);
  // Keep loaded status alive briefly across widget rebuilds/route transitions
  // so `/media` does not spam duplicate `media-storage` calls.
  final link = ref.keepAlive();
  ref.onDispose(link.close);
  return service.storageStatus();
});

/// Number of media items fetched per gallery page.
final mediaGalleryPageSizeProvider = Provider<int>((ref) => 50);

/// State of the paginated media gallery for one category filter.
class MediaGalleryState {
  final List<MediaObject> items;

  /// Raw rows already fetched from the server. This is used as the next
  /// offset instead of [items.length], because duplicate IDs are filtered out
  /// after a concurrent insert and would otherwise make the offset repeat.
  final int nextOffset;

  /// True when another page can be loaded.
  final bool hasMore;

  /// True while the next page is being fetched.
  final bool loadingMore;

  /// Error from the last "load more" attempt, shown inline with a retry
  /// button. The already loaded items stay visible.
  final String? loadMoreError;

  /// True when [items] came from the offline cache.
  final bool fromCache;

  const MediaGalleryState({
    this.items = const [],
    this.nextOffset = 0,
    this.hasMore = false,
    this.loadingMore = false,
    this.loadMoreError,
    this.fromCache = false,
  });

  MediaGalleryState copyWith({
    List<MediaObject>? items,
    int? nextOffset,
    bool? hasMore,
    bool? loadingMore,
    Object? loadMoreError = _unset,
    bool? fromCache,
  }) {
    return MediaGalleryState(
      items: items ?? this.items,
      nextOffset: nextOffset ?? this.nextOffset,
      hasMore: hasMore ?? this.hasMore,
      loadingMore: loadingMore ?? this.loadingMore,
      loadMoreError: identical(loadMoreError, _unset)
          ? this.loadMoreError
          : loadMoreError as String?,
      fromCache: fromCache ?? this.fromCache,
    );
  }
}

const Object _unset = Object();

/// Paginated media gallery. The first page falls back to the last cached list
/// when the device is offline; extra pages are fetched on demand with
/// `offset` so a shop with thousands of images does not load everything at
/// once.
class MediaGalleryController extends AsyncNotifier<MediaGalleryState> {
  MediaGalleryController(this.category);

  /// Category filter for this gallery instance; null shows every category.
  final MediaCategory? category;

  @override
  Future<MediaGalleryState> build() async {
    final orgId = ref.watch(orgIdProvider);
    final service = ref.watch(mediaStorageServiceProvider);
    final cache = ref.watch(mediaCacheProvider);
    final pageSize = ref.watch(mediaGalleryPageSizeProvider);
    try {
      final items = await service.listMedia(
        limit: pageSize,
        offset: 0,
        category: category,
      );
      if (category == null) {
        await cache.writeList(orgId, items);
      }
      return MediaGalleryState(
        items: items,
        nextOffset: items.length,
        hasMore: items.length >= pageSize,
      );
    } on StorageException catch (error) {
      final cached = cache.readList(orgId);
      final useCache =
          cached != null &&
          (error.isNetworkError ||
              error.code == 'provider_unavailable' ||
              error.code == 'storage_unavailable' ||
              error.code == 'server_error' ||
              error.code == 'network_error');
      if (useCache) {
        final filtered = category == null
            ? cached
            : cached.where((item) => item.mediaCategory == category).toList();
        return MediaGalleryState(items: filtered, fromCache: true);
      }
      rethrow;
    }
  }

  /// Loads the next page and appends new items. Never throws; a failure is
  /// stored in [MediaGalleryState.loadMoreError] so loaded items stay shown.
  Future<void> loadMore() async {
    final current = state.value;
    if (current == null ||
        current.loadingMore ||
        !current.hasMore ||
        current.fromCache) {
      return;
    }
    state = AsyncData(current.copyWith(loadingMore: true, loadMoreError: null));
    try {
      final service = ref.read(mediaStorageServiceProvider);
      final cache = ref.read(mediaCacheProvider);
      final orgId = ref.read(orgIdProvider);
      final pageSize = ref.read(mediaGalleryPageSizeProvider);
      final next = await service.listMedia(
        limit: pageSize,
        offset: current.nextOffset,
        category: category,
      );
      if (!ref.mounted) return;
      final latest = state.value ?? current;
      final known = {for (final item in latest.items) item.id};
      final merged = [
        ...latest.items,
        ...next.where((item) => !known.contains(item.id)),
      ];
      if (category == null) {
        await cache.writeList(orgId, merged);
      }
      state = AsyncData(
        latest.copyWith(
          items: List.unmodifiable(merged),
          nextOffset: latest.nextOffset + next.length,
          hasMore: next.length >= pageSize,
          loadingMore: false,
          loadMoreError: null,
        ),
      );
    } on StorageException catch (error) {
      if (!ref.mounted) return;
      final latest = state.value ?? current;
      state = AsyncData(
        latest.copyWith(loadingMore: false, loadMoreError: error.message),
      );
    } catch (error) {
      if (!ref.mounted) return;
      final latest = state.value ?? current;
      state = AsyncData(
        latest.copyWith(
          loadingMore: false,
          loadMoreError:
              'Could not load more media: ${error.toString().replaceAll(RegExp(r"\?[^\s]+"), "?[REDACTED]")}',
        ),
      );
    }
  }
}

/// Media list for the gallery, filtered by category and loaded page by page.
final mediaListProvider =
    AsyncNotifierProvider.family<
      MediaGalleryController,
      MediaGalleryState,
      MediaCategory?
    >(MediaGalleryController.new);

/// Local persistence for the offline upload queue: IndexedDB on Flutter Web
/// and private binary files on Android, iOS and desktop.
final uploadQueueStoreProvider = Provider<UploadQueueStore>(
  (ref) => LazyDefaultUploadQueueStore(),
);

/// Offline upload queue. Kept alive once opened so retries continue while the
/// user moves through the app.
final uploadQueueProvider =
    AsyncNotifierProvider<UploadQueueController, UploadQueueState>(
      UploadQueueController.new,
    );
