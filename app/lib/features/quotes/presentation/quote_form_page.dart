import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import '../../../app/theme/tokens.dart';
import '../../../../shared/domain/client.dart';
import '../../../../shared/domain/quote.dart';
import '../../auth/domain/auth_service.dart';
import '../../clients/data/clients_provider.dart';
import '../../settings/data/settings_provider.dart';
import '../../spots/data/spots_provider.dart';
import '../data/quotes_provider.dart';
import 'controllers/quote_controller.dart';
import '../../../../shared/presentation/labels/infernal_labels.dart';
import '../../appointments/presentation/widgets/client_selection_modal.dart';
import '../../../shared/util/error_message_helper.dart';

enum QuotePricingMode { tattooHourly, piercing, flatRate }

QuotePricingMode detectQuotePricingMode(Quote quote) {
  if (quote.width <= 0 && quote.height <= 0) {
    if (quote.style.toLowerCase().contains('pierc')) {
      return QuotePricingMode.piercing;
    }
    return QuotePricingMode.flatRate;
  }
  return QuotePricingMode.tattooHourly;
}

double calculateRecommendedDeposit(double basePrice, ShopSettings settings) {
  if (basePrice <= 0) return 0;
  if (settings.depositType == 'fixed') {
    return settings.depositAmount;
  }
  return basePrice * (settings.depositAmount / 100.0);
}

({
  double hoursLow,
  double hoursHigh,
  double priceLow,
  double priceHigh,
  double deposit,
}) calculateTattooHourlyQuote({
  required double width,
  required double height,
  required double averageComplexity,
  required ShopSettings settings,
}) {
  final area = width * height;
  if (area <= 0) {
    return (hoursLow: 0, hoursHigh: 0, priceLow: 0, priceHigh: 0, deposit: 0);
  }
  final hoursBase = area * 0.15;
  final hoursLow = (hoursBase * (averageComplexity / 3.0)).clamp(1.0, 40.0);
  final hoursHigh = (hoursLow * 1.3).clamp(1.0, 50.0);
  final multiplier = 1 + averageComplexity * 0.1;
  final rate = settings.tattooPerHour > 0 ? settings.tattooPerHour : 150.0;
  final floor = settings.shopMinimumRate > 0 ? settings.shopMinimumRate : 0.0;
  final rawLow = hoursLow * rate * multiplier;
  final rawHigh = hoursHigh * rate * multiplier;
  final priceLow = rawLow < floor ? floor : rawLow;
  final priceHigh = rawHigh < priceLow ? priceLow : rawHigh;
  final deposit = calculateRecommendedDeposit(priceLow, settings);
  return (
    hoursLow: hoursLow,
    hoursHigh: hoursHigh,
    priceLow: priceLow,
    priceHigh: priceHigh,
    deposit: deposit,
  );
}

class QuoteFormPage extends ConsumerStatefulWidget {
  final String? quoteId;
  final String? inquiryId;
  final String? initialClientId;

  const QuoteFormPage({
    super.key,
    this.quoteId,
    this.inquiryId,
    this.initialClientId,
  });

  @override
  ConsumerState<QuoteFormPage> createState() => _QuoteFormPageState();
}

class _QuoteFormPageState extends ConsumerState<QuoteFormPage> {
  final _formKey = GlobalKey<FormState>();
  bool _isInit = true;
  bool _isLoading = false;
  bool _isUpdatingDerivedFields = false;

  // Fields
  Client? _selectedClient;
  QuotePricingMode _mode = QuotePricingMode.tattooHourly;
  final _placementCtrl = TextEditingController();
  final _styleCtrl = TextEditingController();
  final _widthCtrl = TextEditingController();
  final _heightCtrl = TextEditingController();
  final _flatPriceCtrl = TextEditingController();

  bool _isCoverUp = false;
  String _depositStatus = 'pending';
  double _depositAmountPaid = 0.0;
  String? _sourceInquiryId;

  // Complexity (1-5)
  double _coverage = 3;
  double _lineWork = 3;
  double _shading = 3;
  double _color = 3;
  double _difficulty = 3;

  // Estimates
  final _hoursLowCtrl = TextEditingController();
  final _hoursHighCtrl = TextEditingController();
  final _priceLowCtrl = TextEditingController();
  final _priceHighCtrl = TextEditingController();
  final _depositCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _widthCtrl.addListener(_updateEstimates);
    _heightCtrl.addListener(_updateEstimates);
    _flatPriceCtrl.addListener(_syncFlatPriceFields);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isInit) {
      _initData();
      _isInit = false;
    }
  }

  @override
  void dispose() {
    _widthCtrl.removeListener(_updateEstimates);
    _heightCtrl.removeListener(_updateEstimates);
    _flatPriceCtrl.removeListener(_syncFlatPriceFields);
    _placementCtrl.dispose();
    _styleCtrl.dispose();
    _widthCtrl.dispose();
    _heightCtrl.dispose();
    _flatPriceCtrl.dispose();
    _hoursLowCtrl.dispose();
    _hoursHighCtrl.dispose();
    _priceLowCtrl.dispose();
    _priceHighCtrl.dispose();
    _depositCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  void _syncFlatPriceFields() {
    if (_isUpdatingDerivedFields || _mode != QuotePricingMode.flatRate) return;
    final flat = double.tryParse(_flatPriceCtrl.text.trim()) ?? 0;
    final settings = ref.read(shopSettingsProvider);
    final priceStr = flat > 0 ? flat.toStringAsFixed(0) : '';
    final depositStr = flat > 0
        ? calculateRecommendedDeposit(flat, settings).toStringAsFixed(0)
        : '';
    _isUpdatingDerivedFields = true;
    _priceLowCtrl.text = priceStr;
    _priceHighCtrl.text = priceStr;
    _depositCtrl.text = depositStr;
    _isUpdatingDerivedFields = false;
  }

  void _updateEstimates() {
    if (_mode != QuotePricingMode.tattooHourly) return;
    final width = double.tryParse(_widthCtrl.text) ?? 0.0;
    final height = double.tryParse(_heightCtrl.text) ?? 0.0;
    if (width * height == 0.0) return;

    final averageComplexity =
        (_coverage + _lineWork + _shading + _color + _difficulty) / 5.0;
    final settings = ref.read(shopSettingsProvider);
    final calc = calculateTattooHourlyQuote(
      width: width,
      height: height,
      averageComplexity: averageComplexity,
      settings: settings,
    );

    final hoursLowStr = calc.hoursLow.toStringAsFixed(1);
    final hoursHighStr = calc.hoursHigh.toStringAsFixed(1);
    final priceLowStr = calc.priceLow.toStringAsFixed(0);
    final priceHighStr = calc.priceHigh.toStringAsFixed(0);
    final depositStr = calc.deposit.toStringAsFixed(0);

    if (_hoursLowCtrl.text != hoursLowStr) _hoursLowCtrl.text = hoursLowStr;
    if (_hoursHighCtrl.text != hoursHighStr) _hoursHighCtrl.text = hoursHighStr;
    if (_priceLowCtrl.text != priceLowStr) _priceLowCtrl.text = priceLowStr;
    if (_priceHighCtrl.text != priceHighStr) _priceHighCtrl.text = priceHighStr;
    if (_depositCtrl.text != depositStr) _depositCtrl.text = depositStr;
  }

  void _applyMode(QuotePricingMode nextMode) {
    final settings = ref.read(shopSettingsProvider);
    setState(() {
      _mode = nextMode;
      if (nextMode == QuotePricingMode.piercing) {
        _widthCtrl.text = '0';
        _heightCtrl.text = '0';
        _isCoverUp = false;
        if (_styleCtrl.text.trim().isEmpty ||
            _styleCtrl.text.trim() == 'Flash') {
          _styleCtrl.text = 'Piercing';
        }
        _hoursLowCtrl.text = '0.5';
        _hoursHighCtrl.text = '0.5';
        if ((double.tryParse(_priceLowCtrl.text) ?? 0) <= 0) {
          _applyPiercingPreset(settings.piercingSingle);
        }
      } else if (nextMode == QuotePricingMode.flatRate) {
        _widthCtrl.text = '0';
        _heightCtrl.text = '0';
        _isCoverUp = false;
        if (_styleCtrl.text.trim().isEmpty ||
            _styleCtrl.text.trim() == 'Piercing') {
          _styleCtrl.text = 'Flash';
        }
        if (_flatPriceCtrl.text.trim().isEmpty &&
            _priceLowCtrl.text.trim().isNotEmpty) {
          _isUpdatingDerivedFields = true;
          _flatPriceCtrl.text = _priceLowCtrl.text.trim();
          _isUpdatingDerivedFields = false;
        }
        _syncFlatPriceFields();
      } else {
        if (_styleCtrl.text.trim() == 'Piercing' ||
            _styleCtrl.text.trim() == 'Flash') {
          _styleCtrl.text = '';
        }
        _updateEstimates();
      }
    });
  }

  void _applyPiercingPreset(double price) {
    final settings = ref.read(shopSettingsProvider);
    final priceStr = price.toStringAsFixed(0);
    final depositStr =
        calculateRecommendedDeposit(price, settings).toStringAsFixed(0);
    _hoursLowCtrl.text = '0.5';
    _hoursHighCtrl.text = '0.5';
    _priceLowCtrl.text = priceStr;
    _priceHighCtrl.text = priceStr;
    _depositCtrl.text = depositStr;
  }

  Future<void> _initData() async {
    if (widget.quoteId != null) {
      final id = int.tryParse(widget.quoteId!);
      if (id != null) {
        final quote = await ref.read(quoteDetailProvider(id).future);
        if (!mounted) return;

        if (quote != null) {
          final detectedMode = detectQuotePricingMode(quote);
          setState(() {
            _mode = detectedMode;
            _placementCtrl.text = quote.placement;
            _styleCtrl.text = quote.style;
            _isCoverUp = quote.isCoverUp;
            _widthCtrl.text = quote.width.toString();
            _heightCtrl.text = quote.height.toString();
            _coverage = quote.coverageLevel.toDouble().clamp(1, 5);
            _lineWork = quote.lineComplexity.toDouble().clamp(1, 5);
            _shading = quote.shadingComplexity.toDouble().clamp(1, 5);
            _color = quote.colorComplexity.toDouble().clamp(1, 5);
            _difficulty = quote.difficulty.toDouble().clamp(1, 5);

            _hoursLowCtrl.text = quote.estimatedHoursLow.toString();
            _hoursHighCtrl.text = quote.estimatedHoursHigh.toString();
            _priceLowCtrl.text = quote.priceLow.toString();
            _priceHighCtrl.text = quote.priceHigh.toString();
            if (detectedMode == QuotePricingMode.flatRate) {
              _isUpdatingDerivedFields = true;
              _flatPriceCtrl.text = quote.priceLow.toStringAsFixed(0);
              _isUpdatingDerivedFields = false;
            }
            _depositCtrl.text = quote.recommendedDeposit.toString();
            _depositStatus = quote.depositStatus;
            _depositAmountPaid = quote.depositAmountPaid;
            _notesCtrl.text = quote.notes ?? '';
          });
          await _loadClient(quote.clientId);
        }
      }
      return;
    }

    if (widget.inquiryId != null && widget.inquiryId!.trim().isNotEmpty) {
      final targetId = widget.inquiryId!.trim();
      final inquiries = await ref.read(spotInquiriesProvider.future);
      if (!mounted) return;
      final matches = inquiries.where((item) => item.id == targetId);
      if (matches.isEmpty) return;
      final inquiry = matches.first;
      final notes = <String>[
        'Inquiry from ${inquiry.clientName} (${inquiry.clientEmail})',
        if (inquiry.clientPhone != null) 'Phone: ${inquiry.clientPhone}',
        if (inquiry.sizeEstimate != null) 'Size: ${inquiry.sizeEstimate}',
        if (inquiry.budgetRange != null) 'Budget: ${inquiry.budgetRange}',
        if (inquiry.preferredDates != null) 'Dates: ${inquiry.preferredDates}',
        inquiry.description,
      ];
      setState(() {
        _sourceInquiryId = inquiry.id;
        _placementCtrl.text = inquiry.placement;
        _styleCtrl.text = inquiry.style ?? '';
        _notesCtrl.text = notes.join('\n');
      });
      return;
    }

    if (widget.initialClientId != null) {
      final cId = int.tryParse(widget.initialClientId!);
      await _loadClient(cId);
    }
  }

  Future<void> _loadClient(int? clientId) async {
    if (clientId == null) return;
    final client = await ref.read(clientServiceProvider).getClientById(clientId);
    if (!mounted || client == null) return;
    setState(() => _selectedClient = client);
  }

  Future<void> _selectClient() async {
    final result = await showModalBottomSheet<Client>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.9,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (_, _) => ClientSelectionModal(),
      ),
    );

    if (result != null) {
      setState(() => _selectedClient = result);
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isLoading = true);
    try {
      final authState = ref.read(authServiceProvider);
      final user = authState.value?.maybeWhen(
        authenticated: (u) => u,
        orElse: () => null,
      );
      if (user == null) {
        throw StateError('You must be signed in to save a quote.');
      }

      final settings = ref.read(shopSettingsProvider);
      final isFlatOrPiercing = _mode != QuotePricingMode.tattooHourly;
      final parsedLow = double.tryParse(_priceLowCtrl.text) ?? 0;
      final parsedHigh = double.tryParse(_priceHighCtrl.text) ?? parsedLow;
      final flatValue = double.tryParse(_flatPriceCtrl.text) ?? parsedLow;
      final priceLow =
          _mode == QuotePricingMode.flatRate ? flatValue : parsedLow;
      final priceHigh = _mode == QuotePricingMode.flatRate
          ? flatValue
          : (parsedHigh < parsedLow ? parsedLow : parsedHigh);

      if (priceLow <= 0 && priceHigh <= 0) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Enter a price greater than \$0 before saving.'),
          ),
        );
        return;
      }

      final q = Quote(
        id: widget.quoteId == null ? 0 : int.parse(widget.quoteId!),
        clientId: _selectedClient?.id,
        artistId: widget.quoteId == null ? 0 : user.id,
        placement: _placementCtrl.text,
        style: _styleCtrl.text,
        isCoverUp: isFlatOrPiercing ? false : _isCoverUp,
        width: isFlatOrPiercing ? 0 : (double.tryParse(_widthCtrl.text) ?? 0),
        height: isFlatOrPiercing ? 0 : (double.tryParse(_heightCtrl.text) ?? 0),
        coverageLevel: _coverage.toInt(),
        lineComplexity: _lineWork.toInt(),
        shadingComplexity: _shading.toInt(),
        colorComplexity: _color.toInt(),
        difficulty: _difficulty.toInt(),
        estimatedHoursLow: _mode == QuotePricingMode.piercing
            ? 0.5
            : (double.tryParse(_hoursLowCtrl.text) ?? 0),
        estimatedHoursHigh: _mode == QuotePricingMode.piercing
            ? 0.5
            : (double.tryParse(_hoursHighCtrl.text) ?? 0),
        priceLow: priceLow,
        priceHigh: priceHigh,
        shopMinimum: settings.shopMinimumRate,
        recommendedDeposit: double.tryParse(_depositCtrl.text) ?? 0,
        confidenceScore: 0.8,
        similarJobsCount: 0,
        notes: _notesCtrl.text,
        photoPath: null,
        depositStatus: _depositStatus,
        depositAmountPaid: _depositAmountPaid,
        createdAt: DateTime.now(),
      );

      final controller = ref.read(quoteControllerProvider);
      if (widget.quoteId != null) {
        await controller.updateQuote(q);
      } else {
        final createdQuoteUuid = await controller.createQuote(q);
        if (_sourceInquiryId != null && mounted) {
          try {
            await ref
                .read(spotInquiryActionsProvider)
                .updateStatus(
                  inquiryId: _sourceInquiryId!,
                  status: 'converted',
                  convertedQuoteId: createdQuoteUuid,
                );
            if (mounted) {
              ref.invalidate(spotInquiriesProvider);
            }
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'Quote saved, but could not mark inquiry converted: $e',
                  ),
                ),
              );
            }
          }
        }
      }

      if (!mounted) return;
      context.pop();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: ${friendlyErrorMessage(e)}')));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final useInfernal = ref.watch(labelModeProvider);
    final customLabels = ref.watch(orgLabelsProvider).value;
    final settings = ref.watch(shopSettingsProvider);
    final isTattooMode = _mode == QuotePricingMode.tattooHourly;
    final isPiercingMode = _mode == QuotePricingMode.piercing;
    final isFlatMode = _mode == QuotePricingMode.flatRate;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(
          widget.quoteId == null
              ? (useInfernal == kLabelModeInfernal
                    ? 'New Blood Pact'
                    : useInfernal == kLabelModeStudio
                        ? 'New Stencil'
                        : 'New Estimate')
              : (useInfernal == kLabelModeInfernal
                    ? 'Edit Blood Pact'
                    : useInfernal == kLabelModeStudio
                        ? 'Edit Stencil'
                        : 'Edit Estimate'),
        ),
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
        actions: [
          IconButton(
            icon: _isLoading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check),
            onPressed: _isLoading ? null : _save,
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(InfernalSpacing.md),
          children: [
            // Mode selector
            SegmentedButton<QuotePricingMode>(
              key: const ValueKey('quote-mode-selector'),
              segments: const [
                ButtonSegment(
                  value: QuotePricingMode.tattooHourly,
                  label: Text('Tattoo (Hourly)'),
                ),
                ButtonSegment(
                  value: QuotePricingMode.piercing,
                  label: Text('Piercing'),
                ),
                ButtonSegment(
                  value: QuotePricingMode.flatRate,
                  label: Text('Flash / Flat Rate'),
                ),
              ],
              selected: {_mode},
              onSelectionChanged: (selection) {
                if (selection.isNotEmpty) {
                  _applyMode(selection.first);
                }
              },
            ),
            const SizedBox(height: InfernalSpacing.lg),

            // Client
            InkWell(
              onTap: _selectClient,
              borderRadius: BorderRadius.circular(InfernalRadius.md),
              child: Container(
                padding: const EdgeInsets.all(InfernalSpacing.md),
                decoration: BoxDecoration(
                  color: InfernalColors.surface,
                  border: Border.all(color: InfernalColors.border),
                  borderRadius: BorderRadius.circular(InfernalRadius.md),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.person,
                      color: InfernalColors.textSecondary,
                    ),
                    const SizedBox(width: InfernalSpacing.md),
                    Text(
                      _selectedClient?.fullName ??
                          (_isLoading ||
                                  (widget.quoteId != null &&
                                      _selectedClient == null)
                              ? '${AppLabels.client(useInfernal, customLabels)} (Tap to Select)'
                              : 'Select ${AppLabels.client(useInfernal, customLabels)}'),
                      style: TextStyle(
                        color: _selectedClient != null
                            ? InfernalColors.textPrimary
                            : InfernalColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: InfernalSpacing.lg),

            // Base Info
            Row(
              children: [
                Expanded(
                  child: _buildTextField(
                    _placementCtrl,
                    'Placement',
                    validator: (val) {
                      if ((val ?? '').trim().isEmpty) {
                        return isPiercingMode
                            ? 'Placement required (e.g. Septum, Lobe)'
                            : 'Placement required';
                      }
                      return null;
                    },
                  ),
                ),
                const SizedBox(width: InfernalSpacing.md),
                Expanded(child: _buildTextField(_styleCtrl, 'Style')),
              ],
            ),
            if (isPiercingMode) ...[
              const SizedBox(height: InfernalSpacing.md),
              Wrap(
                spacing: InfernalSpacing.sm,
                runSpacing: InfernalSpacing.sm,
                children: [
                  ActionChip(
                    key: const ValueKey('piercing-single-preset'),
                    label: Text(
                      'Single (\$${settings.piercingSingle.toStringAsFixed(0)})',
                    ),
                    onPressed: () => setState(
                      () => _applyPiercingPreset(settings.piercingSingle),
                    ),
                  ),
                  ActionChip(
                    key: const ValueKey('piercing-multi-preset'),
                    label: Text(
                      'Multiple (\$${settings.piercingMulti.toStringAsFixed(0)})',
                    ),
                    onPressed: () => setState(
                      () => _applyPiercingPreset(settings.piercingMulti),
                    ),
                  ),
                ],
              ),
            ],
            if (isTattooMode) ...[
              const SizedBox(height: InfernalSpacing.md),
              SwitchListTile(
                title: const Text(
                  'Cover-Up?',
                  style: TextStyle(color: InfernalColors.textPrimary),
                ),
                value: _isCoverUp,
                activeThumbColor: InfernalColors.blood,
                onChanged: (v) => setState(() => _isCoverUp = v),
              ),
              const SizedBox(height: InfernalSpacing.md),

              // Dimensions
              Row(
                children: [
                  Expanded(
                    child: _buildTextField(
                      _widthCtrl,
                      'Width (in)',
                      isNumber: true,
                    ),
                  ),
                  const SizedBox(width: InfernalSpacing.md),
                  Expanded(
                    child: _buildTextField(
                      _heightCtrl,
                      'Height (in)',
                      isNumber: true,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: InfernalSpacing.lg),

              // Sliders
              const Text(
                'Complexity Factors (1-5)',
                style: TextStyle(
                  color: InfernalColors.gold,
                  fontWeight: FontWeight.bold,
                ),
              ),
              _buildSlider(
                'Coverage',
                _coverage,
                (v) => setState(() {
                  _coverage = v;
                  _updateEstimates();
                }),
              ),
              _buildSlider(
                'Line Work',
                _lineWork,
                (v) => setState(() {
                  _lineWork = v;
                  _updateEstimates();
                }),
              ),
              _buildSlider(
                'Shading',
                _shading,
                (v) => setState(() {
                  _shading = v;
                  _updateEstimates();
                }),
              ),
              _buildSlider(
                'Color',
                _color,
                (v) => setState(() {
                  _color = v;
                  _updateEstimates();
                }),
              ),
              _buildSlider(
                'Difficulty',
                _difficulty,
                (v) => setState(() {
                  _difficulty = v;
                  _updateEstimates();
                }),
              ),
            ],

            const SizedBox(height: InfernalSpacing.lg),
            const Divider(color: InfernalColors.divider),
            const SizedBox(height: InfernalSpacing.md),

            // Estimates
            Text(
              isFlatMode ? 'Flat Rate Estimate' : 'Estimate (Manual)',
              style: const TextStyle(
                color: InfernalColors.arcane,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: InfernalSpacing.md),
            if (isFlatMode) ...[
              _buildTextField(
                _flatPriceCtrl,
                'Flat Price (\$)',
                isNumber: true,
                validator: _validateNonNegativeNumber,
              ),
              const SizedBox(height: InfernalSpacing.md),
            ],
            if (!isFlatMode) ...[
              Row(
                children: [
                  Expanded(
                    child: _buildTextField(
                      _hoursLowCtrl,
                      'Hours (Low)',
                      isNumber: true,
                      validator: _validateNonNegativeNumber,
                    ),
                  ),
                  const SizedBox(width: InfernalSpacing.md),
                  Expanded(
                    child: _buildTextField(
                      _hoursHighCtrl,
                      'Hours (High)',
                      isNumber: true,
                      validator: _validateNonNegativeNumber,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: InfernalSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: _buildTextField(
                      _priceLowCtrl,
                      'Price (Low) \$',
                      isNumber: true,
                      validator: _validateNonNegativeNumber,
                    ),
                  ),
                  const SizedBox(width: InfernalSpacing.md),
                  Expanded(
                    child: _buildTextField(
                      _priceHighCtrl,
                      'Price (High) \$',
                      isNumber: true,
                      validator: _validateNonNegativeNumber,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: InfernalSpacing.md),
            ],
            _buildTextField(
              _depositCtrl,
              'Recommended Deposit (\$)',
              isNumber: true,
              validator: _validateNonNegativeNumber,
            ),

            const SizedBox(height: InfernalSpacing.lg),
            _buildTextField(_notesCtrl, 'Notes', maxLines: 3),
            const SizedBox(height: InfernalSpacing.xl),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                key: const ValueKey('quote-submit-button'),
                onPressed: _isLoading ? null : _save,
                icon: _isLoading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check),
                label: Text(
                  widget.quoteId == null ? 'CREATE ESTIMATE' : 'SAVE ESTIMATE',
                ),
              ),
            ),
            const SizedBox(height: InfernalSpacing.lg),
          ],
        ),
      ),
    );
  }

  String? _validateNonNegativeNumber(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return null;
    final parsed = double.tryParse(trimmed);
    if (parsed == null || parsed < 0) {
      return 'Enter 0 or more';
    }
    return null;
  }

  Widget _buildTextField(
    TextEditingController ctrl,
    String label, {
    bool isNumber = false,
    int maxLines = 1,
    FormFieldValidator<String>? validator,
  }) {
    return TextFormField(
      controller: ctrl,
      keyboardType: isNumber ? TextInputType.number : TextInputType.text,
      maxLines: maxLines,
      validator: validator,
      style: const TextStyle(color: InfernalColors.textPrimary),
      decoration: InputDecoration(
        labelText: label,
        filled: true,
        fillColor: InfernalColors.surface,
        border: const OutlineInputBorder(),
      ),
    );
  }

  Widget _buildSlider(
    String label,
    double value,
    ValueChanged<double> onChanged,
  ) {
    return Row(
      children: [
        SizedBox(
          width: 80,
          child: Text(
            label,
            style: const TextStyle(color: InfernalColors.textSecondary),
          ),
        ),
        Expanded(
          child: Slider(
            value: value,
            min: 1,
            max: 5,
            divisions: 4,
            activeColor: InfernalColors.blood,
            inactiveColor: InfernalColors.surfaceElevated,
            label: value.toInt().toString(),
            onChanged: onChanged,
          ),
        ),
        Text(
          value.toInt().toString(),
          style: const TextStyle(color: InfernalColors.textPrimary),
        ),
      ],
    );
  }
}
