import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/data/org_provider.dart';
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
    bool? publicInquiriesEnabled,
  }) async {
    final res = await Supabase.instance.client.rpc(
      'update_my_spot_profile',
      params: {
        'p_slug': slug?.trim().toLowerCase(),
        'p_public_bio': publicBio?.trim(),
        'p_public_hours': publicHours?.trim(),
        'p_public_contact_url': publicContactUrl?.trim(),
        'p_public_inquiries_enabled': ?publicInquiriesEnabled,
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

final spotInquiriesProvider =
    FutureProvider.autoDispose<List<SpotInquiry>>((ref) async {
  final orgId = ref.watch(orgIdProvider);
  if (isUnresolvedOrgId(orgId)) {
    return const [];
  }
  final res = await Supabase.instance.client
      .from('spot_inquiries')
      .select(
        'id, org_id, client_name, client_email, client_phone, placement, '
        'size_estimate, style, budget_range, preferred_dates, description, '
        'status, converted_quote_id, created_at',
      )
      .order('created_at', ascending: false)
      .limit(100);
  return (res as List)
      .whereType<Map>()
      .map((row) => SpotInquiry.fromJson(Map<String, dynamic>.from(row)))
      .toList();
});

class SpotInquiryActions {
  const SpotInquiryActions();

  Future<void> submitPublicInquiry({
    required String slug,
    required String clientName,
    required String clientEmail,
    String? clientPhone,
    required String placement,
    String? sizeEstimate,
    String? style,
    String? budgetRange,
    String? preferredDates,
    required String description,
    String? website,
  }) async {
    final res = await Supabase.instance.client.functions.invoke(
      'submit-spot-inquiry',
      body: {
        'slug': slug.trim().toLowerCase(),
        'clientName': clientName.trim(),
        'clientEmail': clientEmail.trim(),
        if ((clientPhone ?? '').trim().isNotEmpty)
          'clientPhone': clientPhone!.trim(),
        'placement': placement.trim(),
        if ((sizeEstimate ?? '').trim().isNotEmpty)
          'sizeEstimate': sizeEstimate!.trim(),
        if ((style ?? '').trim().isNotEmpty) 'style': style!.trim(),
        if ((budgetRange ?? '').trim().isNotEmpty)
          'budgetRange': budgetRange!.trim(),
        if ((preferredDates ?? '').trim().isNotEmpty)
          'preferredDates': preferredDates!.trim(),
        'description': description.trim(),
        if ((website ?? '').trim().isNotEmpty) 'website': website!.trim(),
      },
    );
    if (res.status < 200 || res.status >= 300) {
      final data = res.data;
      final msg = data is Map && data['error'] is String
          ? data['error'] as String
          : 'Could not submit inquiry right now.';
      throw Exception(msg);
    }
  }

  Future<void> updateStatus({
    required String inquiryId,
    required String status,
    String? convertedQuoteId,
  }) async {
    await Supabase.instance.client
        .from('spot_inquiries')
        .update({
          'status': status,
          if (convertedQuoteId != null && convertedQuoteId.trim().isNotEmpty)
            'converted_quote_id': convertedQuoteId.trim(),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', inquiryId);
  }
}

final spotInquiryActionsProvider = Provider<SpotInquiryActions>(
  (ref) => const SpotInquiryActions(),
);
