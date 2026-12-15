import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/screens/reports_screen.dart';
import 'package:orca_order/theme/app_theme.dart';

void main() {
  for (final dark in [false, true]) {
    testWidgets(
        'reports keep a themed page while loading and load sections independently ($dark)',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final summary = Completer<Map<String, dynamic>>();
      final discounts = Completer<Map<String, dynamic>>();

      await tester.pumpWidget(MaterialApp(
        theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: ReportsScreen(
            session: const {'role': 'admin'},
            reportLoader: (request) => request['action'] == 'getReports'
                ? summary.future
                : discounts.future,
          ),
        ),
      ));

      expect(find.byType(Scaffold), findsOneWidget);
      expect(find.text('التقارير'), findsOneWidget);
      expect(find.text('تقرير فواتير المبيعات'), findsOneWidget);
      expect(find.text('جارٍ تحميل ملخص الطلبات'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('جارٍ تحميل الحسومات'), 180,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('جارٍ تحميل الحسومات'), findsOneWidget);
      expect(tester.takeException(), isNull);

      discounts.complete({
        'entries': <dynamic>[],
        'totals': {'currency:USD': 25},
      });
      await tester.pump();
      expect(find.text('USD: 25'), findsOneWidget);
      expect(find.text('لا توجد حركات حسم للفترة المحددة.'), findsOneWidget);

      await tester.scrollUntilVisible(
          find.text('جارٍ تحميل ملخص الطلبات'), -180,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('جارٍ تحميل ملخص الطلبات'), findsOneWidget);
      summary.complete({
        'statusStats': [
          {'name': 'submitted', 'value': 2},
          {'name': 'approved', 'value': 1},
        ],
      });
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.scrollUntilVisible(find.text('جديدة · 2'), 100,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('جديدة · 2'), findsOneWidget);
      expect(find.text('معتمدة · 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a failed summary does not prevent discount results',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ReportsScreen(
        session: const {'role': 'admin'},
        reportLoader: (request) async {
          if (request['action'] == 'getReports') {
            throw Exception('network failure');
          }
          return {
            'entries': [
              {'customer_name': 'زبون', 'amount': 10, 'currency': 'USD'},
            ],
            'totals': {'currency:USD': 10},
          };
        },
      ),
    ));
    await tester.pump();
    expect(find.textContaining('تعذر تحميل ملخص الطلبات'), findsOneWidget);
    expect(find.text('USD: 10'), findsOneWidget);
    expect(find.textContaining('زبون · 10 USD'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pending results are ignored after leaving reports',
      (tester) async {
    final pending = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(MaterialApp(
      home: ReportsScreen(
        session: const {'role': 'admin'},
        reportLoader: (_) => pending.future,
      ),
    ));
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    pending.complete({});
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
