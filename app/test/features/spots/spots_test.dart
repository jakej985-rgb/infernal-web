import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/spots/data/spots_provider.dart';
import 'package:infernal_ink_steel/features/spots/domain/spot_models.dart';
import 'package:infernal_ink_steel/features/spots/presentation/linked_spots_section.dart';
import 'package:infernal_ink_steel/features/spots/presentation/public_spot_page.dart';

void main() {
  testWidgets('PublicSpotPage renders active contractor profile and hides unsafe URLs', (
    tester,
  ) async {
    const profile = PublicSpotProfile(
      slug: 'alex-ink',
      displayName: 'Alex Rivera Tattoo',
      orgType: 'contractor',
      parentName: 'Ink & Steel Main',
      accentColor: '#d33a3a',
      publicBio: 'Fine line and blackwork by appointment.',
      publicHours: 'Tue–Sat 11am–7pm',
      publicContactUrl: 'javascript:alert(1)',
    );
    expect(profile.safeContactUrl, isNull);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          publicSpotProfileProvider('alex-ink')
              .overrideWith((_) async => profile),
        ],
        child: const MaterialApp(home: PublicSpotPage(slug: 'alex-ink')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('INDEPENDENT CONTRACTOR'), findsOneWidget);
    expect(find.byKey(const ValueKey('public-spot-name')), findsOneWidget);
    expect(find.text('Alex Rivera Tattoo'), findsOneWidget);
    expect(find.text('at Ink & Steel Main'), findsOneWidget);
    expect(find.text('Fine line and blackwork by appointment.'), findsOneWidget);
    expect(find.text('Tue–Sat 11am–7pm'), findsOneWidget);
    expect(find.byKey(const ValueKey('public-spot-copy-link')), findsNothing);
  });

  testWidgets('PublicSpotPage renders unavailable state when profile is null', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          publicSpotProfileProvider('missing-spot')
              .overrideWith((_) async => null),
        ],
        child: const MaterialApp(home: PublicSpotPage(slug: 'missing-spot')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('public-spot-not-found')), findsOneWidget);
    expect(find.text('SPOT NOT AVAILABLE'), findsOneWidget);
  });

  testWidgets('LinkedSpotsSection shows narrow summary rows and empty state', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          myChildOrgsProvider.overrideWith(
            (_) async => const [
              ChildOrgSummary(
                id: 'con-1',
                name: 'Alex Ink',
                orgType: 'contractor',
                status: 'active',
                slug: 'alex-ink',
              ),
              ChildOrgSummary(
                id: 'sub-1',
                name: 'Westside Room',
                orgType: 'sub_shop',
                status: 'suspended',
              ),
            ],
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: LinkedSpotsSection())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Alex Ink'), findsOneWidget);
    expect(find.text('Contractor'), findsOneWidget);
    expect(find.text('· /s/alex-ink'), findsOneWidget);
    expect(find.text('Westside Room'), findsOneWidget);
    expect(find.text('· suspended'), findsOneWidget);
    expect(find.byKey(const ValueKey('linked-spot-open-con-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('linked-spot-open-sub-1')), findsNothing);
  });
}
