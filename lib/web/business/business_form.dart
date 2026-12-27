import 'dart:typed_data';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import 'package:digital_munshi/components/app_network_image.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';

/// Creates a business, or edits [business]. The phone's form works with image
/// files, which browsers don't have: here the logo is uploaded on saving.
class WebBusinessForm extends ConsumerStatefulWidget {
  final BusinessModel? business;

  /// Gets the new business's ID.
  final ValueChanged<String>? onCreated;
  const WebBusinessForm({super.key, this.business, this.onCreated});

  @override
  ConsumerState<WebBusinessForm> createState() => _WebBusinessFormState();
}

class _WebBusinessFormState extends ConsumerState<WebBusinessForm> {
  late final _name = TextEditingController(text: widget.business?.name);
  late String _type = widget.business?.type ?? defaultBusinessType;
  late String _currency = widget.business?.currency ?? businessCurrencies.first;
  late String? _logo = widget.business?.logoPath;
  Uint8List? _newLogo;
  String _newLogoType = 'image/jpeg';
  String? _nameError;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickLogo() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 600,
        maxHeight: 600,
        imageQuality: 80,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        _newLogo = bytes;
        _newLogoType = picked.mimeType ?? 'image/jpeg';
      });
    } catch (_) {
      AppToast.error("Couldn't open that picture.");
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final uid = ref.read(authControllerProvider).value?.uid;
    setState(() => _nameError = name.isEmpty ? 'Enter a name' : null);
    if (name.isEmpty || uid == null) return;

    final existing = widget.business;
    final id = existing?.id ?? const Uuid().v4();
    setState(() => _saving = true);
    var logo = _logo;
    final newLogo = _newLogo;
    if (newLogo != null) {
      try {
        // The same place as the phone app's.
        final file = FirebaseStorage.instance.ref('businesses/$id/logo.jpg');
        await file
            .putData(newLogo, SettableMetadata(contentType: _newLogoType))
            .timeout(const Duration(seconds: 40));
        logo = await file.getDownloadURL();
      } catch (_) {
        AppToast.error("Couldn't upload the logo. Try again, or remove it.");
        if (mounted) setState(() => _saving = false);
        return;
      }
    }
    if (!mounted) return;

    final businesses = ref.read(businessProvider.notifier);
    if (existing == null) {
      businesses.addBusiness(
        BusinessModel(
          id: id,
          name: name,
          type: _type,
          currency: _currency,
          createdAt: DateTime.now(),
          ownerId: uid,
          logoPath: logo,
          participantIds: const [],
          settings: BusinessSettings.forThisDevice(),
          isSynced: false,
          isDeleted: false,
        ),
      );
      widget.onCreated?.call(id);
    } else {
      businesses.updateBusiness(
        existing.copyWith(
          name: name,
          type: _type,
          currency: _currency,
          logoPath: logo,
          clearLogoPath: logo == null,
        ),
      );
    }
    Navigator.pop(context);
  }

  Widget _choice(
    String label,
    String value,
    List<String> options,
    ValueChanged<String> onChanged,
  ) => DropdownButtonFormField<String>(
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      // Keeps a value from an older app version.
      for (final o in {value, ...options})
        DropdownMenuItem(value: o, child: Text(o)),
    ],
    onChanged: (v) {
      if (v != null) onChanged(v);
    },
  );

  @override
  Widget build(BuildContext context) {
    final newLogo = _newLogo;
    final hasLogo = newLogo != null || _logo != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Row(
            spacing: 14,
            children: [
              newLogo != null
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.memory(
                        newLogo,
                        width: 64,
                        height: 64,
                        fit: BoxFit.cover,
                      ),
                    )
                  : AppNetworkImage(
                      path: (_logo?.startsWith('http') ?? false) ? _logo : null,
                      size: 64,
                      isCircle: false,
                      borderRadius: 14,
                      fallbackLetter: 'B',
                    ),
              Expanded(
                child: Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: _saving ? null : _pickLogo,
                      child: Text(hasLogo ? 'Change logo' : 'Add a logo'),
                    ),
                    if (hasLogo)
                      TextButton(
                        onPressed: _saving
                            ? null
                            : () => setState(() => _newLogo = _logo = null),
                        child: const Text('Remove'),
                      ),
                  ],
                ),
              ),
            ],
          ),
          TextField(
            controller: _name,
            autofocus: widget.business == null,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              labelText: 'Business name',
              errorText: _nameError,
            ),
            onSubmitted: (_) => _save(),
          ),
          _choice('Type', _type, businessTypes, (v) => _type = v),
          _choice(
            'Currency',
            _currency,
            businessCurrencies,
            (v) => _currency = v,
          ),
          SizedBox(
            height: 50,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : Text(widget.business == null ? 'Create business' : 'Save'),
            ),
          ),
        ],
      ),
    );
  }
}
