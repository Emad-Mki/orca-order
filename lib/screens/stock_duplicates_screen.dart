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
  int? _scannedCount;
  DateTime? _scannedAt;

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
      if (!response.containsKey('code_groups') ||
          !response.containsKey('name_pairs')) {
        throw const FormatException('حقول نتائج فحص التكرارات مفقودة');
      }
      final codeGroups = _parseGroups(response['code_groups']);
      final namePairs = _parseGroups(response['name_pairs'], pairsOnly: true);
      final scannedCount = _nonNegativeInt(response['scanned_count']);
      final scannedAt =
          DateTime.tryParse(response['scanned_at']?.toString() ?? '');
      if (scannedCount == null || scannedAt == null) {
        throw const FormatException('بيانات الفحص غير مكتملة');
      }
      if (!mounted) return;
      setState(() {
        _codeGroups = codeGroups;
        _namePairs = namePairs;
        _scannedCount = scannedCount;
        _scannedAt = scannedAt;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on FormatException {
      if (mounted) {
        setState(() => _error = 'تعذر تفسير نتائج فحص التكرارات');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'تعذر فحص التكرارات، حاول مرة أخرى');
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  static List<List<Map<String, dynamic>>> _parseGroups(
    dynamic raw, {
    bool pairsOnly = false,
  }) {
    if (raw is! List) {
      throw const FormatException('بنية مجموعات التكرارات غير صالحة');
    }
    return raw.map((dynamic group) {
      if (group is! List ||
          group.length < 2 ||
          (pairsOnly && group.length != 2)) {
        throw const FormatException('إحدى مجموعات التكرارات غير صالحة');
      }
      return group.map((dynamic row) {
        if (row is! Map) {
          throw const FormatException('بيانات مادة مكررة غير صالحة');
        }
        final member = Map<String, dynamic>.from(row);
        final code = member['code']?.toString().trim() ?? '';
        final name = member['name']?.toString().trim() ?? '';
        final quantity = _finiteNumber(member['quantity']);
        if (code.isEmpty || name.isEmpty || quantity == null) {
          throw const FormatException('بيانات مادة مكررة غير مكتملة');
        }
        return member;
      }).toList(growable: false);
    }).toList(growable: false);
  }

  static int? _nonNegativeInt(dynamic value) {
    if (value is int) return value >= 0 ? value : null;
    if (value is num && value.isFinite && value == value.roundToDouble()) {
      final result = value.toInt();
      return result >= 0 ? result : null;
    }
    final result = int.tryParse(value?.toString() ?? '');
    return result != null && result >= 0 ? result : null;
  }

  static double? _finiteNumber(dynamic value) {
    final parsed = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '');
    return parsed != null && parsed.isFinite ? parsed : null;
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
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Card(
          child: ListTile(
            leading: const Icon(Icons.fact_check_outlined),
            title: Text('اكتمل الفحص • ${_scannedCount ?? 0} مادة مفحوصة'),
            subtitle: Text(
              'وقت الفحص: ${_formatDateTime(_scannedAt!)}',
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (_codeGroups.isEmpty && _namePairs.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(child: Text('اكتمل الفحص بلا نتائج تكرار')),
          )
        else ...[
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
      ],
    );
  }

  static String _formatDateTime(DateTime? value) {
    if (value == null) return '-';
    final local = value.toLocal();
    String two(int number) => number.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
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
