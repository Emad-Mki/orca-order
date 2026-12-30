import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/api_service.dart';
import '../services/csv_export.dart';
import '../utils/permissions.dart';

class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({super.key, required this.session});

  final Map<String, dynamic> session;

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  static final _dateKey = DateFormat('yyyy-MM-dd');
  static final _usdFormat = NumberFormat('#,##0.00', 'en_US');
  static final _sypFormat = NumberFormat('#,##0', 'en_US');

  late DateTimeRange _range;
  String _group = 'day';
  bool _loading = false;
  String? _error;
  Map<String, dynamic> _totals = const {};
  List<Map<String, dynamic>> _series = const [];

  bool get _isAdmin =>
      PermissionHelper.fromString(widget.session['role']?.toString() ?? '') ==
      AppRole.admin;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    final end = DateTime(today.year, today.month, today.day);
    _range = DateTimeRange(
      start: end.subtract(const Duration(days: 29)),
      end: end,
    );
    if (_isAdmin) _load();
  }

  double _toDouble(dynamic value) =>
      value is num ? value.toDouble() : double.tryParse(value?.toString() ?? '') ?? 0;

  String _errorMessage(Object error) {
    if (error is ApiException && error.transportFailure) {
      return 'تعذّر الاتصال بالخادم. تحقق من الإنترنت وحاول مجدداً';
    }
    return error.toString();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await ApiService().currency.getAnalytics(
            fromDate: _dateKey.format(_range.start),
            toDate: _dateKey.format(_range.end),
            group: _group,
          );
      final totals = response['totals'];
      final series = response['series'];
      if (totals is! Map || series is! List) {
        throw const FormatException('استجابة التحليل غير صالحة');
      }
      if (!mounted) return;
      setState(() {
        _totals = Map<String, dynamic>.from(totals);
        _series = series
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList(growable: false);
      });
    } catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      initialDateRange: _range,
    );
    if (picked == null) return;
    setState(() => _range = picked);
    _load();
  }

  Future<void> _exportCsv() async {
    if (_series.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لا توجد بيانات للتصدير')),
      );
      return;
    }
    final csv = buildCsv(
      const ['التاريخ', 'الليرة', 'سعر الصرف', 'الدولار'],
      _series.map((row) {
        final rate = row['avg_rate'];
        return [
          row['period']?.toString() ?? '',
          _toDouble(row['sales_syp']).toStringAsFixed(0),
          rate == null ? '' : _toDouble(rate).toStringAsFixed(2),
          _toDouble(row['sales_usd']).toStringAsFixed(2),
        ];
      }),
    );
    await shareCsvFile(
      csv,
      fileName: 'analytics_${DateTime.now().millisecondsSinceEpoch}.csv',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_isAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('التحليل')),
        body: const Center(child: Text('هذه الشاشة متاحة للمدير فقط')),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('التحليل'),
        actions: [
          IconButton(
            tooltip: 'تصدير CSV',
            icon: const Icon(Icons.download),
            onPressed: _loading ? null : _exportCsv,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _loading ? null : _pickRange,
                    icon: const Icon(Icons.date_range),
                    label: Text(
                      '${_dateKey.format(_range.start)} - ${_dateKey.format(_range.end)}',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'day', label: Text('يومي')),
                ButtonSegment(value: 'month', label: Text('شهري')),
              ],
              selected: {_group},
              onSelectionChanged: _loading
                  ? null
                  : (selection) {
                      setState(() => _group = selection.first);
                      _load();
                    },
            ),
            const SizedBox(height: 16),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null) ...[
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: ListTile(
                  leading: const Icon(Icons.error_outline),
                  title: Text(_error!),
                  trailing: TextButton(
                    onPressed: _load,
                    child: const Text('إعادة المحاولة'),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (!_loading && _error == null) ...[
              _buildCards(),
              const SizedBox(height: 16),
              _buildChart(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCards() {
    final avgRate = _totals['avg_rate'];
    final cards = [
      _StatCard(
        icon: Icons.attach_money,
        title: 'إجمالي المبيعات (USD)',
        value: '${_usdFormat.format(_toDouble(_totals['sales_usd']))} \$',
      ),
      _StatCard(
        icon: Icons.trending_up,
        title: 'الأرباح (USD)',
        value: '${_usdFormat.format(_toDouble(_totals['profit_usd']))} \$',
      ),
      _StatCard(
        icon: Icons.currency_exchange,
        title: 'متوسط سعر الصرف',
        value: avgRate == null
            ? '—'
            : '${_sypFormat.format(_toDouble(avgRate))} ل.س',
      ),
      _StatCard(
        icon: Icons.payments_outlined,
        title: 'المبيعات (SYP)',
        value: '${_sypFormat.format(_toDouble(_totals['sales_syp']))} ل.س',
      ),
    ];
    final notes = <String>[
      if (_toDouble(_totals['legacy_lines_skipped']) > 0)
        'بنود قديمة بلا لقطة سعر: ${_totals['legacy_lines_skipped']} (لم تُحسب)',
      if (_toDouble(_totals['cost_missing_lines']) > 0)
        'بنود بلا تكلفة: ${_totals['cost_missing_lines']} (الربح لا يشملها)',
    ];
    return Column(
      children: [
        for (var i = 0; i < cards.length; i += 2)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Expanded(child: cards[i]),
                const SizedBox(width: 12),
                Expanded(
                  child: i + 1 < cards.length ? cards[i + 1] : const SizedBox(),
                ),
              ],
            ),
          ),
        for (final note in notes)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              note,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }

  Widget _buildChart() {
    if (_series.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: Text('لا توجد مبيعات في هذه الفترة')),
      );
    }
    final salesSpots = <FlSpot>[];
    final profitSpots = <FlSpot>[];
    for (var i = 0; i < _series.length; i++) {
      salesSpots.add(FlSpot(i.toDouble(), _toDouble(_series[i]['sales_usd'])));
      profitSpots.add(FlSpot(i.toDouble(), _toDouble(_series[i]['profit_usd'])));
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: const [
                _LegendDot(color: Colors.teal, label: 'المبيعات (USD)'),
                SizedBox(width: 16),
                _LegendDot(color: Colors.orange, label: 'الأرباح (USD)'),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 220,
              child: LineChart(
                LineChartData(
                  gridData: FlGridData(),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(show: false),
                  lineBarsData: [
                    LineChartBarData(
                      spots: salesSpots,
                      color: Colors.teal,
                      barWidth: 3,
                      dotData: FlDotData(show: false),
                    ),
                    LineChartBarData(
                      spots: profitSpots,
                      color: Colors.orange,
                      barWidth: 3,
                      dotData: FlDotData(show: false),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(_series.first['period']?.toString() ?? ''),
                Text(_series.last['period']?.toString() ?? ''),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.title,
    required this.value,
  });

  final IconData icon;
  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon),
            const SizedBox(height: 8),
            Text(title, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 4),
            Text(
              value,
              style: Theme.of(context).textTheme.titleMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}
