import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toastification/toastification.dart';

import 'core/app_toast.dart';
import 'providers/image_scan_provider.dart';
import 'providers/notification_provider.dart';
import 'providers/currency_provider.dart';
import 'repositories/repositories.dart';
import 'screens/screens.dart';
import 'providers/providers.dart';
import 'models/models.dart';
import 'theme/theme.dart';
import 'services/api_service.dart';
import 'services/app_update_service.dart';
import 'services/database_service.dart';
import 'services/deep_link_service.dart';
import 'services/fcm_service.dart';
import 'screens/app_update_dialog.dart';
import 'settings/setting_definitions.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FcmService.instance.registerBackgroundHandler();
  runApp(const _Startup());
}

class _Startup extends StatefulWidget {
  const _Startup();

  @override
  State<_Startup> createState() => _StartupState();
}

class _StartupState extends State<_Startup>
    with SingleTickerProviderStateMixin {
  ThemeMode? _theme;
  String? _startupNotice;
  Object? _error;
  late final AnimationController _logoFadeController;
  late final Animation<double> _logoFade;
  late final TickerFuture _logoFadeCompleted;

  @override
  void initState() {
    super.initState();
    _logoFadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _logoFade = CurvedAnimation(
      parent: _logoFadeController,
      curve: Curves.easeOutCubic,
    );
    _logoFadeCompleted = _logoFadeController.forward();
    _initialize();
  }

  Future<void> _initialize() async {
    setState(() => _error = null);
    try {
      await ApiService().init();
      if (ApiService().currentUser != null) {
        try {
          await ApiService().auth.validateSession();
        } on ApiException {
          // ApiService handles revoked sessions; transport failures preserve offline access.
          _startupNotice = ApiService().lastSessionExpiredMessage;
        }
      }
      _preloadHomeData();
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      final preferences = await SharedPreferences.getInstance();
      final savedMode = preferences.getString(SettingDefinitions.theme.key);
      final theme = savedMode == 'dark'
          ? ThemeMode.dark
          : savedMode == 'light'
              ? ThemeMode.light
              : savedMode == 'system'
                  ? ThemeMode.system
                  : preferences.containsKey('orca_dark_mode')
                      ? (preferences.getBool('orca_dark_mode')!
                          ? ThemeMode.dark
                          : ThemeMode.light)
                      : ThemeMode.system;
      await _logoFadeCompleted;
      if (!mounted) return;
      setState(() => _theme = theme);
      unawaited(_initializeFirebaseNotifications());
    } catch (error, stack) {
      debugPrint('Startup failed: $error\n$stack');
      if (mounted) setState(() => _error = error);
    }
  }

  void _preloadHomeData() {
    if (ApiService().currentUser == null) return;
    final products = ApiService().products;
    unawaited(_preloadHomeRequest('new products', products.getNewProducts));
    unawaited(_preloadHomeRequest('best sellers', products.getBestSellers));
    unawaited(_preloadHomeRequest('product catalog', products.getProducts));
  }

  Future<void> _preloadHomeRequest(
    String section,
    Future<Map<String, dynamic>> Function() request,
  ) async {
    try {
      await request();
    } catch (error) {
      debugPrint('Home data preload failed ($section): $error');
    }
  }

  @override
  void dispose() {
    _logoFadeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_theme != null) {
      return OrcaApp(
        initialThemeMode: _theme!,
        initialSessionNotice: _startupNotice,
      );
    }
    return MaterialApp(
      theme: AppTheme.lightTheme,
      locale: const Locale('ar'),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('ar')],
      home: Scaffold(
        backgroundColor: const Color(0xFF00658F),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FadeTransition(
                  opacity: _logoFade,
                  child: Image.asset(
                    'assets/icon/app_logo.png',
                    width: 192,
                    height: 192,
                    fit: BoxFit.contain,
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 24),
                  const Text(
                    'تعذر بدء التطبيق. تحقق من الجهاز ثم أعد المحاولة.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    onPressed: _initialize,
                    child: const Text('إعادة المحاولة'),
                  ),
                ] else ...[
                  const SizedBox(height: 28),
                  const SizedBox(
                    width: 32,
                    height: 32,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _initializeFirebaseNotifications() async {
  try {
    await FcmService.instance.initialize();
  } catch (error) {
    debugPrint('Firebase notifications are not configured: $error');
  }
}

/// تطبيق Orca Order الرئيسي
class OrcaApp extends StatefulWidget {
  final ThemeMode initialThemeMode;
  final String? initialSessionNotice;

  const OrcaApp({
    super.key,
    this.initialThemeMode = ThemeMode.system,
    this.initialSessionNotice,
  });

  @override
  State<OrcaApp> createState() => OrcaAppState();
}

class OrcaAppState extends State<OrcaApp>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  Map<String, dynamic>? _session;
  int _sessionGeneration = 0;
  String? _sessionNotice;
  bool _sessionValidationInProgress = false;
  bool _isLoading = true;
  late ThemeMode _themeMode;
  late final AppDatabase _database;
  late final AppUpdateService _appUpdateService;
  late final ImageScanProvider _imageScan;
  Timer? _autoUpdateCheckTimer;
  final Completer<void> _updateCheckSettled = Completer<void>();

  final GlobalKey _appBoundaryKey = GlobalKey();
  late final AnimationController _themeRevealController;
  ui.Image? _themeSnapshot;
  Offset _themeRevealOrigin = Offset.zero;

  // Repositories (will be injected into providers)
  late OrderRepository _orderRepository;
  late ProductRepository _productRepository;
  late CustomerRepository _customerRepository;
  late AuthRepository _authRepository;

  ThemeMode get themeMode => _themeMode;

  Future<void> setThemeMode(ThemeMode mode) async {
    final preferences = await SharedPreferences.getInstance();
    final saved = await preferences.setString(
      SettingDefinitions.theme.key,
      switch (mode) {
        ThemeMode.system => 'system',
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
      },
    );
    if (!saved) throw StateError('تعذر حفظ تفضيل المظهر');
    if (!mounted) return;
    setState(() => _themeMode = mode);
  }

  Future<void> setDarkMode(bool enabled) async {
    await setThemeMode(enabled ? ThemeMode.dark : ThemeMode.light);
  }

  /// يبدّل الوضع النهاري/الليلي مع انتشار تدريجي من نقطة [origin].
  /// يلتقط صورة للشاشة الحالية ويتلاشى تدريجيًا فوق الوضع الجديد دون
  /// التأثير على التنقل أو حالة التطبيق.
  Future<void> toggleThemeFrom(Offset origin) async {
    if (_themeRevealController.isAnimating || _themeSnapshot != null) return;
    final platformDark =
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
            Brightness.dark;
    final isDark = switch (_themeMode) {
      ThemeMode.dark => true,
      ThemeMode.light => false,
      ThemeMode.system => platformDark,
    };

    ui.Image? snapshot;
    try {
      final boundary = _appBoundaryKey.currentContext?.findRenderObject();
      if (boundary is RenderRepaintBoundary) {
        snapshot = await boundary.toImage(
          pixelRatio: View.of(context).devicePixelRatio,
        );
      }
    } catch (error) {
      debugPrint('Theme snapshot failed: $error');
    }
    if (!mounted) {
      snapshot?.dispose();
      return;
    }

    if (snapshot != null) {
      setState(() {
        _themeSnapshot = snapshot;
        _themeRevealOrigin = origin;
      });
    }
    try {
      await setThemeMode(isDark ? ThemeMode.light : ThemeMode.dark);
    } catch (error) {
      debugPrint('Theme toggle failed: $error');
      _clearThemeSnapshot();
      return;
    }
    if (!mounted || _themeSnapshot == null) return;
    unawaited(_themeRevealController.forward(from: 0));
  }

  void _onThemeRevealStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _clearThemeSnapshot();
  }

  void _clearThemeSnapshot() {
    final old = _themeSnapshot;
    if (old == null) return;
    _themeRevealController.reset();
    if (mounted) {
      setState(() => _themeSnapshot = null);
    } else {
      _themeSnapshot = null;
    }
    // تأجيل التخلص من الصورة حتى ينتهي الإطار الذي كان يرسمها.
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  Widget _buildThemeRevealOverlay(ui.Image snapshot) {
    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _themeRevealController,
          builder: (context, _) {
            final t = Curves.easeInOut.transform(_themeRevealController.value);
            return ClipPath(
              clipper: _ThemeRevealClipper(
                origin: _themeRevealOrigin,
                progress: t,
              ),
              child: Opacity(
                opacity: 1 - t,
                child: RawImage(image: snapshot, fit: BoxFit.fill),
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _database = AppDatabase();
    _appUpdateService = AppUpdateService();
    _imageScan = ImageScanProvider();
    unawaited(_imageScan.ensureLoaded());
    _themeMode = widget.initialThemeMode;
    _sessionNotice = widget.initialSessionNotice;
    _themeRevealController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    )..addStatusListener(_onThemeRevealStatus);
    WidgetsBinding.instance.addObserver(this);
    _initRepositories();
    ApiService().onSessionExpired = _handleSessionExpired;
    _loadSession();
    _autoUpdateCheckTimer = Timer(
      const Duration(seconds: 2),
      () => unawaited(_startAutomaticUpdateCheck()),
    );
  }

  Future<void> _startAutomaticUpdateCheck() async {
    try {
      if (!mounted) return;
      await _appUpdateService.initialize();
      if (!mounted) return;
      await _appUpdateService.checkForUpdates();
      if (!mounted || !_appUpdateService.consumeAutomaticPrompt()) return;
      final context = DeepLinkService.navigatorKey.currentContext;
      if (context == null || !context.mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AppUpdateDialog(
          requiredUpdate: _appUpdateService.isRequired,
        ),
      );
    } catch (error, stack) {
      debugPrint('Automatic update check failed: $error\n$stack');
    } finally {
      if (!_updateCheckSettled.isCompleted) _updateCheckSettled.complete();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_appUpdateService.onAppResumed());
      unawaited(_validateSessionOnResume());
    }
  }

  Future<void> _validateSessionOnResume() async {
    if (_sessionValidationInProgress || ApiService().token == null) return;
    _sessionValidationInProgress = true;
    try {
      await ApiService().auth.validateSession();
    } on ApiException {
      // ApiService handles revoked sessions and their navigation.
    } finally {
      _sessionValidationInProgress = false;
    }
  }

  @override
  void dispose() {
    _autoUpdateCheckTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _appUpdateService.dispose();
    _imageScan.dispose();
    _themeRevealController.dispose();
    _themeSnapshot?.dispose();
    super.dispose();
  }

  void _handleSessionExpired() {
    FcmService.instance.clearUserSession();
    unawaited(_imageScan.clearAll());
    if (!mounted || _session == null) return;
    final expiredMessage = ApiService().lastSessionExpiredMessage;
    DeepLinkService.clearSession();
    DeepLinkService.navigatorKey.currentState
        ?.popUntil((route) => route.isFirst);
    DeepLinkService.resetNavigator();
    setState(() {
      _sessionGeneration++;
      _session = null;
      _sessionNotice = expiredMessage;
    });
  }

  void _initRepositories() {
    _orderRepository = OrderRepository(db: _database);
    _productRepository = ProductRepository(_database);
    _customerRepository = CustomerRepository(db: _database);
    _authRepository = AuthRepository();
  }

  Future<void> _loadSession() async {
    setState(() {
      _session = ApiService().currentUser;
      _isLoading = false;
    });
  }

  Future<void> _saveSession(Map<String, dynamic> session) async {
    unawaited(_imageScan.clearAll());
    if (mounted) {
      DeepLinkService.resetNavigator();
      setState(() {
        _sessionGeneration++;
        _session = session;
        _sessionNotice = null;
      });
    }
  }

  void updateSession(Map<String, dynamic> session) {
    if (mounted) {
      setState(() => _session = Map<String, dynamic>.from(session));
    }
  }

  Future<void> _logout() async {
    FcmService.instance.clearUserSession();
    unawaited(_imageScan.clearAll());
    if (mounted) {
      DeepLinkService.clearSession();
      DeepLinkService.navigatorKey.currentState
          ?.popUntil((route) => route.isFirst);
      DeepLinkService.resetNavigator();
      setState(() {
        _sessionGeneration++;
        _session = null;
        _sessionNotice = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const MaterialApp(
        home: Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Stack(
        fit: StackFit.expand,
        children: [
          MultiProvider(
            key: ValueKey(_sessionGeneration),
            providers: [
              Provider<AppDatabase>.value(value: _database),
              ProxyProvider<AppDatabase, LocalRepository>(
                update: (_, db, __) => LocalRepository(db),
              ),
              ChangeNotifierProvider(create: (_) {
                final authProvider = AuthProvider(_authRepository);
                final user = ApiService().currentUser;
                if (user != null) {
                  authProvider.updateUser(User.fromJson(user));
                }
                return authProvider;
              }),
              ChangeNotifierProvider(create: (_) => CurrencyProvider()),
              ChangeNotifierProvider(
                  create: (_) => OrdersProvider(_orderRepository)),
              ChangeNotifierProvider(
                  create: (_) => OrderDetailProvider(_orderRepository)),
              ChangeNotifierProvider(
                  create: (_) => ProductsProvider(_productRepository)),
              ChangeNotifierProvider(
                  create: (_) => CustomerProvider(_customerRepository)),
              ChangeNotifierProvider(
                  create: (_) =>
                      NotificationProvider(NotificationRepository())),
              ChangeNotifierProvider<AppUpdateService>.value(
                  value: _appUpdateService),
              ChangeNotifierProvider<ImageScanProvider>.value(
                  value: _imageScan),
              ChangeNotifierProxyProvider<LocalRepository, DraftsProvider>(
                create: (context) =>
                    DraftsProvider(context.read<LocalRepository>()),
                update: (context, localRepo, previous) =>
                    previous ?? DraftsProvider(localRepo),
              ),
            ],
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    key: _appBoundaryKey,
                    child: ToastificationWrapper(
                      config: AppToast.config,
                      child: MaterialApp(
                        navigatorKey: DeepLinkService.navigatorKey,
                        title: 'Orca Order',
                        debugShowCheckedModeBanner: false,
                        builder: (context, child) {
                          final theme = Theme.of(context);
                          final statusBarColor =
                              theme.appBarTheme.backgroundColor ??
                                  theme.colorScheme.primary;
                          final isDark = theme.brightness == Brightness.dark;
                          return ToastificationConfigProvider(
                            config: AppToast.config,
                            child: AnnotatedRegion<SystemUiOverlayStyle>(
                              value: SystemUiOverlayStyle(
                                statusBarColor: statusBarColor,
                                statusBarIconBrightness: Brightness.light,
                                statusBarBrightness:
                                    isDark ? Brightness.dark : Brightness.light,
                                systemNavigationBarColor:
                                    theme.colorScheme.surface,
                                systemNavigationBarIconBrightness:
                                    isDark ? Brightness.light : Brightness.dark,
                              ),
                              child: SafeArea(
                                bottom: true,
                                child: child ?? const SizedBox.shrink(),
                              ),
                            ),
                          );
                        },
                        theme: AppTheme.lightTheme,
                        darkTheme: AppTheme.darkTheme,
                        themeMode: _themeMode,
                        localizationsDelegates: const [
                          GlobalMaterialLocalizations.delegate,
                          GlobalWidgetsLocalizations.delegate,
                          GlobalCupertinoLocalizations.delegate,
                        ],
                        supportedLocales: const [
                          Locale('ar'),
                          Locale('en'),
                        ],
                        locale: const Locale('ar'),
                        home: _session == null
                            ? LoginPage(
                                onLoginSuccess: _saveSession,
                                initialNotice: _sessionNotice,
                              )
                            : _mustChangePassword(_session!)
                                ? ForcePasswordChangeScreen(onComplete: _logout)
                                : HomePage(
                                    session: _session!,
                                    onLogout: _logout,
                                    tutorialGate: _updateCheckSettled.future,
                                  ),
                      ),
                    ),
                  ),
                  if (_themeSnapshot != null)
                    _buildThemeRevealOverlay(_themeSnapshot!),
                ],
              ),
            ),
          ),
          MediaQuery.fromView(
            view: View.of(context),
            child: Builder(
              builder: (context) {
                final dark = _themeMode == ThemeMode.dark ||
                    (_themeMode == ThemeMode.system &&
                        MediaQuery.platformBrightnessOf(context) ==
                            Brightness.dark);
                return Theme(
                  data: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
                  child: Localizations(
                    locale: const Locale('ar'),
                    delegates: const [
                      GlobalMaterialLocalizations.delegate,
                      GlobalWidgetsLocalizations.delegate,
                      GlobalCupertinoLocalizations.delegate,
                    ],
                    child: ToastificationConfigProvider(
                      config: AppToast.config,
                      child: Overlay(key: AppToast.overlayKey),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  bool _mustChangePassword(Map<String, dynamic> session) {
    final value = session['must_change_password'];
    return value == true ||
        value == 1 ||
        const {'1', 'true', 'yes'}.contains(value?.toString().toLowerCase());
  }
}

class _ThemeRevealClipper extends CustomClipper<Path> {
  const _ThemeRevealClipper({required this.origin, required this.progress});

  final Offset origin;
  final double progress;

  @override
  Path getClip(Size size) {
    final corners = [
      Offset.zero,
      Offset(size.width, 0),
      Offset(0, size.height),
      size.bottomRight(Offset.zero),
    ];
    final maxRadius = corners
        .map((corner) => (corner - origin).distance)
        .reduce((a, b) => a > b ? a : b);
    return Path.combine(
      PathOperation.difference,
      Path()..addRect(Offset.zero & size),
      Path()
        ..addOval(
            Rect.fromCircle(center: origin, radius: maxRadius * progress)),
    );
  }

  @override
  bool shouldReclip(covariant _ThemeRevealClipper oldClipper) =>
      oldClipper.origin != origin || oldClipper.progress != progress;
}
