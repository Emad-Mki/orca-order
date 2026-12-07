import 'package:flutter/material.dart';

import '../models/product.dart';
import '../utils/number_utils.dart';

class ProductPriceDisplay extends StatelessWidget {
  const ProductPriceDisplay({super.key, required this.product, this.style});

  final Product product;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final price = product.offerPrice != null && product.offerPrice! > 0
        ? product.offerPrice!
        : product.price;
    if (!product.priceConfigured || product.price <= 0) {
      return Tooltip(
        message: 'السعر عند التواصل',
        child: Semantics(
          label: 'السعر عند التواصل',
          child: Icon(Icons.help_outline_rounded,
              size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
    }
    return Text(
      'السعر: ${formatMoneyShort(price, currency: product.currency)}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }
}
