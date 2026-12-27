import 'enums.dart';
import 'user.dart';

/// Client-side UI gating helpers ONLY — never a substitute for server-side
/// Edge Function and PostgreSQL RLS authorization.
///
/// Mirrors Decision D3/D4:
///   * Shop privileged role is strictly `UserRole.admin` with a non-empty `orgId`.
///   * Artists and platform super-admins (`UserRole.su`) have NO access to
///     private documents or client ID scans.
abstract final class RolePermissions {
  static bool isShopAdmin(User? user) {
    if (user == null) return false;
    return user.role == UserRole.admin && user.orgId.trim().isNotEmpty;
  }

  static bool canAccessPrivateDocuments(User? user) => isShopAdmin(user);

  static bool canAccessIdScans(User? user) => isShopAdmin(user);

  static bool isPlatformSuperAdmin(User? user) => user?.role == UserRole.su;
}
