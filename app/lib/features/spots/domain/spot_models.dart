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
