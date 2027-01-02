import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/reports/data/stats_provider.dart';
import 'package:infernal_ink_steel/features/reports/presentation/stats_overview_page.dart';
import 'package:infernal_ink_steel/shared/data/infernal_labels_provider.dart';
import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';

class _FakeLabelMode extends LabelModeNotifier {
  @override
  String build() => kLabelModeStandard;
}

void main() {
  testWidgets('StatsOverviewPage renders cleanly at 375x812 phone viewport', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final stats = ShopOverviewStats(
      totalRevenue: 12450.0,
      totalClients: 84,
      completedAppointments: 61,
      upcomingAppointments: 12,
      depositsCollected: 2400.0,
      pendingDeposits: 600.0,
      appointmentsByStatus: const {'completed': 61, 'scheduled': 12},
      revenueOverTime: [
        RevenueDataPoint(date: DateTime(2027, 1, 1), amount: 850),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          labelModeProvider.overrideWith(_FakeLabelMode.new),
          orgLabelsProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
          shopOverviewStatsProvider.overrideWith((ref) => Stream.value(stats)),
        ],
        child: const MaterialApp(home: StatsOverviewPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('REVENUE'), findsOneWidget);
    expect(find.text('DEPOSITS COLLECTED'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
