/// Standard tattoo studio supply categories used in inventory forms,
/// gallery filters, and parent-shop contractor supply policies.
const List<String> kInventoryCategories = [
  'Needles',
  'Ink',
  'Gloves',
  'Caps & Cups',
  'Barriers & Film',
  'Stencil & Prep',
  'Aftercare',
  'Machines & Power',
  'Cleaning & Sterilization',
  'Other',
];

/// Declares how much inventory the shop provides to artists & contractors.
enum InventorySupplyMode {
  full('full', 'Full inventory', 'Shop supplies all standard studio items.'),
  partial(
    'partial',
    'Selected only',
    'Shop supplies only the checked categories below.',
  ),
  none('none', 'Own supplies', 'Contractors bring their own supplies.');

  const InventorySupplyMode(this.dbValue, this.label, this.description);

  final String dbValue;
  final String label;
  final String description;

  static InventorySupplyMode parse(String? raw) {
    switch ((raw ?? '').trim().toLowerCase()) {
      case 'full':
        return InventorySupplyMode.full;
      case 'partial':
        return InventorySupplyMode.partial;
      default:
        return InventorySupplyMode.none;
    }
  }
}

/// Parent shop supply summary exposed safely to linked contractors/sub-shops.
class ParentInventorySupplyPolicy {
  const ParentInventorySupplyPolicy({
    required this.parentName,
    required this.mode,
    required this.suppliedCategories,
    this.notes,
  });

  final String parentName;
  final InventorySupplyMode mode;
  final List<String> suppliedCategories;
  final String? notes;

  factory ParentInventorySupplyPolicy.fromJson(Map<String, dynamic> json) {
    final rawCats = json['supplied_categories'];
    final rawNotes = json['supply_notes'] as String?;
    return ParentInventorySupplyPolicy(
      parentName: json['parent_name'] as String? ?? 'Host Shop',
      mode: InventorySupplyMode.parse(json['supply_mode'] as String?),
      suppliedCategories: rawCats is List
          ? rawCats.whereType<String>().where((c) => c.trim().isNotEmpty).toList()
          : const [],
      notes: rawNotes != null && rawNotes.trim().isNotEmpty
          ? rawNotes.trim()
          : null,
    );
  }
}

/// Supply policy payload returned by `get_inventory_supply_policy()`.
class InventorySupplyPolicyState {
  const InventorySupplyPolicyState({
    required this.orgId,
    required this.orgType,
    required this.canEdit,
    required this.mode,
    required this.suppliedCategories,
    this.notes,
    this.parentPolicy,
  });

  final String orgId;
  final String orgType;
  final bool canEdit;
  final InventorySupplyMode mode;
  final List<String> suppliedCategories;
  final String? notes;
  final ParentInventorySupplyPolicy? parentPolicy;

  factory InventorySupplyPolicyState.fromJson(Map<String, dynamic> json) {
    final rawCats = json['supplied_categories'];
    final rawNotes = json['supply_notes'] as String?;
    final rawParent = json['parent_policy'];
    return InventorySupplyPolicyState(
      orgId: json['org_id'] as String? ?? '',
      orgType: json['org_type'] as String? ?? 'shop',
      canEdit: json['can_edit'] == true,
      mode: InventorySupplyMode.parse(json['supply_mode'] as String?),
      suppliedCategories: rawCats is List
          ? rawCats.whereType<String>().where((c) => c.trim().isNotEmpty).toList()
          : const [],
      notes: rawNotes != null && rawNotes.trim().isNotEmpty
          ? rawNotes.trim()
          : null,
      parentPolicy: rawParent is Map
          ? ParentInventorySupplyPolicy.fromJson(
              Map<String, dynamic>.from(rawParent),
            )
          : null,
    );
  }
}
