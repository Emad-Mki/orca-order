import 'package:flutter/material.dart';

import '../repositories/notification_repository.dart';
import '../utils/app_toast.dart';

class NotificationPreferencesScreen extends StatefulWidget {
  final NotificationRepository? repository;

  const NotificationPreferencesScreen({super.key, this.repository});

  @override
  State<NotificationPreferencesScreen> createState() =>
      _NotificationPreferencesScreenState();
}

class _NotificationPreferencesScreenState
    extends State<NotificationPreferencesScreen> {
  late final NotificationRepository _repository;
  List<Map<String, dynamic>> _categories = [];
  bool _loading = true;
  bool _saving = false;
  String? _error;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? NotificationRepository();
    _load();
  }

  Future<void> _load() async {
    if (_saving) return;
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final categories = await _repository.getPreferences();
      if (!mounted || generation != _loadGeneration || _saving) return;
      setState(() {
        _categories = categories;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _loadGeneration || _saving) return;
      setState(() {
        _loading = false;
        _error = 'تعذر تحميل تفضيلات الإشعارات. تحقق من اتصالك وحاول مجددًا.';
      });
    }
  }

  Future<void> _setEnabled(int index, bool enabled) async {
    if (_saving) return;
    final oldCategories = _categories;
    final category = Map<String, dynamic>.from(_categories[index]);
    category['enabled'] = enabled;
    ++_loadGeneration;
    setState(() {
      _saving = true;
      _categories = [..._categories]..[index] = category;
      _error = null;
    });
    try {
      final preferences = <String, bool>{
        for (final item in _categories)
          item['key'].toString(): item['enabled'] == true,
      };
      final updated = await _repository.savePreferences(preferences);
      if (!mounted) return;
      setState(() => _categories = updated);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _categories = oldCategories;
        _error = 'تعذر حفظ التفضيل. أعد المحاولة.';
      });
      AppToast.show(context, 'تعذر حفظ تفضيل الإشعارات', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الإشعارات')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    'اختر فئات التنبيهات الفورية التي تريد استلامها. '
                    'ستبقى الأحداث محفوظة في مركز الإشعارات.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  if (_saving) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    MaterialBanner(
                      content: Text(_error!),
                      actions: [
                        TextButton(
                          onPressed: _load,
                          child: const Text('إعادة المحاولة'),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (_categories.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('لا توجد فئات إشعارات متاحة لهذا الحساب.'),
                      ),
                    ),
                  for (var index = 0; index < _categories.length; index++)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: SwitchListTile(
                        value: _categories[index]['enabled'] == true,
                        title: Text(
                          _categories[index]['title']?.toString() ?? '',
                        ),
                        onChanged: _saving
                            ? null
                            : (value) => _setEnabled(index, value),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}
