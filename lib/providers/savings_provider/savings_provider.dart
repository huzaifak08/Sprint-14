import 'dart:async';
import 'dart:developer' as dev;

import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderListenableSelect;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/cache/sync/sync_merge.dart';
import 'package:digital_munshi/cache/tables/savings_entry_table.dart';
import 'package:digital_munshi/models/savings_entry_model.dart';
import 'package:digital_munshi/providers/event_ledger_provider/event_ledger_provider.dart';
import 'package:digital_munshi/services/event_ledger_service.dart';
import 'package:digital_munshi/services/savings_reminder_service.dart';

part 'savings_provider.g.dart';

/// The planned payments of one Savings Planner event.
///
/// Cache first, then kept live from the cloud. Every change is saved on the
/// phone straight away, uploaded by the event sync, and its reminder is
/// scheduled or cancelled at once.
@Riverpod(keepAlive: true)
class SavingsEntries extends _$SavingsEntries {
  final _service = EventLedgerService();
  final _reminders = SavingsReminderService.instance;
  StreamSubscription<List<SavingsEntryModel>>? _cloud;

  Timer? _retry;
  int _failures = 0;

  @override
  Future<List<SavingsEntryModel>> build(String eventId) async {
    ref.onDispose(() {
      _cloud?.cancel();
      _retry?.cancel();
    });
    // Signed out (see AuthController._endSession): rebuilding cancels the
    // stream above, and nothing listens until someone signs in again.
    final uid = ref.watch(authControllerProvider.select((s) => s.value?.uid));
    if (uid == null) return const [];
    final cached = await SavingsEntryTable.getByEvent(eventId);
    _listen(eventId);
    return cached;
  }

  void _listen(String eventId) {
    _retry?.cancel();
    _cloud?.cancel();
    _cloud = _service.streamSavingsEntries(eventId).listen(
      (cloud) async {
        _failures = 0;
        final result = await mergeSavingsEntries(eventId, cloud);
        state = AsyncData(result);
        // Changes from another device: keep this phone's reminders in step.
        for (final e in result) {
          await _reminders.schedule(e, eventTitle: _eventTitle());
        }
      },
      // A refused listen ends for good. That happens when the planner opens
      // before the event itself reached the cloud (the rules check the
      // event's creator), or while offline. Try again later, waiting longer
      // each time (5 s up to 5 min); cached entries stay on screen meanwhile.
      onError: (e) {
        dev.log('Savings stream broken: $e', name: 'SavingsEntries');
        _failures++;
        final seconds = (5 << (_failures - 1).clamp(0, 6)).clamp(5, 300);
        _retry = Timer(Duration(seconds: seconds), () => _listen(eventId));
      },
    );
  }

  String _eventTitle() {
    final ledgers = ref.read(eventLedgerProvider).value ?? const [];
    return ledgers.where((l) => l.id == eventId).firstOrNull?.title ?? '';
  }

  List<SavingsEntryModel> get _current => state.value ?? const [];

  Future<void> _saveLocal(SavingsEntryModel entry) async {
    await SavingsEntryTable.save(entry);
    state = AsyncData([
      for (final e in _current)
        if (e.id != entry.id) e,
      if (!entry.isDeleted) entry,
    ]);
    if (entry.isDeleted) {
      await _reminders.cancel(entry.id);
    } else {
      await _reminders.schedule(entry, eventTitle: _eventTitle());
    }
  }

  void _sync() =>
      ref.read(eventLedgerProvider.notifier).syncPendingRecordsToCloud();

  /// Adds a new planned payment.
  Future<void> add(SavingsEntryModel entry) async {
    await _saveLocal(
      entry.copyWith(
        isSynced: false,
        isDeleted: false,
        updatedAt: DateTime.now(),
      ),
    );
    _sync();
  }

  /// Saves changes to an existing one.
  Future<void> edit(SavingsEntryModel entry) async {
    await _saveLocal(
      entry.copyWith(isSynced: false, updatedAt: DateTime.now()),
    );
    _sync();
  }

  Future<void> remove(String entryId) async {
    final entry = _current.where((e) => e.id == entryId).firstOrNull;
    if (entry == null) return;
    await _saveLocal(
      entry.copyWith(
        isDeleted: true,
        isSynced: false,
        updatedAt: DateTime.now(),
      ),
    );
    _sync();
  }

  /// Marks [entry] done. A repeating entry gets its next one planned (same
  /// amount, next date); that one is returned so it can be undone.
  Future<SavingsEntryModel?> markDone(SavingsEntryModel entry) async {
    final now = DateTime.now();
    await _saveLocal(
      entry.copyWith(
        isDone: true,
        doneAt: now,
        isSynced: false,
        updatedAt: now,
      ),
    );
    final next = entry.nextOccurrence(id: const Uuid().v4(), now: now);
    if (next != null) await _saveLocal(next);
    _sync();
    return next;
  }

  /// Back to not done (also used to undo [markDone]); removes the next one
  /// [markDone] planned, if given.
  Future<void> markNotDone(
    SavingsEntryModel entry, {
    SavingsEntryModel? plannedNext,
  }) async {
    await _saveLocal(
      entry.copyWith(
        isDone: false,
        clearDoneAt: true,
        isSynced: false,
        updatedAt: DateTime.now(),
      ),
    );
    if (plannedNext != null) {
      await _saveLocal(plannedNext.copyWith(isDeleted: true, isSynced: false));
    }
    _sync();
  }

  /// Flips the sync flag on entries already shown.
  void markSynced(Set<String> ids) {
    final current = state.value;
    if (current == null) return;
    state = AsyncData([
      for (final e in current)
        if (ids.contains(e.id)) e.copyWith(isSynced: true) else e,
    ]);
  }
}

/// Merges the cloud entries of [eventId] into the cache, keeping changes not
/// uploaded yet, and returns what should be shown. Entries removed in the
/// cloud are dropped and their reminders cancelled.
Future<List<SavingsEntryModel>> mergeSavingsEntries(
  String eventId,
  List<SavingsEntryModel> cloud,
) async {
  final local = await SavingsEntryTable.getAllRowsByEvent(eventId);
  final result = mergeCloudWithLocal<SavingsEntryModel>(
    cloud: cloud,
    local: local,
    idOf: (e) => e.id,
    isSynced: (e) => e.isSynced,
    isDeleted: (e) => e.isDeleted,
    markSynced: (e) => e.copyWith(isSynced: true),
  );
  await SavingsEntryTable.saveAll(result.toSave);
  await LocalCacheManager.removeSynced(
    SavingsEntryTable.tableName,
    result.toRemove,
  );
  for (final id in result.toRemove) {
    await SavingsReminderService.instance.cancel(id);
  }
  // Not result.visible: something may have changed since it was read.
  return SavingsEntryTable.getByEvent(eventId);
}

/// Pulls the entries of these planners from the cloud (including ones not
/// open on screen) so reminders made on another phone are scheduled here.
Future<void> refreshSavingsFromCloud(Iterable<String> eventIds) async {
  final service = EventLedgerService();
  for (final id in eventIds) {
    try {
      await mergeSavingsEntries(id, await service.getSavingsEntries(id));
    } catch (e) {
      dev.log('Savings refresh failed for $id: $e', name: 'SavingsEntries');
    }
  }
  await SavingsReminderService.instance.rescheduleAll();
}
