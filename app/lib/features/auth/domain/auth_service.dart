import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../shared/cache/id_mapper.dart';
import '../../../shared/core/services/user_service.dart';
import '../../../shared/domain/user.dart';
import '../../id_scans/data/id_scans_providers.dart';
import '../../media/data/media_providers.dart';
import '../../private_documents/data/private_documents_providers.dart';
import 'auth_state.dart';
import 'password_policy.dart';

part 'auth_service.g.dart';

@Riverpod(keepAlive: true)
class AuthService extends _$AuthService {
  bool _recoveringPassword = false;
  String? _lastUserId;
  String? _lastOrgId;

  Future<void> _clearAccountScopedState() async {
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
    try {
      await ref.read(mediaCacheProvider).clearAll();
    } catch (_) {}
    try {
      await ref.read(idMapperProvider).clear();
    } catch (_) {}
    try {
      await ref.read(uploadQueueProvider.notifier).clearForAccountChange();
    } catch (_) {}
    ref.invalidate(mediaListProvider);
    ref.invalidate(mediaStorageStatusProvider);
    ref.invalidate(mediaStorageServiceProvider);
    ref.invalidate(privateDocumentsListProvider);
    ref.invalidate(idScansListProvider);
    ref.invalidate(uploadQueueProvider);
  }

  @override
  FutureOr<AuthState> build() async {
    final completer = Completer<AuthState>();
    final userService = ref.watch(userServiceProvider);
    final client = sb.Supabase.instance.client;

    // Listen to Supabase auth state changes
    final subscription = client.auth.onAuthStateChange.listen((data) async {
      final sbUser = data.session?.user;
      if (data.event == sb.AuthChangeEvent.passwordRecovery) {
        _recoveringPassword = true;
        if (!completer.isCompleted) {
          completer.complete(const AuthState.passwordRecovery());
        } else {
          state = const AsyncValue.data(AuthState.passwordRecovery());
        }
        return;
      }
      if (_recoveringPassword && data.event == sb.AuthChangeEvent.userUpdated) {
        return;
      }
      if (_recoveringPassword && data.event == sb.AuthChangeEvent.signedOut) {
        _recoveringPassword = false;
      }
      if (sbUser == null) {
        if (_lastUserId != null) {
          _lastUserId = null;
          _lastOrgId = null;
          await _clearAccountScopedState();
        }
        if (!completer.isCompleted) {
          completer.complete(const AuthState.unauthenticated());
        } else {
          state = const AsyncValue.data(AuthState.unauthenticated());
        }
      } else {
        try {
          // 1. Read user profile from UserService using the Supabase user ID
          final userProfile = await userService.getUserById(sbUser.id);

          if (userProfile == null) {
            // Profile not initialized yet, wait for initializeUserProfile to be called explicitly
            if (!completer.isCompleted) {
              completer.complete(const AuthState.unauthenticated());
            } else {
              state = const AsyncValue.data(AuthState.unauthenticated());
            }
            return;
          }

          if (userProfile.isDeleted) {
            // User doc is marked deleted -> wipe caches & FORCE LOGOUT
            _lastUserId = null;
            _lastOrgId = null;
            await _clearAccountScopedState();
            await client.auth.signOut();
            if (!completer.isCompleted) {
              completer.complete(const AuthState.unauthenticated());
            } else {
              state = const AsyncValue.data(AuthState.unauthenticated());
            }
            return;
          }

          if ((_lastUserId != null && _lastUserId != sbUser.id) ||
              (_lastOrgId != null && _lastOrgId != userProfile.orgId)) {
            await _clearAccountScopedState();
          }
          _lastUserId = sbUser.id;
          _lastOrgId = userProfile.orgId;

          // Register UID in mapper
          ref.read(idMapperProvider).registerUuid('user', sbUser.id);

          final user = User(
            id: userProfile.id,
            username: userProfile.username,
            email: userProfile.email,
            displayName: userProfile.displayName,
            orgId: userProfile.orgId,
            passwordHash: '',
            role: userProfile.role,
            hourlyRate: userProfile.hourlyRate,
            createdAt: userProfile.createdAt,
            updatedAt: userProfile.updatedAt,
          );

          if (!completer.isCompleted) {
            completer.complete(AuthState.authenticated(user));
          } else {
            state = AsyncValue.data(AuthState.authenticated(user));
          }
        } catch (e) {
          if (!completer.isCompleted) {
            completer.complete(const AuthState.unauthenticated());
          } else {
            state = const AsyncValue.data(AuthState.unauthenticated());
          }
        }
      }
    });

    ref.onDispose(() {
      subscription.cancel();
    });

    return completer.future;
  }

  /// Load the profile for a signed-in user.
  ///
  /// Profiles are created by the `claim-shop-request` Edge Function (new shops)
  /// or by a shop admin in User Management. The app does not create
  /// organizations or profiles for other accounts.
  Future<void> initializeUserProfile(String uid, String email) async {
    final userService = ref.read(userServiceProvider);
    final existing = await userService.getUserById(uid);
    if (existing == null || existing.isDeleted) {
      throw Exception(
        'No active profile found for $email. Ask a shop admin to add your account.',
      );
    }

    if ((_lastUserId != null && _lastUserId != uid) ||
        (_lastOrgId != null && _lastOrgId != existing.orgId)) {
      await _clearAccountScopedState();
    }
    _lastUserId = uid;
    _lastOrgId = existing.orgId;
    ref.read(idMapperProvider).registerUuid('user', uid);
    final user = User(
      id: existing.id,
      username: existing.username,
      email: existing.email,
      displayName: existing.displayName,
      orgId: existing.orgId,
      passwordHash: '',
      role: existing.role,
      hourlyRate: existing.hourlyRate,
      createdAt: existing.createdAt,
      updatedAt: existing.updatedAt,
    );
    state = AsyncValue.data(AuthState.authenticated(user));
  }

  Future<void> login(String email, String password) async {
    state = const AsyncValue.data(AuthState.loading());

    try {
      final resolvedEmail = email.trim();
      if (!resolvedEmail.contains('@')) {
        throw Exception('Enter your email address to sign in.');
      }

      final client = sb.Supabase.instance.client;
      final response = await client.auth.signInWithPassword(
        email: resolvedEmail,
        password: password,
      );

      final sbUser = response.user;
      if (sbUser != null) {
        await initializeUserProfile(sbUser.id, sbUser.email ?? resolvedEmail);
      }
    } catch (e) {
      state = AsyncValue.data(AuthState.error(e.toString()));
    }
  }

  Future<void> logout() async {
    state = const AsyncValue.data(AuthState.loading());
    try {
      _lastUserId = null;
      _lastOrgId = null;
      await _clearAccountScopedState();
      await sb.Supabase.instance.client.auth.signOut();
      state = const AsyncValue.data(AuthState.unauthenticated());
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  /// Requests a self-service password reset email that lands on `/reset-password`.
  ///
  /// Uses the current web origin when running on http/https so preview, local
  /// dev (`http://localhost:3000`), and production origins match Supabase's
  /// redirect allowlist.
  Future<void> requestPasswordReset(String email) async {
    final cleaned = email.trim();
    if (cleaned.isEmpty || !cleaned.contains('@')) {
      throw Exception('Enter a valid email address.');
    }
    final redirectTo = _passwordResetRedirectUrl();
    final client = sb.Supabase.instance.client;
    await client.auth.resetPasswordForEmail(cleaned, redirectTo: redirectTo);
  }

  String _passwordResetRedirectUrl() {
    if (kIsWeb && (Uri.base.scheme == 'http' || Uri.base.scheme == 'https')) {
      return '${Uri.base.origin}/reset-password';
    }
    return 'https://www.inkandsteel.xyz/reset-password';
  }

  /// Leaves the recovery screen without changing the password. Ends the
  /// recovery session so the user can return to the sign-in screen.
  Future<void> cancelPasswordRecovery() async {
    final client = sb.Supabase.instance.client;
    try {
      await client.auth.signOut();
    } catch (signOutError) {
      debugPrint('Recovery sign out failed: $signOutError');
    }
    _recoveringPassword = false;
    state = const AsyncValue.data(AuthState.unauthenticated());
  }

  /// Sets a new password for the account that opened a recovery link, then
  /// ends the recovery session so the user signs in again with the new
  /// password.
  Future<void> completePasswordRecovery(String password) async {
    final passwordError = PasswordPolicy.validate(password);
    if (passwordError != null) {
      throw Exception('$passwordError.');
    }
    final client = sb.Supabase.instance.client;
    try {
      // The Edge Function checks the password rule on the server, then sets
      // the password with the service role.
      await _invokeFunction('update-recovery-password', {'password': password});
    } on _FunctionError catch (e) {
      throw Exception(e.message);
    }
    try {
      await client.auth.signOut();
    } catch (signOutError) {
      debugPrint('Password changed but sign out failed: $signOutError');
    }
    _recoveringPassword = false;
    state = const AsyncValue.data(AuthState.unauthenticated());
  }

  Future<void> submitShopRequest({
    required String email,
    required String shopName,
    required String shopId,
    required String displayName,
  }) async {
    state = const AsyncValue.data(AuthState.loading());
    try {
      await _invokeFunction('submit-shop-request', {
        'email': email,
        'shopName': shopName,
        'shopId': shopId,
        'displayName': displayName,
      });
      state = const AsyncValue.data(AuthState.unauthenticated());
    } catch (e) {
      state = AsyncValue.data(AuthState.error(e.toString()));
      rethrow;
    }
  }

  Future<void> approveShopRequest(String requestId, String inviteToken) async {
    try {
      final client = sb.Supabase.instance.client;
      await client
          .from('requests')
          .update({
            'status': 'approved',
            'invite_token': inviteToken,
            'approved_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', requestId);
    } catch (e) {
      rethrow;
    }
  }

  /// Issues a new invite token and restarts the seven-day invite window for
  /// an approved shop request.
  Future<void> refreshShopRequestInvite(
    String requestId,
    String inviteToken,
  ) async {
    final client = sb.Supabase.instance.client;
    final rows = await client
        .from('requests')
        .update({
          'status': 'approved',
          'invite_token': inviteToken,
          'approved_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', requestId)
        .eq('status', 'approved')
        .select('id');
    if (rows.isEmpty) {
      throw Exception('This request is no longer open for a new invite.');
    }
  }

  /// Cancels an approved or expired shop invite. The invite token is cleared
  /// and the status becomes cancelled, so the claim link stops working and
  /// the shop code can be requested or invited again.
  Future<void> cancelShopRequest(String requestId) async {
    final client = sb.Supabase.instance.client;
    final rows = await client
        .from('requests')
        .update({
          'status': 'cancelled',
          'invite_token': null,
        })
        .eq('id', requestId)
        .eq('status', 'approved')
        .select('id');
    if (rows.isEmpty) {
      throw Exception('This invite is no longer open for cancellation.');
    }
  }

  Future<void> rejectShopRequest(String requestId) async {
    try {
      final client = sb.Supabase.instance.client;
      await client
          .from('requests')
          .update({
            'status': 'rejected',
            'rejected_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', requestId);
    } catch (e) {
      rethrow;
    }
  }

  Future<void> claimShopRequest({
    required String requestId,
    required String inviteToken,
    required String password,
  }) async {
    state = const AsyncValue.data(AuthState.loading());
    try {
      // The Edge Function creates the account, organization, settings and
      // owner profile with the service role, then marks the request claimed.
      final data = await _invokeFunction('claim-shop-request', {
        'action': 'claim',
        'requestId': requestId,
        'inviteToken': inviteToken,
        'password': password,
      });
      final email = data['email'] as String?;
      if (email == null || email.isEmpty) {
        throw Exception(
          'Setup finished but no email was returned. Try logging in.',
        );
      }

      final client = sb.Supabase.instance.client;
      final response = await client.auth.signInWithPassword(
        email: email,
        password: password,
      );
      final sbUser = response.user;
      if (sbUser == null) {
        throw Exception('Account created, but sign-in failed. Try logging in.');
      }

      await initializeUserProfile(sbUser.id, email);
    } catch (e) {
      state = AsyncValue.data(AuthState.error(e.toString()));
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> getShopRequest(
    String requestId,
    String inviteToken,
  ) async {
    try {
      final data = await _invokeFunction('claim-shop-request', {
        'action': 'lookup',
        'requestId': requestId,
        'inviteToken': inviteToken,
      });
      return {
        'status': data['status'],
        'email': data['email'],
        'shopName': data['shopName'],
        'shopId': data['shopId'],
        'displayName': data['displayName'],
      };
    } on _FunctionError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  /// Calls an Edge Function and turns its JSON error body into a readable
  /// message.
  Future<Map<String, dynamic>> _invokeFunction(
    String name,
    Map<String, dynamic> body,
  ) async {
    final client = sb.Supabase.instance.client;
    try {
      final response = await client.functions.invoke(name, body: body);
      final data = response.data;
      return data is Map
          ? Map<String, dynamic>.from(data)
          : <String, dynamic>{};
    } catch (e) {
      String? message;
      int? status;
      try {
        final dynamic details = (e as dynamic).details;
        if (details is Map && details['error'] is String) {
          message = details['error'] as String;
        } else if (details is String && details.isNotEmpty) {
          message = details;
        }
      } catch (_) {}
      try {
        status = (e as dynamic).status as int?;
      } catch (_) {}
      throw _FunctionError(message ?? e.toString(), status);
    }
  }

  Stream<List<Map<String, dynamic>>> watchRequests() {
    final client = sb.Supabase.instance.client;
    return client
        .from('requests')
        .stream(primaryKey: ['id'])
        .order('requested_at', ascending: false)
        .map(
          (list) => list
              .map(
                (data) => {
                  'id': data['id'],
                  'status': data['status'],
                  'inviteToken': data['invite_token'],
                  'email': data['email'],
                  'shopName': data['shop_name'],
                  'shopId': data['shop_id'],
                  'displayName': data['display_name'],
                  'requestedAt': data['requested_at'],
                  'approvedAt': data['approved_at'],
                },
              )
              .toList(),
        );
  }
}

class _FunctionError implements Exception {
  final String message;
  final int? status;

  _FunctionError(this.message, this.status);

  @override
  String toString() => message;
}
