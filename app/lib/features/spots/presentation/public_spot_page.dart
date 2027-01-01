import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router.dart';
import '../../../app/theme/tokens.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../data/spots_provider.dart';
import '../domain/spot_models.dart';
import 'spot_inquiry_form_card.dart';

/// Public read-only storefront page served at `/s/:slug` for active studios,
/// sub-shops, and independent contractors. Never queries private CRM tables.
class PublicSpotPage extends ConsumerWidget {
  const PublicSpotPage({super.key, required this.slug});

  final String slug;

  Color _accentFrom(String? hex) {
    if (hex == null || !RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(hex)) {
      return InfernalColors.blood;
    }
    return Color(int.parse('FF${hex.substring(1)}', radix: 16));
  }

  Future<void> _copyUrl(BuildContext context, String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Booking link copied to clipboard.')),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(publicSpotProfileProvider(slug));

    return Scaffold(
      backgroundColor: InfernalColors.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(InfernalSpacing.lg),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: profileAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(InfernalSpacing.xl),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (_, _) => _SpotUnavailableCard(
                  onSignIn: () => context.go(AppRoutes.login),
                ),
                data: (profile) {
                  if (profile == null) {
                    return _SpotUnavailableCard(
                      onSignIn: () => context.go(AppRoutes.login),
                    );
                  }
                  return _buildProfileCard(context, profile);
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildProfileCard(BuildContext context, PublicSpotProfile profile) {
    final accent = _accentFrom(profile.accentColor);
    final contactUrl = profile.safeContactUrl;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NeonPlate(
          color: accent,
          padding: const EdgeInsets.all(InfernalSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: accent.withValues(alpha: 0.5)),
                ),
                child: Text(
                  profile.typeLabel,
                  style: TextStyle(
                    color: accent,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5,
                  ),
                ),
              ),
              const SizedBox(height: InfernalSpacing.md),
              Text(
                profile.displayName,
                key: const ValueKey('public-spot-name'),
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  color: InfernalColors.textPrimary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (profile.parentName != null) ...[
                const SizedBox(height: 4),
                Text(
                  'at ${profile.parentName}',
                  key: const ValueKey('public-spot-parent'),
                  style: const TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 14,
                  ),
                ),
              ],
              if (profile.publicBio != null) ...[
                const SizedBox(height: InfernalSpacing.md),
                Text(
                  profile.publicBio!,
                  key: const ValueKey('public-spot-bio'),
                  style: const TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 14,
                    height: 1.5,
                  ),
                ),
              ],
              if (profile.publicHours != null) ...[
                const SizedBox(height: InfernalSpacing.md),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.schedule, size: 16, color: accent),
                    const SizedBox(width: InfernalSpacing.xs),
                    Expanded(
                      child: Text(
                        profile.publicHours!,
                        key: const ValueKey('public-spot-hours'),
                        style: const TextStyle(
                          color: InfernalColors.textPrimary,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (contactUrl != null) ...[
                const SizedBox(height: InfernalSpacing.lg),
                SelectableText(
                  contactUrl,
                  style: const TextStyle(
                    color: InfernalColors.arcane,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: InfernalSpacing.xs),
                OutlinedButton.icon(
                  key: const ValueKey('public-spot-copy-link'),
                  onPressed: () => _copyUrl(context, contactUrl),
                  icon: const Icon(Icons.copy_outlined, size: 16),
                  label: const Text('COPY BOOKING / INQUIRY LINK'),
                ),
              ],
            ],
          ),
        ),
        if (profile.publicInquiriesEnabled) ...[
          const SizedBox(height: InfernalSpacing.md),
          SpotInquiryFormCard(slug: profile.slug, accent: accent),
        ],
        const SizedBox(height: InfernalSpacing.md),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              'Infernal Ink & Steel',
              style: TextStyle(color: InfernalColors.textMuted, fontSize: 12),
            ),
            const Text(
              ' · ',
              style: TextStyle(color: InfernalColors.textMuted, fontSize: 12),
            ),
            TextButton(
              onPressed: () => context.go(AppRoutes.login),
              child: const Text('STAFF SIGN IN'),
            ),
          ],
        ),
      ],
    );
  }
}

class _SpotUnavailableCard extends StatelessWidget {
  const _SpotUnavailableCard({required this.onSignIn});

  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    return NeonPlate(
      key: const ValueKey('public-spot-not-found'),
      color: InfernalColors.border,
      padding: const EdgeInsets.all(InfernalSpacing.lg),
      child: Column(
        children: [
          const Icon(
            Icons.storefront_outlined,
            color: InfernalColors.textMuted,
            size: 40,
          ),
          const SizedBox(height: InfernalSpacing.sm),
          const Text(
            'SPOT NOT AVAILABLE',
            style: TextStyle(
              color: InfernalColors.textPrimary,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.5,
            ),
          ),
          const SizedBox(height: InfernalSpacing.xs),
          const Text(
            'This studio or contractor page does not exist or is currently inactive.',
            textAlign: TextAlign.center,
            style: TextStyle(color: InfernalColors.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: InfernalSpacing.md),
          OutlinedButton(
            onPressed: onSignIn,
            child: const Text('GO TO SIGN IN'),
          ),
        ],
      ),
    );
  }
}
