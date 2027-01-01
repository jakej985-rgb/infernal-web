import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/features/inventory/data/inventory_provider.dart';
import 'package:infernal_ink_steel/features/inventory/data/inventory_supply_policy_provider.dart';
import 'package:infernal_ink_steel/features/inventory/domain/inventory_categories.dart';
import 'package:infernal_ink_steel/features/inventory/presentation/inventory_form_page.dart';
import 'package:infernal_ink_steel/features/inventory/presentation/inventory_hub_page.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/inventory.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';
import 'package:infernal_ink_steel/shared/util/shared_prefs_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuthService extends AuthService {
  _FakeAuthService(this.user);

  final User? user;

  @override
  FutureOr<AuthState> build() {
    if (user == null) {
      return const AuthState.unauthenticated();
    }
    return AuthState.authenticated(user!);
  }
}

class _FakePolicyActions extends InventorySupplyPolicyActions {
  _FakePolicyActions(this.state);

  InventorySupplyPolicyState? state;
  ({InventorySupplyMode mode, List<String> cats, String? notes})? lastSave;

  @override
  Future<InventorySupplyPolicyState?> fetchPolicy() async => state;

  @override
  Future<void> updatePolicy({
    required InventorySupplyMode mode,
    required List<String> suppliedCategories,
    String? notes,
  }) async {
    lastSave = (mode: mode, cats: suppliedCategories, notes: notes);
    state = InventorySupplyPolicyState(
      orgId: state?.orgId ?? 'shop-a',
      orgType: state?.orgType ?? 'shop',
      canEdit: true,
      mode: mode,
      suppliedCategories: suppliedCategories,
      notes: notes,
    );
  }
}

User _makeUser({required UserRole role, required String orgId}) => User(
  id: 1,
  username: 'tester',
  email: 'tester@example.invalid',
  displayName: 'Test User',
  orgId: orgId,
  role: role,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

InventoryItem _sampleItem({
  int id = 1,
  String name = 'Obsidian Black Ink',
  String category = 'Ink',
  double stock = 10,
  double min = 2,
}) => InventoryItem(
  id: id,
  syncId: '11111111-1111-4111-8111-11111111111$id',
  name: name,
  category: category,
  stockQuantity: stock,
  minimumQuantity: min,
  unit: 'btl',
  lastOrderedAt: null,
  updatedAt: DateTime(2026, 12, 26),
);

Future<void> _pumpHub(
  WidgetTester tester,
  User? user, {
  List<InventoryItem>? items,
  InventorySupplyPolicyActions? policyActions,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authServiceProvider.overrideWith(() => _FakeAuthService(user)),
        inventoryItemsProvider.overrideWith(
          (ref) => Stream.value(items ?? [_sampleItem()]),
        ),
        inventorySupplyPolicyActionsProvider.overrideWithValue(
          policyActions ?? _FakePolicyActions(null),
        ),
      ],
      child: const MaterialApp(home: InventoryHubPage()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shop admin sees FAB, category filter, and edit/delete dialogs', (
    tester,
  ) async {
    await _pumpHub(
      tester,
      _makeUser(role: UserRole.admin, orgId: 'staging-shop-a'),
      items: [
        _sampleItem(id: 1, name: 'Obsidian Black Ink', category: 'Ink'),
        _sampleItem(
          id: 2,
          name: '3RL Cartridges',
          category: 'Needles',
          stock: 1,
          min: 5,
        ),
      ],
    );

    expect(find.text('OBSIDIAN BLACK INK'), findsOneWidget);
    expect(find.text('3RL CARTRIDGES'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('inventory-filter-Needles')));
    await tester.pumpAndSettle();
    expect(find.text('OBSIDIAN BLACK INK'), findsNothing);
    expect(find.text('3RL CARTRIDGES'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('inventory-filter-ALL')));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('OBSIDIAN BLACK INK'));
    await tester.pumpAndSettle();
    expect(find.text('DELETE ITEM?'), findsOneWidget);
    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('OBSIDIAN BLACK INK'));
    await tester.pumpAndSettle();
    expect(find.byType(InventoryFormPage), findsOneWidget);
    expect(find.byKey(const ValueKey('inventory-form-cat-Ink')), findsOne);
  });

  testWidgets('contractor sees read-only host shop supply policy banner', (
    tester,
  ) async {
    final actions = _FakePolicyActions(
      const InventorySupplyPolicyState(
        orgId: 'booth-1',
        orgType: 'contractor',
        canEdit: true,
        mode: InventorySupplyMode.none,
        suppliedCategories: [],
        parentPolicy: ParentInventorySupplyPolicy(
          parentName: 'Ink & Steel',
          mode: InventorySupplyMode.partial,
          suppliedCategories: ['Ink', 'Gloves'],
          notes: 'Bring your own needles.',
        ),
      ),
    );
    await _pumpHub(
      tester,
      _makeUser(role: UserRole.admin, orgId: 'booth-1'),
      policyActions: actions,
    );

    expect(find.text('INK & STEEL SUPPLY POLICY'), findsOneWidget);
    expect(find.text('Bring your own needles.'), findsOneWidget);
    expect(find.text('Gloves'), findsWidgets);
  });

  testWidgets('shop admin saves partial supply policy with categories', (
    tester,
  ) async {
    final actions = _FakePolicyActions(
      const InventorySupplyPolicyState(
        orgId: 'shop-a',
        orgType: 'shop',
        canEdit: true,
        mode: InventorySupplyMode.none,
        suppliedCategories: [],
      ),
    );
    await _pumpHub(
      tester,
      _makeUser(role: UserRole.admin, orgId: 'shop-a'),
      policyActions: actions,
    );

    await tester.tap(find.byKey(const ValueKey('supply-policy-expand-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('supply-mode-partial')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('supply-cat-Ink')));
    await tester.tap(find.byKey(const ValueKey('supply-cat-Needles')));
    await tester.tap(find.byKey(const ValueKey('supply-policy-save')));
    await tester.pumpAndSettle();

    expect(actions.lastSave?.mode, InventorySupplyMode.partial);
    expect(actions.lastSave?.cats, containsAll(['Ink', 'Needles']));
  });

  testWidgets('artist has read-only inventory hub without write controls', (
    tester,
  ) async {
    await _pumpHub(
      tester,
      _makeUser(role: UserRole.artist, orgId: 'staging-shop-a'),
    );

    expect(find.text('OBSIDIAN BLACK INK'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);

    await tester.longPress(find.text('OBSIDIAN BLACK INK'));
    await tester.pumpAndSettle();
    expect(find.text('DELETE ITEM?'), findsNothing);

    await tester.tap(find.text('OBSIDIAN BLACK INK'));
    await tester.pumpAndSettle();
    expect(find.byType(InventoryFormPage), findsNothing);
  });

  testWidgets('platform su and admin without orgId cannot see write controls', (
    tester,
  ) async {
    for (final user in [
      _makeUser(role: UserRole.su, orgId: ''),
      _makeUser(role: UserRole.admin, orgId: ''),
    ]) {
      await _pumpHub(tester, user);
      expect(find.byType(FloatingActionButton), findsNothing);
      await tester.tap(find.text('OBSIDIAN BLACK INK'));
      await tester.pumpAndSettle();
      expect(find.byType(InventoryFormPage), findsNothing);
      await tester.longPress(find.text('OBSIDIAN BLACK INK'));
      await tester.pumpAndSettle();
      expect(find.text('DELETE ITEM?'), findsNothing);
    }
  });
}
