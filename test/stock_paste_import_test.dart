import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/product.dart';
import 'package:orca_order/screens/stock_paste_import.dart';

Product _product({String code = 'ABC', String name = 'Part'}) => Product(
      code: code,
      name: name,
      category: 'Parts',
      origin: '',
      unit: 'piece',
      price: 1,
      quantity: 8,
      stockQuantity: 10,
    );

void main() {
  final products = [_product()];

  test('uses the selected separator and parses semicolon decimal quantities',
      () {
    final rows = parseStockPaste(
      '\ncode;quantity\nABC;2,5',
      products,
      delimiter: StockPasteDelimiter.semicolon,
    );

    expect(rows, hasLength(1));
    expect(rows.single.isValid, isTrue);
    expect(rows.single.quantity, 2.5);
    expect(rows.single.currentQuantity, 10);
    expect(rows.single.difference, -7.5);
  });

  test('rejects unexpected columns and malformed CSV quoting', () {
    final rows = parseStockPaste(
      'ABC,25,comment\nABC,"25',
      products,
    );

    expect(rows, hasLength(2));
    expect(rows[0].error, contains('عمودين'));
    expect(rows[1].error, contains('اقتباس CSV غير مغلق'));
  });

  test('supports quoted CSV fields and escaped quotes', () {
    final csvProduct = _product(code: 'A,B', name: 'Part "A"');
    final rows = parseStockPaste(
      '"A,B","1,000"',
      [csvProduct],
    );

    expect(rows.single.isValid, isTrue);
    expect(rows.single.quantity, 1000);
    expect(rows.single.product?.code, 'A,B');
    expect(
      parseStockPaste('"A,B","2,5"', [csvProduct]).single.error,
      'الكمية غير صالحة',
    );

    final quotedProduct = _product(code: 'A"B');
    expect(
      parseStockPaste('"A""B",1', [quotedProduct]).single.isValid,
      isTrue,
    );
  });

  test('parses formatted Arabic numbers and rejects non-finite quantities', () {
    final rows = parseStockPaste(
      'ABC;١٢٫٥\nABC;Infinity',
      products,
      delimiter: StockPasteDelimiter.semicolon,
    );

    expect(rows[0].quantity, 12.5);
    expect(rows[0].isValid, isTrue);
    expect(rows[1].error, 'الكمية يجب أن تكون رقماً محدوداً');
  });

  test('exports a preflight CSV with stock delta and validation result', () {
    final rows = parseStockPaste(
      'ABC,12\nUNKNOWN,3',
      products,
    );
    final report = stockPasteReportCsv(rows);

    expect(report, contains('الرصيد الحالي'));
    expect(report, contains('10'));
    expect(report, contains('12'));
    expect(report, contains('2'));
    expect(report, contains('المادة غير موجودة في المخزون'));
  });
}
