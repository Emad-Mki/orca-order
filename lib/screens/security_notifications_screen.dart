import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/api_service.dart';

class SecurityNotificationsScreen extends StatefulWidget {
  const SecurityNotificationsScreen({super.key});

  @override
  State<SecurityNotificationsScreen> createState() =>
      _SecurityNotificationsScreenState();
}

class _SecurityNotificationsScreenState
    extends State<SecurityNotificationsScreen> {
  List<Map<String, dynamic>> _events = const [];
  int _unreadCount = 0;
  bool _loading = true;
  String? _error;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    _load();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _load(silent: true),
    );
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final response = await ApiService().admin.getSecurityEvents();
      final rows = response['events'];
      if (rows is! List) {
        throw StateError('استجابة التنبيهات الأمنية غير صالحة');
      }
      if (!mounted) return;
      setState(() {
        _events = rows
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
        _unreadCount = (response['unread_count'] as num?)?.toInt() ?? 0;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _markRead() async {
    final ids = _events
        .where((event) => event['is_read'] != true)
        .map((event) => event['event_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toList();
    if (ids.isEmpty) return;
    try {
      await ApiService().admin.markSecurityEventsRead(ids);
      await _load(silent: true);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  String _date(Object? value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    if (parsed == null) return 'غير متوفر';
    return DateFormat('yyyy/MM/dd HH:mm:ss').format(parsed.toLocal());
  }

  String _eventName(Object? value) {
    switch (value?.toString()) {
      case 'LOGIN_FAILED':
        return 'محاولة دخول فاشلة';
      case 'LOGIN_LOCKED':
        return 'قفل حساب بعد محاولات فاشلة';
      case 'LOGIN_SUCCESS':
        return 'دخول ناجح';
      case 'SESSION_REPLACED':
        return 'تم استبدال الجلسة بجهاز آخر';
      case 'SESSION_TERMINATED':
        return 'إنهاء جلسة من المدير';
      case 'LOGIN_UNLOCKED':
        return 'فك قفل حساب';
      case 'BIOMETRIC_ENABLED':
        return 'تفعيل الدخول بالبصمة';
      case 'BIOMETRIC_LOGIN':
        return 'دخول بالبصمة';
      case 'BIOMETRIC_FORGOT':
        return 'إلغاء بيانات بصمة';
      case 'LOGOUT':
        return 'تسجيل خروج';
      default:
        return value?.toString() ?? 'حدث أمني';
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('التنبيهات الأمنية'),
            const SizedBox(width: 8),
            Badge(
              isLabelVisible: _unreadCount > 0,
              label: Text('$_unreadCount'),
              child: const Icon(Icons.notifications_active_outlined),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'تمييز الكل كمقروء',
            onPressed: _unreadCount == 0 ? null : _markRead,
            icon: const Icon(Icons.done_all),
          ),
          IconButton(
            tooltip: 'تحديث',
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null && _events.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('تعذر تحميل سجل الأمان: $_error'),
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: _load,
                        child: const Text('إعادة المحاولة'),
                      ),
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: _events.isEmpty
                      ? ListView(
                          children: const [
                            SizedBox(height: 160),
                            Center(child: Text('لا توجد تنبيهات أمنية')),
                          ],
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _events.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 6),
                          itemBuilder: (context, index) {
                            final event = _events[index];
                            final unread = event['is_read'] != true;
                            return Card(
                              child: ListTile(
                                leading: Icon(
                                  unread
                                      ? Icons.warning_amber_rounded
                                      : Icons.security,
                                  color: unread
                                      ? Theme.of(context).colorScheme.error
                                      : Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                ),
                                title: Text(
                                  _eventName(event['event']),
                                  style: TextStyle(
                                    fontWeight: unread
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                  ),
                                ),
                                subtitle: Text(
                                  '${event['username'] ?? 'حساب غير معروف'}'
                                  '${(event['device_id']?.toString().isNotEmpty ?? false) ? ' · ${event['device_id']}' : ''}\n'
                                  '${_date(event['time'])}'
                                  '${(event['details']?.toString().isNotEmpty ?? false) ? '\n${event['details']}' : ''}',
                                ),
                                isThreeLine: true,
                              ),
                            );
                          },
                        ),
                ),
    );
  }
}
