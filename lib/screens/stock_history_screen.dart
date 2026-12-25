import 'package:flutter/material.dart';

import '../app_config.dart';
import '../models/stock_history_models.dart';
import '../services/api_service.dart';
import '../services/inventory_snapshot_store.dart';
import 'audit_log_screen.dart';

typedef StockHistoryPageFetcher = Future<Map<String, dynamic>> Function({
  required String code,
  required int page,
  required int pageSize,
});

/// سجل حركات مادة واحدة: من، متى، السبب، والقيمة السابقة والجديدة.
class StockHistoryScreen extends StatefulWidget {
  final String productCode;
  final String productName;
  final Map<String, dynamic>? session;
  final StockHistoryPageFetcher? fetchPage;

  const StockHistoryScreen({
    super.key,
    required this.productCode,
    this.productName = '',
    this.session,
    this.fetchPage,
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
  bool _refreshing = false;
  bool _initialLoaded = false;
  int _requestGeneration = 0;
  String? _error;
  DateTime? _lastUpdated;
  late final InventorySnapshotStore _snapshotStore;

  @override
  void initState() {
    super.initState();
    _snapshotStore = InventorySnapshotStore(
      session: widget.session ?? ApiService().currentUser ?? const {},
      resource: 'stock_history_${widget.productCode}',
      environment: AppConfig.environmentName,
    );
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
    final generation = ++_requestGeneration;
    setState(() {
      _loading = true;
      _refreshing = true;
      _error = null;
    });
    await _loadNext(generation: generation, refresh: true);
  }

  Future<void> _loadNext({int? generation, bool refresh = false}) async {
    if ((!refresh && _loading) || (!refresh && !_hasMore)) return;
    final requestGeneration = generation ?? ++_requestGeneration;
    setState(() {
      _loading = true;
      _refreshing = refresh;
      _error = null;
    });
    final requestedPage = refresh ? 1 : _nextPage;
    try {
      if (!refresh && requestedPage == 1 && !_initialLoaded) {
        final cached = await _snapshotStore.read();
        if (!mounted || requestGeneration != _requestGeneration) return;
        if (cached?.data is Map && mounted) {
          final page = StockHistoryPage.fromJson(
            Map<String, dynamic>.from(cached!.data as Map),
            expectedCode: widget.productCode,
          );
          setState(() {
            _items
              ..clear()
              ..addAll(page.items);
            _hasMore = page.hasMore;
            _nextPage = page.page + 1;
            _initialLoaded = true;
            _lastUpdated = cached.updatedAt;
          });
        }
      }
      final response = await (widget.fetchPage != null
              ? widget.fetchPage!(
                  code: widget.productCode,
                  page: requestedPage,
                  pageSize: _pageSize,
                )
              : ApiService().admin.getStockHistory(
                    code: widget.productCode,
                    page: requestedPage,
                    pageSize: _pageSize,
                  ))
          .timeout(const Duration(seconds: 35));
      final page = StockHistoryPage.fromJson(
        response,
        expectedCode: widget.productCode,
      );
      if (!mounted || requestGeneration != _requestGeneration) return;
      setState(() {
        if (requestedPage == 1) {
          _items
            ..clear()
            ..addAll(page.items);
        } else {
          _items.addAll(page.items);
        }
        _hasMore = page.hasMore;
        _nextPage = page.page + 1;
        _initialLoaded = true;
        _loading = false;
        _refreshing = false;
        _lastUpdated = DateTime.now();
      });
      if (requestedPage == 1 && requestGeneration == _requestGeneration) {
        try {
          await _snapshotStore.write(response);
        } catch (error) {
          debugPrint('Stock history cache write failed: ${error.runtimeType}');
        }
      }
    } catch (e) {
      if (!mounted || requestGeneration != _requestGeneration) return;
      setState(() {
        _error = _items.isEmpty
            ? e is ApiException
                ? e.message
                : e is FormatException
                    ? 'استجابة سجل حركات المخزون غير صالحة'
                    : 'تعذر تحميل السجل'
            : e is FormatException
                ? 'استجابة سجل حركات المخزون غير صالحة'
                : 'تعذر التحديث، تعرض آخر نسخة محفوظة';
        _loading = false;
        _refreshing = false;
        _initialLoaded = true;
      });
    }
  }

  void _openAuditLog() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AuditLogScreen(
          session: widget.session,
          entity: 'Products',
          entityId: widget.productCode,
          title: 'سجل عمليات المادة ${widget.productCode}',
        ),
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
        child: Column(
          children: [
            if ((_loading || _refreshing) && _items.isNotEmpty)
              const LinearProgressIndicator(minHeight: 2),
            if (_lastUpdated != null && _items.isNotEmpty)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 0),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    'آخر تحديث: ${MaterialLocalizations.of(context).formatMediumDate(_lastUpdated!)} '
                    '${TimeOfDay.fromDateTime(_lastUpdated!).format(context)}',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              ),
            if (_error != null && _items.isNotEmpty)
              MaterialBanner(
                content: Text(
                  _lastUpdated == null
                      ? _error!
                      : '$_error — ${MaterialLocalizations.of(context).formatMediumDate(_lastUpdated!)} '
                          '${TimeOfDay.fromDateTime(_lastUpdated!).format(context)}',
                ),
                actions: [
                  TextButton(
                    onPressed: _refresh,
                    child: const Text('إعادة المحاولة'),
                  ),
                ],
              ),
            Expanded(child: _buildBody()),
          ],
        ),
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
