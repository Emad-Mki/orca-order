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
    extends State<SecurityNotificationsScreen> with WidgetsBindingObserver {
  List<Map<String, dynamic>> _events = const [];
  int _unreadCount = 0;
  bool _loading = true;
  bool _hasLoaded = false;
  bool _markingRead = false;
  String? _error;
  DateTime? _lastSuccessfulLoad;
  int _loadGeneration = 0;
  Timer? _refreshTimer;
  AppLifecycleState _lifecycleState = AppLifecycleState.resumed;

  final _searchController = TextEditingController();
  DateTimeRange? _dateFilter;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _startRefreshTimer();
  }

  void _startRefreshTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) {
        final route = ModalRoute.of(context);
        if (_lifecycleState == AppLifecycleState.resumed &&
            (route == null || route.isCurrent)) {
          _load();
        }
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleState = state;
    if (state == AppLifecycleState.resumed) {
      _startRefreshTimer();
    } else {
      _refreshTimer?.cancel();
      _refreshTimer = null;
    }
  }

  Future<void> _load() async {
    if (_markingRead) return;
    final generation = ++_loadGeneration;
    final requestToken = ApiService().token;
    final requestUser = ApiService().currentUser?['user_id'] ??
        ApiService().currentUser?['username'];
    if (!_hasLoaded) {
      setState(() {
        _loading = true;
      });
    }
    try {
      final response = await ApiService().admin.getSecurityEvents();
      final rows = response['events'];
      if (rows is! List) {
        throw StateError('استجابة التنبيهات الأمنية غير صالحة');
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
        _events = rows
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
        _unreadCount = (response['unread_count'] as num?)?.toInt() ?? 0;
        _loading = false;
        _hasLoaded = true;
        _error = null;
        _lastSuccessfulLoad = DateTime.now();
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
    }
  }

  Future<void> _markRead() async {
    if (_markingRead) return;
    final ids = _events
        .where((event) => event['is_read'] != true)
        .map((event) => event['event_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toList();
    if (ids.isEmpty) return;
    setState(() {
      _markingRead = true;
      ++_loadGeneration;
    });
    try {
      await ApiService().admin.markSecurityEventsRead(ids);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _markingRead = false;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _markingRead = false);
    await _load();
  }

  List<Map<String, dynamic>> get _filteredEvents {
    return _events.where((event) {
      final matchesQuery = _searchQuery.isEmpty ||
          (event['username']?.toString().toLowerCase() ?? '')
              .contains(_searchQuery.toLowerCase()) ||
          (event['event']?.toString().toLowerCase() ?? '')
              .contains(_searchQuery.toLowerCase()) ||
          (event['details']?.toString().toLowerCase() ?? '')
              .contains(_searchQuery.toLowerCase());

      final eventDate = DateTime.tryParse(event['time']?.toString() ?? '');
      final matchesDate = _dateFilter == null ||
          (eventDate != null &&
              eventDate.isAfter(_dateFilter!.start) &&
              eventDate
                  .isBefore(_dateFilter!.end.add(const Duration(days: 1))));

      return matchesQuery && matchesDate;
    }).toList();
  }

  Future<void> _selectDateRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2023),
      lastDate: DateTime.now(),
      initialDateRange: _dateFilter,
    );
    if (picked != null) {
      setState(() => _dateFilter = picked);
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
    _searchController.dispose();
    WidgetsBinding.instance.removeObserver(this);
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
            onPressed: _unreadCount == 0 || _markingRead ? null : _markRead,
            icon: _markingRead
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.done_all),
          ),
          IconButton(
            tooltip: 'تحديث',
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading && !_hasLoaded
          ? const Center(child: CircularProgressIndicator())
          : !_hasLoaded && _error != null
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
              : Column(
                  children: [
                    if (_error != null)
                      MaterialBanner(
                        content: Text(
                          'تعذر التحديث، المعروض حتى '
                          '${_lastSuccessfulLoad == null ? 'غير متوفر' : _date(_lastSuccessfulLoad!.toIso8601String())}. '
                          '$_error',
                        ),
                        leading: const Icon(Icons.warning_amber_rounded),
                        actions: [
                          TextButton(
                            onPressed: _load,
                            child: const Text('إعادة المحاولة'),
                          ),
                        ],
                      ),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        children: [
                          TextField(
                            controller: _searchController,
                            decoration: InputDecoration(
                              hintText: 'بحث في السجلات...',
                              prefixIcon: const Icon(Icons.search),
                              suffixIcon: _searchQuery.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.clear),
                                      onPressed: () {
                                        _searchController.clear();
                                        setState(() => _searchQuery = '');
                                      },
                                    )
                                  : null,
                              border: const OutlineInputBorder(),
                            ),
                            onChanged: (value) =>
                                setState(() => _searchQuery = value),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              InputChip(
                                avatar: const Icon(Icons.date_range, size: 16),
                                label: Text(_dateFilter == null
                                    ? 'تاريخ الحدث'
                                    : '${DateFormat('MM/dd').format(_dateFilter!.start)} - ${DateFormat('MM/dd').format(_dateFilter!.end)}'),
                                selected: _dateFilter != null,
                                onSelected: (_) => _selectDateRange(),
                                onDeleted: _dateFilter == null
                                    ? null
                                    : () => setState(() => _dateFilter = null),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: _load,
                        child: _filteredEvents.isEmpty
                            ? ListView(
                                children: [
                                  const SizedBox(height: 80),
                                  Center(
                                    child: Text(_events.isEmpty
                                        ? 'لا توجد تنبيهات أمنية'
                                        : 'لا توجد نتائج تطابق البحث'),
                                  ),
                                ],
                              )
                            : ListView.separated(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                                itemCount: _filteredEvents.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 6),
                                itemBuilder: (context, index) {
                                  final event = _filteredEvents[index];
                                  final unread = event['is_read'] != true;
                                  return Card(
                                    child: ListTile(
                                      leading: Icon(
                                        unread
                                            ? Icons.warning_amber_rounded
                                            : Icons.security,
                                        color: unread
                                            ? Theme.of(context)
                                                .colorScheme
                                                .error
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
                    ),
                  ],
                ),
    );
  }
}
