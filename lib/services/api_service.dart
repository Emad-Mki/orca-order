import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../app_config.dart';
import '../utils/permissions.dart';
import 'invoice_template_store.dart';
import 'inventory_snapshot_store.dart';
import 'sham_cash_service.dart';
import 'currency_service.dart';
import 'vouchers_api.dart';
import 'audit_log_storage.dart';

class ApiException implements Exception {
  final String code;
  final String message;
  final bool retryable;
  final String? requestId;
  final bool transportFailure;
  final Map<String, dynamic>? details;

  const ApiException({
    required this.code,
    required this.message,
    this.retryable = false,
    this.requestId,
    this.transportFailure = false,
    this.details,
  });

  @override
  String toString() => message;
}

class CurrencyApiService {
  CurrencyApiService(this._apiService);

  final ApiService _apiService;

  Future<Map<String, dynamic>> getSettings() =>
      _apiService.post({'action': 'currency_settings_get'});

  Future<Map<String, dynamic>> updateSettings(
    Map<String, dynamic> settings,
  ) =>
      _apiService.post({
        'action': 'currency_settings_update',
        ...settings,
      });

  Future<List<ExchangeRate>> getRateHistory() async {
    final response =
        await _apiService.post({'action': 'exchange_rate_history'});
    final rows = response['rates'];
    if (rows is! List) {
      throw const ApiException(
        code: 'INVALID_RESPONSE',
        message: 'استجابة سجل أسعار الصرف غير صالحة',
      );
    }
    return rows
        .whereType<Map>()
        .map((row) => ExchangeRate.fromJson(Map<String, dynamic>.from(row)))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> getExchangeRate() =>
      _apiService.post({'action': 'getExchangeRate'});

  Future<Map<String, dynamic>> setExchangeRate({
    required double rate,
    String note = '',
    bool confirmLargeChange = false,
  }) =>
      _apiService.post({
        'action': 'setExchangeRate',
        'rate': rate,
        'note': note,
        'confirm_large_change': confirmLargeChange,
      });

  Future<Map<String, dynamic>> getAnalytics({
    String? fromDate,
    String? toDate,
    String group = 'day',
  }) =>
      _apiService.post({
        'action': 'getAnalytics',
        if (fromDate != null) 'from_date': fromDate,
        if (toDate != null) 'to_date': toDate,
        'group': group,
      });
}

class _TimedProductResponse {
  final Map<String, dynamic> response;
  final DateTime cachedAt;

  const _TimedProductResponse(this.response, this.cachedAt);
}

const _actionAliases = <String, String>{
  'getProducts': 'product_list',
  'products': 'product_list',
  'search_products': 'product_search',
  'searchProducts': 'product_search',
  'getProductCategories': 'product_categories',
  'get_product_categories': 'product_categories',
  'getOrders': 'order_list',
  'getOrderDetails': 'order_details',
  'createOrder': 'create_order',
  'updateOrderStatus': 'order_status_update',
  'update_order_status': 'order_status_update',
  'price_order': 'order_price',
  'updateOrderPricing': 'order_price',
  'cancel_order': 'order_cancel',
  'cancelOrder': 'order_cancel',
  'deleteOrder': 'order_delete',
  'delete_order': 'order_delete',
  'getCustomers': 'customer_list',
  'add_customer': 'customer_create',
  'createCustomer': 'customer_create',
  'update_customer': 'customer_update',
  'updateCustomer': 'customer_update',
  'getCustomerStatement': 'customer_statement',
  'get_customer_statement': 'customer_statement',
  'getPayments': 'payment_list',
  'record_payment': 'recordPayment',
  'add_payment': 'recordPayment',
  'addPayment': 'recordPayment',
  'getInventoryMovements': 'inventory_movements',
  'getShipments': 'shipment_list',
  'updateShipmentStatus': 'shipment_status_update',
  'shipment': 'shipment_save',
  'createLowStockRequest': 'low_stock_create',
  'getLowStockRequests': 'low_stock_list',
  'getNotifications': 'notification_list',
  'markNotificationRead': 'notification_read',
  'markNotificationAsRead': 'notification_read',
  'sendNotification': 'notification_send',
  'syncFromDrive': 'sync_drive',
  'updateConfig': 'config_update',
  'getReports': 'reports',
  'getDashboardStats': 'dashboard_stats',
  'getBestSellers': 'best_sellers',
  'getNewProducts': 'new_products',
  'change_password': 'user_update',
};

/// فئة مساعدة لإدارة عمليات المنتجات في API
class ProductApiService {
  static const Duration _dashboardResponseCacheDuration = Duration(seconds: 30);

  final ApiService _apiService;
  final Map<String, Future<Map<String, dynamic>>> _requests = {};
  final Map<String, _TimedProductResponse> _responseCache = {};
  final Map<String, DateTime> _lastManualRefreshByResource = {};
  final Map<String, DateTime> _lastRefreshNoticeByAccount = {};
  final Map<String, bool> _throttledResources = {};

  ProductApiService(this._apiService);

  void clearCachedResponses() {
    _responseCache.clear();
    _lastManualRefreshByResource.clear();
    _lastRefreshNoticeByAccount.clear();
    _throttledResources.clear();
  }

  bool shouldShowRefreshThrottleNotice() {
    final accountKey =
        '${_apiService.currentUser?['user_id'] ?? ''}:${_apiService.token ?? ''}';
    final lastNotice = _lastRefreshNoticeByAccount[accountKey];
    if (lastNotice != null &&
        DateTime.now().difference(lastNotice) <
            ApiService.minimumManualRefreshInterval) {
      return false;
    }
    _lastRefreshNoticeByAccount[accountKey] = DateTime.now();
    return true;
  }

  bool wasRefreshThrottled(String resource) =>
      _throttledResources[_scopedRequestKey(resource)] ?? false;

  Duration refreshRemaining(String resource) {
    final lastRefresh =
        _lastManualRefreshByResource[_scopedRequestKey(resource)];
    if (lastRefresh == null) return Duration.zero;
    final remaining = ApiService.minimumManualRefreshInterval -
        DateTime.now().difference(lastRefresh);
    return remaining.isNegative ? Duration.zero : remaining;
  }

  String _scopedRequestKey(String resource) =>
      '$resource:${_apiService.currentUser?['user_id'] ?? ''}:${_apiService.token ?? ''}';

  Future<Map<String, dynamic>> _singleFlight(
    String key,
    Future<Map<String, dynamic>> Function() request,
  ) {
    final activeRequest = _requests[key];
    if (activeRequest != null) return activeRequest;

    final nextRequest = request();
    _requests[key] = nextRequest;
    return nextRequest.whenComplete(() {
      if (identical(_requests[key], nextRequest)) _requests.remove(key);
    });
  }

  /// جلب المنتجات مع دعم الكاش
  Future<Map<String, dynamic>> getProducts({bool forceRefresh = false}) async {
    return _singleFlight(
      _scopedRequestKey('products'),
      () => _apiService.post(
        {'action': 'getProducts'},
        forceRefresh: forceRefresh,
      ),
    );
  }

  Future<Map<String, dynamic>> getNewProducts({
    bool forceRefresh = false,
  }) {
    return _cachedDashboardRequest(
      'new_products',
      'getNewProducts',
      forceRefresh: forceRefresh,
    );
  }

  Future<Map<String, dynamic>> getBestSellers({
    bool forceRefresh = false,
  }) {
    return _cachedDashboardRequest(
      'best_sellers',
      'getBestSellers',
      forceRefresh: forceRefresh,
    );
  }

  Future<Map<String, dynamic>> _cachedDashboardRequest(
    String resource,
    String action, {
    required bool forceRefresh,
  }) {
    final key = _scopedRequestKey(resource);
    final requestToken = _apiService.token;
    final activeRequest = _requests[key];
    if (activeRequest != null) return activeRequest;

    final cached = _responseCache[key];
    if (forceRefresh && refreshRemaining(resource) > Duration.zero) {
      _throttledResources[key] = true;
      if (cached != null) {
        return Future<Map<String, dynamic>>.value(cached.response);
      }
      throw const ApiException(
        code: 'REFRESH_THROTTLED',
        message: 'يرجى الانتظار قليلًا قبل التحديث مجددًا',
      );
    }

    if (forceRefresh) {
      _lastManualRefreshByResource[key] = DateTime.now();
    }
    _throttledResources[key] = false;

    if (!forceRefresh &&
        cached != null &&
        DateTime.now().difference(cached.cachedAt) <
            _dashboardResponseCacheDuration) {
      return Future<Map<String, dynamic>>.value(cached.response);
    }

    return _singleFlight(
      key,
      () async {
        final response = await _apiService.post({'action': action});
        if (_apiService.token == requestToken) {
          _responseCache[key] = _TimedProductResponse(response, DateTime.now());
        }
        return response;
      },
    );
  }

  /// البحث عن منتجات
  Future<Map<String, dynamic>> searchProducts(String query) async {
    return _apiService.post({
      'action': 'search_products',
      'query': query,
    });
  }

  /// جلب تصنيفات المنتجات
  Future<Map<String, dynamic>> getProductCategories() async {
    return _apiService.post({'action': 'get_product_categories'});
  }

  Future<Map<String, dynamic>> createProduct(
      Map<String, dynamic> product) async {
    return _apiService.post({'action': 'product_create', ...product});
  }

  Future<Map<String, dynamic>> updateProduct(
      Map<String, dynamic> product) async {
    return _apiService.post({'action': 'product_update', ...product});
  }

  Future<Map<String, dynamic>> updateProductLocation({
    required String code,
    required String shelfLocation,
  }) async {
    return _apiService.post({
      'action': 'product_location_update',
      'code': code,
      'shelf_location': shelfLocation,
    });
  }

  Future<Map<String, dynamic>> updateProductLocations({
    required String requestId,
    required List<Map<String, dynamic>> items,
  }) async {
    return _apiService.post({
      'action': 'product_locations_update',
      'client_request_id': requestId,
      'items': items,
    });
  }

  Future<Map<String, dynamic>> updateProductPrice({
    required String code,
    required double price,
    String? currency,
    double? wholesalePrice,
    double? quantityPrice,
    double? quantityThreshold,
    String? quantityUnit,
    bool clearWholesalePrice = false,
    bool clearQuantityPricing = false,
  }) async {
    final response = await _apiService.post({
      'action': 'product_price_update',
      'code': code,
      'display_price': price,
      if (currency != null) 'currency': currency,
      if (wholesalePrice != null) 'wholesale_price': wholesalePrice,
      if (clearWholesalePrice) 'wholesale_price': '',
      if (quantityPrice != null) 'quantity_price': quantityPrice,
      if (quantityThreshold != null) 'quantity_threshold': quantityThreshold,
      if (quantityUnit != null) 'quantity_unit': quantityUnit,
      if (clearQuantityPricing) ...{
        'quantity_price': '',
        'quantity_threshold': '',
        'quantity_unit': '',
      },
    });
    if (response['ok'] == true || response['success'] == true) {
      clearCachedResponses();
    }
    return response;
  }
}

/// فئة مساعدة لإدارة عمليات الطلبات في API
class OrderApiService {
  final ApiService _apiService;

  OrderApiService(this._apiService);

  /// جلب قائمة الطلبات
  Future<Map<String, dynamic>> getOrders(
      {String? customerId, String? status}) async {
    final params = {'action': 'getOrders'};
    if (customerId != null) params['customer_id'] = customerId;
    if (status != null) params['status'] = status;
    return _apiService.post(params);
  }

  /// جلب تفاصيل الطلب
  Future<Map<String, dynamic>> getOrderDetails(String orderId) async {
    return _apiService.post({
      'action': 'order_details',
      'order_id': orderId,
    });
  }

  // The server stores read state on the order itself, shared by staff.
  Future<Map<String, dynamic>> markOrderAsRead(String orderId) =>
      _apiService.post({
        'action': 'markOrderAsRead',
        'order_id': orderId,
      }, useCache: false);

  /// إنشاء طلب جديد
  Future<Map<String, dynamic>> createOrder(
      Map<String, dynamic> orderData) async {
    return _apiService.post({
      'action': 'create_order',
      ...orderData,
    });
  }

  Future<Map<String, dynamic>> findOrderByClientRequestId(
      String clientRequestId) async {
    return _apiService.post({
      'action': 'get_order_by_client_request_id',
      'client_request_id': clientRequestId,
    }, useCache: false);
  }

  /// تحديث حالة الطلب
  Future<Map<String, dynamic>> updateOrderStatus(String orderId, String status,
      {String? reason,
      String? creditOverrideReason,
      bool proxyForCustomer = false}) async {
    return _apiService.post({
      'action': 'update_order_status',
      'order_id': orderId,
      'status': status,
      if (reason != null) 'reason': reason,
      if (creditOverrideReason != null)
        'credit_override_reason': creditOverrideReason,
      if (proxyForCustomer) 'proxy_for_customer': true,
    });
  }

  Future<Map<String, dynamic>> deliverOrder(String orderId) async {
    return _apiService.post({
      'action': 'deliver_order',
      'order_id': orderId,
    });
  }

  Future<Map<String, dynamic>> editOrder({
    required String orderId,
    required String note,
    required List<Map<String, dynamic>> items,
    String? lastUpdatedAt,
  }) async {
    return _apiService.post({
      'action': 'edit_order',
      'order_id': orderId,
      'note': note,
      'items': items,
      if (lastUpdatedAt != null) 'last_updated_at': lastUpdatedAt,
    });
  }

  Future<Map<String, dynamic>> confirmWarehousePrep({
    required String orderId,
    required List<Map<String, dynamic>> items,
    required String warehouseNote,
  }) async {
    return _apiService.post({
      'action': 'confirmWarehousePrep',
      'order_id': orderId,
      'items': items,
      'warehouse_note': warehouseNote,
    });
  }

  /// حفظ تسعير الطلب
  Future<Map<String, dynamic>> saveOrderPricing({
    required String orderId,
    required List<Map<String, dynamic>> items,
    double? subtotal,
    double? total,
    String? discountInput,
    String? discountReason,
    String? notes,
    bool submitForCustomer = false,
    Map<String, dynamic>? extraParams,
  }) async {
    final payload = {
      'action': 'price_order',
      'order_id': orderId,
      'items': items,
      'subtotal': subtotal,
      'total': total,
      if (discountInput != null) 'discount_input': discountInput,
      if (discountReason != null) 'discount_reason': discountReason,
      'notes': notes,
      'submitForCustomer': submitForCustomer,
      if (extraParams != null) ...extraParams,
    };
    return _apiService.post(payload);
  }

  Future<Map<String, dynamic>> updateAccountingInvoiceNumber({
    required String orderId,
    required String invoiceNumber,
  }) {
    return _apiService.post({
      'action': 'order_accounting_invoice_update',
      'order_id': orderId,
      'accounting_invoice_no': invoiceNumber,
    });
  }

  /// إلغاء طلب
  Future<Map<String, dynamic>> cancelOrder(String orderId,
      [String? reason]) async {
    final params = {
      'action': 'cancel_order',
      'order_id': orderId,
    };
    if (reason != null) params['reason'] = reason;
    return _apiService.post(params);
  }
}

/// فئة مساعدة لإدارة عمليات العملاء في API
class CustomerApiService {
  final ApiService _apiService;

  CustomerApiService(this._apiService);

  /// جلب بيانات العملاء
  Future<Map<String, dynamic>> getCustomers({
    int? limit,
    int offset = 0,
    String query = '',
    String status = 'all',
  }) async {
    return _apiService.post({
      'action': 'getCustomers',
      if (limit != null) ...{
        'limit': limit,
        'offset': offset,
        'query': query,
        'status': status,
      },
    });
  }

  /// جلب كشف حساب العميل
  Future<Map<String, dynamic>> getCustomerStatement(String customerId) async {
    return _apiService.post({
      'action': 'get_customer_statement',
      'customer_id': customerId,
    });
  }

  /// إضافة عميل جديد
  Future<Map<String, dynamic>> addCustomer(
      Map<String, dynamic> customerData) async {
    return _apiService.post({
      'action': 'add_customer',
      ...customerData,
    });
  }

  /// تحديث بيانات عميل
  Future<Map<String, dynamic>> updateCustomer(
      String customerId, Map<String, dynamic> customerData) async {
    return _apiService.post({
      'action': 'update_customer',
      'customer_id': customerId,
      ...customerData,
    });
  }

  Future<Map<String, dynamic>> getCreditLimitSettings() =>
      _apiService.post({'action': 'credit_limit_settings_get'});

  Future<Map<String, dynamic>> updateCreditLimitSettings({
    required bool enabled,
    required double limitUsd,
    required double marginPercent,
  }) =>
      _apiService.post({
        'action': 'credit_limit_settings_update',
        'enabled': enabled,
        'limit_usd': limitUsd,
        'margin_percent': marginPercent,
      });

  Future<Map<String, dynamic>> getCreditLimitReport() =>
      _apiService.post({'action': 'credit_limit_report'});

  Future<Map<String, dynamic>> getCreditLimitStatus({
    required String customerId,
    String currency = 'USD',
  }) =>
      _apiService.post({
        'action': 'credit_limit_status',
        'customer_id': customerId,
        'currency': currency,
      });
}

/// فئة مساعدة لإدارة عمليات المصادقة في API
class AuthApiService {
  final ApiService _apiService;

  AuthApiService(this._apiService);

  /// تسجيل الدخول
  Future<Map<String, dynamic>> login(String username, String password) async {
    final requestTimer = Stopwatch()..start();
    late final Map<String, dynamic> data;
    try {
      final deviceId = await _apiService._stableDeviceId();
      var attempt = 0;
      while (true) {
        try {
          data = await _apiService.post({
            'action': 'login',
            'username': username,
            'password': password,
            'device_id': deviceId,
            'device_name': _deviceName,
          });
          break;
        } on ApiException catch (error) {
          if (error.code != 'BUSY' || attempt >= 2) rethrow;
          await Future<void>.delayed(
              Duration(milliseconds: 350 * (attempt + 1)));
          attempt++;
        }
      }
    } finally {
      if (kDebugMode) {
        debugPrint('login_api_request_ms=${requestTimer.elapsedMilliseconds}');
      }
    }

    if (data['ok'] == true || data['success'] == true) {
      final rawSession = data['session'];
      if (rawSession is! Map ||
          rawSession['token'] is! String ||
          (rawSession['token'] as String).isEmpty) {
        throw const ApiException(
          code: 'INVALID_RESPONSE',
          message: 'استجابة تسجيل الدخول لا تحتوي على جلسة صالحة',
        );
      }
      final session = await _persistLogin(
        Map<String, dynamic>.from(rawSession),
        username.trim(),
        data['biometric_token']?.toString(),
      );
      data['session'] = session;
      data['user'] = data['user'] ?? session;
    }
    return data;
  }

  String get _deviceName {
    if (Platform.isAndroid) return 'Android';
    if (Platform.isIOS) return 'iOS';
    if (Platform.isWindows) return 'Windows';
    if (Platform.isMacOS) return 'macOS';
    if (Platform.isLinux) return 'Linux';
    return 'unknown';
  }

  Future<Map<String, dynamic>> _persistLogin(
    Map<String, dynamic> rawSession,
    String username,
    String? rotatedBiometricToken,
  ) async {
    final session = Map<String, dynamic>.from(rawSession)
      ..['user_id'] = rawSession['user_id'] ?? rawSession['id']
      ..['id'] = rawSession['id'] ?? rawSession['user_id']
      ..['full_name'] = rawSession['full_name'] ?? rawSession['name']
      ..['name'] = rawSession['name'] ?? rawSession['full_name'];

    // 1. تثبيت الجلسة الأساسية (حالة حرجة)
    await _apiService.setSession(session['token'] as String, session);

    // 2. العمليات التيسيرية (فشلها لا يجب أن يوقف الدخول لكن يتم التعامل معه)
    try {
      await _apiService._secureStorage.write(
        key: 'orca_last_username',
        value: username,
      );
    } catch (e) {
      debugPrint('Warning: Could not save last username: $e');
    }

    if (rotatedBiometricToken != null) {
      try {
        await _writeBiometricCredentials(username, rotatedBiometricToken);
      } catch (e) {
        debugPrint('Warning: Could not update biometric credentials: $e');
        // في حال فشل تحديث البصمة، نفضل مسحها محلياً لتجنب حالة غير متسقة
        try {
          await forgetBiometricData();
        } catch (_) {}
      }
    }
    return session;
  }

  Future<Map<String, dynamic>> loginStatus(String username) async {
    final deviceId = await _apiService._stableDeviceId();
    return _apiService.post({
      'action': 'login_status',
      'username': username.trim(),
      'device_id': deviceId,
    });
  }

  Future<String?> savedLoginUsername() =>
      _apiService._secureStorage.read(key: 'orca_last_username');

  Future<bool> biometricEnabled() async =>
      await _apiService._secureStorage.read(key: 'orca_biometric_enabled') ==
      'true';

  Future<bool> biometricPrompted() async =>
      await _apiService._secureStorage.read(key: 'orca_biometric_prompted') ==
      'true';

  Future<void> markBiometricPrompted() => _apiService._secureStorage.write(
        key: 'orca_biometric_prompted',
        value: 'true',
      );

  Future<String?> biometricUsername() =>
      _apiService._secureStorage.read(key: 'orca_biometric_username');

  Future<void> enableBiometricLogin() async {
    final deviceId = await _apiService._stableDeviceId();
    final response = await _apiService.post({
      'action': 'biometric_credential_register',
      'device_id': deviceId,
      'device_name': _deviceName,
    });
    final token = response['biometric_token'];
    if (token is! String || token.isEmpty) {
      throw const ApiException(
        code: 'INVALID_RESPONSE',
        message: 'تعذر تفعيل الدخول بالبصمة',
      );
    }
    final username = _apiService._currentUser?['username']?.toString() ?? '';
    try {
      // 1. كتابة بيانات الاعتماد المحمية (الخطوة الأكثر عرضة للفشل بسبب القيود الأمنية)
      await _writeBiometricCredentials(username, token);

      // 2. كتابة اسم المستخدم المرتبط
      await _apiService._secureStorage.write(
        key: 'orca_biometric_username',
        value: username,
      );

      // 3. علامة التفعيل (آخر خطوة لضمان عدم اعتماد الحالة قبل اكتمال الحفظ)
      await _apiService._secureStorage.write(
        key: 'orca_biometric_enabled',
        value: 'true',
      );
    } catch (e) {
      debugPrint('Biometric local storage failed: $e');
      // تنظيف الآثار المحلية؛ يُكمل الإبطال الخادمي حتى لو فشل التنظيف
      try {
        await forgetBiometricData();
      } catch (cleanupError) {
        debugPrint('Warning: Local biometric cleanup failed: $cleanupError');
      }
      final revoked = await _revokeRemoteBiometric(deviceId);
      if (e is PlatformException) rethrow;
      throw ApiException(
        code: 'BIOMETRIC_LOCAL_STORAGE_FAILED',
        message: revoked
            ? 'تم تسجيل الاعتماد ولكن تعذر حفظه محلياً: $e'
            : 'تعذر حفظ البصمة محلياً، ولم يُؤكَّد إبطال الاعتماد على الخادم.',
      );
    }
  }

  static const _revokePendingKey = 'orca_biometric_revoke_pending';

  /// يعيد true إذا بقي إبطال اعتماد البصمة على الخادم غير مؤكد.
  Future<bool> biometricRevocationPending() async =>
      await _apiService._secureStorage.read(key: _revokePendingKey) != null;

  /// يحاول إبطال الاعتماد المعلق على الخادم، ويعيد true عند التأكيد.
  Future<bool> retryPendingBiometricRevoke() async {
    final deviceId =
        await _apiService._secureStorage.read(key: _revokePendingKey);
    if (deviceId == null) return true;
    if (_apiService.token == null) return false;
    return _revokeRemoteBiometric(deviceId);
  }

  /// يرسل الإبطال للخادم، ويحفظ علامة الإبطال المعلق عند الفشل.
  /// يعيد true فقط عند تأكيد الإبطال.
  Future<bool> _revokeRemoteBiometric(String deviceId) async {
    try {
      await _apiService.post({
        'action': 'biometric_credential_forget',
        'device_id': deviceId,
      });
      await _apiService._secureStorage.delete(key: _revokePendingKey);
      return true;
    } catch (error) {
      debugPrint('Warning: Could not confirm server-side revocation: $error');
      try {
        await _apiService._secureStorage
            .write(key: _revokePendingKey, value: deviceId);
      } catch (markError) {
        debugPrint('Warning: Could not persist pending revocation: $markError');
      }
      return false;
    }
  }

  Future<Map<String, dynamic>> biometricLogin() async {
    Map<String, dynamic>? stored;
    try {
      stored = await _readBiometricCredentials();
    } on PlatformException {
      await forgetBiometricData();
    } on FormatException {
      await forgetBiometricData();
    }
    if (stored == null) {
      await forgetBiometricData();
      throw const ApiException(
        code: 'BIOMETRIC_DATA_UNAVAILABLE',
        message: 'تعذر قراءة بيانات الدخول المحفوظة؛ استخدم كلمة المرور',
      );
    }
    final deviceId = await _apiService._stableDeviceId();
    late final Map<String, dynamic> response;
    var attempt = 0;
    while (true) {
      try {
        response = await _apiService.post({
          'action': 'biometric_login',
          'biometric_token': stored['token'],
          'device_id': deviceId,
          'device_name': _deviceName,
        });
        break;
      } on ApiException catch (error) {
        if (error.code == 'BUSY' && attempt < 2) {
          await Future<void>.delayed(
            Duration(milliseconds: 350 * (attempt + 1)),
          );
          attempt++;
          continue;
        }
        if (error.code == 'SESSION_REVOKED' ||
            error.code == 'BAD_CREDENTIALS') {
          await forgetBiometricData();
        }
        rethrow;
      }
    }
    final rawSession = response['session'];
    if (rawSession is! Map ||
        rawSession['token'] is! String ||
        (rawSession['token'] as String).isEmpty) {
      throw const ApiException(
        code: 'INVALID_RESPONSE',
        message: 'استجابة الدخول بالبصمة غير صالحة',
      );
    }
    final session = await _persistLogin(
      Map<String, dynamic>.from(rawSession),
      stored['username']?.toString() ?? '',
      response['biometric_token']?.toString(),
    );
    response['session'] = session;
    response['user'] = session;
    return response;
  }

  Future<Map<String, dynamic>?> _readBiometricCredentials() async {
    final value =
        await _biometricStorage.read(key: 'orca_biometric_credentials');
    if (value == null) return null;
    final decoded = jsonDecode(value);
    if (decoded is! Map ||
        decoded['token'] is! String ||
        decoded['username'] is! String) {
      throw const FormatException('Stored biometric credentials are invalid');
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<void> _writeBiometricCredentials(
    String username,
    String token,
  ) async {
    await _biometricStorage.write(
      key: 'orca_biometric_credentials',
      value: jsonEncode({'username': username, 'token': token}),
    );
  }

  Future<void> forgetBiometricData() async {
    try {
      await _biometricStorage.deleteAll();
    } on PlatformException {
      // The biometric-protected key may already have been invalidated.
    }
    await _apiService._secureStorage.delete(key: 'orca_biometric_enabled');
    await _apiService._secureStorage.delete(key: 'orca_biometric_username');
    await _apiService._secureStorage.delete(key: 'orca_biometric_prompted');
  }

  /// يعيد true عند تأكيد الإبطال على الخادم، ويمسح الآثار المحلية دائمًا.
  Future<bool> forgetBiometricCredential() async {
    final deviceId = await _apiService._stableDeviceId();
    var revoked = false;
    if (_apiService.token != null) {
      revoked = await _revokeRemoteBiometric(deviceId);
    } else {
      await _apiService._secureStorage
          .write(key: _revokePendingKey, value: deviceId);
    }
    await forgetBiometricData();
    return revoked;
  }

  static const FlutterSecureStorage _biometricStorage = FlutterSecureStorage(
    aOptions: AndroidOptions.biometric(
      enforceBiometrics: true,
      requireBiometricsPerOperation: true,
      biometricPromptTitle: 'تأكيد الدخول بالبصمة',
    ),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked,
      accessControlFlags: [AccessControlFlag.biometryCurrentSet],
    ),
  );

  /// تسجيل الخروج
  Future<Map<String, dynamic>> logout({
    String? deviceId,
    bool keepBiometrics = false,
  }) async {
    final biometricDeviceId = await _apiService._stableDeviceId();
    if (_apiService.token != null && !keepBiometrics) {
      try {
        await _apiService.post({
          'action': 'biometric_credential_forget',
          'device_id': biometricDeviceId,
        });
      } catch (error) {
        debugPrint(
            'Warning: Biometric revocation failed during logout: $error');
      }
    }
    try {
      if (_apiService.token != null) {
        await _apiService.post({
          'action': 'logout',
          if (deviceId != null) 'device_id': deviceId,
        });
      }
    } catch (error) {
      debugPrint('Warning: Server-side logout failed: $error');
    }

    await _apiService.setSession(null);
    if (!keepBiometrics) await forgetBiometricData();
    await ApiService._cacheManager.emptyCache();
    return {'success': true};
  }

  /// مسح الكاش المحلي للبيانات الحساسة
  Future<void> clearLocalCache() async {
    await ApiService._cacheManager.emptyCache();
  }

  /// تغيير كلمة المرور
  Future<Map<String, dynamic>> changePassword(
      String oldPassword, String newPassword) async {
    return _apiService.post({
      'action': 'change_password',
      'old_password': oldPassword,
      'new_password': newPassword,
    });
  }

  /// التحقق من صلاحية الجلسة
  Future<Map<String, dynamic>> validateSession() async {
    return _apiService.post({'action': 'validate_session'});
  }
}

/// فئة مساعدة لإدارة العمليات الإدارية في API
class AdminApiService {
  final ApiService _apiService;

  AdminApiService(this._apiService);

  Future<Map<String, dynamic>> getSecuritySessions() =>
      _apiService.post({'action': 'security_sessions_list'}, useCache: false);

  Future<Map<String, dynamic>> getSecurityEvents() =>
      _apiService.post({'action': 'security_events_list'}, useCache: false);

  Future<Map<String, dynamic>> markSecurityEventsRead(List<String> eventIds) =>
      _apiService.post({
        'action': 'security_events_mark_read',
        'event_ids': eventIds,
      });

  Future<Map<String, dynamic>> unlockUser(String userId) => _apiService.post({
        'action': 'security_unlock_user',
        'user_id': userId,
      });

  Future<Map<String, dynamic>> revokeSession(String sessionHash) =>
      _apiService.post({
        'action': 'security_revoke_session',
        'session_id': sessionHash,
      });

  /// جلب سجل التدقيق مع الفلاتر والصفحات
  Future<Map<String, dynamic>> getAuditLogs({
    int page = 1,
    int pageSize = 30,
    String? dateFrom,
    String? dateTo,
    String? userId,
    String? role,
    String? module,
    String? actionType,
    String? status,
    String? search,
    bool sensitiveOnly = false,
  }) async {
    return _apiService.post(
      {
        'action': 'getAuditLogs',
        'page': page,
        'page_size': pageSize,
        if (dateFrom != null) 'date_from': dateFrom,
        if (dateTo != null) 'date_to': dateTo,
        if (userId != null) 'user_id': userId,
        if (role != null) 'role': role,
        if (module != null) 'module': module,
        if (actionType != null) 'action_type': actionType,
        if (status != null) 'status': status,
        if (search != null && search.isNotEmpty) 'search': search,
        if (sensitiveOnly) 'sensitive_only': true,
      },
      useCache: false,
    );
  }

  /// تصدير السجل المفلتر (حتى الحد الأقصى من الخادم) دون صفحات
  Future<Map<String, dynamic>> exportAuditLogs({
    String? dateFrom,
    String? dateTo,
    String? userId,
    String? role,
    String? module,
    String? actionType,
    String? status,
    String? search,
    bool sensitiveOnly = false,
  }) async {
    return _apiService.post(
      {
        'action': 'exportAuditLogs',
        if (dateFrom != null) 'date_from': dateFrom,
        if (dateTo != null) 'date_to': dateTo,
        if (userId != null) 'user_id': userId,
        if (role != null) 'role': role,
        if (module != null) 'module': module,
        if (actionType != null) 'action_type': actionType,
        if (status != null) 'status': status,
        if (search != null && search.isNotEmpty) 'search': search,
        if (sensitiveOnly) 'sensitive_only': true,
      },
      useCache: false,
    );
  }

  /// سجل التغييرات لكيان واحد (طلب، فاتورة، ...)
  Future<Map<String, dynamic>> getEntityAuditHistory({
    required String entity,
    required String entityId,
  }) async {
    return _apiService.post(
      {
        'action': 'getEntityAuditHistory',
        'entity': entity,
        'entity_id': entityId
      },
      useCache: false,
    );
  }

  /// التحقق من سلامة سلسلة السجل (المدير العام فقط)
  Future<Map<String, dynamic>> verifyAuditIntegrity() async {
    return _apiService
        .post({'action': 'verifyAuditIntegrity'}, useCache: false);
  }

  /// تنفيذ نسخة احتياطية
  Future<Map<String, dynamic>> backupData() async {
    return _apiService.post({'action': 'backupData'});
  }

  /// صفحة المخزون (50 مادة لكل صفحة) مع البحث والفلاتر والترتيب
  Future<Map<String, dynamic>> getStockPage({
    int page = 1,
    int pageSize = 50,
    String filter = 'all',
    String sort = 'name',
    String? query,
    String? group,
  }) async {
    return _apiService.post(
      {
        'action': 'getStockPage',
        'page': page,
        'page_size': pageSize,
        'filter': filter,
        'sort': sort,
        if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
        if (group != null && group.trim().isNotEmpty) 'group': group.trim(),
      },
      useCache: false,
    );
  }

  /// فحص تكرار مادة مرشحة (رمز/اسم) قبل الإضافة
  Future<Map<String, dynamic>> checkStockDuplicateCandidate({
    String? code,
    String? name,
  }) async {
    return _apiService.post(
      {
        'action': 'checkStockDuplicates',
        'mode': 'candidate',
        if (code != null) 'code': code,
        if (name != null) 'name': name,
      },
      useCache: false,
    );
  }

  /// فحص شامل للتكرارات الحالية (للمدير فقط)
  Future<Map<String, dynamic>> scanStockDuplicates() async {
    return _apiService.post(
      {'action': 'checkStockDuplicates', 'mode': 'scan'},
      useCache: false,
    );
  }

  /// تعديل حد إعادة الطلب لمادة (للمدير فقط)
  Future<Map<String, dynamic>> updateProductMinimum({
    required String code,
    required double minimumStock,
  }) async {
    return _apiService.post(
      {
        'action': 'product_minimum_update',
        'code': code,
        'minimum_stock': minimumStock,
      },
      useCache: false,
    );
  }

  /// إرسال دفعة تعديل مخزون واحدة (ذرّية على الخادم)
  Future<Map<String, dynamic>> updateStockBatch({
    required String requestId,
    required List<Map<String, dynamic>> items,
    String conflictPolicy = 'abort',
    String note = '',
    bool allowNegative = false,
  }) async {
    return _apiService.post(
      {
        'action': 'updateStockBatch',
        'request_id': requestId,
        'items': items,
        'conflict_policy': conflictPolicy,
        'note': note,
        if (allowNegative) 'allow_negative': true,
      },
      useCache: false,
    );
  }

  /// تسجيل جلسة جرد تشمل المواد المطابقة والفروقات دون تعديل المخزون.
  Future<Map<String, dynamic>> createStocktakeSession({
    required String requestId,
    required String note,
    required List<Map<String, dynamic>> items,
  }) async {
    return _apiService.post(
      {
        'action': 'stocktake_session_create',
        'request_id': requestId,
        'note': note,
        'items': items,
      },
      useCache: false,
    );
  }

  /// قائمة دفعات المخزون (المدير يرى الكل، غيره دفعاته فقط)
  Future<Map<String, dynamic>> getStockBatches({
    String status = 'all',
    int page = 1,
    int pageSize = 30,
  }) async {
    return _apiService.post(
      {
        'action': 'getStockBatches',
        'status': status,
        'page': page,
        'page_size': pageSize,
      },
      useCache: false,
    );
  }

  /// اعتماد دفعة معلّقة (المدير فقط)
  Future<Map<String, dynamic>> approveStockBatch({
    required String batchId,
    String decisionNote = '',
    bool allowNegative = false,
  }) async {
    return _apiService.post(
      {
        'action': 'approveStockBatch',
        'batch_id': batchId,
        'decision_note': decisionNote,
        if (allowNegative) 'allow_negative': true,
      },
      useCache: false,
    );
  }

  /// رفض دفعة معلّقة (المدير فقط)
  Future<Map<String, dynamic>> rejectStockBatch({
    required String batchId,
    String decisionNote = '',
  }) async {
    return _apiService.post(
      {
        'action': 'rejectStockBatch',
        'batch_id': batchId,
        'decision_note': decisionNote,
      },
      useCache: false,
    );
  }

  /// التراجع عن آخر دفعة مطبّقة (المدير فقط، ضمن مهلة قصيرة)
  Future<Map<String, dynamic>> undoStockBatch({required String batchId}) async {
    return _apiService.post(
      {
        'action': 'undoStockBatch',
        'batch_id': batchId,
      },
      useCache: false,
    );
  }

  /// سجل حركات مادة واحدة مع القيم السابقة والجديدة عند توفرها
  Future<Map<String, dynamic>> getStockHistory({
    required String code,
    int page = 1,
    int pageSize = 30,
  }) async {
    return _apiService.post(
      {
        'action': 'getStockHistory',
        'code': code,
        'page': page,
        'page_size': pageSize,
      },
      useCache: false,
    );
  }
}

class SalesApiService implements VouchersApi {
  final ApiService _apiService;

  SalesApiService(this._apiService);

  Future<Map<String, dynamic>> getConfiguration() =>
      _apiService.post({'action': 'sales_configuration'});

  Future<List<Map<String, dynamic>>> getCustomers({String query = ''}) async {
    final response = await _apiService.post({
      'action': 'sales_customer_list',
      if (query.trim().isNotEmpty) 'query': query.trim(),
    });
    final rows = response['customers'];
    if (rows is! List) {
      throw const ApiException(
        code: 'INVALID_RESPONSE',
        message: 'استجابة قائمة زبائن المبيعات غير صالحة',
      );
    }
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<Map<String, dynamic>> createCustomer({
    required String fullName,
    String phone = '',
    required String clientRequestId,
  }) =>
      _apiService.post({
        'action': 'sales_customer_create',
        'full_name': fullName,
        'phone': phone,
        'client_request_id': clientRequestId,
      });

  Future<Map<String, dynamic>> getSettings() =>
      _apiService.post({'action': 'sales_settings_get'});

  Future<Map<String, dynamic>> saveSettings(
    Map<String, dynamic> settings,
  ) =>
      _apiService.post({'action': 'sales_settings_update', ...settings});

  Future<Map<String, dynamic>> createInvoice(
    Map<String, dynamic> invoice,
  ) =>
      _apiService.post({'action': 'sales_invoice_create', ...invoice});

  Future<Map<String, dynamic>> createCustomerReceipt(
    Map<String, dynamic> receipt,
  ) =>
      _apiService.post({'action': 'customer_receipt_create', ...receipt});

  Future<Map<String, dynamic>> createPaymentVoucher(
    Map<String, dynamic> voucher,
  ) =>
      _apiService.post({'action': 'payment_voucher_create', ...voucher});

  /// قائمة السندات الموحدة (قبض ودفع) مع فلاتر وصفحات وملخص
  @override
  Future<Map<String, dynamic>> getVouchers({
    int page = 1,
    int pageSize = 30,
    Map<String, dynamic> filters = const {},
  }) =>
      _apiService.post({
        'action': 'voucher_list',
        'page': page,
        'page_size': pageSize,
        ...filters,
      });

  /// ملخص السندات للفلاتر المحددة (بدون صفحات)
  Future<Map<String, dynamic>> getVoucherSummary({
    Map<String, dynamic> filters = const {},
  }) =>
      _apiService.post({'action': 'voucher_summary', ...filters});

  @override
  Future<Map<String, dynamic>> getVoucherById(String paymentId) =>
      _apiService.post({
        'action': 'voucher_get_by_id',
        'payment_id': paymentId,
      }, useCache: false);

  /// إلغاء سند (عكس الحركة) — المدير والمحاسب فقط، والخادم يتحقق من الصلاحية
  @override
  Future<Map<String, dynamic>> reversePayment({
    required String paymentId,
    required String reason,
    required String clientRequestId,
  }) =>
      _apiService.post({
        'action': 'payment_reverse',
        'payment_id': paymentId,
        'reason': reason,
        'client_request_id': clientRequestId,
      });

  Future<Map<String, dynamic>> collectInvoicePayment(
    Map<String, dynamic> collection,
  ) =>
      _apiService.post({'action': 'sales_invoice_collect', ...collection});

  Future<Map<String, dynamic>> allocateReceipt({
    required String receiptId,
    required String invoiceId,
    required double amountUsd,
    required String reason,
    required String clientRequestId,
  }) =>
      _apiService.post({
        'action': 'sales_invoice_allocate',
        'receipt_id': receiptId,
        'invoice_id': invoiceId,
        'amount_usd': amountUsd,
        'reason': reason,
        'client_request_id': clientRequestId,
      });

  Future<Map<String, dynamic>> getCashBoxStatement({
    required String boxName,
    required String currency,
  }) =>
      _apiService.post({
        'action': 'cash_box_statement',
        'box_name': boxName,
        'currency': currency,
      });

  Future<Map<String, dynamic>> getCashBoxBalances() =>
      _apiService.post({'action': 'box_balances'});

  Future<Map<String, dynamic>> setCashBoxOpeningBalance({
    required String boxName,
    required String currency,
    required double amount,
    required String reason,
    double? exchangeRate,
    required String clientRequestId,
    String? expectedSessionToken,
  }) =>
      _apiService.post({
        'action': 'cash_box_opening_balance',
        'box_name': boxName,
        'currency': currency,
        'amount': amount,
        'reason': reason,
        if (exchangeRate != null) 'exchange_rate': exchangeRate,
        'client_request_id': clientRequestId,
      }, expectedSessionToken: expectedSessionToken);

  Future<List<Map<String, dynamic>>> getSalespeople() async {
    final response = await _apiService.post({'action': 'salespeople_list'});
    final rows = response['salespeople'];
    if (rows is! List) {
      throw const ApiException(
        code: 'INVALID_RESPONSE',
        message: 'استجابة قائمة المندوبين غير صالحة',
      );
    }
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<Map<String, dynamic>> voidInvoice({
    required String invoiceId,
    required String reason,
  }) =>
      _apiService.post({
        'action': 'sales_invoice_void',
        'invoice_id': invoiceId,
        'reason': reason,
      });

  Future<Map<String, dynamic>> getSalesReturnSources() =>
      _apiService.post({'action': 'sales_return_sources'});

  Future<Map<String, dynamic>> createSalesReturn({
    required String sourceId,
    required String sourceType,
    required String reason,
    required List<Map<String, dynamic>> items,
    required String clientRequestId,
    String note = '',
  }) =>
      _apiService.post({
        'action': 'sales_return_create',
        'source_id': sourceId,
        'source_type': sourceType,
        'reason': reason,
        'note': note,
        'items': items,
        'client_request_id': clientRequestId,
      });

  Future<Map<String, dynamic>> updateSalesReturn({
    required String returnId,
    required String expectedUpdatedAt,
    required String reason,
    required String note,
    required List<Map<String, dynamic>> items,
  }) =>
      _apiService.post({
        'action': 'sales_return_update',
        'return_id': returnId,
        'expected_updated_at': expectedUpdatedAt,
        'reason': reason,
        'note': note,
        'items': items,
      });

  Future<Map<String, dynamic>> getSalesReturns({String query = ''}) =>
      _apiService.post({
        'action': 'sales_return_list',
        if (query.trim().isNotEmpty) 'query': query.trim(),
      });

  Future<Map<String, dynamic>> approveSalesReturn({
    required String returnId,
    required List<Map<String, dynamic>> allocations,
    required String clientRequestId,
    String reason = '',
  }) =>
      _apiService.post({
        'action': 'sales_return_approve',
        'return_id': returnId,
        'allocations': allocations,
        'client_request_id': clientRequestId,
        'reason': reason,
      });

  Future<Map<String, dynamic>> applySalesReturnCredit({
    required String sourceReturnId,
    required String invoiceId,
    required double amountUsd,
    required String reason,
    required String clientRequestId,
  }) =>
      _apiService.post({
        'action': 'sales_return_credit_apply',
        'source_return_id': sourceReturnId,
        'invoice_id': invoiceId,
        'amount_usd': amountUsd,
        'reason': reason,
        'client_request_id': clientRequestId,
      });

  Future<Map<String, dynamic>> rejectSalesReturn({
    required String returnId,
    required String reason,
  }) =>
      _apiService.post({
        'action': 'sales_return_reject',
        'return_id': returnId,
        'reason': reason,
      });

  Future<Map<String, dynamic>> recordSalesReturnReceipt({
    required String returnItemId,
    required double quantity,
    required String clientRequestId,
    String reason = '',
  }) =>
      _apiService.post({
        'action': 'sales_return_receive',
        'return_item_id': returnItemId,
        'quantity': quantity,
        'client_request_id': clientRequestId,
        'reason': reason,
      });

  Future<Map<String, dynamic>> getInvoices({
    String query = '',
    String? fromDate,
    String? toDate,
    String? paymentMethod,
    String? status,
    String? financialStatus,
    String? customerId,
    String? sellerId,
    bool receiptBalances = false,
    String? invoiceId,
    int? limit,
    int? offset,
  }) =>
      _apiService.post({
        'action': 'sales_invoice_list',
        if (query.trim().isNotEmpty) 'query': query.trim(),
        if (fromDate != null) 'from_date': fromDate,
        if (toDate != null) 'to_date': toDate,
        if (paymentMethod != null) 'payment_method': paymentMethod,
        if (status != null) 'status': status,
        if (financialStatus != null) 'financial_status': financialStatus,
        if (customerId != null) 'customer_id': customerId,
        if (sellerId != null) 'seller_id': sellerId,
        if (receiptBalances) 'receipt_balances': true,
        if (invoiceId != null) 'invoice_id': invoiceId,
        if (limit != null) 'limit': limit,
        if (offset != null) 'offset': offset,
      });

  /// Fetches every page of [getInvoices] and returns the last response with
  /// all invoice rows combined.
  Future<Map<String, dynamic>> getAllInvoices({
    String? status,
    String? customerId,
    bool receiptBalances = false,
  }) async {
    const pageSize = 200;
    final rows = <dynamic>[];
    while (true) {
      final page = await getInvoices(
        status: status,
        customerId: customerId,
        receiptBalances: receiptBalances,
        limit: pageSize,
        offset: rows.length,
      );
      final pageRows = page['invoices'];
      if (pageRows is! List) {
        throw const FormatException('قائمة الفواتير غير صالحة');
      }
      rows.addAll(pageRows);
      if (page['has_more'] != true || pageRows.isEmpty) {
        return {...page, 'invoices': rows, 'has_more': false};
      }
    }
  }

  Future<Map<String, dynamic>> getSummary({
    String? fromDate,
    String? toDate,
    String? sellerId,
    String? customerId,
  }) =>
      _apiService.post({
        'action': 'sales_summary',
        if (fromDate != null) 'from_date': fromDate,
        if (toDate != null) 'to_date': toDate,
        if (sellerId != null) 'seller_id': sellerId,
        if (customerId != null) 'customer_id': customerId,
      });
}

class NotificationApiService {
  final ApiService _apiService;

  NotificationApiService(this._apiService);

  Future<Map<String, dynamic>> previewNotification(
    Map<String, dynamic> data,
  ) async {
    return _apiService.post({
      'action': 'notification_preview',
      ...data,
    }, useCache: false);
  }

  Future<Map<String, dynamic>> getNotifications({
    String? sinceTime,
    int? page,
    int? pageSize,
  }) async {
    return _apiService.post({
      'action': 'notification_list',
      if (sinceTime != null) 'since_time': sinceTime,
      if (page != null) 'page': page,
      if (pageSize != null) 'page_size': pageSize,
    });
  }

  Future<Map<String, dynamic>> markRead(String notificationId) async {
    return _apiService.post({
      'action': 'notification_read',
      'notification_id': notificationId,
    });
  }

  Future<Map<String, dynamic>> markAllRead() async {
    return _apiService.post({'action': 'notification_mark_all_read'});
  }

  Future<Map<String, dynamic>> retry(String notificationId) async {
    return _apiService.post({
      'action': 'notification_retry',
      'notification_id': notificationId,
    });
  }

  Future<Map<String, dynamic>> sendNotification(
      Map<String, dynamic> data) async {
    return _apiService.post({
      'action': 'notification_send',
      ...data,
    });
  }
}

/// خدمة الاتصال مع API
class ApiService {
  static const Duration minimumManualRefreshInterval = Duration(seconds: 15);
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal() {
    _initializeSubServices();
  }

  // خدمات المجال المنفصلة
  late final ProductApiService products;
  late final OrderApiService orders;
  late final CustomerApiService customers;
  late final AuthApiService auth;
  late final AdminApiService admin;
  late final SalesApiService sales;
  late final CurrencyApiService currency;
  late final NotificationApiService notifications;

  String? _sessionToken;
  Map<String, dynamic>? _currentUser;
  InvoiceTemplateStore? _invoiceTemplateStore;
  int _invoiceTemplateGeneration = 0;
  StreamSubscription<List<ConnectivityResult>>? _invoiceConnectivity;
  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage(
    aOptions: AndroidOptions(),
  );
  Future<String>? _deviceIdFuture;
  void Function()? onSessionExpired;
  String? lastSessionExpiredMessage;
  static const Duration _requestTimeout = Duration(seconds: 30);
  static const Duration _loginRequestTimeout = Duration(seconds: 90);

  static const Duration _backupRequestTimeout = Duration(minutes: 5);
  static const Duration _imageScanRequestTimeout = Duration(minutes: 2);
  static const Set<String> _longBackupActions = {
    'backup_create',
    'backup_restore',
    'backup_verify',
  };

  Duration _timeoutForAction(String action) {
    if (action == 'login') return _loginRequestTimeout;
    if (action == 'create_order') return const Duration(seconds: 60);
    if (action == 'diagnoseImages') return _imageScanRequestTimeout;
    if (_longBackupActions.contains(action)) return _backupRequestTimeout;
    return _requestTimeout;
  }

  String get _productsCacheKey {
    final account =
        _currentUser?['user_id'] ?? _currentUser?['customer_id'] ?? 'anonymous';
    final role = _currentUser?['role'] ?? 'anonymous';
    final location =
        _currentUser?['warehouse_id'] ?? _currentUser?['branch_id'] ?? '';
    final environment = AppConfig.environmentName;
    return 'products_${environment}_${account}_${role}_$location.json'
        .replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
  }

  void _initializeSubServices() {
    products = ProductApiService(this);
    orders = OrderApiService(this);
    customers = CustomerApiService(this);
    auth = AuthApiService(this);
    admin = AdminApiService(this);
    sales = SalesApiService(this);
    currency = CurrencyApiService(this);
    notifications = NotificationApiService(this);
  }

  InvoiceTemplateStore get invoiceTemplateStore =>
      _invoiceTemplateStore ??= _makeInvoiceTemplateStore();

  InvoiceTemplateStore _makeInvoiceTemplateStore() {
    final generation = _invoiceTemplateGeneration;
    final token = _sessionToken;
    final user = _currentUser;
    final id = (user?['user_id'] ??
            user?['id'] ??
            user?['customer_id'] ??
            user?['username'])
        ?.toString()
        .trim();
    final identity = id == null || id.isEmpty
        ? 'ephemeral:${DateTime.now().microsecondsSinceEpoch}:$generation'
        : id;
    final scope = jsonEncode([
      AppConfig.environmentName,
      AppConfig.apiUrl,
      identity,
      user?['role']?.toString() ?? '',
    ]);
    bool active() =>
        token != null &&
        token == _sessionToken &&
        generation == _invoiceTemplateGeneration;
    return InvoiceTemplateStore(
      scope: scope,
      isActive: active,
      fetch: () async {
        if (!active()) throw StateError('Invoice template session changed');
        return post({'action': 'invoice_template_get'}, useCache: false);
      },
    );
  }

  void _startInvoiceTemplateRefresh() {
    _invoiceTemplateGeneration++;
    _invoiceTemplateStore = _makeInvoiceTemplateStore();
    if (!_canRefreshInvoiceTemplate) return;
    _invoiceConnectivity ??= Connectivity().onConnectivityChanged.listen(
      (results) {
        if (_canRefreshInvoiceTemplate &&
            results.any((result) => result != ConnectivityResult.none)) {
          _refreshInvoiceTemplate();
        }
      },
      onError: (Object error) => debugPrint(
          'Invoice connectivity monitoring failed: ${error.runtimeType}'),
    );
    _refreshInvoiceTemplate();
  }

  bool get _canRefreshInvoiceTemplate {
    final role =
        PermissionHelper.fromString(_currentUser?['role']?.toString() ?? '');
    return _sessionToken != null &&
        const {
          AppRole.admin,
          AppRole.manager,
          AppRole.accountant,
          AppRole.salesperson,
        }.contains(role);
  }

  void _refreshInvoiceTemplate() {
    unawaited(_invoiceTemplateStore!.refresh().catchError((Object error) {
      debugPrint('Invoice template refresh failed: ${error.runtimeType}');
    }));
  }

  /// تهيئة الجلسة من التخزين المحلي
  Future<void> init() async {
    _sessionToken = null;
    _currentUser = null;
    final prefs = await SharedPreferences.getInstance();
    String? savedSession;
    var secureStorageAvailable = true;
    try {
      savedSession = await _secureStorage.read(key: 'orca_session');
    } on PlatformException catch (error, stack) {
      secureStorageAvailable = false;
      debugPrint(
        'Stored session could not be read (${error.code}); resetting secure storage.\n$stack',
      );
      try {
        await _secureStorage.deleteAll();
      } on PlatformException catch (resetError, resetStack) {
        debugPrint(
          'Secure storage reset failed (${resetError.code}).\n$resetStack',
        );
      }
    }

    if (savedSession != null) {
      try {
        final session = jsonDecode(savedSession);
        if (session is Map<String, dynamic> &&
            session['token'] is String &&
            (session['token'] as String).isNotEmpty &&
            session['user'] is Map<String, dynamic>) {
          _sessionToken = session['token'] as String;
          _currentUser = Map<String, dynamic>.from(session['user'] as Map);
        } else {
          debugPrint('Discarding invalid saved session data.');
          await _secureStorage.delete(key: 'orca_session');
        }
      } on FormatException catch (error) {
        debugPrint('Discarding malformed saved session: ${error.message}');
        await _secureStorage.delete(key: 'orca_session');
      }
    } else if (secureStorageAvailable) {
      final legacyToken = prefs.getString('session_token');
      final legacyUser = prefs.getString('current_user');
      if (legacyToken != null && legacyToken.isNotEmpty && legacyUser != null) {
        try {
          final decodedUser = jsonDecode(legacyUser);
          if (decodedUser is Map<String, dynamic>) {
            _sessionToken = legacyToken;
            _currentUser = Map<String, dynamic>.from(decodedUser);
            await _secureStorage.write(
              key: 'orca_session',
              value: jsonEncode({'token': _sessionToken, 'user': _currentUser}),
            );
          } else {
            debugPrint('Discarding invalid legacy session data.');
          }
        } on FormatException catch (error) {
          debugPrint('Discarding malformed legacy session: ${error.message}');
        }
      }
    }

    await prefs.remove('session_token');
    await prefs.remove('current_user');
    await prefs.remove('saved_pass');
    await prefs.remove('saved_user');
    _startInvoiceTemplateRefresh();
  }

  /// تحديث بيانات الجلسة
  Future<void> setSession(String? token, [Map<String, dynamic>? user]) async {
    if (token != null && token.trim().isEmpty) {
      throw const FormatException('رمز الجلسة غير صالح');
    }

    final previousToken = _sessionToken;
    final previousProductsCacheKey = _productsCacheKey;
    final previousSessionUser =
        Map<String, dynamic>.from(_currentUser ?? const {});
    final previousAuditScope =
        AuditLogStorage.scopeIdentity(_currentUser, previousToken);
    final previousUserId = _currentUser?['user_id']?.toString();
    final previousCustomerId = _currentUser?['customer_id']?.toString();
    final previousRole = _currentUser?['role']?.toString();
    final prefs = await SharedPreferences.getInstance();
    try {
      if (token == null) {
        _sessionToken = null;
        _currentUser = null;
        await _secureStorage.delete(key: 'orca_session');
      } else {
        final sessionUser =
            Map<String, dynamic>.from(user ?? _currentUser ?? {});
        sessionUser['token'] = token;
        await _secureStorage.write(
          key: 'orca_session',
          value: jsonEncode({'token': token, 'user': sessionUser}),
        );
        _sessionToken = token;
        _currentUser = sessionUser;
      }
    } finally {
      if (previousToken != _sessionToken ||
          previousUserId != _currentUser?['user_id']?.toString() ||
          previousCustomerId != _currentUser?['customer_id']?.toString() ||
          previousRole != _currentUser?['role']?.toString()) {
        ShamCashService.changes.value++;
      }
      final currentAuditScope =
          AuditLogStorage.scopeIdentity(_currentUser, _sessionToken);
      if (token == null || previousAuditScope != currentAuditScope) {
        AuditLogStorage.sessionChanges.value++;
        try {
          await AuditLogStorage.purgeSession(previousAuditScope);
        } catch (error) {
          debugPrint('Audit cache cleanup failed: $error');
          throw const ApiException(
            code: 'AUDIT_CACHE_DELETE_FAILED',
            message: 'تعذر حذف بيانات سجل التدقيق المحلية',
          );
        }
      }
    }
    if (previousToken != _sessionToken) products.clearCachedResponses();
    if (previousToken != null &&
        (token == null || _productsCacheKey != previousProductsCacheKey)) {
      await _removeProductsCache(previousProductsCacheKey);
      await InventorySnapshotStore.purgeForSession(
        previousSessionUser,
        environment: AppConfig.environmentName,
      );
    }
    _startInvoiceTemplateRefresh();
    await prefs.remove('session_token');
    await prefs.remove('current_user');
    await prefs.remove('saved_pass');
    await prefs.remove('saved_user');
    final changedIdentity =
        previousUserId != _currentUser?['user_id']?.toString() ||
            previousCustomerId != _currentUser?['customer_id']?.toString();
    if (previousToken != null &&
        (previousToken != token ||
            changedIdentity ||
            previousRole != _currentUser?['role']?.toString() ||
            !ShamCashService.canView)) {
      try {
        await ShamCashService.clear(previousToken);
      } catch (_) {
        throw const ApiException(
          code: 'SHAM_CASH_CACHE_DELETE_FAILED',
          message: 'تعذر حذف نسخة شام كاش المحلية من التخزين الآمن',
        );
      }
    }
    ShamCashService.changes.value++;
  }

  String? get token => _sessionToken;
  Map<String, dynamic>? get currentUser => _currentUser;

  Future<String> _stableDeviceId() {
    return _deviceIdFuture ??= _loadOrCreateDeviceId();
  }

  Future<String> _loadOrCreateDeviceId() async {
    const key = 'orca_device_id';
    final existing = await _secureStorage.read(key: key);
    if (existing != null && existing.length >= 32) return existing;
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    final value = base64Url.encode(bytes).replaceAll('=', '');
    await _secureStorage.write(key: key, value: value);
    return value;
  }

  // Cache manager for product images and data
  static final CacheManager _cacheManager = CacheManager(
    Config(
      'orca_product_cache',
      stalePeriod: const Duration(days: 7),
      maxNrOfCacheObjects: 1000,
      repo: JsonCacheInfoRepository(databaseName: 'orca_product_cache'),
      fileService: HttpFileService(),
    ),
  );

  /// Check if device is online
  Future<bool> isOnline() async {
    try {
      final List<ConnectivityResult> connectivityResult =
          await Connectivity().checkConnectivity();
      return connectivityResult.isNotEmpty &&
          !connectivityResult.contains(ConnectivityResult.none);
    } catch (e) {
      return false;
    }
  }

  static const Duration _productSnapshotMaxAge = Duration(days: 30);
  static const int _productSnapshotMaxBytes = 5 * 1024 * 1024;
  static const int _productSnapshotMaxItems = 50000;

  /// Read the last successful product response for the active account and role.
  Future<({List<Map<String, dynamic>> products, DateTime updatedAt})?>
      getCachedProductsSnapshot() async {
    try {
      final cacheKey = _productsCacheKey;
      final tempDir = await getTemporaryDirectory();
      final cacheFile = File('${tempDir.path}/$cacheKey');
      if (!await cacheFile.exists() ||
          await cacheFile.length() > _productSnapshotMaxBytes) {
        return null;
      }
      final decoded = jsonDecode(await cacheFile.readAsString());
      if (decoded is! Map ||
          decoded['timestamp'] is! String ||
          decoded['products'] is! List) {
        return null;
      }
      final updatedAt = DateTime.tryParse(decoded['timestamp'] as String);
      if (updatedAt == null ||
          DateTime.now().toUtc().difference(updatedAt.toUtc()) >
              _productSnapshotMaxAge) {
        await _removeProductsCache(cacheKey);
        return null;
      }
      final rawProducts = decoded['products'] as List;
      if (rawProducts.length > _productSnapshotMaxItems ||
          rawProducts.any((item) => item is! Map)) {
        await _removeProductsCache(cacheKey);
        return null;
      }
      return (
        products: rawProducts
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList(growable: false),
        updatedAt: updatedAt,
      );
    } catch (e) {
      debugPrint('Product snapshot read failed: ${e.runtimeType}');
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> getCachedProducts() async {
    final snapshot = await getCachedProductsSnapshot();
    return snapshot?.products ?? const [];
  }

  /// Get the last time products were cached
  Future<DateTime?> getLastCacheTimestamp() async {
    return (await getCachedProductsSnapshot())?.updatedAt;
  }

  /// Save products to cache
  Future<void> cacheProducts(List<Map<String, dynamic>> products) async {
    try {
      if (products.length > _productSnapshotMaxItems) {
        throw StateError('Product cache item limit exceeded');
      }
      final tempDir = await getTemporaryDirectory();
      final cacheKey = _productsCacheKey;
      final cacheFile = File('${tempDir.path}/$cacheKey');
      final encoded = jsonEncode({
        'products': products,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      });
      if (utf8.encode(encoded).length > _productSnapshotMaxBytes) {
        await _removeProductsCache(cacheKey);
        throw StateError('Product cache size limit exceeded');
      }
      await cacheFile.writeAsString(encoded);
      await _cacheManager.putFile(cacheKey, await cacheFile.readAsBytes());
    } catch (e) {
      debugPrint('Product snapshot write failed: ${e.runtimeType}');
    }
  }

  Future<void> invalidateCachedProductsSnapshot() async {
    products.clearCachedResponses();
    await _removeProductsCache(_productsCacheKey);
  }

  Future<void> _removeProductsCache(String key) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final cacheFile = File('${tempDir.path}/$key');
      if (await cacheFile.exists()) await cacheFile.delete();
      await _cacheManager.removeFile(key);
    } catch (error) {
      debugPrint('Product snapshot removal failed: ${error.runtimeType}');
    }
  }

  /// إرسال طلب POST إلى API
  Future<Map<String, dynamic>> post(
    Map<String, dynamic> body, {
    bool useCache = true,
    bool forceRefresh = false,
    String? expectedSessionToken,
  }) async {
    final requestedAction = body['action']?.toString();
    if (requestedAction == null || requestedAction.isEmpty) {
      throw const ApiException(
        code: 'INVALID_REQUEST',
        message: 'عملية API مطلوبة',
      );
    }

    final action = _actionAliases[requestedAction] ?? requestedAction;
    final requestTimeout = _timeoutForAction(action);
    final requestBody = Map<String, dynamic>.from(body)..['action'] = action;
    if (AppConfig.appSecret.isNotEmpty) {
      requestBody['application_secret'] = AppConfig.appSecret;
    }
    const publicActions = {'login', 'login_status', 'biometric_login'};
    if (!publicActions.contains(action)) {
      final token = _sessionToken;
      if (expectedSessionToken != null && token != expectedSessionToken) {
        throw const ApiException(
          code: 'SESSION_CHANGED',
          message: 'تغيرت الجلسة أثناء تحميل البيانات',
        );
      }
      if (token == null || token.isEmpty) {
        throw const ApiException(
          code: 'AUTH_REQUIRED',
          message: 'انتهت الجلسة، يرجى تسجيل الدخول مجدداً',
        );
      }
      // مسار انتقالي: يبقى الرمز في الحمولة لأن Apps Script (doPost) لا يقرأ ترويسات HTTP.
      // الهدف لاحقاً نقله إلى ترويسة Authorization بعد تعديل الخادم والعميل معاً.
      requestBody.remove('sessionToken');
      requestBody['token'] = token;
    } else {
      requestBody.remove('token');
      requestBody.remove('sessionToken');
    }

    final String cleanUrl = AppConfig.apiUrl.trim().replaceAll(' ', '');
    if (cleanUrl.isEmpty || cleanUrl.contains('PASTE_')) {
      throw const ApiException(
        code: 'API_NOT_CONFIGURED',
        message: 'إعداد رابط API لهذه البيئة غير مكتمل',
      );
    }

    http.Client? client;
    final requestTimer = Stopwatch()..start();
    var responseBytes = 0;
    try {
      client = http.Client();
      final uri = Uri.parse(cleanUrl);
      final requestStartedAt = DateTime.now();
      if (!uri.hasScheme || !uri.hasAuthority || uri.scheme != 'https') {
        throw const ApiException(
          code: 'API_NOT_CONFIGURED',
          message: 'يجب استخدام رابط API آمن عبر HTTPS',
        );
      }

      final response = await client
          .post(
            uri,
            headers: {
              // text/plain طلب بسيط للمتصفح، فلا يرسل OPTIONS إلى Apps Script.
              'Content-Type':
                  kIsWeb ? 'text/plain; charset=utf-8' : 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode(requestBody),
          )
          .timeout(requestTimeout);
      responseBytes = utf8.encode(response.body).length;

      // التعامل مع إعادة التوجيه في Apps Script (302)
      if (response.statusCode == 302) {
        final location = response.headers['location'];
        if (location != null) {
          final remaining =
              requestTimeout - DateTime.now().difference(requestStartedAt);
          if (remaining <= Duration.zero) {
            throw TimeoutException('API request timed out');
          }
          final redirectedResponse =
              await client.get(Uri.parse(location)).timeout(remaining);
          responseBytes = utf8.encode(redirectedResponse.body).length;
          final result =
              await _handleResponse(redirectedResponse, requestBody, useCache);
          if (kDebugMode) {
            debugPrint(
                'api_request_ms action=$action elapsed=${requestTimer.elapsedMilliseconds} response_bytes=$responseBytes');
          }
          return result;
        }
      }

      final result = await _handleResponse(response, requestBody, useCache);
      if (kDebugMode) {
        debugPrint(
            'api_request_ms action=$action elapsed=${requestTimer.elapsedMilliseconds} response_bytes=$responseBytes');
      }
      return result;
    } on TimeoutException {
      if (kDebugMode) {
        debugPrint(
            'api_request_timeout action=$action elapsed=${requestTimer.elapsedMilliseconds}');
      }
      throw const ApiException(
        code: 'TIMEOUT',
        message: 'انتهت مهلة الاتصال بالخادم',
        retryable: true,
        transportFailure: true,
      );
    } on SocketException {
      if (kDebugMode) {
        debugPrint(
            'api_request_network_error action=$action elapsed=${requestTimer.elapsedMilliseconds}');
      }
      final cached = await _offlineProductsResponse(
        action,
        useCache: useCache,
        forceRefresh: forceRefresh,
        requestToken: requestBody['token']?.toString(),
      );
      if (cached != null) return cached;
      throw const ApiException(
        code: 'NETWORK_ERROR',
        message: 'فشل الاتصال بالخادم، تحقق من شبكة الإنترنت',
        retryable: true,
        transportFailure: true,
      );
    } on http.ClientException {
      if (kDebugMode) {
        debugPrint(
            'api_request_client_error action=$action elapsed=${requestTimer.elapsedMilliseconds}');
      }
      final cached = await _offlineProductsResponse(
        action,
        useCache: useCache,
        forceRefresh: forceRefresh,
        requestToken: requestBody['token']?.toString(),
      );
      if (cached != null) return cached;
      throw const ApiException(
        code: 'NETWORK_ERROR',
        message: 'خطأ في الاتصال بالخادم',
        retryable: true,
        transportFailure: true,
      );
    } catch (e) {
      rethrow;
    } finally {
      client?.close();
    }
  }

  Future<Map<String, dynamic>?> _offlineProductsResponse(
    String action, {
    required bool useCache,
    required bool forceRefresh,
    required String? requestToken,
  }) async {
    if (action != 'product_list' ||
        !useCache ||
        forceRefresh ||
        requestToken != _sessionToken) {
      return null;
    }
    final products = await getCachedProducts();
    if (products.isEmpty) return null;
    return {
      'ok': true,
      'success': true,
      'api_version': '1.3.0',
      'data': {'products': products},
      'products': products,
      'cached': true,
    };
  }

  Future<Map<String, dynamic>> _handleResponse(
    http.Response response,
    Map<String, dynamic> body,
    bool useCache,
  ) async {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        code: 'HTTP_${response.statusCode}',
        message: response.statusCode >= 500
            ? 'خطأ في الخادم الداخلي (${response.statusCode})'
            : 'رفض الخادم الطلب (HTTP ${response.statusCode})',
        retryable: response.statusCode >= 500,
      );
    }

    final bodyText = response.body.trim();

    // التعامل مع ردود HTML (غالباً أخطاء Apps Script أو صفحة دخول Google)
    if (bodyText.startsWith('<!DOCTYPE html>') ||
        bodyText.startsWith('<html')) {
      if (bodyText.contains('Google Account')) {
        throw const ApiException(
          code: 'DEPLOYMENT_AUTH_REQUIRED',
          message: 'يجب مراجعة صلاحيات نشر Web App في Apps Script',
        );
      }
      throw const ApiException(
        code: 'INVALID_RESPONSE',
        message: 'استجابة غير صالحة من الخادم (HTML)',
      );
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(bodyText);
    } on FormatException {
      throw const ApiException(
        code: 'INVALID_RESPONSE',
        message: 'استجابة غير صالحة: تعذر قراءة بيانات JSON',
      );
    }

    if (decoded is! Map) {
      throw const ApiException(
        code: 'INVALID_RESPONSE',
        message: 'استجابة غير صالحة: الشكل المتوقع لكائن JSON',
      );
    }

    final data = Map<String, dynamic>.from(decoded);
    final okFlag = data['ok'];
    final successFlag = data['success'];
    if ((okFlag != null && okFlag is! bool) ||
        (successFlag != null && successFlag is! bool) ||
        (okFlag is bool && successFlag is bool && okFlag != successFlag)) {
      throw const ApiException(
        code: 'INVALID_RESPONSE',
        message: 'استجابة غير صالحة: تناقض حالة نجاح الطلب',
      );
    }

    final isOk = okFlag is bool ? okFlag : successFlag;
    if (isOk is! bool) {
      throw const ApiException(
        code: 'INVALID_RESPONSE',
        message: 'استجابة غير صالحة: حالة النجاح غير موجودة',
      );
    }

    final requestId = data['request_id']?.toString();
    if (!isOk) {
      final rawError = data['error'];
      final error = rawError is Map ? rawError : const <String, dynamic>{};
      final code = error['code']?.toString() ??
          data['code']?.toString() ??
          (rawError is String ? 'SERVER_ERROR' : 'SERVER_ERROR');
      final message = error['message']?.toString() ??
          (rawError is String ? rawError : data['message']?.toString()) ??
          'حدث خطأ أثناء معالجة الطلب';
      if (const {
            'AUTH_REQUIRED',
            'SESSION_EXPIRED',
            'SESSION_REPLACED',
            'SESSION_REVOKED',
            'ACCOUNT_INACTIVE',
            'ROLE_NOT_ALLOWED',
          }.contains(code) &&
          body['token'] != null &&
          body['token'] == _sessionToken) {
        lastSessionExpiredMessage = message;
        try {
          await setSession(null);
        } finally {
          onSessionExpired?.call();
        }
      }
      throw ApiException(
        code: code,
        message: message,
        retryable: error['retryable'] == true,
        requestId: requestId,
        details: error['details'] is Map
            ? Map<String, dynamic>.from(error['details'] as Map)
            : data['remaining_seconds'] is num
                ? {'remaining_seconds': data['remaining_seconds']}
                : null,
      );
    }

    // الخادم يعيد الحمولة في data فقط؛ نعيد مفاتيحها إلى الجذر ليبقى شكل الاستجابة للمستدعين كما هو.
    final payload = data['data'];
    final normalized = <String, dynamic>{
      if (payload is Map) ...Map<String, dynamic>.from(payload),
      ...data,
    };
    normalized['ok'] = true;
    normalized['success'] = true;
    normalized.putIfAbsent('api_version', () => 'legacy');
    if (normalized['session_revoked'] == true &&
        body['token'] != null &&
        body['token'] == _sessionToken) {
      try {
        await setSession(null);
      } finally {
        onSessionExpired?.call();
      }
    }
    if (useCache &&
        body['action'] == 'product_list' &&
        body['token'] == _sessionToken) {
      final products = normalized['products'];
      if (products is List && products.every((item) => item is Map)) {
        await cacheProducts(
          products
              .map((item) => Map<String, dynamic>.from(item as Map))
              .toList(),
        );
      }
    }

    return normalized;
  }
}
