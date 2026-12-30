import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/spot_models.dart';

final _slugPattern = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');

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
  if (!_slugPattern.hasMatch(slug)) return null;
  final res = await Supabase.instance.client.rpc(
    'get_public_spot_profile',
    params: {'p_slug': slug},
  );
  if (res is! List || res.isEmpty) return null;
  final first = res.first;
  if (first is! Map<String, dynamic>) return null;
  return PublicSpotProfile.fromJson(first);
});
