import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens.dart';
import '../../features/clients/data/clients_provider.dart';
import '../domain/client.dart' as client_domain;

class CommandEntry {
  const CommandEntry({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.route,
    this.keywords = '',
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final String route;
  final String keywords;
}

List<CommandEntry> buildStaticCommands({
  required bool isPlatformAdmin,
  bool isShopAdmin = false,
  required bool canViewDocs,
}) {
  if (isPlatformAdmin) {
    return const [
      CommandEntry(
        title: 'Platform Home',
        subtitle: 'Overview',
        icon: Icons.dashboard_outlined,
        route: AppRoutes.dashboard,
        keywords: 'home dashboard',
      ),
      CommandEntry(
        title: 'Shops',
        subtitle: 'Manage studios & spots',
        icon: Icons.storefront_outlined,
        route: AppRoutes.adminShops,
        keywords: 'orgs tenants',
      ),
      CommandEntry(
        title: 'Shop Requests',
        subtitle: 'Review pending signups',
        icon: Icons.assignment_outlined,
        route: AppRoutes.adminRequests,
        keywords: 'invites onboarding',
      ),
      CommandEntry(
        title: 'Crash Reports',
        subtitle: 'Diagnostics',
        icon: Icons.bug_report_outlined,
        route: AppRoutes.crashReports,
        keywords: 'errors logs',
      ),
      CommandEntry(
        title: 'Storage',
        subtitle: 'Quota management',
        icon: Icons.cloud_queue_outlined,
        route: AppRoutes.adminStorage,
        keywords: 'r2 usage',
      ),
      CommandEntry(
        title: 'Settings',
        subtitle: 'Preferences',
        icon: Icons.settings_outlined,
        route: AppRoutes.settings,
      ),
    ];
  }

  return [
    const CommandEntry(
      title: 'Home',
      subtitle: 'Dashboard & action queue',
      icon: Icons.dashboard_outlined,
      route: AppRoutes.dashboard,
      keywords: 'dashboard overview',
    ),
    const CommandEntry(
      title: 'Calendar',
      subtitle: 'Appointments & sync',
      icon: Icons.calendar_month_outlined,
      route: AppRoutes.appointments,
      keywords: 'schedule bookings ics google',
    ),
    const CommandEntry(
      title: 'New Appointment',
      subtitle: 'Book a session',
      icon: Icons.event_outlined,
      route: '${AppRoutes.appointments}/new',
      keywords: 'book create schedule',
    ),
    const CommandEntry(
      title: 'Contacts',
      subtitle: 'Clients directory',
      icon: Icons.people_outline,
      route: AppRoutes.clients,
      keywords: 'clients crm google',
    ),
    const CommandEntry(
      title: 'New Client',
      subtitle: 'Add a contact',
      icon: Icons.person_add_outlined,
      route: '${AppRoutes.clients}/new',
      keywords: 'create add contact',
    ),
    const CommandEntry(
      title: 'Quotes & Inquiries',
      subtitle: 'Estimates & public /s/:slug requests',
      icon: Icons.request_quote_outlined,
      route: AppRoutes.quotes,
      keywords: 'estimates deposits leads',
    ),
    const CommandEntry(
      title: 'New Quote',
      subtitle: 'Create an estimate',
      icon: Icons.add_chart_outlined,
      route: '${AppRoutes.quotes}/new',
      keywords: 'estimate price',
    ),
    if (canViewDocs)
      const CommandEntry(
        title: 'Documents',
        subtitle: 'Waivers, consents & files',
        icon: Icons.folder_open_outlined,
        route: AppRoutes.documents,
        keywords: 'waiver consent pdf',
      ),
    const CommandEntry(
      title: 'Media',
      subtitle: 'Portfolio & stencils',
      icon: Icons.photo_library_outlined,
      route: AppRoutes.media,
      keywords: 'photos drive portfolio',
    ),
    const CommandEntry(
      title: 'Stats',
      subtitle: 'Revenue, deposits & status breakdown',
      icon: Icons.analytics_outlined,
      route: AppRoutes.stats,
      keywords: 'reports analytics revenue deposits',
    ),
    const CommandEntry(
      title: 'Communications',
      subtitle: 'Messages & quick templates',
      icon: Icons.chat_bubble_outline,
      route: AppRoutes.communications,
      keywords: 'messages sms email templates',
    ),
    const CommandEntry(
      title: 'Inventory',
      subtitle: 'Supplies, lot tracking & piercing gear',
      icon: Icons.inventory_2_outlined,
      route: AppRoutes.inventory,
      keywords: 'supplies needles ink gloves piercing stock',
    ),
    const CommandEntry(
      title: 'Tools',
      subtitle: 'Pain estimator & flash roulette',
      icon: Icons.build_outlined,
      route: AppRoutes.tools,
      keywords: 'flash pain estimator',
    ),
    if (isShopAdmin) ...[
      const CommandEntry(
        title: 'Team & Users',
        subtitle: 'Manage staff & roles',
        icon: Icons.group_outlined,
        route: AppRoutes.adminUsers,
        keywords: 'staff artists admin roles',
      ),
      const CommandEntry(
        title: 'System Status',
        subtitle: 'Health, version & logs',
        icon: Icons.monitor_heart_outlined,
        route: AppRoutes.systemStatus,
        keywords: 'health logs diagnostics',
      ),
    ],
    const CommandEntry(
      title: 'Settings',
      subtitle: 'Shop profile, pricing & deposits',
      icon: Icons.settings_outlined,
      route: AppRoutes.settings,
      keywords: 'profile pricing deposit',
    ),
    const CommandEntry(
      title: 'Integrations',
      subtitle: 'Google Workspace, SMTP & .ics feed',
      icon: Icons.hub_outlined,
      route: '${AppRoutes.settings}/integrations',
      keywords: 'google gmail smtp calendar ics drive',
    ),
    const CommandEntry(
      title: 'Public Storefront',
      subtitle: 'Edit /s/:slug public page',
      icon: Icons.public_outlined,
      route: '${AppRoutes.settings}/storefront',
      keywords: 'slug public page inquiry',
    ),
    const CommandEntry(
      title: 'Linked Spots',
      subtitle: 'Sub-shops & contractors',
      icon: Icons.workspaces_outline,
      route: '${AppRoutes.settings}/spots',
      keywords: 'sub-shop contractor',
    ),
  ];
}

List<CommandEntry> filterCommandEntries(
  List<CommandEntry> entries,
  String query,
) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return entries;
  return entries.where((e) {
    return e.title.toLowerCase().contains(q) ||
        e.subtitle.toLowerCase().contains(q) ||
        e.keywords.toLowerCase().contains(q);
  }).toList();
}

List<CommandEntry> matchClientCommands(
  List<client_domain.Client> clients,
  String query, {
  int limit = 25,
}) {
  final q = query.trim().toLowerCase();
  if (q.length < 2) return const [];
  final entries = <CommandEntry>[];
  for (final c in clients) {
    final name = '${c.firstName} ${c.lastName}'.trim();
    if (name.isEmpty) continue;
    final matches = name.toLowerCase().contains(q) ||
        c.email.toLowerCase().contains(q) ||
        c.phone.toLowerCase().contains(q);
    if (!matches) continue;
    entries.add(
      CommandEntry(
        title: name,
        subtitle: 'Client${c.email.isNotEmpty ? ' · ${c.email}' : ''}',
        icon: Icons.person_outline,
        route: '${AppRoutes.clients}/${c.id}',
        keywords: '${c.email} ${c.phone}',
      ),
    );
    if (entries.length >= limit) break;
  }
  return entries;
}

Future<void> showCommandPalette(
  BuildContext context, {
  required bool isPlatformAdmin,
  bool isShopAdmin = false,
  required bool canViewDocs,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => CommandPaletteDialog(
      isPlatformAdmin: isPlatformAdmin,
      isShopAdmin: isShopAdmin,
      canViewDocs: canViewDocs,
    ),
  );
}

class CommandPaletteDialog extends ConsumerStatefulWidget {
  const CommandPaletteDialog({
    super.key,
    required this.isPlatformAdmin,
    this.isShopAdmin = false,
    required this.canViewDocs,
  });

  final bool isPlatformAdmin;
  final bool isShopAdmin;
  final bool canViewDocs;

  @override
  ConsumerState<CommandPaletteDialog> createState() =>
      _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends ConsumerState<CommandPaletteDialog> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final baseCommands = buildStaticCommands(
      isPlatformAdmin: widget.isPlatformAdmin,
      isShopAdmin: widget.isShopAdmin,
      canViewDocs: widget.canViewDocs,
    );
    final clientEntries = !widget.isPlatformAdmin && _query.trim().length >= 2
        ? matchClientCommands(
            ref.watch(allClientsProvider).asData?.value ?? const [],
            _query,
          )
        : const <CommandEntry>[];
    final results = [
      ...filterCommandEntries(baseCommands, _query),
      ...clientEntries,
    ];

    return Dialog(
      backgroundColor: InfernalColors.surface,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: InfernalSpacing.lg,
        vertical: InfernalSpacing.xl,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(InfernalRadius.md),
        side: const BorderSide(color: InfernalColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 460),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(InfernalSpacing.sm),
              child: TextField(
                key: const ValueKey('command-palette-input'),
                controller: _searchCtrl,
                autofocus: true,
                style: const TextStyle(color: InfernalColors.textPrimary),
                decoration: const InputDecoration(
                  hintText: 'Jump to page, action, or client…',
                  prefixIcon: Icon(Icons.search, color: InfernalColors.gold),
                  border: InputBorder.none,
                ),
                onChanged: (val) => setState(() => _query = val),
                onSubmitted: (_) {
                  if (results.isEmpty) return;
                  final target = results.first.route;
                  Navigator.pop(context);
                  context.go(target);
                },
              ),
            ),
            const Divider(height: 1, color: InfernalColors.border),
            Expanded(
              child: results.isEmpty
                  ? const Center(
                      child: Text(
                        'No matching commands.',
                        style: TextStyle(color: InfernalColors.textMuted),
                      ),
                    )
                  : ListView.builder(
                      itemCount: results.length,
                      itemBuilder: (ctx, idx) {
                        final entry = results[idx];
                        return ListTile(
                          leading: Icon(
                            entry.icon,
                            color: InfernalColors.textSecondary,
                            size: 20,
                          ),
                          title: Text(
                            entry.title,
                            style: const TextStyle(
                              color: InfernalColors.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                          subtitle: Text(
                            entry.subtitle,
                            style: const TextStyle(
                              color: InfernalColors.textMuted,
                              fontSize: 12,
                            ),
                          ),
                          onTap: () {
                            Navigator.pop(ctx);
                            context.go(entry.route);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
