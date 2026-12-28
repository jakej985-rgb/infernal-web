import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/data/org_provider.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/byte_size_format.dart';
import '../../../shared/util/url_launcher_helper.dart';
import '../../media/data/portfolio_storage_service.dart';
import '../../media/domain/portfolio_models.dart';

/// Settings panel for connecting multiple external-only portfolio providers
/// simultaneously (BYO S3/R2, Google Drive, Microsoft OneDrive) and viewing
/// per-provider & total external storage usage.
class PortfolioStorageSection extends ConsumerStatefulWidget {
  const PortfolioStorageSection({super.key});

  @override
  ConsumerState<PortfolioStorageSection> createState() =>
      _PortfolioStorageSectionState();
}

class _PortfolioStorageSectionState
    extends ConsumerState<PortfolioStorageSection> {
  final _formKey = GlobalKey<FormState>();
  final _endpointCtrl = TextEditingController();
  final _regionCtrl = TextEditingController(text: 'auto');
  final _bucketCtrl = TextEditingController();
  final _prefixCtrl = TextEditingController();
  final _accessKeyCtrl = TextEditingController();
  final _secretKeyCtrl = TextEditingController();

  bool _showS3Form = false;
  bool _s3MakeDefault = false;
  bool _busy = false;

  @override
  void dispose() {
    _endpointCtrl.dispose();
    _regionCtrl.dispose();
    _bucketCtrl.dispose();
    _prefixCtrl.dispose();
    _accessKeyCtrl.dispose();
    _secretKeyCtrl.dispose();
    super.dispose();
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: error ? InfernalColors.error : InfernalColors.success,
        content: Text(msg),
      ),
    );
  }

  Future<void> _testS3() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final label = await ref
          .read(portfolioStorageServiceProvider)
          .testS3(
            endpoint: _endpointCtrl.text,
            region: _regionCtrl.text,
            bucket: _bucketCtrl.text,
            prefix: _prefixCtrl.text,
            accessKeyId: _accessKeyCtrl.text,
            secretAccessKey: _secretKeyCtrl.text,
          );
      _snack('S3 connection verified: $label');
    } catch (e) {
      _snack('S3 check failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectS3() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(portfolioStorageServiceProvider)
          .connectS3(
            endpoint: _endpointCtrl.text,
            region: _regionCtrl.text,
            bucket: _bucketCtrl.text,
            prefix: _prefixCtrl.text,
            accessKeyId: _accessKeyCtrl.text,
            secretAccessKey: _secretKeyCtrl.text,
            setDefault: _s3MakeDefault,
          );
      _secretKeyCtrl.clear();
      _accessKeyCtrl.clear();
      if (!mounted) return;
      ref.invalidate(portfolioStatusProvider);
      setState(() => _showS3Form = false);
      _snack('External S3 / R2 portfolio storage connected.');
    } catch (e) {
      _snack('Could not connect S3 / R2: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshQuota({String? connectionId}) async {
    setState(() => _busy = true);
    try {
      await ref
          .read(portfolioStorageServiceProvider)
          .refreshQuota(connectionId: connectionId);
      if (!mounted) return;
      ref.invalidate(portfolioStatusProvider);
      _snack('External storage usage refreshed.');
    } catch (e) {
      _snack('Storage refresh failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setDefault(PortfolioProviderConnection conn) async {
    setState(() => _busy = true);
    try {
      await ref.read(portfolioStorageServiceProvider).setDefault(conn.id);
      if (!mounted) return;
      ref.invalidate(portfolioStatusProvider);
      _snack('${conn.displayLabel} is now the default upload target.');
    } catch (e) {
      _snack('Could not set default provider: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _testExisting(PortfolioProviderConnection conn) async {
    setState(() => _busy = true);
    try {
      final label = await ref
          .read(portfolioStorageServiceProvider)
          .testConnection(connectionId: conn.id);
      if (!mounted) return;
      ref.invalidate(portfolioStatusProvider);
      _snack('Connection verified: $label');
    } catch (e) {
      _snack('Connection test failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect(PortfolioProviderConnection conn) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'DISCONNECT PROVIDER?',
          style: TextStyle(
            color: InfernalColors.error,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.5,
          ),
        ),
        content: Text(
          'Removes ${conn.displayLabel} credentials from this shop. '
          'Other connected providers stay active, and files remain untouched.',
          style: const TextStyle(color: InfernalColors.textPrimary),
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
    if (confirm != true) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(portfolioStorageServiceProvider)
          .disconnect(connectionId: conn.id);
      if (!mounted) return;
      ref.invalidate(portfolioStatusProvider);
      _snack('Disconnected ${conn.displayLabel}.');
    } catch (e) {
      _snack('Disconnect failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startOAuth(String provider) async {
    final orgId = ref.read(orgIdProvider);
    if (isUnresolvedOrgId(orgId)) return;
    setState(() => _busy = true);
    try {
      final authUrl = await ref
          .read(portfolioStorageServiceProvider)
          .startOAuth(
            provider: provider,
            orgId: orgId,
            redirectUrl: getCurrentUrl(),
          );
      openUrl(authUrl);
    } catch (e) {
      _snack('Could not launch OAuth: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(portfolioIsSuperAdminProvider)) {
      return const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: InfernalSpacing.xl),
          Text(
            'PORTFOLIO STORAGE',
            style: TextStyle(
              color: InfernalColors.blood,
              fontWeight: FontWeight.bold,
              fontSize: 13,
              letterSpacing: 2.5,
            ),
          ),
          SizedBox(height: 6),
          Text(
            'External portfolio storage is managed inside individual shop admin accounts.',
            style: TextStyle(color: InfernalColors.textMuted, fontSize: 12),
          ),
        ],
      );
    }

    final statusAsync = ref.watch(portfolioStatusProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: InfernalSpacing.xl),
        Row(
          children: [
            const Expanded(
              child: Text(
                'PORTFOLIO STORAGE',
                style: TextStyle(
                  color: InfernalColors.blood,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  letterSpacing: 2.5,
                ),
              ),
            ),
            if (statusAsync.value?.connected == true)
              TextButton.icon(
                key: const ValueKey('portfolio-refresh-all-quota'),
                onPressed: _busy ? null : () => _refreshQuota(),
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('REFRESH STORAGE'),
              ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Connect one or more external providers (Google Drive, OneDrive, or BYO S3/R2). '
          'Portfolio images never use platform R2 storage.',
          style: TextStyle(
            color: InfernalColors.textSecondary,
            fontSize: 12,
            height: 1.4,
          ),
        ),
        const SizedBox(height: InfernalSpacing.md),
        statusAsync.when(
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: CircularProgressIndicator(color: InfernalColors.blood),
            ),
          ),
          error: (e, _) => NeonPlate(
            color: InfernalColors.error,
            child: Text(
              'Could not load portfolio storage status: $e',
              style: const TextStyle(
                color: InfernalColors.textPrimary,
                fontSize: 12,
              ),
            ),
          ),
          data: (status) => _buildContent(status),
        ),
      ],
    );
  }

  Widget _buildContent(PortfolioStatus status) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (status.providers.isNotEmpty) ...[
          for (final conn in status.providers) ...[
            _buildConnectedCard(conn, showMakeDefault: !conn.isDefault),
            const SizedBox(height: InfernalSpacing.md),
          ],
        ],
        NeonPlate(
          color: InfernalColors.arcane,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                status.providers.isEmpty
                    ? 'CONNECT EXTERNAL PROVIDER'
                    : 'ADD ANOTHER PROVIDER',
                style: const TextStyle(
                  color: InfernalColors.textPrimary,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  letterSpacing: 1.8,
                ),
              ),
              const SizedBox(height: 2),
              const Text(
                'BYO S3 / R2, Google Drive, or Microsoft OneDrive',
                style: TextStyle(color: InfernalColors.textMuted, fontSize: 11),
              ),
              const SizedBox(height: InfernalSpacing.md),
              if (_showS3Form)
                _buildS3Form()
              else ...[
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    key: const ValueKey('portfolio-configure-s3'),
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _s3MakeDefault = status.providers.isEmpty;
                            _showS3Form = true;
                          }),
                    icon: const Icon(Icons.storage_outlined, size: 16),
                    label: const Text('CONNECT BYO S3 / R2 BUCKET'),
                  ),
                ),
                const SizedBox(height: InfernalSpacing.sm),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('portfolio-connect-google-drive'),
                    onPressed: (_busy || !status.googleDriveOAuthAvailable)
                        ? null
                        : () => _startOAuth('google_drive'),
                    icon: const Icon(Icons.add_to_drive_outlined, size: 16),
                    label: Text(
                      status.googleDriveOAuthAvailable
                          ? 'CONNECT GOOGLE DRIVE'
                          : 'GOOGLE DRIVE (OAUTH PENDING)',
                    ),
                  ),
                ),
                const SizedBox(height: InfernalSpacing.sm),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('portfolio-connect-onedrive'),
                    onPressed: (_busy || !status.oneDriveOAuthAvailable)
                        ? null
                        : () => _startOAuth('onedrive'),
                    icon: const Icon(Icons.cloud_outlined, size: 16),
                    label: Text(
                      status.oneDriveOAuthAvailable
                          ? 'CONNECT MICROSOFT ONEDRIVE'
                          : 'MICROSOFT ONEDRIVE (OAUTH PENDING)',
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildConnectedCard(
    PortfolioProviderConnection conn, {
    required bool showMakeDefault,
  }) {
    final ratio = conn.quotaUsedRatio;
    return NeonPlate(
      key: ValueKey('portfolio-provider-card-${conn.id}'),
      color: InfernalColors.success,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.cloud_done_outlined,
                color: InfernalColors.success,
                size: 26,
              ),
              const SizedBox(width: InfernalSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      conn.providerType.label.toUpperCase(),
                      style: const TextStyle(
                        color: InfernalColors.textPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        letterSpacing: 1.6,
                      ),
                    ),
                    Text(
                      conn.accountLabel ?? 'Connected',
                      style: const TextStyle(
                        color: InfernalColors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              if (conn.isDefault)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: InfernalColors.success.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: InfernalColors.success),
                  ),
                  child: const Text(
                    'DEFAULT',
                    style: TextStyle(
                      color: InfernalColors.success,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: InfernalSpacing.sm),
          Text(
            'Portfolio usage: ${formatByteSize(conn.portfolioBytesUsed)} '
            '(${conn.portfolioItemCount} '
            '${conn.portfolioItemCount == 1 ? 'image' : 'images'})',
            style: const TextStyle(
              color: InfernalColors.textSecondary,
              fontSize: 12,
            ),
          ),
          if (conn.hasDriveQuota && ratio != null) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: ratio,
              backgroundColor: InfernalColors.surfaceElevated,
              valueColor: AlwaysStoppedAnimation<Color>(
                ratio >= 0.9
                    ? InfernalColors.error
                    : ratio >= 0.8
                    ? InfernalColors.warning
                    : InfernalColors.success,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Drive quota: ${formatByteSize(conn.quotaUsedBytes!)} of '
              '${formatByteSize(conn.quotaTotalBytes!)} used '
              '(${(ratio * 100).toStringAsFixed(0)}%)',
              style: const TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 11,
              ),
            ),
          ] else ...[
            const SizedBox(height: 4),
            Text(
              conn.providerType.wireValue == 's3_compatible'
                  ? 'Bucket quota API unavailable — tracking portfolio bytes uploaded.'
                  : 'Click Refresh Storage to fetch external drive quota.',
              style: const TextStyle(
                color: InfernalColors.textMuted,
                fontSize: 11,
              ),
            ),
          ],
          const SizedBox(height: InfernalSpacing.sm),
          Wrap(
            spacing: InfernalSpacing.sm,
            runSpacing: InfernalSpacing.xs,
            children: [
              if (showMakeDefault)
                OutlinedButton(
                  key: ValueKey('portfolio-make-default-${conn.id}'),
                  onPressed: _busy ? null : () => _setDefault(conn),
                  child: const Text('MAKE DEFAULT'),
                ),
              OutlinedButton.icon(
                key: ValueKey('portfolio-test-connection-${conn.id}'),
                onPressed: _busy ? null : () => _testExisting(conn),
                icon: const Icon(Icons.check_circle_outline, size: 16),
                label: const Text('TEST'),
              ),
              OutlinedButton.icon(
                key: ValueKey('portfolio-disconnect-button-${conn.id}'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: InfernalColors.error,
                  side: const BorderSide(color: InfernalColors.error),
                ),
                onPressed: _busy ? null : () => _disconnect(conn),
                icon: const Icon(Icons.link_off, size: 16),
                label: const Text('DISCONNECT'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildS3Form() {
    return Form(
      key: _formKey,
      child: Column(
        children: [
          TextFormField(
            key: const ValueKey('portfolio-s3-endpoint'),
            controller: _endpointCtrl,
            decoration: const InputDecoration(
              labelText: 'Endpoint URL (https://...)',
            ),
            validator: (v) {
              final s = v?.trim() ?? '';
              if (!s.startsWith('https://')) {
                return 'Must start with https://';
              }
              return null;
            },
          ),
          const SizedBox(height: InfernalSpacing.sm),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  key: const ValueKey('portfolio-s3-bucket'),
                  controller: _bucketCtrl,
                  decoration: const InputDecoration(labelText: 'Bucket Name'),
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? 'Required' : null,
                ),
              ),
              const SizedBox(width: InfernalSpacing.sm),
              Expanded(
                child: TextFormField(
                  key: const ValueKey('portfolio-s3-region'),
                  controller: _regionCtrl,
                  decoration: const InputDecoration(labelText: 'Region'),
                ),
              ),
            ],
          ),
          const SizedBox(height: InfernalSpacing.sm),
          TextFormField(
            key: const ValueKey('portfolio-s3-prefix'),
            controller: _prefixCtrl,
            decoration: const InputDecoration(
              labelText: 'Folder Prefix (optional)',
            ),
          ),
          const SizedBox(height: InfernalSpacing.sm),
          TextFormField(
            key: const ValueKey('portfolio-s3-access-key'),
            controller: _accessKeyCtrl,
            decoration: const InputDecoration(labelText: 'Access Key ID'),
            validator: (v) =>
                v == null || v.trim().isEmpty ? 'Required' : null,
          ),
          const SizedBox(height: InfernalSpacing.sm),
          TextFormField(
            key: const ValueKey('portfolio-s3-secret-key'),
            controller: _secretKeyCtrl,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Secret Access Key'),
            validator: (v) =>
                v == null || v.trim().isEmpty ? 'Required' : null,
          ),
          const SizedBox(height: InfernalSpacing.md),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('portfolio-s3-test'),
                  onPressed: _busy ? null : _testS3,
                  child: const Text('TEST'),
                ),
              ),
              const SizedBox(width: InfernalSpacing.sm),
              Expanded(
                child: ElevatedButton(
                  key: const ValueKey('portfolio-s3-connect'),
                  onPressed: _busy ? null : _connectS3,
                  child: const Text('CONNECT'),
                ),
              ),
            ],
          ),
          TextButton(
            onPressed: _busy ? null : () => setState(() => _showS3Form = false),
            child: const Text('CANCEL'),
          ),
        ],
      ),
    );
  }
}
