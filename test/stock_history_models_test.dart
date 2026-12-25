import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/stock_history_models.dart';

void main() {
  const expectedCode = 'ITEM-1';

  test('parses a matching operational stock history page', () {
    final page = StockHistoryPage.fromJson(
      {
        'code': expectedCode,
        'page': 1,
        'items': [
          {'movement_id': 'move-1', 'delta': 2},
        ],
      },
      expectedCode: expectedCode,
    );

    expect(page.items, hasLength(1));
    expect(page.items.single.delta, 2);
    expect(page.total, 0);
    expect(page.hasMore, isFalse);
  });

  test('rejects missing or mismatched operational page fields', () {
    expect(
      () => StockHistoryPage.fromJson(
        {'code': expectedCode, 'page': 1},
        expectedCode: expectedCode,
      ),
      throwsFormatException,
    );
    expect(
      () => StockHistoryPage.fromJson(
        {'code': 'OTHER', 'page': 1, 'items': []},
        expectedCode: expectedCode,
      ),
      throwsFormatException,
    );
    expect(
      () => StockHistoryPage.fromJson(
        {'code': expectedCode, 'page': 0, 'items': []},
        expectedCode: expectedCode,
      ),
      throwsFormatException,
    );
  });

  test('rejects movements without a valid id and quantity delta', () {
    for (final movement in [
      {'delta': 1},
      {'movement_id': 'move-1', 'delta': 'invalid'},
      {'movement_id': 'move-1', 'delta': double.infinity},
    ]) {
      expect(
        () => StockHistoryPage.fromJson(
          {
            'code': expectedCode,
            'page': 1,
            'items': [movement],
          },
          expectedCode: expectedCode,
        ),
        throwsFormatException,
      );
    }
  });
}
