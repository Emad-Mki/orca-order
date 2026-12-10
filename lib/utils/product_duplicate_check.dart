/// يوحّد صيغة الرمز/الاسم للمقارنة: قص الفراغات، أحرف صغيرة، دمج الفراغات المتتالية.
String normalizeProductKey(String value) {
  return value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
}

class ProductDuplicateCheckResult {
  final String? codeError;
  final String? nameError;

  const ProductDuplicateCheckResult({this.codeError, this.nameError});

  bool get hasDuplicate => codeError != null || nameError != null;
}

/// دالة واحدة لفحص تكرار الرمز والاسم، تُستخدم في الواجهة قبل الحفظ.
/// الخادم يعيد الفحص نفسه قبل الكتابة، فهذا الفحص لمنع الإرسال غير الضروري فقط.
ProductDuplicateCheckResult checkProductDuplicates({
  required Iterable<String> existingCodes,
  required Iterable<String> existingNames,
  required String code,
  required String name,
}) {
  final codeKey = normalizeProductKey(code);
  final nameKey = normalizeProductKey(name);

  final codeTaken = codeKey.isNotEmpty &&
      existingCodes.any((value) => normalizeProductKey(value) == codeKey);
  final nameTaken = nameKey.isNotEmpty &&
      existingNames.any((value) => normalizeProductKey(value) == nameKey);

  return ProductDuplicateCheckResult(
    codeError: codeTaken ? 'رمز المادة مستخدم مسبقًا' : null,
    nameError: nameTaken ? 'اسم المادة موجود مسبقًا' : null,
  );
}
