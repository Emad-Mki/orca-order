import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:toastification/toastification.dart';

import '../services/api_service.dart';
import 'app_messages.dart';

class AppToast {
  AppToast._();

  static const duration = Duration(seconds: 5);
  static const animationDuration = Duration(milliseconds: 220);
  static const duplicateInterval = Duration(seconds: 2);
  static const maxWidth = 400.0;
  static const margin = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
  static const borderRadius = BorderRadius.all(Radius.circular(12));
  static const config = ToastificationConfig(
    alignment: Alignment.topCenter,
    itemWidth: maxWidth,
    animationDuration: animationDuration,
    marginBuilder: _overlayMargin,
    maxToastLimit: 3,
    maxDescriptionLines: 3,
  );

  static final overlayKey = GlobalKey<OverlayState>();
  static final Map<(ToastificationType, String, String?), DateTime> _recent =
      {};
  static ToastificationItem? _last;

  static EdgeInsetsGeometry _overlayMargin(
    BuildContext context,
    AlignmentGeometry alignment,
  ) =>
      margin;

  static void success(String title, [String? description]) =>
      _show(ToastificationType.success, title, description);

  static void error(String title, [String? description]) =>
      _show(ToastificationType.error, title, description);

  static void warning(String title, [String? description]) =>
      _show(ToastificationType.warning, title, description);

  static void info(String title, [String? description]) =>
      _show(ToastificationType.info, title, description);

  static String messageForError(Object error) {
    if (error is TimeoutException) return AppMessages.timeout;
    if (error is SocketException) return AppMessages.networkError;
    if (error is ApiException) {
      final code = error.code.toUpperCase();
      if (code == 'CREDIT_LIMIT_EXCEEDED') return error.message;
      if (code == 'CREDIT_REVIEW_REQUIRED') {
        return 'تعذر التحقق من رصيد الحساب؛ تواصل مع المحاسب لمراجعته قبل إرسال الطلب.';
      }
      if (code == 'TIMEOUT') return AppMessages.timeout;
      if (code == 'BAD_CREDENTIALS' || code == 'INVALID_CREDENTIALS') {
        return 'اسم المستخدم أو كلمة المرور غير صحيح.';
      }
      if (code == 'PRODUCT_NAME_DUPLICATE') return 'اسم المادة موجود مسبقًا.';
      if (code == 'NETWORK_ERROR' || error.transportFailure) {
        return AppMessages.networkError;
      }
      if (code == 'FORBIDDEN' ||
          code == 'PERMISSION_DENIED' ||
          code == 'HTTP_403') {
        return AppMessages.permissionDenied;
      }
      if (code == 'AUTH_REQUIRED' ||
          code == 'SESSION_REVOKED' ||
          code == 'HTTP_401') {
        return AppMessages.sessionExpired;
      }
      if (code.startsWith('HTTP_5')) return AppMessages.serverError;
    }
    return AppMessages.unexpectedError;
  }

  static void showError(Object exception) =>
      error(AppMessages.error, messageForError(exception));

  // Compatibility for existing callers, including actionable notifications.
  static void show(
    BuildContext context,
    String message, {
    bool isError = false,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    if (!context.mounted) return;
    _show(
      isError ? ToastificationType.error : ToastificationType.success,
      message,
      null,
      context: context,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  static void hide() {
    final item = _last;
    if (item != null) {
      toastification.dismiss(item);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        toastification.dismiss(item);
      });
    }
    _last = null;
  }

  static void _show(
    ToastificationType type,
    String title,
    String? description, {
    BuildContext? context,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    if (context != null && !context.mounted) return;
    final key = (type, title, description);
    final now = DateTime.now();
    _recent.removeWhere((_, time) => now.difference(time) >= duplicateInterval);
    if (_recent.containsKey(key)) return;
    _recent[key] = now;
    final overlay = overlayKey.currentState ??
        (context == null ? null : Overlay.maybeOf(context, rootOverlay: true));
    late final ToastificationItem item;
    item = toastification.show(
      overlayState: overlay,
      type: type,
      style: ToastificationStyle.flatColored,
      title: Text(title),
      description: actionLabel != null && onAction != null
          ? TextButton(
              onPressed: () {
                toastification.dismiss(item);
                if (_last == item) _last = null;
                if (context == null || context.mounted) onAction();
              },
              child: Text(actionLabel),
            )
          : description == null
              ? null
              : Text(description),
      autoCloseDuration: duration,
      animationDuration: animationDuration,
      alignment: Alignment.topCenter,
      borderRadius: borderRadius,
      direction: TextDirection.rtl,
      showProgressBar: true,
      closeOnClick: true,
      dragToClose: true,
      pauseOnHover: true,
      sizeConstraints: const BoxConstraints(maxWidth: maxWidth),
    );
    _last = item;
  }
}
