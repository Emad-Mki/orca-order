import 'package:flutter/material.dart';

import '../services/api_service.dart';

/// كشف التكرارات الحالية في المخزون (للمدير فقط).
/// الضغط على مادة يعيد رمزها لشاشة المخزون لفتحها في البحث.
/// الدمج التلقائي غير مدعوم بعد؛ الحل يتم بتعديل أو حذف المادة المكررة يدوياً.
class StockDuplicatesScreen extends StatefulWidget {
  const StockDuplicatesScreen({super.key});

  @override
  State<StockDuplicatesScreen> createState() => _StockDuplicatesScreenState();
}

class _StockDuplicatesScreenState extends State<StockDuplicatesScreen> {
  bool _loading = true;
  String? _error;
  List<List<Map<String, dynamic>>> _codeGroups = const [];
  List<List<Map<String, dynamic>>> _namePairs = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await ApiService().admin.scanStockDuplicates();
      _codeGroups = _parseGroups(response['code_groups']);
      _namePairs = _parseGroups(response['name_pairs']);
    } on ApiException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = 'تعذر فحص التكرارات، حاول مرة أخرى';
    }
    if (mounted) setState(() => _loading = false);
  }

  static List<List<Map<String, dynamic>>> _parseGroups(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<List>()
        .map((group) => group
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList(growable: false))
        .where((group) => group.length > 1)
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('كشف التكرارات'),
        actions: [
          IconButton(
            tooltip: 'إعادة الفحص',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: _load, child: const Text('إعادة المحاولة')),
          ],
        ),
      );
    }
    if (_codeGroups.isEmpty && _namePairs.isEmpty) {
      return const Center(child: Text('لا توجد تكرارات في المخزون'));
    }
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        const Text(
          'اضغط على أي مادة لفتحها في شاشة المخزون. الدمج غير تلقائي، '
          'عدّل أو احذف المادة المكررة يدوياً بعد التحقق.',
        ),
        const SizedBox(height: 12),
        if (_codeGroups.isNotEmpty)
          _section(
            context,
            title: 'رموز متطابقة (${_codeGroups.length})',
            groups: _codeGroups,
            icon: Icons.qr_code_2,
          ),
        if (_namePairs.isNotEmpty)
          _section(
            context,
            title: 'أسماء متشابهة (${_namePairs.length})',
            groups: _namePairs,
            icon: Icons.compare_arrows,
          ),
      ],
    );
  }

  Widget _section(
    BuildContext context, {
    required String title,
    required List<List<Map<String, dynamic>>> groups,
    required IconData icon,
  }) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            title,
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
        ),
        for (final group in groups)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: Column(
              children: [
                for (final member in group)
                  ListTile(
                    leading: Icon(icon),
                    title: Text(_text(member['name'])),
                    subtitle: Text(
                      'الرمز: ${_text(member['code'])} • الكمية: ${_text(member['quantity'])}',
                    ),
                    trailing: const Icon(Icons.chevron_left),
                    onTap: () => Navigator.pop(context, _text(member['code'])),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  static String _text(dynamic value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? '-' : text;
  }
}
