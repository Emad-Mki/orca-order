import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../models/product.dart';
import '../services/api_service.dart';
import '../utils/app_toast.dart';
import '../utils/permissions.dart';
import '../utils/product_duplicate_check.dart';
import '../utils/product_form_validation.dart';
import '../utils/product_image_processor.dart';
import '../widgets/product_image_widget.dart';

/// شاشة إضافة مادة جديدة، أو تعديل مادة موجودة عند تمرير [product].
/// متاحة للمدير والمحاسب فقط، والخادم يتحقق من الصلاحية أيضًا.
class AddProductScreen extends StatefulWidget {
  final AppRole role;
  final List<Product> existingProducts;
  final Product? product;

  const AddProductScreen({
    super.key,
    required this.role,
    required this.existingProducts,
    this.product,
  });

  @override
  State<AddProductScreen> createState() => _AddProductScreenState();
}

class _AddProductScreenState extends State<AddProductScreen> {
  static const _oem = 'oem';
  static const _origin = 'origin';
  static const _notes = 'notes';

  static const _textKeys = [
    ProductFormFields.code,
    ProductFormFields.name,
    ProductFormFields.group,
    ProductFormFields.subGroup,
    ProductFormFields.unit1,
    ProductFormFields.unit2,
    ProductFormFields.factor2,
    ProductFormFields.unit3,
    ProductFormFields.factor3,
    ProductFormFields.displayPrice,
    ProductFormFields.wholesalePrice,
    ProductFormFields.quantityPrice,
    ProductFormFields.quantityThreshold,
    ProductFormFields.minimumStock,
    ProductFormFields.barcode,
    _oem,
    _origin,
    _notes,
  ];

  static const _autocompleteKeys = [
    ProductFormFields.group,
    ProductFormFields.subGroup,
    ProductFormFields.unit1,
    ProductFormFields.unit2,
    ProductFormFields.unit3,
  ];

  static const _keysKeptOnAddAnother = {
    ProductFormFields.group,
    ProductFormFields.subGroup,
    ProductFormFields.unit1,
    ProductFormFields.unit2,
    ProductFormFields.factor2,
    ProductFormFields.unit3,
    ProductFormFields.factor3,
  };

  final Map<String, TextEditingController> _controllers = {
    for (final key in _textKeys) key: TextEditingController(),
  };
  final Map<String, FocusNode> _focusNodes = {
    for (final key in _autocompleteKeys) key: FocusNode(),
  };

  final List<String> _savedCodes = [];
  final List<String> _savedNames = [];

  Map<String, String> _errors = {};
  Uint8List? _imageBytes;
  bool _saving = false;

  late final Map<String, String> _initialText;

  bool get _isEdit => widget.product != null;

  String get _title => _isEdit ? 'تعديل المادة' : 'إضافة مادة';

  @override
  void initState() {
    super.initState();
    final product = widget.product;
    if (product != null) {
      _controllers[ProductFormFields.code]!.text = product.code;
      _controllers[ProductFormFields.name]!.text = product.name;
      _controllers[ProductFormFields.group]!.text = product.group;
      _controllers[ProductFormFields.subGroup]!.text = product.subGroup;
      _controllers[ProductFormFields.unit1]!.text = product.unit;
      _controllers[ProductFormFields.unit2]!.text = product.unit2 ?? '';
      _controllers[ProductFormFields.factor2]!.text =
          _numberText(product.factor2);
      _controllers[ProductFormFields.unit3]!.text = product.unit3 ?? '';
      _controllers[ProductFormFields.factor3]!.text =
          _numberText(product.factor3);
      _controllers[ProductFormFields.displayPrice]!.text =
          _numberText(product.price);
      _controllers[ProductFormFields.wholesalePrice]!.text =
          _numberText(product.wholesalePrice);
      _controllers[ProductFormFields.quantityPrice]!.text =
          _numberText(product.quantityPrice);
      _controllers[ProductFormFields.quantityThreshold]!.text =
          _numberText(product.quantityThreshold);
      _controllers[ProductFormFields.minimumStock]!.text =
          _numberText(product.minimumStock, zeroIsEmpty: true);
      _controllers[ProductFormFields.barcode]!.text = product.barcode ?? '';
      _controllers[_oem]!.text = product.oem;
      _controllers[_origin]!.text = product.origin;
      _controllers[_notes]!.text = product.notes ?? '';
    }
    _initialText = {
      for (final entry in _controllers.entries) entry.key: entry.value.text,
    };
  }

  static String _numberText(double? value, {bool zeroIsEmpty = false}) {
    if (value == null || (zeroIsEmpty && value == 0)) return '';
    return value == value.truncateToDouble()
        ? value.toInt().toString()
        : value.toString();
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    for (final node in _focusNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  String _text(String key) => _controllers[key]!.text;

  /// في وضع التعديل نستبعد المادة نفسها حتى لا تُعد قيمها الحالية مكررة.
  List<Product> get _otherProducts => widget.existingProducts
      .where((p) => p.code != widget.product?.code)
      .toList();

  Iterable<String> get _existingCodes =>
      [..._otherProducts.map((p) => p.code), ..._savedCodes];

  Iterable<String> get _existingNames =>
      [..._otherProducts.map((p) => p.name), ..._savedNames];

  List<String> _optionsFor(String Function(Product) pick) {
    return widget.existingProducts
        .map(pick)
        .where((value) => value.trim().isNotEmpty)
        .toSet()
        .toList()
      ..sort();
  }

  bool get _isDirty =>
      _imageBytes != null ||
      _controllers.entries.any(
        (e) => e.value.text.trim() != (_initialText[e.key] ?? '').trim(),
      );

  ProductFormDraft _draft() => ProductFormDraft(
        code: _text(ProductFormFields.code),
        name: _text(ProductFormFields.name),
        group: _text(ProductFormFields.group),
        subGroup: _text(ProductFormFields.subGroup),
        unit1: _text(ProductFormFields.unit1),
        unit2: _text(ProductFormFields.unit2),
        factor2: _text(ProductFormFields.factor2),
        unit3: _text(ProductFormFields.unit3),
        factor3: _text(ProductFormFields.factor3),
        displayPrice: _text(ProductFormFields.displayPrice),
        wholesalePrice: _text(ProductFormFields.wholesalePrice),
        quantityPrice: _text(ProductFormFields.quantityPrice),
        quantityThreshold: _text(ProductFormFields.quantityThreshold),
        minimumStock: _text(ProductFormFields.minimumStock),
        barcode: _text(ProductFormFields.barcode),
      );

  /// يمسح الخطأ عند التعديل، ويعيد فحص التكرار فورًا للرمز والاسم.
  void _onFieldChanged(String key, String value) {
    setState(() {
      _errors.remove(key);
      if (key == ProductFormFields.code || key == ProductFormFields.name) {
        final duplicate = checkProductDuplicates(
          existingCodes: _existingCodes,
          existingNames: _existingNames,
          code: key == ProductFormFields.code ? value : '',
          name: key == ProductFormFields.name ? value : '',
        );
        final message = key == ProductFormFields.code
            ? duplicate.codeError
            : duplicate.nameError;
        if (message != null) _errors[key] = message;
      }
    });
  }

  Map<String, dynamic> _buildPayload(ProductFormDraft draft) {
    final payload = <String, dynamic>{
      'code': draft.code.trim(),
      'name': draft.name.trim(),
      'group': draft.group.trim(),
      'sub_group': draft.subGroup.trim(),
      'unit_1': draft.unit1.trim(),
      'display_price': parseProductNumber(draft.displayPrice),
    };

    void addText(String key, String value) {
      final trimmed = value.trim();
      if (trimmed.isNotEmpty) payload[key] = trimmed;
    }

    void addNumber(String key, String value) {
      final number = parseProductNumber(value);
      if (number != null) payload[key] = number;
    }

    if (draft.unit2.trim().isNotEmpty) {
      addText('unit_2', draft.unit2);
      addNumber('factor_2', draft.factor2);
    }
    if (draft.unit3.trim().isNotEmpty) {
      addText('unit_3', draft.unit3);
      addNumber('factor_3', draft.factor3);
    }
    addNumber('wholesale_price', draft.wholesalePrice);
    addNumber('quantity_price', draft.quantityPrice);
    addNumber('quantity_threshold', draft.quantityThreshold);
    addNumber('minimum_stock', draft.minimumStock);
    addText('barcode', draft.barcode);
    addText('origin', _text(_origin));
    addText('oem', _text(_oem));
    addText('notes', _text(_notes));
    return payload;
  }

  /// في التعديل يُرسل الخادم الحقول الاختيارية المفقودة كما هي، لذا نرسل
  /// القيم الفارغة صراحة لمسح ما حُذف من الحقول.
  Map<String, dynamic> _buildUpdatePayload(ProductFormDraft draft) {
    final payload = _buildPayload(draft);
    const clearableKeys = [
      'unit_2',
      'factor_2',
      'unit_3',
      'factor_3',
      'wholesale_price',
      'quantity_price',
      'quantity_threshold',
      'minimum_stock',
      'barcode',
      'origin',
      'oem',
      'notes',
    ];
    for (final key in clearableKeys) {
      payload.putIfAbsent(key, () => '');
    }
    final units = {draft.unit1.trim(), draft.unit2.trim(), draft.unit3.trim()}
      ..remove('');
    final currentQuantityUnit = (widget.product?.quantityUnit ?? '').trim();
    payload['quantity_unit'] =
        units.contains(currentQuantityUnit) ? currentQuantityUnit : '';
    return payload;
  }

  void _applyApiError(ApiException error) {
    final message = switch (error.code) {
      'PRODUCT_EXISTS' => 'رمز المادة مستخدم مسبقًا',
      'PRODUCT_NAME_DUPLICATE' => 'اسم المادة موجود مسبقًا',
      'PRODUCT_BARCODE_EXISTS' => 'الباركود مستخدم مسبقًا',
      _ => null,
    };
    if (message == null) {
      AppToast.show(context, error.message, isError: true);
      return;
    }
    final field = switch (error.code) {
      'PRODUCT_EXISTS' => ProductFormFields.code,
      'PRODUCT_NAME_DUPLICATE' => ProductFormFields.name,
      _ => ProductFormFields.barcode,
    };
    setState(() => _errors = {field: message});
    AppToast.show(context, message, isError: true);
  }

  void _afterSaved({required bool addAnother}) {
    if (_isEdit) {
      AppToast.show(context, 'تم تعديل المادة بنجاح');
      Navigator.of(context).pop(true);
      return;
    }
    final code = _text(ProductFormFields.code).trim();
    final name = _text(ProductFormFields.name).trim();
    _savedCodes.add(code);
    _savedNames.add(name);
    AppToast.show(context, 'تمت إضافة المادة بنجاح');
    if (!addAnother) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _errors = {};
      _imageBytes = null;
      for (final entry in _controllers.entries) {
        if (!_keysKeptOnAddAnother.contains(entry.key)) {
          entry.value.clear();
        }
      }
    });
    _focusNodes[ProductFormFields.code]?.requestFocus();
  }

  Future<void> _save({required bool addAnother}) async {
    if (_saving) return;
    final draft = _draft();
    final errors = Map<String, String>.from(validateProductDraft(draft));
    final duplicate = checkProductDuplicates(
      existingCodes: _existingCodes,
      existingNames: _existingNames,
      code: draft.code,
      name: draft.name,
    );
    if (duplicate.codeError != null) {
      errors[ProductFormFields.code] = duplicate.codeError!;
    }
    if (duplicate.nameError != null) {
      errors[ProductFormFields.name] = duplicate.nameError!;
    }
    if (errors.isNotEmpty) {
      setState(() => _errors = errors);
      AppToast.show(context, 'يرجى تصحيح الحقول المحددة', isError: true);
      return;
    }

    setState(() {
      _errors = {};
      _saving = true;
    });
    try {
      final payload =
          _isEdit ? _buildUpdatePayload(draft) : _buildPayload(draft);
      final imageBytes = _imageBytes;
      if (imageBytes != null) {
        final png = await compute(encodeProductImagePng, imageBytes);
        if (png == null) {
          if (mounted)
            AppToast.show(context, 'تعذر قراءة الصورة', isError: true);
          return;
        }
        payload['image_base64'] = base64Encode(png);
      }

      final response = _isEdit
          ? await ApiService().products.updateProduct(payload)
          : await ApiService().products.createProduct(payload);
      if (!mounted) return;
      final ok = response['ok'] == true || response['success'] == true;
      if (!ok) {
        AppToast.show(
          context,
          response['message']?.toString() ??
              (_isEdit ? 'تعذر تعديل المادة' : 'تعذر إضافة المادة'),
          isError: true,
        );
        return;
      }
      _afterSaved(addAnother: addAnother);
    } on ApiException catch (error) {
      if (mounted) _applyApiError(error);
    } catch (_) {
      if (mounted) {
        AppToast.show(context, 'تعذر الاتصال بالخادم', isError: true);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool> _confirmDiscard() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تجاهل البيانات؟'),
        content: const Text('هناك بيانات غير محفوظة. هل تريد الخروج دون حفظ؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('متابعة الإدخال'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('تجاهل'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _handleExit() async {
    if (!_isDirty) {
      Navigator.of(context).pop();
      return;
    }
    final discard = await _confirmDiscard();
    if (discard && mounted) Navigator.of(context).pop();
  }

  Future<void> _pickImage() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('الكاميرا'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('المعرض'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    try {
      final file = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1024,
        maxHeight: 1024,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() => _imageBytes = bytes);
    } catch (_) {
      if (mounted) AppToast.show(context, 'تعذر اختيار الصورة', isError: true);
    }
  }

  InputDecoration _decoration(String label,
      {bool required = false, String? error}) {
    return InputDecoration(
      labelText: required ? '$label *' : label,
      errorText: error,
      isDense: true,
      border: const OutlineInputBorder(),
    );
  }

  Widget _textField(
    String key,
    String label, {
    bool required = false,
    TextInputType? keyboard,
    List<TextInputFormatter>? formatters,
    bool readOnly = false,
  }) {
    return TextFormField(
      controller: _controllers[key],
      keyboardType: keyboard,
      inputFormatters: formatters,
      readOnly: readOnly,
      enabled: !_saving,
      decoration: _decoration(label, required: required, error: _errors[key]),
      onChanged: (value) => _onFieldChanged(key, value),
    );
  }

  Widget _numberField(String key, String label, {bool required = false}) {
    return _textField(
      key,
      label,
      required: required,
      keyboard: const TextInputType.numberWithOptions(decimal: true),
      formatters: [const ProductNumberInputFormatter()],
    );
  }

  Widget _autocompleteField(
    String key,
    String label,
    List<String> options, {
    bool required = false,
  }) {
    final controller = _controllers[key]!;
    return RawAutocomplete<String>(
      textEditingController: controller,
      focusNode: _focusNodes[key],
      optionsBuilder: (value) {
        final query = normalizeProductKey(value.text);
        if (query.isEmpty) return options;
        return options.where((o) => normalizeProductKey(o).contains(query));
      },
      displayStringForOption: (option) => option,
      onSelected: (option) {
        controller.text = option;
        _onFieldChanged(key, option);
      },
      fieldViewBuilder: (context, textController, focusNode, onSubmitted) {
        return TextFormField(
          controller: textController,
          focusNode: focusNode,
          enabled: !_saving,
          decoration:
              _decoration(label, required: required, error: _errors[key]),
          onChanged: (value) => _onFieldChanged(key, value),
          onFieldSubmitted: (_) => onSubmitted(),
        );
      },
      optionsViewBuilder: (context, onSelected, matches) {
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: 220,
                maxWidth: MediaQuery.sizeOf(context).width - 48,
              ),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: matches.length,
                itemBuilder: (_, index) {
                  final option = matches.elementAt(index);
                  return ListTile(
                    dense: true,
                    title: Text(option),
                    onTap: () => onSelected(option),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _section(String title, List<Widget> children) {
    final spaced = <Widget>[];
    for (final child in children) {
      spaced
        ..add(child)
        ..add(const SizedBox(height: 10));
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            ...spaced,
          ],
        ),
      ),
    );
  }

  Widget _imageSection() {
    final bytes = _imageBytes;
    final existingUrl = _isEdit ? (widget.product?.imageUrl?.trim() ?? '') : '';
    if (bytes == null && existingUrl.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProductImageWidget(
            imageUrl: existingUrl,
            height: 180,
            fit: BoxFit.contain,
            borderRadius: BorderRadius.circular(8),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton.icon(
                onPressed: _saving ? null : _pickImage,
                icon: const Icon(Icons.swap_horiz),
                label: const Text('استبدال'),
              ),
            ],
          ),
        ],
      );
    }
    if (bytes == null) {
      return OutlinedButton.icon(
        onPressed: _saving ? null : _pickImage,
        icon: const Icon(Icons.add_a_photo_outlined),
        label: const Text('اختيار صورة (اختياري)'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProductImageWidget(
          imageUrl: null,
          imageBytes: bytes,
          productName: _controllers[ProductFormFields.name]?.text,
          productCode: _controllers[ProductFormFields.code]?.text,
          height: 180,
          fit: BoxFit.contain,
          borderRadius: BorderRadius.circular(8),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton.icon(
              onPressed: _saving ? null : _pickImage,
              icon: const Icon(Icons.swap_horiz),
              label: const Text('استبدال'),
            ),
            TextButton.icon(
              onPressed:
                  _saving ? null : () => setState(() => _imageBytes = null),
              icon: const Icon(Icons.delete_outline),
              label: Text(_isEdit ? 'تراجع' : 'حذف'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _bottomActions() {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _saving ? null : _handleExit,
                child: const Text('إلغاء'),
              ),
            ),
            const SizedBox(width: 8),
            if (!_isEdit) ...[
              Expanded(
                child: OutlinedButton(
                  onPressed: _saving ? null : () => _save(addAnother: true),
                  child: const FittedBox(child: Text('حفظ وإضافة أخرى')),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: FilledButton(
                onPressed: _saving ? null : () => _save(addAnother: false),
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(_isEdit ? 'حفظ التعديلات' : 'حفظ'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final allowed = _isEdit
        ? PermissionHelper.canEditProduct(widget.role)
        : PermissionHelper.canAddProduct(widget.role);
    if (!allowed) {
      return Scaffold(
        appBar: AppBar(title: Text(_title)),
        body: Center(
          child: Text(_isEdit
              ? 'ليست لديك صلاحية تعديل المواد'
              : 'ليست لديك صلاحية إضافة المواد'),
        ),
      );
    }

    final groups = _optionsFor((p) => p.group);
    final subGroups = _optionsFor((p) => p.subGroup);
    final units = _optionsFor((p) => p.unit);

    return PopScope(
      canPop: !_isDirty,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _handleExit();
      },
      child: Scaffold(
        appBar: AppBar(title: Text(_title)),
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _section('البيانات الأساسية', [
                _textField(ProductFormFields.code, 'رمز المادة',
                    required: true, readOnly: _isEdit),
                _textField(ProductFormFields.name, 'اسم المادة',
                    required: true),
                _autocompleteField(
                    ProductFormFields.group, 'المجموعة الأساسية', groups,
                    required: true),
                _autocompleteField(
                    ProductFormFields.subGroup, 'المجموعة الفرعية', subGroups,
                    required: true),
                _autocompleteField(
                    ProductFormFields.unit1, 'الوحدة الأولى', units,
                    required: true),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: _autocompleteField(
                          ProductFormFields.unit2, 'الوحدة الثانية', units),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _numberField(ProductFormFields.factor2, 'المعامل'),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: _autocompleteField(
                          ProductFormFields.unit3, 'الوحدة الثالثة', units),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _numberField(ProductFormFields.factor3, 'المعامل'),
                    ),
                  ],
                ),
                _textField(ProductFormFields.barcode, 'الباركود'),
              ]),
              _section('بيانات الأسعار', [
                _numberField(ProductFormFields.displayPrice, 'السعر',
                    required: true),
                _numberField(ProductFormFields.wholesalePrice, 'سعر الجملة'),
                _numberField(ProductFormFields.quantityPrice, 'سعر الكمية'),
                _numberField(ProductFormFields.quantityThreshold, 'عدد الكمية'),
              ]),
              _section('بيانات إضافية', [
                _textField(_oem, 'OEM'),
                _textField(_origin, 'المنشأ'),
                _numberField(
                    ProductFormFields.minimumStock, 'الحد الأدنى للمخزون'),
                _textField(_notes, 'ملاحظات'),
              ]),
              _section('صورة المادة', [_imageSection()]),
            ],
          ),
        ),
        bottomNavigationBar: _bottomActions(),
      ),
    );
  }
}
