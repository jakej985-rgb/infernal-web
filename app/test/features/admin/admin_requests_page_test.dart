import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/platform_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/domain/shop_invite.dart';
import 'package:infernal_ink_steel/features/admin/presentation/admin_requests_page.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';
import 'package:infernal_ink_steel/shared/presentation/widgets/neon_plate.dart';

Map<String, dynamic> _claimedRequest(DateTime now) => {
      'id': 'req-claimed',
      'status': 'claimed',
      'inviteToken': 'token-claimed',
      'email': 'claimed@example.com',
      'shopName': 'Claimed Sanctum',
      'shopId': 'claimed-sanctum',
      'displayName': 'Claimed Owner',
      'requestedAt': now.subtract(const Duration(days: 3)).toIso8601String(),
      'approvedAt': now.subtract(const Duration(days: 2)).toIso8601String(),
    };

List<Map<String, dynamic>> _sampleRequests(DateTime now) => [
      _claimedRequest(now),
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
    ];

class _SuRequestsAuthService extends AuthService {
  _SuRequestsAuthService({List<Map<String, dynamic>>? requests})
      : requests = requests ?? _sampleRequests(DateTime.now().toUtc());

  final List<Map<String, dynamic>> requests;
  final List<({String requestId, String token})> refreshCalls = [];
  final List<String> cancelCalls = [];
  bool failCancel = false;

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
  Future<void> cancelShopRequest(String requestId) async {
    if (failCancel) throw Exception('cancel failed');
    cancelCalls.add(requestId);
  }

  @override
  Stream<List<Map<String, dynamic>>> watchRequests() =>
      Stream.value(requests);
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

Finder _inRequestCard(String shopName, String text) => find.descendant(
      of: find
          .ancestor(
            of: find.text(shopName.toUpperCase()),
            matching: find.byType(NeonPlate),
          )
          .first,
      matching: find.text(text),
    );

void main() {
  test('hides claimed request status from review lists', () {
    expect(isVisibleShopRequestStatus('claimed'), isFalse);
    expect(isVisibleShopRequestStatus('approved'), isTrue);
    expect(isVisibleShopRequestStatus('cancelled'), isTrue);
    expect(isVisibleShopRequestStatus(null), isTrue);
  });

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
    expect(find.text('CLAIMED SANCTUM'), findsNothing);
    expect(find.text('CLAIMED'), findsNothing);
    expect(find.text('CANCEL'), findsNWidgets(2));
    expect(
      _inRequestCard('Kibblestattoosnbits Shop', 'CANCEL'),
      findsOneWidget,
    );
    expect(_inRequestCard('Old Invite Shop', 'CANCEL'), findsOneWidget);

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

  testWidgets('hides claimed requests from the review list', (tester) async {
    final auth = _SuRequestsAuthService(
      requests: [_claimedRequest(DateTime.now().toUtc())],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWith(() => auth)],
        child: const MaterialApp(home: AdminRequestsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('NO SHOP REQUESTS FOUND'), findsOneWidget);
    expect(find.text('CLAIMED SANCTUM'), findsNothing);
    expect(find.text('CLAIMED'), findsNothing);
  });

  testWidgets('cancels an approved invite only after confirm', (
    tester,
  ) async {
    final auth = _SuRequestsAuthService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWith(() => auth)],
        child: const MaterialApp(home: AdminRequestsPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(_inRequestCard('Kibblestattoosnbits Shop', 'CANCEL'));
    await tester.pumpAndSettle();
    expect(find.text('CANCEL INVITE?'), findsOneWidget);
    expect(find.textContaining('claim link will stop working'), findsOneWidget);

    await tester.tap(find.text('KEEP INVITE'));
    await tester.pumpAndSettle();
    expect(auth.cancelCalls, isEmpty);

    await tester.tap(_inRequestCard('Kibblestattoosnbits Shop', 'CANCEL'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CANCEL INVITE'));
    await tester.pumpAndSettle();

    expect(auth.cancelCalls, ['req-approved']);
    expect(find.text('Invite cancelled.'), findsOneWidget);
  });

  testWidgets('cancels an expired invite', (tester) async {
    final auth = _SuRequestsAuthService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWith(() => auth)],
        child: const MaterialApp(home: AdminRequestsPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, -250));
    await tester.pumpAndSettle();
    await tester.tap(_inRequestCard('Old Invite Shop', 'CANCEL'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CANCEL INVITE'));
    await tester.pumpAndSettle();

    expect(auth.cancelCalls, ['req-expired']);
    expect(find.text('Invite cancelled.'), findsOneWidget);
  });

  testWidgets('shows an error when cancelling an invite fails', (
    tester,
  ) async {
    final auth = _SuRequestsAuthService()..failCancel = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWith(() => auth)],
        child: const MaterialApp(home: AdminRequestsPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(_inRequestCard('Kibblestattoosnbits Shop', 'CANCEL'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CANCEL INVITE'));
    await tester.pumpAndSettle();

    expect(find.text('Failed to cancel invite: cancel failed'), findsOneWidget);
  });

  testWidgets('shows a cancelled invite as cancelled', (tester) async {
    final now = DateTime.now().toUtc();
    final auth = _SuRequestsAuthService(
      requests: [
        {
          'id': 'req-cancelled',
          'status': 'cancelled',
          'inviteToken': null,
          'email': 'owner@example.com',
          'shopName': 'Cancelled Shop',
          'shopId': 'cancelled-shop',
          'displayName': 'Cancelled Owner',
          'requestedAt': now.toIso8601String(),
          'approvedAt': now.toIso8601String(),
        },
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWith(() => auth)],
        child: const MaterialApp(home: AdminRequestsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('CANCELLED'), findsOneWidget);
    expect(find.text('This invitation has been cancelled.'), findsOneWidget);
    expect(find.text('CANCEL'), findsNothing);
  });
}
