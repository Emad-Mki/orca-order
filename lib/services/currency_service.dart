import 'package:intl/intl.dart';

enum Currency {
  syp,
  usd;

  String get code => name.toUpperCase();

  String get symbol => this == Currency.syp ? 'ل.س' : r'$';

  static Currency fromCode(Object? value, {Currency fallback = Currency.usd}) {
    switch (value?.toString().trim().toUpperCase()) {
      case 'SYP':
        return Currency.syp;
      case 'USD':
        return Currency.usd;
      default:
        return fallback;
    }
  }
}

class ExchangeRate {
  const ExchangeRate({
    required this.id,
    required this.rate,
    required this.effectiveFrom,
    this.createdBy = '',
    this.note,
  });

  final String id;
  final double rate;
  final DateTime effectiveFrom;
  final String createdBy;
  final String? note;

  factory ExchangeRate.fromJson(Map<String, dynamic> json) => ExchangeRate(
        id: json['id']?.toString() ?? '',
        rate: double.parse(json['rate'].toString()),
        effectiveFrom: DateTime.parse(json['effective_from'].toString()),
        createdBy: json['created_by']?.toString() ?? '',
        note: json['note']?.toString(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'rate': rate,
        'base_pair': 'USD_SYP',
        'effective_from': effectiveFrom.toIso8601String(),
        'created_by': createdBy,
        if (note != null) 'note': note,
      };
}

abstract final class CurrencyService {
  static double convert(
    double amount,
    Currency from,
    Currency to,
    double rate,
  ) {
    if (!rate.isFinite || rate <= 0) {
      throw ArgumentError.value(rate, 'rate', 'Must be greater than zero');
    }
    if (from == to) return amount;
    return from == Currency.usd ? amount * rate : amount / rate;
  }

  static String formatPrice(double amount, Currency currency) {
    final formatter = currency == Currency.syp
        ? NumberFormat('#,##0', 'en_US')
        : NumberFormat('#,##0.00', 'en_US');
    return '${formatter.format(amount)} ${currency.symbol}';
  }

  static ExchangeRate? getRateAt(
    Iterable<ExchangeRate> rates,
    DateTime date,
  ) {
    ExchangeRate? effective;
    for (final rate in rates) {
      if (!rate.effectiveFrom.isAfter(date) &&
          (effective == null ||
              rate.effectiveFrom.isAfter(effective.effectiveFrom))) {
        effective = rate;
      }
    }
    return effective;
  }
}
