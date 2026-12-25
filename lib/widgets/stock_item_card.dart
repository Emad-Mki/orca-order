import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/product.dart';
import '../utils/app_toast.dart';
import '../utils/number_utils.dart';
import 'product_image_widget.dart';

/// بطاقة مادة في شاشة المخزون: ثلاثة أقسام عمودية لتجنب تزاحم النص.
/// 1) الصورة + الاسم والرمز والمجموعة وشارة الكمية.
/// 2) معلومات إضافية داخل Wrap تلتف تلقائياً.
/// 3) صف أزرار إجراءات ثابت بمناطق لمس لا تقل عن 44.
class StockItemCard extends StatelessWidget {
  final Product product;
  final double quantity;
  final String statusLabel;
  final Color statusColor;
  final bool hasDraftLine;
  final bool showPrices;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback onHistory;
  final VoidCallback? onLowRequest;
  final VoidCallback? onAdjust;
  final VoidCallback? onStatus;
  final VoidCallback? onEdit;
  final VoidCallback? onEditLocation;

  const StockItemCard({
    super.key,
    required this.product,
    required this.quantity,
    required this.statusLabel,
    required this.statusColor,
    required this.onTap,
    required this.onHistory,
    this.hasDraftLine = false,
    this.showPrices = false,
    this.onLongPress,
    this.onLowRequest,
    this.onAdjust,
    this.onStatus,
    this.onEdit,
    this.onEditLocation,
  });

  static const double _radius = 14;
  static const double _thumbSize = 64;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_radius),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: statusColor),
            Expanded(
              child: InkWell(
                onTap: onTap,
                onLongPress: onLongPress,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildTopSection(context),
                      const SizedBox(height: 10),
                      _buildInfoSection(context),
                      const SizedBox(height: 4),
                      _buildActionsSection(context),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopSection(BuildContext context) {
    final theme = Theme.of(context);
    final p = product;
    final groupText = [p.group, p.subGroup]
        .where((part) => part.trim().isNotEmpty)
        .join(' / ');

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: ColoredBox(
            color: theme.colorScheme.surfaceContainerHighest,
            child: ProductImageWidget(
              imageUrl: p.imageUrl,
              width: _thumbSize,
              height: _thumbSize,
              fit: BoxFit.contain,
              borderRadius: BorderRadius.circular(12),
              productName: p.name,
              productCode: p.code,
              imageWidth: 160,
              onTapImage: () => _showImage(context),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                p.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              GestureDetector(
                onLongPress: () {
                  Clipboard.setData(ClipboardData(text: p.code));
                  AppToast.show(context, 'تم نسخ الرمز');
                },
                child: Text(
                  '\u200E${p.code}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (groupText.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  groupText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        Column(
          children: [
            Container(
              constraints: const BoxConstraints(minWidth: 52),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                formatGroupedNumber(quantity, decimals: _decimalsFor(quantity)),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: statusColor,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              statusLabel,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: statusColor,
              ),
            ),
            if (hasDraftLine)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.edit_note,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildInfoSection(BuildContext context) {
    final p = product;
    final chips = <Widget>[
      _infoChip(
          context,
          'المتاح للبيع',
          formatGroupedNumber(p.availableForSale,
              decimals: _decimalsFor(p.availableForSale)),
          highlight: true),
      _infoChip(
        context,
        'حالة البيع',
        p.availableForSale > 0 ? 'متاح للبيع' : 'غير متاح للبيع',
      ),
      if (p.reservedQuantity > 0)
        _infoChip(
            context,
            'المحجوز',
            formatGroupedNumber(p.reservedQuantity,
                decimals: _decimalsFor(p.reservedQuantity))),
      if (p.isolatedQuantity > 0)
        _infoChip(
            context,
            'معزول',
            formatGroupedNumber(p.isolatedQuantity,
                decimals: _decimalsFor(p.isolatedQuantity))),
      if (p.damagedQuantity > 0)
        _infoChip(
            context,
            'تالف',
            formatGroupedNumber(p.damagedQuantity,
                decimals: _decimalsFor(p.damagedQuantity))),
      if (p.expectedInboundQuantity > 0)
        _infoChip(
            context,
            'وارد متوقع',
            formatGroupedNumber(p.expectedInboundQuantity,
                decimals: _decimalsFor(p.expectedInboundQuantity))),
      if (p.reservationShortageQuantity > 0)
        _infoChip(
            context,
            'عجز الحجوزات',
            formatGroupedNumber(p.reservationShortageQuantity,
                decimals: _decimalsFor(p.reservationShortageQuantity))),
      if (p.minimumStock > 0)
        _infoChip(
            context,
            'الحد الأدنى',
            formatGroupedNumber(p.minimumStock,
                decimals: _decimalsFor(p.minimumStock))),
      if (p.unit.trim().isNotEmpty) _infoChip(context, 'الوحدة', p.unit),
      if (showPrices)
        _infoChip(
          context,
          'السعر',
          p.priceConfigured
              ? formatMoneyGrouped(p.price, currency: p.currency)
              : 'غير مسعّر',
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: chips,
        ),
        if (p.shelfLocation.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.location_on_outlined,
                size: 16,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  p.shelfLocation,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildActionsSection(BuildContext context) {
    final theme = Theme.of(context);
    final actions = <Widget>[
      _actionButton(
        context,
        icon: Icons.history,
        label: 'سجل الحركة',
        tooltip: 'سجل الحركات',
        color: theme.colorScheme.onSurfaceVariant,
        onPressed: onHistory,
      ),
      if (onLowRequest != null)
        _actionButton(
          context,
          icon: Icons.assignment_late_outlined,
          label: 'طلب نواقص',
          tooltip: 'طلب نواقص',
          color: Colors.orange.shade800,
          onPressed: onLowRequest!,
        ),
      if (onAdjust != null)
        _actionButton(
          context,
          icon: Icons.edit_note,
          label: 'تسوية',
          tooltip: 'تسوية مخزون موثقة',
          color: Colors.blue,
          onPressed: onAdjust!,
        ),
      if (onStatus != null)
        _actionButton(
          context,
          icon: Icons.inventory_2_outlined,
          label: 'العزل والتلف',
          tooltip: 'تحديث العزل والتلف والوارد',
          color: Colors.deepOrange,
          onPressed: onStatus!,
        ),
      if (onEdit != null)
        _actionButton(
          context,
          icon: Icons.edit_outlined,
          label: 'تعديل',
          tooltip: 'تعديل معلومات المادة',
          color: theme.colorScheme.primary,
          onPressed: onEdit!,
        ),
      if (onEditLocation != null)
        _actionButton(
          context,
          icon: Icons.location_on_outlined,
          label: 'مكان الرف',
          tooltip: 'تعديل مكان الرف',
          color: theme.colorScheme.primary,
          onPressed: onEditLocation!,
        ),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(
          height: 12,
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
        Row(
          children: [
            for (final action in actions) Expanded(child: action),
          ],
        ),
      ],
    );
  }

  Widget _infoChip(BuildContext context, String label, String value,
      {bool highlight = false}) {
    final theme = Theme.of(context);
    final color = highlight
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '$label: $value',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          fontWeight: highlight ? FontWeight.bold : FontWeight.w500,
          color: color,
        ),
      ),
    );
  }

  Widget _actionButton(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String tooltip,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
          foregroundColor: color,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: color),
            ),
          ],
        ),
      ),
    );
  }

  int _decimalsFor(double value) => value == value.roundToDouble() ? 0 : 2;

  void _showImage(BuildContext context) {
    final p = product;
    showProductImageViewer(
      context,
      imageUrl: p.imageUrl,
      productName: p.name,
      productCode: p.code,
      heroTag: 'product_image_${p.id ?? p.code}',
    );
  }
}
