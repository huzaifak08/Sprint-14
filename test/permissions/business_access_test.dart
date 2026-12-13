import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/business_role.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/permissions/permission_grant.dart';

BusinessAccess _as(
  BusinessRole role, {
  Map<Permission, PermissionGrant>? grants,
}) => BusinessAccess(userId: 'me', role: role, grants: grants ?? const {});

SaleModel _sale({required String by, DateTime? recordedAt}) => SaleModel(
  id: 's1',
  businessId: 'b1',
  productIds: const [],
  productTitles: const [],
  soldAtPrice: 100,
  profit: 20,
  quantity: 1,
  measurement: 1,
  dateTime: DateTime(2026, 1, 1),
  recordedById: by,
  recordedAt: recordedAt,
  isSynced: true,
  isDeleted: false,
);

void main() {
  final now = DateTime.utc(2026, 12, 4, 15);

  group('roles', () {
    test('owner can do everything, manager everything but delete business', () {
      for (final p in Permission.values) {
        expect(_as(BusinessRoles.owner).can(p), isTrue, reason: p.key);
        expect(
          _as(BusinessRoles.manager).can(p),
          p != Permission.businessDelete,
          reason: p.key,
        );
      }
    });

    test('salesman cannot touch products, profit, edits or other sales', () {
      final s = _as(BusinessRoles.salesman);
      expect(s.can(Permission.salesCreate), isTrue);
      expect(s.can(Permission.expensesCreate), isTrue);
      expect(s.can(Permission.productsView), isTrue);
      for (final p in [
        Permission.productsManage,
        Permission.salesViewProfit,
        Permission.salesEdit,
        Permission.salesDeleteAny,
        Permission.teamManage,
        Permission.settingsEdit,
      ]) {
        expect(s.can(p), isFalse, reason: p.key);
      }
    });

    test('no role means no access', () {
      for (final p in Permission.values) {
        expect(BusinessAccess.none.can(p), isFalse);
      }
    });

    test("'admin' is read as manager; unknown roles get nothing", () {
      expect(BusinessRoles.fromId('Admin '), BusinessRoles.manager);
      expect(BusinessRoles.normalizeId('admin'), 'manager');
      expect(BusinessRoles.fromId('cashier'), isNull);
      expect(BusinessRoles.labelOf('cashier'), 'Cashier');
    });
  });

  group('rank', () {
    test('only strictly lower ranks can be managed', () {
      final owner = _as(BusinessRoles.owner);
      final manager = _as(BusinessRoles.manager);
      final salesman = _as(BusinessRoles.salesman);

      expect(owner.canManageMember(BusinessRoles.manager), isTrue);
      expect(manager.canManageMember(BusinessRoles.salesman), isTrue);
      expect(manager.canManageMember(BusinessRoles.manager), isFalse);
      expect(manager.canManageMember(BusinessRoles.owner), isFalse);
      expect(salesman.canManageMember(BusinessRoles.salesman), isFalse);
      expect(manager.canManageMember(null), isFalse);
    });

    test('assignable roles are those below your own', () {
      expect(_as(BusinessRoles.owner).assignableRoles, [
        BusinessRoles.manager,
        BusinessRoles.salesman,
      ]);
      expect(_as(BusinessRoles.manager).assignableRoles, [
        BusinessRoles.salesman,
      ]);
      expect(_as(BusinessRoles.salesman).assignableRoles, isEmpty);
    });

    test(
      'grants: only to lower ranks, only what you hold, never owner-only',
      () {
        final manager = _as(BusinessRoles.manager);
        expect(
          manager.canGrant(Permission.productsManage, BusinessRoles.salesman),
          isTrue,
        );
        expect(
          manager.canGrant(Permission.productsManage, BusinessRoles.manager),
          isFalse,
        );
        expect(
          _as(
            BusinessRoles.owner,
          ).canGrant(Permission.businessDelete, BusinessRoles.manager),
          isFalse,
        );
      },
    );
  });

  group('extra permissions', () {
    PermissionGrant grant(DateTime? expiresAt) => PermissionGrant(
      permission: Permission.productsManage,
      grantedBy: 'owner',
      grantedAt: now.subtract(const Duration(hours: 1)),
      expiresAt: expiresAt,
    );

    test('apply until they expire', () {
      final s = _as(
        BusinessRoles.salesman,
        grants: {
          Permission.productsManage: grant(now.add(const Duration(hours: 5))),
        },
      );
      expect(s.can(Permission.productsManage, now: now), isTrue);
      expect(
        s.can(
          Permission.productsManage,
          now: now.add(const Duration(hours: 6)),
        ),
        isFalse,
      );
      expect(s.nextExpiry(now: now), now.add(const Duration(hours: 5)));
    });

    test('permanent grants never expire; no role ignores grants', () {
      final g = {Permission.productsManage: grant(null)};
      expect(
        _as(
          BusinessRoles.salesman,
          grants: g,
        ).can(Permission.productsManage, now: DateTime(2100)),
        isTrue,
      );
      expect(
        BusinessAccess(
          userId: 'me',
          role: null,
          grants: g,
        ).can(Permission.productsManage),
        isFalse,
      );
    });

    test('stored grants parse; unknown permission keys are ignored', () {
      final parsed = PermissionGrant.parseAll({
        'products.manage': {
          'grantedBy': 'owner',
          'grantedAt': '2026-12-04T10:00:00.000',
          'expiresAt': null,
        },
        'future.thing': {'grantedBy': 'x', 'grantedAt': '2026-12-04T10:00:00'},
      });
      expect(parsed.keys, [Permission.productsManage]);
      expect(parsed[Permission.productsManage]!.isPermanent, isTrue);
    });
  });

  group('own same-day deletes', () {
    final salesman = _as(BusinessRoles.salesman);

    test('own sale recorded today can be deleted', () {
      final sale = _sale(
        by: 'me',
        recordedAt: now.subtract(const Duration(hours: 3)),
      );
      expect(salesman.canDeleteSale(sale, now: now), isTrue);
    });

    test("yesterday's own sale, someone else's, or untimed ones cannot", () {
      expect(
        salesman.canDeleteSale(
          _sale(by: 'me', recordedAt: now.subtract(const Duration(days: 1))),
          now: now,
        ),
        isFalse,
      );
      expect(
        salesman.canDeleteSale(
          _sale(by: 'other', recordedAt: now),
          now: now,
        ),
        isFalse,
      );
      expect(salesman.canDeleteSale(_sale(by: 'me'), now: now), isFalse);
    });

    test('without a business zone the day is the UTC day, as in the rules', () {
      final late = DateTime.utc(2026, 12, 4, 23);
      final sale = _sale(by: 'me', recordedAt: late);
      expect(salesman.canDeleteSale(sale, now: late), isTrue);
      expect(
        salesman.canDeleteSale(sale, now: late.add(const Duration(hours: 2))),
        isFalse,
      );
      // In Pakistan (UTC+5) both moments are 5 Dec.
      final pk = BusinessAccess(
        userId: 'me',
        role: BusinessRoles.salesman,
        utcOffsetMinutes: 300,
      );
      expect(
        pk.canDeleteSale(
          _sale(by: 'me', recordedAt: DateTime.utc(2026, 12, 4, 20)),
          now: late,
        ),
        isTrue,
      );
    });

    test('managers delete any sale', () {
      expect(
        _as(BusinessRoles.manager).canDeleteSale(_sale(by: 'other'), now: now),
        isTrue,
      );
    });
  });
}
