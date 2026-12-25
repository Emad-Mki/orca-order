import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/order.dart';
import 'package:orca_order/models/product.dart';
import 'package:orca_order/services/currency_service.dart';

void main() {
  group('CurrencyService', () {
    test('legacy products default to USD and retain explicit price currency',
        () {
      final oldProduct = Product.fromJson({
        'code': 'P1',
        'name': 'Product',
        'category': '',
        'origin': '',
        'unit': 'piece',
        'price': 5,
      });
      final sypProduct = Product.fromJson({
        'code': 'P2',
        'name': 'Product',
        'category': '',
        'origin': '',
        'unit': 'piece',
        'price': 75000,
        'currency': 'SYP',
      });

      expect(oldProduct.priceCurrency, 'USD');
      expect(sypProduct.priceCurrency, 'SYP');
      expect(Product.fromJson(sypProduct.toJson()).priceCurrency, 'SYP');
    });

    test('converts between USD and SYP without changing same-currency values',
        () {
      expect(
        CurrencyService.convert(5, Currency.usd, Currency.syp, 15000),
        75000,
      );
      expect(
        CurrencyService.convert(75000, Currency.syp, Currency.usd, 15000),
        5,
      );
      expect(
        CurrencyService.convert(5, Currency.usd, Currency.usd, 15000),
        5,
      );
    });

    test('rejects invalid exchange rates', () {
      expect(
        () => CurrencyService.convert(1, Currency.usd, Currency.syp, 0),
        throwsArgumentError,
      );
    });

    test('formats prices with currency-specific precision and symbols', () {
      expect(
        CurrencyService.formatPrice(75000, Currency.syp),
        '75,000 ل.س',
      );
      expect(
        CurrencyService.formatPrice(5, Currency.usd),
        '5.00 \$',
      );
    });

    test('finds the latest rate effective at a date', () {
      final rates = [
        ExchangeRate(
          id: 'later',
          rate: 17000,
          effectiveFrom: DateTime(2026, 3, 1),
        ),
        ExchangeRate(
          id: 'earlier',
          rate: 15000,
          effectiveFrom: DateTime(2026, 1, 1),
        ),
      ];

      expect(
        CurrencyService.getRateAt(rates, DateTime(2026, 2, 1))?.rate,
        15000,
      );
      expect(
        CurrencyService.getRateAt(rates, DateTime(2025, 12, 31)),
        isNull,
      );
      expect(
        CurrencyService.getRateAt(rates, DateTime(2026, 4, 1))?.rate,
        17000,
      );
    });

    test('document line prices remain the saved snapshot after rate changes',
        () {
      final document = Order.fromJson({
        'order_id': 'order-1',
        'order_number': '1',
        'customer_id': 'customer-1',
        'customer_name': 'Customer',
        'status': 'pending',
        'currency': 'SYP',
        'exchange_rate_used': 15000,
        'rate_id': 'rate-1',
        'items': [
          {
            'item_id': 'line-1',
            'code': 'P1',
            'name': 'Product',
            'unit': 'piece',
            'quantity_requested': 2,
            'unit_price_snapshot': 75000,
            'display_price_snapshot': 75000,
            'currency': 'SYP',
            'price_currency': 'USD',
            'status': 'pending',
          },
        ],
      });

      expect(document.exchangeRateUsed, 15000);
      expect(document.rateId, 'rate-1');
      expect(document.items!.single.displayPrice, 75000);
      expect(document.items!.single.pricedLineTotal, 150000);
      expect(
          CurrencyService.convert(
            document.items!.single.displayPrice,
            Currency.syp,
            Currency.usd,
            20000,
          ),
          3.75);
      expect(document.items!.single.displayPrice, 75000);
    });
  });
}
