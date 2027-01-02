import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../shared/util/shared_prefs_provider.dart';
import '../../../shared/core/services/settings_service.dart';
import '../../../shared/data/org_provider.dart';

part 'settings_provider.g.dart';

const String kDefaultShopTimezone = 'America/Denver';

const List<(String id, String label)> kCommonShopTimezones = [
  ('America/New_York', 'Eastern Time (ET)'),
  ('America/Chicago', 'Central Time (CT)'),
  ('America/Denver', 'Mountain Time (MT)'),
  ('America/Phoenix', 'Arizona (MST, no DST)'),
  ('America/Los_Angeles', 'Pacific Time (PT)'),
  ('America/Anchorage', 'Alaska Time (AKT)'),
  ('Pacific/Honolulu', 'Hawaii Time (HST)'),
  ('America/Toronto', 'Toronto (ET)'),
  ('America/Vancouver', 'Vancouver (PT)'),
  ('Europe/London', 'London (GMT/BST)'),
  ('Europe/Dublin', 'Dublin (GMT/IST)'),
  ('Europe/Berlin', 'Berlin (CET/CEST)'),
  ('Europe/Paris', 'Paris (CET/CEST)'),
  ('Europe/Amsterdam', 'Amsterdam (CET/CEST)'),
  ('Australia/Sydney', 'Sydney (AET)'),
  ('Australia/Melbourne', 'Melbourne (AET)'),
  ('Pacific/Auckland', 'Auckland (NZT)'),
  ('UTC', 'UTC'),
];

class ShopSettings {
  final String shopName;
  final String logoPath;
  final String accentColor;
  final String timezone;
  final String replyToEmail;
  final String depositType;
  final double depositAmount;
  final double tattooPerHour;
  final double piercingSingle;
  final double piercingMulti;
  final double shopMinimumRate;
  final double taxRate;

  const ShopSettings({
    this.shopName = 'Infernal Ink & Steel',
    this.logoPath = '',
    this.accentColor = '#FF0000',
    this.timezone = kDefaultShopTimezone,
    this.replyToEmail = '',
    this.depositType = 'percentage',
    this.depositAmount = 20.0,
    this.tattooPerHour = 150.0,
    this.piercingSingle = 50.0,
    this.piercingMulti = 80.0,
    this.shopMinimumRate = 80.0,
    this.taxRate = 0.08,
  });

  ShopSettings copyWith({
    String? shopName,
    String? logoPath,
    String? accentColor,
    String? timezone,
    String? replyToEmail,
    String? depositType,
    double? depositAmount,
    double? tattooPerHour,
    double? piercingSingle,
    double? piercingMulti,
    double? shopMinimumRate,
    double? taxRate,
  }) {
    return ShopSettings(
      shopName: shopName ?? this.shopName,
      logoPath: logoPath ?? this.logoPath,
      accentColor: accentColor ?? this.accentColor,
      timezone: timezone ?? this.timezone,
      replyToEmail: replyToEmail ?? this.replyToEmail,
      depositType: depositType ?? this.depositType,
      depositAmount: depositAmount ?? this.depositAmount,
      tattooPerHour: tattooPerHour ?? this.tattooPerHour,
      piercingSingle: piercingSingle ?? this.piercingSingle,
      piercingMulti: piercingMulti ?? this.piercingMulti,
      shopMinimumRate: shopMinimumRate ?? this.shopMinimumRate,
      taxRate: taxRate ?? this.taxRate,
    );
  }
}

@riverpod
class ShopSettingsNotifier extends _$ShopSettingsNotifier {
  static String _cacheKey(String orgId, String key) => 'settings_${orgId}_$key';

  @override
  ShopSettings build() {
    final orgId = ref.watch(orgIdProvider);
    final prefs = ref.watch(sharedPreferencesProvider);
    final settingsService = ref.watch(settingsServiceProvider);

    // Unauthenticated cold boot ('tester') and shop-less platform admins ('')
    // do not bind to a shop cache or open a settings stream.
    if (isUnresolvedOrgId(orgId)) {
      return const ShopSettings();
    }

    // Initial fallback from org-scoped local cache (SharedPreferences) to ensure
    // instant synchronous load without leaking another organization's settings.
    final cachedSettings = ShopSettings(
      shopName:
          prefs.getString(_cacheKey(orgId, 'shop_name')) ??
          'Infernal Ink & Steel',
      logoPath: prefs.getString(_cacheKey(orgId, 'logo_path')) ?? '',
      accentColor: prefs.getString(_cacheKey(orgId, 'accent_color')) ?? '#FF0000',
      timezone:
          prefs.getString(_cacheKey(orgId, 'timezone')) ?? kDefaultShopTimezone,
      replyToEmail: prefs.getString(_cacheKey(orgId, 'reply_to_email')) ?? '',
      depositType:
          prefs.getString(_cacheKey(orgId, 'deposit_type')) ?? 'percentage',
      depositAmount: prefs.getDouble(_cacheKey(orgId, 'deposit_amount')) ?? 20.0,
      tattooPerHour:
          prefs.getDouble(_cacheKey(orgId, 'tattoo_per_hour')) ?? 150.0,
      piercingSingle:
          prefs.getDouble(_cacheKey(orgId, 'piercing_single')) ?? 50.0,
      piercingMulti:
          prefs.getDouble(_cacheKey(orgId, 'piercing_multi')) ?? 80.0,
      shopMinimumRate:
          prefs.getDouble(_cacheKey(orgId, 'shop_minimum_rate')) ?? 80.0,
      taxRate: prefs.getDouble(_cacheKey(orgId, 'tax_rate')) ?? 0.08,
    );

    // Listen to Supabase settings updates via SettingsService to stay real-time
    var active = true;
    final subscription = settingsService
        .watchSettings(orgId: orgId)
        .listen(
          (doc) {
            if (!active || !ref.mounted) return;
            if (doc.exists) {
              final data = doc.data()?['settings'] as Map<String, dynamic>?;
              if (data != null) {
                final updated = _mapMapToSettings(data);
                state = updated;
                _saveToCache(orgId, updated);
              }
            } else {
              state = const ShopSettings();
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            // Keep the active organization's own cached/default settings on
            // transient stream errors rather than leaking an uncaught zone error.
            if (!active || !ref.mounted) return;
          },
        );

    ref.onDispose(() {
      active = false;
      subscription.cancel();
    });

    return cachedSettings;
  }

  ShopSettings _mapMapToSettings(Map<String, dynamic> data) {
    return ShopSettings(
      shopName: data['shopName'] as String? ?? 'Infernal Ink & Steel',
      logoPath: data['logoPath'] as String? ?? '',
      accentColor: data['accentColor'] as String? ?? '#FF0000',
      timezone: _normalizeTimezone(data['timezone'] as String?),
      replyToEmail: (data['replyToEmail'] as String? ?? '').trim(),
      depositType: data['depositType'] as String? ?? 'percentage',
      depositAmount: (data['depositAmount'] as num?)?.toDouble() ?? 20.0,
      tattooPerHour: (data['tattooPerHour'] as num?)?.toDouble() ?? 150.0,
      piercingSingle: (data['piercingSingle'] as num?)?.toDouble() ?? 50.0,
      piercingMulti: (data['piercingMulti'] as num?)?.toDouble() ?? 80.0,
      shopMinimumRate: (data['shopMinimumRate'] as num?)?.toDouble() ?? 80.0,
      taxRate: (data['taxRate'] as num?)?.toDouble() ?? 0.08,
    );
  }

  String _normalizeTimezone(String? raw) {
    final cleaned = raw?.trim() ?? '';
    return cleaned.isEmpty ? kDefaultShopTimezone : cleaned;
  }

  Future<void> _saveToCache(String orgId, ShopSettings settings) async {
    if (orgId.isEmpty) return;
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(_cacheKey(orgId, 'shop_name'), settings.shopName);
    await prefs.setString(_cacheKey(orgId, 'logo_path'), settings.logoPath);
    await prefs.setString(
      _cacheKey(orgId, 'accent_color'),
      settings.accentColor,
    );
    await prefs.setString(_cacheKey(orgId, 'timezone'), settings.timezone);
    await prefs.setString(
      _cacheKey(orgId, 'reply_to_email'),
      settings.replyToEmail,
    );
    await prefs.setString(
      _cacheKey(orgId, 'deposit_type'),
      settings.depositType,
    );
    await prefs.setDouble(
      _cacheKey(orgId, 'deposit_amount'),
      settings.depositAmount,
    );
    await prefs.setDouble(
      _cacheKey(orgId, 'tattoo_per_hour'),
      settings.tattooPerHour,
    );
    await prefs.setDouble(
      _cacheKey(orgId, 'piercing_single'),
      settings.piercingSingle,
    );
    await prefs.setDouble(
      _cacheKey(orgId, 'piercing_multi'),
      settings.piercingMulti,
    );
    await prefs.setDouble(
      _cacheKey(orgId, 'shop_minimum_rate'),
      settings.shopMinimumRate,
    );
    await prefs.setDouble(_cacheKey(orgId, 'tax_rate'), settings.taxRate);
  }

  Future<void> updateShopProfile({
    String? shopName,
    String? logoPath,
    String? accentColor,
    String? timezone,
    String? replyToEmail,
  }) async {
    await ref.read(settingsServiceProvider).updateShopProfile(
          shopName: shopName,
          logoPath: logoPath,
          accentColor: accentColor,
          timezone: timezone,
          replyToEmail: replyToEmail,
        );
  }

  Future<void> updatePricing({
    double? tattooPerHour,
    double? piercingSingle,
    double? piercingMulti,
    double? shopMinimumRate,
    double? taxRate,
  }) async {
    await ref.read(settingsServiceProvider).updatePricing(
          tattooPerHour: tattooPerHour,
          piercingSingle: piercingSingle,
          piercingMulti: piercingMulti,
          shopMinimumRate: shopMinimumRate,
          taxRate: taxRate,
        );
  }

  Future<void> updateDepositConfig({
    String? depositType,
    double? depositAmount,
  }) async {
    await ref.read(settingsServiceProvider).updateDepositConfig(
          depositType: depositType,
          depositAmount: depositAmount,
        );
  }

  Future<void> resetToDefaults() async {
    const defaultSettings = ShopSettings();

    final updates = <String, dynamic>{
      'settings.shopName': defaultSettings.shopName,
      'settings.logoPath': defaultSettings.logoPath,
      'settings.accentColor': defaultSettings.accentColor,
      'settings.timezone': defaultSettings.timezone,
      'settings.replyToEmail': null,
      'settings.depositType': defaultSettings.depositType,
      'settings.depositAmount': defaultSettings.depositAmount,
      'settings.tattooPerHour': defaultSettings.tattooPerHour,
      'settings.piercingSingle': defaultSettings.piercingSingle,
      'settings.piercingMulti': defaultSettings.piercingMulti,
      'settings.shopMinimumRate': defaultSettings.shopMinimumRate,
      'settings.taxRate': defaultSettings.taxRate,
    };

    await ref.read(settingsServiceProvider).resetToDefaults(updates);
  }
}

@riverpod
LocalSettingsService localSettingsService(Ref ref) {
  return LocalSettingsService(ref);
}

class LocalSettingsService {
  final Ref _ref;
  LocalSettingsService(this._ref);

  Future<void> updateShopProfile({
    String? shopName,
    String? logoPath,
    String? accentColor,
    String? timezone,
    String? replyToEmail,
  }) async {
    await _ref
        .read(shopSettingsProvider.notifier)
        .updateShopProfile(
          shopName: shopName,
          logoPath: logoPath,
          accentColor: accentColor,
          timezone: timezone,
          replyToEmail: replyToEmail,
        );
  }

  Future<void> updatePricing({
    double? tattooPerHour,
    double? piercingSingle,
    double? piercingMulti,
    double? shopMinimumRate,
    double? taxRate,
  }) async {
    await _ref
        .read(shopSettingsProvider.notifier)
        .updatePricing(
          tattooPerHour: tattooPerHour,
          piercingSingle: piercingSingle,
          piercingMulti: piercingMulti,
          shopMinimumRate: shopMinimumRate,
          taxRate: taxRate,
        );
  }

  Future<void> updateDepositConfig({
    String? depositType,
    double? depositAmount,
  }) async {
    await _ref
        .read(shopSettingsProvider.notifier)
        .updateDepositConfig(
          depositType: depositType,
          depositAmount: depositAmount,
        );
  }

  Future<void> resetToDefaults() async {
    await _ref.read(shopSettingsProvider.notifier).resetToDefaults();
  }
}
