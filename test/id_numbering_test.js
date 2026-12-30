const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

function createBackend(options = {}) {
  const sheets = new Map();
  const scriptProperties = {
    SPREADSHEET_ID: 'test-sheet',
    ...(options.properties || {}),
    getProperty(key) {
      return Object.prototype.hasOwnProperty.call(this, key) ? this[key] : null;
    },
    setProperty(key, value) {
      this[key] = String(value);
    },
  };
  let year = options.year || 2026;
  let activeLocks = 0;
  let maximumLocks = 0;
  let releases = 0;

  const makeSheet = (name, initialRows = []) => {
    const rows = initialRows.map(row => [...row]);
    const sheet = {
      rows,
      getLastRow: () => rows.length,
      getLastColumn: () => rows.reduce((max, row) => Math.max(max, row.length), 0),
      getDataRange: () => ({ getValues: () => rows.map(row => [...row]) }),
      getRange(row, column, rowCount = 1, columnCount = 1) {
        return {
          getValues() {
            return Array.from({ length: rowCount }, (_, r) =>
              Array.from({ length: columnCount }, (_, c) =>
                (rows[row - 1 + r] || [])[column - 1 + c] ?? ''
              )
            );
          },
          setValues(values) {
            values.forEach((valueRow, r) => {
              const targetRow = row - 1 + r;
              if (!rows[targetRow]) rows[targetRow] = [];
              valueRow.forEach((value, c) => {
                rows[targetRow][column - 1 + c] = value;
              });
            });
          },
          setValue(value) {
            if (!rows[row - 1]) rows[row - 1] = [];
            rows[row - 1][column - 1] = value;
          },
          setNumberFormat() {},
        };
      },
      appendRow(row) {
        rows.push([...row]);
      },
    };
    sheets.set(name, sheet);
    return sheet;
  };

  makeSheet('Users', [['user_id', 'username'], ['USR-00001', 'legacy']]);
  makeSheet('Customers', [['customer_id']]);
  makeSheet('Offers', [['offer_id']]);
  makeSheet('Orders', [['order_id', 'posting_id']]);
  makeSheet('Order_Items', [['item_id']]);
  makeSheet('Payments', [['payment_id', 'receipt_id']]);
  makeSheet('Sales_Invoices', [['invoice_id']]);
  makeSheet('Sales_Invoice_Items', [['item_id']]);
  makeSheet('Sales_Invoice_Allocations', [['allocation_id']]);
  makeSheet('Shipments', [['shipment_id']]);
  makeSheet('Low_Stock_Requests', [['request_id']]);
  makeSheet('Support_Tickets', [['ticket_id']]);
  makeSheet('Inventory_Movements', [['movement_id']]);
  makeSheet('Audit_Log', [['log_id']]);
  makeSheet('Sales_Invoice_Audit', [['audit_id']]);
  makeSheet('Notifications', [['notification_id']]);
  if (!options.omitCounters) {
    makeSheet(
      'Counters',
      options.emptyCounters
        ? []
        : [['prefix', 'series', 'year', 'last_number', 'updated_at']],
    );
  }

  const context = {
    Date,
    JSON,
    Math,
    Object,
    Array,
    String,
    Number,
    Error,
    RegExp,
    PropertiesService: { getScriptProperties: () => scriptProperties },
    Utilities: {
      formatDate: (_date, zone, pattern) => {
        assert.equal(zone, 'Asia/Riyadh');
        assert.equal(pattern, 'yyyy');
        return String(year);
      },
    },
    Session: { getScriptTimeZone: () => 'Asia/Riyadh' },
    LockService: {
      getScriptLock: () => ({
        tryLock() {
          activeLocks++;
          maximumLocks = Math.max(maximumLocks, activeLocks);
          return true;
        },
        releaseLock() {
          assert.ok(sheets.get('Counters').getLastRow() >= 2,
            'counter is persisted before releasing the lock');
          activeLocks--;
          releases++;
        },
      }),
    },
    SpreadsheetApp: {
      openById: () => ({
        getSheetByName: name => sheets.get(name) || null,
        insertSheet: name => makeSheet(name),
      }),
    },
    Logger: { log() {} },
  };
  vm.createContext(context);
  vm.runInContext(
    fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8'),
    context,
  );
  return {
    context,
    sheets,
    setYear(value) { year = value; },
    get releases() { return releases; },
    get maximumLocks() { return maximumLocks; },
  };
}

test('updates a matching row in place and reports missing keys', () => {
  const backend = createBackend();
  const { context, sheets } = backend;
  assert.equal(
    context._updateByField('Users', 'user_id', 'USR-00001', { username: 'renamed' }),
    true,
  );
  assert.deepEqual(sheets.get('Users').rows[1], ['USR-00001', 'renamed']);
  assert.equal(
    context._updateByField('Users', 'user_id', 'USR-99999', { username: 'x' }),
    false,
  );
});

test('generates sequential, padded IDs independently per prefix and year', () => {
  const backend = createBackend();
  const { context } = backend;
  assert.equal(context.generateId('USR'), 'USR-A2600000001');
  assert.deepEqual(
    Array.from(context.generateId('ITM', 2)),
    ['ITM-A2600000001', 'ITM-A2600000002'],
  );
  assert.equal(context.generateId('USR'), 'USR-A2600000002');
  backend.setYear(2027);
  assert.equal(context.generateId('USR'), 'USR-A2700000001');
  assert.equal(context.isValidNewId('USR-A2600000001', 'USR'), true);
  assert.equal(context.isValidNewId('USR-00001', 'USR'), false);
  assert.equal(backend.maximumLocks, 1);
  assert.equal(backend.releases, 4);
});

test('resumes from matching IDs already present without renumbering legacy rows', () => {
  const backend = createBackend();
  backend.sheets.get('Customers').rows.push(['CUS-A2600000007']);
  assert.equal(backend.context.generateId('CUS'), 'CUS-A2600000008');
  assert.equal(backend.sheets.get('Users').rows[1][0], 'USR-00001');
});

test('initializes a missing counter sheet with one header row', () => {
  const backend = createBackend({ omitCounters: true });
  assert.equal(backend.context.generateId('PAY'), 'PAY-A2600000001');
  const rows = backend.sheets.get('Counters').rows;
  assert.deepEqual(rows[0], ['prefix', 'series', 'year', 'last_number', 'updated_at']);
  assert.equal(rows.length, 2);
});

test('initializes an empty counter sheet with one header row', () => {
  const backend = createBackend({ emptyCounters: true });
  assert.equal(backend.context.generateId('PAY'), 'PAY-A2600000001');
  const rows = backend.sheets.get('Counters').rows;
  assert.deepEqual(rows[0], ['prefix', 'series', 'year', 'last_number', 'updated_at']);
  assert.equal(rows.length, 2);
});

test('rejects invalid prefixes, invalid batches, and exhausted sequences', () => {
  const backend = createBackend({ properties: { ID_SEQUENCE_WIDTH: 6 } });
  assert.throws(() => backend.context.generateId('BAD'), /نوع المعرّف/);
  assert.throws(() => backend.context.generateId('PAY', 0), /عدد المعرّفات/);
  backend.sheets.get('Counters').appendRow(['PAY', 'A', 2026, 999999, '']);
  assert.throws(() => backend.context.generateId('PAY'), /نفد تسلسل/);
});

test('rejects corrupt or duplicate counter rows instead of issuing malformed IDs', () => {
  const corrupt = createBackend();
  corrupt.sheets.get('Counters').appendRow(['PAY', 'A', 2026, 'not-a-number', '']);
  assert.throws(
    () => corrupt.context.generateId('PAY'),
    /قيمة عدّاد المعرّفات غير صالحة/,
  );

  const duplicate = createBackend();
  duplicate.sheets.get('Counters').appendRow(['PAY', 'A', 2026, 1, '']);
  duplicate.sheets.get('Counters').appendRow(['PAY', 'A', 2026, 2, '']);
  assert.throws(
    () => duplicate.context.generateId('PAY'),
    /أكثر من عدّاد/,
  );
});
