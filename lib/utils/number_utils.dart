import 'package:flutter/services.dart';

import 'arithmetic_expression.dart';

// أدوات آمنة للتعامل مع الأرقام والعملات.
// تمنع أخطاء null عند استخدام toStringAsFixed وتحوّل القيم النصية والـ dynamic بشكل آمن.

/// Formats numeric input with thousands separators without changing its value.
class ThousandsSeparatorInputFormatter extends TextInputFormatter {
  const ThousandsSeparatorInputFormatter({this.allowDecimal = true});

  final bool allowDecimal;

  static final RegExp _operatorPattern = RegExp(r'[+*/×÷()xX]|(?<=.)-');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    // تعبير حسابي مثل 5×150 يُترك كما هو ليُحسب عند الحفظ.
    if (_operatorPattern.hasMatch(newValue.text)) return newValue;
    final selectionOffset =
        newValue.selection.isValid ? newValue.selection.extentOffset : -1;
    final source = newValue.text;
    final normalized = _normalizedCharacters(source);
    if (normalized == null) return oldValue;
    final logicalCursor = selectionOffset < 0
        ? null
        : _normalizedCharacters(source.substring(
            0, selectionOffset.clamp(0, source.length).toInt()));
    final sign = normalized.startsWith('-') ? '-' : '';
    final rawUnsigned = sign.isEmpty ? normalized : normalized.substring(1);
    // إزالة الأصفار البادئة (05 → 5) مع الإبقاء على 0 و 0.5 كما هما.
    final unsigned = rawUnsigned.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    final pieces = unsigned.split('.');
    final integer =
        pieces.first.isEmpty && pieces.length > 1 ? '0' : pieces.first;
    final hasDecimal = allowDecimal && unsigned.contains('.');
    final fraction = pieces.length > 1 ? pieces[1] : '';
    final groupedInteger = integer.replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ',',
    );
    final formatted = '$sign$groupedInteger${hasDecimal ? '.$fraction' : ''}';

    if (logicalCursor == null) {
      return TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length),
      );
    }

    var cursor = 0;
    var logicalCount = 0;
    while (cursor < formatted.length && logicalCount < logicalCursor.length) {
      if (formatted[cursor] != ',') logicalCount++;
      cursor++;
    }
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: cursor),
    );
  }

  String? _normalizedCharacters(String input) {
    final output = StringBuffer();
    var hasDecimal = false;
    for (final rune in input.runes) {
      var char = String.fromCharCode(rune);
      if (rune >= 0x0660 && rune <= 0x0669) {
        char = String.fromCharCode(0x30 + rune - 0x0660);
      } else if (rune >= 0x06F0 && rune <= 0x06F9) {
        char = String.fromCharCode(0x30 + rune - 0x06F0);
      } else if (char == '٫') {
        char = '.';
      } else if (char == '٬') {
        char = ',';
      }

      if (char.codeUnitAt(0) >= 0x30 && char.codeUnitAt(0) <= 0x39) {
        output.write(char);
      } else if (char == ',') {
        continue;
      } else if (allowDecimal && char == '.' && !hasDecimal) {
        output.write('.');
        hasDecimal = true;
      } else if (char == '-' && output.isEmpty) {
        output.write('-');
      } else {
        return null;
      }
    }
    return output.toString();
  }
}

double? tryParseFormattedNumber(dynamic value) {
  if (value is num) return value.toDouble();
  final normalized = _normalizeInputDigits(value
          ?.toString()
          .trim()
          .replaceAll(',', '')
          .replaceAll('٫', '.')
          .replaceAll('٬', '')
          .replaceAll(' ', '') ??
      '');
  return normalized.isEmpty
      ? null
      : double.tryParse(normalized) ?? evaluateArithmeticExpression(normalized);
}

int? tryParseFormattedInteger(dynamic value) {
  if (value is num) return value.toInt();
  final normalized = _normalizeInputDigits(value
          ?.toString()
          .trim()
          .replaceAll(',', '')
          .replaceAll('٬', '')
          .replaceAll(' ', '') ??
      '');
  if (normalized.isEmpty) return null;
  final parsed = int.tryParse(normalized);
  if (parsed != null) return parsed;
  final evaluated = evaluateArithmeticExpression(normalized);
  return evaluated != null && evaluated == evaluated.roundToDouble()
      ? evaluated.toInt()
      : null;
}

String _normalizeInputDigits(String value) => value.replaceAllMapped(
      RegExp('[٠-٩۰-۹]'),
      (match) {
        final rune = match.group(0)!.runes.single;
        final zero = rune >= 0x06F0 && rune <= 0x06F9 ? 0x06F0 : 0x0660;
        return String.fromCharCode(0x30 + rune - zero);
      },
    );

/// تحويل قيمة ديناميكية إلى double بشكل آمن
double toSafeDouble(dynamic value, {double fallback = 0.0}) {
  if (value == null) return fallback;
  if (value is num) return value.toDouble();

  final normalized = value
      .toString()
      .trim()
      .replaceAll(',', '')
      .replaceAll('\$', '')
      .replaceAll('USD', '')
      .replaceAll('SYP', '')
      .replaceAll(' ', '');

  if (normalized.isEmpty) return fallback;
  return double.tryParse(normalized) ?? fallback;
}

/// تنسيق القيمة كعملة بشكل آمن
String formatMoney(
  dynamic value, {
  String currency = 'USD',
  int decimalPlaces = 2,
  bool showUnavailable = false,
  bool isUnavailable = false,
  String unavailableText = 'غير متوفر',
  String unpricedText = 'غير مسعّر',
  bool allowZero = true,
}) {
  if (isUnavailable && showUnavailable) return unavailableText;
  if (value == null || value.toString().trim().isEmpty) return unpricedText;

  final amount = toSafeDouble(value, fallback: double.nan);
  if (amount.isNaN) return unpricedText;
  if (amount == 0.0 && !allowZero) return unpricedText;

  return '${amount.toStringAsFixed(decimalPlaces)} $currency';
}

/// تنسيق مختصر للعملة - يستخدم في القوائم
String formatMoneyShort(
  dynamic value, {
  String currency = 'USD',
  int decimalPlaces = 2,
}) {
  if (value == null || value.toString().trim().isEmpty) {
    return '${0.toStringAsFixed(decimalPlaces)} $currency';
  }
  final amount = toSafeDouble(value, fallback: 0.0);
  return '${amount.toStringAsFixed(decimalPlaces)} $currency';
}

/// تنسيق رقم بفواصل الآلاف (مثل 13,500 أو 1,234.50)
String formatGroupedNumber(num value, {int decimals = 0}) {
  final fixed = value.abs().toStringAsFixed(decimals);
  final isZero = double.parse(fixed) == 0;
  final negative = value < 0 && !isZero;
  final parts = fixed.split('.');
  final digits = parts[0];
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  final integerPart = buffer.toString();
  final body = parts.length > 1 ? '$integerPart.${parts[1]}' : integerPart;
  return negative ? '-$body' : body;
}

/// Formats nullable or dynamic numeric values for display without changing
/// their stored value. Invalid or missing values are shown as zero.
String formatGroupedValue(dynamic value, {int decimals = 2}) {
  final places = decimals.clamp(0, 20);
  final amount = tryParseFormattedNumber(value);
  if (amount == null || !amount.isFinite) {
    return 0.toStringAsFixed(places);
  }
  return formatGroupedNumber(amount, decimals: places);
}

/// تنسيق مبلغ بفواصل الآلاف مع رمز العملة
String formatMoneyGrouped(
  num amount, {
  String currency = 'USD',
  int decimalPlaces = 2,
}) =>
    '${formatGroupedNumber(amount, decimals: decimalPlaces)} $currency';

/// التحقق مما إذا كان السعر موجوداً وصالحاً (> 0)
bool hasValidPrice(dynamic value) {
  if (value == null) return false;
  final amount = toSafeDouble(value, fallback: double.nan);
  return !amount.isNaN && amount > 0;
}

/// الحصول على السعر النهائي بأمان من عنصر طلب
dynamic getFinalPrice(Map<String, dynamic> item) {
  final finalPrice = item['final_price'] ?? item['finalPrice'];
  if (finalPrice != null && finalPrice.toString().trim().isNotEmpty) {
    final parsed = toSafeDouble(finalPrice, fallback: double.nan);
    if (!parsed.isNaN && parsed > 0) return parsed;
  }

  final offerPrice = item['price_offer'] ??
      item['priceOffer'] ??
      item['display_price'] ??
      item['displayPrice'] ??
      item['default_price'];

  if (offerPrice != null && offerPrice.toString().trim().isNotEmpty) {
    final parsed = toSafeDouble(offerPrice, fallback: double.nan);
    if (!parsed.isNaN) return parsed;
  }

  return null;
}

bool isItemUnavailable(Map<String, dynamic> item) {
  final status = item['availability_status']?.toString().toLowerCase();
  final isUnavailable = item['is_unavailable'];
  return status == 'unavailable' ||
      status == 'not_available' ||
      isUnavailable == true ||
      isUnavailable.toString().toLowerCase() == 'true';
}

/// حساب إجمالي البنود بأمان
double calculateTotal(List<Map<String, dynamic>> items,
    {bool excludeUnavailable = true}) {
  return items.fold<double>(0.0, (sum, item) {
    if (excludeUnavailable && isItemUnavailable(item)) return sum;

    final quantity = toSafeDouble(
      item['quantity_approved'] ??
          item['approved_quantity'] ??
          item['quantity_requested'] ??
          item['requested_quantity'],
      fallback: 0.0,
    );

    if (quantity <= 0) return sum;
    final price = toSafeDouble(getFinalPrice(item), fallback: 0.0);
    return sum + (quantity * price);
  });
}

/// دالة مساعدة لقراءة السعر من JSON بأمان
double parsePriceFromJson(dynamic value, {double fallback = 0.0}) {
  if (value == null) return fallback;
  if (value is num) return value.toDouble();

  String str = value.toString().trim();
  if (str.isEmpty || str.toLowerCase() == 'null') return fallback;

  str = str
      .replaceAll(',', '')
      .replaceAll('\$', '')
      .replaceAll('USD', '')
      .replaceAll('SYP', '')
      .replaceAll(' ', '');

  return double.tryParse(str) ?? fallback;
}
