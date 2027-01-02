import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:infernal_ink_steel/features/auth/domain/auth_state.dart';
import 'package:intl/intl.dart';
import '../../../app/theme/tokens.dart';
import '../../../../shared/cache/id_mapper.dart';
import '../../../../shared/domain/appointment.dart';
import '../../../../shared/domain/client.dart';
import '../../../../shared/domain/enums.dart';
import '../../auth/domain/auth_service.dart';
import '../../clients/data/clients_provider.dart';
import '../../quotes/data/quotes_provider.dart';
import '../data/appointments_provider.dart';
import 'controllers/appointment_controller.dart';
import '../../../../shared/presentation/labels/infernal_labels.dart';
import '../../../../shared/util/error_message_helper.dart';
import 'widgets/client_selection_modal.dart';

int defaultDurationForService(String serviceType) {
  switch (serviceType) {
    case 'Piercing':
    case 'Consultation':
      return 30;
    case 'Touch-up':
      return 60;
    case 'Tattoo':
    default:
      return 120;
  }
}

class AppointmentFormPage extends ConsumerStatefulWidget {
  final String? appointmentId;
  final String? sourceQuoteId;
  final String? initialClientId;

  const AppointmentFormPage({
    super.key,
    this.appointmentId,
    this.sourceQuoteId,
    this.initialClientId,
  });

  @override
  ConsumerState<AppointmentFormPage> createState() =>
      _AppointmentFormPageState();
}

class _AppointmentFormPageState extends ConsumerState<AppointmentFormPage> {
  final _formKey = GlobalKey<FormState>();

  // State
  bool _isInit = true;
  bool _isLoading = false;

  // Fields
  Client? _selectedClient;
  DateTime _date = DateTime.now();
  TimeOfDay _time = const TimeOfDay(hour: 12, minute: 00);
  String _serviceType = 'Tattoo';
  String _status = 'Scheduled';
  String _depositStatus = DepositStatus.none.dbValue;
  String? _sourceQuoteUuid;
  int? _sourceQuoteIntId;

  bool _durationManuallyEdited = false;
  bool _isSettingDurationProgrammatically = false;
  final _durationCtrl = TextEditingController(text: '120');
  final _depositAmountCtrl = TextEditingController(text: '0');
  final _notesCtrl = TextEditingController();

  final List<String> _serviceTypes = [
    'Tattoo',
    'Piercing',
    'Consultation',
    'Touch-up',
  ];
  final List<String> _statuses = [
    'Scheduled',
    'In Progress',
    'Completed',
    'Cancelled',
    'No Show',
  ];

  @override
  void initState() {
    super.initState();
    _durationCtrl.addListener(_onDurationChanged);
  }

  void _onDurationChanged() {
    if (!_isSettingDurationProgrammatically) {
      _durationManuallyEdited = true;
    }
  }

  void _setDurationText(String value) {
    _isSettingDurationProgrammatically = true;
    _durationCtrl.text = value;
    _isSettingDurationProgrammatically = false;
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
    _durationCtrl.removeListener(_onDurationChanged);
    _durationCtrl.dispose();
    _depositAmountCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _initData() async {
    if (widget.appointmentId != null) {
      final id = int.tryParse(widget.appointmentId!);
      if (id != null) {
        ref.read(appointmentDetailProvider(id));
        final apt = await ref.read(appointmentDetailProvider(id).future);

        if (apt != null && mounted) {
          final loadedClient = await ref
              .read(clientServiceProvider)
              .getClientById(apt.clientId);
          if (!mounted) return;
          setState(() {
            _date = apt.dateTime;
            _time = TimeOfDay.fromDateTime(apt.dateTime);
            _serviceType = apt.serviceType;
            _status = apt.status;
            _depositStatus = DepositStatus.parse(apt.depositStatus).dbValue;
            _depositAmountCtrl.text = apt.depositAmount > 0
                ? apt.depositAmount.toStringAsFixed(0)
                : '0';
            _sourceQuoteUuid = apt.sourceQuoteUuid;
            _setDurationText(apt.durationMinutes.toString());
            _durationManuallyEdited = true;
            _notesCtrl.text = apt.notes ?? '';

            _selectedClient = loadedClient ??
                Client(
                  id: apt.clientId,
                  firstName: apt.clientName,
                  lastName: '',
                  middleName: '',
                  phone: '',
                  email: '',
                  notes: '',
                  visits: 0,
                  photoPath: '',
                  status: ClientStatus.bound,
                  createdAt: DateTime.now(),
                  lastModifiedUtc: DateTime.now(),
                  lastModifiedBy: '',
                  isDeleted: false,
                  syncId: '',
                );
          });
        }
      }
      return;
    }

    if (widget.sourceQuoteId != null) {
      final qId = int.tryParse(widget.sourceQuoteId!);
      if (qId == null) return;
      final quote = await ref.read(quoteDetailProvider(qId).future);
      if (quote == null || !mounted) return;

      Client? matchedClient;
      if (quote.clientId != null) {
        matchedClient = await ref
            .read(clientServiceProvider)
            .getClientById(quote.clientId!);
      }

      final estimatedMinutes = (quote.estimatedHoursLow * 60).round();
      final durationMinutes = estimatedMinutes >= 30 ? estimatedMinutes : 60;
      final summaryParts = <String>[
        if (quote.placement.trim().isNotEmpty) 'Placement: ${quote.placement}',
        if (quote.style.trim().isNotEmpty) 'Style: ${quote.style}',
        if (quote.width > 0 || quote.height > 0)
          'Size: ${quote.width}" x ${quote.height}"',
        if (quote.isCoverUp) 'Cover-up: Yes',
        if (quote.priceHigh > 0)
          'Quote: \$${quote.priceLow.toStringAsFixed(0)}'
              ' - \$${quote.priceHigh.toStringAsFixed(0)}',
        if ((quote.notes ?? '').trim().isNotEmpty) quote.notes!.trim(),
      ];

      if (!mounted) return;
      final mapper = ref.read(idMapperProvider);
      setState(() {
        _sourceQuoteIntId = qId;
        _sourceQuoteUuid = mapper.getUuid('quote', qId);
        _selectedClient = matchedClient;
        _serviceType = quote.style.toLowerCase().contains('pierc')
            ? 'Piercing'
            : 'Tattoo';
        _setDurationText(durationMinutes.toString());
        _durationManuallyEdited = true;
        _depositAmountCtrl.text = quote.recommendedDeposit > 0
            ? quote.recommendedDeposit.toStringAsFixed(0)
            : '0';
        _depositStatus = quote.recommendedDeposit > 0
            ? DepositStatus.parse(
                quote.depositStatus,
                fallback: DepositStatus.pending,
              ).dbValue
            : DepositStatus.none.dbValue;
        _notesCtrl.text = summaryParts.join('\n');
      });
      return;
    }

    if (widget.initialClientId != null) {
      final cId = int.tryParse(widget.initialClientId!);
      if (cId == null) return;
      final client = await ref.read(clientServiceProvider).getClientById(cId);
      if (client != null && mounted) {
        setState(() => _selectedClient = client);
      }
    }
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
        builder: (_, ctrl) => ClientSelectionModal(),
      ),
    );

    if (result != null) {
      setState(() {
        _selectedClient = result;
      });
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final lastDate = DateTime(now.year + 5, 12, 31);
    final picked = await showDatePicker(
      context: context,
      initialDate: _date.isAfter(lastDate) ? lastDate : _date,
      firstDate: DateTime(2020),
      lastDate: lastDate,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.dark(
              primary: InfernalColors.blood,
              onPrimary: InfernalColors.textPrimary,
              surface: InfernalColors.surface,
              onSurface: InfernalColors.textPrimary,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() => _date = picked);
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _time,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            timePickerTheme: TimePickerThemeData(
              backgroundColor: InfernalColors.surface,
              hourMinuteTextColor: InfernalColors.textPrimary,
              dayPeriodTextColor: InfernalColors.textSecondary,
              dialHandColor: InfernalColors.blood,
              dialBackgroundColor: InfernalColors.surfaceElevated,
            ),
            colorScheme: const ColorScheme.dark(
              primary: InfernalColors.blood,
              onPrimary: InfernalColors.textPrimary,
              surface: InfernalColors.surface,
              onSurface: InfernalColors.textPrimary,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() => _time = picked);
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedClient == null) {
      final useInfernal = ref.read(labelModeProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('You must select a ${AppLabels.client(useInfernal, ref.read(orgLabelsProvider).value).toLowerCase()}.'),
        ),
      );
      return;
    }

    setState(() => _isLoading = true);
    try {
      // Get current user ID
      final authState = ref.read(authServiceProvider);

      final userId =
          authState.value?.mapOrNull(authenticated: (s) => s.user.id) ??
          1; // Default to 1 if not logged in (or handle error)

      final dateTime = DateTime(
        _date.year,
        _date.month,
        _date.day,
        _time.hour,
        _time.minute,
      );

      final duration = int.tryParse(_durationCtrl.text) ?? 60;
      final depositAmount = double.tryParse(_depositAmountCtrl.text.trim()) ?? 0;

      final controller = ref.read(appointmentControllerProvider);

      if (widget.appointmentId != null) {
        final id = int.parse(widget.appointmentId!);
        final existing = await ref.read(appointmentDetailProvider(id).future);

        if (existing == null) throw Exception('Appointment not found');

        final updated = existing.copyWith(
          clientId: _selectedClient!.id,
          clientName: _selectedClient!.fullName,
          dateTime: dateTime,
          durationMinutes: duration,
          serviceType: _serviceType,
          status: _status,
          depositAmount: depositAmount < 0 ? 0.0 : depositAmount,
          depositStatus: _depositStatus,
          notes: _notesCtrl.text,
          lastModifiedUtc: DateTime.now(),
        );

        await controller.updateAppointment(updated);
      } else {
        final newApt = Appointment(
          id: 0,
          syncId: '',
          clientId: _selectedClient!.id,
          userId: userId,
          clientName: _selectedClient!.fullName,
          dateTime: dateTime,
          durationMinutes: duration,
          serviceType: _serviceType,
          status: _status,
          depositAmount: depositAmount < 0 ? 0.0 : depositAmount,
          depositStatus: _depositStatus,
          sourceQuoteUuid: _sourceQuoteUuid,
          notes: _notesCtrl.text,
          lastModifiedUtc: DateTime.now(),
          serviceCategory: 'General',
          priceType: 'Hourly',
        );
        final apptUuid = await controller.createAppointmentReturningUuid(
          newApt,
        );
        if (_sourceQuoteIntId != null) {
          await ref
              .read(quotesServiceProvider)
              .markConverted(
                quoteId: _sourceQuoteIntId!,
                appointmentUuid: apptUuid,
              );
        }
      }

      if (!mounted) return;
      context.pop();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not save appointment: ${friendlyErrorMessage(e)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final useInfernal = ref.watch(labelModeProvider);
    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(
          UiLabels.get(
            widget.appointmentId == null ? 'new_appointment' : 'edit_appointment',
            useInfernal,
          ),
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
            // Client Picker
            InkWell(
              onTap: _selectClient,
              borderRadius: BorderRadius.circular(InfernalRadius.md),
              child: Container(
                padding: const EdgeInsets.all(InfernalSpacing.md),
                decoration: BoxDecoration(
                  color: InfernalColors.surface,
                  borderRadius: BorderRadius.circular(InfernalRadius.md),
                  border: Border.all(
                    color: _selectedClient == null
                        ? InfernalColors.border
                        : InfernalColors.arcane,
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.person,
                      color: InfernalColors.textSecondary,
                    ),
                    const SizedBox(width: InfernalSpacing.md),
                    Expanded(
                      child: Text(
                        _selectedClient == null
                            ? 'Select ${AppLabels.client(useInfernal, ref.read(orgLabelsProvider).value)}'
                            : _selectedClient!.fullName,
                        style: TextStyle(
                          color: _selectedClient == null
                              ? InfernalColors.textMuted
                              : InfernalColors.textPrimary,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    const Icon(
                      Icons.arrow_drop_down,
                      color: InfernalColors.textMuted,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: InfernalSpacing.lg),

            // Date & Time
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: _pickDate,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Date',
                        border: OutlineInputBorder(),
                        filled: true,
                        fillColor: InfernalColors.surface,
                        prefixIcon: Icon(
                          Icons.calendar_today,
                          color: InfernalColors.blood,
                        ),
                      ),
                      child: Text(
                        DateFormat('EEE, MMM d, y').format(_date),
                        style: const TextStyle(
                          color: InfernalColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: InfernalSpacing.md),
                Expanded(
                  child: InkWell(
                    onTap: _pickTime,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Time',
                        border: OutlineInputBorder(),
                        filled: true,
                        fillColor: InfernalColors.surface,
                        prefixIcon: Icon(
                          Icons.access_time,
                          color: InfernalColors.blood,
                        ),
                      ),
                      child: Text(
                        _time.format(context),
                        style: const TextStyle(
                          color: InfernalColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: InfernalSpacing.lg),

            // Service Type & Status
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _serviceTypes.contains(_serviceType)
                        ? _serviceType
                        : _serviceTypes.first,
                    dropdownColor: InfernalColors.surfaceElevated,
                    decoration: const InputDecoration(
                      labelText: 'Service',
                      filled: true,
                      fillColor: InfernalColors.surface,
                      border: OutlineInputBorder(),
                    ),
                    style: const TextStyle(color: InfernalColors.textPrimary),
                    items: _serviceTypes
                        .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                        .toList(),
                    onChanged: (val) {
                      if (val == null) return;
                      setState(() {
                        _serviceType = val;
                        if (!_durationManuallyEdited &&
                            widget.appointmentId == null &&
                            widget.sourceQuoteId == null) {
                          _setDurationText(
                            defaultDurationForService(val).toString(),
                          );
                        }
                      });
                    },
                  ),
                ),
                if (widget.appointmentId != null) ...[
                  const SizedBox(width: InfernalSpacing.md),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _statuses.contains(_status)
                          ? _status
                          : _statuses.first,
                      dropdownColor: InfernalColors.surfaceElevated,
                      decoration: const InputDecoration(
                        labelText: 'Status',
                        filled: true,
                        fillColor: InfernalColors.surface,
                        border: OutlineInputBorder(),
                      ),
                      style: const TextStyle(color: InfernalColors.textPrimary),
                      items: _statuses
                          .map(
                            (s) => DropdownMenuItem(value: s, child: Text(s)),
                          )
                          .toList(),
                      onChanged: (val) => setState(() => _status = val!),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: InfernalSpacing.lg),

            // Duration
            TextFormField(
              controller: _durationCtrl,
              keyboardType: TextInputType.number,
              style: const TextStyle(color: InfernalColors.textPrimary),
              decoration: const InputDecoration(
                labelText: 'Duration (minutes)',
                filled: true,
                fillColor: InfernalColors.surface,
                border: OutlineInputBorder(),
                prefixIcon: Icon(
                  Icons.timer,
                  color: InfernalColors.textSecondary,
                ),
              ),
              validator: (val) => (int.tryParse(val ?? '') ?? 0) > 0
                  ? null
                  : 'Invalid duration',
            ),
            const SizedBox(height: InfernalSpacing.lg),

            // Deposit Amount & Status
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    key: const ValueKey('appointment-deposit-amount'),
                    controller: _depositAmountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: const TextStyle(color: InfernalColors.textPrimary),
                    decoration: const InputDecoration(
                      labelText: 'Deposit Amount (\$)',
                      filled: true,
                      fillColor: InfernalColors.surface,
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(
                        Icons.attach_money,
                        color: InfernalColors.gold,
                      ),
                    ),
                    validator: (val) {
                      final trimmed = (val ?? '').trim();
                      if (trimmed.isEmpty) return null;
                      final parsed = double.tryParse(trimmed);
                      if (parsed == null || parsed < 0) {
                        return 'Enter 0 or more';
                      }
                      return null;
                    },
                  ),
                ),
                const SizedBox(width: InfernalSpacing.md),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: const ValueKey('appointment-deposit-status'),
                    initialValue: DepositStatus.parse(_depositStatus).dbValue,
                    dropdownColor: InfernalColors.surfaceElevated,
                    decoration: const InputDecoration(
                      labelText: 'Deposit Status',
                      filled: true,
                      fillColor: InfernalColors.surface,
                      border: OutlineInputBorder(),
                    ),
                    style: const TextStyle(color: InfernalColors.textPrimary),
                    items: DepositStatus.values
                        .map(
                          (s) => DropdownMenuItem(
                            value: s.dbValue,
                            child: Text(s.displayName),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      if (val != null) setState(() => _depositStatus = val);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: InfernalSpacing.lg),

            // Notes
            TextFormField(
              controller: _notesCtrl,
              maxLines: 4,
              style: const TextStyle(color: InfernalColors.textPrimary),
              decoration: const InputDecoration(
                labelText: 'Notes',
                filled: true,
                fillColor: InfernalColors.surface,
                border: OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: InfernalSpacing.xl),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                key: const ValueKey('appointment-submit-button'),
                onPressed: _isLoading ? null : _save,
                icon: _isLoading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check),
                label: Text(
                  widget.appointmentId == null
                      ? 'BOOK APPOINTMENT'
                      : 'SAVE APPOINTMENT',
                ),
              ),
            ),
            const SizedBox(height: InfernalSpacing.lg),
          ],
        ),
      ),
    );
  }
}
