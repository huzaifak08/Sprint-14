import 'dart:io';
import 'package:flutter/material.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/helpers/theme_widgets.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:digital_munshi/components/app_network_image.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/views/business_views/participants_management_view.dart';
import 'package:uuid/uuid.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/business_dashboard_view.dart';

class BusinessView extends ConsumerWidget {
  const BusinessView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final businesses = ref.watch(businessProvider);

    return Scaffold(
      body: businesses.when(
        data: (bus) => bus.isEmpty
            ? _buildEmptyState(context, ref, theme)
            : ListView.builder(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
                itemCount: bus.length,
                itemBuilder: (context, index) =>
                    _BusinessCard(business: bus[index]),
              ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text("Error: $err")),
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'business_add',
        onPressed: () => _showBusinessForm(context, ref),
        backgroundColor: theme.colorScheme.primary,
        foregroundColor: theme.colorScheme.onPrimary,
        child: const Icon(Icons.add_rounded),
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    WidgetRef ref,
    ThemeData theme,
  ) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.storefront_outlined,
            size: 80,
            color: theme.colorScheme.primary.withValues(alpha: 0.2),
          ),
          const SizedBox(height: 16),
          const Text(
            "No active businesses",
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const Text(
            "Tap + to start your first shop ledger",
            style: TextStyle(color: Colors.grey, fontSize: 12),
          ),
        ],
      ),
    );
  }

  // Unified Form for Add/Edit
  void _showBusinessForm(
    BuildContext context,
    WidgetRef ref, {
    BusinessModel? existingBusiness,
  }) {
    showAppSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _BusinessFormSheet(business: existingBusiness),
    );
  }
}

class _BusinessCard extends ConsumerWidget {
  final BusinessModel business;
  const _BusinessCard({required this.business});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final access = ref.watch(businessAccessProvider(business.id));
    final hasOptions = access.canAny(const [
      Permission.businessEdit,
      Permission.teamView,
      Permission.businessDelete,
    ]);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: glassPanel(
        Theme.of(context),
        BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.03),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: ListTile(
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => BusinessDashboardView(businessId: business.id),
            ),
          ),
          onLongPress: hasOptions
              ? () => _showOptions(context, ref, access)
              : null,
          contentPadding: const EdgeInsets.all(16),
          leading: AppNetworkImage(
            path: business.logoPath,
            size: 55,
            isCircle: false,
            borderRadius: 15,
            fallbackLetter: business.name.isNotEmpty ? business.name[0] : 'B',
          ),
          title: Text(
            business.name.toUpperCase(),
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
          ),
          subtitle: Text(
            "${business.type} • ${business.currency}",
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
          trailing: Icon(
            Icons.chevron_right_rounded,
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }

  void _showOptions(
    BuildContext context,
    WidgetRef ref,
    BusinessAccess access,
  ) {
    showAppSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        decoration: BoxDecoration(
          color: sheetFill(Theme.of(context)),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 20),
            if (access.can(Permission.businessEdit))
              ListTile(
                leading: const Icon(Icons.edit_note_rounded),
                title: const Text(
                  "Edit Business Details",
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                onTap: () {
                  Navigator.pop(context);
                  showAppSheet(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (context) =>
                        _BusinessFormSheet(business: business),
                  );
                },
              ),
            if (access.can(Permission.teamView))
              ListTile(
                leading: const Icon(Icons.people),
                title: const Text(
                  "Manage Participants",
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                onTap: () {
                  final navigator = Navigator.of(context);
                  navigator.pop();
                  navigator.push(
                    MaterialPageRoute(
                      builder: (context) =>
                          ParticipantsManagementView(businessId: business.id),
                    ),
                  );
                },
              ),
            if (access.can(Permission.businessDelete))
              ListTile(
                leading: const Icon(
                  Icons.delete_sweep_rounded,
                  color: Colors.red,
                ),
                title: const Text(
                  "Delete Business",
                  style: TextStyle(
                    color: Colors.red,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                onTap: () {
                  Navigator.pop(context);
                  _confirmDelete(context, ref);
                },
              ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

extension on _BusinessCard {
  void _confirmDelete(BuildContext context, WidgetRef ref) {
    showAppDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text("Delete ${business.name}?"),
        content: const Text(
          "This permanently deletes the business with all its products, "
          "sales, expenses and team members, on every device. "
          "This can't be undone.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text("CANCEL"),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              ref.read(businessProvider.notifier).deleteBusiness(business.id);
            },
            child: const Text("DELETE", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }
}

// Unified Bottom Sheet for Add/Update
class _BusinessFormSheet extends ConsumerStatefulWidget {
  final BusinessModel? business;
  const _BusinessFormSheet({this.business});

  @override
  ConsumerState<_BusinessFormSheet> createState() => _BusinessFormSheetState();
}

class _BusinessFormSheetState extends ConsumerState<_BusinessFormSheet> {
  late TextEditingController nameController;
  File? _logo;
  String? _remoteLogo;
  late String _type;
  late String _currency;

  @override
  void initState() {
    super.initState();
    nameController = TextEditingController(text: widget.business?.name);
    _remoteLogo = widget.business?.logoPath;
    _type = widget.business?.type ?? defaultBusinessType;
    _currency = widget.business?.currency ?? 'PKR';
  }

  @override
  void dispose() {
    nameController.dispose();
    super.dispose();
  }

  Widget _dropdown({
    required String label,
    required IconData icon,
    required String value,
    required List<String> options,
    required ValueChanged<String> onChanged,
  }) {
    // Keep a value saved by an older version selectable.
    final items = options.contains(value) ? options : [value, ...options];
    return DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(15)),
      ),
      items: [
        for (final option in items)
          DropdownMenuItem(value: option, child: Text(option)),
      ],
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    );
  }

  Future<void> _pickImage() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 50,
    );
    if (picked != null) setState(() => _logo = File(picked.path));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 🔥 FIXED: Accessing uid safely to avoid PigeonUserDetails error
    final user = ref.read(authControllerProvider).value;

    return Container(
      decoration: BoxDecoration(
        color: sheetFill(theme),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 30,
        left: 24,
        right: 24,
        top: 30,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.business == null ? "NEW BUSINESS" : "UPDATE BUSINESS",
            style: const TextStyle(
              fontWeight: FontWeight.w900,
              letterSpacing: 1.5,
            ),
          ),
          const SizedBox(height: 24),
          GestureDetector(
            onTap: _pickImage,
            child: CircleAvatar(
              radius: 50,
              backgroundColor: theme.colorScheme.primary.withValues(
                alpha: 0.05,
              ),
              backgroundImage: _logo != null
                  ? FileImage(_logo!)
                  : (_remoteLogo != null && _remoteLogo!.startsWith('http')
                        ? NetworkImage(_remoteLogo!)
                        : null),
              child: (_logo == null && _remoteLogo == null)
                  ? Icon(
                      Icons.add_a_photo_outlined,
                      color: theme.colorScheme.primary,
                    )
                  : null,
            ),
          ),
          if (_logo != null || _remoteLogo != null)
            TextButton.icon(
              onPressed: () => setState(() {
                _logo = null;
                _remoteLogo = null;
              }),
              icon: const Icon(Icons.close_rounded, size: 18),
              label: const Text("Remove logo"),
            ),
          const SizedBox(height: 16),
          TextField(
            controller: nameController,
            decoration: InputDecoration(
              labelText: "Store Name",
              prefixIcon: const Icon(Icons.store),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(15),
              ),
              filled: true,
              fillColor: theme.colorScheme.surfaceContainerHighest.withValues(
                alpha: 0.3,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: _dropdown(
                  label: "Type",
                  icon: Icons.category_outlined,
                  value: _type,
                  options: businessTypes,
                  onChanged: (v) => setState(() => _type = v),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: _dropdown(
                  label: "Currency",
                  icon: Icons.payments_outlined,
                  value: _currency,
                  options: businessCurrencies,
                  onChanged: (v) => setState(() => _currency = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 32),
          SizedBox(
            width: double.infinity,
            height: 58,
            child: ElevatedButton(
              onPressed: () {
                // Safely get string UID
                final uid = user?.uid;
                final name = nameController.text.trim();
                if (uid == null || name.isEmpty) return;

                if (widget.business == null) {
                  final newBus = BusinessModel(
                    id: const Uuid().v4(),
                    name: name,
                    type: _type,
                    currency: _currency,
                    createdAt: DateTime.now(),
                    ownerId: uid,
                    logoPath: _logo?.path,
                    participantIds: [],
                    // Records this device's time zone as the business's day.
                    settings: BusinessSettings.forThisDevice(),
                    isSynced: false,
                    isDeleted: false,
                  );
                  ref.read(businessProvider.notifier).addBusiness(newBus);
                } else {
                  final updated = widget.business!.copyWith(
                    name: name,
                    type: _type,
                    currency: _currency,
                    logoPath: _logo?.path ?? _remoteLogo,
                    clearLogoPath: _logo == null && _remoteLogo == null,
                  );
                  ref.read(businessProvider.notifier).updateBusiness(updated);
                }
                Navigator.pop(context);
              },
              child: Text(
                widget.business == null ? "CREATE BUSINESS" : "SAVE CHANGES",
              ),
            ),
          ),
        ],
      ),
    );
  }
}
