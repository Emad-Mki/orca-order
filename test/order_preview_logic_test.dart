import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/order_item.dart';
import 'package:orca_order/models/product.dart';
import 'package:orca_order/utils/order_preview_policy.dart';
import 'package:orca_order/utils/permissions.dart';
import 'package:orca_order/utils/product_sorting.dart';

Product _product(String name, double price, {DateTime? createdAt}) {
  return Product(
    code: name.toLowerCase(),
    name: name,
    category: 'c',
    origin: 'o',
    unit: 'pcs',
    price: price,
    createdAt: createdAt,
  );
}

OrderItem _item({
  String name = 'Item',
  double? quantity = 2,
  double? priceOffer = 10,
  double? unitFactor = 1,
}) {
  return OrderItem(
    itemId: name,
    code: name,
    name: name,
    unit: 'pcs',
    quantityRequested: quantity,
    quantityApproved: quantity,
    quantityPrepared: quantity,
    priceOffer: priceOffer,
    defaultPrice: null,
    finalPrice: null,
    currency: 'USD',
    status: 'draft',
    stockAvailable: 0,
    quantity: quantity,
    unitFactor: unitFactor,
  );
}

void main() {
  group('OrderPreviewAccess.forRole', () {
    test('customer sees invoice, shipping and phone', () {
      final access = OrderPreviewAccess.forRole(AppRole.customer);
      expect(access.showInvoiceCard, isTrue);
      expect(access.showShippingCard, isTrue);
      expect(access.showCustomerPhone, isTrue);
    });

    test('accountant sees invoice but not shipping or phone', () {
      final access = OrderPreviewAccess.forRole(AppRole.accountant);
      expect(access.showInvoiceCard, isTrue);
      expect(access.showShippingCard, isFalse);
      expect(access.showCustomerPhone, isFalse);
    });

    test('salesperson sees shipping but not invoice', () {
      final access = OrderPreviewAccess.forRole(AppRole.salesperson);
      expect(access.showShippingCard, isTrue);
      expect(access.showInvoiceCard, isFalse);
    });

    test('admin sees the full summary', () {
      final access = OrderPreviewAccess.forRole(AppRole.admin);
      expect(access.showInvoiceCard, isTrue);
      expect(access.showShippingCard, isTrue);
      expect(access.showCustomerName, isTrue);
      expect(access.showCustomerPhone, isTrue);
      expect(access.showAddress, isTrue);
      expect(access.showOrderNotes, isTrue);
    });

    test('plain user sees no financial or personal fields', () {
      final access = OrderPreviewAccess.forRole(AppRole.user);
      expect(access.showInvoiceCard, isFalse);
      expect(access.showShippingCard, isFalse);
      expect(access.showLinePrices, isFalse);
      expect(access.showCustomerName, isFalse);
      expect(access.showCustomerPhone, isFalse);
      expect(access.showAddress, isFalse);
      expect(access.showOrderNotes, isFalse);
    });

    test('line prices never appear without a price permission', () {
      for (final role in AppRole.values) {
        final canViewPrices = PermissionHelper.hasAnyPermission(role, const {
          AppPermission.viewProductPrices,
          AppPermission.viewSellingPriceOnly,
        });
        final access = OrderPreviewAccess.forRole(role);
        if (!canViewPrices) {
          expect(access.showLinePrices, isFalse, reason: role.name);
        }
      }
    });
  });

  group('validateOrderForSubmission', () {
    test('valid staff order has no errors', () {
      final errors = validateOrderForSubmission(
        customerId: 'c1',
        isStaffOrder: true,
        items: [_item()],
      );
      expect(errors, isEmpty);
    });

    test('missing customer reports a customer error', () {
      final errors = validateOrderForSubmission(
        customerId: '',
        isStaffOrder: true,
        items: [_item()],
      );
      expect(errors.containsKey('customer'), isTrue);
    });

    test('empty cart reports an items error', () {
      final errors = validateOrderForSubmission(
        customerId: 'c1',
        isStaffOrder: false,
        items: const [],
      );
      expect(errors.containsKey('items'), isTrue);
    });

    test('zero quantity reports a field error on that item', () {
      final errors = validateOrderForSubmission(
        customerId: 'c1',
        isStaffOrder: false,
        items: [_item(quantity: 0)],
      );
      expect(errors.containsKey('item:0:quantity'), isTrue);
    });

    test('missing unit conversion reports a unit error', () {
      final errors = validateOrderForSubmission(
        customerId: 'c1',
        isStaffOrder: false,
        items: [_item(unitFactor: null)],
      );
      expect(errors.containsKey('item:0:unit'), isTrue);
    });

    test('missing price reports a price error', () {
      final errors = validateOrderForSubmission(
        customerId: 'c1',
        isStaffOrder: false,
        items: [_item(priceOffer: null)],
      );
      expect(errors.containsKey('item:0:price'), isTrue);
    });

    test('invalid discount and negative fees reject an invalid net', () {
      final excessiveDiscount = validateOrderForSubmission(
        customerId: 'c1',
        isStaffOrder: false,
        items: [_item()],
        discount: 21,
      );
      final negativeFees = validateOrderForSubmission(
        customerId: 'c1',
        isStaffOrder: false,
        items: [_item()],
        fees: -1,
      );
      expect(excessiveDiscount.containsKey('amounts'), isTrue);
      expect(negativeFees.containsKey('amounts'), isTrue);
    });

    test('unsupported or mismatched document currency is rejected', () {
      final unsupported = validateOrderForSubmission(
        customerId: 'c1',
        isStaffOrder: false,
        items: [_item()],
        currency: 'EUR',
      );
      final mismatched = validateOrderForSubmission(
        customerId: 'c1',
        isStaffOrder: false,
        items: [_item()],
        currency: 'SYP',
      );
      expect(unsupported.containsKey('amounts'), isTrue);
      expect(mismatched.containsKey('amounts'), isTrue);
    });
  });

  group('sortOrderProducts', () {
    final products = [
      _product('Bravo', 20, createdAt: DateTime(2024, 2)),
      _product('alpha', 5, createdAt: DateTime(2024, 3)),
      _product('Charlie', 20, createdAt: DateTime(2024, 1)),
    ];

    List<String> names(List<Product> list) => list.map((p) => p.name).toList();

    test('default order keeps the original sequence', () {
      final sorted = sortOrderProducts(
        products,
        OrderProductSort.defaultOrder,
        SortDirection.ascending,
      );
      expect(names(sorted), ['Bravo', 'alpha', 'Charlie']);
    });

    test('name sort is case-insensitive in both directions', () {
      expect(
        names(sortOrderProducts(
          products,
          OrderProductSort.name,
          SortDirection.ascending,
        )),
        ['alpha', 'Bravo', 'Charlie'],
      );
      expect(
        names(sortOrderProducts(
          products,
          OrderProductSort.name,
          SortDirection.descending,
        )),
        ['Charlie', 'Bravo', 'alpha'],
      );
    });

    test('price sort ascending and descending', () {
      expect(
        names(sortOrderProducts(
          products,
          OrderProductSort.price,
          SortDirection.ascending,
        )).first,
        'alpha',
      );
      expect(
        names(sortOrderProducts(
          products,
          OrderProductSort.price,
          SortDirection.descending,
        )).last,
        'alpha',
      );
    });

    test('ties keep original relative order (stable)', () {
      final sorted = sortOrderProducts(
        products,
        OrderProductSort.price,
        SortDirection.descending,
      );
      // Bravo and Charlie both cost 20 and appear in original order.
      expect(names(sorted), ['Bravo', 'Charlie', 'alpha']);
    });

    test('newest sort uses createdAt and treats null as oldest', () {
      final withNull = [
        _product('NoDate', 1),
        _product('Old', 1, createdAt: DateTime(2020)),
      ];
      final sorted = sortOrderProducts(
        withNull,
        OrderProductSort.newest,
        SortDirection.descending,
      );
      expect(names(sorted), ['Old', 'NoDate']);
    });

    test('does not mutate the input list', () {
      final original = List<Product>.of(products);
      sortOrderProducts(
        products,
        OrderProductSort.name,
        SortDirection.ascending,
      );
      expect(names(products), names(original));
    });
  });
}
