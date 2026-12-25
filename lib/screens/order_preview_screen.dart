import 'package:flutter/material.dart';
import '../models/order_item.dart';
import '../utils/number_utils.dart';
import '../utils/order_preview_policy.dart';
import '../utils/permissions.dart';

/// شاشة "ملخص الطلب" قبل التأكيد.
///
/// تُرجع `true` عند الضغط على "تأكيد الطلب" و`false`/`null` عند "تعديل"
/// أو الرجوع، ولا تعدّل أي بيانات؛ لذا تبقى بيانات شاشة الإدخال كما هي.
class OrderPreviewScreen extends StatelessWidget {
  final AppRole role;
  final List<OrderItem> items;
  final String currency;
  final String? customerId;
  final bool isStaffOrder;
  final String customerName;
  final String? customerPhone;
  final String? address;
  final String? city;
  final String? shippingNote;
  final String? deliveryMethod;
  final String? deliveryDate;
  final String? paymentMethod;
  final String? orderNote;
  final double discount;
  final double fees;
  final double? shippingCost;

  const OrderPreviewScreen({
    super.key,
    required this.role,
    required this.items,
    required this.currency,
    required this.customerId,
    required this.isStaffOrder,
    required this.customerName,
    this.customerPhone,
    this.address,
    this.city,
    this.shippingNote,
    this.deliveryMethod,
    this.deliveryDate,
    this.paymentMethod,
    this.orderNote,
    this.discount = 0,
    this.fees = 0,
    this.shippingCost,
  });

  @override
  Widget build(BuildContext context) {
    final access = OrderPreviewAccess.forRole(role);
    final errors = validateOrderForSubmission(
      customerId: customerId,
      isStaffOrder: isStaffOrder,
      items: items,
      currency: currency,
      discount: discount,
      fees: fees,
      shippingCost: shippingCost,
    );
    final subtotal = items.fold<double>(0, (sum, item) => sum + item.total);
    final safeDiscount = discount.isFinite ? discount : 0;
    final safeFees = fees.isFinite ? fees : 0;
    final shippingAmount = shippingCost;
    final safeShippingCost =
        shippingAmount != null && shippingAmount.isFinite && shippingAmount >= 0
            ? shippingAmount
            : 0.0;
    final net = subtotal - safeDiscount + safeFees + safeShippingCost;

    return Scaffold(
      appBar: AppBar(title: const Text('ملخص الطلب')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (access.showCustomerName || access.showCustomerPhone)
              _SectionCard(
                title: 'بيانات الزبون',
                icon: Icons.person_outline,
                children: [
                  if (access.showCustomerName)
                    _InfoRow(label: 'الاسم', value: customerName),
                  if (access.showCustomerPhone && customerPhone != null)
                    _InfoRow(label: 'الهاتف', value: customerPhone!),
                  if (errors['customer'] != null)
                    _FieldError(message: errors['customer']!),
                ],
              ),
            if (access.showInvoiceCard)
              _SectionCard(
                title: 'ملخص الفاتورة',
                icon: Icons.receipt_long_outlined,
                children: [
                  _InfoRow(
                    label: 'إجمالي المنتجات',
                    value: formatMoneyGrouped(subtotal, currency: currency),
                  ),
                  if (discount.isFinite && discount > 0)
                    _InfoRow(
                      label: 'الحسم',
                      value:
                          '-${formatMoneyGrouped(discount, currency: currency)}',
                    ),
                  if (fees.isFinite && fees > 0)
                    _InfoRow(
                      label: 'الرسوم',
                      value: formatMoneyGrouped(fees, currency: currency),
                    ),
                  const Divider(height: 20),
                  _TotalRow(
                    label: 'الصافي',
                    value: formatMoneyGrouped(net, currency: currency),
                  ),
                  if (paymentMethod != null)
                    _InfoRow(label: 'طريقة الدفع', value: paymentMethod!),
                ],
              ),
            if (access.showShippingCard)
              _SectionCard(
                title: 'ملخص الشحن',
                icon: Icons.local_shipping_outlined,
                children: [
                  if (access.showAddress && address != null)
                    _InfoRow(label: 'العنوان', value: address!),
                  if (access.showAddress && city != null)
                    _InfoRow(label: 'المدينة', value: city!),
                  _InfoRow(
                    label: 'طريقة التسليم',
                    value: deliveryMethod?.trim().isNotEmpty == true
                        ? deliveryMethod!.trim()
                        : 'غير محددة',
                  ),
                  if (deliveryDate != null)
                    _InfoRow(label: 'التسليم المتوقع', value: deliveryDate!),
                  if (shippingNote != null && shippingNote!.isNotEmpty)
                    _InfoRow(label: 'ملاحظات الشحن', value: shippingNote!),
                  if (shippingAmount != null &&
                      shippingAmount.isFinite &&
                      shippingAmount > 0)
                    _InfoRow(
                      label: 'رسوم الشحن',
                      value: formatMoneyGrouped(shippingAmount,
                          currency: currency),
                    )
                  else if (shippingAmount == null)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 4),
                      child: Text('تكلفة الشحن غير محددة'),
                    )
                  else
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 4),
                      child: Text('الشحن مجاني'),
                    ),
                  if (access.showOrderNotes &&
                      orderNote != null &&
                      orderNote!.trim().isNotEmpty)
                    _InfoRow(label: 'ملاحظات الطلب', value: orderNote!),
                ],
              ),
            if (access.showProductsCard)
              _SectionCard(
                title: 'ملخص المنتجات',
                icon: Icons.inventory_2_outlined,
                children: [
                  for (var i = 0; i < items.length; i++)
                    _ProductRow(
                      item: items[i],
                      currency: currency,
                      showPrices: access.showLinePrices,
                      errors: [
                        for (final entry in errors.entries)
                          if (entry.key.startsWith('item:$i:')) entry.value,
                      ],
                    ),
                ],
              ),
            if (errors['items'] != null) _FieldError(message: errors['items']!),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (errors['amounts'] != null)
                _FieldError(message: errors['amounts']!),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('تعديل'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: errors.isEmpty
                          ? () => Navigator.pop(context, true)
                          : null,
                      child: const Text('تأكيد الطلب'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<Widget> children;

  const _SectionCard({
    required this.title,
    required this.icon,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: colors.primary),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: Text(
              value,
              textAlign: TextAlign.start,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class _TotalRow extends StatelessWidget {
  final String label;
  final String value;

  const _TotalRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductRow extends StatelessWidget {
  final OrderItem item;
  final String currency;
  final bool showPrices;
  final List<String> errors;

  const _ProductRow({
    required this.item,
    required this.currency,
    required this.showPrices,
    required this.errors,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quantity = item.quantity;
    final unit = item.selectedUnit ?? item.unit;
    final qtyText = quantity == null
        ? '-'
        : (quantity == quantity.roundToDouble()
            ? quantity.toInt().toString()
            : quantity.toStringAsFixed(2));

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            item.name,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Wrap(
            spacing: 12,
            runSpacing: 2,
            children: [
              Text('الكمية: $qtyText $unit', style: theme.textTheme.bodySmall),
              if (showPrices)
                Text(
                  'سعر الوحدة: ${formatMoneyGrouped(item.displayPrice, currency: currency)}',
                  style: theme.textTheme.bodySmall,
                ),
              if (showPrices)
                Text(
                  'الإجمالي: ${formatMoneyGrouped(item.total, currency: currency)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
          for (final error in errors) _FieldError(message: error),
        ],
      ),
    );
  }
}

class _FieldError extends StatelessWidget {
  final String message;

  const _FieldError({required this.message});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.error;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: color, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
