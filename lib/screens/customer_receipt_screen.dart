import 'dart:convert';
import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../services/invoice_print_format.dart';
import '../utils/app_toast.dart';
import '../utils/entity_ids.dart';
import '../utils/guarded_navigation.dart';
import '../utils/number_utils.dart';

@visibleForTesting
String customerReceiptPayloadFingerprint(Map<String, dynamic> payload) =>
    jsonEncode(payload);

@visibleForTesting
String customerReceiptCreditFingerprint(
  Object totalUsd,
  Object allocationTotal,
) =>
    '${InvoiceDecimal.parse(totalUsd).formatExact()}|'
    '${InvoiceDecimal.parse(allocationTotal).formatExact()}';

@visibleForTesting
String customerReceiptSuccessMessage(Map<String, dynamic> response) {
  final receiptId = response['receipt_id'];
  return response['duplicate'] == true
      ? 'سند مسجل مسبقًا: $receiptId'
      : 'تم إصدار سند $receiptId بمكافئ ${response['total_usd']} USD';
}

final BigInt _maxSafeUnits = BigInt.from(9007199254740991);

BigInt _moneyUnits(Object? value, int decimals) {
  if (value == null || value.toString().trim().isEmpty) {
    throw const FormatException('قيمة مالية مطلوبة');
  }
  final decimal = InvoiceDecimal.parse(value);
  if (decimal.scale > 100) throw const FormatException('دقة غير صالحة');
  final numerator = decimal.coefficient * BigInt.from(10).pow(decimals);
  final divisor = BigInt.from(10).pow(decimal.scale);
  if (numerator.remainder(divisor) != BigInt.zero) {
    throw const FormatException('المبلغ يتجاوز دقة العملة');
  }
  final units = numerator ~/ divisor;
  if (units.abs() > _maxSafeUnits) throw const FormatException('مبلغ كبير');
  return units;
}

BigInt _convertedUnits(
  BigInt amount,
  int amountDecimals,
  InvoiceDecimal rate,
  int usdDecimals,
) {
  if (rate.scale > 100 || rate.coefficient <= BigInt.zero) {
    throw const FormatException('سعر صرف غير صالح');
  }
  final numerator = amount * BigInt.from(10).pow(rate.scale + usdDecimals);
  final denominator = rate.coefficient * BigInt.from(10).pow(amountDecimals);
  final result = (numerator + denominator ~/ BigInt.two) ~/ denominator;
  if (result > _maxSafeUnits) throw const FormatException('مبلغ كبير');
  return result;
}

class CustomerReceiptScreen extends StatefulWidget {
  const CustomerReceiptScreen({
    super.key,
    this.loadCustomers,
    this.loadConfiguration,
    this.loadInvoices,
    this.saveReceipt,
  });

  final Future<List<Map<String, dynamic>>> Function()? loadCustomers;
  final Future<Map<String, dynamic>> Function()? loadConfiguration;
  final Future<Map<String, dynamic>> Function(String)? loadInvoices;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)?
      saveReceipt;

  @override
  State<CustomerReceiptScreen> createState() => _CustomerReceiptScreenState();
}

class _CustomerReceiptScreenState extends State<CustomerReceiptScreen> {
  final List<_ReceiptLine> _lines = [_ReceiptLine()];
  final Map<String, TextEditingController> _allocations = {};
  List<Map<String, dynamic>> _customers = [];
  List<Map<String, dynamic>> _invoices = [];
  String? _customerId;
  bool _loading = true;
  bool _loadingInvoices = false;
  bool _saving = false;
  bool _allowPop = false;
  bool _confirmCredit = false;
  bool _manualReview = false;
  String? _reviewMessage;
  bool _outcomeUnknown = false;
  bool _sessionChanged = false;
  String? _loadedSessionIdentity;
  int? _usdDecimals;
  int? _sypDecimals;
  String? _error;
  String? _invoiceLoadError;
  String? _requestId;
  Map<String, dynamic>? _pendingPayload;
  String? _pendingPayloadFingerprint;
  String? _confirmedCreditFingerprint;
  int _invoiceLoadGeneration = 0;
  int _customerLoadGeneration = 0;

  bool get _locked => _saving || _pendingPayload != null;
  String get _sessionIdentity => jsonEncode([
        ApiService().token,
        ApiService().currentUser?['user_id'],
        ApiService().currentUser?['username'],
        ApiService().currentUser?['customer_id'],
        ApiService().currentUser?['role'],
      ]);
  _ReceiptLinesDraft get _receiptDraft => _buildReceiptDraft();
  _ReceiptAllocationsDraft get _allocationDraft => _buildAllocationDraft();

  String _creditFingerprint() =>
      customerReceiptCreditFingerprint(_totalUnits, _allocationUnits);

  Future<void> _back() async {
    if (MediaQuery.viewInsetsOf(context).bottom > 0) {
      FocusManager.instance.primaryFocus?.unfocus();
      return;
    }
    if (_saving) return;
    final dirty = _customerId != null ||
        _allocations.values.any((value) => value.text.trim().isNotEmpty) ||
        _lines.any((line) =>
            line.amount.text.trim().isNotEmpty ||
            line.equivalent.text.trim().isNotEmpty ||
            line.rate.text.trim().isNotEmpty ||
            line.reference.text.trim().isNotEmpty ||
            line.note.text.trim().isNotEmpty);
    if (!dirty && _requestId == null) {
      popAfterGuard(context, allowPop: () => setState(() => _allowPop = true));
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('سند قبض غير محفوظ'),
        content: Text(_manualReview
            ? _reviewMessage ?? 'راجع السند مع المسؤول قبل إنشاء سند جديد.'
            : _pendingPayload == null
                ? 'مغادرة الصفحة ستفقد بيانات السند غير المحفوظ.'
                : 'تعذر تأكيد نتيجة الحفظ. تحقق من السندات قبل إنشاء سند جديد لتجنب التكرار.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(
                _pendingPayload == null ? 'متابعة التحرير' : 'العودة للسند'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('مغادرة الصفحة'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      popAfterGuard(context, allowPop: () => setState(() => _allowPop = true));
    }
  }

  @override
  void initState() {
    super.initState();
    _loadCustomers();
  }

  @override
  void dispose() {
    _invoiceLoadGeneration++;
    _customerLoadGeneration++;
    for (final line in _lines) {
      line.dispose();
    }
    for (final controller in _allocations.values) {
      controller.dispose();
    }
    super.dispose();
  }

  String _newRequestId() {
    return ClientRequestId.create();
  }

  Future<void> _loadCustomers() async {
    final generation = ++_customerLoadGeneration;
    final requestIdentity = _sessionIdentity;
    setState(() {
      _loading = true;
      _error = null;
      if (_loadedSessionIdentity != null &&
          _loadedSessionIdentity != requestIdentity) {
        _invoiceLoadGeneration++;
        _customerId = null;
        _customers = [];
        _invoices = [];
        _loadingInvoices = false;
        for (final controller in _allocations.values) {
          controller.dispose();
        }
        _allocations.clear();
        _confirmCredit = false;
        _confirmedCreditFingerprint = null;
        _usdDecimals = null;
        _sypDecimals = null;
      }
    });
    try {
      final results = await Future.wait<Object>([
        widget.loadCustomers?.call() ?? ApiService().sales.getCustomers(),
        widget.loadConfiguration?.call() ??
            ApiService().sales.getConfiguration(),
      ]);
      final customers = results[0] as List<Map<String, dynamic>>;
      final response = results[1] as Map<String, dynamic>;
      final rawConfig =
          response['configuration'] ?? response['data'] ?? response;
      if (rawConfig is! Map) {
        throw StateError('إعداد دقة العملات غير صالح.');
      }
      final usdDecimals = int.tryParse('${rawConfig['usd_decimals']}');
      final sypDecimals = int.tryParse('${rawConfig['syp_decimals']}');
      if (usdDecimals == null ||
          sypDecimals == null ||
          usdDecimals < 0 ||
          usdDecimals > 4 ||
          sypDecimals < 0 ||
          sypDecimals > 4) {
        throw StateError('إعداد دقة الدولار والليرة غير مكتمل.');
      }
      if (!mounted ||
          generation != _customerLoadGeneration ||
          requestIdentity != _sessionIdentity) {
        return;
      }
      setState(() {
        _customers = customers;
        _usdDecimals = usdDecimals;
        _sypDecimals = sypDecimals;
        _loadedSessionIdentity = requestIdentity;
        _sessionChanged = false;
        _loading = false;
      });
    } catch (error) {
      if (mounted &&
          generation == _customerLoadGeneration &&
          requestIdentity == _sessionIdentity) {
        setState(() {
          _error = _message(error);
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadInvoices(String customerId) async {
    final requestedCustomerId = customerId;
    final generation = ++_invoiceLoadGeneration;
    final requestIdentity = _sessionIdentity;
    bool active() =>
        mounted &&
        generation == _invoiceLoadGeneration &&
        _customerId == requestedCustomerId &&
        requestIdentity == _sessionIdentity;
    setState(() {
      _loadingInvoices = true;
      _error = null;
      _invoiceLoadError = null;
      _invoices = [];
      _confirmCredit = false;
      _confirmedCreditFingerprint = null;
      for (final controller in _allocations.values) {
        controller.dispose();
      }
      _allocations.clear();
    });
    try {
      final response = await (widget.loadInvoices?.call(requestedCustomerId) ??
          ApiService().sales.getAllInvoices(
                customerId: requestedCustomerId,
                receiptBalances: true,
              ));
      if (!active()) return;
      if (response['receipt_balances_version'] != 1) {
        throw StateError('يلزم تحديث الخادم للتحقق الدقيق من أرصدة الفواتير.');
      }
      final rows = response['invoices'];
      if (rows is! List) throw StateError('استجابة فواتير الزبون غير صالحة');
      final invoices = <Map<String, dynamic>>[];
      final seenIds = <String>{};
      for (final raw in rows) {
        if (raw is! Map) {
          throw StateError('تحتوي استجابة الفواتير على سجل غير صالح.');
        }
        final row = Map<String, dynamic>.from(raw);
        final id = row['invoice_id']?.toString().trim() ?? '';
        if (id.isEmpty || !seenIds.add(id)) {
          throw StateError('تحتوي استجابة الفواتير على معرّف مفقود أو مكرر.');
        }
        final invoiceCustomer = row['customer_id']?.toString().trim();
        if (invoiceCustomer != null &&
            invoiceCustomer.isNotEmpty &&
            invoiceCustomer != requestedCustomerId) {
          throw StateError('تحتوي الاستجابة على فاتورة لزبون آخر.');
        }
        final status = row['status']?.toString().toLowerCase();
        if (status != 'posted' ||
            row['currency']?.toString().toUpperCase() != 'USD' ||
            row['financial_status']?.toString().toLowerCase() == 'voided') {
          continue;
        }
        final balanceDue = _invoiceBalance(row);
        if (balanceDue == null || row['needs_financial_review'] == true) {
          throw StateError('تعذر التحقق من رصيد الفاتورة $id؛ راجع الحساب.');
        }
        if (balanceDue > BigInt.zero) invoices.add(row);
      }
      setState(() {
        _invoices = invoices;
        for (final invoice in _invoices) {
          _allocations[invoice['invoice_id'].toString()] =
              TextEditingController();
        }
        _loadingInvoices = false;
      });
    } catch (error) {
      if (active()) {
        setState(() {
          _invoiceLoadError = _message(error);
          _loadingInvoices = false;
        });
      }
    }
  }

  String _message(Object error) => error is ApiException
      ? error.message
      : error.toString().replaceFirst('Bad state: ', '');

  BigInt get _totalUnits => _receiptDraft.totalUnits;
  BigInt get _allocationUnits => _allocationDraft.totalUnits;
  int get _usdScale => _usdDecimals ?? 2;
  String _formatUnits(BigInt units) =>
      InvoiceDecimal.formatScaled(units, _usdScale);

  BigInt? _invoiceBalance(Map<String, dynamic> invoice) {
    try {
      if (invoice['balance_due_usd'] != null) {
        return _moneyUnits(invoice['balance_due_usd'], _usdScale);
      }
      if (invoice['net_total'] == null || invoice['total_paid_usd'] == null) {
        return null;
      }
      return _moneyUnits(invoice['net_total'], _usdScale) -
          _moneyUnits(invoice['total_paid_usd'], _usdScale);
    } on FormatException {
      return null;
    }
  }

  _ReceiptLinesDraft _buildReceiptDraft() {
    final lines = <Map<String, dynamic>>[];
    var totalUnits = BigInt.zero;
    String? error;
    if (_usdDecimals == null || _sypDecimals == null) {
      return _ReceiptLinesDraft(
        lines: lines,
        totalUnits: totalUnits,
        error: 'تعذر تحميل دقة العملات.',
      );
    }
    for (final line in _lines) {
      final amountText = line.amount.text.trim();
      final equivalentText = line.equivalent.text.trim();
      final rateText = line.rate.text.trim();
      if (amountText.isEmpty) {
        if (equivalentText.isNotEmpty || rateText.isNotEmpty) {
          error ??= 'أدخل مبلغ القبض لكل سطر يحتوي على مقابل أو سعر صرف.';
        }
        continue;
      }

      try {
        final decimals = line.currency == 'SYP' ? _sypDecimals! : _usdDecimals!;
        final amount = _moneyUnits(amountText, decimals);
        if (amount <= BigInt.zero) throw const FormatException();
        final payload = <String, dynamic>{
          'method': line.method,
          'amount': InvoiceDecimal.formatScaled(amount, decimals),
          'reference': line.reference.text.trim(),
          'note': line.note.text.trim(),
        };
        var equivalentUnits = amount;
        if (line.currency == 'SYP') {
          final equivalent = equivalentText.isEmpty
              ? null
              : _moneyUnits(equivalentText, _usdScale);
          final rate = rateText.isEmpty ? null : InvoiceDecimal.parse(rateText);
          if ((equivalent != null && equivalent <= BigInt.zero) ||
              (rate != null && rate.coefficient <= BigInt.zero) ||
              (equivalent == null && rate == null)) {
            throw const FormatException();
          }
          final calculated = rate == null
              ? null
              : _convertedUnits(amount, decimals, rate, _usdScale);
          if (equivalent != null &&
              calculated != null &&
              equivalent != calculated) {
            error ??= 'المبلغ وسعر الصرف لا يطابقان المقابل الدولاري.';
            continue;
          }
          equivalentUnits = equivalent ?? calculated!;
          if (equivalentUnits <= BigInt.zero) throw const FormatException();
          payload['equivalent_usd'] = _formatUnits(equivalentUnits);
          if (rate != null) payload['exchange_rate'] = rate.formatExact();
        }
        totalUnits += equivalentUnits;
        if (totalUnits > _maxSafeUnits) throw const FormatException();
        lines.add(payload);
      } on FormatException {
        error ??=
            'أدخل مبالغ موجبة وصالحة ضمن دقة العملة، ومقابلاً أو سعر صرف للسوري.';
      }
    }
    if (lines.isEmpty) error ??= 'أضف مبلغًا واحدًا على الأقل.';
    if (totalUnits <= BigInt.zero) {
      error ??= 'مكافئ سند القبض غير صالح.';
    }
    return _ReceiptLinesDraft(
      lines: lines,
      totalUnits: totalUnits,
      error: error,
    );
  }

  _ReceiptAllocationsDraft _buildAllocationDraft() {
    final invoicesById = {
      for (final invoice in _invoices)
        invoice['invoice_id']?.toString() ?? '': invoice,
    };
    final allocations = <Map<String, dynamic>>[];
    var total = BigInt.zero;
    String? error;
    for (final entry in _allocations.entries) {
      final text = entry.value.text.trim();
      if (text.isEmpty) continue;
      BigInt amount;
      try {
        amount = _moneyUnits(text, _usdScale);
        if (amount <= BigInt.zero) throw const FormatException();
      } on FormatException {
        error ??= 'يجب أن يكون كل تخصيص موجبًا وصالحًا.';
        continue;
      }
      final invoice = invoicesById[entry.key];
      if (invoice == null) {
        error ??= 'تغيرت قائمة الفواتير؛ أعد تحميلها قبل التخصيص.';
        continue;
      }
      final balance = _invoiceBalance(invoice);
      if (balance == null || balance <= BigInt.zero || amount > balance) {
        error ??= 'لا يمكن أن يتجاوز التخصيص الرصيد المستحق على الفاتورة.';
        continue;
      }
      total += amount;
      if (total > _maxSafeUnits) {
        error ??= 'مجموع التخصيص يتجاوز الحد المسموح.';
      }
      allocations
          .add({'invoice_id': entry.key, 'amount_usd': _formatUnits(amount)});
    }
    return _ReceiptAllocationsDraft(
      allocations: allocations,
      totalUnits: total,
      error: error,
    );
  }

  Future<void> _save() async {
    if (_saving || _manualReview) return;
    if (_loadedSessionIdentity != _sessionIdentity) {
      setState(() {
        _sessionChanged = true;
        _manualReview = _pendingPayload != null;
        _reviewMessage = _manualReview
            ? 'تغيرت الجلسة ونتيجة السند غير محسومة؛ راجع المسؤول قبل إنشاء سند جديد.'
            : null;
        _error = _reviewMessage ??
            'تغيرت الجلسة؛ أعد تحميل بيانات الزبائن قبل الحفظ.';
      });
      return;
    }
    if (_loadingInvoices) {
      setState(() => _error = 'انتظر حتى يكتمل تحميل فواتير الزبون.');
      return;
    }
    if (_pendingPayload == null && _invoiceLoadError != null) {
      setState(() => _error = 'أعد تحميل فواتير الزبون قبل حفظ السند.');
      return;
    }
    Map<String, dynamic> requestPayload;
    if (_pendingPayload != null) {
      if (_pendingPayloadFingerprint !=
          customerReceiptPayloadFingerprint(_pendingPayload!)) {
        setState(() {
          _manualReview = true;
          _reviewMessage =
              'تغيرت بيانات الطلب غير المحسوم؛ راجع السند مع المسؤول قبل إنشاء سند جديد.';
          _error = _reviewMessage;
        });
        return;
      }
      requestPayload = _pendingPayload!;
    } else {
      if (_customerId == null) {
        setState(() => _error = 'اختر الزبون أولًا.');
        return;
      }
      try {
        final receiptDraft = _receiptDraft;
        if (!receiptDraft.isValid) {
          throw StateError(receiptDraft.error!);
        }
        final allocationDraft = _allocationDraft;
        if (!allocationDraft.isValid) {
          throw StateError(allocationDraft.error!);
        }
        if (allocationDraft.totalUnits > receiptDraft.totalUnits) {
          throw StateError('مجموع التخصيص يتجاوز قيمة سند القبض.');
        }
        final unallocated =
            receiptDraft.totalUnits - allocationDraft.totalUnits;
        if (unallocated > BigInt.zero) {
          if (!_confirmCredit ||
              _confirmedCreditFingerprint !=
                  customerReceiptCreditFingerprint(
                    receiptDraft.totalUnits,
                    allocationDraft.totalUnits,
                  )) {
            throw StateError(
              'أكد تسجيل المبلغ غير المخصص رصيدًا دائنًا للزبون.',
            );
          }
        } else if (_confirmCredit) {
          _confirmCredit = false;
          _confirmedCreditFingerprint = null;
        }
        final requestId = _newRequestId();
        requestPayload = {
          'client_request_id': requestId,
          'customer_id': _customerId,
          'received_lines': receiptDraft.lines,
          'allocations': allocationDraft.allocations,
          'confirm_customer_credit': _confirmCredit,
        };
        _requestId = requestId;
        _pendingPayload = requestPayload;
        _pendingPayloadFingerprint =
            customerReceiptPayloadFingerprint(requestPayload);
      } catch (error) {
        setState(() => _error = _message(error));
        return;
      }
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    final requestIdentity = _sessionIdentity;
    try {
      final response = await (widget.saveReceipt?.call(requestPayload) ??
          ApiService().sales.createCustomerReceipt(requestPayload));
      final receiptId = response['receipt_id']?.toString().trim() ?? '';
      if (receiptId.isEmpty) {
        throw const ApiException(
          code: 'INVALID_RESPONSE',
          message: 'استجابة السند لا تتضمن رقم السند.',
        );
      }
      if (!mounted) return;
      if (requestIdentity != _sessionIdentity) {
        setState(() {
          _saving = false;
          _manualReview = true;
          _reviewMessage =
              'سُجل السند في الجلسة السابقة برقم $receiptId؛ راجعه قبل المتابعة.';
          _error = _reviewMessage;
        });
        return;
      }
      AppToast.show(
        context,
        customerReceiptSuccessMessage(response),
      );
      popAfterGuard(context,
          allowPop: () => setState(() => _allowPop = true), result: true);
    } catch (error) {
      if (mounted) {
        final code = error is ApiException ? error.code.toUpperCase() : '';
        final definitiveFailure = !_outcomeUnknown &&
            error is ApiException &&
            !error.transportFailure &&
            const {
              'BUSY',
              'INVALID_RECEIPT',
              'INVALID_PAYMENT_LINES',
              'INVALID_PAYMENT_LINE',
              'INVALID_PAYMENT_METHOD',
              'INVALID_FINANCIAL_AMOUNT',
              'INVALID_EXCHANGE_RATE',
              'EXCHANGE_VALUES_MISMATCH',
              'INVALID_ALLOCATION',
              'ALLOCATION_EXCEEDS_BALANCE',
              'ALLOCATION_EXCEEDS_RECEIPT',
              'CUSTOMER_CREDIT_CONFIRMATION_REQUIRED',
              'CUSTOMER_REQUIRED',
              'SALES_CURRENCY_NOT_CONFIGURED',
              'CASH_BALANCE_REVIEW_REQUIRED',
              'INVALID_CASH_BALANCE',
              'AUTH_REQUIRED',
              'SESSION_EXPIRED',
              'SESSION_REPLACED',
              'SESSION_REVOKED',
              'ACCOUNT_INACTIVE',
              'ROLE_NOT_ALLOWED',
              'FORBIDDEN',
            }.contains(code);
        setState(() {
          _error = _message(error);
          _saving = false;
          if (definitiveFailure) {
            _requestId = null;
            _pendingPayload = null;
            _pendingPayloadFingerprint = null;
          } else {
            _outcomeUnknown = true;
            _manualReview = code == 'RECEIPT_ROLLBACK_FAILED' ||
                code == 'RECEIPT_REQUIRES_RECONCILIATION' ||
                code == 'IDEMPOTENCY_KEY_CONFLICT';
            _reviewMessage = code == 'RECEIPT_ROLLBACK_FAILED'
                ? 'تعذر التراجع الكامل عن السند؛ راجع المسؤول والسندات قبل إنشاء سند جديد.'
                : code == 'RECEIPT_REQUIRES_RECONCILIATION'
                    ? 'تعذر التحقق من بيانات السند السابق؛ راجع المسؤول والسندات قبل إنشاء سند جديد.'
                    : code == 'IDEMPOTENCY_KEY_CONFLICT'
                        ? 'معرّف السند مستخدم لبيانات مختلفة؛ راجع السندات قبل إنشاء سند جديد.'
                        : null;
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading && _customers.isEmpty) {
      return const Scaffold(
        appBar: _ReceiptAppBar(),
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: const _ReceiptAppBar(),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<String>(
              initialValue: _customerId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'الزبون'),
              items: _customers
                  .map((customer) => DropdownMenuItem(
                        value: customer['customer_id'].toString(),
                        child: Text(
                          customer['full_name']?.toString() ?? '',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ))
                  .toList(),
              onChanged: _locked || _loading
                  ? null
                  : (value) {
                      if (value == null) return;
                      setState(() {
                        _customerId = value;
                        _confirmCredit = false;
                        _confirmedCreditFingerprint = null;
                      });
                      _loadInvoices(value);
                    },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text('وسائل الاستلام',
                      style: theme.textTheme.titleMedium),
                ),
                IconButton(
                  onPressed: _locked
                      ? null
                      : () => setState(() {
                            _lines.add(_ReceiptLine());
                            _confirmCredit = false;
                            _confirmedCreditFingerprint = null;
                          }),
                  icon: const Icon(Icons.add_circle_outline),
                  tooltip: 'إضافة وسيلة',
                ),
              ],
            ),
            ..._lines.asMap().entries.map((entry) {
              final index = entry.key;
              final line = entry.value;
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: DropdownButtonFormField<String>(
                              initialValue: line.method,
                              isExpanded: true,
                              decoration:
                                  const InputDecoration(labelText: 'الصندوق'),
                              items: const [
                                DropdownMenuItem(
                                    value: 'cash_usd', child: Text('نقدي USD')),
                                DropdownMenuItem(
                                    value: 'cash_syp', child: Text('نقدي SYP')),
                                DropdownMenuItem(
                                    value: 'sham_cash_usd',
                                    child: Text('شام كاش USD')),
                                DropdownMenuItem(
                                    value: 'sham_cash_syp',
                                    child: Text('شام كاش SYP')),
                              ],
                              onChanged: _locked
                                  ? null
                                  : (value) => setState(() {
                                        line.method = value ?? line.method;
                                        _confirmCredit = false;
                                        _confirmedCreditFingerprint = null;
                                      }),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: line.amount,
                              enabled: !_locked,
                              inputFormatters: const [
                                ThousandsSeparatorInputFormatter(),
                              ],
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              decoration: InputDecoration(
                                  labelText: 'المبلغ ${line.currency}'),
                              onChanged: (_) => setState(() {
                                _confirmCredit = false;
                                _confirmedCreditFingerprint = null;
                              }),
                            ),
                          ),
                          IconButton(
                            onPressed: _locked || _lines.length == 1
                                ? null
                                : () => setState(() {
                                      _lines.removeAt(index);
                                      line.dispose();
                                      _confirmCredit = false;
                                      _confirmedCreditFingerprint = null;
                                    }),
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                        ],
                      ),
                      if (line.currency == 'SYP')
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: line.equivalent,
                                enabled: !_locked,
                                inputFormatters: const [
                                  ThousandsSeparatorInputFormatter(),
                                ],
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                decoration: const InputDecoration(
                                    labelText: 'المقابل USD'),
                                onChanged: (_) => setState(() {
                                  _confirmCredit = false;
                                  _confirmedCreditFingerprint = null;
                                }),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: line.rate,
                                enabled: !_locked,
                                inputFormatters: const [
                                  ThousandsSeparatorInputFormatter(),
                                ],
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                decoration: const InputDecoration(
                                    labelText: 'ل.س لكل USD'),
                                onChanged: (_) => setState(() {
                                  _confirmCredit = false;
                                  _confirmedCreditFingerprint = null;
                                }),
                              ),
                            ),
                          ],
                        ),
                      TextField(
                          controller: line.reference,
                          enabled: !_locked,
                          decoration:
                              const InputDecoration(labelText: 'مرجع اختياري')),
                      TextField(
                          controller: line.note,
                          enabled: !_locked,
                          decoration: const InputDecoration(
                              labelText: 'ملاحظة اختياري')),
                    ],
                  ),
                ),
              );
            }),
            if (_customerId != null) ...[
              const SizedBox(height: 12),
              Text('تخصيص لفواتير مستحقة (اختياري)',
                  style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              const Text('التخصيص لا ينشئ قبضًا جديدًا ولا يغير رصيد الصندوق.'),
              if (_loadingInvoices)
                const LinearProgressIndicator()
              else if (_invoiceLoadError != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    children: [
                      Text(
                        'تعذر تحميل فواتير الزبون: $_invoiceLoadError',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed:
                            _customerId == null || _loadingInvoices || _locked
                                ? null
                                : () => _loadInvoices(_customerId!),
                        icon: const Icon(Icons.refresh),
                        label: const Text('إعادة المحاولة'),
                      ),
                    ],
                  ),
                )
              else if (_invoices.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'لا توجد فواتير مرحلة عليها مبلغ مستحق لهذا الزبون.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ..._invoices.map((invoice) {
                final id = invoice['invoice_id'].toString();
                return Card(
                  child: ListTile(
                    title: Text(id),
                    subtitle: Text(
                      'المتبقي ${invoice['balance_due_usd']} USD · '
                      '${invoice['invoice_date'] ?? ''}',
                    ),
                    trailing: SizedBox(
                      width: 110,
                      child: TextField(
                        controller: _allocations[id],
                        enabled: !_locked && !_loadingInvoices,
                        inputFormatters: const [
                          ThousandsSeparatorInputFormatter(),
                        ],
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration:
                            const InputDecoration(labelText: 'تخصيص USD'),
                        onChanged: (_) => setState(() {
                          _confirmCredit = false;
                          _confirmedCreditFingerprint = null;
                        }),
                      ),
                    ),
                  ),
                );
              }),
            ],
            if (_totalUnits - _allocationUnits > BigInt.zero)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _confirmCredit &&
                    _confirmedCreditFingerprint == _creditFingerprint(),
                onChanged: _locked
                    ? null
                    : (value) => setState(() {
                          _confirmCredit = value;
                          _confirmedCreditFingerprint =
                              value ? _creditFingerprint() : null;
                        }),
                title: const Text('اعتماد غير المخصص رصيدًا دائنًا'),
                subtitle: Text(
                  '${_formatUnits(_totalUnits - _allocationUnits)} USD',
                ),
              ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'مكافئ السند: ${_formatUnits(_totalUnits)} USD\n'
                  'المخصص للفواتير: ${_formatUnits(_allocationUnits)} USD\n'
                  'رصيد دائن غير مخصص: ${_formatUnits(_totalUnits > _allocationUnits ? _totalUnits - _allocationUnits : BigInt.zero)} USD',
                ),
              ),
            ),
            if (_receiptDraft.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _receiptDraft.error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            if (_allocationDraft.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _allocationDraft.error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(_error!,
                    style: TextStyle(color: theme.colorScheme.error)),
              ),
            if ((_usdDecimals == null ||
                    _sypDecimals == null ||
                    _sessionChanged) &&
                !_loading &&
                !_manualReview)
              OutlinedButton(
                onPressed: _loadCustomers,
                child: const Text('إعادة تحميل البيانات'),
              ),
            FilledButton.icon(
              onPressed: _saving ||
                      _loadingInvoices ||
                      (_pendingPayload == null && _invoiceLoadError != null) ||
                      _manualReview ||
                      _usdDecimals == null ||
                      _sypDecimals == null
                  ? null
                  : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save_outlined),
              label: Text(
                _saving
                    ? 'جارٍ حفظ السند...'
                    : _manualReview
                        ? 'السند يحتاج إلى مراجعة'
                        : _pendingPayload == null
                            ? 'حفظ سند القبض'
                            : 'إعادة محاولة الحفظ',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReceiptLinesDraft {
  final List<Map<String, dynamic>> lines;
  final BigInt totalUnits;
  final String? error;

  const _ReceiptLinesDraft({
    required this.lines,
    required this.totalUnits,
    this.error,
  });

  bool get isValid => error == null;
}

class _ReceiptAllocationsDraft {
  final List<Map<String, dynamic>> allocations;
  final BigInt totalUnits;
  final String? error;

  const _ReceiptAllocationsDraft({
    required this.allocations,
    required this.totalUnits,
    this.error,
  });

  bool get isValid => error == null;
}

class _ReceiptAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _ReceiptAppBar();

  @override
  Widget build(BuildContext context) =>
      AppBar(title: const Text('سند قبض من زبون'));

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);
}

class _ReceiptLine {
  String method = 'cash_usd';
  final amount = TextEditingController();
  final equivalent = TextEditingController();
  final rate = TextEditingController();
  final reference = TextEditingController();
  final note = TextEditingController();

  String get currency => method.endsWith('_syp') ? 'SYP' : 'USD';

  void dispose() {
    amount.dispose();
    equivalent.dispose();
    rate.dispose();
    reference.dispose();
    note.dispose();
  }
}
