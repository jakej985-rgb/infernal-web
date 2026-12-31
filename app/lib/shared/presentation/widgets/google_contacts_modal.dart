import 'package:flutter/material.dart';

import '../../../app/theme/tokens.dart';
import '../../core/services/integration_service.dart';

/// Shared read-only preview modal for Google Contacts (shop label or all).
class GoogleContactsModal extends StatefulWidget {
  const GoogleContactsModal({
    super.key,
    required this.service,
    required this.contactGroupName,
  });

  final IntegrationService service;
  final String contactGroupName;

  @override
  State<GoogleContactsModal> createState() => _GoogleContactsModalState();
}

class _GoogleContactsModalState extends State<GoogleContactsModal> {
  bool _shopGroupOnly = true;
  bool _loading = true;
  String? _error;
  List<GoogleContact> _contacts = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.service.getGoogleContacts(
        shopGroupOnly: _shopGroupOnly,
      );
      if (!mounted) return;
      setState(() {
        _contacts = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final labelName = widget.contactGroupName.isNotEmpty
        ? widget.contactGroupName
        : 'shop label';
    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text(
        'GOOGLE CONTACTS',
        style: TextStyle(
          color: InfernalColors.textPrimary,
          fontWeight: FontWeight.bold,
          letterSpacing: 2,
          fontSize: 15,
        ),
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              key: const ValueKey('google-contacts-shop-only-switch'),
              contentPadding: EdgeInsets.zero,
              activeThumbColor: InfernalColors.gold,
              title: const Text(
                'Shop label only',
                style: TextStyle(color: InfernalColors.textPrimary, fontSize: 13),
              ),
              subtitle: Text(
                'Show only contacts labeled "$labelName".',
                style: const TextStyle(
                  color: InfernalColors.textMuted,
                  fontSize: 11,
                ),
              ),
              value: _shopGroupOnly,
              onChanged: (next) {
                setState(() => _shopGroupOnly = next);
                _load();
              },
            ),
            const Divider(color: InfernalColors.border, height: 1),
            const SizedBox(height: InfernalSpacing.sm),
            SizedBox(
              height: 240,
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: InfernalColors.gold,
                      ),
                    )
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Failed to load contacts: $_error',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: InfernalColors.error,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: InfernalSpacing.sm),
                              TextButton(
                                onPressed: _load,
                                child: const Text('RETRY'),
                              ),
                            ],
                          ),
                        )
                      : _contacts.isEmpty
                          ? Center(
                              child: Text(
                                _shopGroupOnly
                                    ? 'No contacts found under "$labelName".'
                                    : 'No Google contacts found.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: InfernalColors.textMuted,
                                  fontSize: 12,
                                ),
                              ),
                            )
                          : ListView.separated(
                              itemCount: _contacts.length,
                              separatorBuilder: (_, _) => const Divider(
                                color: InfernalColors.border,
                                height: 1,
                              ),
                              itemBuilder: (_, idx) {
                                final c = _contacts[idx];
                                final subtitleParts = [
                                  if (c.email.isNotEmpty) c.email,
                                  if (c.phone.isNotEmpty) c.phone,
                                ];
                                return ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                    c.name.isNotEmpty ? c.name : '(Unnamed)',
                                    style: const TextStyle(
                                      color: InfernalColors.textPrimary,
                                      fontSize: 13,
                                    ),
                                  ),
                                  subtitle: subtitleParts.isNotEmpty
                                      ? Text(
                                          subtitleParts.join(' · '),
                                          style: const TextStyle(
                                            color: InfernalColors.textMuted,
                                            fontSize: 11,
                                          ),
                                        )
                                      : null,
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CLOSE'),
        ),
      ],
    );
  }
}
