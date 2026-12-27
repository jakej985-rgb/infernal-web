import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/platform_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/data/shop_storage_models.dart';
import 'package:infernal_ink_steel/features/admin/data/storage_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/presentation/platform_dashboard_page.dart';
import 'package:infernal_ink_steel/features/admin/presentation/storage_management_page.dart';
import 'package:infernal_ink_steel/features/admin/presentation/system_status_page.dart';
import 'package:infernal_ink_steel/features/admin/presentation/widgets/shop_storage_usage_section.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/features/dashboard/data/stats_repository.dart';
import 'package:infernal_ink_steel/features/dashboard/presentation/dashboard_page.dart';
import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';
import 'package:infernal_ink_steel/shared/util/shared_prefs_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

class _FakeAuthService extends AuthService {
  _FakeAuthService(this._state);

  final FutureOr<AuthState> _state;

  @override
  FutureOr<AuthState> build() => _state;
}

User _makeUser({required UserRole role, required String orgId}) => User(
  id: 1,
  username: 'u_${role.name}',
  email: '${role.name}@example.invalid',
  displayName: role.name.toUpperCase(),
  orgId: orgId,
  role: role,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

void main() {
  group('isStorageSchemaUnavailableError', () {
    test('matches missing-table and missing-function codes only', () {
      for (final code in ['PGRST205', 'PGRST202', '42P01', '42883']) {
        expect(
          isStorageSchemaUnavailableError(
            sb.PostgrestException(message: 'missing', code: code),
          ),
          isTrue,
          reason: 'Expected $code to be treated as unavailable schema',
        );
      }
    });

    test('never masks authorization, JWT, or generic errors', () {
      for (final code in ['42501', 'PGRST301', '401', '403', '500']) {
        expect(
          isStorageSchemaUnavailableError(
            sb.PostgrestException(message: 'denied', code: code),
          ),
          isFalse,
          reason: 'Expected $code NOT to be masked as unavailable schema',
        );
      }
      expect(
        isStorageSchemaUnavailableError(Exception('network timeout')),
        isFalse,
      );
    });

    test('matches postgrest-2.7.2 maybeSingle wrapped 404 PGRST205 body only', () {
      const wrappedMissing = sb.PostgrestException(
        message:
            '{"code":"PGRST205","details":null,"hint":null,"message":"Could not find the table \'public.platform_settings\' in the schema cache"}',
        code: '404',
        details: '',
      );
      expect(isStorageSchemaUnavailableError(wrappedMissing), isTrue);

      const wrappedMissingRpc = sb.PostgrestException(
        message: '{"code":"PGRST202","message":"Could not find the function"}',
        code: '404',
      );
      expect(isStorageSchemaUnavailableError(wrappedMissingRpc), isTrue);

      // Wrapped 404 with non-schema code or permission error must NOT match.
      const wrappedDenied = sb.PostgrestException(
        message: '{"code":"42501","message":"permission denied"}',
        code: '404',
      );
      const wrappedOther404 = sb.PostgrestException(
        message: '{"code":"PGRST116","message":"row not found"}',
        code: '404',
      );
      const plain404 = sb.PostgrestException(
        message: 'Not Found',
        code: '404',
      );
      expect(isStorageSchemaUnavailableError(wrappedDenied), isFalse);
      expect(isStorageSchemaUnavailableError(wrappedOther404), isFalse);
      expect(isStorageSchemaUnavailableError(plain404), isFalse);
    });
  });

  group('loadStorageAdminSnapshot', () {
    test('short-circuits on missing platform_settings (PGRST205)', () async {
      final calls = <String>[];
      final snapshot = await loadStorageAdminSnapshot(
        readPlatformSettings: () async {
          calls.add('platform_settings');
          throw const sb.PostgrestException(
            message:
                "Could not find the table 'public.platform_settings' in the schema cache",
            code: 'PGRST205',
          );
        },
        readOrganizations: () async => calls.add('organizations'),
        readUsageRows: () async => calls.add('organization_storage_usage'),
        readProviderRows: () async => calls.add('storage_providers'),
        readAggregateRows: () async => calls.add('platform_storage_aggregates'),
        readFailedSummaryRows: () async =>
            calls.add('platform_storage_failed_summary'),
        readAuditRows: () async => calls.add('storage_audit_logs'),
      );

      expect(snapshot.schemaAvailable, isFalse);
      expect(calls, ['platform_settings']);
    });

    test('handles missing RPC (PGRST202 / 42883) as unavailable', () async {
      for (final code in ['PGRST202', '42883']) {
        final snapshot = await loadStorageAdminSnapshot(
          readPlatformSettings: () async => {
            'max_active_shops': 1,
            'initial_storage_quota_bytes': 5368709120,
          },
          readOrganizations: () async => const <Map<String, dynamic>>[],
          readUsageRows: () async => const <Map<String, dynamic>>[],
          readProviderRows: () async => const <Map<String, dynamic>>[],
          readAggregateRows: () async => throw sb.PostgrestException(
            message: 'missing rpc',
            code: code,
          ),
          readFailedSummaryRows: () async => const <Map<String, dynamic>>[],
          readAuditRows: () async => const <Map<String, dynamic>>[],
        );
        expect(snapshot.schemaAvailable, isFalse);
      }
    });

    test('short-circuits on postgrest-2.7.2 wrapped platform_settings 404', () async {
      final calls = <String>[];
      final snapshot = await loadStorageAdminSnapshot(
        readPlatformSettings: () async {
          calls.add('platform_settings');
          throw const sb.PostgrestException(
            message:
                '{"code":"PGRST205","details":null,"hint":null,"message":"Could not find the table \'public.platform_settings\' in the schema cache"}',
            code: '404',
            details: '',
          );
        },
        readOrganizations: () async => calls.add('organizations'),
        readUsageRows: () async => calls.add('organization_storage_usage'),
        readProviderRows: () async => calls.add('storage_providers'),
        readAggregateRows: () async => calls.add('platform_storage_aggregates'),
        readFailedSummaryRows: () async =>
            calls.add('platform_storage_failed_summary'),
        readAuditRows: () async => calls.add('storage_audit_logs'),
      );

      expect(snapshot.schemaAvailable, isFalse);
      expect(calls, ['platform_settings']);
    });

    test('rethrows 42501 permission denied without masking', () async {
      expect(
        () => loadStorageAdminSnapshot(
          readPlatformSettings: () async => throw const sb.PostgrestException(
            message: 'permission denied for table platform_settings',
            code: '42501',
          ),
          readOrganizations: () async => const [],
          readUsageRows: () async => const [],
          readProviderRows: () async => const [],
          readAggregateRows: () async => const [],
          readFailedSummaryRows: () async => const [],
          readAuditRows: () async => const [],
        ),
        throwsA(isA<sb.PostgrestException>()),
      );
    });

    test('aggregates cross-shop staging-shaped snapshot accurately', () async {
      final snapshot = await loadStorageAdminSnapshot(
        readPlatformSettings: () async => {
          'max_active_shops': 5,
          'initial_storage_quota_bytes': 5368709120,
        },
        readOrganizations: () async => [
          {'id': 'shop-a', 'name': 'Shop A'},
          {'id': 'shop-b', 'name': 'Shop B'},
        ],
        readUsageRows: () async => [
          {
            'organization_id': 'shop-a',
            'storage_quota_bytes': 1000,
            'storage_used_bytes': 850,
            'storage_reserved_bytes': 0,
            'uploads_disabled': false,
          },
          {
            'organization_id': 'shop-b',
            'storage_quota_bytes': 2000,
            'storage_used_bytes': 200,
            'storage_reserved_bytes': 50,
            'uploads_disabled': false,
          },
        ],
        readProviderRows: () async => [
          {
            'organization_id': 'shop-a',
            'provider_type': 'cloudflare_r2',
            'storage_class': 'private_media',
            'is_active': true,
          },
        ],
        readAggregateRows: () async => [
          {'organization_id': 'shop-a', 'media_item_count': 4},
          {'organization_id': 'shop-b', 'media_item_count': 1},
        ],
        readFailedSummaryRows: () async => const <Map<String, dynamic>>[],
        readAuditRows: () async => const <Map<String, dynamic>>[],
      );

      expect(snapshot.schemaAvailable, isTrue);
      expect(snapshot.activeShopCount, 2);
      expect(snapshot.totalUsedBytes, 1050);
      expect(snapshot.totalQuotaBytes, 3000);
      expect(snapshot.totalObjectCount, 5);
      expect(snapshot.shopsWithWarnings.length, 1);
      expect(snapshot.shopsWithWarnings.first.orgId, 'shop-a');
    });
  });

  group('loadShopStorageDetails', () {
    test('short-circuits on first missing table (PGRST205)', () async {
      final calls = <String>[];
      final details = await loadShopStorageDetails(
        orgId: 'shop-a',
        readUsageRow: () async {
          calls.add('organization_storage_usage');
          throw const sb.PostgrestException(
            message:
                "Could not find the table 'public.organization_storage_usage' in the schema cache",
            code: 'PGRST205',
          );
        },
        readAggregateRows: () async => calls.add('platform_storage_aggregates'),
        readSessionRows: () async =>
            calls.add('platform_storage_session_summary'),
        readAuditRows: () async => calls.add('storage_audit_logs'),
      );

      expect(details.schemaAvailable, isFalse);
      expect(details.hasUsageRecord, isFalse);
      expect(calls, ['organization_storage_usage']);
    });

    test('short-circuits on postgrest-2.7.2 wrapped 404 PGRST205', () async {
      final calls = <String>[];
      final details = await loadShopStorageDetails(
        orgId: 'shop-a',
        readUsageRow: () async {
          calls.add('organization_storage_usage');
          throw const sb.PostgrestException(
            message:
                '{"code":"PGRST205","details":null,"hint":null,"message":"Could not find the table \'public.organization_storage_usage\' in the schema cache"}',
            code: '404',
            details: '',
          );
        },
        readAggregateRows: () async => calls.add('platform_storage_aggregates'),
        readSessionRows: () async =>
            calls.add('platform_storage_session_summary'),
        readAuditRows: () async => calls.add('storage_audit_logs'),
      );

      expect(details.schemaAvailable, isFalse);
      expect(details.hasUsageRecord, isFalse);
      expect(calls, ['organization_storage_usage']);
    });

    test('rethrows 42501 permission denied without masking', () async {
      expect(
        () => loadShopStorageDetails(
          orgId: 'shop-a',
          readUsageRow: () async => throw const sb.PostgrestException(
            message: 'permission denied',
            code: '42501',
          ),
          readAggregateRows: () async => const [],
          readSessionRows: () async => const [],
          readAuditRows: () async => const [],
        ),
        throwsA(isA<sb.PostgrestException>()),
      );
    });
  });

  group('DashboardPage auth gating', () {
    testWidgets('does not mount shop stats providers while unauthenticated', (
      tester,
    ) async {
      var statsBuilt = false;
      var todayBuilt = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authServiceProvider.overrideWith(
              () => _FakeAuthService(const AuthState.unauthenticated()),
            ),
            dashboardStatsRepositoryProvider.overrideWith(() {
              statsBuilt = true;
              throw StateError('should not build while unauthenticated');
            }),
            dashboardTodayAppointmentsProvider.overrideWith((ref) {
              todayBuilt = true;
              throw StateError('should not build while unauthenticated');
            }),
          ],
          child: const MaterialApp(home: DashboardPage()),
        ),
      );
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(statsBuilt, isFalse);
      expect(todayBuilt, isFalse);
    });

    testWidgets('does not mount shop stats providers for platform su', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      var statsBuilt = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authServiceProvider.overrideWith(
              () => _FakeAuthService(
                AuthState.authenticated(_makeUser(role: UserRole.su, orgId: '')),
              ),
            ),
            dashboardStatsRepositoryProvider.overrideWith(() {
              statsBuilt = true;
              throw StateError('su must not query shop dashboard tables');
            }),
            platformShopsProvider.overrideWith((ref) async => const []),
            platformShopRequestsProvider.overrideWith((ref) async => const []),
            crashReportsProvider.overrideWith((ref) async => const []),
            storageAdminSnapshotProvider.overrideWith(
              (ref) async => const StorageAdminSnapshot.unavailable(),
            ),
          ],
          child: const MaterialApp(home: DashboardPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(statsBuilt, isFalse);
      expect(find.byType(PlatformDashboardPage), findsOneWidget);
      expect(find.textContaining('R2 storage is not enabled'), findsOneWidget);
      expect(find.text('TOTAL R2 USED'), findsNothing);
      expect(find.textContaining('Could not load storage summary'), findsNothing);
    });
  });

  group('Role isolation and storage unavailable UI', () {
    for (final role in [UserRole.admin, UserRole.artist]) {
      testWidgets('PlatformDashboardPage denies ${role.name}', (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authServiceProvider.overrideWith(
                () => _FakeAuthService(
                  AuthState.authenticated(
                    _makeUser(role: role, orgId: 'shop-a'),
                  ),
                ),
              ),
            ],
            child: const MaterialApp(home: PlatformDashboardPage()),
          ),
        );
        await tester.pump();
        expect(find.text('ACCESS DENIED: PLATFORM ADMIN ONLY'), findsOneWidget);
      });

      testWidgets('StorageManagementPage denies ${role.name}', (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authServiceProvider.overrideWith(
                () => _FakeAuthService(
                  AuthState.authenticated(
                    _makeUser(role: role, orgId: 'shop-a'),
                  ),
                ),
              ),
            ],
            child: const MaterialApp(home: StorageManagementPage()),
          ),
        );
        await tester.pump();
        expect(find.text('ACCESS DENIED: PLATFORM ADMIN ONLY'), findsOneWidget);
      });
    }

    testWidgets(
      'PlatformDashboardPage surfaces 42501 permission denied as error',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authServiceProvider.overrideWith(
                () => _FakeAuthService(
                  AuthState.authenticated(
                    _makeUser(role: UserRole.su, orgId: ''),
                  ),
                ),
              ),
              platformShopsProvider.overrideWith((ref) async => const []),
              platformShopRequestsProvider.overrideWith(
                (ref) async => const [],
              ),
              crashReportsProvider.overrideWith((ref) async => const []),
              storageAdminSnapshotProvider.overrideWith(
                (ref) async => throw const sb.PostgrestException(
                  message: 'permission denied',
                  code: '42501',
                ),
              ),
            ],
            child: const MaterialApp(home: PlatformDashboardPage()),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Could not load storage summary'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'StorageManagementPage shows neutral unavailable card when unmigrated',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authServiceProvider.overrideWith(
                () => _FakeAuthService(
                  AuthState.authenticated(
                    _makeUser(role: UserRole.su, orgId: ''),
                  ),
                ),
              ),
              storageAdminSnapshotProvider.overrideWith(
                (ref) async => const StorageAdminSnapshot.unavailable(),
              ),
            ],
            child: const MaterialApp(home: StorageManagementPage()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('R2 STORAGE NOT ENABLED'), findsOneWidget);
        expect(find.text('COULD NOT LOAD STORAGE DATA'), findsNothing);
      },
    );

    testWidgets(
      'SystemStatusPage resolves RECENT LOGS instead of spinning forever',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              orgLabelsProvider.overrideWith((ref) => const Stream.empty()),
            ],
            child: const MaterialApp(home: SystemStatusPage()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('The chronicles are empty.'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      },
    );

    testWidgets(
      'ShopStorageUsageSection shows unavailable notice with zero actions',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              platformShopStorageProvider('shop-a').overrideWith(
                (ref) async =>
                    const ShopStorageDetails.unavailable(orgId: 'shop-a'),
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: ShopStorageUsageSection(
                  shopId: 'shop-a',
                  shopName: 'Shop A',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('R2 storage is not enabled'), findsOneWidget);
        expect(find.text('RECONCILE'), findsNothing);
        expect(find.text('EDIT QUOTA'), findsNothing);
      },
    );
  });
}
