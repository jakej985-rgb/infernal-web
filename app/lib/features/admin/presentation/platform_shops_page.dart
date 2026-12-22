import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/domain/enums.dart';
import '../../../shared/presentation/widgets/neon_plate.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/domain/auth_state.dart';
import '../data/platform_admin_providers.dart';

/// Existing shops for platform admins (role su). New and pending shop requests
/// stay on the separate Shop Requests page.
class PlatformShopsPage extends ConsumerStatefulWidget {
  const PlatformShopsPage({super.key});

  @override
  ConsumerState<PlatformShopsPage> createState() => _PlatformShopsPageState();
}

class _PlatformShopsPageState extends ConsumerState<PlatformShopsPage> {
  Future<void> _refresh() async {
    ref.invalidate(platformShopsProvider);
    try {
      await ref.read(platformShopsProvider.future);
    } catch (_) {
      // The provider keeps its error state and the page shows it with RETRY.
    }
  }

  Future<void> _editShop(PlatformShop shop) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _ShopEditorDialog(shop: shop),
    );
    if (saved != true || !mounted) return;
    await _refresh();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Shop updated.'),
        backgroundColor: InfernalColors.success,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authServiceProvider).value;
    final isPlatformAdmin = authState?.maybeWhen(
          authenticated: (user) => user.role == UserRole.su,
          orElse: () => false,
        ) ??
        false;

    if (!isPlatformAdmin) {
      return const Scaffold(
        backgroundColor: InfernalColors.background,
        body: Center(
          child: Text(
            'ACCESS DENIED: PLATFORM ADMIN ONLY',
            style: TextStyle(color: InfernalColors.error, letterSpacing: 2),
          ),
        ),
      );
    }

    final shopsAsync = ref.watch(platformShopsProvider);
    final isNarrow = MediaQuery.sizeOf(context).width < 800;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: const Text('SHOPS'),
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
        centerTitle: true,
        leading: isNarrow
            ? IconButton(
                tooltip: 'Open navigation menu',
                icon: const Icon(Icons.menu),
                onPressed: () => Scaffold.of(context).openDrawer(),
              )
            : null,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _refresh,
          ),
        ],
      ),
      body: shopsAsync.when(
        data: (shops) {
          if (shops.isEmpty) {
            return const Center(
              child: Text(
                'No shops found.',
                style: TextStyle(color: InfernalColors.textMuted),
              ),
            );
          }

          return RefreshIndicator(
            color: InfernalColors.blood,
            backgroundColor: InfernalColors.surface,
            onRefresh: _refresh,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(InfernalSpacing.md),
              itemCount: shops.length + 1,
              separatorBuilder: (_, _) =>
                  const SizedBox(height: InfernalSpacing.sm),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(
                      bottom: InfernalSpacing.xs,
                    ),
                    child: Text(
                      shops.length == 1
                          ? '1 existing shop · tap to view or edit'
                          : '${shops.length} existing shops · tap to view or edit',
                      style: const TextStyle(
                        color: InfernalColors.textMuted,
                        fontSize: 12,
                        letterSpacing: 0.5,
                      ),
                    ),
                  );
                }
                final shop = shops[index - 1];
                return _ShopCard(
                  shop: shop,
                  onTap: () => _editShop(shop),
                );
              },
            ),
          );
        },
        loading: () => const Center(
          child: CircularProgressIndicator(color: InfernalColors.blood),
        ),
        error: (error, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(InfernalSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Could not load shops: $error',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: InfernalColors.error),
                ),
                const SizedBox(height: InfernalSpacing.md),
                ElevatedButton(
                  onPressed: _refresh,
                  child: const Text('RETRY'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ShopCard extends StatelessWidget {
  const _ShopCard({required this.shop, required this.onTap});

  final PlatformShop shop;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final created = shop.createdAt;
    return NeonPlate(
      color: InfernalColors.blood,
      onTap: onTap,
      padding: const EdgeInsets.all(InfernalSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.storefront_outlined,
            color: InfernalColors.blood,
            size: InfernalIconSize.md,
          ),
          const SizedBox(width: InfernalSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  shop.name.isEmpty ? shop.id : shop.name,
                  style: const TextStyle(
                    color: InfernalColors.textPrimary,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: InfernalSpacing.xs),
                Text(
                  'Shop ID: ${shop.id}',
                  style: const TextStyle(
                    color: InfernalColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
                if (created != null)
                  Text(
                    'Created ${DateFormat('MMM d, yyyy').format(created)}',
                    style: const TextStyle(
                      color: InfernalColors.textMuted,
                      fontSize: 12,
                    ),
                  ),
                const SizedBox(height: InfernalSpacing.sm),
                const Text(
                  'VIEW / EDIT SHOP',
                  style: TextStyle(
                    color: InfernalColors.gold,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: InfernalSpacing.sm),
          const Icon(
            Icons.edit_outlined,
            color: InfernalColors.textMuted,
            size: 20,
          ),
        ],
      ),
    );
  }
}

class _ShopEditorDialog extends ConsumerStatefulWidget {
  const _ShopEditorDialog({required this.shop});

  final PlatformShop shop;

  @override
  ConsumerState<_ShopEditorDialog> createState() => _ShopEditorDialogState();
}

class _ShopEditorDialogState extends ConsumerState<_ShopEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  final _orgNameCtrl = TextEditingController();
  final _profileNameCtrl = TextEditingController();
  final _accentCtrl = TextEditingController();
  final _depositAmountCtrl = TextEditingController();
  final _tattooCtrl = TextEditingController();
  final _piercingSingleCtrl = TextEditingController();
  final _piercingMultiCtrl = TextEditingController();
  final _minimumCtrl = TextEditingController();
  final _taxCtrl = TextEditingController();
  String _depositType = 'percentage';
  bool _loading = true;
  bool _saving = false;
  String? _loadError;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    _orgNameCtrl.text = widget.shop.name;
    _loadSettings();
  }

  @override
  void dispose() {
    _orgNameCtrl.dispose();
    _profileNameCtrl.dispose();
    _accentCtrl.dispose();
    _depositAmountCtrl.dispose();
    _tattooCtrl.dispose();
    _piercingSingleCtrl.dispose();
    _piercingMultiCtrl.dispose();
    _minimumCtrl.dispose();
    _taxCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final settings =
          await ref.read(platformShopActionsProvider).fetchSettings(widget.shop.id);
      if (!mounted) return;
      setState(() {
        _profileNameCtrl.text = settings.shopName;
        _accentCtrl.text = settings.accentColor;
        _depositType = settings.depositType;
        _depositAmountCtrl.text = _formatNumber(settings.depositAmount);
        _tattooCtrl.text = _formatNumber(settings.tattooPerHour);
        _piercingSingleCtrl.text = _formatNumber(settings.piercingSingle);
        _piercingMultiCtrl.text = _formatNumber(settings.piercingMulti);
        _minimumCtrl.text = _formatNumber(settings.shopMinimumRate);
        _taxCtrl.text = _formatNumber(settings.taxRate);
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = _cleanError(error);
      });
    }
  }

  String _cleanError(Object error) =>
      error.toString().replaceFirst('Exception: ', '');

  String _formatNumber(double value) =>
      value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toString();

  String? _validateRequired(String? value, String label) {
    if ((value ?? '').trim().isEmpty) return '$label required';
    return null;
  }

  String? _validateNumber(
    String? value,
    String label, {
    double? max,
  }) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return '$label required';
    final parsed = double.tryParse(text);
    if (parsed == null) return 'Enter a valid number';
    if (parsed < 0) return 'Must be 0 or more';
    if (max != null && parsed > max) return 'Enter a value from 0 to $max';
    return null;
  }

  Future<void> _save() async {
    if (_saving || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final settings = PlatformShopSettings(
        shopName: _profileNameCtrl.text.trim(),
        accentColor: _accentCtrl.text.trim(),
        depositType: _depositType,
        depositAmount: double.parse(_depositAmountCtrl.text.trim()),
        tattooPerHour: double.parse(_tattooCtrl.text.trim()),
        piercingSingle: double.parse(_piercingSingleCtrl.text.trim()),
        piercingMulti: double.parse(_piercingMultiCtrl.text.trim()),
        shopMinimumRate: double.parse(_minimumCtrl.text.trim()),
        taxRate: double.parse(_taxCtrl.text.trim()),
      );
      await ref.read(platformShopActionsProvider).saveShop(
            shopId: widget.shop.id,
            organizationName: _orgNameCtrl.text.trim(),
            settings: settings,
          );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = _cleanError(error);
        });
      }
    }
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: InfernalSpacing.sm),
      child: Text(
        text,
        style: const TextStyle(
          color: InfernalColors.gold,
          fontSize: 11,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.5,
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    TextInputType? keyboardType,
    String? helperText,
    String? Function(String?)? validator,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: InfernalSpacing.md),
      child: TextFormField(
        controller: controller,
        keyboardType: keyboardType,
        style: const TextStyle(color: InfernalColors.textPrimary),
        decoration: InputDecoration(
          labelText: label,
          helperText: helperText,
        ),
        validator: validator ??
            (value) => _validateRequired(value, label.toLowerCase()),
      ),
    );
  }

  Widget _numberField(
    TextEditingController controller,
    String label, {
    String? helperText,
    double? max,
  }) {
    return _field(
      controller,
      label,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      helperText: helperText,
      validator: (value) => _validateNumber(value, label.toLowerCase(), max: max),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canSave = !_loading && _loadError == null;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        backgroundColor: InfernalColors.surface,
        title: const Text(
          'EDIT SHOP',
          style: TextStyle(letterSpacing: 2, fontWeight: FontWeight.bold),
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: _loading
                ? const Padding(
                    padding: EdgeInsets.all(InfernalSpacing.lg),
                    child: Center(
                      child: CircularProgressIndicator(
                        color: InfernalColors.blood,
                      ),
                    ),
                  )
                : _loadError != null
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Could not load shop settings: $_loadError',
                            style: const TextStyle(
                              color: InfernalColors.error,
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: InfernalSpacing.md),
                          ElevatedButton(
                            onPressed: _loadSettings,
                            child: const Text('RETRY'),
                          ),
                        ],
                      )
                    : Form(
                        key: _formKey,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Shop ID',
                              style: const TextStyle(
                                color: InfernalColors.textMuted,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1,
                              ),
                            ),
                            const SizedBox(height: 2),
                            SelectableText(
                              widget.shop.id,
                              style: const TextStyle(
                                color: InfernalColors.textSecondary,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: InfernalSpacing.md),
                            _sectionTitle('SHOP DETAILS'),
                            _field(
                              _orgNameCtrl,
                              'Shop Name',
                              validator: (value) =>
                                  _validateRequired(value, 'shop name'),
                            ),
                            _field(
                              _profileNameCtrl,
                              'Shop Profile Name',
                              helperText: 'Name shown inside the shop app.',
                              validator: (value) => null,
                            ),
                            _sectionTitle('SHOP PROFILE'),
                            _field(
                              _accentCtrl,
                              'Accent Color (hex)',
                              helperText: 'Example: #FF0000',
                              validator: (value) => null,
                            ),
                            DropdownButtonFormField<String>(
                              initialValue: _depositType,
                              dropdownColor: InfernalColors.surface,
                              decoration: const InputDecoration(
                                labelText: 'Deposit Type',
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'percentage',
                                  child: Text(
                                    'Percentage (%)',
                                    style: TextStyle(
                                      color: InfernalColors.textPrimary,
                                    ),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'fixed',
                                  child: Text(
                                    'Fixed Amount (\$)',
                                    style: TextStyle(
                                      color: InfernalColors.textPrimary,
                                    ),
                                  ),
                                ),
                              ],
                              onChanged: (value) {
                                if (value != null) {
                                  setState(() => _depositType = value);
                                }
                              },
                            ),
                            const SizedBox(height: InfernalSpacing.md),
                            _numberField(
                              _depositAmountCtrl,
                              'Deposit Amount',
                            ),
                            _sectionTitle('PRICING'),
                            _numberField(
                              _tattooCtrl,
                              'Tattoo Hourly Rate',
                            ),
                            _numberField(
                              _piercingSingleCtrl,
                              'Piercing (Single)',
                            ),
                            _numberField(
                              _piercingMultiCtrl,
                              'Piercing (Multiple)',
                            ),
                            _numberField(
                              _minimumCtrl,
                              'Shop Minimum',
                            ),
                            _numberField(
                              _taxCtrl,
                              'Tax Rate',
                              helperText: 'Decimal rate. Example: 0.08 for 8%.',
                              max: 1,
                            ),
                            if (_saveError != null)
                              Text(
                                _saveError!,
                                style: const TextStyle(
                                  color: InfernalColors.error,
                                  fontSize: 13,
                                ),
                              ),
                          ],
                        ),
                      ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context, false),
            child: const Text('CLOSE'),
          ),
          if (canSave)
            ElevatedButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('SAVE SHOP'),
            ),
        ],
      ),
    );
  }
}
