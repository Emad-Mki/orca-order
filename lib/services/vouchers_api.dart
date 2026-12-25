abstract interface class VouchersApi {
  Future<Map<String, dynamic>> getVouchers({
    int page,
    int pageSize,
    Map<String, dynamic> filters,
  });

  Future<Map<String, dynamic>> getVoucherById(String paymentId);

  Future<Map<String, dynamic>> reversePayment({
    required String paymentId,
    required String reason,
    required String clientRequestId,
  });
}
