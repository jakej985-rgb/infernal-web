import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/domain/role_permissions.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../domain/private_document_models.dart';
import 'private_documents_api.dart';

final privateDocumentsApiProvider = Provider<PrivateDocumentsApi>(
  (ref) => const SupabasePrivateDocumentsApi(),
);

final privateDocumentsServiceProvider = Provider<PrivateDocumentsService>(
  (ref) => PrivateDocumentsService(api: ref.watch(privateDocumentsApiProvider)),
);

/// Auto-disposed, account-scoped list of private documents.
/// Fails closed (returns empty list) unless the signed-in user is shop `admin`.
final privateDocumentsListProvider = FutureProvider.autoDispose
    .family<List<PrivateDocumentMetadata>, String?>((ref, clientId) async {
      final auth = ref.watch(authServiceProvider).value;
      final user = auth?.maybeMap(
        authenticated: (s) => s.user,
        orElse: () => null,
      );
      if (!RolePermissions.canAccessPrivateDocuments(user)) {
        return const [];
      }
      return ref
          .watch(privateDocumentsServiceProvider)
          .listDocuments(clientId: clientId);
    });
