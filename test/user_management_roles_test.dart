import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/screens/user_management_screen.dart';

void main() {
  testWidgets('normalizes legacy roles and retains unknown role labels',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: UserManagementScreen(
        session: const {'role': 'admin'},
        usersLoader: () async => {
          'users': [
            {
              'user_id': '1',
              'username': 'legacy',
              'full_name': 'Legacy Account',
              'role': 'user',
              'status': 'active',
            },
            {
              'user_id': '2',
              'username': 'unknown',
              'full_name': 'Unknown Account',
              'role': 'old_custom_role',
              'status': 'active',
            },
          ],
        },
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('legacy · مندوب مبيعات'), findsOneWidget);
    expect(
        find.textContaining('دور غير معروف (old_custom_role)'), findsOneWidget);
    await tester.tap(find.byTooltip('تعديل').first);
    await tester.pumpAndSettle();
    expect(find.text('معرف صندوق التحصيل'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('city filter resets when the selected city disappears',
      (tester) async {
    var city = 'دمشق';
    await tester.pumpWidget(MaterialApp(
      home: UserManagementScreen(
        session: const {'role': 'admin'},
        usersLoader: () async => {
          'users': [
            {
              'user_id': '1',
              'username': 'account',
              'full_name': 'Account',
              'role': 'customer',
              'status': 'active',
              'city': city,
            },
          ],
        },
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('كل المدن'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('دمشق').last);
    await tester.pumpAndSettle();
    city = 'حلب';
    await tester.tap(find.byTooltip('تحديث'));
    await tester.pumpAndSettle();
    expect(find.text('كل المدن'), findsOneWidget);
    expect(find.text('Account'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
