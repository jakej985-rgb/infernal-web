import 'package:flutter/material.dart';

import '../../../app/theme/tokens.dart';
import '../data/platform_admin_providers.dart';

/// Actions a platform admin can run on one shop user from the shop detail
/// page.
enum ShopUserAction {
  makeAdmin,
  removeAdmin,
  deactivate,
  reactivate,
  resetPassword,
  signOutEverywhere,
  unlockSignIn,
}

String platformShopUserName(PlatformShopUser user) => user.displayName.isEmpty
    ? (user.username.isEmpty ? user.email : user.username)
    : user.displayName;

/// Role value accepted by platform_update_shop_user for a shop user.
String shopRoleFor(String role) =>
    (role == 'admin' || role == 'owner') ? 'admin' : 'artist';

/// Text, backend call and outcome for one shop user action.
class ShopUserActionSpec {
  final String title;
  final String Function(PlatformShopUser user) message;
  final String? authAction;
  final String Function(PlatformShopUser user)? roleFor;
  final bool Function(PlatformShopUser user)? isDeletedFor;
  final String successMessage;

  const ShopUserActionSpec({
    required this.title,
    required this.message,
    this.authAction,
    this.roleFor,
    this.isDeletedFor,
    required this.successMessage,
  });
}

final Map<ShopUserAction, ShopUserActionSpec> shopUserActionSpecs = {
  ShopUserAction.makeAdmin: ShopUserActionSpec(
    title: 'MAKE SHOP ADMIN?',
    message: (user) =>
        '${platformShopUserName(user)} will become a shop admin for this shop.',
    roleFor: (_) => 'admin',
    isDeletedFor: (user) => user.isDeleted,
    successMessage: 'User updated.',
  ),
  ShopUserAction.removeAdmin: ShopUserActionSpec(
    title: 'REMOVE SHOP ADMIN?',
    message: (user) =>
        '${platformShopUserName(user)} will become an artist and lose shop admin access.',
    roleFor: (_) => 'artist',
    isDeletedFor: (user) => user.isDeleted,
    successMessage: 'User updated.',
  ),
  ShopUserAction.deactivate: ShopUserActionSpec(
    title: 'DEACTIVATE USER?',
    message: (user) =>
        '${platformShopUserName(user)} will no longer have access to this shop.',
    roleFor: (user) => shopRoleFor(user.role),
    isDeletedFor: (_) => true,
    successMessage: 'User updated.',
  ),
  ShopUserAction.reactivate: ShopUserActionSpec(
    title: 'REACTIVATE USER?',
    message: (user) =>
        '${platformShopUserName(user)} will have access to this shop again.',
    roleFor: (user) => shopRoleFor(user.role),
    isDeletedFor: (_) => false,
    successMessage: 'User updated.',
  ),
  ShopUserAction.resetPassword: ShopUserActionSpec(
    title: 'SEND PASSWORD RESET?',
    message: (user) =>
        '${platformShopUserName(user)} will get a password reset email.',
    authAction: 'reset-password',
    successMessage: 'Password reset email sent.',
  ),
  ShopUserAction.signOutEverywhere: ShopUserActionSpec(
    title: 'SIGN OUT EVERYWHERE?',
    message: (user) =>
        '${platformShopUserName(user)} will be signed out on all devices. '
        'Access tokens already issued stop working when they expire.',
    authAction: 'sign-out-everywhere',
    successMessage: 'User signed out everywhere.',
  ),
  ShopUserAction.unlockSignIn: ShopUserActionSpec(
    title: 'UNLOCK SIGN-IN?',
    message: (user) =>
        '${platformShopUserName(user)} will be able to sign in again. This '
        'clears any sign-in ban or lock on the account.',
    authAction: 'unlock-sign-in',
    successMessage: 'Sign-in unlocked.',
  ),
};

/// Shows the confirmation dialog for [action]. Returns true when confirmed.
Future<bool> confirmShopUserAction({
  required BuildContext context,
  required ShopUserAction action,
  required PlatformShopUser user,
}) async {
  final spec = shopUserActionSpecs[action]!;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: InfernalColors.surface,
      title: Text(
        spec.title,
        style: const TextStyle(
          letterSpacing: 2,
          fontWeight: FontWeight.bold,
        ),
      ),
      content: Text(
        spec.message(user),
        style: const TextStyle(color: InfernalColors.textSecondary),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('CONFIRM'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Action buttons for one shop user card. Platform admin profiles get none.
/// The last active shop admin cannot be removed or deactivated.
class ShopUserActionButtons extends StatelessWidget {
  const ShopUserActionButtons({
    super.key,
    required this.user,
    required this.activeAdmins,
    required this.busy,
    required this.onAction,
  });

  final PlatformShopUser user;
  final int activeAdmins;
  final bool busy;
  final void Function(ShopUserAction action) onAction;

  @override
  Widget build(BuildContext context) {
    if (user.role == 'su') return const SizedBox.shrink();
    final isAdminRole = user.role == 'admin' || user.role == 'owner';
    final isLastActiveAdmin = user.isShopAdmin && activeAdmins <= 1;
    final buttons = <Widget>[
      if (user.role == 'artist' && !user.isDeleted)
        _button(
          label: 'MAKE SHOP ADMIN',
          icon: Icons.shield_outlined,
          color: InfernalColors.gold,
          action: ShopUserAction.makeAdmin,
        ),
      if (isAdminRole)
        _button(
          label: 'REMOVE SHOP ADMIN',
          icon: Icons.remove_moderator_outlined,
          color: InfernalColors.warning,
          action: ShopUserAction.removeAdmin,
          enabled: !isLastActiveAdmin,
        ),
      if (!user.isDeleted)
        _button(
          label: 'DEACTIVATE',
          icon: Icons.person_off_outlined,
          color: InfernalColors.error,
          action: ShopUserAction.deactivate,
          enabled: !isLastActiveAdmin,
        ),
      if (user.isDeleted)
        _button(
          label: 'REACTIVATE',
          icon: Icons.person_add_alt_1_outlined,
          color: InfernalColors.success,
          action: ShopUserAction.reactivate,
        ),
      _button(
        label: 'SEND PASSWORD RESET',
        icon: Icons.lock_reset,
        color: InfernalColors.gold,
        action: ShopUserAction.resetPassword,
      ),
      _button(
        label: 'SIGN OUT EVERYWHERE',
        icon: Icons.logout,
        color: InfernalColors.warning,
        action: ShopUserAction.signOutEverywhere,
      ),
      _button(
        label: 'UNLOCK SIGN-IN',
        icon: Icons.lock_open_outlined,
        color: InfernalColors.info,
        action: ShopUserAction.unlockSignIn,
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isLastActiveAdmin)
          const Padding(
            padding: EdgeInsets.only(bottom: InfernalSpacing.xs),
            child: Text(
              'Last active shop admin. Make another user a shop admin '
              'first.',
              style: TextStyle(
                color: InfernalColors.warning,
                fontSize: 12,
              ),
            ),
          ),
        Wrap(
          spacing: InfernalSpacing.sm,
          runSpacing: InfernalSpacing.xs,
          children: buttons,
        ),
      ],
    );
  }

  Widget _button({
    required String label,
    required IconData icon,
    required Color color,
    required ShopUserAction action,
    bool enabled = true,
  }) {
    final active = enabled && !busy;
    return OutlinedButton.icon(
      onPressed: active ? () => onAction(action) : null,
      icon: Icon(icon, size: 16),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        disabledForegroundColor: InfernalColors.textMuted,
        side: BorderSide(
          color: active
              ? color.withValues(alpha: 0.6)
              : InfernalColors.border,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: const Size(0, 34),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          letterSpacing: 1,
        ),
      ),
    );
  }
}
