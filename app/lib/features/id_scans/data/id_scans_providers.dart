import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/domain/role_permissions.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../domain/id_scan_models.dart';
import 'id_scans_api.dart';

final idScansApiProvider = Provider<IdScansApi>(
  (ref) => const SupabaseIdScansApi(),
);

final idScansServiceProvider = Provider<IdScansService>(
  (ref) => IdScansService(api: ref.watch(idScansApiProvider)),
);

/// Auto-disposed, strictly admin-only ID scan metadata list.
/// Returns empty list immediately for artists, platform `su`, or signed-out callers.
final idScansListProvider = FutureProvider.autoDispose
    .family<List<IdScanMetadata>, String?>((ref, clientId) async {
      final auth = ref.watch(authServiceProvider).value;
      final user = auth?.maybeMap(
        authenticated: (s) => s.user,
        orElse: () => null,
      );
      if (!RolePermissions.canAccessIdScans(user)) {
        return const [];
      }
      return ref.watch(idScansServiceProvider).listIdScans(clientId: clientId);
    });
