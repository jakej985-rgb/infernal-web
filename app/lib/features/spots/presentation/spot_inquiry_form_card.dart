import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../data/spots_provider.dart';

/// Public tattoo inquiry intake form rendered on `/s/:slug` when enabled.
class SpotInquiryFormCard extends ConsumerStatefulWidget {
  const SpotInquiryFormCard({
    super.key,
    required this.slug,
    required this.accent,
  });

  final String slug;
  final Color accent;

  @override
  ConsumerState<SpotInquiryFormCard> createState() =>
      _SpotInquiryFormCardState();
}

class _SpotInquiryFormCardState extends ConsumerState<SpotInquiryFormCard> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _placementCtrl = TextEditingController();
  final _sizeCtrl = TextEditingController();
  final _styleCtrl = TextEditingController();
  final _budgetCtrl = TextEditingController();
  final _datesCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _websiteCtrl = TextEditingController();

  bool _expanded = false;
  bool _submitting = false;
  bool _submitted = false;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _placementCtrl.dispose();
    _sizeCtrl.dispose();
    _styleCtrl.dispose();
    _budgetCtrl.dispose();
    _datesCtrl.dispose();
    _descCtrl.dispose();
    _websiteCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref.read(spotInquiryActionsProvider).submitPublicInquiry(
        slug: widget.slug,
        clientName: _nameCtrl.text,
        clientEmail: _emailCtrl.text,
        clientPhone: _phoneCtrl.text,
        placement: _placementCtrl.text,
        sizeEstimate: _sizeCtrl.text,
        style: _styleCtrl.text,
        budgetRange: _budgetCtrl.text,
        preferredDates: _datesCtrl.text,
        description: _descCtrl.text,
        website: _websiteCtrl.text,
      );
      if (!mounted) return;
      setState(() => _submitted = true);
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _error = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), ''),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_submitted) {
      return NeonPlate(
        key: const ValueKey('public-inquiry-success'),
        color: Colors.green,
        padding: const EdgeInsets.all(InfernalSpacing.lg),
        child: Column(
          children: [
            const Icon(Icons.check_circle_outline, color: Colors.green, size: 36),
            const SizedBox(height: InfernalSpacing.sm),
            const Text(
              'INQUIRY SENT',
              style: TextStyle(
                color: InfernalColors.textPrimary,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.5,
              ),
            ),
            const SizedBox(height: InfernalSpacing.xs),
            const Text(
              'Thanks for reaching out. The studio will review your request '
              'and reply to the email you provided.',
              textAlign: TextAlign.center,
              style: TextStyle(color: InfernalColors.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: InfernalSpacing.md),
            TextButton(
              onPressed: () {
                _formKey.currentState?.reset();
                _nameCtrl.clear();
                _emailCtrl.clear();
                _phoneCtrl.clear();
                _placementCtrl.clear();
                _sizeCtrl.clear();
                _styleCtrl.clear();
                _budgetCtrl.clear();
                _datesCtrl.clear();
                _descCtrl.clear();
                _websiteCtrl.clear();
                setState(() {
                  _submitted = false;
                  _expanded = false;
                });
              },
              child: const Text('SEND ANOTHER INQUIRY'),
            ),
          ],
        ),
      );
    }

    if (!_expanded) {
      return OutlinedButton.icon(
        key: const ValueKey('public-inquiry-open'),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 14),
          side: BorderSide(color: widget.accent.withValues(alpha: 0.7)),
          foregroundColor: InfernalColors.textPrimary,
        ),
        onPressed: () => setState(() => _expanded = true),
        icon: Icon(Icons.mail_outline, color: widget.accent, size: 18),
        label: const Text(
          'SEND A TATTOO INQUIRY',
          style: TextStyle(letterSpacing: 1.2, fontWeight: FontWeight.bold),
        ),
      );
    }

    return NeonPlate(
      key: const ValueKey('public-inquiry-form'),
      color: widget.accent,
      padding: const EdgeInsets.all(InfernalSpacing.lg),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'REQUEST AN APPOINTMENT',
                    style: TextStyle(
                      color: widget.accent,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.5,
                      fontSize: 12,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  color: InfernalColors.textMuted,
                  onPressed: () => setState(() => _expanded = false),
                ),
              ],
            ),
            const SizedBox(height: InfernalSpacing.sm),
            // Hidden honeypot field (never visible to humans/screen readers).
            Offstage(
              child: ExcludeSemantics(
                child: TextFormField(
                  controller: _websiteCtrl,
                  decoration: const InputDecoration(labelText: 'Website'),
                ),
              ),
            ),
            TextFormField(
              key: const ValueKey('inquiry-name'),
              controller: _nameCtrl,
              maxLength: 120,
              decoration: const InputDecoration(labelText: 'Your Name *'),
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'Enter your name' : null,
            ),
            const SizedBox(height: InfernalSpacing.sm),
            TextFormField(
              key: const ValueKey('inquiry-email'),
              controller: _emailCtrl,
              maxLength: 200,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email *'),
              validator: (v) {
                final email = (v ?? '').trim();
                if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
                  return 'Enter a valid email address';
                }
                return null;
              },
            ),
            const SizedBox(height: InfernalSpacing.sm),
            TextFormField(
              controller: _phoneCtrl,
              maxLength: 40,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Phone (optional)'),
            ),
            const SizedBox(height: InfernalSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    key: const ValueKey('inquiry-placement'),
                    controller: _placementCtrl,
                    maxLength: 120,
                    decoration: const InputDecoration(labelText: 'Placement *'),
                    validator: (v) =>
                        (v ?? '').trim().isEmpty ? 'Required' : null,
                  ),
                ),
                const SizedBox(width: InfernalSpacing.sm),
                Expanded(
                  child: TextFormField(
                    controller: _sizeCtrl,
                    maxLength: 80,
                    decoration: const InputDecoration(labelText: 'Approx. Size'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: InfernalSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _styleCtrl,
                    maxLength: 80,
                    decoration: const InputDecoration(labelText: 'Style'),
                  ),
                ),
                const SizedBox(width: InfernalSpacing.sm),
                Expanded(
                  child: TextFormField(
                    controller: _budgetCtrl,
                    maxLength: 80,
                    decoration: const InputDecoration(labelText: 'Budget'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: InfernalSpacing.sm),
            TextFormField(
              controller: _datesCtrl,
              maxLength: 160,
              decoration: const InputDecoration(
                labelText: 'Preferred Dates / Availability',
              ),
            ),
            const SizedBox(height: InfernalSpacing.sm),
            TextFormField(
              key: const ValueKey('inquiry-description'),
              controller: _descCtrl,
              maxLines: 4,
              maxLength: 1500,
              decoration: const InputDecoration(
                labelText: 'Describe Your Idea *',
                alignLabelWithHint: true,
              ),
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'Tell us about your idea' : null,
            ),
            if (_error != null) ...[
              const SizedBox(height: InfernalSpacing.sm),
              Text(
                _error!,
                style: const TextStyle(
                  color: InfernalColors.error,
                  fontSize: 12,
                ),
              ),
            ],
            const SizedBox(height: InfernalSpacing.md),
            ElevatedButton(
              key: const ValueKey('public-inquiry-submit'),
              onPressed: _submitting ? null : _submit,
              child: _submitting
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('SUBMIT INQUIRY'),
            ),
          ],
        ),
      ),
    );
  }
}
