import 'permission.dart';

/// A team role: a named bundle of permissions with a rank.
///
/// Rank decides who can manage whom: a member can only invite, change,
/// suspend, remove or give permissions to members of a strictly lower rank.
/// A new role is one more entry in [BusinessRoles.all] with a rank between
/// the existing ones; nothing that checks permissions has to change.
class BusinessRole {
  /// Stable id stored on member records. Never rename.
  final String id;
  final String label;

  /// Label for a group of members, e.g. 'Salesmen'.
  final String pluralLabel;

  /// One-line description shown when choosing a role.
  final String description;
  final int rank;
  final Set<Permission> permissions;

  const BusinessRole({
    required this.id,
    required this.label,
    required this.pluralLabel,
    required this.description,
    required this.rank,
    required this.permissions,
  });

  bool get isOwner => id == BusinessRoles.owner.id;

  /// Whether a member with this role outranks one with [other].
  bool outranks(BusinessRole other) => rank > other.rank;

  @override
  bool operator ==(Object other) => other is BusinessRole && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'BusinessRole($id)';
}

/// Every role the app knows, in one place.
///
/// Keep the permission sets in step with the role definitions in
/// `firestore.rules`, which enforce them on the server.
abstract final class BusinessRoles {
  /// The creator of the business. Never stored on a member record: whoever
  /// is the business's `ownerId` is the owner.
  static final owner = BusinessRole(
    id: 'owner',
    label: 'Owner',
    pluralLabel: 'Owners',
    description: 'Created the business. Can do everything.',
    rank: 100,
    permissions: Permission.values.toSet(),
  );

  static final manager = BusinessRole(
    id: 'manager',
    label: 'Manager',
    pluralLabel: 'Managers',
    description: 'Runs the business. Everything except deleting it.',
    rank: 50,
    permissions: Permission.values.toSet()..remove(Permission.businessDelete),
  );

  static const salesman = BusinessRole(
    id: 'salesman',
    label: 'Salesman',
    pluralLabel: 'Salesmen',
    description: 'Records sales and expenses. Deletes own entries same day.',
    rank: 10,
    permissions: {
      Permission.teamView,
      Permission.productsView,
      Permission.salesCreate,
      Permission.salesDeleteOwn,
      Permission.expensesView,
      Permission.expensesCreate,
      Permission.expensesDeleteOwn,
    },
  );

  /// All roles, highest rank first.
  static final List<BusinessRole> all = [owner, manager, salesman];

  /// Roles that can be given to a team member (everything but owner).
  static List<BusinessRole> get assignable =>
      all.where((r) => !r.isOwner).toList();

  /// Old ids that now mean another role. 'admin' was renamed to 'manager';
  /// keeping the alias lets records written before the rename keep working.
  static const Map<String, String> _aliases = {'admin': 'manager'};

  /// Turns a stored role id into its current form ('Admin ' -> 'manager').
  static String normalizeId(String raw) {
    final id = raw.trim().toLowerCase();
    return _aliases[id] ?? id;
  }

  /// The role stored as [raw], or null when this app version doesn't know it
  /// (e.g. a role added by a newer version). Unknown roles get no access.
  static BusinessRole? fromId(String raw) {
    final id = normalizeId(raw);
    for (final role in all) {
      if (role.id == id) return role;
    }
    return null;
  }

  /// Display name for a stored role id, including unknown ones.
  static String labelOf(String raw) {
    final role = fromId(raw);
    if (role != null) return role.label;
    final id = normalizeId(raw);
    return id.isEmpty ? 'Member' : id[0].toUpperCase() + id.substring(1);
  }
}
