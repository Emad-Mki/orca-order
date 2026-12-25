import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_config.dart';
import '../services/api_service.dart';
import '../theme/cash_box_colors.dart';
import '../utils/app_toast.dart';
import '../utils/entity_ids.dart';
import '../utils/number_utils.dart';

typedef CashBoxStatementLoader = Future<Map<String, dynamic>> Function(
    String box, String currency);
typedef CashBoxOpeningSaver = Future<Map<String, dynamic>> Function({
  required String boxName,
  required String currency,
  required double amount,
  required String reason,
  required double? exchangeRate,
  required String clientRequestId,
});

class CashBoxesScreen extends StatefulWidget {
  const CashBoxesScreen({
    super.key,
    this.balancesLoader,
    this.statementLoader,
    this.openingSaver,
  });

  final Future<Map<String, dynamic>> Function()? balancesLoader;
  final CashBoxStatementLoader? statementLoader;
  final CashBoxOpeningSaver? openingSaver;

  @override
  State<CashBoxesScreen> createState() => _CashBoxesScreenState();
}

class _CashBoxesScreenState extends State<CashBoxesScreen> {
  Map<String, dynamic> _balances = {};
  Map<String, ({double? usd, String issue})> _sypEquivalents = {};
  bool _loading = true;
  String? _error;
  bool _submitting = false;
  bool _pendingLoaded = false;
  String? _pendingStorageError;
  String? _pendingStorageKey;
  int _loadGeneration = 0;
  String? _snapshotAt;
  final Set<String> _loadingStatements = {};
  final Map<
      String,
      ({
        String amount,
        String rate,
        String reason,
        String requestId,
      })> _pendingOpenings = {};

  static const _sypBoxes = ['cash_box', 'sham_cash'];

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  String? get _currentPendingKey {
    final user = ApiService().currentUser;
    final id = user?['user_id']?.toString().trim() ?? '';
    if (id.isEmpty && widget.balancesLoader == null) return null;
    final scope = jsonEncode([
      AppConfig.environmentName,
      AppConfig.apiUrl,
      id,
      user?['role']?.toString() ?? '',
    ]);
    return 'cash_openings_v1_${sha256.convert(utf8.encode(scope))}';
  }

  Future<void> _initialize() async {
    final key = _currentPendingKey;
    _pendingStorageKey = key;
    try {
      if (key == null) throw StateError('هوية الحساب غير متاحة');
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw != null) {
        final saved = jsonDecode(raw);
        if (saved is! Map) throw const FormatException('مسودة غير صالحة');
        for (final entry in saved.entries) {
          final value = entry.value;
          if (entry.key is! String ||
              !const {
                'cash_box_usd',
                'cash_box_syp',
                'sham_cash_usd',
                'sham_cash_syp',
              }.contains(entry.key) ||
              value is! Map ||
              value['amount'] is! String ||
              value['rate'] is! String ||
              value['reason'] is! String ||
              value['request_id'] is! String ||
              (value['request_id'] as String).length < 12 ||
              (value['request_id'] as String).length > 100) {
            throw const FormatException('بيانات الطلب المحفوظ غير صالحة');
          }
          final amount = _parseCashNumber(value['amount'] as String);
          final rate = (value['rate'] as String).trim();
          final parsedRate = rate.isEmpty ? null : _parseCashNumber(rate);
          if (amount == null ||
              !amount.isFinite ||
              amount <= 0 ||
              (value['reason'] as String).trim().length < 3 ||
              (rate.isNotEmpty &&
                  (parsedRate == null ||
                      !parsedRate.isFinite ||
                      parsedRate <= 0))) {
            throw const FormatException('محتوى الطلب المحفوظ غير صالح');
          }
          _pendingOpenings[entry.key as String] = (
            amount: value['amount'] as String,
            rate: value['rate'] as String,
            reason: value['reason'] as String,
            requestId: value['request_id'] as String,
          );
        }
      }
    } catch (error) {
      _pendingStorageError =
          'تعذر استعادة طلبات الرصيد الافتتاحي؛ تحقق من التخزين قبل التسجيل.';
      debugPrint('Cash opening draft restore failed: $error');
    }
    if (!mounted) return;
    setState(() => _pendingLoaded = true);
    await _load();
  }

  Future<void> _savePendingOpenings() async {
    final key = _pendingStorageKey;
    if (key == null || key != _currentPendingKey) {
      throw StateError('تغير الحساب أثناء حفظ العملية');
    }
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(_pendingOpenings.map((key, value) => MapEntry(
          key,
          {
            'amount': value.amount,
            'rate': value.rate,
            'reason': value.reason,
            'request_id': value.requestId,
          },
        )));
    if (!await prefs.setString(key, encoded) ||
        prefs.getString(key) != encoded) {
      throw StateError('تعذر حفظ العملية على الجهاز');
    }
  }

  Future<void> _load() async {
    if (_submitting || _loading && _snapshotAt != null) return;
    final generation = ++_loadGeneration;
    final requestToken = ApiService().token;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await (widget.balancesLoader?.call() ??
          ApiService().sales.getCashBoxBalances());
      final balances = response['balances'];
      final equivalents = response['syp_equivalents'];
      final snapshotAt = response['snapshot_at'];
      if (balances is! Map ||
          equivalents is! Map ||
          snapshotAt is! String ||
          snapshotAt.isEmpty) {
        throw StateError('استجابة أرصدة الصناديق غير صالحة');
      }
      for (final (box, currency) in const [
        ('cash_box', 'USD'),
        ('cash_box', 'SYP'),
        ('sham_cash', 'USD'),
        ('sham_cash', 'SYP'),
      ]) {
        final value = balances[_key(box, currency)];
        if (value is! num || !value.isFinite) {
          throw StateError('رصيد الصندوق غير صالح');
        }
      }
      final parsedEquivalents = <String, ({double? usd, String issue})>{};
      for (final box in _sypBoxes) {
        final value = equivalents[box];
        if (value is! Map || value['issue'] is! String) {
          throw StateError('استجابة معادل الصندوق غير صالحة');
        }
        final issue = value['issue'] as String;
        final usd = value['usd'];
        if (issue.isEmpty && (usd is! num || !usd.isFinite)) {
          throw StateError('استجابة معادل الصندوق غير صالحة');
        }
        parsedEquivalents[box] =
            (usd: issue.isEmpty ? (usd as num).toDouble() : null, issue: issue);
      }
      if (!mounted ||
          generation != _loadGeneration ||
          requestToken != ApiService().token) {
        return;
      }
      setState(() {
        _balances = Map<String, dynamic>.from(balances);
        _sypEquivalents = parsedEquivalents;
        _snapshotAt = snapshotAt;
        _loading = false;
      });
    } catch (error) {
      if (mounted &&
          generation == _loadGeneration &&
          requestToken == ApiService().token) {
        setState(() {
          _error = _message(error);
          _loading = false;
        });
      }
    }
  }

  String _message(Object error) => error is ApiException
      ? error.message
      : error.toString().replaceFirst('Bad state: ', '');

  String _key(String box, String currency) =>
      '${box == 'cash_box' ? 'cash_box' : 'sham_cash'}_${currency.toLowerCase()}';

  double? _parseCashNumber(String text) {
    final value = text.trim();
    final valid = RegExp(
      r'^[+-]?(?:(?:[0-9٠-٩۰-۹]+|[0-9٠-٩۰-۹]{1,3}(?:[,٬][0-9٠-٩۰-۹]{3})+)(?:[.٫][0-9٠-٩۰-۹]+)?|[.٫][0-9٠-٩۰-۹]+)$',
    );
    return valid.hasMatch(value) ? tryParseFormattedNumber(value) : null;
  }

  Future<void> _openBox(String box, String currency) async {
    if (_submitting ||
        !_pendingLoaded ||
        _pendingStorageError != null ||
        _pendingStorageKey != _currentPendingKey) {
      return;
    }
    final requestKey = _key(box, currency);
    var pending = _pendingOpenings[requestKey];
    final amount = TextEditingController(text: pending?.amount ?? '');
    final rate = TextEditingController(text: pending?.rate ?? '');
    final reason = TextEditingController(text: pending?.reason ?? '');
    String? dialogError;
    var saving = false;
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => PopScope(
          canPop: !saving,
          child: AlertDialog(
            title: Text('رصيد افتتاحي · ${_boxName(box)} $currency'),
            content: SingleChildScrollView(
                child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (pending != null)
                  const Text(
                    'نتيجة الطلب السابق غير محسومة. أعد إرسال البيانات نفسها '
                    'لمنع تسجيل الرصيد مرتين.',
                  ),
                TextField(
                  controller: amount,
                  readOnly: pending != null || saving,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'الرصيد الافتتاحي $currency',
                    helperText: 'الفاصلة للآلاف والنقطة أو ٫ للكسور',
                  ),
                ),
                if (currency == 'SYP')
                  TextField(
                    controller: rate,
                    readOnly: pending != null || saving,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'سعر تاريخي (ل.س لكل USD)',
                      helperText:
                          'اتركه فارغًا إن لم يكن موثقًا؛ سيطلب كشف الصندوق مراجعة.',
                    ),
                  ),
                TextField(
                  controller: reason,
                  readOnly: pending != null || saving,
                  decoration: const InputDecoration(labelText: 'سبب التوثيق'),
                ),
                if (dialogError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      dialogError!,
                      style:
                          TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
              ],
            )),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(dialogContext),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        final parsedAmount = _parseCashNumber(amount.text);
                        final rawRate = rate.text.trim();
                        final parsedRate =
                            rawRate.isEmpty ? null : _parseCashNumber(rawRate);
                        if (parsedAmount == null ||
                            !parsedAmount.isFinite ||
                            parsedAmount <= 0 ||
                            reason.text.trim().length < 3) {
                          setDialogState(() => dialogError =
                              'أدخل رصيدًا موجبًا وسببًا واضحًا.');
                          return;
                        }
                        if (rawRate.isNotEmpty &&
                            (parsedRate == null ||
                                !parsedRate.isFinite ||
                                parsedRate <= 0)) {
                          setDialogState(() => dialogError =
                              'أدخل سعر صرف موجبًا وصالحًا أو اتركه فارغًا.');
                          return;
                        }
                        if (_submitting) {
                          setDialogState(
                              () => dialogError = 'توجد عملية حفظ جارية.');
                          return;
                        }
                        final request = pending ??
                            (
                              amount: amount.text.trim(),
                              rate: rawRate,
                              reason: reason.text.trim(),
                              requestId: ClientRequestId.create(),
                            );
                        pending = request;
                        _pendingOpenings[requestKey] = request;
                        final requestToken = ApiService().token;
                        ++_loadGeneration;
                        setState(() {
                          _submitting = true;
                          _loading = false;
                        });
                        setDialogState(() {
                          saving = true;
                          dialogError = null;
                        });
                        var sent = false;
                        try {
                          await _savePendingOpenings();
                          if (!mounted || !dialogContext.mounted) return;
                          if (requestToken != ApiService().token) {
                            setDialogState(() => saving = false);
                            Navigator.pop(dialogContext);
                            return;
                          }
                          sent = true;
                          final result = widget.openingSaver != null
                              ? await widget.openingSaver!(
                                  boxName: box,
                                  currency: currency,
                                  amount: parsedAmount,
                                  reason: request.reason,
                                  exchangeRate: parsedRate,
                                  clientRequestId: request.requestId,
                                )
                              : await ApiService()
                                  .sales
                                  .setCashBoxOpeningBalance(
                                    boxName: box,
                                    currency: currency,
                                    amount: parsedAmount,
                                    reason: request.reason,
                                    exchangeRate: parsedRate,
                                    clientRequestId: request.requestId,
                                    expectedSessionToken: requestToken,
                                  );
                          if (result['success'] != true) {
                            throw const ApiException(
                              code: 'OPENING_UNCONFIRMED',
                              message: 'تعذر تأكيد حفظ الرصيد الافتتاحي',
                              retryable: true,
                            );
                          }
                          if (!mounted || !dialogContext.mounted) return;
                          if (requestToken != ApiService().token) {
                            setDialogState(() => saving = false);
                            Navigator.pop(dialogContext);
                            return;
                          }
                          _pendingOpenings.remove(requestKey);
                          try {
                            await _savePendingOpenings();
                          } catch (_) {
                            _pendingOpenings[requestKey] = request;
                            rethrow;
                          }
                          if (!mounted || !dialogContext.mounted) return;
                          setDialogState(() => saving = false);
                          setState(() => _submitting = false);
                          Navigator.pop(dialogContext);
                          AppToast.show(context,
                              'تم تسجيل الرصيد الافتتاحي مع سجل تدقيق.');
                          await _load();
                        } catch (error) {
                          if (!mounted || !dialogContext.mounted) return;
                          if (requestToken != ApiService().token) {
                            setDialogState(() => saving = false);
                            Navigator.pop(dialogContext);
                            return;
                          }
                          final definitive = !sent ||
                              error is ApiException &&
                                  !error.transportFailure &&
                                  !error.retryable &&
                                  const {
                                    'INVALID_OPENING_BALANCE',
                                    'CASH_BOX_ALREADY_INITIALIZED',
                                    'REQUEST_ID_CONFLICT',
                                    'ROLE_NOT_ALLOWED',
                                    'AUTH_REQUIRED',
                                  }.contains(error.code.toUpperCase());
                          if (definitive) {
                            _pendingOpenings.remove(requestKey);
                            pending = null;
                            if (sent) {
                              try {
                                await _savePendingOpenings();
                              } catch (storageError) {
                                _pendingOpenings[requestKey] = request;
                                pending = request;
                                debugPrint(
                                    'Cash opening cleanup failed: $storageError');
                              }
                            }
                          }
                          if (!mounted || !dialogContext.mounted) return;
                          setState(() => _submitting = false);
                          setDialogState(() {
                            saving = false;
                            dialogError = _message(error);
                          });
                        } finally {
                          if (mounted && _submitting) {
                            setState(() => _submitting = false);
                          }
                        }
                      },
                child: Text(saving
                    ? 'جارٍ الحفظ'
                    : pending == null
                        ? 'تسجيل'
                        : 'إعادة المحاولة'),
              ),
            ],
          ),
        ),
      ),
    );
    await Navigator.of(context).push(route);
    await route.completed;
    amount.dispose();
    rate.dispose();
    reason.dispose();
  }

  Future<void> _showStatement(String box, String currency) async {
    final key = _key(box, currency);
    if (_loadingStatements.contains(key)) return;
    final requestToken = ApiService().token;
    setState(() => _loadingStatements.add(key));
    try {
      final data = widget.statementLoader != null
          ? await widget.statementLoader!(box, currency)
          : await ApiService().sales.getCashBoxStatement(
                boxName: box,
                currency: currency,
              );
      if (!mounted || requestToken != ApiService().token) return;
      final rawMovements = data['movements'];
      if (rawMovements is! List ||
          rawMovements.any((row) => row is! Map) ||
          data['complete'] is! bool ||
          data['snapshot_at'] is! String) {
        throw StateError('استجابة كشف الصندوق غير صالحة');
      }
      final movements = rawMovements
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.78,
            child: Column(
              children: [
                ListTile(
                  title: Text('حركة ${_boxName(box)} · $currency'),
                  subtitle: Text(
                    'الرصيد وقت الكشف: ${_isolateLtr('${formatGroupedValue(data['balance'])} $currency')}\n'
                    'آخر تحديث: ${data['snapshot_at']}',
                  ),
                ),
                if (data['complete'] != true)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text(
                        'الكشف غير مكتمل أو لا يطابق الرصيد؛ يلزم المراجعة.'),
                  ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    'مطابقة الرصيد لا تثبت اكتمال الحركات التاريخية.',
                  ),
                ),
                if (data['needs_manual_review'] == true)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text(
                      'توجد حركات سورية تاريخية بلا مقابل دولاري موثق؛ لم يُخمن سعرها.',
                    ),
                  ),
                Expanded(
                  child: movements.isEmpty
                      ? const Center(child: Text('لا توجد حركات مسجلة.'))
                      : ListView.builder(
                          itemCount: movements.length,
                          itemBuilder: (context, index) {
                            final row = movements[index];
                            final isReceive = row['action_type'] == 'receive';
                            final isPay = row['action_type'] == 'pay';
                            return ListTile(
                              leading: Icon(
                                isReceive
                                    ? Icons.south_west
                                    : isPay
                                        ? Icons.north_east
                                        : Icons.help_outline,
                                color: isReceive
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).colorScheme.error,
                              ),
                              title: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text:
                                          '${isReceive ? 'استلام' : isPay ? 'صرف' : 'نوع غير معروف'} ',
                                    ),
                                    TextSpan(
                                      text: _isolateLtr(
                                        '${formatGroupedValue(row['amount'])} $currency',
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              subtitle: Text(
                                '${row['date'] ?? ''} · ${row['method'] ?? ''}\n'
                                '${(row['payee'] ?? '').toString().isEmpty ? '' : 'المستفيد: ${row['payee']} · '}'
                                '${(row['payment_voucher_id'] ?? '').toString().isEmpty ? '' : 'السند: ${row['payment_voucher_id']}\n'}'
                                'مرجع: ${row['reference'] ?? '—'} · '
                                '${row['note'] ?? ''}',
                              ),
                              trailing: row['equivalent_usd'] == null
                                  ? const Text('مراجعة')
                                  : Text(
                                      '${formatGroupedValue(row['equivalent_usd'])} USD',
                                      textDirection: TextDirection.ltr,
                                    ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted && requestToken == ApiService().token) {
        AppToast.show(
          context,
          'تعذر تحميل كشف الصندوق: ${_message(error)}',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _loadingStatements.remove(key));
    }
  }

  String _boxName(String box) => box == 'cash_box' ? 'نقدي' : 'شام كاش';

  String _isolateLtr(String value) => '\u2066$value\u2069';

  Widget _balanceText(String box, String currency, ThemeData theme) {
    final amount =
        '${formatGroupedValue(_balances[_key(box, currency)])} $currency';
    final amountStyle = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.bold,
    );
    final equivalent = _sypEquivalents[box];
    if (currency != 'SYP' || equivalent == null) {
      return Text(
        amount,
        style: amountStyle,
        textDirection: TextDirection.ltr,
        softWrap: true,
      );
    }
    final usd = equivalent.usd;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          amount,
          style: amountStyle,
          textDirection: TextDirection.ltr,
          softWrap: true,
        ),
        if (usd != null)
          Text(
            '≈ ${formatGroupedValue(usd)} USD',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
            textDirection: TextDirection.ltr,
          ),
        if (equivalent.issue.isNotEmpty)
          Text(
            equivalent.issue == 'incomplete_statement'
                ? 'تعذر حساب المعادل: الكشف غير مكتمل أو لا يطابق الرصيد'
                : equivalent.issue == 'unknown_action'
                    ? 'تعذر حساب المعادل: نوع حركة غير معروف'
                    : 'تعذر حساب المعادل: بيانات الحركة أو سعرها غير موثق',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final boxes = const [
      ('cash_box', 'USD'),
      ('cash_box', 'SYP'),
      ('sham_cash', 'USD'),
      ('sham_cash', 'SYP'),
    ];
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('الصناديق والحركات'),
        actions: [
          IconButton(
            onPressed: _submitting || _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          )
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null && _balances.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!),
                      OutlinedButton(
                          onPressed: _load,
                          child: const Text('إعادة المحاولة')),
                    ],
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    const Text(
                      'تُعرض أرصدة كل صندوق بعملته الأصلية فقط؛ لا تُجمع العملات المختلفة.',
                    ),
                    if (_snapshotAt != null)
                      Text('آخر تحديث للأرصدة والمعادل: $_snapshotAt'),
                    if (_pendingStorageError != null)
                      Text(_pendingStorageError!,
                          style: TextStyle(color: theme.colorScheme.error)),
                    for (final (box, currency) in boxes)
                      Card(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: CashBoxColors.forBox(box, currency) ??
                                theme.colorScheme.outlineVariant,
                          ),
                        ),
                        child: ListTile(
                          leading: Icon(
                            box == 'cash_box'
                                ? Icons.payments_outlined
                                : Icons.account_balance_wallet_outlined,
                            color: CashBoxColors.forBox(box, currency) ??
                                theme.colorScheme.primary,
                          ),
                          title: Text(
                            '${_boxName(box)} · $currency',
                            style: TextStyle(
                              color: CashBoxColors.forBox(box, currency),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: _balanceText(box, currency, theme),
                          trailing: Wrap(
                            spacing: 4,
                            children: [
                              IconButton(
                                tooltip: 'كشف الحركات',
                                onPressed: _loadingStatements
                                        .contains(_key(box, currency))
                                    ? null
                                    : () => _showStatement(box, currency),
                                icon: _loadingStatements
                                        .contains(_key(box, currency))
                                    ? const SizedBox(
                                        height: 18,
                                        width: 18,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2),
                                      )
                                    : const Icon(Icons.list_alt),
                              ),
                              IconButton(
                                tooltip: 'رصيد افتتاحي موثق',
                                onPressed: _submitting ||
                                        !_pendingLoaded ||
                                        _pendingStorageError != null ||
                                        _pendingStorageKey != _currentPendingKey
                                    ? null
                                    : () => _openBox(box, currency),
                                icon: const Icon(Icons.add_card),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(_error!,
                            style: TextStyle(color: theme.colorScheme.error)),
                      ),
                  ],
                ),
    );
  }
}
