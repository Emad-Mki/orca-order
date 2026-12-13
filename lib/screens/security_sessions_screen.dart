import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/api_service.dart';
import '../utils/app_toast.dart';

class SecuritySessionsScreen extends StatefulWidget {
  const SecuritySessionsScreen({super.key});

  @override
  State<SecuritySessionsScreen> createState() => _SecuritySessionsScreenState();
}

class _SecuritySessionsScreenState extends State<SecuritySessionsScreen> {
  List<Map<String, dynamic>> _users = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await ApiService().admin.getSecuritySessions();
      final rows = response['users'];
      if (rows is! List) throw StateError('استجابة الجلسات غير صالحة');
      if (!mounted) return;
      setState(() {
        _users = rows
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
        _loading = false;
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

  Future<void> _unlock(Map<String, dynamic> user) async {
    try {
      await ApiService().admin.unlockUser(user['user_id'].toString());
      await _load();
      if (mounted) AppToast.show(context, 'تم فك قفل الحساب');
    } catch (error) {
      if (mounted) AppToast.show(context, error.toString(), isError: true);
    }
  }

  Future<void> _revokeSession(
    Map<String, dynamic> user,
    Map<String, dynamic> session,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('إنهاء الجلسة'),
        content: Text(
          'سيتم تسجيل خروج ${user['full_name'] ?? user['username']} من هذا الجهاز.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('إنهاء'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ApiService().admin.revokeSession(session['session_id'].toString());
      await _load();
      if (mounted) AppToast.show(context, 'تم إنهاء الجلسة');
    } catch (error) {
      if (mounted) AppToast.show(context, error.toString(), isError: true);
    }
  }

  String _date(Object? value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    if (parsed == null) return 'غير متوفر';
    return DateFormat('yyyy/MM/dd HH:mm').format(parsed.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('الجلسات والأمان'),
        actions: [
          IconButton(
            onPressed: _load,
            tooltip: 'تحديث',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('تعذر تحميل بيانات الأمان: $_error'),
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
                  child: ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: _users.length,
                    itemBuilder: (context, index) {
                      final user = _users[index];
                      final sessions = (user['sessions'] is List
                              ? user['sessions'] as List
                              : const [])
                          .whereType<Map>()
                          .map((row) => Map<String, dynamic>.from(row))
                          .toList();
                      final remaining =
                          (user['locked_remaining_seconds'] as num?)?.toInt() ??
                              0;
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${user['full_name'] ?? ''} (${user['username'] ?? ''})',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                  ),
                                  if (remaining > 0)
                                    TextButton.icon(
                                      onPressed: () => _unlock(user),
                                      icon: const Icon(Icons.lock_open),
                                      label: const Text('فك القفل'),
                                    ),
                                ],
                              ),
                              Text('آخر دخول: ${_date(user['last_login'])}'),
                              if (remaining > 0)
                                Text(
                                  'مقفل لمدة متبقية: ${remaining ~/ 60}:${(remaining % 60).toString().padLeft(2, '0')}',
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                ),
                              if (sessions.isEmpty)
                                const ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: Icon(Icons.devices_other),
                                  title: Text('لا توجد جلسة نشطة'),
                                ),
                              for (final session in sessions)
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(Icons.phone_android),
                                  title: Text(
                                    (session['device_name']
                                                ?.toString()
                                                .isNotEmpty ??
                                            false)
                                        ? session['device_name'].toString()
                                        : 'جهاز غير معروف',
                                  ),
                                  subtitle: Text(
                                    'بدء الجلسة: ${_date(session['created_at'])}\n'
                                    'آخر نشاط: ${_date(session['last_seen'])}',
                                  ),
                                  isThreeLine: true,
                                  trailing: IconButton(
                                    tooltip: 'إنهاء الجلسة',
                                    onPressed: () =>
                                        _revokeSession(user, session),
                                    icon: const Icon(Icons.logout),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}
