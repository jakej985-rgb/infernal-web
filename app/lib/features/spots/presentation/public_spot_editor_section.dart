import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../data/spots_provider.dart';
import '../domain/spot_models.dart';

/// Self-service editor letting active shop, sub-shop, and contractor admins
/// manage their public `/s/:slug` storefront fields via Migration 60 RPCs.
class PublicSpotEditorSection extends ConsumerStatefulWidget {
  const PublicSpotEditorSection({super.key});

  @override
  ConsumerState<PublicSpotEditorSection> createState() =>
      _PublicSpotEditorSectionState();
}

class _PublicSpotEditorSectionState
    extends ConsumerState<PublicSpotEditorSection> {
  final _formKey = GlobalKey<FormState>();
  final _slugCtrl = TextEditingController();
  final _bioCtrl = TextEditingController();
  final _hoursCtrl = TextEditingController();
  final _contactUrlCtrl = TextEditingController();

  String? _hydratedKey;
  bool _inquiriesEnabled = true;
  bool _saving = false;

  @override
  void dispose() {
    _slugCtrl.dispose();
    _bioCtrl.dispose();
    _hoursCtrl.dispose();
    _contactUrlCtrl.dispose();
    super.dispose();
  }

  void _hydrate(EditableSpotProfile profile) {
    final key =
        '${profile.orgId}|${profile.slug}|${profile.publicBio}|'
        '${profile.publicHours}|${profile.publicContactUrl}|'
        '${profile.publicInquiriesEnabled}';
    if (_hydratedKey == key) return;
    _hydratedKey = key;
    _slugCtrl.text = profile.slug ?? '';
    _bioCtrl.text = profile.publicBio ?? '';
    _hoursCtrl.text = profile.publicHours ?? '';
    _contactUrlCtrl.text = profile.publicContactUrl ?? '';
    _inquiriesEnabled = profile.publicInquiriesEnabled;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final updated = await ref.read(spotsActionsProvider).updateMySpotProfile(
            slug: _slugCtrl.text,
            publicBio: _bioCtrl.text,
            publicHours: _hoursCtrl.text,
            publicContactUrl: _contactUrlCtrl.text,
            publicInquiriesEnabled: _inquiriesEnabled,
          );
      if (!mounted) return;
      _hydratedKey = null;
      _hydrate(updated);
      ref.invalidate(mySpotProfileProvider);
      if (updated.slug != null) {
        ref.invalidate(publicSpotProfileProvider(updated.slug!));
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text(
            updated.slug != null
                ? 'Public page saved (/s/${updated.slug}).'
                : 'Public page saved (hidden until a slug is set).',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text(msg),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profileAsync = ref.watch(mySpotProfileProvider);

    return profileAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (profile) {
        if (profile == null) return const SizedBox.shrink();
        _hydrate(profile);
        final savedSlug = profile.slug;
        final slugPath = savedSlug != null ? '/s/$savedSlug' : null;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.public,
                  color: InfernalColors.gold,
                  size: 18,
                ),
                const SizedBox(width: InfernalSpacing.xs),
                const Expanded(
                  child: Text(
                    'PUBLIC STOREFRONT PAGE',
                    style: TextStyle(
                      color: InfernalColors.gold,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      letterSpacing: 1.8,
                    ),
                  ),
                ),
                if (slugPath != null) ...[
                  IconButton(
                    key: const ValueKey('public-spot-copy-link'),
                    tooltip: 'Copy public link',
                    icon: const Icon(
                      Icons.copy_outlined,
                      size: 18,
                      color: InfernalColors.textSecondary,
                    ),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: slugPath));
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Copied $slugPath')),
                      );
                    },
                  ),
                  IconButton(
                    key: const ValueKey('public-spot-open-link'),
                    tooltip: 'View public page',
                    icon: const Icon(
                      Icons.open_in_new,
                      size: 18,
                      color: InfernalColors.gold,
                    ),
                    onPressed: () => context.go(slugPath),
                  ),
                ],
              ],
            ),
            const SizedBox(height: InfernalSpacing.xs),
            Text(
              slugPath != null
                  ? 'Live at $slugPath. Only the fields below are public — clients, docs, pricing, and drives stay private.'
                  : 'Set a URL slug to publish your read-only storefront page at /s/<slug>.',
              style: const TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 11,
              ),
            ),
            const SizedBox(height: InfernalSpacing.sm),
            NeonPlate(
              key: const ValueKey('public-spot-editor-card'),
              color: InfernalColors.gold,
              padding: const EdgeInsets.all(InfernalSpacing.md),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      key: const ValueKey('public-spot-slug-field'),
                      controller: _slugCtrl,
                      style: const TextStyle(
                        color: InfernalColors.textPrimary,
                        fontSize: 13,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Public URL Slug (e.g. alex-booth)',
                        prefixText: '/s/',
                        labelStyle: TextStyle(fontSize: 12),
                      ),
                      validator: (val) {
                        final clean = (val ?? '').trim().toLowerCase();
                        if (clean.isEmpty) return null;
                        if (!kSpotSlugPattern.hasMatch(clean)) {
                          return 'Use lowercase letters, numbers, and hyphens only.';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: InfernalSpacing.sm),
                    TextFormField(
                      key: const ValueKey('public-spot-bio-field'),
                      controller: _bioCtrl,
                      maxLines: 3,
                      maxLength: 500,
                      style: const TextStyle(
                        color: InfernalColors.textPrimary,
                        fontSize: 13,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Public Bio',
                        labelStyle: TextStyle(fontSize: 12),
                      ),
                    ),
                    const SizedBox(height: InfernalSpacing.sm),
                    TextFormField(
                      key: const ValueKey('public-spot-hours-field'),
                      controller: _hoursCtrl,
                      maxLength: 200,
                      style: const TextStyle(
                        color: InfernalColors.textPrimary,
                        fontSize: 13,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Public Hours (e.g. Tue-Sat 11am-7pm)',
                        labelStyle: TextStyle(fontSize: 12),
                      ),
                    ),
                    const SizedBox(height: InfernalSpacing.sm),
                    TextFormField(
                      key: const ValueKey('public-spot-contact-url-field'),
                      controller: _contactUrlCtrl,
                      keyboardType: TextInputType.url,
                      maxLength: 300,
                      style: const TextStyle(
                        color: InfernalColors.textPrimary,
                        fontSize: 13,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Public Booking / Contact URL (https://...)',
                        labelStyle: TextStyle(fontSize: 12),
                      ),
                      validator: (val) {
                        final clean = (val ?? '').trim();
                        if (clean.isEmpty) return null;
                        if (!kSpotContactUrlPattern.hasMatch(clean)) {
                          return 'Must start with https:// and include a valid domain.';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: InfernalSpacing.sm),
                    SwitchListTile(
                      key: const ValueKey('public-spot-inquiries-toggle'),
                      contentPadding: EdgeInsets.zero,
                      activeThumbColor: InfernalColors.gold,
                      title: const Text(
                        'Accept online tattoo inquiries',
                        style: TextStyle(
                          color: InfernalColors.textPrimary,
                          fontSize: 13,
                        ),
                      ),
                      subtitle: const Text(
                        'Show the inquiry form on your public /s/:slug page.',
                        style: TextStyle(
                          color: InfernalColors.textMuted,
                          fontSize: 11,
                        ),
                      ),
                      value: _inquiriesEnabled,
                      onChanged: _saving
                          ? null
                          : (val) => setState(() => _inquiriesEnabled = val),
                    ),
                    const SizedBox(height: InfernalSpacing.md),
                    ElevatedButton.icon(
                      key: const ValueKey('public-spot-save-button'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: InfernalColors.gold,
                        foregroundColor: Colors.black,
                      ),
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.black,
                              ),
                            )
                          : const Icon(Icons.save_outlined, size: 16),
                      label: const Text(
                        'SAVE PUBLIC PAGE',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
