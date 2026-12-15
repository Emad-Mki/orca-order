import 'package:flutter/material.dart';
import '../app_config.dart';
import '../services/inventory_snapshot_store.dart';
import '../services/api_service.dart';

class InventoryMovementsScreen extends StatefulWidget {
  final String? productCode;
  const InventoryMovementsScreen({super.key, this.productCode});

  @override
  State<InventoryMovementsScreen> createState() =>
      _InventoryMovementsScreenState();
}

class _InventoryMovementsScreenState extends State<InventoryMovementsScreen> {
  List<dynamic> _movements = [];
  bool _isLoading = true;
  bool _isRefreshing = false;
  String? _error;
  DateTime? _lastUpdated;
  Future<void>? _fetchRequest;
  InventorySnapshotStore? _snapshotStore;

  @override
  void initState() {
    super.initState();
    final session = ApiService().currentUser ?? const <String, dynamic>{};
    _snapshotStore = InventorySnapshotStore(
      session: session,
      resource: 'movements_${widget.productCode ?? 'all'}',
      environment: AppConfig.environmentName,
    );
    _fetchMovements();
  }

  Future<void> _fetchMovements() {
    if (_fetchRequest != null) return _fetchRequest!;
    final request = _performFetchMovements();
    _fetchRequest = request;
    return request.whenComplete(() => _fetchRequest = null);
  }

  Future<void> _performFetchMovements() async {
    final token = ApiService().token;
    if (_movements.isEmpty) setState(() => _isLoading = true);
    setState(() {
      _isRefreshing = true;
      _error = null;
    });
    try {
      final cached = await _snapshotStore?.read();
      if (token != ApiService().token) return;
      if (_movements.isEmpty && cached?.data is List && mounted) {
        final rawCached = (cached!.data as List);
        setState(() {
          _movements = rawCached
              .whereType<Map>()
              .map(Map<String, dynamic>.from)
              .toList();
          _lastUpdated = cached.updatedAt;
          _isLoading = false;
        });
      }
      final session = ApiService().currentUser ?? const <String, dynamic>{};
      final data = await ApiService().post({
        'action': 'getInventoryMovements',
        'code': widget.productCode,
        'username': session['username'],
        'token': session['token'],
      });
      if (token != ApiService().token) return;
      final rawMovements = data['movements'];
      if (rawMovements is! List || rawMovements.any((item) => item is! Map)) {
        throw const FormatException('قائمة الحركات المستلمة غير صالحة');
      }
      final movements = rawMovements
          .cast<Map>()
          .map(Map<String, dynamic>.from)
          .toList(growable: false);
      try {
        await _snapshotStore?.write(
          movements.take(500).map((movement) => {
                for (final key in const [
                  'code',
                  'type',
                  'quantity',
                  'note',
                  'created_at',
                  'reference_id',
                ])
                  if (movement.containsKey(key)) key: movement[key],
              }).toList(growable: false),
        );
      } catch (error) {
        debugPrint(
            'Inventory movement cache write failed: ${error.runtimeType}');
      }
      if (mounted) {
        setState(() {
          _movements = movements;
          _lastUpdated = DateTime.now();
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = _lastUpdated == null
              ? 'تعذر تحميل الحركات: $e'
              : 'تعذر التحديث، تعرض آخر نسخة بتاريخ '
                  '${MaterialLocalizations.of(context).formatMediumDate(_lastUpdated!)} '
                  '${TimeOfDay.fromDateTime(_lastUpdated!).format(context)}';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isRefreshing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.productCode == null
              ? 'سجل حركات المخزون'
              : 'حركات المنتج: ${widget.productCode}')),
      body: Column(
        children: [
          if (_isRefreshing && _movements.isNotEmpty)
            const LinearProgressIndicator(minHeight: 2),
          if (_error != null && _movements.isNotEmpty)
            MaterialBanner(
              content: Text(_error!),
              actions: [
                TextButton(
                  onPressed: _fetchMovements,
                  child: const Text('إعادة المحاولة'),
                ),
              ],
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _fetchMovements,
              child: _isLoading && _movements.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null && _movements.isEmpty
                      ? Center(
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                          Text('تعذر تحميل الحركات: $_error'),
                          TextButton(
                              onPressed: _fetchMovements,
                              child: const Text('إعادة المحاولة')),
                        ]))
                      : _movements.isEmpty
                          ? const Center(child: Text('لا توجد حركات مسجلة'))
                          : ListView.builder(
                              itemCount: _movements.length,
                              itemBuilder: (context, index) {
                                final m = _movements[index];
                                final isReceipt = m['type'] == 'receipt';
                                return Card(
                                  margin: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 4),
                                  child: ListTile(
                                    leading: Icon(
                                      isReceipt
                                          ? Icons.add_circle_outline
                                          : Icons.remove_circle_outline,
                                      color:
                                          isReceipt ? Colors.green : Colors.red,
                                    ),
                                    title: Text(widget.productCode == null
                                        ? 'منتج: ${m['code']}'
                                        : 'الكمية: ${m['quantity']}'),
                                    subtitle: Text(
                                        'النوع: ${m['type'] ?? ''} | الكمية: ${m['quantity'] ?? ''}\n'
                                        'المرجع: ${m['reference_id'] ?? '-'}\n'
                                        '${m['note'] ?? ''}\n${m['created_at'] ?? ''}'),
                                    trailing: widget.productCode == null
                                        ? Text(
                                            '${isReceipt ? '+' : '-'}${m['quantity']}',
                                            style: TextStyle(
                                                color: isReceipt
                                                    ? Colors.green
                                                    : Colors.red,
                                                fontWeight: FontWeight.bold))
                                        : null,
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
