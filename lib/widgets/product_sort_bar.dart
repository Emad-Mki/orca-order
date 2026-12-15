import 'package:flutter/material.dart';
import '../utils/product_sorting.dart';

/// اسم الخيار المعروض على الشريط وفي القائمة.
String orderProductSortLabel(OrderProductSort sort) => switch (sort) {
      OrderProductSort.defaultOrder => 'الافتراضي',
      OrderProductSort.name => 'الاسم',
      OrderProductSort.price => 'السعر',
      OrderProductSort.newest => 'الأحدث',
    };

/// شريط فرز مضغوط فوق قائمة المنتجات.
///
/// يعرض الخيار النشط مع سهم الاتجاه، ويفتح Bottom Sheet لاختيار الفرز.
/// الويدجت لا يلمس البيانات؛ يبلغ الشاشة الأب بالاختيار عبر [onChanged] فقط.
class ProductSortBar extends StatelessWidget {
  final OrderProductSort sort;
  final SortDirection direction;
  final bool canSortByPrice;
  final VoidCallback? onGroupFilter;
  final int groupFilterCount;
  final void Function(OrderProductSort sort, SortDirection direction) onChanged;

  const ProductSortBar({
    super.key,
    required this.sort,
    required this.direction,
    required this.canSortByPrice,
    this.onGroupFilter,
    this.groupFilterCount = 0,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isActive = sort != OrderProductSort.defaultOrder;
    final arrow = direction == SortDirection.ascending
        ? Icons.arrow_upward
        : Icons.arrow_downward;
    return SizedBox(
      height: 40,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            if (isActive)
              Container(
                height: 26,
                padding: const EdgeInsets.symmetric(horizontal: 7),
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      orderProductSortLabel(sort),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                    Icon(arrow, size: 13, color: colors.onPrimaryContainer),
                  ],
                ),
              ),
            const Spacer(),
            if (onGroupFilter != null) ...[
              Tooltip(
                message: 'تصفية حسب المجموعة',
                child: OutlinedButton(
                  onPressed: onGroupFilter,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(36, 32),
                    maximumSize: const Size(36, 32),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      const Icon(Icons.filter_list, size: 16),
                      if (groupFilterCount > 0)
                        PositionedDirectional(
                          top: -8,
                          end: -8,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.primary,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 3,
                                vertical: 1,
                              ),
                              child: Text(
                                groupFilterCount > 99
                                    ? '99+'
                                    : '$groupFilterCount',
                                style: TextStyle(
                                  color: colors.onPrimary,
                                  fontSize: 9,
                                  height: 1,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
            ],
            OutlinedButton.icon(
              onPressed: () => _openSheet(context),
              icon: const Icon(Icons.sort, size: 18),
              label: const Text('ترتيب', style: TextStyle(fontSize: 12)),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => _ProductSortSheet(
        initialSort: sort,
        initialDirection: direction,
        canSortByPrice: canSortByPrice,
        onChanged: onChanged,
      ),
    );
  }
}

/// قائمة الفرز. تحتفظ بحالتها محليًا حتى يرى المستخدم عكس الاتجاه فورًا
/// دون إغلاق القائمة.
class _ProductSortSheet extends StatefulWidget {
  final OrderProductSort initialSort;
  final SortDirection initialDirection;
  final bool canSortByPrice;
  final void Function(OrderProductSort sort, SortDirection direction) onChanged;

  const _ProductSortSheet({
    required this.initialSort,
    required this.initialDirection,
    required this.canSortByPrice,
    required this.onChanged,
  });

  @override
  State<_ProductSortSheet> createState() => _ProductSortSheetState();
}

class _ProductSortSheetState extends State<_ProductSortSheet> {
  late OrderProductSort _sort = widget.initialSort;
  late SortDirection _direction = widget.initialDirection;

  void _choose(OrderProductSort chosen) {
    final next = nextSortSelection(
      current: _sort,
      currentDirection: _direction,
      chosen: chosen,
    );
    setState(() {
      _sort = next.sort;
      _direction = next.direction;
    });
    widget.onChanged(_sort, _direction);
    if (chosen == OrderProductSort.defaultOrder) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = [
      OrderProductSort.name,
      if (widget.canSortByPrice) OrderProductSort.price,
      OrderProductSort.newest,
    ];
    final currentArrow = _direction == SortDirection.ascending
        ? Icons.arrow_upward
        : Icons.arrow_downward;

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: const Text('الافتراضي'),
            trailing: _sort == OrderProductSort.defaultOrder
                ? const Icon(Icons.check)
                : null,
            onTap: () => _choose(OrderProductSort.defaultOrder),
          ),
          for (final option in options)
            ListTile(
              title: Text(orderProductSortLabel(option)),
              trailing: _sort == option ? Icon(currentArrow) : null,
              onTap: () => _choose(option),
            ),
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text(
              'اضغط على الخيار النشط مرة أخرى لعكس الترتيب',
              style: TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
