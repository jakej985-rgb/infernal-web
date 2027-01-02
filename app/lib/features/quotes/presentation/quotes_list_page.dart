import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:intl/intl.dart';

import '../../../app/router.dart';
import '../../../app/theme/tokens.dart';
import '../../../shared/data/infernal_labels_provider.dart';
import '../../../shared/util/error_message_helper.dart';
import '../../clients/data/clients_provider.dart';
import '../../spots/presentation/spot_inquiries_section.dart';
import '../data/quotes_provider.dart';

enum QuoteStatusFilter { all, open, depositPaid, booked }

String formatQuotePriceLabel(double priceLow, double priceHigh) {
  if (priceLow == priceHigh) {
    return '\$${priceLow.toStringAsFixed(0)}';
  }
  return '\$${priceLow.toStringAsFixed(0)} - \$${priceHigh.toStringAsFixed(0)}';
}

class QuotesListPage extends ConsumerStatefulWidget {
  const QuotesListPage({super.key});

  @override
  ConsumerState<QuotesListPage> createState() => _QuotesListPageState();
}

class _QuotesListPageState extends ConsumerState<QuotesListPage> {
  QuoteStatusFilter _statusFilter = QuoteStatusFilter.all;

  @override
  Widget build(BuildContext context) {
    final useInfernal = ref.watch(labelModeProvider);
    final customLabels = ref.watch(orgLabelsProvider).value;
    final quotesAsync = ref.watch(allQuotesProvider);
    final query = ref.watch(quoteSearchQueryProvider).trim().toLowerCase();
    final clients = ref.watch(allClientsProvider).asData?.value ?? const [];
    final clientNames = <int, String>{
      for (final c in clients) c.id: c.fullName,
    };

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
                      padding: const EdgeInsets.fromLTRB(
                        InfernalSpacing.md,
                        InfernalSpacing.md,
                        InfernalSpacing.md,
                        InfernalSpacing.xs,
                      ),
                      child: TextField(
                        style: const TextStyle(
                          color: InfernalColors.textPrimary,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Search by client, placement, or style...',
                          hintStyle: const TextStyle(
                            color: InfernalColors.textMuted,
                          ),
                          prefixIcon: const Icon(
                            Icons.search,
                            color: InfernalColors.textMuted,
                          ),
                          filled: true,
                          fillColor: InfernalColors.surface,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              InfernalRadius.md,
                            ),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        onChanged: (val) => ref
                            .read(quoteSearchQueryProvider.notifier)
                            .set(val),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: InfernalSpacing.md,
                        vertical: InfernalSpacing.xs,
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Wrap(
                          spacing: InfernalSpacing.xs,
                          runSpacing: InfernalSpacing.xs,
                          children: [
                            _filterChip(QuoteStatusFilter.all, 'All'),
                            _filterChip(QuoteStatusFilter.open, 'Open'),
                            _filterChip(
                              QuoteStatusFilter.depositPaid,
                              'Deposit Paid',
                            ),
                            _filterChip(QuoteStatusFilter.booked, 'Booked'),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: quotesAsync.when(
                        data: (rawQuotes) {
                          final quotes = rawQuotes.where((q) {
                            final statusOk = switch (_statusFilter) {
                              QuoteStatusFilter.all => true,
                              QuoteStatusFilter.open => !q.isConverted,
                              QuoteStatusFilter.depositPaid =>
                                q.depositStatus.toLowerCase() == 'paid',
                              QuoteStatusFilter.booked => q.isConverted,
                            };
                            if (!statusOk) return false;
                            if (query.isEmpty) return true;
                            final clientName = q.clientId != null
                                ? (clientNames[q.clientId!] ?? '').toLowerCase()
                                : '';
                            return q.placement.toLowerCase().contains(query) ||
                                q.style.toLowerCase().contains(query) ||
                                (q.notes ?? '').toLowerCase().contains(query) ||
                                clientName.contains(query);
                          }).toList();

                          if (quotes.isEmpty) {
                            return Center(
                              child: Padding(
                                padding: const EdgeInsets.all(
                                  InfernalSpacing.lg,
                                ),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 420,
                                  ),
                                  child: Card(
                                    color: InfernalColors.surface,
                                    child: Padding(
                                      padding: const EdgeInsets.all(
                                        InfernalSpacing.xl,
                                      ),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.receipt_long_outlined,
                                            color: InfernalColors.textMuted,
                                            size: 40,
                                          ),
                                          const SizedBox(
                                            height: InfernalSpacing.md,
                                          ),
                                          Text(
                                            rawQuotes.isEmpty
                                                ? 'No estimates yet'
                                                : 'No matching estimates',
                                            style: const TextStyle(
                                              color: InfernalColors.textPrimary,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 16,
                                            ),
                                          ),
                                          const SizedBox(
                                            height: InfernalSpacing.xs,
                                          ),
                                          Text(
                                            rawQuotes.isEmpty
                                                ? 'Create your first tattoo or piercing quote to track price ranges and follow-ups.'
                                                : 'Try adjusting your search or filter.',
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                              color:
                                                  InfernalColors.textSecondary,
                                              fontSize: 13,
                                            ),
                                          ),
                                          if (rawQuotes.isEmpty) ...[
                                            const SizedBox(
                                              height: InfernalSpacing.lg,
                                            ),
                                            ElevatedButton.icon(
                                              icon: const Icon(
                                                Icons.add,
                                                size: 18,
                                              ),
                                              label: const Text('NEW ESTIMATE'),
                                              onPressed: () => context.go(
                                                '${AppRoutes.quotes}/new',
                                              ),
                                            ),
                                          ],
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
                              vertical: InfernalSpacing.xs,
                            ),
                            itemCount: quotes.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: InfernalSpacing.sm),
                            itemBuilder: (ctx, idx) {
                              final quote = quotes[idx];
                              final clientName = quote.clientId != null
                                  ? clientNames[quote.clientId!]
                                  : null;
                              final depositPaid =
                                  quote.depositStatus.toLowerCase() == 'paid';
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
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (clientName != null &&
                                          clientName.trim().isNotEmpty)
                                        Text(
                                          clientName,
                                          style: const TextStyle(
                                            color: InfernalColors.arcane,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      Text(
                                        quote.style,
                                        style: const TextStyle(
                                          color: InfernalColors.textSecondary,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Wrap(
                                        spacing: InfernalSpacing.xs,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            formatQuotePriceLabel(
                                              quote.priceLow,
                                              quote.priceHigh,
                                            ),
                                            style: const TextStyle(
                                              color: InfernalColors.gold,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          if (quote.isConverted)
                                            _statusPill('BOOKED', Colors.green),
                                          if (!quote.isConverted && depositPaid)
                                            _statusPill(
                                              'DEPOSIT PAID',
                                              InfernalColors.gold,
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                  trailing: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        DateFormat('MMM d').format(
                                          quote.createdAt,
                                        ),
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
                                  onTap: () => context.go(
                                    '${AppRoutes.quotes}/${quote.id}',
                                  ),
                                ),
                              );
                            },
                          );
                        },
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (e, _) => Center(
                          child: Text(
                            'Could not load estimates: ${friendlyErrorMessage(e)}',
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

  Widget _filterChip(QuoteStatusFilter value, String label) {
    final selected = _statusFilter == value;
    return ChoiceChip(
      key: ValueKey('quote-filter-${value.name}'),
      label: Text(label),
      selected: selected,
      selectedColor: InfernalColors.blood.withValues(alpha: 0.25),
      side: BorderSide(
        color: selected ? InfernalColors.blood : InfernalColors.border,
      ),
      labelStyle: TextStyle(
        color: selected
            ? InfernalColors.textPrimary
            : InfernalColors.textSecondary,
        fontSize: 12,
        fontWeight: selected ? FontWeight.bold : FontWeight.normal,
      ),
      onSelected: (_) => setState(() => _statusFilter = value),
    );
  }

  Widget _statusPill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}
