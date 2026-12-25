import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/voucher_models.dart';
import 'package:orca_order/providers/vouchers_provider.dart';
import 'package:orca_order/services/api_service.dart';
import 'package:orca_order/services/vouchers_api.dart';

class _FakeVouchersApi implements VouchersApi {
  bool failVoucherLoad = false;
  bool failFirstReverse = false;
  String status = 'active';
  final requestIds = <String>[];
  int reverseCalls = 0;

  Map<String, dynamic> get _voucher => {
        'payment_id': 'PAY-1',
        'kind': 'voucher',
        'direction': 'out',
        'status': status,
        'is_active': status == 'active',
        'amount': 10,
        'currency': 'USD',
      };

  @override
  Future<Map<String, dynamic>> getVoucherById(String paymentId) async =>
      {'voucher': _voucher};

  @override
  Future<Map<String, dynamic>> getVouchers({
    int page = 1,
    int pageSize = 30,
    Map<String, dynamic> filters = const {},
  }) async {
    if (failVoucherLoad) throw StateError('failed');
    return {
      'vouchers': [_voucher],
      'page': page,
      'total': 1,
      'has_more': false,
      'summary': {
        'count': 1,
        'in_usd': 0,
        'out_usd': 10,
        'net_usd': -10,
        'unconverted_count': 0,
        'by_currency': {},
      },
    };
  }

  @override
  Future<Map<String, dynamic>> reversePayment({
    required String paymentId,
    required String reason,
    required String clientRequestId,
  }) async {
    reverseCalls++;
    requestIds.add(clientRequestId);
    if (failFirstReverse && reverseCalls == 1) {
      throw const ApiException(
        code: 'NETWORK_ERROR',
        message: 'connection lost',
        transportFailure: true,
      );
    }
    status = 'reversed';
    return {'success': true};
  }
}

VoucherItem _voucher() => VoucherItem.fromJson({
      'payment_id': 'PAY-1',
      'kind': 'voucher',
      'direction': 'out',
      'status': 'active',
      'is_active': true,
      'amount': 10,
      'currency': 'USD',
    });

void main() {
  test('voucher kind labels distinguish receipts, reversals, and legacy rows',
      () {
    expect(_voucher().kindLabel, 'سند دفع');
    expect(
      VoucherItem.fromJson({
        'payment_id': 'R',
        'amount': 0,
        'kind': 'receipt',
      }).kindLabel,
      'سند قبض',
    );
    expect(
      VoucherItem.fromJson({
        'payment_id': 'X',
        'amount': 0,
        'kind': 'reversal',
      }).kindLabel,
      'عكس سند',
    );
    expect(
      VoucherItem.fromJson({
        'payment_id': 'L',
        'amount': 0,
        'kind': 'legacy',
      }).kindLabel,
      'حركة سابقة',
    );
  });

  test('voucher pages reject invalid amounts while unknown directions stay unknown',
      () {
    final base = {
      'payment_id': 'PAY-X',
      'kind': 'future-kind',
      'direction': 'sideways',
      'status': 'future-status',
      'amount': 10,
      'currency': 'EUR',
    };
    expect(
      VoucherItem.fromJson(base).directionLabel,
      'اتجاه غير معروف',
    );
    expect(VoucherItem.fromJson(base).statusLabel, 'حالة غير معروفة');
    expect(VoucherItem.fromJson(base).canCancel, isFalse);
    expect(
      () => VoucherItem.fromJson({...base, 'amount': double.infinity}),
      throwsFormatException,
    );
    expect(
      () => VoucherItem.fromJson({...base, 'amount': 'invalid'}),
      throwsFormatException,
    );
    expect(
      () => VoucherItem.fromJson({...base, 'payment_id': ''}),
      throwsFormatException,
    );
  });

  test('retries an uncertain reversal with the same request id and payload',
      () async {
    final api = _FakeVouchersApi()..failFirstReverse = true;
    final provider = VouchersProvider(api);
    final item = _voucher();

    await expectLater(
      provider.cancelVoucher(item, 'سبب العكس'),
      throwsA(isA<StateError>()),
    );
    expect(provider.hasPendingReversal(item.paymentId), isTrue);
    await expectLater(
      provider.cancelVoucher(item, 'سبب مختلف'),
      throwsA(isA<StateError>()),
    );
    expect(api.reverseCalls, 1);

    expect(await provider.cancelVoucher(item, 'سبب العكس'), 'تم إلغاء السند');
    expect(api.reverseCalls, 2);
    expect(api.requestIds.first, api.requestIds.last);
    expect(provider.hasPendingReversal(item.paymentId), isFalse);
    provider.dispose();
  });

  test('recognizes an already reversed voucher before retrying', () async {
    final api = _FakeVouchersApi()..failFirstReverse = true;
    final provider = VouchersProvider(api);
    final item = _voucher();

    await expectLater(
      provider.cancelVoucher(item, 'سبب العكس'),
      throwsA(isA<StateError>()),
    );
    api.status = 'reversed';

    expect(await provider.cancelVoucher(item, 'سبب العكس'), 'تم إلغاء السند');
    expect(api.reverseCalls, 1);
    expect(provider.hasPendingReversal(item.paymentId), isFalse);
    provider.dispose();
  });

  test('filter changes discard rows and summary from the prior query',
      () async {
    final api = _FakeVouchersApi();
    final provider = VouchersProvider(api);
    await provider.refresh();
    expect(provider.vouchers, hasLength(1));
    expect(provider.total, 1);

    api.failVoucherLoad = true;
    await provider.applyFilters(const VoucherFilters(kind: 'receipt'));

    expect(provider.vouchers, isEmpty);
    expect(provider.total, 0);
    expect(provider.summary, VoucherSummary.empty);
    expect(provider.error, isNotNull);
    provider.dispose();
  });
}
