import 'dart:async';

class NotificationReadEvent {
  const NotificationReadEvent({
    required this.notificationId,
    required this.userId,
  });

  final String notificationId;
  final String userId;
}

class NotificationReadEvents {
  NotificationReadEvents._();

  static final StreamController<NotificationReadEvent> _controller =
      StreamController<NotificationReadEvent>.broadcast(sync: true);

  static Stream<NotificationReadEvent> get stream => _controller.stream;

  static void publish({
    required String notificationId,
    required String userId,
  }) {
    if (notificationId.isEmpty) return;
    _controller.add(
      NotificationReadEvent(
        notificationId: notificationId,
        userId: userId,
      ),
    );
  }
}
