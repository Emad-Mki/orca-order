import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/screens/cash_boxes_screen.dart';
import 'package:orca_order/services/api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> snapshot({
  String cashIssue = '',
  double? cashEquivalent = 8,
}) =>
    {
      'balances': {
        'cash_box_usd': 20,
        'cash_box_syp': 800,
        'sham_cash_usd': 0,
        'sham_cash_syp': 0,
      },
      'syp_equivalents': {
        'cash_box': {'usd': cashEquivalent, 'issue': cashIssue},
        'sham_cash': {'usd': 0, 'issue': ''},
      },
      'snapshot_at': '2026-12-25T09:00:00Z',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('validates input inside dialog and prevents duplicate submission',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final response = Completer<Map<String, dynamic>>();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: CashBoxesScreen(
        balancesLoader: () async => snapshot(),
        openingSaver: ({
          required boxName,
          required currency,
          required amount,
          required reason,
          required exchangeRate,
          required clientRequestId,
        }) {
          calls++;
          return response.future;
        },
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('رصيد افتتاحي موثق').at(1));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '0');
    await tester.enterText(fields.at(2), 'Opening reason');
    await tester.tap(find.text('تسجيل'));
    await tester.pump();
    expect(find.textContaining('رصيدًا موجبًا'), findsOneWidget);
    expect(tester.widget<TextField>(fields.at(2)).controller!.text,
        'Opening reason');
    await tester.enterText(fields.at(0), '100');
    await tester.enterText(fields.at(1), '-1');
    await tester.tap(find.text('تسجيل'));
    await tester.pump();
    expect(find.textContaining('سعر صرف موجبًا'), findsOneWidget);
    expect(calls, 0);
    await tester.enterText(fields.at(1), '12,34');
    await tester.tap(find.text('تسجيل'));
    await tester.pump();
    expect(find.textContaining('سعر صرف موجبًا'), findsOneWidget);
    expect(tester.widget<TextField>(fields.at(1)).controller!.text, '12,34');
    expect(calls, 0);
    await tester.enterText(fields.at(1), '12000');
    await tester.tap(find.text('تسجيل'));
    await tester.pump();
    expect(calls, 1);
    expect(find.text('جارٍ الحفظ'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('جارٍ الحفظ'), findsOneWidget);
    response.complete({'success': true});
    await tester.pumpAndSettle();
    expect(find.text('جارٍ الحفظ'), findsNothing);
  });

  testWidgets('keeps the same opening request on an uncertain failure',
      (tester) async {
    final requests = <String>[];
    var attempt = 0;
    await tester.pumpWidget(MaterialApp(
      home: CashBoxesScreen(
        balancesLoader: () async => snapshot(),
        openingSaver: ({
          required boxName,
          required currency,
          required amount,
          required reason,
          required exchangeRate,
          required clientRequestId,
        }) async {
          requests.add(clientRequestId);
          if (attempt++ == 0) {
            throw const ApiException(
              code: 'TIMEOUT',
              message: 'connection lost',
              retryable: true,
              transportFailure: true,
            );
          }
          return {'success': true};
        },
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('رصيد افتتاحي موثق').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '50');
    await tester.enterText(find.byType(TextField).at(1), 'Opening reason');
    await tester.tap(find.text('تسجيل'));
    await tester.pumpAndSettle();
    expect(find.textContaining('connection lost'), findsOneWidget);
    expect(
        tester.widget<TextField>(find.byType(TextField).first).readOnly, true);
    await tester.tap(find.text('إعادة المحاولة'));
    await tester.pumpAndSettle();
    expect(requests, hasLength(2));
    expect(requests[0], requests[1]);
  });

  testWidgets('restores an uncertain opening after reopening the screen',
      (tester) async {
    final requests = <String>[];
    var attempt = 0;
    Widget screen() => MaterialApp(
          home: CashBoxesScreen(
            balancesLoader: () async => snapshot(),
            openingSaver: ({
              required boxName,
              required currency,
              required amount,
              required reason,
              required exchangeRate,
              required clientRequestId,
            }) async {
              requests.add(clientRequestId);
              if (attempt++ == 0) {
                throw const ApiException(
                  code: 'TIMEOUT',
                  message: 'connection lost',
                  transportFailure: true,
                );
              }
              expect(amount, 50);
              expect(reason, 'Opening reason');
              return {'success': true};
            },
          ),
        );
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('رصيد افتتاحي موثق').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '50');
    await tester.enterText(find.byType(TextField).at(1), 'Opening reason');
    await tester.tap(find.text('تسجيل'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('رصيد افتتاحي موثق').first);
    await tester.pumpAndSettle();
    expect(
        tester.widget<TextField>(find.byType(TextField).first).readOnly, true);
    await tester.tap(find.text('إعادة المحاولة'));
    await tester.pumpAndSettle();
    expect(requests, hasLength(2));
    expect(requests[0], requests[1]);
  });

  testWidgets('does not send a new opening when its saved operation is corrupt',
      (tester) async {
    var calls = 0;
    Widget screen() => MaterialApp(
          home: CashBoxesScreen(
            balancesLoader: () async => snapshot(),
            openingSaver: ({
              required boxName,
              required currency,
              required amount,
              required reason,
              required exchangeRate,
              required clientRequestId,
            }) async {
              calls++;
              throw const ApiException(
                code: 'TIMEOUT',
                message: 'connection lost',
                transportFailure: true,
              );
            },
          ),
        );
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('رصيد افتتاحي موثق').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '50');
    await tester.enterText(find.byType(TextField).at(1), 'Opening reason');
    await tester.tap(find.text('تسجيل'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    final prefs = await SharedPreferences.getInstance();
    final key = prefs
        .getKeys()
        .singleWhere((key) => key.startsWith('cash_openings_v1_'));
    await prefs.setString(key, '{invalid');
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(find.textContaining('تعذر استعادة طلبات الرصيد'), findsOneWidget);
    final button = find
        .byWidgetPredicate((widget) =>
            widget is IconButton && widget.tooltip == 'رصيد افتتاحي موثق')
        .first;
    expect(tester.widget<IconButton>(button).onPressed, isNull);
    expect(calls, 1);
  });

  testWidgets('shows unavailable equivalents and statement loading state',
      (tester) async {
    final statement = Completer<Map<String, dynamic>>();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: CashBoxesScreen(
        balancesLoader: () async => snapshot(
          cashIssue: 'unknown_action',
          cashEquivalent: null,
        ),
        statementLoader: (box, currency) {
          calls++;
          return statement.future;
        },
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('نوع حركة غير معروف'), findsOneWidget);
    expect(find.textContaining('آخر تحديث للأرصدة'), findsOneWidget);
    final button = find
        .byWidgetPredicate(
            (widget) => widget is IconButton && widget.tooltip == 'كشف الحركات')
        .first;
    await tester.tap(button);
    await tester.pump();
    expect(calls, 1);
    expect(tester.widget<IconButton>(button).onPressed, isNull);
    statement.complete({
      'balance': 20,
      'complete': false,
      'snapshot_at': '2026-12-25T10:00:00Z',
      'movements': [
        {'action_type': 'unknown', 'amount': 20, 'equivalent_usd': 20},
      ],
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('الكشف غير مكتمل'), findsOneWidget);
    expect(find.textContaining('نوع غير معروف'), findsOneWidget);
    expect(find.textContaining('2026-12-25T10:00:00Z'), findsOneWidget);
  });
}
