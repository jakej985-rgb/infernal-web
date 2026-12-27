import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/theme/tokens.dart';
import '../../../shared/data/org_provider.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/url_launcher_helper.dart';
import '../../media/data/portfolio_storage_service.dart';
import '../../media/domain/portfolio_models.dart';

/// Settings panel for connecting external-only portfolio storage
/// (BYO S3-compatible / R2, Google Drive, or Microsoft OneDrive).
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
          );
      _secretKeyCtrl.clear();
      _accessKeyCtrl.clear();
      ref.invalidate(portfolioStatusProvider);
      if (mounted) setState(() => _showS3Form = false);
      _snack('External S3 / R2 portfolio storage connected.');
    } catch (e) {
      _snack('Could not connect S3 / R2: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _testExisting() async {
    setState(() => _busy = true);
    try {
      final label = await ref
          .read(portfolioStorageServiceProvider)
          .testConnection();
      _snack('Connection verified: $label');
    } catch (e) {
      _snack('Connection test failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'DISCONNECT PORTFOLIO STORAGE?',
          style: TextStyle(
            color: InfernalColors.error,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.5,
          ),
        ),
        content: const Text(
          'Stored credentials will be removed from this shop. Files remain untouched inside your external provider.',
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
    if (confirm != true) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(portfolioStorageServiceProvider).disconnect();
      ref.invalidate(portfolioStatusProvider);
      _snack('External portfolio storage disconnected.');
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
    final statusAsync = ref.watch(portfolioStatusProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: InfernalSpacing.xl),
        const Text(
          'PORTFOLIO STORAGE',
          style: TextStyle(
            color: InfernalColors.blood,
            fontWeight: FontWeight.bold,
            fontSize: 13,
            letterSpacing: 2.5,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Portfolio images are stored only in your shop\'s own storage provider — never on platform R2.',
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
          data: (status) => _buildCard(status),
        ),
      ],
    );
  }

  Widget _buildCard(PortfolioStatus status) {
    return NeonPlate(
      color: status.connected ? InfernalColors.success : InfernalColors.arcane,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                status.connected
                    ? Icons.cloud_done_outlined
                    : Icons.cloud_upload_outlined,
                color: status.connected
                    ? InfernalColors.success
                    : InfernalColors.arcane,
                size: 28,
              ),
              const SizedBox(width: InfernalSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      status.connected
                          ? (status.providerType?.label.toUpperCase() ??
                                'CONNECTED')
                          : 'EXTERNAL PROVIDER',
                      style: const TextStyle(
                        color: InfernalColors.textPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        letterSpacing: 1.8,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      status.connected
                          ? (status.accountLabel ?? 'Connected')
                          : 'BYO S3 / R2, Google Drive, or Microsoft OneDrive',
                      style: const TextStyle(
                        color: InfernalColors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: InfernalSpacing.md),
          if (status.connected) ...[
            if (status.folderId != null && status.folderId!.isNotEmpty) ...[
              Text(
                'Folder / Prefix: ${status.folderId}',
                style: const TextStyle(
                  color: InfernalColors.textSecondary,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: InfernalSpacing.sm),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('portfolio-test-connection'),
                    onPressed: _busy ? null : _testExisting,
                    icon: const Icon(Icons.check_circle_outline, size: 16),
                    label: const Text('TEST CONNECTION'),
                  ),
                ),
                const SizedBox(width: InfernalSpacing.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('portfolio-disconnect-button'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: InfernalColors.error,
                      side: const BorderSide(color: InfernalColors.error),
                    ),
                    onPressed: _busy ? null : _disconnect,
                    icon: const Icon(Icons.link_off, size: 16),
                    label: const Text('DISCONNECT'),
                  ),
                ),
              ],
            ),
          ] else if (_showS3Form) ...[
            _buildS3Form(),
          ] else ...[
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                key: const ValueKey('portfolio-configure-s3'),
                onPressed: _busy ? null : () => setState(() => _showS3Form = true),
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
