/// Formatting for printed documents only. No rounded value is persisted.
class InvoiceDecimal {
  const InvoiceDecimal(this.coefficient, this.scale);
  final BigInt coefficient;
  final int scale;

  static InvoiceDecimal parse(dynamic value) {
    if (value == null || value.toString().trim().isEmpty) {
      return InvoiceDecimal(BigInt.zero, 0);
    }
    final text = value
        .toString()
        .trim()
        .replaceAll(',', '')
        .replaceAll(RegExp(r'\s|USD|SYP|\$', caseSensitive: false), '');
    final match = RegExp(r'^([+-]?)(\d+)(?:\.(\d*))?(?:[eE]([+-]?\d+))?$')
        .firstMatch(text);
    if (match == null) {
      throw FormatException('قيمة رقمية غير صالحة للطباعة: $value');
    }
    final fraction = match[3] ?? '';
    final exponent = int.tryParse(match[4] ?? '0') ?? 0;
    if (exponent.abs() > 100) {
      throw FormatException('قيمة رقمية كبيرة للغاية: $value');
    }
    var coefficient = BigInt.parse('${match[1]}${match[2]}$fraction');
    var scale = fraction.length - exponent;
    if (scale < 0) {
      coefficient *= BigInt.from(10).pow(-scale);
      scale = 0;
    }
    return InvoiceDecimal(coefficient, scale);
  }

  InvoiceDecimal operator +(InvoiceDecimal other) {
    final target = scale > other.scale ? scale : other.scale;
    return InvoiceDecimal(
      coefficient * BigInt.from(10).pow(target - scale) +
          other.coefficient * BigInt.from(10).pow(target - other.scale),
      target,
    );
  }

  InvoiceDecimal operator -(InvoiceDecimal other) =>
      this + InvoiceDecimal(-other.coefficient, other.scale);

  InvoiceDecimal operator *(InvoiceDecimal other) =>
      InvoiceDecimal(coefficient * other.coefficient, scale + other.scale);

  BigInt minorUnits(int decimals, {bool ceiling = false}) {
    if (decimals < 0 || decimals > 8) {
      throw RangeError.range(decimals, 0, 8, 'decimals');
    }
    final divisor = BigInt.from(10).pow(scale);
    final numerator = coefficient * BigInt.from(10).pow(decimals);
    var units = numerator ~/ divisor;
    if (ceiling &&
        numerator > BigInt.zero &&
        numerator.remainder(divisor) != BigInt.zero) {
      units += BigInt.one;
    } else if (!ceiling &&
        (numerator.remainder(divisor).abs() * BigInt.from(2)) >= divisor) {
      units += numerator.isNegative ? -BigInt.one : BigInt.one;
    }
    return units;
  }

  String formatAtScale(int decimals, {bool ceiling = false}) =>
      formatScaled(minorUnits(decimals, ceiling: ceiling), decimals);

  String formatExact() {
    final negative = coefficient < BigInt.zero;
    final digits = coefficient.abs().toString().padLeft(scale + 1, '0');
    if (scale == 0) return '${negative ? '-' : ''}$digits';
    final whole = digits.substring(0, digits.length - scale);
    final fraction = digits.substring(digits.length - scale);
    final trimmedFraction = fraction.replaceFirst(RegExp(r'0+$'), '');
    if (trimmedFraction.isEmpty) return '${negative ? '-' : ''}$whole';
    return '${negative ? '-' : ''}$whole.$trimmedFraction';
  }

  String formatExactWithoutRounding(int decimals) {
    final exact = formatExact();
    if (exact.contains('.')) {
      final parts = exact.split('.');
      final fraction = parts[1];
      if (fraction.length < decimals) {
        return '${parts[0]}.${fraction.padRight(decimals, '0')}';
      }
      return exact;
    }
    if (decimals == 0) return exact;
    return '$exact.${'0' * decimals}';
  }

  BigInt cents({bool ceiling = false, int increment = 1}) {
    final divisor = BigInt.from(10).pow(scale) * BigInt.from(increment);
    final numerator = coefficient * BigInt.from(100);
    var units = numerator ~/ divisor;
    if (ceiling &&
        numerator > BigInt.zero &&
        numerator.remainder(divisor) != BigInt.zero) {
      units += BigInt.one;
    }
    return units * BigInt.from(increment);
  }

  static String formatCents(BigInt cents) {
    return formatScaled(cents, 2);
  }

  static String formatScaled(BigInt units, int decimals) {
    if (decimals < 0 || decimals > 8) {
      throw RangeError.range(decimals, 0, 8, 'decimals');
    }
    if (decimals == 0) return units.toString();
    final negative = units < BigInt.zero;
    final digits = units.abs().toString().padLeft(decimals + 1, '0');
    return '${negative ? '-' : ''}'
        '${digits.substring(0, digits.length - decimals)}.'
        '${digits.substring(digits.length - decimals)}';
  }

  String format({bool ceiling = false, int increment = 1}) =>
      formatCents(cents(ceiling: ceiling, increment: increment));
}

class InvoicePrintFormat {
  static String date(dynamic value) {
    if (value == null || value.toString().trim().isEmpty) return 'غير متوفر';
    DateTime? date;
    if (value is DateTime) {
      date = value.toUtc().add(const Duration(hours: 3));
    } else {
      final text = value.toString().trim();
      final serial = num.tryParse(text);
      if (serial != null && serial >= 1 && serial < 3000000) {
        date = DateTime.utc(1899, 12, 30)
            .add(Duration(milliseconds: (serial * 86400000).round()));
      } else {
        final localized = RegExp(
          r'^(\d{1,2})/(\d{1,2})/(\d{4})(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(ص|م|AM|PM)?)?$',
          caseSensitive: false,
        ).firstMatch(text);
        if (localized != null) {
          var hour = int.parse(localized[4] ?? '0');
          final suffix = (localized[7] ?? '').toUpperCase();
          if (suffix.isNotEmpty) {
            if (hour < 1 || hour > 12) {
              throw FormatException('تاريخ غير صالح: $text');
            }
            hour = hour % 12 + (suffix == 'م' || suffix == 'PM' ? 12 : 0);
          }
          date = DateTime.utc(
              int.parse(localized[3]!),
              int.parse(localized[2]!),
              int.parse(localized[1]!),
              hour,
              int.parse(localized[5] ?? '0'),
              int.parse(localized[6] ?? '0'));
          if (date.day != int.parse(localized[1]!) ||
              date.month != int.parse(localized[2]!) ||
              hour > 23 ||
              int.parse(localized[5] ?? '0') > 59 ||
              int.parse(localized[6] ?? '0') > 59) {
            throw FormatException('تاريخ غير صالح: $text');
          }
        } else {
          final isoDate =
              RegExp(r'^(\d{4})-(\d{2})-(\d{2})(?:[Tt ]|$)').firstMatch(text);
          if (isoDate != null) {
            final year = int.parse(isoDate[1]!);
            final month = int.parse(isoDate[2]!);
            final day = int.parse(isoDate[3]!);
            final calendarDate = DateTime.utc(year, month, day);
            if (calendarDate.year != year ||
                calendarDate.month != month ||
                calendarDate.day != day) {
              throw FormatException('تاريخ غير صالح: $text');
            }
          }
          final hasZone = RegExp(r'(?:Z|[+-]\d\d:?\d\d)$', caseSensitive: false)
              .hasMatch(text);
          final parsed = DateTime.tryParse(text);
          if (parsed != null) {
            date = hasZone
                ? parsed.toUtc().add(const Duration(hours: 3))
                : DateTime.utc(
                    parsed.year,
                    parsed.month,
                    parsed.day,
                    parsed.hour,
                    parsed.minute,
                    parsed.second,
                    parsed.millisecond);
          }
        }
      }
    }
    if (date == null) throw FormatException('تاريخ غير صالح للطباعة: $value');
    String two(int number) => number.toString().padLeft(2, '0');
    final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
    return '${two(date.day)}/${two(date.month)}/${date.year} ${two(hour)}:${two(date.minute)} ${date.hour < 12 ? 'ص' : 'م'}';
  }

  static String phone(dynamic value) =>
      (value ?? '').toString().trim().split(RegExp(r'[,،;؛\n]')).first.trim();
}
