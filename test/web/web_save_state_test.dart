import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/web/storage/memory_database.dart';
import 'package:digital_munshi/web/storage/web_save_state.dart';
import 'package:digital_munshi/web/widgets/csv.dart';

class _Changes extends ChangeNotifier {
  void notify() => notifyListeners();
}

void main() {
  late _Changes changes;
  late bool pending;
  late bool online;
  late int uploads;
  late List<bool> warnings;

  void run(void Function(FakeAsync time, WebSaveState state) body) =>
      fakeAsync((time) {
        changes = _Changes();
        pending = false;
        online = true;
        uploads = 0;
        warnings = [];
        final state = WebSaveState(
          changes: changes,
          hasPending: () async => pending,
          upload: () async {
            uploads++;
            if (online) {
              pending = false;
              changes.notify();
            }
          },
          warnBeforeLeaving: warnings.add,
        );
        body(time, state);
        state.dispose();
      });

  test('saving, then saved, with a warning in between', () {
    run((time, state) {
      expect(state.value, SaveStatus.saved);
      pending = true;
      changes.notify();
      time.flushMicrotasks();
      expect(state.value, SaveStatus.saving);
      expect(warnings, [true]);
      pending = false;
      changes.notify();
      time.flushMicrotasks();
      expect(state.value, SaveStatus.saved);
      expect(warnings, [true, false]);
      time.elapse(const Duration(minutes: 5));
      expect(uploads, 0);
    });
  });

  test('says when it is not saved, and keeps trying', () {
    run((time, state) {
      online = false;
      pending = true;
      changes.notify();
      time.elapse(const Duration(seconds: 13));
      expect(state.value, SaveStatus.notSaved);
      time.elapse(const Duration(minutes: 1));
      expect(uploads, 3);
      expect(state.value, SaveStatus.notSaved);
      online = true;
      time.elapse(const Duration(seconds: 20));
      expect(state.value, SaveStatus.saved);
      expect(warnings.last, isFalse);
    });
  });

  test('flush waits for the upload, but not forever', () {
    run((time, state) {
      bool? saved;
      state.flush().then((v) => saved = v);
      time.flushMicrotasks();
      expect(saved, isTrue); // nothing to wait for

      online = false;
      pending = true;
      changes.notify();
      time.flushMicrotasks();
      saved = null;
      state.flush().then((v) => saved = v);
      time.elapse(const Duration(seconds: 7));
      expect(saved, isNull);
      time.elapse(const Duration(seconds: 2));
      expect(saved, isFalse);

      online = true;
      state.flush().then((v) => saved = v);
      time.elapse(const Duration(seconds: 1));
      expect(saved, isTrue);
    });
  });

  test('the web storage reports every kind of write', () async {
    await resetWebStorage();
    addTearDown(() => LocalCacheManager.database = null);
    final db = LocalCacheManager.database! as MemoryDatabase;
    var n = 0;
    db.changes.addListener(() => n++);
    Future<void> writes(Future<void> Function() action) async {
      final before = n;
      await action();
      expect(n, greaterThan(before));
    }

    final row = {
      'id': 'a',
      'title': 'x',
      'amount': 1.0,
      'category': 'c',
      'isIncome': 1,
      'paymentMethod': 'Cash',
      'dateTime': '2026',
      'isSynced': 0,
      'isDeleted': 0,
    };
    await writes(() => db.insert('ledgers', row));
    expect(await LocalCacheManager.hasUnsyncedData(), isTrue);
    await writes(() => db.update('ledgers', {'isSynced': 1}));
    expect(await LocalCacheManager.hasUnsyncedData(), isFalse);
    await writes(() => db.delete('ledgers'));
    await writes(
      () => (db.batch()..insert('ledgers', row)).commit(noResult: true),
    );
  });

  test('CSV keeps numbers, quotes text and disarms formulas', () {
    expect(
      toCsv(
        ['Name', 'Amount'],
        [
          ['a "b", c', 12.5],
          ['=SUM(A1)', -3],
          ['دکان', 1200.0],
        ],
      ),
      '\u{FEFF}Name,Amount\r\n'
      '"a ""b"", c",12.50\r\n'
      "'=SUM(A1),-3\r\n"
      'دکان,1200\r\n',
    );
  });
}
