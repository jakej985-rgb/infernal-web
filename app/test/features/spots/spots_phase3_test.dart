import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/platform_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/data/shop_storage_models.dart';
import 'package:infernal_ink_steel/features/admin/data/storage_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/presentation/platform_shop_detail_page.dart';
import 'package:infernal_ink_steel/features/admin/presentation/platform_shops_page.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/features/spots/data/spots_provider.dart';
import 'package:infernal_ink_steel/features/spots/domain/spot_models.dart';
import 'package:infernal_ink_steel/features/spots/presentation/public_spot_editor_section.dart';
import 'package:infernal_ink_steel/features/spots/presentation/spot_inquiries_section.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';

class _FakeSuAuth extends AuthService {
  @override
  FutureOr<AuthState> build() {
    return AuthState.authenticated(
      User(
        id: 1,
        username: 'su',
        displayName: 'Platform Admin',
        role: UserRole.su,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      ),
    );
  }
}

class _FakeSpotsActions extends SpotsActions {
  EditableSpotProfile profile = const EditableSpotProfile(
    orgId: 'shop-a',
    orgType: 'shop',
    slug: 'main-shop',
    publicBio: 'Original bio',
    publicHours: 'Tue-Sat',
    publicContactUrl: 'https://inkandsteel.xyz',
  );
  ({
    String? slug,
    String? bio,
    String? hours,
    String? url,
    bool? publicInquiriesEnabled,
  })? lastUpdate;

  @override
  Future<EditableSpotProfile?> fetchMySpotProfile() async => profile;

  @override
  Future<EditableSpotProfile> updateMySpotProfile({
    String? slug,
    String? publicBio,
    String? publicHours,
    String? publicContactUrl,
    bool? publicInquiriesEnabled,
  }) async {
    lastUpdate = (
      slug: slug,
      bio: publicBio,
      hours: publicHours,
      url: publicContactUrl,
      publicInquiriesEnabled: publicInquiriesEnabled,
    );
    profile = EditableSpotProfile(
      orgId: profile.orgId,
      orgType: profile.orgType,
      slug: slug?.trim().toLowerCase(),
      publicBio: publicBio?.trim(),
      publicHours: publicHours?.trim(),
      publicContactUrl: publicContactUrl?.trim(),
      publicInquiriesEnabled:
          publicInquiriesEnabled ?? profile.publicInquiriesEnabled,
    );
    return profile;
  }
}

class _FakeStorageActions extends StorageAdminActions {
  @override
  Future<ShopStorageDetails> fetchShopStorage(String orgId) async =>
      ShopStorageDetails(orgId: orgId, hasUsageRecord: false);
}

class _FakePlatformActions extends PlatformShopActions {
  int? globalCap = 10;
  ({String parentOrgId, int maxSubShops, int maxContractors})? lastCaps;
  ({
    String parentOrgId,
    String spotId,
    String name,
    String orgType,
    String? slug,
  })?
  lastCreated;
  ({String shopId, String action})? lastLifecycle;

  @override
  Future<PlatformShopSettings> fetchSettings(String shopId) async =>
      const PlatformShopSettings(shopName: 'Main Shop');

  @override
  Future<List<OrganizationLifecycleEvent>> fetchLifecycleEvents(
    String shopId,
  ) async => const [];

  @override
  Future<int?> fetchGlobalOrgCap() async => globalCap;

  @override
  Future<int?> updateGlobalOrgCap(int? maxTotalActiveOrgs) async {
    globalCap = maxTotalActiveOrgs;
    return globalCap;
  }

  @override
  Future<({int maxSubShops, int maxContractors})> updateSpotCaps({
    required String parentOrgId,
    required int maxSubShops,
    required int maxContractors,
  }) async {
    lastCaps = (
      parentOrgId: parentOrgId,
      maxSubShops: maxSubShops,
      maxContractors: maxContractors,
    );
    return (maxSubShops: maxSubShops, maxContractors: maxContractors);
  }

  @override
  Future<Map<String, dynamic>> createChildSpot({
    required String parentOrgId,
    required String spotId,
    required String name,
    required String orgType,
    String? slug,
  }) async {
    lastCreated = (
      parentOrgId: parentOrgId,
      spotId: spotId,
      name: name,
      orgType: orgType,
      slug: slug,
    );
    return {'status': 'ok', 'org_id': spotId};
  }

  @override
  Future<Map<String, dynamic>> manageShopLifecycle({
    required String shopId,
    required String action,
    String? reason,
  }) async {
    lastLifecycle = (shopId: shopId, action: action);
    return {
      'status': 'ok',
      'org_status': 'active',
      'org_type': 'shop',
      'parent_org_id': null,
    };
  }
}

void main() {
  test('spotRpcErrorMessage maps validation and quota errors cleanly', () {
    expect(spotRpcErrorMessage('slug_taken'), contains('already in use'));
    expect(spotRpcErrorMessage('invalid_contact_url'), contains('https://'));
    expect(spotRpcErrorMessage('quota_reached', 'Cap 2 reached'), 'Cap 2 reached');
  });

  testWidgets('PublicSpotEditorSection loads profile and saves updates', (
    tester,
  ) async {
    final actions = _FakeSpotsActions();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [spotsActionsProvider.overrideWithValue(actions)],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: PublicSpotEditorSection())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('PUBLIC STOREFRONT PAGE'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('public-spot-slug-field')),
      'alex-booth',
    );
    await tester.enterText(
      find.byKey(const ValueKey('public-spot-bio-field')),
      'Blackwork & fine line',
    );
    await tester.tap(find.byKey(const ValueKey('public-spot-inquiries-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('public-spot-save-button')));
    await tester.pumpAndSettle();

    expect(actions.lastUpdate?.slug, 'alex-booth');
    expect(actions.lastUpdate?.bio, 'Blackwork & fine line');
    expect(actions.lastUpdate?.publicInquiriesEnabled, isFalse);
    expect(find.text('Public page saved (/s/alex-booth).'), findsOneWidget);
  });

  testWidgets('SpotInquiriesSection shows CONVERT TO QUOTE only when active', (
    tester,
  ) async {
    final now = DateTime(2026, 12, 31);
    final items = [
      SpotInquiry(
        id: 'inq-new',
        orgId: 'shop-a',
        clientName: 'Ada',
        clientEmail: 'ada@example.com',
        placement: 'Forearm',
        description: 'Compass',
        status: 'new',
        createdAt: now,
      ),
      SpotInquiry(
        id: 'inq-converted',
        orgId: 'shop-a',
        clientName: 'Ben',
        clientEmail: 'ben@example.com',
        placement: 'Shoulder',
        description: 'Dragon',
        status: 'converted',
        createdAt: now,
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          spotInquiriesProvider.overrideWith((ref) async => items),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SpotInquiriesSection()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('inquiry-convert-inq-new')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('inquiry-convert-inq-converted')),
      findsNothing,
    );
  });

  testWidgets('PlatformShopsPage shows global org cap and child badge and saves cap', (
    tester,
  ) async {
    final actions = _FakePlatformActions();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWith(_FakeSuAuth.new),
          platformShopActionsProvider.overrideWithValue(actions),
          platformShopsProvider.overrideWith(
            (ref) async => const [
              PlatformShop(id: 'shop-a', name: 'Main Shop'),
              PlatformShop(
                id: 'booth-1',
                name: 'Alex Booth',
                orgType: 'contractor',
                parentOrgId: 'shop-a',
              ),
            ],
          ),
          platformShopDbStatsProvider.overrideWith(
            (ref, _) async => const PlatformShopDbStats(),
          ),
        ],
        child: const MaterialApp(home: PlatformShopsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Global active org cap: 10 total active orgs'), findsOneWidget);
    expect(find.text('CONTRACTOR · shop-a'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('global-org-cap-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('global-org-cap-input')), '15');
    await tester.tap(find.byKey(const ValueKey('global-org-cap-save')));
    await tester.pumpAndSettle();

    expect(actions.globalCap, 15);
    expect(find.text('Global active org cap: 15 total active orgs'), findsOneWidget);
  });

  testWidgets('PlatformShopDetailPage edits parent caps, creates child spot, and detaches child spot', (
    tester,
  ) async {
    final actions = _FakePlatformActions();
    const parentShop = PlatformShop(
      id: 'shop-a',
      name: 'Main Shop',
      maxSubShops: 1,
      maxContractors: 2,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWith(_FakeSuAuth.new),
          platformShopActionsProvider.overrideWithValue(actions),
          storageAdminActionsProvider.overrideWithValue(_FakeStorageActions()),
          platformShopsProvider.overrideWith((ref) async => const [parentShop]),
          platformShopUsersProvider.overrideWith((ref, _) async => const []),
          platformShopDbStatsProvider.overrideWith(
            (ref, _) async => const PlatformShopDbStats(),
          ),
          platformShopStorageProvider.overrideWith(
            (ref, _) async => const ShopStorageDetails(
              orgId: 'shop-a',
              hasUsageRecord: false,
            ),
          ),
        ],
        child: const MaterialApp(home: PlatformShopDetailPage(shop: parentShop)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('shop-spots-caps-section')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('shop-edit-caps-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('cap-sub-shops-input')), '3');
    await tester.enterText(find.byKey(const ValueKey('cap-contractors-input')), '4');
    await tester.tap(find.byKey(const ValueKey('cap-save-button')));
    await tester.pumpAndSettle();
    expect(actions.lastCaps?.maxSubShops, 3);
    expect(actions.lastCaps?.maxContractors, 4);

    await tester.tap(find.byKey(const ValueKey('shop-create-child-spot-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('child-spot-id-input')), 'booth-2');
    await tester.enterText(find.byKey(const ValueKey('child-spot-name-input')), 'Booth Two');
    await tester.enterText(find.byKey(const ValueKey('child-spot-slug-input')), 'booth-two');
    await tester.tap(find.byKey(const ValueKey('child-spot-create-button')));
    await tester.pumpAndSettle();
    expect(actions.lastCreated?.spotId, 'booth-2');
    expect(actions.lastCreated?.orgType, 'contractor');

    // Child spot shows DETACH SPOT action.
    const childShop = PlatformShop(
      id: 'booth-1',
      name: 'Alex Booth',
      orgType: 'contractor',
      parentOrgId: 'shop-a',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWith(_FakeSuAuth.new),
          platformShopActionsProvider.overrideWithValue(actions),
          storageAdminActionsProvider.overrideWithValue(_FakeStorageActions()),
          platformShopsProvider.overrideWith((ref) async => const [childShop]),
          platformShopUsersProvider.overrideWith((ref, _) async => const []),
          platformShopDbStatsProvider.overrideWith(
            (ref, _) async => const PlatformShopDbStats(),
          ),
          platformShopStorageProvider.overrideWith(
            (ref, _) async => const ShopStorageDetails(
              orgId: 'booth-1',
              hasUsageRecord: false,
            ),
          ),
        ],
        child: const MaterialApp(
          home: PlatformShopDetailPage(
            key: ValueKey('child-shop-page'),
            shop: childShop,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('shop-detach-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRM'));
    await tester.pumpAndSettle();
    expect(actions.lastLifecycle?.shopId, 'booth-1');
    expect(actions.lastLifecycle?.action, 'detach');
  });
}
