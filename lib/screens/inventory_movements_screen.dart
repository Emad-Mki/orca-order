import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_config.dart';
import '../models/product.dart';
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
  List<Product> _products = [];
  bool _isLoading = true;
  bool _isRefreshing = false;
  String? _error;
  String? _productError;
  DateTime? _lastUpdated;
  Future<void>? _fetchRequest;
  InventorySnapshotStore? _snapshotStore;

  String _formatMovementDate(dynamic value) {
    final raw = value?.toString().trim() ?? '';
    if (raw.isEmpty) return 'التاريخ غير متوفر';
    final date = DateTime.tryParse(raw);
    if (date == null) return raw;
    return DateFormat('yyyy/MM/dd  HH:mm').format(date.toLocal());
  }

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
      _productError = null;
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
      final cachedProducts = await ApiService().getCachedProductsSnapshot();
      if (token != ApiService().token) return;
      if (_products.isEmpty && cachedProducts != null && mounted) {
        setState(() {
          _products = cachedProducts.products.map(Product.fromJson).toList();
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
        final inventory = await ApiService()
            .products
            .getProducts(forceRefresh: true)
            .timeout(const Duration(seconds: 35));
        if (token != ApiService().token) return;
        final rawProducts = inventory['products'] ?? inventory['data'];
        if (rawProducts is! List || rawProducts.any((item) => item is! Map)) {
          throw const FormatException('قائمة المواد غير صالحة');
        }
        if (mounted) {
          setState(() {
            _products = rawProducts
                .cast<Map>()
                .map(
                    (item) => Product.fromJson(Map<String, dynamic>.from(item)))
                .toList(growable: false);
          });
        }
      } catch (error) {
        if (token != ApiService().token) return;
        debugPrint('Movement product names load failed: ${error.runtimeType}');
        if (_products.isEmpty && mounted) {
          setState(() {
            _productError = 'تعذر تحميل أسماء المواد؛ تظهر الرموز فقط';
          });
        }
      }
      try {
        await _snapshotStore?.write(
          movements
              .take(500)
              .map((movement) => {
                    for (final key in const [
                      'code',
                      'product_name',
                      'type',
                      'quantity',
                      'note',
                      'created_at',
                      'reference_id',
                    ])
                      if (movement.containsKey(key)) key: movement[key],
                  })
              .toList(growable: false),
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
    final productsByCode = {
      for (final product in _products) product.code: product
    };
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
          if (_productError != null)
            MaterialBanner(
              content: Text(_productError!),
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
                                final code = m['code']?.toString() ?? '';
                                final productName =
                                    m['product_name']?.toString().trim();
                                final name = productName != null &&
                                        productName.isNotEmpty
                                    ? productName
                                    : productsByCode[code]?.name;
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
                                    title: Text(name?.isNotEmpty == true
                                        ? name!
                                        : 'منتج غير معروف'),
                                    subtitle: Text(
                                        'الرمز: ${code.isEmpty ? '-' : code}\n'
                                        'النوع: ${m['type'] ?? ''} | الكمية: ${m['quantity'] ?? ''}\n'
                                        'المرجع: ${m['reference_id'] ?? '-'}\n'
                                        '${m['note'] ?? ''}\n'
                                        '${_formatMovementDate(m['created_at'])}'),
                                    trailing: Text(
                                      '${isReceipt ? '+' : '-'}${m['quantity'] ?? ''}',
                                      style: TextStyle(
                                        color: isReceipt
                                            ? Colors.green
                                            : Colors.red,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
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
