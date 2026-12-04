import 'package:flutter/material.dart';

import '../services/api_service.dart';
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
  String? _error;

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

    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final response = await ApiService().notifications.sendNotification({
        'title': title,
        'body': body,
        'recipient_type': switch (_mode) {
          _RecipientMode.customer => 'customer',
          _RecipientMode.all => 'all',
          _RecipientMode.customerType => 'customer_type',
        },
        if (_mode == _RecipientMode.customer) 'customer_id': _customerId,
        if (_mode == _RecipientMode.customerType)
          'customer_types': [_customerType],
      });
      if (!mounted) return;
      final count = response['recipient_count'] ?? response['queued'] ?? 0;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تم إرسال الإشعار إلى $count مستلم')),
      );
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _sending = false;
      });
    }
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
    return Scaffold(
      appBar: AppBar(title: const Text('إرسال إشعار عبر التطبيق')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _titleController,
            enabled: !_sending,
            maxLength: 100,
            decoration: const InputDecoration(
              labelText: 'عنوان الإشعار',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _bodyController,
            enabled: !_sending,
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
                    onChanged: _sending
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
                      onChanged: _sending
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
                      final phone = customer['phone']?.toString().trim() ?? '';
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
                        onTap: _sending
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
            label: Text(_sending ? 'جارٍ الإرسال...' : 'إرسال'),
          ),
        ],
      ),
    );
  }
}
