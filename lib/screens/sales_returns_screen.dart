import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/api_service.dart';
import '../services/invoice_print_format.dart';
import '../services/sales_invoice_pdf.dart';
import '../utils/entity_ids.dart';
import '../utils/app_toast.dart';
import '../utils/number_utils.dart';
import '../utils/permissions.dart';
import '../utils/recoverable_write_queue.dart';
import 'invoice_html_preview.dart';
import 'sales_return_detail_screen.dart';

String _text(dynamic value) => value == null ? '' : value.toString();

bool _sameExchangeRate(double first, double second) =>
    (first - second).abs() <= math.max(first.abs(), second.abs()) * 1e-12;

class SalesReturnsScreen extends StatefulWidget {
  const SalesReturnsScreen({super.key});

  @override
  State<SalesReturnsScreen> createState() => _SalesReturnsScreenState();
}

class _SalesReturnsScreenState extends State<SalesReturnsScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _returns = const [];
  List<Map<String, dynamic>> _unappliedReceipts = const [];
  String _search = '';
  String _statusFilter = 'all';
  final Map<String, Map<String, dynamic>> _pendingApprovalRequests = {};
  final Set<String> _approvingReturns = {};
  final RecoverableWriteQueue _approvalRequestWrites = RecoverableWriteQueue();
  bool _approvalRequestsLoaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  List<Map<String, dynamic>> get _visibleReturns {
    final query = _search.trim().toLowerCase();
    return _returns.where((entry) {
      final header = entry['header'] as Map? ?? const {};
      if (_statusFilter != 'all' && _text(header['status']) != _statusFilter) {
        return false;
      }
      if (query.isEmpty) return true;
      return [
        header['return_id'],
        header['customer_name'],
        header['invoice_number'],
        header['original_invoice_id'],
        header['original_order_id'],
      ].map(_text).join(' ').toLowerCase().contains(query);
    }).toList();
  }

  Future<void> _openDetail(Map<String, dynamic> entry) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => SalesReturnDetailScreen(entry: entry),
      ),
    );
    if (changed == true && mounted) await _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _loadPendingApprovalRequests();
      final response = await ApiService().sales.getSalesReturns();
      final values = response['returns'];
      final receipts = response['unapplied_receipts'];
      if (values is! List || receipts is! List) {
        throw const FormatException('قائمة المرتجعات غير صالحة');
      }
      if (!mounted) return;
      setState(() {
        _returns = values
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
        _unappliedReceipts = receipts
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'تعذر تحميل المرتجعات: $error';
        _loading = false;
      });
    }
  }

  String get _approvalRequestsStorageKey {
    final user = ApiService().currentUser;
    final userId = (user?['user_id'] ?? user?['username'])?.toString().trim();
    if (userId == null || userId.isEmpty) {
      throw StateError('لا يمكن تحديد المستخدم لحفظ طلبات اعتماد المرتجعات');
    }
    return 'sales_return_pending_approvals_v1_'
        '${base64Url.encode(utf8.encode(userId))}';
  }

  Future<void> _loadPendingApprovalRequests() async {
    if (_approvalRequestsLoaded) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_approvalRequestsStorageKey);
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException(
            'طلبات اعتماد المرتجعات المحفوظة غير صالحة');
      }
      for (final entry in decoded.entries) {
        final value = entry.value;
        if (value is! Map ||
            value['client_request_id'] is! String ||
            (value['client_request_id'] as String).isEmpty ||
            value['allocations'] is! List) {
          throw const FormatException('حمولة اعتماد مرتجع محفوظة غير صالحة');
        }
        final request = Map<String, dynamic>.from(value);
        request['allocations'] = (value['allocations'] as List)
            .map((allocation) => Map<String, dynamic>.from(allocation as Map))
            .toList();
        _pendingApprovalRequests[entry.key.toString()] = request;
      }
    }
    _approvalRequestsLoaded = true;
  }

  Future<void> _savePendingApprovalRequests() async {
    await _approvalRequestWrites.enqueue(() async {
      final prefs = await SharedPreferences.getInstance();
      final key = _approvalRequestsStorageKey;
      if (_pendingApprovalRequests.isEmpty) {
        final removed = await prefs.remove(key);
        if (!removed) {
          throw StateError('تعذر إزالة طلبات اعتماد المرتجعات المحلية');
        }
      } else {
        final saved = await prefs.setString(
          key,
          jsonEncode(_pendingApprovalRequests),
        );
        if (!saved) {
          throw StateError('تعذر حفظ طلبات اعتماد المرتجعات محليًا');
        }
      }
    });
  }

  Future<void> _approveReturnRequest(
    String returnId, {
    List<Map<String, dynamic>>? allocations,
    String reason = '',
    required String failureMessage,
  }) async {
    if (!_approvingReturns.add(returnId)) return;
    try {
      await _loadPendingApprovalRequests();
      var request = _pendingApprovalRequests[returnId];
      if (request == null) {
        if (allocations == null) {
          throw StateError('لا يوجد طلب محفوظ لإعادة إرساله');
        }
        request = {
          'client_request_id': ClientRequestId.create(),
          'allocations': allocations,
          'reason': reason,
        };
        _pendingApprovalRequests[returnId] = request;
      }
      await _savePendingApprovalRequests();
      final requestAllocations = (request['allocations'] as List)
          .map((allocation) => Map<String, dynamic>.from(allocation as Map))
          .toList();
      await ApiService().sales.approveSalesReturn(
            returnId: returnId,
            allocations: requestAllocations,
            clientRequestId: request['client_request_id'] as String,
            reason: request['reason']?.toString() ?? '',
          );
      _pendingApprovalRequests.remove(returnId);
      try {
        await _savePendingApprovalRequests();
      } catch (_) {
        _pendingApprovalRequests[returnId] = request;
        rethrow;
      }
      if (mounted) await _load();
    } on ApiException catch (error) {
      var message = error.toString();
      if (!error.retryable && !error.transportFailure) {
        final request = _pendingApprovalRequests.remove(returnId);
        if (request != null) {
          try {
            await _savePendingApprovalRequests();
          } catch (clearError) {
            _pendingApprovalRequests[returnId] = request;
            message = '$message. تعذر إزالة طلب الإعادة المحلي: $clearError';
          }
        }
      }
      if (mounted) {
        AppToast.show(context, '$failureMessage: $message', isError: true);
      }
    } catch (error) {
      if (mounted) {
        AppToast.show(context, '$failureMessage: $error', isError: true);
      }
    } finally {
      _approvingReturns.remove(returnId);
    }
  }

  Future<void> _startReturnCreation() async {
    try {
      final response = await ApiService().sales.getSalesReturnSources();
      final values = response['sources'];
      if (values is! List) {
        throw const FormatException('قائمة مصادر المرتجعات غير صالحة');
      }
      final invoices = values
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      if (!mounted) return;
      if (invoices.isEmpty) {
        AppToast.show(
            context, 'لا توجد طلبات مرحلة أو فواتير مبيعات يمكن إرجاعها');
        return;
      }
      final invoice = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => _SalesReturnInvoicePickerDialog(invoices: invoices),
      );
      if (invoice == null || !mounted) return;
      final items = (invoice['items'] as List)
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      if (items.isEmpty) {
        AppToast.show(context, 'الفاتورة المحددة لا تحتوي على بنود');
        return;
      }
      final created = await showDialog<bool>(
        context: context,
        builder: (_) => SalesReturnCreateDialog(
          invoice: invoice,
          items: items,
        ),
      );
      if (!mounted) return;
      if (created == true) {
        await _load();
        if (!mounted) return;
        AppToast.show(context, 'تم إنشاء فاتورة المرتجع وإرسالها للاعتماد');
      }
    } catch (error) {
      if (!mounted) return;
      AppToast.show(context, 'تعذر بدء إنشاء فاتورة المرتجع: $error',
          isError: true);
    }
  }

  Future<void> _settleAgainstInvoice(
    Map<String, dynamic> header, {
    String allocationType = 'invoice_credit',
  }) async {
    final amount = double.tryParse('${header['net_total'] ?? ''}');
    final returnId = (header['return_id'] ?? '').toString();
    if (amount == null || amount < 0 || returnId.isEmpty) return;
    if (_pendingApprovalRequests.containsKey(returnId)) {
      await _approveReturnRequest(
        returnId,
        failureMessage: 'تعذر اعتماد/تسوية المرتجع',
      );
      return;
    }
    try {
      final allocations = <Map<String, dynamic>>[];
      final effectiveAllocationType =
          (header['original_order_id'] ?? '').toString().isNotEmpty &&
                  allocationType == 'invoice_credit'
              ? 'customer_credit'
              : allocationType;
      if (amount > 0 && effectiveAllocationType == 'invoice_credit') {
        final due = await _originalInvoiceDue(header);
        final invoiceCredit = amount < due ? amount : due;
        if (invoiceCredit > 0) {
          allocations.add({
            'allocation_type': 'invoice_credit',
            'amount_usd': invoiceCredit,
          });
        }
        final remaining = amount - invoiceCredit;
        if (remaining > 0.0000001) {
          allocations.add({
            'allocation_type': 'customer_credit',
            'amount_usd': remaining,
          });
        }
      } else if (amount > 0) {
        allocations.add({
          'allocation_type': effectiveAllocationType,
          'amount_usd': amount,
        });
      }
      await _approveReturnRequest(
        returnId,
        allocations: allocations,
        failureMessage: 'تعذر اعتماد/تسوية المرتجع',
      );
    } catch (error) {
      if (!mounted) return;
      AppToast.show(context, 'تعذر اعتماد/تسوية المرتجع: $error',
          isError: true);
    }
  }

  Future<double> _originalInvoiceDue(Map<String, dynamic> header) async {
    final customerId = (header['customer_id'] ?? '').toString();
    final orderId = (header['original_order_id'] ?? '').toString();
    if (orderId.isNotEmpty) {
      final response = await ApiService().sales.getSalesReturnSources();
      final rows = response['sources'];
      if (rows is! List) {
        throw const FormatException('قائمة مصادر المرتجعات غير صالحة');
      }
      for (final row in rows.whereType<Map>()) {
        if (row['source_type'] == 'order' &&
            row['source_id']?.toString() == orderId) {
          final due = double.tryParse('${row['balance_due_usd'] ?? 0}') ?? 0;
          return due.isFinite && due > 0 ? due : 0;
        }
      }
      return 0;
    }
    final invoiceId = (header['original_invoice_id'] ?? '').toString();
    if (customerId.isEmpty || invoiceId.isEmpty) return 0;
    final response = await ApiService()
        .sales
        .getAllInvoices(customerId: customerId, status: 'posted');
    final rows = response['invoices'];
    if (rows is! List) {
      throw const FormatException('قائمة الفواتير غير صالحة');
    }
    for (final row in rows.whereType<Map>()) {
      if (row['invoice_id']?.toString() == invoiceId) {
        final due = double.tryParse('${row['balance_due_usd'] ?? 0}') ?? 0;
        return due.isFinite && due > 0 ? due : 0;
      }
    }
    return 0;
  }

  Future<void> _refundCash(Map<String, dynamic> header) async {
    final amount = double.tryParse('${header['net_total'] ?? ''}');
    final returnId = (header['return_id'] ?? '').toString();
    if (amount == null || amount <= 0 || returnId.isEmpty) return;
    if (_pendingApprovalRequests.containsKey(returnId)) {
      await _approveReturnRequest(
        returnId,
        failureMessage: 'تعذر صرف المرتجع',
      );
      return;
    }
    try {
      final due = await _originalInvoiceDue(header);
      final invoiceCredit = amount < due ? amount : due;
      final refundUsd = amount - invoiceCredit;
      if (refundUsd <= 0.0000001) {
        await _settleAgainstInvoice(header);
        return;
      }
      final configuration = await ApiService().sales.getConfiguration();
      final configuredRate =
          double.tryParse('${configuration['rate_syp_per_usd'] ?? ''}') ?? 0;
      final usdDecimals =
          int.tryParse('${configuration['usd_decimals'] ?? ''}') ?? 2;
      final sypDecimals =
          int.tryParse('${configuration['syp_decimals'] ?? ''}') ?? 0;
      if (!mounted) return;
      var method = 'cash_usd';
      final rateController = TextEditingController(
        text: configuredRate > 0 ? configuredRate.toString() : '',
      );
      final referenceController = TextEditingController();
      final selection = await showDialog<Map<String, String>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: const Text('رد قيمة المرتجع نقدًا'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'يُخصم أولًا من الدين القائم: '
                    '${invoiceCredit.toStringAsFixed(usdDecimals)} USD. '
                    'المتبقي للصرف: ${refundUsd.toStringAsFixed(usdDecimals)} USD.',
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'المبلغ الفعلي المقرب يُسجل في الصندوق بعملته، بينما '
                    'يبقى المقابل بالدولار مرجع تسوية المرتجع؛ يتحقق الخادم '
                    'من توافقهما ويحسب سعر الصرف الفعلي.',
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: method,
                    decoration: const InputDecoration(labelText: 'وسيلة الصرف'),
                    items: const [
                      DropdownMenuItem(
                          value: 'cash_usd', child: Text('نقدي USD')),
                      DropdownMenuItem(
                          value: 'cash_syp', child: Text('نقدي SYP')),
                      DropdownMenuItem(
                          value: 'sham_cash_usd', child: Text('شام كاش USD')),
                      DropdownMenuItem(
                          value: 'sham_cash_syp', child: Text('شام كاش SYP')),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => method = value);
                      }
                    },
                  ),
                  if (method.endsWith('_syp'))
                    TextField(
                      controller: rateController,
                      inputFormatters: const [
                        ThousandsSeparatorInputFormatter(),
                      ],
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setDialogState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'سعر الصرف المطبق (ل.س لكل USD)',
                      ),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    method.endsWith('_syp')
                        ? 'مبلغ الصرف المتوقع: '
                            '${((tryParseFormattedNumber(rateController.text) ?? 0) * refundUsd).toStringAsFixed(sypDecimals)} SYP'
                        : 'مبلغ الصرف: '
                            '${refundUsd.toStringAsFixed(usdDecimals)} USD',
                  ),
                  TextField(
                    controller: referenceController,
                    decoration: const InputDecoration(
                      labelText: 'مرجع الصرف/السند (اختياري)',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () {
                  final rate = method.endsWith('_syp')
                      ? tryParseFormattedNumber(rateController.text.trim())
                      : 1.0;
                  if (rate == null || rate <= 0) {
                    AppToast.show(dialogContext, 'أدخل سعر صرف صالحًا');
                    return;
                  }
                  Navigator.pop(dialogContext, {
                    'method': method,
                    'rate': rate.toString(),
                    'reference': referenceController.text.trim(),
                  });
                },
                child: const Text('تأكيد الصرف'),
              ),
            ],
          ),
        ),
      );
      rateController.dispose();
      referenceController.dispose();
      if (selection == null) return;
      final selectedMethod = selection['method']!;
      final rate = double.parse(selection['rate']!);
      final currency = selectedMethod.endsWith('_syp') ? 'SYP' : 'USD';
      final cashAmount = currency == 'SYP'
          ? (refundUsd * rate).toStringAsFixed(sypDecimals)
          : refundUsd.toStringAsFixed(usdDecimals);
      final allocations = <Map<String, dynamic>>[];
      if (invoiceCredit > 0) {
        allocations.add({
          'allocation_type':
              (header['original_order_id'] ?? '').toString().isNotEmpty
                  ? 'customer_credit'
                  : 'invoice_credit',
          'amount_usd': invoiceCredit,
        });
      }
      allocations.add({
        'allocation_type': 'cash_refund',
        'method': selectedMethod,
        'amount': double.parse(cashAmount),
        'amount_usd': refundUsd,
        'equivalent_usd': refundUsd,
        if (currency == 'SYP') 'exchange_rate': rate,
        'exchange_source': currency != 'SYP'
            ? 'payment_currency'
            : configuredRate > 0 && _sameExchangeRate(rate, configuredRate)
                ? 'sales_configuration'
                : 'manual',
        'reference': selection['reference'],
      });
      await _approveReturnRequest(
        returnId,
        allocations: allocations,
        reason: selection['reference']!.isEmpty
            ? 'رد نقدي للمرتجع $returnId'
            : 'رد نقدي؛ مرجع ${selection['reference']}',
        failureMessage: 'تعذر صرف المرتجع',
      );
    } catch (error) {
      if (!mounted) return;
      AppToast.show(context, 'تعذر صرف المرتجع: $error', isError: true);
    }
  }

  Future<void> _reject(Map<String, dynamic> header) async {
    final reasonController = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('رفض المرتجع'),
        content: TextField(
          controller: reasonController,
          decoration: const InputDecoration(labelText: 'سبب الرفض'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إلغاء')),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, reasonController.text.trim()),
            child: const Text('رفض'),
          ),
        ],
      ),
    );
    reasonController.dispose();
    if (reason == null || reason.isEmpty) return;
    try {
      await ApiService().sales.rejectSalesReturn(
            returnId: (header['return_id'] ?? '').toString(),
            reason: reason,
          );
      await _load();
    } catch (error) {
      if (!mounted) return;
      AppToast.show(context, 'تعذر رفض المرتجع: $error', isError: true);
    }
  }

  Future<void> _applyCustomerCredit(
    Map<String, dynamic> header, {
    bool fromReceipt = false,
  }) async {
    final available = double.tryParse(
          '${header[fromReceipt ? 'available_credit_usd' : 'available_customer_credit_usd'] ?? 0}',
        ) ??
        0;
    final sourceId =
        (header[fromReceipt ? 'receipt_id' : 'return_id'] ?? '').toString();
    final customerId = (header['customer_id'] ?? '').toString();
    if (available <= 0 || sourceId.isEmpty || customerId.isEmpty) return;
    try {
      final response = await ApiService()
          .sales
          .getAllInvoices(customerId: customerId, status: 'posted');
      final rawInvoices = response['invoices'];
      if (rawInvoices is! List) {
        throw const FormatException('قائمة الفواتير غير صالحة');
      }
      final invoices = rawInvoices
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .where((row) =>
              (double.tryParse('${row['balance_due_usd'] ?? 0}') ?? 0) > 0)
          .toList();
      if (!mounted) return;
      if (invoices.isEmpty) {
        AppToast.show(context, 'لا توجد فواتير مستحقة لهذا الزبون');
        return;
      }
      var selectedInvoiceId = (invoices.first['invoice_id'] ?? '').toString();
      final initialDue =
          double.tryParse('${invoices.first['balance_due_usd'] ?? 0}') ?? 0;
      final amountController = TextEditingController(
        text: (available < initialDue ? available : initialDue)
            .toStringAsFixed(2),
      );
      final reasonController = TextEditingController();
      final selection = await showDialog<Map<String, String>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: const Text('تخصيص الرصيد الدائن'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'الرصيد المتاح ${fromReceipt ? 'من السند' : 'من المرتجع'}: '
                      '$available USD',
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: selectedInvoiceId,
                      decoration: const InputDecoration(labelText: 'الفاتورة'),
                      items: invoices.map((invoice) {
                        final due = invoice['balance_due_usd'] ?? 0;
                        return DropdownMenuItem(
                          value: (invoice['invoice_id'] ?? '').toString(),
                          child: Text(
                            '${invoice['invoice_number'] ?? invoice['invoice_id']} · المستحق $due USD',
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }).toList(),
                      onChanged: (value) {
                        if (value == null) return;
                        setDialogState(() => selectedInvoiceId = value);
                      },
                    ),
                    TextField(
                      controller: amountController,
                      inputFormatters: const [
                        ThousandsSeparatorInputFormatter(),
                      ],
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration:
                          const InputDecoration(labelText: 'مبلغ التخصيص USD'),
                    ),
                    TextField(
                      controller: reasonController,
                      decoration:
                          const InputDecoration(labelText: 'سبب التخصيص *'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () {
                  final amount =
                      tryParseFormattedNumber(amountController.text.trim());
                  final invoice = invoices.firstWhere(
                    (row) => row['invoice_id'].toString() == selectedInvoiceId,
                  );
                  final due =
                      double.tryParse('${invoice['balance_due_usd'] ?? 0}') ??
                          0;
                  if (amount == null ||
                      amount <= 0 ||
                      amount > available ||
                      amount > due ||
                      reasonController.text.trim().isEmpty) {
                    AppToast.show(context, 'تحقق من المبلغ وسبب التخصيص');
                    return;
                  }
                  Navigator.pop(dialogContext, {
                    'invoice_id': selectedInvoiceId,
                    'amount': amount.toString(),
                    'reason': reasonController.text.trim(),
                  });
                },
                child: const Text('تخصيص'),
              ),
            ],
          ),
        ),
      );
      amountController.dispose();
      reasonController.dispose();
      if (selection == null) return;
      if (!mounted) return;
      if (fromReceipt) {
        await ApiService().sales.allocateReceipt(
              receiptId: sourceId,
              invoiceId: selection['invoice_id']!,
              amountUsd: double.parse(selection['amount']!),
              reason: selection['reason']!,
              clientRequestId: ClientRequestId.create(),
            );
      } else {
        await ApiService().sales.applySalesReturnCredit(
              sourceReturnId: sourceId,
              invoiceId: selection['invoice_id']!,
              amountUsd: double.parse(selection['amount']!),
              reason: selection['reason']!,
              clientRequestId: ClientRequestId.create(),
            );
      }
      if (!mounted) return;
      await _load();
    } catch (error) {
      if (!mounted) return;
      AppToast.show(context, 'تعذر تخصيص الرصيد الدائن: $error', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('مرتجعات المبيعات'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _load,
            tooltip: 'تحديث',
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(96),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Column(
              children: [
                TextField(
                  onChanged: (value) => setState(() => _search = value),
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search),
                    hintText: 'بحث: الزبون أو رقم المرتجع أو الفاتورة',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final entry in const {
                        'all': 'الكل',
                        'pending_approval': 'بانتظار الاعتماد',
                        'settled': 'معتمد ومسوّى',
                        'rejected': 'مرفوض',
                      }.entries)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 6),
                          child: ChoiceChip(
                            label: Text(entry.value),
                            selected: _statusFilter == entry.key,
                            onSelected: (_) =>
                                setState(() => _statusFilter = entry.key),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      floatingActionButton: _loading || _error != null
          ? null
          : FloatingActionButton.extended(
              onPressed: _startReturnCreation,
              icon: const Icon(Icons.add),
              label: const Text('فاتورة مرتجع جديدة'),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!),
                      const SizedBox(height: 8),
                      OutlinedButton(
                          onPressed: _load,
                          child: const Text('إعادة المحاولة')),
                    ],
                  ),
                )
              : _returns.isEmpty && _unappliedReceipts.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.assignment_return_outlined,
                              size: 56,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'لا توجد مرتجعات مسجلة',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'ابدأ بإنشاء فاتورة مرتجع من فاتورة مبيعات مرحلة.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.all(12),
                        itemCount: (_statusFilter == 'all'
                                ? _unappliedReceipts.length
                                : 0) +
                            _visibleReturns.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final receiptCount = _statusFilter == 'all'
                              ? _unappliedReceipts.length
                              : 0;
                          if (index < receiptCount) {
                            final receipt = _unappliedReceipts[index];
                            final needsReview =
                                receipt['needs_manual_review'] == true;
                            return Card(
                              child: ListTile(
                                leading: const CircleAvatar(
                                  child: Icon(Icons.account_balance_wallet),
                                ),
                                title: Text(
                                  'رصيد دائن · ${receipt['customer_name'] ?? receipt['customer_id'] ?? ''}',
                                ),
                                subtitle: Text(
                                  'السند ${receipt['receipt_id'] ?? ''}'
                                  '${(receipt['source_invoice_ids'] as List? ?? const []).isEmpty ? '' : ' · من فاتورة ${(receipt['source_invoice_ids'] as List).join(', ')}'}'
                                  '\nالمتاح: ${receipt['available_credit_usd'] ?? 0} USD'
                                  '${needsReview ? '\nتحتاج الحركات إلى مراجعة مالية' : ''}',
                                ),
                                isThreeLine: true,
                                trailing: needsReview
                                    ? const Icon(Icons.warning_amber)
                                    : TextButton(
                                        onPressed: () => _applyCustomerCredit(
                                          receipt,
                                          fromReceipt: true,
                                        ),
                                        child: const Text('تخصيص'),
                                      ),
                              ),
                            );
                          }
                          final entry = _visibleReturns[index - receiptCount];
                          final header = Map<String, dynamic>.from(
                              entry['header'] as Map? ?? const {});
                          final items = entry['items'] as List? ?? const [];
                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Column(
                                children: [
                                  ListTile(
                                    onTap: () => _openDetail(entry),
                                    leading: const CircleAvatar(
                                      child: Icon(Icons.assignment_return),
                                    ),
                                    trailing: header['status'] == 'settled'
                                        ? IconButton(
                                            tooltip: 'معاينة فاتورة المرتجع',
                                            onPressed: () =>
                                                Navigator.of(context).push(
                                                    MaterialPageRoute<void>(
                                              builder: (_) =>
                                                  SalesReturnPdfScreen(
                                                      entry: entry),
                                            )),
                                            icon: const Icon(
                                                Icons.picture_as_pdf),
                                          )
                                        : null,
                                    title: Text(
                                      '${header['return_id'] ?? ''} · ${header['customer_name'] ?? ''}',
                                    ),
                                    subtitle: Text(
                                      '${(header['original_order_id'] ?? '').toString().isNotEmpty ? 'الطلب' : 'الفاتورة'} '
                                      '${header['invoice_number'] ?? header['original_order_id'] ?? header['original_invoice_id'] ?? ''}'
                                      ' · ${items.length} بند · ${header['status'] ?? ''}'
                                      '\nالصافي: ${header['net_total'] ?? 0} ${header['currency'] ?? 'USD'}',
                                    ),
                                    isThreeLine: true,
                                  ),
                                  if (header['status'] == 'settled' &&
                                      (double.tryParse(
                                                '${header['available_customer_credit_usd'] ?? 0}',
                                              ) ??
                                              0) >
                                          0)
                                    Align(
                                      alignment: AlignmentDirectional.centerEnd,
                                      child: TextButton.icon(
                                        onPressed: () =>
                                            _applyCustomerCredit(header),
                                        icon: const Icon(
                                            Icons.account_balance_wallet),
                                        label: Text(
                                          'تخصيص رصيد دائن '
                                          '${header['available_customer_credit_usd']} USD',
                                        ),
                                      ),
                                    ),
                                  if (header['status'] == 'pending_approval')
                                    Wrap(
                                      spacing: 8,
                                      children: [
                                        if ((double.tryParse(
                                                    '${header['net_total'] ?? ''}') ??
                                                0) <=
                                            0)
                                          TextButton.icon(
                                            onPressed: () =>
                                                _settleAgainstInvoice(header),
                                            icon: const Icon(Icons.check),
                                            label: const Text(
                                                'اعتماد دون مبلغ مستحق'),
                                          )
                                        else
                                          TextButton.icon(
                                            onPressed: () =>
                                                _settleAgainstInvoice(header),
                                            icon: const Icon(Icons.check),
                                            label: Text(
                                              (header['original_order_id'] ??
                                                          '')
                                                      .toString()
                                                      .isNotEmpty
                                                  ? 'اعتماد وخصم من رصيد الطلب'
                                                  : 'اعتماد وخصم من الفاتورة',
                                            ),
                                          ),
                                        if ((double.tryParse(
                                                    '${header['net_total'] ?? ''}') ??
                                                0) >
                                            0)
                                          TextButton.icon(
                                            onPressed: () =>
                                                _settleAgainstInvoice(
                                              header,
                                              allocationType: 'customer_credit',
                                            ),
                                            icon: const Icon(Icons
                                                .account_balance_wallet_outlined),
                                            label:
                                                const Text('تسجيل رصيد دائن'),
                                          ),
                                        if ((double.tryParse(
                                                    '${header['net_total'] ?? ''}') ??
                                                0) >
                                            0)
                                          TextButton.icon(
                                            onPressed: () =>
                                                _refundCash(header),
                                            icon: const Icon(Icons.payments),
                                            label: const Text('رد نقدي'),
                                          ),
                                        TextButton.icon(
                                          onPressed: () => _reject(header),
                                          icon: const Icon(Icons.close),
                                          label: const Text('رفض'),
                                        ),
                                      ],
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

class _SalesReturnInvoicePickerDialog extends StatefulWidget {
  const _SalesReturnInvoicePickerDialog({required this.invoices});

  final List<Map<String, dynamic>> invoices;

  @override
  State<_SalesReturnInvoicePickerDialog> createState() =>
      _SalesReturnInvoicePickerDialogState();
}

class _SalesReturnInvoicePickerDialogState
    extends State<_SalesReturnInvoicePickerDialog> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final normalizedQuery = _query.trim().toLowerCase();
    final invoices = widget.invoices.where((invoice) {
      if (normalizedQuery.isEmpty) return true;
      return [
        invoice['invoice_number'],
        invoice['invoice_id'],
        invoice['source_id'],
        invoice['customer_name'],
        invoice['buyer_name'],
        invoice['buyer_phone'],
      ].whereType<Object>().join(' ').toLowerCase().contains(normalizedQuery);
    }).toList();

    return AlertDialog(
      title: const Text('اختر مصدر المرتجع'),
      content: SizedBox(
        width: 560,
        height: 480,
        child: Column(
          children: [
            TextField(
              controller: _search,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'ابحث برقم الطلب أو الفاتورة أو اسم الزبون',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () {
                          _search.clear();
                          setState(() => _query = '');
                        },
                        icon: const Icon(Icons.clear),
                      ),
                border: const OutlineInputBorder(),
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: invoices.isEmpty
                  ? const Center(
                      child: Text('لا توجد مصادر مطابقة للبحث'),
                    )
                  : ListView.separated(
                      itemCount: invoices.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final invoice = invoices[index];
                        final invoiceNumber =
                            (invoice['invoice_number'] ?? '').toString();
                        final invoiceId = (invoice['source_id'] ??
                                invoice['invoice_id'] ??
                                '')
                            .toString();
                        final isOrder = invoice['source_type'] == 'order';
                        final customerName =
                            (invoice['customer_name'] ?? '').toString();
                        final date = (invoice['source_date'] ??
                                invoice['invoice_date'] ??
                                invoice['created_at'] ??
                                '')
                            .toString();
                        final dateLabel =
                            date.contains('T') ? date.split('T').first : date;
                        final items = invoice['items'] as List? ?? const [];
                        return ListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 4),
                          leading: const CircleAvatar(
                            child: Icon(Icons.receipt_long),
                          ),
                          title: Text(
                            '${isOrder ? 'طلب' : invoice['source_type'] == 'cash_sale' ? 'بيع نقدي' : 'فاتورة'} · '
                            '${invoiceNumber.isEmpty ? invoiceId : invoiceNumber}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '$customerName · $dateLabel'
                            '\n${items.length} بند · الصافي ${invoice['net_total'] ?? 0} USD',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.chevron_left),
                          onTap: () => Navigator.pop(context, invoice),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
      ],
    );
  }
}

class SalesReturnPdfScreen extends StatefulWidget {
  const SalesReturnPdfScreen({required this.entry, super.key});

  final Map<String, dynamic> entry;

  @override
  State<SalesReturnPdfScreen> createState() => _SalesReturnPdfScreenState();
}

class _SalesReturnPdfDocument {
  const _SalesReturnPdfDocument(this.bytes, this.previewHtml);

  final Uint8List bytes;
  final String previewHtml;
}

class _SalesReturnPdfScreenState extends State<SalesReturnPdfScreen> {
  late Future<_SalesReturnPdfDocument> _document;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _document = _generate();
  }

  void _retryGeneration() {
    setState(() {
      _document = _generate();
    });
  }

  Future<void> _export({required bool print}) async {
    setState(() => _exporting = true);
    try {
      final document = await _document;
      final bytes = document.bytes;
      final id = (widget.entry['header'] as Map?)?['return_id'] ?? '';
      final safeId = id
          .toString()
          .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final filename = 'invoice ${safeId.isEmpty ? 'invoice' : safeId}.pdf';
      if (print) {
        await Printing.layoutPdf(
            onLayout: (_) async => bytes,
            name: filename,
            format: PdfPageFormat.a4);
      } else {
        await Printing.sharePdf(bytes: bytes, filename: filename);
      }
    } catch (error, stack) {
      if (mounted) {
        AppToast.show(context, SalesInvoicePdf.friendlyError(error, stack),
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<_SalesReturnPdfDocument> _generate() async {
    final header =
        Map<String, dynamic>.from(widget.entry['header'] as Map? ?? const {});
    final items = (widget.entry['items'] as List? ?? const [])
        .whereType<Map>()
        .map((item) {
      final row = Map<String, dynamic>.from(item);
      return <String, dynamic>{
        ...row,
        'line_total': row['gross_amount'] ?? 0,
      };
    }).toList();
    if (items.isEmpty) throw StateError('بنود المرتجع غير متوفرة');
    final allocations = (widget.entry['allocations'] as List? ?? const [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    final settlement = allocations.isEmpty
        ? 'لا يوجد مبلغ مستحق بعد توزيع الحسم'
        : allocations.map((row) {
            final rate = row['exchange_rate'];
            final reference = (row['reference'] ?? '').toString().trim();
            return '${row['allocation_type'] ?? ''}: '
                '${InvoiceDecimal.parse(row['amount'] ?? row['amount_usd']).format(ceiling: true)} ${row['currency'] ?? 'USD'}'
                '${rate == null || rate == '' ? '' : ' · سعر الصرف ${InvoiceDecimal.parse(rate).format()}'}'
                '${reference.isEmpty ? '' : ' · المرجع $reference'}';
          }).join('، ');
    final sourceId =
        (header['original_order_id'] ?? header['original_invoice_id'] ?? '')
            .toString();
    final invoiceNumber = (header['invoice_number'] ?? sourceId).toString();
    final document = <String, dynamic>{
      'kind': 'sales_return',
      'status': 'posted',
      'invoice_id': header['return_id'],
      'invoice_number': header['return_id'],
      if (const {AppRole.admin, AppRole.manager, AppRole.accountant}.contains(
          PermissionHelper.fromString(
              ApiService().currentUser?['role']?.toString() ?? '')))
        'accounting_invoice_no': '$invoiceNumber ($sourceId)',
      'invoice_date': header['return_date'] ?? '',
      'customer_name': header['customer_name'] ?? '',
      'customer_phone': header['customer_phone'],
      'buyer_phone': header['buyer_phone'],
      'currency': header['currency'] ?? 'USD',
      'payment_method': settlement,
      'subtotal': header['subtotal'] ?? 0,
      'discount': header['discount_allocated'] ?? 0,
      'net_total': header['net_total'] ?? 0,
      'items': items,
    };
    final api = ApiService();
    final template = await api.invoiceTemplateStore.current();
    var currencyDecimals =
        SalesInvoicePdf.parseCurrencyDecimals(header['currency_decimals']);
    if (currencyDecimals == null) {
      try {
        final configuration = await api.sales.getConfiguration();
        currencyDecimals = SalesInvoicePdf.currencyDecimalsFromConfiguration(
          (header['currency'] ?? 'USD').toString(),
          configuration,
        );
      } catch (error, stack) {
        debugPrint(
          'Sales return PDF currency configuration unavailable; '
          'using 2 decimals: $error\n$stack',
        );
        currencyDecimals = 2;
      }
    }
    final includeAccountantNotes = const {
      AppRole.admin,
      AppRole.manager,
      AppRole.accountant
    }.contains(PermissionHelper.fromString(
        ApiService().currentUser?['role']?.toString() ?? ''));
    final previewHtml = await SalesInvoicePdf.prepareHtml(
      document,
      template: template.toMap(),
      logoBytes: template.logoBytes,
      currencyDecimals: currencyDecimals,
      includeAccountantNotes: includeAccountantNotes,
    );
    final bytes = await SalesInvoicePdf.buildFromHtml(previewHtml);
    return _SalesReturnPdfDocument(bytes, previewHtml);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('فاتورة المرتجع PDF')),
        body: FutureBuilder<_SalesReturnPdfDocument>(
          future: _document,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        SalesInvoicePdf.friendlyError(
                          snapshot.error!,
                          snapshot.stackTrace,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton.icon(
                        onPressed: _retryGeneration,
                        icon: const Icon(Icons.refresh),
                        label: const Text('إعادة المحاولة'),
                      ),
                    ],
                  ),
                ),
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            return Column(children: [
              Expanded(
                child: buildInvoiceHtmlPreview(snapshot.data!.previewHtml),
              ),
              Wrap(spacing: 12, children: [
                TextButton.icon(
                  onPressed: _exporting ? null : () => _export(print: true),
                  icon: const Icon(Icons.print),
                  label: const Text('طباعة'),
                ),
                TextButton.icon(
                  onPressed: _exporting ? null : () => _export(print: false),
                  icon: const Icon(Icons.share),
                  label: const Text('مشاركة PDF'),
                ),
              ]),
            ]);
          },
        ),
      );
}

class SalesReturnCreateDialog extends StatefulWidget {
  const SalesReturnCreateDialog({
    required this.invoice,
    required this.items,
    this.existingReturn,
    super.key,
  });

  final Map<String, dynamic> invoice;
  final List<Map<String, dynamic>> items;
  final Map<String, dynamic>? existingReturn;

  @override
  State<SalesReturnCreateDialog> createState() =>
      _SalesReturnCreateDialogState();
}

class _SalesReturnCreateDialogState extends State<SalesReturnCreateDialog> {
  final _reason = TextEditingController();
  final _note = TextEditingController();
  final Map<String, TextEditingController> _quantities = {};
  final Map<String, String> _dispositions = {};
  final Map<String, double> _returnedByItem = {};
  bool _loadingPriorReturns = true;
  String? _priorReturnsError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final header = widget.existingReturn?['header'] as Map? ?? const {};
    _reason.text = _text(header['reason']);
    _note.text = _text(header['note']);
    _loadPriorReturns();
  }

  Future<void> _loadPriorReturns() async {
    try {
      final invoiceId =
          (widget.invoice['source_id'] ?? widget.invoice['invoice_id'] ?? '')
              .toString();
      final sourceType =
          (widget.invoice['source_type'] ?? 'sales_invoice').toString();
      final response =
          await ApiService().sales.getSalesReturns(query: invoiceId);
      final rows = response['returns'];
      if (rows is! List) {
        throw const FormatException('قائمة المرتجعات غير صالحة');
      }
      for (final entry in rows.whereType<Map>()) {
        final header =
            Map<String, dynamic>.from(entry['header'] as Map? ?? const {});
        if (header['return_id']?.toString() ==
            (widget.existingReturn?['header'] as Map?)?['return_id']
                ?.toString()) {
          continue;
        }
        final sameSource = sourceType == 'order'
            ? header['original_order_id']?.toString() == invoiceId
            : header['original_invoice_id']?.toString() == invoiceId;
        if (!sameSource ||
            ['rejected', 'cancelled'].contains(header['status'])) {
          continue;
        }
        for (final rawItem
            in (entry['items'] as List? ?? const []).whereType<Map>()) {
          final item = Map<String, dynamic>.from(rawItem);
          final key = (item['original_item_id'] ?? '').toString();
          _returnedByItem[key] = (_returnedByItem[key] ?? 0) +
              (double.tryParse('${item['quantity']}') ?? 0);
        }
      }
      if (mounted) setState(() => _loadingPriorReturns = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _priorReturnsError = 'تعذر التحقق من المرتجعات السابقة: $error';
        _loadingPriorReturns = false;
      });
    }
  }

  @override
  void dispose() {
    _reason.dispose();
    _note.dispose();
    for (final controller in _quantities.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final reason = _reason.text.trim();
    final selected = <Map<String, dynamic>>[];
    for (final item in widget.items) {
      final id = (item['item_id'] ?? '').toString();
      final quantity =
          tryParseFormattedNumber(_quantities[id]?.text.trim() ?? '') ?? 0;
      if (quantity > 0) {
        final sold = double.tryParse('${item['quantity']}') ?? 0;
        final remaining = sold - (_returnedByItem[id] ?? 0);
        if (quantity - remaining > 0.000001) {
          AppToast.show(context,
              'كمية ${item['name_snapshot'] ?? id} تتجاوز المتبقي $remaining');
          return;
        }
        selected.add({
          'original_item_id': id,
          'quantity': quantity,
          'disposition': _dispositions[id] ?? 'inspection',
        });
      }
    }
    if (reason.isEmpty || selected.isEmpty) {
      AppToast.show(context, 'أدخل سبب الإرجاع وكمية لبند واحد على الأقل');
      return;
    }
    setState(() => _saving = true);
    try {
      final existing = widget.existingReturn;
      if (existing == null) {
        await ApiService().sales.createSalesReturn(
              sourceId: (widget.invoice['source_id'] ??
                      widget.invoice['invoice_id'] ??
                      '')
                  .toString(),
              sourceType:
                  (widget.invoice['source_type'] ?? 'sales_invoice').toString(),
              reason: reason,
              note: _note.text.trim(),
              items: selected,
              clientRequestId: ClientRequestId.create(),
            );
      } else {
        final header = existing['header'] as Map? ?? const {};
        await ApiService().sales.updateSalesReturn(
              returnId: _text(header['return_id']),
              expectedUpdatedAt: _text(header['updated_at']),
              reason: reason,
              note: _note.text.trim(),
              items: selected,
            );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      AppToast.show(
        context,
        'تعذر ${widget.existingReturn == null ? 'إنشاء' : 'حفظ تعديلات'} المرتجع: $error',
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title:
          Text(widget.existingReturn == null ? 'إنشاء مرتجع' : 'تعديل المرتجع'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_loadingPriorReturns) const LinearProgressIndicator(),
              if (_priorReturnsError != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    _priorReturnsError!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              for (final item in widget.items)
                Builder(builder: (context) {
                  final id = (item['item_id'] ?? '').toString();
                  final controller = _quantities.putIfAbsent(id, () {
                    final previous = _existingItemFor(id);
                    return TextEditingController(
                      text: previous.isEmpty ? '' : _text(previous['quantity']),
                    );
                  });
                  _dispositions.putIfAbsent(id, () {
                    final previous = _existingItemFor(id);
                    return _text(previous['disposition']).isEmpty
                        ? 'inspection'
                        : _text(previous['disposition']);
                  });
                  final sold = double.tryParse('${item['quantity']}') ?? 0;
                  final returned = _returnedByItem[id] ?? 0;
                  final remaining = sold - returned;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${item['name_snapshot'] ?? item['code'] ?? ''} · '
                            '${item['unit'] ?? ''} · المباع $sold · المرتجع $returned · المتبقي $remaining'),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: controller,
                                inputFormatters: const [
                                  ThousandsSeparatorInputFormatter(),
                                ],
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                decoration: const InputDecoration(
                                    labelText: 'الكمية المرتجعة'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: _dispositions[id],
                                decoration: const InputDecoration(
                                    labelText: 'حالة البضاعة'),
                                items: const [
                                  DropdownMenuItem(
                                      value: 'inspection',
                                      child: Text('قيد الفحص')),
                                  DropdownMenuItem(
                                      value: 'restock',
                                      child: Text('إعادة للمخزون')),
                                  DropdownMenuItem(
                                      value: 'damaged', child: Text('تالفة')),
                                ],
                                onChanged: _saving
                                    ? null
                                    : (value) {
                                        if (value != null) {
                                          setState(
                                            () => _dispositions[id] = value,
                                          );
                                        }
                                      },
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                }),
              TextField(
                controller: _reason,
                decoration: const InputDecoration(labelText: 'سبب الإرجاع *'),
              ),
              TextField(
                controller: _note,
                decoration: const InputDecoration(labelText: 'ملاحظة'),
                maxLines: 2,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed:
              _saving || _loadingPriorReturns || _priorReturnsError != null
                  ? null
                  : _submit,
          child: _saving
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(widget.existingReturn == null
                  ? 'إرسال للاعتماد'
                  : 'حفظ التعديلات'),
        ),
      ],
    );
  }

  Map _existingItemFor(String itemId) {
    final items =
        (widget.existingReturn?['items'] as List? ?? const []).whereType<Map>();
    return items.firstWhere(
      (row) => _text(row['original_item_id']) == itemId,
      orElse: () => const {},
    );
  }
}
