import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/utils/entity_ids.dart';

void main() {
  test(
      'official ID validator accepts the configured format and legacy IDs remain distinguishable',
      () {
    expect(EntityIdPrefixes.isNewFormat('ITM-A2600000001'), isTrue);
    expect(EntityIdPrefixes.isNewFormat('USR-00001'), isFalse);
    expect(EntityIdPrefixes.isNewFormat('PAY-A260000001', sequenceWidth: 7),
        isTrue);
    expect(EntityIdPrefixes.isNewFormat('PVO-A2600000001'), isTrue);
    expect(EntityIdPrefixes.isNewFormat('BAD-A2600000001'), isFalse);
    expect(EntityIdPrefixes.all, contains(EntityIdPrefixes.supportTickets));
  });

  test('client request IDs are UUID v4 values and unique per operation', () {
    final first = ClientRequestId.create();
    final second = ClientRequestId.create();
    final uuidV4 = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    );
    expect(uuidV4.hasMatch(first), isTrue);
    expect(uuidV4.hasMatch(second), isTrue);
    expect(second, isNot(first));
  });
}
