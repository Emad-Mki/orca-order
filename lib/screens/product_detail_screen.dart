import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../utils/utils.dart';
import '../utils/app_toast.dart';
import '../widgets/product_availability_badge.dart';
import '../widgets/product_image_widget.dart';
import '../services/api_service.dart';
import '../services/product_favorites_store.dart';
import '../services/product_share_service.dart';
import 'new_order_screen.dart';

String _formatProductQuantity(double value) => value == value.roundToDouble()
    ? value.toInt().toString()
    : value.toString();

class ProductDetailScreen extends StatefulWidget {
  final Product product;
  final Map<String, dynamic>? session;
  final VoidCallback? onAddToOrder;

  const ProductDetailScreen({
    super.key,
    required this.product,
    this.session,
    this.onAddToOrder,
  });

  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {
  late Product _product;
  late final ProductFavoritesStore _favorites =
      ProductFavoritesStore(widget.session);
  bool _isFavorite = false;
  bool _favoriteLoading = true;
  bool _sharing = false;
  final ScrollController _scrollController = ScrollController();
  double _lastScrollOffset = 0;
  bool _showQuickActions = true;

  Product get product => _product;

  @override
  void initState() {
    super.initState();
    _product = widget.product;
    _scrollController.addListener(_onScroll);
    ProductFavoritesStore.changes.addListener(_loadFavorite);
    _loadFavorite();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    ProductFavoritesStore.changes.removeListener(_loadFavorite);
    super.dispose();
  }

  void _onScroll() {
    final offset = _scrollController.offset;
    final show = offset <= 0 || offset < _lastScrollOffset;
    _lastScrollOffset = offset;
    if (show != _showQuickActions) setState(() => _showQuickActions = show);
  }

  Future<void> _loadFavorite() async {
    if (!_favorites.available || product.code.trim().isEmpty) {
      if (mounted) setState(() => _favoriteLoading = false);
      return;
    }
    try {
      final codes = await _favorites.load();
      if (mounted) {
        setState(() {
          _isFavorite = codes.contains(product.code.trim());
          _favoriteLoading = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _favoriteLoading = false);
        AppToast.show(
          context,
          'تعذر تحميل المفضلة: $error',
          isError: true,
        );
      }
    }
  }

  Future<void> _toggleFavorite() async {
    if (_favoriteLoading) return;
    setState(() => _favoriteLoading = true);
    try {
      await _favorites.setFavorite(product.code, !_isFavorite);
      await _loadFavorite();
    } catch (error) {
      if (mounted) {
        setState(() => _favoriteLoading = false);
        AppToast.show(
          context,
          'تعذر تحديث المفضلة: $error',
          isError: true,
        );
      }
    }
  }

  Future<void> _shareProduct() async {
    if (_sharing) return;
    final renderBox = context.findRenderObject();
    final origin = renderBox is RenderBox
        ? renderBox.localToGlobal(Offset.zero) & renderBox.size
        : null;
    setState(() => _sharing = true);
    try {
      final service = ProductShareService();
      final withImage = await service.share(product, origin: origin);
      if (mounted && !withImage) {
        final shareText = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('تعذر تجهيز صورة المنتج'),
            content: const Text(
                'لم نتمكن من تحميل الصورة أو تجهيزها. يمكنك مشاركة رمز المنتج واسمه فقط.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('إلغاء'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('مشاركة النص فقط'),
              ),
            ],
          ),
        );
        if (shareText == true && mounted) {
          await service.shareText(product, origin: origin);
        }
      }
    } catch (error) {
      if (mounted) {
        AppToast.show(
          context,
          'تعذرت المشاركة: $error',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final role = PermissionHelper.fromString(
      widget.session?['role']?.toString() ?? 'user',
    );
    final canSeeStock = PermissionHelper.hasPermission(
      role,
      AppPermission.viewProductQuantities,
    );
    final canSeePrice = PermissionHelper.hasPermission(
          role,
          AppPermission.viewProductPrices,
        ) ||
        PermissionHelper.hasPermission(
          role,
          AppPermission.viewSellingPriceOnly,
        );
    final wholesalePermission = widget.session?['can_view_wholesale_price'];
    final canSeeWholesalePrice = role == AppRole.admin ||
        role == AppRole.accountant ||
        wholesalePermission == true ||
        wholesalePermission == 1 ||
        wholesalePermission == '1' ||
        wholesalePermission == 'true';
    final canEditPrices = role == AppRole.admin || role == AppRole.accountant;
    final canCreateOrder = PermissionHelper.hasPermission(
      role,
      AppPermission.createOrder,
    );
    final availability = productAvailabilityFrom(
      value: product.availabilityStatus,
    );

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: CustomScrollView(
        controller: _scrollController,
        slivers: [
          _buildImageAppBar(context, canEditPrices: canEditPrices),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildTitleAndStatus(context, availability),
                  if (canSeePrice) ...[
                    const SizedBox(height: 18),
                    _buildPriceCard(
                      context,
                      canViewWholesale: canSeeWholesalePrice,
                      canViewQuantityPrice:
                          role == AppRole.admin || role == AppRole.accountant,
                    ),
                  ] else
                    ..._secondaryUnitWidgets(context),
                  if (canSeeStock && product.stockQuantity != null) ...[
                    const SizedBox(height: 12),
                    _buildStockSummary(context),
                  ],
                  const SizedBox(height: 20),
                  _buildBasicInfo(context),
                  if (_hasOptionalInfo) ...[
                    const SizedBox(height: 16),
                    _buildOptionalInfo(context),
                  ],
                  if (_description != null) ...[
                    const SizedBox(height: 16),
                    _buildDescription(context, _description!),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: canCreateOrder ? _buildBottomAction(context) : null,
    );
  }

  String? get _description {
    final description = product.description?.trim();
    if (description != null && description.isNotEmpty) return description;
    final notes = product.notes?.trim();
    return notes == null || notes.isEmpty ? null : notes;
  }

  bool get _hasOptionalInfo =>
      product.group.trim().isNotEmpty ||
      product.subGroup.trim().isNotEmpty ||
      (product.brand?.trim().isNotEmpty ?? false) ||
      product.unit.trim().isNotEmpty ||
      product.minOrderQuantity != null;

  Future<void> _showEditPricesDialog() async {
    final retail = TextEditingController(
      text: product.priceConfigured ? product.price.toString() : '',
    );
    final wholesale = TextEditingController(
      text: product.wholesalePrice?.toString() ?? '',
    );
    final quantityPrice = TextEditingController(
      text: product.quantityPrice?.toString() ?? '',
    );
    final quantityThreshold = TextEditingController(
      text: product.quantityThreshold?.toString() ?? '',
    );
    var selectedQuantityUnit = product.quantityUnit ?? product.unit;
    var saving = false;
    String? errorText;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final retailValue = tryParseFormattedNumber(retail.text.trim());
          final wholesaleValue = tryParseFormattedNumber(wholesale.text.trim());
          final quantityValue =
              tryParseFormattedNumber(quantityPrice.text.trim());
          final priceWarning = (retailValue != null &&
                  wholesaleValue != null &&
                  wholesaleValue > retailValue) ||
              (retailValue != null &&
                  quantityValue != null &&
                  quantityValue > retailValue) ||
              (wholesaleValue != null &&
                  quantityValue != null &&
                  quantityValue > wholesaleValue);
          return AlertDialog(
            title: const Text('أسعار المنتج للوحدة الأساسية'),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: retail,
                      inputFormatters: const [
                        ThousandsSeparatorInputFormatter(),
                      ],
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'السعر (${product.unit})',
                        suffixText: product.currency,
                      ),
                      onChanged: (_) => setDialogState(() {}),
                    ),
                    TextField(
                      controller: wholesale,
                      inputFormatters: const [
                        ThousandsSeparatorInputFormatter(),
                      ],
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'سعر الجملة (${product.unit})',
                        suffixText: product.currency,
                      ),
                      onChanged: (_) => setDialogState(() {}),
                    ),
                    TextField(
                      controller: quantityPrice,
                      inputFormatters: const [
                        ThousandsSeparatorInputFormatter(),
                      ],
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'سعر الكمية (${product.unit})',
                        suffixText: product.currency,
                      ),
                      onChanged: (_) => setDialogState(() {}),
                    ),
                    TextField(
                      controller: quantityThreshold,
                      inputFormatters: const [
                        ThousandsSeparatorInputFormatter(),
                      ],
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'حد الكمية',
                      ),
                      onChanged: (_) => setDialogState(() {}),
                    ),
                    if (product.availableUnits.isNotEmpty)
                      DropdownButtonFormField<String>(
                        initialValue: product.availableUnits
                                .contains(selectedQuantityUnit)
                            ? selectedQuantityUnit
                            : product.unit,
                        decoration:
                            const InputDecoration(labelText: 'وحدة حد الكمية'),
                        items: product.availableUnits
                            .map((unit) => DropdownMenuItem(
                                  value: unit,
                                  child: Text(unit),
                                ))
                            .toList(),
                        onChanged: saving
                            ? null
                            : (value) {
                                if (value != null) {
                                  setDialogState(
                                      () => selectedQuantityUnit = value);
                                }
                              },
                      ),
                    if (priceWarning)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'تحقق من ترتيب الأسعار الافتراضية (الكمية ≤ الجملة ≤ السعر).',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.tertiary,
                          ),
                        ),
                      ),
                    if (errorText != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          errorText!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed:
                    saving ? null : () => Navigator.pop(dialogContext, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        final retailValue =
                            tryParseFormattedNumber(retail.text.trim());
                        final wholesaleValue =
                            tryParseFormattedNumber(wholesale.text.trim());
                        final quantityValue =
                            tryParseFormattedNumber(quantityPrice.text.trim());
                        final thresholdValue = tryParseFormattedNumber(
                            quantityThreshold.text.trim());
                        final hasQuantityPrice =
                            quantityPrice.text.trim().isNotEmpty;
                        final hasThreshold =
                            quantityThreshold.text.trim().isNotEmpty;
                        if (retailValue == null ||
                            !retailValue.isFinite ||
                            retailValue < 0 ||
                            (wholesale.text.trim().isNotEmpty &&
                                (wholesaleValue == null ||
                                    !wholesaleValue.isFinite ||
                                    wholesaleValue < 0)) ||
                            hasQuantityPrice != hasThreshold ||
                            (hasQuantityPrice &&
                                (quantityValue == null ||
                                    !quantityValue.isFinite ||
                                    quantityValue < 0 ||
                                    thresholdValue == null ||
                                    !thresholdValue.isFinite ||
                                    thresholdValue <= 0 ||
                                    selectedQuantityUnit.isEmpty))) {
                          setDialogState(() => errorText =
                              'تحقق من الأسعار، وحدد السعر والحد معًا لسعر الكمية.');
                          return;
                        }
                        setDialogState(() {
                          saving = true;
                          errorText = null;
                        });
                        try {
                          final response =
                              await ApiService().products.updateProductPrice(
                                    code: product.code,
                                    price: retailValue,
                                    currency: product.currency,
                                    wholesalePrice: wholesaleValue,
                                    quantityPrice: quantityValue,
                                    quantityThreshold: thresholdValue,
                                    quantityUnit: selectedQuantityUnit,
                                    clearWholesalePrice:
                                        wholesale.text.trim().isEmpty,
                                    clearQuantityPricing: !hasQuantityPrice,
                                  );
                          if (response['ok'] != true &&
                              response['success'] != true) {
                            throw Exception(
                                response['error'] ?? 'تعذر تحديث أسعار المنتج');
                          }
                          if (!mounted) return;
                          setState(() {
                            _product = Product.fromJson({
                              ...product.toJson(),
                              'price': retailValue,
                              'price_configured': true,
                              'wholesale_price': wholesaleValue,
                              'quantity_price': quantityValue,
                              'quantity_threshold': thresholdValue,
                              'quantity_unit': selectedQuantityUnit,
                            });
                          });
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext, true);
                          }
                        } catch (error) {
                          setDialogState(() {
                            saving = false;
                            errorText = error.toString();
                          });
                        }
                      },
                child: saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('حفظ'),
              ),
            ],
          );
        },
      ),
    );
    retail.dispose();
    wholesale.dispose();
    quantityPrice.dispose();
    quantityThreshold.dispose();
    if (saved == true && mounted) {
      AppToast.show(context, 'تم تحديث أسعار المنتج');
    }
  }

  String? get _heroTag {
    if (product.id == null && product.code.isEmpty) return null;
    return 'product_image_${product.id ?? product.code}';
  }

  Widget _buildImageAppBar(
    BuildContext context, {
    required bool canEditPrices,
  }) {
    final height = (MediaQuery.sizeOf(context).width * 0.78)
        .clamp(260.0, 360.0)
        .toDouble();
    final colors = Theme.of(context).colorScheme;
    return SliverAppBar(
      expandedHeight: height,
      pinned: true,
      backgroundColor: colors.surface,
      surfaceTintColor: colors.surface,
      foregroundColor: colors.onSurface,
      titleTextStyle: Theme.of(context)
          .textTheme
          .titleLarge
          ?.copyWith(color: colors.onSurface),
      title: Text(
        product.name.trim().isEmpty ? 'تفاصيل المنتج' : product.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        ExcludeSemantics(
          excluding: !_showQuickActions,
          child: IgnorePointer(
            ignoring: !_showQuickActions,
            child: AnimatedOpacity(
              opacity: _showQuickActions ? 1 : 0,
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: 'مشاركة المنتج',
                  onPressed: _sharing ? null : _shareProduct,
                  icon: _sharing
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.share_outlined),
                ),
                IconButton(
                  tooltip:
                      _isFavorite ? 'إزالة من المفضلة' : 'إضافة إلى المفضلة',
                  onPressed: !_favorites.available ||
                          product.code.trim().isEmpty ||
                          _favoriteLoading
                      ? null
                      : _toggleFavorite,
                  icon: Icon(
                      _isFavorite ? Icons.favorite : Icons.favorite_border,
                      color: _isFavorite ? colors.error : null),
                ),
              ]),
            ),
          ),
        ),
        if (canEditPrices)
          IconButton(
            tooltip: 'تعديل أسعار المنتج',
            onPressed: _showEditPricesDialog,
            icon: const Icon(Icons.edit_outlined),
          ),
      ],
      flexibleSpace: FlexibleSpaceBar(
        background: Semantics(
          label: 'عرض صورة المنتج بالحجم الكامل',
          child: Material(
            color: colors.surfaceContainerHighest.withValues(alpha: 0.32),
            child: InkWell(
              onTap: () => _showFullScreenImage(context),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.only(top: 56),
                  child: ProductImageWidget(
                    imageUrl: product.imageUrl,
                    productName: product.name,
                    imageWidth: 1200,
                    fit: BoxFit.contain,
                    heroTag: _heroTag,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTitleAndStatus(
    BuildContext context,
    ProductAvailability availability,
  ) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          product.name.trim().isEmpty ? 'منتج بدون اسم' : product.name,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
            height: 1.25,
          ),
          softWrap: true,
        ),
        const SizedBox(height: 12),
        ProductAvailabilityBadge(availability: availability),
        if (product.group.trim().isNotEmpty ||
            product.subGroup.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (product.group.trim().isNotEmpty)
                _categoryBadge(
                  context,
                  product.group.trim(),
                  isPrimary: true,
                ),
              if (product.subGroup.trim().isNotEmpty)
                _categoryBadge(context, product.subGroup.trim()),
            ],
          ),
        ],
      ],
    );
  }

  Widget _categoryBadge(
    BuildContext context,
    String label, {
    bool isPrimary = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: isPrimary
            ? colors.primaryContainer.withValues(alpha: 0.68)
            : colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        softWrap: true,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: isPrimary ? colors.primary : colors.onSurfaceVariant,
              fontWeight: isPrimary ? FontWeight.w700 : FontWeight.w500,
            ),
      ),
    );
  }

  Widget _buildPriceCard(
    BuildContext context, {
    required bool canViewWholesale,
    required bool canViewQuantityPrice,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.primary.withValues(alpha: 0.14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'السعر${product.unit.isEmpty ? '' : ' (${product.unit})'}',
            style: theme.textTheme.labelLarge?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 5),
          if (product.price == 0)
            Text(
              'يرجى التواصل لمعرفة السعر',
              style: theme.textTheme.titleLarge?.copyWith(
                color: colors.error,
                fontWeight: FontWeight.bold,
              ),
            )
          else if (!product.priceConfigured)
            Text(
              'السعر غير مضبوط',
              style: theme.textTheme.titleLarge?.copyWith(
                color: colors.error,
                fontWeight: FontWeight.bold,
              ),
            )
          else
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  formatMoneyShort(
                      product.offerPrice != null && product.offerPrice! > 0
                          ? product.offerPrice!
                          : product.price,
                      currency: product.currency),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (product.offerPrice != null &&
                    product.offerPrice! > 0 &&
                    product.priceConfigured)
                  Text(
                    formatMoneyShort(
                      product.price,
                      currency: product.currency,
                    ),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
              ],
            ),
          ..._secondaryUnitWidgets(context),
          if (canViewWholesale && product.wholesalePrice != null) ...[
            const SizedBox(height: 8),
            Text(
              'سعر الجملة (${product.unit}): ${formatMoneyShort(product.wholesalePrice!, currency: product.currency)}',
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.brightness == Brightness.dark
                    ? Colors.green.shade300
                    : Colors.green.shade800,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          if (canViewQuantityPrice &&
              product.quantityPrice != null &&
              product.quantityThreshold != null) ...[
            const SizedBox(height: 6),
            Text(
              'سعر الكمية: ${formatMoneyShort(product.quantityPrice!, currency: product.currency)} / ${product.unit} عند ${_formatProductQuantity(product.quantityThreshold!)} ${product.quantityUnit ?? product.unit}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.brightness == Brightness.dark
                    ? colors.tertiary
                    : colors.tertiary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _secondaryUnitWidgets(BuildContext context) => [
        for (final unit
            in product.availableUnits.where((unit) => unit != product.unit))
          if (product.factorForUnit(unit) case final factor?
              when factor.isFinite && factor > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '$unit: ${_formatProductQuantity(factor)} ${product.unit}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ),
      ];

  Widget _buildStockSummary(BuildContext context) {
    final quantity = product.stockQuantity ?? product.stock.toDouble();
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(Icons.inventory_2_outlined, color: colors.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'الموجود فعليًا: ${_formatProductQuantity(quantity)}${product.unit.trim().isEmpty ? '' : ' ${product.unit}'}',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                if (product.reservedQuantity > 0 ||
                    product.isolatedQuantity > 0 ||
                    product.damagedQuantity > 0)
                  Text(
                    [
                      if (product.reservedQuantity > 0)
                        'المحجوز: ${_formatProductQuantity(product.reservedQuantity)}',
                      if (product.isolatedQuantity > 0)
                        'المعزول: ${_formatProductQuantity(product.isolatedQuantity)}',
                      if (product.damagedQuantity > 0)
                        'التالف: ${_formatProductQuantity(product.damagedQuantity)}',
                    ].join(' • '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                Text(
                  'متاح للبيع: ${_formatProductQuantity(product.availableForSale)}'
                  '${product.expectedInboundQuantity > 0 ? ' • وارد متوقع: ${_formatProductQuantity(product.expectedInboundQuantity)}' : ''}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                ),
                if (product.reservationShortageQuantity > 0)
                  Text(
                    'عجز الحجوزات: ${_formatProductQuantity(product.reservationShortageQuantity)}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.error,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBasicInfo(BuildContext context) {
    return _infoCard(
      context,
      title: 'معلومات أساسية',
      children: [
        _infoValue(
          context,
          label: 'رمز المنتج',
          value: product.code.trim().isEmpty ? '—' : product.code.trim(),
          copyValue: product.code.trim().isEmpty ? null : product.code.trim(),
        ),
        _infoValue(
          context,
          label: 'رقم OEM',
          value: product.oem.trim().isEmpty ? '_' : product.oem.trim(),
          copyValue: product.oem.trim().isEmpty ? null : product.oem.trim(),
        ),
        _infoValue(
          context,
          label: 'المنشأ',
          value: product.origin.trim().isEmpty
              ? 'غير محدد'
              : product.origin.trim(),
        ),
      ],
    );
  }

  Widget _buildOptionalInfo(BuildContext context) {
    return _infoCard(
      context,
      title: 'تفاصيل المنتج',
      children: [
        if (product.brand?.trim().isNotEmpty ?? false)
          _infoValue(context,
              label: 'العلامة التجارية', value: product.brand!.trim()),
        if (product.unit.trim().isNotEmpty)
          _infoValue(context, label: 'وحدة البيع', value: product.unit.trim()),
        if (product.minOrderQuantity != null)
          _infoValue(
            context,
            label: 'الحد الأدنى للطلب',
            value:
                '${_formatProductQuantity(product.minOrderQuantity!)}${product.unit.trim().isEmpty ? '' : ' ${product.unit.trim()}'}',
          ),
      ],
    );
  }

  Widget _infoCard(
    BuildContext context, {
    required String title,
    required List<Widget> children,
  }) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _infoValue(
    BuildContext context, {
    required String label,
    required String value,
    String? copyValue,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SelectableText(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
                height: 1.35,
              ),
            ),
          ),
          if (copyValue != null)
            IconButton(
              tooltip: 'نسخ $label',
              visualDensity: VisualDensity.compact,
              onPressed: () => _copyToClipboard(context, copyValue, label),
              icon: Icon(Icons.copy_rounded, size: 18, color: colors.primary),
            ),
        ],
      ),
    );
  }

  Widget _buildDescription(BuildContext context, String description) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'الوصف والملاحظات',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          SelectableText(
            description,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.65),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomAction(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: SizedBox(
            height: 50,
            child: FilledButton.icon(
              onPressed: () {
                if (widget.onAddToOrder != null) {
                  Navigator.pop(context);
                  widget.onAddToOrder!();
                  return;
                }
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => NewOrderScreen(
                      session: widget.session ?? {},
                      initialProduct: product,
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.add_shopping_cart_rounded),
              label: const Text('إضافة إلى طلب جديد'),
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _copyToClipboard(
    BuildContext context,
    String value,
    String label,
  ) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!context.mounted) return;
    AppToast.show(context, 'تم نسخ $label');
  }

  void _showFullScreenImage(BuildContext context) {
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _ProductImageViewer(
          imageUrl: product.imageUrl,
          heroTag: _heroTag,
          productName: product.name,
        ),
      ),
    );
  }
}

class _ProductImageViewer extends StatelessWidget {
  final String? imageUrl;
  final String? heroTag;
  final String productName;

  const _ProductImageViewer({
    required this.imageUrl,
    required this.heroTag,
    required this.productName,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          productName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 0.8,
          maxScale: 5,
          boundaryMargin: const EdgeInsets.all(40),
          child: SizedBox.expand(
            child: ProductImageWidget(
              imageUrl: imageUrl,
              imageWidth: 1200,
              fit: BoxFit.contain,
              heroTag: heroTag,
            ),
          ),
        ),
      ),
    );
  }
}
