import 'package:flutter/material.dart';

/// ألوان الصناديق في مكان واحد. لتغيير لون صندوق، عدّل القيمة هنا فقط.
/// المفاتيح هي معرّفات الوسيلة/الصندوق المستخدمة في التطبيق:
/// cash_usd, cash_syp, sham_cash_usd, sham_cash_syp.
class CashBoxColors {
  CashBoxColors._();

  static const Color cashUsd = Color(0xFF2E7D32); // نقدي دولار - أخضر
  static const Color cashSyp = Color(0xFFEF6C00); // نقدي سوري - برتقالي
  static const Color shamCashUsd = Color(0xFF7B1FA2); // كاش دولار - بنفسجي
  static const Color shamCashSyp = Color(0xFF0288D1); // كاش سوري - أزرق سماوي

  /// يعيد لون الصندوق حسب معرّف الوسيلة. يعيد null للمعرّفات غير المعروفة.
  static Color? forMethod(String? method) => switch (method) {
        'cash_usd' => cashUsd,
        'cash_syp' => cashSyp,
        'sham_cash_usd' => shamCashUsd,
        'sham_cash_syp' => shamCashSyp,
        _ => null,
      };

  /// يعيد لون الصندوق حسب نوع الصندوق (cash_box / sham_cash) والعملة.
  static Color? forBox(String? boxType, String currency) {
    final isSham = boxType == 'sham_cash';
    final isSyp = currency.toUpperCase() == 'SYP';
    return forMethod(
        '${isSham ? 'sham_cash' : 'cash'}${isSyp ? '_syp' : '_usd'}');
  }
}
