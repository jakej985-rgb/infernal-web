import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/theme/tokens.dart';
import '../../../shared/core/services/integration_service.dart';
import '../../../shared/presentation/widgets/neon_divider.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/url_launcher_helper.dart';
import 'portfolio_storage_section.dart';

class IntegrationsPage extends ConsumerStatefulWidget {
  const IntegrationsPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<IntegrationsPage> createState() => _IntegrationsPageState();
}

class _IntegrationsPageState extends ConsumerState<IntegrationsPage> {
  final _formKey = GlobalKey<FormState>();
  final _hostController = TextEditingController();
  final _portController = TextEditingController(text: '587');
  final _userController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _isTesting = false;
  bool _isSaving = false;
  bool _isDisconnecting = false;
  bool _isConnectingGoogle = false;
  bool _isSyncingAppointments = false;
  bool _isTogglingGoogleEmail = false;
  bool _googleNotConfigured = false;
  bool _showSmtpForm = false;


  @override
  void dispose() {
    _hostController.dispose();
    _portController.dispose();
    _userController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _testSmtpConnection() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isTesting = true);
    final service = ref.read(integrationServiceProvider);

    try {
      await service.testSmtpConnection(
        host: _hostController.text.trim(),
        port: int.parse(_portController.text.trim()),
        user: _userController.text.trim(),
        password: _passwordController.text,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: InfernalColors.success,
            content: Text('SMTP Ritual Verified! Test email dispatched successfully.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: InfernalColors.error,
            content: Text('Ritual failure: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isTesting = false);
    }
  }

  Future<void> _saveSmtpConfig() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);
    final service = ref.read(integrationServiceProvider);

    try {
      await service.saveSmtpConfig(
        host: _hostController.text.trim(),
        port: int.parse(_portController.text.trim()),
        user: _userController.text.trim(),
        password: _passwordController.text,
      );
      if (mounted) {
        setState(() {
          _showSmtpForm = false;
          _passwordController.clear();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: InfernalColors.success,
            content: Text('SMTP configuration successfully locked in.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: InfernalColors.error,
            content: Text('Failed to save settings: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _connectGoogle() async {
    setState(() {
      _isConnectingGoogle = true;
      _googleNotConfigured = false;
    });
    try {
      final authUrl = await ref
          .read(integrationServiceProvider)
          .startGoogleOAuth(redirectUrl: getCurrentUrl());
      openUrl(authUrl);
    } on GoogleOAuthNotConfiguredException catch (e) {
      if (mounted) {
        setState(() => _googleNotConfigured = true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: InfernalColors.gold,
            content: Text(
              e.message,
              style: const TextStyle(color: Colors.black),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: InfernalColors.error,
            content: Text('Could not start Google Workspace connection: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isConnectingGoogle = false);
    }
  }

  Future<void> _syncAllAppointments() async {
    setState(() => _isSyncingAppointments = true);
    try {
      final result = await ref
          .read(integrationServiceProvider)
          .syncAllAppointments();
      if (!mounted) return;
      final synced = result['synced'] as num? ?? 0;
      final failed = result['failed'] as num? ?? 0;
      final calendarName = result['calendarName'] as String? ?? '';
      final target = calendarName.isNotEmpty ? ' to $calendarName' : '';
      final suffix = failed > 0 ? ' ($failed failed)' : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor:
              failed > 0 ? InfernalColors.gold : InfernalColors.success,
          content: Text(
            'Synced $synced appointment${synced == 1 ? '' : 's'}$target$suffix.',
            style: TextStyle(
              color: failed > 0 ? Colors.black : Colors.white,
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: InfernalColors.error,
            content: Text('Appointment sync failed: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSyncingAppointments = false);
    }
  }

  Future<void> _openGoogleContactsPreview(String contactGroupName) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _GoogleContactsPreviewDialog(
        service: ref.read(integrationServiceProvider),
        contactGroupName: contactGroupName,
      ),
    );
  }

  Future<void> _toggleGoogleEmail(bool enabled, bool smtpConnected) async {
    setState(() => _isTogglingGoogleEmail = true);
    try {
      await ref
          .read(integrationServiceProvider)
          .setGoogleEmailEnabled(enabled);
      if (!mounted) return;
      final message = enabled
          ? 'Outbound email switched to Gmail (SMTP is not used).'
          : (smtpConnected
              ? 'Outbound email switched to SMTP. Google Calendar & Contacts stay synced.'
              : 'Gmail email disabled. Configure SMTP below to send emails.');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text(message),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: InfernalColors.error,
            content: Text('Could not update email toggle: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isTogglingGoogleEmail = false);
    }
  }

  Future<void> _disconnect({
    required String target,
    required bool otherConnected,
  }) async {
    final title = switch (target) {
      'google' => 'SEVER GOOGLE GATEWAY?',
      'smtp' => 'SEVER SMTP GATEWAY?',
      _ => 'SEVER INTEGRATION?',
    };
    final detail = switch (target) {
      'google' => otherConnected
          ? 'Removes Google tokens, Calendar, and Contacts sync. Your SMTP email configuration stays active.'
          : 'Removes Google tokens, Calendar, and Contacts sync from the database.',
      'smtp' => otherConnected
          ? 'Removes your SMTP credentials. Google Calendar & Contacts stay connected.'
          : 'Removes your SMTP credentials from the database.',
      _ =>
        'This will wipe all active tokens and credentials from the system database. Invocations will be disabled.',
    };
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: Text(
          title,
          style: const TextStyle(color: InfernalColors.error, fontWeight: FontWeight.bold, letterSpacing: 2),
        ),
        content: Text(
          detail,
          style: const TextStyle(color: InfernalColors.textPrimary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: InfernalColors.blood),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('DISCONNECT'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _isDisconnecting = true);
    try {
      await ref
          .read(integrationServiceProvider)
          .disconnectIntegration(target: target);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: InfernalColors.success,
            content: Text('Integration severed successfully.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: InfernalColors.error,
            content: Text('Sever failure: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isDisconnecting = false);
    }
  }

  @override

  Widget build(BuildContext context) {
    final configAsync = ref.watch(watchIntegrationConfigProvider);

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.embedded) ...[
          const NeonDivider(blurRadius: 10, thickness: 0.5),
          const SizedBox(height: InfernalSpacing.md),
        ],
        const Text(
          'Manage Google Workspace, custom SMTP email, and external portfolio '
          'storage providers.',
          style: TextStyle(
            color: InfernalColors.textSecondary,
            fontSize: 13,
            height: 1.4,
          ),
        ),
        const SizedBox(height: InfernalSpacing.lg),
        configAsync.when(
          data: (config) => _buildGateways(config),
          loading: () => const Center(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 40.0),
              child: CircularProgressIndicator(color: InfernalColors.blood),
            ),
          ),
          error: (err, _) => NeonPlate(
            color: InfernalColors.error,
            child: Padding(
              padding: const EdgeInsets.all(InfernalSpacing.md),
              child: Text(
                'Conduit Error: $err',
                style: const TextStyle(color: InfernalColors.textPrimary),
              ),
            ),
          ),
        ),
        const PortfolioStorageSection(),
      ],
    );

    if (widget.embedded) {
      return content;
    }

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: const Text(
          'INTEGRATIONS',
          style: TextStyle(
            color: InfernalColors.blood,
            letterSpacing: 3,
            fontSize: 16,
          ),
        ),
        centerTitle: true,
        backgroundColor: InfernalColors.surface,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(InfernalSpacing.lg),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: content,
          ),
        ),
      ),
    );
  }

  Widget _buildGateways(IntegrationConfig config) {
    final activeType = config.type;
    final googleActive = activeType == 'google' || config.google.connected;
    final smtpActive = activeType == 'smtp' || config.smtp.connected;
    final activeEmailProvider = config.activeEmailProvider;
    final smtpIsGmail = smtpActive &&
        IntegrationConfig.isGmailAddress(config.smtp.user);
    final activeServices = _parseGoogleServices(config.google.scopes);

    return Column(
      children: [
        // 1. Google Workspace (Gmail, Calendar & Contacts)
        NeonPlate(
          color: googleActive ? InfernalColors.success : InfernalColors.gold,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.mail_outline,
                    color: googleActive
                        ? InfernalColors.success
                        : InfernalColors.gold,
                    size: 32,
                  ),
                  const SizedBox(width: InfernalSpacing.md),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'GOOGLE WORKSPACE',
                          style: TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            letterSpacing: 2,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Gmail sending, Calendar & Contacts sync',
                          style: TextStyle(color: InfernalColors.textMuted, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  if (googleActive)
                    const Icon(
                      Icons.check_circle,
                      color: InfernalColors.success,
                      size: 20,
                    ),
                ],
              ),
              const SizedBox(height: InfernalSpacing.md),
              const Divider(color: InfernalColors.border, height: 1),
              const SizedBox(height: InfernalSpacing.md),
              if (googleActive) ...[
                _buildGatewayInfo(
                  'Account',
                  config.google.email.isNotEmpty
                      ? config.google.email
                      : 'Connected',
                ),
                _buildGatewayInfo(
                  'Calendar',
                  config.google.calendarName.isNotEmpty
                      ? config.google.calendarName
                      : 'Auto-created on first sync',
                ),
                _buildGatewayInfo(
                  'Contacts Label',
                  config.google.contactGroupName.isNotEmpty
                      ? config.google.contactGroupName
                      : 'Auto-created on first sync',
                ),
                const SizedBox(height: InfernalSpacing.xs),
                Material(
                  color: InfernalColors.background.withValues(alpha: 0.4),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                    side: const BorderSide(
                      color: InfernalColors.border,
                      width: 0.5,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: CheckboxListTile(
                    key: const ValueKey('google-email-enabled-checkbox'),
                    dense: true,
                    activeColor: InfernalColors.success,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: config.google.emailEnabled,
                    onChanged: _isTogglingGoogleEmail || _isDisconnecting
                        ? null
                        : (next) {
                            if (next != null) {
                              _toggleGoogleEmail(next, smtpActive);
                            }
                          },
                    title: const Text(
                      'Use Gmail for outbound email',
                      style: TextStyle(
                        color: InfernalColors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      config.google.emailEnabled
                          ? 'Checked: emails send through Gmail and SMTP is not used. Uncheck to use SMTP while keeping Calendar & Contacts synced.'
                          : (smtpActive
                              ? 'Unchecked: emails send through SMTP (${config.smtp.user}). Google Calendar & Contacts stay synced.'
                              : 'Unchecked: SMTP is not configured yet — configure SMTP below to send emails.'),
                      style: const TextStyle(
                        color: InfernalColors.textMuted,
                        fontSize: 11,
                        height: 1.35,
                      ),
                    ),
                  ),
                ),
                if (activeServices.isNotEmpty) ...[
                  const SizedBox(height: InfernalSpacing.xs),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: activeServices
                        .map(
                          (svc) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: InfernalColors.success.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: InfernalColors.success.withValues(alpha: 0.4),
                                width: 0.5,
                              ),
                            ),
                            child: Text(
                              svc,
                              style: const TextStyle(
                                color: InfernalColors.success,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1,
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ],
                const SizedBox(height: InfernalSpacing.md),
                Wrap(
                  spacing: InfernalSpacing.sm,
                  runSpacing: InfernalSpacing.sm,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('google-sync-appointments-button'),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(
                          color: InfernalColors.success,
                          width: 0.5,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                      ),
                      icon: _isSyncingAppointments
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: InfernalColors.textPrimary,
                              ),
                            )
                          : const Icon(
                              Icons.event_repeat,
                              color: InfernalColors.textPrimary,
                              size: 16,
                            ),
                      label: const Text(
                        'SYNC ALL APPOINTMENTS',
                        style: TextStyle(
                          color: InfernalColors.textPrimary,
                          fontSize: 11,
                          letterSpacing: 1.2,
                        ),
                      ),
                      onPressed:
                          _isSyncingAppointments || _isDisconnecting
                              ? null
                              : _syncAllAppointments,
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('google-contacts-preview-button'),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(
                          color: InfernalColors.gold,
                          width: 0.5,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                      ),
                      icon: const Icon(
                        Icons.contacts_outlined,
                        color: InfernalColors.textPrimary,
                        size: 16,
                      ),
                      label: const Text(
                        'VIEW GOOGLE CONTACTS',
                        style: TextStyle(
                          color: InfernalColors.textPrimary,
                          fontSize: 11,
                          letterSpacing: 1.2,
                        ),
                      ),
                      onPressed: _isDisconnecting
                          ? null
                          : () => _openGoogleContactsPreview(
                                config.google.contactGroupName,
                              ),
                    ),
                    ElevatedButton.icon(
                      key: const ValueKey('google-disconnect-button'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor:
                            InfernalColors.error.withValues(alpha: 0.1),
                        side: const BorderSide(
                          color: InfernalColors.error,
                          width: 0.5,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                      ),
                      icon: _isDisconnecting
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: InfernalColors.textPrimary,
                              ),
                            )
                          : const Icon(
                              Icons.link_off,
                              color: InfernalColors.error,
                              size: 16,
                            ),
                      label: const Text(
                        'SEVER GOOGLE GATEWAY',
                        style: TextStyle(
                          color: InfernalColors.textPrimary,
                          fontSize: 11,
                          letterSpacing: 1.2,
                        ),
                      ),
                      onPressed: _isDisconnecting
                          ? null
                          : () => _disconnect(
                                target: 'google',
                                otherConnected: smtpActive,
                              ),
                    ),
                  ],
                ),
              ] else ...[
                const Text(
                  'Connect your Google account for Gmail sending, a dedicated shop Calendar (<Client> — <Type>), and a dedicated Google Contacts label.',
                  style: TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
                if (smtpActive) ...[
                  const SizedBox(height: InfernalSpacing.sm),
                  Text(
                    smtpIsGmail
                        ? 'Your SMTP uses a Gmail address, so Gmail email will be checked by default (uncheck anytime to use SMTP instead).'
                        : 'Your custom SMTP (${config.smtp.user}) will stay active for email; Gmail email stays unchecked by default.',
                    style: const TextStyle(
                      color: InfernalColors.gold,
                      fontSize: 11,
                      height: 1.35,
                    ),
                  ),
                ],
                if (_googleNotConfigured) ...[
                  const SizedBox(height: InfernalSpacing.sm),
                  Container(
                    key: const ValueKey('google-not-configured-banner'),
                    width: double.infinity,
                    padding: const EdgeInsets.all(InfernalSpacing.sm),
                    decoration: BoxDecoration(
                      color: InfernalColors.gold.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: InfernalColors.gold.withValues(alpha: 0.5),
                        width: 0.5,
                      ),
                    ),
                    child: const Text(
                      'Google Workspace OAuth is not configured on this server yet.',
                      style: TextStyle(
                        color: InfernalColors.gold,
                        fontSize: 11,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: InfernalSpacing.md),
                OutlinedButton.icon(
                  key: const ValueKey('google-connect-button'),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(
                      color: InfernalColors.gold,
                      width: 0.5,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                  ),
                  icon: _isConnectingGoogle
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: InfernalColors.gold,
                          ),
                        )
                      : const Icon(
                          Icons.link,
                          color: InfernalColors.gold,
                          size: 16,
                        ),
                  label: const Text(
                    'CONNECT GOOGLE WORKSPACE',
                    style: TextStyle(
                      color: InfernalColors.textPrimary,
                      fontSize: 11,
                      letterSpacing: 1.2,
                    ),
                  ),
                  onPressed: _isConnectingGoogle ? null : _connectGoogle,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: InfernalSpacing.lg),

        // 2. SMTP Gateway
        NeonPlate(
          color: activeEmailProvider == 'smtp'
              ? InfernalColors.success
              : (smtpActive ? InfernalColors.gold : InfernalColors.arcane),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.dns_outlined,
                    color: activeEmailProvider == 'smtp'
                        ? InfernalColors.success
                        : (smtpActive
                            ? InfernalColors.gold
                            : InfernalColors.arcane),
                    size: 32,
                  ),
                  const SizedBox(width: InfernalSpacing.md),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'SMTP EMAIL',
                          style: TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            letterSpacing: 2,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Outbound custom email (used when Gmail toggle is unchecked)',
                          style: TextStyle(color: InfernalColors.textMuted, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  if (activeEmailProvider == 'smtp')
                    const Icon(Icons.check_circle, color: InfernalColors.success, size: 20)
                  else if (smtpActive && activeEmailProvider == 'google')
                    const Text(
                      'PAUSED (GMAIL ON)',
                      style: TextStyle(
                        color: InfernalColors.gold,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.8,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: InfernalSpacing.md),
              const Divider(color: InfernalColors.border, height: 1),
              const SizedBox(height: InfernalSpacing.md),
              if (smtpActive && _showSmtpForm) ...[
                const Text(
                  'Re-enter the SMTP password to test or update settings. '
                  'Stored passwords are never sent back to the browser.',
                  style: TextStyle(color: InfernalColors.textMuted, fontSize: 11, height: 1.35),
                ),
                const SizedBox(height: InfernalSpacing.sm),
                _buildSmtpForm(),
              ] else if (smtpActive) ...[
                _buildGatewayInfo('Server Host', config.smtp.host),
                _buildGatewayInfo('Port', config.smtp.port.toString()),
                _buildGatewayInfo('Authentication', config.smtp.user),
                if (activeEmailProvider == 'google') ...[
                  const SizedBox(height: InfernalSpacing.xs),
                  const Text(
                    'Not currently used because "Use Gmail for outbound email" is checked above. Uncheck it to send via SMTP.',
                    style: TextStyle(
                      color: InfernalColors.gold,
                      fontSize: 11,
                      height: 1.35,
                    ),
                  ),
                ],
                const SizedBox(height: InfernalSpacing.md),
                Wrap(
                  spacing: InfernalSpacing.sm,
                  runSpacing: InfernalSpacing.sm,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('smtp-update-test-button'),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(
                          color: InfernalColors.arcane,
                          width: 0.5,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                      ),
                      icon: const Icon(
                        Icons.tune,
                        color: InfernalColors.textPrimary,
                        size: 16,
                      ),
                      label: const Text(
                        'UPDATE / TEST SMTP',
                        style: TextStyle(
                          color: InfernalColors.textPrimary,
                          fontSize: 11,
                          letterSpacing: 1.2,
                        ),
                      ),
                      onPressed: () {
                        _hostController.text = config.smtp.host;
                        _portController.text = config.smtp.port.toString();
                        _userController.text = config.smtp.user;
                        _passwordController.clear();
                        setState(() => _showSmtpForm = true);
                      },
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor:
                            InfernalColors.error.withValues(alpha: 0.1),
                        side: const BorderSide(
                          color: InfernalColors.error,
                          width: 0.5,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                      ),
                      icon: _isDisconnecting
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: InfernalColors.textPrimary,
                              ),
                            )
                          : const Icon(
                              Icons.link_off,
                              color: InfernalColors.error,
                              size: 16,
                            ),
                      label: const Text(
                        'SEVER SMTP GATEWAY',
                        style: TextStyle(
                          color: InfernalColors.textPrimary,
                          fontSize: 11,
                          letterSpacing: 1.2,
                        ),
                      ),
                      onPressed: _isDisconnecting
                          ? null
                          : () => _disconnect(
                                target: 'smtp',
                                otherConnected: googleActive,
                              ),
                    ),
                  ],
                ),
              ] else if (_showSmtpForm) ...[
                _buildSmtpForm(),
              ] else ...[
                const Text(
                  'Send outbound notifications and confirmations with a custom SMTP server. Google Calendar & Contacts stay connected when you uncheck the Gmail email toggle above.',
                  style: TextStyle(color: InfernalColors.textSecondary, fontSize: 12, height: 1.4),
                ),
                const SizedBox(height: InfernalSpacing.md),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(
                      color: InfernalColors.arcane,
                      width: 0.5,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                  ),
                  icon: const Icon(
                    Icons.settings_suggest,
                    color: InfernalColors.textPrimary,
                    size: 16,
                  ),
                  label: const Text(
                    'CONFIGURE SMTP GATEWAY',
                    style: TextStyle(
                      color: InfernalColors.textPrimary,
                      fontSize: 11,
                      letterSpacing: 1.2,
                    ),
                  ),
                  onPressed: () => setState(() => _showSmtpForm = true),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  List<String> _parseGoogleServices(List<String> scopes) {
    final services = <String>[];
    if (scopes.any((s) => s.contains('gmail'))) services.add('GMAIL');
    if (scopes.any((s) => s.contains('calendar'))) services.add('CALENDAR');
    if (scopes.any((s) => s.contains('contacts'))) services.add('CONTACTS');
    return services;
  }

  Widget _buildGatewayInfo(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: InfernalSpacing.sm),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: InfernalColors.textMuted, fontSize: 12)),
          const SizedBox(width: InfernalSpacing.md),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: InfernalColors.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSmtpForm() {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextFormField(
            controller: _hostController,
            style: const TextStyle(color: InfernalColors.textPrimary, fontSize: 13),
            decoration: const InputDecoration(
              labelText: 'Host Server (e.g. smtp.gmail.com)',
              labelStyle: TextStyle(fontSize: 12),
            ),
            validator: (val) => val == null || val.trim().isEmpty ? 'Server host required' : null,
          ),
          const SizedBox(height: InfernalSpacing.sm),
          TextFormField(
            controller: _portController,
            style: const TextStyle(color: InfernalColors.textPrimary, fontSize: 13),
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Port (e.g. 587 or 465)',
              labelStyle: TextStyle(fontSize: 12),
            ),
            validator: (val) {
              if (val == null || val.trim().isEmpty) return 'Port required';
              if (int.tryParse(val.trim()) == null) return 'Invalid integer port';
              return null;
            },
          ),
          const SizedBox(height: InfernalSpacing.sm),
          TextFormField(
            controller: _userController,
            style: const TextStyle(color: InfernalColors.textPrimary, fontSize: 13),
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Authentication User / Email',
              labelStyle: TextStyle(fontSize: 12),
            ),
            validator: (val) => val == null || val.trim().isEmpty ? 'Authentication user required' : null,
          ),
          const SizedBox(height: InfernalSpacing.sm),
          TextFormField(
            controller: _passwordController,
            style: const TextStyle(color: InfernalColors.textPrimary, fontSize: 13),
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Authentication Password',
              labelStyle: TextStyle(fontSize: 12),
            ),
            validator: (val) => val == null || val.isEmpty ? 'Authentication password required' : null,
          ),
          const SizedBox(height: InfernalSpacing.lg),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: InfernalColors.arcane, width: 0.5),
                  ),
                  onPressed: _isTesting || _isSaving ? null : _testSmtpConnection,
                  child: _isTesting
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: InfernalColors.textPrimary))
                      : const Text('TEST CONDUIT', style: TextStyle(color: InfernalColors.textPrimary, fontSize: 11)),
                ),
              ),
              const SizedBox(width: InfernalSpacing.sm),
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: InfernalColors.arcane),
                  onPressed: _isTesting || _isSaving ? null : _saveSmtpConfig,
                  child: _isSaving
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Text('SAVE CONDUIT', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
          const SizedBox(height: InfernalSpacing.sm),
          SizedBox(
            width: double.infinity,
            child: TextButton(
              onPressed: () => setState(() => _showSmtpForm = false),
              child: const Text('CANCEL', style: TextStyle(color: InfernalColors.textMuted, fontSize: 11)),
            ),
          )
        ],
      ),
    );
  }
}

class _GoogleContactsPreviewDialog extends StatefulWidget {
  final IntegrationService service;
  final String contactGroupName;

  const _GoogleContactsPreviewDialog({
    required this.service,
    required this.contactGroupName,
  });

  @override
  State<_GoogleContactsPreviewDialog> createState() =>
      _GoogleContactsPreviewDialogState();
}

class _GoogleContactsPreviewDialogState
    extends State<_GoogleContactsPreviewDialog> {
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
      final results = await widget.service.getGoogleContacts(
        shopGroupOnly: _shopGroupOnly,
      );
      if (!mounted) return;
      setState(() {
        _contacts = results;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = IntegrationService.formatFunctionError(e);
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final labelName = widget.contactGroupName.isNotEmpty
        ? widget.contactGroupName
        : 'Shop Label';

    return AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: const Text(
        'GOOGLE CONTACTS',
        style: TextStyle(
          color: InfernalColors.gold,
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
                style: const TextStyle(color: InfernalColors.textMuted, fontSize: 11),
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
