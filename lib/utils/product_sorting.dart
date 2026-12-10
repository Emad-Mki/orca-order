import '../models/product.dart';

/// خيارات ترتيب قائمة المنتجات في شاشة إدخال الطلب (ترتيب عرض فقط).
enum OrderProductSort { defaultOrder, name, price, newest }

enum SortDirection { ascending, descending }

/// يعيد نسخة مرتبة من المنتجات دون تعديل القائمة الأصلية.
///
/// الترتيب مستقر: عند تساوي القيم يُحافظ على الترتيب الأصلي للقائمة
/// (مثلًا نتيجة البحث). المنتجات بدون تاريخ إنشاء تُعامل كأقدم منتج.
List<Product> sortOrderProducts(
  List<Product> products,
  OrderProductSort sort,
  SortDirection direction,
) {
  if (sort == OrderProductSort.defaultOrder) return List.of(products);

  final indexed = [
    for (var i = 0; i < products.length; i++) (i, products[i]),
  ];

  int compare(Product a, Product b) {
    switch (sort) {
      case OrderProductSort.defaultOrder:
        return 0;
      case OrderProductSort.name:
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      case OrderProductSort.price:
        return a.price.compareTo(b.price);
      case OrderProductSort.newest:
        final epoch = DateTime.fromMillisecondsSinceEpoch(0);
        return (a.createdAt ?? epoch).compareTo(b.createdAt ?? epoch);
    }
  }

  indexed.sort((x, y) {
    var result = compare(x.$2, y.$2);
    if (direction == SortDirection.descending) result = -result;
    return result != 0 ? result : x.$1.compareTo(y.$1);
  });

  return [for (final entry in indexed) entry.$2];
}

/// يحسب حالة الفرز الناتجة عن اختيار خيار من القائمة.
///
/// إعادة اختيار الخيار النشط تعكس الاتجاه، واختيار خيار جديد يبدأ بالاتجاه
/// المناسب له (الأحدث تنازليًا، والباقي تصاعديًا)، و"الافتراضي" يعيد الترتيب الأصلي.
({OrderProductSort sort, SortDirection direction}) nextSortSelection({
  required OrderProductSort current,
  required SortDirection currentDirection,
  required OrderProductSort chosen,
}) {
  if (chosen == OrderProductSort.defaultOrder) {
    return (sort: chosen, direction: SortDirection.ascending);
  }
  if (chosen == current) {
    final flipped = currentDirection == SortDirection.ascending
        ? SortDirection.descending
        : SortDirection.ascending;
    return (sort: chosen, direction: flipped);
  }
  final initial = chosen == OrderProductSort.newest
      ? SortDirection.descending
      : SortDirection.ascending;
  return (sort: chosen, direction: initial);
}
