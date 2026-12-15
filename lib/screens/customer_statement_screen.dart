import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../utils/number_utils.dart';
import '../utils/permissions.dart';
import 'customer_statement_pdf_screen.dart';
import '../widgets/sham_cash_entry.dart';

/// شاشة كشف حساب العميل
class CustomerStatementScreen extends StatefulWidget {
  final String? customerId;
  const CustomerStatementScreen({super.key, this.customerId});

  @override
  State<CustomerStatementScreen> createState() =>
      _CustomerStatementScreenState();
}

class _CustomerStatementScreenState extends State<CustomerStatementScreen> {
  Map<String, dynamic>? _data;
  List<Map<String, dynamic>> _customers = const [];
  String? _selectedCustomerId;
  bool _canSelectCustomer = false;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    final user = ApiService().currentUser ?? const <String, dynamic>{};
    final role = PermissionHelper.fromString(
      (user['role'] ?? '').toString(),
    );
    _canSelectCustomer = const {
      AppRole.admin,
      AppRole.manager,
      AppRole.accountant
    }.contains(role);
    _selectedCustomerId = widget.customerId ??
        (role == AppRole.customer ? user['customer_id']?.toString() : null);
    if (_canSelectCustomer) {
      _loadCustomers();
    } else {
      _fetchStatement();
    }
  }

  Future<void> _loadCustomers() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final customers = await ApiService().sales.getCustomers();
      if (!mounted) return;
      setState(() {
        _customers = customers;
        _isLoading = false;
      });
      if (_selectedCustomerId != null &&
          (widget.customerId != null ||
              customers.any((customer) =>
                  customer['customer_id']?.toString() ==
                  _selectedCustomerId))) {
        await _fetchStatement();
      } else if (_selectedCustomerId != null) {
        setState(() {
          _selectedCustomerId = null;
          _data = null;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _isLoading = false;
      });
    }
  }

  Future<void> _fetchStatement({String? customerId}) async {
    final selectedId = customerId ?? _selectedCustomerId;
    if (selectedId == null || selectedId.isEmpty) {
      setState(() {
        _data = null;
        _isLoading = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final response = await ApiService().post({
        'action': 'getCustomerStatement',
        'customer_id': selectedId,
      });
      if (mounted) {
        setState(() {
          _data = response;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _exportPdf() async {
    final data = _data;
    if (data == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CustomerStatementPdfScreen(
          data: Map<String, dynamic>.from(data),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('كشف الحساب')),
        floatingActionButton: const ShamCashEntry(floating: true),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('تعذر تحميل كشف الحساب: $_error'),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed:
                    _canSelectCustomer ? _loadCustomers : _fetchStatement,
                child: const Text('إعادة المحاولة'),
              ),
            ],
          ),
        ),
      );
    }

    if (_data == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('كشف حساب الزبائن')),
        floatingActionButton: const ShamCashEntry(floating: true),
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _customerSelector(),
          ],
        ),
      );
    }

    final statement = _data!['statement'] as List? ?? [];
    final balance = _data!['finalBalance'] ?? 0;
    final needsReview = _data!['needs_manual_review'] == true;
    final creditLimit = Map<String, dynamic>.from(
      _data!['credit_limit'] as Map? ?? const {},
    );
    final customer = Map<String, dynamic>.from(
      _data!['customer'] as Map? ?? const {},
    );
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _canSelectCustomer
              ? 'كشف: ${customer['full_name'] ?? ''}'
              : 'كشف حسابي',
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.picture_as_pdf),
            onPressed: _isLoading ? null : _exportPdf,
            tooltip: 'تصدير PDF',
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetchStatement,
          ),
        ],
      ),
      floatingActionButton: const ShamCashEntry(floating: true),
      body: Column(
        children: [
          if (_canSelectCustomer) _customerSelector(),
          Container(
            padding: const EdgeInsets.all(20),
            color: theme.colorScheme.primary,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        needsReview
                            ? 'الرصيد يحتاج إلى مراجعة'
                            : 'الرصيد الحالي',
                        style: TextStyle(
                          color: theme.colorScheme.onPrimary.withValues(
                            alpha: 0.8,
                          ),
                          fontSize: 14,
                        )),
                    if (!needsReview)
                      Text(
                          formatMoneyShort(
                            balance,
                            currency: _data?['currency']?.toString() ?? 'USD',
                          ),
                          style: TextStyle(
                              color: theme.colorScheme.onPrimary,
                              fontSize: 24,
                              fontWeight: FontWeight.bold)),
                  ],
                ),
                Icon(
                    needsReview
                        ? Icons.warning_amber
                        : balance > 0
                            ? Icons.trending_up
                            : Icons.trending_down,
                    color: needsReview
                        ? theme.colorScheme.onPrimary
                        : balance > 0
                            ? Colors.redAccent
                            : Colors.greenAccent,
                    size: 40),
              ],
            ),
          ),
          if (creditLimit['enabled'] == true)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.speed_outlined),
                          const SizedBox(width: 8),
                          const Expanded(
                              child: Text('حد السحب المعتمد',
                                  style:
                                      TextStyle(fontWeight: FontWeight.bold))),
                          Text(
                            creditLimit['needs_financial_review'] == true
                                ? 'يحتاج مراجعة'
                                : formatMoneyShort(
                                    creditLimit['limit'],
                                    currency: 'USD',
                                  ),
                          ),
                        ],
                      ),
                      if (creditLimit['needs_financial_review'] != true) ...[
                        const SizedBox(height: 8),
                        Text(
                          'المتبقي: ${formatMoneyShort(creditLimit['remaining'] ?? 0, currency: 'USD')}'
                          ' · عتبة المنع: ${formatMoneyShort(creditLimit['block_threshold'] ?? 0, currency: 'USD')}',
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _fetchStatement,
              child: ListView.separated(
                itemCount: statement.length,
                separatorBuilder: (context, index) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final s = statement[index];
                  final isDebit = (s['debit'] as num) > 0;
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor:
                          (isDebit ? theme.colorScheme.error : Colors.green)
                              .withValues(alpha: 0.12),
                      child: Icon(
                          isDebit ? Icons.arrow_upward : Icons.arrow_downward,
                          color:
                              isDebit ? theme.colorScheme.error : Colors.green,
                          size: 18),
                    ),
                    title: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(s['type'],
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                        Text(
                            formatMoneyShort(
                              isDebit ? s['debit'] : s['credit'],
                              currency: 'USD',
                            ),
                            style: TextStyle(
                                color: isDebit
                                    ? theme.colorScheme.error
                                    : Colors.green,
                                fontWeight: FontWeight.bold)),
                      ],
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            'التاريخ: ${s['date'].toString().split('T')[0]} | المرجع: ${s['ref']}'),
                        if (s['note']?.toString().isNotEmpty == true)
                          Text('ملاحظة: ${s['note']}',
                              style: const TextStyle(
                                  fontStyle: FontStyle.italic, fontSize: 12)),
                        Text(
                            '${needsReview ? 'رصيد جزئي' : 'الرصيد بعد الحركة'}: ${formatMoneyShort(s['balance'], currency: 'USD')}',
                            style: TextStyle(fontSize: 11, color: muted)),
                      ],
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

  Widget _customerSelector() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _selectedCustomerId,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'اختر اسم الزبون',
              prefixIcon: Icon(Icons.person_search),
              border: OutlineInputBorder(),
            ),
            items: [
              ..._customers,
              if (_data != null &&
                  !_customers.any((customer) =>
                      customer['customer_id']?.toString() ==
                      _selectedCustomerId))
                Map<String, dynamic>.from(
                  _data!['customer'] as Map? ?? const {},
                ),
            ].map((customer) {
              final id = customer['customer_id']?.toString() ?? '';
              final name = customer['full_name']?.toString().trim() ?? '';
              final company = customer['company_name']?.toString().trim() ?? '';
              return DropdownMenuItem<String>(
                value: id,
                child: Text(
                  company.isEmpty || company == name
                      ? name
                      : '$name · $company',
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }).toList(),
            onChanged: (customerId) {
              if (customerId == null) return;
              setState(() {
                _selectedCustomerId = customerId;
                _data = null;
              });
              _fetchStatement(customerId: customerId);
            },
          ),
          if (_selectedCustomerId == null)
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: Text(
                'اختر زبونًا لعرض كشف حسابه.',
                textAlign: TextAlign.center,
              ),
            ),
        ],
      ),
    );
  }
}
