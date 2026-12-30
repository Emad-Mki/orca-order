import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/product.dart';
import '../providers/products_provider.dart';
import '../services/product_favorites_store.dart';
import '../utils/permissions.dart';
import '../utils/app_toast.dart';
import '../widgets/product_availability_badge.dart';
import '../widgets/product_image_widget.dart';
import '../widgets/product_price_display.dart';
import 'product_detail_screen.dart';

class ProductFavoritesScreen extends StatefulWidget {
  const ProductFavoritesScreen({super.key, required this.session});
  final Map<String, dynamic> session;

  @override
  State<ProductFavoritesScreen> createState() => _ProductFavoritesScreenState();
}

class _ProductFavoritesScreenState extends State<ProductFavoritesScreen> {
  late final ProductFavoritesStore _store =
      ProductFavoritesStore(widget.session);
  Set<String> _codes = {};
  String _query = '';
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    ProductFavoritesStore.changes.addListener(_load);
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && context.read<ProductsProvider>().allProducts.isEmpty) {
        unawaited(context.read<ProductsProvider>().fetchProducts());
      }
    });
  }

  @override
  void dispose() {
    ProductFavoritesStore.changes.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final codes = await _store.load();
      if (mounted) {
        setState(() {
          _codes = codes;
          _loading = false;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'تعذر تحميل المفضلة: $error';
        });
      }
    }
  }

  Future<void> _remove(String code) async {
    try {
      await _store.setFavorite(code, false);
    } catch (error) {
      if (mounted) {
        AppToast.show(
          context,
          'تعذر تحديث المفضلة: $error',
          isError: true,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ProductsProvider>();
    final role =
        PermissionHelper.fromString(widget.session['role']?.toString() ?? '');
    final canPrice = PermissionHelper.hasAnyPermission(role, {
      AppPermission.viewProductPrices,
      AppPermission.viewSellingPriceOnly,
    });
    final products = <String, Product>{
      for (final product in provider.allProducts)
        if (product.code.trim().isNotEmpty) product.code.trim(): product,
    };
    final query = _query.trim().toLowerCase();
    final codes = _codes.where((code) {
      final product = products[code];
      return query.isEmpty ||
          code.toLowerCase().contains(query) ||
          (product?.name.toLowerCase().contains(query) ?? false);
    }).toList()
      ..sort(
          (a, b) => (products[a]?.name ?? a).compareTo(products[b]?.name ?? b));

    return Scaffold(
      appBar: AppBar(
        title: const Text('المنتجات المفضلة'),
        actions: [
          IconButton(
            tooltip: 'تحديث المنتجات',
            onPressed: provider.isLoading
                ? null
                : () => provider.fetchProducts(forceRefresh: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!))
              : Column(children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: TextField(
                      onChanged: (value) => setState(() => _query = value),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        labelText: 'البحث في المفضلة',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  if (provider.errorMessage != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                          'تعذر تحديث المنتجات؛ قد تكون البيانات المحلية قديمة.',
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                    ),
                  Expanded(
                    child: provider.isInitialLoading
                        ? const Center(child: CircularProgressIndicator())
                        : codes.isEmpty
                            ? const Center(
                                child: Text('لا توجد منتجات مطابقة في المفضلة'))
                            : ListView.builder(
                                padding: const EdgeInsets.only(bottom: 16),
                                itemCount: codes.length,
                                itemBuilder: (context, index) {
                                  final code = codes[index];
                                  final product = products[code];
                                  final theme = Theme.of(context);
                                  final muted =
                                      theme.colorScheme.onSurfaceVariant;
                                  return Card(
                                    margin: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 6),
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      onTap: product == null
                                          ? null
                                          : () => Navigator.push(
                                                context,
                                                MaterialPageRoute<void>(
                                                  builder: (_) =>
                                                      ProductDetailScreen(
                                                          product: product,
                                                          session:
                                                              widget.session),
                                                ),
                                              ),
                                      child: Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            ProductImageWidget(
                                              imageUrl: product?.imageUrl,
                                              productName: product?.name,
                                              productCode: product?.code,
                                              width: 64,
                                              height: 64,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              onTapImage: product == null
                                                  ? null
                                                  : () => showProductImageViewer(
                                                        context,
                                                        imageUrl:
                                                            product.imageUrl,
                                                        productName:
                                                            product.name,
                                                        productCode:
                                                            product.code,
                                                      ),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    product?.name ??
                                                        'منتج غير موجود في القائمة الحالية',
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: theme
                                                        .textTheme.titleSmall
                                                        ?.copyWith(
                                                            fontWeight:
                                                                FontWeight
                                                                    .bold),
                                                  ),
                                                  const SizedBox(height: 4),
                                                  Text(
                                                    'الكود: $code',
                                                    style: theme
                                                        .textTheme.bodySmall
                                                        ?.copyWith(
                                                            color: muted),
                                                  ),
                                                  if (product != null) ...[
                                                    const SizedBox(height: 8),
                                                    Wrap(
                                                      spacing: 8,
                                                      runSpacing: 6,
                                                      crossAxisAlignment:
                                                          WrapCrossAlignment
                                                              .center,
                                                      children: [
                                                        ProductAvailabilityBadge(
                                                          availability:
                                                              productAvailabilityFrom(
                                                                  value: product
                                                                      .availabilityStatus),
                                                          compact: true,
                                                        ),
                                                        if (canPrice)
                                                          ProductPriceDisplay(
                                                            product: product,
                                                            style: theme
                                                                .textTheme
                                                                .titleSmall
                                                                ?.copyWith(
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w700),
                                                          ),
                                                      ],
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                            IconButton(
                                              tooltip: 'إزالة من المفضلة',
                                              icon: const Icon(Icons.favorite),
                                              onPressed: () => _remove(code),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                  ),
                ]),
    );
  }
}
