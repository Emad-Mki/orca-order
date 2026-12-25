import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/order_status_mapper.dart';

void main() {
  test('shipping and delivery remain distinct from operational completion', () {
    expect(
      OrderStatusMapper.normalizeStatus('shipping'),
      OrderStatusMapper.shipping,
    );
    expect(
      OrderStatusMapper.normalizeStatus('shipped'),
      OrderStatusMapper.shipping,
    );
    expect(
      OrderStatusMapper.normalizeStatus('delivered'),
      OrderStatusMapper.delivered,
    );
    expect(
      OrderStatusMapper.normalizeStatus('finished'),
      OrderStatusMapper.completed,
    );
    expect(OrderStatusMapper.getArabicStatus('shipping'), 'قيد الشحن');
    expect(OrderStatusMapper.getArabicStatus('delivered'), 'تم التسليم');
    expect(OrderStatusMapper.isFinalStatus('shipping'), isFalse);
    expect(OrderStatusMapper.isFinalStatus('delivered'), isTrue);
    expect(OrderStatusMapper.isFinalStatus('completed'), isTrue);
    expect(OrderStatusMapper.isVisibleToWarehouse('shipping'), isTrue);
    expect(OrderStatusMapper.isVisibleToWarehouse('delivered'), isTrue);
  });
}
