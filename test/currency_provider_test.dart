import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/providers/currency_provider.dart';
import 'package:orca_order/services/api_service.dart';
import 'package:orca_order/services/currency_service.dart';

class _FakeCurrencyApi extends CurrencyApiService {
  _FakeCurrencyApi() : super(ApiService());

  Map<String, dynamic>? lastUpdate;

  @override
  Future<Map<String, dynamic>> getSettings() async => {
        'settings': {
          'base_currency': 'SYP',
          'exchange_rate': 15000,
          'customer_display_currency': 'SYP',
          'rounding': 1,
        },
      };

  @override
  Future<Map<String, dynamic>> updateSettings(
    Map<String, dynamic> settings,
  ) async {
    lastUpdate = settings;
    return getSettings();
  }

  @override
  Future<List<ExchangeRate>> getRateHistory() async => const [];
}

void main() {
  test('rate changes above 25% of the official rate need confirmation',
      () async {
    final provider = CurrencyProvider(api: _FakeCurrencyApi());
    await provider.load();

    expect(provider.isLargeRateChange(18750), isFalse);
    expect(provider.isLargeRateChange(11250), isFalse);
    expect(provider.isLargeRateChange(18751), isTrue);
    expect(provider.isLargeRateChange(11249), isTrue);
  });

  test('saveSettings sends the confirmation flag to the backend', () async {
    final api = _FakeCurrencyApi();
    final provider = CurrencyProvider(api: api);
    await provider.load();

    await provider.saveSettings(
      baseCurrency: Currency.syp,
      exchangeRate: 15100,
      customerDisplayCurrency: Currency.syp,
      rounding: 1,
    );
    expect(api.lastUpdate?['confirm_large_change'], isFalse);

    await provider.saveSettings(
      baseCurrency: Currency.syp,
      exchangeRate: 20000,
      customerDisplayCurrency: Currency.syp,
      rounding: 1,
      confirmLargeChange: true,
    );
    expect(api.lastUpdate?['confirm_large_change'], isTrue);
  });
}
