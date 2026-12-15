import 'package:flutter/material.dart';

import '../app_config.dart';
import '../models/product.dart';
import '../services/api_service.dart';
import '../services/inventory_snapshot_store.dart';
import '../utils/entity_ids.dart';
import '../utils/product_duplicate_check.dart';
import '../utils/permissions.dart';
import '../utils/app_toast.dart';
import '../widgets/async_action_button.dart';

class InventoryReceiptsScreen extends StatefulWidget {
  const InventoryReceiptsScreen({super.key, required this.session});

  final Map<String, dynamic> session;

  @override
  State<InventoryReceiptsScreen> createState() =>
      _InventoryReceiptsScreenState();
}

class _InventoryReceiptsScreenState extends State<InventoryReceiptsScreen> {
  List<Map<String, dynamic>> _movements = [];
  List<Product> _products = [];
  bool _loading = true;
  bool _refreshing = false;
  String? _error;
  DateTime? _lastUpdated;
  String _query = '';
  String? _requestId;
  late final InventorySnapshotStore _snapshotStore;
  Future<void>? _loadRequest;

  Product? _productForCode(String code) {
    for (final product in _products) {
      if (product.code == code) return product;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _snapshotStore = InventorySnapshotStore(
      session: widget.session,
      resource: 'inventory_receipts',
      environment: AppConfig.environmentName,
    );
    _load();
  }

  Future<void> _load() {
    if (_loadRequest != null) return _loadRequest!;
    final request = _performLoad();
    _loadRequest = request;
    return request.whenComplete(() => _loadRequest = null);
  }

  Future<void> _performLoad() async {
    final token = ApiService().token;
    if (_movements.isEmpty) setState(() => _loading = true);
    setState(() {
      _refreshing = true;
      _error = null;
    });
    try {
      final cached = await _snapshotStore.read();
      if (token != ApiService().token) return;
      if (_movements.isEmpty && cached?.data is List && mounted) {
        setState(() {
          _movements = (cached!.data as List)
              .whereType<Map>()
              .map(Map<String, dynamic>.from)
              .toList();
          _lastUpdated = cached.updatedAt;
          _loading = false;
        });
      }
      final cachedProducts = await ApiService().getCachedProductsSnapshot();
      if (_products.isEmpty && cachedProducts != null && mounted) {
        setState(() {
          _products = cachedProducts.products.map(Product.fromJson).toList();
        });
      }
      final response = await ApiService().post({
        'action': 'getInventoryMovements',
        'token': widget.session['token'],
      }).timeout(const Duration(seconds: 35));
      if (token != ApiService().token) return;
      final raw = response['movements'];
      if (raw is! List || raw.any((item) => item is! Map)) {
        throw const FormatException('قائمة حركات المخزون غير صالحة');
      }
      final inventory = await ApiService()
          .products
          .getProducts(forceRefresh: true)
          .timeout(const Duration(seconds: 35));
      final rawProducts = inventory['products'] ?? inventory['data'];
      if (token != ApiService().token) return;
      if (rawProducts is! List || rawProducts.any((item) => item is! Map)) {
        throw const FormatException('قائمة المواد غير صالحة');
      }
      if (!mounted) return;
      setState(() {
        _movements = raw.cast<Map>().map(Map<String, dynamic>.from).toList();
        _products = rawProducts
            .cast<Map>()
            .map((item) => Product.fromJson(Map<String, dynamic>.from(item)))
            .toList();
        _lastUpdated = DateTime.now();
      });
      try {
        await _snapshotStore.write(_movements.take(500).toList());
      } catch (error) {
        debugPrint('Receipt history cache write failed: ${error.runtimeType}');
      }
    } on ApiException catch (error) {
      if (mounted) {
        final lastUpdated = _lastUpdated;
        setState(() => _error = error.transportFailure
            ? lastUpdated == null
                ? 'تعذر التحديث ولا توجد نسخة محفوظة'
                : 'تعذر التحديث، تعرض آخر نسخة بتاريخ '
                    '${MaterialLocalizations.of(context).formatMediumDate(lastUpdated)} '
                    '${TimeOfDay.fromDateTime(lastUpdated).format(context)}'
            : error.message);
      }
    } catch (error) {
      if (mounted) {
        final lastUpdated = _lastUpdated;
        setState(() => _error = lastUpdated == null
            ? 'تعذر تحميل الاستلامات: $error'
            : 'تعذر التحديث، تعرض آخر نسخة بتاريخ '
                '${MaterialLocalizations.of(context).formatMediumDate(lastUpdated)} '
                '${TimeOfDay.fromDateTime(lastUpdated).format(context)}');
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _refreshing = false;
        });
      }
    }
  }

  Future<void> _receive() async {
    if (_products.isEmpty) {
      AppToast.show(context, 'لا توجد مواد متاحة للاستلام', isError: true);
      return;
    }
    Product selected = _products.first;
    final productSearchController = TextEditingController();
    final productSearchFocusNode = FocusNode();
    final quantityController = TextEditingController();
    final noteController = TextEditingController();
    var saving = false;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('تسجيل استلام مواد'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RawAutocomplete<Product>(
                    textEditingController: productSearchController,
                    focusNode: productSearchFocusNode,
                    displayStringForOption: (product) =>
                        '${product.name} (${product.code})',
                    optionsBuilder: (value) {
                      final query = normalizeProductKey(value.text);
                      if (query.isEmpty) return const <Product>[];
                      return _products.where((product) =>
                          normalizeProductKey('${product.name} ${product.code}')
                              .contains(query));
                    },
                    onSelected: (product) {
                      setDialogState(() => selected = product);
                    },
                    fieldViewBuilder:
                        (context, controller, focusNode, onSubmitted) =>
                            TextField(
                      controller: controller,
                      focusNode: focusNode,
                      enabled: !saving,
                      decoration: const InputDecoration(
                        labelText: 'ابحث عن المادة',
                        hintText: 'اكتب رمز المادة أو اسمها',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onSubmitted: (_) => onSubmitted(),
                    ),
                    optionsViewBuilder: (context, onSelected, options) => Align(
                      alignment: Alignment.topLeft,
                      child: Material(
                        elevation: 4,
                        borderRadius: BorderRadius.circular(8),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: 220,
                            maxWidth: MediaQuery.sizeOf(context).width - 48,
                          ),
                          child: ListView.builder(
                            padding: EdgeInsets.zero,
                            shrinkWrap: true,
                            itemCount: options.length,
                            itemBuilder: (context, index) {
                              final product = options.elementAt(index);
                              return ListTile(
                                dense: true,
                                title: Text(product.name),
                                subtitle: Text(product.code),
                                onTap: () => onSelected(product),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(selected.name),
                    subtitle: Text('الرمز: ${selected.code}'),
                  ),
                  TextField(
                    controller: quantityController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'الكمية المستلمة',
                      suffixText: selected.unit,
                    ),
                  ),
                  TextField(
                    controller: noteController,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'ملاحظة (اختياري)',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(dialogContext),
                child: const Text('إلغاء'),
              ),
              AsyncActionButton(
                enabled: !saving,
                onPressed: () async {
                  if (saving) return;
                  final quantity = double.tryParse(
                    quantityController.text.trim().replaceAll(',', '.'),
                  );
                  if (quantity == null || !quantity.isFinite || quantity <= 0) {
                    AppToast.show(context, 'أدخل كمية أكبر من صفر',
                        isError: true);
                    return;
                  }
                  setDialogState(() => saving = true);
                  _requestId ??= ClientRequestId.create();
                  try {
                    final result = await ApiService().post({
                      'action': 'receive_goods',
                      'token': widget.session['token'],
                      'code': selected.code,
                      'quantity': quantity,
                      'note': noteController.text.trim(),
                      'client_request_id': _requestId,
                    });
                    if (result['success'] != true) {
                      throw ApiException(
                        code: 'RECEIPT_FAILED',
                        message: result['message']?.toString() ??
                            'لم يتم تسجيل الاستلام',
                      );
                    }
                    _requestId = null;
                    if (result['duplicate'] != true &&
                        result['movement_id'] != null) {
                      final movement = <String, dynamic>{
                        'movement_id': result['movement_id'],
                        'code': selected.code,
                        'type': 'receipt',
                        'quantity': quantity,
                        'note': noteController.text.trim(),
                        'created_by': widget.session['user_id'],
                        'created_at': DateTime.now().toIso8601String(),
                      };
                      if (mounted) {
                        setState(() {
                          _movements.insert(0, movement);
                          _lastUpdated = DateTime.now();
                        });
                      }
                      try {
                        await _snapshotStore
                            .write(_movements.take(500).toList());
                      } catch (error) {
                        debugPrint(
                          'Receipt snapshot update failed: ${error.runtimeType}',
                        );
                      }
                    }
                    try {
                      await ApiService().invalidateCachedProductsSnapshot();
                    } catch (error) {
                      debugPrint(
                        'Product cache invalidation after receipt failed: '
                        '${error.runtimeType}',
                      );
                    }
                    if (dialogContext.mounted) {
                      Navigator.pop(dialogContext);
                    }
                    if (mounted) {
                      AppToast.show(
                        this.context,
                        result['duplicate'] == true
                            ? 'الاستلام مسجل مسبقًا؛ لم تُكرر الكمية'
                            : 'تم تسجيل استلام ${quantity.toString()} ${selected.unit}',
                      );
                      await _load();
                    }
                  } catch (error) {
                    if (error is! ApiException ||
                        (!error.transportFailure && !error.retryable)) {
                      _requestId = null;
                    }
                    if (dialogContext.mounted) {
                      setDialogState(() => saving = false);
                    }
                    if (mounted) {
                      AppToast.show(
                        this.context,
                        'تعذر تسجيل الاستلام؛ بقيت البيانات لإعادة المحاولة: $error',
                        isError: true,
                      );
                    }
                  }
                },
                child: const Text('تأكيد الاستلام'),
              ),
            ],
          ),
        ),
      );
    } finally {
      productSearchController.dispose();
      productSearchFocusNode.dispose();
      quantityController.dispose();
      noteController.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final role = PermissionHelper.fromString(
      widget.session['role']?.toString() ?? '',
    );
    final canReceive = role == AppRole.admin ||
        role == AppRole.accountant ||
        role == AppRole.warehouse;
    final query = _query.trim().toLowerCase();
    final visible = _movements.where((movement) {
      if (movement['type'] != 'receipt') return false;
      final code = movement['code']?.toString() ?? '';
      final product = _productForCode(code);
      final searchText =
          '$code ${product?.name ?? ''} ${movement['note'] ?? ''}'
              .toLowerCase();
      return query.isEmpty || searchText.contains(query);
    }).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('الاستلامات'),
        actions: [
          if (canReceive)
            IconButton(
              tooltip: 'تسجيل استلام',
              onPressed: _receive,
              icon: const Icon(Icons.add),
            ),
        ],
      ),
      body: Column(
        children: [
          if (_refreshing) const LinearProgressIndicator(minHeight: 2),
          if (_lastUpdated != null && _movements.isNotEmpty)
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
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              onChanged: (value) => setState(() => _query = value),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'بحث بالرمز أو اسم المادة أو الملاحظة',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          if (_error != null)
            MaterialBanner(
              content: Text(_error!),
              actions: [
                TextButton(
                  onPressed: _load,
                  child: const Text('إعادة المحاولة'),
                ),
              ],
            ),
          Expanded(
            child: _loading && _movements.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : visible.isEmpty
                    ? RefreshIndicator(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: const [
                            SizedBox(height: 180),
                            Center(child: Text('لا توجد استلامات مسجلة')),
                          ],
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView.builder(
                          itemCount: visible.length,
                          itemBuilder: (context, index) {
                            final movement = visible[index];
                            final code = movement['code']?.toString() ?? '';
                            final product = _productForCode(code);
                            return Card(
                              margin: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 4,
                              ),
                              child: ListTile(
                                leading: const Icon(
                                  Icons.add_circle_outline,
                                  color: Colors.green,
                                ),
                                title: Text(product?.name ?? code),
                                subtitle: Text(
                                  '$code · ${movement['created_at'] ?? ''}'
                                  '${(movement['note'] ?? '').toString().isEmpty ? '' : '\n${movement['note']}'}',
                                ),
                                trailing: Text(
                                  '+${movement['quantity'] ?? ''}',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(
                                        color: Colors.green.shade700,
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
