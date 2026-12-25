import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/product.dart';
import 'package:orca_order/utils/smart_product_search.dart';

Product product({
  required String code,
  required String name,
  String group = '',
  String origin = '',
  String? barcode,
}) {
  return Product(
    code: code,
    name: name,
    category: group,
    group: group,
    origin: origin,
    barcode: barcode,
    unit: 'قطعة',
    price: 1,
  );
}

void main() {
  final handle = product(
    code: 'A-123',
    name: 'مسكة باب مارسيدس',
    group: 'قطع الغيار',
    origin: 'ألمانيا',
  );

  test('matches separated words and word initials in Arabic', () {
    final index = SmartProductSearchIndex([
      product(code: 'B-10', name: 'باب بي ام دبليو'),
      handle,
    ]);

    expect(index.search('مسكة مارسيدس'), contains(handle));
    expect(index.search('مس با ما').first, handle);
    expect(index.search('مارسيدس مسكة').first, handle);
  });

  test('finds a valid token assignment when a greedy choice would fail', () {
    final candidate = product(code: 'P-1', name: 'abcd abc');
    final index = SmartProductSearchIndex([candidate]);

    expect(index.search('ab cd'), [candidate]);
  });

  test('normalizes Arabic letters, diacritics and Arabic numerals', () {
    final indexed = product(
      code: '١٢٣',
      name: 'مَسْكَة باب مرسيدس',
      group: 'أجزاء',
      origin: 'مصر',
    );
    final index = SmartProductSearchIndex([indexed]);

    expect(index.search('مسكه 123'), contains(indexed));
    expect(index.search('اجزاء'), contains(indexed));
  });

  test('prioritizes exact product codes and excludes unrelated results', () {
    final exactCode = product(code: 'MS-1', name: 'قطعة مختلفة');
    final nameMatch = product(code: 'OTHER', name: 'مسكة باب');
    final index = SmartProductSearchIndex([
      nameMatch,
      product(code: 'THIRD', name: 'غير مرتبط'),
      exactCode,
    ]);

    expect(index.search('MS-1').first, exactCode);
    expect(index.search('مسكة باب'), [nameMatch]);
    expect(index.search('مجهول'), isEmpty);
  });

  test('preserves barcode through JSON serialization', () {
    final original = product(
      code: 'ITEM-1',
      name: 'منتج',
      barcode: '8691234567890',
    );

    final restored = Product.fromJson(original.toJson());

    expect(restored.barcode, original.barcode);
  });

  test('matches exact and partial barcode queries', () {
    final withBarcode = product(
      code: 'ITEM-1',
      name: 'منتج مختلف',
      barcode: '8691234567890',
    );
    final nameMatch = product(code: 'ITEM-2', name: '869123');
    final index = SmartProductSearchIndex([nameMatch, withBarcode]);

    expect(index.search('8691234567890').first, withBarcode);
    expect(index.search('86912345').first, withBarcode);
  });
}
