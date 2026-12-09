import 'package:flutter/material.dart';

import '../models/stock_history_models.dart';
import '../services/api_service.dart';
import 'audit_log_screen.dart';

/// سجل حركات مادة واحدة: من، متى، السبب، والقيمة السابقة والجديدة.
class StockHistoryScreen extends StatefulWidget {
  final String productCode;
  final String productName;
  final Map<String, dynamic>? session;

  const StockHistoryScreen({
    super.key,
    required this.productCode,
    this.productName = '',
    this.session,
  });

  @override
  State<StockHistoryScreen> createState() => _StockHistoryScreenState();
}

class _StockHistoryScreenState extends State<StockHistoryScreen> {
  static const int _pageSize = 30;

  final ScrollController _scroll = ScrollController();
  final List<StockMovement> _items = [];
  int _nextPage = 1;
  bool _hasMore = true;
  bool _loading = false;
  bool _initialLoaded = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadNext();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 200) {
      _loadNext();
    }
  }

  Future<void> _refresh() async {
    _items.clear();
    _nextPage = 1;
    _hasMore = true;
    _initialLoaded = false;
    await _loadNext();
  }

  Future<void> _loadNext() async {
    if (_loading || !_hasMore) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await ApiService().admin.getStockHistory(
            code: widget.productCode,
            page: _nextPage,
            pageSize: _pageSize,
          );
      final page = StockHistoryPage.fromJson(response);
      if (!mounted) return;
      setState(() {
        _items.addAll(page.items);
        _hasMore = page.hasMore;
        _nextPage = page.page + 1;
        _initialLoaded = true;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException ? e.message : 'تعذر تحميل السجل';
        _loading = false;
        _initialLoaded = true;
      });
    }
  }

  void _openAuditLog() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AuditLogScreen(session: widget.session),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.productName.isEmpty
        ? 'سجل المادة ${widget.productCode}'
        : widget.productName;
    return Scaffold(
      appBar: AppBar(
        title: Text(title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'سجل العمليات',
            onPressed: _openAuditLog,
            icon: const Icon(Icons.fact_check_outlined),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (!_initialLoaded && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _items.isEmpty) {
      return ListView(
        children: [
          const SizedBox(height: 120),
          Icon(Icons.error_outline,
              size: 48, color: Theme.of(context).colorScheme.error),
          const SizedBox(height: 12),
          Center(child: Text(_error!, textAlign: TextAlign.center)),
          const SizedBox(height: 12),
          Center(
            child: FilledButton.icon(
              onPressed: _refresh,
              icon: const Icon(Icons.refresh),
              label: const Text('إعادة المحاولة'),
            ),
          ),
        ],
      );
    }
    if (_items.isEmpty) {
      return ListView(
        children: const [
          SizedBox(height: 120),
          Icon(Icons.history, size: 48),
          SizedBox(height: 12),
          Center(child: Text('لا توجد حركات مسجلة لهذه المادة')),
        ],
      );
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      itemCount: _items.length + 1,
      itemBuilder: (context, index) {
        if (index == _items.length) {
          if (_loading) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (_error != null) {
            return Center(
              child: TextButton(
                onPressed: _loadNext,
                child: const Text('تعذر تحميل المزيد — إعادة المحاولة'),
              ),
            );
          }
          return const SizedBox(height: 8);
        }
        return _MovementCard(movement: _items[index]);
      },
    );
  }
}

class _MovementCard extends StatelessWidget {
  final StockMovement movement;
  const _MovementCard({required this.movement});

  static String _fmt(double value) {
    if (value == value.truncateToDouble()) return value.toInt().toString();
    return value.toStringAsFixed(2);
  }

  static String _formatTime(DateTime? time) {
    if (time == null) return '-';
    final local = time.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final m = movement;
    final color = m.isIncrease ? Colors.green : Colors.red;
    final sign = m.isIncrease ? '+' : '';
    final hasChange = m.previousQuantity != null && m.nextQuantity != null;
    final reason = m.note.trim().isEmpty ? 'بدون سبب' : m.note.trim();
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              m.isIncrease
                  ? Icons.add_circle_outline
                  : Icons.remove_circle_outline,
              color: color,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          reason,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        '$sign${_fmt(m.delta)}',
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  if (hasChange)
                    Text(
                      'من ${_fmt(m.previousQuantity!)} إلى ${_fmt(m.nextQuantity!)}',
                      style: const TextStyle(fontSize: 13),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    '${m.createdBy.isEmpty ? 'غير معروف' : m.createdBy}'
                    ' • ${_formatTime(m.createdAt)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
