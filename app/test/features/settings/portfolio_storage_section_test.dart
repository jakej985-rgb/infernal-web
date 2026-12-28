import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/media/data/portfolio_storage_service.dart';
import 'package:infernal_ink_steel/features/settings/presentation/portfolio_storage_section.dart';
import 'package:infernal_ink_steel/shared/data/org_provider.dart';

class _MockPortfolioEdgeApi implements PortfolioEdgeApi {
  _MockPortfolioEdgeApi({
    List<Map<String, dynamic>>? providers,
    this.googleAvailable = false,
    this.oneDriveAvailable = false,
  }) : providers = providers ?? [];

  final List<Map<String, dynamic>> providers;
  bool googleAvailable;
  bool oneDriveAvailable;
  final List<String> actions = [];
  Map<String, dynamic>? lastConnectBody;
  String? lastDefaultConnectionId;
  String? lastDisconnectedConnectionId;

  Map<String, dynamic> _statusPayload() {
    final totalBytes = providers.fold<int>(
      0,
      (sum, p) => sum + ((p['portfolioBytesUsed'] as num?)?.toInt() ?? 0),
    );
    final totalItems = providers.fold<int>(
      0,
      (sum, p) => sum + ((p['portfolioItemCount'] as num?)?.toInt() ?? 0),
    );
    final primary = providers.isEmpty
        ? null
        : providers.firstWhere(
            (p) => p['isDefault'] == true,
            orElse: () => providers.first,
          );
    return {
      'status': 'ok',
      'connected': providers.isNotEmpty,
      'providerType': primary?['providerType'],
      'accountLabel': primary?['accountLabel'],
      'folderId': primary?['folderId'],
      'providers': providers,
      'totals': {
        'connectedCount': providers.length,
        'portfolioBytesUsed': totalBytes,
        'portfolioItemCount': totalItems,
      },
      'availableOAuth': {
        'googleDrive': googleAvailable,
        'onedrive': oneDriveAvailable,
      },
    };
  }

  @override
  Future<Map<String, dynamic>> invoke(
    String action,
    Map<String, dynamic> body,
  ) async {
    actions.add(action);
    switch (action) {
      case 'status':
      case 'refresh-quota':
        return _statusPayload();
      case 'connect-s3':
        lastConnectBody = body;
        final isFirst = providers.isEmpty;
        providers.add({
          'id': 'conn-s3',
          'providerType': 's3_compatible',
          'accountLabel': 'my-bucket (acct.r2.cloudflarestorage.com)',
          'folderId': 'portfolio',
          'isDefault': isFirst || body['setDefault'] == true,
          'portfolioBytesUsed': 0,
          'portfolioItemCount': 0,
        });
        return _statusPayload();
      case 'set-default':
        lastDefaultConnectionId = body['connectionId'] as String?;
        for (final p in providers) {
          p['isDefault'] = p['id'] == lastDefaultConnectionId;
        }
        return _statusPayload();
      case 'test-connection':
        return {'status': 'ok', 'accountLabel': 'my-bucket'};
      case 'disconnect':
        lastDisconnectedConnectionId = body['connectionId'] as String?;
        providers.removeWhere((p) => p['id'] == lastDisconnectedConnectionId);
        if (providers.isNotEmpty &&
            !providers.any((p) => p['isDefault'] == true)) {
          providers.first['isDefault'] = true;
        }
        return _statusPayload();
      default:
        return {'status': 'ok'};
    }
  }

  @override
  Future<String> startOAuth({
    required String provider,
    required String orgId,
    required String redirectUrl,
  }) async => 'https://oauth.example/start';
}

void main() {
  testWidgets('shows BYO S3/R2 form, disabled OAuth buttons when unconfigured, and connects', (
    tester,
  ) async {
    final api = _MockPortfolioEdgeApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orgIdProvider.overrideWithValue('shop-a'),
          portfolioEdgeApiProvider.overrideWithValue(api),
          portfolioIsSuperAdminProvider.overrideWithValue(false),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: PortfolioStorageSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final googleBtn = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('portfolio-connect-google-drive')),
    );
    final oneDriveBtn = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('portfolio-connect-onedrive')),
    );
    expect(googleBtn.onPressed, isNull);
    expect(oneDriveBtn.onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('portfolio-configure-s3')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('portfolio-s3-endpoint')),
      'https://acct.r2.cloudflarestorage.com',
    );
    await tester.enterText(
      find.byKey(const ValueKey('portfolio-s3-bucket')),
      'my-bucket',
    );
    await tester.enterText(
      find.byKey(const ValueKey('portfolio-s3-prefix')),
      'portfolio',
    );
    await tester.enterText(
      find.byKey(const ValueKey('portfolio-s3-access-key')),
      'TEST_ACCESS_KEY_ID',
    );
    await tester.enterText(
      find.byKey(const ValueKey('portfolio-s3-secret-key')),
      'TEST_SECRET_VALUE',
    );
    await tester.tap(find.byKey(const ValueKey('portfolio-s3-connect')));
    await tester.pumpAndSettle();

    expect(api.lastConnectBody?['bucket'], 'my-bucket');
    expect(
      find.byKey(const ValueKey('portfolio-test-connection-conn-s3')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('portfolio-disconnect-button-conn-s3')),
      findsOneWidget,
    );
    // Add-another-provider card stays visible after connecting one drive.
    expect(find.text('ADD ANOTHER PROVIDER'), findsOneWidget);
  });

  testWidgets('renders multiple providers with quotas, make-default, and refresh storage', (
    tester,
  ) async {
    final api = _MockPortfolioEdgeApi(
      googleAvailable: true,
      oneDriveAvailable: true,
      providers: [
        {
          'id': 'conn-gd',
          'providerType': 'google_drive',
          'accountLabel': 'shop@gmail.com',
          'isDefault': true,
          'portfolioBytesUsed': 4096,
          'portfolioItemCount': 3,
          'quotaTotalBytes': 16000,
          'quotaUsedBytes': 4000,
          'quotaRemainingBytes': 12000,
        },
        {
          'id': 'conn-od',
          'providerType': 'onedrive',
          'accountLabel': 'shop@outlook.com',
          'isDefault': false,
          'portfolioBytesUsed': 2048,
          'portfolioItemCount': 1,
          'quotaTotalBytes': 5000,
          'quotaUsedBytes': 1000,
          'quotaRemainingBytes': 4000,
        },
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orgIdProvider.overrideWithValue('shop-a'),
          portfolioEdgeApiProvider.overrideWithValue(api),
          portfolioIsSuperAdminProvider.overrideWithValue(false),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: PortfolioStorageSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('DEFAULT'), findsOneWidget);
    expect(find.text('ADD ANOTHER PROVIDER'), findsOneWidget);
    expect(find.textContaining('25%'), findsOneWidget);
    expect(find.textContaining('20%'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('portfolio-refresh-all-quota')));
    await tester.pumpAndSettle();
    expect(api.actions.contains('refresh-quota'), isTrue);

    await tester.tap(find.byKey(const ValueKey('portfolio-make-default-conn-od')));
    await tester.pumpAndSettle();
    expect(api.lastDefaultConnectionId, 'conn-od');
    expect(
      find.byKey(const ValueKey('portfolio-make-default-conn-gd')),
      findsOneWidget,
    );
  });

  testWidgets('hides shop controls and skips API calls for platform super-admin', (
    tester,
  ) async {
    final api = _MockPortfolioEdgeApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orgIdProvider.overrideWithValue('ADMIN'),
          portfolioEdgeApiProvider.overrideWithValue(api),
          portfolioIsSuperAdminProvider.overrideWithValue(true),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: PortfolioStorageSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(api.actions, isEmpty);
    expect(
      find.textContaining('individual shop admin accounts'),
      findsOneWidget,
    );
  });
}
