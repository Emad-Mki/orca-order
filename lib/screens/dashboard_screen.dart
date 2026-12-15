import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/product.dart';
import '../providers/products_provider.dart';
import '../services/api_service.dart';
import '../services/public_app_content.dart';
import '../utils/app_toast.dart';
import '../utils/number_utils.dart';
import '../utils/permissions.dart';
import '../widgets/product_image_widget.dart';
import '../widgets/app_motion.dart';
import '../widgets/offers_section.dart';
import '../widgets/sham_cash_entry.dart';
import 'cash_boxes_screen.dart';
import 'customers_screen.dart';
import 'customer_statement_screen.dart';
import 'inventory_screen.dart';
import 'orders_screen.dart';
import 'payments_screen.dart';
import 'product_detail_screen.dart';
import 'products_screen.dart';

/// لوحة التحكم الرئيسية المخصصة حسب دور المستخدم
class DashboardScreen extends StatefulWidget {
  final Map<String, dynamic> session;
  final AppRole userRole;

  const DashboardScreen({
    super.key,
    required this.session,
    required this.userRole,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with TickerProviderStateMixin {
  final List<dynamic> _stats = [];
  List<Product> _latestProducts = [];
  List<Product> _bestSellers = [];
  bool _latestLoading = true;
  bool _bestSellersLoading = true;
  bool _isRefreshing = false;
  bool _financialLoading = true;
  String? _latestError;
  String? _bestSellersError;
  String? _financialError;
  Map<String, dynamic> _financialSummary = {};
  String _supportWhatsApp = '';
  bool _contactLoading = true;
  Future<void>? _loadRequest;
  Timer? _welcomeTimer;
  bool _welcomeVisible = true;
  late final AnimationController _shimmerController;
  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: AppMotion.duration + AppMotion.staggerInterval * 3,
  );
  bool _entranceScheduled = false;

  @override
  void initState() {
    super.initState();
    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
    _welcomeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _welcomeVisible = false);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _runLoad(manual: false, forceProductsRefresh: false);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _shimmerController
        ..stop()
        ..value = 0.5;
    } else if (!_shimmerController.isAnimating) {
      _shimmerController.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _welcomeTimer?.cancel();
    _shimmerController.dispose();
    _entrance.dispose();
    super.dispose();
  }

  Future<void> _refreshAllData() =>
      _runLoad(manual: true, forceProductsRefresh: true);

  void _showRefreshThrottled(Duration remaining) {
    if (!mounted || !ApiService().products.shouldShowRefreshThrottleNotice()) {
      return;
    }
    final seconds = (remaining.inMilliseconds / 1000).ceil();
    AppToast.show(
      context,
      'يرجى الانتظار قليلًا قبل التحديث مجددًا'
      '${seconds > 0 ? ' (باقي $seconds ثانية)' : ''}',
    );
  }

  Future<void> _runLoad({
    required bool manual,
    required bool forceProductsRefresh,
    Future<void> Function()? operation,
  }) {
    final activeRequest = _loadRequest;
    if (activeRequest != null) return activeRequest;

    final loadTimer = Stopwatch()..start();
    if (mounted && manual) setState(() => _isRefreshing = true);
    final request = Future<void>.microtask(() async {
      if (operation != null) {
        await operation();
        return;
      }
      await Future.wait([
        _loadLatestProducts(forceRefresh: manual),
        _loadBestSellers(forceRefresh: manual),
        if (widget.userRole != AppRole.customer &&
            widget.userRole != AppRole.salesperson)
          _fetchDashboardStats(),
        if (widget.userRole == AppRole.customer) _fetchFinancialSummary(),
        if (widget.userRole == AppRole.customer) _loadContactInfo(),
        _loadProductCatalog(forceRefresh: forceProductsRefresh),
      ]);
    });
    _loadRequest = request;

    return request.whenComplete(() {
      if (identical(_loadRequest, request)) _loadRequest = null;
      if (mounted && manual) setState(() => _isRefreshing = false);
      if (!manual && kDebugMode) {
        debugPrint(
            'home_initial_data_load_ms=${loadTimer.elapsedMilliseconds}');
      }
    });
  }

  Future<void> _loadProductCatalog({required bool forceRefresh}) async {
    await context
        .read<ProductsProvider>()
        .fetchProducts(forceRefresh: forceRefresh);
  }

  List<Product> _parseProducts(Map<String, dynamic> response) {
    final nestedData = response['data'];
    final rawProducts = response['products'] ??
        (nestedData is Map ? nestedData['products'] : null);
    if (rawProducts is! List) return [];
    return rawProducts
        .whereType<Map>()
        .map((item) => Product.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<void> _loadLatestProducts({bool forceRefresh = false}) async {
    if (_latestProducts.isEmpty && mounted) {
      setState(() {
        _latestLoading = true;
        _latestError = null;
      });
    }
    try {
      final response = await ApiService()
          .products
          .getNewProducts(forceRefresh: forceRefresh);
      if (forceRefresh &&
          ApiService().products.wasRefreshThrottled('new_products')) {
        _showRefreshThrottled(
          ApiService().products.refreshRemaining('new_products'),
        );
      }
      final products = _parseProducts(response)
        ..removeWhere((product) => product.createdAt == null)
        ..sort((a, b) => b.createdAt!.compareTo(a.createdAt!));
      if (mounted) {
        setState(() {
          _latestProducts = products.take(10).toList();
          _latestError = null;
        });
      }
    } catch (error) {
      if (error is ApiException && error.code == 'REFRESH_THROTTLED') {
        _showRefreshThrottled(
          ApiService().products.refreshRemaining('new_products'),
        );
        return;
      }
      if (mounted) setState(() => _latestError = error.toString());
    } finally {
      if (mounted) setState(() => _latestLoading = false);
    }
  }

  Future<void> _loadBestSellers({bool forceRefresh = false}) async {
    if (_bestSellers.isEmpty && mounted) {
      setState(() {
        _bestSellersLoading = true;
        _bestSellersError = null;
      });
    }
    try {
      final response = await ApiService()
          .products
          .getBestSellers(forceRefresh: forceRefresh);
      if (forceRefresh &&
          ApiService().products.wasRefreshThrottled('best_sellers')) {
        _showRefreshThrottled(
          ApiService().products.refreshRemaining('best_sellers'),
        );
      }
      final products = _parseProducts(response);
      if (mounted) {
        setState(() {
          _bestSellers = products;
          _bestSellersError = null;
        });
      }
    } catch (error) {
      if (error is ApiException && error.code == 'REFRESH_THROTTLED') {
        _showRefreshThrottled(
          ApiService().products.refreshRemaining('best_sellers'),
        );
        return;
      }
      if (mounted) setState(() => _bestSellersError = error.toString());
    } finally {
      if (mounted) setState(() => _bestSellersLoading = false);
    }
  }

  Future<void> _fetchDashboardStats() async {
    try {
      final data = await ApiService().post({
        'action': 'getDashboardStats',
        'token': widget.session['token'],
      });
      if (mounted && data['success'] == true) {
        final stats = data['stats'];
        setState(() {
          _stats
            ..clear()
            ..addAll(stats is List ? stats : const []);
        });
      }
    } catch (error) {
      debugPrint('Error fetching dashboard stats: $error');
    }
  }

  Future<void> _fetchFinancialSummary() async {
    if (_financialSummary.isEmpty && mounted) {
      setState(() {
        _financialLoading = true;
        _financialError = null;
      });
    }
    try {
      final data = await ApiService().post({
        'action': 'getCustomerStatement',
        'customer_id': widget.session['customer_id'],
        'token': widget.session['token'],
      });
      if (mounted && data['success'] == true) {
        setState(() {
          _financialSummary = {
            'balance': data['finalBalance'],
            'currency': 'USD',
            'credit_limit': data['credit_limit'],
          };
          _financialError = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _financialError = error.toString());
      debugPrint('Error fetching financial summary: $error');
    } finally {
      if (mounted) setState(() => _financialLoading = false);
    }
  }

  Future<void> _loadContactInfo() async {
    Map<String, dynamic> contactInfo(Map<String, dynamic>? content) {
      final value = content?['contact_info'];
      return value is Map ? Map<String, dynamic>.from(value) : {};
    }

    try {
      final cached = await PublicAppContent.readCache();
      if (mounted && cached != null) {
        setState(() {
          _supportWhatsApp = (contactInfo(cached)['whatsapp'] ?? '').toString();
        });
      }
    } catch (error) {
      debugPrint('Unable to read cached support contact: $error');
    }

    try {
      final content = await PublicAppContent.refresh();
      if (mounted) {
        setState(() {
          _supportWhatsApp =
              (contactInfo(content)['whatsapp'] ?? '').toString();
        });
      }
    } catch (error) {
      debugPrint('Unable to load support contact: $error');
    } finally {
      if (mounted) setState(() => _contactLoading = false);
    }
  }

  Future<void> _openSupportWhatsApp() async {
    final number = _supportWhatsApp.replaceAll(RegExp(r'\D'), '');
    if (number.isEmpty) return;
    final uri = Uri.https('wa.me', '/$number', {
      'text': 'مرحبًا، أتواصل معكم من تطبيق أوركا أوردر.',
    });
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        AppToast.show(context, 'تعذر فتح واتساب. تحقق من تثبيت التطبيق.',
            isError: true);
      }
    } catch (error) {
      if (mounted) {
        AppToast.show(context, 'تعذر فتح واتساب: $error', isError: true);
      }
    }
  }

  Future<void> _retrySection(Future<void> Function() loadSection) {
    return _runLoad(
      manual: true,
      forceProductsRefresh: false,
      operation: loadSection,
    );
  }

  void _showAllProducts() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('المنتجات')),
          body: ProductsScreen(
            session: widget.session,
            initialSortOption: ProductSortOption.newest,
          ),
        ),
      ),
    );
  }

  void _openStat(String title) {
    final Widget? screen = switch (title) {
      'إجمالي العملاء' => CustomersScreen(session: widget.session),
      'إجمالي التحصيلات' => const CashBoxesScreen(),
      'منتجات منخفضة المخزون' => InventoryScreen(session: widget.session),
      'الطلبات الجديدة' || 'طلباتي' => OrdersScreen(session: widget.session),
      'إجمالي المدفوعات' => PaymentsScreen(session: widget.session),
      _ => null,
    };
    if (screen == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );
  }

  void _openProduct(Product product) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProductDetailScreen(
          product: product,
          session: widget.session,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fullName = widget.session['full_name']?.toString().trim() ?? '';
    final username = widget.session['username']?.toString().trim() ?? '';
    final userName = fullName.isNotEmpty
        ? fullName
        : username.isNotEmpty
            ? username
            : 'مستخدم';

    return RefreshIndicator(
      onRefresh: _refreshAllData,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
        children: [
          if (_isRefreshing) const LinearProgressIndicator(minHeight: 2),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 650),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, -0.06),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
            child: _welcomeVisible
                ? _buildWelcomeCard(userName, key: const ValueKey('welcome'))
                : const SizedBox(
                    key: ValueKey('welcome-hidden'),
                    width: double.infinity,
                  ),
          ),
          if (widget.userRole == AppRole.customer) ...[
            const SizedBox(height: 16),
            _buildFinancialMiniCard(),
          ] else if (_stats.isNotEmpty) ...[
            const SizedBox(height: 16),
            _buildQuickStatsGrid(),
          ],
          const SizedBox(height: 22),
          OffersSection(session: widget.session, role: widget.userRole),
          _buildSectionHeader(
            'أحدث المنتجات',
            action: TextButton(
              onPressed: _showAllProducts,
              child: const Text('عرض الكل'),
            ),
          ),
          const SizedBox(height: 8),
          _buildProductSection(
            products: _latestProducts,
            loading: _latestLoading,
            error: _latestError,
            emptyMessage: 'لا توجد منتجات بتاريخ إضافة موثق حتى الآن.',
            retry: () => _retrySection(
              () => _loadLatestProducts(forceRefresh: true),
            ),
          ),
          const SizedBox(height: 20),
          _buildSectionHeader('الأكثر طلبًا'),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 8, bottom: 8),
            child: Text(
              'حسب إجمالي الوحدات المعتمدة أو المجهزة خلال آخر 30 يومًا',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          _buildProductSection(
            products: _bestSellers,
            loading: _bestSellersLoading,
            error: _bestSellersError,
            emptyMessage: 'لا توجد بيانات كافية لعرض المنتجات الأكثر طلبًا.',
            retry: () => _retrySection(
              () => _loadBestSellers(forceRefresh: true),
            ),
          ),
        ],
      ),
    );
  }

  String _welcomeMessage(String userName) {
    final hasName = userName != 'مستخدم';
    return switch (widget.userRole) {
      AppRole.customer => hasName
          ? 'أهلا وسهلا بك $userName، أسعد الله أوقاتك! سجل طلبك قبل أن تنساه'
          : 'أهلا وسهلا بك، أسعد الله أوقاتك! سجل طلبك قبل أن تنساه',
      AppRole.admin => 'أهلا بك أيها المدير، هل النظام بحالة جيدة!!',
      AppRole.manager => 'أهلا بك مدير! صباح الخير',
      AppRole.accountant => 'أهلاً بك محاسبنا، تابع الطلبات أعانك الله',
      AppRole.warehouse => 'أهلا بك، توكل على الله ولنبدأ',
      AppRole.salesperson => hasName
          ? 'أهلا بك $userName، سجل الفواتير دون خطأ'
          : 'أهلا بك، سجل الفواتير دون خطأ',
      AppRole.user => 'أهلا بك، نتمنى لك يومًا موفقًا',
    };
  }

  Widget _buildWelcomeCard(String userName, {required Key key}) {
    final theme = Theme.of(context);
    final initial = userName.isEmpty ? 'م' : userName.substring(0, 1);
    return Card(
      key: key,
      margin: EdgeInsets.zero,
      color: theme.colorScheme.primary,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            CircleAvatar(
              radius: 25,
              backgroundColor: Colors.white.withValues(alpha: 0.18),
              child: Text(
                initial,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _welcomeMessage(userName),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title, {Widget? action}) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
        ),
        if (action != null) action,
      ],
    );
  }

  Widget _buildProductSection({
    required List<Product> products,
    required bool loading,
    required String? error,
    required String emptyMessage,
    required VoidCallback retry,
  }) {
    if (loading && products.isEmpty) return _buildSkeletonProducts();
    if (products.isEmpty && error != null) {
      return _buildSectionError(error, retry);
    }
    if (products.isEmpty) {
      return _buildEmptyState(emptyMessage);
    }

    if (!_entranceScheduled) {
      _entranceScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _entrance.forward();
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null) _buildInlineError(error, retry),
        SizedBox(
          height: 214,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: products.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (context, index) => InitialListEntrance(
              animation: _entrance,
              index: index,
              child: _ProductCard(
                product: products[index],
                onTap: () => _openProduct(products[index]),
                showPrice: PermissionHelper.hasAnyPermission(
                  widget.userRole,
                  {
                    AppPermission.viewProductPrices,
                    AppPermission.viewSellingPriceOnly,
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSkeletonProducts() {
    return SizedBox(
      height: 214,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: 3,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (_, __) => SizedBox(
          width: 156,
          child: Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: AnimatedBuilder(
              animation: _shimmerController,
              builder: (context, _) {
                final opacity = 0.30 + (_shimmerController.value * 0.18);
                final color = Theme.of(context)
                    .colorScheme
                    .surfaceContainerHighest
                    .withValues(alpha: opacity);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: ColoredBox(color: color)),
                    Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            height: 12,
                            width: 115,
                            decoration: BoxDecoration(
                              color: color,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                          const SizedBox(height: 9),
                          Container(
                            height: 12,
                            width: 72,
                            decoration: BoxDecoration(
                              color: color,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionError(String error, VoidCallback retry) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const Icon(Icons.cloud_off_outlined, color: Colors.orange),
            const SizedBox(width: 10),
            Expanded(child: Text('تعذر تحميل البيانات. $error')),
            TextButton(onPressed: retry, child: const Text('إعادة المحاولة')),
          ],
        ),
      ),
    );
  }

  Widget _buildInlineError(String error, VoidCallback retry) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          const Icon(Icons.info_outline, size: 18, color: Colors.orange),
          const SizedBox(width: 6),
          const Expanded(child: Text('تعذر تحديث البيانات؛ المعروض محفوظ.')),
          Tooltip(
            message: error,
            child: TextButton(
              onPressed: retry,
              child: const Text('إعادة المحاولة'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(String message) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
        child: Row(
          children: [
            Icon(Icons.inventory_2_outlined,
                color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(child: Text(message)),
          ],
        ),
      ),
    );
  }

  Widget _buildFinancialMiniCard() {
    final balance = _financialSummary['balance'];
    final theme = Theme.of(context);
    final customerId = widget.session['customer_id']?.toString();
    return Column(
      children: [
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => CustomerStatementScreen(customerId: customerId),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor:
                        theme.colorScheme.primary.withValues(alpha: 0.1),
                    child: Icon(Icons.account_balance_wallet_outlined,
                        color: theme.colorScheme.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('الرصيد الحالي',
                            style: theme.textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.bold)),
                        const SizedBox(height: 3),
                        Text('اضغط لعرض كشف الحساب',
                            style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  if (_financialLoading && _financialSummary.isEmpty)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    Text(
                      balance == null
                          ? 'غير متاح'
                          : formatMoney(
                              balance,
                              currency: _financialSummary['currency'] ?? 'USD',
                            ),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.end,
                    ),
                  const SizedBox(width: 4),
                  const Icon(Icons.chevron_left),
                ],
              ),
            ),
          ),
        ),
        if (_financialSummary['credit_limit'] is Map)
          _buildCreditLimitCard(
            Map<String, dynamic>.from(_financialSummary['credit_limit'] as Map),
          ),
        if (_financialError != null)
          _buildInlineError(
            _financialError!,
            () => _retrySection(_fetchFinancialSummary),
          ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _buildCustomerActionCard(
                icon: Icons.chat_bubble_outline,
                title: 'واتساب',
                subtitle: _contactLoading
                    ? 'جارٍ التحميل'
                    : _supportWhatsApp.trim().isEmpty
                        ? 'غير متاح حاليًا'
                        : 'تواصل مع الدعم',
                color: const Color(0xFF168C61),
                onTap: _supportWhatsApp.trim().isEmpty
                    ? null
                    : _openSupportWhatsApp,
              ),
            ),
            const SizedBox(width: 10),
            const Expanded(child: ShamCashEntry(summary: true)),
          ],
        ),
      ],
    );
  }

  Widget _buildCreditLimitCard(Map<String, dynamic> credit) {
    final theme = Theme.of(context);
    if (credit['enabled'] != true) {
      return const SizedBox.shrink();
    }
    final balance = (credit['current_balance'] as num?)?.toDouble() ?? 0;
    final limit = (credit['limit'] as num?)?.toDouble() ?? 0;
    final threshold = (credit['block_threshold'] as num?)?.toDouble() ?? 0;
    final needsReview = credit['needs_financial_review'] == true;
    final ratio = limit <= 0 ? 1.0 : (balance / limit).clamp(0.0, 1.0);
    final color = needsReview || balance >= threshold
        ? theme.colorScheme.error
        : ratio >= 0.8
            ? theme.colorScheme.tertiary
            : Colors.green;
    return Card(
      margin: const EdgeInsets.only(top: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.speed_outlined, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    needsReview ? 'حد السحب يحتاج مراجعة' : 'حد السحب · USD',
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                if (!needsReview)
                  Text(formatMoney(credit['remaining'] ?? 0, currency: 'USD'),
                      style:
                          TextStyle(color: color, fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 10),
            if (!needsReview) ...[
              LinearProgressIndicator(
                value: ratio,
                minHeight: 7,
                borderRadius: BorderRadius.circular(8),
                color: color,
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
              ),
              const SizedBox(height: 6),
              Text(
                '${formatMoney(balance, currency: 'USD')} من ${formatMoney(limit, currency: 'USD')}'
                '${ratio >= 0.8 ? ' · اقتربت من حد السحب' : ''}',
                style: theme.textTheme.bodySmall?.copyWith(color: color),
              ),
            ] else
              Text('توجد حركات مالية غير محوّلة؛ يرجى التواصل مع المحاسب.'),
          ],
        ),
      ),
    );
  }

  Widget _buildCustomerActionCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
    required VoidCallback? onTap,
  }) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          height: 94,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: color),
                const SizedBox(height: 6),
                Text(title,
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.bold)),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQuickStatsGrid() {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: _stats.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        childAspectRatio: 2.2,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      ),
      itemBuilder: (context, index) {
        final stat = _stats[index];
        final title = stat['title']?.toString() ?? '';
        return Card(
          margin: EdgeInsets.zero,
          child: InkWell(
            onTap: () => _openStat(title),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    stat['value']?.toString() ?? '0',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ProductCard extends StatelessWidget {
  final Product product;
  final VoidCallback onTap;
  final bool showPrice;

  const _ProductCard({
    required this.product,
    required this.onTap,
    required this.showPrice,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 156,
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Container(
                  alignment: Alignment.center,
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  padding: const EdgeInsets.all(8),
                  child: product.imageUrl?.isNotEmpty == true
                      ? ProductImageWidget(
                          imageUrl: product.imageUrl,
                          productName: product.name,
                          productCode: product.code,
                          width: double.infinity,
                          fit: BoxFit.contain,
                        )
                      : Icon(
                          Icons.inventory_2_outlined,
                          size: 42,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (showPrice && product.price > 0) ...[
                      const SizedBox(height: 4),
                      Text(
                        '${product.price.toStringAsFixed(2)} ${product.currency}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
