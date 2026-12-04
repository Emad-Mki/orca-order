import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../utils/entity_ids.dart';
import '../utils/number_utils.dart';

class PaymentVoucherScreen extends StatefulWidget {
  const PaymentVoucherScreen({super.key});

  @override
  State<PaymentVoucherScreen> createState() => _PaymentVoucherScreenState();
}

class _PaymentVoucherScreenState extends State<PaymentVoucherScreen> {
  final _payee = TextEditingController();
  final _reason = TextEditingController();
  final List<_PaymentLine> _lines = [_PaymentLine()];
  bool _saving = false;
  bool _allowPop = false;
  String? _requestId;
  Map<String, dynamic>? _pendingPayload;
  String? _error;

  @override
  void dispose() {
    _payee.dispose();
    _reason.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  bool get _locked => _saving || _pendingPayload != null;

  double get _totalUsd => _lines.fold(0, (total, line) {
        final amount = tryParseFormattedNumber(line.amount.text) ?? 0;
        if (line.currency == 'USD') return total + amount;
        return total + (tryParseFormattedNumber(line.equivalent.text) ?? 0);
      });

  String _message(Object error) => error is ApiException
      ? error.message
      : error.toString().replaceFirst('Bad state: ', '');

  Future<void> _back() async {
    if (_saving) return;
    final pending = _pendingPayload != null;
    final dirty = pending ||
        _payee.text.trim().isNotEmpty ||
        _reason.text.trim().isNotEmpty ||
        _lines.any((line) =>
            line.amount.text.trim().isNotEmpty ||
            line.equivalent.text.trim().isNotEmpty ||
            line.reference.text.trim().isNotEmpty);
    if (!dirty) {
      setState(() => _allowPop = true);
      Navigator.pop(context);
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('سند دفع غير محفوظ'),
        content: Text(
          pending
              ? 'نتيجة الحفظ غير مؤكدة. غادر فقط بعد التحقق من سجل الدفعات لتجنب إنشاء سند مكرر.'
              : 'مغادرة الصفحة ستفقد بيانات سند الدفع.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('متابعة التحرير'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('مغادرة الصفحة'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      setState(() => _allowPop = true);
      Navigator.pop(context);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    Map<String, dynamic> payload;
    try {
      if (_pendingPayload != null) {
        payload = _pendingPayload!;
      } else {
        final payee = _payee.text.trim();
        final reason = _reason.text.trim();
        if (payee.length < 2) {
          throw StateError('اكتب اسم المستفيد.');
        }
        if (reason.length < 3) {
          throw StateError('اكتب سبب الدفع بوضوح.');
        }
        final lines = <Map<String, dynamic>>[];
        for (final line in _lines) {
          if (line.amount.text.trim().isEmpty) continue;
          final amount = tryParseFormattedNumber(line.amount.text.trim());
          if (amount == null || !amount.isFinite || amount <= 0) {
            throw StateError('يجب أن يكون مبلغ كل سطر موجبًا.');
          }
          final row = <String, dynamic>{
            'method': line.method,
            'amount': amount,
            'reference': line.reference.text.trim(),
          };
          if (line.currency == 'SYP') {
            final equivalent =
                tryParseFormattedNumber(line.equivalent.text.trim());
            if (equivalent == null || !equivalent.isFinite || equivalent <= 0) {
              throw StateError(
                'أدخل المقابل بالدولار لكل سطر دفع بالليرة السورية.',
              );
            }
            row['equivalent_usd'] = equivalent;
          }
          lines.add(row);
        }
        if (lines.isEmpty) throw StateError('أضف مبلغًا واحدًا على الأقل.');
        if (lines.length > 20) {
          throw StateError('الحد الأقصى 20 سطرًا في سند الدفع.');
        }
        _requestId ??= ClientRequestId.create();
        payload = {
          'client_request_id': _requestId,
          'payee': payee,
          'reason': reason,
          'payment_lines': lines,
        };
        _pendingPayload = payload;
      }
    } catch (error) {
      setState(() => _error = _message(error));
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final response = await ApiService().sales.createPaymentVoucher(payload);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'تم إصدار سند الدفع ${response['payment_voucher_id']} '
            'بمكافئ ${response['total_usd']} USD',
          ),
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      final retrySameRequest =
          error is ApiException && (error.transportFailure || error.retryable);
      setState(() {
        _error = _message(error);
        _saving = false;
        if (!retrySameRequest) {
          _requestId = null;
          _pendingPayload = null;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('إنشاء سند دفع')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _payee,
              enabled: !_locked,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'اسم المستفيد',
                hintText: 'مورد، موظف، مدير، أو جهة أخرى',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _reason,
              enabled: !_locked,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'سبب الدفع',
                hintText: 'مصروف، شراء بضاعة، رواتب، سحب شخصي...',
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child:
                      Text('تفاصيل الصرف', style: theme.textTheme.titleMedium),
                ),
                IconButton(
                  tooltip: 'إضافة صندوق أو عملة',
                  onPressed: _locked || _lines.length >= 20
                      ? null
                      : () => setState(() => _lines.add(_PaymentLine())),
                  icon: const Icon(Icons.add_circle_outline),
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
                              decoration: const InputDecoration(
                                labelText: 'الصندوق / العملة',
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'cash_usd',
                                  child: Text('نقدي USD'),
                                ),
                                DropdownMenuItem(
                                  value: 'cash_syp',
                                  child: Text('نقدي SYP'),
                                ),
                                DropdownMenuItem(
                                  value: 'sham_cash_usd',
                                  child: Text('شام كاش USD'),
                                ),
                                DropdownMenuItem(
                                  value: 'sham_cash_syp',
                                  child: Text('شام كاش SYP'),
                                ),
                              ],
                              onChanged: _locked
                                  ? null
                                  : (value) => setState(
                                        () =>
                                            line.method = value ?? line.method,
                                      ),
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
                                decimal: true,
                              ),
                              decoration: InputDecoration(
                                labelText: 'المبلغ ${line.currency}',
                              ),
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                          IconButton(
                            tooltip: 'حذف السطر',
                            onPressed: _locked || _lines.length == 1
                                ? null
                                : () => setState(() {
                                      _lines.removeAt(index);
                                      line.dispose();
                                    }),
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                        ],
                      ),
                      if (line.currency == 'SYP')
                        TextField(
                          controller: line.equivalent,
                          enabled: !_locked,
                          inputFormatters: const [
                            ThousandsSeparatorInputFormatter(),
                          ],
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'المقابل بالدولار USD',
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      TextField(
                        controller: line.reference,
                        enabled: !_locked,
                        decoration: const InputDecoration(
                          labelText: 'مرجع اختياري',
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'المكافئ الإجمالي الموثق: ${_totalUsd.toStringAsFixed(2)} USD\n'
                  'يُخصم كل سطر من الصندوق والعملة المحددين؛ ويُتحقق الخادم من كفاية الرصيد.',
                ),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.outbox_outlined),
              label: Text(_saving
                  ? 'جارٍ حفظ السند...'
                  : _pendingPayload == null
                      ? 'حفظ سند الدفع'
                      : 'إعادة محاولة الحفظ'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaymentLine {
  String method = 'cash_usd';
  final amount = TextEditingController();
  final equivalent = TextEditingController();
  final reference = TextEditingController();

  String get currency => method.endsWith('_syp') ? 'SYP' : 'USD';

  void dispose() {
    amount.dispose();
    equivalent.dispose();
    reference.dispose();
  }
}
