import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/permissions/business_role.dart';
import 'package:digital_munshi/permissions/permission.dart';

/// The Firestore rules repeat the role definitions (rules can't import
/// Dart). These tests fail when the two drift apart, so a permission added
/// in the app can't silently be missing on the server or the other way round.
void main() {
  final rules = File('firestore.rules').readAsStringSync();

  Set<String> listBetween(String marker) {
    final match = RegExp(
      '// BEGIN $marker(.*?)// END $marker',
      dotAll: true,
    ).firstMatch(rules);
    expect(match, isNotNull, reason: 'markers for "$marker" missing');
    return RegExp("'([^']+)'")
        .allMatches(match!.group(1)!)
        .map((m) => m.group(1)!)
        .toSet();
  }

  test('salesman permissions match the rules', () {
    expect(
      listBetween('salesman'),
      BusinessRoles.salesman.permissions.map((p) => p.key).toSet(),
    );
  });

  test('grantable permissions match the rules', () {
    expect(
      listBetween('grantable'),
      Permission.values.where((p) => p.grantable).map((p) => p.key).toSet(),
    );
  });

  test('manager is everything except business.delete, as in the rules', () {
    expect(
      Permission.values.toSet().difference(BusinessRoles.manager.permissions),
      {Permission.businessDelete},
    );
    expect(rules, contains("perm != 'business.delete'"));
  });

  test('server notification labels cover every grantable permission', () {
    final js = File('functions/src/teamEvents.js').readAsStringSync();
    final block = RegExp(
      '// BEGIN permission labels(.*?)// END permission labels',
      dotAll: true,
    ).firstMatch(js);
    expect(block, isNotNull, reason: 'markers in teamEvents.js missing');
    final labels = {
      for (final m in RegExp(
        "'([^']+)': '([^']*)'",
      ).allMatches(block!.group(1)!))
        m.group(1)!: m.group(2)!,
    };
    expect(labels, {
      for (final p in Permission.values.where((p) => p.grantable))
        p.key: p.label,
    });
  });

  test('every role rank in the app appears in the rules', () {
    for (final role in BusinessRoles.all) {
      expect(
        rules,
        contains(RegExp("${role.id}'[^?]*\\? ${role.rank}")),
        reason: '${role.id} should rank ${role.rank} in roleRank()',
      );
    }
  });
}
