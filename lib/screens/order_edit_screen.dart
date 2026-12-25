import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/order.dart';
import '../models/order_item.dart';
import '../models/product.dart';
import '../repositories/order_repository.dart';
import '../repositories/product_repository.dart';
import '../services/database_service.dart';
import '../utils/app_toast.dart';
import '../utils/permissions.dart';
import '../utils/guarded_navigation.dart';
import '../utils/smart_product_search.dart';
import '../utils/number_utils.dart';
import '../utils/order_unit_options.dart';

class OrderEditScreen extends StatefulWidget {
  final Order order;
  final AppRole role;

  const OrderEditScreen({
    super.key,
    required this.order,
    required this.role,
  });

  @override
  State<OrderEditScreen> createState() => _OrderEditScreenState();
}

class _OrderEditScreenState extends State<OrderEditScreen> {
  final _noteController = TextEditingController();
  final List<_EditableOrderItem> _items = [];
  bool _isSaving = false;
  bool _allowPop = false;
  late final String _initialValues;
  late final bool _isCustomer = widget.role == AppRole.customer;
  late final bool _canViewPrice =
      PermissionHelper.hasPermission(widget.role, AppPermission.viewFinancials);
  late final bool _canEditPrice = _canViewPrice &&
      PermissionHelper.hasPermission(widget.role, AppPermission.priceOrder) &&
      const {'priced', 'customer_confirmed', 'approved'}
          .contains(widget.order.status.toLowerCase());

  @override
  void initState() {
    super.initState();
    _noteController.text = widget.order.note ?? '';
    for (final item in widget.order.items ?? const <OrderItem>[]) {
      _items.add(_EditableOrderItem.fromOrderItem(
        item,
        isCustomer: _isCustomer,
        canViewPrice: _canViewPrice,
        canEditPrice: _canEditPrice,
      ));
    }
    _initialValues = _currentValues();
  }

  String _currentValues() => jsonEncode({
        'note': _noteController.text,
        'items': _items
            .map((item) => [
                  item.code,
                  item.quantityController.text,
                  item.unit,
                  item.unitFactor,
                  item.priceController.text,
                  item.noteController.text,
                ])
            .toList(),
      });

  Future<void> _handleBack() async {
    if (MediaQuery.viewInsetsOf(context).bottom > 0) {
      FocusManager.instance.primaryFocus?.unfocus();
      return;
    }
    if (_isSaving) return;
    if (_currentValues() == _initialValues) {
      popAfterGuard(context, allowPop: () => setState(() => _allowPop = true));
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تعديلات غير محفوظة'),
        content: const Text('احفظ التعديلات أولاً أو تجاهلها للعودة.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('متابعة التحرير'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('تجاهل التعديلات'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      popAfterGuard(context, allowPop: () => setState(() => _allowPop = true));
    }
  }

  @override
  void dispose() {
    _noteController.dispose();
    for (final item in _items) {
      item.dispose();
    }
    super.dispose();
  }

  Future<void> _addProduct() async {
    List<Product> products;
    try {
      products =
          await ProductRepository(context.read<AppDatabase>()).getProducts();
    } catch (error) {
      if (mounted) _showError('تعذر تحميل المنتجات: $error');
      return;
    }
    if (!mounted) return;

    final searchIndex = SmartProductSearchIndex(products);
    var visibleQuery = '';
    Timer? searchDebounce;
    final selectedProduct = await showDialog<Product>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final filtered = searchIndex.search(visibleQuery);

            return AlertDialog(
              title: const Text('إضافة صنف'),
              content: SizedBox(
                width: double.maxFinite,
                height: 420,
                child: Column(
                  children: [
                    TextField(
                      decoration: const InputDecoration(
                        hintText: 'ابحث بالاسم أو الرمز',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (value) {
                        searchDebounce?.cancel();
                        searchDebounce = Timer(
                          const Duration(milliseconds: 220),
                          () {
                            setDialogState(() => visibleQuery = value);
                          },
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: ListView.builder(
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final product = filtered[index];
                          return ListTile(
                            title: Text(product.name),
                            subtitle: Text(product.code),
                            onTap: () => Navigator.pop(dialogContext, product),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('إلغاء'),
                ),
              ],
            );
          },
        );
      },
    );
    searchDebounce?.cancel();

    if (selectedProduct == null || !mounted) return;
    if (selectedProduct.availableUnits.isEmpty ||
        selectedProduct.hasConflictingUnits) {
      AppToast.show(
        context,
        selectedProduct.availableUnits.isEmpty
            ? 'لا توجد وحدة معرفة لهذا المنتج'
            : 'تعريف وحدات المنتج متعارض؛ يرجى مراجعة بياناته',
        isError: true,
      );
      return;
    }
    if (_items.any((item) => item.code == selectedProduct.code)) {
      AppToast.show(context, 'هذا الصنف موجود في الطلب بالفعل');
      return;
    }

    setState(() {
      _items.add(_EditableOrderItem.fromProduct(
        selectedProduct,
        canViewPrice: _canViewPrice,
      ));
    });
  }

  Future<void> _save() async {
    if (_items.isEmpty) {
      _showError('لا يمكن حفظ طلب بدون أصناف');
      return;
    }

    final updates = <Map<String, dynamic>>[];
    for (final item in _items) {
      final selectedUnit = item.unitOptions.where(
        (option) =>
            option.unit == item.unit && option.factor == item.unitFactor,
      );
      if (selectedUnit.isEmpty) {
        _showError('اختر وحدة معرفة بمعامل تحويل صحيح للصنف ${item.name}');
        return;
      }

      final quantity =
          tryParseFormattedNumber(item.quantityController.text.trim());
      if (quantity == null || !quantity.isFinite || quantity <= 0) {
        _showError('أدخل كمية صحيحة للصنف ${item.name}');
        return;
      }

      final price = tryParseFormattedNumber(item.priceController.text.trim());
      if (_canEditPrice &&
          item.priceController.text.trim().isNotEmpty &&
          (price == null || !price.isFinite || price < 0)) {
        _showError('أدخل سعراً صحيحاً للصنف ${item.name}');
        return;
      }

      updates.add({
        if (item.itemId.isNotEmpty) 'item_id': item.itemId,
        'code': item.code,
        'unit': item.unit,
        'quantity': quantity,
        'note': item.noteController.text.trim(),
        if (_canEditPrice && price != null) 'price': price,
        // Include tracking metadata if available
        'unit_factor': item.unitFactor,
        'base_price_snapshot': item.basePriceSnapshot,
        'unit_1': item.unit1,
        'unit_2': item.unit2,
        'factor_2': item.factor2,
        'unit_3': item.unit3,
        'factor_3': item.factor3,
      });
    }

    setState(() => _isSaving = true);
    try {
      await OrderRepository(db: context.read<AppDatabase>()).editOrder(
        orderId: widget.order.orderId,
        note: _noteController.text.trim(),
        items: updates,
        lastUpdatedAt: widget.order.updatedAt?.toIso8601String(),
      );
      if (mounted) {
        popAfterGuard(context,
            allowPop: () => setState(() => _allowPop = true), result: true);
      }
    } catch (error) {
      _showError(error.toString());
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _showError(String message) {
    AppToast.show(context, message, isError: true);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        appBar: AppBar(title: Text('تعديل الطلب #${widget.order.orderNumber}')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _noteController,
              enabled: !_isSaving,
              decoration: const InputDecoration(
                labelText: 'ملاحظة الطلب',
                border: OutlineInputBorder(),
              ),
              maxLines: 2,
            ),
            const SizedBox(height: 12),
            for (var index = 0; index < _items.length; index++)
              _buildItemCard(index),
            OutlinedButton.icon(
              onPressed: _isSaving ? null : _addProduct,
              icon: const Icon(Icons.add),
              label: const Text('إضافة صنف'),
            ),
            const SizedBox(height: 80),
          ],
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.all(16),
          child: ElevatedButton.icon(
            onPressed: _isSaving ? null : _save,
            icon: _isSaving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save),
            label: Text(_isSaving ? 'جارٍ الحفظ...' : 'حفظ التعديلات'),
          ),
        ),
      ),
    );
  }

  Widget _buildItemCard(int index) {
    final item = _items[index];
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    item.name,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  tooltip: 'حذف الصنف',
                  onPressed: _isSaving
                      ? null
                      : () => setState(() {
                            _items.removeAt(index).dispose();
                          }),
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                ),
              ],
            ),
            Text(item.code, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: item.quantityController,
                    enabled: !_isSaving,
                    inputFormatters: const [
                      ThousandsSeparatorInputFormatter(),
                    ],
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'الكمية',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: item.unitOptions
                            .any((option) => option.unit == item.unit)
                        ? item.unit
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'الوحدة',
                      border: OutlineInputBorder(),
                    ),
                    items: item.unitOptions
                        .map(
                          (option) => DropdownMenuItem<String>(
                            value: option.unit,
                            child: Text(option.unit),
                          ),
                        )
                        .toList(growable: false),
                    onChanged: _isSaving
                        ? null
                        : (unit) {
                            if (unit == null) return;
                            setState(() => item.selectUnit(unit));
                          },
                  ),
                ),
              ],
            ),
            if (_canViewPrice) ...[
              const SizedBox(height: 8),
              TextField(
                controller: item.priceController,
                enabled: !_isSaving,
                readOnly: !_canEditPrice,
                inputFormatters: const [
                  ThousandsSeparatorInputFormatter(),
                ],
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'سعر الوحدة',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
            const SizedBox(height: 8),
            TextField(
              controller: item.noteController,
              enabled: !_isSaving,
              decoration: InputDecoration(
                labelText: _isCustomer ? 'ملاحظة الصنف' : 'ملاحظة الفريق',
                border: const OutlineInputBorder(),
              ),
              maxLines: 2,
            ),
          ],
        ),
      ),
    );
  }
}

class _EditableOrderItem {
  final String itemId;
  final String code;
  final String name;
  final TextEditingController quantityController;
  final TextEditingController priceController;
  final TextEditingController noteController;

  // Metadata for tracking
  String unit;
  double? unitFactor;
  double? basePriceSnapshot;
  String? unit1;
  String? unit2;
  double? factor2;
  String? unit3;
  double? factor3;

  _EditableOrderItem({
    required this.itemId,
    required this.code,
    required this.name,
    required String quantity,
    required this.unit,
    required String price,
    required String note,
    this.unitFactor,
    this.basePriceSnapshot,
    this.unit1,
    this.unit2,
    this.factor2,
    this.unit3,
    this.factor3,
  })  : quantityController = TextEditingController(text: quantity),
        priceController = TextEditingController(text: price),
        noteController = TextEditingController(text: note);

  List<OrderUnitOption> get unitOptions => buildOrderUnitOptions(
        selectedUnit: unit,
        selectedFactor: unitFactor,
        unit1: unit1,
        unit2: unit2,
        factor2: factor2,
        unit3: unit3,
        factor3: factor3,
      );

  void selectUnit(String selected) {
    final option = unitOptions.firstWhere((option) => option.unit == selected);
    final previousFactor = unitFactor;
    final currentPrice = tryParseFormattedNumber(priceController.text.trim());
    double? convertedPrice;
    if (currentPrice != null && currentPrice.isFinite && currentPrice >= 0) {
      if (previousFactor != null &&
          previousFactor.isFinite &&
          previousFactor > 0) {
        convertedPrice = currentPrice * option.factor / previousFactor;
      } else if (basePriceSnapshot != null &&
          basePriceSnapshot!.isFinite &&
          basePriceSnapshot! >= 0) {
        convertedPrice = basePriceSnapshot! * option.factor;
      }
    }
    unit = option.unit;
    unitFactor = option.factor;
    if (convertedPrice != null && convertedPrice.isFinite) {
      priceController.text =
          Product.roundProductPrice(convertedPrice).toStringAsFixed(2);
    }
  }

  factory _EditableOrderItem.fromOrderItem(
    OrderItem item, {
    required bool isCustomer,
    required bool canViewPrice,
    required bool canEditPrice,
  }) {
    final quantity = isCustomer
        ? item.quantityRequested
        : item.quantityApproved ?? item.quantityRequested;
    final price = item.finalPrice ?? item.priceOffer ?? item.defaultPrice;
    return _EditableOrderItem(
      itemId: item.itemId,
      code: item.code,
      name: item.name,
      quantity: quantity?.toString() ?? '',
      unit: item.unit,
      price: canViewPrice ? price?.toString() ?? '' : '',
      note: isCustomer ? item.customerNote ?? '' : item.accountantNote ?? '',
      unitFactor: item.unitFactor,
      basePriceSnapshot: item.basePriceSnapshot,
      unit1: item.unit1,
      unit2: item.unit2,
      factor2: item.factor2,
      unit3: item.unit3,
      factor3: item.factor3,
    );
  }

  factory _EditableOrderItem.fromProduct(
    Product product, {
    required bool canViewPrice,
  }) {
    return _EditableOrderItem(
      itemId: '',
      code: product.code,
      name: product.name,
      quantity: '1',
      unit: product.unit,
      price: canViewPrice ? product.price.toString() : '',
      note: '',
      unitFactor: 1.0,
      basePriceSnapshot: product.price,
      unit1: product.unit,
      unit2: product.unit2,
      factor2: product.factor2,
      unit3: product.unit3,
      factor3: product.factor3,
    );
  }

  void dispose() {
    quantityController.dispose();
    priceController.dispose();
    noteController.dispose();
  }
}
