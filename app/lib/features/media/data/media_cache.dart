import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/media_models.dart';

/// Keeps the last media list and small WebP thumbnails in SharedPreferences so
/// previously viewed media stays visible while the device is offline. Only
/// small previews are cached; originals are fetched on demand with a signed
/// URL.
class MediaCache {
  MediaCache({required SharedPreferences prefs, http.Client? client})
    : _prefs = prefs,
      _client = client ?? http.Client();

  final SharedPreferences _prefs;
  final http.Client _client;

  static const int _maxCachedItems = 120;
  static const int _maxThumbnailBytes = 512 * 1024;

  String _listKey(String orgId) => 'media_list_cache_v1_$orgId';

  String _thumbKey(String orgId, String mediaId) =>
      'media_thumb_cache_v1_${orgId}_$mediaId';

  List<MediaObject>? readList(String orgId) {
    final raw = _prefs.getString(_listKey(orgId));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      final items = <MediaObject>[];
      for (final entry in decoded) {
        if (entry is Map) {
          items.add(
            MediaObject.fromCacheJson(Map<String, dynamic>.from(entry)),
          );
        }
      }
      return items;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeList(String orgId, List<MediaObject> items) async {
    final trimmed = items.take(_maxCachedItems).toList();
    await _prefs.setString(
      _listKey(orgId),
      jsonEncode(trimmed.map((item) => item.toCacheJson()).toList()),
    );
  }

  /// Removes a deleted media item from the cached list and drops its cached
  /// thumbnail so it cannot reappear offline or stay on a shared device.
  Future<void> removeMedia(String orgId, String mediaId) async {
    try {
      await _prefs.remove(_thumbKey(orgId, mediaId));
      final items = readList(orgId);
      if (items == null) return;
      final kept = items.where((item) => item.id != mediaId).toList();
      if (kept.length != items.length) {
        await writeList(orgId, kept);
      }
    } catch (_) {
      // Cache cleanup is best effort; the delete itself already succeeded.
    }
  }

  Uint8List? readThumbnail(String orgId, String mediaId) {
    final raw = _prefs.getString(_thumbKey(orgId, mediaId));
    if (raw == null || raw.isEmpty) return null;
    try {
      return Uint8List.fromList(base64Decode(raw));
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeThumbnail(
    String orgId,
    String mediaId,
    Uint8List bytes,
  ) async {
    final key = _thumbKey(orgId, mediaId);
    try {
      if (_prefs.getString(key) == null) {
        // Keep the offline thumbnail cache bounded so it cannot fill the
        // local store. Oldest stored keys are evicted first.
        final existing = _prefs
            .getKeys()
            .where((k) => k.startsWith('media_thumb_cache_v1_'))
            .toList();
        var index = 0;
        while (existing.length - index >= _maxCachedItems &&
            index < existing.length) {
          await _prefs.remove(existing[index]);
          index++;
        }
      }
      await _prefs.setString(key, base64Encode(bytes));
    } catch (_) {
      // Cache writes are best effort; a full local store must not fail uploads.
    }
  }

  /// Returns a cached thumbnail when possible. Otherwise downloads it from the
  /// short-lived signed URL, caches it, and falls back to any stale cached copy
  /// if the network is unavailable.
  Future<Uint8List?> loadThumbnail({
    required String orgId,
    required String mediaId,
    String? signedUrl,
  }) async {
    final cached = readThumbnail(orgId, mediaId);
    if (cached != null) return cached;
    if (signedUrl == null || signedUrl.isEmpty) return null;
    try {
      final response = await _client
          .get(Uri.parse(signedUrl))
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200 &&
          response.bodyBytes.isNotEmpty &&
          response.bodyBytes.length <= _maxThumbnailBytes) {
        final bytes = Uint8List.fromList(response.bodyBytes);
        await _writeThumbnail(orgId, mediaId, bytes);
        return bytes;
      }
    } catch (_) {
      // Offline or failed download; the caller shows a placeholder.
    }
    return null;
  }

  /// Downloads original bytes from a signed URL (never cached). Returns null
  /// when the download fails.
  Future<Uint8List?> fetchSignedBytes(String signedUrl) async {
    try {
      final response = await _client
          .get(Uri.parse(signedUrl))
          .timeout(const Duration(seconds: 60));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        return Uint8List.fromList(response.bodyBytes);
      }
    } catch (_) {
      // The caller shows an offline/error message.
    }
    return null;
  }

  /// Removes all cached media lists and thumbnails for one organization.
  Future<void> clearForOrg(String orgId) async {
    final listKey = _listKey(orgId);
    final thumbPrefix = 'media_thumb_cache_v1_${orgId}_';
    final keysToRemove = _prefs
        .getKeys()
        .where((k) => k == listKey || k.startsWith(thumbPrefix))
        .toList();
    for (final key in keysToRemove) {
      await _prefs.remove(key);
    }
  }

  /// Removes every cached media list and thumbnail across all accounts (V-10).
  Future<void> clearAll() async {
    final keysToRemove = _prefs
        .getKeys()
        .where(
          (k) =>
              k.startsWith('media_list_cache_v1_') ||
              k.startsWith('media_thumb_cache_v1_'),
        )
        .toList();
    for (final key in keysToRemove) {
      await _prefs.remove(key);
    }
  }
}
