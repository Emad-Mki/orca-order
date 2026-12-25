import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../app_config.dart';
import '../models/product.dart';
import '../services/api_service.dart';
import '../services/inventory_receipt_draft_store.dart';
import '../services/inventory_snapshot_store.dart';
import '../utils/entity_ids.dart';
import '../utils/number_utils.dart';
import '../utils/product_duplicate_check.dart';
import '../utils/permissions.dart';
import '../utils/app_toast.dart';
import '../widgets/async_action_button.dart';

@visibleForTesting
String inventoryGoodsReceiptRequestId(PendingInventoryReceipt? pending) =>
    pending?.requestId.trim().isNotEmpty == true
        ? pending!.requestId
        : ClientRequestId.create();

class _ReceiptDraftLine {
  const _ReceiptDraftLine({
    required this.product,
    required this.quantity,
    required this.note,
  });

  final Product product;
  final double quantity;
  final String note;
}

class InventoryReceiptsScreen extends StatefulWidget {
  const InventoryReceiptsScreen({super.key, required this.session});

  final Map<String, dynamic> session;

  @override
  State<InventoryReceiptsScreen> createState() =>
      _InventoryReceiptsScreenState();
}

class _InventoryReceiptsScreenState extends State<InventoryReceiptsScreen> {
  List<Map<String, dynamic>> _movements = [];
  List<Map<String, dynamic>> _receipts = [];
  List<Product> _products = [];
  bool _loading = true;
  bool _refreshing = false;
  String? _error;
  DateTime? _lastUpdated;
  String _query = '';
  String? _receiptDocumentRequestId;
  PendingInventoryReceipt? _pendingGoodsReceipt;
  bool _pendingGoodsReceiptInvalid = false;
  String? _productLoadWarning;
  bool _receiptCacheLimited = false;
  bool _loadingPendingGoodsReceipt = true;
  late final InventorySnapshotStore _snapshotStore;
  late final InventoryReceiptDraftStore _receiptDraftStore;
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
    _receiptDraftStore = InventoryReceiptDraftStore(
      session: widget.session,
      environment: AppConfig.environmentName,
    );
    _restorePendingGoodsReceipt();
    _load();
  }

  Future<void> _restorePendingGoodsReceipt() async {
    try {
      _pendingGoodsReceipt = await _receiptDraftStore.read();
    } catch (error) {
      debugPrint('Pending goods receipt restore failed: $error');
      _pendingGoodsReceiptInvalid = true;
      if (mounted) {
        AppToast.show(
          context,
          'تعذر استعادة عملية استلام سابقة؛ لن يبدأ استلام جديد لتجنب التكرار.',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _loadingPendingGoodsReceipt = false);
    }
  }

  Future<void> _persistPendingGoodsReceipt(
    PendingInventoryReceipt operation,
  ) async {
    await _receiptDraftStore.write(operation);
    _pendingGoodsReceipt = operation;
    if (mounted) setState(() {});
  }

  Future<void> _clearPendingGoodsReceipt() async {
    await _receiptDraftStore.clear();
    _pendingGoodsReceipt = null;
    if (mounted) setState(() {});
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
      _productLoadWarning = null;
    });
    try {
      final cached = await _snapshotStore.read();
      if (token != ApiService().token) {
        _finishLoading();
        return;
      }
      if (_movements.isEmpty && cached?.data is List && mounted) {
        final cachedReceipts = (cached!.data as List)
            .whereType<Map>()
            .map(Map<String, dynamic>.from)
            .where((movement) => movement['type'] == 'receipt')
            .toList();
        setState(() {
          _movements = cachedReceipts;
          _receiptCacheLimited = cachedReceipts.length >= 500;
          _lastUpdated = cached.updatedAt;
          _loading = false;
        });
      }
    } catch (error) {
      debugPrint('Receipt history cache read failed: ${error.runtimeType}');
    }
    try {
      final cachedProducts = await ApiService().getCachedProductsSnapshot();
      if (_products.isEmpty &&
          cachedProducts != null &&
          mounted &&
          token == ApiService().token) {
        setState(() {
          _products = cachedProducts.products.map(Product.fromJson).toList();
        });
      }
    } catch (error) {
      debugPrint('Cached receipt product names unavailable: $error');
    }

    try {
      final response = await ApiService().post({
        'action': 'getInventoryMovements',
      }, expectedSessionToken: widget.session['token']?.toString()).timeout(
          const Duration(seconds: 35));
      if (token != ApiService().token) {
        _finishLoading();
        return;
      }
      final raw = response['movements'];
      if (raw is! List || raw.any((item) => item is! Map)) {
        throw const FormatException('قائمة حركات المخزون غير صالحة');
      }
      final receipts = raw
          .cast<Map>()
          .map(Map<String, dynamic>.from)
          .where((movement) => movement['type'] == 'receipt')
          .toList();
      if (!mounted || token != ApiService().token) {
        _finishLoading();
        return;
      }
      setState(() {
        _movements = receipts;
        _receiptCacheLimited = receipts.length > 500;
        _lastUpdated = DateTime.now();
        _loading = false;
      });
      try {
        await _snapshotStore.write(receipts.take(500).toList());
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
        setState(() {
          _error = lastUpdated == null
              ? 'تعذر تحميل الاستلامات: $error'
              : 'تعذر التحديث، تعرض آخر نسخة بتاريخ '
                  '${MaterialLocalizations.of(context).formatMediumDate(lastUpdated)} '
                  '${TimeOfDay.fromDateTime(lastUpdated).format(context)}';
        });
      }
    }

    if (token == ApiService().token) {
      try {
        final inventory = await ApiService()
            .products
            .getProducts(forceRefresh: true)
            .timeout(const Duration(seconds: 35));
        final rawProducts = inventory['products'] ?? inventory['data'];
        if (rawProducts is! List || rawProducts.any((item) => item is! Map)) {
          throw const FormatException('قائمة المواد غير صالحة');
        }
        if (!mounted || token != ApiService().token) {
          _finishLoading();
          return;
        }
        setState(() {
          _products = rawProducts
              .cast<Map>()
              .map((item) => Product.fromJson(Map<String, dynamic>.from(item)))
              .toList();
          _productLoadWarning = null;
        });
      } catch (error) {
        if (mounted && token == ApiService().token) {
          setState(() {
            _productLoadWarning =
                'تعذر تحميل أسماء المواد؛ ستبقى الاستلامات ظاهرة برموزها.';
          });
          debugPrint('Receipt product catalog load failed: $error');
        }
      }

      try {
        final receiptResponse = await ApiService().post({
          'action': 'inventory_receipt_list',
          'status': 'all',
        }, expectedSessionToken: widget.session['token']?.toString()).timeout(
            const Duration(seconds: 35));
        final rawReceipts = receiptResponse['receipts'];
        if (rawReceipts is! List || rawReceipts.any((item) => item is! Map)) {
          throw const FormatException('قائمة مستندات الاستلام غير صالحة');
        }
        if (!mounted || token != ApiService().token) {
          _finishLoading();
          return;
        }
        setState(() {
          _receipts =
              rawReceipts.cast<Map>().map(Map<String, dynamic>.from).toList();
        });
      } catch (error) {
        debugPrint('Receipt documents load failed: $error');
      }
    }
    _finishLoading();
  }

  void _finishLoading() {
    if (!mounted) return;
    setState(() {
      _loading = false;
      _refreshing = false;
    });
  }

  Future<void> _receive() async {
    if (_loadingPendingGoodsReceipt) return;
    if (_pendingGoodsReceiptInvalid) {
      AppToast.show(
        context,
        'تعذر التحقق من استلام سابق؛ تحقق من سجل الحركات قبل البدء بعملية جديدة.',
        isError: true,
      );
      return;
    }
    var pendingAtOpen = _pendingGoodsReceipt;
    if (_products.isEmpty && pendingAtOpen == null) {
      AppToast.show(context, 'لا توجد مواد متاحة للاستلام', isError: true);
      return;
    }
    Product? selected =
        pendingAtOpen == null ? null : _productForCode(pendingAtOpen.code);
    final productSearchController = TextEditingController();
    final productSearchFocusNode = FocusNode();
    final quantityController = TextEditingController();
    final noteController = TextEditingController();
    if (pendingAtOpen != null) {
      productSearchController.text =
          '${pendingAtOpen.name} (${pendingAtOpen.code})';
      quantityController.text = pendingAtOpen.quantity.toString();
      noteController.text = pendingAtOpen.note;
    }
    var saving = false;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => PopScope(
            canPop: !saving,
            child: AlertDialog(
              title: Text(pendingAtOpen == null
                  ? 'تسجيل استلام مواد'
                  : 'إعادة محاولة الاستلام المحفوظ'),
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
                        return _products.where((product) => normalizeProductKey(
                                '${product.name} ${product.code}')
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
                        enabled: !saving && pendingAtOpen == null,
                        decoration: const InputDecoration(
                          labelText: 'ابحث عن المادة',
                          hintText: 'اكتب رمز المادة أو اسمها',
                          prefixIcon: Icon(Icons.search),
                        ),
                        onChanged: (value) {
                          if (selected != null &&
                              normalizeProductKey(value) !=
                                  normalizeProductKey(
                                    '${selected!.name} (${selected!.code})',
                                  )) {
                            setDialogState(() => selected = null);
                          }
                        },
                        onSubmitted: (_) => onSubmitted(),
                      ),
                      optionsViewBuilder: (context, onSelected, options) =>
                          Align(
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
                    if (pendingAtOpen != null)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(pendingAtOpen!.name),
                        subtitle: Text(
                          'الرمز: ${pendingAtOpen!.code} · '
                          '${pendingAtOpen!.quantity} ${pendingAtOpen!.unit}',
                        ),
                      )
                    else if (selected != null)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(selected!.name),
                        subtitle: Text('الرمز: ${selected!.code}'),
                      )
                    else
                      const ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('لم يتم اختيار مادة'),
                        subtitle: Text('اختر نتيجة من قائمة البحث للمتابعة'),
                      ),
                    TextField(
                      controller: quantityController,
                      enabled: !saving && pendingAtOpen == null,
                      onChanged: (_) => setDialogState(() {}),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'الكمية المستلمة',
                        suffixText: pendingAtOpen?.unit ?? selected?.unit,
                      ),
                    ),
                    TextField(
                      controller: noteController,
                      enabled: !saving && pendingAtOpen == null,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'ملاحظة (اختياري)',
                      ),
                    ),
                    if (pendingAtOpen != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'تأكيد العملية المحفوظة: ${pendingAtOpen!.name} '
                          '(${pendingAtOpen!.code}) · ${pendingAtOpen!.quantity} '
                          '${pendingAtOpen!.unit}',
                        ),
                      )
                    else if (selected != null &&
                        quantityController.text.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'سيتم استلام ${quantityController.text.trim()} '
                          '${selected!.unit} من ${selected!.name} '
                          '(${selected!.code})',
                        ),
                      ),
                    if (pendingAtOpen?.status == 'reconciliation_required')
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'النتيجة غير مؤكدة. راجع الرصيد وسجل الحركة مع المسؤول قبل التحقق مجددًا.',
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
                  enabled:
                      !saving && (pendingAtOpen != null || selected != null),
                  onPressed: () async {
                    if (saving) return;
                    final quantity =
                        tryParseFormattedNumber(quantityController.text);
                    if (quantity == null ||
                        !quantity.isFinite ||
                        quantity <= 0) {
                      AppToast.show(context, 'أدخل كمية أكبر من صفر',
                          isError: true);
                      return;
                    }

                    final operation = PendingInventoryReceipt(
                      requestId: inventoryGoodsReceiptRequestId(pendingAtOpen),
                      code: pendingAtOpen?.code ?? selected!.code,
                      name: pendingAtOpen?.name ?? selected!.name,
                      unit: pendingAtOpen?.unit ?? selected!.unit,
                      quantity: quantity,
                      note: noteController.text.trim(),
                      status: 'sending',
                    );

                    setDialogState(() => saving = true);
                    var requestStarted = false;
                    try {
                      final api = ApiService();
                      if (api.token != widget.session['token']) {
                        throw StateError('تغيرت جلسة المستخدم قبل الإرسال');
                      }

                      await _persistPendingGoodsReceipt(operation);
                      requestStarted = true;
                      final result = await ApiService().post({
                        'action': 'receive_goods',
                        'code': operation.code,
                        'quantity': operation.quantity,
                        'unit': operation.unit,
                        'note': operation.note,
                        'client_request_id': operation.requestId,
                      },
                          expectedSessionToken:
                              widget.session['token']?.toString());
                      if (result['success'] != true ||
                          result['saved'] != true ||
                          (result['movement_id']?.toString().trim().isEmpty ??
                              true)) {
                        throw ApiException(
                          code: 'RECEIPT_UNCONFIRMED',
                          message: result['message']?.toString() ??
                              'تعذر تأكيد نتيجة الاستلام؛ أعد المحاولة بالبيانات نفسها',
                          retryable: true,
                        );
                      }
                      if (ApiService().token != widget.session['token']) {
                        throw StateError('تغيرت جلسة المستخدم أثناء الاستلام');
                      }
                      await _clearPendingGoodsReceipt();
                      final rawMovement = result['movement'];
                      if (rawMovement is Map && result['movement_id'] != null) {
                        final movement = Map<String, dynamic>.from(rawMovement);
                        movement.putIfAbsent('name', () => operation.name);
                        movement.putIfAbsent('unit', () => operation.unit);
                        if (mounted) {
                          setState(() {
                            _movements.insert(0, movement);
                            _receiptCacheLimited = _movements.length > 500;
                            _lastUpdated = DateTime.now();
                          });
                        }
                        try {
                          await _snapshotStore.write(
                            _movements
                                .where((item) => item['type'] == 'receipt')
                                .take(500)
                                .toList(),
                          );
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
                              : 'تم تسجيل استلام ${operation.quantity} ${operation.unit}',
                        );
                        await _load();
                      }
                    } catch (error) {
                      final definitive = requestStarted &&
                          error is ApiException &&
                          !error.transportFailure &&
                          !error.retryable &&
                          const {
                            'INVALID_REQUEST_ID',
                            'INVALID_RECEIPT',
                            'RECEIPT_PRODUCT_INVALID',
                            'REQUEST_ID_CONFLICT',
                            'AUTH_REQUIRED',
                            'SESSION_EXPIRED',
                            'SESSION_REPLACED',
                            'SESSION_REVOKED',
                            'ACCOUNT_INACTIVE',
                            'ROLE_NOT_ALLOWED',
                          }.contains(error.code.toUpperCase());
                      if (definitive) {
                        try {
                          await _clearPendingGoodsReceipt();
                        } catch (clearError) {
                          debugPrint(
                            'Definitive receipt cleanup failed: $clearError',
                          );
                        }
                      } else if (requestStarted) {
                        final requiresReconciliation = error is ApiException &&
                            error.code.toUpperCase() ==
                                'RECEIPT_REQUIRES_RECONCILIATION';
                        final uncertainOperation = operation.copyWith(
                          status: requiresReconciliation
                              ? 'reconciliation_required'
                              : 'uncertain',
                        );
                        try {
                          await _persistPendingGoodsReceipt(
                            uncertainOperation,
                          );
                          pendingAtOpen = uncertainOperation;
                        } catch (persistError) {
                          debugPrint(
                            'Uncertain receipt persistence failed: $persistError',
                          );
                        }
                      }
                      if (dialogContext.mounted) {
                        if (definitive) {
                          Navigator.pop(dialogContext);
                        } else {
                          setDialogState(() => saving = false);
                        }
                      }
                      if (mounted) {
                        AppToast.show(
                          this.context,
                          requestStarted
                              ? error is ApiException &&
                                      error.code.toUpperCase() ==
                                          'RECEIPT_REQUIRES_RECONCILIATION'
                                  ? 'تحتاج العملية إلى مراجعة المسؤول؛ بقيت بياناتها محفوظة: $error'
                                  : 'تعذر تأكيد الاستلام؛ بقيت بيانات العملية محفوظة: $error'
                              : 'لم يُرسل الاستلام؛ تحقق من الجلسة أو التخزين المحلي: $error',
                          isError: true,
                        );
                      }
                    }
                  },
                  child: Text(pendingAtOpen == null
                      ? 'تأكيد الاستلام'
                      : pendingAtOpen?.status == 'reconciliation_required'
                          ? 'التحقق بعد المراجعة'
                          : 'إعادة المحاولة بنفس البيانات'),
                ),
              ],
            ),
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

  Future<void> _createReceiptDocument() async {
    if (_products.isEmpty) {
      AppToast.show(context, 'لا توجد مواد متاحة للاستلام', isError: true);
      return;
    }
    final supplier = TextEditingController();
    final invoiceReference = TextEditingController();
    final documentNote = TextEditingController();
    final quantity = TextEditingController();
    final lineNote = TextEditingController();
    final lines = <_ReceiptDraftLine>[];
    Product selected = _products.first;
    Uint8List? attachment;
    var saving = false;
    var locked = false;
    Map<String, dynamic>? pending;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => PopScope(
            canPop: !locked,
            child: AlertDialog(
              title: const Text('مستند استلام متعدد البنود'),
              content: SizedBox(
                width: 500,
                child: SingleChildScrollView(
                  child: AbsorbPointer(
                    absorbing: locked,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextField(
                          controller: supplier,
                          decoration: const InputDecoration(
                            labelText: 'المورد *',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: invoiceReference,
                          decoration: const InputDecoration(
                            labelText: 'مرجع فاتورة المورد',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<Product>(
                          initialValue: selected,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'المادة',
                            border: OutlineInputBorder(),
                          ),
                          items: _products
                              .map((product) => DropdownMenuItem(
                                    value: product,
                                    child: Text(
                                      '${product.name} (${product.code})',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ))
                              .toList(),
                          onChanged: (product) {
                            if (product != null) {
                              setDialogState(() => selected = product);
                            }
                          },
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: quantity,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                decoration: InputDecoration(
                                  labelText: 'الكمية',
                                  suffixText: selected.unit,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: lineNote,
                                decoration: const InputDecoration(
                                  labelText: 'ملاحظة البند',
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'إضافة بند',
                              onPressed: () {
                                final parsed =
                                    tryParseFormattedNumber(quantity.text);
                                if (parsed == null ||
                                    !parsed.isFinite ||
                                    parsed <= 0) {
                                  AppToast.show(
                                    context,
                                    'أدخل كمية أكبر من صفر',
                                    isError: true,
                                  );
                                  return;
                                }
                                if (lines.any(
                                  (item) => item.product.code == selected.code,
                                )) {
                                  AppToast.show(
                                    context,
                                    'المادة مضافة مسبقًا؛ اجمع الكمية في بند واحد',
                                    isError: true,
                                  );
                                  return;
                                }
                                setDialogState(() {
                                  lines.add(_ReceiptDraftLine(
                                    product: selected,
                                    quantity: parsed,
                                    note: lineNote.text.trim(),
                                  ));
                                  quantity.clear();
                                  lineNote.clear();
                                });
                              },
                              icon: const Icon(Icons.add_circle_outline),
                            ),
                          ],
                        ),
                        for (final item in lines)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(item.product.name),
                            subtitle: Text(
                              '${item.product.code} · ${item.quantity} '
                              '${item.product.unit}'
                              '${item.note.isEmpty ? '' : ' · ${item.note}'}',
                            ),
                            trailing: IconButton(
                              tooltip: 'إزالة',
                              onPressed: () => setDialogState(
                                () => lines.remove(item),
                              ),
                              icon: const Icon(Icons.remove_circle_outline),
                            ),
                          ),
                        TextField(
                          controller: documentNote,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'ملاحظة المستند',
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            OutlinedButton.icon(
                              onPressed: () async {
                                final image = await ImagePicker().pickImage(
                                  source: ImageSource.gallery,
                                  imageQuality: 60,
                                  maxWidth: 1400,
                                );
                                if (image == null) return;
                                final bytes = await image.readAsBytes();
                                if (bytes.length > 30000) {
                                  if (context.mounted) {
                                    AppToast.show(
                                      context,
                                      'حجم المرفق يجب ألا يتجاوز 30 كيلوبايت',
                                      isError: true,
                                    );
                                  }
                                  return;
                                }
                                setDialogState(() => attachment = bytes);
                              },
                              icon: const Icon(Icons.attach_file),
                              label: Text(
                                attachment == null
                                    ? 'مرفق فاتورة (اختياري)'
                                    : 'تم إرفاق صورة',
                              ),
                            ),
                            if (attachment != null)
                              IconButton(
                                tooltip: 'إزالة المرفق',
                                onPressed: () =>
                                    setDialogState(() => attachment = null),
                                icon: const Icon(Icons.close),
                              ),
                          ],
                        ),
                        if (locked)
                          const Text(
                            'نتيجة الإرسال غير محسومة؛ أعد المحاولة بالطلب نفسه.',
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving || locked
                      ? null
                      : () {
                          _receiptDocumentRequestId = null;
                          Navigator.pop(dialogContext);
                        },
                  child: const Text('إلغاء'),
                ),
                FilledButton(
                  onPressed: saving
                      ? null
                      : () async {
                          if (pending == null) {
                            if (supplier.text.trim().length < 2) {
                              AppToast.show(context, 'أدخل اسم المورد',
                                  isError: true);
                              return;
                            }
                            if (lines.isEmpty) {
                              AppToast.show(
                                context,
                                'أضف بندًا واحدًا على الأقل',
                                isError: true,
                              );
                              return;
                            }

                            final itemsJson = lines
                                .map((item) => {
                                      'code': item.product.code,
                                      'quantity': item.quantity,
                                      'note': item.note,
                                    })
                                .toList();

                            // توليد معرف جديد وتخزين البيانات الأولية
                            _receiptDocumentRequestId =
                                ClientRequestId.create();

                            pending = <String, dynamic>{
                              'action': 'inventory_receipt_create',
                              'client_request_id': _receiptDocumentRequestId,
                              'supplier': supplier.text.trim(),
                              'supplier_invoice_reference':
                                  invoiceReference.text.trim(),
                              'note': documentNote.text.trim(),
                              'attachment_base64': attachment == null
                                  ? ''
                                  : base64Encode(attachment!),
                              'items': itemsJson,
                            };

                            if (jsonEncode(pending).length > 45000) {
                              _receiptDocumentRequestId = null;
                              pending = null;
                              AppToast.show(
                                context,
                                'بيانات المستند والمرفق كبيرة؛ صغّر المرفق أو قسّم المستند',
                                isError: true,
                              );
                              return;
                            }
                          }

                          setDialogState(() => saving = true);
                          try {
                            final result = await ApiService().post(pending!);
                            if (result['success'] != true) {
                              // إذا كان الخطأ بسبب تعارض المعرف (تغيير البيانات)، نطلب توليد معرف جديد
                              if (result['code'] == 'REQUEST_ID_CONFLICT') {
                                pending = null;
                                _receiptDocumentRequestId = null;
                              }
                              throw ApiException(
                                code: result['code']?.toString() ??
                                    'RECEIPT_FAILED',
                                message: result['message']?.toString() ??
                                    'لم يُحفظ مستند الاستلام',
                              );
                            }
                            final receipt =
                                Map<String, dynamic>.from(result['receipt']);
                            final savedRequestId =
                                receipt['client_request_id']?.toString() ?? '';
                            _receiptDocumentRequestId = null;
                            pending = null;
                            if (dialogContext.mounted) {
                              Navigator.pop(dialogContext);
                            }
                            if (mounted) {
                              await showDialog<void>(
                                context: this.context,
                                builder: (context) => AlertDialog(
                                  title: Text(
                                    'تم حفظ المستند ${receipt['document_number']}',
                                  ),
                                  content: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'بانتظار الاعتماد؛ لم تتغير كميات المخزون.',
                                      ),
                                      const SizedBox(height: 8),
                                      const Text('معرّف العملية للاستعلام:'),
                                      SelectableText(savedRequestId),
                                    ],
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(context),
                                      child: const Text('إغلاق'),
                                    ),
                                  ],
                                ),
                              );
                              await _load();
                            }
                          } catch (error) {
                            final uncertain = error is! ApiException ||
                                error.transportFailure ||
                                error.retryable;
                            if (!uncertain) {
                              _receiptDocumentRequestId = null;
                              pending = null;
                            }
                            if (dialogContext.mounted) {
                              setDialogState(() {
                                saving = false;
                                locked = uncertain;
                              });
                            }
                            if (mounted) {
                              AppToast.show(
                                this.context,
                                'تعذر حفظ مستند الاستلام: $error',
                                isError: true,
                              );
                            }
                          }
                        },
                  child: saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(locked ? 'إعادة المحاولة' : 'حفظ المستند'),
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      _receiptDocumentRequestId = null;
      supplier.dispose();
      invoiceReference.dispose();
      documentNote.dispose();
      quantity.dispose();
      lineNote.dispose();
    }
  }

  Future<void> _lookupReceipt() async {
    final controller = TextEditingController();
    final requestId = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('استعلام عن نتيجة الاستلام'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(labelText: 'معرّف العملية'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('استعلام'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (requestId == null || requestId.isEmpty || !mounted) return;
    try {
      final result = await ApiService().post({
        'action': 'inventory_receipt_result',
        'client_request_id': requestId,
      });
      if (!mounted) return;
      final receipt = Map<String, dynamic>.from(result['receipt'] as Map);
      final items = (result['items'] as List? ?? const [])
          .whereType<Map>()
          .map(Map<String, dynamic>.from)
          .toList();
      Uint8List? attachmentBytes;
      final attachment = receipt['attachment_base64']?.toString() ?? '';
      if (attachment.isNotEmpty) {
        try {
          attachmentBytes = base64Decode(attachment);
        } on FormatException {
          attachmentBytes = null;
        }
      }
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('المستند ${receipt['document_number'] ?? ''}'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('المورد: ${receipt['supplier'] ?? ''}'),
                  Text(
                    'مرجع فاتورة المورد: '
                    '${receipt['supplier_invoice_reference'] ?? ''}',
                  ),
                  Text(
                    'الحالة: ${receipt['status'] == 'approved' ? 'معتمد' : 'بانتظار الاعتماد'}',
                  ),
                  if (attachment.isNotEmpty)
                    attachmentBytes == null
                        ? const Text('تعذر عرض المرفق')
                        : Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Image.memory(
                              attachmentBytes,
                              height: 180,
                              errorBuilder: (_, __, ___) =>
                                  const Text('تعذر عرض المرفق'),
                            ),
                          ),
                  for (final item in items)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${item['name'] ?? item['code']}'),
                      subtitle: Text(
                        '${item['code']} · ${item['quantity']} ${item['unit'] ?? ''}',
                      ),
                      trailing: Text(
                        item['movement_id']?.toString().isNotEmpty == true
                            ? 'حركة ${item['movement_id']}'
                            : 'بلا حركة',
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إغلاق'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) {
        AppToast.show(context, 'تعذر الاستعلام عن الاستلام: $error',
            isError: true);
      }
    }
  }

  Future<void> _approveReceipt(String receiptId) async {
    try {
      final result = await ApiService().post({
        'action': 'inventory_receipt_approve',
        'receipt_id': receiptId,
      });
      if (result['success'] != true) {
        throw ApiException(
          code: 'RECEIPT_APPROVAL_FAILED',
          message: result['message']?.toString() ?? 'تعذر اعتماد الاستلام',
        );
      }
      if (!mounted) return;
      AppToast.show(context, 'تم اعتماد المستند وترحيل الكميات للمخزون');
      await _load();
    } catch (error) {
      if (mounted) {
        AppToast.show(context, 'تعذر اعتماد مستند الاستلام: $error',
            isError: true);
      }
    }
  }

  Future<void> _showReceiptDocuments() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('مستندات الاستلام'),
          content: SizedBox(
            width: 520,
            child: _receipts.isEmpty
                ? const Center(child: Text('لا توجد مستندات'))
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final entry in _receipts)
                        Builder(builder: (context) {
                          final receipt = Map<String, dynamic>.from(
                            entry['receipt'] as Map,
                          );
                          final items =
                              (entry['items'] as List? ?? const []).length;
                          final isPending = receipt['status'] == 'pending';
                          return Card(
                            child: ListTile(
                              title: Text(
                                '${receipt['document_number'] ?? ''} · '
                                '${receipt['supplier'] ?? ''}',
                              ),
                              subtitle: Text(
                                '${isPending ? 'بانتظار الاعتماد' : 'معتمد'} · '
                                '$items بنود',
                              ),
                              trailing: isPending &&
                                      PermissionHelper.fromString(
                                            widget.session['role']
                                                    ?.toString() ??
                                                '',
                                          ) ==
                                          AppRole.admin
                                  ? TextButton(
                                      onPressed: () async {
                                        await _approveReceipt(
                                          receipt['receipt_id'].toString(),
                                        );
                                        if (dialogContext.mounted) {
                                          setDialogState(() {});
                                        }
                                      },
                                      child: const Text('اعتماد'),
                                    )
                                  : null,
                            ),
                          );
                        }),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إغلاق'),
            ),
          ],
        ),
      ),
    );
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
              tooltip: 'استلام سريع لمادة واحدة — يرحّل مباشرة للمخزون',
              onPressed: _loadingPendingGoodsReceipt ? null : _receive,
              icon: const Icon(Icons.add),
            ),
          if (canReceive)
            IconButton(
              tooltip: 'مستند استلام متعدد البنود',
              onPressed: _createReceiptDocument,
              icon: const Icon(Icons.note_add_outlined),
            ),
          if (canReceive)
            IconButton(
              tooltip: 'مستندات الاستلام والاعتماد',
              onPressed: _showReceiptDocuments,
              icon: const Icon(Icons.receipt_long_outlined),
            ),
          if (canReceive)
            IconButton(
              tooltip: 'استعلام بمعرف العملية',
              onPressed: _lookupReceipt,
              icon: const Icon(Icons.manage_search),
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
          if (_productLoadWarning != null)
            MaterialBanner(
              content: Text(_productLoadWarning!),
              actions: const [],
            ),
          if (_receiptCacheLimited)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  'النسخة المحلية تعرض حتى 500 استلام فقط.',
                  style: TextStyle(color: Colors.deepOrange),
                ),
              ),
            ),
          if (_pendingGoodsReceipt != null)
            MaterialBanner(
              content: Text(
                'هناك استلام غير محسوم للمادة '
                '${_pendingGoodsReceipt!.name} '
                '(${_pendingGoodsReceipt!.code}) · '
                '${_pendingGoodsReceipt!.quantity} '
                '${_pendingGoodsReceipt!.unit}. '
                '${_pendingGoodsReceipt!.status == 'reconciliation_required' ? 'راجع الرصيد وسجل الحركة مع المسؤول قبل التحقق مجددًا.' : 'أعد المحاولة بالبيانات نفسها.'}',
              ),
              actions: [
                TextButton(
                  onPressed: _receive,
                  child: const Text('استكمال'),
                ),
              ],
            ),
          if (_pendingGoodsReceiptInvalid)
            const MaterialBanner(
              content: Text(
                'بيانات عملية استلام سابقة غير قابلة للتحقق؛ '
                'تحقق من سجل الحركات قبل بدء استلام جديد.',
              ),
              actions: [],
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
