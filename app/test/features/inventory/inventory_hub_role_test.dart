import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/features/inventory/data/inventory_provider.dart';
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

InventoryItem _sampleItem() => InventoryItem(
  id: 1,
  syncId: '11111111-1111-4111-8111-111111111111',
  name: 'Obsidian Black Ink',
  category: 'Ink',
  stockQuantity: 10,
  minimumQuantity: 2,
  unit: 'btl',
  lastOrderedAt: null,
  updatedAt: DateTime(2026, 12, 26),
);

Future<void> _pumpHub(WidgetTester tester, User? user) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authServiceProvider.overrideWith(() => _FakeAuthService(user)),
        inventoryItemsProvider.overrideWith(
          (ref) => Stream.value([_sampleItem()]),
        ),
      ],
      child: const MaterialApp(home: InventoryHubPage()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shop admin sees FAB and can open edit and delete dialogs', (
    tester,
  ) async {
    await _pumpHub(
      tester,
      _makeUser(role: UserRole.admin, orgId: 'staging-shop-a'),
    );

    expect(find.text('OBSIDIAN BLACK INK'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsOneWidget);

    await tester.longPress(find.text('OBSIDIAN BLACK INK'));
    await tester.pumpAndSettle();
    expect(find.text('BANISH SUPPLY?'), findsOneWidget);
    await tester.tap(find.text('STAY'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('OBSIDIAN BLACK INK'));
    await tester.pumpAndSettle();
    expect(find.byType(InventoryFormPage), findsOneWidget);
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
    expect(find.text('BANISH SUPPLY?'), findsNothing);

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
      expect(find.text('BANISH SUPPLY?'), findsNothing);
    }
  });
}
