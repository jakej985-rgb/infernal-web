import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/enums.dart';
import '../../../shared/presentation/widgets/neon_divider.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../data/platform_admin_providers.dart';

/// Platform admin email sender settings (role su). Platform admins can connect
/// an SMTP server for platform email such as shop invitations. With no SMTP
/// or Google connection, emails open in the system email app. Google is shown
/// as coming soon and is not set up yet.
class PlatformEmailPage extends ConsumerStatefulWidget {
  const PlatformEmailPage({super.key});

  @override
  ConsumerState<PlatformEmailPage> createState() => _PlatformEmailPageState();
}

class _PlatformEmailPageState extends ConsumerState<PlatformEmailPage> {
  final _formKey = GlobalKey<FormState>();
  final _hostController = TextEditingController();
  final _portController = TextEditingController(text: '587');
  final _userController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _showSmtpForm = false;
  bool _isTesting = false;
  bool _isSaving = false;
  bool _isDisconnecting = false;

  @override
  void dispose() {
    _hostController.dispose();
    _portController.dispose();
    _userController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    ref.invalidate(platformEmailConfigProvider);
    try {
      await ref.read(platformEmailConfigProvider.future);
    } catch (_) {
      // The provider keeps its error state and the page shows it.
    }
  }

  String _errorText(Object error) =>
      error.toString().replaceFirst('Exception: ', '');

  Future<void> _testSmtpConnection() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isTesting = true);
    try {
      await ref.read(platformEmailActionsProvider).testSmtpConnection(
            host: _hostController.text.trim(),
            port: int.parse(_portController.text.trim()),
            user: _userController.text.trim(),
            password: _passwordController.text,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text('SMTP connection verified. Test email sent.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text('SMTP test failed: ${_errorText(e)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _isTesting = false);
    }
  }

  Future<void> _saveSmtpConfig() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);
    try {
      await ref.read(platformEmailActionsProvider).saveSmtpConfig(
            host: _hostController.text.trim(),
            port: int.parse(_portController.text.trim()),
            user: _userController.text.trim(),
            password: _passwordController.text,
          );
      ref.invalidate(platformEmailConfigProvider);
      if (!mounted) return;
      setState(() {
        _showSmtpForm = false;
        _passwordController.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text('SMTP server saved.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text('Failed to save SMTP settings: ${_errorText(e)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _disconnect() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'DISCONNECT SMTP?',
          style: TextStyle(
            color: InfernalColors.error,
            fontWeight: FontWeight.bold,
            letterSpacing: 2,
          ),
        ),
        content: const Text(
          'Platform admin emails will open in the system email app again.',
          style: TextStyle(color: InfernalColors.textPrimary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: InfernalColors.blood,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('DISCONNECT'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isDisconnecting = true);
    try {
      await ref.read(platformEmailActionsProvider).disconnect();
      ref.invalidate(platformEmailConfigProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: InfernalColors.success,
          content: Text('SMTP server disconnected. System email is the default.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: InfernalColors.error,
          content: Text('Failed to disconnect SMTP: ${_errorText(e)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _isDisconnecting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authServiceProvider).value;
    final isPlatformAdmin = authState?.maybeWhen(
          authenticated: (user) => user.role == UserRole.su,
          orElse: () => false,
        ) ??
        false;

    if (!isPlatformAdmin) {
      return const Scaffold(
        backgroundColor: InfernalColors.background,
        body: Center(
          child: Text(
            'ACCESS DENIED: PLATFORM ADMIN ONLY',
            style: TextStyle(color: InfernalColors.error, letterSpacing: 2),
          ),
        ),
      );
    }

    final configAsync = ref.watch(platformEmailConfigProvider);

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: const Text(
          'EMAIL SETTINGS',
          style: TextStyle(
            color: InfernalColors.blood,
            letterSpacing: 3,
            fontSize: 16,
          ),
        ),
        centerTitle: false,
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _refresh,
          ),
        ],
      ),
      body: RefreshIndicator(
        color: InfernalColors.blood,
        backgroundColor: InfernalColors.surface,
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(InfernalSpacing.lg),
          children: [
            const NeonDivider(blurRadius: 10, thickness: 0.5),
            const SizedBox(height: InfernalSpacing.md),
            const Text(
              'Set how platform admin emails are sent. With no SMTP or Google '
              'connection, emails open in the email app on your system.',
              style: TextStyle(
                color: InfernalColors.textSecondary,
                fontSize: 13,
                height: 1.4,
              ),
            ),
            const SizedBox(height: InfernalSpacing.lg),
            configAsync.when(
              data: _buildConfig,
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
                    'Could not load email settings: $err',
                    style: const TextStyle(color: InfernalColors.textPrimary),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConfig(PlatformEmailConfig config) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SenderStatusCard(config: config),
        const SizedBox(height: InfernalSpacing.lg),
        NeonPlate(
          color: config.smtpReady ? InfernalColors.success : InfernalColors.arcane,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.dns_outlined,
                    color: config.smtpReady
                        ? InfernalColors.success
                        : InfernalColors.arcane,
                    size: 32,
                  ),
                  const SizedBox(width: InfernalSpacing.md),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'SMTP SERVER',
                          style: TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            letterSpacing: 2,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Send platform email through your own SMTP server',
                          style: TextStyle(
                            color: InfernalColors.textMuted,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (config.smtpReady)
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
              if (config.smtpReady && _showSmtpForm) ...[
                const Text(
                  'Re-enter the SMTP password to test or update settings. '
                  'Stored passwords are never sent back to the browser.',
                  style: TextStyle(
                    color: InfernalColors.textMuted,
                    fontSize: 11,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: InfernalSpacing.sm),
                _buildSmtpForm(),
              ] else if (config.smtpReady) ...[
                _EmailInfoRow(label: 'Server host', value: config.smtpHost),
                _EmailInfoRow(label: 'Port', value: '${config.smtpPort}'),
                _EmailInfoRow(label: 'Authentication', value: config.smtpUser),
                const SizedBox(height: InfernalSpacing.md),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('platform-smtp-update-test-button'),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(
                        color: InfernalColors.arcane,
                        width: 0.5,
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 12),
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
                        letterSpacing: 1.5,
                      ),
                    ),
                    onPressed: () {
                      _hostController.text = config.smtpHost;
                      _portController.text = '${config.smtpPort}';
                      _userController.text = config.smtpUser;
                      _passwordController.clear();
                      setState(() => _showSmtpForm = true);
                    },
                  ),
                ),
                const SizedBox(height: InfernalSpacing.sm),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: InfernalColors.error.withValues(alpha: 0.1),
                      side: const BorderSide(
                        color: InfernalColors.error,
                        width: 0.5,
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
                      'DISCONNECT SMTP SERVER',
                      style: TextStyle(
                        color: InfernalColors.textPrimary,
                        fontSize: 11,
                        letterSpacing: 1.5,
                      ),
                    ),
                    onPressed: _isDisconnecting ? null : _disconnect,
                  ),
                ),
              ] else if (_showSmtpForm) ...[
                _buildSmtpForm(),
              ] else ...[
                const Text(
                  'Connect an SMTP server to send invite and platform admin email '
                  'directly from the app.',
                  style: TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: InfernalSpacing.md),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(
                        color: InfernalColors.arcane,
                        width: 0.5,
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    icon: const Icon(
                      Icons.settings_suggest,
                      color: InfernalColors.textPrimary,
                      size: 16,
                    ),
                    label: const Text(
                      'CONFIGURE SMTP SERVER',
                      style: TextStyle(
                        color: InfernalColors.textPrimary,
                        fontSize: 11,
                        letterSpacing: 1.5,
                      ),
                    ),
                    onPressed: () => setState(() => _showSmtpForm = true),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: InfernalSpacing.lg),
        NeonPlate(
          color: InfernalColors.gold,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.mail_outline,
                    color: InfernalColors.gold,
                    size: 32,
                  ),
                  const SizedBox(width: InfernalSpacing.md),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'GOOGLE',
                          style: TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            letterSpacing: 2,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Gmail sending and Google account connection',
                          style: TextStyle(
                            color: InfernalColors.textMuted,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const _EmailPill(
                    label: 'COMING SOON',
                    color: InfernalColors.gold,
                  ),
                ],
              ),
              const SizedBox(height: InfernalSpacing.md),
              const Divider(color: InfernalColors.border, height: 1),
              const SizedBox(height: InfernalSpacing.md),
              const Text(
                'Google connection is not set up yet. This option is coming soon.',
                style: TextStyle(
                  color: InfernalColors.textSecondary,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: InfernalSpacing.md),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(
                      color: InfernalColors.border,
                      width: 0.5,
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: const Icon(
                    Icons.hourglass_empty,
                    color: InfernalColors.textMuted,
                    size: 16,
                  ),
                  label: const Text(
                    'NOT SET UP YET',
                    style: TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 11,
                      letterSpacing: 1.5,
                    ),
                  ),
                  onPressed: null,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: InfernalSpacing.xl),
      ],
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
              labelText: 'Host Server (e.g. smtp.example.com)',
              labelStyle: TextStyle(fontSize: 12),
            ),
            validator: (val) =>
                val == null || val.trim().isEmpty ? 'Server host required' : null,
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
              final port = int.tryParse(val.trim());
              if (port == null || port < 1 || port > 65535) {
                return 'Invalid integer port';
              }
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
            validator: (val) => val == null || val.trim().isEmpty
                ? 'Authentication user required'
                : null,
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
            validator: (val) =>
                val == null || val.isEmpty ? 'Authentication password required' : null,
          ),
          const SizedBox(height: InfernalSpacing.lg),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(
                      color: InfernalColors.arcane,
                      width: 0.5,
                    ),
                  ),
                  onPressed: _isTesting || _isSaving
                      ? null
                      : _testSmtpConnection,
                  child: _isTesting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: InfernalColors.textPrimary,
                          ),
                        )
                      : const Text(
                          'TEST CONNECTION',
                          style: TextStyle(
                            color: InfernalColors.textPrimary,
                            fontSize: 11,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: InfernalSpacing.sm),
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: InfernalColors.arcane,
                  ),
                  onPressed: _isTesting || _isSaving ? null : _saveSmtpConfig,
                  child: _isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'SAVE SMTP',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                ),
              ),
            ],
          ),
          const SizedBox(height: InfernalSpacing.sm),
          SizedBox(
            width: double.infinity,
            child: TextButton(
              onPressed: _isTesting || _isSaving
                  ? null
                  : () => setState(() => _showSmtpForm = false),
              child: const Text(
                'CANCEL',
                style: TextStyle(color: InfernalColors.textMuted, fontSize: 11),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SenderStatusCard extends StatelessWidget {
  const _SenderStatusCard({required this.config});

  final PlatformEmailConfig config;

  @override
  Widget build(BuildContext context) {
    final color = config.smtpReady ? InfernalColors.success : InfernalColors.gold;
    return NeonPlate(
      color: color,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.send_outlined, color: color, size: 24),
              const SizedBox(width: InfernalSpacing.sm),
              const Expanded(
                child: Text(
                  'CURRENT SENDER',
                  style: TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    letterSpacing: 1.5,
                  ),
                ),
              ),
              _EmailPill(
                label: config.smtpReady ? 'SMTP CONNECTED' : 'SYSTEM DEFAULT',
                color: color,
              ),
            ],
          ),
          const SizedBox(height: InfernalSpacing.sm),
          Text(
            config.smtpReady ? 'SMTP server' : 'System email app',
            style: const TextStyle(
              color: InfernalColors.textPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            config.smtpReady
                ? 'Platform admin emails are sent from ${config.smtpUser} '
                    'through ${config.smtpHost}:${config.smtpPort}.'
                : 'No SMTP or Google connection is set up. Emails open in the '
                    'system email app on your device.',
            style: const TextStyle(
              color: InfernalColors.textSecondary,
              fontSize: 12,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmailInfoRow extends StatelessWidget {
  const _EmailInfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: InfernalSpacing.sm),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: InfernalColors.textMuted,
              fontSize: 12,
            ),
          ),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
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
}

class _EmailPill extends StatelessWidget {
  const _EmailPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(InfernalRadius.pill),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.bold,
          letterSpacing: 1,
        ),
      ),
    );
  }
}
