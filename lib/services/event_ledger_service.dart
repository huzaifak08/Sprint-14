import 'dart:developer' as dev;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/models/event_ledger_model.dart';
import 'package:digital_munshi/models/event_participant_model.dart';
import 'package:digital_munshi/models/event_transaction_model.dart';
import 'package:digital_munshi/models/savings_entry_model.dart';
import 'package:digital_munshi/models/settlement_milestone_model.dart';

class EventLedgerService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  // Root Database Reference Hooks
  CollectionReference<Map<String, dynamic>> get _ledgerRef =>
      _firestore.collection(eventLedgersCollection);

  CollectionReference<Map<String, dynamic>> get _participantRef =>
      _firestore.collection(eventParticipantsCollection);

  CollectionReference<Map<String, dynamic>> get _transactionRef =>
      _firestore.collection(transactionsCollection);

  CollectionReference<Map<String, dynamic>> get _milestoneRef =>
      _firestore.collection(milestonesCollection);

  CollectionReference<Map<String, dynamic>> get _savingsRef =>
      _firestore.collection(savingsEntriesCollection);

  // =========================================================================
  // 1. EVENT LEDGER ENVELOPE OPERATIONS
  // =========================================================================

  Future<bool> saveLedger({required EventLedgerModel ledger}) async {
    try {
      dev.log(
        "Syncing Event Ledger Envelope: ${ledger.title}",
        name: "EventLedgerService",
      );
      await _ledgerRef
          .doc(ledger.id)
          .set(ledger.toMap(), SetOptions(merge: true));
      return true;
    } catch (e) {
      dev.log(
        "Firestore Event Ledger Sync Error: $e",
        name: "EventLedgerService",
      );
      return false;
    }
  }

  Future<List<EventLedgerModel>> getLedgersForUser(String userId) async {
    try {
      dev.log(
        "Resolving ledger workspace registrations for user UID: $userId",
        name: "EventLedgerService",
      );

      // Only a ledger's creator may read it (firestore.rules; other members
      // are names on the roster), so ask for exactly those. Going through
      // the user's participant links instead requested ledgers they can't
      // read, or that were deleted, and each was refused.
      final snapshot = await _ledgerRef
          .where('creatorId', isEqualTo: userId)
          .get();

      return [
        for (final doc in snapshot.docs)
          EventLedgerModel.fromMap({...doc.data(), 'id': doc.id}),
      ];
    } catch (e) {
      dev.log(
        "Failed fetching user linked workspaces: $e",
        name: "EventLedgerService",
      );
      throw Exception(e.toString());
    }
  }

  Future<bool> deleteLedgerData({required String ledgerId}) async {
    try {
      dev.log(
        "Hard purging Ledger Envelope shell from Cloud: $ledgerId",
        name: "EventLedgerService",
      );
      await _ledgerRef.doc(ledgerId).delete();
      return true;
    } catch (e) {
      dev.log("Cloud Ledger Deletion Failure: $e", name: "EventLedgerService");
      return false;
    }
  }

  // =========================================================================
  // 2. ROSTER PARTICIPANTS PIPELINES
  // =========================================================================

  Future<bool> saveParticipant({
    required EventParticipantModel participant,
  }) async {
    try {
      await _participantRef
          .doc(participant.id)
          .set(participant.toMap(), SetOptions(merge: true));
      return true;
    } catch (e) {
      dev.log("Participant Cloud Sink Error: $e", name: "EventLedgerService");
      return false;
    }
  }

  Stream<List<EventParticipantModel>> streamParticipants(String eventId) {
    return _participantRef.where('eventId', isEqualTo: eventId).snapshots().map(
      (snapshot) {
        return snapshot.docs
            .map((doc) => EventParticipantModel.fromMap(doc.data()))
            .toList();
      },
    );
  }

  Future<bool> removeParticipant({required String participantId}) async {
    try {
      await _participantRef.doc(participantId).delete();
      return true;
    } catch (e) {
      dev.log(
        "Failed offboarding cloud participant record: $e",
        name: "EventLedgerService",
      );
      return false;
    }
  }

  // =========================================================================
  // 3. EVENT TRANSACTIONS LEDGERS (SPLIT MATRIX ENGINE)
  // =========================================================================

  Future<bool> saveTransaction({
    required EventTransactionModel transaction,
  }) async {
    try {
      await _transactionRef
          .doc(transaction.id)
          .set(transaction.toMap(), SetOptions(merge: true));
      return true;
    } catch (e) {
      dev.log("Transaction Cloud Sink Error: $e", name: "EventLedgerService");
      return false;
    }
  }

  Stream<List<EventTransactionModel>> streamActiveTransactions(String eventId) {
    return _transactionRef
        .where('eventId', isEqualTo: eventId)
        .where('milestoneId', isNull: true)
        .snapshots()
        .map((snapshot) {
          return snapshot.docs
              .map((doc) => EventTransactionModel.fromMap(doc.data()))
              .toList();
        });
  }

  Future<bool> deleteTransactionData({required String transactionId}) async {
    try {
      await _transactionRef.doc(transactionId).delete();
      return true;
    } catch (e) {
      dev.log(
        "Failed removing split transaction from cloud: $e",
        name: "EventLedgerService",
      );
      return false;
    }
  }

  // =========================================================================
  // 4. MILESTONE SETTLEMENT ARCHIVE CONTROL
  // =========================================================================

  Future<bool> executeMilestoneSettlement({
    required SettlementMilestoneModel milestone,
    required List<String> activeTransactionIdsToFreeze,
  }) async {
    try {
      dev.log(
        "Commencing Atomic Milestone Settlement for Event Ledger ID: ${milestone.eventId}",
        name: "EventLedgerService",
      );

      final WriteBatch batch = _firestore.batch();

      batch.set(_milestoneRef.doc(milestone.id), milestone.toMap());

      for (String txId in activeTransactionIdsToFreeze) {
        batch.update(_transactionRef.doc(txId), {'milestoneId': milestone.id});
      }

      await batch.commit();
      dev.log(
        "Atomic Milestone Settlement written successfully.",
        name: "EventLedgerService",
      );
      return true;
    } catch (e) {
      dev.log(
        "Atomic Milestone Settlement Operation Failed: $e",
        name: "EventLedgerService",
      );
      return false;
    }
  }

  /// Deletes a milestone document from the cloud.
  Future<bool> deleteMilestone({required String milestoneId}) async {
    try {
      await _milestoneRef.doc(milestoneId).delete();
      return true;
    } catch (e) {
      dev.log("Milestone deletion failed: $e", name: "EventLedgerService");
      return false;
    }
  }

  Future<List<SettlementMilestoneModel>> getHistoricalMilestones(
    String eventId,
  ) async {
    try {
      final snapshot = await _milestoneRef
          .where('eventId', isEqualTo: eventId)
          .orderBy('settledAt', descending: true)
          .get();

      return snapshot.docs
          .map((doc) => SettlementMilestoneModel.fromMap(doc.data()))
          .toList();
    } catch (e) {
      dev.log(
        "Failed downloading historical milestones maps: $e",
        name: "EventLedgerService",
      );
      throw Exception(e.toString());
    }
  }

  // =========================================================================
  // 5. SAVINGS PLANNER ENTRIES
  // =========================================================================

  Future<bool> saveSavingsEntry(SavingsEntryModel entry) async {
    try {
      await _savingsRef
          .doc(entry.id)
          .set(entry.toMap(), SetOptions(merge: true));
      return true;
    } catch (e) {
      dev.log("Savings entry sync error: $e", name: "EventLedgerService");
      return false;
    }
  }

  Future<bool> deleteSavingsEntry(String entryId) async {
    try {
      await _savingsRef.doc(entryId).delete();
      return true;
    } catch (e) {
      dev.log("Savings entry delete error: $e", name: "EventLedgerService");
      return false;
    }
  }

  /// Every entry of a Savings Planner event, live.
  Stream<List<SavingsEntryModel>> streamSavingsEntries(String eventId) {
    return _savingsRef
        .where('eventId', isEqualTo: eventId)
        .snapshots()
        .map(
          (snap) => snap.docs
              .map((d) => SavingsEntryModel.fromMap({...d.data(), 'id': d.id}))
              .toList(),
        );
  }

  /// Every entry of a Savings Planner event, once (to refresh reminders
  /// for planners not open on screen).
  Future<List<SavingsEntryModel>> getSavingsEntries(String eventId) async {
    final snap = await _savingsRef.where('eventId', isEqualTo: eventId).get();
    return snap.docs
        .map((d) => SavingsEntryModel.fromMap({...d.data(), 'id': d.id}))
        .toList();
  }
}
