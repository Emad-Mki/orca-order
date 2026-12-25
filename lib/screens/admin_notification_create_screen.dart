import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../utils/entity_ids.dart';
import '../utils/app_toast.dart';
import '../utils/permissions.dart';

class AdminNotificationCreateScreen extends StatefulWidget {
  const AdminNotificationCreateScreen({super.key});

  @override
  State<AdminNotificationCreateScreen> createState() =>
      _AdminNotificationCreateScreenState();
}

enum _RecipientMode { customer, all, customerType }

class _AdminNotificationCreateScreenState
    extends State<AdminNotificationCreateScreen> {
  final _titleController = TextEditingController();
  final _bodyController = TextEditingController();
  final _searchController = TextEditingController();
  _RecipientMode _mode = _RecipientMode.customer;
  List<Map<String, dynamic>> _customers = [];
  List<Map<String, dynamic>> _filteredCustomers = [];
  String? _customerId;
  String? _customerType;
  bool _loadingCustomers = true;
  bool _sending = false;
  bool _completed = false;
  bool _showingPendingExitNotice = false;
  String? _error;
  String? _clientRequestId;

  bool get _editingEnabled => !_sending && _clientRequestId == null;

  @override
  void initState() {
    super.initState();
    _requireManagerPermission();
  }

  void _requireManagerPermission() {
    final role = PermissionHelper.fromString(
      ApiService().currentUser?['role']?.toString() ?? '',
    );
    if (role != AppRole.admin && role != AppRole.manager) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context);
      });
      return;
    }
    _loadCustomers();
  }

  Future<void> _loadCustomers() async {
    try {
      final response =
          await ApiService().customers.getCustomers(status: 'active');
      final customers = (response['customers'] as List? ?? const <dynamic>[])
          .whereType<Map>()
          .map(
            (item) => Map<String, dynamic>.from(item),
          )
          .toList();
      if (!mounted) return;
      setState(() {
        _customers = customers.where((customer) {
          final status =
              customer['status']?.toString().toLowerCase() ?? 'active';
          final system = customer['is_system_record'] == true ||
              customer['is_system_record']?.toString() == '1';
          return status == 'active' &&
              !system &&
              customer['customer_id']?.toString().trim().isNotEmpty == true;
        }).toList();
        _filteredCustomers = List.of(_customers);
        _loadingCustomers = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loadingCustomers = false;
      });
    }
  }

  List<String> get _customerTypes {
    final values = <String>{};
    for (final customer in _customers) {
      final types = customer['login_customer_types'];
      if (types is List) {
        for (final type in types) {
          final value = type.toString().trim();
          if (value.isNotEmpty) values.add(value);
        }
      }
    }
    return values.toList()..sort();
  }

  void _filterCustomers(String query) {
    final normalized = query.trim().toLowerCase();
    setState(() {
      _filteredCustomers = normalized.isEmpty
          ? List.of(_customers)
          : _customers.where((customer) {
              return [
                customer['full_name'],
                customer['company_name'],
                customer['phone'],
                customer['customer_id'],
              ]
                  .whereType<Object>()
                  .join(' ')
                  .toLowerCase()
                  .contains(normalized);
            }).toList();
    });
  }

  Future<void> _send() async {
    final title = _titleController.text.trim();
    final body = _bodyController.text.trim();
    if (title.isEmpty || body.isEmpty) {
      setState(() => _error = 'العنوان ونص الرسالة مطلوبان');
      return;
    }
    if (_mode == _RecipientMode.customer && _customerId == null) {
      setState(() => _error = 'اختر الزبون المستلم');
      return;
    }
    if (_mode == _RecipientMode.customerType && _customerType == null) {
      setState(() => _error = 'اختر نوع الزبائن');
      return;
    }

    if (_clientRequestId != null) {
      setState(() {
        _sending = true;
        _error = null;
      });
      await _submitNotification();
      return;
    }

    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final response = await ApiService()
          .notifications
          .previewNotification(_notificationPayload());
      final count = _nonNegativeInt(response['recipient_count']);
      if (response['success'] != true ||
          response['recipient_type'] != _recipientType ||
          count == null) {
        throw const FormatException('استجابة معاينة مستلمي الإشعار غير صالحة');
      }
      if (!mounted) return;
      setState(() => _sending = false);
      if (count == 0) {
        setState(() => _error = 'لا يوجد مستلمون نشطون ضمن الجمهور المحدد');
        return;
      }
      if (!await _confirmPreview(count)) return;
      if (_mode == _RecipientMode.all &&
          !await _confirmPublicBroadcast(count)) {
        return;
      }
      if (!mounted) return;
      setState(() {
        _sending = true;
        _clientRequestId = ClientRequestId.create();
      });
      await _submitNotification();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _sending = false;
      });
    }
  }

  Future<void> _submitNotification() async {
    try {
      final response = await ApiService().notifications.sendNotification({
        ..._notificationPayload(),
        'client_request_id': _clientRequestId!,
      });
      final count =
          _nonNegativeInt(response['recipient_count'] ?? response['queued']);
      final createdCount = _nonNegativeInt(response['created_count']);
      final rawIds = response['notification_ids'];
      if (response['success'] != true ||
          response['client_request_id'] != _clientRequestId ||
          count == null ||
          createdCount == null ||
          rawIds is! List) {
        throw const FormatException('استجابة إرسال الإشعار غير صالحة');
      }
      final ids = rawIds
          .map((value) => value?.toString().trim() ?? '')
          .where((value) => value.isNotEmpty)
          .toList(growable: false);
      if (createdCount != ids.length || createdCount > count) {
        throw const FormatException('معرّفات إشعارات الطابور غير مكتملة');
      }
      if (!mounted) return;
      if (count == 0) {
        AppToast.info('لم يُدرج أي إشعار في الطابور', 'لا يوجد مستلمون نشطون.');
      } else {
        final sent = _requiredCount(response, 'sent_count');
        final pending = _requiredCount(response, 'pending_count');
        final failed = _requiredCount(response, 'failed_count');
        final suppressed = _requiredCount(response, 'suppressed_count');
        final expired = _requiredCount(response, 'expired_count');
        final unknown = _requiredCount(response, 'unknown_status_count');
        final details = [
          'المستلمون: $count',
          'أُدرج في الطابور: $createdCount',
          'قبلت خدمة الدفع: $sent',
          'بانتظار إعادة المحاولة: $pending',
          'فشل: $failed',
          'مُعطّل حسب التفضيلات: $suppressed',
          if (expired > 0) 'منتهي: $expired',
          if (unknown > 0) 'حالة غير معروفة: $unknown',
          'معرّف العملية: $_clientRequestId',
          'معرّف إشعار: ${ids.isEmpty ? '-' : ids.first}'
              '${ids.length > 1 ? ' (+${ids.length - 1})' : ''}',
        ].join(' • ');
        final hasPendingOrFailed =
            pending > 0 || failed > 0 || unknown > 0 || createdCount < count;
        if (hasPendingOrFailed) {
          AppToast.warning('أُنشئ الإعلان', details);
        } else {
          AppToast.success('أُنشئ الإعلان وأُدرج في الطابور', details);
        }
      }
      _completed = true;
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _sending = false;
      });
    }
  }

  Map<String, dynamic> _notificationPayload() => {
        'title': _titleController.text.trim(),
        'body': _bodyController.text.trim(),
        'recipient_type': _recipientType,
        if (_mode == _RecipientMode.customer) 'customer_id': _customerId,
        if (_mode == _RecipientMode.customerType)
          'customer_types': [_customerType],
      };

  String get _recipientType => switch (_mode) {
        _RecipientMode.customer => 'customer',
        _RecipientMode.all => 'all',
        _RecipientMode.customerType => 'customer_type',
      };

  String get _audienceDescription => switch (_mode) {
        _RecipientMode.customer => _selectedCustomerDescription,
        _RecipientMode.all => 'جميع الزبائن النشطين',
        _RecipientMode.customerType => 'نوع الزبون: ${_customerType ?? '-'}',
      };

  String get _selectedCustomerDescription {
    final customer = _customers.cast<Map<String, dynamic>?>().firstWhere(
          (item) => item?['customer_id']?.toString() == _customerId,
          orElse: () => null,
        );
    final name = customer?['full_name'] ?? customer?['company_name'] ?? 'زبون';
    return '$name (${_customerId ?? '-'})';
  }

  Future<bool> _confirmPreview(int recipientCount) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('مراجعة الإشعار قبل الإرسال'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('الجمهور: $_audienceDescription'),
              const SizedBox(height: 8),
              Text('عدد المستلمين المتوقع من الخادم: $recipientCount'),
              const Divider(height: 24),
              Text(
                _titleController.text.trim(),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(_bodyController.text.trim()),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('تأكيد الإرسال'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<bool> _confirmPublicBroadcast(int recipientCount) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.campaign_outlined),
        title: const Text('تأكيد البث العام'),
        content: Text(
          'سيصل هذا الإشعار إلى جميع الزبائن النشطين '
          '($recipientCount مستلم). لا يمكن التراجع عن الإرسال.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('رجوع'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('إرسال للجميع'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  static int? _nonNegativeInt(dynamic value) {
    if (value is int) return value >= 0 ? value : null;
    if (value is num && value.isFinite && value == value.roundToDouble()) {
      final result = value.toInt();
      return result >= 0 ? result : null;
    }
    final result = int.tryParse(value?.toString() ?? '');
    return result != null && result >= 0 ? result : null;
  }

  static int _requiredCount(Map<String, dynamic> response, String key) {
    final value = _nonNegativeInt(response[key]);
    if (value == null) {
      throw const FormatException('حالات إشعارات الطابور غير مكتملة');
    }
    return value;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final types = _customerTypes;
    return PopScope(
      canPop: _completed || _clientRequestId == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop ||
            _completed ||
            _clientRequestId == null ||
            _showingPendingExitNotice) {
          return;
        }
        _showingPendingExitNotice = true;
        showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('نتيجة الإرسال غير مؤكدة'),
            content: const Text(
              'ابقَ في هذه الشاشة وأعد المحاولة بالمعرّف نفسه. '
              'الخروج ثم إنشاء إعلان جديد قد يكرر الإرسال.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('حسنًا'),
              ),
            ],
          ),
        ).whenComplete(() => _showingPendingExitNotice = false);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('إرسال إشعار عبر التطبيق')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _titleController,
              enabled: _editingEnabled,
              maxLength: 100,
              decoration: const InputDecoration(
                labelText: 'عنوان الإشعار',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _bodyController,
              enabled: _editingEnabled,
              maxLength: 240,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'نص الرسالة',
                alignLabelWithHint: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('المستلمون',
                        style: Theme.of(context).textTheme.titleMedium),
                    DropdownButtonFormField<_RecipientMode>(
                      initialValue: _mode,
                      decoration:
                          const InputDecoration(labelText: 'نوع المستلمين'),
                      items: [
                        const DropdownMenuItem(
                          value: _RecipientMode.customer,
                          child: Text('زبون محدد'),
                        ),
                        const DropdownMenuItem(
                          value: _RecipientMode.all,
                          child: Text('جميع الزبائن النشطين'),
                        ),
                        if (types.isNotEmpty)
                          const DropdownMenuItem(
                            value: _RecipientMode.customerType,
                            child: Text('حسب نوع الزبون'),
                          ),
                      ],
                      onChanged: !_editingEnabled
                          ? null
                          : (value) {
                              if (value != null) setState(() => _mode = value);
                            },
                    ),
                    if (_mode == _RecipientMode.customerType)
                      DropdownButtonFormField<String>(
                        initialValue: _customerType,
                        decoration:
                            const InputDecoration(labelText: 'نوع الزبون'),
                        items: types
                            .map((type) => DropdownMenuItem(
                                  value: type,
                                  child: Text(type),
                                ))
                            .toList(),
                        onChanged: !_editingEnabled
                            ? null
                            : (value) => setState(() => _customerType = value),
                      ),
                  ],
                ),
              ),
            ),
            if (_mode == _RecipientMode.customer) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _searchController,
                enabled: _editingEnabled,
                decoration: const InputDecoration(
                  labelText: 'بحث عن الزبون',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
                onChanged: _filterCustomers,
              ),
              const SizedBox(height: 8),
              if (_loadingCustomers)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else
                Card(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 280),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _filteredCustomers.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final customer = _filteredCustomers[index];
                        final id = customer['customer_id'].toString();
                        final name = (customer['full_name'] ??
                                customer['company_name'] ??
                                'زبون')
                            .toString();
                        final phone =
                            customer['phone']?.toString().trim() ?? '';
                        final selected = _customerId == id;
                        return ListTile(
                          selected: selected,
                          leading: Icon(
                            selected
                                ? Icons.radio_button_checked
                                : Icons.radio_button_unchecked,
                            color: selected
                                ? Theme.of(context).colorScheme.primary
                                : null,
                          ),
                          title: Text(name),
                          subtitle: phone.isEmpty ? null : Text(phone),
                          onTap: !_editingEnabled
                              ? null
                              : () => setState(() => _customerId = id),
                        );
                      },
                    ),
                  ),
                ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _sending ? null : _send,
              icon: _sending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send),
              label: Text(
                _sending
                    ? 'جارٍ الإرسال...'
                    : _clientRequestId != null
                        ? 'إعادة المحاولة بنفس المعرف'
                        : 'إرسال',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
