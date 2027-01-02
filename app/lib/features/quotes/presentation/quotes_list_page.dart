import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../app/theme/tokens.dart';
import '../../spots/presentation/spot_inquiries_section.dart';
import '../data/quotes_provider.dart';
import '../../../shared/data/infernal_labels_provider.dart';
import '../../../app/router.dart';

class QuotesListPage extends ConsumerWidget {
  const QuotesListPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final useInfernal = ref.watch(labelModeProvider);
    final customLabels = ref.watch(orgLabelsProvider).value;
    final quotesAsync = ref.watch(filteredQuotesProvider);

    return DefaultTabController(
      length: 2,
      child: Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(UiLabels.get('quotes', useInfernal, customLabels)),
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
        leading: MediaQuery.sizeOf(context).width < 800
            ? IconButton(
                icon: const Icon(Icons.menu),
                onPressed: () => Scaffold.of(context).openDrawer(),
              )
            : null,
        bottom: const TabBar(
          indicatorColor: InfernalColors.blood,
          labelColor: InfernalColors.textPrimary,
          unselectedLabelColor: InfernalColors.textMuted,
          tabs: [
            Tab(text: 'ESTIMATES'),
            Tab(text: 'INQUIRIES'),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: InfernalColors.blood,
        foregroundColor: InfernalColors.textPrimary,
        child: const Icon(Icons.add),
        onPressed: () => context.go('${AppRoutes.quotes}/new'),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: TabBarView(
            children: [
              Column(
                children: [
          Padding(
            padding: const EdgeInsets.all(InfernalSpacing.md),
            child: TextField(
              style: const TextStyle(color: InfernalColors.textPrimary),
              decoration: InputDecoration(
                hintText: 'Search estimates...',
                hintStyle: const TextStyle(color: InfernalColors.textMuted),
                prefixIcon: const Icon(
                  Icons.search,
                  color: InfernalColors.textMuted,
                ),
                filled: true,
                fillColor: InfernalColors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(InfernalRadius.md),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: (val) =>
                  ref.read(quoteSearchQueryProvider.notifier).set(val),
            ),
          ),
          Expanded(
            child: quotesAsync.when(
              data: (quotes) {
                if (quotes.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(InfernalSpacing.lg),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Card(
                          color: InfernalColors.surface,
                          child: Padding(
                            padding: const EdgeInsets.all(InfernalSpacing.xl),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.receipt_long_outlined,
                                  color: InfernalColors.textMuted,
                                  size: 40,
                                ),
                                const SizedBox(height: InfernalSpacing.md),
                                const Text(
                                  'No estimates yet',
                                  style: TextStyle(
                                    color: InfernalColors.textPrimary,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                                const SizedBox(height: InfernalSpacing.xs),
                                const Text(
                                  'Create your first tattoo or piercing quote '
                                  'to track price ranges and follow-ups.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: InfernalColors.textSecondary,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: InfernalSpacing.lg),
                                ElevatedButton.icon(
                                  icon: const Icon(Icons.add, size: 18),
                                  label: const Text('NEW ESTIMATE'),
                                  onPressed: () =>
                                      context.go('${AppRoutes.quotes}/new'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.symmetric(
                    horizontal: InfernalSpacing.md,
                  ),
                  itemCount: quotes.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: InfernalSpacing.sm),
                  itemBuilder: (ctx, idx) {
                    final quote = quotes[idx];
                    return Card(
                      color: InfernalColors.surface,
                      margin: EdgeInsets.zero,
                      child: ListTile(
                        title: Text(
                          quote.placement.isEmpty
                              ? 'Unknown Placement'
                              : quote.placement,
                          style: const TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              quote.style,
                              style: const TextStyle(
                                color: InfernalColors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              quote.priceLow == quote.priceHigh
                                  ? '\$${quote.priceLow.toStringAsFixed(0)}'
                                  : '\$${quote.priceLow.toStringAsFixed(0)} - \$${quote.priceHigh.toStringAsFixed(0)}',
                              style: const TextStyle(
                                color: InfernalColors.gold,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              DateFormat('MMM d').format(quote.createdAt),
                              style: const TextStyle(
                                color: InfernalColors.textMuted,
                              ),
                            ),
                            const Icon(
                              Icons.chevron_right,
                              color: InfernalColors.textMuted,
                              size: 16,
                            ),
                          ],
                        ),
                        onTap: () =>
                            context.go('${AppRoutes.quotes}/${quote.id}'),
                      ),
                    );
                  },
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, s) => Center(
                child: Text(
                  "Error: $e",
                  style: const TextStyle(color: InfernalColors.error),
                ),
              ),
            ),
          ),
        ],
              ),
              const SpotInquiriesSection(),
            ],
          ),
        ),
      ),
      ),
    );
  }
}
