/// Everything a team member can be allowed to do inside a business.
///
/// Screens and notifiers ask `BusinessAccess.can(permission)` instead of
/// checking role names, so adding a role or handing someone an extra
/// permission never needs changes where the permission is used.
///
/// [key] is what gets stored (role definitions in Firestore rules, extra
/// permissions on a member record), so never rename an existing key: add a
/// new one instead.
enum Permission {
  // ---- Business ----
  businessEdit('business.edit', 'Edit business details'),
  businessDelete('business.delete', 'Delete the business', grantable: false),
  settingsEdit('settings.edit', 'Change business settings'),

  // ---- Team ----
  teamView('team.view', 'See the team'),
  teamInvite('team.invite', 'Invite team members'),

  /// Change role, suspend / restore and remove members of a lower rank.
  teamManage('team.manage', 'Manage team members'),

  /// Give or take back extra permissions of members of a lower rank.
  teamGrant('team.grant', 'Give extra permissions'),

  // ---- Products ----
  productsView('products.view', 'See products and stock'),

  /// Add, edit and delete products, and adjust stock.
  productsManage('products.manage', 'Manage products and stock'),

  // ---- Sales ----
  salesCreate('sales.create', 'Record sales'),
  salesEdit('sales.edit', 'Edit sales'),
  salesDeleteAny('sales.deleteAny', 'Delete any sale'),

  /// Delete sales you recorded yourself, on the day you recorded them.
  salesDeleteOwn('sales.deleteOwn', 'Delete own sales (same day)'),
  salesViewProfit('sales.viewProfit', 'See cost and profit'),

  // ---- Expenses ----
  expensesView('expenses.view', 'See expenses'),
  expensesCreate('expenses.create', 'Add expenses'),
  expensesEdit('expenses.edit', 'Edit expenses'),
  expensesDeleteAny('expenses.deleteAny', 'Delete any expense'),

  /// Delete expenses you added yourself, on the day you added them.
  expensesDeleteOwn('expenses.deleteOwn', 'Delete own expenses (same day)'),

  // ---- Activity ----
  /// See who did what: sales, expenses, products, team and settings.
  activityView('activity.view', 'See the activity log');

  const Permission(this.key, this.label, {this.grantable = true});

  /// Stable id used in storage and security rules.
  final String key;

  /// Short human-readable description.
  final String label;

  /// Whether it can be handed to someone as an extra permission. Permissions
  /// that only the owner may ever have are not grantable.
  final bool grantable;

  static final Map<String, Permission> _byKey = {
    for (final p in Permission.values) p.key: p,
  };

  /// The permission stored as [key], or null for keys this app version
  /// doesn't know (added by a newer version), which are then ignored.
  static Permission? fromKey(String key) => _byKey[key];
}
