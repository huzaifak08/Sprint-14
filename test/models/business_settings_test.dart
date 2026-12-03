import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/models/business_model.dart';

void main() {
  test('missing settings fall back to the old behaviour', () {
    for (final raw in [null, 'not a map', <String, dynamic>{}]) {
      final s = BusinessSettings.fromMap(raw);
      expect(s.defaultTheya, isFalse);
      expect(s.allowOverStockSales, isTrue);
      expect(s.defaultDashboardPeriod, 'daily');
    }
    expect(BusinessSettings.fromJsonString(null).allowOverStockSales, isTrue);
    expect(BusinessSettings.fromJsonString('{bad json').defaultTheya, isFalse);
  });

  test('unknown dashboard period falls back to daily', () {
    final s = BusinessSettings.fromMap({'defaultDashboardPeriod': 'weekly'});
    expect(s.defaultDashboardPeriod, 'daily');
  });

  test('settings survive the SQLite round trip', () {
    final business = BusinessModel(
      id: 'b1',
      name: 'Shop',
      type: defaultBusinessType,
      currency: 'PKR',
      createdAt: DateTime(2026, 1, 1),
      ownerId: 'u1',
      participantIds: const [],
      settings: const BusinessSettings(
        defaultTheya: true,
        allowOverStockSales: false,
        defaultDashboardPeriod: 'monthly',
      ),
      isSynced: true,
      isDeleted: false,
    );
    final back = BusinessModel.fromJsonDb(business.toJsonDb()).settings;
    expect(back.defaultTheya, isTrue);
    expect(back.allowOverStockSales, isFalse);
    expect(back.defaultDashboardPeriod, 'monthly');
  });
}
