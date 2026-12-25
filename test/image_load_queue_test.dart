import 'dart:async';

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

  test('a timed-out ticket releases its slot for the next image', () async {
    final queue = ImageLoadQueue(
      limit: 1,
      ticketTimeout: const Duration(milliseconds: 20),
    );
    final started = <int>[];
    queue.enqueue(() => started.add(1));
    final next = queue.enqueue(() => started.add(2));
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(started, [1, 2]);
    next.finish();
  });

  test('a throwing start callback releases its slot', () async {
    final queue = ImageLoadQueue(limit: 1);
    final started = <int>[];
    final errors = <Object>[];
    runZonedGuarded(() {
      queue.enqueue(() => throw StateError('start failed'));
      queue.enqueue(() => started.add(2));
    }, (error, _) => errors.add(error));

    await Future<void>.delayed(Duration.zero);
    expect(started, [2]);
    expect(errors, hasLength(1));
    expect(errors.single, isA<StateError>());
  });
}
