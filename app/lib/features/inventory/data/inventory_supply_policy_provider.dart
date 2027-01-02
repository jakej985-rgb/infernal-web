import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/data/org_provider.dart';
import '../domain/inventory_categories.dart';

class InventorySupplyPolicyActions {
  const InventorySupplyPolicyActions();

  Future<InventorySupplyPolicyState?> fetchPolicy() async {
    final res = await Supabase.instance.client.rpc(
      'get_inventory_supply_policy',
    );
    if (res is Map) {
      return InventorySupplyPolicyState.fromJson(
        Map<String, dynamic>.from(res),
      );
    }
    return null;
  }

  Future<List<HostSharedSupplyItem>> fetchHostSharedSupplies() async {
    final res = await Supabase.instance.client.rpc(
      'get_host_shop_shared_supplies',
    );
    if (res is! List) return const [];
    return res
        .whereType<Map>()
        .map((row) => HostSharedSupplyItem.fromJson(Map<String, dynamic>.from(row)))
        .toList();
  }

  Future<void> updatePolicy({
    required InventorySupplyMode mode,
    required List<String> suppliedCategories,
    Map<String, List<String>> suppliedSubcategories = const {},
    String? notes,
  }) async {
    final cleanSubcats = <String, List<String>>{};
    if (mode == InventorySupplyMode.partial) {
      for (final entry in suppliedSubcategories.entries) {
        if (!suppliedCategories.contains(entry.key)) continue;
        final vals = entry.value
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList();
        if (vals.isNotEmpty) cleanSubcats[entry.key] = vals;
      }
    }
    final res = await Supabase.instance.client.rpc(
      'update_inventory_supply_policy',
      params: {
        'p_supply_mode': mode.dbValue,
        'p_supplied_categories': suppliedCategories,
        'p_supplied_subcategories': cleanSubcats,
        'p_supply_notes': notes?.trim(),
      },
    );
    if (res is! Map || res['status'] != 'ok') {
      final status = res is Map ? res['status'] : 'error';
      throw Exception('Could not save supply policy ($status).');
    }
  }
}

final inventorySupplyPolicyActionsProvider =
    Provider<InventorySupplyPolicyActions>(
      (ref) => const InventorySupplyPolicyActions(),
    );

final inventorySupplyPolicyProvider =
    FutureProvider.autoDispose<InventorySupplyPolicyState?>((ref) async {
      final orgId = ref.watch(orgIdProvider);
      if (isUnresolvedOrgId(orgId)) {
        return null;
      }
      return ref.read(inventorySupplyPolicyActionsProvider).fetchPolicy();
    });

final hostSharedSuppliesProvider =
    FutureProvider.autoDispose<List<HostSharedSupplyItem>>((ref) async {
      final orgId = ref.watch(orgIdProvider);
      if (isUnresolvedOrgId(orgId)) {
        return const [];
      }
      return ref
          .read(inventorySupplyPolicyActionsProvider)
          .fetchHostSharedSupplies();
    });
