import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/product.dart';
import 'package:orca_order/providers/stock_provider.dart';
import 'package:orca_order/services/api_service.dart';
import 'package:orca_order/screens/stocktake_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

Product _product(String code, {double quantity = 5, int version = 0}) =>
    Product(
      code: code,
      name: 'Product $code',
      category: 'Parts',
      origin: '',
      unit: 'piece',
      price: 1,
      quantity: quantity,
      version: version,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
      'blocks applying valid count while another entered count is invalid',
      (tester) async {
    final provider = StockProvider(storageScope: 'test');
    await tester.pumpWidget(
      MaterialApp(
        home: StocktakeScreen(
          provider: provider,
          products: [_product('A'), _product('B')],
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(1), '8');
    await tester.enterText(find.byType(TextField).at(2), '-1');
    await tester.pump();

    expect(find.text('قيمة غير صالحة'), findsOneWidget);
    final applyButton = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(applyButton.onPressed, isNull);
    expect(provider.draftCount, 0);

    provider.dispose();
  });

  testWidgets('parses Arabic digits and applies valid stocktake counts',
      (tester) async {
    final provider = StockProvider(storageScope: 'test');
    await tester.pumpWidget(
      MaterialApp(
        home: StocktakeScreen(
          provider: provider,
          products: [_product('A')],
          sessionCreator: ({
            required requestId,
            required note,
            required items,
          }) async =>
              {
            'success': true,
            'stocktake_id': 'STK-test',
            'difference_count': 1,
            'conflict_count': 0,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(1), '٨');
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(provider.draftCount, 1);
    expect(provider.draftLines.single.quantity, 8);

    await tester.pumpWidget(const SizedBox.shrink());
    provider.dispose();
  });

  testWidgets('parses grouped digits and rejects non-finite counts',
      (tester) async {
    final provider = StockProvider(storageScope: 'test');
    await tester.pumpWidget(
      MaterialApp(
        home: StocktakeScreen(
          provider: provider,
          products: [_product('A')],
          sessionCreator: ({
            required requestId,
            required note,
            required items,
          }) async =>
              {
            'success': true,
            'stocktake_id': 'STK-grouped',
            'difference_count': 1,
            'conflict_count': 0,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(1), 'Infinity');
    await tester.pump();
    final blockedController =
        tester.widget<TextField>(find.byType(TextField).at(1)).controller!;
    expect(blockedController.text, isNot(contains('Infinity')));

    await tester.enterText(find.byType(TextField).at(1), '1,000');
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(provider.draftLines.single.quantity, 1000);

    await tester.pumpWidget(const SizedBox.shrink());
    provider.dispose();
  });

  testWidgets('records matching counts without adding a stock adjustment',
      (tester) async {
    List<Map<String, dynamic>>? savedItems;
    final provider = StockProvider(storageScope: 'test');
    await tester.pumpWidget(
      MaterialApp(
        home: StocktakeScreen(
          provider: provider,
          products: [_product('A')],
          sessionCreator: ({
            required requestId,
            required note,
            required items,
          }) async {
            savedItems = items;
            return {
              'success': true,
              'stocktake_id': 'STK-match',
              'difference_count': 0,
              'conflict_count': 0,
            };
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(1), '5');
    await tester.pump();
    expect(find.text('مطابق للرصيد'), findsOneWidget);
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(savedItems, hasLength(1));
    expect(savedItems!.single['code'], 'A');
    expect(savedItems!.single['base_quantity'], 5);
    expect(savedItems!.single['counted_quantity'], 5);
    expect(provider.draftCount, 0);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox.shrink());
    provider.dispose();
  });

  testWidgets('retries uncertain session saves with the same request payload',
      (tester) async {
    final provider = StockProvider(storageScope: 'test');
    final requestIds = <String>[];
    final payloads = <List<Map<String, dynamic>>>[];
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: StocktakeScreen(
          provider: provider,
          products: [_product('A')],
          sessionCreator: ({
            required requestId,
            required note,
            required items,
          }) async {
            requestIds.add(requestId);
            payloads.add(items);
            attempts++;
            if (attempts == 1) {
              throw const ApiException(
                code: 'network_error',
                message: 'connection lost',
                transportFailure: true,
              );
            }
            return {
              'success': true,
              'stocktake_id': 'STK-retry',
              'difference_count': 1,
              'conflict_count': 0,
            };
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(1), '8');
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('أعد المحاولة'), findsOneWidget);
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(requestIds, hasLength(2));
    expect(requestIds[0], requestIds[1]);
    expect(payloads[0], payloads[1]);
    expect(provider.draftLines.single.quantity, 8);

    await tester.pumpWidget(const SizedBox.shrink());
    provider.dispose();
  });

  testWidgets('requires reviewing a restored count against changed stock',
      (tester) async {
    final provider = StockProvider(storageScope: 'snapshot-review');
    List<Map<String, dynamic>>? saved;
    Widget screen(Product product) => MaterialApp(
          home: StocktakeScreen(
            provider: provider,
            products: [product],
            sessionCreator: ({
              required requestId,
              required note,
              required items,
            }) async {
              saved = items;
              return {
                'success': true,
                'stocktake_id': 'STK-review',
                'conflict_count': 0,
              };
            },
          ),
        );

    await tester.pumpWidget(screen(_product('A', version: 1)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), '8');
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(screen(_product('A', quantity: 6, version: 2)));
    await tester.pumpAndSettle();

    expect(find.textContaining('في النظام: 6'), findsOneWidget);
    expect(find.text('الفرق: +2'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull);
    await tester.tap(find.text('راجع الأرصدة المعروضة واعتمدها للجرد'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(saved!.single['base_quantity'], 6);
    expect(saved!.single['expected_version'], 2);
    expect(saved!.single['counted_quantity'], 8);
    expect(provider.draftLines.single.baseQuantity, 6);
    expect(provider.draftLines.single.toRequestItem()['base_quantity'], 6);
    await tester.pumpWidget(const SizedBox.shrink());
    provider.dispose();
  });

  testWidgets('keeps entered counts when the server reports a conflict',
      (tester) async {
    final provider = StockProvider(storageScope: 'server-conflict');
    await tester.pumpWidget(MaterialApp(
      home: StocktakeScreen(
        provider: provider,
        products: [_product('A', version: 3)],
        sessionCreator: ({
          required requestId,
          required note,
          required items,
        }) async =>
            {
          'success': true,
          'stocktake_id': 'STK-conflict',
          'conflict_count': 1,
        },
      ),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), '8');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(find.textContaining('حُفظ سجل الجرد مع تعارض'), findsOneWidget);
    expect(
        tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text,
        '8');
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull);
    expect(provider.draftCount, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    provider.dispose();
  });

  testWidgets('blocks duplicate codes before counts can be shared or submitted',
      (tester) async {
    final provider = StockProvider(storageScope: 'duplicate');
    await tester.pumpWidget(MaterialApp(
      home: StocktakeScreen(
        provider: provider,
        products: [_product('A'), _product('A')],
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('رموز مواد مكررة'), findsOneWidget);
    expect(
        tester.widget<TextField>(find.byType(TextField).at(1)).enabled, false);
    expect(
        tester.widget<TextField>(find.byType(TextField).at(2)).enabled, false);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    provider.dispose();
  });

  testWidgets('shows exact grouped and decimal counts and rejects bad grouping',
      (tester) async {
    final provider = StockProvider(storageScope: 'number-policy');
    List<Map<String, dynamic>>? saved;
    await tester.pumpWidget(MaterialApp(
      home: StocktakeScreen(
        provider: provider,
        products: [_product('A')],
        sessionCreator: ({
          required requestId,
          required note,
          required items,
        }) async {
          saved = items;
          return {
            'success': true,
            'stocktake_id': 'STK-number',
            'conflict_count': 0,
          };
        },
      ),
    ));
    await tester.pumpAndSettle();
    final field = find.byType(TextField).at(1);
    await tester.enterText(field, '12,000');
    await tester.pump();
    expect(find.text('الفرق: +11995'), findsOneWidget);
    await tester.enterText(field, '١٢٬٠٠٠');
    await tester.pump();
    expect(find.text('الفرق: +11995'), findsOneWidget);
    await tester.enterText(field, '١٢٫٥');
    await tester.pump();
    expect(find.text('الفرق: +7.5'), findsOneWidget);
    await tester.enterText(field, '12,00');
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, '12.5');
    await tester.enterText(field, '0.005');
    await tester.pump();
    expect(find.text('الفرق: -4.995'), findsOneWidget);
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(saved!.single['counted_quantity'], 0.005);
    expect(provider.draftLines.single.quantity, 0.005);
    await tester.pumpWidget(const SizedBox.shrink());
    provider.dispose();
  });

  testWidgets('blocks nonphysical counts instead of changing physical stock',
      (tester) async {
    final provider = StockProvider(storageScope: 'nonphysical');
    await tester.pumpWidget(MaterialApp(
      home: StocktakeScreen(
        provider: provider,
        products: [_product('A')],
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تالف'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), '2');
    await tester.pump();
    expect(find.textContaining('غير متاح حاليًا'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    provider.dispose();
  });
}
