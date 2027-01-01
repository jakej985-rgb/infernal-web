import 'package:flutter_test/flutter_test.dart';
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
}
