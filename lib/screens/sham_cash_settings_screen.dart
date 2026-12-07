import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/api_service.dart';
import '../services/sham_cash_service.dart';
import '../utils/app_toast.dart';
import '../utils/permissions.dart';

class ShamCashSettingsScreen extends StatefulWidget {
  const ShamCashSettingsScreen({super.key, required this.session});
  final Map<String, dynamic> session;

  @override
  State<ShamCashSettingsScreen> createState() => _ShamCashSettingsScreenState();
}

class _ShamCashSettingsScreenState extends State<ShamCashSettingsScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _identifier = TextEditingController();
  Uint8List? _image;
  bool _hasImage = false;
  bool _removeImage = false;
  bool _newImage = false;
  bool _enabled = false;
  bool _loading = true;
  bool _saving = false;
  String _version = '';
  String? _error;

  bool get _isAdmin =>
      PermissionHelper.fromString(widget.session['role']?.toString() ?? '') ==
      AppRole.admin;
  String get _cleanId => _identifier.text.replaceAll(RegExp(r'\s'), '');

  @override
  void initState() {
    super.initState();
    _identifier.addListener(_changed);
    if (_isAdmin) {
      _load();
    } else {
      _loading = false;
      _error = 'هذه الإعدادات متاحة للمدير العام فقط';
    }
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _identifier.removeListener(_changed);
    _identifier.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response =
          await ApiService().post({'action': 'sham_cash_get'}, useCache: false);
      final raw = response['settings'];
      if (raw is! Map) {
        throw const FormatException('استجابة الإعدادات غير صالحة');
      }
      final data = Map<String, dynamic>.from(raw);
      Uint8List? image;
      final imageVersion = data['image_version']?.toString() ?? '';
      if (data['has_image'] == true && imageVersion.isNotEmpty) {
        try {
          final result = await ApiService().post(
              {'action': 'sham_cash_image', 'image_version': imageVersion},
              useCache: false);
          image = base64Decode(result['image_base64'] as String);
        } on ApiException catch (error) {
          if (!mounted) return;
          AppToast.show(context, error.message, isError: true);
        }
      }
      if (!mounted) return;
      _name.text = data['account_name']?.toString() ?? '';
      _identifier.text = data['identifier']?.toString() ?? '';
      setState(() {
        _enabled = data['enabled'] == true;
        _hasImage = data['has_image'] == true;
        _image = image;
        _version = data['version']?.toString() ?? '';
        _removeImage = false;
        _newImage = false;
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'تعذر تحميل الإعدادات: $error';
        });
      }
    }
  }

  Future<void> _pick(ImageSource source) async {
    try {
      final file = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 95,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final png = bytes.length >= 8 &&
          const [137, 80, 78, 71, 13, 10, 26, 10]
              .asMap()
              .entries
              .every((e) => bytes[e.key] == e.value);
      final jpg = bytes.length >= 3 &&
          bytes[0] == 255 &&
          bytes[1] == 216 &&
          bytes[2] == 255;
      if ((!png && !jpg) || bytes.length > 512 * 1024) {
        throw const FormatException(
            'اختر صورة PNG أو JPG لا تتجاوز 512 كيلوبايت بعد الضغط');
      }
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final width = frame.image.width;
      final height = frame.image.height;
      frame.image.dispose();
      codec.dispose();
      if (width < 256 || height < 256) {
        throw const FormatException(
            'يجب ألا يقل عرض الصورة وارتفاعها عن 256 بكسل');
      }
      if (mounted) {
        setState(() {
          _image = bytes;
          _hasImage = true;
          _newImage = true;
          _removeImage = false;
        });
      }
    } catch (error) {
      if (mounted) {
        AppToast.show(
          context,
          'تعذر اختيار الصورة: $error',
          isError: true,
        );
      }
    }
  }

  Future<void> _save() async {
    if (!_isAdmin || !_form.currentState!.validate()) return;
    if (_enabled && (!_hasImage || _removeImage)) {
      AppToast.show(context, 'أضف صورة QR قبل التفعيل');
      return;
    }
    setState(() => _saving = true);
    try {
      await ApiService().post({
        'action': 'sham_cash_update',
        'account_name': _name.text.trim(),
        'identifier': _cleanId,
        'enabled': _enabled,
        'expected_version': _version,
        'remove_image': _removeImage,
        if (_newImage && _image != null) 'image_base64': base64Encode(_image!),
      }, useCache: false);
      ShamCashService.changes.value++;
      if (!mounted) return;
      AppToast.show(context, 'تم حفظ إعدادات شام كاش');
      await _load();
    } on ApiException catch (error) {
      if (mounted) {
        AppToast.show(context, error.message, isError: true);
        ShamCashService.changes.value++;
        await _load();
      }
    } catch (error) {
      if (mounted) {
        AppToast.show(
          context,
          'تعذر حفظ الإعدادات: $error',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('إعدادات شام كاش')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_error!, textAlign: TextAlign.center),
                  if (_isAdmin)
                    TextButton(
                        onPressed: _load, child: const Text('إعادة المحاولة')),
                ]))
              : Form(
                  key: _form,
                  child: ListView(padding: const EdgeInsets.all(16), children: [
                    SwitchListTile(
                      title: const Text('تفعيل شام كاش'),
                      value: _enabled,
                      onChanged: _saving
                          ? null
                          : (value) => setState(() => _enabled = value),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _name,
                      maxLength: 120,
                      decoration: const InputDecoration(
                          labelText: 'اسم الحساب',
                          border: OutlineInputBorder()),
                      validator: (value) =>
                          _enabled && (value?.trim().isEmpty ?? true)
                              ? 'أدخل اسم الحساب'
                              : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _identifier,
                      textDirection: TextDirection.ltr,
                      decoration: InputDecoration(
                        labelText: 'المعرّف',
                        border: const OutlineInputBorder(),
                        counterText: '${_cleanId.length} / 32',
                      ),
                      validator: (_) {
                        if (_cleanId.isEmpty && !_enabled) return null;
                        if (!RegExp(r'^[A-Za-z0-9]{32}$').hasMatch(_cleanId)) {
                          return 'أدخل 32 حرفًا إنجليزيًا أو رقمًا بالضبط';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    if (_image != null)
                      Center(
                          child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16)),
                        child: Image.memory(_image!,
                            width: 220, height: 220, fit: BoxFit.contain),
                      ))
                    else if (_hasImage && !_removeImage)
                      const Text(
                          'تعذرت معاينة الصورة الحالية؛ يمكن استبدالها أو حذفها.'),
                    const SizedBox(height: 8),
                    Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        children: [
                          TextButton.icon(
                              onPressed: _saving
                                  ? null
                                  : () => _pick(ImageSource.gallery),
                              icon: const Icon(Icons.photo_library_outlined),
                              label: const Text('المعرض')),
                          TextButton.icon(
                              onPressed: _saving
                                  ? null
                                  : () => _pick(ImageSource.camera),
                              icon: const Icon(Icons.camera_alt_outlined),
                              label: const Text('الكاميرا')),
                          if (_hasImage && !_removeImage)
                            TextButton.icon(
                                onPressed: _saving
                                    ? null
                                    : () => setState(() {
                                          _image = null;
                                          _removeImage = true;
                                          _hasImage = false;
                                          _newImage = false;
                                        }),
                                icon: const Icon(Icons.delete_outline),
                                label: const Text('حذف الصورة')),
                        ]),
                    const Text(
                        'تحقق من وضوح الرمز بمسحه قبل الحفظ. لا يسجّل التطبيق التحويل تلقائيًا.',
                        textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton(
                        onPressed: _saving ? null : _save,
                        child: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ')),
                  ]),
                ),
    );
  }
}
