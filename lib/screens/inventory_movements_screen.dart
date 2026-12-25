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
  static const int _pageSize = 50;

  List<dynamic> _movements = [];
  List<Product> _products = [];
  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  int _nextPage = 1;
  int _requestGeneration = 0;
  final ScrollController _scrollController = ScrollController();
  String? _error;
  String? _productError;
  DateTime? _lastUpdated;
  Future<void>? _refreshRequest;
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
    _scrollController.addListener(_onScroll);
    _fetchMovements();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.hasClients &&
        _scrollController.position.extentAfter < 300) {
      _loadMore();
    }
  }

  Future<void> _fetchMovements() {
    if (_refreshRequest != null) return _refreshRequest!;
    final request = _performFetchMovements();
    _refreshRequest = request;
    return request.whenComplete(() => _refreshRequest = null);
  }

  Future<void> _performFetchMovements() async {
    final generation = ++_requestGeneration;
    final token = ApiService().token;
    if (_movements.isEmpty) setState(() => _isLoading = true);
    setState(() {
      _isRefreshing = true;
      _error = null;
      _productError = null;
      _nextPage = 1;
      _hasMore = true;
      _isLoadingMore = false;
    });
    try {
      final cached = await _snapshotStore?.read();
      if (!_isCurrentRequest(generation, token)) return;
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
      if (!_isCurrentRequest(generation, token)) return;
      if (_products.isEmpty && cachedProducts != null && mounted) {
        setState(() {
          _products = cachedProducts.products.map(Product.fromJson).toList();
        });
      }
      await _loadPage(
        page: 1,
        generation: generation,
        token: token,
        replace: true,
      );
    } catch (e) {
      if (!_isCurrentRequest(generation, token)) return;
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
      if (_isCurrentRequest(generation, token) && mounted) {
        setState(() {
          _isLoading = false;
          _isRefreshing = false;
        });
      }
    }
  }

  bool _isCurrentRequest(int generation, String? token) =>
      mounted &&
      generation == _requestGeneration &&
      token == ApiService().token;

  Future<void> _loadMore() async {
    if (_isLoadingMore || _isRefreshing || !_hasMore) return;
    final generation = _requestGeneration;
    final token = ApiService().token;
    if (!mounted) return;
    setState(() => _isLoadingMore = true);
    try {
      await _loadPage(
        page: _nextPage,
        generation: generation,
        token: token,
        replace: false,
      );
    } catch (error) {
      if (!_isCurrentRequest(generation, token)) return;
      setState(() => _error = 'تعذر تحميل المزيد من الحركات: $error');
    } finally {
      if (_isCurrentRequest(generation, token)) {
        setState(() => _isLoadingMore = false);
      }
    }
  }

  Future<void> _loadPage({
    required int page,
    required int generation,
    required String? token,
    required bool replace,
  }) async {
    final data = await ApiService().post(
      {
        'action': 'getInventoryMovements',
        'code': widget.productCode,
        'page': page,
        'page_size': _pageSize,
      },
      expectedSessionToken: token,
    );
    if (!_isCurrentRequest(generation, token)) return;
    final rawMovements = data['movements'];
    if (rawMovements is! List || rawMovements.any((item) => item is! Map)) {
      throw const FormatException('قائمة الحركات المستلمة غير صالحة');
    }
    if (data['page'] != page || data['has_more'] is! bool) {
      throw const FormatException('بيانات ترقيم صفحات الحركات غير صالحة');
    }
    final movements = rawMovements
        .cast<Map>()
        .map(Map<String, dynamic>.from)
        .toList(growable: false);
    if (_products.isEmpty) {
      try {
        final inventory = await ApiService()
            .products
            .getProducts(forceRefresh: true)
            .timeout(const Duration(seconds: 35));
        if (!_isCurrentRequest(generation, token)) return;
        final rawProducts = inventory['products'] ?? inventory['data'];
        if (rawProducts is! List || rawProducts.any((item) => item is! Map)) {
          throw const FormatException('قائمة المواد غير صالحة');
        }
        setState(() {
          _products = rawProducts
              .cast<Map>()
              .map((item) => Product.fromJson(Map<String, dynamic>.from(item)))
              .toList(growable: false);
        });
      } catch (error) {
        if (!_isCurrentRequest(generation, token)) return;
        debugPrint('Movement product names load failed: ${error.runtimeType}');
        if (mounted) {
          setState(() {
            _productError = 'تعذر تحميل أسماء المواد؛ تظهر الرموز فقط';
          });
        }
      }
    }
    if (!_isCurrentRequest(generation, token)) return;
    final pageHasMore = data['has_more'] as bool;
    final nextPage = page + 1;
    final updatedMovements = replace
        ? movements
        : <Map<String, dynamic>>[..._movements, ...movements];
    setState(() {
      _movements = updatedMovements;
      _nextPage = nextPage;
      _hasMore = pageHasMore;
      _lastUpdated = DateTime.now();
      _error = null;
    });
    try {
      await _snapshotStore?.write(
        updatedMovements
            .take(500)
            .map((movement) => {
                  for (final key in const [
                    'movement_id',
                    'code',
                    'product_name',
                    'type',
                    'delta',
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
      debugPrint('Inventory movement cache write failed: ${error.runtimeType}');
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
              child: ListView.builder(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: _movements.length + 1,
                itemBuilder: (context, index) {
                  if (index == _movements.length) {
                    if (_movements.isEmpty && _isLoading) {
                      return const SizedBox(
                        height: 240,
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    if (_movements.isEmpty && _error != null) {
                      return SizedBox(
                        height: 240,
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('تعذر تحميل الحركات: $_error'),
                              TextButton(
                                onPressed: _fetchMovements,
                                child: const Text('إعادة المحاولة'),
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    if (_movements.isEmpty) {
                      return const SizedBox(
                        height: 240,
                        child: Center(child: Text('لا توجد حركات مسجلة')),
                      );
                    }
                    if (_isLoadingMore) {
                      return const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    if (_error != null) {
                      return Center(
                        child: TextButton(
                          onPressed: _loadMore,
                          child: Text('تعذر التحميل: $_error — أعد المحاولة'),
                        ),
                      );
                    }
                    if (_hasMore) {
                      return Center(
                        child: TextButton(
                          onPressed: _loadMore,
                          child: const Text('تحميل المزيد'),
                        ),
                      );
                    }
                    return const SizedBox(height: 16);
                  }
                  final m = _movements[index];
                  final delta = double.tryParse('${m['delta'] ?? ''}');
                  final hasDelta = delta != null && delta.isFinite;
                  final isIncrease = hasDelta && delta > 0;
                  final isDecrease = hasDelta && delta < 0;
                  final movementColor = isIncrease
                      ? Colors.green
                      : isDecrease
                          ? Colors.red
                          : Colors.grey;
                  final code = m['code']?.toString() ?? '';
                  final productName = m['product_name']?.toString().trim();
                  final name = productName != null && productName.isNotEmpty
                      ? productName
                      : productsByCode[code]?.name;
                  final quantity = hasDelta
                      ? delta.abs().toString()
                      : m['quantity']?.toString() ?? '';
                  return Card(
                    margin:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: ListTile(
                      leading: Icon(
                        isIncrease
                            ? Icons.add_circle_outline
                            : isDecrease
                                ? Icons.remove_circle_outline
                                : Icons.swap_horiz,
                        color: movementColor,
                      ),
                      title: Text(
                          name?.isNotEmpty == true ? name! : 'منتج غير معروف'),
                      subtitle: Text('الرمز: ${code.isEmpty ? '-' : code}\n'
                          'النوع: ${m['type'] ?? ''} | الكمية: ${m['quantity'] ?? ''}\n'
                          'المرجع: ${m['reference_id'] ?? '-'}\n'
                          '${m['note'] ?? ''}\n'
                          '${_formatMovementDate(m['created_at'])}'),
                      trailing: Text(
                        '${isIncrease ? '+' : isDecrease ? '-' : ''}$quantity',
                        style: TextStyle(
                          color: movementColor,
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
