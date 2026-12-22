import 'package:flutter/material.dart';

import '../../../../app/theme/tokens.dart';

const String crashAllFilterValue = '';
const String crashStatusOpen = 'open';
const String crashStatusResolved = 'resolved';

/// Search field and dropdown filters for the Crash Reports page.
class CrashReportFilterBar extends StatelessWidget {
  const CrashReportFilterBar({
    super.key,
    required this.searchController,
    required this.statusFilter,
    required this.versionFilter,
    required this.platformFilter,
    required this.versionLabels,
    required this.platformLabels,
    required this.showClearFilters,
    required this.onSearchChanged,
    required this.onStatusChanged,
    required this.onVersionChanged,
    required this.onPlatformChanged,
    required this.onClearFilters,
  });

  final TextEditingController searchController;
  final String statusFilter;
  final String versionFilter;
  final String platformFilter;
  final List<String> versionLabels;
  final List<String> platformLabels;
  final bool showClearFilters;
  final VoidCallback onSearchChanged;
  final ValueChanged<String> onStatusChanged;
  final ValueChanged<String> onVersionChanged;
  final ValueChanged<String> onPlatformChanged;
  final VoidCallback onClearFilters;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        InfernalSpacing.md,
        InfernalSpacing.md,
        InfernalSpacing.md,
        InfernalSpacing.xs,
      ),
      child: Wrap(
        spacing: InfernalSpacing.sm,
        runSpacing: InfernalSpacing.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: TextField(
              controller: searchController,
              onChanged: (_) => onSearchChanged(),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Search error messages',
                prefixIcon: const Icon(
                  Icons.search,
                  size: 18,
                  color: InfernalColors.textMuted,
                ),
                suffixIcon: searchController.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          searchController.clear();
                          onSearchChanged();
                        },
                      ),
              ),
            ),
          ),
          _FilterDropdown(
            selected: statusFilter,
            items: const {
              crashAllFilterValue: 'All statuses',
              crashStatusOpen: 'Open',
              crashStatusResolved: 'Resolved',
            },
            onChanged: onStatusChanged,
          ),
          _FilterDropdown(
            selected: versionFilter,
            items: {
              crashAllFilterValue: 'All versions',
              for (final label in versionLabels) label: label,
            },
            onChanged: onVersionChanged,
          ),
          _FilterDropdown(
            selected: platformFilter,
            items: {
              crashAllFilterValue: 'All platforms',
              for (final label in platformLabels) label: label,
            },
            onChanged: onPlatformChanged,
          ),
          if (showClearFilters)
            TextButton(
              onPressed: onClearFilters,
              child: const Text('CLEAR FILTERS'),
            ),
        ],
      ),
    );
  }
}

class _FilterDropdown extends StatelessWidget {
  const _FilterDropdown({
    required this.selected,
    required this.items,
    required this.onChanged,
  });

  final String selected;
  final Map<String, String> items;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: InfernalSpacing.sm),
      decoration: BoxDecoration(
        color: InfernalColors.surface,
        borderRadius: BorderRadius.circular(InfernalRadius.md),
        border: Border.all(color: InfernalColors.divider),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: selected,
          isDense: true,
          dropdownColor: InfernalColors.surface,
          style: const TextStyle(
            color: InfernalColors.textPrimary,
            fontSize: 13,
          ),
          items: [
            for (final entry in items.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: (value) => onChanged(value ?? crashAllFilterValue),
        ),
      ),
    );
  }
}
