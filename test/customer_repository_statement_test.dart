import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/repositories/customer_repository.dart';

void main() {
  test('parses statement movements as maps rather than a balance summary', () {
    final movements = CustomerRepository.parseCustomerStatement({
      'statement': [
        {'debit': 20, 'credit': 0, 'balance': 20},
        {'debit': 0, 'credit': 5, 'balance': 15},
      ],
    });

    expect(movements, hasLength(2));
    expect(movements.first['debit'], 20);
    expect(movements.last['balance'], 15);
  });

  test('rejects non-list statement payloads and malformed movement rows', () {
    expect(
      () => CustomerRepository.parseCustomerStatement({
        'statement': {'new_balance': 50},
      }),
      throwsFormatException,
    );
    expect(
      () => CustomerRepository.parseCustomerStatement({
        'statement': ['invalid'],
      }),
      throwsFormatException,
    );
  });
}
