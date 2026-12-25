import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../services/public_app_content.dart';
import '../utils/app_toast.dart';
import '../utils/permissions.dart';

class ContactSettingsScreen extends StatefulWidget {
  const ContactSettingsScreen({super.key, required this.session});

  final Map<String, dynamic> session;

  @override
  State<ContactSettingsScreen> createState() => _ContactSettingsScreenState();
}

class _ContactSettingsScreenState extends State<ContactSettingsScreen> {
  static const _fields = <(String, String, TextInputType)>[
    ('company_name', 'اسم الشركة', TextInputType.text),
    ('phone', 'رقم الاتصال الدولي (+... )', TextInputType.phone),
    ('whatsapp', 'رقم واتساب الدولي (+... )', TextInputType.phone),
    ('facebook', 'رابط فيسبوك HTTPS', TextInputType.url),
    ('telegram', 'رابط تيليجرام HTTPS', TextInputType.url),
    ('instagram', 'رابط إنستغرام HTTPS', TextInputType.url),
    ('email', 'البريد الإلكتروني', TextInputType.emailAddress),
    ('working_hours', 'ساعات العمل', TextInputType.text),
    ('address', 'العنوان', TextInputType.streetAddress),
    ('location_name', 'اسم الموقع الظاهر للمستخدم', TextInputType.text),
    ('location_url', 'رابط الموقع على الخرائط HTTPS', TextInputType.url),
    ('support_hours', 'ساعات الدعم', TextInputType.text),
    ('expected_response_time', 'زمن الرد المتوقع', TextInputType.text),
    ('extra_name', 'اسم قناة إضافية', TextInputType.text),
    ('extra_value', 'رابط أو قيمة القناة الإضافية', TextInputType.url),
  ];

  final _formKey = GlobalKey<FormState>();
  final _controllers = <String, TextEditingController>{};
  final _termsController = TextEditingController();
  final _privacyController = TextEditingController();
  final _faqController = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  bool _populating = false;
  String? _error;
  String? _refreshNotice;
  String? _cacheError;
  String? _lastUpdated;
  late String _savedSnapshot;
  int _loadGeneration = 0;

  bool get _isAdmin =>
      PermissionHelper.fromString(widget.session['role']?.toString() ?? '') ==
      AppRole.admin;

  @override
  void initState() {
    super.initState();
    for (final (key, _, _) in _fields) {
      _controllers[key] = TextEditingController();
      _controllers[key]!.addListener(_onFieldChanged);
    }
    _termsController.addListener(_onFieldChanged);
    _privacyController.addListener(_onFieldChanged);
    _faqController.addListener(_onFieldChanged);
    _savedSnapshot = _snapshot;
    unawaited(_load(initial: true));
  }

  @override
  void dispose() {
    _loadGeneration++;
    for (final controller in _controllers.values) {
      controller.removeListener(_onFieldChanged);
      controller.dispose();
    }
    _termsController.removeListener(_onFieldChanged);
    _privacyController.removeListener(_onFieldChanged);
    _faqController.removeListener(_onFieldChanged);
    _termsController.dispose();
    _privacyController.dispose();
    _faqController.dispose();
    super.dispose();
  }

  Future<void> _load({bool initial = false}) async {
    if ((_loading && !initial) || _saving) return;
    final generation = ++_loadGeneration;
    final requestToken = ApiService().token;
    final requestUser = ApiService().currentUser?['user_id'] ??
        ApiService().currentUser?['username'];
    setState(() {
      _loading = true;
      _error = null;
      _refreshNotice = null;
      _cacheError = null;
    });
    try {
      final cached = await PublicAppContent.readCache();
      if (!mounted ||
          generation != _loadGeneration ||
          requestToken != ApiService().token ||
          requestUser !=
              (ApiService().currentUser?['user_id'] ??
                  ApiService().currentUser?['username'])) {
        return;
      }
      if (cached != null && !_isDirty) _populate(cached);
    } catch (_) {
      // Continue with the authoritative server request.
    }
    try {
      final content = await PublicAppContent.refresh(
        onCacheError: (error) {
          if (mounted &&
              generation == _loadGeneration &&
              requestToken == ApiService().token &&
              requestUser ==
                  (ApiService().currentUser?['user_id'] ??
                      ApiService().currentUser?['username'])) {
            setState(() => _cacheError = error.toString());
          }
        },
      );
      if (!mounted ||
          generation != _loadGeneration ||
          requestToken != ApiService().token ||
          requestUser !=
              (ApiService().currentUser?['user_id'] ??
                  ApiService().currentUser?['username'])) {
        return;
      }

      final serverSnapshot = jsonEncode({
        for (final (key, _, _) in _fields)
          key: _asMap(content['contact_info'])[key]?.toString() ?? '',
        'terms': _asMap(content['legal_content'])['terms']?.toString() ?? '',
        'privacy':
            _asMap(content['legal_content'])['privacy_policy']?.toString() ??
                '',
        'faq': const JsonEncoder.withIndent('  ')
            .convert(content['faq'] is List ? content['faq'] : const []),
      });

      if (_isDirty && serverSnapshot != _savedSnapshot) {
        final replace = await _confirmReplaceChanges();
        if (!mounted) return;
        if (replace) {
          _populate(content, force: true);
        } else {
          // Update the saved snapshot to the new server version while keeping user's text.
          // This allows _isDirty to accurately reflect changes against the NEW server state.
          _lastUpdated = content['last_updated']?.toString();
          _savedSnapshot = serverSnapshot;
          setState(() => _refreshNotice =
              'تم تحديث بيانات الخادم؛ بقيت تعديلاتك محفوظة للمراجعة.');
        }
      } else {
        _populate(content);
      }
      setState(() {
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted ||
          generation != _loadGeneration ||
          requestToken != ApiService().token ||
          requestUser !=
              (ApiService().currentUser?['user_id'] ??
                  ApiService().currentUser?['username'])) {
        return;
      }
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  String get _snapshot => jsonEncode({
        for (final (key, _, _) in _fields) key: _controllers[key]?.text ?? '',
        'terms': _termsController.text,
        'privacy': _privacyController.text,
        'faq': _faqController.text,
      });

  bool get _isDirty => _snapshot != _savedSnapshot;

  void _onFieldChanged() {
    if (mounted && !_populating) {
      setState(() {
        _refreshNotice = null;
      });
    }
  }

  Future<bool> _confirmReplaceChanges() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('استبدال التعديلات؟'),
          content: const Text(
              'لديك تعديلات محلية غير محفوظة. هل تريد استبدالها ببيانات الخادم؟'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('الاحتفاظ بتعديلاتي'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('استبدال'),
            ),
          ],
        ),
      ) ??
      false;

  void _populate(Map<String, dynamic> content, {bool force = false}) {
    if (_isDirty && !force) return;
    final contact = _asMap(content['contact_info']);
    final legal = _asMap(content['legal_content']);
    _populating = true;
    try {
      for (final (key, _, _) in _fields) {
        _controllers[key]!.text = (contact[key] ?? '').toString();
      }
      _termsController.text = (legal['terms'] ?? '').toString();
      _privacyController.text = (legal['privacy_policy'] ?? '').toString();
      final faq = content['faq'];
      _faqController.text = const JsonEncoder.withIndent('  ')
          .convert(faq is List ? faq : const []);
      _lastUpdated = content['last_updated']?.toString();
      _savedSnapshot = _snapshot;
    } finally {
      _populating = false;
    }
    if (mounted) setState(() {});
  }

  Map<String, dynamic> _asMap(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : {};

  String? _validateField(String key, String value) {
    final text = value.trim();
    if (text.isEmpty) return null;
    if ((key == 'phone' || key == 'whatsapp') &&
        !RegExp(r'^\+[1-9]\d{7,14}$').hasMatch(text)) {
      return 'استخدم الصيغة الدولية مثل +963...';
    }
    if (key == 'email' &&
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(text)) {
      return 'أدخل بريدًا إلكترونيًا صحيحًا';
    }
    if (const {'facebook', 'telegram', 'instagram'}.contains(key)) {
      final uri = Uri.tryParse(text);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
        return 'أدخل رابط HTTPS صالحًا';
      }
      final hosts = {
        'facebook': {'facebook.com', 'www.facebook.com'},
        'telegram': {'t.me', 'www.t.me', 'telegram.me', 'www.telegram.me'},
        'instagram': {'instagram.com', 'www.instagram.com'},
      }[key]!;
      if (!hosts.contains(uri.host.toLowerCase())) {
        return 'استخدم رابط القناة المحددة';
      }
    }
    if (key == 'location_url') {
      final uri = Uri.tryParse(text);
      const mapHosts = {
        'maps.app.goo.gl',
        'maps.google.com',
        'goo.gl',
        'google.com',
        'www.google.com',
        'maps.apple.com',
        'openstreetmap.org',
        'www.openstreetmap.org',
      };
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host.isEmpty ||
          !mapHosts.contains(uri.host.toLowerCase()) ||
          (uri.host.toLowerCase() == 'goo.gl' &&
              !uri.path.toLowerCase().startsWith('/maps'))) {
        return 'أدخل رابط خرائط HTTPS صالحًا';
      }
    }
    if (key == 'extra_value' && text.startsWith('http')) {
      final uri = Uri.tryParse(text);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
        return 'الرابط يجب أن يستخدم HTTPS';
      }
    }
    return null;
  }

  Future<void> _save() async {
    if (!_isAdmin) {
      _message('تعديل إعدادات التواصل متاح للمدير فقط.');
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    if (_lastUpdated == null && _error != null) {
      _message('يجب تحميل البيانات بنجاح مرة واحدة على الأقل قبل الحفظ.',
          isError: true);
      return;
    }
    dynamic faq;
    try {
      faq = jsonDecode(_faqController.text.trim().isEmpty
          ? '[]'
          : _faqController.text.trim());
      if (faq is! List) throw const FormatException();
    } catch (_) {
      _message('الأسئلة الشائعة يجب أن تكون قائمة JSON من السؤال والجواب.',
          isError: true);
      return;
    }
    setState(() => _saving = true);
    _cacheError = null;
    try {
      final contact = {
        for (final (key, _, _) in _fields) key: _controllers[key]!.text.trim(),
      };
      final settings = await PublicAppContent.save({
        'contact_info': contact,
        'legal_content': {
          'terms': _termsController.text.trim(),
          'privacy_policy': _privacyController.text.trim(),
        },
        'faq': faq,
      }, expectedLastUpdated: _lastUpdated, onCacheError: (error) {
        _cacheError = error.toString();
      });
      if (!mounted) return;
      _populate(settings);
      _message(_cacheError == null
          ? 'تم حفظ بيانات التواصل ومحتوى التطبيق.'
          : 'تم الحفظ على الخادم، لكن تعذر تحديث النسخة المحلية: $_cacheError');
    } catch (error) {
      if (mounted) {
        final conflict =
            error is ApiException && error.code == 'APP_SETTINGS_CONFLICT';
        _message(
          conflict
              ? 'تغيرت الإعدادات على الخادم؛ أعد تحميلها وراجع تعديلاتك قبل الحفظ.'
              : 'تعذر حفظ الإعدادات: $error',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _preview() async {
    final contact = {
      for (final (key, _, _) in _fields) key: _controllers[key]!.text.trim(),
    };
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('معاينة بيانات التواصل'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (key, label, _) in _fields)
                  if ((contact[key] ?? '').isNotEmpty)
                    ListTile(
                      dense: true,
                      title: Text(label),
                      subtitle: Text(contact[key]!),
                    ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إغلاق'),
          ),
        ],
      ),
    );
  }

  void _message(String value, {bool isError = false}) {
    AppToast.show(context, value, isError: isError);
  }

  @override
  Widget build(BuildContext context) {
    if (!_isAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('بيانات التواصل')),
        body: const Center(child: Text('هذه الإعدادات متاحة للمدير فقط.')),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('بيانات التواصل ومحتوى التطبيق')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_error != null)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.cloud_off_outlined),
                        title: const Text('تعذر تحديث البيانات من الخادم'),
                        subtitle: Text(_error!),
                        trailing: IconButton(
                          onPressed: _load,
                          icon: const Icon(Icons.refresh),
                        ),
                      ),
                    ),
                  if (_refreshNotice != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(_refreshNotice!),
                    ),
                  if (_cacheError != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        'تعذر تحديث النسخة المحلية: $_cacheError',
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                  if (_isDirty)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: Text('توجد تعديلات محلية غير محفوظة.'),
                    ),
                  const Text(
                    'اترك القناة فارغة لإخفائها. أرقام الهاتف يجب أن تكون دولية، وروابط التواصل HTTPS.',
                  ),
                  const SizedBox(height: 12),
                  for (final (key, label, keyboard) in _fields) ...[
                    TextFormField(
                      controller: _controllers[key],
                      keyboardType: keyboard,
                      enabled: !_saving && !_loading,
                      maxLines: key == 'address' ? 2 : 1,
                      decoration: InputDecoration(
                        labelText: label,
                        border: const OutlineInputBorder(),
                      ),
                      validator: (value) => _validateField(key, value ?? ''),
                    ),
                    const SizedBox(height: 12),
                  ],
                  const Divider(height: 28),
                  TextFormField(
                    controller: _termsController,
                    enabled: !_saving && !_loading,
                    minLines: 3,
                    maxLines: 8,
                    maxLength: 8000,
                    decoration: const InputDecoration(
                      labelText: 'شروط الاستخدام',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _privacyController,
                    enabled: !_saving && !_loading,
                    minLines: 3,
                    maxLines: 8,
                    maxLength: 8000,
                    decoration: const InputDecoration(
                      labelText: 'سياسة الخصوصية',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _faqController,
                    enabled: !_saving && !_loading,
                    minLines: 4,
                    maxLines: 12,
                    decoration: const InputDecoration(
                      labelText: 'الأسئلة الشائعة بصيغة JSON',
                      helperText:
                          '[{"question":"كيف أتابع طلبي؟","answer":"افتح صفحة طلباتي."}]',
                      border: OutlineInputBorder(),
                      alignLabelWithHint: true,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _saving || _loading ? null : _preview,
                        icon: const Icon(Icons.visibility_outlined),
                        label: const Text('معاينة التواصل'),
                      ),
                      FilledButton.icon(
                        onPressed:
                            _saving || _loading || !_isDirty ? null : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.save_outlined),
                        label: const Text('حفظ'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}
