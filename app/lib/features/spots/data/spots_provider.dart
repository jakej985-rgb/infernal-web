import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/spot_models.dart';

/// Narrow summary list of child sub-shops and independent contractors for the
/// current active parent shop admin. Zero child private data is exposed.
final myChildOrgsProvider =
    FutureProvider.autoDispose<List<ChildOrgSummary>>((ref) async {
  final res = await Supabase.instance.client.rpc('list_my_child_orgs');
  if (res is! List) return const [];
  return res
      .whereType<Map<String, dynamic>>()
      .map(ChildOrgSummary.fromJson)
      .toList();
});

/// Public read-only storefront profile for `/s/:slug`.
/// Returns `null` when the slug is invalid, missing, ADMIN, or inactive.
final publicSpotProfileProvider = FutureProvider.autoDispose
    .family<PublicSpotProfile?, String>((ref, rawSlug) async {
  final slug = rawSlug.trim().toLowerCase();
  if (!kSpotSlugPattern.hasMatch(slug)) return null;
  final res = await Supabase.instance.client.rpc(
    'get_public_spot_profile',
    params: {'p_slug': slug},
  );
  if (res is! List || res.isEmpty) return null;
  final first = res.first;
  if (first is! Map<String, dynamic>) return null;
  return PublicSpotProfile.fromJson(first);
});

class SpotsActions {
  const SpotsActions();

  Future<EditableSpotProfile?> fetchMySpotProfile() async {
    final res = await Supabase.instance.client.rpc('get_my_spot_profile');
    if (res is Map) {
      return EditableSpotProfile.fromJson(Map<String, dynamic>.from(res));
    }
    return null;
  }

  Future<EditableSpotProfile> updateMySpotProfile({
    String? slug,
    String? publicBio,
    String? publicHours,
    String? publicContactUrl,
  }) async {
    final res = await Supabase.instance.client.rpc(
      'update_my_spot_profile',
      params: {
        'p_slug': slug?.trim().toLowerCase(),
        'p_public_bio': publicBio?.trim(),
        'p_public_hours': publicHours?.trim(),
        'p_public_contact_url': publicContactUrl?.trim(),
      },
    );
    if (res is! Map) {
      throw Exception('Unexpected response updating public page.');
    }
    final data = Map<String, dynamic>.from(res);
    final status = data['status'] as String? ?? 'error';
    if (status != 'ok') {
      throw Exception(spotRpcErrorMessage(status, data['message'] as String?));
    }
    return EditableSpotProfile.fromJson(data);
  }
}

final spotsActionsProvider = Provider<SpotsActions>(
  (ref) => const SpotsActions(),
);

final mySpotProfileProvider =
    FutureProvider.autoDispose<EditableSpotProfile?>((ref) {
  return ref.read(spotsActionsProvider).fetchMySpotProfile();
});
