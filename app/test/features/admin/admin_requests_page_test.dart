import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/presentation/admin_requests_page.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';

class _SuRequestsAuthService extends AuthService {
  @override
  FutureOr<AuthState> build() {
    return AuthState.authenticated(
      User(
        id: 1,
        username: 'root',
        displayName: 'Platform Admin',
        role: UserRole.su,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      ),
    );
  }

  @override
  Stream<List<Map<String, dynamic>>> watchRequests() {
    return Stream.value([
      {
        'id': 'req-approved',
        'status': 'approved',
        'inviteToken': 'token-1',
        'email': 'kibblestattoosnbits@gmail.com',
        'shopName': 'Kibblestattoosnbits Shop',
        'shopId': 'kibblestattoosnbits-shop',
        'displayName': 'Kibblestattoosnbits',
      },
      {
        'id': 'req-pending',
        'status': 'pending',
        'inviteToken': '',
        'email': 'owner@example.com',
        'shopName': 'Another Very Long Pending Shop Name',
        'shopId': 'another-long-shop',
        'displayName': 'Pending Owner',
      },
    ]);
  }
}

void main() {
  testWidgets('approved request actions fit narrow mobile screens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWith(
            () => _SuRequestsAuthService(),
          ),
        ],
        child: const MaterialApp(home: AdminRequestsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SHOP REQUESTS REVIEW'), findsOneWidget);
    expect(find.text('APPROVED'), findsOneWidget);
    expect(find.text('PENDING'), findsOneWidget);

    final shareText = find.text('Share claim link with owner.');
    expect(shareText, findsOneWidget);
    final shareSize = tester.getSize(shareText);
    expect(shareSize.width, greaterThan(shareSize.height));
    expect(shareSize.height, lessThan(100));
    expect(tester.takeException(), isNull);
  });
}
