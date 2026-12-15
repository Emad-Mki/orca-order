import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/repositories/notification_repository.dart';
import 'package:orca_order/screens/notification_preferences_screen.dart';

class _FakeNotificationRepository extends NotificationRepository {
  Map<String, bool> preferences = {'orders': true, 'invoices': true};

  @override
  Future<List<Map<String, dynamic>>> getPreferences() async => _categories();

  @override
  Future<List<Map<String, dynamic>>> savePreferences(
    Map<String, bool> value,
  ) async {
    preferences = Map<String, bool>.from(value);
    return _categories();
  }

  List<Map<String, dynamic>> _categories() => [
        {
          'key': 'orders',
          'title': 'الطلبات',
          'enabled': preferences['orders'],
        },
        {
          'key': 'invoices',
          'title': 'الفواتير والمدفوعات',
          'enabled': preferences['invoices'],
        },
      ];
}

void main() {
  testWidgets('loads role categories and saves changes to server repository',
      (tester) async {
    final repository = _FakeNotificationRepository();
    await tester.pumpWidget(MaterialApp(
      home: NotificationPreferencesScreen(repository: repository),
    ));
    await tester.pumpAndSettle();

    expect(find.text('الطلبات'), findsOneWidget);
    expect(find.text('الفواتير والمدفوعات'), findsOneWidget);
    await tester.tap(find.byType(SwitchListTile).first);
    await tester.pumpAndSettle();

    expect(repository.preferences['orders'], false);
    expect(repository.preferences['invoices'], true);
    expect(tester.takeException(), isNull);
  });
}
