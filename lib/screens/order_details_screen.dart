import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../app_config.dart';
import '../order_status_mapper.dart';
import '../models/order.dart';
import '../providers/currency_provider.dart';
import '../providers/order_detail_provider.dart';
import '../providers/orders_provider.dart';
import '../repositories/order_repository.dart';
import '../services/currency_service.dart';
import '../services/api_service.dart';
import '../services/database_service.dart';
import '../services/invoice_product_images.dart';
import '../services/warehouse_preparation_draft_store.dart';
import '../utils/permissions.dart';
import '../widgets/entity_audit_button.dart';
import '../utils/order_edit_policy.dart';
import '../utils/recoverable_write_queue.dart';
import '../utils/shipment_summary.dart';
import '../utils/number_utils.dart';
import '../utils/app_toast.dart';
import 'widgets/order_items_list_view.dart';
import 'widgets/order_actions_widget.dart';
import 'widgets/order_shipping_widget.dart';
import 'widgets/order_empty_state_widget.dart';
import '../widgets/order_skeleton.dart';
import 'order_pricing_screen.dart';
import 'order_edit_screen.dart';
import 'sales_invoice_pdf_screen.dart';

class OrderDetailsScreen extends StatefulWidget {
  final String orderId;
  final Map<String, dynamic>? session;

  const OrderDetailsScreen({super.key, required this.orderId, this.session});

  @override
  State<OrderDetailsScreen> createState() => _OrderDetailsScreenState();
}

class _OrderDetailsScreenState extends State<OrderDetailsScreen> {
  OrderDetailProvider? _provider;
  String? _role;
  bool _isInitialized = false;
  bool _isCancelling = false;
  bool _markingOrderRead = false;
  bool _orderReadMarked = false;

  @override
  void initState() {
    super.initState();
    _role =
        (widget.session?['role'] ?? ApiService().currentUser?['role'] ?? 'user')
            .toString()
            .toLowerCase();
    _initializeData();
  }

  void _initializeData() {
    final repository = OrderRepository(db: context.read<AppDatabase>());
    _provider = OrderDetailProvider(repository);

    _fetchDetails();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Re-fetch if we navigated back to this screen
    // but initState only runs once. Using a route observer is better,
    // but here we rely on the .then() in navigation.
  }

  Future<void> _fetchDetails() async {
    if (_provider == null) return;

    _isInitialized = true;
    await _provider!.fetchOrderDetails(widget.orderId);

    if (mounted) {
      setState(() => _isInitialized = true);
      if (!_provider!.isStale && _provider!.currentOrder != null) {
        unawaited(_cacheOrderImages(_provider!));
        await _markOrderAsRead(_provider!.currentOrder!);
      }
    }
  }

  Future<void> _markOrderAsRead(Order order) async {
    if (!const {'admin', 'manager', 'accountant'}.contains(_role) ||
        order.orderId != widget.orderId ||
        _markingOrderRead ||
        _orderReadMarked ||
        (order.isRead && !order.isNew)) {
      return;
    }
    _markingOrderRead = true;
    try {
      final response = await ApiService().orders.markOrderAsRead(order.orderId);
      if (response['success'] != true && response['ok'] != true) {
        throw StateError('لم يؤكد الخادم تعليم الطلب كمقروء');
      }
      if (!mounted) return;
      _orderReadMarked = true;
      context.read<OrdersProvider>().markOrderAsReadLocally(order.orderId);
    } catch (error) {
      if (mounted) {
        AppToast.show(
          context,
          'تعذر تعليم الطلب كمقروء: $error',
          isError: true,
        );
      }
    } finally {
      _markingOrderRead = false;
    }
  }

  Future<void> _cacheOrderImages(OrderDetailProvider provider) async {
    final user = ApiService().currentUser;
    final id =
        (user?['user_id'] ?? user?['id'] ?? user?['customer_id'])?.toString() ??
            '';
    final role =
        PermissionHelper.fromString(user?['role']?.toString() ?? '').name;
    if (id.isEmpty) return;
    final environment = '${AppConfig.environmentName}:${AppConfig.apiUrl}';
    final store = InvoiceProductImages(
      scope: invoiceImageScope(environment, id, role),
    );
    final urls = <String, String>{
      for (final item in provider.items)
        if (item.imageUrl?.trim().isNotEmpty == true) item.code: item.imageUrl!,
    };
    try {
      await store.cache('order-${widget.orderId}', urls);
    } catch (error) {
      debugPrint('Order image caching failed: ${error.runtimeType}');
    }
  }

  Future<String?> _requestCreditOverrideReason() async {
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تجاوز حد الائتمان'),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'سبب التجاوز المعتمد',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء'),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) => FilledButton(
              onPressed: value.text.trim().length < 3
                  ? null
                  : () => Navigator.pop(context, value.text.trim()),
              child: const Text('اعتماد الشحن'),
            ),
          ),
        ],
      ),
    );
    controller.dispose();
    return reason;
  }

  Future<String?> _requestReservationReleaseReason() async {
    final controller = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('فك حجز الطلب'),
          content: TextField(
            controller: controller,
            autofocus: true,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'سبب فك الحجز (مطلوب)',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إلغاء'),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, _) => FilledButton(
                onPressed: value.text.trim().length < 3
                    ? null
                    : () => Navigator.pop(context, value.text.trim()),
                child: const Text('فك الحجز'),
              ),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  Future<void> _releaseOrderReservation() async {
    final reason = await _requestReservationReleaseReason();
    if (reason == null || !mounted) return;
    try {
      await ApiService().post({
        'action': 'order_reservation_release',
        'order_id': widget.orderId,
        'reason': reason,
      });
      if (!mounted) return;
      AppToast.show(context, 'تم فك حجز الطلب وتسجيل السبب');
      await _fetchDetails();
    } catch (error) {
      if (!mounted) return;
      AppToast.show(context, 'تعذر فك الحجز: $error', isError: true);
    }
  }

  Future<void> _updateStatus(String newStatus,
      {String? reason,
      String? creditOverrideReason,
      bool proxyForCustomer = false}) async {
    if (_provider == null) return;
    final order = _provider!.currentOrder;
    if (newStatus == 'approved' && order != null) {
      final subtotal = _provider!.subtotal;
      final discount = _provider!.discount ?? 0;
      final net = _provider!.subtotal - (_provider!.discount ?? 0);
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('تأكيد اعتماد الفاتورة'),
          content: Text(
            'الإجمالي: ${subtotal.toStringAsFixed(order.currencyDecimals ?? 2)} ${order.currency}\n'
            'الحسم: -${discount.toStringAsFixed(order.currencyDecimals ?? 2)} ${order.currency}\n'
            'الصافي المستحق: ${net.toStringAsFixed(order.currencyDecimals ?? 2)} ${order.currency}\n\n'
            'سيُرحّل الصافي إلى حساب الزبون عند الاعتماد.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('مراجعة'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('اعتماد وترحيل'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    if (newStatus == 'approved' &&
        order != null &&
        _canEditAccountingInvoiceNo &&
        (order.accountingInvoiceNo?.trim().isEmpty ?? true)) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('رقم الفاتورة المحاسبي غير مضاف'),
          content: const Text(
            'يمكنك الاعتماد الآن وإضافة الرقم لاحقاً، لكن يفضّل إدخاله قبل الاعتماد.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('العودة لإضافة الرقم'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('المتابعة دون رقم'),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }
    final success = await _provider!.updateStatus(
      newStatus,
      reason: reason,
      creditOverrideReason: creditOverrideReason,
      proxyForCustomer: proxyForCustomer,
    );

    if (!mounted) return;

    if (success) {
      final orders = context.read<OrdersProvider>();
      AppToast.show(
          context, 'تم تحديث حالة الطلب إلى: ${_getStatusText(newStatus)}');
      await _fetchDetails();
      await orders.syncAfterMutation(
          orderId: widget.orderId, status: newStatus);
    } else {
      final role = PermissionHelper.fromString(_role ?? '');
      if ((newStatus == 'shipping' || newStatus == 'approved') &&
          creditOverrideReason == null &&
          const {AppRole.admin, AppRole.manager}.contains(role) &&
          ((_provider!.errorMessage ?? '').contains('تجاوز الحد المسموح') ||
              (_provider!.errorMessage ?? '').contains('تجاوز حد السحب') ||
              (_provider!.errorMessage ?? '').contains('وصل إلى حد السحب'))) {
        final overrideReason = await _requestCreditOverrideReason();
        if (overrideReason != null && mounted) {
          await _updateStatus(
            newStatus,
            creditOverrideReason: overrideReason,
          );
        }
        return;
      }
      AppToast.show(context, 'فشل التحديث: ${_provider!.errorMessage}',
          isError: true);
    }
  }

  Future<void> _showProxyCustomerConfirm(OrderDetailProvider provider) async {
    final order = provider.currentOrder;
    if (order == null) return;
    final reasonController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('تأكيد السعر نيابةً عن الزبون'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'الطلب: ${order.orderNumber.isNotEmpty ? order.orderNumber : order.orderId}\n'
                  'الزبون: ${order.customerName.isNotEmpty ? order.customerName : order.customerId}',
                ),
                if (order.totalAmount != null) ...[
                  const SizedBox(height: 8),
                  Text('مبلغ العرض: ${order.totalAmount} ${order.currency}'),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: reasonController,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'سبب تنفيذ الإجراء نيابةً عن الزبون',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setDialogState(() {}),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: reasonController.text.trim().length >= 3
                  ? () => Navigator.pop(context, true)
                  : null,
              child: const Text('تأكيد نيابةً عنه'),
            ),
          ],
        ),
      ),
    );
    final proxyReason = reasonController.text.trim();
    reasonController.dispose();
    if (confirmed == true && mounted) {
      await _updateStatus(
        'customer_confirmed',
        reason: proxyReason,
        proxyForCustomer: true,
      );
    }
  }

  Future<void> _startOrResumeWarehousePrep(OrderDetailProvider provider) async {
    final order = provider.currentOrder;
    if (order == null) return;
    if (order.status.toLowerCase() == 'approved') {
      await _updateStatus('preparing');
      if (!mounted ||
          provider.currentOrder?.status.toLowerCase() != 'preparing') {
        return;
      }
    }
    if (provider.currentOrder?.status.toLowerCase() == 'preparing') {
      await _showWarehousePrepDialog(provider);
    }
  }

  Future<void> _showWarehousePrepDialog(OrderDetailProvider provider) async {
    final items = provider.items;
    final user = ApiService().currentUser ?? widget.session ?? {};
    final userId = (user['user_id'] ??
            user['id'] ??
            user['customer_id'] ??
            user['username'])
        ?.toString()
        .trim();
    final draftScope = userId == null || userId.isEmpty
        ? null
        : '${AppConfig.environmentName}:${AppConfig.apiUrl}:$userId:'
            '${user['role'] ?? _role}:${widget.orderId}';
    const draftStore = WarehousePreparationDraftStore();
    Map<String, dynamic>? savedDraft;
    String? draftLoadError;
    if (draftScope != null) {
      try {
        savedDraft = await draftStore.load(draftScope);
      } catch (error) {
        draftLoadError = error.toString();
      }
    }
    if (!mounted) return;
    final savedItems = <String, Map<String, dynamic>>{};
    final savedRows = savedDraft?['items'];
    if (savedRows is List) {
      for (final row in savedRows) {
        if (row is Map && row['item_id'] != null) {
          savedItems[row['item_id'].toString()] =
              Map<String, dynamic>.from(row);
        }
      }
    }
    String savedValue(String itemId, String key, String fallback) {
      return savedItems[itemId]?[key]?.toString() ?? fallback;
    }

    final quantityControllers = items
        .map((item) => TextEditingController(
              text: savedValue(
                item.itemId.toString(),
                'quantity_prepared',
                (item.isUnavailable
                        ? 0
                        : item.quantityPrepared ??
                            item.quantityApproved ??
                            item.quantityRequested ??
                            0)
                    .toString(),
              ),
            ))
        .toList();
    final packageNumberControllers = items
        .map((item) => TextEditingController(
              text: savedValue(
                  item.itemId.toString(),
                  'warehouse_package_numbers',
                  item.warehousePackageNumbers ?? ''),
            ))
        .toList();
    final noteControllers = items
        .map((item) => TextEditingController(
              text: savedValue(item.itemId.toString(), 'warehouse_note',
                  item.warehouseNote ?? ''),
            ))
        .toList();
    final customTypeControllers = items
        .map((item) => TextEditingController(
              text: savedValue(
                  item.itemId.toString(),
                  'warehouse_custom_package_type',
                  item.warehouseCustomPackageType ?? ''),
            ))
        .toList();
    final packageTypes = items.map((item) {
      final savedType =
          savedItems[item.itemId.toString()]?['warehouse_package_type'];
      if (['carton', 'bag', 'other'].contains(savedType)) {
        return savedType as String;
      }
      final type = item.warehousePackageType;
      return ['carton', 'bag', 'other'].contains(type) ? type : null;
    }).toList();
    final generalNoteController = TextEditingController(
      text: savedDraft?['warehouse_note']?.toString() ??
          provider.shipmentData?['warehouse_note']?.toString() ??
          '',
    );
    var saving = false;
    String? errorText;
    String? draftSaveError;
    Timer? draftTimer;
    final draftWrites = RecoverableWriteQueue();

    Future<void> persistDraft() {
      if (draftScope == null) return Future<void>.value();
      final draft = <String, dynamic>{
        'items': [
          for (var index = 0; index < items.length; index++)
            {
              'item_id': items[index].itemId,
              'quantity_prepared': quantityControllers[index].text.trim(),
              'warehouse_package_numbers':
                  packageNumberControllers[index].text.trim(),
              'warehouse_package_type': packageTypes[index] ?? '',
              'warehouse_custom_package_type':
                  customTypeControllers[index].text.trim(),
              'warehouse_note': noteControllers[index].text.trim(),
            },
        ],
        'warehouse_note': generalNoteController.text.trim(),
      };
      return draftWrites.enqueue(() => draftStore.save(draftScope, draft));
    }

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          void scheduleDraftSave() {
            if (draftScope == null) return;
            draftTimer?.cancel();
            draftTimer = Timer(const Duration(milliseconds: 350), () async {
              try {
                await persistDraft();
                if (context.mounted) {
                  setDialogState(() => draftSaveError = null);
                }
              } catch (error) {
                if (context.mounted) {
                  setDialogState(() => draftSaveError = error.toString());
                }
              }
            });
          }

          return AlertDialog(
            title: const Text('تعبئة وتجهيز الفاتورة'),
            content: SizedBox(
              width: 560,
              height: MediaQuery.of(context).size.height * 0.65,
              child: Column(
                children: [
                  if (savedDraft != null)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child:
                          Text('تم استعادة مسودة التجهيز المحفوظة على الجهاز'),
                    ),
                  if (draftScope == null)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: Text('تعذر تحديد الحساب؛ لن تُحفظ المسودة محليًا'),
                    ),
                  if (draftLoadError != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        'تعذر قراءة المسودة المحلية: $draftLoadError',
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final item = items[index];
                        final packageType = packageTypes[index];
                        return Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                                Text(
                                  'الكمية المعتمدة: ${item.quantityApproved ?? item.quantityRequested ?? 0} ${item.unit}',
                                ),
                                const SizedBox(height: 8),
                                TextField(
                                  controller: quantityControllers[index],
                                  inputFormatters: const [
                                    ThousandsSeparatorInputFormatter(),
                                  ],
                                  onChanged: (_) => scheduleDraftSave(),
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                                  decoration: InputDecoration(
                                    labelText:
                                        'الكمية التي تم تجهيزها (${item.unit})',
                                  ),
                                ),
                                TextField(
                                  controller: packageNumberControllers[index],
                                  onChanged: (_) => scheduleDraftSave(),
                                  decoration: const InputDecoration(
                                    labelText: 'رقم الطرد (مثال: 1 أو 1-2)',
                                  ),
                                ),
                                DropdownButtonFormField<String>(
                                  initialValue: packageType,
                                  decoration: const InputDecoration(
                                    labelText: 'نوع الطرد',
                                  ),
                                  items: const [
                                    DropdownMenuItem(
                                      value: 'carton',
                                      child: Text('كرتونة'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'bag',
                                      child: Text('كيس'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'other',
                                      child: Text('أخرى'),
                                    ),
                                  ],
                                  onChanged: (value) {
                                    setDialogState(
                                        () => packageTypes[index] = value);
                                    scheduleDraftSave();
                                  },
                                ),
                                if (packageType == 'other')
                                  TextField(
                                    controller: customTypeControllers[index],
                                    onChanged: (_) => scheduleDraftSave(),
                                    decoration: const InputDecoration(
                                      labelText: 'اكتب نوع الطرد',
                                    ),
                                  ),
                                TextField(
                                  controller: noteControllers[index],
                                  onChanged: (_) => scheduleDraftSave(),
                                  decoration: const InputDecoration(
                                    labelText: 'ملاحظة على هذا البند',
                                  ),
                                  maxLines: 2,
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  TextField(
                    controller: generalNoteController,
                    onChanged: (_) => scheduleDraftSave(),
                    decoration: const InputDecoration(
                      labelText: 'ملاحظات عامة للمستودع',
                    ),
                    maxLines: 2,
                  ),
                  if (errorText != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        errorText!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                  if (draftSaveError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        'تعذر حفظ المسودة المحلية: $draftSaveError',
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed:
                    saving ? null : () => Navigator.pop(dialogContext, false),
                child: const Text('إلغاء'),
              ),
              ElevatedButton(
                onPressed: saving
                    ? null
                    : () async {
                        draftTimer?.cancel();
                        final payload = <Map<String, dynamic>>[];
                        for (var index = 0; index < items.length; index++) {
                          final quantity = tryParseFormattedNumber(
                            quantityControllers[index].text.trim(),
                          );
                          if (quantity == null || quantity < 0) {
                            setDialogState(() {
                              errorText = 'تحقق من الكميات المدخلة لكل بند';
                            });
                            return;
                          }
                          payload.add({
                            'item_id': items[index].itemId,
                            'quantity_prepared': quantity,
                            'warehouse_package_numbers':
                                packageNumberControllers[index].text.trim(),
                            'warehouse_package_type': packageTypes[index] ?? '',
                            'warehouse_custom_package_type':
                                customTypeControllers[index].text.trim(),
                            'warehouse_note':
                                noteControllers[index].text.trim(),
                          });
                        }

                        setDialogState(() {
                          saving = true;
                          errorText = null;
                        });
                        try {
                          await persistDraft();
                        } catch (error) {
                          setDialogState(() {
                            draftSaveError = error.toString();
                          });
                        }
                        final success = await provider.confirmWarehousePrep(
                          items: payload,
                          warehouseNote: generalNoteController.text.trim(),
                        );
                        if (!context.mounted) return;
                        if (success) {
                          try {
                            if (draftScope != null) {
                              await draftStore.clear(draftScope);
                            }
                          } catch (error) {
                            setDialogState(() {
                              draftSaveError = error.toString();
                            });
                          }
                          if (!dialogContext.mounted) return;
                          Navigator.pop(dialogContext, true);
                        } else {
                          setDialogState(() {
                            saving = false;
                            errorText = provider.errorMessage ??
                                'تعذر حفظ بيانات التعبئة';
                          });
                        }
                      },
                child: saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('تم التجهيز'),
              ),
            ],
          );
        },
      ),
    );

    draftTimer?.cancel();
    if (saved != true && draftScope != null) {
      try {
        await persistDraft();
      } catch (error) {
        if (mounted) {
          AppToast.show(context, 'تعذر حفظ المسودة المحلية: $error',
              isError: true);
        }
      }
    }
    for (final controller in [
      ...quantityControllers,
      ...packageNumberControllers,
      ...noteControllers,
      ...customTypeControllers,
      generalNoteController,
    ]) {
      controller.dispose();
    }
    if (saved == true && mounted) {
      AppToast.show(context, 'تم حفظ التعبئة ونقل الطلب إلى جاهز للشحن');
      await _fetchDetails();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_provider == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final userRole = PermissionHelper.fromString(_role ?? 'user');
    final canPrice =
        PermissionHelper.hasPermission(userRole, AppPermission.priceOrder);

    return ChangeNotifierProvider.value(
      value: _provider!,
      child: Consumer<OrderDetailProvider>(
        builder: (context, provider, child) {
          if (!_isInitialized ||
              (provider.isLoading && provider.currentOrder == null)) {
            return Scaffold(
              appBar: AppBar(title: Text('طلب #${widget.orderId}')),
              body: OrderDetailsSkeleton(),
            );
          }

          if (provider.errorMessage != null && provider.currentOrder == null) {
            return Scaffold(
              appBar: AppBar(title: const Text('خطأ')),
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.error_outline,
                          color: Theme.of(context).colorScheme.error, size: 60),
                      const SizedBox(height: 16),
                      Text('خطأ: ${provider.errorMessage}',
                          textAlign: TextAlign.center),
                      const SizedBox(height: 20),
                      ElevatedButton(
                        onPressed: _fetchDetails,
                        child: const Text('إعادة المحاولة'),
                      )
                    ],
                  ),
                ),
              ),
            );
          }

          final order = provider.currentOrder;
          if (order == null) {
            return Scaffold(
              appBar: AppBar(title: const Text('طلب غير موجود')),
              body: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.search_off,
                      size: 64,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 16),
                    const Text('الطلب غير موجود'),
                    const SizedBox(height: 20),
                    ElevatedButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('العودة'),
                    ),
                  ],
                ),
              ),
            );
          }

          final status = order.status.toLowerCase();
          final canSeeFinancials = PermissionHelper.hasPermission(
                  userRole, AppPermission.viewProductPrices) ||
              PermissionHelper.hasPermission(
                  userRole, AppPermission.viewFinancials);

          return Scaffold(
            appBar: AppBar(
              title: Text('طلب #${order.orderNumber}'),
              actions: [
                if (userRole != AppRole.customer)
                  IconButton(
                    tooltip: 'نسخ رقم الطلب',
                    icon: const Icon(Icons.copy),
                    onPressed: () async {
                      await Clipboard.setData(
                          ClipboardData(text: order.orderNumber));
                      if (!context.mounted) return;
                      AppToast.show(context, 'تم نسخ رقم الطلب');
                    },
                  ),
                IconButton(
                  icon: const Icon(Icons.picture_as_pdf),
                  onPressed: () => _exportOrderPdf(provider),
                  tooltip: 'تصدير PDF',
                ),
                IconButton(
                  icon: const Icon(Icons.refresh),
                  onPressed: _fetchDetails,
                  tooltip: 'تحديث',
                ),
                if (userRole != AppRole.customer)
                  EntityAuditButton(
                    entity: 'Orders',
                    entityId: widget.orderId,
                    title: 'سجل الطلب #${order.orderNumber}',
                    session: widget.session,
                  ),
                if (canPrice && !provider.isStale && !provider.isLoading)
                  PopupMenuButton<String>(
                    onSelected: (value) {
                      if (value == 'price') _navigateToPricing(provider);
                    },
                    itemBuilder: (context) => [
                      const PopupMenuItem(
                        value: 'price',
                        child: ListTile(
                          leading: Icon(Icons.monetization_on),
                          title: Text('تسعير الطلب'),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            body: Column(
              children: [
                if (provider.isLoading)
                  const LinearProgressIndicator(minHeight: 2),
                if (provider.isStale)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text(
                      'نسخة محفوظة قديمة محتملة؛ إجراءات تعديل الطلب متوقفة حتى التحديث.',
                    ),
                  ),
                if (provider.errorMessage != null)
                  MaterialBanner(
                    content:
                        Text('تعذر تحديث التفاصيل: ${provider.errorMessage}'),
                    actions: [
                      TextButton(
                        onPressed: _fetchDetails,
                        child: const Text('إعادة المحاولة'),
                      ),
                    ],
                  ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  color: Theme.of(context)
                      .colorScheme
                      .surfaceContainerHighest
                      .withValues(alpha: 0.3),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            order.customerName,
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 18),
                          ),
                          _buildStatusBadge(order.status),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(Icons.calendar_today,
                              size: 14,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant),
                          const SizedBox(width: 4),
                          Text(
                            'تاريخ الطلب: ${order.createdAt?.toString().split(' ')[0] ?? ''}',
                            style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                                fontSize: 13),
                          ),
                        ],
                      ),
                      if (userRole != AppRole.customer &&
                          order.createdByRole?.isNotEmpty == true) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(Icons.person_outline,
                                size: 14,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant),
                            const SizedBox(width: 4),
                            Text(
                              'أدخل الطلب: ${order.createdBy ?? ''} (${PermissionHelper.getRoleNameAr(PermissionHelper.fromString(order.createdByRole!))})',
                              style: TextStyle(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                  fontSize: 13),
                            ),
                          ],
                        ),
                      ],
                      if (order.note?.trim().isNotEmpty == true ||
                          (order.accountantNotes?.trim().isNotEmpty == true &&
                              {
                                AppRole.admin,
                                AppRole.manager,
                                AppRole.accountant,
                                AppRole.customer,
                                AppRole.warehouse,
                              }.contains(userRole))) ...[
                        const SizedBox(height: 12),
                        _buildOrderNotes(order, userRole),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(8),
                    children: [
                      if (const {'admin', 'manager'}.contains(_role) &&
                          const {
                            'pending',
                            'submitted',
                            'processing',
                            'customer_changed',
                            'priced',
                            'customer_confirmed',
                          }.contains(order.status.toLowerCase()))
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: OutlinedButton.icon(
                              onPressed: provider.isLoading
                                  ? null
                                  : _releaseOrderReservation,
                              icon: const Icon(Icons.lock_open_outlined),
                              label: const Text('فك حجز الكميات'),
                            ),
                          ),
                        ),
                      if (provider.items.isEmpty)
                        const OrderEmptyStateWidget()
                      else
                        OrderItemsListView(role: _role ?? 'user'),
                      if (provider.shipmentData != null)
                        OrderShippingWidget(
                            shipmentData: provider.shipmentData!,
                            role: _role ?? 'user'),
                      if (canSeeFinancials || userRole == AppRole.customer)
                        _buildOrderFinancialSummary(provider),
                    ],
                  ),
                ),
              ],
            ),
            bottomNavigationBar: SafeArea(
              child: OrderActionsWidget(
                status: status,
                userRole: userRole,
                isBusy: provider.isLoading || provider.isStale || _isCancelling,
                onPrice: () => _navigateToPricing(provider),
                onApprove: () => _updateStatus(
                  userRole == AppRole.customer
                      ? 'customer_confirmed'
                      : 'approved',
                ),
                onProxyCustomerConfirm: () =>
                    _showProxyCustomerConfirm(provider),
                onCancel: () => _showCancelConfirmation(provider),
                onPrepare: () => _startOrResumeWarehousePrep(provider),
                onShip: () => _showShippingDialog(provider),
                onDeliver: () => _updateStatus('delivered'),
                onPrint: () => _exportOrderPdf(provider),
                onEdit: () => _editOrder(provider, userRole),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildOrderNotes(Order order, AppRole userRole) {
    final theme = Theme.of(context);
    final notes = <({String title, String? text, IconData icon, Color color})>[
      (
        title: 'ملاحظة الطلب',
        text: order.note,
        icon: Icons.chat_bubble_outline,
        color: theme.colorScheme.primary,
      ),
      if (const {
        AppRole.admin,
        AppRole.manager,
        AppRole.accountant,
        AppRole.customer,
        AppRole.warehouse,
      }.contains(userRole))
        (
          title: 'ملاحظة المحاسب',
          text: order.accountantNotes,
          icon: Icons.edit_note,
          color: theme.colorScheme.tertiary,
        ),
    ].where((note) => note.text?.trim().isNotEmpty == true).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: notes
          .map(
            (note) => Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: note.color.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: note.color.withValues(alpha: 0.22)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(note.icon, size: 18, color: note.color),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          note.title,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: note.color,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          note.text!.trim(),
                          style: theme.textTheme.bodySmall?.copyWith(
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _buildOrderFinancialSummary(OrderDetailProvider provider) {
    final order = provider.currentOrder;
    if (order == null) return const SizedBox.shrink();

    final isCustomer =
        PermissionHelper.fromString(_role ?? '') == AppRole.customer;
    final hasPricing = OrderStatusMapper.hasPricing(order.status);

    // Initial total based on requested quantities
    final initialTotal = provider.items.fold(
        0.0,
        (sum, item) =>
            sum + (item.displayPrice * (item.quantityRequested ?? 0.0)));

    // Final total based on approved quantities (if available)
    final approvedTotal = provider.subtotal;

    final discount = provider.discount ?? 0.0;
    final discountLabel = order.discountType == 'percent' &&
            order.discountInput?.isNotEmpty == true
        ? 'الحسم (${order.discountInput})'
        : 'الحسم';
    final shipping = provider.shippingCost ?? 0.0;
    final finalAmount = hasPricing
        ? approvedTotal - discount + shipping
        : (order.totalAmount ?? provider.total);
    final hasHistoricalPrices = provider.items.every(
      (item) => item.hasConfiguredUnitPrice || item.isUnavailable,
    );

    final theme = Theme.of(context);
    final grossTotal = hasPricing ? approvedTotal : initialTotal;
    return Card(
      margin: const EdgeInsets.only(top: 16, bottom: 80),
      elevation: 2,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.receipt_long, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  'ملخص الفاتورة',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (isCustomer)
              ..._customerInvoiceSummaryRows(order, theme)
            else ...[
              if (order.preorderAccepted) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.tertiaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.inventory_2_outlined, size: 18),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'طلب مسبق بسبب نقص المخزون؛ لم تُخصم الكمية غير المتاحة.',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (_canEditAccountingInvoiceNo) ...[
                _buildAccountingInvoiceNumber(order, provider),
                const Divider(height: 24),
              ],
              if (hasHistoricalPrices)
                _summaryRow(
                  hasPricing
                      ? 'المجموع الكلي قبل الحسم'
                      : 'المجموع التقديري للطلب',
                  '${grossTotal.toStringAsFixed(order.currencyDecimals ?? 2)} ${order.currency}',
                )
              else if (provider.items.isNotEmpty)
                Text(
                  'لا تتوفر أسعار محفوظة لبعض البنود.',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              const SizedBox(height: 6),
              _summaryRow(
                discountLabel,
                '-${discount.toStringAsFixed(order.currencyDecimals ?? 2)} ${order.currency}',
                color: discount > 0 ? theme.colorScheme.error : null,
              ),
              if (_canApproveOrderDiscount &&
                  order.discountStatus == 'pending_approval') ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () => _decideOrderDiscount('approve'),
                      icon: const Icon(Icons.verified_outlined),
                      label: const Text('اعتماد الحسم'),
                    ),
                    TextButton.icon(
                      onPressed: () => _decideOrderDiscount('reject'),
                      icon: const Icon(Icons.block_outlined),
                      label: const Text('رفض الحسم'),
                    ),
                  ],
                ),
              ],
              if (shipping > 0) ...[
                const SizedBox(height: 6),
                _summaryRow(
                  'تكلفة الشحن',
                  '+${shipping.toStringAsFixed(order.currencyDecimals ?? 2)} ${order.currency}',
                ),
              ],
              const SizedBox(height: 12),
              _buildNetTotalBar(
                theme,
                label: 'الصافي النهائي',
                amount:
                    '${finalAmount.toStringAsFixed(order.currencyDecimals ?? 2)} ${order.currency}',
              ),
              if (order.financialPostingStatus == 'pending')
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    'سيُرحّل المبلغ إلى حساب العميل عند الشحن، ويُحدد تاريخ الاستحقاق وفق مدة السداد المسجلة له.',
                    style: TextStyle(color: theme.colorScheme.tertiary),
                  ),
                )
              else if (order.dueDate?.isNotEmpty == true)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    'تاريخ الاستحقاق: ${order.dueDate}'
                    ' · مدة السداد: ${order.paymentTermDays ?? 0} يوم',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              if (order.previousBalance != null &&
                  order.financialPostingStatus != 'pending') ...[
                const SizedBox(height: 12),
                _summaryRow(
                  'رصيد الحساب السابق',
                  '${order.previousBalance!.toStringAsFixed(order.currencyDecimals ?? 2)} ${order.currency}',
                ),
                const SizedBox(height: 6),
                _summaryRow(
                  'الرصيد النهائي المتوقع',
                  '${(order.previousBalance! + finalAmount).toStringAsFixed(order.currencyDecimals ?? 2)} ${order.currency}',
                  isBold: true,
                  color: theme.colorScheme.primary,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _customerInvoiceSummaryRows(Order order, ThemeData theme) {
    final subtotal = order.invoiceSubtotal;
    final discount = order.invoiceDiscount;
    final netTotal = order.invoiceNetTotal;
    if (subtotal == null || discount == null || netTotal == null) {
      return [
        Text(
          'لم يتم إصدار الفاتورة بعد',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ];
    }

    final rows = <Widget>[
      _summaryRow(
        'المجموع الكلي قبل الحسم',
        _formatCustomerMoney(subtotal, order.currency),
      ),
      _summaryRow(
        'الحسم',
        '-${_formatCustomerMoney(discount, order.currency)}',
        color: theme.colorScheme.error,
      ),
      const SizedBox(height: 12),
      _buildNetTotalBar(
        theme,
        label: 'الصافي النهائي',
        amount: _formatCustomerMoney(netTotal, order.currency),
      ),
    ];

    final dueDate = _formatDueDate(order.dueDate);
    if (dueDate != null) {
      rows.add(
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(
            'تاريخ الاستحقاق: $dueDate'
            '${order.paymentTermDays != null ? ' · مدة السداد: ${order.paymentTermDays} يوم' : ''}',
            style: theme.textTheme.bodySmall,
          ),
        ),
      );
    }

    if (order.previousBalance != null &&
        order.currentBalance != null &&
        order.financialPostingStatus != 'pending') {
      rows
        ..add(const SizedBox(height: 12))
        ..add(_summaryRow(
          'رصيد الحساب السابق',
          _formatCustomerMoney(order.previousBalance!, order.currency),
        ))
        ..add(const SizedBox(height: 6))
        ..add(_summaryRow(
          'الرصيد النهائي المتوقع',
          _formatCustomerMoney(order.currentBalance!, order.currency),
          isBold: true,
          color: theme.colorScheme.primary,
        ));
    }
    return rows;
  }

  String _formatCustomerMoney(num amount, String currency) {
    final provider = Provider.of<CurrencyProvider?>(context, listen: false);
    if (provider == null) {
      return '$currency ${formatGroupedNumber(amount, decimals: 2)}';
    }
    return CurrencyService.formatPrice(
      provider.convertPrice(amount.toDouble(), currency),
      provider.displayCurrency,
    );
  }

  String? _formatDueDate(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final date = DateTime.tryParse(value);
    if (date != null) return DateFormat('yyyy/MM/dd').format(date);

    final match = RegExp(
      r'\b([A-Za-z]{3})\s+(\d{1,2})\s+(\d{4})\b',
    ).firstMatch(value);
    if (match == null) return null;
    final month = const {
      'Jan': '01',
      'Feb': '02',
      'Mar': '03',
      'Apr': '04',
      'May': '05',
      'Jun': '06',
      'Jul': '07',
      'Aug': '08',
      'Sep': '09',
      'Oct': '10',
      'Nov': '11',
      'Dec': '12',
    }[match.group(1)];
    if (month == null) return null;
    return '${match.group(3)}/$month/${match.group(2)!.padLeft(2, '0')}';
  }

  Widget _buildNetTotalBar(
    ThemeData theme, {
    required String label,
    required String amount,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onPrimaryContainer,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              amount,
              textAlign: TextAlign.end,
              softWrap: true,
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.onPrimaryContainer,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool get _canApproveOrderDiscount {
    final role = PermissionHelper.fromString(_role ?? '');
    return role == AppRole.admin || role == AppRole.manager;
  }

  Future<void> _decideOrderDiscount(String decision) async {
    final order = _provider?.currentOrder;
    if (order == null || !_canApproveOrderDiscount) return;
    final reasonController = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(decision == 'approve' ? 'اعتماد الحسم' : 'رفض الحسم'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'الحسم ${order.discount?.toStringAsFixed(order.currencyDecimals ?? 2) ?? '0'} '
              '${order.currency} · الصافي '
              '${(order.totalAmount ?? 0).toStringAsFixed(order.currencyDecimals ?? 2)} '
              '${order.currency}',
            ),
            const SizedBox(height: 8),
            TextField(
              controller: reasonController,
              autofocus: true,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'سبب القرار (إلزامي)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () {
              final value = reasonController.text.trim();
              if (value.length < 3) return;
              Navigator.pop(context, value);
            },
            child: Text(decision == 'approve' ? 'اعتماد' : 'تأكيد الرفض'),
          ),
        ],
      ),
    );
    reasonController.dispose();
    if (reason == null || !mounted) return;
    try {
      await ApiService().post({
        'action': 'order_discount_approval',
        'order_id': order.orderId,
        'decision': decision,
        'reason': reason,
      });
      if (!mounted) return;
      AppToast.show(
        context,
        decision == 'approve'
            ? 'تم اعتماد الحسم'
            : 'تم رفض الحسم؛ أعد التسعير قبل اعتماد الفاتورة',
      );
      await _fetchDetails();
    } catch (error) {
      if (!mounted) return;
      AppToast.show(context, 'تعذر حفظ قرار الحسم: $error', isError: true);
    }
  }

  bool get _canEditAccountingInvoiceNo => {
        AppRole.admin,
        AppRole.manager,
        AppRole.accountant,
      }.contains(PermissionHelper.fromString(_role ?? ''));

  Widget _buildAccountingInvoiceNumber(
      Order order, OrderDetailProvider provider) {
    final theme = Theme.of(context);
    final number = order.accountingInvoiceNo?.trim() ?? '';
    final updatedAt = order.accountingInvoiceNoUpdatedAt;
    return Row(
      children: [
        const Icon(Icons.receipt_long_outlined),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('رقم الفاتورة الأصلي في البرنامج المحاسبي'),
              SelectableText(
                number.isEmpty ? 'غير مضاف' : number,
                style: theme.textTheme.titleMedium,
              ),
              if (updatedAt != null)
                Text(
                  'آخر تحديث: ${DateFormat('yyyy/MM/dd HH:mm').format(updatedAt.toLocal())}'
                  '${order.accountingInvoiceNoUpdatedBy?.isNotEmpty == true ? ' - ${order.accountingInvoiceNoUpdatedBy}' : ''}',
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
        ),
        if (number.isNotEmpty)
          IconButton(
            tooltip: 'نسخ رقم الفاتورة',
            icon: const Icon(Icons.copy),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: number));
              if (mounted) {
                AppToast.show(context, 'تم نسخ رقم الفاتورة');
              }
            },
          ),
        IconButton(
          tooltip: 'تعديل رقم الفاتورة',
          icon: const Icon(Icons.edit_outlined),
          onPressed: provider.isLoading
              ? null
              : () => _editAccountingInvoiceNo(order, provider),
        ),
      ],
    );
  }

  Future<void> _editAccountingInvoiceNo(
      Order order, OrderDetailProvider provider) async {
    final controller = TextEditingController(
      text: order.accountingInvoiceNo ?? '',
    );
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('رقم الفاتورة الأصلي'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 64,
          decoration: const InputDecoration(
            labelText: 'رقم الفاتورة في البرنامج المحاسبي',
            helperText: 'اتركه فارغاً لإزالة الرقم',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
    final invoiceNumber = value?.replaceAll(RegExp(r'\s+'), ' ').trim();
    controller.dispose();
    if (invoiceNumber == null || !mounted) return;
    try {
      final response = await ApiService().orders.updateAccountingInvoiceNumber(
            orderId: order.orderId,
            invoiceNumber: invoiceNumber,
          );
      if (response['ok'] != true && response['success'] != true) {
        throw Exception(response['error'] ?? 'تعذر حفظ رقم الفاتورة');
      }
      await provider.fetchOrderDetails(order.orderId);
      if (mounted) {
        await context.read<OrdersProvider>().syncAfterMutation();
      }
      if (mounted) {
        AppToast.show(context, 'تم حفظ رقم الفاتورة المحاسبي');
      }
    } catch (error) {
      if (mounted) {
        AppToast.show(context, 'تعذر حفظ رقم الفاتورة: $error', isError: true);
      }
    }
  }

  Widget _summaryRow(String label, String value,
      {bool isBold = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                  fontWeight: isBold ? FontWeight.bold : FontWeight.normal),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              softWrap: true,
              style: TextStyle(
                fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusBadge(String status) {
    final color = _getStatusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        _getStatusText(status),
        style:
            TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 11),
      ),
    );
  }

  Color _getStatusColor(String status) {
    return Color(OrderStatusMapper.getStatusColorHex(status));
  }

  String _getStatusText(String status) {
    return OrderStatusMapper.getArabicStatus(status);
  }

  Future<void> _showCancelConfirmation(OrderDetailProvider provider) async {
    if (_isCancelling) return;
    final reasonController = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تأكيد إلغاء الطلب'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('سيُحفظ سبب الإلغاء وسجل العملية.'),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'سبب الإلغاء (اختياري)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('رجوع'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () =>
                Navigator.pop(dialogContext, reasonController.text.trim()),
            child: const Text('تأكيد الإلغاء'),
          ),
        ],
      ),
    );
    reasonController.dispose();
    if (reason == null || !mounted) return;

    setState(() => _isCancelling = true);
    final success = await provider.cancelOrder(
      reason: reason.isEmpty ? null : reason,
    );
    if (!mounted) return;
    setState(() => _isCancelling = false);
    if (success) {
      Navigator.pop(context, true);
    } else {
      AppToast.show(context, 'تعذر إلغاء الطلب: ${provider.errorMessage}',
          isError: true);
    }
  }

  void _showShippingDialog(OrderDetailProvider provider) {
    final carrierController = TextEditingController();
    final trackingController = TextEditingController();
    final packagesController = TextEditingController(text: '1');

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('بيانات الشحن'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: carrierController,
              decoration:
                  const InputDecoration(labelText: 'شركة الشحن / السائق'),
            ),
            TextField(
              controller: trackingController,
              decoration:
                  const InputDecoration(labelText: 'رقم التتبع / البوليصة'),
            ),
            TextField(
              controller: packagesController,
              inputFormatters: const [
                ThousandsSeparatorInputFormatter(allowDecimal: false),
              ],
              decoration: const InputDecoration(labelText: 'عدد الطرود'),
              keyboardType: TextInputType.number,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () {
              provider.setShipmentData({
                'carrier': carrierController.text,
                'tracking': trackingController.text,
                'packages':
                    tryParseFormattedInteger(packagesController.text.trim()) ??
                        1,
                'shipped_at': DateTime.now().toIso8601String(),
              });
              Navigator.pop(context);
              _updateStatus('shipping');
            },
            child: const Text('تأكيد الشحن'),
          ),
        ],
      ),
    );
  }

  void _navigateToPricing(OrderDetailProvider provider) {
    if (provider.currentOrder == null) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => OrderPricingScreen(
          order: provider.currentOrder!,
        ),
      ),
    ).then((saved) async {
      await _fetchDetails();
      if (saved == true && mounted) {
        await context.read<OrdersProvider>().syncAfterMutation();
      }
    });
  }

  Future<void> _editOrder(
      OrderDetailProvider provider, AppRole userRole) async {
    final order = provider.currentOrder;
    if (order == null || !OrderEditPolicy.canEdit(userRole, order.status)) {
      return;
    }

    if (userRole == AppRole.warehouse) {
      await _startOrResumeWarehousePrep(provider);
      return;
    }

    final updated = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => OrderEditScreen(order: order, role: userRole),
      ),
    );
    if (updated == true && mounted) await _fetchDetails();
  }

  Future<void> _exportOrderPdf(OrderDetailProvider provider) async {
    final order = provider.currentOrder;
    if (order == null || order.items == null) {
      if (mounted) {
        AppToast.show(context, 'تعذر التصدير: بنود الطلب المحفوظة غير متوفرة',
            isError: true);
      }
      return;
    }
    final role = PermissionHelper.fromString(_role ?? '');
    final canSeeFinancials = PermissionHelper.hasPermission(
            role, AppPermission.viewProductPrices) ||
        PermissionHelper.hasPermission(role, AppPermission.viewFinancials) ||
        PermissionHelper.hasPermission(
            role, AppPermission.viewSellingPriceOnly);
    final hasPricing = OrderStatusMapper.hasPricing(order.status);
    final canViewAccountingInvoiceNo = const {
      AppRole.admin,
      AppRole.manager,
      AppRole.accountant,
    }.contains(role);
    final snapshot = <String, dynamic>{
      'invoice_id': 'order-${order.orderId}',
      'invoice_number': order.orderNumber,
      'kind': 'order',
      if (canViewAccountingInvoiceNo &&
          order.accountingInvoiceNo?.trim().isNotEmpty == true)
        'accounting_invoice_no': order.accountingInvoiceNo!.trim(),
      'status': order.status,
      'status_label': _getStatusText(order.status),
      'invoice_date': order.createdAt?.toIso8601String(),
      if (canSeeFinancials && order.dueDate?.isNotEmpty == true)
        'due_date': order.dueDate,
      'customer_name': order.customerName,
      'customer_phone': order.customerPhone,
      'currency': order.currency,
      'currency_decimals': order.currencyDecimals ?? 2,
      'subtotal': canSeeFinancials ? provider.subtotal : null,
      'discount': canSeeFinancials ? order.discount : null,
      'discount_type': canSeeFinancials ? order.discountType : null,
      'discount_input': canSeeFinancials ? order.discountInput : null,
      'discount_reason': canSeeFinancials ? order.discountReason : null,
      'shipping_cost': canSeeFinancials ? order.shippingCost : null,
      'net_total': canSeeFinancials
          ? provider.subtotal -
              (order.discount ?? 0) +
              (order.shippingCost ?? 0)
          : null,
      'accountant_notes': order.accountantNotes,
      'shipment_summary': provider.shipmentData == null
          ? ''
          : ShipmentSummary.formatAll(provider.shipmentData!),
      'items': provider.items
          .map((item) => {
                'code': item.code,
                'name_snapshot': item.name,
                'quantity': hasPricing
                    ? (item.quantityApproved ?? item.quantityRequested)
                    : item.quantityRequested,
                'unit': item.unit,
                'currency': item.currency,
                'unit_price': !canSeeFinancials || item.isUnavailable
                    ? null
                    : (hasPricing
                        ? (item.finalPrice ??
                            item.priceOffer ??
                            item.defaultPrice)
                        : (item.priceOffer ?? item.defaultPrice)),
                'line_total':
                    canSeeFinancials && hasPricing && !item.isUnavailable
                        ? item.savedLineTotal
                        : null,
                'accountant_note': item.accountantNote,
              })
          .toList(),
    };
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => SalesInvoicePdfScreen(invoice: snapshot),
      ),
    );
  }
}
