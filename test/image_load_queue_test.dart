import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/services/image_load_queue.dart';

void main() {
  test('limits concurrent loads and skips cancelled queued entries', () async {
    final queue = ImageLoadQueue(limit: 2);
    final started = <int>[];
    final first = queue.enqueue(() => started.add(1));
    final second = queue.enqueue(() => started.add(2));
    final cancelled = queue.enqueue(() => started.add(3));
    final fourth = queue.enqueue(() => started.add(4));
    await Future<void>.delayed(Duration.zero);
    expect(started, [1, 2]);
    cancelled.finish();
    first.finish();
    first.finish();
    await Future<void>.delayed(Duration.zero);
    expect(started, [1, 2, 4]);
    second.finish();
    fourth.finish();
  });

  test('cancelling before the start callback releases the slot', () async {
    final queue = ImageLoadQueue(limit: 1);
    final started = <int>[];
    final first = queue.enqueue(() => started.add(1));
    queue.enqueue(() => started.add(2));
    first.finish();
    await Future<void>.delayed(Duration.zero);
    expect(started, [2]);
  });
}
