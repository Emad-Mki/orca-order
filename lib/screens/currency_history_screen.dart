import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/currency_provider.dart';
import '../services/currency_service.dart';
import '../utils/permissions.dart';

class CurrencyHistoryScreen extends StatelessWidget {
  const CurrencyHistoryScreen({super.key, required this.session});

  final Map<String, dynamic> session;

  bool get _isAdmin =>
      PermissionHelper.fromString(session['role']?.toString() ?? '') ==
      AppRole.admin;

  @override
  Widget build(BuildContext context) {
    if (!_isAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('سجل أسعار الصرف')),
        body: const Center(child: Text('هذه الشاشة متاحة للمدير فقط')),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('سجل أسعار الصرف')),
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
                  Text(provider.error.toString()),
                  TextButton(
                    onPressed: provider.load,
                    child: const Text('إعادة المحاولة'),
                  ),
                ],
              ),
            );
          }
          if (provider.rates.isEmpty) {
            return const Center(child: Text('لا توجد أسعار صرف محفوظة'));
          }
          final rates = provider.rates.toList()
            ..sort((a, b) => b.effectiveFrom.compareTo(a.effectiveFrom));
          return RefreshIndicator(
            onRefresh: provider.load,
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: rates.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final rate = rates[index];
                return ListTile(
                  leading: const Icon(Icons.currency_exchange),
                  title: Text(
                    CurrencyService.formatPrice(rate.rate, Currency.syp),
                  ),
                  subtitle: Text(
                    '${rate.effectiveFrom.toLocal()}'
                    '${rate.createdBy.isEmpty ? '' : '\nعدّل بواسطة: ${rate.createdBy}'}'
                    '${rate.note == null || rate.note!.isEmpty ? '' : '\n${rate.note}'}',
                  ),
                  isThreeLine: rate.note?.isNotEmpty == true,
                );
              },
            ),
          );
        },
      ),
    );
  }
}
