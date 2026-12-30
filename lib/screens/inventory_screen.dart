import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/api_service.dart';
import '../app_config.dart';
import '../models/product.dart';
import '../widgets/product_skeleton_widget.dart';
import '../widgets/stock_item_card.dart';
import 'stock_history_screen.dart';
import 'add_product_screen.dart';
import '../utils/permissions.dart';
import '../utils/smart_product_search.dart';
import '../utils/number_utils.dart';
import '../utils/app_toast.dart';
import '../models/stock_models.dart';
import '../providers/stock_provider.dart';
import 'stock_batch_screens.dart';
import 'stock_duplicates_screen.dart';
import 'stock_paste_import.dart';
import 'stocktake_screen.dart';
import '../services/csv_export.dart';
import '../utils/entity_ids.dart';
import '../widgets/async_action_button.dart';

class InventoryScreen extends StatefulWidget {
  final Map<String, dynamic> session;
  const InventoryScreen({super.key, required this.session});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  List<Product> _products = [];
  SmartProductSearchIndex _searchIndex = SmartProductSearchIndex(const []);
  Timer? _searchDebounce;
  String _query = '';
  bool _isLoading = true;
  bool _isRefreshing = false;
  String? _error;
  DateTime? _lastUpdated;
  final _search = TextEditingController();
  String _statusFilter = 'all';
  String _sortBy = 'name';
  String? _group;
  String? _subGroup;
  final Map<String, String> _pendingShelfLocations = {};
  final Map<String, int> _shelfExpectedVersions = {};
  String? _pendingShelfRequestId;
  bool _shelfSaving = false;
  bool _leavingWithShelfDrafts = false;
  Future<void>? _fetchRequest;
  late final StockProvider _stock;

  String get _stockDraftScope {
    final userId = (widget.session['user_id'] ??
            widget.session['customer_id'] ??
            widget.session['id'] ??
            widget.session['username'])
        ?.toString()
        .trim();
    return jsonEncode([
      AppConfig.environmentName,
      AppConfig.apiUrl,
      userId ?? '',
      widget.session['role']?.toString() ?? '',
      widget.session['warehouse_id']?.toString() ??
          widget.session['branch_id']?.toString() ??
          '',
    ]);
  }

  String get _shelfDraftsKey =>
      'inventory_shelf_location_drafts_${AppConfig.environmentName}_'
              '${widget.session['user_id'] ?? widget.session['customer_id'] ?? 'unknown'}_'
              '${widget.session['role'] ?? 'unknown'}_'
              '${widget.session['warehouse_id'] ?? widget.session['branch_id'] ?? ''}'
          .replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');

  bool _canViewShelfLocation(AppRole role) => const {
        AppRole.admin,
        AppRole.manager,
        AppRole.accountant,
        AppRole.warehouse,
      }.contains(role);

  String _normalizeShelfLocation(String value) =>
      value.trim().replaceAll(RegExp(r'\s+'), ' ');

  Product _withShelfLocation(Product product, String location) =>
      Product.fromJson({
        ...product.toJson(),
        'shelf_location': location,
      });

  Future<void> _loadShelfLocationDrafts() async {
    final preferences = await SharedPreferences.getInstance();
    var raw = preferences.getString(_shelfDraftsKey);
    if (raw == null) {
      final previousKey =
          'inventory_shelf_location_drafts_${widget.session['user_id'] ?? 'unknown'}';
      raw = preferences.getString(previousKey);
      if (raw != null) {
        await preferences.remove(previousKey);
      }
    }
    if (raw == null || raw.trim().isEmpty) {
      _pendingShelfLocations.clear();
      return;
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('مسودة مواقع الرف غير صالحة');
    }
    _pendingShelfLocations.clear();
    _shelfExpectedVersions.clear();
    if (decoded['items'] is Map) {
      _pendingShelfRequestId = decoded['request_id']?.toString();
      for (final entry in (decoded['items'] as Map).entries) {
        final value = entry.value;
        if (value is Map) {
          _pendingShelfLocations[entry.key.toString()] =
              _normalizeShelfLocation(
            value['shelf_location']?.toString() ?? '',
          );
          final version = int.tryParse(
            value['expected_version']?.toString() ?? '',
          );
          if (version != null) {
            _shelfExpectedVersions[entry.key.toString()] = version;
          }
        } else {
          _pendingShelfLocations[entry.key.toString()] =
              _normalizeShelfLocation(value.toString());
        }
      }
    } else {
      // Read drafts saved by the earlier single-item editor.
      _pendingShelfLocations.addAll(decoded.map((key, value) => MapEntry(
            key.toString(),
            _normalizeShelfLocation(value.toString()),
          )));
      _pendingShelfRequestId = null;
    }
  }

  Future<void> _saveShelfLocationDrafts() async {
    final preferences = await SharedPreferences.getInstance();
    if (_pendingShelfLocations.isEmpty) {
      await preferences.remove(_shelfDraftsKey);
    } else {
      final saved = await preferences.setString(
        _shelfDraftsKey,
        jsonEncode({
          'request_id': _pendingShelfRequestId,
          'items': {
            for (final entry in _pendingShelfLocations.entries)
              entry.key: {
                'shelf_location': entry.value,
                if (_shelfExpectedVersions[entry.key] != null)
                  'expected_version': _shelfExpectedVersions[entry.key],
              },
          },
        }),
      );
      if (!saved) throw StateError('تعذر حفظ مسودة موقع الرف محليًا');
    }
  }

  List<Product> _applyShelfLocationDrafts(List<Product> products) =>
      products.map((product) {
        final pending = _pendingShelfLocations[product.code];
        if (pending != null) {
          _serverShelfLocations.putIfAbsent(
            product.code,
            () => product.shelfLocation,
          );
          _shelfExpectedVersions.putIfAbsent(
            product.code,
            () => product.version,
          );
        }
        return pending == null ? product : _withShelfLocation(product, pending);
      }).toList();

  Future<void> _discardShelfLocationDrafts() async {
    if (_pendingShelfLocations.isEmpty || _shelfSaving) return;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تجاهل تعديلات مواقع الرف؟'),
        content: Text(
          'سيتم تجاهل تعديلات ${_pendingShelfLocations.length} مادة غير محفوظة.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('متابعة التعديل'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('تجاهل'),
          ),
        ],
      ),
    );
    if (discard != true) return;
    setState(() {
      final old = Map<String, String>.from(_pendingShelfLocations);
      _pendingShelfLocations.clear();
      _shelfExpectedVersions.clear();
      _pendingShelfRequestId = null;
      _products = _products
          .map((product) => old.containsKey(product.code)
              ? _withShelfLocation(
                  product,
                  _serverShelfLocations[product.code] ?? product.shelfLocation,
                )
              : product)
          .toList();
      _searchIndex = SmartProductSearchIndex(_products);
    });
    await _saveShelfLocationDrafts();
  }

  Future<void> _confirmLeavingShelfDrafts() async {
    if (!mounted || _pendingShelfLocations.isEmpty) return;
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تعديلات غير محفوظة'),
        content: Text(
          'لديك ${_pendingShelfLocations.length} تعديل محفوظ كمسودة على هذا الجهاز. '
          'هل تريد الخروج مع الاحتفاظ بها؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('البقاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('الخروج والاحتفاظ'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) {
      setState(() => _leavingWithShelfDrafts = true);
      Navigator.of(context).pop();
    }
  }

  final Map<String, String> _serverShelfLocations = {};

  Future<void> _saveShelfLocations() async {
    if (_shelfSaving || _pendingShelfLocations.isEmpty) return;
    setState(() => _shelfSaving = true);
    final submitted = Map<String, String>.from(_pendingShelfLocations);
    _pendingShelfRequestId ??= ClientRequestId.create();
    try {
      await _saveShelfLocationDrafts();
      final response = await ApiService().products.updateProductLocations(
            requestId: _pendingShelfRequestId!,
            items: submitted.entries
                .map((entry) => {
                      'code': entry.key,
                      'shelf_location': entry.value,
                      'expected_version':
                          _shelfExpectedVersions[entry.key] ?? 0,
                    })
                .toList(growable: false),
          );
      final rawResults = response['results'];
      if (rawResults is! List) {
        throw const FormatException('نتيجة حفظ مواقع الرف غير صالحة');
      }
      final results =
          rawResults.whereType<Map>().map(Map<String, dynamic>.from);
      final savedCodes = <String>{};
      final failures = <String>[];
      final resultCodes = <String>{};
      for (final result in results) {
        final code = result['code']?.toString() ?? '';
        if (code.isNotEmpty) resultCodes.add(code);
        if (result['success'] == true && submitted.containsKey(code)) {
          savedCodes.add(code);
          _serverShelfLocations[code] = submitted[code]!;
          final version = int.tryParse(result['version']?.toString() ?? '');
          if (version != null) _shelfExpectedVersions[code] = version;
        } else if (code.isNotEmpty) {
          failures.add(
            '${result['name'] ?? code}: ${result['message'] ?? 'تعذر الحفظ'}',
          );
        }
      }
      for (final code in submitted.keys) {
        if (!resultCodes.contains(code)) {
          failures.add('$code: لم تصل نتيجة الحفظ');
        }
      }
      if (savedCodes.isEmpty && failures.isEmpty) {
        throw const FormatException('لم تصل نتيجة لكل مادة');
      }
      if (!mounted) return;
      setState(() {
        for (final code in savedCodes) {
          if (_pendingShelfLocations[code] == submitted[code]) {
            _pendingShelfLocations.remove(code);
          }
        }
        _pendingShelfRequestId = null;
        _products = _products
            .map((product) => savedCodes.contains(product.code)
                ? _withShelfLocation(
                    product,
                    _serverShelfLocations[product.code]!,
                  )
                : product)
            .toList();
        _searchIndex = SmartProductSearchIndex(_products);
      });
      await _saveShelfLocationDrafts();
      final cached = await ApiService().getCachedProductsSnapshot();
      if (cached != null) {
        final updatedProducts = cached.products.map((item) {
          final product = Map<String, dynamic>.from(item);
          final code = product['code']?.toString() ?? '';
          if (savedCodes.contains(code)) {
            product['shelf_location'] = _serverShelfLocations[code];
            final version = _shelfExpectedVersions[code];
            if (version != null) product['version'] = version;
          }
          return product;
        }).toList(growable: false);
        await ApiService().cacheProducts(updatedProducts);
      }
      if (!mounted) return;
      if (failures.isEmpty) {
        AppToast.show(
            context, 'تم حفظ مواقع ${savedCodes.length} مادة دفعة واحدة');
      } else {
        AppToast.show(
          context,
          'حُفظت ${savedCodes.length} مادة وبقي ${failures.length} دون حفظ: '
          '${failures.take(2).join('؛ ')}',
          isError: true,
        );
      }
    } on ApiException catch (error) {
      if (!error.transportFailure && !error.retryable) {
        _pendingShelfRequestId = null;
        await _saveShelfLocationDrafts();
      }
      if (!mounted) return;
      AppToast.show(
        context,
        'تعذر حفظ مواقع الرف؛ بقيت المسودة محفوظة: ${error.message}',
        isError: true,
      );
    } catch (error) {
      if (mounted) {
        AppToast.show(
          context,
          'تعذر حفظ مواقع الرف؛ بقيت المسودة محفوظة: $error',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _shelfSaving = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _stock = StockProvider(storageScope: _stockDraftScope);
    _stock.addListener(_onStockChanged);
    _stock.restoreDraft();
    _fetchInventory();
  }

  void _onStockChanged() {
    if (mounted) setState(() {});
  }

  StockStatus _stockStatusFor(num quantity, {double minimum = 0}) {
    if (quantity <= 0) return StockStatus.out;
    if (isLowStock(quantity.toDouble(), minimum)) return StockStatus.low;
    return StockStatus.ok;
  }

  String _statusLabel(StockStatus status) => switch (status) {
        StockStatus.out => 'الرصيد نافد',
        StockStatus.low => 'رصيد منخفض',
        StockStatus.ok => 'رصيد فعلي',
      };

  Color _statusColor(BuildContext context, StockStatus status) {
    final scheme = Theme.of(context).colorScheme;
    return switch (status) {
      StockStatus.out => scheme.error,
      StockStatus.low => Colors.orange.shade800,
      StockStatus.ok => Colors.green.shade700,
    };
  }

  bool _matchesStatusFilter(Product p) {
    final quantity = p.stockQuantity ?? p.quantity;
    return switch (_statusFilter) {
      'low' =>
        _stockStatusFor(quantity, minimum: p.minimumStock) == StockStatus.low,
      'out' => _stockStatusFor(quantity) == StockStatus.out,
      'unavailable' => p.availableForSale <= 0,
      'reserved' => p.reservedQuantity > 0,
      'negative' => quantity < 0,
      _ => true,
    };
  }

  int _compareProducts(Product a, Product b) {
    switch (_sortBy) {
      case 'code':
        return a.code.compareTo(b.code);
      case 'quantity':
        return (b.stockQuantity ?? b.quantity)
            .compareTo(a.stockQuantity ?? a.quantity);
      default:
        return a.name.compareTo(b.name);
    }
  }

  String _formatQty(num value) => value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toStringAsFixed(2);

  Map<String, double> _inventoryValueByCurrency(List<Product> products) {
    final totals = <String, double>{};
    for (final p in products) {
      final quantity = p.stockQuantity ?? p.quantity;
      if (quantity <= 0 || !p.priceConfigured) continue;
      totals.update(
        p.currency,
        (value) => value + p.price * quantity,
        ifAbsent: () => p.price * quantity,
      );
    }
    return totals;
  }

  Widget _summaryTile(
      ThemeData theme, String label, String value, Color color) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.bold, color: color),
          ),
          Text(label, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }

  Widget _buildSummary(ThemeData theme, {required bool showPrices}) {
    var outCount = 0;
    var lowCount = 0;
    for (final p in _products) {
      switch (_stockStatusFor(p.stockQuantity ?? p.quantity,
          minimum: p.minimumStock)) {
        case StockStatus.out:
          outCount++;
        case StockStatus.low:
          lowCount++;
        case StockStatus.ok:
          break;
      }
    }
    final values = showPrices
        ? _inventoryValueByCurrency(_products)
        : const <String, double>{};
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          children: [
            Row(
              children: [
                _summaryTile(
                    theme,
                    'المواد',
                    formatGroupedNumber(_products.length),
                    theme.colorScheme.primary),
                _summaryTile(theme, 'رصيد منخفض', formatGroupedNumber(lowCount),
                    Colors.orange.shade800),
                _summaryTile(theme, 'الرصيد نافد',
                    formatGroupedNumber(outCount), theme.colorScheme.error),
              ],
            ),
            if (values.isNotEmpty) ...[
              const Divider(height: 16),
              Text(
                'قيمة المخزون (بسعر البيع): ${values.entries.map((e) => formatMoneyGrouped(e.value, currency: e.key)).join(' • ')}',
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStatusChips() {
    const filters = [
      ('all', 'الكل'),
      ('low', 'رصيد منخفض'),
      ('out', 'الرصيد نافد'),
      ('unavailable', 'غير متاح للبيع'),
      ('reserved', 'محجوز'),
      ('negative', 'سالب'),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          for (final (value, label) in filters)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 8),
              child: ChoiceChip(
                label: Text(label),
                selected: _statusFilter == value,
                onSelected: (_) => setState(() => _statusFilter = value),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _exportCsv(
    List<Product> products, {
    required bool showPrices,
    required bool includeShelfLocation,
  }) async {
    if (products.isEmpty) {
      AppToast.show(context, 'لا توجد مواد للتصدير');
      return;
    }
    final headers = [
      'الكود',
      'الاسم',
      'الوحدة',
      'المجموعة',
      'المجموعة الفرعية',
      'الكمية',
      'المحجوز',
      'المتاح للبيع',
      'حالة الرصيد الفعلي',
      if (includeShelfLocation) 'مكان الرف',
      if (showPrices) ...['السعر', 'العملة'],
    ];
    final rows = products.map((p) {
      final quantity = p.stockQuantity ?? p.quantity;
      return <String>[
        p.code,
        p.name,
        p.unit,
        p.group,
        p.subGroup,
        _formatQty(quantity),
        _formatQty(p.reservedQuantity),
        _formatQty(p.availableForSale),
        _statusLabel(_stockStatusFor(quantity, minimum: p.minimumStock)),
        if (includeShelfLocation) p.shelfLocation,
        if (showPrices) ...[p.price.toStringAsFixed(2), p.currency],
      ];
    });
    try {
      await shareCsvFile(
        buildCsv(headers, rows),
        fileName: 'inventory_${DateTime.now().millisecondsSinceEpoch}.csv',
      );
    } catch (e) {
      if (mounted) {
        AppToast.show(context, 'تعذر تصدير المخزون: $e', isError: true);
      }
    }
  }

  Future<void> _openDuplicateScan() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const StockDuplicatesScreen()),
    );
    if (code == null || code.isEmpty || !mounted) return;
    _search.text = code;
    setState(() => _query = code);
  }

  Future<void> _openPasteImport(bool isAdmin) async {
    final added = await showStockPasteImportDialog(
      context,
      provider: _stock,
      products: _products,
    );
    if (added != null && added > 0 && mounted) {
      await _openReview(isAdmin);
    }
  }

  Future<void> _openStocktake(List<Product> products, bool isAdmin) async {
    final added = await Navigator.push<int>(
      context,
      MaterialPageRoute(
        builder: (_) => StocktakeScreen(provider: _stock, products: products),
      ),
    );
    if (added != null && added > 0 && mounted) {
      await _openReview(isAdmin);
    }
  }

  Future<void> _openReview(bool isAdmin) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => StockReviewScreen(provider: _stock, isAdmin: isAdmin),
      ),
    );
    if (saved == true && mounted) {
      await _refreshAfterInventoryMutation();
    }
  }

  void _openBatches() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StockBatchesScreen(
          provider: _stock,
          canUndo: PermissionHelper.fromString(
                widget.session['role']?.toString() ?? 'user',
              ) ==
              AppRole.admin,
        ),
      ),
    );
  }

  Future<void> _openAddProduct(AppRole role) async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AddProductScreen(
          role: role,
          existingProducts: _products,
        ),
      ),
    );
    if (added == true && mounted) {
      await _refreshAfterInventoryMutation();
    }
  }

  Future<void> _openEditProduct(AppRole role, Product product) async {
    if (!PermissionHelper.canEditProduct(role)) return;
    final updated = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AddProductScreen(
          role: role,
          existingProducts: _products,
          product: product,
        ),
      ),
    );
    if (updated == true && mounted) {
      await _refreshAfterInventoryMutation();
    }
  }

  Future<void> _editShelfLocation(Product product) async {
    final controller = TextEditingController(text: product.shelfLocation);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('مكان الرف: ${product.name}'),
        content: TextField(
          controller: controller,
          maxLength: 60,
          maxLengthEnforcement: MaxLengthEnforcement.enforced,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'مكان الرف',
            hintText: 'ممر 3 - رف B - طابق 2',
            prefixIcon: Icon(Icons.location_on_outlined),
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () {
              final location = _normalizeShelfLocation(controller.text);
              if (location.length > 60) {
                AppToast.show(context, 'مكان الرف يجب ألا يتجاوز 60 حرفًا');
                return;
              }
              Navigator.pop(dialogContext, location);
            },
            child: const Text('إضافة للمسودة'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null || !mounted) return;
    _serverShelfLocations.putIfAbsent(
      product.code,
      () => _products
          .firstWhere((item) => item.code == product.code,
              orElse: () => product)
          .shelfLocation,
    );
    if (result == (_serverShelfLocations[product.code] ?? '')) {
      _pendingShelfLocations.remove(product.code);
      _shelfExpectedVersions.remove(product.code);
      if (_pendingShelfLocations.isEmpty) _pendingShelfRequestId = null;
    } else {
      if (_pendingShelfLocations[product.code] != result) {
        _pendingShelfRequestId = null;
      }
      _shelfExpectedVersions.putIfAbsent(
        product.code,
        () => product.version,
      );
      _pendingShelfLocations[product.code] = result;
    }
    setState(() {
      _products = _products
          .map((item) => item.code == product.code
              ? _withShelfLocation(item, result)
              : item)
          .toList();
    });
    await _saveShelfLocationDrafts();
    if (mounted) {
      AppToast.show(
        context,
        _pendingShelfLocations.containsKey(product.code)
            ? 'تمت إضافة التعديل للمسودة'
            : 'أُلغي التعديل؛ القيمة لم تتغير',
      );
    }
  }

  Future<void> _fetchInventory() {
    if (_fetchRequest != null) return _fetchRequest!;
    final request = _performFetchInventory();
    _fetchRequest = request;
    return request.whenComplete(() => _fetchRequest = null);
  }

  Future<void> _refreshAfterInventoryMutation() async {
    try {
      await ApiService().invalidateCachedProductsSnapshot();
    } catch (error) {
      debugPrint('Inventory cache invalidation failed: ${error.runtimeType}');
    }
    if (!mounted) return;
    setState(() => _lastUpdated = null);
    await _fetchInventory();
  }

  Future<void> _performFetchInventory() async {
    final token = ApiService().token;
    if (_products.isEmpty) setState(() => _isLoading = true);
    setState(() {
      _isRefreshing = true;
      _error = null;
    });
    try {
      await _loadShelfLocationDrafts();
      final cached = await ApiService().getCachedProductsSnapshot();
      if (token != ApiService().token) {
        throw StateError('تغير الحساب أثناء تحميل المخزون');
      }
      if (_products.isEmpty && cached != null && mounted) {
        final cachedProducts =
            cached.products.map(Product.fromJson).toList(growable: false);
        _serverShelfLocations
          ..clear()
          ..addEntries(cachedProducts.map(
            (product) => MapEntry(product.code, product.shelfLocation),
          ));
        final visible = _applyShelfLocationDrafts(cachedProducts);
        setState(() {
          _products = visible;
          _searchIndex = SmartProductSearchIndex(visible);
          _lastUpdated = cached.updatedAt;
          _isLoading = false;
        });
      }
      try {
        final data = await ApiService()
            .products
            .getProducts(forceRefresh: true)
            .timeout(const Duration(seconds: 35));
        if (token != ApiService().token) {
          throw StateError('تغير الحساب أثناء تحميل المخزون');
        }
        final list = data['products'] ?? data['data'];
        if (list is! List) {
          throw const FormatException(
              'استجابة المنتجات لا تحتوي على قائمة صالحة');
        }
        final serverProducts = list.map((p) {
          if (p is! Map) throw const FormatException('بيانات منتج غير صالحة');
          return Product.fromJson(Map<String, dynamic>.from(p));
        }).toList();
        _serverShelfLocations
          ..clear()
          ..addEntries(serverProducts.map(
            (product) => MapEntry(product.code, product.shelfLocation),
          ));
        final products = _applyShelfLocationDrafts(serverProducts);
        if (mounted) {
          setState(() {
            _products = products;
            _searchIndex = SmartProductSearchIndex(products);
            _lastUpdated = DateTime.now();
            _error = null;
          });
        }
      } catch (error) {
        if (token != ApiService().token) rethrow;
        final networkFailure = error is TimeoutException ||
            error is SocketException ||
            (error is ApiException && error.transportFailure);
        if (!networkFailure) {
          rethrow;
        }
        if (mounted) {
          final lastUpdated = _lastUpdated;
          setState(() {
            _error = lastUpdated == null
                ? 'تعذر تحديث المخزون'
                : 'تعذر التحديث، تعرض آخر نسخة بتاريخ '
                    '${MaterialLocalizations.of(context).formatMediumDate(lastUpdated)} '
                    '${TimeOfDay.fromDateTime(lastUpdated).format(context)}';
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = _products.isEmpty ? e.toString() : 'تعذر تحديث المخزون';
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
  void dispose() {
    _searchDebounce?.cancel();
    _search.dispose();
    _stock.removeListener(_onStockChanged);
    _stock.dispose();
    super.dispose();
  }

  void _showAdjustDialog(Product p) {
    final qtyCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    bool isAdding = true;
    bool saving = false;
    String? clientRequestId;

    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => PopScope(
          canPop: !saving,
          child: AlertDialog(
            title: Text('تعديل مخزون: ${p.name}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('المخزون الحالي: ${p.quantity}'),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: ChoiceChip(
                        label: const Text('إضافة (+)'),
                        selected: isAdding,
                        onSelected: (val) =>
                            setDialogState(() => isAdding = true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ChoiceChip(
                        label: const Text('خصم (-)'),
                        selected: !isAdding,
                        onSelected: (val) =>
                            setDialogState(() => isAdding = false),
                      ),
                    ),
                  ],
                ),
                TextField(
                  controller: qtyCtrl,
                  inputFormatters: const [
                    ThousandsSeparatorInputFormatter(),
                  ],
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'الكمية'),
                ),
                TextField(
                  controller: noteCtrl,
                  decoration:
                      const InputDecoration(labelText: 'ملاحظات (اختياري)'),
                ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: saving ? null : () => Navigator.pop(context),
                  child: const Text('إلغاء')),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        final qty = tryParseFormattedNumber(qtyCtrl.text);
                        if (qty == null ||
                            !qty.isFinite ||
                            qty <= 0 ||
                            noteCtrl.text.trim().isEmpty) {
                          AppToast.show(
                              context, 'أدخل كمية موجبة وسبب التسوية');
                          return;
                        }

                        setDialogState(() => saving = true);
                        clientRequestId ??= ClientRequestId.create();

                        final pageContext = this.context;
                        final navigator = Navigator.of(context);

                        try {
                          await ApiService().post({
                            'action': 'adjust_inventory',
                            'code': p.code,
                            'quantity': isAdding ? qty : -qty,
                            'type': isAdding ? 'receipt' : 'adjustment',
                            'note': noteCtrl.text,
                            'client_request_id': clientRequestId,
                          });

                          navigator.pop();
                          await _refreshAfterInventoryMutation();
                          if (pageContext.mounted) {
                            AppToast.show(pageContext, 'تم تحديث المخزون');
                          }
                        } catch (e) {
                          if (e is! ApiException ||
                              (!e.transportFailure && !e.retryable)) {
                            clientRequestId = null;
                          }
                          if (context.mounted) {
                            setDialogState(() => saving = false);
                          }
                          if (pageContext.mounted) {
                            AppToast.show(pageContext, 'خطأ: $e',
                                isError: true);
                          }
                        }
                      },
                child: saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('حفظ'),
              ),
            ],
          ),
        ),
      ),
    );
    Navigator.of(context, rootNavigator: true).push(route);
    route.completed.whenComplete(() {
      qtyCtrl.dispose();
      noteCtrl.dispose();
    });
  }

  void _showStockStatusDialog(Product product) {
    final isolatedController =
        TextEditingController(text: product.isolatedQuantity.toString());
    final damagedController =
        TextEditingController(text: product.damagedQuantity.toString());
    final inboundController =
        TextEditingController(text: product.expectedInboundQuantity.toString());
    final noteController = TextEditingController();
    var saving = false;
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('حالة المخزون: ${product.name}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                    'الموجود الفعلي: ${product.stockQuantity ?? product.quantity}'),
                const SizedBox(height: 8),
                TextField(
                  controller: isolatedController,
                  keyboardType: TextInputType.number,
                  inputFormatters: const [ThousandsSeparatorInputFormatter()],
                  decoration: InputDecoration(
                    labelText: 'الكمية المعزولة',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: damagedController,
                  keyboardType: TextInputType.number,
                  inputFormatters: const [ThousandsSeparatorInputFormatter()],
                  decoration: const InputDecoration(
                    labelText: 'الكمية التالفة',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: inboundController,
                  keyboardType: TextInputType.number,
                  inputFormatters: const [ThousandsSeparatorInputFormatter()],
                  decoration: const InputDecoration(
                    labelText: 'الوارد المتوقع',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: noteController,
                  minLines: 2,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'سبب التحديث (مطلوب)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(context),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      final isolated =
                          tryParseFormattedNumber(isolatedController.text);
                      final damaged =
                          tryParseFormattedNumber(damagedController.text);
                      final inbound =
                          tryParseFormattedNumber(inboundController.text);
                      if (isolated == null ||
                          damaged == null ||
                          inbound == null ||
                          isolated < 0 ||
                          damaged < 0 ||
                          inbound < 0 ||
                          noteController.text.trim().length < 3) {
                        AppToast.show(
                            context, 'تحقق من الكميات والسبب المطلوب');
                        return;
                      }
                      setDialogState(() => saving = true);
                      final pageContext = this.context;
                      final navigator = Navigator.of(context);
                      try {
                        await ApiService().post({
                          'action': 'inventory_stock_status_update',
                          'code': product.code,
                          'isolated_quantity': isolated,
                          'damaged_quantity': damaged,
                          'expected_inbound_quantity': inbound,
                          'expected_version': product.version,
                          'note': noteController.text.trim(),
                        });
                        navigator.pop();
                        await _refreshAfterInventoryMutation();
                        if (pageContext.mounted) {
                          AppToast.show(pageContext, 'تم تحديث حالة المخزون');
                        }
                      } catch (e) {
                        if (context.mounted) {
                          setDialogState(() => saving = false);
                        }
                        if (pageContext.mounted) {
                          AppToast.show(pageContext, 'تعذر تحديث المخزون: $e',
                              isError: true);
                        }
                      }
                    },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    Navigator.of(context, rootNavigator: true).push(route);
    route.completed.whenComplete(() {
      isolatedController.dispose();
      damagedController.dispose();
      inboundController.dispose();
      noteController.dispose();
    });
  }

  Future<void> _showReservationPolicyDialog() async {
    try {
      final response = await ApiService().post({
        'action': 'order_reservation_settings_get',
      });
      if (!mounted) return;
      final initialHours = int.tryParse(
            (response['reservation_hours'] ?? '').toString(),
          ) ??
          48;
      final controller = TextEditingController(text: '$initialHours');
      final hours = await showDialog<int>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('سياسة مدة الحجز'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'مدة الحجز بالساعات',
              helperText: 'من ساعة إلى 720 ساعة',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () {
                final value = int.tryParse(controller.text.trim());
                if (value == null || value < 1 || value > 720) {
                  AppToast.show(context, 'أدخل مدة صحيحة بين 1 و720 ساعة');
                  return;
                }
                Navigator.pop(context, value);
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      );
      controller.dispose();
      if (hours == null || !mounted) return;
      await ApiService().post({
        'action': 'order_reservation_settings_update',
        'reservation_hours': hours,
      });
      if (!mounted) return;
      AppToast.show(context, 'تم تحديث مدة الحجز إلى $hours ساعة');
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, 'تعذر تحديث سياسة الحجز: $e', isError: true);
    }
  }

  /// تعديل حد إعادة الطلب (للمدير فقط، الصلاحية تُتحقق في Code.gs أيضاً)
  void _showMinimumDialog(Product p) {
    final ctrl = TextEditingController(
        text: p.minimumStock > 0 ? p.minimumStock.toStringAsFixed(0) : '');

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('حد إعادة الطلب: ${p.name}'),
        content: TextField(
          controller: ctrl,
          inputFormatters: const [
            ThousandsSeparatorInputFormatter(),
          ],
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'الحد الأدنى للكمية (0 لإلغائه)',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إلغاء')),
          FilledButton(
            onPressed: () async {
              final parsed = tryParseFormattedNumber(ctrl.text);
              if (parsed == null || parsed < 0) {
                AppToast.show(context, 'أدخل رقماً صحيحاً غير سالب');
                return;
              }
              final navigator = Navigator.of(context);
              final pageContext = this.context;
              try {
                await ApiService().admin.updateProductMinimum(
                      code: p.code,
                      minimumStock: parsed.toDouble(),
                    );
                if (!mounted) return;
                navigator.pop();
                if (pageContext.mounted) {
                  AppToast.show(pageContext, 'تم تحديث حد إعادة الطلب');
                }
                await _refreshAfterInventoryMutation();
              } catch (e) {
                if (!pageContext.mounted) return;
                AppToast.show(pageContext, 'تعذر تحديث الحد: $e',
                    isError: true);
              }
            },
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
  }

  void _showLowStockRequestDialog(Product p) {
    final qtyCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('طلب نواقص: ${p.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: qtyCtrl,
              inputFormatters: const [
                ThousandsSeparatorInputFormatter(),
              ],
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'الكمية المطلوبة'),
            ),
            TextField(
              controller: noteCtrl,
              decoration: const InputDecoration(labelText: 'ملاحظات إضافية'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إلغاء')),
          FilledButton(
            onPressed: () async {
              final qty = tryParseFormattedNumber(qtyCtrl.text) ?? 0;
              if (qty <= 0) return;

              final navigator = Navigator.of(context);
              final pageContext = this.context;
              try {
                await ApiService().post({
                  'action': 'createLowStockRequest',
                  'code': p.code,
                  'requested_qty': qty,
                  'note': noteCtrl.text,
                });
                if (!mounted) return;
                navigator.pop();
                if (pageContext.mounted) {
                  AppToast.show(pageContext, 'تم إرسال طلب النواقص للمسؤول');
                }
              } catch (e) {
                if (!mounted) return;
                if (pageContext.mounted) {
                  AppToast.show(pageContext, 'خطأ: $e', isError: true);
                }
              }
            },
            child: const Text('إرسال الطلب'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final role = PermissionHelper.fromString(
      widget.session['role']?.toString() ?? 'user',
    );
    final canAdjust = role == AppRole.admin;
    final canManageStockStatus = const {
      AppRole.admin,
      AppRole.manager,
      AppRole.warehouse,
    }.contains(role);
    final groups = _products
        .map((p) => p.group)
        .where((g) => g.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    if (_group != null && !groups.contains(_group)) groups.add(_group!);
    final subGroups = _products
        .where((p) => _group == null || p.group == _group)
        .map((p) => p.subGroup)
        .where((g) => g.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    if (_subGroup != null && !subGroups.contains(_subGroup)) {
      subGroups.add(_subGroup!);
    }
    final showPrices = role == AppRole.admin || role == AppRole.accountant;
    final query = _query.trim().toLowerCase();
    final searchMatches = <String, Product>{
      for (final product in _searchIndex.search(_query)) product.code: product,
      if (query.isNotEmpty)
        for (final product in _products)
          if (product.shelfLocation.toLowerCase().contains(query))
            product.code: product,
    }.values;
    final filtered = searchMatches.where((p) {
      return _matchesStatusFilter(p) &&
          (_group == null || p.group == _group) &&
          (_subGroup == null || p.subGroup == _subGroup);
    }).toList();
    if (_query.trim().isEmpty) filtered.sort(_compareProducts);
    return PopScope(
      canPop: _pendingShelfLocations.isEmpty || _leavingWithShelfDrafts,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _pendingShelfLocations.isNotEmpty) {
          _confirmLeavingShelfDrafts();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('المخزون'),
          actions: [
            if (PermissionHelper.canAddProduct(role))
              IconButton(
                tooltip: 'إضافة مادة',
                onPressed: () => _openAddProduct(role),
                icon: const Icon(Icons.add_box_outlined),
              ),
            if (canManageStockStatus && role == AppRole.admin)
              IconButton(
                tooltip: 'طلبات التعديل',
                onPressed: _openBatches,
                icon: const Icon(Icons.fact_check_outlined),
              ),
            if (role == AppRole.admin || role == AppRole.manager)
              IconButton(
                tooltip: 'سياسة مدة الحجز',
                onPressed: _showReservationPolicyDialog,
                icon: const Icon(Icons.timer_outlined),
              ),
            PopupMenuButton<String>(
              tooltip: 'خيارات',
              onSelected: (value) {
                if (value == 'export') {
                  _exportCsv(
                    filtered,
                    showPrices: showPrices,
                    includeShelfLocation: _canViewShelfLocation(role),
                  );
                } else if (value == 'stocktake') {
                  _openStocktake(filtered, role == AppRole.admin);
                } else if (value == 'duplicates') {
                  _openDuplicateScan();
                } else if (value == 'paste_import') {
                  _openPasteImport(role == AppRole.admin);
                }
              },
              itemBuilder: (context) => [
                const PopupMenuItem(
                    value: 'export', child: Text('تصدير CSV (المفلتر)')),
                if (canManageStockStatus)
                  const PopupMenuItem(
                      value: 'stocktake', child: Text('جرد المواد المعروضة')),
                if (canManageStockStatus)
                  const PopupMenuItem(
                      value: 'paste_import',
                      child: Text('استيراد من CSV (لصق)')),
                if (role == AppRole.admin)
                  const PopupMenuItem(
                      value: 'duplicates', child: Text('كشف التكرارات')),
              ],
            ),
          ],
        ),
        bottomNavigationBar: canManageStockStatus && _stock.hasDraft
            ? StockDraftBar(
                provider: _stock,
                onReview: () => _openReview(role == AppRole.admin),
              )
            : null,
        body: Column(
          children: [
            if (_products.isNotEmpty)
              _buildSummary(theme, showPrices: showPrices),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      decoration: InputDecoration(
                        hintText: _canViewShelfLocation(role)
                            ? 'بحث بالاسم أو الرمز أو مكان الرف'
                            : 'بحث بالاسم أو رمز المادة',
                        prefixIcon: Icon(Icons.search),
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (value) {
                        _searchDebounce?.cancel();
                        _searchDebounce = Timer(
                          const Duration(milliseconds: 220),
                          () {
                            if (mounted) setState(() => _query = value);
                          },
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 4),
                  PopupMenuButton<String>(
                    tooltip: 'ترتيب',
                    icon: const Icon(Icons.sort),
                    initialValue: _sortBy,
                    onSelected: (value) => setState(() => _sortBy = value),
                    itemBuilder: (context) => const [
                      PopupMenuItem(value: 'name', child: Text('ترتيب بالاسم')),
                      PopupMenuItem(value: 'code', child: Text('ترتيب بالرمز')),
                      PopupMenuItem(
                          value: 'quantity', child: Text('ترتيب بالكمية')),
                    ],
                  ),
                ],
              ),
            ),
            _buildStatusChips(),
            const SizedBox(height: 4),
            if (_isRefreshing && _products.isNotEmpty)
              const LinearProgressIndicator(minHeight: 2),
            if (_lastUpdated != null && _products.isNotEmpty)
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    'آخر تحديث: ${MaterialLocalizations.of(context).formatMediumDate(_lastUpdated!)} '
                    '${TimeOfDay.fromDateTime(_lastUpdated!).format(context)}',
                    style: theme.textTheme.labelSmall,
                  ),
                ),
              ),
            if (_pendingShelfLocations.isNotEmpty)
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_pendingShelfLocations.length} تعديل موقع رف غير محفوظ',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    TextButton(
                      onPressed:
                          _shelfSaving ? null : _discardShelfLocationDrafts,
                      child: const Text('تجاهل'),
                    ),
                    AsyncActionButton(
                      enabled: !_shelfSaving,
                      onPressed: _saveShelfLocations,
                      child: const Text('حفظ'),
                    ),
                  ],
                ),
              ),
            Wrap(
              spacing: 12,
              children: [
                DropdownButton<String>(
                  value: _group,
                  hint: const Text('المجموعة'),
                  items: groups
                      .map((group) =>
                          DropdownMenuItem(value: group, child: Text(group)))
                      .toList(),
                  onChanged: (value) => setState(() {
                    _group = value;
                    _subGroup = null;
                  }),
                ),
                DropdownButton<String>(
                  value: _subGroup,
                  hint: const Text('المجموعة الفرعية'),
                  items: subGroups
                      .map((group) =>
                          DropdownMenuItem(value: group, child: Text(group)))
                      .toList(),
                  onChanged: (value) => setState(() => _subGroup = value),
                ),
                if (_group != null || _subGroup != null)
                  TextButton(
                      onPressed: () => setState(() {
                            _group = null;
                            _subGroup = null;
                          }),
                      child: const Text('مسح')),
              ],
            ),
            if (_isLoading && _products.isNotEmpty)
              const LinearProgressIndicator(minHeight: 2),
            if (_error != null && _products.isNotEmpty)
              MaterialBanner(
                  content: Text('تعذر تحديث المخزون: $_error'),
                  actions: [
                    TextButton(
                        onPressed: _fetchInventory,
                        child: const Text('إعادة المحاولة')),
                  ]),
            Expanded(
              child: _isLoading && _products.isEmpty
                  ? const ProductSkeletonWidget(isGrid: false)
                  : _error != null && _products.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('تعذر تحميل المخزون:\n$_error',
                                  textAlign: TextAlign.center),
                              const SizedBox(height: 8),
                              FilledButton.icon(
                                onPressed: _fetchInventory,
                                icon: const Icon(Icons.refresh),
                                label: const Text('إعادة المحاولة'),
                              ),
                            ],
                          ),
                        )
                      : RefreshIndicator(
                          onRefresh: _fetchInventory,
                          child: filtered.isEmpty
                              ? Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.inventory_2_outlined,
                                          size: 56,
                                          color: theme
                                              .colorScheme.onSurfaceVariant),
                                      const SizedBox(height: 8),
                                      const Text('لا توجد مواد مطابقة'),
                                      Text(
                                        'جرّب تغيير الفلتر أو البحث',
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                )
                              : ListView.builder(
                                  key: const PageStorageKey(
                                      'inventory-products'),
                                  itemCount: filtered.length,
                                  itemBuilder: (context, index) {
                                    final p = filtered[index];
                                    final quantity =
                                        p.stockQuantity ?? p.quantity;
                                    final status = _stockStatusFor(quantity,
                                        minimum: p.minimumStock);
                                    final statusColor =
                                        _statusColor(context, status);
                                    return StockItemCard(
                                      product: p,
                                      quantity: quantity.toDouble(),
                                      statusLabel: _statusLabel(status),
                                      statusColor: statusColor,
                                      hasDraftLine: _stock.hasLine(p.code),
                                      showPrices: role == AppRole.admin ||
                                          role == AppRole.accountant,
                                      onLongPress: role == AppRole.admin
                                          ? () => _showMinimumDialog(p)
                                          : null,
                                      onEdit:
                                          PermissionHelper.canEditProduct(role)
                                              ? () => _openEditProduct(role, p)
                                              : null,
                                      onEditLocation:
                                          _canViewShelfLocation(role)
                                              ? () => _editShelfLocation(p)
                                              : null,
                                      onTap: () {
                                        if (canManageStockStatus) {
                                          showStockLineSheet(
                                            context,
                                            provider: _stock,
                                            item: StockItem(
                                              product: p,
                                              status: status,
                                            ),
                                          );
                                        } else {
                                          Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (_) =>
                                                  StockHistoryScreen(
                                                productCode: p.code,
                                                productName: p.name,
                                                session: widget.session,
                                              ),
                                            ),
                                          );
                                        }
                                      },
                                      onHistory: () => Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => StockHistoryScreen(
                                            productCode: p.code,
                                            productName: p.name,
                                            session: widget.session,
                                          ),
                                        ),
                                      ),
                                      onLowRequest: (role == AppRole.admin ||
                                              role == AppRole.warehouse)
                                          ? () => _showLowStockRequestDialog(p)
                                          : null,
                                      onAdjust: canAdjust
                                          ? () => _showAdjustDialog(p)
                                          : null,
                                      onStatus: canManageStockStatus
                                          ? () => _showStockStatusDialog(p)
                                          : null,
                                    );
                                  },
                                ),
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
