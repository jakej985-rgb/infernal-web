import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router.dart';
import '../../../app/theme/tokens.dart';
import '../../../shared/core/storage/redacted_storage_errors.dart';
import '../../../shared/data/infernal_labels_provider.dart';
import '../../../shared/data/org_labels_provider.dart';
import '../../../shared/domain/role_permissions.dart';
import '../../../shared/util/byte_size_format.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../../private_documents/data/private_documents_providers.dart';
import '../../private_documents/domain/private_document_models.dart';
import '../../private_documents/presentation/private_document_viewer_dialog.dart';

/// Admin-only Private Documents hub backed exclusively by the
/// `private-documents` Edge Function (replaces legacy public `DocumentService`).
/// Government ID scans are intentionally excluded from this list and live in
/// the restricted ID-scan section on Client Details.
class DocumentsListPage extends ConsumerStatefulWidget {
  const DocumentsListPage({super.key});

  @override
  ConsumerState<DocumentsListPage> createState() => _DocumentsListPageState();
}

class _DocumentsListPageState extends ConsumerState<DocumentsListPage> {
  String _query = '';
  PrivateDocumentType? _typeFilter;

  @override
  Widget build(BuildContext context) {
    final authUser = ref.watch(authServiceProvider).value?.maybeWhen(
          authenticated: (u) => u,
          orElse: () => null,
        );
    if (!RolePermissions.canAccessPrivateDocuments(authUser)) {
      return const Scaffold(
        backgroundColor: InfernalColors.background,
        body: Center(
          child: Text(
            'Private documents are restricted to shop admins.',
            style: TextStyle(color: InfernalColors.textMuted),
          ),
        ),
      );
    }

    final docsAsync = ref.watch(privateDocumentsListProvider(null));
    final useInfernal = ref.watch(labelModeProvider);
    final customLabels = ref.watch(orgLabelsProvider).value;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(
          UiLabels.get('documents_title', useInfernal, customLabels),
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            color: InfernalColors.textPrimary,
            letterSpacing: 3,
          ),
        ),
        centerTitle: false,
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
        elevation: 0,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: InfernalColors.border),
        ),
        leading: MediaQuery.sizeOf(context).width < 800
            ? IconButton(
                icon: const Icon(Icons.menu),
                onPressed: () => Scaffold.of(context).openDrawer(),
              )
            : null,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(privateDocumentsListProvider(null)),
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            children: [
          Padding(
            padding: const EdgeInsets.all(InfernalSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  style: const TextStyle(color: InfernalColors.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'Filter by title or document type',
                    hintStyle: const TextStyle(color: InfernalColors.textMuted),
                    prefixIcon: const Icon(
                      Icons.search,
                      color: InfernalColors.textMuted,
                    ),
                    filled: true,
                    fillColor: InfernalColors.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(InfernalRadius.md),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (val) =>
                      setState(() => _query = val.trim().toLowerCase()),
                ),
                const SizedBox(height: InfernalSpacing.sm),
                SizedBox(
                  height: 36,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: const Text('All'),
                          selected: _typeFilter == null,
                          onSelected: (_) =>
                              setState(() => _typeFilter = null),
                        ),
                      ),
                      for (final type in PrivateDocumentType.values)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(type.label),
                            selected: _typeFilter == type,
                            onSelected: (_) =>
                                setState(() => _typeFilter = type),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () => context.go(AppRoutes.clients),
                  icon: const Icon(Icons.people_outline, size: 16),
                  label: const Text(
                    'Upload documents or ID scans from a client profile',
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: docsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(InfernalSpacing.md),
                  child: Text(
                    redactSensitiveUrls(e.toString()),
                    style: const TextStyle(color: InfernalColors.error),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
              data: (docs) {
                final filtered = docs.where((doc) {
                  if (_typeFilter != null && doc.documentType != _typeFilter) {
                    return false;
                  }
                  if (_query.isEmpty) return true;
                  return doc.title.toLowerCase().contains(_query) ||
                      doc.documentType.label.toLowerCase().contains(_query);
                }).toList();

                if (filtered.isEmpty) {
                  return const Center(
                    child: Text(
                      'No private documents found.',
                      style: TextStyle(color: InfernalColors.textMuted),
                    ),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.symmetric(
                    horizontal: InfernalSpacing.md,
                    vertical: InfernalSpacing.sm,
                  ),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: InfernalSpacing.sm),
                  itemBuilder: (ctx, idx) {
                    final doc = filtered[idx];
                    return Card(
                      color: InfernalColors.surface,
                      margin: EdgeInsets.zero,
                      child: ListTile(
                        leading: const Icon(
                          Icons.lock_outline,
                          color: InfernalColors.arcane,
                        ),
                        title: Text(
                          doc.title,
                          style: const TextStyle(
                            color: InfernalColors.textPrimary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        subtitle: Text(
                          '${doc.documentType.label} • ${formatByteSize(doc.fileSizeBytes)}',
                          style: const TextStyle(
                            color: InfernalColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                        trailing: const Icon(
                          Icons.visibility_outlined,
                          color: InfernalColors.textMuted,
                        ),
                        onTap: () => showDialog<void>(
                          context: context,
                          builder: (_) =>
                              PrivateDocumentViewerDialog(document: doc),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
          ),
        ),
      ),
    );
  }
}
