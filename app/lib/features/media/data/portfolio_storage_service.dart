import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../shared/data/org_provider.dart';
import '../../../shared/domain/enums.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../domain/portfolio_models.dart';

/// Injectable Edge Function bridge for `portfolio-storage` and `portfolio-oauth`.
abstract class PortfolioEdgeApi {
  Future<Map<String, dynamic>> invoke(
    String action,
    Map<String, dynamic> body,
  );

  Future<String> startOAuth({
    required String provider,
    required String orgId,
    required String redirectUrl,
  });
}

class SupabasePortfolioEdgeApi implements PortfolioEdgeApi {
  const SupabasePortfolioEdgeApi();

  @override
  Future<Map<String, dynamic>> invoke(
    String action,
    Map<String, dynamic> body,
  ) async {
    final res = await sb.Supabase.instance.client.functions.invoke(
      'portfolio-storage',
      body: {'action': action, ...body},
    );
    final data = res.data;
    if (data is Map<String, dynamic>) {
      if (res.status >= 400) {
        throw Exception(data['error'] ?? 'Portfolio storage request failed.');
      }
      return data;
    }
    if (res.status >= 400) {
      throw Exception('Portfolio storage request failed (${res.status}).');
    }
    return const {'status': 'ok'};
  }

  @override
  Future<String> startOAuth({
    required String provider,
    required String orgId,
    required String redirectUrl,
  }) async {
    final res = await sb.Supabase.instance.client.functions.invoke(
      'portfolio-oauth',
      body: {
        'provider': provider,
        'orgId': orgId,
        'redirectUrl': redirectUrl,
      },
    );
    final data = res.data;
    if (res.status >= 400 || data is! Map<String, dynamic>) {
      final msg = data is Map ? data['error'] : null;
      throw Exception(msg ?? 'Could not start portfolio OAuth.');
    }
    final authUrl = data['authUrl'];
    if (authUrl is! String || authUrl.isEmpty) {
      throw Exception('OAuth authorization URL was missing.');
    }
    return authUrl;
  }
}

class PortfolioStorageService {
  const PortfolioStorageService({required this.api});

  final PortfolioEdgeApi api;

  Future<PortfolioStatus> status() async {
    final json = await api.invoke('status', const {});
    return PortfolioStatus.fromJson(json);
  }

  Future<PortfolioStatus> refreshQuota({String? connectionId}) async {
    final json = await api.invoke('refresh-quota', {
      'connectionId': ?connectionId,
    });
    return PortfolioStatus.fromJson(json);
  }

  Future<String> testS3({
    required String endpoint,
    required String region,
    required String bucket,
    required String prefix,
    required String accessKeyId,
    required String secretAccessKey,
  }) async {
    final json = await api.invoke('test-s3', {
      'endpoint': endpoint.trim(),
      'region': region.trim(),
      'bucket': bucket.trim(),
      'prefix': prefix.trim(),
      'accessKeyId': accessKeyId.trim(),
      'secretAccessKey': secretAccessKey.trim(),
    });
    return json['accountLabel'] as String? ?? bucket.trim();
  }

  Future<PortfolioStatus> connectS3({
    required String endpoint,
    required String region,
    required String bucket,
    required String prefix,
    required String accessKeyId,
    required String secretAccessKey,
    bool setDefault = false,
  }) async {
    final json = await api.invoke('connect-s3', {
      'endpoint': endpoint.trim(),
      'region': region.trim(),
      'bucket': bucket.trim(),
      'prefix': prefix.trim(),
      'accessKeyId': accessKeyId.trim(),
      'secretAccessKey': secretAccessKey.trim(),
      'setDefault': setDefault,
    });
    return PortfolioStatus.fromJson(json);
  }

  Future<PortfolioStatus> setDefault(String connectionId) async {
    final json = await api.invoke('set-default', {
      'connectionId': connectionId,
    });
    return PortfolioStatus.fromJson(json);
  }

  Future<String> testConnection({String? connectionId}) async {
    final json = await api.invoke('test-connection', {
      'connectionId': ?connectionId,
    });
    return json['accountLabel'] as String? ?? 'Connected provider';
  }

  Future<PortfolioStatus> disconnect({String? connectionId}) async {
    final json = await api.invoke('disconnect', {
      'connectionId': ?connectionId,
    });
    return PortfolioStatus.fromJson(json);
  }

  Future<List<PortfolioItem>> listItems({
    int limit = 100,
    int offset = 0,
    String? connectionId,
    String? clientId,
    String? assetType,
  }) async {
    final json = await api.invoke('list', {
      'limit': limit,
      'offset': offset,
      'connectionId': ?connectionId,
      'clientId': ?clientId,
      'assetType': ?assetType,
    });
    final raw = json['items'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(PortfolioItem.fromJson)
        .toList();
  }

  Future<PortfolioItem> uploadImage({
    required Uint8List bytes,
    required String filename,
    String? title,
    String? connectionId,
    String? clientId,
    String assetType = 'portfolio',
  }) async {
    final json = await api.invoke('upload', {
      'filename': filename,
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      'connectionId': ?connectionId,
      if (clientId != null && clientId.trim().isNotEmpty)
        'clientId': clientId.trim(),
      'assetType': assetType == 'stencil' ? 'stencil' : 'portfolio',
      'dataBase64': base64Encode(bytes),
    });
    return PortfolioItem.fromJson(json['item'] as Map<String, dynamic>);
  }

  Future<Uint8List> loadImageBytes(String itemId) async {
    final json = await api.invoke('get-image', {'itemId': itemId});
    final b64 = json['dataBase64'] as String? ?? '';
    return base64Decode(b64);
  }

  Future<void> deleteItem(String itemId) async {
    await api.invoke('delete', {'itemId': itemId});
  }

  Future<String> startOAuth({
    required String provider,
    required String orgId,
    required String redirectUrl,
  }) => api.startOAuth(
    provider: provider,
    orgId: orgId,
    redirectUrl: redirectUrl,
  );
}

final portfolioEdgeApiProvider = Provider<PortfolioEdgeApi>(
  (ref) => const SupabasePortfolioEdgeApi(),
);

final portfolioStorageServiceProvider = Provider<PortfolioStorageService>((
  ref,
) {
  ref.watch(orgIdProvider);
  return PortfolioStorageService(api: ref.watch(portfolioEdgeApiProvider));
});

/// True only for active platform super-admins (`su`), who are blocked from
/// shop-level external portfolio storage to enforce tenant boundaries.
final portfolioIsSuperAdminProvider = Provider<bool>((ref) {
  final auth = ref.watch(authServiceProvider).value;
  return auth?.maybeWhen(
        authenticated: (user) => user.role == UserRole.su,
        orElse: () => false,
      ) ??
      false;
});

final portfolioStatusProvider = FutureProvider.autoDispose<PortfolioStatus>((
  ref,
) async {
  final orgId = ref.watch(orgIdProvider);
  if (isUnresolvedOrgId(orgId) || ref.watch(portfolioIsSuperAdminProvider)) {
    return PortfolioStatus.disconnected;
  }
  return ref.watch(portfolioStorageServiceProvider).status();
});

final portfolioItemsProvider =
    FutureProvider.autoDispose<List<PortfolioItem>>((ref) async {
      final orgId = ref.watch(orgIdProvider);
      if (isUnresolvedOrgId(orgId) ||
          ref.watch(portfolioIsSuperAdminProvider)) {
        return const [];
      }
      final status = await ref.watch(portfolioStatusProvider.future);
      if (!status.connected) return const [];
      return ref.watch(portfolioStorageServiceProvider).listItems();
    });

final portfolioImageBytesProvider = FutureProvider.autoDispose
    .family<Uint8List, String>((ref, itemId) async {
      ref.watch(orgIdProvider);
      return ref.watch(portfolioStorageServiceProvider).loadImageBytes(itemId);
    });
