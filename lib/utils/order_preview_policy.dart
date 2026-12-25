import '../models/order_item.dart';
import 'permissions.dart';

/// صلاحيات عرض شاشة "ملخص الطلب" حسب الدور.
///
/// هذا الملف هو المكان الوحيد الذي يحدد ما يراه كل دور؛ واجهة العرض
/// تقرأ هذه الحقول فقط ولا تحتوي على منطق صلاحيات.
class OrderPreviewAccess {
  /// بطاقة "ملخص الفاتورة": الإجمالي والحسم والرسوم والصافي وطريقة الدفع.
  final bool showInvoiceCard;

  /// سعر الوحدة والإجمالي لكل منتج داخل بطاقة المنتجات.
  final bool showLinePrices;

  /// اسم الزبون في بطاقة الشحن/الزبون.
  final bool showCustomerName;

  /// رقم هاتف المستلم.
  final bool showCustomerPhone;

  /// بطاقة "ملخص الشحن" (المستلم، العنوان، المدينة، الملاحظات، التسليم).
  final bool showShippingCard;

  /// العنوان والمدينة ضمن بطاقة الشحن.
  final bool showAddress;

  /// بطاقة "ملخص المنتجات".
  final bool showProductsCard;

  /// ملاحظات الطلب العامة.
  final bool showOrderNotes;

  const OrderPreviewAccess({
    required this.showInvoiceCard,
    required this.showLinePrices,
    required this.showCustomerName,
    required this.showCustomerPhone,
    required this.showShippingCard,
    required this.showAddress,
    required this.showProductsCard,
    required this.showOrderNotes,
  });

  /// تحديد الصلاحيات انطلاقًا من الدور المحدد في الجلسة.
  factory OrderPreviewAccess.forRole(AppRole role) {
    final canViewPrices = PermissionHelper.hasAnyPermission(role, const {
      AppPermission.viewProductPrices,
      AppPermission.viewSellingPriceOnly,
    });
    final canViewProducts = PermissionHelper.hasPermission(
      role,
      AppPermission.viewProducts,
    );

    switch (role) {
      case AppRole.admin:
      case AppRole.manager:
        return OrderPreviewAccess(
          showInvoiceCard: true,
          showLinePrices: canViewPrices,
          showCustomerName: true,
          showCustomerPhone: true,
          showShippingCard: true,
          showAddress: true,
          showProductsCard: canViewProducts,
          showOrderNotes: true,
        );
      case AppRole.accountant:
        return OrderPreviewAccess(
          showInvoiceCard: true,
          showLinePrices: canViewPrices,
          showCustomerName: true,
          showCustomerPhone: false,
          showShippingCard: false,
          showAddress: false,
          showProductsCard: canViewProducts,
          showOrderNotes: false,
        );
      case AppRole.warehouse:
        return OrderPreviewAccess(
          showInvoiceCard: false,
          showLinePrices: canViewPrices,
          showCustomerName: true,
          showCustomerPhone: true,
          showShippingCard: true,
          showAddress: true,
          showProductsCard: canViewProducts,
          showOrderNotes: true,
        );
      case AppRole.salesperson:
        return OrderPreviewAccess(
          showInvoiceCard: false,
          showLinePrices: canViewPrices,
          showCustomerName: true,
          showCustomerPhone: true,
          showShippingCard: true,
          showAddress: true,
          showProductsCard: canViewProducts,
          showOrderNotes: true,
        );
      case AppRole.customer:
        return OrderPreviewAccess(
          showInvoiceCard: true,
          showLinePrices: canViewPrices,
          showCustomerName: true,
          showCustomerPhone: true,
          showShippingCard: true,
          showAddress: true,
          showProductsCard: canViewProducts,
          showOrderNotes: true,
        );
      case AppRole.user:
        return OrderPreviewAccess(
          showInvoiceCard: false,
          showLinePrices: false,
          showCustomerName: false,
          showCustomerPhone: false,
          showShippingCard: false,
          showAddress: false,
          showProductsCard: canViewProducts,
          showOrderNotes: false,
        );
    }
  }
}

/// التحقق من الحقول المطلوبة قبل تأكيد الطلب.
///
/// يعيد خريطة: مفتاح الحقل ← رسالة الخطأ. المفاتيح:
/// - `customer`: لم يتم تحديد الزبون.
/// - `items`: السلة فارغة.
/// - `item:<index>:quantity` / `item:<index>:price` / `item:<index>:unit`.
Map<String, String> validateOrderForSubmission({
  required String? customerId,
  required bool isStaffOrder,
  required List<OrderItem> items,
  String currency = 'USD',
  double discount = 0,
  double fees = 0,
  double? shippingCost,
}) {
  final errors = <String, String>{};
  final normalizedCurrency = currency.trim().toUpperCase();

  if ((customerId ?? '').isEmpty) {
    errors['customer'] = isStaffOrder
        ? 'اختر الزبون صاحب الطلب أولاً'
        : 'تعذر تحديد حساب الزبون';
  }

  if (items.isEmpty) {
    errors['items'] = 'أضف منتجًا واحدًا على الأقل إلى الطلب';
    return errors;
  }

  if (!const {'USD', 'SYP'}.contains(normalizedCurrency)) {
    errors['amounts'] = 'عملة المستند غير مدعومة';
  }
  if (!discount.isFinite ||
      discount < 0 ||
      !fees.isFinite ||
      fees < 0 ||
      (shippingCost != null && (!shippingCost.isFinite || shippingCost < 0))) {
    errors['amounts'] =
        'الحسم والرسوم وتكلفة الشحن يجب أن تكون أرقامًا غير سالبة';
  }

  var subtotal = 0.0;
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final quantity = item.quantity;
    if (quantity == null || !quantity.isFinite || quantity <= 0) {
      errors['item:$i:quantity'] =
          'الكمية للصنف ${item.name} يجب أن تكون أكبر من صفر';
    }
    if (!item.hasConfiguredUnitPrice && item.offer == null) {
      errors['item:$i:price'] =
          'سعر الوحدة ${item.selectedUnit ?? item.unit} غير مضبوط للصنف ${item.name}';
    }
    if (!item.hasConfiguredUnitConversion) {
      errors['item:$i:unit'] =
          'معامل تحويل الوحدة غير مضبوط للصنف ${item.name}';
    }
    if (item.currency.trim().toUpperCase() != normalizedCurrency) {
      errors['amounts'] = 'عملة أحد البنود لا تطابق عملة المستند';
    }
    final lineTotal = item.total;
    if (!lineTotal.isFinite || lineTotal < 0) {
      errors['amounts'] = 'إجمالي أحد البنود غير صالح';
    } else {
      subtotal += lineTotal;
    }
  }

  if (discount.isFinite && discount > subtotal) {
    errors['amounts'] = 'الحسم لا يمكن أن يتجاوز إجمالي المنتجات';
  }
  final effectiveShippingCost =
      shippingCost != null && shippingCost.isFinite && shippingCost >= 0
          ? shippingCost
          : 0.0;
  final net = subtotal -
      (discount.isFinite ? discount : 0) +
      (fees.isFinite ? fees : 0) +
      effectiveShippingCost;
  if ((!net.isFinite || net < 0) && errors['amounts'] == null) {
    errors['amounts'] = 'صافي الطلب غير صالح';
  }

  return errors;
}
