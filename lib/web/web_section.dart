import 'package:flutter/material.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/permission.dart';

/// The pages in the sidebar.
enum WebSection {
  dashboard('Dashboard', Icons.space_dashboard_rounded),
  sales('Sales', Icons.receipt_long_rounded),
  products('Products', Icons.inventory_2_rounded),
  expenses('Expenses', Icons.payments_rounded),
  team('Team', Icons.group_rounded),

  /// Only in the Windows app.
  chats('Chats', Icons.forum_rounded),
  ledger('Ledger', Icons.menu_book_rounded),
  events('Events', Icons.event_rounded),
  projects('Projects', Icons.view_kanban_rounded),
  profile('Profile', Icons.person_rounded);

  final String label;
  final IconData icon;
  const WebSection(this.label, this.icon);

  /// Belongs to the person, not to a business.
  bool get isPersonal => index >= chats.index;

  /// Follows the dates chosen in the top bar.
  bool get hasPeriod => switch (this) {
    dashboard || sales || expenses || ledger => true,
    _ => false,
  };

  bool get hasSearch => switch (this) {
    team || chats || events || profile => false,
    _ => true,
  };

  /// Whether someone with [access] to the business may open it.
  bool allowed(BusinessAccess access) => switch (this) {
    products => access.can(Permission.productsView),
    expenses => access.can(Permission.expensesView),
    team => access.can(Permission.teamView),
    _ => true,
  };
}
