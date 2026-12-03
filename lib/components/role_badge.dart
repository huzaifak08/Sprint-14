import 'package:flutter/material.dart';
import 'package:digital_munshi/permissions/business_role.dart';

/// Colour for a role, picked by rank so new roles get a sensible colour
/// without being listed here.
Color roleColor(String roleId) {
  final role = BusinessRoles.fromId(roleId);
  if (role == null) return Colors.grey;
  if (role.isOwner) return const Color(0xFFB7791F);
  if (role.rank >= BusinessRoles.manager.rank) return const Color(0xFF3B6FD8);
  return const Color(0xFF2E9E5B);
}

/// Small pill showing a role's name, e.g. MANAGER.
class RoleBadge extends StatelessWidget {
  /// Stored role id ('owner', 'manager', 'salesman', or an old alias).
  final String roleId;
  const RoleBadge(this.roleId, {super.key});

  @override
  Widget build(BuildContext context) {
    final color = roleColor(roleId);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        BusinessRoles.labelOf(roleId).toUpperCase(),
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.8,
          color: color,
        ),
      ),
    );
  }
}
