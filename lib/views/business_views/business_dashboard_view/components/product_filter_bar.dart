import 'package:flutter/material.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/helpers/theme_widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/business_dashboard_view_model.dart';

/// A product that can be picked in the dashboard's product filter.
class ProductOption {
  final String id;
  final String title;

  /// e.g. "Theya • Fixed", or "Deleted" for a product that only lives on
  /// in old sales.
  final String subtitle;
  final bool isDeleted;

  const ProductOption({
    required this.id,
    required this.title,
    required this.subtitle,
    this.isDeleted = false,
  });
}

/// "Filter by product" button, or the picked products as chips.
class ProductFilterBar extends ConsumerWidget {
  /// Every product that can be picked, current ones first.
  final List<ProductOption> options;

  const ProductFilterBar({super.key, required this.options});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final selected = ref.watch(dashboardUiProvider).productFilter;
    final notifier = ref.read(dashboardUiProvider.notifier);
    final byId = {for (final o in options) o.id: o};

    if (selected.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: options.isEmpty ? null : () => _openPicker(context, ref),
          icon: const Icon(Icons.filter_list_rounded, size: 18),
          label: const Text(
            "Filter by product",
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          style: OutlinedButton.styleFrom(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final id in selected)
          InputChip(
            label: Text(
              (byId[id]?.title ?? 'Unknown product').toUpperCase(),
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
            ),
            backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.08),
            onDeleted: () => notifier.removeProduct(id),
          ),
        ActionChip(
          avatar: const Icon(Icons.add_rounded, size: 16),
          label: const Text("Products", style: TextStyle(fontSize: 11)),
          onPressed: () => _openPicker(context, ref),
        ),
        TextButton(
          onPressed: () => notifier.setProductFilter({}),
          child: const Text("Clear"),
        ),
      ],
    );
  }

  Future<void> _openPicker(BuildContext context, WidgetRef ref) async {
    final current = ref.read(dashboardUiProvider).productFilter;
    final picked = await showAppSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: sheetColor(Theme.of(context)),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => _ProductPickerSheet(options: options, selected: current),
    );
    if (picked != null) {
      ref.read(dashboardUiProvider.notifier).setProductFilter(picked);
    }
  }
}

class _ProductPickerSheet extends StatefulWidget {
  final List<ProductOption> options;
  final Set<String> selected;

  const _ProductPickerSheet({required this.options, required this.selected});

  @override
  State<_ProductPickerSheet> createState() => _ProductPickerSheetState();
}

class _ProductPickerSheetState extends State<_ProductPickerSheet> {
  late final Set<String> _picked = {...widget.selected};
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final shown = widget.options
        .where((o) => q.isEmpty || o.title.toLowerCase().contains(q))
        .toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (context, scroll) => Column(
        children: [
          const SizedBox(height: 12),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.grey[400],
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    "Filter by product",
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                  ),
                ),
                if (_picked.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(_picked.clear),
                    child: const Text("Clear"),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: "Search products",
                prefixIcon: const Icon(Icons.search_rounded),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: shown.isEmpty
                ? const Center(
                    child: Text(
                      "No products match.",
                      style: TextStyle(color: Colors.grey),
                    ),
                  )
                : ListView.builder(
                    controller: scroll,
                    itemCount: shown.length,
                    itemBuilder: (context, i) {
                      final o = shown[i];
                      return CheckboxListTile(
                        value: _picked.contains(o.id),
                        onChanged: (v) => setState(
                          () => v == true
                              ? _picked.add(o.id)
                              : _picked.remove(o.id),
                        ),
                        title: Text(
                          o.title.toUpperCase(),
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                            color: o.isDeleted ? Colors.grey : null,
                          ),
                        ),
                        subtitle: Text(
                          o.subtitle,
                          style: const TextStyle(fontSize: 11),
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, _picked),
                  child: Text(
                    _picked.isEmpty
                        ? "Show all sales"
                        : "Show ${_picked.length} "
                              "product${_picked.length == 1 ? '' : 's'}",
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
