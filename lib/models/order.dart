import 'order_item.dart';

/// نموذج الطلب
class Order {
  final String orderId;
  final String orderNumber;
  final String customerId;
  final String customerName;
  final String? customerPhone;
  final String status;
  final String currency;
  final double? exchangeRateUsed;
  final String? rateId;
  final int? currencyDecimals;
  final String? note;
  final String? accountantNotes;
  final String? accountingInvoiceNo;
  final String? accountingInvoiceNoUpdatedBy;
  final DateTime? accountingInvoiceNoUpdatedAt;
  final String? discountType;
  final String? discountInput;
  final String? discountReason;
  final String? discountStatus;
  final String? discountApprovedBy;
  final DateTime? discountApprovedAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final String? createdBy;
  final String? createdByRole;
  final bool isNew;
  final bool isRead;
  final bool preorderAccepted;
  final double? invoiceSubtotal;
  final double? invoiceDiscount;
  final double? invoiceNetTotal;
  final double? totalAmount;
  final double? previousBalance;
  final double? currentBalance;
  final double? shippingCost;
  final double? discount;
  final String? clientRequestId;
  final String? financialPostingStatus;
  final String? financialPostingId;
  final DateTime? financialPostedAt;
  final String? dueDate;
  final int? paymentTermDays;
  final Map<String, dynamic>? shipmentData;
  final List<OrderItem>? items;

  Order({
    required this.orderId,
    required this.orderNumber,
    required this.customerId,
    required this.customerName,
    this.customerPhone,
    required String status,
    required this.currency,
    this.exchangeRateUsed,
    this.rateId,
    this.currencyDecimals,
    this.note,
    this.accountantNotes,
    this.accountingInvoiceNo,
    this.accountingInvoiceNoUpdatedBy,
    this.accountingInvoiceNoUpdatedAt,
    this.discountType,
    this.discountInput,
    this.discountReason,
    this.discountStatus,
    this.discountApprovedBy,
    this.discountApprovedAt,
    this.createdAt,
    this.updatedAt,
    this.createdBy,
    this.createdByRole,
    this.isNew = false,
    this.isRead = false,
    this.preorderAccepted = false,
    this.invoiceSubtotal,
    this.invoiceDiscount,
    this.invoiceNetTotal,
    this.totalAmount,
    this.previousBalance,
    this.currentBalance,
    this.shippingCost,
    this.discount,
    this.clientRequestId,
    this.financialPostingStatus,
    this.financialPostingId,
    this.financialPostedAt,
    this.dueDate,
    this.paymentTermDays,
    this.shipmentData,
    this.items,
  }) : status = status.trim().toLowerCase();

  factory Order.fromMap(Map<String, dynamic> map) => Order.fromJson(map);

  factory Order.fromJson(Map<String, dynamic> json) {
    String textValue(dynamic value, {String fallback = ''}) =>
        value is String ? value : fallback;

    String identifierValue(dynamic value) {
      if (value is String) return value;
      if (value is num) return value.toString();
      return '';
    }

    // دالة مساعدة لتحليل التاريخ
    DateTime? parseDate(dynamic value) {
      if (value == null) return null;
      if (value is DateTime) return value;
      try {
        return DateTime.parse(value.toString());
      } catch (e) {
        return null;
      }
    }

    // دالة مساعدة لتحليل الأسعار
    double? parseNullablePrice(dynamic value) {
      if (value == null) return null;
      if (value is num) return value.toDouble();
      String str = value.toString().trim();
      if (str.isEmpty || str.toLowerCase() == 'null') return null;
      str = str
          .replaceAll(',', '')
          .replaceAll('\$', '')
          .replaceAll('USD', '')
          .replaceAll('SYP', '')
          .replaceAll(' ', '');
      return double.tryParse(str);
    }

    // تحليل العناصر إذا كانت موجودة
    List<OrderItem>? parseItems(dynamic itemsData) {
      if (itemsData == null) return null;
      if (itemsData is! List) {
        throw const FormatException('قائمة بنود الطلب ليست مصفوفة صالحة');
      }
      return itemsData.map((item) {
        if (item is! Map) {
          throw const FormatException('بند الطلب ليس كائن بيانات صالحًا');
        }
        return OrderItem.fromJson(Map<String, dynamic>.from(item));
      }).toList();
    }

    return Order(
      orderId: identifierValue(json['order_id'] ?? json['id']),
      orderNumber: textValue(
        json['order_number'] ?? json['order_no'],
        fallback: identifierValue(json['order_id'] ?? json['id']),
      ),
      customerId: identifierValue(json['customer_id']),
      customerName: textValue(
        json['customer_name'] ?? json['full_name'] ?? json['username'],
        fallback: 'غير معروف',
      ),
      customerPhone: _nullableText(json['customer_phone']),
      status: textValue(json['status']).trim().toLowerCase(),
      currency: textValue(json['currency'], fallback: 'USD'),
      exchangeRateUsed: parseNullablePrice(
          json['exchange_rate_used'] ?? json['exchange_rate']),
      rateId: _nullableText(json['rate_id']),
      currencyDecimals: int.tryParse(
        json['currency_decimals']?.toString() ?? '',
      ),
      note: _nullableText(json['note']),
      accountantNotes: _nullableText(json['accountant_notes']),
      accountingInvoiceNo: _nullableInvoiceNumber(
          json['accounting_invoice_no'] ?? json['accountingInvoiceNo']),
      accountingInvoiceNoUpdatedBy:
          _nullableText(json['accounting_invoice_no_updated_by']),
      accountingInvoiceNoUpdatedAt:
          parseDate(json['accounting_invoice_no_updated_at']),
      discountType: _nullableText(json['discount_type']),
      discountInput: _nullableText(json['discount_input']),
      discountReason: _nullableText(json['discount_reason']),
      discountStatus: _nullableText(json['discount_status']),
      discountApprovedBy: _nullableText(json['discount_approved_by']),
      discountApprovedAt: parseDate(json['discount_approved_at']),
      createdAt: parseDate(json['created_at'] ?? json['date']),
      updatedAt: parseDate(json['updated_at']),
      createdBy: _nullableText(json['created_by']),
      createdByRole: _nullableText(json['created_by_role']),
      isNew: _parseBool(json['is_new']) || _parseBool(json['is_read']) == false,
      isRead: _parseBool(json['is_read']),
      preorderAccepted: _parseBool(json['preorder_accepted']),
      invoiceSubtotal: parseNullablePrice(json['invoice_subtotal']),
      invoiceDiscount: parseNullablePrice(json['invoice_discount']),
      invoiceNetTotal: parseNullablePrice(json['invoice_net_total']),
      totalAmount: parseNullablePrice(
          json['total_amount'] ?? json['total'] ?? json['grand_total']),
      previousBalance: parseNullablePrice(json['previous_balance']),
      currentBalance:
          parseNullablePrice(json['current_balance'] ?? json['balance']),
      shippingCost:
          parseNullablePrice(json['shipping_cost'] ?? json['shippingCost']),
      discount: parseNullablePrice(json['discount']),
      clientRequestId: json['client_request_id']?.toString(),
      financialPostingStatus: _nullableText(json['financial_posting_status']),
      financialPostingId: _nullableText(json['financial_posting_id']),
      financialPostedAt: parseDate(json['financial_posted_at']),
      dueDate: _nullableText(json['due_date']),
      paymentTermDays: int.tryParse(
        json['payment_term_days']?.toString() ?? '',
      ),
      shipmentData: json['shipment_data'] is Map
          ? Map<String, dynamic>.from(json['shipment_data'] as Map)
          : null,
      items: parseItems(json['items'] ?? json['order_items']),
    );
  }

  Order copyWith({
    String? orderId,
    String? orderNumber,
    String? customerId,
    String? customerName,
    String? customerPhone,
    String? status,
    String? currency,
    double? exchangeRateUsed,
    String? rateId,
    int? currencyDecimals,
    String? note,
    String? accountantNotes,
    String? accountingInvoiceNo,
    String? accountingInvoiceNoUpdatedBy,
    DateTime? accountingInvoiceNoUpdatedAt,
    String? discountType,
    String? discountInput,
    String? discountReason,
    String? discountStatus,
    String? discountApprovedBy,
    DateTime? discountApprovedAt,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? createdBy,
    String? createdByRole,
    bool? isNew,
    bool? isRead,
    bool? preorderAccepted,
    double? invoiceSubtotal,
    double? invoiceDiscount,
    double? invoiceNetTotal,
    double? totalAmount,
    double? previousBalance,
    double? currentBalance,
    double? shippingCost,
    double? discount,
    String? clientRequestId,
    String? financialPostingStatus,
    String? financialPostingId,
    DateTime? financialPostedAt,
    String? dueDate,
    int? paymentTermDays,
    Map<String, dynamic>? shipmentData,
    List<OrderItem>? items,
  }) {
    return Order(
      orderId: orderId ?? this.orderId,
      orderNumber: orderNumber ?? this.orderNumber,
      customerId: customerId ?? this.customerId,
      customerName: customerName ?? this.customerName,
      customerPhone: customerPhone ?? this.customerPhone,
      status: status ?? this.status,
      currency: currency ?? this.currency,
      exchangeRateUsed: exchangeRateUsed ?? this.exchangeRateUsed,
      rateId: rateId ?? this.rateId,
      currencyDecimals: currencyDecimals ?? this.currencyDecimals,
      note: note ?? this.note,
      accountantNotes: accountantNotes ?? this.accountantNotes,
      accountingInvoiceNo: accountingInvoiceNo ?? this.accountingInvoiceNo,
      accountingInvoiceNoUpdatedBy:
          accountingInvoiceNoUpdatedBy ?? this.accountingInvoiceNoUpdatedBy,
      accountingInvoiceNoUpdatedAt:
          accountingInvoiceNoUpdatedAt ?? this.accountingInvoiceNoUpdatedAt,
      discountType: discountType ?? this.discountType,
      discountInput: discountInput ?? this.discountInput,
      discountReason: discountReason ?? this.discountReason,
      discountStatus: discountStatus ?? this.discountStatus,
      discountApprovedBy: discountApprovedBy ?? this.discountApprovedBy,
      discountApprovedAt: discountApprovedAt ?? this.discountApprovedAt,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      createdBy: createdBy ?? this.createdBy,
      createdByRole: createdByRole ?? this.createdByRole,
      isNew: isNew ?? this.isNew,
      isRead: isRead ?? this.isRead,
      preorderAccepted: preorderAccepted ?? this.preorderAccepted,
      invoiceSubtotal: invoiceSubtotal ?? this.invoiceSubtotal,
      invoiceDiscount: invoiceDiscount ?? this.invoiceDiscount,
      invoiceNetTotal: invoiceNetTotal ?? this.invoiceNetTotal,
      totalAmount: totalAmount ?? this.totalAmount,
      previousBalance: previousBalance ?? this.previousBalance,
      currentBalance: currentBalance ?? this.currentBalance,
      shippingCost: shippingCost ?? this.shippingCost,
      discount: discount ?? this.discount,
      clientRequestId: clientRequestId ?? this.clientRequestId,
      financialPostingStatus:
          financialPostingStatus ?? this.financialPostingStatus,
      financialPostingId: financialPostingId ?? this.financialPostingId,
      financialPostedAt: financialPostedAt ?? this.financialPostedAt,
      dueDate: dueDate ?? this.dueDate,
      paymentTermDays: paymentTermDays ?? this.paymentTermDays,
      shipmentData: shipmentData ?? this.shipmentData,
      items: items ?? this.items,
    );
  }

  static bool _parseBool(dynamic value) {
    if (value == null) return false;
    if (value is bool) return value;
    String str = value.toString().toLowerCase();
    return str == 'true' || str == '1';
  }

  static String? _nullableText(dynamic value) =>
      value is String && value.isNotEmpty ? value : null;

  static String? _nullableInvoiceNumber(dynamic value) {
    if (value is String) return value.isEmpty ? null : value;
    if (value is num && value.isFinite) {
      return value % 1 == 0 ? value.toInt().toString() : value.toString();
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'order_id': orderId,
        'order_number': orderNumber,
        'customer_id': customerId,
        'customer_name': customerName,
        'customer_phone': customerPhone,
        'status': status,
        'currency': currency,
        'exchange_rate_used': exchangeRateUsed,
        'rate_id': rateId,
        'currency_decimals': currencyDecimals,
        'note': note,
        'accountant_notes': accountantNotes,
        'accounting_invoice_no': accountingInvoiceNo,
        'accounting_invoice_no_updated_by': accountingInvoiceNoUpdatedBy,
        'accounting_invoice_no_updated_at':
            accountingInvoiceNoUpdatedAt?.toIso8601String(),
        'discount_type': discountType,
        'discount_input': discountInput,
        'discount_reason': discountReason,
        'discount_status': discountStatus,
        'discount_approved_by': discountApprovedBy,
        'discount_approved_at': discountApprovedAt?.toIso8601String(),
        'created_at': createdAt?.toIso8601String(),
        'updated_at': updatedAt?.toIso8601String(),
        'created_by': createdBy,
        'created_by_role': createdByRole,
        'is_new': isNew,
        'is_read': isRead,
        'preorder_accepted': preorderAccepted,
        'invoice_subtotal': invoiceSubtotal,
        'invoice_discount': invoiceDiscount,
        'invoice_net_total': invoiceNetTotal,
        'total_amount': totalAmount,
        'previous_balance': previousBalance,
        'current_balance': currentBalance,
        'shipping_cost': shippingCost,
        'discount': discount,
        'client_request_id': clientRequestId,
        'financial_posting_status': financialPostingStatus,
        'financial_posting_id': financialPostingId,
        'financial_posted_at': financialPostedAt?.toIso8601String(),
        'due_date': dueDate,
        'payment_term_days': paymentTermDays,
        'shipment_data': shipmentData,
        'items': items?.map((item) => item.toJson()).toList(),
      };
}
