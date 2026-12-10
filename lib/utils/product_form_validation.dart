import 'package:flutter/services.dart';

/// مفاتيح حقول نموذج إضافة المادة. تُستخدم كمفاتيح لرسائل الخطأ وكأسماء حقول الحمولة.
class ProductFormFields {
  static const code = 'code';
  static const name = 'name';
  static const group = 'group';
  static const subGroup = 'sub_group';
  static const unit1 = 'unit_1';
  static const unit2 = 'unit_2';
  static const factor2 = 'factor_2';
  static const unit3 = 'unit_3';
  static const factor3 = 'factor_3';
  static const displayPrice = 'display_price';
  static const wholesalePrice = 'wholesale_price';
  static const quantityPrice = 'quantity_price';
  static const quantityThreshold = 'quantity_threshold';
  static const minimumStock = 'minimum_stock';
  static const barcode = 'barcode';
}

/// مسودة النموذج كنصوص خام كما يدخلها المستخدم.
class ProductFormDraft {
  final String code;
  final String name;
  final String group;
  final String subGroup;
  final String unit1;
  final String unit2;
  final String factor2;
  final String unit3;
  final String factor3;
  final String displayPrice;
  final String wholesalePrice;
  final String quantityPrice;
  final String quantityThreshold;
  final String minimumStock;
  final String barcode;

  const ProductFormDraft({
    this.code = '',
    this.name = '',
    this.group = '',
    this.subGroup = '',
    this.unit1 = '',
    this.unit2 = '',
    this.factor2 = '',
    this.unit3 = '',
    this.factor3 = '',
    this.displayPrice = '',
    this.wholesalePrice = '',
    this.quantityPrice = '',
    this.quantityThreshold = '',
    this.minimumStock = '',
    this.barcode = '',
  });
}

/// يحوّل النص إلى رقم موجب أو صفر. يعيد null إذا كان النص فارغًا أو غير صالح.
double? parseProductNumber(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final value = double.tryParse(text);
  if (value == null || !value.isFinite) return null;
  return value;
}

/// يتحقق من النموذج ويعيد خرائط أخطاء مفهرسة حسب الحقل. الخريطة الفارغة تعني أن النموذج صالح.
Map<String, String> validateProductDraft(ProductFormDraft draft) {
  final errors = <String, String>{};

  void requireText(String key, String value, String message) {
    if (value.trim().isEmpty) errors[key] = message;
  }

  requireText(ProductFormFields.code, draft.code, 'رمز المادة مطلوب');
  requireText(ProductFormFields.name, draft.name, 'اسم المادة مطلوب');
  requireText(ProductFormFields.group, draft.group, 'المجموعة الأساسية مطلوبة');
  requireText(ProductFormFields.subGroup, draft.subGroup, 'المجموعة الفرعية مطلوبة');
  requireText(ProductFormFields.unit1, draft.unit1, 'الوحدة الأولى مطلوبة');

  final price = parseProductNumber(draft.displayPrice);
  if (draft.displayPrice.trim().isEmpty) {
    errors[ProductFormFields.displayPrice] = 'السعر مطلوب';
  } else if (price == null || price < 0) {
    errors[ProductFormFields.displayPrice] = 'أدخل سعرًا صحيحًا (0 أو أكبر)';
  }

  void requireNonNegative(String key, String raw) {
    if (raw.trim().isEmpty) return;
    final value = parseProductNumber(raw);
    if (value == null || value < 0) {
      errors[key] = 'أدخل قيمة صحيحة (0 أو أكبر)';
    }
  }

  requireNonNegative(ProductFormFields.wholesalePrice, draft.wholesalePrice);
  requireNonNegative(ProductFormFields.quantityPrice, draft.quantityPrice);
  requireNonNegative(ProductFormFields.minimumStock, draft.minimumStock);

  final threshold = parseProductNumber(draft.quantityThreshold);
  if (draft.quantityThreshold.trim().isNotEmpty &&
      (threshold == null || threshold <= 0)) {
    errors[ProductFormFields.quantityThreshold] = 'أدخل عددًا أكبر من صفر';
  }

  if (draft.unit2.trim().isNotEmpty) {
    final factor = parseProductNumber(draft.factor2);
    if (factor == null || factor <= 0) {
      errors[ProductFormFields.factor2] = 'أدخل معامل تحويل أكبر من صفر';
    }
  }
  if (draft.unit3.trim().isNotEmpty) {
    final factor = parseProductNumber(draft.factor3);
    if (factor == null || factor <= 0) {
      errors[ProductFormFields.factor3] = 'أدخل معامل تحويل أكبر من صفر';
    }
  }

  final hasQuantityPrice = draft.quantityPrice.trim().isNotEmpty;
  final hasThreshold = draft.quantityThreshold.trim().isNotEmpty;
  if (hasQuantityPrice != hasThreshold) {
    final message = 'سعر الكمية وعدد الكمية يجب إدخالهما معًا';
    errors[ProductFormFields.quantityPrice] ??= message;
    errors[ProductFormFields.quantityThreshold] ??= message;
  }

  return errors;
}

/// يسمح بالأرقام ونقطة عشرية واحدة فقط، ويحذف الأصفار البادئة تلقائيًا عند الكتابة.
class ProductNumberInputFormatter extends TextInputFormatter {
  const ProductNumberInputFormatter();

  static final _invalidChars = RegExp(r'[^0-9.]');
  static final _leadingZeros = RegExp(r'^0+(?=\d)');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var text = newValue.text.replaceAll(_invalidChars, '');
    final firstDot = text.indexOf('.');
    if (firstDot != -1) {
      text = text.substring(0, firstDot + 1) +
          text.substring(firstDot + 1).replaceAll('.', '');
    }
    text = text.replaceFirst(_leadingZeros, '');
    if (text.startsWith('.')) text = '0$text';

    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
