import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../order_status_mapper.dart';
import '../../providers/providers.dart';
import '../../models/models.dart';
import '../../utils/utils.dart';
import '../../widgets/product_image_widget.dart';

/// Widget لعرض قائمة أصناف الطلب مع دعم State Management
class OrderItemsListView extends StatelessWidget {
  final String role;

  const OrderItemsListView({super.key, required this.role});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final provider = Provider.of<OrderDetailProvider>(context);
    final items = provider.items;

    if (items.isEmpty) {
      return const Center(child: Text('لا توجد أصناف في هذا الطلب'));
    }

    final userRole = PermissionHelper.fromString(role);
    final bool showPrices = PermissionHelper.hasPermission(
            userRole, AppPermission.viewProductPrices) ||
        PermissionHelper.hasPermission(
            userRole, AppPermission.viewSellingPriceOnly);
    final hasPricing =
        OrderStatusMapper.hasPricing(provider.currentOrder?.status);

    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(8),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];

        return Card(
          margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ProductImageWidget(
                      imageUrl: item.imageUrl,
                      productName: item.name,
                      productCode: item.code,
                      width: 56,
                      height: 56,
                      borderRadius: BorderRadius.circular(8),
                      onTapImage: () => showProductImageViewer(
                        context,
                        imageUrl: item.imageUrl,
                        productName: item.name,
                        productCode: item.code,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.name,
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold)),
                          if (item.code.isNotEmpty)
                            Text(
                              'رمز المنتج: ${item.code}',
                              style: TextStyle(
                                color: theme.colorScheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          const SizedBox(height: 4),
                          Text(
                            'الوحدة: ${item.unit.isEmpty ? 'غير محددة' : item.unit}',
                            style: TextStyle(
                                color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (hasPricing)
                  _buildQuantityRow(
                      context, 'الكمية في الفاتورة', item.pricedQuantity, item)
                else
                  _buildQuantityRow(
                      context, 'المطلوب', item.quantityRequested ?? 0, item),
                if (!hasPricing &&
                    item.quantityApproved != null &&
                    item.quantityApproved! > 0)
                  _buildQuantityRow(
                      context, 'المعتمد', item.quantityApproved!, item,
                      color: theme.colorScheme.primary, isBold: true),
                if (item.quantityPrepared != null && item.quantityPrepared! > 0)
                  _buildQuantityRow(
                      context, 'المجهز', item.quantityPrepared!, item,
                      color: Colors.orange, isBold: true),
                _buildNotes(context, item, userRole),
                if (item.warehousePackageNumbers?.isNotEmpty == true)
                  Text(
                    'الطرد: ${item.warehousePackageNumbers} - ${_packageTypeLabel(item)}',
                    style: const TextStyle(fontSize: 12, color: Colors.indigo),
                  ),
                if (showPrices && item.hasConfiguredUnitPrice) ...[
                  const Divider(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          hasPricing && item.isUnavailable
                              ? 'غير متوفر'
                              : 'سعر الوحدة: ${formatMoneyShort(hasPricing ? item.pricedUnitPrice : item.displayPrice, currency: item.currency)}',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Text(
                        'الإجمالي: ${formatMoneyShort(hasPricing ? item.pricedLineTotal : item.total, currency: item.currency)}',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ],
                if (showPrices &&
                    !item.hasConfiguredUnitPrice &&
                    hasPricing &&
                    !item.isUnavailable) ...[
                  const Divider(height: 20),
                  Text(
                    'لا يوجد سعر محفوظ لهذا البند',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildNotes(BuildContext context, OrderItem item, AppRole userRole) {
    final theme = Theme.of(context);
    final notes = <({String title, String? text, IconData icon, Color color})>[
      (
        title: 'ملاحظة الزبون',
        text: item.customerNote,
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
          text: item.accountantNote,
          icon: Icons.edit_note,
          color: theme.colorScheme.tertiary,
        ),
      if (const {
        AppRole.admin,
        AppRole.manager,
        AppRole.accountant,
        AppRole.warehouse,
      }.contains(userRole))
        (
          title: 'ملاحظة المستودع',
          text: item.warehouseNote,
          icon: Icons.warehouse_outlined,
          color: Colors.orange.shade800,
        ),
    ].where((note) => note.text?.trim().isNotEmpty == true).toList();

    if (notes.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: notes
            .map(
              (note) => Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: note.color.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: note.color.withValues(alpha: 0.22),
                  ),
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
      ),
    );
  }

  Widget _buildQuantityRow(
      BuildContext context, String label, double quantity, OrderItem item,
      {Color? color, bool isBold = false}) {
    final theme = Theme.of(context);
    String unitInfo = item.unit;

    // Show conversion info if using secondary units
    if (item.unitFactor != null && item.unitFactor! != 1.0) {
      final baseQty = (quantity * item.unitFactor!).toStringAsFixed(2);
      unitInfo += ' ($baseQty ${item.unit1 ?? ''})';
    }

    return Text(
      '$label: $quantity $unitInfo',
      style: TextStyle(
        color: color ?? theme.colorScheme.onSurface,
        fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
        fontSize: 13,
      ),
    );
  }

  String _packageTypeLabel(OrderItem item) {
    switch (item.warehousePackageType) {
      case 'carton':
        return 'كرتونة';
      case 'bag':
        return 'كيس';
      case 'other':
        return item.warehouseCustomPackageType ?? 'أخرى';
      default:
        return '';
    }
  }
}
