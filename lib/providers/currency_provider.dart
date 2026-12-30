import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/api_service.dart';
import '../services/currency_service.dart';
import '../utils/permissions.dart';

class CurrencyProvider extends ChangeNotifier {
  static const largeRateChangeThreshold = 0.25;

  CurrencyProvider({CurrencyApiService? api})
      : _api = api ?? ApiService().currency {
    if (ApiService().currentUser != null) unawaited(load());
  }

  final CurrencyApiService _api;
  Currency _baseCurrency = Currency.syp;
  Currency _customerDisplayCurrency = Currency.syp;
  double _exchangeRate = 15000;
  int _rounding = 1;
  List<ExchangeRate> _rates = const [];
  bool _isLoading = false;
  Object? _error;

  Currency get baseCurrency => _baseCurrency;
  Currency get customerDisplayCurrency => _customerDisplayCurrency;
  double get exchangeRate => _exchangeRate;
  int get rounding => _rounding;
  List<ExchangeRate> get rates => List.unmodifiable(_rates);
  bool get isLoading => _isLoading;
  Object? get error => _error;

  Currency get displayCurrency {
    final role = PermissionHelper.fromString(
        ApiService().currentUser?['role']?.toString() ?? '');
    return role == AppRole.customer ? _customerDisplayCurrency : _baseCurrency;
  }

  double convertPrice(double amount, String sourceCurrency) {
    final value = CurrencyService.convert(
      amount,
      Currency.fromCode(sourceCurrency),
      displayCurrency,
      _exchangeRate,
    );
    if (displayCurrency == Currency.syp) {
      return (value / _rounding).roundToDouble() * _rounding;
    }
    return value;
  }

  Future<void> load() async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      final response = await _api.getSettings();
      _applySettings(response['settings']);
      final role = PermissionHelper.fromString(
          ApiService().currentUser?['role']?.toString() ?? '');
      if (role == AppRole.admin || role == AppRole.accountant) {
        _rates = await _api.getRateHistory();
      }
    } catch (error) {
      _error = error;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> saveSettings({
    required Currency baseCurrency,
    required double exchangeRate,
    required Currency customerDisplayCurrency,
    required int rounding,
    bool confirmLargeChange = false,
  }) async {
    if (!exchangeRate.isFinite || exchangeRate <= 0) {
      throw ArgumentError.value(exchangeRate, 'exchangeRate');
    }
    final response = await _api.updateSettings({
      'base_currency': baseCurrency.code,
      'exchange_rate': exchangeRate,
      'customer_display_currency': customerDisplayCurrency.code,
      'rounding': rounding,
      'confirm_large_change': confirmLargeChange,
    });
    _applySettings(response['settings']);
    _error = null;
    notifyListeners();
    _rates = await _api.getRateHistory();
    notifyListeners();
  }

  Future<void> addExchangeRate({
    required double rate,
    String note = '',
    bool confirmLargeChange = false,
  }) async {
    if (!rate.isFinite || rate <= 0) {
      throw ArgumentError.value(rate, 'rate');
    }
    await _api.setExchangeRate(
      rate: rate,
      note: note,
      confirmLargeChange: confirmLargeChange,
    );
    await load();
  }

  bool isLargeRateChange(double newRate) =>
      _exchangeRate > 0 &&
      (newRate - _exchangeRate).abs() / _exchangeRate >
          largeRateChangeThreshold;

  ExchangeRate? getRateAt(DateTime date) =>
      CurrencyService.getRateAt(_rates, date);

  ExchangeRate? getRateForLegacyDocument(DateTime date) =>
      getRateAt(date) ??
      (_rates.isEmpty
          ? null
          : (_rates.toList()
                ..sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom)))
              .first);

  void _applySettings(dynamic value) {
    if (value is! Map) {
      throw const FormatException('إعدادات العملة غير صالحة');
    }
    final settings = Map<String, dynamic>.from(value);
    _baseCurrency =
        Currency.fromCode(settings['base_currency'], fallback: Currency.syp);
    _customerDisplayCurrency = Currency.fromCode(
      settings['customer_display_currency'],
      fallback: Currency.syp,
    );
    final rate = double.tryParse(settings['exchange_rate']?.toString() ?? '');
    if (rate == null || !rate.isFinite || rate <= 0) {
      throw const FormatException('سعر الصرف المستلم غير صالح');
    }
    _exchangeRate = rate;
    final rounding = int.tryParse(settings['rounding']?.toString() ?? '');
    _rounding = const {1, 2, 5, 10}.contains(rounding) ? rounding! : 1;
  }
}
