import 'package:flutter/foundation.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/database_service.dart';
import 'local_repository.dart';

class CustomerRefreshException implements Exception {
  final List<Customer> cachedCustomers;
  final Object cause;

  const CustomerRefreshException({
    required this.cachedCustomers,
    required this.cause,
  });

  @override
  String toString() => cause.toString();
}

enum CustomerDataSource { cache, server }

/// مستودع العملاء
/// مسؤول عن جلب بيانات العملاء وكشف الحساب
class CustomerRepository {
  final ApiService _apiService = ApiService();
  final AppDatabase? _db;
  final Future<Map<String, dynamic>> Function() _fetchCustomers;
  String? lastCacheWriteError;
  String? lastRefreshError;
  DateTime? lastFetchedAt;
  CustomerDataSource? lastDataSource;

  CustomerRepository({
    AppDatabase? db,
    Future<Map<String, dynamic>> Function()? fetchCustomers,
  })  : _db = db,
        _fetchCustomers =
            fetchCustomers ?? ApiService().customers.getCustomers;

  /// جلب قائمة العملاء
  Future<List<Customer>> getCustomers({bool forceRefresh = false}) async {
    lastCacheWriteError = null;
    lastRefreshError = null;
    lastDataSource = null;
    final requestToken = _apiService.token;
    List<Customer>? cachedCustomers;
    if (_db != null) {
      try {
        cachedCustomers = await LocalRepository(_db).getCustomers();
        if (_apiService.token != requestToken) {
          throw StateError('تغير الحساب أثناء تحميل العملاء');
        }
        if (!forceRefresh && cachedCustomers.isNotEmpty) {
          lastDataSource = CustomerDataSource.cache;
          lastFetchedAt = await LocalRepository(_db).getLastSync('customers');
          return cachedCustomers;
        }
      } catch (e) {
        if (_apiService.token != requestToken) rethrow;
        debugPrint('Customer cache read failed: $e');
      }
    }

    late final List<Customer> customers;
    try {
      final response = await _fetchCustomers();
      if (_apiService.token != requestToken) {
        throw StateError('تغير الحساب أثناء تحميل العملاء');
      }
      final data = response['customers'] ?? response['data'];
      if (data is! List) {
        throw const FormatException('استجابة قائمة العملاء غير صالحة');
      }
      customers = data.map((item) {
        if (item is! Map) {
          throw const FormatException('تحتوي قائمة العملاء على سجل غير صالح');
        }
        return Customer.fromJson(Map<String, dynamic>.from(item));
      }).toList();
    } catch (e) {
      debugPrint('Error fetching customers: $e');
      if (_apiService.token != requestToken) rethrow;
      lastRefreshError = e.toString();
      throw CustomerRefreshException(
        cachedCustomers: cachedCustomers ?? const [],
        cause: e,
      );
    }
    if (_db != null) {
      try {
        await LocalRepository(_db).saveCustomers(customers);
        await LocalRepository(_db).updateLastSync('customers');
      } catch (e) {
        lastCacheWriteError = e.toString();
        debugPrint('Failed to cache refreshed customers: $e');
      }
    }
    lastDataSource = CustomerDataSource.server;
    lastFetchedAt = DateTime.now();
    return customers;
  }

  /// جلب عميل بواسطة المعرف
  Future<Customer?> getCustomerById(String customerId,
      {bool forceRefresh = false}) async {
    // يمكن تنفيذها عبر جلب كل العملاء أو طلب خاص
    final customers = await getCustomers(forceRefresh: forceRefresh);
    try {
      return customers.firstWhere((c) => c.id == customerId);
    } catch (e) {
      return null;
    }
  }

  /// جلب حركات كشف حساب العميل
  Future<List<Map<String, dynamic>>> getCustomerStatement(
      String customerId) async {
    try {
      final response =
          await _apiService.customers.getCustomerStatement(customerId);

      if (response['ok'] != true && response['success'] != true) {
        throw Exception(response['error'] ?? 'فشل جلب كشف الحساب');
      }

      return parseCustomerStatement(response);
    } catch (e) {
      debugPrint('Error fetching customer statement: $e');
      rethrow;
    }
  }

  @visibleForTesting
  static List<Map<String, dynamic>> parseCustomerStatement(
      Map<String, dynamic> response) {
    final statement = response['statement'] ?? response['data'];
    if (statement is! List) {
      throw const FormatException(
          'استجابة كشف الحساب لا تحتوي على قائمة حركات');
    }
    return statement.map((row) {
      if (row is! Map) {
        throw const FormatException('حركة كشف الحساب ليست كائن بيانات صالحًا');
      }
      return Map<String, dynamic>.from(row);
    }).toList();
  }

  /// تسجيل دفعة (قبض نقدي بالدولار). يجب تمرير معرف ثابت لكل محاولة إرسال
  /// لمنع تكرار القبض عند إعادة الإرسال.
  Future<void> recordPayment(String customerId, double amount,
      {required String clientRequestId, String? notes}) async {
    await _apiService.post({
      'action': 'record_payment',
      'action_type': 'receive',
      'client_request_id': clientRequestId,
      'customer_id': customerId,
      'amount': amount,
      'currency': 'USD',
      'box_type': 'cash_box',
      'note': notes ?? '',
    });
  }
}
