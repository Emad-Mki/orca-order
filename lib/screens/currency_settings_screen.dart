import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/currency_provider.dart';
import '../services/currency_service.dart';
import '../utils/permissions.dart';
import 'currency_history_screen.dart';

class CurrencySettingsScreen extends StatefulWidget {
  const CurrencySettingsScreen({super.key, required this.session});

  final Map<String, dynamic> session;

  @override
  State<CurrencySettingsScreen> createState() => _CurrencySettingsScreenState();
}

class _CurrencySettingsScreenState extends State<CurrencySettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _rate = TextEditingController();
  Currency _base = Currency.syp;
  Currency _customerDisplay = Currency.syp;
  int _rounding = 1;
  bool _saving = false;
  String? _error;

  bool get _isAdmin =>
      PermissionHelper.fromString(widget.session['role']?.toString() ?? '') ==
      AppRole.admin;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _rate.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final provider = context.read<CurrencyProvider>();
    await provider.load();
    if (!mounted) return;
    setState(() {
      _base = provider.baseCurrency;
      _customerDisplay = provider.customerDisplayCurrency;
      _rate.text = provider.exchangeRate.toString();
      _rounding = provider.rounding;
      _error = provider.error?.toString();
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final provider = context.read<CurrencyProvider>();
    final newRate = double.parse(_rate.text.trim());
    final confirmLargeChange = provider.isLargeRateChange(newRate);
    if (confirmLargeChange) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('تأكيد تغيير سعر الصرف'),
          content: Text(
            'التغيير يتجاوز ${(CurrencyProvider.largeRateChangeThreshold * 100).round()}% '
            'من السعر الحالي (${provider.exchangeRate} ل.س). تأكد من القيمة قبل الحفظ.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('تأكيد الحفظ'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await provider.saveSettings(
        baseCurrency: _base,
        exchangeRate: newRate,
        customerDisplayCurrency: _customerDisplay,
        rounding: _rounding,
        confirmLargeChange: confirmLargeChange,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم حفظ إعدادات العملة')),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_isAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('إعدادات العملة')),
        body: const Center(child: Text('هذه الإعدادات متاحة للمدير فقط')),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('إعدادات العملة')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<Currency>(
              key: ValueKey(_base),
              initialValue: _base,
              decoration: const InputDecoration(labelText: 'العملة الأساسية'),
              items: const [
                DropdownMenuItem(
                  value: Currency.syp,
                  child: Text('الليرة السورية (SYP، ل.س)'),
                ),
                DropdownMenuItem(
                  value: Currency.usd,
                  child: Text('الدولار الأمريكي (USD، \$)'),
                ),
              ],
              onChanged: _saving
                  ? null
                  : (value) {
                      if (value != null) setState(() => _base = value);
                    },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _rate,
              enabled: !_saving,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'سعر الصرف الحالي (ل.س مقابل 1 دولار)',
                hintText: '15000',
              ),
              validator: (value) {
                final rate = double.tryParse(value?.trim() ?? '');
                return rate != null && rate.isFinite && rate > 0
                    ? null
                    : 'أدخل رقماً أكبر من صفر';
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<Currency>(
              key: ValueKey(_customerDisplay),
              initialValue: _customerDisplay,
              decoration:
                  const InputDecoration(labelText: 'عرض السعر للزبون بـ'),
              items: const [
                DropdownMenuItem(value: Currency.syp, child: Text('ل.س')),
                DropdownMenuItem(value: Currency.usd, child: Text('\$')),
              ],
              onChanged: _saving
                  ? null
                  : (value) {
                      if (value != null) {
                        setState(() => _customerDisplay = value);
                      }
                    },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              key: ValueKey(_rounding),
              initialValue: _rounding,
              decoration: const InputDecoration(labelText: 'تقريب الليرة إلى'),
              items: const [
                DropdownMenuItem(value: 1, child: Text('1')),
                DropdownMenuItem(value: 2, child: Text('2')),
                DropdownMenuItem(value: 5, child: Text('5')),
                DropdownMenuItem(value: 10, child: Text('10')),
              ],
              onChanged: _saving
                  ? null
                  : (value) {
                      if (value != null) setState(() => _rounding = value);
                    },
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ الإعدادات'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _saving
                  ? null
                  : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              CurrencyHistoryScreen(session: widget.session),
                        ),
                      ),
              icon: const Icon(Icons.history),
              label: const Text('سجل أسعار الصرف'),
            ),
          ],
        ),
      ),
    );
  }
}
