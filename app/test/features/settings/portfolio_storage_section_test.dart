import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/media/data/portfolio_storage_service.dart';
import 'package:infernal_ink_steel/features/settings/presentation/portfolio_storage_section.dart';
import 'package:infernal_ink_steel/shared/data/org_provider.dart';

class _MockPortfolioEdgeApi implements PortfolioEdgeApi {
  bool connected = false;
  bool googleAvailable = false;
  bool oneDriveAvailable = false;
  final List<String> actions = [];
  Map<String, dynamic>? lastConnectBody;

  @override
  Future<Map<String, dynamic>> invoke(
    String action,
    Map<String, dynamic> body,
  ) async {
    actions.add(action);
    switch (action) {
      case 'status':
        return {
          'status': 'ok',
          'connected': connected,
          'providerType': connected ? 's3_compatible' : null,
          'accountLabel': connected ? 'my-bucket (acct.r2.cloudflarestorage.com)' : null,
          'folderId': connected ? 'portfolio' : null,
          'availableOAuth': {
            'googleDrive': googleAvailable,
            'onedrive': oneDriveAvailable,
          },
        };
      case 'connect-s3':
        lastConnectBody = body;
        connected = true;
        return {'status': 'ok'};
      case 'test-connection':
        return {'status': 'ok', 'accountLabel': 'my-bucket'};
      case 'disconnect':
        connected = false;
        return {'status': 'ok'};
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
    expect(find.byKey(const ValueKey('portfolio-test-connection')), findsOneWidget);
    expect(find.byKey(const ValueKey('portfolio-disconnect-button')), findsOneWidget);
  });
}
