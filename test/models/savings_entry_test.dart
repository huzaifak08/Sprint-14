import 'package:flutter_test/flutter_test.dart';

import 'package:digital_munshi/models/event_ledger_model.dart';
import 'package:digital_munshi/models/savings_entry_model.dart';
import 'package:digital_munshi/services/savings_reminder_service.dart';

SavingsEntryModel entry({
  String id = 'e1',
  double amount = 5000,
  DateTime? due,
  int? remindDays,
  int minute = defaultReminderMinuteOfDay,
  SavingsRepeat repeat = SavingsRepeat.none,
  bool done = false,
  DateTime? doneAt,
  bool deleted = false,
}) => SavingsEntryModel(
  id: id,
  eventId: 'P1',
  createdById: 'sam',
  title: 'Claude subscription',
  amount: amount,
  note: 'Pro plan',
  dueDate: due,
  reminderDaysBefore: remindDays,
  reminderMinuteOfDay: minute,
  repeat: repeat,
  isDone: done,
  doneAt: doneAt,
  createdAt: DateTime(2026, 12, 1, 9),
  isSynced: false,
  isDeleted: deleted,
);

void main() {
  group('EventKind', () {
    test('anything unknown or missing is Split Expenses', () {
      expect(EventKind.normalize('savings'), EventKind.savings);
      expect(EventKind.normalize('split'), EventKind.split);
      expect(EventKind.normalize(null), EventKind.split);
      expect(EventKind.normalize('other'), EventKind.split);
    });
  });

  group('dates', () {
    test('addMonths keeps the day, or the last day of a short month', () {
      expect(addMonths(DateTime(2027, 1, 31), 1), DateTime(2027, 2, 28));
      expect(addMonths(DateTime(2028, 1, 31), 1), DateTime(2028, 2, 29));
      expect(addMonths(DateTime(2026, 12, 15), 1), DateTime(2027, 1, 15));
      expect(addMonths(DateTime(2028, 2, 29), 12), DateTime(2029, 2, 28));
    });

    test('daysBetween counts calendar days', () {
      expect(daysBetween(DateTime(2026, 12, 4), DateTime(2026, 12, 6)), 2);
      expect(daysBetween(DateTime(2026, 12, 4), DateTime(2026, 12, 1)), -3);
      expect(daysBetween(DateTime(2026, 3, 28), DateTime(2026, 4, 2)), 5);
    });

    test('the due date is kept as a calendar day only', () {
      expect(
        entry(due: DateTime(2026, 12, 10, 18, 30)).dueDate,
        DateTime(2026, 12, 10),
      );
    });
  });

  group('repeat', () {
    test('a one-off has no next one', () {
      expect(
        entry(
          due: DateTime(2026, 12, 10),
        ).nextOccurrence(id: 'n', now: DateTime(2026, 12, 10)),
        isNull,
      );
    });

    test('without a date nothing repeats', () {
      expect(entry(repeat: SavingsRepeat.monthly).nextDueDate, isNull);
    });

    test('weekly, monthly and yearly move the date on', () {
      final due = DateTime(2027, 1, 31);
      expect(
        entry(due: due, repeat: SavingsRepeat.weekly).nextDueDate,
        DateTime(2027, 2, 7),
      );
      expect(
        entry(due: due, repeat: SavingsRepeat.monthly).nextDueDate,
        DateTime(2027, 2, 28),
      );
      expect(
        entry(due: due, repeat: SavingsRepeat.yearly).nextDueDate,
        DateTime(2028, 1, 31),
      );
    });

    test('the next one copies amount, reminder and repeat, and is open', () {
      final now = DateTime(2026, 12, 10, 12);
      final next = entry(
        due: DateTime(2026, 12, 10),
        remindDays: 2,
        minute: 9 * 60 + 30,
        repeat: SavingsRepeat.monthly,
        done: true,
        doneAt: now,
      ).nextOccurrence(id: 'n', now: now)!;
      expect(next.id, 'n');
      expect(next.amount, 5000);
      expect(next.title, 'Claude subscription');
      expect(next.note, 'Pro plan');
      expect(next.dueDate, DateTime(2027, 1, 10));
      expect(next.reminderDaysBefore, 2);
      expect(next.reminderMinuteOfDay, 9 * 60 + 30);
      expect(next.repeat, SavingsRepeat.monthly);
      expect(next.isDone, isFalse);
      expect(next.doneAt, isNull);
      expect(next.isSynced, isFalse);
    });
  });

  group('status and reminders', () {
    final now = DateTime(2026, 12, 4, 15);

    test('status by date', () {
      expect(
        entry(due: DateTime(2026, 12, 3)).statusAt(now),
        SavingsStatus.overdue,
      );
      expect(
        entry(due: DateTime(2026, 12, 4)).statusAt(now),
        SavingsStatus.upcoming,
      );
      expect(entry().statusAt(now), SavingsStatus.noDate);
      expect(
        entry(due: DateTime(2026, 12, 1), done: true).statusAt(now),
        SavingsStatus.done,
      );
    });

    test('days until due', () {
      expect(entry(due: DateTime(2026, 12, 6)).daysUntilDue(now), 2);
      expect(entry(due: DateTime(2026, 12, 1)).daysUntilDue(now), -3);
      expect(entry().daysUntilDue(now), isNull);
    });

    test('reminder goes off N days before at the chosen time', () {
      final e = entry(due: DateTime(2027, 1, 2), remindDays: 2, minute: 600);
      expect(e.hasReminder, isTrue);
      expect(e.reminderAt, DateTime(2026, 12, 31, 10));
      expect(entry(due: DateTime(2027, 1, 2)).reminderAt, isNull);
      expect(entry(remindDays: 2).hasReminder, isFalse);
    });

    test('reminder text', () {
      final e = entry(due: DateTime(2027, 1, 15), remindDays: 2);
      final text = SavingsReminderService.reminderText(e, 'Monthly bills');
      expect(text.title, 'Coming up: Claude subscription');
      expect(text.body, '5,000 due in 2 days (Fri, 15 Jan) · Monthly bills');
      final tomorrow = SavingsReminderService.reminderText(
        entry(due: DateTime(2027, 1, 15), remindDays: 1),
        '',
      );
      expect(tomorrow.body, '5,000 due tomorrow (Fri, 15 Jan)');
    });

    test('notification ids are fixed per entry and fit in 31 bits', () {
      final a = SavingsReminderService.notificationId('abc-123');
      expect(a, SavingsReminderService.notificationId('abc-123'));
      expect(a, isNot(SavingsReminderService.notificationId('abc-124')));
      expect(a, inInclusiveRange(0, 0x7fffffff));
    });
  });

  group('storage', () {
    test('cloud map round trip keeps the date as a day', () {
      final e = entry(
        due: DateTime(2027, 3, 9),
        remindDays: 5,
        repeat: SavingsRepeat.yearly,
      );
      final map = e.toMap();
      expect(map['dueDate'], '2027-03-09');
      expect(map['repeat'], 'yearly');
      final back = SavingsEntryModel.fromMap(map);
      expect(back.dueDate, DateTime(2027, 3, 9));
      expect(back.reminderDaysBefore, 5);
      expect(back.repeat, SavingsRepeat.yearly);
      expect(back.amount, 5000);
      expect(back.isSynced, isTrue);
    });

    test('local row round trip keeps sync flags', () {
      final e = entry(due: DateTime(2027, 3, 9), deleted: true);
      final back = SavingsEntryModel.fromJsonDb(e.toJsonDb());
      expect(back.isDeleted, isTrue);
      expect(back.isSynced, isFalse);
      expect(back.dueDate, DateTime(2027, 3, 9));
      expect(back.note, 'Pro plan');
    });

    test('copyWith can clear optional fields', () {
      final e = entry(due: DateTime(2027, 3, 9), remindDays: 2);
      final cleared = e.copyWith(
        clearDueDate: true,
        clearReminder: true,
        clearNote: true,
      );
      expect(cleared.dueDate, isNull);
      expect(cleared.reminderDaysBefore, isNull);
      expect(cleared.note, isNull);
    });
  });

  group('summary', () {
    final now = DateTime(2026, 12, 4, 15);

    test('totals, next due and this month', () {
      final s = computeSavingsSummary([
        entry(id: 'late', amount: 1000, due: DateTime(2026, 12, 1)),
        entry(id: 'soon', amount: 2000, due: DateTime(2026, 12, 20)),
        entry(id: 'jan', amount: 3000, due: DateTime(2027, 1, 5)),
        entry(id: 'nodate', amount: 400),
        entry(
          id: 'paid',
          amount: 500,
          due: DateTime(2026, 12, 2),
          done: true,
          doneAt: DateTime(2026, 12, 2),
        ),
        entry(
          id: 'paid-last-month',
          amount: 700,
          done: true,
          doneAt: DateTime(2026, 11, 28),
        ),
        entry(id: 'gone', amount: 9999, deleted: true),
      ], now);

      expect(s.stillToPay, 6400);
      expect(s.openCount, 4);
      expect(s.overdueCount, 1);
      expect(s.overdueAmount, 1000);
      expect(s.nextDue?.id, 'late');
      expect(s.doneThisMonth, 500);
      expect(s.leftThisMonth, 3000); // late + soon
      expect(s.monthProgress, closeTo(500 / 3500, 1e-9));
    });

    test('nothing due this month has no progress', () {
      final s = computeSavingsSummary([entry(amount: 10)], now);
      expect(s.monthProgress, isNull);
      expect(s.nextDue, isNull);
    });
  });
}
