import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/platform_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/presentation/admin_requests_page.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';

class _SuRequestsAuthService extends AuthService {
  final List<({String requestId, String token})> refreshCalls = [];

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
  Future<void> refreshShopRequestInvite(
    String requestId,
    String inviteToken,
  ) async {
    refreshCalls.add((requestId: requestId, token: inviteToken));
  }

  @override
  Stream<List<Map<String, dynamic>>> watchRequests() {
    final now = DateTime.now().toUtc();
    return Stream.value([
      {
        'id': 'req-approved',
        'status': 'approved',
        'inviteToken': 'token-1',
        'email': 'kibblestattoosnbits@gmail.com',
        'shopName': 'Kibblestattoosnbits Shop',
        'shopId': 'kibblestattoosnbits-shop',
        'displayName': 'Kibblestattoosnbits',
        'requestedAt': now.toIso8601String(),
        'approvedAt': now.toIso8601String(),
      },
      {
        'id': 'req-expired',
        'status': 'approved',
        'inviteToken': 'token-old',
        'email': 'old@example.com',
        'shopName': 'Old Invite Shop',
        'shopId': 'old-invite-shop',
        'displayName': 'Old Owner',
        'requestedAt': now.subtract(const Duration(days: 10)).toIso8601String(),
        'approvedAt': now.subtract(const Duration(days: 8)).toIso8601String(),
      },
      {
        'id': 'req-pending',
        'status': 'pending',
        'inviteToken': '',
        'email': 'owner@example.com',
        'shopName': 'Another Very Long Pending Shop Name',
        'shopId': 'another-long-shop',
        'displayName': 'Pending Owner',
        'requestedAt': now.subtract(const Duration(minutes: 5)).toIso8601String(),
        'approvedAt': null,
      },
    ]);
  }
}

class _FakePlatformEmailActions extends PlatformEmailActions {
  _FakePlatformEmailActions(this.result);

  final PlatformEmailSendResult result;
  final List<({String to, String subject, String text})> sent = [];

  @override
  Future<PlatformEmailSendResult> sendEmail({
    required String to,
    required String subject,
    required String text,
  }) async {
    sent.add((to: to, subject: subject, text: text));
    return result;
  }
}

void main() {
  test('buildClaimLink builds a direct claim URL without a hash route', () {
    final link = buildClaimLink(
      Uri.parse('https://www.inkandsteel.xyz/'),
      'req-1',
      'token-1',
    );

    expect(
      link,
      'https://www.inkandsteel.xyz/register/claim?id=req-1&token=token-1',
    );
    expect(link, isNot(contains('/#')));
  });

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
    expect(find.text('EXPIRED'), findsOneWidget);
    expect(find.text('PENDING'), findsOneWidget);
    expect(find.text('REFRESH LINK'), findsOneWidget);
    expect(find.text('RESEND EMAIL'), findsOneWidget);

    final shareText = find.text('Share claim link with owner.');
    expect(shareText, findsOneWidget);
    final shareSize = tester.getSize(shareText);
    expect(shareSize.width, greaterThan(shareSize.height));
    expect(shareSize.height, lessThan(100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('email invite falls back to system email when no connection exists', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final actions = _FakePlatformEmailActions(
      const PlatformEmailSendResult(sent: false, fallback: 'system'),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWith(() => _SuRequestsAuthService()),
          platformEmailActionsProvider.overrideWithValue(actions),
        ],
        child: const MaterialApp(home: AdminRequestsPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('EMAIL INVITE'));
    await tester.tap(find.text('EMAIL INVITE'));
    await tester.pumpAndSettle();

    expect(actions.sent, hasLength(1));
    expect(actions.sent.single.to, 'kibblestattoosnbits@gmail.com');
    expect(actions.sent.single.subject, contains('Kibblestattoosnbits Shop'));
    expect(
      find.textContaining('No SMTP connection. Opening system email'),
      findsOneWidget,
    );
  });

  testWidgets('email invite sends through SMTP when connected', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final actions = _FakePlatformEmailActions(
      const PlatformEmailSendResult(sent: true, fallback: 'system'),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWith(() => _SuRequestsAuthService()),
          platformEmailActionsProvider.overrideWithValue(actions),
        ],
        child: const MaterialApp(home: AdminRequestsPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('EMAIL INVITE'));
    await tester.tap(find.text('EMAIL INVITE'));
    await tester.pumpAndSettle();

    expect(actions.sent, hasLength(1));
    expect(find.text('Invitation email sent. Claim link copied.'), findsOneWidget);
    expect(find.textContaining('No SMTP connection'), findsNothing);
  });

  testWidgets('refreshes an expired invite link', (tester) async {
    final auth = _SuRequestsAuthService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWith(() => auth)],
        child: const MaterialApp(home: AdminRequestsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('EXPIRED'), findsOneWidget);
    expect(
      find.text('Invite link expired. Send a new link to the owner.'),
      findsOneWidget,
    );

    await tester.tap(find.text('REFRESH LINK'));
    await tester.pumpAndSettle();

    expect(auth.refreshCalls.length, 1);
    expect(auth.refreshCalls.single.requestId, 'req-expired');
    expect(auth.refreshCalls.single.token, isNotEmpty);
    expect(auth.refreshCalls.single.token, isNot('token-old'));
  });
}
