import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/currency_provider.dart';
import '../services/currency_service.dart';
import '../utils/number_utils.dart';
import '../utils/permissions.dart';

class CurrencyHistoryScreen extends StatefulWidget {
  const CurrencyHistoryScreen({super.key, required this.session});

  final Map<String, dynamic> session;

  @override
  State<CurrencyHistoryScreen> createState() => _CurrencyHistoryScreenState();
}

class _CurrencyHistoryScreenState extends State<CurrencyHistoryScreen> {
  final _rateController = TextEditingController();
  final _noteController = TextEditingController();
  bool _saving = false;

  AppRole get _role => PermissionHelper.fromString(
        widget.session['role']?.toString() ?? '',
      );

  bool get _canView => _role == AppRole.admin || _role == AppRole.accountant;

  bool get _canAdd => _role == AppRole.admin;

  @override
  void dispose() {
    _rateController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _addRate(CurrencyProvider provider) async {
    final rate = tryParseFormattedNumber(_rateController.text);
    if (rate == null || !rate.isFinite || rate <= 0) {
      _showMessage('أدخل سعر صرف صحيحاً أكبر من صفر');
      return;
    }
    var confirmLargeChange = false;
    if (provider.isLargeRateChange(rate)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('تغيير كبير في سعر الصرف'),
          content: const Text(
            'التغيير أكثر من 25% عن السعر الحالي. هل تريد الحفظ؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('حفظ'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      confirmLargeChange = true;
    }

    setState(() => _saving = true);
    try {
      await provider.addExchangeRate(
        rate: rate,
        note: _noteController.text.trim(),
        confirmLargeChange: confirmLargeChange,
      );
      if (!mounted) return;
      _rateController.clear();
      _noteController.clear();
      _showMessage('تم حفظ سعر الصرف');
    } catch (error) {
      if (mounted) _showMessage(error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_canView) {
      return Scaffold(
        appBar: AppBar(title: const Text('سعر الصرف')),
        body: const Center(child: Text('هذه الشاشة متاحة للمدير والمحاسب فقط')),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('سعر الصرف')),
      body: Consumer<CurrencyProvider>(
        builder: (context, provider, _) {
          if (provider.isLoading && provider.rates.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }
          if (provider.error != null && provider.rates.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(provider.error.toString(), textAlign: TextAlign.center),
                  TextButton(
                    onPressed: provider.load,
                    child: const Text('إعادة المحاولة'),
                  ),
                ],
              ),
            );
          }
          final rates = provider.rates.toList()
            ..sort((a, b) => b.effectiveFrom.compareTo(a.effectiveFrom));
          return RefreshIndicator(
            onRefresh: provider.load,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.currency_exchange),
                    title: const Text('السعر الحالي (1 دولار)'),
                    subtitle: Text(
                      CurrencyService.formatPrice(
                        provider.exchangeRate,
                        Currency.syp,
                      ),
                    ),
                  ),
                ),
                if (_canAdd) ...[
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'إضافة سعر جديد',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _rateController,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'سعر الصرف (ل.س لكل دولار)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _noteController,
                            maxLength: 200,
                            decoration: const InputDecoration(
                              labelText: 'ملاحظة (اختياري)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          FilledButton.icon(
                            onPressed:
                                _saving ? null : () => _addRate(provider),
                            icon: _saving
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.save_outlined),
                            label: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ السعر'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Text('السجل', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                if (rates.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: Text('لا توجد أسعار صرف محفوظة')),
                  ),
                for (final rate in rates) ...[
                  ListTile(
                    leading: const Icon(Icons.history),
                    title: Text(
                      CurrencyService.formatPrice(rate.rate, Currency.syp),
                    ),
                    subtitle: Text(
                      '${rate.effectiveFrom.toLocal()}'
                      '${rate.createdBy.isEmpty ? '' : '\nعدّل بواسطة: ${rate.createdBy}'}'
                      '${rate.note == null || rate.note!.isEmpty ? '' : '\n${rate.note}'}',
                    ),
                    isThreeLine: rate.note?.isNotEmpty == true,
                  ),
                  const Divider(height: 1),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
