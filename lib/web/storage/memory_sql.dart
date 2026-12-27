/// The small part of SQL the cache tables use, run on rows held in memory.
///
/// Anything outside it throws [UnsupportedError]: a query that isn't
/// understood must never return wrong data quietly.
library;

typedef SqlRow = Map<String, Object?>;
typedef SqlValue = Object? Function(SqlRow row, List<Object?> args);

/// A parsed `WHERE` condition.
class SqlCondition {
  final SqlValue _test;

  /// Set when the condition can only match rows whose [keyColumn] equals
  /// argument [keyArg], so a row can be found by its key.
  final String? keyColumn;
  final int? keyArg;

  const SqlCondition(this._test, this.keyColumn, this.keyArg);

  bool matches(SqlRow row, List<Object?> args) =>
      _truth(_test(row, args)) == true;
}

/// `UPDATE table SET column = expression, ... [WHERE ...]`
class SqlUpdate {
  final String table;
  final Map<String, SqlValue> set;
  final SqlCondition? where;
  const SqlUpdate(this.table, this.set, this.where);
}

/// `SELECT COUNT(*) | DISTINCT column FROM table [WHERE ...]`
class SqlSelect {
  final String table;

  /// The column of a `SELECT DISTINCT`; null for `SELECT COUNT(*)`.
  final String? distinct;
  final SqlCondition? where;
  const SqlSelect(this.table, this.distinct, this.where);
}

bool? _truth(Object? value) {
  if (value == null || value is bool) return value as bool?;
  throw UnsupportedError('Not a true/false condition: $value');
}

/// SQLite ordering of two values that aren't null.
int compareSqlValues(Object a, Object b) {
  if (a is num && b is num) return a.compareTo(b);
  if (a is String && b is String) return a.compareTo(b);
  throw UnsupportedError(
    'Comparing ${a.runtimeType} with ${b.runtimeType} is not supported',
  );
}

class SqlParser {
  final String sql;
  final List<String> _tokens;
  int _at = 0;
  int _params = 0;
  int _depth = 0;

  // The first comparison of the condition being read, if it is
  // `column = ?` and nothing around it can match without it.
  bool _sawComparison = false;
  String? _keyColumn;
  int? _keyArg;

  SqlParser(this.sql) : _tokens = _split(sql);

  static final _token = RegExp(
    r"\s*('(?:[^']|'')*'|[A-Za-z_][A-Za-z0-9_]*|\d+(?:\.\d+)?|<>|!=|<=|>=|[?=<>(),*+;-])",
  );

  static List<String> _split(String sql) {
    final out = <String>[];
    var at = 0;
    final text = sql.trimRight();
    while (at < text.length) {
      final m = _token.matchAsPrefix(text, at);
      if (m == null) throw UnsupportedError('SQL not supported: $sql');
      out.add(m[1]!);
      at = m.end;
    }
    if (out.isNotEmpty && out.last == ';') out.removeLast();
    return out;
  }

  Never _fail() => throw UnsupportedError('SQL not supported: $sql');

  bool get _done => _at >= _tokens.length;
  String get _peek => _done ? '' : _tokens[_at].toUpperCase();

  bool _take(String token) {
    if (_peek != token) return false;
    _at++;
    return true;
  }

  void _need(String token) {
    if (!_take(token)) _fail();
  }

  String _name() {
    if (_done || !RegExp(r'^[A-Za-z_]').hasMatch(_tokens[_at])) _fail();
    return _tokens[_at++];
  }

  // ---- Statements ----

  SqlCondition condition() {
    final c = _condition();
    if (!_done) _fail();
    return c;
  }

  SqlUpdate update() {
    _need('UPDATE');
    final table = _name();
    _need('SET');
    final set = <String, SqlValue>{};
    do {
      final column = _name();
      _need('=');
      set[column] = _sum();
    } while (_take(','));
    final where = _take('WHERE') ? _condition() : null;
    if (!_done) _fail();
    return SqlUpdate(table, set, where);
  }

  SqlSelect select() {
    _need('SELECT');
    String? distinct;
    if (_take('DISTINCT')) {
      distinct = _name();
    } else {
      _need('COUNT');
      _need('(');
      _need('*');
      _need(')');
    }
    _need('FROM');
    final table = _name();
    final where = _take('WHERE') ? _condition() : null;
    if (!_done) _fail();
    return SqlSelect(table, distinct, where);
  }

  // ---- Expressions ----

  SqlCondition _condition() {
    _sawComparison = false;
    _keyColumn = null;
    _keyArg = null;
    final test = _or();
    return SqlCondition(test, _keyColumn, _keyArg);
  }

  SqlValue _or() {
    var left = _and();
    while (_take('OR')) {
      if (_depth == 0) {
        _keyColumn = null;
        _keyArg = null;
      }
      final a = left;
      final b = _and();
      left = (row, args) {
        final x = _truth(a(row, args));
        final y = _truth(b(row, args));
        if (x == true || y == true) return true;
        return x == null || y == null ? null : false;
      };
    }
    return left;
  }

  SqlValue _and() {
    var left = _comparison();
    while (_take('AND')) {
      final a = left;
      final b = _comparison();
      left = (row, args) {
        final x = _truth(a(row, args));
        if (x == false) return false;
        final y = _truth(b(row, args));
        if (y == false) return false;
        return x == null || y == null ? null : true;
      };
    }
    return left;
  }

  static const _comparisons = {'=', '!=', '<>', '<', '<=', '>', '>='};

  SqlValue _comparison() {
    final start = _at;
    final left = _sum();
    if (_take('IS')) {
      final not = _take('NOT');
      _need('NULL');
      _sawComparison = true;
      return (row, args) => (left(row, args) == null) != not;
    }
    if (!_comparisons.contains(_peek)) return left;
    final op = _tokens[_at++];
    final param = _params;
    final right = _sum();

    if (!_sawComparison &&
        _depth == 0 &&
        op == '=' &&
        _at - start == 3 &&
        _tokens[_at - 1] == '?') {
      _keyColumn = _tokens[start];
      _keyArg = param;
    }
    _sawComparison = true;

    return (row, args) {
      final a = left(row, args);
      final b = right(row, args);
      if (a == null || b == null) return null;
      final c = compareSqlValues(a, b);
      return switch (op) {
        '=' => c == 0,
        '!=' || '<>' => c != 0,
        '<' => c < 0,
        '<=' => c <= 0,
        '>' => c > 0,
        _ => c >= 0,
      };
    };
  }

  SqlValue _sum() {
    var left = _value();
    while (_peek == '+' || _peek == '-') {
      final minus = _tokens[_at++] == '-';
      final a = left;
      final b = _value();
      left = (row, args) {
        final x = a(row, args) as num?;
        final y = b(row, args) as num?;
        if (x == null || y == null) return null;
        return minus ? x - y : x + y;
      };
    }
    return left;
  }

  SqlValue _value() {
    if (_done) _fail();
    final token = _tokens[_at];

    if (_take('?')) {
      final i = _params++;
      return (_, args) => args[i];
    }
    if (_take('NULL')) return (_, _) => null;
    if (_take('(')) {
      _depth++;
      final inner = _or();
      _depth--;
      _need(')');
      return inner;
    }
    if (_take('ABS')) {
      _need('(');
      final inner = _sum();
      _need(')');
      return (row, args) => (inner(row, args) as num?)?.abs();
    }
    if (_take('CASE')) {
      _need('WHEN');
      final test = _or();
      _need('THEN');
      final yes = _sum();
      _need('ELSE');
      final no = _sum();
      _need('END');
      return (row, args) =>
          _truth(test(row, args)) == true ? yes(row, args) : no(row, args);
    }
    if (token.startsWith("'")) {
      _at++;
      final text = token.substring(1, token.length - 1).replaceAll("''", "'");
      return (_, _) => text;
    }
    final number = num.tryParse(token);
    if (number != null) {
      _at++;
      return (_, _) => number;
    }
    if (_keywords.contains(_peek)) _fail();
    final column = _name();
    if (_peek == '(') _fail(); // a function that isn't supported
    return (row, _) {
      if (!row.containsKey(column)) {
        throw UnsupportedError('No column $column (in "$sql")');
      }
      return row[column];
    };
  }

  static const _keywords = {
    'AND', 'OR', 'NOT', 'IN', 'LIKE', 'BETWEEN', 'WHERE', 'SELECT', 'FROM', //
    'SET', 'WHEN', 'THEN', 'ELSE', 'END', 'IS', 'ORDER', 'GROUP', 'LIMIT',
  };
}
