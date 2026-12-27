import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/web/storage/memory_sql.dart';

/// Gives the app a new, empty in-memory cache. Everything that was in the
/// previous one is gone.
Future<void> resetWebStorage() async {
  final db = MemoryDatabase();
  await LocalCacheManager.createTables(db);
  LocalCacheManager.database = db;
}

/// The local cache on web: sqflite's [Database], held in memory only.
/// Nothing is written to the browser, so a reload starts empty.
///
/// It understands what the cache tables use (see memory_sql.dart) and
/// throws on anything else. test/web/memory_database_test.dart compares it
/// with real SQLite.
class MemoryDatabase implements Database {
  final Map<String, _Table> _tables = {};
  final _Changes _changes = _Changes();
  bool _open = true;

  /// Notifies after rows were written or removed.
  Listenable get changes => _changes;

  @override
  String get path => ':memory:';

  @override
  bool get isOpen => _open;

  @override
  Database get database => this;

  @override
  Future<void> close() async {
    _open = false;
    _tables.clear();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
    'Not supported by the web storage: ${invocation.memberName}',
  );

  _Table _table(String name) =>
      _tables[name] ?? (throw UnsupportedError('No table $name'));

  // Everything below runs without waiting in between, so each call is atomic.

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    final text = sql.trim();
    if (text.startsWith(RegExp('CREATE TABLE', caseSensitive: false))) {
      final table = _Table.parse(text);
      _tables.putIfAbsent(table.name, () => table);
    } else if (!text.startsWith(RegExp('CREATE INDEX', caseSensitive: false))) {
      throw UnsupportedError('SQL not supported: $sql');
    }
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async => _insert(table, values, conflictAlgorithm);

  int _insert(
    String table,
    Map<String, Object?> values,
    ConflictAlgorithm? conflictAlgorithm,
  ) {
    final id = _table(table).insert(values, conflictAlgorithm);
    _changes.notify();
    return id;
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    if (distinct != null || groupBy != null || having != null) {
      throw UnsupportedError('query(distinct, groupBy, having)');
    }
    var rows = _table(table).find(_condition(where), whereArgs ?? const []);
    if (orderBy != null) rows = _sorted(rows, orderBy);
    if (offset != null) rows = rows.skip(offset).toList();
    if (limit != null) rows = rows.take(limit).toList();
    return [
      for (final row in rows)
        UnmodifiableMapView({
          for (final c in columns ?? row.keys)
            c: row.containsKey(c)
                ? row[c]
                : throw UnsupportedError('No column $c in $table'),
        }),
    ];
  }

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async {
    if (sql.contains('sqlite_master')) {
      return [
        for (final name in _tables.keys) {'name': name},
      ];
    }
    final select = SqlParser(sql).select();
    final rows = _table(select.table).find(select.where, arguments ?? const []);
    final column = select.distinct;
    if (column == null) {
      return [
        {'COUNT(*)': rows.length},
      ];
    }
    return [
      for (final value in {for (final r in rows) r[column]}) {column: value},
    ];
  }

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async => _update(table, values, where, whereArgs, conflictAlgorithm);

  int _update(
    String table,
    Map<String, Object?> values,
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  ) {
    if (conflictAlgorithm != null) {
      throw UnsupportedError('update(conflictAlgorithm)');
    }
    final count = _table(
      table,
    ).update(_condition(where), whereArgs ?? const [], (_) => values);
    _changes.notify();
    return count;
  }

  @override
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) async =>
      _rawUpdate(sql, arguments);

  int _rawUpdate(String sql, List<Object?>? arguments) {
    final update = SqlParser(sql).update();
    final args = arguments ?? const [];
    final count = _table(update.table).update(
      update.where,
      args,
      (row) => {for (final e in update.set.entries) e.key: e.value(row, args)},
    );
    _changes.notify();
    return count;
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async => _delete(table, where, whereArgs);

  int _delete(String table, String? where, List<Object?>? whereArgs) {
    final count = _table(
      table,
    ).delete(_condition(where), whereArgs ?? const []);
    _changes.notify();
    return count;
  }

  @override
  Batch batch() => _MemoryBatch(this);

  /// Runs [action]; if it throws, everything it changed is undone.
  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) async {
    final before = _snapshot();
    try {
      return await action(_MemoryTransaction(this));
    } catch (_) {
      _restore(before);
      rethrow;
    }
  }

  Map<String, LinkedHashMap<Object, SqlRow>> _snapshot() => {
    for (final t in _tables.values) t.name: LinkedHashMap.of(t.rows),
  };

  void _restore(Map<String, LinkedHashMap<Object, SqlRow>> before) {
    before.forEach((name, rows) => _tables[name]!.rows = rows);
    _changes.notify();
  }

  final Map<String, SqlCondition> _conditions = {};

  SqlCondition? _condition(String? where) => where == null
      ? null
      : _conditions[where] ??= SqlParser(where).condition();

  static List<SqlRow> _sorted(List<SqlRow> rows, String orderBy) {
    final keys = [
      for (final part in orderBy.split(','))
        switch (part.trim().split(RegExp(r'\s+'))) {
          [final column] => (column, false),
          [final column, final way] when way.toUpperCase() == 'ASC' => (
            column,
            false,
          ),
          [final column, final way] when way.toUpperCase() == 'DESC' => (
            column,
            true,
          ),
          _ => throw UnsupportedError('ORDER BY $orderBy'),
        },
    ];
    final indexed = rows.indexed.toList()
      ..sort((x, y) {
        for (final (column, descending) in keys) {
          final a = x.$2[column];
          final b = y.$2[column];
          // SQLite puts nulls first.
          final c = a == null || b == null
              ? (a == null ? 0 : 1) - (b == null ? 0 : 1)
              : compareSqlValues(a, b);
          if (c != 0) return descending ? -c : c;
        }
        return x.$1 - y.$1;
      });
    return [for (final (_, row) in indexed) row];
  }
}

class _Changes extends ChangeNotifier {
  void notify() => notifyListeners();
}

class _Column {
  final bool real;
  final bool notNull;
  final Object? byDefault;
  const _Column({
    required this.real,
    required this.notNull,
    required this.byDefault,
  });
}

class _Table {
  final String name;
  final String key;
  final Map<String, _Column> columns;

  /// By primary key, oldest first (SQLite's row order: a replaced row moves
  /// to the end). Rows are replaced, never changed in place.
  LinkedHashMap<Object, SqlRow> rows = LinkedHashMap();

  _Table(this.name, this.key, this.columns);

  /// Reads a `CREATE TABLE` statement.
  factory _Table.parse(String sql) {
    final m = RegExp(
      r'^CREATE TABLE (?:IF NOT EXISTS )?(\w+)\s*\(([\s\S]*)\)\s*;?$',
      caseSensitive: false,
    ).firstMatch(sql);
    if (m == null) throw UnsupportedError('SQL not supported: $sql');

    String? key;
    final columns = <String, _Column>{};
    final column = RegExp(
      r'^(\w+)\s+(TEXT|INTEGER|REAL)\b([\s\S]*)$',
      caseSensitive: false,
    );
    for (final part in m[2]!.split(',')) {
      final c = column.firstMatch(part.trim());
      if (c == null) throw UnsupportedError('Column not supported: $part');
      final rest = c[3]!;
      if (rest.toUpperCase().contains('PRIMARY KEY')) key = c[1];
      final value = RegExp(
        r"DEFAULT\s+('[^']*'|-?[\d.]+)",
        caseSensitive: false,
      ).firstMatch(rest)?[1];
      columns[c[1]!] = _Column(
        real: c[2]!.toUpperCase() == 'REAL',
        notNull: rest.toUpperCase().contains('NOT NULL'),
        byDefault: value == null
            ? null
            : value.startsWith("'")
            ? value.substring(1, value.length - 1)
            : num.parse(value),
      );
    }
    if (key == null) throw UnsupportedError('No primary key: ${m[1]}');
    return _Table(m[1]!, key, columns);
  }

  Object? _stored(String column, Object? value) {
    final c = columns[column];
    if (c == null) throw UnsupportedError('No column $column in $name');
    if (value == null) {
      if (c.notNull) throw StateError('$name.$column must not be null');
      return null;
    }
    if (value is! num && value is! String) {
      throw UnsupportedError('$name.$column: ${value.runtimeType}');
    }
    return c.real && value is num ? value.toDouble() : value;
  }

  int insert(Map<String, Object?> values, ConflictAlgorithm? onConflict) {
    for (final column in values.keys) {
      if (!columns.containsKey(column)) _stored(column, null);
    }
    final row = <String, Object?>{
      for (final MapEntry(key: column, value: c) in columns.entries)
        column: _stored(
          column,
          values.containsKey(column) ? values[column] : c.byDefault,
        ),
    };
    final id = row[key];
    if (id == null) throw StateError('$name.$key must not be null');
    if (rows.containsKey(id)) {
      switch (onConflict) {
        case ConflictAlgorithm.replace:
          rows.remove(id);
        case ConflictAlgorithm.ignore:
          return 0;
        default:
          throw StateError('$name already has $key $id');
      }
    }
    rows[id] = row;
    return rows.length;
  }

  List<SqlRow> find(SqlCondition? where, List<Object?> args) {
    if (where == null) return rows.values.toList();
    if (where.keyColumn == key) {
      final row = rows[args[where.keyArg!]];
      return row != null && where.matches(row, args) ? [row] : [];
    }
    return [
      for (final row in rows.values)
        if (where.matches(row, args)) row,
    ];
  }

  int update(
    SqlCondition? where,
    List<Object?> args,
    Map<String, Object?> Function(SqlRow row) change,
  ) {
    final found = find(where, args);
    for (final row in found) {
      final updated = {
        ...row,
        for (final e in change(row).entries) e.key: _stored(e.key, e.value),
      };
      if (updated[key] != row[key]) {
        throw UnsupportedError('Changing $name.$key');
      }
      rows[row[key]!] = updated;
    }
    return found.length;
  }

  int delete(SqlCondition? where, List<Object?> args) {
    final found = find(where, args);
    for (final row in found) {
      rows.remove(row[key]);
    }
    return found.length;
  }
}

/// Inside a transaction, calls go straight to the database: it undoes them
/// if the transaction fails.
class _MemoryTransaction implements Transaction {
  final MemoryDatabase _db;
  _MemoryTransaction(this._db);

  @override
  Database get database => _db;

  @override
  Batch batch() => _db.batch();

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
    'Not supported in a web storage transaction: ${invocation.memberName}',
  );
}

class _MemoryBatch implements Batch {
  final MemoryDatabase _db;
  final List<Object? Function()> _steps = [];
  _MemoryBatch(this._db);

  @override
  int get length => _steps.length;

  @override
  void insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    final row = Map.of(values);
    _steps.add(() => _db._insert(table, row, conflictAlgorithm));
  }

  @override
  void update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    final row = Map.of(values);
    _steps.add(
      () => _db._update(table, row, where, whereArgs, conflictAlgorithm),
    );
  }

  @override
  void rawUpdate(String sql, [List<Object?>? arguments]) =>
      _steps.add(() => _db._rawUpdate(sql, arguments));

  @override
  void delete(String table, {String? where, List<Object?>? whereArgs}) =>
      _steps.add(() => _db._delete(table, where, whereArgs));

  /// All or nothing, like SQLite. Runs without waiting in between, so
  /// nothing else can change the data halfway.
  @override
  Future<List<Object?>> commit({
    bool? exclusive,
    bool? noResult,
    bool? continueOnError,
  }) async {
    if (continueOnError ?? false) {
      throw UnsupportedError('batch.commit(continueOnError)');
    }
    final before = _db._snapshot();
    final results = <Object?>[];
    try {
      for (final step in _steps) {
        results.add(step());
      }
    } catch (_) {
      _db._restore(before);
      rethrow;
    }
    return noResult ?? false ? const [] : results;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
    'Not supported in a web storage batch: ${invocation.memberName}',
  );
}
