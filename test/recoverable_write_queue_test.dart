import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/utils/recoverable_write_queue.dart';

void main() {
  test('a failed write does not prevent the next queued write', () async {
    final queue = RecoverableWriteQueue();
    var successfulWriteRan = false;

    final failedWrite = queue.enqueue(() async {
      throw StateError('temporary storage failure');
    });
    final nextWrite = queue.enqueue(() async {
      successfulWriteRan = true;
    });

    await expectLater(failedWrite, throwsA(isA<StateError>()));
    await nextWrite;

    expect(successfulWriteRan, isTrue);
  });
}
