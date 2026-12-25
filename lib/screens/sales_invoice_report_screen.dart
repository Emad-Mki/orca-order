import 'package:flutter/material.dart';

import '../core/app_toast.dart';
import '../models/sales_invoice_report_data.dart';
import '../services/api_service.dart';

class SalesInvoiceReportScreen extends StatefulWidget {
  const SalesInvoiceReportScreen({super.key});

  @override
  State<SalesInvoiceReportScreen> createState() =>
      _SalesInvoiceReportScreenState();
}

class _SalesInvoiceReportScreenState extends State<SalesInvoiceReportScreen> {
  final _search = TextEditingController();
  DateTimeRange? _period;
  String _status = 'posted';
  int _page = 1;
  int _generation = 0;
  bool _loading = true;
  String? _error;
  SalesInvoiceReportData? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _generation++;
    _search.dispose();
    super.dispose();
  }

  String _date(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await ApiService().post({
        'action': 'report_sales_invoices',
        'page': _page,
        'page_size': 25,
        'status': _status,
        'query': _search.text.trim(),
        if (_period != null) 'from_date': _date(_period!.start),
        if (_period != null) 'to_date': _date(_period!.end),
      });
      if (!mounted || generation != _generation) return;
      setState(() {
        _data = SalesInvoiceReportData.fromJson(
          result,
          requestedPage: _page,
          requestedPageSize: 25,
        );
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() => _error = AppToast.messageForError(error));
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _pickPeriod() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 5),
      initialDateRange: _period,
    );
    if (!mounted || range == null) return;
    setState(() {
      _period = range;
      _page = 1;
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _data?.rows ?? const <Map<String, dynamic>>[];
    final totals = _data?.totals ?? const <String, Map<String, dynamic>>{};
    final count = _data?.count ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('تقرير فواتير المبيعات'),
        actions: [
          IconButton(
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh),
              tooltip: 'تحديث'),
        ],
      ),
      body: Column(
        children: [
          Flexible(
            fit: FlexFit.loose,
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    TextField(
                      controller: _search,
                      onSubmitted: (_) {
                        _page = 1;
                        _load();
                      },
                      decoration: InputDecoration(
                        labelText: 'بحث بالرقم أو الزبون',
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.search),
                          onPressed: () {
                            _page = 1;
                            _load();
                          },
                        ),
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        ActionChip(
                          label: Text(_period == null
                              ? 'كل الفترات'
                              : '${_date(_period!.start)} – ${_date(_period!.end)}'),
                          onPressed: _pickPeriod,
                        ),
                        ChoiceChip(
                          label: const Text('مرحّلة'),
                          selected: _status == 'posted',
                          onSelected: (_) {
                            setState(() {
                              _status = 'posted';
                              _page = 1;
                            });
                            _load();
                          },
                        ),
                        ChoiceChip(
                          label: const Text('ملغاة'),
                          selected: _status == 'voided',
                          onSelected: (_) {
                            setState(() {
                              _status = 'voided';
                              _page = 1;
                            });
                            _load();
                          },
                        ),
                        ActionChip(
                          label: const Text('مسح الفلاتر'),
                          onPressed: () {
                            _search.clear();
                            setState(() {
                              _period = null;
                              _status = 'posted';
                              _page = 1;
                            });
                            _load();
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_loading)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (_error != null)
            Expanded(
              child: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_error!),
                  TextButton(
                      onPressed: _load, child: const Text('إعادة المحاولة')),
                ]),
              ),
            )
          else if (rows.isEmpty)
            const Expanded(
                child: Center(child: Text('لا توجد بيانات للفترة المحددة')))
          else
            Expanded(
              child: ListView.builder(
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final row = rows[index];
                  final currency = row['currency'] ?? '';
                  return Card(
                    margin:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: ListTile(
                      dense: true,
                      title: Text(
                          '${row['invoice_number']} · ${row['customer_name']}'),
                      subtitle: Text(
                        '${row['date']} · الإجمالي ${row['subtotal']} · الحسم ${row['discount']}\n'
                        'الصافي ${row['net_total']} $currency'
                        '${row['paid_usd'] == null ? '' : ' · المدفوع ${row['paid_usd']} USD · المتبقي ${row['balance_due_usd']} USD'}'
                        '${row['needs_financial_review'] == true ? '\nتحتاج الدفعات إلى مراجعة' : ''}',
                      ),
                      isThreeLine: true,
                    ),
                  );
                },
              ),
            ),
          if (!_loading && _error == null) ...[
            for (final entry in totals.entries)
              Text(
                '${entry.key}: الإجمالي ${entry.value['subtotal']} · الحسم ${entry.value['discount']} · الصافي ${entry.value['net_total']}',
              ),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(
                onPressed: _page > 1
                    ? () {
                        setState(() => _page--);
                        _load();
                      }
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
              Text('صفحة $_page · $count فاتورة'),
              IconButton(
                onPressed: _page * 25 < count
                    ? () {
                        setState(() => _page++);
                        _load();
                      }
                    : null,
                icon: const Icon(Icons.chevron_left),
              ),
            ]),
          ],
        ],
      ),
    );
  }
}
