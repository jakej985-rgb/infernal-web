import 'dart:async';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import 'package:uuid/uuid.dart' as uuid;

import '../../cache/id_mapper.dart';
import '../../data/org_provider.dart';
import '../../domain/inventory.dart' as domain;

part 'inventory_service.g.dart';

@riverpod
InventoryService inventoryService(Ref ref) {
  ref.watch(orgIdProvider);
  return InventoryService(ref);
}

class InventoryService {
  final Ref _ref;
  InventoryService(this._ref);

  IdMapper get _idMapper => _ref.read(idMapperProvider);
  String get _orgId => _ref.read(orgIdProvider);

  Map<String, String> _cleanAttributes(Map<String, String> raw) {
    final cleaned = <String, String>{};
    for (final entry in raw.entries) {
      final k = entry.key.trim();
      final v = entry.value.trim();
      if (k.isNotEmpty && v.isNotEmpty) {
        cleaned[k] = v;
      }
    }
    return cleaned;
  }

  String? _formatDateOnly(DateTime? dt) {
    if (dt == null) return null;
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String? _optText(String? raw) {
    final trimmed = raw?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  double? _optDouble(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toDouble();
    if (raw is String) return double.tryParse(raw.trim());
    return null;
  }

  Stream<List<domain.InventoryItem>> watchInventoryItems({String? orgId}) {
    final resolvedOrgId = (orgId ?? _orgId).trim();
    if (isUnresolvedOrgId(resolvedOrgId)) {
      return pendingOrgStream<List<domain.InventoryItem>>();
    }
    final client = sb.Supabase.instance.client;
    return client
        .from('inventory')
        .stream(primaryKey: ['id'])
        .eq('org_id', resolvedOrgId)
        .asyncMap((data) async {
          final list = <domain.InventoryItem>[];
          for (final row in data) {
            if (row['is_deleted'] == true) continue;
            list.add(await _mapRowToDomain(row, _idMapper));
          }
          return list;
        });
  }

  Map<String, dynamic> _serializeItem(domain.InventoryItem item) {
    return {
      'name': item.name.trim(),
      'category': item.category.trim(),
      'subcategory': _optText(item.subcategory),
      'brand': _optText(item.brand),
      'attributes': _cleanAttributes(item.attributes),
      'supplied_by': item.suppliedBy == 'independent' ? 'independent' : 'shop',
      'lot_number': _optText(item.lotNumber),
      'expires_at': _formatDateOnly(item.expiresAt),
      'unit_cost': item.unitCost,
      'notes': _optText(item.notes),
      'reorder_url': _optText(item.reorderUrl),
      'stock_quantity': item.stockQuantity,
      'minimum_quantity': item.minimumQuantity,
      'unit': item.unit.trim(),
      'supplier': item.supplier?.trim() ?? '',
      'last_ordered_at': item.lastOrderedAt?.toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
  }

  Future<void> addItem(domain.InventoryItem item) async {
    final uuidVal = const uuid.Uuid().v4();
    final client = sb.Supabase.instance.client;

    await client.from('inventory').insert({
      'id': uuidVal,
      'org_id': _orgId,
      ..._serializeItem(item),
      'is_deleted': false,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });

    await _idMapper.registerUuid('inventory', uuidVal);
  }

  Future<void> updateItem(domain.InventoryItem item) async {
    final uuidVal = _idMapper.getUuid('inventory', item.id);
    if (uuidVal == null) {
      throw Exception('Cannot resolve ID for inventory item.');
    }

    final client = sb.Supabase.instance.client;
    await client.from('inventory').update(_serializeItem(item)).eq('id', uuidVal);
  }

  Future<void> deleteItem(int id) async {
    final uuidVal = _idMapper.getUuid('inventory', id);
    if (uuidVal == null) {
      throw Exception('Cannot resolve ID for inventory item.');
    }

    final client = sb.Supabase.instance.client;
    await client.from('inventory').update({
      'is_deleted': true,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', uuidVal);
  }

  Future<domain.InventoryItem> _mapRowToDomain(
    Map<String, dynamic> row,
    IdMapper idMapper,
  ) async {
    final uuidVal = row['id'] as String;
    final id = await idMapper.registerUuid('inventory', uuidVal);

    final rawAttrs = row['attributes'];
    final attrs = <String, String>{};
    if (rawAttrs is Map) {
      for (final entry in rawAttrs.entries) {
        final v = entry.value?.toString().trim() ?? '';
        if (v.isNotEmpty) attrs[entry.key.toString()] = v;
      }
    }

    final expiresRaw = row['expires_at'] as String?;
    final expiresAt = expiresRaw != null && expiresRaw.isNotEmpty
        ? DateTime.tryParse(expiresRaw)
        : null;

    final lastOrderedAtStr = row['last_ordered_at'] as String?;
    final lastOrderedAt =
        lastOrderedAtStr != null && lastOrderedAtStr.isNotEmpty
            ? DateTime.parse(lastOrderedAtStr).toLocal()
            : null;

    final updatedAtStr =
        row['updated_at'] as String? ?? row['created_at'] as String;
    final updatedAt = DateTime.parse(updatedAtStr).toLocal();

    return domain.InventoryItem(
      id: id,
      syncId: uuidVal,
      name: row['name'] as String? ?? '',
      category: row['category'] as String? ?? 'Other',
      subcategory: _optText(row['subcategory'] as String?),
      brand: _optText(row['brand'] as String?),
      attributes: attrs,
      suppliedBy: row['supplied_by'] == 'independent' ? 'independent' : 'shop',
      lotNumber: _optText(row['lot_number'] as String?),
      expiresAt: expiresAt,
      unitCost: _optDouble(row['unit_cost']),
      notes: _optText(row['notes'] as String?),
      reorderUrl: _optText(row['reorder_url'] as String?),
      stockQuantity: (row['stock_quantity'] as num? ?? 0.0).toDouble(),
      minimumQuantity: (row['minimum_quantity'] as num? ?? 5.0).toDouble(),
      unit: row['unit'] as String? ?? 'pcs',
      supplier: row['supplier'] as String?,
      lastOrderedAt: lastOrderedAt,
      updatedAt: updatedAt,
      isDeleted: row['is_deleted'] as bool? ?? false,
    );
  }
}
