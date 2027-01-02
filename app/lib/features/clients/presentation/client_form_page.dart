import 'package:infernal_ink_steel/shared/data/org_labels_provider.dart';
import 'dart:io' as io;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../app/theme/tokens.dart';
import '../../../shared/domain/client.dart';
import '../data/clients_provider.dart';
import '../../../shared/data/infernal_labels_provider.dart';
import '../../../shared/util/error_message_helper.dart';

class ClientFormPage extends ConsumerStatefulWidget {
  final String? clientId;

  const ClientFormPage({super.key, this.clientId});

  @override
  ConsumerState<ClientFormPage> createState() => _ClientFormPageState();
}

class _ClientFormPageState extends ConsumerState<ClientFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _firstNameCtrl = TextEditingController();
  final _middleNameCtrl = TextEditingController();
  final _lastNameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  XFile? _avatarFile;
  String? _existingPhotoPath;

  bool _initialized = false;
  bool _isSaving = false;

  bool get _isEdit => widget.clientId != null;

  @override
  void dispose() {
    _firstNameCtrl.dispose();
    _middleNameCtrl.dispose();
    _lastNameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isEdit) {
      final id = int.tryParse(widget.clientId!);
      if (id == null) {
        return const Scaffold(body: Center(child: Text("Invalid ID")));
      }

      final clientAsync = ref.watch(clientDetailProvider(id));
      return clientAsync.when(
        data: (client) {
          if (client == null) {
            return const Scaffold(
              body: Center(child: Text("Client not found")),
            );
          }

          if (!_initialized) {
            _firstNameCtrl.text = client.firstName;
            _middleNameCtrl.text = client.middleName;
            _lastNameCtrl.text = client.lastName;
            _emailCtrl.text = client.email;
            _phoneCtrl.text = client.phone;
            _notesCtrl.text = client.notes;
            _existingPhotoPath = client.photoPath;
            _initialized = true;
          }
          return _buildScaffold(context);
        },
        loading: () =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
        error: (e, st) => Scaffold(body: Center(child: Text('Error: ${friendlyErrorMessage(e)}'))),
      );
    } else {
      return _buildScaffold(context);
    }
  }

  Future<void> _pickImage() async {
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(source: ImageSource.gallery);
    if (!mounted) return;
    if (pickedFile != null) {
      setState(() {
        _avatarFile = pickedFile;
      });
    }
  }

  Widget _buildScaffold(BuildContext context) {
    final useInfernal = ref.watch(labelModeProvider);
    final customLabels = ref.watch(orgLabelsProvider).value;

    return Scaffold(
      backgroundColor: InfernalColors.background,
      appBar: AppBar(
        title: Text(
          _isEdit
              ? UiLabels.get('edit_client', useInfernal, customLabels)
              : UiLabels.get('add_client', useInfernal, customLabels),
        ),
        backgroundColor: InfernalColors.surface,
        foregroundColor: InfernalColors.textPrimary,
        actions: [
          IconButton(
            icon: _isSaving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check),
            onPressed: _isSaving ? null : _save,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(InfernalSpacing.md),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Avatar Picker
              Center(
                child: GestureDetector(
                  onTap: _pickImage,
                  child: Stack(
                    children: [
                      Container(
                        width: 100,
                        height: 100,
                        decoration: BoxDecoration(
                          color: InfernalColors.surface,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: InfernalColors.blood,
                            width: 2,
                          ),
                          image: _avatarFile != null
                              ? DecorationImage(
                                  image: kIsWeb
                                      ? NetworkImage(_avatarFile!.path)
                                      : FileImage(io.File(_avatarFile!.path)),
                                  fit: BoxFit.cover,
                                )
                              : (_existingPhotoPath != null &&
                                    _existingPhotoPath!.isNotEmpty)
                              ? DecorationImage(
                                  image: kIsWeb
                                      ? NetworkImage(_existingPhotoPath!)
                                      : FileImage(io.File(_existingPhotoPath!)),
                                  fit: BoxFit.cover,
                                )
                              : null,
                        ),
                        child:
                            (_avatarFile == null &&
                                (_existingPhotoPath == null ||
                                    _existingPhotoPath!.isEmpty))
                            ? const Icon(
                                Icons.person_outline,
                                size: 50,
                                color: InfernalColors.textMuted,
                              )
                            : null,
                      ),
                      Positioned(
                        bottom: 0,
                        right: 0,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: const BoxDecoration(
                            color: InfernalColors.blood,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.camera_alt,
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: InfernalSpacing.xl),
              _buildTextField("First Name", _firstNameCtrl, required: true),
              const SizedBox(height: InfernalSpacing.md),
              _buildTextField("Middle Name", _middleNameCtrl),
              const SizedBox(height: InfernalSpacing.md),
              _buildTextField("Last Name", _lastNameCtrl, required: true),
              const SizedBox(height: InfernalSpacing.md),
              _buildTextField(
                "Email",
                _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                validator: (val) {
                  final cleaned = (val ?? '').trim();
                  if (cleaned.isEmpty) return null;
                  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(cleaned)) {
                    return 'Enter a valid email address or leave blank';
                  }
                  return null;
                },
              ),
              const SizedBox(height: InfernalSpacing.md),
              _buildTextField(
                "Phone",
                _phoneCtrl,
                keyboardType: TextInputType.phone,
              ),
              const SizedBox(height: InfernalSpacing.md),
              _buildTextField("Notes", _notesCtrl, maxLines: 3),
              const SizedBox(height: InfernalSpacing.xl),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  key: const ValueKey('client-submit-button'),
                  onPressed: _isSaving ? null : _save,
                  icon: _isSaving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check),
                  label: Text(_isEdit ? 'SAVE CONTACT' : 'ADD CONTACT'),
                ),
              ),
              const SizedBox(height: InfernalSpacing.lg),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTextField(
    String label,
    TextEditingController ctrl, {
    bool required = false,
    TextInputType? keyboardType,
    int maxLines = 1,
    FormFieldValidator<String>? validator,
  }) {
    return TextFormField(
      controller: ctrl,
      style: const TextStyle(color: InfernalColors.textPrimary),
      keyboardType: keyboardType,
      maxLines: maxLines,
      validator: validator ??
          (required
              ? (val) => val == null || val.isEmpty ? "Required" : null
              : null),
      decoration: _inputDecoration(label),
    );
  }

  InputDecoration _inputDecoration(String label) {
    return InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: InfernalColors.textSecondary),
      filled: true,
      fillColor: InfernalColors.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(InfernalRadius.sm),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(InfernalRadius.sm),
        borderSide: const BorderSide(color: InfernalColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(InfernalRadius.sm),
        borderSide: const BorderSide(color: InfernalColors.blood),
      ),
    );
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    final trimmedEmail = _emailCtrl.text.trim().toLowerCase();
    if (!_isEdit && trimmedEmail.isNotEmpty) {
      final existing = ref.read(allClientsProvider).asData?.value ?? const [];
      final hasDuplicate = existing.any(
        (c) => c.email.trim().toLowerCase() == trimmedEmail,
      );
      if (hasDuplicate) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: InfernalColors.surface,
            title: const Text(
              'Duplicate Email Found',
              style: TextStyle(color: InfernalColors.textPrimary),
            ),
            content: Text(
              'Another contact already uses ${_emailCtrl.text.trim()}. Create this contact anyway?',
              style: const TextStyle(color: InfernalColors.textSecondary),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Continue Anyway'),
              ),
            ],
          ),
        );
        if (proceed != true || !mounted) return;
      }
    }

    setState(() => _isSaving = true);

    try {
      final service = ref.read(clientServiceProvider);
      String photoPath = _existingPhotoPath ?? '';

      // Save new image if picked
      if (_avatarFile != null) {
        photoPath = await service.saveAvatar(_avatarFile!);
      }

      if (_isEdit) {
        final id = int.parse(widget.clientId!);
        final existing = await ref.read(clientDetailProvider(id).future);

        if (existing == null) throw Exception("Client not found");

        final updated = existing.copyWith(
          firstName: _firstNameCtrl.text,
          middleName: _middleNameCtrl.text,
          lastName: _lastNameCtrl.text,
          email: _emailCtrl.text,
          phone: _phoneCtrl.text,
          notes: _notesCtrl.text,
          photoPath: photoPath,
        );
        await service.updateClient(updated);
      } else {
        // Create
        final newClient = Client(
          id: 0,
          syncId: '',
          firstName: _firstNameCtrl.text,
          middleName: _middleNameCtrl.text,
          lastName: _lastNameCtrl.text,
          email: _emailCtrl.text,
          phone: _phoneCtrl.text,
          notes: _notesCtrl.text,
          visits: 0,
          photoPath: photoPath,
          createdAt: DateTime.now(),
          lastModifiedUtc: DateTime.now(),
          lastModifiedBy: 'user',
          isDeleted: false,
        );
        await service.createClient(newClient);
      }

      if (mounted) context.pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: ${friendlyErrorMessage(e)}'),
            backgroundColor: InfernalColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }
}
