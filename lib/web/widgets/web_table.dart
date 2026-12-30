import 'package:flutter/material.dart';
import 'package:digital_munshi/web/browser/browser.dart';
import 'package:digital_munshi/web/dashboard/web_panel.dart';
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:digital_munshi/web/widgets/csv.dart';

/// Narrower than this, rows are shown as a list instead of columns.
const double _tableWidth = 720;

/// Room for [WebTable.rowAction].
const double _actionWidth = 40;

class WebColumn<T> {
  final String label;
  final int flex;

  /// Right-aligned, and exported as a number.
  final bool numeric;
  final String Function(T row) text;

  /// What to sort by; null: can't be sorted.
  final Comparable<Object> Function(T row)? sortBy;

  /// What the exported file gets; null: [text].
  final Object Function(T row)? export;
  final Color? Function(T row)? color;

  const WebColumn(
    this.label, {
    required this.text,
    this.flex = 2,
    this.numeric = false,
    this.sortBy,
    this.export,
    this.color,
  });
}

/// How a row looks on a phone.
class WebRowSummary {
  final String title;
  final String detail;
  final String value;
  final String valueDetail;
  final Color? valueColor;
  const WebRowSummary({
    required this.title,
    required this.detail,
    required this.value,
    this.valueDetail = '',
    this.valueColor,
  });
}

/// One choice of a filter menu.
typedef WebFilterOption<V> = ({V value, String label});

/// A button that opens a menu with the options of one filter. The first
/// option means "no filter".
class WebFilter<V> extends StatelessWidget {
  final String label;
  final V value;
  final List<WebFilterOption<V>> options;
  final ValueChanged<V> onChanged;

  const WebFilter({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final chosen = options.where((o) => o.value == value).firstOrNull;
    final active = chosen != null && chosen != options.first;
    return MenuAnchor(
      menuChildren: [
        for (final o in options)
          MenuItemButton(
            trailingIcon: o.value == value
                ? const Icon(Icons.check_rounded, size: 18)
                : null,
            onPressed: () => onChanged(o.value),
            child: Text(o.label),
          ),
      ],
      builder: (context, menu, _) => OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.onSurface,
          backgroundColor: active
              ? colors.primary.withValues(alpha: 0.25)
              : null,
        ),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(active ? '$label: ${chosen.label}' : label),
            const Icon(Icons.arrow_drop_down_rounded, size: 20),
          ],
        ),
      ),
    );
  }
}

/// A sortable list of [rows] with selection and export. Searching and
/// filtering is up to the page, which passes only the rows to show.
class WebTable<T> extends StatefulWidget {
  final List<T> rows;
  final String Function(T row) idOf;
  final List<WebColumn<T>> columns;
  final WebRowSummary Function(T row) summary;

  /// Column to sort by at first, and whether highest / newest comes first.
  final int sortColumn;
  final bool descending;

  /// "42 sales · PKR 12,500", above the table.
  final String total;
  final List<Widget> filters;

  /// The page's main button ("Record sale").
  final Widget? action;

  /// What a click on a row does; null for rows that can't be opened.
  final void Function(T row)? onOpen;

  /// Not uploaded yet.
  final bool Function(T row) isUnsaved;

  /// Which rows can be selected for [onDelete].
  final bool Function(T row)? canDelete;

  /// Deletes the selected rows; false when cancelled.
  final Future<bool> Function(List<T> rows)? onDelete;

  /// File name for the export, without extension.
  final String exportName;

  /// What the list is called on paper, and what it covers ("Web test ·
  /// December 2026"). Null: it can't be saved as a PDF.
  final ({String title, String detail})? report;

  /// A button on every row, besides opening it.
  final ({IconData icon, String tooltip, void Function(T row) onPressed})?
  rowAction;

  /// Shown instead of the rows when there are none.
  final String emptyText;

  const WebTable({
    super.key,
    required this.rows,
    required this.idOf,
    required this.columns,
    required this.summary,
    required this.total,
    required this.isUnsaved,
    required this.exportName,
    required this.emptyText,
    this.sortColumn = 0,
    this.descending = false,
    this.filters = const [],
    this.action,
    this.onOpen,
    this.canDelete,
    this.onDelete,
    this.report,
    this.rowAction,
  });

  @override
  State<WebTable<T>> createState() => _WebTableState<T>();
}

class _WebTableState<T> extends State<WebTable<T>> {
  late int _column = widget.sortColumn;
  late bool _descending = widget.descending;
  Set<String> _selected = {};

  void _sort(int column) => setState(() {
    if (column == _column) {
      _descending = !_descending;
    } else {
      _column = column;
      // Numbers and dates are mostly wanted from the top.
      _descending = widget.columns[column].numeric;
    }
  });

  List<T> _sorted() {
    final key = widget.columns[_column].sortBy;
    if (key == null) return widget.rows;
    final keyed = [for (final (i, r) in widget.rows.indexed) (key(r), i, r)];
    keyed.sort((a, b) {
      final c = _descending ? b.$1.compareTo(a.$1) : a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$2 - b.$2;
    });
    return [for (final k in keyed) k.$3];
  }

  void _export(List<T> rows) {
    downloadText(
      '${widget.exportName}.csv',
      toCsv(
        [for (final c in widget.columns) c.label],
        [
          for (final r in rows)
            [for (final c in widget.columns) c.export?.call(r) ?? c.text(r)],
        ],
      ),
    );
  }

  void _savePdf(List<T> rows, {bool selected = false}) {
    final report = widget.report!;
    DesktopExtras.app!.saveReport(
      Report(
        title: report.title,
        detail: report.detail,
        // The total is of the whole list.
        total: selected ? '${rows.length} selected' : widget.total,
        fileName: widget.exportName,
        columns: [
          for (final c in widget.columns)
            (label: c.label, flex: c.flex, numeric: c.numeric),
        ],
        rows: [
          for (final r in rows) [for (final c in widget.columns) c.text(r)],
        ],
      ),
    );
  }

  /// [button], which asks what kind of file where there's a choice.
  Widget _exportMenu(
    List<T> rows,
    Widget Function(VoidCallback onPressed) button, {
    bool selected = false,
  }) {
    if (DesktopExtras.app == null || widget.report == null) {
      return button(() => _export(rows));
    }
    return MenuAnchor(
      menuChildren: [
        MenuItemButton(
          leadingIcon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
          onPressed: () => _savePdf(rows, selected: selected),
          child: const Text('PDF'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.table_chart_outlined, size: 18),
          onPressed: () => _export(rows),
          child: const Text('Spreadsheet (CSV)'),
        ),
      ],
      builder: (context, menu, _) =>
          button(() => menu.isOpen ? menu.close() : menu.open()),
    );
  }

  Future<void> _delete(List<T> rows) async {
    final done = await widget.onDelete!(rows);
    if (done && mounted) setState(() => _selected = {});
  }

  @override
  Widget build(BuildContext context) {
    final rows = _sorted();
    final canDelete = widget.onDelete == null ? null : widget.canDelete;
    // Rows filtered out or deleted elsewhere are no longer selected.
    final selected = canDelete == null
        ? <T>[]
        : [
            for (final r in rows)
              if (_selected.contains(widget.idOf(r)) && canDelete(r)) r,
          ];
    final selectable = canDelete == null
        ? <T>[]
        : [
            for (final r in rows)
              if (canDelete(r)) r,
          ];

    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= _tableWidth;
        final edge = box.maxWidth >= 700 ? 24.0 : 16.0;
        void toggle(T row) => setState(() {
          final id = widget.idOf(row);
          _selected = {for (final r in selected) widget.idOf(r)};
          _selected.contains(id) ? _selected.remove(id) : _selected.add(id);
        });

        return Padding(
          padding: EdgeInsets.fromLTRB(edge, 16, edge, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              selected.isEmpty
                  ? _toolbar(context, rows, wide)
                  : _selectionBar(context, selected),
              const SizedBox(height: 12),
              Expanded(
                child: rows.isEmpty
                    ? Center(
                        child: Text(
                          widget.emptyText,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Theme.of(context).hintColor),
                        ),
                      )
                    : Padding(
                        padding: EdgeInsets.only(bottom: wide ? 14 : 0),
                        child: WebPanel(
                          padding: EdgeInsets.zero,
                          child: Material(
                            type: MaterialType.transparency,
                            child: Column(
                              children: [
                                if (wide) ...[
                                  _header(
                                    context,
                                    selected,
                                    selectable,
                                    selecting: canDelete != null,
                                  ),
                                  const Divider(height: 1),
                                ],
                                Expanded(
                                  child: ListView.builder(
                                    itemCount: rows.length,
                                    itemExtent: wide ? 48 : 68,
                                    padding: EdgeInsets.only(
                                      bottom: wide ? 0 : 24,
                                    ),
                                    itemBuilder: (context, i) => _Row<T>(
                                      key: ValueKey(widget.idOf(rows[i])),
                                      table: widget,
                                      row: rows[i],
                                      wide: wide,
                                      selected: selected.contains(rows[i]),
                                      onSelect: canDelete == null
                                          ? null
                                          : canDelete(rows[i])
                                          ? () => toggle(rows[i])
                                          : null,
                                      selecting: canDelete != null,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _toolbar(BuildContext context, List<T> rows, bool wide) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  widget.total,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ...widget.filters,
            if (!wide) _sortMenu(),
            _exportMenu(
              rows,
              (onPressed) => IconButton(
                tooltip: DesktopExtras.app == null || widget.report == null
                    ? 'Export to a spreadsheet (CSV)'
                    : 'Save as a file',
                onPressed: rows.isEmpty ? null : onPressed,
                icon: const Icon(Icons.download_rounded),
              ),
            ),
            ?widget.action,
          ],
        ),
      ],
    );
  }

  Widget _sortMenu() {
    return MenuAnchor(
      menuChildren: [
        for (final (i, c) in widget.columns.indexed)
          if (c.sortBy != null)
            MenuItemButton(
              trailingIcon: i == _column
                  ? Icon(
                      _descending
                          ? Icons.arrow_downward_rounded
                          : Icons.arrow_upward_rounded,
                      size: 18,
                    )
                  : null,
              onPressed: () => _sort(i),
              child: Text(c.label),
            ),
      ],
      builder: (context, menu, _) => IconButton(
        tooltip: 'Sort',
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.swap_vert_rounded),
      ),
    );
  }

  Widget _selectionBar(BuildContext context, List<T> selected) {
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '${selected.length} selected',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(foregroundColor: colors.error),
          onPressed: () => _delete(selected),
          icon: const Icon(Icons.delete_outline_rounded, size: 18),
          label: const Text('Delete'),
        ),
        _exportMenu(
          selected,
          selected: true,
          (onPressed) => OutlinedButton.icon(
            onPressed: onPressed,
            icon: const Icon(Icons.download_rounded, size: 18),
            label: const Text('Export'),
          ),
        ),
        TextButton(
          onPressed: () => setState(() => _selected = {}),
          child: const Text('Clear'),
        ),
      ],
    );
  }

  Widget _header(
    BuildContext context,
    List<T> selected,
    List<T> selectable, {
    required bool selecting,
  }) {
    final muted = TextStyle(fontSize: 12.5, color: Theme.of(context).hintColor);
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          SizedBox(
            width: selecting ? 48 : 16,
            child: selecting
                ? Checkbox(
                    tristate: true,
                    semanticLabel: 'Select all',
                    value: selected.isEmpty
                        ? false
                        : selected.length == selectable.length
                        ? true
                        : null,
                    onChanged: selectable.isEmpty
                        ? null
                        : (_) => setState(
                            () =>
                                _selected = selected.length == selectable.length
                                ? {}
                                : {for (final r in selectable) widget.idOf(r)},
                          ),
                  )
                : null,
          ),
          for (final (i, c) in widget.columns.indexed)
            Expanded(
              flex: c.flex,
              child: InkWell(
                onTap: c.sortBy == null ? null : () => _sort(i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisAlignment: c.numeric
                        ? MainAxisAlignment.end
                        : MainAxisAlignment.start,
                    children: [
                      if (i == _column && c.numeric) _arrow(),
                      Flexible(
                        child: Text(
                          c.label,
                          style: muted,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (i == _column && !c.numeric) _arrow(),
                    ],
                  ),
                ),
              ),
            ),
          SizedBox(width: widget.rowAction == null ? 36 : 36 + _actionWidth),
        ],
      ),
    );
  }

  Widget _arrow() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Icon(
      _descending ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
      size: 14,
      semanticLabel: _descending ? 'highest first' : 'lowest first',
    ),
  );
}

class _Row<T> extends StatelessWidget {
  final WebTable<T> table;
  final T row;
  final bool wide;
  final bool selected;
  final bool selecting;
  final VoidCallback? onSelect;

  const _Row({
    super.key,
    required this.table,
    required this.row,
    required this.wide,
    required this.selected,
    required this.selecting,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onOpen = table.onOpen;
    final unsaved = table.isUnsaved(row)
        ? const Tooltip(
            message: 'Not saved to the cloud yet',
            child: Icon(Icons.cloud_upload_outlined, size: 16),
          )
        : null;
    final select = selecting
        ? SizedBox(
            width: 48,
            child: onSelect == null
                ? null
                : Checkbox(value: selected, onChanged: (_) => onSelect!()),
          )
        : const SizedBox(width: 16);

    return InkWell(
      onTap: onOpen == null ? null : () => onOpen(row),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected
              ? theme.colorScheme.primary.withValues(alpha: 0.14)
              : null,
          border: const Border(bottom: BorderSide(color: Color(0x12FFFFFF))),
        ),
        child: Row(
          children: [
            select,
            if (wide)
              for (final c in table.columns)
                Expanded(
                  flex: c.flex,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      c.text(row),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: c.numeric ? TextAlign.end : TextAlign.start,
                      style: TextStyle(
                        color: c.color?.call(row),
                        fontFeatures: c.numeric
                            ? const [FontFeature.tabularFigures()]
                            : null,
                      ),
                    ),
                  ),
                )
            else
              ..._phone(theme, table.summary(row)),
            if (table.rowAction case final action?)
              SizedBox(
                width: _actionWidth,
                child: IconButton(
                  tooltip: action.tooltip,
                  onPressed: () => action.onPressed(row),
                  icon: Icon(action.icon, size: 18),
                ),
              ),
            SizedBox(
              width: wide ? 36 : (unsaved == null ? 14 : 34),
              child: unsaved,
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _phone(ThemeData theme, WebRowSummary s) {
    final muted = TextStyle(fontSize: 12.5, color: theme.hintColor);
    Widget line(String text, TextStyle style) =>
        Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    return [
      Expanded(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 3,
          children: [
            line(s.title, const TextStyle(fontWeight: FontWeight.w600)),
            if (s.detail.isNotEmpty) line(s.detail, muted),
          ],
        ),
      ),
      const SizedBox(width: 10),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 140),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 3,
          children: [
            line(
              s.value,
              TextStyle(fontWeight: FontWeight.w700, color: s.valueColor),
            ),
            if (s.valueDetail.isNotEmpty) line(s.valueDetail, muted),
          ],
        ),
      ),
    ];
  }
}

/// Whether every word of [query] is in one of [texts].
bool matchesSearch(String query, Iterable<String?> texts) {
  final words = query.toLowerCase().split(RegExp(r'\s+'));
  final all = texts.nonNulls.join('\n').toLowerCase();
  return words.every(all.contains);
}
