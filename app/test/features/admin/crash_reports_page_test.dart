import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/platform_admin_providers.dart';
import 'package:infernal_ink_steel/features/admin/presentation/crash_reports_page.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_service.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';

class _SuAuthService extends AuthService {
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
}

CrashReport _report({
  required String id,
  required String errorMessage,
  required DateTime createdAt,
  bool resolved = false,
  String appVersion = '1.0.4',
  String platform = 'web',
}) {
  return CrashReport(
    id: id,
    createdAt: createdAt,
    appVersion: appVersion,
    platform: platform,
    route: '/home',
    userEmail: null,
    errorMessage: errorMessage,
    stackTrace: '',
    resolved: resolved,
  );
}

CrashReport _withResolved(CrashReport report, bool resolved) {
  return CrashReport(
    id: report.id,
    createdAt: report.createdAt,
    appVersion: report.appVersion,
    platform: report.platform,
    route: report.route,
    userEmail: report.userEmail,
    errorMessage: report.errorMessage,
    stackTrace: report.stackTrace,
    resolved: resolved,
  );
}

class _FakeActions extends CrashReportActions {
  _FakeActions(this.reports);

  List<CrashReport> reports;
  String fullStackTrace = '';
  Object? resolveError;
  Object? deleteError;
  final List<({String id, bool resolved})> resolveCalls = [];
  final List<String> deleteCalls = [];
  final List<({List<String> ids, bool resolved})> groupResolveCalls = [];
  final List<List<String>> groupDeleteCalls = [];
  final List<DateTime> pruneCutoffs = [];

  @override
  Future<void> setResolved(String id, bool resolved) async {
    if (resolveError != null) throw resolveError!;
    resolveCalls.add((id: id, resolved: resolved));
    reports = [
      for (final report in reports)
        if (report.id == id) _withResolved(report, resolved) else report,
    ];
  }

  @override
  Future<void> delete(String id) async {
    if (deleteError != null) throw deleteError!;
    deleteCalls.add(id);
    reports = reports.where((report) => report.id != id).toList();
  }

  @override
  Future<CrashReport> fetchFull(String id) async {
    final report = reports.firstWhere((item) => item.id == id);
    return CrashReport(
      id: report.id,
      createdAt: report.createdAt,
      appVersion: report.appVersion,
      platform: report.platform,
      route: report.route,
      userEmail: report.userEmail,
      errorMessage: report.errorMessage,
      stackTrace: fullStackTrace,
      resolved: report.resolved,
    );
  }

  @override
  Future<void> setGroupResolved(Iterable<String> ids, bool resolved) async {
    final list = ids.toList();
    groupResolveCalls.add((ids: list, resolved: resolved));
    reports = [
      for (final report in reports)
        if (list.contains(report.id))
          _withResolved(report, resolved)
        else
          report,
    ];
  }

  @override
  Future<void> deleteGroup(Iterable<String> ids) async {
    final list = ids.toList();
    groupDeleteCalls.add(list);
    reports = reports.where((report) => !list.contains(report.id)).toList();
  }

  @override
  Future<int> deleteResolvedBefore(DateTime cutoff) async {
    pruneCutoffs.add(cutoff);
    return 2;
  }
}

Widget _buildApp({
  required _FakeActions actions,
  Map<String, CrashAlertState> alertStates = const {},
  bool withDrawer = false,
}) {
  return ProviderScope(
    overrides: [
      authServiceProvider.overrideWith(() => _SuAuthService()),
      crashReportsProvider.overrideWith((ref) async => actions.reports),
      crashAlertStatesProvider.overrideWith((ref) async => alertStates),
      crashReportActionsProvider.overrideWithValue(actions),
    ],
    child: MaterialApp(
      home: withDrawer
          ? const Scaffold(
              drawer: Drawer(child: Text('NAV MENU')),
              body: CrashReportsPage(),
            )
          : const CrashReportsPage(),
    ),
  );
}

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _openDetailDialog(WidgetTester tester) async {
  await tester.tap(find.text('Boom'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Dec 21, 2026 12:00 · web · v1.0.4'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows a menu button on narrow screens and opens the drawer', (
    tester,
  ) async {
    _setSize(tester, const Size(320, 700));
    final actions = _FakeActions([
      _report(
        id: 'a1',
        errorMessage: 'Boom',
        createdAt: DateTime(2026, 12, 21, 12),
      ),
    ]);

    await tester.pumpWidget(_buildApp(actions: actions, withDrawer: true));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Open navigation menu'), findsOneWidget);
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    expect(find.text('NAV MENU'), findsOneWidget);
  });

  testWidgets('keeps group expansion with its group after a delete', (
    tester,
  ) async {
    final actions = _FakeActions([
      _report(
        id: 'a1',
        errorMessage: 'Boom',
        createdAt: DateTime(2026, 12, 21, 12),
      ),
      _report(
        id: 'b1',
        errorMessage: 'Other failure',
        createdAt: DateTime(2026, 12, 21, 10),
      ),
    ]);

    await tester.pumpWidget(_buildApp(actions: actions));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Boom'));
    await tester.pumpAndSettle();
    expect(find.text('Dec 21, 2026 12:00 · web · v1.0.4'), findsOneWidget);

    await tester.tap(find.byTooltip('Group actions').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete group'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DELETE'));
    await tester.pumpAndSettle();

    expect(actions.groupDeleteCalls, [
      ['a1'],
    ]);
    expect(find.text('Other failure'), findsOneWidget);
    expect(find.text('Dec 21, 2026 10:00 · web · v1.0.4'), findsNothing);
    expect(find.text('Dec 21, 2026 12:00 · web · v1.0.4'), findsNothing);
  });

  testWidgets('resolves a group from the group menu', (tester) async {
    final actions = _FakeActions([
      _report(
        id: 'a1',
        errorMessage: 'Boom',
        createdAt: DateTime(2026, 12, 21, 12),
      ),
      _report(
        id: 'a2',
        errorMessage: 'Boom',
        createdAt: DateTime(2026, 12, 21, 11),
      ),
    ]);

    await tester.pumpWidget(_buildApp(actions: actions));
    await tester.pumpAndSettle();

    expect(find.text('OPEN'), findsOneWidget);
    await tester.tap(find.byTooltip('Group actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resolve group'));
    await tester.pumpAndSettle();

    expect(actions.groupResolveCalls.length, 1);
    expect(actions.groupResolveCalls.single.resolved, true);
    expect(actions.groupResolveCalls.single.ids.toSet(), {'a1', 'a2'});
    expect(find.text('RESOLVED'), findsOneWidget);
    expect(find.text('Error group resolved.'), findsOneWidget);
  });

  testWidgets('shows alert status on the group card', (tester) async {
    final actions = _FakeActions([
      _report(
        id: 'a1',
        errorMessage: 'Boom',
        createdAt: DateTime(2026, 12, 21, 12),
      ),
      _report(
        id: 'b1',
        errorMessage: 'Other failure',
        createdAt: DateTime(2026, 12, 21, 10),
      ),
    ]);

    await tester.pumpWidget(
      _buildApp(
        actions: actions,
        alertStates: {
          'Boom': CrashAlertState(
            errorMessage: 'Boom',
            lastAlertedAt: DateTime(2026, 12, 21, 9),
            lastAttemptAt: DateTime(2026, 12, 21, 11, 30),
            lastStatus: 'failed',
            lastError: 'HTTP 503',
          ),
          'Other failure': CrashAlertState(
            errorMessage: 'Other failure',
            lastAlertedAt: DateTime(2026, 12, 21, 9),
            lastAttemptAt: DateTime(2026, 12, 21, 9),
            lastStatus: 'sent',
          ),
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Alert failed: HTTP 503'), findsOneWidget);
    expect(
      find.textContaining('Last alert: Dec 21, 2026 09:00'),
      findsOneWidget,
    );
  });

  testWidgets('filters groups by search text and status', (tester) async {
    final actions = _FakeActions([
      _report(
        id: 'a1',
        errorMessage: 'Boom',
        createdAt: DateTime(2026, 12, 21, 12),
      ),
      _report(
        id: 'b1',
        errorMessage: 'Other failure',
        createdAt: DateTime(2026, 12, 21, 10),
        resolved: true,
      ),
    ]);

    await tester.pumpWidget(_buildApp(actions: actions));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'boom');
    await tester.pumpAndSettle();
    expect(find.text('Boom'), findsOneWidget);
    expect(find.text('Other failure'), findsNothing);
    expect(
      find.textContaining('Filtered · 1 error group · 1 report'),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField), 'nothing matches');
    await tester.pumpAndSettle();
    expect(find.text('No error groups match the filters.'), findsOneWidget);
  });

  testWidgets('resolves a report from the detail dialog', (tester) async {
    final actions = _FakeActions([
      _report(
        id: 'a1',
        errorMessage: 'Boom',
        createdAt: DateTime(2026, 12, 21, 12),
      ),
    ]);

    await tester.pumpWidget(_buildApp(actions: actions));
    await tester.pumpAndSettle();
    await _openDetailDialog(tester);

    await tester.tap(find.text('MARK RESOLVED'));
    await tester.pumpAndSettle();

    expect(actions.resolveCalls, [(id: 'a1', resolved: true)]);
    expect(find.text('CRASH REPORT'), findsNothing);
    expect(find.text('Crash report updated.'), findsOneWidget);
  });

  testWidgets('reopens a resolved report from the detail dialog', (
    tester,
  ) async {
    final actions = _FakeActions([
      _report(
        id: 'a1',
        errorMessage: 'Boom',
        createdAt: DateTime(2026, 12, 21, 12),
        resolved: true,
      ),
    ]);

    await tester.pumpWidget(_buildApp(actions: actions));
    await tester.pumpAndSettle();
    await _openDetailDialog(tester);

    expect(find.text('REOPEN'), findsOneWidget);
    await tester.tap(find.text('REOPEN'));
    await tester.pumpAndSettle();

    expect(actions.resolveCalls, [(id: 'a1', resolved: false)]);
    expect(find.text('CRASH REPORT'), findsNothing);
    expect(find.text('Crash report updated.'), findsOneWidget);
  });

  testWidgets('keeps the detail dialog open when resolve fails', (
    tester,
  ) async {
    final actions = _FakeActions([
      _report(
        id: 'a1',
        errorMessage: 'Boom',
        createdAt: DateTime(2026, 12, 21, 12),
      ),
    ]);
    actions.resolveError = Exception('network down');

    await tester.pumpWidget(_buildApp(actions: actions));
    await tester.pumpAndSettle();
    await _openDetailDialog(tester);

    await tester.tap(find.text('MARK RESOLVED'));
    await tester.pumpAndSettle();

    expect(find.text('CRASH REPORT'), findsOneWidget);
    expect(find.text('network down'), findsOneWidget);
    expect(find.text('MARK RESOLVED'), findsOneWidget);
  });

  testWidgets('deletes a report from the detail dialog after confirmation', (
    tester,
  ) async {
    final actions = _FakeActions([
      _report(
        id: 'a1',
        errorMessage: 'Boom',
        createdAt: DateTime(2026, 12, 21, 12),
      ),
    ]);

    await tester.pumpWidget(_buildApp(actions: actions));
    await tester.pumpAndSettle();
    await _openDetailDialog(tester);

    await tester.tap(find.text('DELETE'));
    await tester.pumpAndSettle();
    expect(find.text('DELETE CRASH REPORT?'), findsOneWidget);
    expect(actions.deleteCalls, isEmpty);

    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();
    expect(actions.deleteCalls, isEmpty);
    expect(find.text('CRASH REPORT'), findsOneWidget);
    expect(find.text('DELETE CRASH REPORT?'), findsNothing);

    await tester.tap(find.text('DELETE'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, 'DELETE'));
    await tester.pumpAndSettle();

    expect(actions.deleteCalls, ['a1']);
    expect(find.text('CRASH REPORT'), findsNothing);
    expect(find.text('Crash report deleted.'), findsOneWidget);
    expect(find.text('No crash reports received.'), findsOneWidget);
  });

  testWidgets('filters groups by status from the dropdown', (tester) async {
    final actions = _FakeActions([
      _report(
        id: 'a1',
        errorMessage: 'Boom',
        createdAt: DateTime(2026, 12, 21, 12),
      ),
      _report(
        id: 'b1',
        errorMessage: 'Other failure',
        createdAt: DateTime(2026, 12, 21, 10),
        resolved: true,
      ),
    ]);

    await tester.pumpWidget(_buildApp(actions: actions));
    await tester.pumpAndSettle();
    expect(find.text('Boom'), findsOneWidget);
    expect(find.text('Other failure'), findsOneWidget);

    await tester.tap(find.text('All statuses'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open').last);
    await tester.pumpAndSettle();
    expect(find.text('Boom'), findsOneWidget);
    expect(find.text('Other failure'), findsNothing);
    expect(
      find.textContaining('Filtered · 1 error group · 1 report'),
      findsOneWidget,
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resolved').last);
    await tester.pumpAndSettle();
    expect(find.text('Boom'), findsNothing);
    expect(find.text('Other failure'), findsOneWidget);

    await tester.tap(find.text('CLEAR FILTERS'));
    await tester.pumpAndSettle();
    expect(find.text('Boom'), findsOneWidget);
    expect(find.text('Other failure'), findsOneWidget);
    expect(find.text('All statuses'), findsOneWidget);
  });

  testWidgets('fits the detail dialog at 320 width and loads the stack trace', (
    tester,
  ) async {
    _setSize(tester, const Size(320, 700));
    final actions = _FakeActions([
      _report(
        id: 'a1',
        errorMessage: 'Boom',
        createdAt: DateTime(2026, 12, 21, 12),
      ),
    ]);
    actions.fullStackTrace =
        'Error: boom\n${List.generate(40, (i) => '    at frame$i (file.dart:$i:1)').join('\n')}';

    await tester.pumpWidget(_buildApp(actions: actions));
    await tester.pumpAndSettle();
    await _openDetailDialog(tester);

    expect(find.text('CRASH REPORT'), findsOneWidget);
    final stackText = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((widget) => widget.data ?? '')
        .any((text) => text.contains('Error: boom'));
    expect(stackText, true);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cleans up old resolved reports after two confirmations', (
    tester,
  ) async {
    final actions = _FakeActions([
      _report(
        id: 'a1',
        errorMessage: 'Boom',
        createdAt: DateTime(2026, 12, 21, 12),
      ),
    ]);

    await tester.pumpWidget(_buildApp(actions: actions));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clean up old resolved'));
    await tester.pumpAndSettle();
    expect(find.text('CLEAN UP OLD RESOLVED'), findsOneWidget);
    await tester.tap(find.text('NEXT'));
    await tester.pumpAndSettle();
    expect(find.text('DELETE OLD RESOLVED REPORTS?'), findsOneWidget);
    await tester.tap(find.text('DELETE'));
    await tester.pumpAndSettle();

    expect(actions.pruneCutoffs.length, 1);
    expect(find.text('Deleted 2 old resolved crash reports.'), findsOneWidget);
  });
}
