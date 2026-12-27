import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/core/storage/redacted_storage_errors.dart';
import '../../../shared/core/storage/sensitive_image_sanitizer.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../data/private_documents_providers.dart';
import '../domain/private_document_models.dart';

/// Ephemeral in-memory viewer for private documents.
///
/// * Zero disk / SharedPreferences / IndexedDB / MediaCache persistence.
/// * Evicts decoded `MemoryImage` and zeroes raw byte buffers on close,
///   expiry, or app backgrounding (`WidgetsBindingObserver`).
/// * Never logs, displays, or copies signed URLs.
class PrivateDocumentViewerDialog extends ConsumerStatefulWidget {
  const PrivateDocumentViewerDialog({super.key, required this.document});

  final PrivateDocumentMetadata document;

  @override
  ConsumerState<PrivateDocumentViewerDialog> createState() =>
      _PrivateDocumentViewerDialogState();
}

class _PrivateDocumentViewerDialogState
    extends ConsumerState<PrivateDocumentViewerDialog>
    with WidgetsBindingObserver {
  Uint8List? _bytes;
  MemoryImage? _memoryImage;
  String? _contentType;
  String? _error;
  bool _loading = true;
  bool _clearedForBackground = false;
  Timer? _expiryTimer;
  int _loadGeneration = 0;
  int? _initialUserId;
  String? _initialOrgId;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final authValue = ref.read(authServiceProvider);
    final user = authValue.maybeWhen(
      data: (auth) => auth.maybeWhen(
        authenticated: (u) => u,
        orElse: () => null,
      ),
      orElse: () => null,
    );
    if (user == null) {
      _clearedForBackground = true;
      _loading = false;
      _closeSafely();
      return;
    }
    _initialUserId = user.id;
    _initialOrgId = user.orgId;
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _loadGeneration++;
    _expiryTimer?.cancel();
    _expiryTimer = null;
    _wipeMemory();
    super.dispose();
  }

  void _closeSafely() {
    if (_closing) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null && route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    });
  }

  void _cancelAndWipe({bool hide = false, bool closeDialog = false, String? error}) {
    _loadGeneration++;
    _expiryTimer?.cancel();
    _expiryTimer = null;
    _wipeMemory();
    if (mounted && (hide || error != null)) {
      setState(() {
        if (hide) _clearedForBackground = true;
        _loading = false;
        if (error != null) _error = error;
      });
    }
    if (closeDialog) {
      _closeSafely();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _cancelAndWipe(hide: true);
    }
  }

  void _wipeMemory() {
    _memoryImage?.evict();
    _memoryImage = null;
    SensitiveImageSanitizer.zeroBuffer(_bytes);
    _bytes = null;
    _contentType = null;
  }

  Future<void> _load() async {
    if (_closing) return;
    final gen = ++_loadGeneration;
    _expiryTimer?.cancel();
    _expiryTimer = null;
    _wipeMemory();
    setState(() {
      _loading = true;
      _error = null;
      _clearedForBackground = false;
    });
    try {
      final result = await ref
          .read(privateDocumentsServiceProvider)
          .fetchDocumentBytes(widget.document.id);
      if (!mounted || _closing || gen != _loadGeneration) {
        SensitiveImageSanitizer.zeroBuffer(result.bytes);
        return;
      }
      final expiresAt = result.grant.expiresAt;
      final remaining = expiresAt != null
          ? expiresAt.difference(DateTime.now())
          : const Duration(seconds: 120);
      if (remaining <= Duration.zero) {
        SensitiveImageSanitizer.zeroBuffer(result.bytes);
        setState(() {
          _error = 'View link expired. Reload to request a new audited link.';
          _loading = false;
        });
        return;
      }
      final ttl = remaining > const Duration(seconds: 120)
          ? const Duration(seconds: 120)
          : remaining;
      _expiryTimer = Timer(ttl, () {
        if (!mounted || _closing || gen != _loadGeneration) return;
        _wipeMemory();
        setState(() {
          _error = 'View link expired. Reload to request a new audited link.';
        });
      });

      setState(() {
        _bytes = result.bytes;
        _contentType = result.grant.contentType;
        if (result.grant.contentType.startsWith('image/')) {
          _memoryImage = MemoryImage(result.bytes);
        }
        _loading = false;
      });
    } on PrivateStorageException catch (e) {
      if (!mounted || _closing || gen != _loadGeneration) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || _closing || gen != _loadGeneration) return;
      setState(() {
        _error = 'Could not open this private document.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // A-01: Mirror IdScanViewerDialog lifecycle — wipe buffers, cancel timers,
    // invalidate in-flight loads, and remove only this dialog route on logout,
    // token expiry, user change, or organization change.
    ref.listen<AsyncValue<AuthState>>(authServiceProvider, (_, next) {
      final mustClose = next.when(
        data: (auth) => auth.maybeWhen(
          authenticated: (user) =>
              user.id != _initialUserId || user.orgId != _initialOrgId,
          orElse: () => true,
        ),
        loading: () => true,
        error: (_, _) => true,
      );
      if (mustClose) {
        _cancelAndWipe(hide: true, closeDialog: true);
      }
    });

    if (_closing) {
      return const SizedBox.shrink();
    }

    return Dialog(
      backgroundColor: InfernalColors.surface,
      insetPadding: const EdgeInsets.all(InfernalSpacing.md),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 680),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: InfernalSpacing.md,
                vertical: InfernalSpacing.sm,
              ),
              child: Row(
                children: [
                  const Icon(Icons.lock_outline, color: InfernalColors.arcane),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.document.title,
                      style: const TextStyle(
                        color: InfernalColors.textPrimary,
                        fontWeight: FontWeight.bold,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close, color: InfernalColors.textMuted),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(color: InfernalColors.divider, height: 1),
            Expanded(
              child: Center(
                child: _buildBody(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const CircularProgressIndicator(color: InfernalColors.arcane);
    }
    if (_clearedForBackground) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.visibility_off, size: 48, color: InfernalColors.textMuted),
          const SizedBox(height: 12),
          const Text(
            'Cleared while app was inactive.',
            style: TextStyle(color: InfernalColors.textSecondary),
          ),
          const SizedBox(height: 12),
          ElevatedButton(onPressed: _load, child: const Text('RELOAD')),
        ],
      );
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(InfernalSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _error!,
              style: const TextStyle(color: InfernalColors.error),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _load, child: const Text('RETRY')),
          ],
        ),
      );
    }
    if (_memoryImage != null) {
      return InteractiveViewer(
        child: Image(image: _memoryImage!, fit: BoxFit.contain),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(InfernalSpacing.lg),
      child: Text(
        'Loaded ${_bytes?.length ?? 0} bytes (${_contentType ?? "unknown"}).\n'
        'In-app preview is only enabled for raster images.',
        style: const TextStyle(color: InfernalColors.textSecondary),
        textAlign: TextAlign.center,
      ),
    );
  }
}
