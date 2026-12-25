import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/utils/number_utils.dart';

void main() {
  test('money formatter includes the selected currency exactly once', () {
    expect(formatMoneyShort(12.345, currency: 'USD'), '12.35 USD');
    expect(
      formatMoneyShort(1234.6, currency: 'SYP', decimalPlaces: 0),
      '1235 SYP',
    );
    expect(
      formatMoney(12, currency: 'USD', decimalPlaces: 0),
      '12 USD',
    );
  });

  test('money parser accepts values carrying a currency code', () {
    expect(toSafeDouble('12.50 USD'), 12.5);
    expect(toSafeDouble('1500 SYP'), 1500);
    expect(tryParseFormattedNumber('1,234.50'), 1234.5);
    expect(tryParseFormattedNumber('١٬٢٣٤٫٥٠'), 1234.5);
    expect(tryParseFormattedInteger('12,345'), 12345);
  });

  test('thousands formatter groups digits and preserves decimal input', () {
    const formatter = ThousandsSeparatorInputFormatter();
    const oldValue = TextEditingValue.empty;

    final grouped = formatter.formatEditUpdate(
      oldValue,
      const TextEditingValue(
        text: '1234567.80',
        selection: TextSelection.collapsed(offset: 10),
      ),
    );
    expect(grouped.text, '1,234,567.80');
    expect(grouped.selection.extentOffset, grouped.text.length);

    final integer = const ThousandsSeparatorInputFormatter(allowDecimal: false)
        .formatEditUpdate(
      oldValue,
      const TextEditingValue(
        text: '123456',
        selection: TextSelection.collapsed(offset: 6),
      ),
    );
    expect(integer.text, '123,456');
  });

  test('thousands formatter rejects unsupported characters instead of merging',
      () {
    const formatter = ThousandsSeparatorInputFormatter();
    const oldValue = TextEditingValue(
      text: '12',
      selection: TextSelection.collapsed(offset: 2),
    );
    for (final invalid in ['10+20', '1/2', '1.2.3']) {
      final result = formatter.formatEditUpdate(
        oldValue,
        TextEditingValue(
          text: invalid,
          selection: TextSelection.collapsed(offset: invalid.length),
        ),
      );
      expect(result, oldValue);
    }

    final arabic = formatter.formatEditUpdate(
      oldValue,
      const TextEditingValue(
        text: '١٬٢٣٤٫٥٠',
        selection: TextSelection.collapsed(offset: 8),
      ),
    );
    expect(arabic.text, '1,234.50');
  });
}
