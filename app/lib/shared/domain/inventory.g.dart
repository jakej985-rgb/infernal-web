// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'inventory.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_InventoryItem _$InventoryItemFromJson(Map<String, dynamic> json) =>
    _InventoryItem(
      id: (json['id'] as num).toInt(),
      syncId: json['syncId'] as String? ?? '',
      name: json['name'] as String,
      category: json['category'] as String,
      subcategory: json['subcategory'] as String?,
      brand: json['brand'] as String?,
      attributes:
          (json['attributes'] as Map<String, dynamic>?)?.map(
            (k, e) => MapEntry(k, e as String),
          ) ??
          const {},
      suppliedBy: json['suppliedBy'] as String? ?? 'shop',
      lotNumber: json['lotNumber'] as String?,
      expiresAt: json['expiresAt'] == null
          ? null
          : DateTime.parse(json['expiresAt'] as String),
      unitCost: (json['unitCost'] as num?)?.toDouble(),
      notes: json['notes'] as String?,
      reorderUrl: json['reorderUrl'] as String?,
      stockQuantity: (json['stockQuantity'] as num).toDouble(),
      minimumQuantity: (json['minimumQuantity'] as num).toDouble(),
      unit: json['unit'] as String,
      supplier: json['supplier'] as String?,
      lastOrderedAt: json['lastOrderedAt'] == null
          ? null
          : DateTime.parse(json['lastOrderedAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      isDeleted: json['isDeleted'] as bool? ?? false,
    );

Map<String, dynamic> _$InventoryItemToJson(_InventoryItem instance) =>
    <String, dynamic>{
      'id': instance.id,
      'syncId': instance.syncId,
      'name': instance.name,
      'category': instance.category,
      'subcategory': instance.subcategory,
      'brand': instance.brand,
      'attributes': instance.attributes,
      'suppliedBy': instance.suppliedBy,
      'lotNumber': instance.lotNumber,
      'expiresAt': instance.expiresAt?.toIso8601String(),
      'unitCost': instance.unitCost,
      'notes': instance.notes,
      'reorderUrl': instance.reorderUrl,
      'stockQuantity': instance.stockQuantity,
      'minimumQuantity': instance.minimumQuantity,
      'unit': instance.unit,
      'supplier': instance.supplier,
      'lastOrderedAt': instance.lastOrderedAt?.toIso8601String(),
      'updatedAt': instance.updatedAt.toIso8601String(),
      'isDeleted': instance.isDeleted,
    };
