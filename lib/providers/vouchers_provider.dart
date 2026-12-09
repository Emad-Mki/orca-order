import 'package:flutter/foundation.dart';

import '../models/voucher_models.dart';
import '../services/api_service.dart';

/// مزود حالة شاشة سندات القبض والدفع
///
/// - تحميل صفحات (30 سنداً) مع فلاتر وبحث، والملخص يأتي مع كل صفحة.
/// - إلغاء سند عبر payment_reverse مع client_request_id فريد يمنع التكرار.
/// - التحقق من الصلاحيات والمنطق المحاسبي يتم في Code.gs.
class VouchersProvider extends ChangeNotifier {
  VouchersProvider(this._api);

  static const int pageSize = 30;

  final SalesApiService _api;

  VoucherFilters _filters = VoucherFilters.defaults;
  List<VoucherItem> _vouchers = const [];
  VoucherSummary _summary = VoucherSummary.empty;
  int _page = 0;
  int _total = 0;
  bool _hasMore = false;
  bool _loading = false;
  bool _loadingMore = false;
  bool _cancelling = false;
  String? _error;
  int _requestSeq = 0;

  VoucherFilters get filters => _filters;
  List<VoucherItem> get vouchers => _vouchers;
  VoucherSummary get summary => _summary;
  int get total => _total;
  bool get hasMore => _hasMore;
  bool get isLoading => _loading;
  bool get isLoadingMore => _loadingMore;
  bool get isCancelling => _cancelling;
  String? get error => _error;
  bool get isEmpty => !_loading && _error == null && _vouchers.isEmpty;

  /// يحمّل الصفحة الأولى (يُستخدم عند الفتح والتحديث والفلترة)
  Future<void> refresh() async {
    final seq = ++_requestSeq;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final page = await _fetchPage(1);
      if (seq != _requestSeq) return;
      _vouchers = page.vouchers;
      _summary = page.summary;
      _page = page.page;
      _total = page.total;
      _hasMore = page.hasMore;
    } catch (e) {
      if (seq != _requestSeq) return;
      _error = _friendlyError(e);
    } finally {
      if (seq == _requestSeq) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  /// يحمّل الصفحة التالية ويضيفها للقائمة
  Future<void> loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    final seq = _requestSeq;
    _loadingMore = true;
    _error = null;
    notifyListeners();
    try {
      final page = await _fetchPage(_page + 1);
      if (seq != _requestSeq) return;
      _vouchers = [..._vouchers, ...page.vouchers];
      _page = page.page;
      _total = page.total;
      _hasMore = page.hasMore;
      _summary = page.summary;
    } catch (e) {
      if (seq != _requestSeq) return;
      _error = _friendlyError(e);
    } finally {
      _loadingMore = false;
      notifyListeners();
    }
  }

  Future<void> applyFilters(VoucherFilters filters) async {
    if (filters == _filters) return;
    _filters = filters;
    await refresh();
  }

  Future<void> setSearch(String text) async {
    if (text.trim() == _filters.search.trim()) return;
    _filters = _filters.copyWith(search: text);
    await refresh();
  }

  /// يلغي سنداً عبر عكسه. يرجع رسالة نجاح أو يرمي استثناء برسالة عربية
  Future<String> cancelVoucher(VoucherItem item, String reason) async {
    if (_cancelling) {
      throw StateError('جارٍ تنفيذ عملية إلغاء أخرى، انتظر لحظة');
    }
    if (!item.canCancel) {
      throw StateError('لا يمكن إلغاء هذا السند');
    }
    final trimmed = reason.trim();
    if (trimmed.length < 3) {
      throw StateError('اكتب سبب الإلغاء (3 أحرف على الأقل)');
    }
    _cancelling = true;
    notifyListeners();
    try {
      await _api.reversePayment(
        paymentId: item.paymentId,
        reason: trimmed,
        clientRequestId: _newRequestId(),
      );
      await refresh();
      return 'تم إلغاء السند';
    } catch (e) {
      throw StateError(_friendlyError(e));
    } finally {
      _cancelling = false;
      notifyListeners();
    }
  }

  Future<VoucherPage> _fetchPage(int page) async {
    final response = await _api.getVouchers(
      page: page,
      pageSize: pageSize,
      filters: _filters.toRequest(),
    );
    return VoucherPage.fromJson(response);
  }

  String _newRequestId() {
    final now = DateTime.now().microsecondsSinceEpoch;
    return 'vch-$now-${_requestSeq.toRadixString(36)}';
  }

  String _friendlyError(Object e) {
    if (e is StateError) return e.message;
    if (e is ApiException) {
      if (e.transportFailure) {
        return 'تعذّر الاتصال بالخادم، تحقق من الإنترنت ثم أعد المحاولة';
      }
      if (e.code == 'PERMISSION_DENIED' || e.code == 'FORBIDDEN') {
        return 'ليست لديك صلاحية لهذه العملية';
      }
      if (e.message.trim().isNotEmpty) return e.message;
    }
    return 'حدث خطأ أثناء تحميل السندات، حاول مرة أخرى';
  }
}
