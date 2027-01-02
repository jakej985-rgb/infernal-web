import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../app/router.dart';
import '../../../app/theme/tokens.dart';
import '../data/spots_provider.dart';
import '../domain/spot_models.dart';
import '../../../shared/util/error_message_helper.dart';

/// Displays incoming public inquiries submitted on `/s/:slug` for shop staff.
class SpotInquiriesSection extends ConsumerWidget {
  const SpotInquiriesSection({super.key});

  Color _statusColor(String status) {
    switch (status) {
      case 'new':
        return InfernalColors.gold;
      case 'reviewed':
        return InfernalColors.arcane;
      case 'converted':
        return Colors.green;
      default:
        return InfernalColors.textMuted;
    }
  }

  Future<void> _setStatus(
    BuildContext context,
    WidgetRef ref,
    SpotInquiry inquiry,
    String status,
  ) async {
    try {
      await ref
          .read(spotInquiryActionsProvider)
          .updateStatus(inquiryId: inquiry.id, status: status);
      ref.invalidate(spotInquiriesProvider);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: ${friendlyErrorMessage(e)}')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inquiriesAsync = ref.watch(spotInquiriesProvider);

    return inquiriesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(
        child: Text(
          'Could not load inquiries: $e',
          style: const TextStyle(color: InfernalColors.error),
        ),
      ),
      data: (inquiries) {
        if (inquiries.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(InfernalSpacing.lg),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: const Card(
                  color: InfernalColors.surface,
                  child: Padding(
                    padding: EdgeInsets.all(InfernalSpacing.xl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.inbox_outlined,
                          color: InfernalColors.textMuted,
                          size: 40,
                        ),
                        SizedBox(height: InfernalSpacing.md),
                        Text(
                          'No public inquiries yet',
                          style: TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        SizedBox(height: InfernalSpacing.xs),
                        Text(
                          'Submissions from your public /s/:slug page '
                          'will appear here for review.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: InfernalColors.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(spotInquiriesProvider),
          child: ListView.separated(
            padding: const EdgeInsets.all(InfernalSpacing.md),
            itemCount: inquiries.length,
            separatorBuilder: (_, _) =>
                const SizedBox(height: InfernalSpacing.sm),
            itemBuilder: (ctx, idx) {
              final item = inquiries[idx];
              final statusColor = _statusColor(item.status);
              return Card(
                color: InfernalColors.surface,
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(InfernalSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.clientName,
                              style: const TextStyle(
                                color: InfernalColors.textPrimary,
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: statusColor.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: statusColor.withValues(alpha: 0.5),
                              ),
                            ),
                            child: Text(
                              item.status.toUpperCase(),
                              style: TextStyle(
                                color: statusColor,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${item.placement}'
                        '${item.style != null ? ' · ${item.style}' : ''}'
                        '${item.sizeEstimate != null ? ' · ${item.sizeEstimate}' : ''}'
                        ' · ${DateFormat('MMM d').format(item.createdAt)}',
                        style: const TextStyle(
                          color: InfernalColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: InfernalSpacing.xs),
                      Text(
                        item.description,
                        style: const TextStyle(
                          color: InfernalColors.textPrimary,
                          fontSize: 13,
                        ),
                      ),
                      if (item.budgetRange != null ||
                          item.preferredDates != null) ...[
                        const SizedBox(height: InfernalSpacing.xs),
                        Text(
                          [
                            if (item.budgetRange != null)
                              'Budget: ${item.budgetRange}',
                            if (item.preferredDates != null)
                              'Dates: ${item.preferredDates}',
                          ].join('  ·  '),
                          style: const TextStyle(
                            color: InfernalColors.textMuted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                      const SizedBox(height: InfernalSpacing.sm),
                      Wrap(
                        spacing: InfernalSpacing.xs,
                        runSpacing: InfernalSpacing.xs,
                        children: [
                          TextButton.icon(
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: item.clientEmail),
                              );
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Client email copied.'),
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy_outlined, size: 15),
                            label: Text(item.clientEmail),
                          ),
                          if (item.status != 'converted' &&
                              item.status != 'archived')
                            ElevatedButton.icon(
                              key: ValueKey('inquiry-convert-${item.id}'),
                              onPressed: () {
                                final qId = Uri.encodeQueryComponent(item.id);
                                context.push(
                                  '${AppRoutes.quotes}/new?inquiryId=$qId',
                                );
                              },
                              icon: const Icon(
                                Icons.request_quote_outlined,
                                size: 15,
                              ),
                              label: const Text('CONVERT TO QUOTE'),
                            ),
                          if (item.status == 'new')
                            OutlinedButton(
                              onPressed: () =>
                                  _setStatus(context, ref, item, 'reviewed'),
                              child: const Text('MARK REVIEWED'),
                            ),
                          if (item.status != 'archived')
                            TextButton(
                              onPressed: () =>
                                  _setStatus(context, ref, item, 'archived'),
                              child: const Text('ARCHIVE'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
