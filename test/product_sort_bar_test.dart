import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/utils/product_sorting.dart';
import 'package:orca_order/widgets/product_sort_bar.dart';

class _SortHost extends StatefulWidget {
  final bool canSortByPrice;
  final List<(OrderProductSort, SortDirection)> log;

  const _SortHost({required this.canSortByPrice, required this.log});

  @override
  State<_SortHost> createState() => _SortHostState();
}

class _SortHostState extends State<_SortHost> {
  OrderProductSort _sort = OrderProductSort.defaultOrder;
  SortDirection _direction = SortDirection.ascending;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 320,
          child: ProductSortBar(
            sort: _sort,
            direction: _direction,
            canSortByPrice: widget.canSortByPrice,
            onChanged: (sort, direction) {
              widget.log.add((sort, direction));
              setState(() {
                _sort = sort;
                _direction = direction;
              });
            },
          ),
        ),
      ),
    );
  }
}

void main() {
  group('nextSortSelection', () {
    test('choosing a new option starts ascending', () {
      final next = nextSortSelection(
        current: OrderProductSort.defaultOrder,
        currentDirection: SortDirection.ascending,
        chosen: OrderProductSort.name,
      );
      expect(next.sort, OrderProductSort.name);
      expect(next.direction, SortDirection.ascending);
    });

    test('choosing the active option flips direction', () {
      final next = nextSortSelection(
        current: OrderProductSort.name,
        currentDirection: SortDirection.ascending,
        chosen: OrderProductSort.name,
      );
      expect(next.sort, OrderProductSort.name);
      expect(next.direction, SortDirection.descending);

      final back = nextSortSelection(
        current: OrderProductSort.name,
        currentDirection: SortDirection.descending,
        chosen: OrderProductSort.name,
      );
      expect(back.direction, SortDirection.ascending);
    });

    test('newest starts descending', () {
      final next = nextSortSelection(
        current: OrderProductSort.defaultOrder,
        currentDirection: SortDirection.ascending,
        chosen: OrderProductSort.newest,
      );
      expect(next.sort, OrderProductSort.newest);
      expect(next.direction, SortDirection.descending);
    });

    test('default resets to ascending', () {
      final next = nextSortSelection(
        current: OrderProductSort.price,
        currentDirection: SortDirection.descending,
        chosen: OrderProductSort.defaultOrder,
      );
      expect(next.sort, OrderProductSort.defaultOrder);
      expect(next.direction, SortDirection.ascending);
    });
  });

  group('ProductSortBar', () {
    testWidgets('shows only the trigger button when no sort is active',
        (tester) async {
      await tester.pumpWidget(
        _SortHost(canSortByPrice: true, log: []),
      );
      expect(find.text('ترتيب'), findsOneWidget);
      expect(find.text('الاسم'), findsNothing);
      expect(find.byIcon(Icons.arrow_upward), findsNothing);
    });

    testWidgets('selecting name then re-selecting flips direction',
        (tester) async {
      final log = <(OrderProductSort, SortDirection)>[];
      await tester.pumpWidget(_SortHost(canSortByPrice: true, log: log));

      await tester.tap(find.text('ترتيب'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'الاسم'));
      await tester.pumpAndSettle();

      expect(log.last, (OrderProductSort.name, SortDirection.ascending));
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'الاسم'),
          matching: find.byIcon(Icons.arrow_upward),
        ),
        findsOneWidget,
      );
      // القائمة تبقى مفتوحة بعد اختيار خيار غير الافتراضي.
      expect(find.widgetWithText(ListTile, 'الاسم'), findsOneWidget);

      await tester.tap(find.widgetWithText(ListTile, 'الاسم'));
      await tester.pumpAndSettle();
      expect(log.last, (OrderProductSort.name, SortDirection.descending));
    });

    testWidgets('choosing default closes the sheet and resets the sort',
        (tester) async {
      final log = <(OrderProductSort, SortDirection)>[];
      await tester.pumpWidget(_SortHost(canSortByPrice: true, log: log));

      await tester.tap(find.text('ترتيب'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'الأحدث'));
      await tester.pumpAndSettle();
      expect(log.last, (OrderProductSort.newest, SortDirection.descending));

      await tester.tap(find.widgetWithText(ListTile, 'الافتراضي'));
      await tester.pumpAndSettle();
      expect(log.last, (OrderProductSort.defaultOrder, SortDirection.ascending));
      expect(find.widgetWithText(ListTile, 'الافتراضي'), findsNothing);
      expect(find.byIcon(Icons.arrow_downward), findsNothing);
    });

    testWidgets('price option is hidden when the user cannot see prices',
        (tester) async {
      await tester.pumpWidget(
        _SortHost(canSortByPrice: false, log: []),
      );
      await tester.tap(find.text('ترتيب'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'السعر'), findsNothing);
      expect(find.widgetWithText(ListTile, 'الاسم'), findsOneWidget);
    });

    testWidgets('price option is shown when allowed', (tester) async {
      await tester.pumpWidget(
        _SortHost(canSortByPrice: true, log: []),
      );
      await tester.tap(find.text('ترتيب'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'السعر'), findsOneWidget);
    });

    testWidgets('does not overflow on a narrow 320px layout with an active sort',
        (tester) async {
      await tester.pumpWidget(
        _SortHost(canSortByPrice: true, log: []),
      );
      await tester.tap(find.text('ترتيب'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'السعر'));
      await tester.pumpAndSettle();
      // أي تجاوز أفقي يُبلَّغ كخطأ من Flutter ويُفشل الاختبار.
      expect(tester.takeException(), isNull);
    });
  });
}
