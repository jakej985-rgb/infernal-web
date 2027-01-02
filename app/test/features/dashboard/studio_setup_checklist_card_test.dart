import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/features/dashboard/presentation/widgets/studio_setup_checklist_card.dart';
import 'package:infernal_ink_steel/features/media/data/portfolio_storage_service.dart';
import 'package:infernal_ink_steel/features/media/domain/portfolio_models.dart';
import 'package:infernal_ink_steel/features/settings/data/settings_provider.dart';
import 'package:infernal_ink_steel/features/spots/data/spots_provider.dart';
import 'package:infernal_ink_steel/features/spots/domain/spot_models.dart';
import 'package:infernal_ink_steel/shared/core/services/integration_service.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';
import 'package:infernal_ink_steel/shared/util/shared_prefs_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuthService extends AuthService {
  _FakeAuthService(this.user);
  final User user;

  @override
  FutureOr<AuthState> build() => AuthState.authenticated(user);
}

User _makeUser(UserRole role) => User(
  id: 1,
  username: 'owner',
  displayName: 'Owner',
  role: role,
  orgId: 'shop-1',
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

Future<void> _pumpChecklist(
  WidgetTester tester, {
  required UserRole role,
  ShopSettings settings = const ShopSettings(),
  IntegrationConfig? integrationConfig,
  PortfolioStatus portfolio = PortfolioStatus.disconnected,
  EditableSpotProfile? spotProfile,
  Map<String, Object> initialPrefs = const {},
}) async {
  SharedPreferences.setMockInitialValues(initialPrefs);
  final prefs = await SharedPreferences.getInstance();
  final cfg = integrationConfig ?? IntegrationConfig.empty();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authServiceProvider.overrideWith(() => _FakeAuthService(_makeUser(role))),
        shopSettingsProvider.overrideWithValue(settings),
        watchIntegrationConfigProvider.overrideWith(
          (ref) => Stream<IntegrationConfig>.value(cfg),
        ),
        portfolioStatusProvider.overrideWith((ref) async => portfolio),
        mySpotProfileProvider.overrideWith((ref) async => spotProfile),
      ],
      child: const MaterialApp(
        home: Scaffold(body: StudioSetupChecklistCard()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('checklist hides for non-admin artist', (tester) async {
    await _pumpChecklist(tester, role: UserRole.artist);
    expect(find.text('STUDIO SETUP CHECKLIST'), findsNothing);
  });

  testWidgets('checklist shows progress for shop admin and dismisses per org', (
    tester,
  ) async {
    await _pumpChecklist(
      tester,
      role: UserRole.admin,
      settings: const ShopSettings(
        shopName: 'Ink & Steel Studio',
        timezone: 'America/Denver',
      ),
      integrationConfig: IntegrationConfig(
        google: GoogleIntegrationStatus(connected: true),
        smtp: SmtpIntegrationStatus(),
      ),
    );

    expect(find.text('STUDIO SETUP CHECKLIST'), findsOneWidget);
    expect(find.text('2 of 4 complete'), findsOneWidget);

    await tester.tap(find.text('DISMISS'));
    await tester.pumpAndSettle();
    expect(find.text('STUDIO SETUP CHECKLIST'), findsNothing);
  });

  testWidgets('checklist auto-hides when all 4 steps are complete', (
    tester,
  ) async {
    await _pumpChecklist(
      tester,
      role: UserRole.admin,
      settings: const ShopSettings(
        shopName: 'Ink & Steel Studio',
        timezone: 'America/Denver',
      ),
      integrationConfig: IntegrationConfig(
        google: GoogleIntegrationStatus(connected: true),
        smtp: SmtpIntegrationStatus(),
      ),
      portfolio: const PortfolioStatus(connected: true),
      spotProfile: const EditableSpotProfile(
        orgId: 'shop-1',
        orgType: 'shop',
        slug: 'ink-and-steel',
      ),
    );

    expect(find.text('STUDIO SETUP CHECKLIST'), findsNothing);
  });
}
