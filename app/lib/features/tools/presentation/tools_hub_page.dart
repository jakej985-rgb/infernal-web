import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/tokens.dart';
import '../../../app/router.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/data/infernal_labels_provider.dart';

class ToolsHubPage extends ConsumerWidget {
  const ToolsHubPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final useInfernal = ref.watch(labelModeProvider);
    final customLabels = ref.watch(orgLabelsProvider).value;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(
          UiLabels.get('tools_title', useInfernal, customLabels),
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            color: InfernalColors.textPrimary,
            letterSpacing: 3,
          ),
        ),
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
        centerTitle: false,
        elevation: 0,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: InfernalColors.border),
        ),
        leading: MediaQuery.sizeOf(context).width < 800
            ? IconButton(
                icon: const Icon(Icons.menu),
                onPressed: () => Scaffold.of(context).openDrawer(),
              )
            : null,
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final cols = constraints.maxWidth >= 1040
              ? 4
              : (constraints.maxWidth >= 560 ? 2 : 1);
          final cards = [
            _ToolCard(
              title: 'Pain Estimator',
              subtitle: useInfernal == kLabelModeInfernal
                  ? 'Foresee your suffering'
                  : 'Estimate comfort by placement',
              icon: Icons.personal_injury,
              color: InfernalColors.blood,
              onTap: () => context.go('${AppRoutes.tools}/pain'),
            ),
            _ToolCard(
              title: 'Flash Roulette',
              subtitle: useInfernal == kLabelModeInfernal
                  ? 'Fate chooses the ink'
                  : 'Pick a random flash idea',
              icon: Icons.casino,
              color: InfernalColors.gold,
              onTap: () => context.go('${AppRoutes.tools}/roulette'),
            ),
            _ToolCard(
              title: UiLabels.get(
                'tool_inventory_title',
                useInfernal,
                customLabels,
              ),
              subtitle: UiLabels.get('tool_inventory_subtitle', useInfernal),
              icon: Icons.inventory_2_outlined,
              color: Colors.blue,
              onTap: () => context.go(AppRoutes.inventory),
            ),
            _ToolCard(
              title: UiLabels.get(
                'tool_messages_title',
                useInfernal,
                customLabels,
              ),
              subtitle: UiLabels.get('tool_messages_subtitle', useInfernal),
              icon: Icons.chat_bubble_outline,
              color: Colors.purple,
              onTap: () => context.go(AppRoutes.communications),
            ),
          ];
          return SingleChildScrollView(
            padding: const EdgeInsets.all(InfernalSpacing.lg),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120),
                child: GridView.count(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisCount: cols,
                  crossAxisSpacing: InfernalSpacing.md,
                  mainAxisSpacing: InfernalSpacing.md,
                  childAspectRatio: cols == 1 ? 2.4 : 1.25,
                  children: cards,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ToolCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _ToolCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return NeonPlate(
      color: color,
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: color, size: 48),
          const SizedBox(height: InfernalSpacing.md),
          Text(
            title,
            style: const TextStyle(
              color: InfernalColors.textPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 16,
              letterSpacing: 0.5,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(
              color: InfernalColors.textMuted,
              fontSize: 12,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
