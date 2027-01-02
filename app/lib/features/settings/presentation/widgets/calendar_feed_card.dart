import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/core/services/calendar_feed_service.dart';
import '../../../../shared/presentation/widgets/neon_plate.dart';
import '../../../../shared/util/error_message_helper.dart';

/// Card allowing studio admins to generate, copy, rotate, or revoke a private
/// RFC 5545 `.ics` subscription feed URL for Apple, Outlook, or Google Calendar.
class CalendarFeedCard extends ConsumerStatefulWidget {
  const CalendarFeedCard({super.key});

  @override
  ConsumerState<CalendarFeedCard> createState() => _CalendarFeedCardState();
}

class _CalendarFeedCardState extends ConsumerState<CalendarFeedCard> {
  bool _busy = false;
  String? _oneTimeFeedUrl;

  Future<void> _rotate() async {
    setState(() => _busy = true);
    try {
      final result = await ref.read(calendarFeedServiceProvider).rotate();
      if (!mounted) return;
      setState(() => _oneTimeFeedUrl = result.feedUrl);
      ref.invalidate(calendarFeedStatusProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('New calendar feed link generated. Copy it now.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed: ${friendlyErrorMessage(e)}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revoke() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text('Revoke calendar feed?'),
        content: const Text(
          'Subscribed Apple, Outlook, or Google calendars using this link '
          'will stop updating immediately.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'REVOKE',
              style: TextStyle(color: InfernalColors.error),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await ref.read(calendarFeedServiceProvider).revoke();
      if (!mounted) return;
      setState(() => _oneTimeFeedUrl = null);
      ref.invalidate(calendarFeedStatusProvider);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed: ${friendlyErrorMessage(e)}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final statusAsync = ref.watch(calendarFeedStatusProvider);

    return NeonPlate(
      key: const ValueKey('calendar-feed-card'),
      color: InfernalColors.arcane,
      padding: const EdgeInsets.all(InfernalSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.rss_feed, color: InfernalColors.arcane, size: 18),
              SizedBox(width: InfernalSpacing.sm),
              Expanded(
                child: Text(
                  'APPLE / OUTLOOK CALENDAR FEED (.ICS)',
                  style: TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: InfernalSpacing.xs),
          const Text(
            'Read-only subscription URL for Apple Calendar, Outlook, or '
            'Google Calendar. Emits date, time, client name, and service '
            'only (no phone, email, prices, or private notes).',
            style: TextStyle(color: InfernalColors.textSecondary, fontSize: 12),
          ),
          const SizedBox(height: InfernalSpacing.md),
          statusAsync.when(
            loading: () => const Text(
              'Checking feed status...',
              style: TextStyle(color: InfernalColors.textMuted, fontSize: 12),
            ),
            error: (e, _) => Text(
              'Status unavailable: $e',
              style: const TextStyle(color: InfernalColors.error, fontSize: 12),
            ),
            data: (meta) {
              if (!meta.active) {
                return const Text(
                  'Status: Inactive (no subscription link created yet).',
                  style: TextStyle(
                    color: InfernalColors.textMuted,
                    fontSize: 12,
                  ),
                );
              }
              final lastFetch = meta.lastAccessedAt != null
                  ? DateFormat('MMM d, h:mm a').format(meta.lastAccessedAt!)
                  : 'Never fetched yet';
              return Text(
                'Status: Active  ·  Last fetched: $lastFetch',
                style: const TextStyle(color: Colors.green, fontSize: 12),
              );
            },
          ),
          if (_oneTimeFeedUrl != null) ...[
            const SizedBox(height: InfernalSpacing.md),
            Container(
              padding: const EdgeInsets.all(InfernalSpacing.sm),
              decoration: BoxDecoration(
                color: InfernalColors.surfaceElevated,
                borderRadius: BorderRadius.circular(InfernalRadius.sm),
                border: Border.all(color: InfernalColors.gold),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Copy now — this private link is shown only once:',
                    style: TextStyle(
                      color: InfernalColors.gold,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    _oneTimeFeedUrl!,
                    key: const ValueKey('calendar-feed-url'),
                    style: const TextStyle(
                      color: InfernalColors.textPrimary,
                      fontSize: 11,
                    ),
                  ),
                  const SizedBox(height: InfernalSpacing.xs),
                  TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: _oneTimeFeedUrl!),
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Feed URL copied to clipboard.'),
                        ),
                      );
                    },
                    icon: const Icon(Icons.copy, size: 15),
                    label: const Text('COPY FEED URL'),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: InfernalSpacing.md),
          Wrap(
            spacing: InfernalSpacing.sm,
            runSpacing: InfernalSpacing.xs,
            children: [
              ElevatedButton.icon(
                key: const ValueKey('calendar-feed-rotate'),
                onPressed: _busy ? null : _rotate,
                icon: const Icon(Icons.link, size: 16),
                label: Text(
                  statusAsync.asData?.value.active == true
                      ? 'ROTATE FEED LINK'
                      : 'GENERATE FEED LINK',
                ),
              ),
              if (statusAsync.asData?.value.active == true)
                OutlinedButton(
                  key: const ValueKey('calendar-feed-revoke'),
                  onPressed: _busy ? null : _revoke,
                  child: const Text(
                    'REVOKE',
                    style: TextStyle(color: InfernalColors.error),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Convenience dialog wrapper opened from `/calendar`'s Sync menu.
Future<void> showCalendarFeedDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: InfernalColors.background,
      insetPadding: const EdgeInsets.all(InfernalSpacing.lg),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(InfernalSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CalendarFeedCard(),
              const SizedBox(height: InfernalSpacing.sm),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('CLOSE'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
