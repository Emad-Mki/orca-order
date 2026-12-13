const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

function backend() {
  const tables = {
    Sales_Invoices: [
      { invoice_id: 'a', invoice_number: 'A', invoice_date: '2026-01-15T12:00:00Z', seller_id: 's1', customer_id: 'c1', customer_name: 'عميل', status: 'posted', currency: 'USD', subtotal: 100, discount: 10, net_total: 90, net_received: 40 },
      { invoice_id: 'b', invoice_number: 'B', invoice_date: '2026-01-16T12:00:00Z', seller_id: 's2', customer_id: 'c2', status: 'posted', currency: 'SYP', subtotal: 2000, discount: 0, net_total: 2000 },
      { invoice_id: 'c', invoice_number: 'C', invoice_date: '2026-01-17T12:00:00Z', seller_id: 's1', customer_id: 'c1', status: 'voided', currency: 'USD', subtotal: 50, discount: 0, net_total: 50 },
    ],
    Payments: [],
    Sales_Invoice_Allocations: [],
  };
  const context = {
    Date, JSON, Math, Object, Array, String, Number, Error,
    Session: { getScriptTimeZone: () => 'UTC' },
    Utilities: {
      formatDate: date => date.toISOString().slice(0, 10),
      getUuid: () => 'request-id',
    },
    Logger: { log() {} },
    ContentService: {
      MimeType: { JSON: 'application/json' },
      createTextOutput: content => ({ content, setMimeType() { return this; } }),
    },
  };
  vm.createContext(context);
  vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8'), context);
  context._all = name => tables[name] || [];
  context._roundSalesAmount_ = amount => Math.round(amount * 100) / 100;
  context._writeAuditAfterUnlock_ = () => {};
  context._validateApplicationSecret_ = () => {};
  context._ensureSecuritySheets_ = () => {};
  context._backupMaintenanceActive_ = () => false;
  context._auth = token => {
    if (token === 'warehouse') return { role: 'warehouse', user_id: 'w1' };
    if (token === 'sales') return { role: 'salesperson', user_id: 's1' };
    throw context._apiError('AUTH_REQUIRED', 'يجب تسجيل الدخول', false);
  };
  return context;
}

test('HTTP report action requires a session and applies its authenticated role', () => {
  const api = backend();
  const call = token => JSON.parse(api.doPost({
    postData: { contents: JSON.stringify({ action: 'report_sales_invoices', token }) },
  }).content);
  assert.equal(call('').ok, false);
  assert.equal(call('warehouse').ok, false);
  const spoofed = JSON.parse(api.doPost({
    postData: { contents: JSON.stringify({
      action: 'report_sales_invoices', token: 'sales', role: 'admin',
      user_id: 's2', seller_id: 's2',
    }) },
  }).content);
  assert.equal(spoofed.ok, true);
  assert.equal(spoofed.data.count, 0);
  const result = call('sales');
  assert.equal(result.ok, true);
  assert.equal(result.data.count, 1);
  assert.equal(result.data.rows[0].invoice_id, 'a');
});

test('invoice report restricts roles and enforces salesperson ownership', () => {
  const api = backend();
  for (const role of ['warehouse', 'customer']) {
    assert.throws(() => api._handleReportSalesInvoices_({}, { role, user_id: 's1' }));
  }
  assert.throws(() => api._handleReportSalesInvoices_({}, { role: 'salesperson' }));
  const report = api._handleReportSalesInvoices_({}, { role: 'salesperson', user_id: 's1' });
  assert.equal(report.count, 1);
  assert.equal(report.rows[0].invoice_id, 'a');
  assert.equal(report.rows[0].paid_usd, 40);
  assert.equal(report.rows[0].balance_due_usd, 50);
  assert.equal(api._handleReportSalesInvoices_(
    { seller_id: 's2' }, { role: 'salesperson', user_id: 's1' },
  ).count, 0);
});

test('report keeps currencies separate, excludes voided sales and paginates', () => {
  const api = backend();
  const user = { role: 'accountant', user_id: 'accountant' };
  const report = api._handleReportSalesInvoices_({ page_size: 1 }, user);
  assert.equal(report.count, 2);
  assert.equal(report.rows.length, 1);
  assert.equal(report.totals.USD.net_total, 90);
  assert.equal(report.totals.SYP.net_total, 2000);
  assert.equal(report.rows[0].paid_usd, null);
  const cancelled = api._handleReportSalesInvoices_({ status: 'voided' }, user);
  assert.equal(cancelled.count, 1);
  assert.equal(cancelled.rows[0].invoice_id, 'c');
  assert.equal(cancelled.rows[0].paid_usd, null);
  assert.equal(api._handleReportSalesInvoices_({ from_date: '2026-01-16', to_date: '2026-01-16' }, user).count, 1);
  assert.throws(() => api._handleReportSalesInvoices_({ from_date: '2026-02-30' }, user));
  assert.throws(() => api._handleReportSalesInvoices_({ page_size: 101 }, user));
});
