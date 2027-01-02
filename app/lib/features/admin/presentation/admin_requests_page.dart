import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import 'package:uuid/uuid.dart';

import '../../../app/router.dart';
import '../../../app/theme/tokens.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../../../shared/domain/enums.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../../shared/util/url_helper.dart';
import '../data/platform_admin_providers.dart';
import '../domain/shop_invite.dart';
import '../../../shared/util/error_message_helper.dart';

/// Builds the direct claim URL. The app router serves this path after a
/// reload, while [handleHashRedirect] keeps legacy hash links working.
String buildClaimLink(Uri baseUri, String id, String token) {
  return '${baseUri.scheme}://${baseUri.authority}/register/claim?id=$id&token=$token';
}

class AdminRequestsPage extends ConsumerStatefulWidget {
  const AdminRequestsPage({super.key});

  @override
  ConsumerState<AdminRequestsPage> createState() => _AdminRequestsPageState();
}

class _AdminRequestsPageState extends ConsumerState<AdminRequestsPage> {
  final _uuid = const Uuid();

  Future<void> _sendInvite({
    required String email,
    required String shopName,
    required String shopId,
    required String displayName,
  }) async {
    try {
      final client = sb.Supabase.instance.client;
      final requestId = _uuid.v4();
      final inviteToken = _uuid.v4();

      String finalShopName = shopName.trim();
      String finalShopId = shopId.trim();
      String finalDisplayName = displayName.trim();

      final prefix = email.split('@').first;
      final cleanPrefix = prefix.toLowerCase().replaceAll(RegExp(r'[^a-z0-9-]'), '');

      if (finalShopId.isEmpty) {
        finalShopId = '$cleanPrefix-shop';
      }
      if (finalShopName.isEmpty) {
        finalShopName = '${prefix[0].toUpperCase()}${prefix.substring(1)} Shop';
      }
      if (finalDisplayName.isEmpty) {
        finalDisplayName = '${prefix[0].toUpperCase()}${prefix.substring(1)}';
      }

      await client.from('requests').insert({
        'id': requestId,
        'email': email,
        'shop_name': finalShopName,
        'shop_id': finalShopId,
        'display_name': finalDisplayName,
        'status': 'approved',
        'invite_token': inviteToken,
        'requested_at': DateTime.now().toUtc().toIso8601String(),
        'approved_at': DateTime.now().toUtc().toIso8601String(),
      });

      await _resendInviteEmail(
        email: email,
        shopName: finalShopName,
        id: requestId,
        token: inviteToken,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to send invite: $e'),
            backgroundColor: InfernalColors.error,
          ),
        );
      }
    }
  }

  void _showInviteDialog() {
    final formKey = GlobalKey<FormState>();
    final shopNameCtrl = TextEditingController();
    final shopIdCtrl = TextEditingController();
    final ownerNameCtrl = TextEditingController();
    final ownerEmailCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'SEND NEW INVITATION',
          style: TextStyle(letterSpacing: 2, fontWeight: FontWeight.bold),
        ),
        content: SingleChildScrollView(
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: shopNameCtrl,
                  style: const TextStyle(color: InfernalColors.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Shop Name (Optional)',
                    hintText: 'e.g., Valhalla Ink',
                  ),
                  onChanged: (value) {
                    final slug = value
                        .toLowerCase()
                        .replaceAll(RegExp(r'[^a-z0-9\s-]'), '')
                        .replaceAll(RegExp(r'\s+'), '-');
                    shopIdCtrl.text = slug;
                  },
                ),
                const SizedBox(height: InfernalSpacing.md),
                TextFormField(
                  controller: shopIdCtrl,
                  style: const TextStyle(color: InfernalColors.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Shop ID / Slug (Optional)',
                    hintText: 'e.g., valhalla-ink',
                  ),
                  validator: (value) {
                    if (value != null && value.trim().isNotEmpty) {
                      if (!RegExp(r'^[a-z0-9-]+$').hasMatch(value)) {
                        return 'Only lowercase letters, numbers, and dashes allowed';
                      }
                    }
                    return null;
                  },
                ),
                const SizedBox(height: InfernalSpacing.md),
                TextFormField(
                  controller: ownerNameCtrl,
                  style: const TextStyle(color: InfernalColors.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Owner Name (Optional)',
                    hintText: 'e.g., Jane Doe',
                  ),
                ),
                const SizedBox(height: InfernalSpacing.md),
                TextFormField(
                  controller: ownerEmailCtrl,
                  style: const TextStyle(color: InfernalColors.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Owner Email',
                    hintText: 'e.g., owner@valhallaink.com',
                  ),
                  keyboardType: TextInputType.emailAddress,
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'Owner email is required';
                    }
                    if (!value.contains('@')) {
                      return 'Enter a valid email address';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            style: TextButton.styleFrom(foregroundColor: InfernalColors.textMuted),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                final shopName = shopNameCtrl.text.trim();
                final shopId = shopIdCtrl.text.trim();
                final ownerName = ownerNameCtrl.text.trim();
                final ownerEmail = ownerEmailCtrl.text.trim();
                
                Navigator.pop(ctx);
                _sendInvite(
                  email: ownerEmail,
                  shopName: shopName,
                  shopId: shopId,
                  displayName: ownerName,
                );
              }
            },
            child: const Text('SEND & COPY LINK'),
          ),
        ],
      ),
    ).whenComplete(() {
      shopNameCtrl.dispose();
      shopIdCtrl.dispose();
      ownerNameCtrl.dispose();
      ownerEmailCtrl.dispose();
    });
  }

  Future<void> _approve(String requestId) async {
    final inviteToken = _uuid.v4();
    try {
      await ref.read(authServiceProvider.notifier).approveShopRequest(requestId, inviteToken);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Request approved! Copy the invite link to share.'),
            backgroundColor: InfernalColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Approval failed: ${friendlyErrorMessage(e)}'),
            backgroundColor: InfernalColors.error,
          ),
        );
      }
    }
  }

  Future<void> _reject(String requestId) async {
    try {
      await ref.read(authServiceProvider.notifier).rejectShopRequest(requestId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Request rejected.'),
            backgroundColor: InfernalColors.error,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Rejection failed: ${friendlyErrorMessage(e)}'),
            backgroundColor: InfernalColors.error,
          ),
        );
      }
    }
  }

  Widget _cancelButton(String requestId) {
    return TextButton(
      onPressed: () => _cancelInvite(requestId),
      style: TextButton.styleFrom(foregroundColor: InfernalColors.error),
      child: const Text('CANCEL'),
    );
  }

  Future<void> _cancelInvite(String requestId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'CANCEL INVITE?',
          style: TextStyle(letterSpacing: 2, fontWeight: FontWeight.bold),
        ),
        content: const Text(
          'The claim link will stop working. The shop code can be invited again later.',
          style: TextStyle(color: InfernalColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('KEEP INVITE'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: InfernalColors.error,
              foregroundColor: Colors.white,
            ),
            child: const Text('CANCEL INVITE'),
          ),
        ],
      ),
    ) ?? false;
    if (!confirmed || !mounted) return;
    try {
      await ref.read(authServiceProvider.notifier).cancelShopRequest(requestId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Invite cancelled.'),
            backgroundColor: InfernalColors.success,
          ),
        );
      }
    } catch (e) {
      final message = e.toString().replaceFirst('Exception: ', '');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to cancel invite: $message'),
            backgroundColor: InfernalColors.error,
          ),
        );
      }
    }
  }

  Future<String?> _refreshInviteToken(String requestId) async {
    try {
      final token = _uuid.v4();
      await ref
          .read(authServiceProvider.notifier)
          .refreshShopRequestInvite(requestId, token);
      return token;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to refresh link: $e'),
            backgroundColor: InfernalColors.error,
          ),
        );
      }
      return null;
    }
  }

  Future<void> _refreshLink(String requestId) async {
    final token = await _refreshInviteToken(requestId);
    if (token == null || !mounted) return;
    _copyLink(requestId, token);
  }

  Future<void> _refreshAndEmail({
    required String requestId,
    required String email,
    required String shopName,
  }) async {
    final token = await _refreshInviteToken(requestId);
    if (token == null || !mounted) return;
    await _resendInviteEmail(
      email: email,
      shopName: shopName,
      id: requestId,
      token: token,
    );
  }

  String _claimLink(String id, String token) {
    return buildClaimLink(Uri.base, id, token);
  }

  /// Sends the invite through the platform SMTP server when one is
  /// connected. With no SMTP or Google connection, or when SMTP fails, the
  /// invite falls back to the system email app.
  Future<void> _resendInviteEmail({
    required String email,
    required String shopName,
    required String id,
    required String token,
  }) async {
    final claimLink = _claimLink(id, token);

    final subject = 'Infernal Ink & Steel - Studio Setup Invitation: $shopName';
    final body = 'Greetings,\n\n'
        'Your studio request for $shopName has been approved!\n\n'
        'Please click the link below to finalize your registration and set up your account password:\n'
        '$claimLink\n\n'
        'If you did not request this studio setup, please ignore this email.\n\n'
        'Regards,\n'
        'Ink & Steel Support';

    var sentBySmtp = false;
    String? sendError;
    try {
      final result = await ref.read(platformEmailActionsProvider).sendEmail(
            to: email,
            subject: subject,
            text: body,
          );
      sentBySmtp = result.sent;
      sendError = result.error;
    } catch (e) {
      sendError = e.toString().replaceFirst('Exception: ', '');
    }

    try {
      await Clipboard.setData(ClipboardData(text: claimLink));
    } catch (_) {
      // The clipboard is not available in some hosts and tests.
    }
    if (!mounted) return;

    if (sentBySmtp) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Invitation email sent. Claim link copied.'),
          backgroundColor: InfernalColors.success,
        ),
      );
      return;
    }

    final message = sendError == null || sendError.isEmpty
        ? 'No SMTP connection. Opening system email and copying the claim link.'
        : 'SMTP send failed: $sendError. Opening system email.';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: InfernalColors.warning,
      ),
    );
    openMailto(to: email, subject: subject, body: body);
  }

  void _copyLink(String id, String token) {
    final claimLink = _claimLink(id, token);
    Clipboard.setData(ClipboardData(text: claimLink));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Claim link copied to clipboard!'),
        backgroundColor: InfernalColors.success,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authServiceProvider).value;
    final isSu = authState?.maybeWhen(
      authenticated: (user) => user.role == UserRole.su,
      orElse: () => false,
    ) ?? false;

    if (!isSu) {
      return const Scaffold(
        backgroundColor: InfernalColors.background,
        body: Center(
          child: Text(
            'ACCESS DENIED: SUPER ADMIN ONLY',
            style: TextStyle(color: InfernalColors.error, letterSpacing: 2),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: const Text('SHOP REQUESTS REVIEW'),
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
        centerTitle: false,
        actions: [
          IconButton(
            tooltip: 'Email settings',
            icon: const Icon(Icons.mark_email_read_outlined),
            onPressed: () => context.go(AppRoutes.platformEmail),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: InfernalColors.blood,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.send),
        label: const Text('SEND INVITE'),
        onPressed: _showInviteDialog,
      ),
      body: StreamBuilder<List<Map<String, dynamic>>>(
        stream: ref.watch(authServiceProvider.notifier).watchRequests(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator(color: InfernalColors.arcane));
          }
          if (snapshot.hasError) {
            return Center(child: Text('Error: ${friendlyErrorMessage(snapshot.error!)}', style: const TextStyle(color: InfernalColors.error)));
          }

          // Claimed requests leave the review list. The new shop is already
          // listed on the Shops page.
          final requests = (snapshot.data ?? [])
              .where(
                (data) => isVisibleShopRequestStatus(
                  data['status'] as String?,
                ),
              )
              .toList();
          if (requests.isEmpty) {
            return const Center(
              child: Text(
                'NO SHOP REQUESTS FOUND',
                style: TextStyle(color: InfernalColors.textMuted, letterSpacing: 1.5),
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(
              InfernalSpacing.lg,
              InfernalSpacing.lg,
              InfernalSpacing.lg,
              96,
            ),
            itemCount: requests.length,
            itemBuilder: (context, index) {
              final data = requests[index];
              final id = data['id'] as String;
              final status = data['status'] as String? ?? 'pending';
              final shopName = data['shopName'] as String? ?? 'Unknown Shop';
              final shopId = data['shopId'] as String? ?? '';
              final email = data['email'] as String? ?? '';
              final displayName = data['displayName'] as String? ?? '';
              final inviteToken = data['inviteToken'] as String? ?? '';
              final approvedAt = DateTime.tryParse(
                data['approvedAt'] as String? ?? '',
              );
              final requestedAt = DateTime.tryParse(
                data['requestedAt'] as String? ?? '',
              );
              final isExpired = isShopInviteExpired(
                status: status,
                approvedAt: approvedAt,
                requestedAt: requestedAt,
              );
              final displayStatus = isExpired ? 'expired' : status;

              Color statusColor;
              switch (displayStatus) {
                case 'approved':
                  statusColor = InfernalColors.success;
                  break;
                case 'rejected':
                  statusColor = InfernalColors.error;
                  break;
                case 'expired':
                  statusColor = InfernalColors.warning;
                  break;
                case 'cancelled':
                  statusColor = InfernalColors.arcane;
                  break;
                default:
                  statusColor = InfernalColors.arcane;
              }

              return Padding(
                padding: const EdgeInsets.only(bottom: InfernalSpacing.md),
                child: NeonPlate(
                  color: statusColor,
                  child: Padding(
                    padding: const EdgeInsets.all(InfernalSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                shopName.toUpperCase(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: InfernalColors.textPrimary,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                  letterSpacing: 1.5,
                                ),
                              ),
                            ),
                            const SizedBox(width: InfernalSpacing.sm),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: statusColor.withValues(alpha: 0.15),
                                border: Border.all(color: statusColor),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                displayStatus.toUpperCase(),
                                style: TextStyle(color: statusColor, fontWeight: FontWeight.bold, fontSize: 10),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: InfernalSpacing.sm),
                        Text('Shop ID: $shopId', style: const TextStyle(color: InfernalColors.textSecondary)),
                        Text('Owner: $displayName ($email)', style: const TextStyle(color: InfernalColors.textSecondary)),
                        const SizedBox(height: InfernalSpacing.md),
                        if (displayStatus == 'pending') ...[
                          Wrap(
                            alignment: WrapAlignment.end,
                            spacing: InfernalSpacing.sm,
                            runSpacing: InfernalSpacing.sm,
                            children: [
                              TextButton(
                                onPressed: () => _reject(id),
                                style: TextButton.styleFrom(foregroundColor: InfernalColors.error),
                                child: const Text('REJECT'),
                              ),
                              ElevatedButton(
                                onPressed: () => _approve(id),
                                style: ElevatedButton.styleFrom(backgroundColor: InfernalColors.success),
                                child: const Text('APPROVE & GENERATE LINK'),
                              ),
                            ],
                          )
                        ] else if (isExpired) ...[
                          const Text(
                            'Invite link expired. Send a new link to the owner.',
                            style: TextStyle(color: InfernalColors.warning, fontStyle: FontStyle.italic),
                          ),
                          const SizedBox(height: InfernalSpacing.sm),
                          Wrap(
                            spacing: InfernalSpacing.sm,
                            runSpacing: InfernalSpacing.sm,
                            children: [
                              ElevatedButton.icon(
                                onPressed: () => _refreshLink(id),
                                style: ElevatedButton.styleFrom(backgroundColor: InfernalColors.success),
                                icon: const Icon(Icons.refresh, size: 16),
                                label: const Text('REFRESH LINK'),
                              ),
                              ElevatedButton.icon(
                                onPressed: () => _refreshAndEmail(
                                  requestId: id,
                                  email: email,
                                  shopName: shopName,
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: InfernalColors.gold,
                                  foregroundColor: Colors.black,
                                ),
                                icon: const Icon(Icons.email, size: 16),
                                label: const Text('RESEND EMAIL'),
                              ),
                              _cancelButton(id),
                            ],
                          )
                        ] else if (status == 'approved') ...[
                          const Text(
                            'Share claim link with owner.',
                            style: TextStyle(color: InfernalColors.textMuted, fontStyle: FontStyle.italic),
                          ),
                          const SizedBox(height: InfernalSpacing.sm),
                          Wrap(
                            spacing: InfernalSpacing.sm,
                            runSpacing: InfernalSpacing.sm,
                            children: [
                              ElevatedButton.icon(
                                onPressed: () => _copyLink(id, inviteToken),
                                style: ElevatedButton.styleFrom(backgroundColor: InfernalColors.success),
                                icon: const Icon(Icons.copy, size: 16),
                                label: const Text('COPY LINK'),
                              ),
                              ElevatedButton.icon(
                                onPressed: () => _resendInviteEmail(
                                  email: email,
                                  shopName: shopName,
                                  id: id,
                                  token: inviteToken,
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: InfernalColors.gold,
                                  foregroundColor: Colors.black,
                                ),
                                icon: const Icon(Icons.email, size: 16),
                                label: const Text('EMAIL INVITE'),
                              ),
                              _cancelButton(id),
                            ],
                          )
                        ] else if (status == 'cancelled') ...[
                          const Text(
                            'This invitation has been cancelled.',
                            style: TextStyle(color: InfernalColors.textMuted, fontStyle: FontStyle.italic),
                          ),
                        ] else ...[
                          const Text(
                            'This setup request has been rejected.',
                            style: TextStyle(color: InfernalColors.textMuted, fontStyle: FontStyle.italic),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
