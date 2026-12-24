import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../shared/config/supabase_config.dart';
import '../../../shared/core/services/user_service.dart';
import '../../../shared/domain/user.dart' as domain;

part 'user_management_provider.g.dart';

@riverpod
Stream<List<domain.User>> allUsers(Ref ref) {
  final userService = ref.watch(userServiceProvider);
  return userService.watchUsers();
}

@riverpod
Future<List<domain.User>> platformAdmins(Ref ref) {
  final userService = ref.watch(userServiceProvider);
  return userService.fetchPlatformAdmins();
}

@riverpod
UserManagementService userManagementService(Ref ref) {
  return UserManagementService(ref);
}

typedef ResetPasswordEmailSender =
    Future<void> Function(String email, {String? redirectTo});

class UserManagementService {
  UserManagementService(
    this._ref, {
    ResetPasswordEmailSender? resetPasswordEmailSender,
    bool? isWeb,
    Uri? baseUri,
  }) : _resetPasswordEmailSender =
           resetPasswordEmailSender ?? _sendResetPasswordEmail,
       _isWeb = isWeb ?? kIsWeb,
       _baseUri = baseUri ?? Uri.base;

  static Future<void> _sendResetPasswordEmail(
    String email, {
    String? redirectTo,
  }) {
    return Supabase.instance.client.auth.resetPasswordForEmail(
      email,
      redirectTo: redirectTo,
    );
  }

  final Ref _ref;
  final ResetPasswordEmailSender _resetPasswordEmailSender;
  final bool _isWeb;
  final Uri _baseUri;

  UserService get _userService => _ref.read(userServiceProvider);

  Future<void> createUser({
    required String email,
    required String username,
    required String password,
    required String displayName,
    required String role,
    double? hourlyRate,
  }) async {
    // Instantiate a separate SupabaseClient to sign up the new user without affecting current admin session
    final secondaryClient = SupabaseClient(
      SupabaseConfig.url,
      SupabaseConfig.key,
    );

    try {
      final response = await secondaryClient.auth.signUp(
        email: email,
        password: password,
      );

      final newUid = response.user?.id;
      if (newUid == null) {
        throw Exception('Failed to retrieve UID for created user');
      }

      await _userService.createUserWithUid(
        uid: newUid,
        email: email,
        username: username,
        displayName: displayName,
        role: role,
        hourlyRate: hourlyRate ?? 150.0,
      );
    } finally {
      // SupabaseClient doesn't require explicit disposal on standard HTTP clients
    }
  }

  Future<void> createPlatformAdmin({
    required String email,
    required String password,
    required String displayName,
  }) async {
    final client = Supabase.instance.client;
    try {
      await client.functions.invoke(
        'create-platform-admin',
        body: {
          'email': email.trim().toLowerCase(),
          'password': password,
          'displayName': displayName.trim(),
        },
      );
    } catch (e) {
      String? message;
      try {
        final dynamic details = (e as dynamic).details;
        if (details is Map && details['error'] is String) {
          message = details['error'] as String;
        } else if (details is String && details.isNotEmpty) {
          message = details;
        }
      } catch (_) {}
      throw Exception(message ?? e.toString());
    }
  }

  Future<void> updateUser(domain.User user, {String? newPassword}) async {
    await _userService.updateUser(user);

    if (newPassword != null && newPassword.isNotEmpty) {
      final resolvedEmail = user.email.isNotEmpty ? user.email : user.username;

      // Trigger a password reset email via Supabase Auth and open the
      // recovery screen on the same app origin that sent the request.
      final redirectTo = _isWeb ? '${_baseUri.origin}/reset-password' : null;
      await _resetPasswordEmailSender(resolvedEmail, redirectTo: redirectTo);
    }
  }

  Future<void> deleteUser(int id) async {
    await _userService.deleteUser(id);
  }
}
