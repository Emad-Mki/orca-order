import 'dart:async';
import 'dart:collection';

class ImageLoadQueue {
  ImageLoadQueue({
    this.limit = 4,
    this.ticketTimeout = const Duration(seconds: 30),
  })  : assert(limit > 0),
        assert(ticketTimeout > Duration.zero);

  final int limit;
  final Duration ticketTimeout;
  final Queue<ImageLoadTicket> _waiting = Queue();
  int _active = 0;

  ImageLoadTicket enqueue(void Function() start) {
    final ticket = ImageLoadTicket._(this, start);
    _waiting.add(ticket);
    _drain();
    return ticket;
  }

  void _drain() {
    while (_active < limit && _waiting.isNotEmpty) {
      final ticket = _waiting.removeFirst();
      if (ticket._finished) continue;
      _active++;
      ticket._started = true;
      ticket._timeout = Timer(ticketTimeout, ticket.finish);
      scheduleMicrotask(() {
        if (ticket._finished) return;
        try {
          ticket._start();
        } catch (error, stackTrace) {
          ticket.finish();
          Error.throwWithStackTrace(error, stackTrace);
        }
      });
    }
  }

  void _finish(ImageLoadTicket ticket) {
    if (ticket._finished) return;
    ticket._finished = true;
    ticket._timeout?.cancel();
    ticket._timeout = null;
    if (ticket._started) {
      _active--;
    } else {
      _waiting.remove(ticket);
    }
    _drain();
  }
}

class ImageLoadTicket {
  ImageLoadTicket._(this._queue, this._start);

  final ImageLoadQueue _queue;
  final void Function() _start;
  bool _started = false;
  bool _finished = false;
  Timer? _timeout;

  void finish() => _queue._finish(this);
}
