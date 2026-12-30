import 'dart:async';

import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../utils/permissions.dart';
import '../utils/app_toast.dart';
import '../utils/number_utils.dart';
import '../widgets/order_skeleton.dart';
import '../widgets/sales_customer_form.dart';
import 'customer_statement_screen.dart';
import 'new_order_screen.dart';
import 'orders_screen.dart';
import 'sales_invoices_screen.dart';

typedef CustomerPageLoader = Future<Map<String, dynamic>> Function({
  required int limit,
  required int offset,
  required String query,
  required String status,
});

class CustomersScreen extends StatefulWidget {
  final Map<String, dynamic> session;
  final CustomerPageLoader? pageLoader;
  const CustomersScreen({super.key, required this.session, this.pageLoader});

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  List<Map<String, dynamic>> _customers = [];
  bool _isLoading = true;
  String? _error;
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _searchDebounce;
  String _statusFilter = 'all';
  Future<void>? _fetchRequest;
  int _revision = 0;
  int? _nextOffset;
  SalesCustomerRequest? _pendingCustomer;
  bool _creatingCustomer = false;

  Future<void> _editGlobalCreditDefaults() async {
    late final Map<String, dynamic> response;
    try {
      response = await ApiService().customers.getCreditLimitSettings();
    } catch (error) {
      if (mounted) {
        AppToast.show(context, 'تعذر تحميل إعداد حد السحب: $error',
            isError: true);
      }
      return;
    }
    if (!mounted) return;
    final initial = Map<String, dynamic>.from(
      response['settings'] as Map? ?? const {},
    );
    final limitController =
        TextEditingController(text: initial['limit_usd']?.toString() ?? '0');
    final marginController = TextEditingController(
        text: initial['margin_percent']?.toString() ?? '5');
    var enabled = initial['enabled'] == true;
    var saving = false;
    final route = DialogRoute<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('الإعداد الافتراضي لحد السحب'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('تطبيق حد افتراضي على الزبائن الجدد'),
                  value: enabled,
                  onChanged: saving
                      ? null
                      : (value) => setDialogState(() => enabled = value),
                ),
                TextField(
                  controller: limitController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration:
                      const InputDecoration(labelText: 'الحد الافتراضي USD'),
                ),
                TextField(
                  controller: marginController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                      labelText: 'هامش المنع الافتراضي %'),
                ),
                const SizedBox(height: 8),
                const Text(
                    'يُطبّق على الحسابات الجديدة فقط؛ الإعداد الفردي لكل زبون يتقدم على الهامش العام.'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      final limit =
                          tryParseFormattedNumber(limitController.text) ?? 0;
                      final margin =
                          tryParseFormattedNumber(marginController.text) ?? -1;
                      if (limit < 0 ||
                          !limit.isFinite ||
                          margin < 0 ||
                          margin > 100 ||
                          !margin.isFinite) {
                        AppToast.show(context, 'تحقق من الحد ونسبة الهامش');
                        return;
                      }
                      setDialogState(() => saving = true);
                      try {
                        await ApiService().customers.updateCreditLimitSettings(
                              enabled: enabled,
                              limitUsd: limit,
                              marginPercent: margin,
                            );
                        if (context.mounted) Navigator.pop(context, true);
                      } catch (error) {
                        if (!context.mounted) return;
                        setDialogState(() => saving = false);
                        AppToast.show(context, 'تعذر حفظ الإعداد: $error',
                            isError: true);
                      }
                    },
              child: saving
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    final updated =
        await Navigator.of(context, rootNavigator: true).push(route);
    limitController.dispose();
    marginController.dispose();
    if (updated == true && mounted) {
      AppToast.show(context, 'تم تحديث الإعداد الافتراضي');
    }
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _fetchCustomers();
  }

  void _onScroll() {
    if (_scroll.position.extentAfter < 300 &&
        _nextOffset != null &&
        _error == null &&
        _fetchRequest == null &&
        !(_searchDebounce?.isActive ?? false)) {
      _loadPage(_revision, _nextOffset!);
    }
  }

  String? _agingSummary(dynamic raw) {
    if (raw is! Map) return null;
    double read(String key) {
      final value = raw[key];
      return value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
    }

    final notDue = read('not_due_usd');
    final overdue = read('overdue_1_30_usd') +
        read('overdue_31_60_usd') +
        read('overdue_61_90_usd') +
        read('overdue_over_90_usd');
    if (notDue <= 0.005 && overdue <= 0.005) return null;
    return 'غير مستحق: \$${notDue.toStringAsFixed(2)}'
        ' · متأخر: \$${overdue.toStringAsFixed(2)}';
  }

  void _filtersChanged() {
    _revision++;
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) _fetchCustomers();
    });
    setState(() {});
  }

  Future<void> _fetchCustomers() async {
    _searchDebounce?.cancel();
    final revision = ++_revision;
    final active = _fetchRequest;
    if (active != null) await active;
    if (identical(_fetchRequest, active)) _fetchRequest = null;
    if (!mounted || revision != _revision) return;
    await _loadPage(revision, 0);
  }

  Future<void> _loadPage(int revision, int offset) {
    if (_fetchRequest != null) return _fetchRequest!;
    final request = _performFetchCustomers(revision, offset);
    _fetchRequest = request;
    return request.whenComplete(() {
      if (identical(_fetchRequest, request)) _fetchRequest = null;
    });
  }

  Future<void> _performFetchCustomers(int revision, int offset) async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final token = ApiService().token;
      final loader = widget.pageLoader ?? ApiService().customers.getCustomers;
      final data = await loader(
        limit: 50,
        offset: offset,
        query: _search.text.trim(),
        status: _statusFilter,
      );
      if (token != ApiService().token) {
        throw StateError('تغير الحساب أثناء تحميل العملاء');
      }
      final list = data['customers'];
      if (list is! List) {
        throw const FormatException('استجابة العملاء لا تحتوي على قائمة صالحة');
      }
      final customers = list.map((c) {
        if (c is! Map) throw const FormatException('بيانات عميل غير صالحة');
        return Map<String, dynamic>.from(c);
      }).toList();
      final next = data['next_offset'];
      if (next != null && (next is! int || next <= offset)) {
        throw const FormatException('مؤشر صفحة العملاء غير صالح');
      }
      if (mounted && revision == _revision) {
        setState(() {
          if (offset == 0) {
            _customers = customers;
          } else {
            final ids =
                _customers.map((c) => c['customer_id'].toString()).toSet();
            _customers.addAll(
                customers.where((c) => ids.add(c['customer_id'].toString())));
          }
          _nextOffset = next as int?;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && revision == _revision) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _openCustomer(Map<String, dynamic> customer) async {
    final id = customer['customer_id']?.toString() ?? '';
    if (id.isEmpty) {
      AppToast.show(
        context,
        'معرف العميل غير متوفر',
        isError: true,
      );
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _CustomerDetails(
          session: widget.session,
          customer: customer,
          onUpdated: _fetchCustomers,
        ),
      ),
    );
  }

  Future<void> _createCustomer() async {
    if (_creatingCustomer) return;
    setState(() => _creatingCustomer = true);
    try {
      if (_pendingCustomer == null) {
        final result = await showSalesCustomerForm(context);
        if (result == null || !mounted) return;
        _pendingCustomer = SalesCustomerRequest(
          name: result['name']!,
          phone: result['phone']!,
        );
      }
      await _pendingCustomer!.submit();
      _pendingCustomer = null;
      await _fetchCustomers();
      if (mounted) {
        AppToast.show(context, 'تم إنشاء السجل التجاري');
      }
    } catch (error) {
      if (mounted) {
        AppToast.show(
          context,
          'تعذر تأكيد إنشاء العميل: $error. أعد المحاولة للعملية نفسها.',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _creatingCustomer = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = _search.text.trim().toLowerCase();
    final filtered = _customers.where((raw) {
      final c = raw;
      final matchesQuery = query.isEmpty ||
          '${c['full_name'] ?? ''} ${c['company_name'] ?? ''} ${c['phone'] ?? ''}'
              .toLowerCase()
              .contains(query);
      final status = c['status']?.toString().toLowerCase();
      final matchesStatus = _statusFilter == 'all' ||
          (_statusFilter == 'active' &&
              (status == null || status == 'active')) ||
          (_statusFilter == 'inactive' && status == 'inactive');
      return matchesQuery && matchesStatus;
    }).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('العملاء'),
        actions: [
          if ({AppRole.admin, AppRole.manager}.contains(
              PermissionHelper.fromString(
                  widget.session['role']?.toString() ?? '')))
            IconButton(
              tooltip: 'إعداد حد السحب العام',
              onPressed: _editGlobalCreditDefaults,
              icon: const Icon(Icons.tune),
            ),
          if ({AppRole.admin, AppRole.manager, AppRole.accountant}.contains(
              PermissionHelper.fromString(
                  widget.session['role']?.toString() ?? '')))
            IconButton(
              tooltip: _pendingCustomer == null
                  ? 'إضافة زبون تجاري'
                  : 'إعادة محاولة إضافة الزبون',
              onPressed: _creatingCustomer ? null : _createCustomer,
              icon: const Icon(Icons.person_add_alt_1),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    decoration: const InputDecoration(
                      hintText: 'بحث بالاسم أو الهاتف أو الشركة',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => _filtersChanged(),
                  ),
                ),
                const SizedBox(width: 8),
                DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _statusFilter,
                    items: const [
                      DropdownMenuItem(value: 'all', child: Text('الكل')),
                      DropdownMenuItem(value: 'active', child: Text('نشط')),
                      DropdownMenuItem(value: 'inactive', child: Text('متوقف')),
                    ],
                    onChanged: (value) {
                      _statusFilter = value ?? 'all';
                      _filtersChanged();
                    },
                  ),
                ),
              ],
            ),
          ),
          if (_isLoading && _customers.isNotEmpty)
            const LinearProgressIndicator(minHeight: 2),
          if (_error != null && _customers.isNotEmpty)
            MaterialBanner(
              content: Text('تعذر تحديث العملاء: $_error'),
              actions: [
                TextButton(
                    onPressed: _fetchCustomers,
                    child: const Text('إعادة المحاولة'))
              ],
            ),
          Expanded(
            child: _isLoading && _customers.isEmpty
                ? const OrderListSkeleton()
                : _error != null && _customers.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('تعذر تحميل العملاء:\n$_error',
                                textAlign: TextAlign.center),
                            const SizedBox(height: 8),
                            FilledButton.icon(
                              onPressed: _fetchCustomers,
                              icon: const Icon(Icons.refresh),
                              label: const Text('إعادة المحاولة'),
                            ),
                          ],
                        ),
                      )
                    : filtered.isEmpty
                        ? const Center(child: Text('لا يوجد عملاء مطابقون'))
                        : RefreshIndicator(
                            onRefresh: _fetchCustomers,
                            child: ListView.builder(
                              controller: _scroll,
                              padding: const EdgeInsets.all(8),
                              itemCount: filtered.length,
                              itemBuilder: (context, index) {
                                final c = filtered[index];
                                final balance = c['balance'] is num
                                    ? (c['balance'] as num).toDouble()
                                    : double.tryParse(
                                        c['balance']?.toString() ?? '');
                                final review =
                                    c['needs_financial_review'] == true;
                                final loginTypes = c['login_customer_types'];
                                final role = PermissionHelper.fromString(
                                    widget.session['role']?.toString() ?? '');
                                return Card(
                                  child: ListTile(
                                    onTap: () => _openCustomer(c),
                                    leading: CircleAvatar(
                                      backgroundColor:
                                          theme.colorScheme.primaryContainer,
                                      child: Icon(
                                        Icons.person,
                                        color: theme
                                            .colorScheme.onPrimaryContainer,
                                      ),
                                    ),
                                    title: Text(
                                        c['full_name']?.toString() ?? '',
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold)),
                                    subtitle: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${c['company_name'] ?? ''}\n'
                                          '${c['phone'] ?? ''} | ${c['province'] ?? ''}\n'
                                          'الحالة: ${c['status'] ?? '-'}',
                                        ),
                                        if (c['credit_limit_enabled'] == true ||
                                            toSafeDouble(
                                                    c['payment_term_days']) >
                                                0)
                                          Text(
                                            'حد السحب: ${c['credit_limit_enabled'] != true ? 'بلا حد' : '\$${toSafeDouble(c['credit_limit_usd']).toStringAsFixed(2)}'}'
                                            ' · مدة السداد: ${c['payment_term_days'] ?? 0} يوم',
                                          ),
                                        if (c['credit_exceeded'] == true)
                                          Text(
                                            'تجاوز حد الائتمان',
                                            style: TextStyle(
                                              color: theme.colorScheme.error,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        if (_agingSummary(c['aging']) != null)
                                          Text(_agingSummary(c['aging'])!),
                                        if ({
                                              AppRole.admin,
                                              AppRole.manager,
                                              AppRole.accountant
                                            }.contains(role) &&
                                            loginTypes is List &&
                                            loginTypes.isNotEmpty)
                                          Text(
                                              'نوع حساب الدخول المرتبط: ${loginTypes.join('، ')}'),
                                        const SizedBox(height: 4),
                                        if (PermissionHelper.hasPermission(
                                            PermissionHelper.fromString(widget
                                                    .session['role']
                                                    ?.toString() ??
                                                ''),
                                            AppPermission.viewAllStatements))
                                          Text(
                                            review || balance == null
                                                ? 'الرصيد يحتاج إلى مراجعة'
                                                : balance > 0
                                                    ? 'مدين: \$${balance.abs()}'
                                                    : balance < 0
                                                        ? 'دائن: \$${balance.abs()}'
                                                        : 'الرصيد: \$0',
                                            style: TextStyle(
                                              color: (balance ?? 0) > 0
                                                  ? Colors.red
                                                  : Colors.green,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                      ],
                                    ),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (PermissionHelper.hasPermission(
                                                PermissionHelper.fromString(
                                                    widget.session['role']
                                                            ?.toString() ??
                                                        ''),
                                                AppPermission.createOrder) &&
                                            c['status']
                                                    ?.toString()
                                                    .toLowerCase() !=
                                                'inactive')
                                          IconButton(
                                            icon: const Icon(
                                                Icons.add_shopping_cart,
                                                color: Colors.green),
                                            onPressed: () => Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                    builder: (_) =>
                                                        NewOrderScreen(
                                                            session:
                                                                widget.session,
                                                            customer: c))),
                                            tooltip: 'إنشاء طلب للزبون',
                                          ),
                                        if (PermissionHelper.hasPermission(
                                            PermissionHelper.fromString(widget
                                                    .session['role']
                                                    ?.toString() ??
                                                ''),
                                            AppPermission.viewAllStatements))
                                          IconButton(
                                            icon: Icon(
                                              Icons.receipt_long,
                                              color: theme.colorScheme.primary,
                                            ),
                                            onPressed: () => Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                    builder: (_) =>
                                                        CustomerStatementScreen(
                                                            customerId: c[
                                                                    'customer_id']
                                                                ?.toString()))),
                                            tooltip: 'كشف الحساب',
                                          ),
                                      ],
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

class _CustomerDetails extends StatelessWidget {
  final Map<String, dynamic> session;
  final Map<String, dynamic> customer;
  final Future<void> Function() onUpdated;

  const _CustomerDetails({
    required this.session,
    required this.customer,
    required this.onUpdated,
  });

  Future<void> _edit(BuildContext context) async {
    final fields = <String, TextEditingController>{
      for (final field in [
        'full_name',
        'company_name',
        'phone',
        'province',
        'address',
        'notes',
        'credit_limit_usd',
        'credit_margin_percent',
        'credit_limit_note',
        'payment_term_days',
      ])
        field: TextEditingController(
          text: customer[field]?.toString() ??
              (field == 'credit_limit_usd' || field == 'payment_term_days'
                  ? '0'
                  : ''),
        ),
    };
    var creditEnabled = customer['credit_limit_enabled'] == true;
    var displayCurrency = customer['display_currency']?.toString().trim().toUpperCase() ?? '';
    if (!const {'', 'SYP', 'USD'}.contains(displayCurrency)) displayCurrency = '';
    var saving = false;
    final route = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => PopScope(
          canPop: !saving,
          child: AlertDialog(
            title: const Text('تعديل السجل التجاري'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final entry in {
                    'full_name': 'الاسم',
                    'company_name': 'الشركة',
                    'phone': 'الهاتف',
                    'province': 'المدينة',
                    'address': 'العنوان',
                    'notes': 'الملاحظات',
                    'credit_limit_usd': 'حد السحب (USD)',
                    'credit_margin_percent':
                        'هامش المنع % (فارغ = الإعداد العام)',
                    'credit_limit_note': 'ملاحظة حد السحب',
                    'payment_term_days': 'مدة السداد (بالأيام)',
                  }.entries)
                    TextField(
                      controller: fields[entry.key],
                      keyboardType: entry.key == 'credit_limit_usd' ||
                              entry.key == 'credit_margin_percent' ||
                              entry.key == 'payment_term_days'
                          ? const TextInputType.numberWithOptions(decimal: true)
                          : TextInputType.text,
                      inputFormatters: entry.key == 'credit_limit_usd' ||
                              entry.key == 'credit_margin_percent' ||
                              entry.key == 'payment_term_days'
                          ? [
                              ThousandsSeparatorInputFormatter(
                                allowDecimal: entry.key != 'payment_term_days',
                              ),
                            ]
                          : null,
                      decoration: InputDecoration(labelText: entry.value),
                    ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('تفعيل حد السحب'),
                    subtitle: const Text(
                        'عند إيقافه يكون الحساب بلا حد؛ الحد صفر يمنع الرصيد غير الدائن.'),
                    value: creditEnabled,
                    onChanged: saving
                        ? null
                        : (value) =>
                            setDialogState(() => creditEnabled = value),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    key: ValueKey(displayCurrency),
                    initialValue: displayCurrency,
                    decoration: const InputDecoration(
                      labelText: 'عملة عرض الأسعار للزبون',
                    ),
                    items: const [
                      DropdownMenuItem(
                          value: '', child: Text('حسب الإعداد العام')),
                      DropdownMenuItem(
                          value: 'SYP', child: Text('ليرة سورية (ل.س)')),
                      DropdownMenuItem(value: 'USD', child: Text('دولار (USD)')),
                    ],
                    onChanged: saving
                        ? null
                        : (value) => setDialogState(
                            () => displayCurrency = value ?? ''),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(context, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (fields['full_name']!.text.trim().isEmpty) {
                          AppToast.show(context, 'اسم العميل مطلوب');
                          return;
                        }
                        final creditLimit = tryParseFormattedNumber(
                              fields['credit_limit_usd']!.text,
                            ) ??
                            0;
                        final paymentTermDays = tryParseFormattedInteger(
                              fields['payment_term_days']!.text,
                            ) ??
                            0;
                        final marginText =
                            fields['credit_margin_percent']!.text.trim();
                        final margin = marginText.isEmpty
                            ? null
                            : tryParseFormattedNumber(marginText);
                        if (!creditLimit.isFinite ||
                            creditLimit < 0 ||
                            (marginText.isNotEmpty &&
                                (margin == null ||
                                    !margin.isFinite ||
                                    margin < 0 ||
                                    margin > 100)) ||
                            paymentTermDays < 0 ||
                            paymentTermDays > 3650) {
                          AppToast.show(
                            context,
                            'تحقق من حد الائتمان ومدة السداد (0 إلى 3650 يومًا)',
                          );
                          return;
                        }
                        setDialogState(() => saving = true);
                        try {
                          await ApiService().customers.updateCustomer(
                            customer['customer_id'].toString(),
                            {
                              for (final entry in fields.entries)
                                if (entry.key != 'credit_limit_usd' &&
                                    entry.key != 'credit_margin_percent' &&
                                    entry.key != 'payment_term_days')
                                  entry.key: entry.value.text.trim(),
                              'credit_limit_usd': creditLimit,
                              'credit_limit_enabled': creditEnabled,
                              'credit_margin_percent': margin ?? '',
                              'payment_term_days': paymentTermDays,
                              'display_currency': displayCurrency,
                            },
                          );
                          if (context.mounted) Navigator.pop(context, true);
                        } catch (error) {
                          if (!context.mounted) return;
                          setDialogState(() => saving = false);
                          AppToast.show(
                            context,
                            'تعذر تعديل العميل: $error',
                            isError: true,
                          );
                        }
                      },
                child: const Text('حفظ'),
              ),
            ],
          ),
        ),
      ),
    );
    Navigator.of(context, rootNavigator: true).push(route);
    final updated = await route.completed;
    for (final controller in fields.values) {
      controller.dispose();
    }
    if (updated == true && context.mounted) {
      Navigator.pop(context);
      await onUpdated();
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = customer['customer_id'].toString();
    final role = PermissionHelper.fromString(session['role']?.toString() ?? '');
    final active = customer['status']?.toString().toLowerCase() != 'inactive';
    return Scaffold(
      appBar:
          AppBar(title: Text(customer['full_name']?.toString() ?? 'العميل')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('سجل عميل تجاري',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          Text('الشركة: ${customer['company_name'] ?? '-'}'),
          Text('الهاتف: ${customer['phone'] ?? '-'}'),
          Text('المدينة: ${customer['province'] ?? '-'}'),
          Text('العنوان: ${customer['address'] ?? '-'}'),
          Text('الحالة: ${customer['status'] ?? '-'}'),
          Text(
            'حد السحب: ${customer['credit_limit_enabled'] != true ? 'بلا حد' : '\$${toSafeDouble(customer['credit_limit_usd']).toStringAsFixed(2)}'}',
          ),
          if (customer['credit_limit_enabled'] == true)
            Text(
              'هامش المنع: ${customer['credit_margin_percent']?.toString().isNotEmpty == true ? '${customer['credit_margin_percent']}%' : 'الإعداد العام'}'
              '${(customer['credit_limit_note'] ?? '').toString().trim().isEmpty ? '' : '\nملاحظة: ${customer['credit_limit_note']}'}',
            ),
          Text('مدة السداد: ${customer['payment_term_days'] ?? 0} يوم'),
          const Divider(height: 32),
          if ({AppRole.admin, AppRole.manager, AppRole.accountant}
                  .contains(role) &&
              id != 'CUS-SHOP')
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('تعديل السجل التجاري'),
              onTap: () => _edit(context),
            ),
          if (PermissionHelper.hasPermission(role, AppPermission.viewAllOrders))
            ListTile(
              leading: const Icon(Icons.assignment_outlined),
              title: const Text('طلبات العميل'),
              onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        OrdersScreen(session: session, customerId: id),
                  )),
            ),
          if ({AppRole.admin, AppRole.manager, AppRole.accountant}
              .contains(role))
            ListTile(
              leading: const Icon(Icons.receipt_long),
              title: const Text('فواتير المبيعات'),
              onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        SalesInvoicesScreen(session: session, customerId: id),
                  )),
            ),
          if (PermissionHelper.hasPermission(
              role, AppPermission.viewAllStatements))
            ListTile(
              leading: const Icon(Icons.account_balance_wallet_outlined),
              title: const Text('كشف الحساب'),
              onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CustomerStatementScreen(customerId: id),
                  )),
            ),
          if (active &&
              PermissionHelper.hasPermission(role, AppPermission.createOrder))
            ListTile(
              leading: const Icon(Icons.add_shopping_cart),
              title: const Text('طلب جديد للعميل'),
              onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        NewOrderScreen(session: session, customer: customer),
                  )),
            ),
        ],
      ),
    );
  }
}
