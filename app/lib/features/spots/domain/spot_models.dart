/// Summary row returned by `public.list_my_child_orgs()` for active parent shop admins.
/// Contains zero private client, document, ID scan, or drive data.
class ChildOrgSummary {
  const ChildOrgSummary({
    required this.id,
    required this.name,
    required this.orgType,
    required this.status,
    this.slug,
    this.createdAt,
  });

  final String id;
  final String name;
  final String orgType;
  final String status;
  final String? slug;
  final DateTime? createdAt;

  bool get isContractor => orgType == 'contractor';
  bool get isActive => status == 'active';

  String get typeLabel => switch (orgType) {
    'contractor' => 'Contractor',
    'sub_shop' => 'Sub-Shop',
    _ => 'Shop',
  };

  factory ChildOrgSummary.fromJson(Map<String, dynamic> json) {
    final rawCreated = json['created_at'];
    return ChildOrgSummary(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      orgType: json['org_type'] as String? ?? 'sub_shop',
      status: json['status'] as String? ?? 'active',
      slug: (json['slug'] as String?)?.trim().isNotEmpty == true
          ? (json['slug'] as String).trim()
          : null,
      createdAt: rawCreated is String ? DateTime.tryParse(rawCreated) : null,
    );
  }
}

/// Public read-only storefront profile returned by `public.get_public_spot_profile(p_slug)`.
/// Only populated for `status = 'active'` non-ADMIN organizations.
class PublicSpotProfile {
  const PublicSpotProfile({
    required this.slug,
    required this.displayName,
    required this.orgType,
    this.parentName,
    this.accentColor,
    this.publicBio,
    this.publicHours,
    this.publicContactUrl,
  });

  final String slug;
  final String displayName;
  final String orgType;
  final String? parentName;
  final String? accentColor;
  final String? publicBio;
  final String? publicHours;
  final String? publicContactUrl;

  String get typeLabel => switch (orgType) {
    'contractor' => 'INDEPENDENT CONTRACTOR',
    'sub_shop' => 'SUB-SHOP',
    _ => 'STUDIO',
  };

  String? get safeContactUrl {
    final raw = publicContactUrl?.trim();
    if (raw == null || raw.isEmpty) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty) {
      return null;
    }
    return raw;
  }

  factory PublicSpotProfile.fromJson(Map<String, dynamic> json) {
    return PublicSpotProfile(
      slug: json['slug'] as String? ?? '',
      displayName: json['display_name'] as String? ?? '',
      orgType: json['org_type'] as String? ?? 'shop',
      parentName: (json['parent_name'] as String?)?.trim().isNotEmpty == true
          ? (json['parent_name'] as String).trim()
          : null,
      accentColor: json['accent_color'] as String?,
      publicBio: (json['public_bio'] as String?)?.trim().isNotEmpty == true
          ? (json['public_bio'] as String).trim()
          : null,
      publicHours: (json['public_hours'] as String?)?.trim().isNotEmpty == true
          ? (json['public_hours'] as String).trim()
          : null,
      publicContactUrl:
          (json['public_contact_url'] as String?)?.trim().isNotEmpty == true
              ? (json['public_contact_url'] as String).trim()
              : null,
    );
  }
}

final RegExp kSpotSlugPattern = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
final RegExp kSpotContactUrlPattern = RegExp(
  r'^https://[A-Za-z0-9][A-Za-z0-9.-]*\.[A-Za-z]{2,}(/.*)?$',
);
final RegExp kSpotIdPattern = RegExp(r'^[a-z0-9][a-z0-9_-]{1,62}$');

/// Editable public storefront profile returned by `get_my_spot_profile()`.
class EditableSpotProfile {
  const EditableSpotProfile({
    required this.orgId,
    required this.orgType,
    this.slug,
    this.publicBio,
    this.publicHours,
    this.publicContactUrl,
  });

  final String orgId;
  final String orgType;
  final String? slug;
  final String? publicBio;
  final String? publicHours;
  final String? publicContactUrl;

  factory EditableSpotProfile.fromJson(Map<String, dynamic> json) {
    String? opt(String key) {
      final raw = json[key];
      if (raw is String && raw.trim().isNotEmpty) return raw.trim();
      return null;
    }

    return EditableSpotProfile(
      orgId: json['org_id'] as String? ?? '',
      orgType: json['org_type'] as String? ?? 'shop',
      slug: opt('slug'),
      publicBio: opt('public_bio'),
      publicHours: opt('public_hours'),
      publicContactUrl: opt('public_contact_url'),
    );
  }
}

/// Maps RPC rejection codes from `update_my_spot_profile` / `platform_create_child_spot`
/// to readable messages for the UI.
String spotRpcErrorMessage(String status, [String? fallback]) => switch (status) {
  'invalid_slug' => 'Slug must be lowercase letters, numbers, and hyphens only (no leading/trailing hyphen).',
  'slug_taken' => 'That public URL slug is already in use by another studio or spot.',
  'bio_too_long' => 'Bio must be 500 characters or fewer.',
  'hours_too_long' => 'Hours must be 200 characters or fewer.',
  'invalid_contact_url' => 'Contact URL must start with https:// and include a valid domain.',
  'organization_inactive' => 'Inactive organizations cannot edit public pages.',
  'invalid_spot_id' => 'Spot ID must be 2-63 lowercase letters, numbers, dashes, or underscores.',
  'invalid_name' => 'Name is required (max 100 characters).',
  'invalid_org_type' => 'Type must be Sub-Shop or Contractor.',
  'id_or_slug_taken' => 'That Spot ID or public slug is already taken.',
  'parent_inactive' => 'Parent shop must be active before creating child spots.',
  'quota_reached' => fallback ?? 'Active spot cap reached.',
  'forbidden' || 'unauthorized' => 'You do not have permission for this action.',
  _ => fallback ?? 'Could not save changes ($status).',
};
