import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:orca_order/utils/permissions.dart';
import 'package:orca_order/utils/product_duplicate_check.dart';
import 'package:orca_order/utils/product_form_validation.dart';
import 'package:orca_order/utils/product_image_processor.dart';

ProductFormDraft _validDraft({
  String code = '12345',
  String name = 'مادة اختبار',
  String displayPrice = '10',
}) {
  return ProductFormDraft(
    code: code,
    name: name,
    group: 'مجموعة',
    subGroup: 'فرعية',
    unit1: 'قطعة',
    displayPrice: displayPrice,
  );
}

void main() {
  group('validateProductDraft', () {
    test('valid draft produces no errors', () {
      expect(validateProductDraft(_validDraft()), isEmpty);
    });

    test('reports every missing required field', () {
      final errors = validateProductDraft(const ProductFormDraft());
      expect(errors['code'], 'رمز المادة مطلوب');
      expect(errors['name'], 'اسم المادة مطلوب');
      expect(errors['group'], isNotNull);
      expect(errors['sub_group'], isNotNull);
      expect(errors['unit_1'], isNotNull);
      expect(errors['display_price'], 'السعر مطلوب');
    });

    test('zero price is allowed but negative price is rejected', () {
      expect(validateProductDraft(_validDraft(displayPrice: '0')), isEmpty);
      expect(
        validateProductDraft(_validDraft(displayPrice: '-1'))
            .containsKey('display_price'),
        isTrue,
      );
    });

    test('unit factor is required when a second unit is set', () {
      final draft = ProductFormDraft(
        code: '1',
        name: 'n',
        group: 'g',
        subGroup: 's',
        unit1: 'قطعة',
        unit2: 'علبة',
        factor2: '',
        displayPrice: '1',
      );
      expect(validateProductDraft(draft).containsKey('factor_2'), isTrue);
    });

    test('unit names must be distinct after whitespace and case normalization',
        () {
      final secondUnit = ProductFormDraft(
        code: '1',
        name: 'n',
        group: 'g',
        subGroup: 's',
        unit1: 'قطعة',
        unit2: '  قطعة  ',
        factor2: '12',
        displayPrice: '1',
      );
      final thirdUnit = ProductFormDraft(
        code: '1',
        name: 'n',
        group: 'g',
        subGroup: 's',
        unit1: 'piece',
        unit2: 'Carton',
        factor2: '12',
        unit3: ' carton ',
        factor3: '24',
        displayPrice: '1',
      );
      expect(validateProductDraft(secondUnit)['unit_2'], isNotNull);
      expect(validateProductDraft(thirdUnit)['unit_3'], isNotNull);
    });

    test('quantity price and threshold must be provided together', () {
      final onlyPrice = ProductFormDraft(
        code: '1',
        name: 'n',
        group: 'g',
        subGroup: 's',
        unit1: 'u',
        displayPrice: '1',
        quantityPrice: '5',
      );
      final errors = validateProductDraft(onlyPrice);
      expect(errors.containsKey('quantity_price'), isTrue);
      expect(errors.containsKey('quantity_threshold'), isTrue);
    });

    test('optional empty numeric fields are not errors', () {
      expect(
        validateProductDraft(_validDraft()),
        isNot(contains('wholesale_price')),
      );
    });
  });

  group('ProductNumberInputFormatter', () {
    const formatter = ProductNumberInputFormatter();

    TextEditingValue format(String text) => formatter.formatEditUpdate(
          TextEditingValue.empty,
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
          ),
        );

    test('removes leading zero when typing after it', () {
      expect(format('05').text, '5');
    });

    test('keeps a lone zero', () {
      expect(format('0').text, '0');
    });

    test('normalizes Arabic and Persian numerals and Arabic decimal separator',
        () {
      expect(format('12٫5').text, '12.5');
      expect(format('١٢٫٥').text, '12.5');
      expect(format('۱۲٫۵').text, '12.5');
    });

    test('accepts properly grouped thousands separators', () {
      expect(format('1,234.5').text, '1234.5');
      expect(format('١٬٢٣٤٫٥').text, '1234.5');
    });

    test('rejects malformed or ambiguous values without changing their value',
        () {
      expect(format('12a-3').text, '12a-3');
      expect(parseProductNumber(format('12a-3').text), isNull);
      expect(format('12,5').text, '12,5');
      expect(parseProductNumber(format('12,5').text), isNull);
      expect(format('1,23').text, '1,23');
      expect(parseProductNumber(format('1,23').text), isNull);
    });

    test('prefixes zero before a leading dot', () {
      expect(format('.5').text, '0.5');
    });

    test(
        'preserves a pasted negative sign for validation instead of dropping it',
        () {
      expect(format('-5').text, '-5');
      expect(
        validateProductDraft(_validDraft(displayPrice: format('-5').text))
            .containsKey('display_price'),
        isTrue,
      );
    });
  });

  group('parseProductNumber', () {
    test('parses numbers and rejects empty or invalid text', () {
      expect(parseProductNumber(' 12.5 '), 12.5);
      expect(parseProductNumber('١٢٫٥'), 12.5);
      expect(parseProductNumber('1,234.5'), 1234.5);
      expect(parseProductNumber(''), isNull);
      expect(parseProductNumber('abc'), isNull);
      expect(parseProductNumber('12,5'), isNull);
    });
  });

  group('checkProductDuplicates', () {
    test('detects an existing code regardless of case and spacing', () {
      final result = checkProductDuplicates(
        existingCodes: const ['AB-1', '777'],
        existingNames: const ['Other'],
        code: ' ab-1 ',
        name: 'New',
      );
      expect(result.codeError, 'رمز المادة مستخدم مسبقًا');
      expect(result.nameError, isNull);
      expect(result.hasDuplicate, isTrue);
    });

    test('detects an existing name with collapsed spaces', () {
      final result = checkProductDuplicates(
        existingCodes: const ['1'],
        existingNames: const ['Steel   Pipe'],
        code: '2',
        name: 'steel pipe',
      );
      expect(result.nameError, 'اسم المادة موجود مسبقًا');
      expect(result.codeError, isNull);
    });

    test('new code and name are accepted', () {
      final result = checkProductDuplicates(
        existingCodes: const ['1'],
        existingNames: const ['A'],
        code: '2',
        name: 'B',
      );
      expect(result.hasDuplicate, isFalse);
    });
  });

  group('encodeProductImagePng', () {
    test('converts JPEG to PNG and limits the longest side', () {
      final source = img.Image(width: 2000, height: 1000);
      final jpg = Uint8List.fromList(img.encodeJpg(source));

      final out = encodeProductImagePng(jpg, maxDimension: 1024);
      expect(out, isNotNull);

      // توقيع PNG: 89 50 4E 47
      expect(out!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);

      final decoded = img.decodePng(out);
      expect(decoded, isNotNull);
      expect(decoded!.width, 1024);
      expect(decoded.height, 512);
    });

    test('keeps small images at their original size', () {
      final source = img.Image(width: 300, height: 200);
      final out = encodeProductImagePng(
        Uint8List.fromList(img.encodePng(source)),
      );
      final decoded = img.decodePng(out!);
      expect(decoded!.width, 300);
      expect(decoded.height, 200);
    });

    test('preserves transparent PNG and WebP pixels', () {
      final source = img.Image(width: 2, height: 1, numChannels: 4)
        ..setPixelRgba(0, 0, 220, 40, 30, 0)
        ..setPixelRgba(1, 0, 20, 180, 90, 255);
      final png = encodeProductImagePng(
        Uint8List.fromList(img.encodePng(source)),
      );
      final webp = encodeProductImagePng(
        Uint8List.fromList(img.encodeWebP(source, lossless: true)),
      );

      for (final bytes in [png, webp]) {
        expect(bytes, isNotNull);
        final decoded = img.decodePng(bytes!);
        expect(decoded!.getPixel(0, 0).a.toInt(), 0);
        expect(decoded.getPixel(1, 0).a.toInt(), 255);
        expect(decoded.getPixel(1, 0).r.toInt(), 20);
      }

      final transparent = img.Image(width: 4, height: 2, numChannels: 4);
      for (var y = 0; y < transparent.height; y++) {
        for (var x = 0; x < transparent.width; x++) {
          transparent.setPixelRgba(x, y, 80, 90, 100, 0);
        }
      }
      final resized = encodeProductImagePng(
        Uint8List.fromList(img.encodePng(transparent)),
        maxDimension: 2,
      );
      final resizedDecoded = img.decodePng(resized!);
      expect(resizedDecoded!.width, 2);
      expect(resizedDecoded.height, 1);
      expect(resizedDecoded.getPixel(0, 0).a.toInt(), 0);
      expect(resizedDecoded.getPixel(1, 0).a.toInt(), 0);
    });

    test('returns null for unreadable bytes', () {
      expect(
        encodeProductImagePng(Uint8List.fromList([1, 2, 3, 4])),
        isNull,
      );
    });

    test('rejects an oversized encoded source before decoding', () {
      expect(
        () => encodeProductImagePng(
          Uint8List(maxProductImageSourceBytes + 1),
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('permissions', () {
    test('only admin and accountant can add products', () {
      expect(PermissionHelper.canAddProduct(AppRole.admin), isTrue);
      expect(PermissionHelper.canAddProduct(AppRole.accountant), isTrue);
      expect(PermissionHelper.canAddProduct(AppRole.manager), isFalse);
      expect(PermissionHelper.canAddProduct(AppRole.warehouse), isFalse);
      expect(PermissionHelper.canAddProduct(AppRole.salesperson), isFalse);
      expect(PermissionHelper.canAddProduct(AppRole.customer), isFalse);
      expect(PermissionHelper.canAddProduct(AppRole.user), isFalse);
    });
  });
}
