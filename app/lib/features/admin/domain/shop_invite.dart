/// Shop invite timing rules shared by the admin request list and the claim
/// flow. An approved invite link is valid for seven days from approval.
const Duration shopInviteLifetime = Duration(days: 7);

/// Claimed requests leave review lists because the shop now appears on the
/// Shops page.
const String claimedShopRequestStatus = 'claimed';

bool isVisibleShopRequestStatus(String? status) =>
    status != claimedShopRequestStatus;

DateTime? shopInviteExpiresAt(DateTime? approvedAt, {DateTime? requestedAt}) {
  final start = approvedAt ?? requestedAt;
  return start?.toUtc().add(shopInviteLifetime);
}

bool isShopInviteExpired({
  required String status,
  DateTime? approvedAt,
  DateTime? requestedAt,
  DateTime? now,
}) {
  if (status != 'approved') return false;
  final expiresAt = shopInviteExpiresAt(approvedAt, requestedAt: requestedAt);
  if (expiresAt == null) return true;
  final current = (now ?? DateTime.now()).toUtc();
  return !current.isBefore(expiresAt);
}
