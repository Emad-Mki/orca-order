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
  int _loadGeneration = 0;
  final Set<String> _busyUserIds = {};
  final Set<String> _busySessionIds = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (_loading && _loadGeneration > 0) return;
    final generation = ++_loadGeneration;
    final requestToken = ApiService().token;
    final requestUser = ApiService().currentUser?['user_id'] ??
        ApiService().currentUser?['username'];
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final response = await ApiService().admin.getSecuritySessions();
      final rows = response['users'];
      if (rows is! List ||
          rows.any((row) =>
              row is! Map ||
              row['user_id'] == null ||
              row['username'] is! String ||
              row['sessions'] is! List)) {
        throw StateError('استجابة قائمة المستخدمين أو الجلسات غير صالحة');
      }
      final users = <Map<String, dynamic>>[];
      for (final rawUser in rows) {
        final user = Map<String, dynamic>.from(rawUser as Map);
        final rawSessions = user['sessions'] as List;
        if (rawSessions.any(
            (session) => session is! Map || session['session_id'] is! String)) {
          throw StateError('استجابة جلسات أحد المستخدمين غير صالحة');
        }
        final remaining = user['locked_remaining_seconds'];
        final parsedRemaining = remaining == null
            ? null
            : remaining is num
                ? remaining.toDouble()
                : double.tryParse(remaining.toString());
        if (remaining != null &&
            (parsedRemaining == null || !parsedRemaining.isFinite)) {
          throw StateError('مدة قفل الحساب في الاستجابة غير صالحة');
        }
        user['sessions'] = rawSessions
            .map((session) => Map<String, dynamic>.from(session as Map))
            .toList(growable: false);
        if (remaining != null) {
          user['locked_remaining_seconds'] = parsedRemaining!.toInt();
        }
        users.add(user);
      }
      if (!mounted ||
          generation != _loadGeneration ||
          requestToken != ApiService().token ||
          requestUser !=
              (ApiService().currentUser?['user_id'] ??
                  ApiService().currentUser?['username'])) {
        return;
      }
      setState(() {
        _users = users;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (mounted &&
          generation == _loadGeneration &&
          requestToken == ApiService().token &&
          requestUser ==
              (ApiService().currentUser?['user_id'] ??
                  ApiService().currentUser?['username'])) {
        setState(() {
          _error = error.toString();
          _loading = false;
        });
      }
    } finally {
      if (mounted &&
          generation == _loadGeneration &&
          requestToken == ApiService().token &&
          requestUser ==
              (ApiService().currentUser?['user_id'] ??
                  ApiService().currentUser?['username']) &&
          _loading) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _unlock(Map<String, dynamic> user) async {
    final userId = user['user_id'].toString();
    if (_busyUserIds.contains(userId)) return;
    setState(() => _busyUserIds.add(userId));
    try {
      await ApiService().admin.unlockUser(userId);
      await _load(silent: true);
      if (mounted) AppToast.show(context, 'تم فك قفل الحساب');
    } catch (error) {
      if (mounted) AppToast.show(context, error.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _busyUserIds.remove(userId));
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
          'سيتم تسجيل خروج ${user['full_name'] ?? user['username']} من الجهاز: '
          '${session['device_name']?.toString().trim().isNotEmpty == true ? session['device_name'] : 'جهاز غير معروف'}.\n'
          'بدء الجلسة: ${_date(session['created_at'])}\n'
          'آخر نشاط: ${_date(session['last_seen'])}'
          '${session['is_current'] == true ? '\nهذه جلستك الحالية.' : ''}',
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
    final sessionId = session['session_id'].toString();
    if (_busySessionIds.contains(sessionId)) return;
    setState(() => _busySessionIds.add(sessionId));
    try {
      await ApiService().admin.revokeSession(sessionId);
      await _load(silent: true);
      if (mounted) AppToast.show(context, 'تم إنهاء الجلسة');
    } catch (error) {
      if (mounted) AppToast.show(context, error.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _busySessionIds.remove(sessionId));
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
            onPressed: _loading ? null : _load,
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
                    itemCount: _users.isEmpty ? 1 : _users.length,
                    itemBuilder: (context, index) {
                      if (_users.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: Text('لا توجد حسابات لعرضها')),
                        );
                      }
                      final user = _users[index];
                      final sessions =
                          user['sessions'] as List<Map<String, dynamic>>;
                      final remaining =
                          user['locked_remaining_seconds'] as int? ?? 0;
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
                                      onPressed: _busyUserIds.contains(
                                              user['user_id'].toString())
                                          ? null
                                          : () => _unlock(user),
                                      icon: _busyUserIds.contains(
                                              user['user_id'].toString())
                                          ? const SizedBox(
                                              width: 18,
                                              height: 18,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            )
                                          : const Icon(Icons.lock_open),
                                      label: Text(
                                        _busyUserIds.contains(
                                                user['user_id'].toString())
                                            ? 'جارٍ فك القفل'
                                            : 'فك القفل',
                                      ),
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
                                  title: Text('لا توجد جلسات نشطة'),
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
                                    '${session['is_current'] == true ? 'جلستك الحالية · ' : ''}'
                                    'بدء الجلسة: ${_date(session['created_at'])}\n'
                                    'آخر نشاط: ${_date(session['last_seen'])}',
                                  ),
                                  isThreeLine: true,
                                  trailing: IconButton(
                                    tooltip: 'إنهاء الجلسة',
                                    onPressed: _busySessionIds.contains(
                                            session['session_id'].toString())
                                        ? null
                                        : () => _revokeSession(user, session),
                                    icon: _busySessionIds.contains(
                                            session['session_id'].toString())
                                        ? const SizedBox(
                                            width: 20,
                                            height: 20,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(Icons.logout),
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
