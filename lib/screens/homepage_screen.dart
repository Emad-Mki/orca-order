import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:ui';
import '../utils/permissions.dart';
import '../services/api_service.dart';
import '../services/deep_link_service.dart';
import '../services/fcm_service.dart';
import '../providers/notification_provider.dart';
import '../main.dart';
import '../widgets/action_fab_label.dart';
import '../widgets/backup_stale_banner.dart';
import 'analytics_screen.dart';
import 'currency_history_screen.dart';
import '../widgets/notification_badge.dart';
import '../widgets/sham_cash_entry.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:showcaseview/showcaseview.dart';
import '../services/app_update_service.dart';
import '../services/guide_coordinator.dart';
import '../utils/app_toast.dart';
import '../utils/number_utils.dart';
import 'screens.dart';
import 'product_favorites_screen.dart';
import 'image_diagnostics_screen.dart';
import 'sales_invoice_report_screen.dart';

class HomePage extends StatefulWidget {
  final Map<String, dynamic> session;
  final VoidCallback onLogout;
  final Future<void>? tutorialGate;

  const HomePage({
    super.key,
    required this.session,
    required this.onLogout,
    this.tutorialGate,
  });

  @override
  State<HomePage> createState() => HomePageState();
}

class HomePageState extends State<HomePage> with WidgetsBindingObserver {
  int selectedIndex = 2; // الافتراضي: الرئيسية
  late AppRole userRole;
  late List<_NavConfig> _navItems;
  late final PageController _pageController;
  bool _confirmingExit = false;
  bool _routeOpen = false;
  final GlobalKey _productsGuideKey = GlobalKey();
  final GlobalKey _orderGuideKey = GlobalKey();
  final GlobalKey _moreGuideKey = GlobalKey();
  ShowcaseView? _guide;
  bool _guideStarting = false;
  bool _notificationsInitialized = false;
  bool _guideGateOpen = false;
  int _productsGuideReplay = 0;
  bool _guideInterrupted = false;
  late final VoidCallback _interruptGuideCallback = _interruptGuide;
  OverlayEntry? _customerBalanceOverlay;
  Timer? _customerBalanceOverlayTimer;
  bool _checkingCustomerBalance = false;

  void _interruptGuide() {
    final guide = _guide;
    if (guide == null || !guide.isShowcaseRunning) return;
    _guideInterrupted = true;
    guide.dismiss();
    _guideInterrupted = false;
  }

  String? get _guideStorageKey {
    final id = widget.session['user_id']?.toString().trim() ?? '';
    if (userRole != AppRole.customer || id.isEmpty) return null;
    return 'guide.home.v1.${Uri.encodeComponent(id)}';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final roleString = widget.session['role'] ?? 'user';
    userRole = PermissionHelper.fromString(roleString);
    if (_guideStorageKey != null) {
      _guide = ShowcaseView.register(
        scope: 'customer-home',
        skipIfTargetNotPresent: true,
        disableMovingAnimation: true,
        disableScaleAnimation: true,
        disableBarrierInteraction: true,
        semanticEnable: true,
        globalTooltipActionConfig: const TooltipActionConfig(
          position: TooltipActionPosition.inside,
          alignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          actionGap: 8,
          gapBetweenContentAndAction: 16,
          mainAxisSize: MainAxisSize.max,
        ),
        globalTooltipActions: const [
          TooltipActionButton(
              type: TooltipDefaultActionType.previous, name: 'السابق'),
          TooltipActionButton(
              type: TooltipDefaultActionType.next, name: 'التالي'),
          TooltipActionButton(
              type: TooltipDefaultActionType.skip, name: 'تخطي'),
        ],
        onFinish: () {
          GuideCoordinator.release(_interruptGuideCallback);
          unawaited(_recordGuide('completed'));
        },
        onDismiss: (_) {
          GuideCoordinator.release(_interruptGuideCallback);
          if (!_guideInterrupted) unawaited(_recordGuide('skipped'));
        },
      );
    }
    _setupNavigation();
    _pageController = PageController(initialPage: selectedIndex);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      DeepLinkService.navigationReady = true;
      unawaited(_prepareNotificationsAndGuide());
    });
    widget.tutorialGate?.then((_) {
      _guideGateOpen = true;
      _updateGuideReadiness();
      unawaited(_tryStartGuide());
    });
  }

  Future<void> _prepareNotificationsAndGuide() async {
    try {
      await _initializeNotifications();
    } catch (error, stack) {
      debugPrint('Unable to prepare notifications: $error\n$stack');
      return;
    }
    if (!mounted) return;
    _notificationsInitialized = true;
    _updateGuideReadiness();
    await _tryStartGuide();
    await _showCustomerBalancePrompt();
  }

  void _updateGuideReadiness() {
    if (!mounted) return;
    setState(() {
      GuideCoordinator.ready = _guideGateOpen && _notificationsInitialized;
    });
  }

  Future<void> _recordGuide(String status) async {
    final key = _guideStorageKey;
    if (key == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(key, status)) {
        throw StateError('تعذر حفظ حالة الشرح');
      }
    } catch (error) {
      if (mounted) {
        AppToast.show(
          context,
          'تعذر حفظ حالة الشرح: $error',
          isError: true,
        );
      }
    }
  }

  Future<void> _tryStartGuide({bool manual = false}) async {
    final guide = _guide;
    final key = _guideStorageKey;
    if (!mounted ||
        guide == null ||
        key == null ||
        _guideStarting ||
        guide.isShowcaseRunning ||
        !_guideGateOpen ||
        !_notificationsInitialized) {
      if (manual && mounted) {
        AppToast.show(context, 'سيكون الشرح متاحًا بعد اكتمال تهيئة التطبيق.');
      }
      return;
    }
    _guideStarting = true;
    try {
      if (!manual) {
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getString(key) != null) return;
      }
      if (!mounted ||
          selectedIndex != 2 ||
          _routeOpen ||
          ModalRoute.of(context)?.isCurrent != true ||
          DeepLinkService.hasPendingNotification ||
          context.read<AppUpdateService?>()?.isRequired == true ||
          (WidgetsBinding.instance.lifecycleState != null &&
              WidgetsBinding.instance.lifecycleState !=
                  AppLifecycleState.resumed)) {
        if (manual && mounted) {
          AppToast.show(
            context,
            'تعذر عرض الشرح الآن. أعد المحاولة لاحقًا.',
            isError: true,
          );
        }
        return;
      }
      final targets = [_productsGuideKey, _orderGuideKey, _moreGuideKey]
          .where(guide.isTargetRendered)
          .toList();
      if (targets.isNotEmpty &&
          GuideCoordinator.claim(_interruptGuideCallback)) {
        guide.startShowCase(targets);
      }
    } catch (error) {
      GuideCoordinator.release(_interruptGuideCallback);
      if (mounted) {
        AppToast.show(
          context,
          'تعذر عرض الشرح: $error',
          isError: true,
        );
      }
    } finally {
      _guideStarting = false;
    }
  }

  Widget _guideTarget(GlobalKey key, String description, Widget child) {
    if (_guide == null) return child;
    final colors = Theme.of(context).colorScheme;
    return Showcase(
      key: key,
      scope: 'customer-home',
      title: 'إرشادات الاستخدام',
      description: description,
      titleTextAlign: TextAlign.start,
      descriptionTextAlign: TextAlign.start,
      descriptionTextDirection: TextDirection.rtl,
      tooltipBackgroundColor: colors.surface,
      textColor: colors.onSurface,
      titleTextStyle: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: colors.primary,
            fontWeight: FontWeight.bold,
          ),
      descTextStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: colors.onSurface,
            height: 1.5,
          ),
      tooltipPadding: const EdgeInsets.all(18),
      titlePadding: const EdgeInsets.only(bottom: 6),
      descriptionPadding: const EdgeInsets.only(bottom: 4),
      tooltipBorderRadius: BorderRadius.circular(18),
      targetShapeBorder: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      targetPadding: const EdgeInsets.all(4),
      overlayOpacity: 0.72,
      disableDefaultTargetGestures: true,
      child: child,
    );
  }

  Future<void> _initializeNotifications() async {
    final notificationProvider = context.read<NotificationProvider>();
    try {
      await FcmService.instance.bindUser(widget.session);
    } catch (error) {
      debugPrint('Unable to initialize user notifications: $error');
    }
    if (!mounted) return;
    await notificationProvider.load();
    await FcmService.instance.handlePendingTap();
    FcmService.instance.onForegroundMessage = () async {
      if (!mounted) return;
      await notificationProvider.load();
    };
  }

  Future<void> _showCustomerBalancePrompt() async {
    if (!mounted || userRole != AppRole.customer || _checkingCustomerBalance) {
      return;
    }
    final customerId =
        ApiService().currentUser?['customer_id']?.toString().trim() ?? '';
    if (customerId.isEmpty) return;
    _checkingCustomerBalance = true;
    try {
      final userId =
          ApiService().currentUser?['user_id']?.toString().trim() ?? customerId;
      final now = DateTime.now();
      final dateKey = '${now.year.toString().padLeft(4, '0')}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}';
      final preferences = await SharedPreferences.getInstance();
      final reminderKey = 'orca_order_customer_balance_last_shown_$userId';
      if (preferences.getString(reminderKey) == dateKey) return;

      final response = await ApiService().post({
        'action': 'getCustomerStatement',
        'customer_id': customerId,
      });
      if (!mounted) return;
      final rawBalance = response['finalBalance'];
      final parsedBalance = tryParseFormattedNumber(rawBalance);
      final needsReview = response['needs_manual_review'] == true ||
          parsedBalance == null ||
          !parsedBalance.isFinite;
      final balance = needsReview ? 0 : parsedBalance;
      if (!await preferences.setString(reminderKey, dateKey)) {
        throw StateError('تعذر حفظ تاريخ عرض رسالة الرصيد');
      }
      if (!mounted) return;
      _customerBalanceOverlay?.remove();
      _customerBalanceOverlay = null;
      _customerBalanceOverlayTimer?.cancel();

      final theme = Theme.of(context);
      _customerBalanceOverlay = OverlayEntry(
        builder: (overlayContext) => Positioned(
          right: 16,
          left: 16,
          bottom: 96,
          child: Material(
            elevation: 12,
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: theme.colorScheme.outlineVariant,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.18),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        needsReview
                            ? Icons.warning_amber_outlined
                            : balance > 0
                                ? Icons.account_balance_wallet_outlined
                                : Icons.shopping_bag_outlined,
                        color: needsReview
                            ? theme.colorScheme.error
                            : balance > 0
                                ? theme.colorScheme.primary
                                : theme.colorScheme.tertiary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          needsReview
                              ? 'الرصيد يحتاج إلى مراجعة'
                              : balance > 0
                                  ? 'إجمالي الرصيد المتبقّي عليك'
                                  : 'تذكير بالطلب',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'إغلاق',
                        onPressed: _removeCustomerBalanceOverlay,
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  if (needsReview)
                    Text(
                      'لا يمكن تأكيد الرصيد الآن. راجع كشف الحساب لمعرفة التفاصيل.',
                      style: theme.textTheme.bodyLarge,
                    )
                  else if (balance > 0)
                    Text(
                      formatMoney(balance, currency: 'USD'),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w800,
                      ),
                    )
                  else
                    Text(
                      'لا تنسَ تسجيل طلبيتك الجديدة.',
                      style: theme.textTheme.bodyLarge,
                    ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      if (balance > 0 || needsReview)
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () {
                              _removeCustomerBalanceOverlay();
                              _pushScreen(CustomerStatementScreen(
                                customerId: customerId,
                              ));
                            },
                            icon: const Icon(Icons.receipt_long_outlined),
                            label: const Text('عرض كشف الحساب'),
                          ),
                        )
                      else
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              _removeCustomerBalanceOverlay();
                              _pushScreen(
                                  NewOrderScreen(session: widget.session));
                            },
                            icon: const Icon(Icons.add_shopping_cart),
                            label: const Text('إنشاء طلبية'),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      Overlay.of(context).insert(_customerBalanceOverlay!);
      _customerBalanceOverlayTimer =
          Timer(const Duration(seconds: 6), _removeCustomerBalanceOverlay);
    } catch (error) {
      debugPrint('Unable to load live customer balance: $error');
      if (mounted) {
        AppToast.show(
          context,
          'تعذر تحديث رصيدك الحالي: $error',
          isError: true,
        );
      }
    } finally {
      _checkingCustomerBalance = false;
    }
  }

  void _removeCustomerBalanceOverlay() {
    _customerBalanceOverlayTimer?.cancel();
    _customerBalanceOverlayTimer = null;
    _customerBalanceOverlay?.remove();
    _customerBalanceOverlay = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    unawaited(_showCustomerBalancePrompt());
    FcmService.instance.refreshRegistration().catchError((Object error) {
      debugPrint('Unable to refresh notification device: $error');
    });
    unawaited(FcmService.instance.handlePendingTap());
    unawaited(DeepLinkService.resumePendingNotification());
    if (mounted) context.read<NotificationProvider>().load();
  }

  @override
  void dispose() {
    GuideCoordinator.ready = false;
    DeepLinkService.navigationReady = false;
    _removeCustomerBalanceOverlay();
    WidgetsBinding.instance.removeObserver(this);
    _pageController.dispose();
    _guide?.unregister();
    GuideCoordinator.release(_interruptGuideCallback);
    super.dispose();
  }

  void _setupNavigation() {
    final isSalesperson = userRole == AppRole.salesperson;
    _navItems = [
      _NavConfig(
        0,
        isSalesperson ? Icons.receipt_long : Icons.assignment,
        isSalesperson ? 'فواتيري' : 'الطلبات',
        (s) => isSalesperson
            ? SalesInvoicesScreen(session: s)
            : OrdersScreen(session: s, motionVisible: selectedIndex == 0),
      ),
      _NavConfig(
          1,
          Icons.inventory_2,
          'المنتجات',
          (s) => ProductsScreen(
                session: s,
                guideVisible: selectedIndex == 1,
                guideReplay: _productsGuideReplay,
              )),
      _NavConfig(2, Icons.home, 'الرئيسية',
          (s) => DashboardScreen(session: s, userRole: userRole)),
      _NavConfig(
        3,
        isSalesperson
            ? Icons.bar_chart
            : userRole == AppRole.warehouse
                ? Icons.local_shipping
                : Icons.account_balance_wallet,
        isSalesperson
            ? 'مبيعاتي'
            : userRole == AppRole.warehouse
                ? 'الشحن'
                : 'كشف حساب',
        (s) {
          if (isSalesperson) {
            return SalesInvoicesScreen(session: s);
          }
          if (userRole == AppRole.warehouse) {
            return const ShippingScreen();
          }
          return const CustomerStatementScreen();
        },
      ),
      _NavConfig(4, Icons.more_horiz, 'المزيد', null),
    ];
  }

  void _onItemTapped(int index) {
    if (_navItems[index].label == 'المزيد') {
      _showMoreMenu();
    } else {
      setState(() => selectedIndex = index);
      _pageController.jumpToPage(index);
    }
  }

  Future<void> _handleBack() async {
    if (MediaQuery.viewInsetsOf(context).bottom > 0) {
      FocusManager.instance.primaryFocus?.unfocus();
      return;
    }
    if (selectedIndex != 2) {
      _onItemTapped(2);
      return;
    }
    if (_confirmingExit) return;
    _confirmingExit = true;
    final exit = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('هل تريد إغلاق التطبيق؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('متابعة الاستخدام'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('إغلاق التطبيق'),
          ),
        ],
      ),
    );
    _confirmingExit = false;
    if (exit == true) await SystemNavigator.pop();
  }

  void _showMoreMenu() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _buildMoreBottomSheet(),
    );
  }

  Widget _buildMoreBottomSheet() {
    final theme = Theme.of(context);
    return SafeArea(
      child: Container(
        margin: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
              color: theme.colorScheme.outline.withValues(alpha: 0.2)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('المزيد من الخيارات', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 20),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: _buildMoreOptions(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildMoreOptions() {
    final options = <Widget>[
      _buildMenuSection('الحساب'),
      _buildMenuOption(
        Icons.person_outline,
        'الملف الشخصي',
        () => _navigate(ProfileScreen(session: widget.session)),
      ),
      const ShamCashEntry(menu: true),
      if (PermissionHelper.hasPermission(userRole, AppPermission.viewProducts))
        _buildMenuOption(
          Icons.favorite_border,
          'المنتجات المفضلة',
          () => _navigate(ProductFavoritesScreen(session: widget.session)),
        ),
      _buildMenuSection('الإعدادات'),
      _buildMenuOption(
        Icons.settings_outlined,
        'الإعدادات',
        () => _openSettings(),
      ),
      _buildMenuOption(
        Icons.fingerprint,
        'الأمان والدخول بالبصمة',
        () => _navigate(const BiometricSettingsScreen()),
      ),
      _buildMenuSection('إدارة العمل'),
    ];

    if (userRole == AppRole.admin ||
        userRole == AppRole.manager ||
        userRole == AppRole.accountant ||
        userRole == AppRole.customer) {
      options.add(_buildMenuOption(Icons.edit_note, 'مسوداتي',
          () => _navigate(DraftsListScreen(session: widget.session))));
    }

    if (userRole == AppRole.admin) {
      options.addAll([
        _buildMenuOption(Icons.image_search, 'فحص الصور',
            () => _navigate(const ImageDiagnosticsScreen())),
        _buildMenuOption(Icons.people, 'العملاء',
            () => _navigate(CustomersScreen(session: widget.session))),
        _buildMenuOption(Icons.inventory, 'المخزون',
            () => _navigate(InventoryScreen(session: widget.session))),
        _buildMenuOption(Icons.input, 'الاستلامات',
            () => _navigate(InventoryReceiptsScreen(session: widget.session))),
        _buildMenuOption(Icons.swap_horiz, 'حركات المخزون',
            () => _navigate(const InventoryMovementsScreen())),
        _buildMenuOption(Icons.mark_email_unread_outlined, 'الطلبات الجديدة',
            () => _navigate(const NewOrdersListScreen())),
        _buildMenuOption(Icons.history, 'سجل الطلبات',
            () => _navigate(OrdersScreen(session: widget.session))),
        _buildMenuOption(Icons.price_check, 'قائمة التسعير',
            () => _navigate(PricingQueueScreen(session: widget.session))),
        _buildMenuOption(Icons.point_of_sale, 'فواتير المبيعات المرحلة',
            () => _navigate(SalesInvoicesScreen(session: widget.session))),
        _buildMenuOption(Icons.payments, 'سندات القبض والدفع',
            () => _navigate(PaymentsScreen(session: widget.session))),
        _buildMenuOption(Icons.assignment_return, 'مرتجعات المبيعات',
            () => _navigate(const SalesReturnsScreen())),
        _buildMenuOption(Icons.account_balance_wallet, 'الصناديق والحركات',
            () => _navigate(const CashBoxesScreen())),
        _buildMenuOption(Icons.assessment, 'التقارير',
            () => _navigate(ReportsScreen(session: widget.session))),
        _buildMenuOption(Icons.currency_exchange, 'سعر الصرف',
            () => _navigate(CurrencyHistoryScreen(session: widget.session))),
        _buildMenuOption(Icons.analytics, 'التحليل',
            () => _navigate(AnalyticsScreen(session: widget.session))),
        _buildMenuOption(Icons.manage_accounts, 'إدارة المستخدمين',
            () => _navigate(UserManagementScreen(session: widget.session))),
        _buildMenuOption(Icons.notification_important, 'التنبيهات الأمنية',
            () => _navigate(const SecurityNotificationsScreen())),
        _buildMenuOption(Icons.security, 'الجلسات النشطة',
            () => _navigate(const SecuritySessionsScreen())),
        _buildMenuOption(Icons.history, 'سجل العمليات',
            () => _navigate(AuditLogScreen(session: widget.session))),
        _buildMenuOption(Icons.backup, 'النسخ الاحتياطي',
            () => _navigate(BackupSettingsScreen(session: widget.session))),
        _buildMenuOption(Icons.settings_applications, 'إعدادات النظام',
            () => _navigate(SystemSettingsScreen(session: widget.session))),
      ]);
    } else if (userRole == AppRole.manager) {
      options.addAll([
        _buildMenuOption(Icons.people, 'العملاء',
            () => _navigate(CustomersScreen(session: widget.session))),
        _buildMenuOption(Icons.inventory, 'المخزون',
            () => _navigate(InventoryScreen(session: widget.session))),
        _buildMenuOption(Icons.input, 'الاستلامات',
            () => _navigate(InventoryReceiptsScreen(session: widget.session))),
        _buildMenuOption(Icons.swap_horiz, 'حركات المخزون',
            () => _navigate(const InventoryMovementsScreen())),
        _buildMenuOption(Icons.mark_email_unread_outlined, 'الطلبات الجديدة',
            () => _navigate(const NewOrdersListScreen())),
        _buildMenuOption(Icons.history, 'سجل الطلبات',
            () => _navigate(OrdersScreen(session: widget.session))),
        _buildMenuOption(Icons.price_check, 'قائمة التسعير',
            () => _navigate(PricingQueueScreen(session: widget.session))),
        _buildMenuOption(Icons.assessment, 'التقارير',
            () => _navigate(ReportsScreen(session: widget.session))),
        _buildMenuOption(Icons.point_of_sale, 'فواتير المبيعات المرحلة',
            () => _navigate(SalesInvoicesScreen(session: widget.session))),
        _buildMenuOption(Icons.assignment_return, 'مرتجعات المبيعات',
            () => _navigate(const SalesReturnsScreen())),
        _buildMenuOption(Icons.payments, 'سندات القبض والدفع',
            () => _navigate(PaymentsScreen(session: widget.session))),
        _buildMenuOption(Icons.account_balance_wallet, 'الصناديق والحركات',
            () => _navigate(const CashBoxesScreen())),
        _buildMenuOption(Icons.history, 'سجل العمليات',
            () => _navigate(AuditLogScreen(session: widget.session))),
      ]);
    } else if (userRole == AppRole.accountant) {
      options.addAll([
        _buildMenuOption(Icons.currency_exchange, 'سعر الصرف',
            () => _navigate(CurrencyHistoryScreen(session: widget.session))),
        _buildMenuOption(Icons.people, 'العملاء',
            () => _navigate(CustomersScreen(session: widget.session))),
        _buildMenuOption(Icons.mark_email_unread_outlined, 'الطلبات الجديدة',
            () => _navigate(const NewOrdersListScreen())),
        _buildMenuOption(Icons.history, 'سجل الطلبات',
            () => _navigate(OrdersScreen(session: widget.session))),
        _buildMenuOption(Icons.price_check, 'قائمة التسعير',
            () => _navigate(PricingQueueScreen(session: widget.session))),
        _buildMenuOption(Icons.payments, 'سندات القبض والدفع',
            () => _navigate(PaymentsScreen(session: widget.session))),
        _buildMenuOption(Icons.point_of_sale, 'فواتير المبيعات المرحلة',
            () => _navigate(SalesInvoicesScreen(session: widget.session))),
        _buildMenuOption(Icons.assignment_return, 'مرتجعات المبيعات',
            () => _navigate(const SalesReturnsScreen())),
        _buildMenuOption(Icons.account_balance_wallet, 'الصناديق والحركات',
            () => _navigate(const CashBoxesScreen())),
        _buildMenuOption(Icons.assessment, 'التقارير المسموحة',
            () => _navigate(ReportsScreen(session: widget.session))),
        _buildMenuOption(Icons.manage_accounts, 'إدارة الحسابات',
            () => _navigate(UserManagementScreen(session: widget.session))),
        _buildMenuOption(
            Icons.backup_table,
            'سجل النسخ الاحتياطي',
            () => _navigate(
                BackupSettingsScreen(session: widget.session, logsOnly: true))),
        _buildMenuOption(Icons.history, 'سجل العمليات',
            () => _navigate(AuditLogScreen(session: widget.session))),
      ]);
    } else if (userRole == AppRole.warehouse) {
      options.addAll([
        _buildMenuOption(Icons.inventory, 'المخزون',
            () => _navigate(InventoryScreen(session: widget.session))),
        _buildMenuOption(Icons.swap_horiz, 'الحركات',
            () => _navigate(const InventoryMovementsScreen())),
        _buildMenuOption(Icons.input, 'الاستلامات',
            () => _navigate(InventoryReceiptsScreen(session: widget.session))),
        _buildMenuOption(Icons.local_shipping, 'الشحن',
            () => _navigate(const ShippingScreen())),
        _buildMenuOption(Icons.history, 'سجل العمليات',
            () => _navigate(AuditLogScreen(session: widget.session))),
      ]);
    } else if (userRole == AppRole.customer) {
      options.addAll([
        _buildMenuOption(Icons.archive, 'الإشعارات المؤرشفة',
            () => _navigate(const NotificationsScreen())),
      ]);
    } else if (userRole == AppRole.salesperson) {
      options.addAll([
        _buildMenuOption(Icons.add_shopping_cart, 'فاتورة مبيع جديدة',
            () => _navigate(const SalesInvoiceScreen())),
        _buildMenuOption(Icons.receipt_long, 'فواتيري ومقبوضاتي',
            () => _navigate(SalesInvoicesScreen(session: widget.session))),
        _buildMenuOption(Icons.assessment_outlined, 'تقرير فواتيري',
            () => _navigate(const SalesInvoiceReportScreen())),
      ]);
    }

    options.addAll([
      const Divider(height: 28),
      _buildMenuSection('التواصل والدعم'),
      _buildMenuOption(
        Icons.contact_phone_outlined,
        'التواصل',
        () => _navigate(const ContactScreen()),
      ),
      _buildMenuOption(
        Icons.support_agent,
        'الدعم',
        () => _navigate(SupportScreen(session: widget.session)),
      ),
      _buildMenuSection('حول التطبيق'),
      _buildMenuOption(
        Icons.info_outline,
        'حول التطبيق',
        () => _navigate(AboutScreen(session: widget.session)),
      ),
      _buildMenuSection('تسجيل الخروج'),
      const Divider(height: 8),
    ]);
    options.add(_buildMenuOption(Icons.logout, 'تسجيل الخروج', _confirmLogout,
        color: Colors.red));

    return options;
  }

  Widget _buildMenuSection(String title) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 6),
        child: Text(
          title,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
        ),
      );

  Widget _buildMenuOption(IconData icon, String title, VoidCallback onTap,
      {Color? color}) {
    return Material(
      color: Colors.transparent,
      child: ListTile(
        leading: Icon(icon, color: color),
        title: Text(title, style: TextStyle(color: color)),
        trailing: const Icon(Icons.arrow_forward_ios, size: 14),
        onTap: onTap,
      ),
    );
  }

  void _navigate(Widget screen) {
    Navigator.pop(context);
    unawaited(_pushScreen(screen));
  }

  Future<void> _pushScreen(Widget screen) async {
    if (_routeOpen) return;
    _routeOpen = true;
    try {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => screen),
      );
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _openSettings() async {
    if (_routeOpen) return;
    _routeOpen = true;
    Object? replay;
    try {
      replay = await Navigator.push<Object?>(
        context,
        MaterialPageRoute(
          builder: (_) => SettingsScreen(session: widget.session),
        ),
      );
    } finally {
      _routeOpen = false;
    }
    if (replay == true && mounted) {
      await _tryStartGuide(manual: true);
    } else if (replay == 'products' && mounted) {
      setState(() {
        _productsGuideReplay++;
        selectedIndex = 1;
      });
      _pageController.jumpToPage(1);
    }
  }

  void _confirmLogout() {
    Navigator.pop(context);
    showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تسجيل الخروج'),
        content: const Text(
            'هل تريد إبقاء الدخول بالبصمة مفعّلًا على هذا الجهاز أم نسيانه؟'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, null),
              child: const Text('إلغاء')),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('خروج مع إبقاء البصمة'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('نسيان الجهاز والخروج'),
          ),
        ],
      ),
    ).then((keepBiometrics) {
      if (keepBiometrics != null) {
        unawaited(_performLogout(keepBiometrics));
      }
    });
  }

  Future<void> _performLogout(bool keepBiometrics) async {
    final navigator = Navigator.of(context);
    final notificationProvider = context.read<NotificationProvider>();
    String? logoutError;
    String? deviceId;
    try {
      deviceId = await FcmService.instance.getDeviceId();
      await FcmService.instance.unbindUser();
    } catch (error) {
      FcmService.instance.clearUserSession();
      logoutError = 'تعذر تعطيل إشعارات هذا الجهاز: $error';
    }
    notificationProvider.reset();
    try {
      await ApiService()
          .auth
          .logout(deviceId: deviceId, keepBiometrics: keepBiometrics);
    } catch (error) {
      logoutError =
          'تم إنهاء الجلسة محلياً، وتعذر تأكيد الإبطال على الخادم: $error';
    }
    if (mounted && logoutError != null) {
      AppToast.show(context, logoutError, isError: true);
    }
    if (mounted) {
      navigator.popUntil((route) => route.isFirst);
      widget.onLogout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final unreadCount = context.watch<NotificationProvider>().unreadCount;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_handleBack());
      },
      child: Scaffold(
        appBar: AppBar(
          centerTitle: true,
          leading: IconButton(
            onPressed: _openSettings,
            tooltip: 'الإعدادات',
            icon: const Icon(Icons.settings),
          ),
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                button: true,
                label: 'تبديل الوضع النهاري والليلي',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (details) => context
                      .findAncestorStateOfType<OrcaAppState>()
                      ?.toggleThemeFrom(details.globalPosition),
                  child: Image.asset('assets/images/logo.png',
                      height: 30,
                      errorBuilder: (_, __, ___) =>
                          const Icon(Icons.shopping_basket)),
                ),
              ),
              const SizedBox(width: 8),
              const Text('أوركا أوردر',
                  style: TextStyle(fontWeight: FontWeight.bold)),
            ],
          ),
          actions: [
            NotificationBadge(
              count: unreadCount,
              onTap: () => _pushScreen(const NotificationsScreen()),
            ),
          ],
        ),
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              if (userRole == AppRole.admin)
                BackupStaleBanner(session: widget.session),
              Expanded(
                child: PageView.builder(
                  controller: _pageController,
                  itemCount: _navItems.length - 1,
                  onPageChanged: (index) =>
                      setState(() => selectedIndex = index),
                  itemBuilder: (context, index) => _KeepAlivePage(
                    child: _navItems[index].builder!(widget.session),
                  ),
                ),
              ),
            ],
          ),
        ),
        floatingActionButton: selectedIndex == 2 &&
                userRole != AppRole.warehouse
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (const {AppRole.admin, AppRole.manager, AppRole.accountant}
                      .contains(userRole)) ...[
                    FloatingActionButton.extended(
                      heroTag: 'new-sales-invoice',
                      onPressed: () => _pushScreen(const SalesInvoiceScreen()),
                      icon: const Icon(Icons.receipt_long),
                      label: const ActionFabLabel('فاتورة جديدة'),
                    ),
                    const SizedBox(height: 12),
                  ],
                  _guideTarget(
                    _orderGuideKey,
                    'ابدأ طلبًا جديدًا، ثم راجع الكميات قبل الإرسال.',
                    FloatingActionButton.extended(
                      heroTag: 'new-order',
                      onPressed: () => _pushScreen(
                        userRole == AppRole.salesperson
                            ? const SalesInvoiceScreen()
                            : NewOrderScreen(session: widget.session),
                      ),
                      icon: const Icon(Icons.add_shopping_cart),
                      label: ActionFabLabel(
                        userRole == AppRole.salesperson
                            ? 'فاتورة نقدية'
                            : 'إضافة طلب',
                      ),
                    ),
                  ),
                ],
              )
            : null,
        bottomNavigationBar: _buildBottomNav(),
      ),
    );
  }

  Widget _buildBottomNav() {
    final theme = Theme.of(context);
    return Container(
      height: 75 + MediaQuery.of(context).padding.bottom,
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.85),
        border: Border(
            top: BorderSide(
                color: theme.colorScheme.outline.withValues(alpha: 0.1))),
      ),
      child: ClipRRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: List.generate(_navItems.length, (i) {
              final item = _navItems[i];
              final isSelected = selectedIndex == i;
              if (item.label == 'الرئيسية') return _buildCenterFab(i, item);
              final child = _buildNavItem(i, item, isSelected);
              if (item.label == 'المنتجات') {
                return _guideTarget(
                    _productsGuideKey,
                    'تصفح المنتجات وابحث بالاسم أو الرمز، ثم افتح تفاصيل المنتج.',
                    child);
              }
              if (item.label == 'المزيد') {
                return _guideTarget(_moreGuideKey,
                    'ستجد هنا المسودات والخيارات المتاحة لحسابك.', child);
              }
              return child;
            }),
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem(int index, _NavConfig item, bool isSelected) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => _onItemTapped(index),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(item.icon,
              color: isSelected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant),
          Text(item.label,
              style: TextStyle(
                  fontSize: 11,
                  color: isSelected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                  fontWeight:
                      isSelected ? FontWeight.bold : FontWeight.normal)),
        ],
      ),
    );
  }

  Widget _buildCenterFab(int index, _NavConfig item) {
    final theme = Theme.of(context);
    final isSelected = selectedIndex == index;
    return InkWell(
      onTap: () => _onItemTapped(index),
      child: Container(
        width: 50,
        height: 50,
        decoration: BoxDecoration(
          color: isSelected
              ? theme.colorScheme.primary
              : theme.colorScheme.primary.withValues(alpha: 0.8),
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
                color: theme.colorScheme.primary.withValues(alpha: 0.3),
                blurRadius: 8,
                offset: const Offset(0, 4))
          ],
        ),
        child: Icon(item.icon, color: Colors.white),
      ),
    );
  }
}

class _KeepAlivePage extends StatefulWidget {
  const _KeepAlivePage({required this.child});
  final Widget child;

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _NavConfig {
  final int index;
  final IconData icon;
  final String label;
  final Widget Function(Map<String, dynamic>)? builder;
  _NavConfig(this.index, this.icon, this.label, this.builder);
}
