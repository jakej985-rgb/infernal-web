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
  _FakePolicyActions(this.state, {this.hostItems = const []});

  InventorySupplyPolicyState? state;
  final List<HostSharedSupplyItem> hostItems;
  ({
    InventorySupplyMode mode,
    List<String> cats,
    Map<String, List<String>> subcats,
    String? notes,
  })?
  lastSave;

  @override
  Future<InventorySupplyPolicyState?> fetchPolicy() async => state;

  @override
  Future<List<HostSharedSupplyItem>> fetchHostSharedSupplies() async =>
      hostItems;

  @override
  Future<void> updatePolicy({
    required InventorySupplyMode mode,
    required List<String> suppliedCategories,
    Map<String, List<String>> suppliedSubcategories = const {},
    String? notes,
  }) async {
    lastSave = (
      mode: mode,
      cats: suppliedCategories,
      subcats: suppliedSubcategories,
      notes: notes,
    );
    state = InventorySupplyPolicyState(
      orgId: state?.orgId ?? 'shop-a',
      orgType: state?.orgType ?? 'shop',
      canEdit: true,
      mode: mode,
      suppliedCategories: suppliedCategories,
      suppliedSubcategories: suppliedSubcategories,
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
  String? subcategory,
  String? brand,
  Map<String, String> attributes = const {},
  String suppliedBy = 'shop',
  String? lotNumber,
  DateTime? expiresAt,
  double? unitCost,
  String? reorderUrl,
  double stock = 10,
  double min = 2,
}) => InventoryItem(
  id: id,
  syncId: '11111111-1111-4111-8111-11111111111$id',
  name: name,
  category: category,
  subcategory: subcategory,
  brand: brand,
  attributes: attributes,
  suppliedBy: suppliedBy,
  lotNumber: lotNumber,
  expiresAt: expiresAt,
  unitCost: unitCost,
  reorderUrl: reorderUrl,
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
  test('category list excludes Machines & Power and helpers behave cleanly', () {
    expect(kInventoryCategories, hasLength(11));
    expect(kInventoryCategories, isNot(contains('Machines & Power')));
    expect(
      kInventoryCategories,
      containsAll(['Piercing Needles & Tools', 'Piercing Jewelry']),
    );
    expect(
      formatInventorySpecSummary(
        brand: 'Neometal',
        subcategory: 'Labret / Flatback',
        attributes: {
          'gauge': '16G',
          'length_diameter': '8mm',
          'material': 'ASTM F136 Titanium',
          'threading': 'Threadless',
          'color_gem': 'Opal',
        },
      ),
      'Neometal · Labret / Flatback · 16G · 8mm · ASTM F136 Titanium · '
      'Threadless · Opal',
    );
    expect(
      categorySpecFor('Aftercare').subcategories,
      contains('Saline Spray / Mist'),
    );
    expect(
      categorySpecFor('Cleaning & Sterilization').subcategories,
      contains('Spore Test Strips'),
    );
    for (final cat in kInventoryCategories) {
      expect(cat.length, lessThanOrEqualTo(40));
      for (final sub in categorySpecFor(cat).subcategories) {
        expect(sub.length, lessThanOrEqualTo(40));
      }
    }
    expect(
      formatInventorySpecSummary(
        brand: 'Kwadron',
        subcategory: 'Round Liner (RL)',
        attributes: {'size': '1203RL', 'taper': 'Long'},
      ),
      'Kwadron · Round Liner (RL) · 1203RL · Long',
    );
    expect(
      kInventoryReorderUrlPattern.hasMatch('https://supply.example.com/item'),
      isTrue,
    );
    expect(
      kInventoryReorderUrlPattern.hasMatch('http://supply.example.com/item'),
      isFalse,
    );
    expect(
      kInventoryReorderUrlPattern.hasMatch('javascript:alert(1)'),
      isFalse,
    );
    final ref = DateTime(2027, 1, 1);
    expect(isExpiringSoon(DateTime(2027, 1, 15), now: ref), isTrue);
    expect(isExpiringSoon(DateTime(2027, 3, 1), now: ref), isFalse);
    expect(isExpiredDate(DateTime(2026, 12, 31), now: ref), isTrue);
    expect(isExpiredDate(DateTime(2027, 1, 1), now: ref), isFalse);

    const partialPolicy = ParentInventorySupplyPolicy(
      parentName: 'Host',
      mode: InventorySupplyMode.partial,
      suppliedCategories: ['Ink', 'Gloves'],
      suppliedSubcategories: {
        'Ink': ['Black / Liner', 'Greywash'],
      },
    );
    expect(partialPolicy.coversItem('Ink', 'Black / Liner'), isTrue);
    expect(partialPolicy.coversItem('Ink', 'Color'), isFalse);
    expect(partialPolicy.coversItem('Ink', null), isFalse);
    expect(partialPolicy.coversItem('Gloves', 'Latex'), isTrue);
    expect(partialPolicy.coversItem('Needles', 'Round Liner (RL)'), isFalse);
    expect(
      partialPolicy.uncoveredSubcategoriesFor('Ink'),
      containsAll(['White', 'Color', 'Mixing Solution']),
    );
    expect(
      formatSuppliedCategoriesSummary(
        partialPolicy.suppliedCategories,
        partialPolicy.suppliedSubcategories,
      ),
      'Ink (Black / Liner, Greywash), Gloves',
    );
  });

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
    expect(
      find.byKey(const ValueKey('inventory-form-delete')),
      findsOneWidget,
    );
  });

  testWidgets('narrow viewport shows mobile menu button on inventory hub', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(500, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpHub(
      tester,
      _makeUser(role: UserRole.admin, orgId: 'staging-shop-a'),
    );
    expect(
      find.byKey(const ValueKey('inventory-drawer-button')),
      findsOneWidget,
    );
  });

  testWidgets(
    'contractor sees read-only host catalog, uncovered chips, and My Supplies',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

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
        hostItems: const [
          HostSharedSupplyItem(
            id: 'h-1',
            name: 'Triple Black',
            category: 'Ink',
            subcategory: 'Black / Liner',
            brand: 'Dynamic',
            attributes: {'volume': '8 oz'},
            unit: 'btl',
            inStock: true,
            lowStock: false,
          ),
        ],
      );
      await _pumpHub(
        tester,
        _makeUser(role: UserRole.admin, orgId: 'booth-1'),
        items: [
          _sampleItem(
            id: 9,
            name: 'Personal Kwadron Liners',
            category: 'Needles',
            subcategory: 'Round Liner (RL)',
            brand: 'Kwadron',
            suppliedBy: 'independent',
          ),
        ],
        policyActions: actions,
      );

      expect(find.text('INK & STEEL SUPPLY POLICY'), findsOneWidget);
      expect(find.text('Bring your own needles.'), findsOneWidget);
      expect(find.text('Gloves'), findsWidgets);
      expect(find.text('TRIPLE BLACK'), findsOneWidget);
      expect(find.text('IN STOCK'), findsOneWidget);
      expect(find.textContaining(r'$'), findsNothing);
      expect(find.text('PERSONAL KWADRON LINERS'), findsNothing);

      // Tapping host item does not open edit form.
      await tester.tap(find.text('TRIPLE BLACK'));
      await tester.pumpAndSettle();
      expect(find.byType(InventoryFormPage), findsNothing);

      // Switch to My Supplies and see independent item.
      await tester.tap(find.byKey(const ValueKey('inventory-tab-independent')));
      await tester.pumpAndSettle();
      expect(find.text('PERSONAL KWADRON LINERS'), findsOneWidget);

      // Uncovered category chip opens form prefilled as independent Needles.
      await tester.tap(find.byKey(const ValueKey('track-uncovered-Needles')));
      await tester.pumpAndSettle();
      expect(find.byType(InventoryFormPage), findsOneWidget);
      final independentChip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey('inventory-form-supplied-independent')),
      );
      expect(independentChip.selected, isTrue);
      final needlesChip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey('inventory-form-cat-Needles')),
      );
      expect(needlesChip.selected, isTrue);
    },
  );

  testWidgets('expiring soon, subcategory filter, and admin-only cost work', (
    tester,
  ) async {
    final soon = DateTime.now().add(const Duration(days: 10));
    final items = [
      _sampleItem(
        id: 1,
        name: 'Kwadron 1203RL',
        category: 'Needles',
        subcategory: 'Round Liner (RL)',
        brand: 'Kwadron',
        attributes: {'size': '1203RL'},
        expiresAt: soon,
        unitCost: 24.50,
        reorderUrl: 'https://supply.example.com/kwadron',
      ),
      _sampleItem(
        id: 2,
        name: 'Cheyenne 1207CM',
        category: 'Needles',
        subcategory: 'Curved Magnum (CM / RM)',
        brand: 'Cheyenne',
      ),
      _sampleItem(
        id: 3,
        name: 'My Custom Balm',
        category: 'Aftercare',
        suppliedBy: 'independent',
      ),
    ];

    await _pumpHub(
      tester,
      _makeUser(role: UserRole.admin, orgId: 'shop-a'),
      items: items,
    );

    expect(find.text('KWADRON 1203RL'), findsOneWidget);
    expect(find.text('CHEYENNE 1207CM'), findsOneWidget);
    expect(find.text('MY CUSTOM BALM'), findsNothing);
    expect(find.textContaining(r'$24.50'), findsOneWidget);
    expect(find.byKey(const ValueKey('inventory-reorder-1')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('inventory-filter-EXPIRING')));
    await tester.pumpAndSettle();
    expect(find.text('KWADRON 1203RL'), findsOneWidget);
    expect(find.text('CHEYENNE 1207CM'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('inventory-filter-Needles')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('inventory-subfilter-Round Liner (RL)')),
    );
    await tester.pumpAndSettle();
    expect(find.text('KWADRON 1203RL'), findsOneWidget);
    expect(find.text('CHEYENNE 1207CM'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('inventory-tab-independent')));
    await tester.pumpAndSettle();
    expect(find.text('MY CUSTOM BALM'), findsOneWidget);
    expect(find.text('KWADRON 1203RL'), findsNothing);

    // Non-admin artist does not see private unit cost or reorder link.
    await _pumpHub(
      tester,
      _makeUser(role: UserRole.artist, orgId: 'shop-a'),
      items: items,
    );
    expect(find.textContaining(r'$24.50'), findsNothing);
    expect(find.byKey(const ValueKey('inventory-reorder-1')), findsNothing);
  });

  testWidgets('form switches dynamic attributes and rejects non-https URL', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: const MaterialApp(home: InventoryFormPage()),
      ),
    );
    await tester.pumpAndSettle();

    // Default category is Needles -> emphasizes lot/expiry & shows Taper.
    expect(find.text('RECOMMENDED'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('inventory-form-attr-taper')),
      findsOneWidget,
    );

    // Switching to Piercing Jewelry shows gauge, threading & RECOMMENDED.
    await tester.tap(
      find.byKey(const ValueKey('inventory-form-cat-Piercing Jewelry')),
    );
    await tester.pumpAndSettle();
    expect(find.text('RECOMMENDED'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('inventory-form-attr-gauge-16G')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('inventory-form-attr-threading-Threadless')),
      findsOneWidget,
    );

    // Switching to Gloves swaps to glove-specific presets & removes RECOMMENDED.
    await tester.tap(find.byKey(const ValueKey('inventory-form-cat-Gloves')));
    await tester.pumpAndSettle();
    expect(find.text('RECOMMENDED'), findsNothing);
    expect(
      find.byKey(const ValueKey('inventory-form-attr-size-M')),
      findsOneWidget,
    );

    // Fill required name and invalid http reorder URL.
    await tester.enterText(
      find.byKey(const ValueKey('inventory-form-name')),
      'Black Nitrile Gloves',
    );
    final urlField = find.byKey(const ValueKey('inventory-form-reorder-url'));
    await tester.ensureVisible(urlField);
    await tester.pumpAndSettle();
    await tester.enterText(urlField, 'http://insecure.example.com/gloves');
    final saveBtn = find.byKey(const ValueKey('inventory-form-save'));
    await tester.ensureVisible(saveBtn);
    await tester.pumpAndSettle();
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(find.text('Enter a valid https:// URL'), findsOneWidget);
  });

  testWidgets(
    'contractor sees covered subcategories and taps uncovered subcat chip',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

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
            suppliedSubcategories: {
              'Ink': ['Black / Liner'],
            },
          ),
        ),
      );
      await _pumpHub(
        tester,
        _makeUser(role: UserRole.admin, orgId: 'booth-1'),
        policyActions: actions,
      );

      final banner = find.byKey(const ValueKey('host-supply-policy-banner'));
      expect(
        find.descendant(of: banner, matching: find.text('Ink (Black / Liner)')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: banner, matching: find.text('Gloves')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('track-uncovered-Ink-Color')));
      await tester.pumpAndSettle();
      expect(find.byType(InventoryFormPage), findsOneWidget);
      final inkChip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey('inventory-form-cat-Ink')),
      );
      expect(inkChip.selected, isTrue);
      final colorSubChip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey('inventory-form-subcat-Color')),
      );
      expect(colorSubChip.selected, isTrue);
    },
  );

  testWidgets('shop admin saves partial supply policy with categories', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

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
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('supply-subcat-Ink-Black / Liner')),
    );
    await tester.tap(find.byKey(const ValueKey('supply-subcat-Ink-Greywash')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('supply-policy-save')));
    await tester.pumpAndSettle();

    expect(actions.lastSave?.mode, InventorySupplyMode.partial);
    expect(actions.lastSave?.cats, containsAll(['Ink', 'Needles']));
    expect(actions.lastSave?.subcats, {
      'Ink': ['Black / Liner', 'Greywash'],
    });
    expect(
      find.text('Supplies: Ink (Black / Liner, Greywash), Needles'),
      findsOneWidget,
    );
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
