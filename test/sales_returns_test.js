const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

function loadBackend() {
  const tables = {};
  const properties = {
    SPREADSHEET_ID: 'test',
    SALES_USD_DECIMALS: '2',
    SALES_SYP_DECIMALS: '0',
    getProperty(key) {
      return this[key] || null;
    },
    setProperty(key, value) {
      this[key] = value;
    },
  };
  const context = {
    Date,
    JSON,
    Math,
    Object,
    Array,
    String,
    Number,
    Error,
    Logger: { log() {} },
    PropertiesService: { getScriptProperties: () => properties },
    SpreadsheetApp: {
      ProtectionType: { SHEET: 'sheet' },
      openById() {
        return {
          insertSheet(name) {
            tables[name] = [[]];
            return this.getSheetByName(name);
          },
          getSheetByName(name) {
            if (!tables[name]) return null;
            return {
              getLastRow: () => tables[name].length,
              getLastColumn: () => (tables[name][0] || []).length,
              getMaxRows: () => tables[name].length,
              isSheetHidden: () => false,
              hideSheet: () => {},
              getProtections: () => [],
              protect: () => {
                const protection = {
                  setDescription: () => protection,
                  setWarningOnly: () => protection,
                  getEditors: () => [],
                  removeEditors: () => {},
                  canDomainEdit: () => false,
                  setDomainEdit: () => protection,
                };
                return protection;
              },
              getDataRange: () => ({
                getValues: () => tables[name].map(row => [...row]),
                getDisplayValues: () => tables[name].map(row =>
                  row.map(value => String(value ?? ''))
                ),
              }),
              setFrozenRows() {},
              appendRow(row) {
                tables[name].push([...row]);
              },
              deleteRow(row) {
                tables[name].splice(row - 1, 1);
              },
              getRange(row, column, rowCount = 1, columnCount = 1) {
                return {
                  setNumberFormat() {},
                  getValues() {
                    return Array.from({ length: rowCount }, (_, r) =>
                      Array.from({ length: columnCount }, (_, c) =>
                        tables[name][row - 1 + r]?.[column - 1 + c] ?? ''
                      )
                    );
                  },
                  getDisplayValues() {
                    return Array.from({ length: rowCount }, (_, r) =>
                      Array.from({ length: columnCount }, (_, c) =>
                        String(tables[name][row - 1 + r]?.[column - 1 + c] ?? '')
                      )
                    );
                  },
                  setValues(values) {
                    values.forEach((valueRow, r) => {
                      const targetRow = row - 1 + r;
                      if (!tables[name][targetRow]) tables[name][targetRow] = [];
                      valueRow.forEach((value, c) => {
                        tables[name][targetRow][column - 1 + c] = value;
                      });
                    });
                  },
                  setValue(value) {
                    if (!tables[name][row - 1]) tables[name][row - 1] = [];
                    tables[name][row - 1][column - 1] = value;
                  },
                  setNumberFormat() {},
                };
              },
            };
          },
        };
      },
    },
    LockService: {
      getScriptLock: () => ({ waitLock() {}, tryLock: () => true, releaseLock() {} }),
    },
    Session: { getScriptTimeZone: () => 'UTC' },
    Utilities: {
      DigestAlgorithm: { SHA_256: 'SHA_256' },
      formatDate(date, _zone, format) {
        if (format === 'yyyy') return String(date.getUTCFullYear());
        return `${String(date.getUTCFullYear()).slice(-2)}${String(date.getUTCMonth() + 1).padStart(2, '0')}${String(date.getUTCDate()).padStart(2, '0')}`;
      },
      computeDigest(_algorithm, text) {
        const crypto = require('node:crypto');
        return Array.from(crypto.createHash('sha256').update(String(text)).digest(),
          byte => byte);
      },
    },
  };
  vm.createContext(context);
  vm.runInContext(
    fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8'),
    context,
  );
  context.H = vm.runInContext('H', context);
  for (const [name, columns] of Object.entries(context.H)) {
    tables[name] = [Array.from(columns)];
  }
  context.testTables = tables;
  context.testProperties = properties;
  return context;
}

test('return discount allocation uses largest remainders and preserves every minor unit', () => {
  const backend = loadBackend();
  const allocate = backend._salesReturnAllocateMinor_;
  for (const [total, weights] of [
    [5, [1, 1, 1]],
    [17, [2, 5, 11]],
    [101, [33, 33, 34]],
    [0, [4, 8]],
  ]) {
    const result = allocate(total, weights.map(weight => ({ weight })));
    assert.equal(result.reduce((sum, part) => sum + part, 0), total);
    assert.equal(result.length, weights.length);
    assert.ok(result.every(part => part >= 0));
  }
  assert.deepEqual(
    Array.from(allocate(5, [{ weight: 1 }, { weight: 1 }, { weight: 1 }])),
    [2, 2, 1],
  );
});

test('return sheets and ID prefixes are included in the idempotent setup schema', () => {
  const backend = loadBackend();
  assert.deepEqual(
    Array.from(backend.H.Sales_Returns),
    [
      'return_id', 'source_type', 'original_invoice_id', 'original_order_id',
      'invoice_number', 'customer_id', 'customer_name', 'return_date',
      'status', 'reason', 'note', 'currency', 'subtotal', 'discount_allocated',
      'net_total', 'settlement_method', 'client_request_id', 'created_by',
      'approved_by', 'approved_at', 'received_at', 'updated_at',
    ],
  );
  assert.ok(backend.H.Payments.includes('return_id'));
  assert.equal(vm.runInContext('ID_PREFIXES.RMA.sheet', backend), 'Sales_Returns');
  assert.equal(vm.runInContext('ID_PREFIXES.RIT.sheet', backend), 'Sales_Return_Items');
  assert.equal(vm.runInContext('ID_PREFIXES.RAL.sheet', backend), 'Sales_Return_Allocations');
});

test('setup migration appends missing columns without changing legacy rows or columns', () => {
  const backend = loadBackend();
  for (const [sheet, rows] of [
    ['Sales_Returns', [['return_id', 'legacy_note'], ['RMA-OLD', 'keep']]],
    ['Sales_Return_Items', [['return_item_id', 'legacy_note'], ['RIT-OLD', 'keep']]],
    ['Sales_Return_Allocations', [['return_allocation_id', 'legacy_note'], ['RAL-OLD', 'keep']]],
    ['Payments', [['payment_id', 'amount'], ['PAY-OLD', 25]]],
  ]) {
    backend.testTables[sheet] = rows.map(row => [...row]);
  }
  backend.setupSystem();
  for (const [sheet, key, legacyRow] of [
    ['Sales_Returns', 'return_id', ['RMA-OLD', 'keep']],
    ['Sales_Return_Items', 'return_item_id', ['RIT-OLD', 'keep']],
    ['Sales_Return_Allocations', 'return_allocation_id', ['RAL-OLD', 'keep']],
    ['Payments', 'payment_id', ['PAY-OLD', 25]],
  ]) {
    const table = backend.testTables[sheet];
    assert.ok(table[0].includes(key));
    for (const requiredColumn of backend.H[sheet]) {
      assert.ok(table[0].includes(requiredColumn), `${sheet} missing ${requiredColumn}`);
    }
    assert.equal(table.length, 2);
    assert.deepEqual(table[1].slice(0, legacyRow.length), legacyRow);
  }
});

test('return creation is idempotent and final partial returns exactly exhaust invoice line and discount', () => {
  const backend = loadBackend();
  backend.testProperties.SALES_USD_DECIMALS = '3';
  const invoice = {
    invoice_id: 'SIV-A2600000001',
    invoice_number: 'INV-1',
    customer_id: 'CUS-A2600000001',
    customer_name: 'Customer',
    status: 'posted',
    currency: 'USD',
    subtotal: 100,
    discount: 10,
    net_total: 90,
    net_received: 0,
  };
  backend.testTables.Sales_Invoices.push(
    Array.from(backend.H.Sales_Invoices, key => invoice[key] ?? ''),
  );
  const customer = {
    customer_id: invoice.customer_id,
    full_name: invoice.customer_name,
    opening_usd: 0,
    opening_syp: 0,
    created_at: '2026-01-01T00:00:00.000Z',
  };
  backend.testTables.Customers.push(
    Array.from(backend.H.Customers, key => customer[key] ?? ''),
  );
  for (const [id, quantity, lineTotal] of [
    ['SII-A2600000001', 2, 50],
    ['SII-A2600000002', 1, 50],
  ]) {
    const item = {
      item_id: id,
      invoice_id: invoice.invoice_id,
      code: `P-${id.slice(-1)}`,
      name_snapshot: 'Part',
      unit: 'piece',
      unit_factor: 1,
      quantity,
      unit_price: lineTotal / quantity,
      line_total: lineTotal,
    };
    backend.testTables.Sales_Invoice_Items.push(
      Array.from(backend.H.Sales_Invoice_Items, key => item[key] ?? ''),
    );
    const product = { code: `P-${id.slice(-1)}`, quantity: 10 };
    backend.testTables.Products.push(
      Array.from(backend.H.Products, key => product[key] ?? ''),
    );
  }
  const makeReturn = (requestId, itemId, quantity) => backend._handleCreateSalesReturn_({
    original_invoice_id: invoice.invoice_id,
    client_request_id: requestId,
    reason: 'فحص',
    items: [{ original_item_id: itemId, quantity }],
  }, { role: 'accountant', username: 'test-accountant' });
  const first = makeReturn('request-00000001', 'SII-A2600000001', 1);
  assert.equal(first.return.status, 'pending_approval');
  assert.equal(makeReturn('request-00000001', 'SII-A2600000001', 1).duplicate, true);
  assert.equal(first.return.net_total, 22.5);
  assert.throws(
    () => makeReturn('request-overreturn', 'SII-A2600000001', 2),
    /تتجاوز المتبقي/,
  );
  assert.throws(
    () => backend._handleCreateSalesReturn_({
      original_invoice_id: invoice.invoice_id,
      client_request_id: 'request-unauthorized',
      reason: 'فحص',
      items: [{ original_item_id: 'SII-A2600000002', quantity: 1 }],
    }, { role: 'customer', username: 'customer' }),
    /صلاحية/,
  );

  const approve = (result, allocationType = 'invoice_credit') => backend._handleApproveSalesReturn_({
    return_id: result.return.return_id,
    client_request_id: `approve-${result.return.return_id}`,
    allocations: [{ allocation_type: allocationType, amount_usd: result.return.net_total }],
  }, { role: 'accountant', username: 'test-accountant' });
  assert.equal(approve(first).return.status, 'settled');
  const invoiceCredit = backend._all('Sales_Invoice_Allocations').find(
    allocation => allocation.return_id === first.return.return_id,
  );
  assert.equal(invoiceCredit.amount_usd, 22.5);
  const second = makeReturn('request-00000002', 'SII-A2600000001', 1);
  assert.equal(second.return.net_total, 22.5);
  assert.equal(approve(second).return.status, 'settled');
  const third = makeReturn('request-00000003', 'SII-A2600000002', 1);
  assert.equal(third.return.net_total, 45);
  assert.equal(approve(third, 'customer_credit').return.status, 'settled');
  const thirdItem = backend._all('Sales_Return_Items').find(
    item => item.return_id === third.return.return_id,
  );
  backend._handleSalesReturnDisposition_({
    return_item_id: thirdItem.return_item_id,
    disposition: 'restock',
  }, { role: 'accountant', username: 'test-accountant' });
  const received = backend._handleReceiveSalesReturn_({
    return_item_id: thirdItem.return_item_id,
    quantity: 1,
    client_request_id: 'receive-request-0001',
  }, { role: 'accountant', username: 'test-accountant' });
  const receivedAgain = backend._handleReceiveSalesReturn_({
    return_item_id: thirdItem.return_item_id,
    quantity: 1,
    client_request_id: 'receive-request-0001',
  }, { role: 'accountant', username: 'test-accountant' });
  assert.equal(receivedAgain.duplicate, true);
  assert.equal(receivedAgain.movement_id, received.movement_id);
  assert.equal(backend._all('Products').find(product => product.code === 'P-2').quantity, 11);
  const returns = backend.testTables.Sales_Returns.slice(1).map(row =>
    Object.fromEntries(backend.H.Sales_Returns.map((key, index) => [key, row[index]])),
  );
  assert.equal(returns.reduce((sum, row) => sum + Number(row.subtotal), 0), 100);
  assert.equal(returns.reduce((sum, row) => sum + Number(row.discount_allocated), 0), 10);
  assert.equal(returns.reduce((sum, row) => sum + Number(row.net_total), 0), 90);
  const customerCredit = backend.testTables.Sales_Return_Allocations.slice(1).reduce(
    (sum, row) => sum + (row[backend.H.Sales_Return_Allocations.indexOf('allocation_type')] === 'customer_credit'
      ? Number(row[backend.H.Sales_Return_Allocations.indexOf('amount_usd')]) : 0),
    0,
  );
  assert.equal(customerCredit, 45);
  const statement = backend._handleGetCustomerStatement({}, {
    role: 'customer',
    customer_id: invoice.customer_id,
  });
  assert.equal(statement.finalBalance, 0);
  assert.equal(statement.statement.filter(row => row.type === 'فاتورة مرتجع').length, 3);
});

for (const failingSheet of ['Inventory_Movements', 'Sales_Invoice_Audit']) {
  test(`return receipt compensates if ${failingSheet} write fails after writing`, () => {
    const backend = loadBackend();
    const user = { role: 'accountant', username: 'test-accountant' };
    backend._add('Products', { code: 'P-RECEIPT', quantity: 10 });
    backend._add('Sales_Returns', {
      return_id: 'RMA-RECEIPT', original_invoice_id: 'SIV-RECEIPT',
      status: 'settled', received_at: '',
    });
    backend._add('Sales_Return_Items', {
      return_item_id: 'RIT-RECEIPT', return_id: 'RMA-RECEIPT',
      code: 'P-RECEIPT', quantity: 2, received_quantity: 0,
      disposition: 'restock', unit_factor: 12,
    });
    backend._salesReturnSource_ = () => ({ stock_source: 'central' });
    backend._setProductStockQuantity_ = (code, quantity) =>
      backend._updateByField('Products', 'code', code, { quantity });
    const originalAdd = backend._add;
    let injected = false;
    backend._add = (sheet, row) => {
      const result = originalAdd(sheet, row);
      if (sheet === failingSheet && !injected) {
        injected = true;
        throw new Error('injected failure');
      }
      return result;
    };
    const request = {
      return_item_id: 'RIT-RECEIPT',
      client_request_id: 'receipt-compensation-001',
      quantity: 2,
    };
    assert.throws(() => backend._handleReceiveSalesReturn_(request, user), /injected failure/);
    assert.equal(backend._all('Products')[0].quantity, 10);
    assert.equal(backend._all('Sales_Return_Items')[0].received_quantity, 0);
    assert.equal(backend._all('Sales_Returns')[0].received_at, '');
    assert.equal(backend._all('Inventory_Movements').length, 0);
    assert.equal(backend._all('Sales_Invoice_Audit').length, 0);
    const result = backend._handleReceiveSalesReturn_(request, user);
    assert.equal(backend._all('Products')[0].quantity, 34);
    assert.equal(backend._all('Inventory_Movements').length, 1);
    assert.equal(backend._handleReceiveSalesReturn_(request, user).movement_id, result.movement_id);
    assert.equal(backend._all('Products')[0].quantity, 34);
  });
}

test('posted order returns use discounted order totals and settle as customer credit', () => {
  const backend = loadBackend();
  const orderId = 'ORD-A2600000001';
  const itemId = 'OIT-A2600000001';
  backend._add('Orders', {
    order_id: orderId,
    order_number: 'ORD-1',
    customer_id: 'CUS-A2600000001',
    customer_name: 'Customer',
    status: 'shipped',
    financial_posting_status: 'posted',
    currency: 'USD',
    subtotal: 100,
    discount: 10,
    total: 90,
  });
  backend._add('Order_Items', {
    item_id: itemId,
    order_id: orderId,
    code: 'P-1',
    name_snapshot: 'Product',
    unit: 'piece',
    unit_factor: 1,
    quantity_approved: 2,
    quantity_requested: 2,
    final_price: 50,
    total_price: 100,
  });
  assert.equal(backend._orderNetTotalUsd_(
    backend._salesReturnFind_('Orders', 'order_id', orderId),
    backend._all('Order_Items'),
  ), 90);

  const created = backend._handleCreateSalesReturn_({
    source_id: orderId,
    source_type: 'order',
    client_request_id: 'order-return-request-001',
    reason: 'إرجاع من الطلب',
    items: [{ original_item_id: itemId, quantity: 1 }],
  }, { role: 'accountant', username: 'test-accountant' });
  assert.equal(created.return.original_order_id, orderId);
  assert.equal(created.return.original_invoice_id, '');
  assert.equal(created.return.net_total, 45);

  const approved = backend._handleApproveSalesReturn_({
    return_id: created.return.return_id,
    allocations: [{ allocation_type: 'customer_credit', amount_usd: 45 }],
    client_request_id: 'order-return-approve-001',
  }, { role: 'accountant', username: 'test-accountant' });
  assert.equal(approved.return.status, 'settled');
  assert.equal(backend._salesReturnOrderBalance_(
    backend._salesReturnFind_('Orders', 'order_id', orderId),
  ), 45);
});

test('failed return approval rolls back settlement allocations and keeps the return pending', () => {
  const backend = loadBackend();
  const invoice = {
    invoice_id: 'SIV-A2600000002',
    invoice_number: 'INV-2',
    customer_id: 'CUS-A2600000002',
    customer_name: 'Customer',
    status: 'posted',
    currency: 'USD',
    subtotal: 10,
    discount: 0,
    net_total: 10,
    net_received: 0,
  };
  backend.testTables.Sales_Invoices.push(
    Array.from(backend.H.Sales_Invoices, key => invoice[key] ?? ''),
  );
  backend.testTables.Sales_Invoice_Items.push(
    Array.from(backend.H.Sales_Invoice_Items, key => ({
      item_id: 'SII-A2600000003',
      invoice_id: invoice.invoice_id,
      code: 'P-3',
      name_snapshot: 'Part',
      quantity: 1,
      unit_price: 10,
      line_total: 10,
    })[key] ?? ''),
  );
  const created = backend._handleCreateSalesReturn_({
    original_invoice_id: invoice.invoice_id,
    client_request_id: 'request-rollback-001',
    reason: 'فحص',
    items: [{ original_item_id: 'SII-A2600000003', quantity: 1 }],
  }, { role: 'accountant', username: 'test-accountant' });
  const originalAdd = backend._add;
  backend._add = function(sheetName, row) {
    if (sheetName === 'Sales_Invoice_Allocations') {
      throw new Error('simulated allocation write failure');
    }
    return originalAdd(sheetName, row);
  };
  assert.throws(() => backend._handleApproveSalesReturn_({
    return_id: created.return.return_id,
    client_request_id: 'approve-rollback-001',
    allocations: [{ allocation_type: 'invoice_credit', amount_usd: 10 }],
  }, { role: 'accountant', username: 'test-accountant' }), /simulated allocation write failure/);
  backend._add = originalAdd;
  assert.equal(backend._all('Sales_Returns')[0].status, 'pending_approval');
  assert.equal(backend._all('Sales_Return_Allocations').length, 0);
  assert.equal(backend._all('Sales_Invoice_Allocations').length, 0);
  assert.equal(backend._all('Sales_Invoice_Audit').filter(
    row => row.action === 'return_approved_and_settled',
  ).length, 0);
});

test('approval recalculates settlement allocation after earlier pending returns are approved', () => {
  const backend = loadBackend();
  const invoice = {
    invoice_id: 'SIV-A2600000003',
    invoice_number: 'INV-3',
    customer_id: 'CUS-A2600000003',
    customer_name: 'Customer',
    status: 'posted',
    currency: 'USD',
    subtotal: 0.07,
    discount: 0.02,
    net_total: 0.05,
    net_received: 0,
  };
  backend.testTables.Sales_Invoices.push(
    Array.from(backend.H.Sales_Invoices, key => invoice[key] ?? ''),
  );
  for (const [id, lineTotal] of [
    ['SII-A2600000004', 0.02],
    ['SII-A2600000005', 0.03],
    ['SII-A2600000006', 0.02],
  ]) {
    const item = {
      item_id: id,
      invoice_id: invoice.invoice_id,
      code: id,
      quantity: 1,
      unit_price: lineTotal,
      line_total: lineTotal,
    };
    backend.testTables.Sales_Invoice_Items.push(
      Array.from(backend.H.Sales_Invoice_Items, key => item[key] ?? ''),
    );
  }
  const create = (requestId, itemId) => backend._handleCreateSalesReturn_({
    original_invoice_id: invoice.invoice_id,
    client_request_id: requestId,
    reason: 'فحص',
    items: [{ original_item_id: itemId, quantity: 1 }],
  }, { role: 'accountant', username: 'test-accountant' });
  const first = create('request-pending-0001', 'SII-A2600000004');
  const second = create('request-pending-0002', 'SII-A2600000005');
  assert.equal(first.return.net_total, 0.01);
  assert.equal(second.return.net_total, 0.02);
  backend._handleApproveSalesReturn_({
    return_id: first.return.return_id,
    client_request_id: 'approve-pending-0001',
    allocations: [{ allocation_type: 'invoice_credit', amount_usd: 0.01 }],
  }, { role: 'accountant', username: 'test-accountant' });
  const approvedSecond = backend._handleApproveSalesReturn_({
    return_id: second.return.return_id,
    client_request_id: 'approve-pending-0002',
    allocations: [{ allocation_type: 'invoice_credit', amount_usd: 0.02 }],
  }, { role: 'accountant', username: 'test-accountant' });
  assert.equal(approvedSecond.return.net_total, 0.03);
  const secondAllocation = backend._all('Sales_Return_Allocations').find(
    allocation => allocation.return_id === second.return.return_id,
  );
  assert.equal(secondAllocation.amount_usd, 0.03);
});

test('a return whose recalculated net is zero can be approved without a money allocation', () => {
  const backend = loadBackend();
  const invoice = {
    invoice_id: 'SIV-A2600000004',
    invoice_number: 'INV-4',
    customer_id: 'CUS-A2600000004',
    customer_name: 'Customer',
    status: 'posted',
    currency: 'USD',
    subtotal: 0.03,
    discount: 0.01,
    net_total: 0.02,
    net_received: 0,
  };
  backend.testTables.Sales_Invoices.push(
    Array.from(backend.H.Sales_Invoices, key => invoice[key] ?? ''),
  );
  for (const id of ['SII-A2600000007', 'SII-A2600000008', 'SII-A2600000009']) {
    const item = {
      item_id: id,
      invoice_id: invoice.invoice_id,
      code: id,
      quantity: 1,
      unit_price: 0.01,
      line_total: 0.01,
    };
    backend.testTables.Sales_Invoice_Items.push(
      Array.from(backend.H.Sales_Invoice_Items, key => item[key] ?? ''),
    );
  }
  const create = (requestId, itemId) => backend._handleCreateSalesReturn_({
    original_invoice_id: invoice.invoice_id,
    client_request_id: requestId,
    reason: 'فحص',
    items: [{ original_item_id: itemId, quantity: 1 }],
  }, { role: 'accountant', username: 'test-accountant' });
  const first = create('request-zero-net-001', 'SII-A2600000007');
  const second = create('request-zero-net-002', 'SII-A2600000008');
  backend._handleApproveSalesReturn_({
    return_id: first.return.return_id,
    client_request_id: 'approve-zero-net-001',
    allocations: [{ allocation_type: 'invoice_credit', amount_usd: 0.01 }],
  }, { role: 'accountant', username: 'test-accountant' });
  const approvedSecond = backend._handleApproveSalesReturn_({
    return_id: second.return.return_id,
    client_request_id: 'approve-zero-net-002',
    allocations: [],
  }, { role: 'accountant', username: 'test-accountant' });
  assert.equal(approvedSecond.return.net_total, 0);
  assert.equal(approvedSecond.return.settlement_method, 'no_refund_due_to_discount');
});

for (const reference of ['CASH-REF-701', '']) {
test(`cash refund settles debt first and records SYP rate with ${reference ? 'supplied' : 'automatic'} reference`, () => {
  const backend = loadBackend();
  backend._currencySettings_ = () => ({ exchange_rate: 10000 });
  const invoice = {
    invoice_id: 'SIV-A2600000007',
    invoice_number: 'INV-7',
    customer_id: 'CUS-A2600000007',
    customer_name: 'Customer',
    status: 'posted',
    currency: 'USD',
    subtotal: 100,
    discount: 0,
    net_total: 100,
    net_received: 70,
  };
  backend.testTables.Sales_Invoices.push(
    Array.from(backend.H.Sales_Invoices, key => invoice[key] ?? ''),
  );
  backend.testTables.Sales_Invoice_Items.push(
    Array.from(backend.H.Sales_Invoice_Items, key => ({
      item_id: 'SII-A2600000011',
      invoice_id: invoice.invoice_id,
      code: 'P-11',
      name_snapshot: 'Part',
      quantity: 2,
      unit_price: 25,
      line_total: 50,
    })[key] ?? ''),
  );
  backend.testTables.Boxes_Balance.push(
    Array.from(backend.H.Boxes_Balance, key => ({
      box_id: 'box_cash_box_syp',
      box_name: 'cash_box',
      currency: 'SYP',
      balance: 250000,
      last_updated: '2026-01-01T00:00:00.000Z',
    })[key] ?? ''),
  );
  const created = backend._handleCreateSalesReturn_({
    original_invoice_id: invoice.invoice_id,
    client_request_id: 'request-cash-return-01',
    reason: 'فحص',
    items: [{ original_item_id: 'SII-A2600000011', quantity: 2 }],
  }, { role: 'accountant', username: 'test-accountant' });
  const settled = backend._handleApproveSalesReturn_({
    return_id: created.return.return_id,
    client_request_id: 'approve-cash-return-01',
    allocations: [
      { allocation_type: 'invoice_credit', amount_usd: 30 },
      {
        allocation_type: 'cash_refund',
        method: 'cash_syp',
        amount: 200000,
        amount_usd: 20,
        equivalent_usd: 20,
        exchange_rate: 10000,
        exchange_source: 'manual',
        reference,
      },
    ],
  }, { role: 'accountant', username: 'test-accountant' });
  assert.equal(settled.return.status, 'settled');
  assert.equal(backend._salesInvoicePaymentSummary_(invoice).balance_due_usd, 0);
  const payment = backend._all('Payments').find(
    row => row.return_id === created.return.return_id,
  );
  assert.equal(payment.action_type, 'pay');
  assert.equal(payment.amount, 200000);
  assert.equal(payment.currency, 'SYP');
  assert.equal(payment.exchange_rate, 10000);
  assert.equal(payment.invoice_equivalent, 20);
  assert.equal(payment.reference, reference || created.return.return_id);
  assert.equal(payment.order_id, '');
  const cashAllocation = backend._all('Sales_Return_Allocations').find(
    row => row.allocation_type === 'cash_refund',
  );
  assert.equal(cashAllocation.amount_usd, 20);
  assert.equal(cashAllocation.amount, 200000);
  assert.equal(cashAllocation.exchange_source, 'manual');
  assert.equal(cashAllocation.reference, reference || created.return.return_id);
  assert.equal(
    backend._all('Boxes_Balance').find(row => row.box_id === 'box_cash_box_syp').balance,
    50000,
  );
});
}

test('invoice overpayment is separated into an unapplied receipt and later audited allocation', () => {
  const backend = loadBackend();
  const customerId = 'CUS-A2600000008';
  const invoice = {
    invoice_id: 'SIV-A2600000008',
    invoice_number: 'INV-8',
    customer_id: customerId,
    customer_name: 'Customer',
    status: 'posted',
    currency: 'USD',
    subtotal: 100,
    discount: 0,
    net_total: 100,
    net_received: 40,
    total_received_usd: 40,
  };
  const nextInvoice = {
    ...invoice,
    invoice_id: 'SIV-A2600000009',
    invoice_number: 'INV-9',
    net_total: 50,
    subtotal: 50,
    net_received: 0,
    total_received_usd: 0,
  };
  for (const row of [invoice, nextInvoice]) {
    backend.testTables.Sales_Invoices.push(
      Array.from(backend.H.Sales_Invoices, key => row[key] ?? ''),
    );
  }
  backend.testTables.Customers.push(
    Array.from(backend.H.Customers, key => ({
      customer_id: customerId,
      full_name: 'Customer',
      status: 'active',
      opening_usd: 0,
      opening_syp: 0,
    })[key] ?? ''),
  );
  assert.throws(() => backend._handleCollectSalesInvoice({
    invoice_id: invoice.invoice_id,
    client_request_id: 'collect-overpay-no-confirm',
    received_lines: [{ method: 'cash_usd', amount: 80 }],
  }, { role: 'accountant', user_id: 'test-accountant' }), /أكد رصيدًا دائنًا/);
  const collection = backend._handleCollectSalesInvoice({
    invoice_id: invoice.invoice_id,
    client_request_id: 'collect-overpay-0001',
    confirm_customer_credit: true,
    received_lines: [{ method: 'cash_usd', amount: 80 }],
  }, { role: 'accountant', user_id: 'test-accountant' });
  assert.equal(collection.total_collected_usd, 80);
  assert.equal(collection.total_applied_usd, 60);
  assert.equal(collection.customer_credit_usd, 20);
  assert.ok(collection.credit_receipt_id);
  assert.equal(collection.balance_due_usd, 0);

  const creditedPayment = backend._all('Payments').find(
    payment => payment.receipt_id === collection.credit_receipt_id,
  );
  assert.equal(creditedPayment.order_id, '');
  assert.equal(creditedPayment.credit_source_invoice_id, invoice.invoice_id);
  assert.equal(creditedPayment.invoice_equivalent, 20);
  const receiptList = backend._handleListSalesReturns_({}, {
    role: 'accountant',
    username: 'test-accountant',
  });
  assert.equal(receiptList.unapplied_receipts.length, 1);
  assert.equal(receiptList.unapplied_receipts[0].available_credit_usd, 20);

  const allocation = {
    receipt_id: collection.credit_receipt_id,
    invoice_id: nextInvoice.invoice_id,
    amount_usd: 20,
    reason: 'تخصيص الرصيد إلى الفاتورة التالية',
    client_request_id: 'allocate-credit-0001',
  };
  const applied = backend._handleAllocateCustomerReceipt(
    allocation,
    { role: 'accountant', user_id: 'test-accountant' },
  );
  assert.ok(applied.allocation_id);
  assert.equal(
    backend._salesInvoicePaymentSummary_(nextInvoice).balance_due_usd,
    30,
  );
  assert.equal(backend._handleAllocateCustomerReceipt(
    allocation,
    { role: 'accountant', user_id: 'test-accountant' },
  ).duplicate, true);
  assert.throws(() => backend._handleAllocateCustomerReceipt({
    ...allocation,
    amount_usd: 15,
  }, { role: 'accountant', user_id: 'test-accountant' }), /معرف العملية مستخدم/);
  assert.equal(
    backend.testTables.Audit_Log.slice(1).some(row =>
      row.some(value => String(value).includes(allocation.reason))
    ),
    true,
  );
});

test('customer credit is applied once to another invoice and the available balance is enforced', () => {
  const backend = loadBackend();
  const customerId = 'CUS-A2600000005';
  const sourceInvoice = {
    invoice_id: 'SIV-A2600000005',
    invoice_number: 'INV-5',
    customer_id: customerId,
    customer_name: 'Customer',
    status: 'posted',
    currency: 'USD',
    subtotal: 10,
    discount: 0,
    net_total: 10,
    net_received: 0,
  };
  const targetInvoice = {
    ...sourceInvoice,
    invoice_id: 'SIV-A2600000006',
    invoice_number: 'INV-6',
    subtotal: 20,
    net_total: 20,
  };
  for (const invoice of [sourceInvoice, targetInvoice]) {
    backend.testTables.Sales_Invoices.push(
      Array.from(backend.H.Sales_Invoices, key => invoice[key] ?? ''),
    );
  }
  const sourceItem = {
    item_id: 'SII-A2600000010',
    invoice_id: sourceInvoice.invoice_id,
    code: 'P-10',
    quantity: 1,
    unit_price: 10,
    line_total: 10,
  };
  backend.testTables.Sales_Invoice_Items.push(
    Array.from(backend.H.Sales_Invoice_Items, key => sourceItem[key] ?? ''),
  );
  const created = backend._handleCreateSalesReturn_({
    original_invoice_id: sourceInvoice.invoice_id,
    client_request_id: 'request-credit-apply-01',
    reason: 'فحص',
    items: [{ original_item_id: sourceItem.item_id, quantity: 0.5 }],
  }, { role: 'accountant', username: 'test-accountant' });
  backend._handleApproveSalesReturn_({
    return_id: created.return.return_id,
    client_request_id: 'approve-credit-apply-01',
    allocations: [{ allocation_type: 'customer_credit', amount_usd: 5 }],
  }, { role: 'accountant', username: 'test-accountant' });
  const payload = {
    source_return_id: created.return.return_id,
    invoice_id: targetInvoice.invoice_id,
    amount_usd: 3,
    reason: 'تسوية رصيد دائن',
    client_request_id: 'credit-application-0001',
  };
  const applied = backend._handleApplySalesReturnCredit_(payload, {
    role: 'accountant',
    username: 'test-accountant',
  });
  assert.equal(applied.allocation.remaining_credit_usd, 2);
  assert.equal(
    backend._salesInvoicePaymentSummary_(targetInvoice).balance_due_usd,
    17,
  );
  assert.equal(backend._handleApplySalesReturnCredit_(payload, {
    role: 'accountant',
    username: 'test-accountant',
  }).duplicate, true);
  assert.throws(() => backend._handleApplySalesReturnCredit_({
    ...payload,
    amount_usd: 2,
  }, { role: 'accountant', username: 'test-accountant' }), /معرف العملية مستخدم/);
  assert.throws(() => backend._handleApplySalesReturnCredit_({
    ...payload,
    amount_usd: 3,
    client_request_id: 'credit-application-0002',
  }, { role: 'accountant', username: 'test-accountant' }), /يتجاوز الرصيد الدائن/);
  const listed = backend._handleListSalesReturns_({}, {
    role: 'admin',
    username: 'test-admin',
  });
  assert.equal(listed.returns[0].header.available_customer_credit_usd, 2);
});
