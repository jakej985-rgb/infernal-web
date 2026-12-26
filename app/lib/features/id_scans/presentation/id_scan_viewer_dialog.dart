import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/core/storage/redacted_storage_errors.dart';
import '../../../shared/core/storage/sensitive_image_sanitizer.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../data/id_scans_providers.dart';
import '../domain/id_scan_models.dart';

/// Secure ephemeral modal viewer for government ID scans.
///
/// Security invariants:
///   * Fetches directly into memory from a 60s audited signed GET URL.
///   * Zero SharedPreferences, IndexedDB, MediaCache, or disk persistence.
///   * Zero copy/share/save buttons and zero URL display or logging.
///   * Auto-clears on timer expiry (60s), dialog close, dispose, or when the
///     app transitions away from resumed (`WidgetsBindingObserver`).
///   * Evicts decoded `MemoryImage` and zeroes raw bytes on wipe.
class IdScanViewerDialog extends ConsumerStatefulWidget {
  const IdScanViewerDialog({super.key, required this.scan});

  final IdScanMetadata scan;

  @override
  ConsumerState<IdScanViewerDialog> createState() => _IdScanViewerDialogState();
}

class _IdScanViewerDialogState extends ConsumerState<IdScanViewerDialog>
    with WidgetsBindingObserver {
  Uint8List? _bytes;
  MemoryImage? _memoryImage;
  String? _error;
  bool _loading = true;
  bool _expiredOrHidden = false;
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
      _expiredOrHidden = true;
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
        if (hide) _expiredOrHidden = true;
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
      _expiredOrHidden = false;
    });
    try {
      final result = await ref
          .read(idScansServiceProvider)
          .fetchIdScanBytes(widget.scan.id);
      if (!mounted || _closing || gen != _loadGeneration) {
        SensitiveImageSanitizer.zeroBuffer(result.bytes);
        return;
      }

      // Enforce client-side 60s hard ceiling even if server clock drifts.
      final expiresAt = result.grant.expiresAt;
      var ttl = expiresAt != null
          ? expiresAt.difference(DateTime.now())
          : const Duration(seconds: 60);
      if (ttl > const Duration(seconds: 60)) {
        ttl = const Duration(seconds: 60);
      }
      if (ttl <= Duration.zero) {
        SensitiveImageSanitizer.zeroBuffer(result.bytes);
        setState(() {
          _expiredOrHidden = true;
          _loading = false;
        });
        return;
      }

      _expiryTimer = Timer(ttl, () {
        if (!mounted || _closing || gen != _loadGeneration) return;
        _wipeMemory();
        setState(() {
          _expiredOrHidden = true;
          _error = 'Secure view expired after 60 seconds.';
        });
      });

      setState(() {
        _bytes = result.bytes;
        _memoryImage = MemoryImage(result.bytes);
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
        _error = 'Could not load this ID scan.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // M3: Immediately wipe bytes, cancel timers, and close on logout, token
    // expiry, user switch, or organization switch.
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
                  const Icon(Icons.badge_outlined, color: InfernalColors.blood),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${widget.scan.idDocumentType.label} (${widget.scan.scanSide.label}) — RESTRICTED',
                      style: const TextStyle(
                        color: InfernalColors.textPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close & clear',
                    icon: const Icon(Icons.close, color: InfernalColors.textMuted),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(color: InfernalColors.divider, height: 1),
            Expanded(child: Center(child: _buildBody())),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const CircularProgressIndicator(color: InfernalColors.blood);
    }
    if (_expiredOrHidden) {
      return Padding(
        padding: const EdgeInsets.all(InfernalSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.shield_outlined,
              size: 48,
              color: InfernalColors.textMuted,
            ),
            const SizedBox(height: 12),
            Text(
              _error ?? 'ID scan cleared from memory for security.',
              style: const TextStyle(color: InfernalColors.textSecondary),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _load,
              child: const Text('RE-AUTHENTICATE VIEW'),
            ),
          ],
        ),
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
    return const SizedBox.shrink();
  }
}
