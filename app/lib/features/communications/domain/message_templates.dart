class QuickMessageTemplate {
  const QuickMessageTemplate({
    required this.id,
    required this.label,
    required this.subject,
    required this.body,
  });

  final String id;
  final String label;
  final String subject;
  final String body;
}

const kQuickMessageTemplates = <QuickMessageTemplate>[
  QuickMessageTemplate(
    id: 'bring_id',
    label: 'Bring ID',
    subject: 'Reminder: Bring a valid photo ID',
    body:
        'Quick reminder to bring a valid government-issued photo ID to your '
        'upcoming appointment, and stay hydrated beforehand!',
  ),
  QuickMessageTemplate(
    id: 'reschedule',
    label: 'Reschedule',
    subject: 'Let us reschedule your appointment',
    body:
        'We need to move your upcoming session. Reply with a couple of dates '
        'and times that work best for you and we will get you locked in.',
  ),
  QuickMessageTemplate(
    id: 'aftercare',
    label: 'Aftercare',
    subject: 'Tattoo aftercare check-in',
    body:
        'Hope your new piece is healing smoothly! Remember to wash gently, '
        'apply a thin layer of unscented moisturizer, and avoid direct sun or '
        'soaking while it heals. Reply with a healed photo if you like!',
  ),
  QuickMessageTemplate(
    id: 'deposit',
    label: 'Deposit Reminder',
    subject: 'Deposit reminder to lock in your date',
    body:
        'Just a friendly reminder that your deposit is still pending to hold '
        'your appointment slot. Let us know once you are ready!',
  ),
];

/// Builds an RFC 5724 `sms:` URI for opening the device messaging app cleanly.
Uri? buildSmsLaunchUri({required String phone, required String body}) {
  final sanitized = phone.replaceAll(RegExp(r'[^0-9+]'), '');
  if (sanitized.isEmpty) return null;
  return Uri(
    scheme: 'sms',
    path: sanitized,
    queryParameters: body.trim().isEmpty ? null : {'body': body.trim()},
  );
}
