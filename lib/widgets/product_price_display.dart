import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/product.dart';
import '../providers/currency_provider.dart';
import '../services/currency_service.dart';

class PriceText extends StatelessWidget {
  const PriceText({
    super.key,
    required this.amount,
    required this.currency,
    this.prefix,
    this.style,
  });

  final double amount;
  final String currency;
  final String? prefix;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<CurrencyProvider?>(context);
    final displayCurrency =
        settings?.displayCurrency ?? Currency.fromCode(currency);
    final displayAmount = settings?.convertPrice(amount, currency) ?? amount;
    return LayoutBuilder(
      builder: (context, constraints) => Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (prefix != null) Text(prefix!, style: style),
          Directionality(
            textDirection: TextDirection.ltr,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth),
              child: Text(
                CurrencyService.formatPrice(displayAmount, displayCurrency),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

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
    return PriceText(
      amount: price,
      currency: product.priceCurrency,
      prefix: 'السعر: ',
      style: style,
    );
  }
}
