/// Standard tattoo & piercing studio supply categories used in inventory forms,
/// gallery filters, and parent-shop contractor supply policies.
/// (`Machines & Power` intentionally excluded per shop scope.)
const List<String> kInventoryCategories = [
  'Needles',
  'Ink',
  'Gloves',
  'Caps & Cups',
  'Barriers & Film',
  'Stencil & Prep',
  'Piercing Needles & Tools',
  'Piercing Jewelry',
  'Aftercare',
  'Cleaning & Sterilization',
  'Other',
];

/// Defines one structured attribute input slot inside `InventoryItem.attributes`.
class InventoryAttributeSpec {
  const InventoryAttributeSpec({
    required this.key,
    required this.label,
    this.hint,
    this.presets = const [],
  });

  final String key;
  final String label;
  final String? hint;
  final List<String> presets;
}

/// Subcategory presets & structured attribute slots for each category.
class InventoryCategorySpec {
  const InventoryCategorySpec({
    required this.subcategories,
    required this.attributes,
    this.emphasizeLotExpiry = false,
  });

  final List<String> subcategories;
  final List<InventoryAttributeSpec> attributes;
  final bool emphasizeLotExpiry;
}

const Map<String, InventoryCategorySpec> kInventoryCategorySpecs = {
  'Needles': InventoryCategorySpec(
    emphasizeLotExpiry: true,
    subcategories: [
      'Round Liner (RL)',
      'Round Shader (RS)',
      'Magnum (M1)',
      'Curved Magnum (CM / RM)',
      'Flat (F)',
      'Bugpin',
      'Cartridge',
      'Standard Bar',
    ],
    attributes: [
      InventoryAttributeSpec(
        key: 'size',
        label: 'Size / Configuration',
        hint: 'e.g. 1203RL, 1005RL, 1207CM',
      ),
      InventoryAttributeSpec(
        key: 'taper',
        label: 'Taper',
        presets: ['Short', 'Medium', 'Long', 'Extra Long'],
      ),
      InventoryAttributeSpec(
        key: 'gauge',
        label: 'Diameter / Gauge',
        presets: ['#08 / 0.25mm', '#10 / 0.30mm', '#12 / 0.35mm'],
      ),
      InventoryAttributeSpec(
        key: 'count',
        label: 'Count per Box',
        hint: 'e.g. 20, 50',
      ),
    ],
  ),
  'Ink': InventoryCategorySpec(
    emphasizeLotExpiry: true,
    subcategories: [
      'Black / Liner',
      'Greywash',
      'White',
      'Color',
      'Mixing Solution',
    ],
    attributes: [
      InventoryAttributeSpec(
        key: 'color',
        label: 'Color Name',
        hint: 'e.g. Triple Black, Crimson',
      ),
      InventoryAttributeSpec(
        key: 'color_family',
        label: 'Color Family',
        presets: [
          'Black',
          'Grey',
          'White',
          'Red',
          'Blue',
          'Green',
          'Yellow',
          'Orange',
          'Purple',
          'Brown',
        ],
      ),
      InventoryAttributeSpec(
        key: 'volume',
        label: 'Bottle Size',
        presets: ['0.5 oz', '1 oz', '2 oz', '4 oz', '8 oz'],
      ),
    ],
  ),
  'Gloves': InventoryCategorySpec(
    subcategories: ['Nitrile', 'Latex', 'Vinyl', 'Powder-Free'],
    attributes: [
      InventoryAttributeSpec(
        key: 'size',
        label: 'Size',
        presets: ['XS', 'S', 'M', 'L', 'XL', 'XXL'],
      ),
      InventoryAttributeSpec(
        key: 'color',
        label: 'Color',
        presets: ['Black', 'Blue', 'Purple', 'Clear'],
      ),
      InventoryAttributeSpec(
        key: 'count',
        label: 'Count per Box',
        hint: 'e.g. 100',
      ),
    ],
  ),
  'Caps & Cups': InventoryCategorySpec(
    subcategories: ['Ink Caps', 'Rinse Cups', 'Mixing Cups', 'Cup Trays'],
    attributes: [
      InventoryAttributeSpec(
        key: 'size',
        label: 'Size',
        presets: ['#7 / 8mm', '#9 / 11mm', '#12 / 14mm', '#15 / 17mm'],
      ),
      InventoryAttributeSpec(
        key: 'base_type',
        label: 'Base Type',
        presets: ['Flat Base', 'Standard', 'Weighted'],
      ),
    ],
  ),
  'Barriers & Film': InventoryCategorySpec(
    subcategories: [
      'Machine / Cord Covers',
      'Clip Cord Sleeves',
      'Dental Bibs',
      'Chair / Surface Barrier',
      'Grip Tape',
      'Barrier Film Roll',
    ],
    attributes: [
      InventoryAttributeSpec(
        key: 'size',
        label: 'Size / Dimensions',
        hint: 'e.g. 4"x6", 2"x5yd',
      ),
      InventoryAttributeSpec(key: 'color', label: 'Color'),
    ],
  ),
  'Stencil & Prep': InventoryCategorySpec(
    subcategories: [
      'Transfer Paper',
      'Stencil Solution',
      'Thermal Sheets',
      'Razors',
      'Alcohol / Prep Pads',
      'Antiseptic Swabs / Prep',
      'Markers / Pens',
      'Skin Prep',
    ],
    attributes: [
      InventoryAttributeSpec(
        key: 'size',
        label: 'Size / Count',
        hint: 'e.g. 8.5"x11", 4 oz, 100-pack',
      ),
      InventoryAttributeSpec(key: 'color', label: 'Color'),
    ],
  ),
  'Piercing Needles & Tools': InventoryCategorySpec(
    emphasizeLotExpiry: true,
    subcategories: [
      'Hollow Needles',
      'Blade Needles',
      'Cannula / Catheter',
      'Tapers / Insertion Pins',
      'Receiving Tubes',
      'Clamps / Forceps',
      'Hemostats / Pliers',
      'Ring Openers / Closers',
      'Ball Grabbers',
      'Corks',
      'Biopsy Punches',
      'Marking Pens / Calipers',
    ],
    attributes: [
      InventoryAttributeSpec(
        key: 'gauge',
        label: 'Gauge',
        presets: ['20G', '18G', '16G', '14G', '12G', '10G', '8G', '6G'],
      ),
      InventoryAttributeSpec(
        key: 'length',
        label: 'Length',
        hint: 'e.g. 2", 3", 6"',
      ),
      InventoryAttributeSpec(
        key: 'material',
        label: 'Material',
        presets: ['316L Steel', 'Titanium', 'Disposable', 'Silicone'],
      ),
      InventoryAttributeSpec(
        key: 'sterile',
        label: 'Packaging',
        presets: ['Pre-Sterilized', 'Bulk / Non-Sterile', 'Autoclavable'],
      ),
    ],
  ),
  'Piercing Jewelry': InventoryCategorySpec(
    emphasizeLotExpiry: true,
    subcategories: [
      'Labret / Flatback',
      'Straight Barbell',
      'Curved Barbell',
      'Circular Barbell (Horseshoe)',
      'Seamless / Clicker Ring',
      'Captive Bead Ring (CBR)',
      'Nostril Screw / L-Bend',
      'Dermal Anchor / Top',
      'Tunnels / Plugs',
      'Ends / Gems / Tops',
      'Posts / Shafts',
      'Retainers',
      'Belly / Navel Ring',
      'Industrial Barbell',
    ],
    attributes: [
      InventoryAttributeSpec(
        key: 'gauge',
        label: 'Gauge',
        presets: ['20G', '18G', '16G', '14G', '12G', '10G', '8G', '6G'],
      ),
      InventoryAttributeSpec(
        key: 'length_diameter',
        label: 'Length / Diameter',
        hint: 'e.g. 6mm, 8mm, 10mm, 5/16", 3/8"',
      ),
      InventoryAttributeSpec(
        key: 'material',
        label: 'Material',
        presets: [
          'ASTM F136 Titanium',
          '14k / 18k Gold',
          '316L Surgical Steel',
          'Niobium',
          'Glass',
          'Bioflex / Silicone',
        ],
      ),
      InventoryAttributeSpec(
        key: 'threading',
        label: 'Threading',
        presets: [
          'Threadless',
          'Internally Threaded',
          'Externally Threaded',
          'Hinged / Clicker',
          'Seamless',
        ],
      ),
      InventoryAttributeSpec(
        key: 'color_gem',
        label: 'Finish / Gem',
        hint: 'e.g. High Polish, Opal, CZ, Black PVD',
      ),
    ],
  ),
  'Aftercare': InventoryCategorySpec(
    emphasizeLotExpiry: true,
    subcategories: [
      'Second Skin / Film',
      'Saline Spray / Mist',
      'Piercing Discs / Cushions',
      'Ointment / Balm',
      'Soap / Cleanser',
      'Lotion',
      'Wraps / Pads',
      'Aftercare Kits',
    ],
    attributes: [
      InventoryAttributeSpec(
        key: 'size',
        label: 'Size / Volume',
        hint: 'e.g. 2 oz, 4"x6", 5 yd roll',
      ),
      InventoryAttributeSpec(
        key: 'form',
        label: 'Form',
        presets: ['Roll', 'Sheet', 'Tube', 'Bottle', 'Mist', 'Packet'],
      ),
    ],
  ),
  'Cleaning & Sterilization': InventoryCategorySpec(
    emphasizeLotExpiry: true,
    subcategories: [
      'Green Soap',
      'Surface Disinfectant',
      'Distilled Water',
      'Saline Solution',
      'Sharps Container',
      'Autoclave Pouches',
      'Spore Test Strips',
      'Autoclave Indicator Tape',
      'Enzyme / Ultrasonic',
      'Jewelry Ultrasonic / Baths',
      'Wash Bottles',
    ],
    attributes: [
      InventoryAttributeSpec(
        key: 'size',
        label: 'Size / Volume',
        presets: ['16 oz', '32 oz', '1 gal', '2 qt'],
      ),
      InventoryAttributeSpec(
        key: 'concentration',
        label: 'Concentration / Scent',
      ),
    ],
  ),
  'Other': InventoryCategorySpec(
    subcategories: [],
    attributes: [
      InventoryAttributeSpec(
        key: 'size',
        label: 'Size / Spec',
        hint: 'Optional detail',
      ),
    ],
  ),
};

InventoryCategorySpec categorySpecFor(String category) {
  final target = category.trim().toLowerCase();
  for (final entry in kInventoryCategorySpecs.entries) {
    if (entry.key.toLowerCase() == target) return entry.value;
  }
  return kInventoryCategorySpecs['Other']!;
}

/// Validates an optional reorder URL (strictly `https://` when provided).
final RegExp kInventoryReorderUrlPattern = RegExp(
  r'^https://[A-Za-z0-9][A-Za-z0-9.-]*\.[A-Za-z]{2,}(/.*)?$',
);

/// Builds concise spec chips/strings for inventory cards (e.g. `Kwadron · 1203RL · Long`).
String formatInventorySpecSummary({
  String? brand,
  String? subcategory,
  Map<String, String> attributes = const {},
}) {
  final parts = <String>[
    if (brand != null && brand.trim().isNotEmpty) brand.trim(),
    if (subcategory != null && subcategory.trim().isNotEmpty) subcategory.trim(),
    for (final key in [
      'size',
      'gauge',
      'length',
      'length_diameter',
      'material',
      'threading',
      'color',
      'color_gem',
      'volume',
      'taper',
      'form',
      'sterile',
    ])
      if ((attributes[key] ?? '').trim().isNotEmpty) attributes[key]!.trim(),
  ];
  return parts.join(' · ');
}

/// Returns true when [expiresAt] is already past or within [withinDays].
bool isExpiringSoon(DateTime? expiresAt, {int withinDays = 30, DateTime? now}) {
  if (expiresAt == null) return false;
  final ref = now ?? DateTime.now();
  final today = DateTime(ref.year, ref.month, ref.day);
  final expDay = DateTime(expiresAt.year, expiresAt.month, expiresAt.day);
  return expDay.difference(today).inDays <= withinDays;
}

/// Returns true when [expiresAt] is strictly before today.
bool isExpiredDate(DateTime? expiresAt, {DateTime? now}) {
  if (expiresAt == null) return false;
  final ref = now ?? DateTime.now();
  final today = DateTime(ref.year, ref.month, ref.day);
  final expDay = DateTime(expiresAt.year, expiresAt.month, expiresAt.day);
  return expDay.isBefore(today);
}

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

/// Read-only host-shop supply summary returned by `get_host_shop_shared_supplies()`.
/// Contains zero private pricing, supplier, lot, or exact quantity fields.
class HostSharedSupplyItem {
  const HostSharedSupplyItem({
    required this.id,
    required this.name,
    required this.category,
    this.subcategory,
    this.brand,
    this.attributes = const {},
    this.unit = 'pcs',
    this.inStock = false,
    this.lowStock = false,
  });

  final String id;
  final String name;
  final String category;
  final String? subcategory;
  final String? brand;
  final Map<String, String> attributes;
  final String unit;
  final bool inStock;
  final bool lowStock;

  factory HostSharedSupplyItem.fromJson(Map<String, dynamic> json) {
    final rawAttrs = json['attributes'];
    final attrs = <String, String>{};
    if (rawAttrs is Map) {
      for (final entry in rawAttrs.entries) {
        final v = entry.value?.toString().trim() ?? '';
        if (v.isNotEmpty) attrs[entry.key.toString()] = v;
      }
    }
    return HostSharedSupplyItem(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      category: json['category'] as String? ?? 'Other',
      subcategory: (json['subcategory'] as String?)?.trim().isNotEmpty == true
          ? (json['subcategory'] as String).trim()
          : null,
      brand: (json['brand'] as String?)?.trim().isNotEmpty == true
          ? (json['brand'] as String).trim()
          : null,
      attributes: attrs,
      unit: json['unit'] as String? ?? 'pcs',
      inStock: json['in_stock'] == true,
      lowStock: json['low_stock'] == true,
    );
  }
}

/// Parses `supplied_subcategories` JSON object into a clean map of
/// category -> non-empty list of subcategory names.
Map<String, List<String>> parseSuppliedSubcategories(dynamic raw) {
  if (raw is! Map) return const {};
  final result = <String, List<String>>{};
  for (final entry in raw.entries) {
    final key = entry.key.toString().trim();
    if (key.isEmpty || entry.value is! List) continue;
    final subs = (entry.value as List)
        .whereType<String>()
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    if (subs.isNotEmpty) {
      result[key] = subs;
    }
  }
  return result;
}

/// Formats supplied categories for compact policy summaries (e.g.
/// `Ink (Black / Liner, Greywash), Gloves`).
String formatSuppliedCategoriesSummary(
  List<String> categories,
  Map<String, List<String>> subcategories,
) {
  return categories.map((cat) {
    final lower = cat.trim().toLowerCase();
    List<String>? restricted;
    for (final entry in subcategories.entries) {
      if (entry.key.trim().toLowerCase() == lower && entry.value.isNotEmpty) {
        restricted = entry.value;
        break;
      }
    }
    return restricted == null ? cat : '$cat (${restricted.join(', ')})';
  }).join(', ');
}

/// Parent shop supply summary exposed safely to linked contractors/sub-shops.
class ParentInventorySupplyPolicy {
  const ParentInventorySupplyPolicy({
    required this.parentName,
    required this.mode,
    required this.suppliedCategories,
    this.suppliedSubcategories = const {},
    this.notes,
  });

  final String parentName;
  final InventorySupplyMode mode;
  final List<String> suppliedCategories;
  final Map<String, List<String>> suppliedSubcategories;
  final String? notes;

  /// Returns the restricted subcategory list for [category], or null if all
  /// subcategories in [category] are supplied (or category isn't restricted).
  List<String>? restrictedSubcategoriesFor(String category) {
    final lower = category.trim().toLowerCase();
    for (final entry in suppliedSubcategories.entries) {
      if (entry.key.trim().toLowerCase() == lower && entry.value.isNotEmpty) {
        return entry.value;
      }
    }
    return null;
  }

  bool coversCategory(String category) {
    if (mode == InventorySupplyMode.full) return true;
    if (mode == InventorySupplyMode.none) return false;
    final lower = category.trim().toLowerCase();
    return suppliedCategories.any((c) => c.trim().toLowerCase() == lower);
  }

  bool coversItem(String category, String? subcategory) {
    if (!coversCategory(category)) return false;
    if (mode != InventorySupplyMode.partial) return true;
    final restricted = restrictedSubcategoriesFor(category);
    if (restricted == null) return true;
    final sub = (subcategory ?? '').trim().toLowerCase();
    if (sub.isEmpty) return false;
    return restricted.any((s) => s.trim().toLowerCase() == sub);
  }

  /// Preset subcategories inside a covered category that are NOT supplied.
  List<String> uncoveredSubcategoriesFor(String category) {
    if (mode != InventorySupplyMode.partial || !coversCategory(category)) {
      return const [];
    }
    final restricted = restrictedSubcategoriesFor(category);
    if (restricted == null) return const [];
    final allowed = restricted.map((s) => s.trim().toLowerCase()).toSet();
    return categorySpecFor(category).subcategories
        .where((s) => !allowed.contains(s.trim().toLowerCase()))
        .toList();
  }

  factory ParentInventorySupplyPolicy.fromJson(Map<String, dynamic> json) {
    final rawCats = json['supplied_categories'];
    final rawNotes = json['supply_notes'] as String?;
    return ParentInventorySupplyPolicy(
      parentName: json['parent_name'] as String? ?? 'Host Shop',
      mode: InventorySupplyMode.parse(json['supply_mode'] as String?),
      suppliedCategories: rawCats is List
          ? rawCats
                .whereType<String>()
                .where((c) => c.trim().isNotEmpty)
                .toList()
          : const [],
      suppliedSubcategories: parseSuppliedSubcategories(
        json['supplied_subcategories'],
      ),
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
    this.suppliedSubcategories = const {},
    this.notes,
    this.parentPolicy,
  });

  final String orgId;
  final String orgType;
  final bool canEdit;
  final InventorySupplyMode mode;
  final List<String> suppliedCategories;
  final Map<String, List<String>> suppliedSubcategories;
  final String? notes;
  final ParentInventorySupplyPolicy? parentPolicy;

  bool get isChildSpot => parentPolicy != null;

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
          ? rawCats
                .whereType<String>()
                .where((c) => c.trim().isNotEmpty)
                .toList()
          : const [],
      suppliedSubcategories: parseSuppliedSubcategories(
        json['supplied_subcategories'],
      ),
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
