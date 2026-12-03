import 'dart:developer' as dev;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/helpers/constants.dart'; // Contains our central firestore refs
import 'package:digital_munshi/models/participant_model.dart';
import 'package:digital_munshi/models/user_model.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/permissions/permission_grant.dart';

class ParticipantService {
  final FirebaseFirestore firestore = FirebaseFirestore.instance;

  /// Finds a registered user by email, for the invite preview. Null when
  /// no account uses it. New accounts store the email lowercased; older ones
  /// as typed, so the exact input is tried too.
  Future<UserModel?> findUserByEmail(String email) async {
    final typed = email.trim();
    final normalized = typed.toLowerCase();
    if (normalized.isEmpty) return null;
    for (final candidate in {normalized, typed}) {
      final query = await firestore
          .collection(usersCollection)
          .where('email', isEqualTo: candidate)
          .limit(1)
          .get();
      if (query.docs.isNotEmpty) {
        final doc = query.docs.first;
        return UserModel.fromMap({...doc.data(), 'uid': doc.id});
      }
    }
    return null;
  }

  /// --- 1. INVITE ---
  /// Sends [user] a pending invite to join as [role]. They become a member
  /// only after accepting; the server then adds them to the roster and
  /// notifies both sides. A declined invite can be sent again.
  Future<void> inviteUser({
    required String businessId,
    required String ownerId,
    required String inviterId,
    required String userId,
    required String role,
  }) async {
    if (userId == inviterId) throw Exception("You can't invite yourself.");
    if (userId == ownerId) {
      throw Exception("That's the owner of this business.");
    }

    final ref = firestore
        .collection(participantsCollection)
        .doc("${businessId}_$userId");

    await firestore.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (snap.exists) {
        final existing = ParticipantModel.fromMap(snap.data()!);
        if (existing.isPending) {
          throw Exception("This person already has a pending invite.");
        }
        if (!existing.isDeclined) {
          throw Exception("This person is already on the team.");
        }
      }
      final invite = ParticipantModel(
        id: ref.id,
        businessId: businessId,
        userId: userId,
        role: role,
        isActive: true,
        assignedAt: DateTime.now(),
        status: MemberStatus.invited,
        invitedBy: inviterId,
        isSynced: true,
        isDeleted: false,
      ).toMap()..['invitedAt'] = FieldValue.serverTimestamp();
      tx.set(ref, invite);
    });
  }

  /// The signed-in user accepts or declines their invite to [businessId].
  Future<void> respondToInvite({
    required String businessId,
    required String userId,
    required bool accept,
  }) {
    return firestore
        .collection(participantsCollection)
        .doc("${businessId}_$userId")
        .update({
          'status': accept ? MemberStatus.active : MemberStatus.declined,
          'respondedAt': FieldValue.serverTimestamp(),
        });
  }

  /// --- 2. UPDATE PARTICIPANT ROLE ---
  /// Changes user capability group (e.g., promotional switch from 'salesman' to 'admin')
  Future<void> changeParticipantRole({
    required String businessId,
    required String userId,
    required String newRole,
  }) async {
    try {
      final compositeId = "${businessId}_$userId";
      await firestore
          .collection(participantsCollection)
          .doc(compositeId)
          .update({'role': newRole});

      dev.log(
        "Updated role to $newRole for user $userId",
        name: "ParticipantService",
      );
    } catch (e) {
      dev.log("Error changing participant role: $e", error: e);
      throw Exception("Failed to change user access privileges: $e");
    }
  }

  /// Gives [permission] to a member (or changes its end), or takes it back
  /// when [grant] is null. Touches only that one permission.
  Future<void> setGrant({
    required String businessId,
    required String userId,
    required Permission permission,
    required PermissionGrant? grant,
  }) {
    return firestore
        .collection(participantsCollection)
        .doc("${businessId}_$userId")
        .update({
          // The key contains a dot, so it must be a FieldPath.
          FieldPath(['grants', permission.key]):
              grant?.toMap() ?? FieldValue.delete(),
        });
  }

  /// Uploads a member's whole set of extra permissions (offline retry).
  Future<void> replaceGrants({
    required String businessId,
    required String userId,
    required Map<Permission, PermissionGrant> grants,
  }) {
    return firestore
        .collection(participantsCollection)
        .doc("${businessId}_$userId")
        .update({
          'grants': {
            for (final g in grants.values) g.permission.key: g.toMap(),
          },
        });
  }

  /// --- 3. TOGGLE ACTIVE STATUS (SUSPEND STAFF) ---
  /// Instantly locks a worker out of the shop data collection without deleting logs
  Future<void> toggleParticipantStatus({
    required String businessId,
    required String userId,
    required bool isActive,
  }) async {
    try {
      final compositeId = "${businessId}_$userId";
      await firestore
          .collection(participantsCollection)
          .doc(compositeId)
          .update({'isActive': isActive});

      dev.log(
        "Toggled active status to: $isActive for user $userId",
        name: "ParticipantService",
      );
    } catch (e) {
      dev.log("Error toggling status: $e", error: e);
      throw Exception("Failed to modify active workplace lock state.");
    }
  }

  /// --- 4. REMOVE PARTICIPANT / WITHDRAW INVITE ---
  /// Deletes the team link. The server takes them off the roster and tells
  /// them (or marks a pending invite as cancelled).
  Future<void> removeParticipant({
    required String businessId,
    required String userId,
  }) async {
    try {
      await firestore
          .collection(participantsCollection)
          .doc("${businessId}_$userId")
          .delete();
    } catch (e) {
      dev.log("Error offboarding participant: $e", error: e);
      throw Exception("Failed to remove this team member.");
    }
  }

  /// --- 5. STREAM ALL STAFF FOR A BUSINESS ---
  /// Real-time listener stream for the staff roster dashboard view
  Stream<List<ParticipantModel>> streamBusinessParticipants(String businessId) {
    return firestore
        .collection(participantsCollection)
        .where('businessId', isEqualTo: businessId)
        .snapshots()
        .map((snapshot) {
          return snapshot.docs
              .map((doc) => ParticipantModel.fromMap(doc.data()))
              .toList();
        });
  }

  /// --- 6. FETCH SINGLE PARTICIPATION RIGHTS ---
  /// Direct read call to verify a user's role permissions instantly
  Future<ParticipantModel?> fetchPermissions({
    required String businessId,
    required String userId,
  }) async {
    try {
      final compositeId = "${businessId}_$userId";
      final doc = await firestore
          .collection(participantsCollection)
          .doc(compositeId)
          .get();

      if (doc.exists && doc.data() != null) {
        return ParticipantModel.fromMap(doc.data()!);
      }
      return null;
    } catch (e) {
      dev.log("Failed fetching individual permission assignment: $e");
      return null;
    }
  }
}
