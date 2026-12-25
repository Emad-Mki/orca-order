import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';

import '../models/voucher_models.dart';
import '../core/app_toast.dart';
import '../providers/vouchers_provider.dart';
import '../services/api_service.dart';
import '../services/voucher_pdf_service.dart';
import '../theme/cash_box_colors.dart';
import '../utils/number_utils.dart';
import '../utils/permissions.dart';
import 'cash_boxes_screen.dart';
import 'customer_receipt_screen.dart';
import 'payment_voucher_screen.dart';

/// شاشة سندات القبض والدفع الموحدة (قبض + دفع + عكس + حركات سابقة)
class PaymentsScreen extends StatelessWidget {
  final Map<String, dynamic>? session;

  const PaymentsScreen({super.key, this.session});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<VouchersProvider>(
      create: (_) => VouchersProvider(ApiService().sales)..refresh(),
      child: _PaymentsView(session: session),
    );
  }
}

AppRole _roleOf(Map<String, dynamic>? session) =>
    PermissionHelper.fromString(session?['role']?.toString() ?? '');

bool _canIssue(AppRole role) =>
    const {AppRole.admin, AppRole.manager, AppRole.accountant}.contains(role);

bool _canCancel(AppRole role) =>
    const {AppRole.admin, AppRole.accountant}.contains(role);

int _decimalsFor(String currency) => currency == 'SYP' ? 0 : 2;

String _methodLabel(String method) => switch (method) {
      'cash_usd' => 'نقدي دولار',
      'cash_syp' => 'نقدي سوري',
      'sham_cash_usd' => 'شام كاش دولار',
      'sham_cash_syp' => 'شام كاش سوري',
      '' => 'غير محدد',
      _ => method,
    };

String _statusLabel(VoucherItem item) => item.statusLabel;

String _dateText(VoucherItem item) {
  final raw = item.paymentDate.isNotEmpty ? item.paymentDate : item.createdAt;
  return raw.length >= 10 ? raw.substring(0, 10) : raw;
}

String _signedAmount(VoucherItem item) {
  if (!item.hasKnownDirection) {
    return 'اتجاه غير معروف · ${formatGroupedNumber(
      item.amount,
      decimals: _decimalsFor(item.currency),
    )} ${item.currencyLabel}';
  }
  final sign = item.isIn ? '+' : '-';
  final amount = formatGroupedNumber(
    item.amount,
    decimals: _decimalsFor(item.currency),
  );
  return '$sign$amount ${item.currency}';
}

String _fmtDate(DateTime date) => '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

int _activeFilterCount(VoucherFilters filters) => [
      filters.direction != 'all',
      filters.status != 'all',
      filters.method.isNotEmpty,
      filters.currency.isNotEmpty,
      filters.dateFrom.isNotEmpty || filters.dateTo.isNotEmpty,
    ].where((active) => active).length;

const _tabKinds = {'all', 'receipt', 'voucher'};

const _directionOptions = <(String, String)>[
  ('all', 'الكل'),
  ('in', 'وارد (قبض)'),
  ('out', 'صادر (دفع)'),
];

const _statusOptions = <(String, String)>[
  ('all', 'الكل'),
  ('active', 'نشط'),
  ('reversed', 'ملغى'),
  ('reversal', 'عكس سند'),
];

const _methodOptions = <(String, String)>[
  ('', 'الكل'),
  ('cash_usd', 'نقدي دولار'),
  ('cash_syp', 'نقدي سوري'),
  ('sham_cash_usd', 'شام كاش دولار'),
  ('sham_cash_syp', 'شام كاش سوري'),
];

const _currencyOptions = <(String, String)>[
  ('', 'الكل'),
  ('USD', 'دولار USD'),
  ('SYP', 'ليرة SYP'),
];

const _datePresets = <(String, int)>[
  ('اليوم', 1),
  ('7 أيام', 7),
  ('30 يوماً', 30),
  ('الكل', 0),
];

class _PaymentsView extends StatefulWidget {
  final Map<String, dynamic>? session;

  const _PaymentsView({this.session});

  @override
  State<_PaymentsView> createState() => _PaymentsViewState();
}

class _PaymentsViewState extends State<_PaymentsView> {
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _openForm(Widget screen) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );
    if (saved == true && mounted) {
      context.read<VouchersProvider>().refresh();
    }
  }

  Future<void> _openFilters(VouchersProvider provider) async {
    final result = await showModalBottomSheet<VoucherFilters>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _FilterSheet(initial: provider.filters),
    );
    if (result != null) {
      await provider.applyFilters(result);
    }
  }

  void _clearAll(VouchersProvider provider) {
    _searchCtrl.clear();
    provider.applyFilters(VoucherFilters.defaults);
  }

  void _showDetail(
    VouchersProvider provider,
    VoucherItem item,
    bool canCancel,
  ) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => ChangeNotifierProvider<VouchersProvider>.value(
        value: provider,
        child: _VoucherDetailSheet(item: item, canCancel: canCancel),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final role = _roleOf(widget.session);
    final canIssue = _canIssue(role);
    final canCancel = _canCancel(role);
    final provider = context.watch<VouchersProvider>();
    final filters = provider.filters;
    final activeFilters = _activeFilterCount(filters);
    final selectedTab =
        _tabKinds.contains(filters.kind) ? {filters.kind} : <String>{};

    return Scaffold(
      appBar: AppBar(
        title: const Text('سندات القبض والدفع'),
        actions: [
          IconButton(
            tooltip: 'تحديث',
            onPressed: () => provider.refresh(),
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'الصناديق',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CashBoxesScreen()),
            ),
            icon: const Icon(Icons.account_balance_wallet_outlined),
          ),
        ],
      ),
      floatingActionButton: canIssue
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                FloatingActionButton.extended(
                  heroTag: 'vouchers_fab_receipt',
                  backgroundColor: Colors.green.shade600,
                  foregroundColor: Colors.white,
                  onPressed: () => _openForm(const CustomerReceiptScreen()),
                  icon: const Icon(Icons.arrow_downward),
                  label: const Text('سند قبض'),
                ),
                const SizedBox(height: 12),
                FloatingActionButton.extended(
                  heroTag: 'vouchers_fab_voucher',
                  backgroundColor: Colors.red.shade600,
                  foregroundColor: Colors.white,
                  onPressed: () => _openForm(const PaymentVoucherScreen()),
                  icon: const Icon(Icons.arrow_upward),
                  label: const Text('سند دفع'),
                ),
              ],
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: _SummaryCard(summary: provider.summary),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'all', label: Text('الكل')),
                  ButtonSegment(value: 'receipt', label: Text('قبض')),
                  ButtonSegment(value: 'voucher', label: Text('دفع')),
                ],
                selected: selectedTab,
                emptySelectionAllowed: true,
                onSelectionChanged: (selection) {
                  if (selection.isEmpty) return;
                  provider.applyFilters(
                    filters.copyWith(kind: selection.first),
                  );
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (value) => provider.setSearch(value),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText:
                          'بحث: رقم السند، الزبون، الهاتف، رقم الفاتورة، الصندوق، الدفعة، التاريخ',
                      prefixIcon: IconButton(
                        tooltip: 'بحث',
                        icon: const Icon(Icons.search),
                        onPressed: () => provider.setSearch(_searchCtrl.text),
                      ),
                      suffixIcon: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _searchCtrl,
                        builder: (context, value, _) => value.text.isEmpty
                            ? const SizedBox.shrink()
                            : IconButton(
                                tooltip: 'مسح البحث',
                                icon: const Icon(Icons.close),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  provider.setSearch('');
                                },
                              ),
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Badge(
                  isLabelVisible: activeFilters > 0,
                  label: Text('$activeFilters'),
                  child: IconButton.filledTonal(
                    tooltip: 'فلاتر',
                    onPressed: () => _openFilters(provider),
                    icon: const Icon(Icons.tune),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'عدد السندات: ${provider.total}',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                if (!filters.isDefault)
                  TextButton(
                    onPressed: () => _clearAll(provider),
                    child: const Text('مسح الفلاتر'),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _buildContent(
              provider,
              canIssue: canIssue,
              canCancel: canCancel,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(
    VouchersProvider provider, {
    required bool canIssue,
    required bool canCancel,
  }) {
    if (provider.isLoading && provider.vouchers.isEmpty) {
      return const _LoadingList();
    }
    if (provider.error != null && provider.vouchers.isEmpty) {
      return _StateMessage(
        icon: Icons.cloud_off_outlined,
        message: provider.error!,
        actionLabel: 'إعادة المحاولة',
        onAction: () => provider.refresh(),
      );
    }
    if (provider.vouchers.isEmpty) {
      final searching = provider.filters.search.trim().isNotEmpty;
      final filtered = !provider.filters.isDefault;
      return _StateMessage(
        icon: Icons.receipt_long_outlined,
        message: searching
            ? 'لا توجد نتائج مطابقة'
            : filtered
                ? 'لا توجد سندات تطابق الفلاتر'
                : 'لا توجد سندات بعد',
        actionLabel: filtered ? 'مسح الفلاتر' : null,
        onAction: filtered ? () => _clearAll(provider) : null,
      );
    }

    final vouchers = provider.vouchers;
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.extentAfter < 300 && provider.error == null) {
          provider.loadMore();
        }
        return false;
      },
      child: RefreshIndicator(
        onRefresh: () => provider.refresh(),
        child: ListView.builder(
          padding: EdgeInsets.fromLTRB(12, 4, 12, canIssue ? 150 : 16),
          itemCount: vouchers.length + 1,
          itemBuilder: (context, index) {
            if (index == vouchers.length) {
              return _ListFooter(provider: provider);
            }
            final item = vouchers[index];
            return _VoucherCard(
              item: item,
              onTap: () => _showDetail(provider, item, canCancel),
            );
          },
        ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final VoucherSummary summary;

  const _SummaryCard({required this.summary});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _statTile(
                  context,
                  'الوارد (دولار)',
                  formatMoneyGrouped(summary.inUsd, currency: 'USD'),
                  Colors.green.shade600,
                ),
                _statTile(
                  context,
                  'الصادر (دولار)',
                  formatMoneyGrouped(summary.outUsd, currency: 'USD'),
                  scheme.error,
                ),
                _statTile(
                  context,
                  'الصافي (دولار)',
                  formatMoneyGrouped(summary.netUsd, currency: 'USD'),
                  scheme.primary,
                ),
              ],
            ),
            if (summary.byCurrency.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final entry in summary.byCurrency.entries)
                    _currencyChip(context, entry.key, entry.value),
                ],
              ),
            ],
            if (summary.unconvertedCount > 0) ...[
              const SizedBox(height: 8),
              Text(
                '${summary.unconvertedCount} سند بدون معادل بالدولار، '
                'غير محسوب في الإجمالي',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _statTile(
    BuildContext context,
    String label,
    String value,
    Color color,
  ) {
    final theme = Theme.of(context);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              value,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _currencyChip(
    BuildContext context,
    String currency,
    VoucherCurrencyTotals totals,
  ) {
    final theme = Theme.of(context);
    final decimals = _decimalsFor(currency);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        '$currency • وارد ${formatGroupedNumber(totals.inAmount, decimals: decimals)}'
        ' • صادر ${formatGroupedNumber(totals.outAmount, decimals: decimals)}',
        style: theme.textTheme.bodySmall,
      ),
    );
  }
}

class _VoucherCard extends StatelessWidget {
  final VoucherItem item;
  final VoidCallback onTap;

  const _VoucherCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = !item.hasKnownDirection
        ? scheme.onSurfaceVariant
        : item.isIn
            ? Colors.green.shade600
            : scheme.error;
    final reversed = item.status == 'reversed';
    final name =
        item.counterpartyName.isNotEmpty ? item.counterpartyName : 'حركة صندوق';
    final details = [
      _methodLabel(item.method.isNotEmpty ? item.method : item.paymentMethod),
      if (item.boxType.isNotEmpty) 'الصندوق ${item.boxType}',
    ].join(' · ');
    final muted =
        theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final boxColor = CashBoxColors.forBox(item.boxType, item.currency) ??
        scheme.onSurfaceVariant;
    final date = _dateText(item);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: boxColor.withValues(alpha: 0.45)),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: color.withValues(alpha: 0.12),
                child: Icon(
                  !item.hasKnownDirection
                      ? Icons.help_outline
                      : item.isIn
                          ? Icons.arrow_downward
                          : Icons.arrow_upward,
                  color: color,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.kindLabel,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (reversed)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.errorContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'ملغى',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onErrorContainer,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      name,
                      style: theme.textTheme.bodyMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (details.isNotEmpty)
                      Text(
                        details,
                        style: muted?.copyWith(
                          color: boxColor,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (date.isNotEmpty) Text(date, style: muted),
                    if (item.currency != 'USD' && item.equivalentUsd != null)
                      Text(
                        'يعادل ${formatMoneyGrouped(item.equivalentUsd!)}',
                        style: muted,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 140),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerEnd,
                  child: Text(
                    _signedAmount(item),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: color,
                      decoration: reversed ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VoucherDetailSheet extends StatelessWidget {
  final VoucherItem item;
  final bool canCancel;

  const _VoucherDetailSheet({required this.item, required this.canCancel});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<VouchersProvider>();
    final theme = Theme.of(context);
    final reversed = item.status == 'reversed';
    final rows = <(String, String)>[
      ('نوع السند', item.kindLabel),
      ('الحالة', _statusLabel(item)),
      ('رقم السند', item.paymentId),
      ('الطرف', item.counterpartyName),
      (
        'طريقة الدفع',
        _methodLabel(item.method.isNotEmpty ? item.method : item.paymentMethod)
      ),
      ('الصندوق', item.boxType),
      ('العملة', item.currencyLabel),
      if (item.currency != 'USD')
        (
          'المعادل بالدولار',
          item.equivalentUsd == null
              ? 'غير محسوب'
              : formatMoneyGrouped(item.equivalentUsd!),
        ),
      (
        'سعر الصرف',
        item.exchangeRate > 0
            ? formatGroupedNumber(item.exchangeRate, decimals: 2)
            : '',
      ),
      ('تاريخ السند', _dateText(item)),
      (
        'وقت التسجيل',
        item.createdAt.replaceFirst('T', ' ').split('.').first,
      ),
      ('المنفذ', item.createdBy),
      ('الملاحظة', item.note),
      ('المرجع', item.reference),
      ('رقم الإيصال', item.receiptId),
      ('رقم سند الدفع', item.paymentVoucherId),
      ('عكس لسند', item.reversalOf),
      ('ملغى بواسطة', item.reversedBy),
    ];
    final visible = rows.where((row) => row.$2.trim().isNotEmpty).toList();

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        16,
        4,
        16,
        16 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _signedAmount(item),
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: !item.hasKnownDirection
                  ? theme.colorScheme.onSurfaceVariant
                  : item.isIn
                      ? Colors.green.shade600
                      : theme.colorScheme.error,
              decoration: reversed ? TextDecoration.lineThrough : null,
            ),
          ),
          const SizedBox(height: 12),
          for (final row in visible) _detailRow(context, row.$1, row.$2),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => _sharePdf(context, rows: visible),
            icon: const Icon(Icons.picture_as_pdf_outlined),
            label: const Text('طباعة / مشاركة PDF'),
          ),
          if (canCancel && item.canCancel) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: theme.colorScheme.error,
                foregroundColor: theme.colorScheme.onError,
              ),
              onPressed: provider.isCancelling
                  ? null
                  : () => _confirmCancel(context, provider),
              icon: provider.isCancelling
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.block),
              label: const Text('إلغاء السند'),
            ),
            const SizedBox(height: 6),
            Text(
              'الإلغاء ينشئ سند عكس ويبقي السند الأصلي ظاهراً بحالة ملغى',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }

  Widget _detailRow(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(value, style: theme.textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }

  Future<void> _sharePdf(
    BuildContext context, {
    required List<(String, String)> rows,
  }) async {
    final title = item.kindLabel;
    final amountText = _signedAmount(item);
    final now = DateTime.now();
    final generatedAt =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    try {
      await VoucherPdfService.share(
        title: title,
        amountText: amountText,
        rows: rows,
        paymentId: item.paymentId,
        generatedAt: generatedAt,
      );
    } catch (_) {
      if (context.mounted) AppToast.error('تعذّر إنشاء ملف PDF للسند');
    }
  }

  Future<void> _confirmCancel(
    BuildContext context,
    VouchersProvider provider,
  ) async {
    final navigator = Navigator.of(context);
    final pendingReason = provider.pendingReversalReason(item.paymentId);
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _CancelReasonDialog(initialReason: pendingReason),
    );
    if (reason == null || !context.mounted) return;
    try {
      final message = await provider.cancelVoucher(item, reason);
      if (!context.mounted) return;
      AppToast.success(message);
      navigator.pop();
    } catch (e) {
      if (context.mounted) {
        AppToast.error(e is StateError ? e.message : 'تعذّر إلغاء السند');
      }
    }
  }
}

class _CancelReasonDialog extends StatefulWidget {
  final String? initialReason;

  const _CancelReasonDialog({this.initialReason});

  @override
  State<_CancelReasonDialog> createState() => _CancelReasonDialogState();
}

class _CancelReasonDialogState extends State<_CancelReasonDialog> {
  late final _ctrl = TextEditingController(text: widget.initialReason);
  String? _error;

  bool get _isRetry => widget.initialReason != null;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _ctrl.text.trim();
    if (text.length < 3) {
      setState(() => _error = 'اكتب سبب الإلغاء (3 أحرف على الأقل)');
      return;
    }
    Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_isRetry ? 'إعادة محاولة عكس السند' : 'سبب إلغاء السند'),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        maxLines: 2,
        readOnly: _isRetry,
        decoration: InputDecoration(
          hintText: 'مثال: خطأ في المبلغ',
          errorText: _error,
        ),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('تراجع'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(_isRetry ? 'إعادة المحاولة' : 'إلغاء السند'),
        ),
      ],
    );
  }
}

class _FilterSheet extends StatefulWidget {
  final VoucherFilters initial;

  const _FilterSheet({required this.initial});

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late VoucherFilters _draft;

  @override
  void initState() {
    super.initState();
    _draft = widget.initial;
  }

  void _update(VoucherFilters next) => setState(() => _draft = next);

  void _reset() => setState(() {
        _draft = VoucherFilters(kind: _draft.kind, search: _draft.search);
      });

  void _applyPreset(int days) {
    final now = DateTime.now();
    if (days == 0) {
      _update(_draft.copyWith(dateFrom: '', dateTo: ''));
      return;
    }
    _update(_draft.copyWith(
      dateFrom: _fmtDate(now.subtract(Duration(days: days - 1))),
      dateTo: _fmtDate(now),
    ));
  }

  Future<void> _pickDate({required bool from}) async {
    final current = DateTime.tryParse(from ? _draft.dateFrom : _draft.dateTo);
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? DateTime.now(),
      firstDate: DateTime(2015),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    final value = _fmtDate(picked);
    _update(from
        ? _draft.copyWith(dateFrom: value)
        : _draft.copyWith(dateTo: value));
  }

  Widget _choiceGroup(
    String title,
    List<(String, String)> options,
    String selected,
    ValueChanged<String> onSelected,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final option in options)
                ChoiceChip(
                  label: Text(option.$2),
                  selected: selected == option.$1,
                  onSelected: (_) => onSelected(option.$1),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        16,
        4,
        16,
        16 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('فلترة السندات', style: theme.textTheme.titleLarge),
              ),
              TextButton(onPressed: _reset, child: const Text('إعادة ضبط')),
            ],
          ),
          const SizedBox(height: 8),
          Text('التاريخ', style: theme.textTheme.labelLarge),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final preset in _datePresets)
                ActionChip(
                  label: Text(preset.$1),
                  onPressed: () => _applyPreset(preset.$2),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pickDate(from: true),
                  icon: const Icon(Icons.event),
                  label: Text(
                    _draft.dateFrom.isEmpty
                        ? 'من تاريخ'
                        : 'من ${_draft.dateFrom}',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pickDate(from: false),
                  icon: const Icon(Icons.event),
                  label: Text(
                    _draft.dateTo.isEmpty
                        ? 'إلى تاريخ'
                        : 'إلى ${_draft.dateTo}',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _choiceGroup(
            'الاتجاه',
            _directionOptions,
            _draft.direction,
            (value) => _update(_draft.copyWith(direction: value)),
          ),
          _choiceGroup(
            'الحالة',
            _statusOptions,
            _draft.status,
            (value) => _update(_draft.copyWith(status: value)),
          ),
          _choiceGroup(
            'طريقة الدفع',
            _methodOptions,
            _draft.method,
            (value) => _update(_draft.copyWith(method: value)),
          ),
          _choiceGroup(
            'العملة',
            _currencyOptions,
            _draft.currency,
            (value) => _update(_draft.copyWith(currency: value)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _draft),
            child: const Text('تطبيق الفلاتر'),
          ),
        ],
      ),
    );
  }
}

class _ListFooter extends StatelessWidget {
  final VouchersProvider provider;

  const _ListFooter({required this.provider});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (provider.isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (provider.error != null) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Text(provider.error!, textAlign: TextAlign.center),
            TextButton(
              onPressed: () =>
                  provider.hasMore ? provider.loadMore() : provider.refresh(),
              child: const Text('إعادة المحاولة'),
            ),
          ],
        ),
      );
    }
    if (!provider.hasMore) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Center(
          child: Text(
            'تم عرض كل السندات',
            style: theme.textTheme.bodySmall,
          ),
        ),
      );
    }
    return const SizedBox(height: 40);
  }
}

class _LoadingList extends StatelessWidget {
  const _LoadingList();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Shimmer.fromColors(
      baseColor: scheme.surfaceContainerHighest,
      highlightColor: scheme.surface,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
        itemCount: 6,
        itemBuilder: (context, index) => Container(
          height: 84,
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }
}

class _StateMessage extends StatelessWidget {
  final IconData icon;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _StateMessage({
    required this.icon,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}
