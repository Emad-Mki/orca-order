import 'package:flutter/material.dart';

import '../screens/audit_log_screen.dart';

/// زر "سجل التغييرات" يفتح سجل عمليات كيان واحد (طلب، فاتورة، كشف عميل، منتج)
class EntityAuditButton extends StatelessWidget {
  final String entity;
  final String entityId;
  final String title;
  final Map<String, dynamic>? session;

  const EntityAuditButton({
    super.key,
    required this.entity,
    required this.entityId,
    required this.title,
    this.session,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'سجل التغييرات',
      icon: const Icon(Icons.history),
      onPressed: entityId.isEmpty
          ? null
          : () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => AuditLogScreen(
                    session: session,
                    entity: entity,
                    entityId: entityId,
                    title: title,
                  ),
                ),
              ),
    );
  }
}
