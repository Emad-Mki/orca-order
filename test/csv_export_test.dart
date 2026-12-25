import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/services/csv_export.dart';

void main() {
  test('CSV cells escape spreadsheet formula prefixes', () {
    expect(csvCell('=1+1'), "'=1+1");
    expect(csvCell('+SUM(A1)'), "'+SUM(A1)");
    expect(csvCell('@x'), "'@x");
    expect(csvCell('-1'), "'-1");
    expect(csvCell('\tvalue'), "'\tvalue");
    expect(csvCell('\rvalue'), "\"'\rvalue\"");
  });

  test('CSV builder preserves quoting while escaping formula cells', () {
    final csv = buildCsv(
      const ['reason', 'customer'],
      const [
        ['=1+1', 'Name, "quoted"'],
      ],
    );

    expect(csv, '\uFEFFreason,customer\r\n\'=1+1,"Name, ""quoted"""\r\n');
  });
}
