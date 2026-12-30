import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/media/data/portfolio_storage_service.dart';
import 'package:infernal_ink_steel/features/media/domain/media_models.dart';
import 'package:infernal_ink_steel/features/media/domain/portfolio_models.dart';
import 'package:infernal_ink_steel/features/media/presentation/portfolio_gallery_section.dart';

final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

const _stencilItem = PortfolioItem(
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

const _portfolioItem = PortfolioItem(
  id: 'item-2',
  organizationId: 'staging-shop-a',
  uploadedBy: 'user-1',
  providerConnectionId: 'conn-1',
  providerType: StorageProviderType.googleDrive,
  clientId: 'client-1',
  clientName: 'RC TestClient',
  assetType: 'portfolio',
  originalFilename: 'rc-client-portfolio.webp',
  contentType: 'image/webp',
  fileSizeBytes: 86,
  title: 'rc-client-portfolio',
);

const _status = PortfolioStatus(
  connected: true,
  providerType: StorageProviderType.googleDrive,
  accountLabel: 'studio@example.com',
  providers: [
    PortfolioProviderConnection(
      id: 'conn-1',
      providerType: StorageProviderType.googleDrive,
      accountLabel: 'studio@example.com',
      isDefault: true,
      portfolioBytesUsed: 176,
      portfolioItemCount: 2,
    ),
  ],
  totals: PortfolioStorageTotals(
    connectedCount: 1,
    portfolioBytesUsed: 176,
    portfolioItemCount: 2,
  ),
);

Widget _wrap(MediaCategory? filter, List<PortfolioItem> items) {
  return ProviderScope(
    overrides: [
      portfolioStatusProvider.overrideWith((_) async => _status),
      portfolioItemsProvider.overrideWith((_) async => items),
      portfolioImageBytesProvider('item-1').overrideWith((_) async => _tinyPng),
      portfolioImageBytesProvider('item-2').overrideWith((_) async => _tinyPng),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PortfolioGallerySection(filter: filter),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('tapping an external portfolio tile opens the full viewer dialog', (
    tester,
  ) async {
    await tester.pumpWidget(_wrap(null, const [_stencilItem]));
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

  testWidgets('filters external Drive items by All, Portfolio, and Stencils', (
    tester,
  ) async {
    // All -> both items
    await tester.pumpWidget(_wrap(null, const [_stencilItem, _portfolioItem]));
    await tester.pumpAndSettle();
    expect(find.text('PORTFOLIO · 2 ITEMS · 1 DRIVE'), findsOneWidget);
    expect(find.byKey(const ValueKey('portfolio-tile-item-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('portfolio-tile-item-2')), findsOneWidget);

    // Portfolio -> hides Stencil
    await tester.pumpWidget(
      _wrap(MediaCategory.portfolio, const [_stencilItem, _portfolioItem]),
    );
    await tester.pumpAndSettle();
    expect(find.text('PORTFOLIO · 1 ITEM · 1 DRIVE'), findsOneWidget);
    expect(find.byKey(const ValueKey('portfolio-tile-item-1')), findsNothing);
    expect(find.byKey(const ValueKey('portfolio-tile-item-2')), findsOneWidget);

    // Stencils -> shows only Stencil
    await tester.pumpWidget(
      _wrap(MediaCategory.appointmentImage, const [_stencilItem, _portfolioItem]),
    );
    await tester.pumpAndSettle();
    expect(find.text('STENCILS · 1 ITEM · 1 DRIVE'), findsOneWidget);
    expect(find.byKey(const ValueKey('portfolio-tile-item-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('portfolio-tile-item-2')), findsNothing);
  });
}
