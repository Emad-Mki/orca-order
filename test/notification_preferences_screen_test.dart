import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/repositories/notification_repository.dart';
import 'package:orca_order/screens/notification_preferences_screen.dart';

class _FakeNotificationRepository extends NotificationRepository {
  Map<String, bool> preferences = {'orders': true, 'invoices': true};
  int loads = 0;
  Completer<List<Map<String, dynamic>>>? nextLoad;
  Completer<List<Map<String, dynamic>>>? nextSave;

  @override
  Future<List<Map<String, dynamic>>> getPreferences() {
    loads++;
    return nextLoad?.future ?? Future.value(_categories());
  }

  @override
  Future<List<Map<String, dynamic>>> savePreferences(
    Map<String, bool> value,
  ) async {
    preferences = Map<String, bool>.from(value);
    final pending = nextSave;
    if (pending != null) return pending.future;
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

  testWidgets('refresh is ignored while a preference save is in flight',
      (tester) async {
    final pendingSave = Completer<List<Map<String, dynamic>>>();
    final repository = _FakeNotificationRepository()..nextSave = pendingSave;
    await tester.pumpWidget(MaterialApp(
      home: NotificationPreferencesScreen(repository: repository),
    ));
    await tester.pumpAndSettle();
    expect(repository.loads, 1);

    await tester.tap(find.byType(SwitchListTile).first);
    await tester.pump();
    final refresh = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh;
    await refresh();
    expect(repository.loads, 1);

    pendingSave.complete([
      {'key': 'orders', 'title': 'الطلبات', 'enabled': false},
      {
        'key': 'invoices',
        'title': 'الفواتير والمدفوعات',
        'enabled': true,
      },
    ]);
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile).first).value,
        false);
    expect(tester.takeException(), isNull);
  });

  testWidgets('newest overlapping preference load wins', (tester) async {
    final repository = _FakeNotificationRepository();
    await tester.pumpWidget(MaterialApp(
      home: NotificationPreferencesScreen(repository: repository),
    ));
    await tester.pumpAndSettle();

    final olderResponse = Completer<List<Map<String, dynamic>>>();
    repository.nextLoad = olderResponse;
    final refresh = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh;
    final olderLoad = refresh();
    await tester.pump();
    final newerResponse = Completer<List<Map<String, dynamic>>>();
    repository.nextLoad = newerResponse;
    final newerLoad = refresh();
    await tester.pump();
    expect(repository.loads, 3);

    newerResponse.complete([
      {'key': 'orders', 'title': 'الطلبات', 'enabled': false},
      {
        'key': 'invoices',
        'title': 'الفواتير والمدفوعات',
        'enabled': false,
      },
    ]);
    await tester.pump();
    await newerLoad;
    expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile).first).value,
        false);

    olderResponse.complete([
      {'key': 'orders', 'title': 'الطلبات', 'enabled': true},
      {
        'key': 'invoices',
        'title': 'الفواتير والمدفوعات',
        'enabled': true,
      },
    ]);
    await tester.pump();
    await olderLoad;
    expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile).first).value,
        false);
    expect(tester.takeException(), isNull);
  });
}
