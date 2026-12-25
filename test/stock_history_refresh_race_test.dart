import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/screens/stock_history_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _page(int page, List<String> notes,
        {bool hasMore = false}) =>
    {
      'code': 'P-1',
      'page': page,
      'total': notes.length,
      'has_more': hasMore,
      'items': [
        for (var index = 0; index < notes.length; index++)
          {
            'movement_id': '$page-$index',
            'delta': 1,
            'note': notes[index],
          }
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('refresh invalidates an in-flight next-page response',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final oldNextPage = Completer<Map<String, dynamic>>();
    final requestedPages = <int>[];
    var pageTwoStarted = false;

    Future<Map<String, dynamic>> fetchPage({
      required String code,
      required int page,
      required int pageSize,
    }) {
      requestedPages.add(page);
      if (page == 1 &&
          requestedPages.where((value) => value == 1).length == 1) {
        return Future.value(
          _page(1, List.generate(30, (index) => 'initial-$index'),
              hasMore: true),
        );
      }
      if (page == 2) {
        pageTwoStarted = true;
        return oldNextPage.future;
      }
      return Future.value(_page(1, ['fresh-page-one']));
    }

    await tester.pumpWidget(MaterialApp(
      home: StockHistoryScreen(
        productCode: 'P-1',
        session: const {'user_id': 'test', 'role': 'admin'},
        fetchPage: fetchPage,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('initial-0'), findsOneWidget);

    await tester.drag(find.byType(ListView), const Offset(0, -5000));
    await tester.pump();
    expect(pageTwoStarted, isTrue);

    final refresh = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pump();
    expect(requestedPages.where((page) => page == 1).length, 2);

    await tester.pumpAndSettle();
    await refresh;
    expect(find.text('fresh-page-one'), findsOneWidget);
    expect(find.text('initial-0'), findsNothing);

    oldNextPage.complete(_page(2, ['stale-page-two']));
    await tester.pumpAndSettle();
    expect(find.text('stale-page-two'), findsNothing);
    expect(find.text('fresh-page-one'), findsOneWidget);
  });
}
