import 'package:flutter/foundation.dart';
import 'async_session_notifier.dart';
import '../repositories/customer_repository.dart';
import '../models/customer.dart';

/// Provider لإدارة بيانات العملاء والأرصدة
class CustomerProvider extends ChangeNotifier with AsyncSessionNotifier {
  final CustomerRepository _customerRepository;

  List<Customer> _customers = [];
  Customer? _selectedCustomer;
  bool _isLoading = false;
  String? _errorMessage;
  String _searchQuery = '';

  CustomerProvider(this._customerRepository);

  List<Customer> get customers => _filteredCustomers;
  Customer? get selectedCustomer => _selectedCustomer;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  String get searchQuery => _searchQuery;

  /// الحصول على القائمة بعد تطبيق البحث
  List<Customer> get _filteredCustomers {
    if (_searchQuery.isEmpty) {
      return _customers;
    }

    final query = _searchQuery.toLowerCase();
    return _customers.where((c) {
      final name = c.name.toLowerCase();
      final phone = c.phone?.toLowerCase() ?? '';
      final company = c.company?.toLowerCase() ?? '';
      return name.contains(query) ||
          phone.contains(query) ||
          company.contains(query);
    }).toList();
  }

  /// جلب جميع العملاء
  Future<void> fetchCustomers({bool forceRefresh = false}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _customers =
          await _customerRepository.getCustomers(forceRefresh: forceRefresh);
      if (_customerRepository.lastDataSource == CustomerDataSource.cache) {
        final syncedAt = _customerRepository.lastFetchedAt;
        _errorMessage = syncedAt == null
            ? 'يتم عرض نسخة محلية من بيانات العملاء؛ تعذر التحقق من وقت مزامنتها'
            : 'يتم عرض نسخة محلية من بيانات العملاء، آخر مزامنة: $syncedAt';
      } else if (_customerRepository.lastCacheWriteError != null) {
        _errorMessage =
            'تم تحديث العملاء من الخادم، لكن تعذر تحديث النسخة المحلية: ${_customerRepository.lastCacheWriteError}';
      }
      _isLoading = false;
      notifyListeners();
    } on CustomerRefreshException catch (e) {
      if (e.cachedCustomers.isNotEmpty) {
        _customers = e.cachedCustomers;
      }
      _isLoading = false;
      _errorMessage = e.cachedCustomers.isEmpty && _customers.isEmpty
          ? 'تعذر تحديث بيانات العملاء: ${e.cause}'
          : 'تعذر تحديث العملاء؛ يتم عرض نسخة محفوظة قد تكون قديمة: ${e.cause}';
      notifyListeners();
    } catch (e) {
      _isLoading = false;
      _errorMessage = e.toString();
      notifyListeners();
    }
  }

  /// جلب تفاصيل عميل معين
  Future<void> fetchCustomerById(String customerId,
      {bool forceRefresh = false}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final customers = await _customerRepository.getCustomers(
        forceRefresh: forceRefresh,
      );
      _customers = customers;
      final matches = customers.where((c) => c.id == customerId);
      _selectedCustomer = matches.isEmpty ? null : matches.first;
      if (_customerRepository.lastCacheWriteError != null) {
        _errorMessage =
            'تم تحديث بيانات العميل من الخادم، لكن تعذر تحديث النسخة المحلية: ${_customerRepository.lastCacheWriteError}';
      } else if (_customerRepository.lastDataSource ==
          CustomerDataSource.cache) {
        _errorMessage = 'يعرض هذا العميل من نسخة محلية قد تكون قديمة';
      }
      _isLoading = false;
      notifyListeners();
    } on CustomerRefreshException catch (e) {
      if (e.cachedCustomers.isNotEmpty) {
        _customers = e.cachedCustomers;
        final matches = e.cachedCustomers.where((c) => c.id == customerId);
        _selectedCustomer = matches.isEmpty ? null : matches.first;
      }
      _isLoading = false;
      _errorMessage = e.cachedCustomers.isEmpty && _customers.isEmpty
          ? 'تعذر تحديث بيانات العميل: ${e.cause}'
          : 'تعذر تحديث العميل؛ يتم عرض نسخة محفوظة قد تكون قديمة: ${e.cause}';
      notifyListeners();
    } catch (e) {
      _isLoading = false;
      _errorMessage = e.toString();
      notifyListeners();
    }
  }

  /// تحديث نص البحث
  void setSearchQuery(String query) {
    _searchQuery = query;
    notifyListeners();
  }

  /// تحديد عميل
  void selectCustomer(Customer? customer) {
    _selectedCustomer = customer;
    notifyListeners();
  }

  /// تسجيل دفعة جديدة (يمرر معرف العملية كما هو عند إعادة المحاولة)
  Future<bool> recordPayment(String customerId, double amount,
      {required String clientRequestId, String? notes}) async {
    _isLoading = true;
    notifyListeners();

    try {
      await _customerRepository.recordPayment(
        customerId,
        amount,
        clientRequestId: clientRequestId,
        notes: notes,
      );
      await fetchCustomerById(customerId, forceRefresh: true);
      _isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      _isLoading = false;
      _errorMessage = e.toString();
      notifyListeners();
      return false;
    }
  }

  /// إضافة عميل جديد
  void addCustomer(Customer customer) {
    _customers.add(customer);
    notifyListeners();
  }

  /// تحديث عميل
  void updateCustomer(Customer updatedCustomer) {
    final index = _customers.indexWhere((c) => c.id == updatedCustomer.id);
    if (index != -1) {
      _customers[index] = updatedCustomer;
      if (_selectedCustomer?.id == updatedCustomer.id) {
        _selectedCustomer = updatedCustomer;
      }
      notifyListeners();
    }
  }
}
