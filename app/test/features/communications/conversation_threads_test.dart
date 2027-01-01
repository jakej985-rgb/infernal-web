import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/clients/data/clients_provider.dart';
import 'package:infernal_ink_steel/features/communications/data/communications_provider.dart';
import 'package:infernal_ink_steel/features/communications/domain/conversation_threads.dart';
import 'package:infernal_ink_steel/features/communications/presentation/communications_hub_page.dart';
import 'package:infernal_ink_steel/shared/domain/client.dart';
import 'package:infernal_ink_steel/shared/domain/communication.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';

CommunicationRitual _msg({
  required int id,
  int? clientId,
  required String clientName,
  String type = 'SMS',
  String direction = 'OUTBOUND',
  String subject = '',
  required String content,
  required DateTime sentAt,
}) {
  return CommunicationRitual(
    id: id,
    clientId: clientId,
    clientName: clientName,
    type: type,
    direction: direction,
    subject: subject,
    content: content,
    sentAt: sentAt,
  );
}

void main() {
  test('groups messages by client and sorts newest thread first', () {
    final base = DateTime(2026, 12, 29, 10);
    final threads = groupCommunicationThreads([
      _msg(
        id: 1,
        clientId: 10,
        clientName: 'Alice Ink',
        content: 'First',
        sentAt: base,
      ),
      _msg(
        id: 2,
        clientId: 20,
        clientName: 'Bob Steel',
        type: 'Email',
        subject: 'Deposit',
        content: 'Reminder',
        sentAt: base.add(const Duration(hours: 2)),
      ),
      _msg(
        id: 3,
        clientId: 10,
        clientName: 'Alice Ink',
        content: 'Follow-up',
        sentAt: base.add(const Duration(hours: 5)),
      ),
      _msg(
        id: 4,
        clientId: null,
        clientName: 'Unknown Soul',
        content: 'Legacy log',
        sentAt: base.add(const Duration(hours: 1)),
      ),
    ]);

    expect(threads.map((t) => t.displayName).toList(), [
      'Alice Ink',
      'Bob Steel',
      'Unassigned',
    ]);
    expect(threads.first.messages.map((m) => m.content).toList(), [
      'First',
      'Follow-up',
    ]);
    expect(threads.last.isUnassigned, isTrue);
  });

  test('filters threads by channel type and search query', () {
    final base = DateTime(2026, 12, 29, 10);
    final rituals = [
      _msg(
        id: 1,
        clientId: 10,
        clientName: 'Alice Ink',
        type: 'SMS',
        content: 'Bring photo ID',
        sentAt: base,
      ),
      _msg(
        id: 2,
        clientId: 20,
        clientName: 'Bob Steel',
        type: 'Email',
        subject: 'Aftercare',
        content: 'Keep wrapped',
        sentAt: base.add(const Duration(minutes: 5)),
      ),
    ];

    expect(
      groupCommunicationThreads(rituals, typeFilter: 'Email')
          .map((t) => t.displayName)
          .toList(),
      ['Bob Steel'],
    );
    expect(
      groupCommunicationThreads(rituals, searchQuery: 'photo id')
          .map((t) => t.displayName)
          .toList(),
      ['Alice Ink'],
    );
    expect(
      groupCommunicationThreads(rituals, searchQuery: 'aftercare')
          .map((t) => t.displayName)
          .toList(),
      ['Bob Steel'],
    );
  });

  testWidgets('desktop inbox renders split panes and switches threads', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final base = DateTime(2026, 12, 30, 12);
    final alice = Client(
      id: 10,
      firstName: 'Alice',
      lastName: 'Ink',
      middleName: '',
      phone: '555-0110',
      email: 'alice@example.com',
      notes: '',
      visits: 1,
      photoPath: '',
      status: ClientStatus.bound,
      createdAt: base,
      lastModifiedUtc: base,
      lastModifiedBy: '',
      isDeleted: false,
      syncId: '',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          allClientsProvider.overrideWith((ref) => Stream.value([alice])),
          communicationsProvider.overrideWith(
            (ref) => Stream.value([
              _msg(
                id: 1,
                clientId: 10,
                clientName: 'Alice Ink',
                content: 'See you Friday',
                sentAt: base,
              ),
              _msg(
                id: 2,
                clientId: null,
                clientName: 'Unknown Soul',
                content: 'Legacy test note',
                sentAt: base.add(const Duration(hours: 1)),
              ),
            ]),
          ),
        ],
        child: const MaterialApp(home: CommunicationsHubPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('comms-thread-tile-unassigned')), findsOne);
    expect(find.byKey(const ValueKey('comms-thread-tile-client:10')), findsOne);
    // Most recent thread ('Unassigned') auto-selected on desktop.
    expect(find.text('YOU → Unassigned'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('comms-thread-tile-client:10')));
    await tester.pumpAndSettle();
    expect(find.text('YOU → Alice Ink'), findsOneWidget);
    expect(find.text('See you Friday'), findsOneWidget);
    expect(find.text('YOU → Unassigned'), findsNothing);
  });
}
