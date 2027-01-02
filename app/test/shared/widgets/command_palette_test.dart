import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/app/router.dart';
import 'package:infernal_ink_steel/shared/domain/client.dart';
import 'package:infernal_ink_steel/shared/domain/enums.dart';
import 'package:infernal_ink_steel/shared/widgets/app_shell.dart';
import 'package:infernal_ink_steel/shared/widgets/command_palette_dialog.dart';

void main() {
  test('buildStaticCommands respects platform admin and docs permissions', () {
    final platform = buildStaticCommands(
      isPlatformAdmin: true,
      canViewDocs: false,
    );
    expect(platform.any((c) => c.title == 'Shops'), isTrue);
    expect(platform.any((c) => c.title == 'Calendar'), isFalse);

    final restricted = buildStaticCommands(
      isPlatformAdmin: false,
      canViewDocs: false,
    );
    expect(restricted.any((c) => c.title == 'Documents'), isFalse);

    final full = buildStaticCommands(
      isPlatformAdmin: false,
      canViewDocs: true,
    );
    expect(full.any((c) => c.title == 'Documents'), isTrue);
    expect(full.any((c) => c.title == 'Integrations'), isTrue);
    expect(full.any((c) => c.title == 'Inventory'), isTrue);
    expect(full.any((c) => c.title == 'Team & Users'), isFalse);

    final shopAdmin = buildStaticCommands(
      isPlatformAdmin: false,
      isShopAdmin: true,
      canViewDocs: true,
    );
    expect(shopAdmin.any((c) => c.title == 'Team & Users'), isTrue);
    expect(shopAdmin.any((c) => c.title == 'System Status'), isTrue);
  });

  test('filterCommandEntries matches title, subtitle, and keywords', () {
    final commands = buildStaticCommands(
      isPlatformAdmin: false,
      canViewDocs: true,
    );
    expect(
      filterCommandEntries(commands, 'ics').any((c) => c.title == 'Integrations'),
      isTrue,
    );
    expect(filterCommandEntries(commands, 'no-such-page-xyz'), isEmpty);
  });

  test('matchClientCommands filters before applying result limit', () {
    final now = DateTime(2026, 1, 1);
    final clients = List.generate(30, (i) {
      return Client(
        id: i + 1,
        firstName: i == 29 ? 'Zelda' : 'Client',
        lastName: i == 29 ? 'Vance' : '$i',
        middleName: '',
        phone: '555-01${i.toString().padLeft(2, '0')}',
        email: i == 29 ? 'zelda@example.com' : 'c$i@example.com',
        notes: '',
        visits: 0,
        photoPath: '',
        status: ClientStatus.bound,
        createdAt: now,
        lastModifiedUtc: now,
        lastModifiedBy: '',
        isDeleted: false,
        syncId: '',
      );
    });

    final matches = matchClientCommands(clients, 'zelda');
    expect(matches, hasLength(1));
    expect(matches.first.title, 'Zelda Vance');
    expect(matches.first.route, '${AppRoutes.clients}/30');
    expect(matchClientCommands(clients, 'z'), isEmpty);
  });

  test('resolveNavSelectedIndex maps utility routes to Tools item', () {
    final fullToolsIdx = navItems.indexWhere((i) => i.route == AppRoutes.tools);
    expect(resolveNavSelectedIndex(navItems, AppRoutes.inventory), fullToolsIdx);
    expect(
      resolveNavSelectedIndex(navItems, AppRoutes.communications),
      fullToolsIdx,
    );

    final noDocs =
        navItems.where((i) => i.route != AppRoutes.documents).toList();
    final noDocsToolsIdx = noDocs.indexWhere((i) => i.route == AppRoutes.tools);
    expect(
      resolveNavSelectedIndex(noDocs, AppRoutes.communications),
      noDocsToolsIdx,
    );
    expect(resolveNavSelectedIndex(platformNavItems, AppRoutes.inventory), 0);
  });
}
