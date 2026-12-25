import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../services/api_service.dart';
import '../services/sham_cash_service.dart';
import '../utils/app_toast.dart';
import '../utils/permissions.dart';

@visibleForTesting
String? shamCashImageDimensionsError(int width, int height) {
  if (width < 256 || height < 256) {
    return 'يجب ألا يقل عرض الصورة وارتفاعها عن 256 بكسل';
  }
  if (width > 1600 || height > 1600) {
    return 'يجب ألا يتجاوز عرض الصورة أو ارتفاعها 1600 بكسل';
  }
  final larger = width > height ? width : height;
  final smaller = width < height ? width : height;
  if (smaller * 10 < larger * 9) {
    return 'يجب أن تكون الصورة مربعة تقريبًا، بفارق لا يتجاوز 10%';
  }
  return null;
}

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
  bool _picking = false;
  bool _conflict = false;
  String _version = '';
  String? _error;
  String? _saveError;
  int _loadGeneration = 0;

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

  void _changed() {
    if (mounted) {
      setState(() {
        _saveError = null;
      });
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    _identifier.removeListener(_changed);
    _identifier.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_saving || _picking) return;
    final generation = ++_loadGeneration;
    final requestToken = ApiService().token;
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
          final base64 = result['image_base64'];
          if (base64 is String && base64.isNotEmpty) {
            image = base64Decode(base64);
          }
        } catch (error) {
          debugPrint('Sham Cash image decode failed: $error');
          // We don't throw here to allow the rest of the settings to load
        }
      }
      if (!mounted ||
          generation != _loadGeneration ||
          requestToken != ApiService().token) {
        return;
      }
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
        _conflict = false;
        _saveError = null;
      });
    } catch (error) {
      if (mounted &&
          generation == _loadGeneration &&
          requestToken == ApiService().token) {
        setState(() {
          _loading = false;
          _error = 'تعذر تحميل الإعدادات: $error';
        });
      }
    }
  }

  Future<void> _pick(ImageSource source) async {
    if (_picking || _saving) return;
    final requestToken = ApiService().token;
    setState(() => _picking = true);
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
            'اختر صورة PNG أو JPG لا يتجاوز حجمها 512 كيلوبايت');
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        try {
          final error =
              shamCashImageDimensionsError(descriptor.width, descriptor.height);
          if (error != null) throw FormatException(error);
        } finally {
          descriptor.dispose();
        }
      } finally {
        buffer.dispose();
      }
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final frame = await codec.getNextFrame();
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
      if (mounted && requestToken == ApiService().token) {
        setState(() {
          _image = bytes;
          _hasImage = true;
          _newImage = true;
          _removeImage = false;
          _saveError = null;
          _conflict = false;
        });
      }
    } on FormatException catch (error) {
      if (mounted && requestToken == ApiService().token) {
        AppToast.show(
          context,
          error.message,
          isError: true,
        );
      }
    } on PlatformException catch (error) {
      debugPrint('Sham Cash image picker failed: ${error.code}');
      if (mounted && requestToken == ApiService().token) {
        AppToast.show(context,
            'تعذر فتح الكاميرا أو المعرض؛ تحقق من الأذونات وحاول مجددًا.',
            isError: true);
      }
    } catch (error) {
      debugPrint('Sham Cash image selection failed: $error');
      if (mounted && requestToken == ApiService().token) {
        AppToast.show(
            context, 'تعذر قراءة الصورة؛ اختر ملفًا آخر وحاول مجددًا.',
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _save() async {
    if (!_isAdmin || _picking || _saving || !_form.currentState!.validate()) {
      return;
    }
    if (_enabled && (!_hasImage || _removeImage)) {
      AppToast.show(context, 'أضف صورة QR قبل التفعيل');
      return;
    }
    final submission = <String, dynamic>{
      'account_name': _name.text.trim(),
      'identifier': _cleanId,
      'enabled': _enabled,
      'remove_image': _removeImage,
      'has_image': _hasImage && !_removeImage,
      'expected_version': _version,
    };
    setState(() => _saving = true);
    try {
      await ApiService().post({
        'action': 'sham_cash_update',
        'account_name': submission['account_name'],
        'identifier': submission['identifier'],
        'enabled': submission['enabled'],
        'expected_version': _version,
        'remove_image': submission['remove_image'],
        if (_newImage && _image != null) 'image_base64': base64Encode(_image!),
      }, useCache: false);
      await _saveSucceeded();
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.code == 'SHAM_CASH_CONFLICT') {
        setState(() {
          _conflict = true;
          _saveError = error.message;
        });
        AppToast.show(context, error.message, isError: true);
      } else if (error.transportFailure) {
        final verified = await _verifySubmission(submission);
        if (!mounted) return;
        if (verified == true) {
          await _saveSucceeded();
        } else {
          setState(() {
            _saveError = verified == false
                ? 'لم يتأكد حفظ الإعدادات. بقيت تعديلاتك محفوظة هنا؛ تحقق من النسخة الحالية قبل إعادة المحاولة.'
                : 'تعذر التحقق من نتيجة الحفظ. بقيت تعديلاتك محفوظة هنا؛ لا تعِد الإرسال قبل التحقق.';
          });
        }
      } else {
        setState(() {
          _saveError = error.message;
        });
        AppToast.show(context, error.message, isError: true);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _saveError = 'تعذر حفظ الإعدادات: $error');
        AppToast.show(context, 'تعذر حفظ الإعدادات: $error', isError: true);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool?> _verifySubmission(Map<String, dynamic> submission) async {
    try {
      final response =
          await ApiService().post({'action': 'sham_cash_get'}, useCache: false);
      final raw = response['settings'];
      if (raw is! Map) return null;
      final data = Map<String, dynamic>.from(raw);

      if (data['version'] != _version) {
        final match = data['account_name'] == submission['account_name'] &&
            data['identifier'] == submission['identifier'] &&
            data['enabled'] == submission['enabled'];
        return match;
      }
      return false;
    } catch (e) {
      debugPrint('Verification failed: $e');
      return null;
    }
  }

  // Adopts the server version without touching the user's unsaved draft.
  Future<void> _keepDraftAfterConflict() async {
    if (_saving) return;
    final requestToken = ApiService().token;
    try {
      final response =
          await ApiService().post({'action': 'sham_cash_get'}, useCache: false);
      final raw = response['settings'];
      if (raw is! Map) {
        throw const FormatException('استجابة الإعدادات غير صالحة');
      }
      final data = Map<String, dynamic>.from(raw);
      if (!mounted || requestToken != ApiService().token) return;
      setState(() {
        _version = data['version']?.toString() ?? '';
        _conflict = false;
        _saveError =
            'تم تحديث النسخة على الخادم؛ بقيت مسودتك كما هي. راجعها ثم احفظ.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _saveError = 'تعذر التحقق من النسخة الحالية: $error');
    }
  }

  Future<void> _saveSucceeded() async {
    ShamCashService.changes.value++;
    if (!mounted) return;
    AppToast.show(context, 'تم حفظ إعدادات شام كاش');
    // Instead of full _load() which might fail and show error screen,
    // we just refresh the local version and state.
    try {
      final response =
          await ApiService().post({'action': 'sham_cash_get'}, useCache: false);
      final raw = response['settings'];
      if (raw is Map) {
        final data = Map<String, dynamic>.from(raw);
        setState(() {
          _version = data['version']?.toString() ?? '';
          _newImage = false;
          _removeImage = false;
          _conflict = false;
          _saveError = null;
        });
      }
    } catch (_) {
      // If refresh fails, we still succeeded the save, so just let it be.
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
                    if (_saveError != null) ...[
                      MaterialBanner(
                        content: Text(_saveError!),
                        actions: [
                          if (_conflict)
                            TextButton(
                              onPressed: _saving || _picking ? null : _load,
                              child: const Text('إعادة تحميل النسخة الحالية'),
                            ),
                          if (_conflict)
                            TextButton(
                              onPressed:
                                  _saving ? null : _keepDraftAfterConflict,
                              child: const Text('الإبقاء على المسودة'),
                            ),
                          if (!_conflict)
                            TextButton(
                              onPressed: _saving || _picking
                                  ? null
                                  : () => setState(() => _saveError = null),
                              child: const Text('إغلاق'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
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
                      onChanged: (_) => _changed(),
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
                      onChanged: (_) => _changed(),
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
                            width: 220,
                            height: 220,
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => const Text(
                                'تعذرت معاينة الصورة الحالية؛ يمكن استبدالها أو حذفها.')),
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
                              onPressed: _saving || _picking
                                  ? null
                                  : () => _pick(ImageSource.gallery),
                              icon: const Icon(Icons.photo_library_outlined),
                              label: const Text('المعرض')),
                          TextButton.icon(
                              onPressed: _saving || _picking
                                  ? null
                                  : () => _pick(ImageSource.camera),
                              icon: const Icon(Icons.camera_alt_outlined),
                              label: const Text('الكاميرا')),
                          if (_hasImage && !_removeImage)
                            TextButton.icon(
                                onPressed: _saving || _picking
                                    ? null
                                    : () => setState(() {
                                          _image = null;
                                          _removeImage = true;
                                          _hasImage = false;
                                          _newImage = false;
                                          _saveError = null;
                                          _conflict = false;
                                        }),
                                icon: const Icon(Icons.delete_outline),
                                label: const Text('حذف الصورة')),
                        ]),
                    const Text(
                        'حالة التحقق: لم يُتحقق من تطابق محتوى QR مع المعرّف المكتوب. امسح الرمز بجهاز موثوق وتأكد من تطابقهما قبل التفعيل. لا يسجّل التطبيق التحويل تلقائيًا.',
                        textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton(
                        onPressed: _saving || _picking ? null : _save,
                        child: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ')),
                  ]),
                ),
    );
  }
}
