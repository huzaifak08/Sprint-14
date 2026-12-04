import 'package:cloud_firestore/cloud_firestore.dart';

/// How often a planned payment comes back. Stored by id; never rename one.
enum SavingsRepeat {
  none('none', 'Once'),
  weekly('weekly', 'Weekly'),
  monthly('monthly', 'Monthly'),
  yearly('yearly', 'Yearly');

  const SavingsRepeat(this.id, this.label);
  final String id;
  final String label;

  static SavingsRepeat fromId(Object? raw) => SavingsRepeat.values.firstWhere(
    (r) => r.id == raw,
    orElse: () => SavingsRepeat.none,
  );
}

/// Where a planned payment stands on a given day.
enum SavingsStatus { overdue, upcoming, noDate, done }

/// Reminder time used when none was picked: 10:00 AM.
const int defaultReminderMinuteOfDay = 10 * 60;

/// Quick picks for "remind me N days before".
const List<int> reminderDayChoices = [1, 2, 5];

/// One planned payment in a Savings Planner event, e.g.
/// "Claude subscription · 5,000 · due 10 Jan · monthly · remind 2 days before".
class SavingsEntryModel {
  final String id;
  final String eventId;

  /// Who added it (kept so the planner can be shared later).
  final String createdById;

  /// What the money is for.
  final String title;
  final double amount;
  final String? note;

  /// The expected date (a calendar day, no time). Null = no date yet.
  final DateTime? dueDate;

  /// Remind this many days before [dueDate]. Null = no reminder.
  final int? reminderDaysBefore;

  /// Time of day for the reminder, in minutes after midnight.
  final int reminderMinuteOfDay;

  final SavingsRepeat repeat;
  final bool isDone;
  final DateTime? doneAt;
  final DateTime createdAt;
  final DateTime? updatedAt;

  // Sync fields (local only)
  final bool isSynced;
  final bool isDeleted;
  final DateTime? lastSyncAttempt;

  SavingsEntryModel({
    required this.id,
    required this.eventId,
    required this.createdById,
    required this.title,
    required this.amount,
    this.note,
    DateTime? dueDate,
    this.reminderDaysBefore,
    this.reminderMinuteOfDay = defaultReminderMinuteOfDay,
    this.repeat = SavingsRepeat.none,
    this.isDone = false,
    this.doneAt,
    required this.createdAt,
    this.updatedAt,
    required this.isSynced,
    this.isDeleted = false,
    this.lastSyncAttempt,
  }) : dueDate = dueDate == null ? null : dateOnly(dueDate);

  // ===================== Derived =====================

  /// A reminder needs a date to count back from.
  bool get hasReminder => reminderDaysBefore != null && dueDate != null;

  /// When the reminder goes off, or null without one.
  DateTime? get reminderAt {
    final due = dueDate;
    final days = reminderDaysBefore;
    if (due == null || days == null) return null;
    return DateTime(
      due.year,
      due.month,
      due.day - days,
      reminderMinuteOfDay ~/ 60,
      reminderMinuteOfDay % 60,
    );
  }

  SavingsStatus statusAt(DateTime now) {
    if (isDone) return SavingsStatus.done;
    final due = dueDate;
    if (due == null) return SavingsStatus.noDate;
    return due.isBefore(dateOnly(now))
        ? SavingsStatus.overdue
        : SavingsStatus.upcoming;
  }

  /// Whole days from today to [dueDate] (negative when overdue).
  int? daysUntilDue(DateTime now) {
    final due = dueDate;
    if (due == null) return null;
    return daysBetween(dateOnly(now), due);
  }

  /// The date the next one is due, for a repeating entry with a date.
  DateTime? get nextDueDate {
    final due = dueDate;
    return due == null ? null : nextDueAfter(due, repeat);
  }

  /// The next one of a repeating entry: same amount, purpose, note,
  /// reminder and repeat, due on [nextDueDate]. Null if it doesn't repeat.
  SavingsEntryModel? nextOccurrence({
    required String id,
    required DateTime now,
  }) {
    final next = nextDueDate;
    if (next == null) return null;
    return SavingsEntryModel(
      id: id,
      eventId: eventId,
      createdById: createdById,
      title: title,
      amount: amount,
      note: note,
      dueDate: next,
      reminderDaysBefore: reminderDaysBefore,
      reminderMinuteOfDay: reminderMinuteOfDay,
      repeat: repeat,
      createdAt: now,
      updatedAt: now,
      isSynced: false,
    );
  }

  // ===================== copyWith =====================
  SavingsEntryModel copyWith({
    String? title,
    double? amount,
    String? note,
    bool clearNote = false,
    DateTime? dueDate,
    bool clearDueDate = false,
    int? reminderDaysBefore,
    bool clearReminder = false,
    int? reminderMinuteOfDay,
    SavingsRepeat? repeat,
    bool? isDone,
    DateTime? doneAt,
    bool clearDoneAt = false,
    DateTime? updatedAt,
    bool? isSynced,
    bool? isDeleted,
    DateTime? lastSyncAttempt,
  }) {
    return SavingsEntryModel(
      id: id,
      eventId: eventId,
      createdById: createdById,
      title: title ?? this.title,
      amount: amount ?? this.amount,
      note: clearNote ? null : (note ?? this.note),
      dueDate: clearDueDate ? null : (dueDate ?? this.dueDate),
      reminderDaysBefore: clearReminder
          ? null
          : (reminderDaysBefore ?? this.reminderDaysBefore),
      reminderMinuteOfDay: reminderMinuteOfDay ?? this.reminderMinuteOfDay,
      repeat: repeat ?? this.repeat,
      isDone: isDone ?? this.isDone,
      doneAt: clearDoneAt ? null : (doneAt ?? this.doneAt),
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isSynced: isSynced ?? this.isSynced,
      isDeleted: isDeleted ?? this.isDeleted,
      lastSyncAttempt: lastSyncAttempt ?? this.lastSyncAttempt,
    );
  }

  // ===================== FIRESTORE =====================
  // The due date is stored as 'yyyy-MM-dd' so it stays the same calendar
  // day on every phone, whatever its time zone.
  Map<String, dynamic> toMap() => {
    'id': id,
    'eventId': eventId,
    'createdById': createdById,
    'title': title,
    'amount': amount,
    'note': note,
    'dueDate': _dayKey(dueDate),
    'reminderDaysBefore': reminderDaysBefore,
    'reminderMinuteOfDay': reminderMinuteOfDay,
    'repeat': repeat.id,
    'isDone': isDone,
    'doneAt': doneAt == null ? null : Timestamp.fromDate(doneAt!),
    'createdAt': Timestamp.fromDate(createdAt),
    'updatedAt': updatedAt == null ? null : Timestamp.fromDate(updatedAt!),
  };

  factory SavingsEntryModel.fromMap(Map<String, dynamic> map) {
    return SavingsEntryModel(
      id: map['id']?.toString() ?? '',
      eventId: map['eventId']?.toString() ?? '',
      createdById: map['createdById']?.toString() ?? '',
      title: map['title']?.toString() ?? '',
      amount: (map['amount'] as num?)?.toDouble() ?? 0,
      note: map['note'] as String?,
      dueDate: _parseDay(map['dueDate']),
      reminderDaysBefore: (map['reminderDaysBefore'] as num?)?.toInt(),
      reminderMinuteOfDay:
          (map['reminderMinuteOfDay'] as num?)?.toInt() ??
          defaultReminderMinuteOfDay,
      repeat: SavingsRepeat.fromId(map['repeat']),
      isDone: map['isDone'] == true,
      doneAt: _parseTime(map['doneAt']),
      createdAt: _parseTime(map['createdAt']) ?? DateTime.now(),
      updatedAt: _parseTime(map['updatedAt']),
      isSynced: true,
    );
  }

  // ===================== LOCAL DB (SQLite) =====================
  Map<String, dynamic> toJsonDb() => {
    'id': id,
    'eventId': eventId,
    'createdById': createdById,
    'title': title,
    'amount': amount,
    'note': note,
    'dueDate': _dayKey(dueDate),
    'reminderDaysBefore': reminderDaysBefore,
    'reminderMinuteOfDay': reminderMinuteOfDay,
    'repeat': repeat.id,
    'isDone': isDone ? 1 : 0,
    'doneAt': doneAt?.toIso8601String(),
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt?.toIso8601String(),
    'isSynced': isSynced ? 1 : 0,
    'isDeleted': isDeleted ? 1 : 0,
    'lastSyncAttempt': lastSyncAttempt?.toIso8601String(),
  };

  factory SavingsEntryModel.fromJsonDb(Map<String, dynamic> json) {
    return SavingsEntryModel(
      id: json['id'].toString(),
      eventId: json['eventId']?.toString() ?? '',
      createdById: json['createdById']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      amount: (json['amount'] as num?)?.toDouble() ?? 0,
      note: json['note'] as String?,
      dueDate: _parseDay(json['dueDate']),
      reminderDaysBefore: (json['reminderDaysBefore'] as num?)?.toInt(),
      reminderMinuteOfDay:
          (json['reminderMinuteOfDay'] as num?)?.toInt() ??
          defaultReminderMinuteOfDay,
      repeat: SavingsRepeat.fromId(json['repeat']),
      isDone: (json['isDone'] ?? 0) == 1,
      doneAt: _parseTime(json['doneAt']),
      createdAt: _parseTime(json['createdAt']) ?? DateTime.now(),
      updatedAt: _parseTime(json['updatedAt']),
      isSynced: (json['isSynced'] ?? 0) == 1,
      isDeleted: (json['isDeleted'] ?? 0) == 1,
      lastSyncAttempt: _parseTime(json['lastSyncAttempt']),
    );
  }

  static String? _dayKey(DateTime? d) => d == null
      ? null
      : '${d.year.toString().padLeft(4, '0')}-'
            '${d.month.toString().padLeft(2, '0')}-'
            '${d.day.toString().padLeft(2, '0')}';

  static DateTime? _parseDay(Object? v) {
    if (v is Timestamp) return dateOnly(v.toDate());
    if (v is! String || v.isEmpty) return null;
    final parts = v.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  static DateTime? _parseTime(Object? v) {
    if (v is Timestamp) return v.toDate();
    if (v is String) return DateTime.tryParse(v);
    return null;
  }
}

// ===================== Date helpers =====================

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Calendar days from [from] to [to] (both date-only), safe across
/// daylight-saving changes.
int daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// [d] moved by [months], keeping the day where the month allows it
/// (31 Jan + 1 month = 28/29 Feb).
DateTime addMonths(DateTime d, int months) {
  final first = DateTime(d.year, d.month + months);
  final lastDay = DateTime(first.year, first.month + 1, 0).day;
  return DateTime(first.year, first.month, d.day > lastDay ? lastDay : d.day);
}

/// The date after [due] that a [repeat] entry comes back, or null for once.
DateTime? nextDueAfter(DateTime due, SavingsRepeat repeat) => switch (repeat) {
  SavingsRepeat.none => null,
  SavingsRepeat.weekly => DateTime(due.year, due.month, due.day + 7),
  SavingsRepeat.monthly => addMonths(due, 1),
  SavingsRepeat.yearly => addMonths(due, 12),
};

// ===================== Summary =====================

/// Headline figures for a Savings Planner screen.
class SavingsSummary {
  /// Everything not done yet.
  final double stillToPay;
  final int openCount;
  final int overdueCount;
  final double overdueAmount;

  /// The soonest open entry with a date (overdue ones first).
  final SavingsEntryModel? nextDue;

  /// Marked done this calendar month.
  final double doneThisMonth;

  /// Still open and due by the end of this month (incl. overdue).
  final double leftThisMonth;

  const SavingsSummary({
    required this.stillToPay,
    required this.openCount,
    required this.overdueCount,
    required this.overdueAmount,
    required this.nextDue,
    required this.doneThisMonth,
    required this.leftThisMonth,
  });

  /// Share of this month's payments already done (0..1), or null when
  /// nothing is due this month.
  double? get monthProgress {
    final total = doneThisMonth + leftThisMonth;
    return total <= 0 ? null : doneThisMonth / total;
  }
}

SavingsSummary computeSavingsSummary(
  Iterable<SavingsEntryModel> entries,
  DateTime now,
) {
  final monthEnd = DateTime(now.year, now.month + 1, 0);
  var stillToPay = 0.0, overdueAmount = 0.0;
  var doneThisMonth = 0.0, leftThisMonth = 0.0;
  var openCount = 0, overdueCount = 0;
  SavingsEntryModel? nextDue;

  for (final e in entries) {
    if (e.isDeleted) continue;
    if (e.isDone) {
      final at = e.doneAt;
      if (at != null && at.year == now.year && at.month == now.month) {
        doneThisMonth += e.amount;
      }
      continue;
    }
    openCount++;
    stillToPay += e.amount;
    final due = e.dueDate;
    if (due == null) continue;
    if (e.statusAt(now) == SavingsStatus.overdue) {
      overdueCount++;
      overdueAmount += e.amount;
    }
    if (!due.isAfter(monthEnd)) leftThisMonth += e.amount;
    if (nextDue == null || due.isBefore(nextDue.dueDate!)) nextDue = e;
  }

  return SavingsSummary(
    stillToPay: stillToPay,
    openCount: openCount,
    overdueCount: overdueCount,
    overdueAmount: overdueAmount,
    nextDue: nextDue,
    doneThisMonth: doneThisMonth,
    leftThisMonth: leftThisMonth,
  );
}
