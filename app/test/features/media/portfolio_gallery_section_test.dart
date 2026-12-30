import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/media/data/portfolio_storage_service.dart';
import 'package:infernal_ink_steel/features/media/domain/media_models.dart';
import 'package:infernal_ink_steel/features/media/domain/portfolio_models.dart';
import 'package:infernal_ink_steel/features/media/presentation/portfolio_gallery_section.dart';

// 1x1 transparent PNG
final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

void main() {
  testWidgets('tapping an external portfolio tile opens the full viewer dialog', (
    tester,
  ) async {
    const item = PortfolioItem(
      id: 'item-1',
      organizationId: 'staging-shop-a',
      uploadedBy: 'user-1',
      providerConnectionId: 'conn-1',
      providerType: StorageProviderType.googleDrive,
      clientId: 'client-1',
      clientName: 'RC TestClient',
      assetType: 'stencil',
      originalFilename: 'rc-client-stencil.webp',
      contentType: 'image/webp',
      fileSizeBytes: 90,
      title: 'rc-client-stencil',
    );
    const status = PortfolioStatus(
      connected: true,
      providerType: StorageProviderType.googleDrive,
      accountLabel: 'studio@example.com',
      providers: [
        PortfolioProviderConnection(
          id: 'conn-1',
          providerType: StorageProviderType.googleDrive,
          accountLabel: 'studio@example.com',
          isDefault: true,
          portfolioBytesUsed: 90,
          portfolioItemCount: 1,
        ),
      ],
      totals: PortfolioStorageTotals(
        connectedCount: 1,
        portfolioBytesUsed: 90,
        portfolioItemCount: 1,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          portfolioStatusProvider.overrideWith((_) async => status),
          portfolioItemsProvider.overrideWith((_) async => const [item]),
          portfolioImageBytesProvider('item-1')
              .overrideWith((_) async => _tinyPng),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PortfolioGallerySection(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('PORTFOLIO · 1 ITEM · 1 DRIVE'), findsOneWidget);
    expect(find.byKey(const ValueKey('portfolio-viewer-item-1')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('portfolio-tile-tap-item-1')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('portfolio-viewer-item-1')), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('Provider: Google Drive'), findsOneWidget);
    expect(find.text('Type: Stencil'), findsOneWidget);
    expect(find.text('Client: RC TestClient'), findsOneWidget);
    expect(find.text('rc-client-stencil.webp · image/webp'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('portfolio-viewer-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('portfolio-viewer-item-1')), findsNothing);
  });
}
