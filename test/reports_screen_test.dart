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
      await tester.scrollUntilVisible(
        find.text('جارٍ تحميل ملخص الطلبات'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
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
          {'name': 'prepared', 'value': 1},
          {'name': 'cancelled', 'value': 1},
          {'name': 'shipping', 'value': 1},
          {'name': 'unrecognized_state', 'value': 1},
          {'name': '', 'value': 'invalid'},
        ],
      });
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.scrollUntilVisible(find.text('قيد المعالجة · 2'), 100,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('قيد المعالجة · 2'), findsOneWidget);
      expect(find.text('تمت الموافقة · 1'), findsOneWidget);
      expect(find.text('جاهز للشحن · 1'), findsOneWidget);
      expect(find.text('ملغي · 1'), findsOneWidget);
      expect(find.text('قيد الشحن · 1'), findsOneWidget);
      expect(find.text('حالة أخرى: unrecognized_state · 1'), findsOneWidget);
      expect(find.textContaining('تعذر تصنيف 1 سجل حالة'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text(
          'الفترة المحددة تطبق على الحسومات فقط؛ ملخص الطلبات يعرض جميع الفترات.',
        ),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.text(
          'الفترة المحددة تطبق على الحسومات فقط؛ ملخص الطلبات يعرض جميع الفترات.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('malformed discount response rows are isolated', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ReportsScreen(
        session: const {'role': 'admin'},
        reportLoader: (request) async {
          if (request['action'] == 'getReports') {
            return {
              'statusStats': <dynamic>[
                {'name': 'submitted', 'value': 1},
              ],
            };
          }
          return {
            'entries': <dynamic>[
              'bad-entry',
              {7: 'invalid-key'},
              {'customer_name': 'زبون صالح', 'amount': 10, 'currency': 'USD'},
            ],
            'totals': <dynamic>[
              'bad-total',
            ],
            'legacy_unposted': <dynamic>[
              42,
              {1: 'invalid-key'},
            ],
          };
        },
      ),
    ));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.textContaining('استجابة الحسومات تحتوي'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('استجابة الحسومات تحتوي'), findsOneWidget);
    expect(find.textContaining('زبون صالح'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid discount collections do not hide the summary',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ReportsScreen(
        session: const {'role': 'admin'},
        reportLoader: (request) async => request['action'] == 'getReports'
            ? {
                'statusStats': [
                  {'name': 'submitted', 'value': 1},
                ],
              }
            : {
                'entries': 'not a list',
                'totals': null,
                'legacy_unposted': 'not a list',
              },
      ),
    ));
    await tester.pump();
    expect(find.text('قيد المعالجة · 1'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('استجابة الحسومات تحتوي'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('1 بندًا غير صالح'), findsOneWidget);
    expect(find.textContaining('1 فرقًا غير صالح'), findsOneWidget);
    expect(find.textContaining('1 إجماليًا غير صالح'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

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
