const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

// يحاكي Google Sheets: الفاصلة الأحادية البادئة تُستهلك ولا تُخزَّن
function sheetInput(value) {
  return typeof value === 'string' && value.length > 1 && value.startsWith("'")
    ? value.slice(1)
    : value;
}

// يحاكي ورقة بشبكة قيم: قراءة نطاقات، وكتابة خلية أو صف كامل مع الإبلاغ عن الخلايا المتغيرة
function gridSheet(rows, onWrite = () => {}) {
  const cellAt = (r, c) => (rows[r - 1] || [])[c - 1] ?? '';
  const putCell = (r, c, value) => {
    while (rows.length < r) rows.push([]);
    const target = rows[r - 1];
    while (target.length < c) target.push('');
    target[c - 1] = value;
  };
  return {
    getDataRange: () => ({ getValues: () => rows }),
    getLastRow: () => rows.length,
    getLastColumn: () => Math.max(0, ...rows.map(row => row.length)),
    getRange: (row, column, numRows = 1, numColumns = 1) => ({
      setNumberFormat() {},
      getValues: () => Array.from({ length: numRows }, (_, i) =>
        Array.from({ length: numColumns }, (_, j) => cellAt(row + i, column + j))),
      setValue(value) {
        putCell(row, column, value);
        onWrite(row, column, value);
      },
      setValues(values) {
        values.forEach((vals, i) => vals.forEach((value, j) => {
          const previous = cellAt(row + i, column + j);
          putCell(row + i, column + j, value);
          if (previous !== value) onWrite(row + i, column + j, value);
        }));
      },
    }),
  };
}

function loadBackend(options = {}) {
  const scriptProperties = {
    ORCA_SECURITY_SCHEMA_VERSION: '1',
    ORCA_APP_SECRET: 'test-app-secret',
    ...(options.scriptProperties || {}),
    getProperty(name) {
      return Object.prototype.hasOwnProperty.call(this, name)
        ? this[name]
        : name === 'SPREADSHEET_ID' ? 'test-sheet' : null;
    },
    setProperty(name, value) {
      this[name] = value;
      return this;
    },
    deleteProperty(name) {
      delete this[name];
      return this;
    },
  };
  const scriptCache = new Map();
  const tables = {
    Counters: [
      ['prefix', 'series', 'year', 'last_number', 'updated_at'],
    ],
    Sessions: [
      ['token', 'user_id', 'expires_at'],
      ['valid-token', 'user-1', new Date(Date.now() + 60_000).toISOString()],
    ],
    Users: [
      [
        'user_id',
        'username',
        'role',
        'status',
        'customer_id',
        'must_change_password',
      ],
      [
        'user-1',
        'customer-one',
        options.role || 'customer',
        'active',
        'customer-1',
        options.mustChangePassword || '',
      ],
    ],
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
    SyntaxError,
    Logger: { log() {} },
    Utilities: {
      getUuid: () => 'request-id',
      formatDate: (date, timeZone, pattern) => {
        assert.ok(['UTC', 'Asia/Damascus'].includes(timeZone));
        if (pattern === 'yyyy') return String(date.getUTCFullYear());
        if (pattern === 'yyyy-MM-dd HH:mm:ss') {
          return date.toISOString().slice(0, 19).replace('T', ' ');
        }
        assert.equal(pattern, 'yyMMdd');
        const year = String(date.getUTCFullYear()).slice(-2);
        const month = String(date.getUTCMonth() + 1).padStart(2, '0');
        const day = String(date.getUTCDate()).padStart(2, '0');
        return `${year}${month}${day}`;
      },
      newBlob: value => ({
        getBytes: () => Array.from(Buffer.from(String(value), 'utf8')),
      }),
      computeHmacSha256Signature: () => {
        throw new Error('PBKDF2 must not call Utilities once per round');
      },
      DigestAlgorithm: { SHA_256: 'SHA_256' },
      computeDigest: (_algorithm, value) =>
        Array.from(crypto.createHash('sha256').update(String(value)).digest()),
    },
    PropertiesService: { getScriptProperties: () => scriptProperties },
    CacheService: {
      getScriptCache: () => ({
        get: key => scriptCache.get(key) || null,
        put: (key, value) => scriptCache.set(key, value),
        remove: key => scriptCache.delete(key),
      }),
    },
    Session: { getScriptTimeZone: () => 'UTC' },
    LockService: {
      getScriptLock: () => ({
        tryLock: () => true,
        waitLock() {},
        releaseLock() {},
      }),
    },
    SpreadsheetApp: {
      ProtectionType: { SHEET: 'SHEET' },
      flush() {},
      openById: () => ({
        getSheetByName(name) {
          if (!tables[name]) return null;
          return {
            getLastRow: () => tables[name].length,
            getLastColumn: () => (tables[name][0] || []).length,
            getDataRange: () => ({
              getValues: () => tables[name].map(row => [...row]),
              getDisplayValues: () => tables[name].map((row, index) =>
                row.map((value, column) => {
                  if (name === 'Customers' && index > 0 &&
                      tables[name][0][column] === 'phone' &&
                      options.displayPhones?.[String(row[0])] !== undefined) {
                    return options.displayPhones[String(row[0])];
                  }
                  return String(value ?? '');
                })),
            }),
            getRange(row, column, rowCount = 1, columnCount = 1) {
              return {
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
                      tables[name][targetRow][column - 1 + c] = sheetInput(value);
                    });
                  });
                },
                setNumberFormat() {},
                setValue(value) {
                  if (!tables[name][row - 1]) tables[name][row - 1] = [];
                  tables[name][row - 1][column - 1] = sheetInput(value);
                },
              };
            },
            setFrozenRows() {},
            getProtections: () => [],
            protect: () => ({
              setDescription() { return this; },
              setWarningOnly() {},
              getEditors: () => [],
              removeEditors() {},
              canDomainEdit: () => false,
              setDomainEdit() {},
            }),
            isSheetHidden: () => false,
            hideSheet() {},
          };
        },
      }),
    },
    ContentService: {
      MimeType: { JSON: 'application/json' },
      createTextOutput: content => ({
        content,
        setMimeType() {
          return this;
        },
      }),
    },
  };
  vm.createContext(context);
  vm.runInContext(
    fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8'),
    context,
  );
  context.H = vm.runInContext('H', context);
  Object.keys(context.H).forEach(name => {
    if (!tables[name]) tables[name] = [context.H[name]];
  });
  const session = {
    user_id: 'user-1',
    token: 'valid-token',
    expires_at: new Date(Date.now() + 60_000).toISOString(),
    active: true,
    session_type: 'session',
    version: 1,
    last_seen: new Date().toISOString(),
    last_activity: new Date().toISOString(),
  };
  tables.Sessions = [
    context.H.Sessions,
    context.H.Sessions.map(header => session[header] ?? ''),
  ];
  scriptCache.set(
    `session-last-seen:${crypto.createHash('sha256').update('valid-token').digest('hex')}`,
    '1',
  );
  const rawDoPost = context.doPost;
  context.doPost = e => {
    const secret = scriptProperties.getProperty('ORCA_APP_SECRET');
    const contents = e && e.postData && e.postData.contents;
    // Splice the secret into the raw JSON so tests keep control of duplicate keys.
    if (secret && typeof contents === 'string' &&
        !contents.includes('"application_secret"') &&
        /^\s*\{[\s\S]*\}\s*$/.test(contents)) {
      const trimmed = contents.trim();
      const separator = trimmed === '{}' ? '' : ',';
      e = {
        ...e,
        postData: {
          ...e.postData,
          contents: trimmed.replace(/\}$/, `${separator}"application_secret":${JSON.stringify(secret)}}`),
        },
      };
    }
    return rawDoPost(e);
  };
  return context;
}

test('stores customer phone values as text without stripping leading zeroes', () => {
  const backend = loadBackend({
    role: 'admin',
    displayPhones: { 'customer-numeric': '0123456789' },
  });
  backend._add('Customers', {
    customer_id: 'customer-phone-test',
    phone: '0123456789',
  });
  const customer = backend._all('Customers').find(
    row => row.customer_id === 'customer-phone-test',
  );
  assert.equal(customer.phone, '0123456789');
  backend._add('Customers', { customer_id: 'customer-other', phone: '+963 955-123456' });
  backend._add('Customers', { customer_id: 'customer-numeric', phone: 123456789 });
  const phones = backend._customerPhonesForPrint_();
  assert.equal(phones['customer-phone-test'], '0123456789');
  assert.equal(phones['customer-other'], '+963 955-123456');
  assert.equal(phones['customer-numeric'], '0123456789');
  assert.equal(phones['missing'], undefined);
});

test('sheet writes neutralize formula text and format code and phone columns as text', () => {
  const backend = loadBackend({ role: 'admin' });
  assert.equal(backend._safeSheetCell_('=IMPORTDATA("x")'), "'=IMPORTDATA(\"x\")");
  assert.equal(backend._safeSheetCell_('-5'), '-5');
  assert.equal(backend._safeSheetCell_(-5), -5);
  assert.equal(backend._safeSheetCell_('+963 955'), "'+963 955");
  assert.equal(backend._safeSheetCell_('Plain'), 'Plain');

  const headers = ['customer_id', 'full_name', 'phone'];
  const writes = [];
  const formats = [];
  const sheet = {
    getLastRow: () => 1,
    getRange: (row, column) => ({
      setNumberFormat: format => formats.push([column, format]),
      setValues: values => writes.push(values),
      setValue: value => writes.push([[value]]),
    }),
  };
  backend._ss = () => ({ getSheetByName: name => (name === 'Customers' ? sheet : null) });
  backend._getHeaders = () => headers;
  backend._add('Customers', { customer_id: 'c-1', full_name: '=IMPORTDATA("x")', phone: '0912' });
  assert.equal(JSON.stringify(writes.at(-1)), JSON.stringify([['c-1', "'=IMPORTDATA(\"x\")", '0912']]));
  assert.ok(formats.some(([column, format]) => column === 3 && format === '@'));

  const data = [headers, ['c-1', 'old', '']];
  const updates = [];
  const customersSheet = gridSheet(data, (row, column, value) => updates.push([column, value]));
  backend._ss = () => ({ getSheetByName: () => customersSheet });
  backend._updateByField('Customers', 'customer_id', 'c-1', { full_name: '+cmd', phone: 966 });
  assert.equal(JSON.stringify(updates), JSON.stringify([[2, "'+cmd"], [3, '966']]));
});

test('notification preference categories are role-scoped and enforced on server', () => {
  const backend = loadBackend({ role: 'customer' });
  const customer = {
    user_id: 'customer-user',
    role: 'customer',
    notification_preferences: '{"orders":false}',
  };
  const categories = backend._handleGetNotificationPreferences_(customer).categories;
  assert.deepEqual(
    Array.from(categories, item => item.key),
    ['orders', 'invoices', 'shipping', 'offers'],
  );
  assert.equal(backend._notificationPreferenceEnabled_(customer, 'order.created'), false);
  assert.equal(backend._notificationPreferenceEnabled_(customer, 'invoice.created'), true);
  assert.equal(backend._notificationPreferenceEnabled_(customer, 'warehouse.ready'), true);
  assert.equal(
    backend._notificationPreferenceKeysForRole_('warehouse').includes('invoices'),
    false,
  );

  let persisted;
  let auditEntry;
  backend._updateByField = (sheet, key, id, updates) => {
    assert.deepEqual([sheet, key, id], ['Users', 'user_id', 'customer-user']);
    persisted = updates.notification_preferences;
    return true;
  };
  backend._add = (sheet, entry) => {
    assert.equal(sheet, 'Audit_Log');
    auditEntry = entry;
  };
  const saved = backend._handleSaveNotificationPreferences_(
    { preferences: { invoices: false } },
    customer,
  );
  assert.equal(JSON.parse(persisted).invoices, false);
  assert.equal(saved.categories.find(item => item.key === 'invoices').enabled, false);
  assert.equal(auditEntry.action, 'notification_preferences_updated');
  assert.throws(
    () => backend._handleSaveNotificationPreferences_(
      { preferences: { warehouse: false } },
      customer,
    ),
    /فئة الإشعار غير صالحة/,
  );
});

test('notification send preserves its message and uses immediate priority', () => {
  const backend = loadBackend({ role: 'manager' });
  const notification = {
    notification_id: 'NTF-1',
    event_id: 'general.notice:NTF-1',
    event_type: 'general.notice',
    title: 'إعلان مهم',
    body: 'سيتم إيقاف الخدمة للصيانة الساعة 10.',
    target_user_id: 'user-1',
    target_role: 'customer',
    created_at: new Date().toISOString(),
    order_id: 'ORD-1',
    delivered_device_ids: '[]',
    retry_count: 0,
    status: 'pending',
  };
  const recipient = {
    user_id: 'user-1',
    role: 'customer',
    status: 'active',
    notification_preferences: '{}',
  };
  const device = {
    user_id: 'user-1',
    device_id: 'device-1',
    fcm_token: 'not-a-real-token-long-enough-for-validation',
    fcm_target_type: 'fid',
    enabled: true,
  };
  let payload;
  let priority;
  let ttlSeconds;
  let finalUpdate;
  let lockReleased = false;
  backend._all = name => name === 'Notifications'
    ? [notification]
    : name === 'Users' ? [recipient]
      : name === 'User_Devices' ? [device] : [];
  backend._updateByField = (sheet, key, id, updates) => {
    if (sheet === 'Notifications') finalUpdate = updates;
    return true;
  };
  backend._sendFcmMessage_ = (
    _token,
    message,
    highPriority,
    targetType,
    ttl,
  ) => {
    payload = message;
    priority = { highPriority, targetType };
    ttlSeconds = ttl;
  };
  backend.LockService = {
    getScriptLock: () => ({
      tryLock: () => true,
      releaseLock: () => { lockReleased = true; },
    }),
  };
  assert.equal(backend._attemptNotificationSend_(notification.notification_id), true);
  assert.deepEqual(priority, { highPriority: true, targetType: 'fid' });
  assert.equal(payload.title, 'إعلان مهم');
  assert.equal(payload.body, 'سيتم إيقاف الخدمة للصيانة الساعة 10.');
  assert.equal(payload.target_user_id, 'user-1');
  assert.equal(payload.target_role, 'customer');
  assert.equal(ttlSeconds, 21600);
  assert.equal(finalUpdate.status, 'sent');
  assert.equal(lockReleased, true);
});

test('only transient FCM failures enter automatic retry', () => {
  const backend = loadBackend();
  assert.equal(backend._notificationErrorRetryable_('FCM_UNAVAILABLE_HTTP_503'), true);
  assert.equal(backend._notificationErrorRetryable_('FCM_OAUTH_HTTP_429'), true);
  assert.equal(backend._notificationErrorRetryable_('FCM_INVALID_ARGUMENT_HTTP_400'), false);
  assert.equal(backend._notificationErrorRetryable_('NOTIFICATION_SEND_BUSY'), true);
});

test('batch shelf updates write once per contiguous column, reject stale versions, and replay idempotently', () => {
  const backend = loadBackend({ role: 'warehouse' });
  const headers = backend.H.Products;
  const rows = [
    headers,
    headers.map(header => ({
      code: 'P-1',
      name: 'First',
      shelf_location: 'A1',
      version: 3,
    }[header] ?? '')),
    headers.map(header => ({
      code: 'P-2',
      name: 'Second',
      shelf_location: 'B1',
      version: 8,
    }[header] ?? '')),
  ];
  let writes = 0;
  const sheet = {
    getDataRange: () => ({ getValues: () => rows.map(row => [...row]) }),
    getRange(row, column, rowCount, columnCount) {
      return {
        setValues(values) {
          writes++;
          values.forEach((valueRow, r) => {
            valueRow.forEach((value, c) => {
              rows[row - 1 + r][column - 1 + c] = value;
            });
          });
        },
      };
    },
  };
  const audit = [];
  backend._ss = () => ({ getSheetByName: name => name === 'Products' ? sheet : null });
  backend._requireColumns_ = () => {};
  backend._ensureProductVersionColumn_ = () => {};
  backend._all = name => name === 'Audit_Log' ? audit : [];
  backend._add = (name, entry) => {
    assert.equal(name, 'Audit_Log');
    audit.push(entry);
  };
  backend._now = () => '2025-01-01T00:00:00.000Z';
  backend.generateId = prefix => `${prefix}-1`;
  const user = { user_id: 'warehouse-user', role: 'warehouse' };
  const request = {
    client_request_id: 'request-shelf-123',
    items: [
      { code: 'P-1', shelf_location: 'A2', expected_version: 3 },
      { code: 'P-2', shelf_location: 'B2', expected_version: 8 },
    ],
  };
  const saved = backend._handleUpdateProductLocations_(request, user);
  assert.equal(saved.results.filter(item => item.success).length, 2);
  assert.equal(writes, 4);
  assert.equal(rows[1][headers.indexOf('shelf_location')], 'A2');
  assert.equal(rows[2][headers.indexOf('shelf_location')], 'B2');
  const replay = backend._handleUpdateProductLocations_(request, user);
  assert.equal(replay.duplicate, true);
  assert.deepEqual(
    JSON.parse(JSON.stringify(replay.results)),
    JSON.parse(JSON.stringify(saved.results)),
  );
  assert.equal(writes, 4);

  const conflict = backend._handleUpdateProductLocations_({
    client_request_id: 'request-shelf-456',
    items: [{ code: 'P-1', shelf_location: 'A3', expected_version: 3 }],
  }, user);
  assert.equal(conflict.results[0].conflict, true);
  assert.equal(writes, 4);
  assert.throws(
    () => backend._handleUpdateProductLocations_(request, {
      user_id: 'customer-user',
      role: 'customer',
    }),
    /الصلاحية/,
  );
});

test('receiving goods is idempotent and notification errors do not undo the receipt', () => {
  const backend = loadBackend({ role: 'warehouse' });
  const product = { code: 'P-1', name: 'Product', unit: 'box' };
  const movements = [];
  const reviews = [];
  const requests = [];
  let quantityApplications = 0;
  backend._all = name => name === 'Inventory_Movements'
    ? movements
    : name === 'Products' ? [product]
      : name === 'Inventory_Receipt_Requests' ? requests
        : name === 'Inventory_Receipt_Reviews' ? reviews : [];
  backend._requireColumns_ = () => {};
  backend._ensureInventoryReceiptRequests_ = () => {};
  backend._updateProductQuantity = (code, quantity) => {
    assert.equal(code, 'P-1');
    assert.equal(quantity, 2.5);
    quantityApplications++;
    return true;
  };
  backend._add = (name, entry) => {
    if (name === 'Inventory_Receipt_Requests') requests.push(entry);
    else if (name === 'Inventory_Receipt_Reviews') reviews.push(entry);
    else {
      assert.equal(name, 'Inventory_Movements');
      movements.push(entry);
    }
  };
  backend._sendNotificationToRoles = () => {
    throw new Error('test notification failure');
  };
  backend._now = () => '2025-01-01T00:00:00.000Z';
  backend.generateId = prefix => `${prefix}-1`;
  const body = {
    client_request_id: 'request-receive-123',
    code: 'P-1',
    quantity: 2.5,
    unit: 'box',
    note: 'Invoice 1',
  };
  const user = { user_id: 'warehouse-user', role: 'warehouse' };
  const first = backend._handleReceiveGoods(body, user);
  assert.equal(first.saved, true);
  assert.equal(first.movement.note, 'Invoice 1');
  assert.equal(first.movement.name, 'Product');
  assert.equal(first.movement.unit, 'box');
  const replay = backend._handleReceiveGoods(body, user);
  assert.equal(replay.duplicate, true);
  assert.equal(replay.movement.movement_id, first.movement_id);
  assert.equal(quantityApplications, 1);
  assert.equal(movements.length, 1);
  assert.equal(movements[0].client_request_id, body.client_request_id);
  assert.equal(movements[0].delta, 2.5);
  assert.equal(reviews.length, 1);
  assert.equal(reviews[0].status, 'pending');
  assert.equal(reviews[0].movement_id, movements[0].movement_id);
  assert.throws(
    () => backend._handleReceiveGoods({ ...body, note: 'Different note' }, user),
    /معرّف الطلب مستخدم لاستلام مختلف/,
  );
  assert.throws(
    () => backend._handleReceiveGoods({ ...body, unit: 'piece' }, user),
    error => error.code === 'REQUEST_ID_CONFLICT',
  );
  delete requests[0].unit_snapshot_json;
  assert.throws(
    () => backend._handleReceiveGoods(body, user),
    error => error.code === 'RECEIPT_REQUIRES_RECONCILIATION',
  );
  assert.equal(quantityApplications, 1);
});

test('received goods reversal is blocked when stock is short and otherwise posts a signed reversal', () => {
  const backend = loadBackend({ role: 'admin' });
  const user = { user_id: 'admin-1', role: 'admin' };
  const reviews = [{
    review_id: 'RRV-1', movement_id: 'MOV-1', code: 'P-1', quantity: 5, status: 'pending',
  }];
  const products = [{ code: 'P-1', quantity: 3 }];
  const movements = [];
  backend._all = name => name === 'Inventory_Receipt_Reviews' ? reviews
    : name === 'Products' ? products
      : name === 'Inventory_Movements' ? movements : [];
  backend._ensureFeatureSheets_ = () => {};
  backend._requireColumns_ = () => {};
  backend._updateProductQuantity = (code, delta) => {
    products[0].quantity += delta;
    return true;
  };
  backend._updateByField = (sheet, key, value, patch) => {
    Object.assign(reviews.find(item => item[key] === value), patch);
    return true;
  };
  backend._add = (name, entry) => movements.push(entry);
  backend.writeAudit = () => {};
  backend._now = () => '2025-01-02T00:00:00.000Z';
  backend.generateId = () => 'MOV-REV-1';
  assert.throws(
    () => backend._handleReviewReceivedGoods_({ movement_id: 'MOV-1', decision: 'reject' }, user),
    error => error.code === 'RECEIPT_REVERSAL_BLOCKED',
  );
  assert.equal(movements.length, 0);
  assert.equal(reviews[0].status, 'pending');
  products[0].quantity = 8;
  const result = backend._handleReviewReceivedGoods_({ movement_id: 'MOV-1', decision: 'reject' }, user);
  assert.equal(result.status, 'reversed');
  assert.equal(movements[0].type, 'receipt_reversal');
  assert.equal(movements[0].delta, -5);
  assert.equal(products[0].quantity, 3);
});

test('stock history shows signed deltas for inbound and outbound movement types', () => {
  const backend = loadBackend({ role: 'warehouse' });
  const movements = [
    { movement_id: 'M1', code: 'P-1', type: 'receipt', quantity: 4, created_at: '2025-01-01' },
    { movement_id: 'M2', code: 'P-1', type: 'correction', quantity: 2, delta: -2, created_at: '2025-01-02' },
    { movement_id: 'M3', code: 'P-1', type: 'sale_void', quantity: 3, created_at: '2025-01-03' },
    { movement_id: 'M4', code: 'P-1', type: 'correction', quantity: 1, delta: 1, created_at: '2025-01-04' },
  ];
  backend._all = name => name === 'Inventory_Movements' ? movements : [];
  const result = backend._handleGetStockHistory_({ code: 'P-1' }, { role: 'warehouse' });
  const deltas = Object.fromEntries(result.items.map(item => [item.movement_id, item.delta]));
  assert.deepEqual(deltas, { M1: 4, M2: -2, M3: 3, M4: 1 });
});

test('doPost exposes the receive_goods contract and replays the same operation', () => {
  const backend = loadBackend({ role: 'warehouse' });
  const user = { user_id: 'warehouse-user', role: 'warehouse' };
  const product = { code: 'P-1', name: 'Product', unit: 'box' };
  const movements = [];
  const requests = [];
  let applications = 0;
  backend._auth = () => user;
  backend._ensureSecuritySheets_ = () => {};
  backend._backupMaintenanceActive_ = () => false;
  backend._all = name => name === 'Inventory_Movements'
    ? movements : name === 'Products' ? [product]
      : name === 'Inventory_Receipt_Requests' ? requests : [];
  backend._requireColumns_ = () => {};
  backend._ensureInventoryReceiptRequests_ = () => {};
  backend._updateProductQuantity = () => { applications++; return true; };
  backend._add = (name, entry) =>
    (name === 'Inventory_Receipt_Requests' ? requests : movements).push(entry);
  backend._sendNotificationToRoles = () => {};
  backend.generateId = () => 'MOV-1';
  const body = {
    action: 'receive_goods',
    token: 'valid-token',
    client_request_id: 'request-receive-123',
    code: 'P-1',
    quantity: 2.5,
    unit: 'box',
    note: 'Invoice 1',
  };
  const send = request => JSON.parse(backend.doPost({
    postData: { contents: JSON.stringify(request) },
  }).content);
  const first = send(body);
  assert.equal(first.ok, true);
  assert.equal(first.success, true);
  assert.equal(first.data.saved, true);
  assert.equal(first.data.movement_id, 'MOV-1');
  assert.equal(first.data.movement.code, body.code);
  assert.equal(first.data.movement.quantity, body.quantity);
  assert.equal(first.data.duplicate, false);
  const replay = send(body);
  assert.equal(replay.success, true);
  assert.equal(replay.data.saved, true);
  assert.equal(replay.data.duplicate, true);
  assert.equal(replay.data.movement_id, first.data.movement_id);
  const conflict = send({ ...body, quantity: 3 });
  assert.equal(conflict.success, false);
  assert.equal(conflict.error.code, 'REQUEST_ID_CONFLICT');
  const unitConflict = send({ ...body, unit: 'piece' });
  assert.equal(unitConflict.success, false);
  assert.equal(unitConflict.error.code, 'REQUEST_ID_CONFLICT');
  product.unit = 'piece';
  const staleUnit = send({ ...body, client_request_id: 'request-stale-unit-123' });
  assert.equal(staleUnit.error.code, 'RECEIPT_PRODUCT_INVALID');
  assert.equal(applications, 1);
});

test('uncertain receipt after stock update fails closed instead of applying twice', () => {
  const backend = loadBackend({ role: 'warehouse' });
  const product = { code: 'P-1', name: 'Product', unit: 'box' };
  const requests = [];
  let applications = 0;
  backend._ensureInventoryReceiptRequests_ = () => {};
  backend._requireColumns_ = () => {};
  backend._all = name => name === 'Products' ? [product]
    : name === 'Inventory_Receipt_Requests' ? requests : [];
  backend._updateProductQuantity = () => { applications++; return true; };
  backend._add = (name, entry) => {
    if (name === 'Inventory_Receipt_Requests') requests.push(entry);
    else throw new Error('Movement write failed');
  };
  const request = {
    client_request_id: 'uncertain-receipt-123',
    code: 'P-1',
    quantity: 2,
    unit: 'box',
    note: 'Invoice',
  };
  const user = { user_id: 'warehouse-user', role: 'warehouse' };
  assert.throws(() => backend._handleReceiveGoods({
    code: 'P-1', quantity: 2,
  }, user), error => error.code === 'INVALID_REQUEST_ID');
  assert.throws(() => backend._handleReceiveGoods(request, user), /Movement write failed/);
  assert.throws(() => backend._handleReceiveGoods(request, user),
    error => error.code === 'RECEIPT_REQUIRES_RECONCILIATION');
  assert.throws(() => backend._handleReceiveGoods({ ...request, quantity: 3 }, user),
    error => error.code === 'REQUEST_ID_CONFLICT');
  assert.equal(applications, 1);
});

test('receipt request journal creates its sheet once and checks its schema', () => {
  const backend = loadBackend({ role: 'warehouse' });
  let sheet = null;
  let creations = 0;
  let checks = 0;
  backend._ss = () => ({
    getSheetByName: () => sheet,
    insertSheet: name => {
      assert.equal(name, 'Inventory_Receipt_Requests');
      creations++;
      let rows = 0;
      let columns = [];
      sheet = {
        getLastRow: () => rows,
        getLastColumn: () => columns.length,
        getRange: () => ({ getValues: () => [columns] }),
        appendRow: headers => {
          assert.ok(headers.includes('request_id'));
          assert.ok(headers.includes('quantity'));
          columns = Array.from(headers);
          rows++;
        },
      };
      return sheet;
    },
  });
  backend._requireColumns_ = (name, headers) => {
    assert.equal(name, 'Inventory_Receipt_Requests');
    assert.ok(headers.includes('user_id'));
    checks++;
  };
  backend._ensureInventoryReceiptRequests_();
  backend._ensureInventoryReceiptRequests_();
  assert.equal(creations, 1);
  assert.equal(checks, 2);
});

test('legacy receipt schemas add snapshot columns without rewriting existing rows', () => {
  const backend = loadBackend({ role: 'accountant' });
  backend.H.Inventory_Receipt_Requests.pop();
  backend.H.Payments.pop();
  backend.H.Payments.pop();
  backend._add('Inventory_Receipt_Requests', {
    request_id: 'old-receipt-123', user_id: 'user-1', code: 'P-1',
    quantity: 1, note: 'old',
  });
  backend._add('Payments', { payment_id: 'legacy-payment', amount: 10 });
  backend._ensureInventoryReceiptRequests_();
  backend._ensureCustomerReceiptRateColumn_();
  backend._ensurePaymentSnapshotColumns_(['opening_input_amount_json']);
  assert.ok(backend._getHeaders('Inventory_Receipt_Requests').includes('unit_snapshot_json'));
  assert.ok(backend._getHeaders('Payments').includes('receipt_input_rate_json'));
  assert.ok(backend._getHeaders('Payments').includes('opening_input_amount_json'));
  assert.equal(backend._all('Inventory_Receipt_Requests')[0].request_id, 'old-receipt-123');
  assert.equal(backend._all('Payments')[0].payment_id, 'legacy-payment');
});

test('inventory receipt documents stay pending until approval and are queryable by request id', () => {
  const backend = loadBackend({ role: 'admin' });
  const receipts = [];
  const receiptItems = [];
  const movements = [];
  const products = [
    { code: 'P-1', name: 'منتج', unit_1: 'قطعة' },
    { code: 'P-2', name: 'منتج ثانٍ', unit_1: 'علبة' },
  ];
  backend._ensureFeatureSheets_ = () => {};
  backend._requireColumns_ = () => {};
  backend._all = name => ({
    Products: products,
    Inventory_Receipts: receipts,
    Inventory_Receipt_Items: receiptItems,
    Inventory_Movements: movements,
  })[name] || [];
  backend._add = (name, value) => {
    if (name === 'Inventory_Receipts') receipts.push(value);
    if (name === 'Inventory_Receipt_Items') receiptItems.push(value);
  };
  backend._updateByField = (name, field, key, updates) => {
    const rows = backend._all(name);
    const row = rows.find(item => String(item[field]) === String(key));
    Object.assign(row, updates);
  };
  backend._sheetLiteralText_ = value => String(value || '');
  backend.generateId = prefix => `${prefix}-document-1`;
  backend._now = () => '2026-12-18T00:00:00.000Z';
  backend.writeAudit = () => {};
  let uuid = 0;
  backend.Utilities.getUuid = () => `receipt-line-${++uuid}`;

  const user = { user_id: 'admin-1', role: 'admin' };
  const body = {
    client_request_id: 'receipt-request-0001',
    supplier: 'المورد الأول',
    supplier_invoice_reference: 'INV-774',
    items: [
      { code: 'P-1', quantity: 3 },
      { code: 'P-2', quantity: 1.5 },
    ],
  };
  const created = backend._handleCreateInventoryReceipt_(body, user);
  assert.equal(created.receipt.status, 'pending');
  assert.equal(created.receipt.document_number, 'GRN-document-1');
  assert.equal(created.items.length, 2);
  assert.equal(movements.length, 0);

  const replay = backend._handleCreateInventoryReceipt_(body, user);
  assert.equal(replay.duplicate, true);
  assert.equal(receipts.length, 1);
  assert.equal(receiptItems.length, 2);
  assert.throws(
    () => backend._handleCreateInventoryReceipt_({
      ...body,
      items: [{ code: 'P-1', quantity: 5 }],
    }, user),
    error => error.code === 'REQUEST_ID_CONFLICT',
  );

  backend._handleUpdateStockBatch_ = request => {
    assert.equal(request.items.length, 2);
    assert.ok(request.items.every(item => item.operation === 'add'));
    const batchId = 'batch-receipt-1';
    request.items.forEach(item => movements.push({
      movement_id: `MOV-${item.code}`,
      code: item.code,
      quantity: item.quantity,
      type: 'receipt',
      reference_id: batchId,
      created_at: '2026-12-18T00:01:00.000Z',
    }));
    return { success: true, status: 'applied', batch_id: batchId };
  };
  const approved = backend._handleApproveInventoryReceipt_(
    { receipt_id: created.receipt.receipt_id },
    user,
  );
  assert.equal(approved.receipt.status, 'approved');
  assert.equal(approved.items[0].movement_id, 'MOV-P-1');
  const queried = backend._handleGetInventoryReceiptResult_({
    client_request_id: body.client_request_id,
  }, user);
  assert.equal(queried.movements.length, 2);
  assert.equal(queried.items[1].movement_id, 'MOV-P-2');
  assert.equal(
    backend._handleApproveInventoryReceipt_(
      { receipt_id: created.receipt.receipt_id },
      user,
    ).duplicate,
    true,
  );
});

test('manual inventory adjustments reject duplicate request ids before changing stock', () => {
  const backend = loadBackend({ role: 'admin' });
  const movements = [];
  let quantityApplications = 0;
  backend._all = name => name === 'Inventory_Movements'
    ? movements
    : name === 'Products'
      ? [{ code: 'P-1', quantity: 10, minimum_stock: 1 }]
      : [];
  backend._requireColumns_ = () => {};
  backend._updateProductQuantity = (code, delta) => {
    assert.equal(code, 'P-1');
    assert.equal(delta, -2);
    quantityApplications++;
    return true;
  };
  backend._add = (name, entry) => {
    assert.equal(name, 'Inventory_Movements');
    movements.push(entry);
  };
  backend._sendNotificationToRoles = () => {};
  backend._now = () => '2025-01-01T00:00:00.000Z';
  backend.generateId = prefix => `${prefix}-1`;
  const body = {
    client_request_id: 'request-adjust-123',
    code: 'P-1',
    quantity: -2,
    note: 'correction',
  };
  const user = { user_id: 'admin-user', role: 'admin' };
  assert.equal(backend._handleUpdateProductQuantity(body, user).success, true);
  assert.equal(
    backend._handleUpdateProductQuantity(body, user).duplicate,
    true,
  );
  assert.equal(quantityApplications, 1);
  assert.equal(movements.length, 1);
  assert.equal(movements[0].client_request_id, body.client_request_id);
});

test('manual quantity updates require a request key and undo stock when the movement write fails', () => {
  const backend = loadBackend({ role: 'admin' });
  const product = { code: 'P-1', quantity: 10, isolated_quantity: 0, damaged_quantity: 0 };
  const applied = [];
  backend._all = name => name === 'Products' ? [product] : [];
  backend._requireColumns_ = () => {};
  backend._updateProductQuantity = (code, delta) => {
    applied.push(delta);
    product.quantity += delta;
    return true;
  };
  backend._add = () => { throw new Error('sheet unavailable'); };
  backend._now = () => '2025-01-01T00:00:00.000Z';
  backend.generateId = () => 'MOV-1';
  const user = { user_id: 'admin-user', role: 'admin' };
  assert.throws(
    () => backend._handleUpdateProductQuantity({ code: 'P-1', quantity: -2, note: 'x' }, user),
    error => error.code === 'REQUEST_ID_REQUIRED',
  );
  assert.deepEqual(applied, []);
  assert.throws(
    () => backend._handleUpdateProductQuantity({
      client_request_id: 'request-adjust-456', code: 'P-1', quantity: -2, note: 'x',
    }, user),
    /sheet unavailable/,
  );
  assert.deepEqual(applied, [-2, 2]);
  assert.equal(product.quantity, 10);
});

test('inventory status updates need the current version and general admin approval above ten units', () => {
  const backend = loadBackend({ role: 'admin' });
  const product = {
    code: 'P-1', quantity: 50, isolated_quantity: 0, damaged_quantity: 0,
    expected_inbound_quantity: 0, version: 2,
  };
  const movements = [];
  let updates = 0;
  backend._all = name => name === 'Products'
    ? [product]
    : name === 'Inventory_Movements' ? movements : [];
  backend._requireColumns_ = () => {};
  backend._ss = () => ({ getSheetByName: () => ({}) });
  backend._ensureProductVersionColumn_ = () => {};
  backend._updateByField = (sheet, key, value, fields) => {
    updates++;
    Object.assign(product, fields);
  };
  backend._add = (name, entry) => movements.push(entry);
  backend._now = () => '2025-01-01T00:00:00.000Z';
  backend.generateId = () => 'MOV-1';
  backend.writeAudit = () => {};
  const base = {
    code: 'P-1', isolated_quantity: 0, damaged_quantity: 0,
    expected_inbound_quantity: 0, note: 'stock check',
  };
  const manager = { user_id: 'manager-1', role: 'manager' };
  const admin = { user_id: 'admin-1', role: 'admin' };

  assert.throws(
    () => backend._handleInventoryStockStatusUpdate_({ ...base }, admin),
    error => error.code === 'EXPECTED_VERSION_REQUIRED',
  );
  assert.throws(
    () => backend._handleInventoryStockStatusUpdate_({ ...base, expected_version: 1 }, admin),
    error => error.code === 'INVENTORY_VERSION_CONFLICT',
  );
  assert.throws(
    () => backend._handleInventoryStockStatusUpdate_(
      { ...base, expected_version: 2, damaged_quantity: 11 }, manager,
    ),
    error => error.code === 'GENERAL_MANAGER_APPROVAL_REQUIRED',
  );
  assert.equal(updates, 0);
  assert.equal(movements.length, 0);

  backend._handleInventoryStockStatusUpdate_(
    { ...base, expected_version: 2, damaged_quantity: 11 }, admin,
  );
  assert.equal(product.version, 3);
  assert.equal(movements.length, 1);
  assert.equal(movements[0].type, 'write_off');
  assert.equal(movements[0].quantity, 11);
  assert.equal(movements[0].delta, 0);
});

test('admin stock batch is recorded as applying before stock writes and needs review after a failed write', () => {
  const backend = loadBackend({ role: 'admin' });
  const batches = [];
  let writeAttempts = 0;
  let failWrites = true;
  backend._ensureFeatureSheets_ = () => {};
  backend._requireColumns_ = () => {};
  backend._ensureProductVersionColumn_ = () => {};
  backend._ss = () => ({ getSheetByName: () => ({}) });
  backend._all = name => name === 'Stock_Batches' ? batches : [];
  backend._add = (name, row) => batches.push({ ...row });
  backend._updateByField = (name, key, value, fields) => {
    Object.assign(batches.find(row => row[key] === value), fields);
  };
  backend._previewStockBatch_ = () => ({
    errors: [],
    conflicts: [],
    lines: [{
      index: 0, code: 'P-1', name: 'Part', operation: 'add', quantity: 2,
      previous_quantity: 5, next_quantity: 7, delta: 2, target_field: 'physical_quantity',
    }],
  });
  backend._writeStockBatchLines_ = () => {
    writeAttempts++;
    if (failWrites) throw new Error('quota exceeded');
    return [];
  };
  backend.writeAudit = () => {};
  backend._sendNotificationToRoles = () => {};
  const admin = { user_id: 'admin-1', role: 'admin', full_name: 'Admin' };
  const body = { request_id: 'batch-request-1', items: [{ code: 'P-1', operation: 'add', quantity: 2, reason: 'cycle count' }] };

  assert.throws(() => backend._handleUpdateStockBatch_(body, admin), /quota exceeded/);
  assert.equal(batches.length, 1);
  assert.equal(batches[0].status, 'applying');

  const replay = backend._handleUpdateStockBatch_(body, admin);
  assert.equal(replay.needs_review, true);
  assert.equal(replay.status, 'applying');
  assert.equal(writeAttempts, 1);

  assert.throws(
    () => backend._handleApproveStockBatch_({ batch_id: batches[0].batch_id }, admin),
    error => error.code === 'STOCK_BATCH_NEEDS_REVIEW',
  );
  assert.equal(writeAttempts, 1);

  failWrites = false;
  batches.push({
    batch_id: 'SBT-pending',
    request_id: 'batch-request-2',
    status: 'pending',
    requested_role: 'manager',
    items_json: JSON.stringify({
      items: [{
        code: 'P-1', operation: 'add', target_field: 'physical_quantity',
        quantity: 1, base_quantity: null, expected_version: null, reason: 'cycle count',
      }],
      conflict_policy: 'abort',
    }),
    result_json: '{}',
  });
  assert.equal(backend._handleApproveStockBatch_({ batch_id: 'SBT-pending' }, admin).status, 'applied');
  assert.equal(batches[1].status, 'applied');
  assert.throws(
    () => backend._handleApproveStockBatch_({ batch_id: 'SBT-pending' }, admin),
    error => error.code === 'STOCK_BATCH_NOT_PENDING',
  );
  assert.equal(writeAttempts, 2);
});

test('low stock uses one available-quantity rule for the dashboard and stock status', () => {
  const backend = loadBackend({ role: 'manager' });
  const products = [
    { code: 'P-1', name: 'A', quantity: 40, minimum_stock: 0 },
    { code: 'P-2', name: 'B', quantity: 5, minimum_stock: 0 },
    { code: 'P-3', name: 'C', quantity: 3, minimum_stock: 5 },
    { code: 'P-4', name: 'D', quantity: 30, minimum_stock: 12 },
  ];
  const summary = {
    'P-1': { available_for_sale: 15 },
    'P-2': { available_for_sale: 25 },
    'P-3': { available_for_sale: 0 },
    'P-4': { available_for_sale: 12 },
  };
  let summaryBuilds = 0;
  backend._reservationSummaryByCode_ = () => {
    summaryBuilds++;
    return summary;
  };
  backend._all = name => name === 'Products' ? products : [];

  assert.deepEqual(
    products.filter(product => backend._isProductLowStock_(product, summary)).map(p => p.code),
    ['P-1', 'P-4'],
  );
  const stats = backend._handleDashboardStats({}, { role: 'manager' }).stats;
  assert.equal(stats.find(item => item.title === 'منتجات منخفضة المخزون').value, '2');
  backend._handleDashboardStats({}, { role: 'manager' });
  assert.equal(summaryBuilds, 1);
});

test('product updates reject stale versions with current and proposed values', () => {
  const backend = loadBackend({ role: 'admin' });
  const product = {
    code: 'P-1',
    name: 'Current name',
    group: 'Parts',
    version: 4,
  };
  backend._all = name => name === 'Products' ? [product] : [];
  backend._ss = () => ({ getSheetByName: () => ({}) });
  backend._ensureProductVersionColumn_ = () => {};
  backend._requireColumns_ = () => {};
  backend._parseProductInput_ = () => ({
    code: 'P-1',
    name: 'Proposed name',
    group: 'Parts',
    subGroup: '',
    unit1: 'piece',
    price: 12,
    barcode: '',
  });
  assert.throws(
    () => backend._handleUpdateProduct_({
      code: 'P-1',
      name: 'Proposed name',
      expected_version: 3,
    }, { user_id: 'admin-1', role: 'admin' }),
    error => {
      assert.equal(error.code, 'PRODUCT_VERSION_CONFLICT');
      assert.equal(error.details.expected_version, 3);
      assert.equal(error.details.actual_version, 4);
      assert.equal(error.details.current_values.name, 'Current name');
      assert.equal(error.details.proposed_values.name, 'Proposed name');
      return true;
    },
  );
});

test('product input rejects duplicate unit names after normalization', () => {
  const backend = loadBackend({ role: 'admin' });
  const valid = {
    code: 'P-1',
    name: 'Part',
    group: 'Parts',
    sub_group: 'General',
    unit_1: 'piece',
    display_price: 10,
  };
  assert.throws(
    () => backend._parseProductInput_({
      ...valid,
      unit_2: 'Piece ',
      factor_2: 12,
    }),
    error => error.code === 'DUPLICATE_PRODUCT_UNIT',
  );
  assert.throws(
    () => backend._parseProductInput_({
      ...valid,
      unit_2: 'Carton',
      factor_2: 12,
      unit_3: ' carton ',
      factor_3: 24,
    }),
    error => error.code === 'DUPLICATE_PRODUCT_UNIT',
  );
  assert.equal(backend._parseProductInput_({
    ...valid,
    unit_2: 'Carton',
    factor_2: 12,
  }).factor2, 12);
});

test('inventory receipt rejects fractional quantities and non-image attachments', () => {
  const backend = loadBackend({ role: 'admin' });
  backend._inventoryReceiptSheets_ = () => ({});
  backend._all = name => name === 'Products' ? [{ code: 'P-1', name: 'Part' }] : [];
  backend.Utilities.base64Decode = value => Array.from(Buffer.from(value, 'base64'));
  const user = { user_id: 'admin-1', role: 'admin' };
  const base = {
    client_request_id: 'receipt-request-0001',
    supplier: 'المورد الأول',
    items: [{ code: 'P-1', quantity: 1.2345 }],
  };
  assert.throws(
    () => backend._handleCreateInventoryReceipt_(base, user),
    error => error.code === 'INVALID_RECEIPT_ITEMS',
  );
  const textAttachment = Buffer.from('not an image file').toString('base64');
  assert.throws(
    () => backend._handleCreateInventoryReceipt_({
      ...base,
      items: [{ code: 'P-1', quantity: 1 }],
      attachment_base64: textAttachment,
    }, user),
    error => error.code === 'INVALID_ATTACHMENT',
  );
  const pngAttachment = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 0]).toString('base64');
  assert.doesNotThrow(() => backend._assertImageAttachment_(pngAttachment));
});

test('product input validates currency and neutralizes free text, and creation writes an opening movement', () => {
  const backend = loadBackend({ role: 'admin' });
  const valid = {
    code: 'P-1', name: 'Part', group: 'Parts', sub_group: 'General',
    unit_1: 'piece', display_price: 10,
  };
  assert.throws(
    () => backend._parseProductInput_({ ...valid, currency: 'EUR' }),
    error => error.code === 'INVALID_PRODUCT',
  );
  const parsed = backend._parseProductInput_({
    ...valid, currency: 'syp', origin: '=HYPERLINK("x")', notes: '+note', oem: 'OEM-1',
  });
  assert.equal(parsed.currency, 'SYP');
  assert.equal(parsed.origin, "'=HYPERLINK(\"x\")");
  assert.equal(parsed.notes, "'+note");
  assert.equal(parsed.oem, 'OEM-1');

  const rows = { Products: [], Inventory_Movements: [] };
  backend._ensureProductVersionColumn_ = () => {};
  backend._requireColumns_ = () => {};
  backend._ss = () => ({ getSheetByName: () => ({}) });
  backend._all = name => name === 'Products' ? rows.Products : [];
  backend._findStockDuplicates_ = () => [];
  backend.generateId = () => 'id-1';
  backend._add = (name, row) => rows[name].push({ ...row });
  backend._sendNotificationToRoles = () => {};
  backend.writeAudit = () => {};
  const admin = { user_id: 'admin-1', role: 'admin', full_name: 'Admin' };
  backend._handleCreateProduct({ ...valid, quantity: 5, currency: 'usd' }, admin);
  assert.equal(rows.Products[0].currency, 'USD');
  assert.equal(rows.Inventory_Movements.length, 1);
  assert.equal(rows.Inventory_Movements[0].type, 'opening');
  assert.equal(rows.Inventory_Movements[0].delta, 5);
  assert.equal(rows.Inventory_Movements[0].code, 'P-1');

  const deleted = [];
  backend._add = (name, row) => {
    if (name === 'Inventory_Movements') throw new Error('quota exceeded');
    rows.Products.push({ ...row });
  };
  backend._deleteRowsByField_ = (...args) => deleted.push(args);
  assert.throws(
    () => backend._handleCreateProduct({ ...valid, code: 'P-2', name: 'Other', quantity: 3 }, admin),
    /quota exceeded/,
  );
  assert.deepEqual(deleted, [['Products', 'code', 'P-2']]);
});

test('text columns are formatted as text across the whole sheet column', () => {
  const backend = loadBackend({ role: 'admin' });
  const formats = [];
  const sheet = {
    getLastColumn: () => 3,
    getMaxRows: () => 5,
    getRange: (row, column, rows, cols) => ({
      getValues: () => [['code', 'name', 'customer_phone']],
      setNumberFormat: format => formats.push({ row, column, rows, cols, format }),
    }),
  };
  backend._formatTextColumns_(sheet);
  assert.deepEqual(formats, [
    { row: 2, column: 1, rows: 4, cols: 1, format: '@' },
    { row: 2, column: 3, rows: 4, cols: 1, format: '@' },
  ]);
});

test('Drive sources come only from script properties and config changes are validated and audited', () => {
  const backend = loadBackend({ role: 'admin', scriptProperties: { SPREADSHEET_ID: 'sheet-id-00000000000000001' } });
  const properties = backend.PropertiesService.getScriptProperties();
  backend.DriveApp = { getFileById: () => ({}), getFolderById: () => ({}) };
  backend.SpreadsheetApp = { openById: () => ({}) };
  const audits = [];
  backend.writeAudit = entry => audits.push(entry);
  const admin = { user_id: 'admin-1', role: 'admin', full_name: 'Admin' };

  assert.throws(
    () => backend._handleSyncFromDrive({}, admin),
    error => error.code === 'DRIVE_SYNC_NOT_CONFIGURED',
  );
  assert.throws(
    () => backend._productImagesFolderId_(),
    /PRODUCT_IMAGES_FOLDER_ID غير مضبوط/,
  );

  const csvId = 'csv-file-id-000000000000001';
  const newSheetId = 'sheet-id-00000000000000002';
  assert.throws(
    () => backend._handleUpdateConfig({ csv_file_id: 'bad id' }, admin),
    error => error.code === 'INVALID_CSV_FILE_ID',
  );
  assert.throws(
    () => backend._handleUpdateConfig({ spreadsheet_id: newSheetId }, admin),
    error => error.code === 'SPREADSHEET_CHANGE_NOT_CONFIRMED',
  );
  assert.equal(properties.getProperty('SPREADSHEET_ID'), 'sheet-id-00000000000000001');
  assert.equal(audits.length, 0);

  backend._handleUpdateConfig({
    csv_file_id: csvId,
    spreadsheet_id: newSheetId,
    confirm_spreadsheet_change: true,
  }, admin);
  assert.equal(properties.getProperty('SPREADSHEET_ID'), newSheetId);
  assert.deepEqual(
    audits.map(entry => [entry.entity_id, entry.old_value, entry.new_value]),
    [
      ['CSV_FILE_ID', '', csvId],
      ['SPREADSHEET_ID', 'sheet-id-00000000000000001', newSheetId],
    ],
  );
});

test('managed user creation is idempotent and binds the request id to its payload', () => {
  const backend = loadBackend({ role: 'admin' });
  const users = [];
  const customers = [];
  let nextId = 0;
  backend._all = name => name === 'Users'
    ? users
    : name === 'Customers' ? customers : [];
  backend._requireColumns_ = () => {};
  backend._add = (name, record) => {
    (name === 'Users' ? users : customers).push(record);
  };
  backend._deleteRowsByField_ = (name, key, value) => {
    const records = name === 'Users' ? users : customers;
    const index = records.findIndex(record => String(record[key]) === String(value));
    if (index >= 0) records.splice(index, 1);
  };
  backend._assertUniqueUsername_ = username => {
    const normalized = String(username).trim().toLowerCase();
    if (users.some(row => row.username === normalized)) {
      throw backend._apiError('USERNAME_EXISTS', 'duplicate', false);
    }
    return normalized;
  };
  backend._passwordHash_ = () => 'hash';
  backend._managedUserAudit_ = () => {};
  backend._now = () => '2026-01-01T00:00:00.000Z';
  backend.generateId = prefix => `${prefix}-${++nextId}`;
  backend._digest = value => crypto.createHash('sha256').update(value).digest('hex');
  const body = {
    client_request_id: 'managed-user-create-001',
    username: 'new-user',
    full_name: 'New User',
    role: 'accountant',
    status: 'inactive',
  };
  const actor = { user_id: 'admin-1', role: 'admin' };

  const created = backend._handleCreateManagedUser(body, actor);
  const replay = backend._handleCreateManagedUser(body, actor);
  assert.equal(users.length, 1);
  assert.equal(replay.duplicate, true);
  assert.equal(replay.user.user_id, created.user.user_id);
  assert.throws(
    () => backend._handleCreateManagedUser({
      ...body,
      full_name: 'Different User',
    }, actor),
    error => error.code === 'IDEMPOTENCY_KEY_CONFLICT',
  );
  assert.equal(users.length, 1);
});

test('only administrators can create or edit administrator accounts', () => {
  const backend = loadBackend({ role: 'admin' });
  assert.throws(
    () => backend._assertManagedUserRolePermission_(
      { role: 'accountant' },
      null,
      'admin',
    ),
    error => error.code === 'ROLE_ASSIGNMENT_FORBIDDEN',
  );
  assert.throws(
    () => backend._assertManagedUserRolePermission_(
      { role: 'accountant' },
      { role: 'admin' },
      'admin',
    ),
    error => error.code === 'ROLE_ASSIGNMENT_FORBIDDEN',
  );
  assert.doesNotThrow(
    () => backend._assertManagedUserRolePermission_(
      { role: 'admin' },
      null,
      'admin',
    ),
  );
});

test('accountants manage only warehouse, salesperson and customer accounts', () => {
  const backend = loadBackend({ role: 'admin' });
  const accountant = { role: 'accountant' };
  ['warehouse', 'salesperson', 'customer'].forEach(role => {
    assert.doesNotThrow(() => backend._assertManagedUserRolePermission_(
      accountant,
      { role: 'customer' },
      role,
    ));
  });
  ['manager', 'accountant', 'admin'].forEach(role => {
    assert.throws(
      () => backend._assertManagedUserRolePermission_(accountant, null, role),
      error => error.code === 'ROLE_ASSIGNMENT_FORBIDDEN',
    );
    assert.throws(
      () => backend._assertManagedUserRolePermission_(accountant, { role }, 'customer'),
      error => error.code === 'ROLE_ASSIGNMENT_FORBIDDEN',
    );
  });
});

test('password reset returns a generated temporary password kept out of audit', () => {
  const backend = loadBackend({ role: 'admin' });
  const target = { user_id: 'user-9', username: 'wh-one', role: 'warehouse', status: 'active' };
  const updates = [];
  const audits = [];
  backend._all = name => (name === 'Users' ? [target] : []);
  backend._updateByField = (sheet, key, value, patch) => {
    updates.push(patch);
    return true;
  };
  backend._removeSessionsForUser_ = () => {};
  backend._managedUserAudit_ = (...args) => audits.push(args);
  backend._passwordHash_ = password => `hash:${password}`;
  backend._now = () => '2026-01-01T00:00:00.000Z';
  const result = backend._handleResetManagedPassword(
    { user_id: 'user-9' },
    { user_id: 'admin-1', role: 'admin' },
  );
  assert.match(result.temporary_password, /^[A-HJ-NP-Z2-9]{8}$/);
  assert.notEqual(result.temporary_password, '654321');
  assert.equal(updates[0].password_hash, `hash:${result.temporary_password}`);
  assert.equal(JSON.stringify(audits).includes(result.temporary_password), false);
});

test('customer creation returns its temporary password only in the response', () => {
  const backend = loadBackend({ role: 'admin',
    scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' } });
  backend._assertUniqueUsername_ = username => username;
  backend._add = () => {};
  backend._passwordHash_ = password => `hash:${password}`;
  backend._managedUserAudit_ = () => {};
  backend._now = () => '2026-01-01T00:00:00.000Z';
  backend.generateId = prefix => `${prefix}-1`;
  const result = backend._handleCreateCustomer({
    username: 'customer-two',
    full_name: 'Customer Two',
    customer_type: 'زبون مفرق',
  }, { user_id: 'admin-1', role: 'admin' });
  assert.match(result.temporary_password, /^[A-HJ-NP-Z2-9]{8}$/);
  assert.equal(result.message.includes(result.temporary_password), false);
  assert.equal(result.message.includes('654321'), false);
});

function postJson(backend, body) {
  return JSON.parse(backend.doPost({
    postData: { contents: JSON.stringify(body) },
  }).content);
}

test('global login traffic is not rate limited across different usernames', () => {
  const backend = loadBackend();
  for (let i = 0; i < 13; i += 1) {
    const result = postJson(backend, {
      action: 'login',
      username: `ghost-${i}`,
      password: 'wrong',
      device_id: 'device-a',
    });
    assert.equal(result.error.code, 'BAD_CREDENTIALS');
  }
});

test('non-admin account is locked per user and device after five failures', () => {
  const backend = loadBackend({ role: 'customer' });
  let result = null;
  for (let i = 0; i < 5; i += 1) {
    result = postJson(backend, {
      action: 'login',
      username: 'customer-one',
      password: 'wrong',
      device_id: 'device-a',
    });
  }
  assert.equal(result.error.code, 'LOCKED', result.error.message);
});

test('general admin gets only a short progressive delay after five failures', () => {
  const backend = loadBackend({ role: 'admin' });
  let result = null;
  for (let i = 0; i < 5; i += 1) {
    result = postJson(backend, {
      action: 'login',
      username: 'customer-one',
      password: 'wrong',
      device_id: 'device-a',
    });
  }
  assert.equal(result.error.code, 'LOCKED');
  assert.ok(result.error.details.remaining_seconds <= 30);
});

test('requests are rejected when the application secret is not configured', () => {
  const backend = loadBackend({ scriptProperties: { ORCA_APP_SECRET: '' } });
  const result = postJson(backend, {
    action: 'login',
    username: 'customer-one',
    password: 'secret',
    application_secret: 'anything',
  });
  assert.equal(result.error.code, 'APP_INVALID');
});

test('requests with a wrong application secret are rejected', () => {
  const backend = loadBackend();
  const result = postJson(backend, {
    action: 'login',
    username: 'customer-one',
    password: 'secret',
    application_secret: 'wrong-secret',
  });
  assert.equal(result.error.code, 'APP_INVALID');
});

test('blank delete keys are rejected before any row is removed', () => {
  const backend = loadBackend();
  assert.throws(() => backend._deleteRowsByFieldRaw_('Users', 'user_id', ''), /مفتاح الحذف فارغ/);
  assert.throws(() => backend._deleteRowsByFieldRaw_('Users', 'user_id', '   '), /مفتاح الحذف فارغ/);
});

test('seedAdmin reads the admin identity from script properties and stores a PBKDF2 hash', () => {
  const backend = loadBackend({
    scriptProperties: {
      ADMIN_USERNAME: 'root.adm',
      ADMIN_FULL_NAME: 'Root Admin',
      ADMIN_PHONE: '0900000000',
    },
  });
  const added = [];
  backend._add = (sheet, row) => {
    if (sheet === 'Users') added.push(row);
  };
  backend.seedAdmin('Strong-Pass-1');
  assert.equal(added.length, 1);
  const admin = added[0];
  assert.equal(admin.username, 'root.adm');
  assert.equal(admin.role, 'admin');
  assert.equal(admin.must_change_password, 'yes');
  assert.ok(admin.password_hash.startsWith('pbkdf2-sha256$'));
  assert.equal(backend._verifyPassword_('Strong-Pass-1', admin), true);
});

test('seedAdmin refuses to run without a configured admin identity', () => {
  const backend = loadBackend();
  assert.throws(() => backend.seedAdmin('Strong-Pass-1'), /ADMIN_USERNAME/);
});

test('a biometric token stays valid for a short grace window after rotation', () => {
  const backend = loadBackend();
  let uuidCount = 0;
  backend.Utilities.getUuid = () => `uuid-${++uuidCount}`;
  backend._appendSession_({
    session_id: 'bio-1',
    user_id: 'user-1',
    token_hash: backend._sessionTokenHash_('bio-old'),
    device_id: 'dev-1',
    device_name: 'Phone',
    created_at: new Date().toISOString(),
    last_seen: '',
    revoked_at: '',
    version: 1,
    session_type: 'biometric',
    revoked_reason: '',
  });
  const login = token => backend._handleBiometricLogin_({
    biometric_token: token,
    device_id: 'dev-1',
    device_name: 'Phone',
  });

  const first = login('bio-old');
  const replay = login('bio-old');
  assert.notEqual(replay.biometric_token, first.biometric_token);
  const sheet = backend.SpreadsheetApp.openById().getSheetByName('Sessions');
  const rows = sheet.getDataRange().getValues();
  const headers = rows[0];
  const rowIndex = rows.findIndex(values => values[headers.indexOf('session_id')] === 'bio-1');
  sheet.getRange(rowIndex + 1, headers.indexOf('previous_token_valid_until') + 1).setValue(0);
  assert.throws(() => login('bio-old'), error => error.code === 'SESSION_REVOKED');
});

test('audit verification reports when the newest audit row is removed', () => {
  const backend = loadBackend();
  const admin = { user_id: 'user-1', role: 'admin' };
  backend._auditAppendLegacy_({ action: 'create', entity: 'Customers', entity_id: 'C-1', user_id: 'user-1' });
  backend._auditAppendLegacy_({ action: 'update', entity: 'Customers', entity_id: 'C-1', user_id: 'user-1' });
  const intact = backend._handleVerifyAuditIntegrity(admin);
  assert.equal(intact.ok, true);
  assert.equal(intact.checkpoint_status, 'matched');

  const liveRows = backend._all('Audit_Log');
  const withoutNewest = liveRows.slice(0, -1);
  const originalAll = backend._all;
  backend._all = name => (name === 'Audit_Log' ? withoutNewest : originalAll(name));
  const truncated = backend._handleVerifyAuditIntegrity(admin);
  backend._all = originalAll;
  assert.equal(truncated.ok, false);
  assert.equal(truncated.checkpoint_status, 'missing');
});

function invoiceTemplateFixture(role = 'admin') {
  const backend = loadBackend({ role });
  const columns = ['index', 'image', 'name', 'quantity', 'unit', 'price', 'total', 'note'];
  const template = {
    version: '1.0',
    company_name: 'شركة',
    company_details: 'العنوان',
    footer: 'شكراً',
    primary_color: '#123abc',
    font_size: 10,
    margin: 30,
    columns,
    column_widths: Object.fromEntries(columns.map(key => [key, 1])),
    show_images: true,
    show_notes: false,
    logo_file_id: '',
  };
  let rows = [
    ['key', 'value'],
    ...Object.entries(template).map(([key, value]) => [
      key, typeof value === 'object' ? JSON.stringify(value) : value,
    ]),
  ];
  let writes = 0;
  let locks = 0;
  let releases = 0;
  let busy = false;
  const originalOpen = backend.SpreadsheetApp.openById;
  const sheet = {
    getDataRange: () => ({ getValues: () => rows.map(row => [...row]) }),
    getRange: (r, c, count, width) => ({
      setValues(values) {
        assert.deepEqual([r, c, count, width], [2, 1, values.length, 2]);
        writes++;
        rows = [rows[0], ...values.map(row => [
          row[0], typeof row[1] === 'string' && row[1].startsWith("'")
            ? row[1].slice(1) : row[1],
        ])];
      },
    }),
  };
  backend.SpreadsheetApp.openById = () => {
    const original = originalOpen();
    return {
      getSheetByName: name => {
        if (name === 'Invoice_Template') return sheet;
        const source = original.getSheetByName(name);
        if (!source) return null;
        return Object.assign({}, source, {
          getDataRange: () => ({
            getValues: () => source.getDataRange().getValues().map(row => [...row]),
          }),
        });
      },
    };
  };
  backend.LockService = { getScriptLock: () => ({
    tryLock() { locks++; return !busy; },
    waitLock() {},
    releaseLock() { releases++; },
  }) };
  backend.Utilities.base64Encode = bytes => Buffer.from(bytes).toString('base64');
  const call = (action, data = {}, token = 'valid-token') => JSON.parse(backend.doPost({
    postData: { contents: JSON.stringify({ action, token, ...data }) },
  }).content);
  return {
    backend, template, call,
    get rows() { return rows; },
    set rows(value) { rows = value; },
    get writes() { return writes; },
    get locks() { return locks; },
    get releases() { return releases; },
    set busy(value) { busy = value; },
  };
}

test('order lists expose the net customer price after discount', () => {
  const backend = loadBackend();
  const orders = [{
    order_id: 'order-1',
    order_number: 'ORD-1',
    customer_id: 'customer-1',
    status: 'priced',
    subtotal: 100,
    discount: 12.5,
    total: 100,
    currency: 'USD',
    created_at: '2026-01-01T00:00:00Z',
  }];
  backend._all = name => name === 'Orders'
    ? orders
    : name === 'Customers' ? [{ customer_id: 'customer-1', full_name: 'Customer' }] : [];

  const result = backend._handleGetOrders(
    {},
    { role: 'customer', customer_id: 'customer-1' },
  );
  assert.equal(result.orders.length, 1);
  assert.equal(result.orders[0].total_amount, 87.5);
  assert.equal('subtotal' in result.orders[0], false);
  assert.equal('discount' in result.orders[0], false);
});

test('customer balance and statement deduct an order discount exactly once', () => {
  const backend = loadBackend({ role: 'manager' });
  const customer = {
    customer_id: 'customer-1',
    full_name: 'Customer',
    opening_usd: 0,
    opening_syp: 0,
  };
  const order = {
    order_id: 'discounted-order',
    customer_id: customer.customer_id,
    status: 'shipped',
    financial_posting_status: 'posted',
    currency: 'USD',
    subtotal: 100,
    discount: 15,
    total: 100,
  };
  backend._all = name => {
    if (name === 'Customers') return [customer];
    if (name === 'Orders') return [order];
    return [];
  };
  assert.equal(backend._customerAccountSnapshot_(customer).balance, 85);
  assert.equal(
    backend._handleGetCustomerStatement(
      { customer_id: customer.customer_id },
      { role: 'manager' },
    ).finalBalance,
    85,
  );
  const statement = backend._handleGetCustomerStatement(
    { customer_id: customer.customer_id },
    { role: 'manager' },
  ).statement;
  assert.equal(statement.find(row => row.type === 'طلب بضاعة').debit, 100);
  assert.equal(statement.find(row => row.type === 'حسم فاتورة').credit, 15);
});

test('order approval posts net customer balance and a unique discount-ledger entry', () => {
  const backend = loadBackend({ role: 'manager' });
  const order = {
    order_id: 'discount-order',
    customer_id: 'customer-1',
    customer_name: 'Customer',
    status: 'customer_confirmed',
    currency: 'USD',
    subtotal: 100,
    discount: 10,
    discount_type: 'percent',
    discount_input: '10%',
    discount_reason: 'خصم موسمي',
    total: 100,
    financial_posting_status: '',
    reservation_status: 'reserved',
  };
  const customer = {
    customer_id: 'customer-1',
    full_name: 'Customer',
    opening_usd: 0,
    opening_syp: 0,
    payment_term_days: 7,
  };
  const discountEntries = [];
  const audit = [];
  let nextId = 0;
  backend.generateId = prefix => `${prefix}-test-${++nextId}`;
  backend._all = name => {
    if (name === 'Orders') return [order];
    if (name === 'Customers') return [customer];
    if (name === 'Order_Items' || name === 'Payments' ||
        name === 'Sales_Returns' || name === 'Sales_Invoice_Allocations') return [];
    if (name === 'Sales_Discounts') return discountEntries;
    return [];
  };
  backend._requireColumns_ = () => {};
  backend._requireOrderOwnership = () => {};
  backend._creditLimitOverride_ = () => null;
  backend._executeFinalPosting = () => {};
  backend._updateByField = (table, field, value, updates) => {
    assert.equal(table, 'Orders');
    Object.assign(order, updates);
    return true;
  };
  backend._add = (table, row) => {
    if (table === 'Sales_Discounts') discountEntries.push(row);
    if (table === 'Audit_Log') audit.push(row);
  };
  backend._dispatchStatusNotifications = () => {};

  const response = backend._handleUpdateOrderStatus(
    { order_id: order.order_id, status: 'approved' },
    { user_id: 'manager-1', role: 'manager' },
  );
  assert.equal(response.status, 'approved');
  assert.equal(order.financial_posting_status, 'posted');
  assert.equal(order.discount_status, 'approved');
  assert.equal(order.discount_approved_by, 'manager-1');
  assert.equal(backend._customerAccountSnapshot_(customer).balance, 90);
  assert.equal(discountEntries.length, 1);
  assert.equal(discountEntries[0].amount, 10);
  assert.equal(discountEntries[0].account_code, 'SALES-DISCOUNT');
  assert.equal(discountEntries[0].source_id, order.order_id);
  assert.equal(discountEntries[0].discount_type, 'percent');
  assert.equal(
    audit.some(row => row.action === 'POST_ORDER_FINANCIAL_AT_APPROVAL'),
    true,
  );
});

test('accountant discount limits require manager approval and reject malformed settings', () => {
  const backend = loadBackend({ scriptProperties: {
    ORDER_DISCOUNT_ACCOUNTANT_LIMITS: '{"USD":{"amount":20,"percent":5}}',
  } });
  assert.equal(
    backend._orderDiscountManagerApprovalRequired_(5, 100, 'USD'),
    false,
  );
  assert.equal(
    backend._orderDiscountManagerApprovalRequired_(25, 100, 'USD'),
    true,
  );
  assert.equal(
    backend._orderDiscountManagerApprovalRequired_(5, 50, 'USD'),
    true,
  );
  backend.PropertiesService.getScriptProperties()
    .setProperty('ORDER_DISCOUNT_ACCOUNTANT_LIMITS', '{');
  assert.throws(
    () => backend._orderDiscountManagerApprovalRequired_(1, 100, 'USD'),
    error => error.code === 'INVALID_DISCOUNT_LIMIT_CONFIGURATION',
  );
});

test('manager explicitly approves an over-limit discount before accountant posting', () => {
  const backend = loadBackend({ scriptProperties: {
    ORDER_DISCOUNT_ACCOUNTANT_LIMITS: '{"USD":{"amount":20,"percent":10}}',
  } });
  const order = {
    order_id: 'approval-order',
    customer_id: 'customer-1',
    customer_name: 'Customer',
    status: 'customer_confirmed',
    currency: 'USD',
    subtotal: 100,
    discount: 25,
    discount_type: 'amount',
    discount_input: '25',
    discount_reason: 'حسم خاص',
    discount_status: 'pending_approval',
    financial_posting_status: '',
    reservation_status: 'reserved',
  };
  const customer = {
    customer_id: 'customer-1',
    full_name: 'Customer',
    payment_term_days: 0,
  };
  const users = [
    { user_id: 'manager-1', role: 'manager' },
    { user_id: 'accountant-1', role: 'accountant' },
  ];
  const audit = [];
  backend.generateId = prefix => `${prefix}-approval-test`;
  backend._all = name => {
    if (name === 'Orders') return [order];
    if (name === 'Customers') return [customer];
    if (name === 'Users') return users;
    if (name === 'Order_Items' || name === 'Sales_Discounts') return [];
    return [];
  };
  backend._requireColumns_ = () => {};
  backend._creditLimitOverride_ = () => null;
  backend._updateByField = (table, field, value, updates) => {
    Object.assign(order, updates);
    return true;
  };
  backend._add = (table, row) => {
    if (table === 'Audit_Log') audit.push(row);
  };

  assert.throws(
    () => backend._prepareOrderFinancialPosting_(
      order,
      { user_id: 'accountant-1', role: 'accountant' },
      '',
      'approval',
    ),
    error => error.code === 'DISCOUNT_MANAGER_APPROVAL_REQUIRED',
  );
  const decision = backend._handleOrderDiscountApproval_(
    {
      order_id: order.order_id,
      decision: 'approve',
      reason: 'موافقة المدير',
    },
    { user_id: 'manager-1', role: 'manager' },
  );
  assert.equal(decision.discount_status, 'approved');
  assert.equal(order.discount_approved_by, 'manager-1');
  assert.equal(
    audit.some(row => row.action === 'ORDER_DISCOUNT_APPROVED'),
    true,
  );
  const posting = backend._prepareOrderFinancialPosting_(
    order,
    { user_id: 'accountant-1', role: 'accountant' },
    '',
    'approval',
  );
  assert.equal(posting.updates.financial_posting_status, 'posted');
  assert.equal(posting.updates.discount_approved_by, 'manager-1');
  assert.equal(posting.discountEntry.amount, 25);
});

test('discount report reconciles signed return reversals and flags unposted legacy discounts', () => {
  const backend = loadBackend({ role: 'manager' });
  backend._all = name => {
    if (name === 'Sales_Discounts') {
      return [
        {
          source_type: 'order',
          source_id: 'order-1',
          entry_type: 'sale_discount',
          amount: 10,
          currency: 'USD',
          created_at: '2026-12-01T10:00:00Z',
          customer_id: 'customer-1',
          customer_name: 'Customer',
          created_by: 'accountant-1',
          reason: 'Seasonal',
        },
        {
          source_type: 'return',
          source_id: 'return-1',
          entry_type: 'return_discount_reversal',
          amount: -2,
          currency: 'USD',
          created_at: '2026-12-02T10:00:00Z',
          customer_id: 'customer-1',
          customer_name: 'Customer',
          created_by: 'manager-1',
          reason: 'Partial return',
        },
      ];
    }
    if (name === 'Orders') {
      return [{
        order_id: 'legacy-order',
        customer_id: 'customer-1',
        customer_name: 'Customer',
        status: 'approved',
        financial_posting_status: 'posted',
        discount: 5,
        currency: 'USD',
        created_at: '2026-12-03T10:00:00Z',
      }];
    }
    if (name === 'Sales_Invoices') return [];
    return [];
  };
  const report = backend._handleSalesDiscountsReport_(
    { from_date: '2026-12-01', to_date: '2026-12-31' },
    { role: 'manager' },
  );
  assert.equal(report.entries.length, 2);
  assert.equal(report.totals['currency:USD'], 8);
  assert.equal(report.legacy_unposted.length, 1);
  assert.equal(report.legacy_unposted[0].source_id, 'legacy-order');
  assert.match(report.legacy_unposted[0].warning, /لم يُنشأ قيد تلقائي/);
});

test('order discounts reject ambiguous amounts but accept localized valid input', () => {
  const backend = loadBackend();
  assert.equal(
    JSON.stringify(backend._parseOrderDiscount_('', 100, 'USD')),
    JSON.stringify({ type: 'none', input: '', amount: 0, netTotal: 100 }),
  );
  assert.equal(backend._parseOrderDiscount_('١٬٢٣٤٫٥٠', 2000, 'USD').amount, 1234.5);
  assert.equal(backend._parseOrderDiscount_('10%', 100, 'USD').netTotal, 90);
  for (const input of ['-1', '1,000', '1.000,00', '101%', '10%%']) {
    assert.throws(
      () => backend._parseOrderDiscount_(input, 100, 'USD'),
      error => error.code === 'INVALID_DISCOUNT',
      input,
    );
  }
  assert.throws(
    () => backend._parseOrderDiscount_('100.01', 100, 'USD'),
    error => error.code === 'INVALID_DISCOUNT',
  );
});

test('invoice collection list returns posted invoices with outstanding USD balance', () => {
  const backend = loadBackend({ role: 'accountant' });
  backend.PropertiesService.getScriptProperties().setProperty('SALES_USD_DECIMALS', '2');
  backend._all = name => {
    if (name === 'Sales_Invoices') {
      return [{
        invoice_id: 'invoice-due',
        invoice_number: 'SAL-1',
        customer_id: 'customer-1',
        status: 'posted',
        currency: 'USD',
        invoice_date: '2026-12-01',
        net_total: 100,
        net_received: 0,
      }];
    }
    if (name === 'Customers') {
      return [{ customer_id: 'customer-1', full_name: 'Customer' }];
    }
    return [];
  };
  const result = backend._handleListSalesInvoicesV2(
    { customer_id: 'customer-1' },
    { role: 'accountant', user_id: 'accountant-1' },
  );
  assert.equal(result.invoices.length, 1);
  assert.equal(result.invoices[0].balance_due_usd, 100);
  assert.equal(result.invoices[0].financial_status, 'unpaid');
});

test('invoice list pages newest-first with exact totals and rejects invalid page bounds', () => {
  const backend = loadBackend({ role: 'accountant', scriptProperties: { SALES_USD_DECIMALS: '2' } });
  const invoices = [1, 2, 3, 4, 5].map(n => ({
    invoice_id: `invoice-${n}`, customer_id: 'customer-1', status: 'posted',
    currency: 'USD', net_total: 10, invoice_date: `2026-01-0${n}T00:00:00Z`,
  }));
  backend._all = name => {
    if (name === 'Sales_Invoices') return invoices.map(invoice => ({ ...invoice }));
    if (name === 'Customers') return [{ customer_id: 'customer-1', full_name: 'Customer' }];
    return [];
  };
  const user = { role: 'accountant', user_id: 'accountant-1' };
  const page = backend._handleListSalesInvoicesV2({ limit: 2, offset: 2 }, user);
  assert.equal(page.total, 5);
  assert.equal(page.has_more, true);
  assert.equal(page.invoices.map(invoice => invoice.invoice_id).join(','), 'invoice-3,invoice-2');
  const lastPage = backend._handleListSalesInvoicesV2({ limit: 2, offset: 4 }, user);
  assert.equal(lastPage.invoices.map(invoice => invoice.invoice_id).join(','), 'invoice-1');
  assert.equal(lastPage.has_more, false);
  assert.throws(() => backend._handleListSalesInvoicesV2({ limit: 0 }, user), { code: 'INVALID_PAGE' });
  assert.throws(() => backend._handleListSalesInvoicesV2({ offset: -1 }, user), { code: 'INVALID_PAGE' });
});

test('invoice list filters one exact invoice id and reads each child table once', () => {
  const backend = loadBackend({ role: 'accountant', scriptProperties: { SALES_USD_DECIMALS: '2' } });
  const reads = {};
  backend._all = name => {
    reads[name] = (reads[name] || 0) + 1;
    if (name === 'Sales_Invoices') {
      return [
        { invoice_id: 'INV-1', customer_id: 'customer-1', status: 'posted', currency: 'USD', net_total: 10, invoice_date: '2026-01-01T00:00:00Z' },
        { invoice_id: 'INV-10', customer_id: 'customer-1', status: 'posted', currency: 'USD', net_total: 20, invoice_date: '2026-01-02T00:00:00Z' },
      ];
    }
    if (name === 'Sales_Invoice_Items') {
      return [
        { invoice_id: 'INV-1', item_id: 'line-a' },
        { invoice_id: 'INV-10', item_id: 'line-b' },
      ];
    }
    if (name === 'Payments') {
      return [{ order_id: 'INV-10', payment_id: 'pay-1', currency: 'USD', amount: 5, action_type: 'receive' }];
    }
    return [];
  };
  const user = { role: 'accountant', user_id: 'accountant-1' };
  const exact = backend._handleListSalesInvoicesV2({ invoice_id: 'INV-1' }, user);
  assert.equal(exact.total, 1);
  assert.equal(exact.invoices[0].invoice_id, 'INV-1');
  assert.equal(exact.invoices[0].items.map(item => item.item_id).join(','), 'line-a');

  const all = backend._handleListSalesInvoicesV2({}, user, { unpaged: true });
  assert.equal(all.total, 2);
  assert.equal(all.has_more, false);
  const inv10 = all.invoices.find(invoice => invoice.invoice_id === 'INV-10');
  assert.equal(inv10.items.map(item => item.item_id).join(','), 'line-b');
  assert.equal(inv10.payments.map(payment => payment.payment_id).join(','), 'pay-1');
  assert.equal(reads.Payments, 2);
  assert.equal(reads.Sales_Invoice_Items, 2);
});

test('order credit exposure is not posted until shipment and reports aging buckets', () => {
  const backend = loadBackend({ role: 'manager' });
  const recentDueDate = new Date(Date.now() - 5 * 86400000)
    .toISOString()
    .slice(0, 10);
  backend._all = name => {
    if (name === 'Orders') {
      return [
        {
          order_id: 'shipped-order',
          customer_id: 'customer-1',
          status: 'shipping',
          financial_posting_status: 'posted',
          total: 75,
          due_date: recentDueDate,
        },
        {
          order_id: 'ready-order',
          customer_id: 'customer-1',
          status: 'prepared',
          financial_posting_status: 'pending',
          total: 125,
        },
      ];
    }
    return [];
  };
  const customer = {
    customer_id: 'customer-1',
    full_name: 'Customer',
    credit_limit_usd: 100,
    payment_term_days: 14,
  };
  const snapshot = backend._customerAccountSnapshot_(customer);
  assert.equal(backend._isOrderFinanciallyPosted_(backend._all('Orders')[0]), true);
  assert.equal(backend._isOrderFinanciallyPosted_(backend._all('Orders')[1]), false);
  assert.equal(snapshot.balance, 75);
  assert.equal(snapshot.aging.overdue_1_30_usd, 75);
  assert.equal(backend._addPaymentTermDays_('2026-12-03T10:00:00.000Z', 14), '2026-12-17');
  assert.equal(
    backend._invoiceAging_('2026-12-04', 20, new Date('2026-12-03T12:00:00Z')).due_status,
    'not_due',
  );
});

test('credit limit uses current balance and requires manager override', () => {
  const backend = loadBackend({ role: 'manager' });
  backend._all = name => {
    if (name === 'Orders') {
      return [{
        order_id: 'posted-order',
        customer_id: 'customer-1',
        status: 'shipping',
        financial_posting_status: 'posted',
        total: 95,
      }];
    }
    return [];
  };
  const customer = { customer_id: 'customer-1', credit_limit_usd: 100 };
  assert.throws(
    () => backend._creditLimitOverride_(
      customer,
      20,
      { user_id: 'manager-1', role: 'manager' },
      '',
    ),
    error => error.code === 'CREDIT_LIMIT_EXCEEDED',
  );
  const override = backend._creditLimitOverride_(
    customer,
    20,
    { user_id: 'manager-1', role: 'manager' },
    'موافقة إدارية',
  );
  assert.equal(override.credit_override_by, 'manager-1');
  assert.equal(override.credit_override_reason, 'موافقة إدارية');
  assert.throws(
    () => backend._creditLimitOverride_(
      customer, 20, { user_id: 'a', role: 'accountant' }, 'موافقة إدارية',
    ),
    error => error.code === 'CREDIT_LIMIT_EXCEEDED',
  );
});

test('credit threshold handles boundaries, margins, disabled limits and credit balances', () => {
  const backend = loadBackend();
  backend._all = () => [];
  const customer = { customer_id: 'customer-1', credit_limit_usd: 500 };
  for (const [balance, allowed] of [[200, true], [470, true], [480, false], [500, false], [600, false], [-1, true]]) {
    const status = backend._creditLimitStatus_({ ...customer, opening_usd: balance });
    assert.equal(status.allowed, allowed, `balance ${balance}`);
    assert.equal(status.block_threshold, 475);
  }
  assert.equal(backend._creditLimitStatus_({ ...customer, opening_usd: 475 }).allowed, false);
  assert.equal(backend._creditLimitStatus_({ ...customer, opening_usd: 499, credit_margin_percent: 0 }).allowed, true);
  assert.equal(backend._creditLimitStatus_({ ...customer, opening_usd: 450, credit_margin_percent: 10 }).allowed, false);
  assert.equal(backend._creditLimitStatus_({ ...customer, opening_usd: 600, credit_limit_enabled: false }).allowed, true);
  assert.equal(backend._creditLimitStatus_({ ...customer, credit_limit_usd: 0, opening_usd: 1 }).allowed, true);
  assert.equal(backend._creditLimitStatus_({ ...customer, credit_limit_usd: 0, credit_limit_enabled: true, opening_usd: 0 }).allowed, false);
  assert.equal(backend._creditLimitStatus_({ ...customer, credit_limit_usd: 0, credit_limit_enabled: true, opening_usd: -1 }).allowed, true);
  assert.doesNotThrow(() => backend._creditLimitOverride_(
    { ...customer, opening_usd: 200 }, 200, { role: 'customer' }, '',
  ));
  assert.throws(() => backend._creditLimitOverride_(
    { ...customer, opening_usd: 200 }, 400, { role: 'customer' }, '',
  ), error => error.code === 'CREDIT_LIMIT_EXCEEDED');
  const reviewRequired = backend._creditLimitStatus_({
    ...customer, opening_usd: 0, opening_syp: 1,
  });
  assert.equal(reviewRequired.allowed, false);
  assert.equal(reviewRequired.needs_financial_review, true);
  const globalMarginBackend = loadBackend({ scriptProperties: { CREDIT_MARGIN_PERCENT: '10' } });
  globalMarginBackend._all = () => [];
  assert.equal(globalMarginBackend._creditLimitStatus_({ ...customer, opening_usd: 450 }).allowed, false);
});

test('credit check projects the new amount onto the current balance', () => {
  const backend = loadBackend();
  backend._all = () => [];
  const customer = { customer_id: 'customer-1', credit_limit_usd: 1000, opening_usd: 0 };
  const big = backend._creditLimitStatus_(customer, null, null, 50000);
  assert.equal(big.allowed, false);
  assert.equal(big.projected_balance, 50000);
  assert.throws(() => backend._creditLimitOverride_(customer, 50000, { role: 'customer' }, ''),
    error => error.code === 'CREDIT_LIMIT_EXCEEDED');
  assert.throws(() => backend._creditLimitOverride_(customer, 50000, { role: 'accountant' }, 'سبب كاف'),
    error => error.code === 'CREDIT_LIMIT_EXCEEDED');
  const override = backend._creditLimitOverride_(customer, 50000, { user_id: 'm1', role: 'manager' }, 'سبب كاف');
  assert.equal(override.credit_override_by, 'm1');
  assert.equal(backend._creditLimitStatus_(customer, null, null, 500).allowed, true);
  assert.throws(() => backend._creditLimitStatus_(customer, null, null, -5),
    error => error.code === 'INVALID_CREDIT_AMOUNT');
  assert.throws(() => backend._creditLimitStatus_(customer, null, null, NaN),
    error => error.code === 'INVALID_CREDIT_AMOUNT');
});

test('new order is rejected before writes and existing retry remains idempotent', () => {
  const backend = loadBackend();
  const user = { role: 'customer', customer_id: 'customer-1' };
  const customer = { customer_id: 'customer-1', credit_limit_usd: 500, opening_usd: 480 };
  let orders = [];
  backend._all = name => name === 'Customers' ? [customer] : name === 'Orders' ? orders : [];
  backend._add = () => { throw new Error('unexpected write'); };
  const request = { client_request_id: 'credit-order-1', items: [{ code: 'A' }] };
  assert.throws(() => backend._handleCreateOrder(request, user), error =>
    error.code === 'CREDIT_LIMIT_EXCEEDED' && error.details.current_balance === 480);
  orders = [{ order_id: 'O1', customer_id: 'customer-1', client_request_id: 'credit-order-1' }];
  const oldAll = backend._all;
  backend._all = name => name === 'Order_Items' ? [{ order_id: 'O1' }] : oldAll(name);
  assert.equal(backend._handleCreateOrder(request, user).is_duplicate, true);
});

test('customer edit APIs reject priced and later orders; request-id lookup is scoped', () => {
  const backend = loadBackend();
  const user = { role: 'customer', customer_id: 'customer-1' };
  const order = {
    order_id: 'order-1',
    order_number: 'ORD-260101-00001',
    customer_id: 'customer-1',
    status: 'priced',
    client_request_id: 'request-1',
  };
  backend._all = name => name === 'Orders' ? [order] : [];
  backend._requireOrderOwnership = () => {};
  backend._requireColumns_ = () => {};

  for (const status of [
    'priced',
    'customer_confirmed',
    'approved',
    'preparing',
    'prepared',
    'shipping',
    'delivered',
    'returned',
    'cancelled',
  ]) {
    order.status = status;
    assert.throws(() => backend._handleEditOrder({
      order_id: order.order_id,
      items: [{ code: 'A', quantity: 1, unit: 'piece' }],
    }, user), error => error.code === 'INVALID_STATE', status);
    assert.throws(() => backend._handleUpdateCustomerOrder({
      order_id: order.order_id,
      items: [],
    }, user), error => error.code === 'INVALID_STATE', status);
  }
  order.status = 'priced';
  assert.equal(
    JSON.stringify(backend._handleGetOrderByClientRequestId_({
      client_request_id: order.client_request_id,
    }, user)),
    JSON.stringify({
      found: true,
      order_id: order.order_id,
      order_number: order.order_number,
      status: order.status,
    }),
  );
  assert.equal(backend._handleGetOrderByClientRequestId_({
    client_request_id: 'missing',
  }, user).found, false);
});

test('order edits validate unit factors, preserve historical base price, and reject unauthorized prices', () => {
  const backend = loadBackend();
  backend._requireOrderOwnership = () => {};
  backend._sendNotificationToRoles = () => {};
  backend._add('Products', {
    code: 'P-UNIT',
    name: 'Unit product',
    unit_1: 'piece',
    unit_2: 'box',
    factor_2: 10,
    display_price: 100,
  });
  backend._add('Orders', {
    order_id: 'order-unit',
    order_number: 'ORD-UNIT',
    customer_id: 'customer-1',
    status: 'pending',
    currency: 'USD',
    updated_at: new Date().toISOString(),
    reservation_status: 'reserved',
  });
  backend._add('Order_Items', {
    item_id: 'item-unit',
    order_id: 'order-unit',
    code: 'P-UNIT',
    unit: 'piece',
    unit_factor: 1,
    base_price_snapshot: 100,
    unit_1: 'piece',
    unit_2: 'box',
    factor_2: 10,
    quantity_requested: 1,
    status: 'pending',
  });
  const user = {
    role: 'customer',
    user_id: 'user-1',
    customer_id: 'customer-1',
  };
  const update = unit => ({
    order_id: 'order-unit',
    items: [{
      item_id: 'item-unit',
      code: 'P-UNIT',
      unit,
      quantity: 1,
    }],
  });

  assert.throws(
    () => backend._handleEditOrder({
      ...update('piece'),
      items: [{ ...update('piece').items[0], price: 1 }],
    }, user),
    error => error.code === 'FORBIDDEN',
  );
  backend._updateByField('Products', 'code', 'P-UNIT', { display_price: 150 });
  assert.equal(backend._handleEditOrder(update('box'), user).success, true);
  let saved = backend._all('Order_Items')[0];
  assert.equal(saved.unit_factor, 10);
  assert.equal(saved.base_price_snapshot, 100);

  backend._handleEditOrder(update('piece'), user);
  const before = JSON.stringify(backend._all('Order_Items'));
  backend._updateByField('Products', 'code', 'P-UNIT', { factor_2: 'invalid' });
  assert.throws(
    () => backend._handleEditOrder(update('box'), user),
    error => error.code === 'INVALID_UNIT',
  );
  saved = backend._all('Order_Items')[0];
  assert.equal(JSON.stringify([saved]), before);
});

test('customer receipt allocations require owned invoices and stay within their balance', () => {
  const backend = loadBackend({
    role: 'admin',
    scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' },
  });
  backend._normalizeSalesPaymentLines_ = rawLines => rawLines.map(line => ({
    method: line.method,
    box: 'cash',
    currency: 'USD',
    amount: line.amount,
    equivalent_usd: line.amount,
  }));
  backend._roundSalesAmount_ = value => Number(Number(value).toFixed(2));
  backend._receiptInvoiceSummary_ = () => ({
    needs_financial_review: false,
    balance_due_usd: 20,
  });
  backend._add('Customers', {
    customer_id: 'customer-1',
    customer_name: 'Customer One',
    status: 'active',
  });
  backend._add('Sales_Invoices', {
    invoice_id: 'invoice-1',
    customer_id: 'customer-1',
    status: 'posted',
    currency: 'USD',
  });
  backend._add('Sales_Invoices', {
    invoice_id: 'invoice-other',
    customer_id: 'customer-other',
    status: 'posted',
    currency: 'USD',
  });
  const base = {
    client_request_id: 'receipt-request-123',
    customer_id: 'customer-1',
    received_lines: [{ method: 'cash_usd', amount: 100 }],
    confirm_customer_credit: true,
  };
  const user = { role: 'admin', user_id: 'user-1' };

  assert.throws(
    () => backend._handleCreateCustomerReceipt({
      ...base,
      allocations: [{ invoice_id: 'invoice-other', amount_usd: 10 }],
    }, user),
    error => error.code === 'INVALID_ALLOCATION',
  );
  assert.throws(
    () => backend._handleCreateCustomerReceipt({
      ...base,
      allocations: [{ invoice_id: 'invoice-1', amount_usd: 20.01 }],
    }, user),
    error => error.code === 'ALLOCATION_EXCEEDS_BALANCE',
  );
  for (const invalid of ['bad', 0, -1, '0.001']) {
    assert.throws(
      () => backend._handleCreateCustomerReceipt({
        ...base,
        allocations: [{ invoice_id: 'invoice-1', amount_usd: invalid }],
      }, user),
      error => ['INVALID_ALLOCATION', 'INVALID_FINANCIAL_AMOUNT'].includes(error.code),
    );
  }
  assert.throws(
    () => backend._handleCreateCustomerReceipt({
      ...base,
      received_lines: [{ method: 'cash_usd', amount: '0.10' }],
      allocations: [{ invoice_id: 'invoice-1', amount_usd: '0.11' }],
    }, user),
    error => error.code === 'ALLOCATION_EXCEEDS_RECEIPT',
  );
  assert.equal(backend._all('Payments').length, 0);
  assert.equal(backend._all('Sales_Invoice_Allocations').length, 0);
});

test('customer receipt uses exact currency units and detects changed duplicates', () => {
  const backend = loadBackend({
    role: 'admin',
    scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' },
  });
  backend._receiptInvoiceSummary_ = () => ({
    needs_financial_review: false,
    balance_due_usd: 1,
  });
  backend._cashBoxSnapshot_ = () => ({ balance: 0 });
  backend._writeAuditAfterUnlock_ = () => {};
  backend._add('Customers', { customer_id: 'customer-1', status: 'active' });
  backend._add('Sales_Invoices', {
    invoice_id: 'invoice-1', customer_id: 'customer-1',
    status: 'posted', currency: 'USD',
  });
  backend._writeSalesPayment_ = (line, input) => {
    const payment = {
      payment_id: backend.generateId('PAY', 1, true),
      receipt_id: input.receipt_id,
      customer_id: input.customer_id,
      box_type: line.box,
      currency: line.currency,
      amount: line.amount,
      invoice_equivalent: line.equivalent_usd,
      payment_method: line.method,
      reference: line.reference,
      note: line.note,
      client_request_id: input.client_request_id,
    };
    backend._add('Payments', payment);
    return payment;
  };
  const user = { role: 'admin', user_id: 'user-1' };
  const request = {
    client_request_id: 'receipt-exact-123',
    customer_id: 'customer-1',
    received_lines: [
      { method: 'cash_usd', amount: '0.10', reference: 'first', note: 'note' },
      { method: 'cash_usd', amount: '0.20' },
    ],
    allocations: [{ invoice_id: 'invoice-1', amount_usd: '0.30' }],
    confirm_customer_credit: false,
  };
  const send = payload => JSON.parse(backend.doPost({
    postData: { contents: JSON.stringify({
      action: 'customer_receipt_create', token: 'valid-token', ...payload,
    }) },
  }).content);
  const result = send(request);
  assert.equal(result.success, true);
  assert.equal(result.data.total_usd, 0.3);
  assert.equal(result.data.unapplied_credit_usd, 0);
  assert.deepEqual(
    Array.from(backend._all('Sales_Invoice_Allocations'), row => row.amount_usd),
    [0.1, 0.2],
  );
  const retry = send(request);
  assert.equal(retry.success, true);
  assert.equal(retry.data.duplicate, true);
  assert.equal(retry.data.receipt_id, result.data.receipt_id);
  assert.throws(
    () => backend._handleCreateCustomerReceipt({
      ...request,
      received_lines: [{ ...request.received_lines[0], note: 'changed' },
        request.received_lines[1]],
    }, user),
    error => error.code === 'IDEMPOTENCY_KEY_CONFLICT',
  );
  assert.equal(backend._all('Payments').length, 2);
  const manyLines = {
    ...request,
    client_request_id: 'receipt-twelve-123',
    received_lines: Array.from({ length: 12 }, () => ({
      method: 'cash_usd', amount: '0.01',
    })),
    allocations: [{ invoice_id: 'invoice-1', amount_usd: '0.12' }],
  };
  const many = backend._handleCreateCustomerReceipt(manyLines, user);
  assert.equal(backend._handleCreateCustomerReceipt(manyLines, user).receipt_id,
    many.receipt_id);
});

test('customer receipt enforces configured precision and exact exchange rounding', () => {
  const backend = loadBackend({
    role: 'admin',
    scriptProperties: { SALES_USD_DECIMALS: '4', SALES_SYP_DECIMALS: '0' },
  });
  assert.equal(backend._receiptConvertedUnits_(1, 0, '8', 4), 1250);
  assert.equal(backend._receiptConvertedUnits_(1, 0, '8', 2), 13);
  assert.throws(() => backend._receiptUnits_('0.00001', 4),
    error => error.code === 'INVALID_FINANCIAL_AMOUNT');
  assert.equal(backend._receiptUnits_('0.0001', 4), 1);
  const inv = { invoice_id: 'invoice-1', status: 'posted', net_total: '0.0101' };
  const sources = {
    Payments: [{
      order_id: 'invoice-1', currency: 'USD', amount: '0.0100',
      action_type: 'receive', client_request_id: 'initial',
    }],
    Sales_Invoice_Allocations: [],
  };
  const summary = backend._receiptInvoiceSummary_(inv, sources);
  assert.equal(summary.balance_due_usd, 0.0001);
  assert.equal(summary.financial_status, 'partial');
  assert.equal(summary.needs_financial_review, false);
  sources.Payments[0].action_type = 'unknown';
  assert.equal(backend._receiptInvoiceSummary_(inv, sources).needs_financial_review, true);
  backend._add('Customers', { customer_id: 'customer-1', status: 'active' });
  backend._add('Sales_Invoices', {
    invoice_id: 'invoice-1', customer_id: 'customer-1',
    status: 'posted', currency: 'USD',
  });
  backend._receiptInvoiceSummary_ = () => ({
    needs_financial_review: false, balance_due_usd: 2,
  });
  assert.throws(() => backend._handleCreateCustomerReceipt({
    client_request_id: 'receipt-credit-123',
    customer_id: 'customer-1',
    received_lines: [{ method: 'cash_usd', amount: '1.0001' }],
    allocations: [{ invoice_id: 'invoice-1', amount_usd: '1.0000' }],
    confirm_customer_credit: false,
  }, { role: 'admin', user_id: 'user-1' }),
  error => error.code === 'CUSTOMER_CREDIT_CONFIRMATION_REQUIRED');
});

test('explicit payment_source decides invoice payment classification over key text', () => {
  const backend = loadBackend({ scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' } });
  const inv = { invoice_id: 'invoice-1', status: 'posted', net_total: '10', net_received: '6' };
  const explicitInitial = { order_id: 'invoice-1', currency: 'USD', amount: '6', action_type: 'receive',
    payment_source: 'initial', client_request_id: 'key-0001:collect:trap' };
  const summary = backend._receiptInvoiceSummary_(inv, { Payments: [explicitInitial], Sales_Invoice_Allocations: [] });
  assert.equal(summary.balance_due_usd, 4);
});

test('legacy payment rows without payment_source fall back to the collect key marker', () => {
  const backend = loadBackend({ scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' } });
  const inv = { invoice_id: 'invoice-1', status: 'posted', net_total: '10', net_received: '6' };
  const legacyCollect = { order_id: 'invoice-1', currency: 'USD', amount: '1', action_type: 'receive',
    client_request_id: 'key-0001:collect:0' };
  const summary = backend._receiptInvoiceSummary_(inv, { Payments: [legacyCollect], Sales_Invoice_Allocations: [] });
  assert.equal(summary.balance_due_usd, 3);
});

test('payment writes reject an unknown payment_source before touching the sheet', () => {
  const backend = loadBackend();
  assert.throws(() => backend._writeSalesPayment_({}, { payment_source: 'collect-ish' }),
    error => error.code === 'INVALID_PAYMENT_SOURCE');
});

test('customer receipt reports incomplete payment rollback for manual review', () => {
  const backend = loadBackend({
    role: 'admin',
    scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' },
  });
  backend._add('Customers', { customer_id: 'customer-1', status: 'active' });
  backend._cashBoxSnapshot_ = () => ({ balance: 0 });
  backend._restoreBoxBalance_ = () => {};
  backend._updateBoxBalance = () => { throw new Error('box write failed'); };
  backend._deleteRowsByField_ = () => { throw new Error('delete failed'); };
  assert.throws(() => backend._handleCreateCustomerReceipt({
    client_request_id: 'receipt-rollback-123',
    customer_id: 'customer-1',
    received_lines: [{ method: 'cash_usd', amount: '1.00' }],
    allocations: [],
    confirm_customer_credit: true,
  }, { role: 'admin', user_id: 'user-1' }),
  error => error.code === 'RECEIPT_ROLLBACK_FAILED');
  assert.equal(backend._all('Payments').length, 1);
});

test('customer receipt updates its cash box using exact currency units', () => {
  const backend = loadBackend({
    role: 'admin',
    scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' },
  });
  backend._add('Customers', { customer_id: 'customer-1', status: 'active' });
  backend._add('Boxes_Balance', {
    box_id: 'box_cash_box_usd', box_name: 'cash_box',
    currency: 'USD', balance: 0.1,
  });
  const result = backend._handleCreateCustomerReceipt({
    client_request_id: 'receipt-box-exact-123',
    customer_id: 'customer-1',
    received_lines: [
      { method: 'cash_usd', amount: '0.10' },
      { method: 'cash_usd', amount: '0.20' },
    ],
    allocations: [],
    confirm_customer_credit: true,
  }, { role: 'admin', user_id: 'user-1' });
  assert.equal(result.total_usd, 0.3);
  assert.equal(backend._all('Boxes_Balance')[0].balance, 0.4);
  backend._updateByField('Boxes_Balance', 'box_id', 'box_cash_box_usd', {
    balance: 0.30000000000000004,
  });
  assert.throws(
    () => backend._updateBoxBalance('cash_box', 'USD', 0.1, 'receive', 2),
    error => error.code === 'CASH_BALANCE_REVIEW_REQUIRED',
  );
});

test('customer receipt binds the original SYP exchange rate and fails closed for legacy rates', () => {
  const backend = loadBackend({
    role: 'admin',
    scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' },
  });
  backend._currencySettings_ = () => ({ exchange_rate: 100 });
  backend._add('Customers', { customer_id: 'customer-1', status: 'active' });
  const user = { role: 'admin', user_id: 'user-1' };
  const request = {
    client_request_id: 'receipt-rate-test-123',
    customer_id: 'customer-1',
    received_lines: [{
      method: 'cash_syp', amount: 1000, equivalent_usd: 10, exchange_rate: '100.00',
    }],
    allocations: [],
    confirm_customer_credit: true,
  };
  const first = backend._handleCreateCustomerReceipt(request, user);
  assert.equal(first.success, true);
  const line = request.received_lines[0];
  assert.equal(backend._handleCreateCustomerReceipt({
    ...request, received_lines: [{ ...line, exchange_rate: '100' }],
  }, user).duplicate, true);
  assert.throws(() => backend._handleCreateCustomerReceipt({
    ...request, received_lines: [{ ...line, exchange_rate: '100.01' }],
  }, user), error => error.code === 'IDEMPOTENCY_KEY_CONFLICT');
  const payment = backend._all('Payments')[0];
  backend._updateByField('Payments', 'payment_id', payment.payment_id, {
    receipt_input_rate_json: '',
  });
  assert.throws(() => backend._handleCreateCustomerReceipt(request, user),
    error => error.code === 'RECEIPT_REQUIRES_RECONCILIATION');
  assert.equal(backend._all('Payments').length, 1);
});

test('customer receipt invoice listing returns exact balance contract through doPost', () => {
  const backend = loadBackend({
    role: 'admin',
    scriptProperties: { SALES_USD_DECIMALS: '4', SALES_SYP_DECIMALS: '0' },
  });
  backend._add('Customers', { customer_id: 'customer-1', full_name: 'Customer' });
  backend._add('Sales_Invoices', {
    invoice_id: 'invoice-precise', customer_id: 'customer-1',
    status: 'posted', currency: 'USD', net_total: '0.0101',
    invoice_date: '2026-01-01T00:00:00Z',
  });
  backend._add('Payments', {
    payment_id: 'payment-initial', order_id: 'invoice-precise',
    currency: 'USD', amount: '0.0100', action_type: 'receive',
    client_request_id: 'initial',
  });
  const result = JSON.parse(backend.doPost({
    postData: { contents: JSON.stringify({
      action: 'sales_invoice_list', token: 'valid-token',
      customer_id: 'customer-1', receipt_balances: true,
    }) },
  }).content);
  assert.equal(result.success, true);
  assert.equal(result.data.receipt_balances_version, 1);
  assert.equal(result.data.invoices[0].balance_due_usd, 0.0001);
  assert.equal(result.data.invoices[0].financial_status, 'partial');
});

test('credit settings are role restricted and audit old and new values', () => {
  const backend = loadBackend({ scriptProperties: { SALES_USD_DECIMALS: '2' } });
  const customer = { customer_id: 'customer-1', credit_limit_usd: 100,
    credit_limit_enabled: true, credit_margin_percent: 5 };
  const audit = [];
  backend._all = name => name === 'Customers' ? [{ ...customer }] : [];
  backend._requireColumns_ = () => {};
  backend._updateByField = (_sheet, _field, _id, updates) => {
    Object.assign(customer, updates);
    return true;
  };
  backend.generateId = () => 'AUD-1';
  backend._add = (sheet, row) => { if (sheet === 'Audit_Log') audit.push(row); };
  const request = { customer_id: 'customer-1', credit_limit_usd: 0,
    credit_limit_enabled: true, credit_margin_percent: 10 };
  assert.throws(() => backend._handleUpdateCustomer(request, { role: 'salesperson' }));
  backend._handleUpdateCustomer(request, { role: 'accountant', user_id: 'accountant-1' });
  assert.equal(customer.credit_limit_usd, 0);
  assert.equal(customer.credit_limit_enabled, true);
  const details = JSON.parse(audit[0].details);
  assert.deepEqual(details.credit_limit_usd, { before: 100, after: 0 });
  assert.deepEqual(details.credit_margin_percent, { before: 5, after: 10 });
  assert.equal(audit[0].user_id, 'accountant-1');
});

test('customer opening balance is set directly by admin or manager with a reason and audit', () => {
  const backend = loadBackend({ role: 'manager',
    scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' } });
  const customer = { customer_id: 'customer-1', opening_usd: 100, opening_syp: 0 };
  const audit = [];
  backend._all = name => name === 'Customers' ? [customer] : [];
  backend._requireColumns_ = () => {};
  backend._ensureFeatureSheets_ = () => {};
  backend._updateByField = (_sheet, _field, _id, updates) => {
    Object.assign(customer, updates);
    return true;
  };
  backend._add = (sheet, row) => { if (sheet === 'Audit_Log') audit.push(row); };
  const manager = { role: 'manager', user_id: 'm1' };
  assert.throws(() => backend._handleUpdateCustomer(
    { customer_id: 'customer-1', opening_usd: 250 }, manager,
  ), error => error.code === 'OPENING_REASON_REQUIRED');
  assert.throws(() => backend._handleUpdateCustomer(
    { customer_id: 'customer-1', opening_usd: 250, opening_reason: 'ab' }, manager,
  ), error => error.code === 'OPENING_REASON_REQUIRED');
  for (const bad of ['abc', true, 1e13]) {
    assert.throws(() => backend._handleUpdateCustomer(
      { customer_id: 'customer-1', opening_usd: bad, opening_reason: 'تصحيح الرصيد' },
      { role: 'admin', user_id: 'a1' },
    ), error => error.code === 'INVALID_OPENING_BALANCE', `value ${bad}`);
  }
  assert.equal(customer.opening_usd, 100);
  assert.equal(audit.length, 0);
  const result = backend._handleUpdateCustomer(
    { customer_id: 'customer-1', opening_usd: 250, opening_reason: 'تصحيح الرصيد' }, manager,
  );
  assert.equal(result.opening_change_pending, false);
  assert.equal(customer.opening_usd, 250);
  assert.equal(audit[0].action, 'UPDATE_CUSTOMER_OPENING_BALANCE');
  const details = JSON.parse(audit[0].details);
  assert.equal(details.before.opening_usd, 100);
  assert.equal(details.after.opening_usd, 250);
  assert.equal(details.reason, 'تصحيح الرصيد');
  backend._handleUpdateCustomer({ customer_id: 'customer-1', opening_usd: 250 }, manager);
  assert.equal(audit.length, 1);
});

test('SYP opening balance is converted to USD at the official rate and cleared', () => {
  const backend = loadBackend({ role: 'manager',
    scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' } });
  const customer = { customer_id: 'customer-1', opening_usd: 100, opening_syp: 20000 };
  backend._currencySettings_ = () => ({ exchange_rate: 10000 });
  backend._all = name => name === 'Customers' ? [customer] : [];
  backend._requireColumns_ = () => {};
  backend._updateByField = (_sheet, _field, _id, updates) => {
    Object.assign(customer, updates);
    return true;
  };
  backend._add = () => {};
  backend._handleUpdateCustomer(
    { customer_id: 'customer-1', opening_usd: 100, opening_reason: 'تحويل الليرة' },
    { role: 'manager', user_id: 'm1' },
  );
  assert.equal(customer.opening_usd, 102);
  assert.equal(customer.opening_syp, 0);
});

test('accountant opening balance change waits for manager approval and is stale-safe', () => {
  const backend = loadBackend({ role: 'accountant',
    scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' } });
  const customer = { customer_id: 'customer-1', full_name: 'old', opening_usd: 100, opening_syp: 0 };
  const requests = [];
  const audit = [];
  let seq = 0;
  backend.generateId = () => `ID-${++seq}`;
  backend._all = name => name === 'Customers' ? [customer]
    : name === 'Customer_Opening_Requests' ? requests : [];
  backend._requireColumns_ = () => {};
  backend._ensureFeatureSheets_ = () => {};
  backend._updateByField = (sheet, field, id, updates) => {
    const target = sheet === 'Customers' ? customer : requests.find(row => row[field] === id);
    if (!target) return false;
    Object.assign(target, updates);
    return true;
  };
  backend._add = (sheet, row) => {
    if (sheet === 'Audit_Log') audit.push(row);
    if (sheet === 'Customer_Opening_Requests') requests.push({ ...row });
  };
  const accountant = { role: 'accountant', user_id: 'acc-1' };
  const manager = { role: 'manager', user_id: 'm1' };

  const pending = backend._handleUpdateCustomer(
    { customer_id: 'customer-1', full_name: 'new', opening_usd: 5000, opening_reason: 'تسوية الرصيد' },
    accountant,
  );
  assert.equal(pending.opening_change_pending, true);
  assert.equal(customer.opening_usd, 100);
  assert.equal(customer.full_name, 'new');
  assert.equal(requests[0].status, 'pending');
  assert.equal(requests[0].opening_usd_after, 5000);
  assert.equal(audit[0].action, 'REQUEST_CUSTOMER_OPENING_BALANCE');
  assert.deepEqual(backend._handleListCustomerOpeningRequests(manager).requests.map(r => r.request_id),
    [pending.opening_request_id]);
  assert.throws(() => backend._handleDecideCustomerOpeningRequest(
    { request_id: pending.opening_request_id, decision: 'approve' }, accountant,
  ));

  customer.opening_usd = 300;
  assert.throws(() => backend._handleDecideCustomerOpeningRequest(
    { request_id: pending.opening_request_id, decision: 'approve' }, manager,
  ), error => error.code === 'OPENING_REQUEST_STALE');
  assert.equal(requests[0].status, 'pending');
  customer.opening_usd = 100;

  const approved = backend._handleDecideCustomerOpeningRequest(
    { request_id: pending.opening_request_id, decision: 'approve' }, manager,
  );
  assert.equal(approved.status, 'approved');
  assert.equal(customer.opening_usd, 5000);
  assert.equal(requests[0].status, 'approved');
  assert.equal(audit[audit.length - 1].action, 'APPROVE_CUSTOMER_OPENING_BALANCE');
  assert.throws(() => backend._handleDecideCustomerOpeningRequest(
    { request_id: pending.opening_request_id, decision: 'approve' }, manager,
  ), error => error.code === 'OPENING_REQUEST_NOT_PENDING');
});

test('opening balance requests block self approval and keep rejected changes unapplied', () => {
  const backend = loadBackend({ role: 'manager',
    scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' } });
  const customer = { customer_id: 'customer-1', opening_usd: 100, opening_syp: 0 };
  const requests = [{
    request_id: 'REQ-1', customer_id: 'customer-1', requested_by: 'm1', status: 'pending',
    opening_usd_before: 100, opening_syp_before: 0, opening_usd_after: 900, opening_syp_after: 0,
  }, {
    request_id: 'REQ-2', customer_id: 'customer-1', requested_by: 'acc-1', status: 'pending',
    opening_usd_before: 100, opening_syp_before: 0, opening_usd_after: 900, opening_syp_after: 0,
  }];
  backend._all = name => name === 'Customers' ? [customer]
    : name === 'Customer_Opening_Requests' ? requests : [];
  backend._requireColumns_ = () => {};
  backend._ensureFeatureSheets_ = () => {};
  backend._add = () => {};
  backend._updateByField = (sheet, field, id, updates) => {
    const target = sheet === 'Customers' ? customer : requests.find(row => row[field] === id);
    if (!target) return false;
    Object.assign(target, updates);
    return true;
  };
  assert.throws(() => backend._handleDecideCustomerOpeningRequest(
    { request_id: 'REQ-1', decision: 'approve' }, { role: 'manager', user_id: 'm1' },
  ), error => error.code === 'SELF_APPROVAL_FORBIDDEN');
  backend._handleDecideCustomerOpeningRequest(
    { request_id: 'REQ-2', decision: 'reject', decision_reason: 'غير مؤكد' },
    { role: 'admin', user_id: 'a1' },
  );
  assert.equal(requests[1].status, 'rejected');
  assert.equal(customer.opening_usd, 100);
});

test('shipping posts a pending order financially with its due date and override audit', () => {
  const backend = loadBackend({ role: 'manager' });
  const order = {
    order_id: 'order-pending',
    customer_id: 'customer-1',
    status: 'prepared',
    financial_posting_status: 'pending',
    total: 125,
    currency: 'USD',
  };
  const customer = {
    customer_id: 'customer-1',
    full_name: 'Customer',
    credit_limit_usd: 100,
    opening_usd: 100,
    payment_term_days: 14,
    status: 'active',
  };
  const auditRows = [];
  backend._all = name => {
    if (name === 'Orders') return [order];
    if (name === 'Customers') return [customer];
    return [];
  };
  backend._requireOrderOwnership = () => {};
  backend._requireColumns_ = () => {};
  backend._updateByField = (sheet, key, value, updates) => {
    Object.assign(order, updates);
    return true;
  };
  backend._add = (sheet, row) => auditRows.push({ sheet, row });
  backend._dispatchStatusNotifications = () => {};

  assert.throws(
    () => backend._handleUpdateOrderStatus(
      { order_id: order.order_id, status: 'shipping' },
      { user_id: 'manager-1', role: 'manager' },
    ),
    error => error.code === 'CREDIT_LIMIT_EXCEEDED',
  );
  assert.equal(order.financial_posting_status, 'pending');

  const result = backend._handleUpdateOrderStatus(
    {
      order_id: order.order_id,
      status: 'shipping',
      credit_override_reason: 'موافقة استثنائية',
    },
    { user_id: 'manager-1', role: 'manager' },
  );
  assert.equal(result.status, 'shipping');
  assert.equal(order.financial_posting_status, 'posted');
  assert.equal(order.payment_term_days, 14);
  assert.equal(
    order.due_date,
    backend._addPaymentTermDays_(order.financial_posted_at, 14),
  );
  assert.equal(order.credit_override_reason, 'موافقة استثنائية');
  assert.equal(
    auditRows.some(entry =>
      entry.sheet === 'Audit_Log' &&
      entry.row.action === 'POST_ORDER_FINANCIAL_AT_SHIPMENT',
    ),
    true,
  );
});

test('shipping status route posts pending order finances with the shipment', () => {
  const backend = loadBackend({ role: 'manager' });
  const order = {
    order_id: 'order-shipment-1',
    customer_id: 'customer-1',
    status: 'prepared',
    financial_posting_status: 'pending',
    total: 125,
    currency: 'USD',
  };
  const customer = {
    customer_id: 'customer-1',
    credit_limit_usd: 0,
    payment_term_days: 14,
  };
  const shipments = [
    ['shipment_id', 'order_id', 'status'],
    ['shipment-1', 'order-shipment-1', 'prepared'],
  ];
  const auditRows = [];
  backend._all = name => {
    if (name === 'Orders') return [order];
    if (name === 'Customers') return [customer];
    return [];
  };
  backend._requireColumns_ = () => {};
  backend.generateId = prefix => `${prefix}-test`;
  backend._updateByField = (sheet, key, value, updates) => {
    Object.assign(order, updates);
    return true;
  };
  backend._add = (sheet, row) => auditRows.push({ sheet, row });
  backend._dispatchStatusNotifications = () => {};
  backend._ss = () => ({
    getSheetByName: name => name === 'Shipments' ? {
      getDataRange: () => ({ getValues: () => shipments.map(row => [...row]) }),
      getRange: (row, column) => ({
        setValues: values => { shipments[row - 1][column - 1] = values[0][0]; },
      }),
    } : null,
  });

  const result = backend._handleUpdateShipmentStatus(
    { shipment_id: 'shipment-1', status: 'shipping' },
    { user_id: 'manager-1', role: 'manager' },
  );

  assert.equal(result.success, true);
  assert.equal(shipments[1][2], 'shipping');
  assert.equal(order.status, 'shipping');
  assert.equal(order.financial_posting_status, 'posted');
  assert.equal(order.payment_term_days, 14);
  assert.equal(
    order.due_date,
    backend._addPaymentTermDays_(order.financial_posted_at, 14),
  );
  assert.equal(
    auditRows.some(entry =>
      entry.row.action === 'POST_ORDER_FINANCIAL_AT_SHIPMENT',
    ),
    true,
  );
});

test('cash box snapshots reject missing, unknown or incomplete history', () => {
  const backend = loadBackend({ role: 'accountant' });
  backend.PropertiesService.getScriptProperties().setProperty('SALES_USD_DECIMALS', '2');
  const user = { user_id: 'accountant', role: 'accountant' };
  const boxes = [{ box_name: 'cash_box', currency: 'SYP', balance: 800 }];
  const payments = [
    { box_type: 'cash_box', currency: 'SYP', action_type: 'receive',
      amount: 1000, exchange_rate: 100 },
    { box_type: 'cash_box', currency: 'SYP', action_type: 'pay',
      amount: 200, exchange_rate: 100 },
  ];
  let locked = false;
  let lockCalls = 0;
  backend.LockService = { getScriptLock: () => ({
    tryLock: () => { assert.equal(locked, false); locked = true; lockCalls++; return true; },
    releaseLock: () => { assert.equal(locked, true); locked = false; },
  }) };
  backend._all = name => (name === 'Boxes_Balance' ? boxes : name === 'Payments' ? payments : []);
  let result = backend._handleGetBoxBalances({}, user);
  assert.equal(result.balances.cash_box_syp, 800);
  assert.equal(result.syp_equivalents.cash_box.usd, 8);
  assert.ok(result.snapshot_at);
  const lockCallsBeforeStatement = lockCalls;
  let statement = backend._handleCashBoxStatement({ box_name: 'cash_box', currency: 'SYP' }, user);
  assert.equal(lockCalls, lockCallsBeforeStatement, 'statement read must not take the script lock');
  assert.equal(statement.complete, true);
  assert.ok(statement.snapshot_at);
  payments[1].action_type = 'unexpected';
  result = backend._handleGetBoxBalances({}, user);
  assert.equal(result.syp_equivalents.cash_box.usd, null);
  assert.equal(result.syp_equivalents.cash_box.issue, 'unknown_action');
  statement = backend._handleCashBoxStatement({ box_name: 'cash_box', currency: 'SYP' }, user);
  assert.equal(statement.complete, false);
  assert.equal(statement.movements[1].action_type, 'unexpected');
  payments[1].action_type = 'pay';
  payments[1].exchange_rate = '';
  result = backend._handleGetBoxBalances({}, user);
  assert.equal(result.syp_equivalents.cash_box.issue, 'missing_equivalent');
  payments[1].exchange_rate = 100;
  boxes[0].balance = 900;
  result = backend._handleGetBoxBalances({}, user);
  assert.equal(result.syp_equivalents.cash_box.issue, 'incomplete_statement');
  assert.equal(result.syp_equivalents.cash_box.usd, null);
  assert.equal(backend._handleCashBoxStatement({ box_name: 'cash_box', currency: 'SYP' }, user).complete, false);
  assert.equal(locked, false);
});

test('cash receipts hold the script lock through their balance update', () => {
  const backend = loadBackend({ role: 'accountant', scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' } });
  let locked = false;
  let writes = 0;
  backend.LockService = { getScriptLock: () => ({
    tryLock: () => { assert.equal(locked, false); locked = true; return true; },
    releaseLock: () => { assert.equal(locked, true); locked = false; },
  }) };
  backend._all = name => {
    if (name === 'Boxes_Balance') {
      assert.equal(locked, true);
      return [{ box_name: 'cash_box', currency: 'USD', balance: 100 }];
    }
    return [];
  };
  backend.generateId = (prefix, count, alreadyLocked) => {
    assert.equal(locked, true);
    assert.equal(alreadyLocked, true);
    return 'PAY-1';
  };
  backend._add = (name) => {
    if (name === 'Payments') {
      assert.equal(locked, true);
      writes++;
    }
  };
  backend._updateBoxBalance = () => { assert.equal(locked, true); writes++; };
  backend.SpreadsheetApp.flush = () => assert.equal(locked, true);
  backend._sendNotificationToRoles = () => assert.equal(locked, false);
  const result = backend._handleRecordPayment({
    action_type: 'receive', customer_id: 'customer-1',
    client_request_id: 'receipt-lock-0001', amount: 10,
    box_type: 'cash_box', currency: 'USD', note: 'Cash receipt',
  }, { user_id: 'accountant', role: 'accountant' });
  assert.equal(result.success, true);
  assert.equal(writes, 2);
  assert.equal(locked, false);
});

test('opening balance rejects zero, invalid exchange rates and rounded-to-zero amounts', () => {
  const backend = loadBackend({ role: 'accountant' });
  backend.PropertiesService.getScriptProperties().setProperty('SALES_SYP_DECIMALS', '0');
  const user = { user_id: 'accountant', role: 'accountant' };
  const request = {
    box_name: 'cash_box', currency: 'SYP', amount: 100,
    reason: 'Opening balance', client_request_id: 'opening-request-123',
  };
  for (const invalid of [
    { amount: 0 },
    { amount: -1 },
    { exchange_rate: 0 },
    { exchange_rate: -5 },
    { exchange_rate: 'invalid' },
    { amount: 0.00000000001 },
  ]) {
    assert.throws(() => backend._handleCashBoxOpeningBalance({ ...request, ...invalid }, user),
      error => error.code === 'INVALID_OPENING_BALANCE');
  }
  assert.throws(() => backend._handleCashBoxOpeningBalance({
    ...request, currency: 'USD', exchange_rate: 100,
  }, user), error => error.code === 'INVALID_OPENING_BALANCE');
});

test('opening balance replays with the same payload and refuses a changed amount', () => {
  const backend = loadBackend({ role: 'accountant' });
  backend.PropertiesService.getScriptProperties().setProperty('SALES_USD_DECIMALS', '2');
  const user = { user_id: 'accountant', role: 'accountant' };
  const request = {
    box_name: 'cash_box', currency: 'USD', amount: 25,
    reason: 'Opening balance', client_request_id: 'opening-request-123',
  };
  const first = backend._handleCashBoxOpeningBalance(request, user);
  assert.equal(first.success, true);
  const replay = backend._handleCashBoxOpeningBalance(request, user);
  assert.equal(replay.duplicate, true);
  assert.equal(replay.payment_id, first.payment_id);
  assert.throws(() => backend._handleCashBoxOpeningBalance({
    ...request, amount: 30,
  }, user), error => error.code === 'REQUEST_ID_CONFLICT');
  assert.throws(() => backend._handleCashBoxOpeningBalance({
    ...request, amount: 25.001,
  }, user), error => error.code === 'REQUEST_ID_CONFLICT');
  assert.throws(() => backend._handleCashBoxOpeningBalance(request, {
    user_id: 'another-accountant', role: 'accountant',
  }), error => error.code === 'REQUEST_ID_CONFLICT');
  assert.equal(backend._all('Payments').length, 1);
  assert.equal(backend._all('Boxes_Balance')[0].balance, 25);
  backend._updateByField('Payments', 'payment_id', first.payment_id, {
    opening_input_amount_json: '',
  });
  assert.throws(() => backend._handleCashBoxOpeningBalance(request, user),
    error => error.code === 'CASH_OPENING_REQUIRES_RECONCILIATION');
});

test('opening balance audit fallback never treats partial or corrupt audit as saved', () => {
  const user = { user_id: 'accountant', role: 'accountant' };
  const request = {
    box_name: 'cash_box', currency: 'USD', amount: 25,
    reason: 'Opening balance', client_request_id: 'opening-request-123',
  };
  const setup = value => {
    const backend = loadBackend({
      role: 'accountant', scriptProperties: { SALES_USD_DECIMALS: '2' },
    });
    backend._add('Audit_Log', {
      user_id: user.user_id, action: 'OPEN_CASH_BOX',
      entity: 'Boxes_Balance', entity_id: 'cash_box:USD', details: value,
    });
    return backend;
  };
  const matching = JSON.stringify({
    client_request_id: request.client_request_id, amount: 25,
    currency: 'USD', reason: request.reason, exchange_rate: null,
  });
  let backend = setup(matching);
  assert.throws(() => backend._handleCashBoxOpeningBalance(request, user),
    error => error.code === 'CASH_OPENING_REQUIRES_RECONCILIATION');
  assert.equal(backend._all('Payments').length, 0);
  backend = loadBackend({
    role: 'accountant', scriptProperties: { SALES_USD_DECIMALS: '2' },
  });
  const originalAll = backend._all;
  backend._all = name => name === 'Audit_Log'
    ? [{ action: 'OPEN_CASH_BOX', user_id: user.user_id,
      entity_id: 'cash_box:USD', details: matching }]
    : originalAll(name);
  assert.throws(() => backend._handleCashBoxOpeningBalance(request, user),
    error => error.code === 'CASH_OPENING_REQUIRES_RECONCILIATION');
  backend = setup('{"client_request_id":"' + request.client_request_id);
  assert.throws(() => backend._handleCashBoxOpeningBalance(request, user),
    error => error.code === 'CASH_OPENING_REQUIRES_RECONCILIATION');
  assert.equal(backend._all('Payments').length, 0);
  backend = setup(JSON.stringify({
    client_request_id: request.client_request_id + '-different',
    amount: 25, currency: 'USD', reason: request.reason,
  }));
  assert.equal(backend._handleCashBoxOpeningBalance(request, user).success, true);
  assert.equal(backend._all('Payments').length, 1);
});

test('cash receipt rejects invalid input and pay before writing', () => {
  const backend = loadBackend({ role: 'accountant' });
  const user = { user_id: 'accountant', role: 'accountant' };
  const base = {
    action_type: 'receive', customer_id: 'customer-1',
    client_request_id: 'receipt-request-001', amount: 10,
    box_type: 'cash_box', currency: 'USD',
  };
  for (const invalid of [
    { action_type: 'unexpected' }, { box_type: 'unknown' },
    { currency: 'EUR' }, { amount: 'not-a-number' }, { amount: Infinity },
    { customer_id: '' }, { client_request_id: '' },
    { client_request_id: 'bad:request:0001' },
  ]) {
    assert.throws(() => backend._handleRecordPayment({ ...base, ...invalid }, user));
  }
  assert.throws(
    () => backend._handleRecordPayment({ ...base, action_type: 'pay' }, user),
    error => error.code === 'PAYMENT_VOUCHER_REQUIRED',
  );
  assert.equal(backend._all('Payments').length, 0);
  assert.equal(backend._all('Boxes_Balance').length, 0);
});

test('cash receipts replay by request id and refuse a different payload', () => {
  const backend = loadBackend({ role: 'accountant' });
  backend.PropertiesService.getScriptProperties().setProperty('SALES_USD_DECIMALS', '2');
  const user = { user_id: 'accountant', role: 'accountant' };
  const request = {
    action_type: 'receive', customer_id: 'customer-1',
    client_request_id: 'receipt-request-001', amount: 25,
    box_type: 'cash_box', currency: 'USD',
  };
  const first = backend._handleRecordPayment(request, user);
  const replay = backend._handleRecordPayment(request, user);
  assert.equal(replay.duplicate, true);
  assert.equal(replay.payment_id, first.payment_id);
  assert.throws(
    () => backend._handleRecordPayment({ ...request, amount: 30 }, user),
    error => error.code === 'IDEMPOTENCY_KEY_CONFLICT',
  );
  assert.equal(backend._all('Payments').length, 1);
  assert.equal(backend._all('Boxes_Balance')[0].balance, 25);
});

test('SYP cash receipts require a positive rate and store the USD equivalent', () => {
  const backend = loadBackend({ role: 'accountant' });
  const properties = backend.PropertiesService.getScriptProperties();
  properties.setProperty('SALES_USD_DECIMALS', '2');
  properties.setProperty('SALES_SYP_DECIMALS', '0');
  const user = { user_id: 'accountant', role: 'accountant' };
  const base = {
    action_type: 'receive', customer_id: 'customer-1',
    client_request_id: 'receipt-syp-0001', amount: 150000,
    box_type: 'cash_box', currency: 'SYP',
  };
  for (const invalid of [{ exchange_rate: undefined }, { exchange_rate: 0 }, { exchange_rate: 'abc' }]) {
    assert.throws(
      () => backend._handleRecordPayment({ ...base, ...invalid }, user),
      error => error.code === 'EXCHANGE_RATE_REQUIRED',
    );
  }
  assert.equal(backend._all('Payments').length, 0);
  backend._handleRecordPayment({ ...base, exchange_rate: 15000 }, user);
  const [payment] = backend._all('Payments');
  assert.equal(payment.currency, 'SYP');
  assert.equal(payment.invoice_equivalent, 10);
  assert.equal(payment.exchange_rate, 15000);
});

test('cash access follows role policy for all supported boxes and currencies', () => {
  for (const role of ['admin', 'manager', 'accountant']) {
    for (const box_name of ['cash_box', 'sham_cash']) {
      for (const currency of ['USD', 'SYP']) {
        const backend = loadBackend({
          role, scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' },
        });
        const user = { user_id: 'user-1', role };
        const body = {
          box_name, currency, amount: 25, reason: 'Opening balance',
          client_request_id: 'opening-policy-123',
        };
        assert.equal(backend._handleCashBoxOpeningBalance(body, user).success, true);
        assert.equal(backend._handleCashBoxStatement(body, user).balance, 25);
        assert.ok(backend._handleGetBoxBalances({}, user));
      }
    }
  }
  const backend = loadBackend({ role: 'warehouse' });
  const body = {
    box_name: 'cash_box', currency: 'USD', amount: 25,
    reason: 'Opening balance', client_request_id: 'opening-policy-123',
  };
  for (const role of ['warehouse', 'salesperson', 'customer']) {
    const user = { user_id: 'user-1', role };
    assert.throws(() => backend._handleCashBoxOpeningBalance(body, user), /الصلاحية/);
    assert.throws(() => backend._handleCashBoxStatement(body, user), /الصلاحية/);
    assert.throws(() => backend._handleGetBoxBalances({}, user), /الصلاحية/);
  }
  const admin = { user_id: 'user-1', role: 'admin' };
  assert.throws(() => backend._handleCashBoxOpeningBalance({
    ...body, box_name: 'other-box',
  }, admin), error => error.code === 'INVALID_OPENING_BALANCE');
  assert.throws(() => backend._handleCashBoxStatement({
    ...body, currency: 'EUR',
  }, admin), error => error.code === 'INVALID_CASH_BOX');
  assert.equal(backend._all('Payments').length, 0);
});

test('direct password changes require the same special character as the UI', () => {
  const backend = loadBackend({ mustChangePassword: 'yes' });
  backend._verifyPassword_ = () => false;
  backend._recordPasswordChangeAttempt_ = () => {};
  const send = password => JSON.parse(backend.doPost({
    postData: { contents: JSON.stringify({
      action: 'user_update', token: 'valid-token',
      old_password: 'old-password', new_password: password,
    }) },
  }).content);
  assert.equal(send('Alphabet123').error.code, 'WEAK_PASSWORD');
  assert.equal(send('Alphabet123!').error.code, 'INVALID_CREDENTIALS');
});

test('manager collection totals convert SYP receipts to USD equivalents', () => {
  const backend = loadBackend({ role: 'manager' });
  const properties = backend.PropertiesService.getScriptProperties();
  properties.setProperty('SALES_USD_DECIMALS', '2');
  backend._all = name => {
    if (name === 'Payments') {
      return [
        { customer_id: 'customer-1', amount: 1000, currency: 'SYP', exchange_rate: 100 },
        { customer_id: 'customer-1', amount: 50, currency: 'USD' },
      ];
    }
    if (name === 'Customers') {
      return [{ customer_id: 'customer-1', full_name: 'Customer', status: 'active' }];
    }
    return [];
  };
  assert.equal(backend._paymentEquivalentUsd_(backend._all('Payments')[0]), 10);
  const stats = backend._handleDashboardStats({}, { role: 'manager' }).stats;
  assert.equal(
    stats.find(item => item.title === 'صافي المقبوضات').value,
    '60.00 $',
  );
  assert.equal(
    backend._handleGetCustomers({}, { role: 'manager' }).customers[0].balance,
    -60,
  );
});

test('dashboard net receipts exclude opening box balances and payouts', () => {
  const backend = loadBackend({ role: 'manager' });
  backend.PropertiesService.getScriptProperties().setProperty('SALES_USD_DECIMALS', '2');
  backend._all = name => name === 'Payments'
    ? [
        { customer_id: 'customer-1', amount: 50, currency: 'USD', action_type: 'receive' },
        { customer_id: '', amount: 500, currency: 'USD', action_type: 'receive', payment_method: 'opening_balance' },
        { customer_id: 'customer-1', amount: 20, currency: 'USD', action_type: 'pay' },
      ]
    : [];
  const stats = backend._handleDashboardStats({}, { role: 'manager' }).stats;
  assert.equal(stats.find(item => item.title === 'صافي المقبوضات').value, '50.00 $');
});

test('payment voucher atomically records mixed-currency payments from multiple boxes', () => {
  const backend = loadBackend({ role: 'accountant' });
  backend._currencySettings_ = () => ({ exchange_rate: 1500 });
  const properties = backend.PropertiesService.getScriptProperties();
  properties.setProperty('SALES_USD_DECIMALS', '2');
  properties.setProperty('SALES_SYP_DECIMALS', '0');
  backend._add('Boxes_Balance', {
    box_id: 'box_cash_box_usd',
    box_name: 'cash_box',
    currency: 'USD',
    balance: 100,
  });
  backend._add('Boxes_Balance', {
    box_id: 'box_sham_cash_syp',
    box_name: 'sham_cash',
    currency: 'SYP',
    balance: 50000,
  });
  const request = {
    client_request_id: 'payment-voucher-request-001',
    payee: 'مورد البضاعة',
    reason: 'شراء بضاعة',
    payment_lines: [
      { method: 'cash_usd', amount: 25, reference: 'cash-1' },
      {
        method: 'sham_cash_syp',
        amount: 15000,
        equivalent_usd: 10,
        reference: 'sham-1',
      },
    ],
  };
  const user = { user_id: 'accountant-1', role: 'accountant' };
  const result = backend._handleCreatePaymentVoucher(request, user);
  assert.equal(result.success, true);
  assert.match(result.payment_voucher_id, /^PVO-/);
  assert.equal(result.total_usd, 35);
  const payments = backend._all('Payments');
  assert.equal(payments.length, 2);
  assert.ok(payments.every(payment =>
    payment.action_type === 'pay' &&
    payment.payment_voucher_id === result.payment_voucher_id &&
    payment.payee === 'مورد البضاعة' &&
    payment.note === 'شراء بضاعة'
  ));
  assert.equal(payments[1].exchange_rate, 1500);
  assert.equal(
    backend._all('Boxes_Balance').find(box => box.box_id === 'box_cash_box_usd').balance,
    75,
  );
  assert.equal(
    backend._all('Boxes_Balance').find(box => box.box_id === 'box_sham_cash_syp').balance,
    35000,
  );
  assert.equal(
    backend._all('Audit_Log').filter(row =>
      row.entity_id === result.payment_voucher_id &&
      row.action === 'CREATE_PAYMENT_VOUCHER'
    ).length,
    1,
  );
  const cashStatement = backend._handleCashBoxStatement(
    { box_name: 'cash_box', currency: 'USD' },
    user,
  );
  assert.equal(cashStatement.movements[0].payee, 'مورد البضاعة');
  assert.equal(
    cashStatement.movements[0].payment_voucher_id,
    result.payment_voucher_id,
  );

  const duplicate = backend._handleCreatePaymentVoucher(request, user);
  assert.equal(duplicate.duplicate, true);
  assert.equal(duplicate.payment_voucher_id, result.payment_voucher_id);
  assert.equal(backend._all('Payments').length, 2);
});

test('voucher status lookup is fresh and reversal request ids bind their payload', () => {
  const backend = loadBackend({ role: 'accountant' });
  backend._add('Payments', {
    payment_id: 'PAY-LOOKUP',
    amount: 10,
    currency: 'USD',
    box_type: 'cash_box',
    action_type: 'pay',
    payment_date: '2026-12-21',
    created_at: '2026-12-21T10:00:00.000Z',
  });

  const lookup = backend._handleGetVoucherById(
    { payment_id: 'PAY-LOOKUP' },
    { user_id: 'accountant-1', role: 'accountant' },
  );
  assert.equal(lookup.voucher.payment_id, 'PAY-LOOKUP');
  assert.equal(lookup.voucher.status, 'active');
  assert.equal(backend._handleGetVoucherById(
    { payment_id: 'missing' },
    { user_id: 'accountant-1', role: 'accountant' },
  ).voucher, null);

  backend._add('Payments', {
    payment_id: 'PAY-REVERSAL',
    amount: 10,
    currency: 'USD',
    action_type: 'pay',
    reversal_of: 'PAY-LOOKUP',
    note: 'سبب العكس',
    client_request_id: 'voucher-request-id-001',
  });
  assert.equal(
    backend._handleReversePayment({
      payment_id: 'PAY-LOOKUP',
      reason: 'سبب العكس',
      client_request_id: 'voucher-request-id-001',
    }, { user_id: 'accountant-1', role: 'accountant' }).duplicate,
    true,
  );
  assert.throws(
    () => backend._handleReversePayment({
      payment_id: 'PAY-OTHER',
      reason: 'سبب آخر',
      client_request_id: 'voucher-request-id-001',
    }, { user_id: 'accountant-1', role: 'accountant' }),
    error => error.code === 'IDEMPOTENCY_CONFLICT',
  );
});

test('payment vouchers require a USD equivalent for Syrian-pound lines and sufficient box balance', () => {
  const backend = loadBackend({ role: 'manager' });
  const properties = backend.PropertiesService.getScriptProperties();
  properties.setProperty('SALES_USD_DECIMALS', '2');
  properties.setProperty('SALES_SYP_DECIMALS', '0');
  const user = { user_id: 'manager-1', role: 'manager' };
  const base = {
    client_request_id: 'payment-voucher-request-002',
    payee: 'موظف',
    reason: 'راتب',
  };
  assert.throws(
    () => backend._handleCreatePaymentVoucher({
      ...base,
      payment_lines: [{ method: 'cash_syp', amount: 10000 }],
    }, user),
    error => error.code === 'EXCHANGE_RATE_REQUIRED',
  );
  backend._add('Boxes_Balance', {
    box_id: 'box_cash_box_usd',
    box_name: 'cash_box',
    currency: 'USD',
    balance: 5,
  });
  assert.throws(
    () => backend._handleCreatePaymentVoucher({
      ...base,
      payment_lines: [{ method: 'cash_usd', amount: 10 }],
    }, user),
    error => error.code === 'INSUFFICIENT_CASH_BOX_BALANCE',
  );
  assert.equal(backend._all('Payments').length, 0);
});

test('invoice template actions enforce authentication and reader/writer roles', () => {
  for (const role of ['admin', 'manager', 'accountant', 'salesperson', 'customer', 'warehouse']) {
    const f = invoiceTemplateFixture(role);
    assert.equal(f.call('invoice_template_get', {}, '').error.code, 'AUTH_REQUIRED');
    const read = f.call('invoice_template_get');
    assert.equal(read.ok, !['customer', 'warehouse'].includes(role), role);
    if (read.ok) {
      assert.equal(read.data.template.version, '1.0');
      assert.equal('logo_base64' in read.data.template, false);
      assert.equal('logo_file_id' in read.data.template, false);
    }
    const update = f.call('invoice_template_update', { template: f.template });
    assert.equal(update.ok, ['admin', 'manager', 'accountant'].includes(role), `${role}: ${JSON.stringify(update.error)}`);
    assert.equal(f.writes, update.ok ? 1 : 0);
    if (update.ok) assert.deepEqual([f.locks, f.releases], [1, 1]);
  }
});

test('invoice template validates all fields before writing and locks successful replacements', () => {
  const f = invoiceTemplateFixture();
  const invalid = [
    { version: '' }, { version: 'x'.repeat(41) }, { version: 'bad space' },
    { company_name: 'x'.repeat(201) }, { company_details: 'x'.repeat(2001) },
    { footer: '\u0000' }, { footer: 'x'.repeat(121) },
    { footer: 'line\nnext' }, { footer: 'line\rnext' }, { footer: 'a\tb' },
    { footer: 'a\u2028b' }, { footer: 'a\u2029b' },
    { company_name: 'line\nnext' }, { company_name: 'line\rnext' }, { company_name: 'a\tb' },
    { primary_color: '#123' }, { font_size: 7.99 },
    { font_size: '10' }, { margin: 50.1 }, { show_images: 'true' },
    { show_notes: 0 }, { columns: [...f.template.columns.slice(0, 7), 'total'] },
    { columns: [...f.template.columns.slice(0, 7), 'unknown'] },
    { column_widths: { ...f.template.column_widths, note: 0.39 } },
    { column_widths: { ...f.template.column_widths, note: 4.01 } },
    { column_widths: { ...f.template.column_widths, extra: 1 } },
    { logo_file_id: 'https://example.com' }, { unknown: 1 },
  ];
  for (const change of invalid) {
    const result = f.call('invoice_template_update', { template: { ...f.template, ...change } });
    assert.equal(result.error.code, 'INVALID_INVOICE_TEMPLATE', JSON.stringify(change));
    assert.equal(f.writes, 0);
  }
  const missing = { ...f.template };
  delete missing.footer;
  assert.equal(f.call('invoice_template_update', { template: missing }).error.code, 'INVALID_INVOICE_TEMPLATE');
  const before = JSON.stringify(f.rows);
  f.busy = true;
  assert.equal(f.call('invoice_template_update', { template: f.template }).error.code, 'BUSY');
  assert.equal(f.writes, 0);
  assert.equal(JSON.stringify(f.rows), before);
  f.busy = false;
  const replacement = {
    ...f.template, company_name: '=1+1', company_details: 'Address\nPhone\t123',
    footer: 'x'.repeat(120), font_size: 8, margin: 50,
  };
  assert.equal(f.call('invoice_template_update', { template: replacement }).ok, true);
  const saved = f.call('invoice_template_get').data.template;
  assert.equal(saved.company_name, '=1+1');
  assert.equal(saved.company_details, 'Address\nPhone\t123');
  assert.equal(saved.footer.length, 120);
  assert.equal(f.writes, 1);
  assert.equal(f.releases, 1);
});

test('invoice template enforces visible A4 column widths on get and update', () => {
  const f = invoiceTemplateFixture();
  const widths = { index: 0.42, image: 4, name: 1.416, quantity: 1.416,
    unit: 1.416, price: 1.416, total: 1.416, note: 4 };
  const boundary = { ...f.template, margin: 47.6378, column_widths: widths,
    show_images: false, show_notes: false };
  assert.equal(f.call('invoice_template_update', { template: boundary }).ok, true);
  assert.equal(f.call('invoice_template_get').ok, true);
  const original = JSON.stringify(f.rows);
  for (const change of [
    { column_widths: { ...widths, index: 0.4199 } },
    { margin: 47.6478 },
    { show_images: true },
    { show_notes: true },
  ]) {
    const result = f.call('invoice_template_update', { template: { ...boundary, ...change } });
    assert.equal(result.error.code, 'INVALID_INVOICE_TEMPLATE', JSON.stringify(change));
    assert.equal(JSON.stringify(f.rows), original);
    assert.equal(f.writes, 1);
  }
  f.rows.find(row => row[0] === 'show_notes')[1] = 'true';
  assert.equal(f.call('invoice_template_get').error.code, 'INVALID_INVOICE_TEMPLATE');
  f.rows.find(row => row[0] === 'show_notes')[1] = 'false';
  f.rows.find(row => row[0] === 'column_widths')[1] = JSON.stringify({ ...widths, index: 0.4199 });
  assert.equal(f.call('invoice_template_get').error.code, 'INVALID_INVOICE_TEMPLATE');
});

test('invoice template rejects missing sheets, corrupt rows and duplicate JSON keys', () => {
  const f = invoiceTemplateFixture();
  f.backend.SpreadsheetApp.openById = () => ({ getSheetByName: () => null });
  assert.throws(() => f.backend._handleInvoiceTemplateGet_({}, { role: 'admin' }),
    error => error.code === 'INVOICE_TEMPLATE_SHEET_MISSING');
  assert.throws(() => f.backend._handleInvoiceTemplateUpdate_({ template: f.template }, { role: 'admin' }),
    error => error.code === 'INVOICE_TEMPLATE_SHEET_MISSING');
  assert.equal(f.releases, 1);
  const cases = [
    rows => { rows[0][0] = 'bad'; },
    rows => { rows.push(['version', '2']); },
    rows => { rows.push(['unknown', 'x']); },
    rows => { rows.splice(1, 1); },
    rows => { rows.find(row => row[0] === 'show_images')[1] = 'yes'; },
    rows => { rows.find(row => row[0] === 'columns')[1] = '['; },
    rows => { rows.find(row => row[0] === 'font_size')[1] = 15; },
    rows => { rows.find(row => row[0] === 'margin')[1] = ''; },
    rows => { rows.find(row => row[0] === 'company_name')[1] = 'x'.repeat(201); },
    rows => { rows.find(row => row[0] === 'company_name')[1] = 'first\nsecond'; },
    rows => { rows.find(row => row[0] === 'company_name')[1] = 'first\tsecond'; },
    rows => { rows.find(row => row[0] === 'footer')[1] = 'x'.repeat(121); },
    rows => { rows.find(row => row[0] === 'footer')[1] = 'first\nsecond'; },
    rows => { rows.find(row => row[0] === 'footer')[1] = 'first\tsecond'; },
    rows => { rows.find(row => row[0] === 'column_widths')[1] =
      '{"index":1,"index":1,"image":1,"name":1,"quantity":1,"unit":1,"price":1,"total":1,"note":1}'; },
  ];
  for (const corrupt of cases) {
    const fixture = invoiceTemplateFixture();
    corrupt(fixture.rows);
    assert.equal(fixture.call('invoice_template_get').error.code, 'INVALID_INVOICE_TEMPLATE');
  }
  const g = invoiceTemplateFixture();
  const raw = JSON.stringify({ action: 'invoice_template_update', token: 'valid-token', template: g.template })
    .replace('"version":"1.0"', '"version":"1.0","version":"2"');
  const result = JSON.parse(g.backend.doPost({ postData: { contents: raw } }).content);
  assert.equal(result.error.code, 'INVALID_INVOICE_TEMPLATE');
  assert.equal(g.writes, 0);
  g.rows.push(['unknown', '']);
  const before = JSON.stringify(g.rows);
  assert.equal(g.call('invoice_template_update', { template: g.template }).error.code, 'INVALID_INVOICE_TEMPLATE');
  assert.equal(JSON.stringify(g.rows), before);
  assert.equal(g.releases, 1);
});

test('invoice template reads only private bounded PNG/JPEG logos before update', () => {
  const f = invoiceTemplateFixture();
  let bytes = [137, 80, 78, 71, 13, 10, 26, 10];
  let mime = 'image/png';
  let size = bytes.length;
  f.backend.DriveApp = { getFileById(id) {
    assert.equal(id, 'private_id');
    return { getSize: () => size, getBlob: () => ({
      getContentType: () => mime, getBytes: () => bytes,
    }) };
  } };
  const input = { ...f.template, logo_file_id: 'private_id' };
  const result = f.call('invoice_template_update', { template: input });
  assert.equal(result.data.template.logo_base64, Buffer.from(bytes).toString('base64'));
  assert.equal(f.call('invoice_template_get').data.template.logo_base64, result.data.template.logo_base64);
  size = 1024 * 1024 + 1;
  assert.equal(f.call('invoice_template_update', { template: input }).error.code, 'INVALID_INVOICE_TEMPLATE_LOGO');
  assert.equal(f.writes, 1);
  assert.equal(f.call('invoice_template_get').error.code, 'INVALID_INVOICE_TEMPLATE_LOGO');
  size = 3; bytes = [255, 216, 255]; mime = 'image/jpeg';
  assert.equal(f.call('invoice_template_get').ok, true);
  mime = 'image/png';
  assert.equal(f.call('invoice_template_get').error.code, 'INVALID_INVOICE_TEMPLATE_LOGO');
  f.backend.DriveApp.getFileById = () => { throw new Error('private'); };
  assert.equal(f.call('invoice_template_get').error.code, 'INVALID_INVOICE_TEMPLATE_LOGO');
  assert.equal(f.releases, 2);
});

test('invoice template creates an optional logo row and omission clears it', () => {
  const f = invoiceTemplateFixture();
  f.rows = f.rows.filter(row => row[0] !== 'logo_file_id');
  f.backend.DriveApp = { getFileById: () => ({
    getSize: () => 3,
    getBlob: () => ({ getContentType: () => 'image/jpeg', getBytes: () => [255, 216, 255] }),
  }) };
  assert.equal(f.call('invoice_template_update', {
    template: { ...f.template, logo_file_id: 'id' },
  }).ok, true);
  assert.equal(f.rows.find(row => row[0] === 'logo_file_id')[1], 'id');
  const withoutLogo = { ...f.template };
  delete withoutLogo.logo_file_id;
  assert.equal(f.call('invoice_template_update', { template: withoutLogo }).ok, true);
  assert.equal(f.rows.find(row => row[0] === 'logo_file_id')[1], '');
  assert.equal('logo_base64' in f.call('invoice_template_get').data.template, false);
});

test('password hashing matches PBKDF2-SHA256 for ASCII and Unicode inputs', () => {
  const backend = loadBackend();
  const hash = backend._passwordHash_('Temporary123', 'test-salt', 10000);
  assert.match(hash, /^pbkdf2-sha256\$10000\$[a-f0-9]{64}$/);
  const expected = crypto
    .pbkdf2Sync('Temporary123', 'test-salt', 10000, 32, 'sha256')
    .toString('hex');
  assert.equal(hash, `pbkdf2-sha256$10000$${expected}`);
  const defaultHash = backend._passwordHash_('Temporary123', 'test-salt');
  assert.match(defaultHash, /^pbkdf2-sha256\$120000\$[a-f0-9]{64}$/);
  assert.equal(
    defaultHash,
    `pbkdf2-sha256$120000$${crypto
      .pbkdf2Sync('Temporary123', 'test-salt', 120000, 32, 'sha256')
      .toString('hex')}`,
  );
  assert.equal(
    backend._verifyPassword_('Temporary123', {
      password_hash: hash,
      salt: 'test-salt',
    }),
    true,
  );
  assert.equal(
    backend._verifyPassword_('WrongPassword123', {
      password_hash: hash,
      salt: 'test-salt',
    }),
    false,
  );
  const unicodeHash = backend._passwordHash_('كلمة السر🔒', 'ملح', 10000);
  assert.equal(
    unicodeHash,
    `pbkdf2-sha256$10000$${crypto
      .pbkdf2Sync('كلمة السر🔒', 'ملح', 10000, 32, 'sha256')
      .toString('hex')}`,
  );
});

test('currency rate changes above 25% require explicit confirmation', () => {
  const backend = loadBackend();
  const tables = {
    App_Settings: [],
    Exchange_Rates: [{
      id: 'EXR-1',
      rate: 15000,
      base_pair: 'USD_SYP',
      effective_from: '2024-01-01T00:00:00.000Z',
    }],
    Audit_Log: [],
  };
  backend._all = name => tables[name] || [];
  backend._add = (name, row) => {
    if (!tables[name]) tables[name] = [];
    tables[name].push(row);
  };
  backend._updateByField = () => false;
  backend._ensureCurrencySchema_ = () => {};
  backend.generateId = prefix => `${prefix}-new`;
  const admin = { user_id: 'admin-1', username: 'admin', role: 'admin' };
  const body = {
    base_currency: 'SYP',
    exchange_rate: 19000,
    customer_display_currency: 'SYP',
    rounding: 1,
  };
  assert.throws(
    () => backend._handleCurrencySettingsUpdate_(body, admin),
    error => error.code === 'RATE_CHANGE_CONFIRMATION_REQUIRED',
  );
  assert.equal(tables.Exchange_Rates.length, 1);
  backend._handleCurrencySettingsUpdate_({ ...body, confirm_large_change: true }, admin);
  assert.equal(tables.Exchange_Rates.length, 2);
  assert.equal(tables.Exchange_Rates[1].rate, 19000);
});

test('sales settings take the SYP rate only from the official currency rate', () => {
  const source = fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8');
  assert.doesNotMatch(source, /SALES_RATE_SYP_PER_USD/);

  const backend = loadBackend({
    scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' },
  });
  backend._currencySettings_ = () => ({ exchange_rate: 14500 });
  backend._all = name =>
    name === 'Users' ? [{ user_id: 'user-1', cash_box_id: 'cash-box-1' }] : [];
  backend._add = () => {};
  const config = backend._handleSalesConfiguration({}, {
    user_id: 'user-1',
    role: 'salesperson',
  });
  assert.equal(config.rate_syp_per_usd, 14500);
  const updated = backend._handleUpdateSalesSettings({
    invoice_currency: 'USD',
    sham_cash_currency: 'USD',
    default_product_currency: 'USD',
    rate_syp_per_usd: '9999',
    usd_decimals: 2,
    syp_decimals: 0,
  }, { role: 'admin', user_id: 'admin-1' });
  assert.equal(updated.settings.rate_syp_per_usd, 14500);
});

test('sales settings normalize configured currency codes and reject managers', () => {
  const backend = loadBackend({
    scriptProperties: {
      SALES_INVOICE_CURRENCY: ' syp ',
      SHAM_CASH_CURRENCY: 'Usd',
      DEFAULT_PRODUCT_CURRENCY: 'usd',
      SALES_USD_DECIMALS: '2',
      SALES_SYP_DECIMALS: '0',
    },
  });
  backend._currencySettings_ = () => ({ exchange_rate: 14500 });
  const settings = backend._handleGetSalesSettings({}, { role: 'accountant' });
  assert.equal(settings.settings.invoice_currency, 'SYP');
  assert.equal(settings.settings.sham_cash_currency, 'USD');
  assert.equal(settings.settings.default_product_currency, 'USD');
  assert.equal(settings.settings.rate_syp_per_usd, 14500);
  assert.throws(
    () => backend._handleGetSalesSettings({}, { role: 'manager' }),
    error => error.message.includes('ليست لديك الصلاحية'),
  );
});

test('salesperson configuration exposes normalized values without admin access', () => {
  const backend = loadBackend({
    role: 'salesperson',
    scriptProperties: {
      SALES_INVOICE_CURRENCY: ' syp ',
      SHAM_CASH_CURRENCY: 'usd',
      DEFAULT_PRODUCT_CURRENCY: 'SYP',
      SALES_USD_DECIMALS: '2',
      SALES_SYP_DECIMALS: '0',
    },
  });
  backend._currencySettings_ = () => ({ exchange_rate: 14500 });
  backend._all = name =>
    name === 'Users'
      ? [{ user_id: 'user-1', cash_box_id: 'cash-box-1' }]
      : [];
  const config = backend._handleSalesConfiguration({}, {
    user_id: 'user-1',
    role: 'salesperson',
  });
  assert.equal(config.invoice_currency, 'SYP');
  assert.equal(config.sham_cash_currency, 'USD');
  assert.equal(config.default_product_currency, 'SYP');
  assert.equal('cash_box_configured' in config, false);
  assert.equal('settings' in config, false);
  assert.equal('SALES_INVOICE_CURRENCY' in config, false);
});

test('sales return edits are limited to pending returns and preserve financial totals', () => {
  const backend = loadBackend({
    role: 'accountant',
    scriptProperties: { SALES_USD_DECIMALS: '2' },
  });
  const header = {
    return_id: 'RET-1',
    source_type: 'sales_invoice',
    original_invoice_id: 'INV-1',
    original_order_id: '',
    status: 'pending_approval',
    reason: 'Damaged',
    note: '',
    currency: 'USD',
    subtotal: 20,
    discount_allocated: 2,
    net_total: 18,
    updated_at: 'before-edit',
  };
  const tables = {
    Sales_Returns: [header],
    Sales_Return_Items: [{
      return_item_id: 'RETITEM-1',
      return_id: 'RET-1',
      original_item_id: 'LINE-1',
      quantity: 2,
      gross_amount: 20,
      discount_allocated: 2,
      net_amount: 18,
      disposition: 'inspection',
      received_quantity: 0,
    }],
    Sales_Return_Allocations: [],
    Sales_Invoice_Audit: [],
  };
  const source = {
    source_type: 'sales_invoice',
    source_id: 'INV-1',
    invoice_id: 'INV-1',
    order_id: '',
    currency: 'USD',
    subtotal: 100,
    discount: 10,
    items: [{
      item_id: 'LINE-1',
      code: 'P-1',
      name_snapshot: 'Part',
      unit: 'piece',
      quantity: 10,
      unit_price: 10,
      line_total: 100,
    }],
  };
  let nextId = 0;
  const audit = [];
  backend.generateId = prefix => `${prefix}-generated-${++nextId}`;
  backend.LockService = {
    getScriptLock: () => ({ tryLock: () => true, releaseLock() {} }),
  };
  backend._salesReturnRequireSchema_ = () => {};
  backend._salesReturnSource_ = () => source;
  backend._all = name => tables[name] || [];
  backend._updateByField = (name, field, value, updates) => {
    const row = tables[name].find(item => String(item[field]) === String(value));
    if (!row) return false;
    Object.assign(row, updates);
    return true;
  };
  backend._deleteRowsByField_ = (name, field, value) => {
    tables[name] = tables[name].filter(
      row => String(row[field]) !== String(value),
    );
  };
  backend._add = (name, row) => tables[name].push(row);
  backend._salesReturnAppendAudit_ = (...args) => {
    audit.push({ action: args[3], after: args[5], audit_id: args[7] });
  };

  const result = backend._handleUpdateSalesReturn_({
    return_id: 'RET-1',
    expected_updated_at: 'before-edit',
    reason: 'Updated reason',
    note: 'Updated note',
    items: [{
      original_item_id: 'LINE-1',
      quantity: 3,
      disposition: 'restock',
    }],
  }, { user_id: 'accountant-1', role: 'accountant' });

  assert.equal(result.success, true);
  assert.equal(tables.Sales_Returns[0].status, 'pending_approval');
  assert.equal(tables.Sales_Returns[0].reason, 'Updated reason');
  assert.equal(tables.Sales_Returns[0].subtotal, 30);
  assert.equal(tables.Sales_Returns[0].discount_allocated, 3);
  assert.equal(tables.Sales_Returns[0].net_total, 27);
  assert.equal(tables.Sales_Return_Items.length, 1);
  assert.equal(tables.Sales_Return_Items[0].quantity, 3);
  assert.equal(tables.Sales_Return_Items[0].net_amount, 27);
  assert.equal(tables.Sales_Return_Items[0].disposition, 'restock');
  assert.equal(audit[0].action, 'return_updated');

  for (const role of ['admin', 'manager']) {
    const authorized = backend._handleUpdateSalesReturn_({
      return_id: 'RET-1',
      expected_updated_at: tables.Sales_Returns[0].updated_at,
      reason: `Updated by ${role}`,
      items: [{
        original_item_id: 'LINE-1',
        quantity: 3,
        disposition: 'inspection',
      }],
    }, { user_id: `${role}-1`, role });
    assert.equal(authorized.success, true, role);
  }

  assert.throws(
    () => backend._handleUpdateSalesReturn_({
      return_id: 'RET-1',
      expected_updated_at: 'before-edit',
      reason: 'Duplicate stale edit',
      items: [{ original_item_id: 'LINE-1', quantity: 4 }],
    }, { user_id: 'accountant-1', role: 'accountant' }),
    error => error.code === 'SALES_RETURN_CONFLICT',
  );
  assert.throws(
    () => backend._handleUpdateSalesReturn_({
      return_id: 'RET-1',
      expected_updated_at: tables.Sales_Returns[0].updated_at,
      reason: 'Unauthorized',
      items: [{ original_item_id: 'LINE-1', quantity: 4 }],
    }, { user_id: 'salesperson-1', role: 'salesperson' }),
    error => error.message.includes('ليست لديك الصلاحية'),
  );

  tables.Sales_Return_Allocations.push({ return_id: 'RET-1' });
  assert.throws(
    () => backend._handleUpdateSalesReturn_({
      return_id: 'RET-1',
      expected_updated_at: tables.Sales_Returns[0].updated_at,
      reason: 'Edit after settlement',
      items: [{ original_item_id: 'LINE-1', quantity: 4 }],
    }, { user_id: 'accountant-1', role: 'accountant' }),
    error => error.code === 'SALES_RETURN_HAS_SETTLEMENT',
  );
  tables.Sales_Return_Allocations.length = 0;
  tables.Sales_Return_Items[0].received_quantity = 1;
  assert.throws(
    () => backend._handleUpdateSalesReturn_({
      return_id: 'RET-1',
      expected_updated_at: tables.Sales_Returns[0].updated_at,
      reason: 'Edit after receipt',
      items: [{ original_item_id: 'LINE-1', quantity: 4 }],
    }, { user_id: 'accountant-1', role: 'accountant' }),
    error => error.code === 'SALES_RETURN_HAS_RECEIPTS',
  );
  tables.Sales_Return_Items[0].received_quantity = 0;

  tables.Sales_Returns[0].status = 'settled';
  const savedQuantity = tables.Sales_Return_Items[0].quantity;
  assert.throws(
    () => backend._handleUpdateSalesReturn_({
      return_id: 'RET-1',
      expected_updated_at: tables.Sales_Returns[0].updated_at,
      reason: 'Late edit',
      items: [{ original_item_id: 'LINE-1', quantity: 4 }],
    }, { user_id: 'accountant-1', role: 'accountant' }),
    error => error.code === 'SALES_RETURN_NOT_EDITABLE',
  );
  assert.equal(tables.Sales_Return_Items[0].quantity, savedQuantity);
});

test('all invoice creators can load the shared sales invoice configuration', () => {
  const backend = loadBackend({
    scriptProperties: {
      SALES_INVOICE_CURRENCY: 'USD',
      SHAM_CASH_CURRENCY: 'USD',
      DEFAULT_PRODUCT_CURRENCY: 'USD',
      SALES_USD_DECIMALS: '2',
      SALES_SYP_DECIMALS: '0',
    },
  });
  backend._currencySettings_ = () => ({ exchange_rate: 15000 });
  for (const role of ['admin', 'manager', 'accountant', 'salesperson']) {
    const config = backend._handleSalesConfiguration({}, {
      user_id: `${role}-1`,
      role,
    });
    assert.equal(config.invoice_currency, 'USD');
    assert.equal(config.rate_syp_per_usd, 15000);
  }
  assert.throws(
    () => backend._handleSalesConfiguration({}, {
      user_id: 'customer-1',
      role: 'customer',
    }),
    error => error.message.includes('ليست لديك الصلاحية'),
  );
});

test('salespeople see central stock instead of legacy allocated balances', () => {
  const backend = loadBackend({ role: 'salesperson' });
  backend._all = name => {
    if (name === 'Products') {
      return [{
        code: 'P-1',
        name: 'Part',
        quantity: 12,
        display_price: 5,
        currency: 'USD',
        unit_1: 'piece',
      }];
    }
    if (name === 'New_Products' || name === 'Product_Images') return [];
    if (name === 'Sales_Stock') {
      throw new Error('Legacy allocated stock must not be read for new sales');
    }
    return [];
  };

  const result = backend._handleProducts({}, { role: 'salesperson' });
  assert.equal(result.products[0].quantity, 12);
  assert.equal(result.products[0].stock, 12);
});

test('voiding a legacy invoice restores its seller stock without touching central stock', () => {
  const backend = loadBackend({
    role: 'salesperson',
    scriptProperties: {
      SALES_INVOICE_CURRENCY: 'USD',
      SALES_USD_DECIMALS: '2',
      SALES_SYP_DECIMALS: '0',
    },
  });
  const tables = {
    Users: [{
      user_id: 'admin-1',
      role: 'admin',
      status: 'active',
    }, {
      user_id: 'legacy-seller',
      role: 'salesperson',
      status: 'active',
      cash_box_id: 'cash-1',
      sales_stock_id: 'legacy-stock',
    }],
    Products: [{
      code: 'P-1',
      name: 'Part',
      quantity: -1,
      currency: 'USD',
      unit_1: 'piece',
    }],
    Sales_Invoices: [{
      invoice_id: 'SI-LEGACY',
      seller_id: 'legacy-seller',
      status: 'posted',
      stock_source: '',
      payment_currency: 'USD',
      cash_box_id: 'cash-1',
      net_received: 0,
      currency: 'USD',
      net_total: 0,
      revision: 1,
    }],
    Sales_Invoice_Items: [{
      item_id: 'SII-LEGACY',
      invoice_id: 'SI-LEGACY',
      code: 'P-1',
      quantity: 3,
    }],
    Sales_Invoice_Audit: [],
    Inventory_Movements: [],
    Payments: [],
    Sales_Stock: [{
      user_id: 'legacy-stock',
      code: 'P-1',
      quantity: 4,
    }],
    Boxes_Balance: [],
  };
  backend._all = name => tables[name] || [];
  backend._requireColumns_ = () => {};
  backend._setProductStockQuantity_ = (code, quantity) => {
    const product = tables.Products.find(row => row.code === code);
    if (!product) throw new Error('product missing');
    product.quantity = quantity;
  };
  backend._setSalesStockQuantity_ = (userId, code, quantity) => {
    const stock = tables.Sales_Stock.find(
      row => row.user_id === userId && row.code === code,
    );
    if (!stock) throw new Error('legacy stock missing');
    stock.quantity = quantity;
  };
  backend._add = (name, value) => {
    tables[name].push(value);
  };
  backend._updateBoxBalance = () => {};
  backend._restoreBoxBalance_ = () => {};
  backend._updateByField = (name, field, value, updates) => {
    const row = tables[name].find(item => String(item[field]) === String(value));
    if (!row) return false;
    Object.assign(row, updates);
    return true;
  };
  backend._deleteRowsByField_ = (name, field, value) => {
    tables[name] = tables[name].filter(
      row => String(row[field]) !== String(value),
    );
  };
  backend._handleVoidSalesInvoice(
    { invoice_id: 'SI-LEGACY', reason: 'عكس فاتورة تاريخية' },
    { user_id: 'admin-1', role: 'admin' },
  );
  assert.equal(tables.Sales_Stock[0].quantity, 7);
  assert.equal(tables.Products[0].quantity, -1);
});

test('missing sales currency configuration defaults to USD', () => {
  const missingCurrency = loadBackend();
  missingCurrency._all = () => [];
  missingCurrency._currencySettings_ = () => ({ exchange_rate: 15000 });
  const missingConfig = missingCurrency._handleSalesConfiguration({}, {
    user_id: 'user-1',
    role: 'salesperson',
  });

  assert.equal(missingConfig.invoice_currency, 'USD');
});

test('sales invoice schema includes the stock source migration column', () => {
  const source = fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8');
  assert.match(source, /Sales_Invoices:\s*\[[^\]]*'stock_source'/);
  assert.match(source, /Sales_Invoices:\s*\[[^\]]*'invoice_number'/);
  assert.match(source, /Sales_Invoices:\s*\[[^\]]*'created_by_role'/);
});

test('sales settings update Script Properties only after full validation', () => {
  const backend = loadBackend();
  backend._currencySettings_ = () => ({ exchange_rate: 14500 });
  const changes = [];
  backend._add = (sheet, record) => changes.push({ sheet, record });
  assert.throws(
    () => backend._handleUpdateSalesSettings(
      {
        invoice_currency: 'SYP',
        sham_cash_currency: 'USD',
        default_product_currency: 'USD',
        usd_decimals: 2,
        syp_decimals: 0,
      },
      { role: 'admin', user_id: 'admin-1' },
    ),
    error => error.code === 'INVALID_SALES_SETTINGS',
  );
  const result = backend._handleUpdateSalesSettings(
    {
      invoice_currency: ' usd ',
      sham_cash_currency: 'usd',
      default_product_currency: 'USD',
      usd_decimals: 2,
      syp_decimals: 0,
    },
    { role: 'admin', user_id: 'admin-1' },
  );
  assert.equal(result.settings.invoice_currency, 'USD');
  assert.equal(result.settings.rate_syp_per_usd, 14500);
  assert.equal(changes[0].sheet, 'Audit_Log');
  assert.throws(
    () => backend._handleUpdateSalesSettings(
      { invoice_currency: 'EUR' },
      { role: 'admin', user_id: 'admin-1' },
    ),
    error => error.code === 'INVALID_SALES_SETTINGS',
  );
});

test('sales settings reject stale changes and unauthorized roles', () => {
  const backend = loadBackend({ scriptProperties: {
    SALES_INVOICE_CURRENCY: 'USD',
    SHAM_CASH_CURRENCY: 'USD',
    DEFAULT_PRODUCT_CURRENCY: 'USD',
    SALES_USD_DECIMALS: '2',
    SALES_SYP_DECIMALS: '0',
  } });
  backend._currencySettings_ = () => ({ exchange_rate: 14500 });
  backend._add = () => {};
  const snapshot = backend._handleGetSalesSettings({}, { role: 'admin' }).settings;
  const values = {
    invoice_currency: 'USD',
    sham_cash_currency: 'USD',
    default_product_currency: 'USD',
    usd_decimals: 2,
    syp_decimals: 0,
    expected_settings: snapshot,
  };
  backend._handleUpdateSalesSettings(
    { ...values, sham_cash_currency: 'SYP' },
    { role: 'accountant', user_id: 'a' },
  );
  assert.throws(
    () => backend._handleUpdateSalesSettings(values, { role: 'admin', user_id: 'b' }),
    error => error.code === 'SALES_SETTINGS_CONFLICT',
  );
  assert.equal(backend._getSalesSettings_().sham_cash_currency, 'SYP');
  assert.throws(
    () => backend._handleUpdateSalesSettings(values, { role: 'customer' }),
    error => error.message.includes('ليست لديك الصلاحية'),
  );
});

test('updating sales settings does not rewrite saved invoice snapshots', () => {
  const backend = loadBackend({ scriptProperties: {
    SALES_INVOICE_CURRENCY: 'USD',
    SHAM_CASH_CURRENCY: 'USD',
    DEFAULT_PRODUCT_CURRENCY: 'USD',
    SALES_USD_DECIMALS: '2',
    SALES_SYP_DECIMALS: '0',
  } });
  backend._currencySettings_ = () => ({ exchange_rate: 14500 });
  const historicalInvoice = {
    invoice_id: 'SI-HISTORICAL',
    currency: 'USD',
    subtotal: 12.34,
    net_total: 11.34,
    rate_syp_per_usd: 14500,
    exchange_rate_used: 14500,
  };
  const before = { ...historicalInvoice };
  backend._all = name => name === 'Sales_Invoices' ? [historicalInvoice] : [];
  backend._add = () => {};

  backend._handleUpdateSalesSettings({
    invoice_currency: 'USD',
    sham_cash_currency: 'SYP',
    default_product_currency: 'USD',
    usd_decimals: 3,
    syp_decimals: 1,
  }, { role: 'admin', user_id: 'admin-1' });

  assert.deepEqual(historicalInvoice, before);
});

test('legacy sales role names normalize to the salesperson permission role', () => {
  const backend = loadBackend();
  assert.equal(backend._normalizeRole('user'), '');
  assert.equal(backend._normalizeRole('مندوب مبيعات'), 'salesperson');
  assert.equal(backend._normalizeRole('unknown'), '');
});

test('branch manager cannot manage accounts; admin and accountant can', () => {
  const backend = loadBackend();
  assert.throws(
    () => backend._handleListUsers({}, { role: 'manager' }),
    error => error.message.includes('ليست لديك الصلاحية'),
  );
  assert.doesNotThrow(() =>
    backend._handleListUsers({}, { role: 'accountant' }),
  );
  assert.doesNotThrow(() => backend._handleListUsers({}, { role: 'admin' }));
});

test('only admin and accountant can void a posted sales invoice', () => {
  const backend = loadBackend();
  for (const role of ['manager', 'warehouse', 'salesperson', 'customer']) {
    assert.throws(
      () => backend._handleVoidSalesInvoice(
        { invoice_id: 'SI-1', reason: 'duplicate' },
        { role },
      ),
      error => error.message.includes('ليست لديك الصلاحية'),
    );
  }
});

test('branch manager can read sales invoice financial summaries', () => {
  const backend = loadBackend();
  const summary = backend._handleSalesSummary({}, { role: 'manager' });
  assert.equal(summary.invoices_count, 0);
});

test('full invoice settlement infers one valid historical SYP rate', () => {
  const backend = loadBackend({
    scriptProperties: {
      SALES_USD_DECIMALS: '2',
      SALES_SYP_DECIMALS: '0',
    },
  });
  backend._currencySettings_ = () => ({ exchange_rate: 15000 });
  const received = backend._normalizeSalesPaymentLines_([
    { method: 'cash_usd', amount: 40 },
    { method: 'cash_syp', amount: 900000 },
  ], { label: 'الاستلام' });
  const settlement = backend._completeSalesPaymentRates_(received, [], {
    settle_full: true,
    net_total: 100,
  });
  assert.equal(received[1].exchange_rate, 15000);
  assert.equal(received[1].equivalent_usd, 60);
  assert.equal(settlement.net_paid_usd, 100);
});

test('full settlement infers SYP refund from the remaining dollar difference', () => {
  const backend = loadBackend({
    scriptProperties: {
      SALES_USD_DECIMALS: '2',
      SALES_SYP_DECIMALS: '0',
    },
  });
  backend._currencySettings_ = () => ({ exchange_rate: 15000 });
  const received = backend._normalizeSalesPaymentLines_([
    { method: 'cash_usd', amount: 100 },
  ], { label: 'الاستلام' });
  const refunded = backend._normalizeSalesPaymentLines_([
    { method: 'sham_cash_usd', amount: 10 },
    { method: 'cash_syp', amount: 300000 },
  ], { label: 'الباقي المعاد' });
  const settlement = backend._completeSalesPaymentRates_(received, refunded, {
    settle_full: true,
    net_total: 70,
  });
  assert.equal(refunded[1].exchange_rate, 15000);
  assert.equal(refunded[1].equivalent_usd, 20);
  assert.equal(settlement.net_paid_usd, 70);
});

test('SYP payment rates far from the official rate need a manager override', () => {
  const backend = loadBackend({
    scriptProperties: {
      SALES_USD_DECIMALS: '2',
      SALES_SYP_DECIMALS: '0',
    },
  });
  backend._currencySettings_ = () => ({ exchange_rate: 15000 });
  const line = { method: 'cash_syp', amount: 150000, exchange_rate: 5000 };
  const cases = [
    { options: { label: 'الدفع' }, code: 'EXCHANGE_RATE_DEVIATION' },
    {
      options: { label: 'الدفع', user: { role: 'accountant' }, rate_override_reason: 'سعر السوق' },
      code: 'EXCHANGE_RATE_DEVIATION',
    },
    {
      options: { label: 'الدفع', user: { role: 'manager' }, rate_override_reason: 'ab' },
      code: 'EXCHANGE_RATE_DEVIATION',
    },
  ];
  cases.forEach(({ options, code }) => {
    assert.throws(
      () => backend._normalizeSalesPaymentLines_([line], options),
      error => error.code === code,
    );
  });
  const approved = backend._normalizeSalesPaymentLines_([line], {
    label: 'الدفع',
    user: { role: 'manager' },
    rate_override_reason: 'سعر السوق اليوم',
  });
  assert.equal(approved[0].exchange_rate, 5000);
});

test('inferred full-settlement SYP rate is checked against the official rate', () => {
  const backend = loadBackend({
    scriptProperties: {
      SALES_USD_DECIMALS: '2',
      SALES_SYP_DECIMALS: '0',
    },
  });
  backend._currencySettings_ = () => ({ exchange_rate: 15000 });
  const received = backend._normalizeSalesPaymentLines_([
    { method: 'cash_syp', amount: 50000 },
  ], { label: 'الاستلام' });
  assert.throws(
    () => backend._completeSalesPaymentRates_(received, [], {
      settle_full: true,
      net_total: 100,
      user: { role: 'accountant' },
    }),
    error => error.code === 'EXCHANGE_RATE_DEVIATION',
  );
});

test('invoice collection is idempotent and restricted to the salesperson owner', () => {
  const backend = loadBackend({
    scriptProperties: {
      SALES_USD_DECIMALS: '2',
      SALES_SYP_DECIMALS: '0',
    },
  });
  backend._currencySettings_ = () => ({ exchange_rate: 15000 });
  const tables = {
    Sales_Invoices: [{
      invoice_id: 'SI-1',
      customer_id: 'customer-1',
      seller_id: 'seller-1',
      status: 'posted',
      currency: 'USD',
      net_total: 100,
      revision: 1,
      total_received_usd: 0,
      total_refunded_usd: 0,
    }],
    Sales_Invoice_Allocations: [],
    Payments: [],
    Customers: [{
      customer_id: 'customer-1',
      full_name: 'Customer One',
      status: 'active',
    }],
    Boxes_Balance: [
      { box_id: 'box_cash_usd', box_name: 'cash_box', currency: 'USD', balance: 0 },
      { box_id: 'box_sham_syp', box_name: 'sham_cash', currency: 'SYP', balance: 0 },
    ],
    Sales_Invoice_Audit: [],
  };
  backend._all = name => tables[name] || [];
  backend._requireColumns_ = () => {};
  backend._add = (name, row) => tables[name].push(row);
  backend._updateBoxBalance = (boxName, currency, amount, action) => {
    const box = tables.Boxes_Balance.find(
      row => row.box_name === boxName && row.currency === currency,
    );
    if (!box) throw new Error('box not found');
    box.balance += action === 'receive' ? amount : -amount;
  };
  backend._restoreBoxBalance_ = (boxName, currency, snapshot) => {
    const index = tables.Boxes_Balance.findIndex(
      row => row.box_name === boxName && row.currency === currency,
    );
    if (snapshot === null) {
      if (index >= 0) tables.Boxes_Balance.splice(index, 1);
    } else {
      Object.assign(tables.Boxes_Balance[index], snapshot);
    }
  };
  backend._updateByField = (name, field, value, updates) => {
    const row = tables[name].find(item => String(item[field]) === String(value));
    if (!row) return false;
    Object.assign(row, updates);
    return true;
  };
  backend._deleteRowsByField_ = (name, field, value) => {
    tables[name] = tables[name].filter(
      row => String(row[field]) !== String(value),
    );
  };

  const payload = {
    invoice_id: 'SI-1',
    client_request_id: 'collection-operation-0001',
    received_lines: [
      { method: 'cash_usd', amount: 40 },
      {
        method: 'sham_cash_syp',
        amount: 900000,
        equivalent_usd: 60,
        exchange_rate: 15000,
      },
    ],
  };
  assert.throws(
    () => backend._handleCollectSalesInvoice(payload, {
      user_id: 'seller-2',
      role: 'salesperson',
    }),
    error => error.code === 'ROLE_NOT_ALLOWED',
  );
  const result = backend._handleCollectSalesInvoice(payload, {
    user_id: 'seller-1',
    role: 'salesperson',
  });
  assert.equal(result.financial_status, 'paid');
  assert.equal(result.balance_due_usd, 0);
  assert.equal(tables.Boxes_Balance[0].balance, 40);
  assert.equal(tables.Boxes_Balance[1].balance, 900000);
  const duplicate = backend._handleCollectSalesInvoice(payload, {
    user_id: 'seller-1',
    role: 'salesperson',
  });
  assert.equal(duplicate.duplicate, true);
  assert.equal(tables.Payments.length, 2);
  assert.equal(tables.Sales_Invoice_Audit.length, 1);
});

test('new customer accounts require a supported customer type', () => {
  const backend = loadBackend();
  assert.throws(
    () => backend._validateManagedUser_({ full_name: 'Customer', role: 'customer' }),
    error => error.code === 'CUSTOMER_TYPE_REQUIRED',
  );
  assert.equal(
    backend._validateManagedUser_({
      full_name: 'Customer',
      role: 'customer',
      customer_type: 'زبون مفرق',
    }).customer_type,
    'زبون مفرق',
  );
});

test('ordinary audit snapshots omit internal account notes', () => {
  const backend = loadBackend();
  const snapshot = backend._managedUserSnapshot_({
    user_id: 'user-1',
    username: 'customer-one',
    role: 'customer',
    customer_type: 'زبون مفرق',
    internal_notes: 'private',
  });
  assert.equal(snapshot.customer_type, 'زبون مفرق');
  assert.equal('internal_notes' in snapshot, false);
});

test('temporary passwords restrict protected API actions until changed', () => {
  const backend = loadBackend({ mustChangePassword: 'yes' });
  const response = backend.doPost({
    postData: {
      contents: JSON.stringify({ action: 'getProducts', token: 'valid-token' }),
    },
  });
  const result = JSON.parse(response.content);
  assert.equal(result.ok, false);
  assert.equal(result.error.code, 'PASSWORD_CHANGE_REQUIRED');
});

test('protected API actions require a session token', () => {
  const backend = loadBackend();
  const response = backend.doPost({
    postData: { contents: JSON.stringify({ action: 'getOrders', username: 'customer-one' }) },
  });
  const result = JSON.parse(response.content);
  assert.equal(result.ok, false);
  assert.equal(result.error.code, 'AUTH_REQUIRED');
});

test('user administration action is not routed to self-profile update', () => {
  const backend = loadBackend();
  const response = backend.doPost({
    postData: {
      contents: JSON.stringify({ action: 'updateUser', token: 'valid-token' }),
    },
  });
  const result = JSON.parse(response.content);
  assert.equal(result.ok, false);
  assert.equal(result.error.code, 'UNKNOWN_ACTION');
});

test('warehouse product responses include stock quantities but exclude prices', () => {
  const backend = loadBackend();
  const product = backend._serializeProductForRole(
    { code: 'A1', name: 'Item', display_price: 12, quantity: 7 },
    'warehouse',
    '',
  );
  assert.equal('price' in product, false);
  assert.equal(product.quantity, 7);
  assert.equal(product.stock, 7);
});

test('global product stock preserves zero and negative quantities', () => {
  const backend = loadBackend();
  for (const quantity of [0, -4]) {
    const product = backend._serializeProductForRole(
      { code: 'A1', quantity, stock: 19, price: 99 },
      'warehouse',
      '',
    );
    assert.equal(product.quantity, quantity);
    assert.equal(product.stock, quantity);
    assert.equal('price' in product, false);
  }
});

test('customer balance honors explicitly zero approved price and quantity', () => {
  const backend = loadBackend();
  const tables = {
    Customers: [{ customer_id: 'C1', status: 'active', opening_usd: 0 }],
    Payments: [],
    Orders: [{ order_id: 'O1', customer_id: 'C1', status: 'approved', currency: 'USD' }],
    Order_Items: [
      { order_id: 'O1', final_price: 0, display_price_snapshot: 20,
        quantity_approved: 2, quantity_requested: 2 },
      { order_id: 'O1', final_price: 10, display_price_snapshot: 10,
        quantity_approved: 0, quantity_requested: 3 },
    ],
    Sales_Invoices: [],
  };
  backend._all = name => tables[name] || [];
  assert.equal(backend._handleGetCustomers({}, { role: 'manager' }).customers[0].balance, 0);
  const statement = backend._handleGetCustomerStatement({customer_id: 'C1'}, {role: 'manager'});
  assert.equal(statement.finalBalance, 0);
});

test('customer pages filter before pagination and keep the legacy full response', () => {
  const backend = loadBackend();
  const customers = Array.from({length: 105}, (_, i) => ({
    customer_id: `C${String(i).padStart(3, '0')}`,
    full_name: i % 2 ? 'Alpha' : 'Beta',
    phone: String(i),
    status: i === 3 ? 'inactive' : 'active',
  }));
  customers.push({customer_id: 'DELETED', full_name: 'Alpha', status: 'deleted'});
  backend._all = name => name === 'Customers' ? customers : [];
  const user = {role: 'manager'};
  assert.equal(backend._handleGetCustomers({}, user).customers.length, 105);
  const first = backend._handleGetCustomers(
    {limit: 20, query: 'alpha', status: 'active'}, user);
  assert.equal(first.customers.length, 20);
  assert.equal(first.next_offset, 20);
  const second = backend._handleGetCustomers(
    {limit: 20, offset: first.next_offset, query: 'alpha', status: 'active'}, user);
  assert.equal(new Set([...first.customers, ...second.customers]
    .map(c => c.customer_id)).size, 40);
  assert.equal(backend._handleGetCustomers(
    {limit: 100, query: 'alpha', status: 'inactive'}, user).customers.length, 1);
  assert.throws(() => backend._handleGetCustomers({limit: 101}, user));
  assert.throws(() => backend._handleGetCustomers({limit: 10}, {role: 'customer'}));
});

test('a corrupt customer record is isolated instead of breaking the customer list', () => {
  const backend = loadBackend({role: 'manager'});
  const customers = [
    {customer_id: 'C1', full_name: 'Text balance', status: 'active', opening_usd: 'abc', opening_syp: 0},
    {customer_id: 'C2', full_name: 'Throws', status: 'active', opening_usd: 5, opening_syp: 0},
    {customer_id: 'C3', full_name: 'Fine', status: 'active', opening_usd: 7, opening_syp: 0},
  ];
  const originalStatus = backend._creditLimitStatus_;
  backend._all = name => name === 'Customers' ? customers : [];
  backend._creditLimitStatus_ = (customer, ...args) => {
    if (customer.customer_id === 'C2') throw new Error('corrupt');
    return originalStatus(customer, ...args);
  };
  const result = backend._handleGetCustomers({}, {role: 'manager'}).customers;
  assert.equal(result.length, 3);
  assert.equal(result[0].balance, 0);
  assert.equal(result[0].needs_financial_review, true);
  assert.equal(result[1].record_corrupt, true);
  assert.equal(result[1].needs_financial_review, true);
  assert.equal(result[2].balance, 7);
});

test('customer balances come from the indexed rows of each customer only', () => {
  const backend = loadBackend({role: 'manager',
    scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' } });
  const customers = [
    {customer_id: 'C1', full_name: 'One', status: 'active', opening_usd: 0, opening_syp: 0},
    {customer_id: 'C2', full_name: 'Two', status: 'active', opening_usd: 0, opening_syp: 0},
  ];
  const invoices = [
    {invoice_id: 'INV-1', customer_id: 'C1', status: 'posted', currency: 'USD', net_total: 100, due_date: ''},
    {invoice_id: 'INV-2', customer_id: 'C2', status: 'posted', currency: 'USD', net_total: 40, due_date: ''},
    {invoice_id: 'INV-3', customer_id: 'C2', status: 'posted', currency: 'USD', net_total: 5, due_date: ''},
  ];
  const reads = {};
  backend._all = name => {
    reads[name] = (reads[name] || 0) + 1;
    if (name === 'Customers') return customers;
    if (name === 'Sales_Invoices') return invoices;
    return [];
  };
  const list = backend._handleGetCustomers({}, {role: 'manager'}).customers;
  assert.deepEqual(list.map(c => c.balance), [100, 45]);
  assert.equal(reads.Sales_Invoices, 1);
});

test('credit limit report includes archived overrides once and is cached briefly', () => {
  const backend = loadBackend({role: 'manager',
    scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' } });
  const override = (logId, action) => ({
    log_id: logId,
    action,
    entity_id: 'ORD-' + logId,
    user_id: 'user-1',
    created_at: '2024-01-01T00:00:00.000Z',
    details: JSON.stringify({
      customer_id: 'C1',
      customer_name: 'One',
      override_reason: 'approved by manager',
      credit_status: {current_balance: 900, limit: 500},
    }),
  });
  const live = [override('AUD-1', 'POST_ORDER_FINANCIAL_AT_APPROVAL')];
  const archive = [
    override('AUD-0', 'POST_ORDER_FINANCIAL_AT_SHIPMENT'),
    override('AUD-1', 'POST_ORDER_FINANCIAL_AT_APPROVAL'),
  ];
  const reads = {};
  backend._all = name => {
    reads[name] = (reads[name] || 0) + 1;
    if (name === 'Audit_Log') return live;
    if (name === 'Audit_Archive') return archive;
    if (name === 'Customers') return [{customer_id: 'C1', full_name: 'One', status: 'active', credit_limit_usd: 500, credit_limit_enabled: true}];
    return [];
  };
  const first = backend._handleCreditLimitReport_({}, {role: 'manager'});
  assert.equal(JSON.stringify(first.overrides.map(o => o.entity_id).sort()),
    JSON.stringify(['ORD-AUD-0', 'ORD-AUD-1']));
  const second = backend._handleCreditLimitReport_({}, {role: 'manager'});
  assert.equal(JSON.stringify(second), JSON.stringify(first));
  assert.equal(reads.Audit_Log, 1);
});

test('sales customer creation requires a request key, rejects duplicate phones and caps daily creations', () => {
  const backend = loadBackend({role: 'salesperson',
    scriptProperties: { SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0' } });
  const customers = [{customer_id: 'C1', full_name: 'Old', phone: '0988 123 456', status: 'active'}];
  const audit = [];
  backend._all = name => name === 'Customers' ? customers : name === 'Audit_Log' ? audit : [];
  backend._add = (sheet, row) => {
    if (sheet === 'Customers') customers.push(row);
    if (sheet === 'Audit_Log') audit.push(row);
  };
  const user = {role: 'salesperson', user_id: 'sales-1'};
  assert.throws(() => backend._handleCreateSalesCustomer(
    {full_name: 'New Name', phone: '988-123-456'}, user), e => e.code === 'INVALID_REQUEST_ID');
  assert.throws(() => backend._handleCreateSalesCustomer(
    {full_name: 'New Name', phone: '988-123-456', client_request_id: 'CUSTOMER-REQ-0001'},
    user), e => e.code === 'DUPLICATE_CUSTOMER_PHONE');
  assert.equal(customers.length, 1);
  const body = {full_name: 'New Name', phone: '', client_request_id: 'CUSTOMER-REQ-0002'};
  assert.equal(backend._handleCreateSalesCustomer(body, user).success, true);
  assert.equal(backend._handleCreateSalesCustomer(body, user).duplicate, true);
  for (let i = 0; i < 29; i++) {
    audit.push({action: 'CREATE_SALES_CUSTOMER_RECORD', user_id: 'sales-1',
      created_at: new Date().toISOString()});
  }
  assert.throws(() => backend._handleCreateSalesCustomer(
    {full_name: 'Another', phone: '', client_request_id: 'CUSTOMER-REQ-0003'},
    user), e => e.code === 'SALES_CUSTOMER_DAILY_LIMIT');
  audit.forEach(row => { row.created_at = new Date(Date.now() - 2 * 86400000).toISOString(); });
  assert.equal(backend._handleCreateSalesCustomer(
    {full_name: 'Another', phone: '', client_request_id: 'CUSTOMER-REQ-0003'}, user).success, true);
});

test('customer username change is validated before any write and revokes linked sessions', () => {
  const backend = loadBackend({role: 'manager'});
  const customers = [{customer_id: 'C1', full_name: 'Customer', status: 'active', opening_usd: 0}];
  const users = [
    {user_id: 'U1', customer_id: 'C1', username: 'old.name', role: 'customer', full_name: 'Customer'},
    {user_id: 'U2', username: 'taken', role: 'customer'},
  ];
  const updates = [];
  const revoked = [];
  backend._all = name => name === 'Customers' ? customers : name === 'Users' ? users : [];
  backend._requireColumns_ = () => {};
  backend._updateByField = (sheet, _key, id, patch) => { updates.push({sheet, id, patch}); return true; };
  backend._removeSessionsForUser_ = id => revoked.push(id);
  const manager = {role: 'manager', user_id: 'm1'};
  assert.throws(() => backend._handleUpdateCustomer(
    {customer_id: 'C1', username: 'Taken'}, manager), e => e.code === 'USERNAME_EXISTS');
  assert.throws(() => backend._handleUpdateCustomer(
    {customer_id: 'C1', username: 'bad name!'}, manager), e => e.code === 'INVALID_USERNAME');
  assert.equal(updates.length, 0);
  assert.deepEqual(revoked, []);
  backend._handleUpdateCustomer({customer_id: 'C1', username: 'New.Name'}, manager);
  assert.deepEqual(updates.filter(u => u.sheet === 'Users').map(u => u.patch.username), ['new.name']);
  assert.deepEqual(revoked, ['U1']);
  backend._handleUpdateCustomer({customer_id: 'C1', username: 'old.name'}, manager);
  assert.deepEqual(revoked, ['U1']);
});

test('commercial customer types come only from linked login accounts and are role restricted', () => {
  const backend = loadBackend();
  const tables = {
    Customers: [{customer_id: 'C1', full_name: 'Customer'}],
    Users: [
      {customer_id: 'C1', role: 'customer', customer_type: 'زبون جملة'},
      {customer_id: 'C1', role: 'customer', customer_type: 'زبون جملة'},
      {customer_id: 'C1', role: 'salesperson', customer_type: 'other'},
    ],
  };
  backend._all = name => tables[name] || [];
  for (const role of ['admin', 'manager', 'accountant']) {
    const result = backend._handleGetCustomers({}, {role});
    assert.deepEqual(Array.from(result.customers[0].login_customer_types), ['زبون جملة']);
  }
  for (const role of ['customer', 'salesperson', 'warehouse']) {
    assert.throws(() => backend._handleGetCustomers({}, {role}));
  }
  const sales = backend._handleSalesCustomerList({}, {role: 'salesperson'});
  assert.equal(sales.customers[0].login_customer_types, undefined);
});

test('historical currencies do not masquerade as complete USD balances', () => {
  const backend = loadBackend({scriptProperties: {
    SALES_USD_DECIMALS: '2', SALES_SYP_DECIMALS: '0',
  }});
  const tables = {
    Customers: [{customer_id: 'C1', status: 'active', opening_usd: 10, opening_syp: 100}],
    Payments: [{customer_id: 'C1', currency: 'SYP', amount: 5000,
      invoice_currency: 'SYP', invoice_equivalent: 5000, exchange_rate: 1000}],
    Orders: [{order_id: 'O1', customer_id: 'C1', status: 'approved', currency: 'EUR'}],
    Order_Items: [{order_id: 'O1', final_price: 7, quantity_approved: 1}],
    Sales_Invoices: [],
  };
  backend._all = name => tables[name] || [];
  assert.equal(backend._paymentEquivalentUsd_(tables.Payments[0]), 5);
  const customer = backend._handleGetCustomers({}, {role: 'manager'}).customers[0];
  assert.equal(customer.balance, 5);
  assert.equal(customer.needs_financial_review, true);
  const statement = backend._handleGetCustomerStatement({customer_id: 'C1'}, {role: 'manager'});
  assert.equal(statement.finalBalance, 5);
  assert.equal(statement.needs_manual_review, true);
  assert.equal(statement.statement.filter(row => row.needs_manual_review).length, 2);
});

test('proxy confirmation is restricted to priced orders and authorized staff', () => {
  const backend = loadBackend();
  for (const role of ['admin', 'manager', 'accountant']) {
    assert.doesNotThrow(() => backend._validateStateTransition(
      'priced', 'customer_confirmed', role, { proxyForCustomer: true },
    ));
    assert.throws(() => backend._validateStateTransition(
      'approved', 'customer_confirmed', role, { proxyForCustomer: true },
    ));
  }
  for (const role of ['warehouse', 'salesperson']) {
    assert.throws(() => backend._validateStateTransition(
      'priced', 'customer_confirmed', role, { proxyForCustomer: true },
    ));
  }
});

test('proxy confirmation audits the actor and rejects a repeated transition', () => {
  const backend = loadBackend();
  const order = {
    order_id: 'ORDER-1',
    customer_id: 'CUSTOMER-1',
    status: 'priced',
  };
  const audit = [];
  backend._all = name => name === 'Orders' ? [{ ...order }] : [];
  backend._updateByField = (table, key, id, updates) => {
    assert.equal(table, 'Orders');
    Object.assign(order, updates);
  };
  backend._dispatchStatusNotifications = () => {};
  backend._add = (table, entry) => {
    if (table === 'Audit_Log') audit.push(entry);
  };
  const request = {
    order_id: 'ORDER-1',
    status: 'customer_confirmed',
    proxy_for_customer: true,
    reason: 'طلب الزبون',
  };
  const user = { user_id: 'MANAGER-1', role: 'manager' };
  const result = backend._handleUpdateOrderStatus(request, user);
  assert.equal(result.status, 'customer_confirmed');
  assert.equal(audit.length, 1);
  assert.equal(audit[0].user_id, 'MANAGER-1');
  assert.match(audit[0].details, /manager/);
  assert.match(audit[0].details, /priced/);
  assert.match(audit[0].details, /customer_confirmed/);
  assert.match(audit[0].details, /طلب الزبون/);
  assert.throws(() => backend._handleUpdateOrderStatus(request, user));
  assert.equal(audit.length, 1);
});

test('proxy endpoint refuses unauthorized roles and missing reasons before mutation', () => {
  const backend = loadBackend();
  const request = {
    order_id: 'ORDER-1',
    status: 'customer_confirmed',
    proxy_for_customer: true,
    reason: 'طلب الزبون',
  };
  for (const role of ['warehouse', 'salesperson', 'customer']) {
    assert.throws(() => backend._handleUpdateOrderStatus(
      request, { user_id: 'U1', role },
    ));
  }
  assert.throws(() => backend._handleUpdateOrderStatus(
    { ...request, reason: '  ' }, { user_id: 'U1', role: 'accountant' },
  ));
  assert.throws(() => backend._handleUpdateOrderStatus(
    { ...request, status: 'approved' }, { user_id: 'U1', role: 'manager' },
  ));
});

test('delivery uses its own role check and dedicated audit action', () => {
  const backend = loadBackend();
  const order = {
    order_id: 'ORDER-DELIVER-1',
    customer_id: 'CUSTOMER-1',
    status: 'shipping',
  };
  const audit = [];
  backend._all = name => name === 'Orders' ? [{ ...order }] : [];
  backend._updateByField = (table, key, id, updates) => {
    assert.equal(table, 'Orders');
    Object.assign(order, updates);
  };
  backend._dispatchStatusNotifications = () => {};
  backend._add = (table, entry) => {
    if (table === 'Audit_Log') audit.push(entry);
  };

  assert.throws(() => backend._handleDeliverOrder(
    { order_id: order.order_id },
    { user_id: 'ACCOUNTANT-1', role: 'accountant' },
  ));
  const result = backend._handleDeliverOrder(
    { order_id: order.order_id },
    { user_id: 'WAREHOUSE-1', role: 'warehouse' },
  );
  assert.equal(result.status, 'delivered');
  assert.equal(audit[0].action, 'DELIVER_ORDER');
  assert.match(audit[0].details, /shipping/);
  assert.match(audit[0].details, /delivered/);
});

test('product serialization preserves catalog details and optional availability status', () => {
  const backend = loadBackend();
  const product = backend._serializeProductForRole(
    {
      code: 'A1',
      name: 'Item',
      group: 'Engines',
      sub_group: 'Pistons',
      origin: 'Japan',
      oem: 'OEM-101',
      availability_status: 'preorder',
    },
    'customer',
    '',
  );
  assert.equal(product.group, 'Engines');
  assert.equal(product.sub_group, 'Pistons');
  assert.equal(product.origin, 'Japan');
  assert.equal(product.oem, 'OEM-101');
  assert.equal(product.availability_status, 'preorder');
});

test('product search matches OEM numbers', () => {
  const backend = loadBackend();
  backend._all = name => {
    if (name === 'Products') {
      return [
        {
          code: 'A1',
          name: 'Item',
          group: 'Engines',
          sub_group: 'Pistons',
          oem: 'OEM-101',
        },
      ];
    }
    return [];
  };

  const result = backend._handleSearchProducts(
    { q: 'OEM-101' },
    { role: 'customer' },
  );
  assert.deepEqual(
    JSON.parse(JSON.stringify(result.products.map(product => product.code))),
    ['A1'],
  );
});

test('warehouse dashboard does not reveal stock availability', () => {
  const backend = loadBackend();
  const result = backend._handleDashboardStats({}, { role: 'warehouse' });
  assert.equal(
    result.stats.some(stat => stat.title === 'منتجات منخفضة المخزون'),
    false,
  );
});

test('new products are ordered by their recorded creation date only', () => {
  const backend = loadBackend();
  backend._all = name => {
    if (name === 'Products') {
      return [{ code: 'NEW', image_name: 'newer.png' }];
    }
    if (name === 'Product_Images') {
      return [
        {
          normalized_name: 'newer',
          image_url: 'https://images.example/newer.png',
          status: 'active',
        },
      ];
    }
    if (name === 'New_Products') {
      return [
        {
          code: 'OLD',
          name: 'Older',
          show_in_new: true,
          created_at: '2026-10-01T10:00:00.000Z',
        },
        {
          code: 'UNDATED',
          name: 'Undated',
          show_in_new: true,
        },
        {
          code: 'NEW',
          name: 'Newer',
          show_in_new: true,
          created_at: '2026-11-01T10:00:00.000Z',
        },
      ];
    }
    return [];
  };

  const result = backend._handleNewProducts({}, { role: 'customer' });
  assert.deepEqual(
    JSON.parse(JSON.stringify(result.products.map(product => product.code))),
    ['NEW', 'OLD'],
  );
  assert.equal(result.products[0].created_at, '2026-11-01T10:00:00.000Z');
  assert.equal(
    result.products[0].image_url,
    'https://images.example/newer.png',
  );
});

test('product catalog carries the recorded date for products in both sheets', () => {
  const backend = loadBackend();
  backend._all = name => {
    if (name === 'Products') {
      return [{ code: 'A', name: 'Catalog product' }];
    }
    if (name === 'New_Products') {
      return [
        {
          code: 'A',
          name: 'Catalog product',
          created_at: '2026-11-01T10:00:00.000Z',
        },
      ];
    }
    return [];
  };

  const result = backend._handleProducts({}, { role: 'customer' });
  assert.equal(result.products[0].created_at, '2026-11-01T10:00:00.000Z');
});

test('best sellers count approved units from recent orders, never cancelled orders', () => {
  const backend = loadBackend();
  const now = new Date();
  const recent = now.toISOString();
  const old = new Date(now.getTime() - 31 * 24 * 60 * 60 * 1000).toISOString();
  backend._all = name => {
    if (name === 'Orders') {
      return [
        { order_id: 'approved', status: 'approved', created_at: recent },
        { order_id: 'prepared', status: 'prepared', created_at: recent },
        { order_id: 'cancelled', status: 'cancelled', created_at: recent },
        { order_id: 'pending', status: 'pending', created_at: recent },
        { order_id: 'old', status: 'approved', created_at: old },
      ];
    }
    if (name === 'Order_Items') {
      return [
        { order_id: 'approved', code: 'A', quantity_approved: 2 },
        { order_id: 'prepared', code: 'A', quantity_approved: 3 },
        { order_id: 'cancelled', code: 'B', quantity_approved: 100 },
        { order_id: 'pending', code: 'C', quantity_approved: 200 },
        { order_id: 'old', code: 'D', quantity_approved: 300 },
      ];
    }
    if (name === 'Products') {
      return [
        { code: 'A', name: 'Product A', display_price: 10 },
        { code: 'B', name: 'Product B' },
        { code: 'C', name: 'Product C' },
        { code: 'D', name: 'Product D' },
      ];
    }
    return [];
  };

  const result = backend._handleBestSellers({}, { role: 'customer' });
  assert.deepEqual(
    JSON.parse(JSON.stringify(result.products.map(product => product.code))),
    ['A'],
  );
  assert.equal(result.products[0].order_units, 5);
  assert.equal('customer_name' in result.products[0], false);
});

test('order retry never reports success for a partially saved order', () => {
  const backend = loadBackend();
  const order = {order_id: 'O1', order_number: 'N1',
    customer_id: 'customer-1', client_request_id: 'REQ-1'};
  const saved = [{order_id: 'O1'}];
  backend._all = table => table === 'Orders' ? [order] :
    table === 'Order_Items' ? saved : [];
  const request = {customer_id: 'customer-1', client_request_id: 'REQ-1',
    items: [{code: 'A'}, {code: 'B'}]};
  const user = {role: 'customer', customer_id: 'customer-1'};
  assert.throws(() => backend._handleCreateOrder(request, user),
    error => error.code === 'ORDER_RETRY_INCOMPLETE');
  saved.push({order_id: 'O1'});
  const result = backend._handleCreateOrder(request, user);
  assert.equal(result.is_duplicate, true);
  assert.equal(result.order_id, 'O1');
});

test('customer cannot access another customer order', () => {
  const backend = loadBackend();
  assert.throws(
    () => backend._requireOrderOwnership(
      { role: 'customer', customer_id: 'customer-1' },
      { order_id: 'order-2', customer_id: 'customer-2' },
    ),
    error => error.code === 'FORBIDDEN',
  );
});

test('notification unread count is server-side and scoped to the signed-in user', () => {
  const backend = loadBackend({ role: 'warehouse' });
  backend._all = name => name === 'Notifications'
    ? [
      { notification_id: 'mine-unread', target_user_id: 'user-1', is_read: false },
      { notification_id: 'mine-read', target_user_id: 'user-1', is_read: true },
      { notification_id: 'legacy-unread', user_id: 'user-1', is_read: '0' },
      { notification_id: 'other-user', target_user_id: 'user-2', is_read: false },
    ]
    : [];
  backend._now = () => '2026-12-18T00:00:00.000Z';

  const summary = backend._handleGetNotificationUnreadCount_({
    user_id: 'user-1',
    role: 'warehouse',
  });

  assert.equal(summary.unread_count, 2);
  assert.equal(summary.synced_at, '2026-12-18T00:00:00.000Z');
});

test('support ticket diagnostics whitelist optional operation context without credentials', () => {
  const backend = loadBackend({ role: 'warehouse' });
  const tickets = [];
  backend._ensureFeatureSheets_ = () => {};
  backend._all = name => name === 'Support_Tickets' ? tickets : [];
  backend._add = (name, ticket) => tickets.push(ticket);
  backend._sheetLiteralText_ = value => String(value || '');
  backend._now = () => '2026-12-18T00:00:00.000Z';
  backend.generateId = () => 'TKT-0001';
  backend._digest = () => 'test-digest';
  backend.CacheService = {
    getScriptCache: () => ({
      get: () => null,
      put() {},
    }),
  };
  const diagnostics = {
    app_version: '1.2.3',
    build_number: '7',
    device: 'Android',
    operation_context: {
      document_type: 'inventory_receipt',
      document_id: 'GRN-123',
      error_code: 'RECEIPT_TIMEOUT',
      request_id: 'receipt-request-123',
      password: 'must-not-be-persisted',
      token: 'must-not-be-persisted',
    },
    password: 'must-not-be-persisted',
  };
  backend._handleSupportTicketCreate_({
    client_request_id: 'support-request-0001',
    type: 'bug',
    description: 'تعذر اعتماد الاستلام',
    attach_diagnostics: true,
    diagnostics,
  }, { user_id: 'warehouse-1', username: 'warehouse', role: 'warehouse' });

  const saved = JSON.parse(tickets[0].diagnostics_json);
  assert.equal(saved.operation_context.document_id, 'GRN-123');
  assert.equal(saved.operation_context.error_code, 'RECEIPT_TIMEOUT');
  assert.equal(saved.operation_context.request_id, 'receipt-request-123');
  assert.equal(JSON.stringify(saved).includes('must-not-be-persisted'), false);
});

test('support ticket updates require the latest server version', () => {
  const backend = loadBackend({ role: 'admin' });
  const tickets = [{
    ticket_id: 'TKT-0001',
    status: 'open',
    response: '',
    updated_at: 'version-2',
  }];
  const audit = [];
  backend._all = name => name === 'Support_Tickets' ? tickets : [];
  backend._updateByField = (_sheet, _field, _id, updates) => {
    Object.assign(tickets[0], updates);
    return true;
  };
  backend._sheetLiteralText_ = value => String(value || '');
  backend._now = () => 'version-3';
  backend.generateId = () => 'AUD-0001';
  backend._add = (name, entry) => {
    if (name === 'Audit_Log') audit.push(entry);
  };

  assert.throws(
    () => backend._handleSupportTicketUpdate_({
      ticket_id: 'TKT-0001',
      status: 'resolved',
      response: 'stale reply',
      expected_updated_at: 'version-1',
    }, { role: 'admin', user_id: 'admin-1' }),
    error => error.code === 'TICKET_CONFLICT',
  );
  assert.equal(tickets[0].status, 'open');

  const result = backend._handleSupportTicketUpdate_({
    ticket_id: 'TKT-0001',
    status: 'resolved',
    response: 'latest reply',
    expected_updated_at: 'version-2',
  }, { role: 'admin', user_id: 'admin-1' });
  assert.equal(result.success, true);
  assert.equal(tickets[0].status, 'resolved');
  assert.equal(tickets[0].updated_at, 'version-3');
  assert.equal(audit.length, 1);
});

test('notification role targeting includes only active intended roles', () => {
  const backend = loadBackend();
  const sent = [];
  backend._all = name => {
    if (name !== 'Users') return [];
    return [
      { user_id: 'admin-1', role: 'admin', status: 'active' },
      { user_id: 'acct-1', role: 'accountant', status: 'active' },
      { user_id: 'warehouse-1', role: 'warehouse', status: 'active' },
      { user_id: 'inactive-acct', role: 'accountant', status: 'inactive' },
    ];
  };
  backend._sendNotification = (userId, title, body, metadata) => {
    sent.push({ userId, metadata });
  };

  backend._sendNotificationToRoles(
    'admin,accountant',
    'طلب جديد',
    'إشعار آمن',
    'order.created',
    'order-1',
    { order_id: 'order-1' },
  );
  assert.deepEqual(
    JSON.parse(JSON.stringify(sent.map(item => item.userId))),
    ['admin-1', 'acct-1'],
  );
  assert.equal(sent[0].metadata.target_role, 'admin');
  assert.equal(sent[1].metadata.target_role, 'accountant');
});

test('non-admin users cannot send arbitrary notifications', () => {
  const backend = loadBackend();
  assert.throws(
    () => backend._handleSendNotification(
      { user_ids: ['user-1'], title: 'test', body: 'test' },
      { user_id: 'user-1', role: 'customer' },
    ),
    error => error.code === 'FORBIDDEN',
  );
});

test('notification preview counts eligible recipients and send is idempotent', () => {
  const backend = loadBackend();
  const notifications = [];
  backend._all = name => {
    if (name === 'Users') {
      return [
        {
          user_id: 'customer-user-1',
          role: 'customer',
          status: 'active',
          customer_id: 'customer-1',
          customer_type: 'retail',
        },
      ];
    }
    if (name === 'Customers') {
      return [{ customer_id: 'customer-1', status: 'active' }];
    }
    if (name === 'Notifications') return notifications;
    return [];
  };
  backend._ensureFeatureSheets_ = () => {};
  backend.LockService = {
    getScriptLock: () => ({ tryLock: () => true, releaseLock() {} }),
  };
  backend._createNotificationRecord_ = (userId, title, body, metadata) => {
    const notificationId = `notice-${notifications.length + 1}`;
    notifications.push({
      notification_id: notificationId,
      target_user_id: userId,
      title,
      body,
      created_by: metadata.created_by,
      client_request_id: metadata.client_request_id,
      request_payload_hash: metadata.request_payload_hash,
      recipient_count: metadata.recipient_count,
    });
    return notificationId;
  };
  backend._attemptNotificationSend_ = notificationId => {
    notifications.find(item => item.notification_id === notificationId).status =
      'sent';
  };
  const user = { user_id: 'admin-1', role: 'admin' };
  const request = {
    title: 'إعلان',
    body: 'رسالة',
    recipient_type: 'all',
    client_request_id: 'announcement-request-1',
  };

  const preview = backend._handlePreviewNotificationRecipients_(request, user);
  assert.equal(preview.recipient_count, 1);
  assert.equal(notifications.length, 0);

  const first = backend._handleSendNotification(request, user);
  const retry = backend._handleSendNotification(request, user);
  assert.deepEqual(
    JSON.parse(JSON.stringify(first.notification_ids)),
    ['notice-1'],
  );
  assert.deepEqual(
    JSON.parse(JSON.stringify(retry.notification_ids)),
    ['notice-1'],
  );
  assert.equal(first.created_count, 1);
  assert.equal(first.sent_count, 1);
  assert.equal(first.pending_count, 0);
  assert.equal(retry.is_duplicate, true);
  assert.equal(notifications.length, 1);

  assert.throws(
    () => backend._handleSendNotification(
      { ...request, body: 'محتوى مختلف' },
      user,
    ),
    error => error.code === 'CLIENT_REQUEST_ID_CONFLICT',
  );

  const legacy = backend._handleSendNotification(
    { ...request, client_request_id: undefined },
    user,
  );
  assert.ok(legacy.client_request_id.startsWith('legacy:'));
});

test('stock duplicate scan reports its input count and completion time', () => {
  const backend = loadBackend();
  const result = backend._scanStockDuplicates_([
    { code: 'A-1', name: 'Apple', quantity: 3 },
    { code: 'B-1', name: 'Orange', quantity: 5 },
  ]);
  assert.equal(result.scanned_count, 2);
  assert.ok(Number.isFinite(Date.parse(result.scanned_at)));
  assert.deepEqual(
    JSON.parse(JSON.stringify(result.code_groups)),
    [],
  );
  assert.deepEqual(
    JSON.parse(JSON.stringify(result.name_pairs)),
    [],
  );
});

test('notification channel mapping follows event category', () => {
  const backend = loadBackend();
  assert.equal(backend._notificationChannel_('order.created'), 'orders');
  assert.equal(backend._notificationChannel_('invoice.created'), 'invoices');
  assert.equal(
    backend._notificationChannel_('warehouse.prepared'),
    'warehouse',
  );
  assert.equal(backend._notificationChannel_('shipping.shipped'), 'shipping');
  assert.equal(backend._notificationChannel_('alert.low_stock'), 'alerts');
  assert.equal(backend._notificationChannel_('general.notice'), 'general');
});

test('FCM HTTP v1 sends display text and keeps routing data separate', () => {
  const backend = loadBackend({
    scriptProperties: {
      FCM_SERVICE_ACCOUNT_JSON: JSON.stringify({
        project_id: 'orca-order',
        client_email: 'sender@example.test',
        private_key: 'not-used-by-this-test',
      }),
    },
  });
  backend._getFcmAccessToken_ = () => 'test-access-token';
  let requestUrl;
  let request;
  backend.UrlFetchApp = {
    fetch(url, options) {
      requestUrl = url;
      request = options;
      return {
        getResponseCode: () => 200,
        getContentText: () => '{"name":"projects/orca-order/messages/1"}',
      };
    },
  };

  backend._sendFcmMessage_(
    'test-installation-id',
    {
      title: 'طلب جديد',
      body: 'تم استلام طلب جديد.',
      notification_id: 'notification-1',
      event_id: 'order.created:request-1',
      type: 'order.created',
      entity_type: 'order',
      entity_id: 'order-1',
      channel_id: 'orders',
    },
    true,
    'fid',
  );

  assert.match(requestUrl, /projects\/orca-order\/messages:send$/);
  const message = JSON.parse(request.payload).message;
  assert.equal(message.fid, 'test-installation-id');
  assert.equal('token' in message, false);
  assert.deepEqual(
    JSON.parse(JSON.stringify(message.notification)),
    { title: 'طلب جديد', body: 'تم استلام طلب جديد.' },
  );
  assert.equal(message.data.notification_id, 'notification-1');
  assert.equal(message.data.event_id, 'order.created:request-1');
  assert.equal(message.data.entity_id, 'order-1');
  assert.equal('title' in message.data, false);
  assert.equal('body' in message.data, false);
  assert.equal(message.android.notification.channel_id, 'orders');
  assert.equal(message.android.priority, 'HIGH');
  assert.equal(message.android.ttl, '3600s');
  assert.equal(message.apns.headers['apns-push-type'], 'alert');
  assert.equal(message.apns.headers['apns-priority'], '10');
  assert.equal(
    Number(message.apns.headers['apns-expiration']) >
      Math.floor(Date.now() / 1000),
    true,
  );
});

test('FCM HTTP v1 preserves legacy registration-token targeting', () => {
  const backend = loadBackend({
    scriptProperties: {
      FCM_SERVICE_ACCOUNT_JSON: JSON.stringify({
        project_id: 'orca-order',
        client_email: 'sender@example.test',
        private_key: 'not-used-by-this-test',
      }),
    },
  });
  backend._getFcmAccessToken_ = () => 'test-access-token';
  let request;
  backend.UrlFetchApp = {
    fetch(_url, options) {
      request = options;
      return {
        getResponseCode: () => 200,
        getContentText: () => '{"name":"projects/orca-order/messages/1"}',
      };
    },
  };

  backend._sendFcmMessage_('legacy-registration-token', {
    title: 'Notice',
    body: 'A new notice.',
    notification_id: 'notification-legacy',
    channel_id: 'general',
  }, false);

  const message = JSON.parse(request.payload).message;
  assert.equal(message.token, 'legacy-registration-token');
  assert.equal('fid' in message, false);
});

test('FCM errors are categorized without retaining response payloads', () => {
  const backend = loadBackend({
    scriptProperties: {
      FCM_SERVICE_ACCOUNT_JSON: JSON.stringify({
        project_id: 'orca-order',
        client_email: 'sender@example.test',
        private_key: 'not-used-by-this-test',
      }),
    },
  });
  backend._getFcmAccessToken_ = () => 'test-access-token';
  backend.UrlFetchApp = {
    fetch() {
      return {
        getResponseCode: () => 404,
        getContentText: () => JSON.stringify({
          error: {
            status: 'NOT_FOUND',
            details: [{
              '@type': 'type.googleapis.com/google.firebase.fcm.v1.FcmError',
              errorCode: 'UNREGISTERED',
            }],
          },
        }),
      };
    },
  };

  assert.throws(
    () => backend._sendFcmMessage_(
      'do-not-log-this-target',
      { title: 'Test', body: 'Test' },
      false,
    ),
    /FCM_UNREGISTERED_HTTP_404/,
  );
});

test('unexpected exceptions reach the client as a generic SERVER_ERROR with the request id', () => {
  const backend = loadBackend({ role: 'admin' });
  backend._auth = () => { throw new Error('internal sheet detail XYZ'); };
  const response = JSON.parse(backend.doPost({
    postData: { contents: JSON.stringify({ action: 'product_list', token: 'valid-token' }) },
  }).content);
  assert.equal(response.ok, false);
  assert.equal(response.error.code, 'SERVER_ERROR');
  assert.ok(response.request_id);
  assert.ok(!response.error.message.includes('XYZ'));
  assert.ok(!response.message.includes('XYZ'));
});

test('response envelope carries canonical status, data, error, and version', () => {
  const backend = loadBackend();
  const response = JSON.parse(
    backend._apiResponse({ result: 1 }, null, 'request-1').content,
  );
  assert.equal(response.ok, true);
  assert.equal(response.success, true);
  assert.deepEqual(JSON.parse(JSON.stringify(response.data)), { result: 1 });
  assert.equal(response.result, undefined, 'payload keys must not be copied to the root');
  assert.equal(response.error, null);
  assert.equal(response.request_id, 'request-1');
  assert.equal(response.api_version, '1.3.0');
});

test('error envelope carries null data and a structured error', () => {
  const backend = loadBackend();
  const response = JSON.parse(
    backend._apiResponse(
      null,
      backend._apiError('AUTH_REQUIRED', 'Sign in required', false),
      'request-2',
    ).content,
  );
  assert.equal(response.ok, false);
  assert.equal(response.success, false);
  assert.equal(response.data, null);
  assert.deepEqual(
    JSON.parse(JSON.stringify(response.error)),
    { code: 'AUTH_REQUIRED', message: 'Sign in required', retryable: false },
  );
});

test('annual order sequence persists across days and resets only by year', () => {
  const backend = loadBackend();
  const existingOrders = [{ order_number: 'ORD-260101-00007' }];

  assert.equal(
    backend._generateOrderNumber(
      existingOrders,
      new Date('2026-01-02T10:00:00.000Z'),
    ),
    'ORD-260102-00008',
  );
  assert.equal(
    backend._generateOrderNumber(
      existingOrders,
      new Date('2026-01-03T10:00:00.000Z'),
    ),
    'ORD-260103-00009',
  );
  assert.equal(
    backend._generateOrderNumber(
      [],
      new Date('2027-01-01T10:00:00.000Z'),
    ),
    'ORD-270101-00001',
  );
});

test('annual order sequence rejects overflow instead of changing its format', () => {
  const backend = loadBackend({
    scriptProperties: { SEQ_ORD_26: '99999' },
  });
  assert.throws(
    () => backend._generateOrderNumber([], new Date('2026-12-31T23:59:00Z')),
    error => error.code === 'ORDER_SEQUENCE_EXHAUSTED',
  );
});

test('annual SAL sequence is shared across days, recovers safely, and resets by year', () => {
  const backend = loadBackend({
    scriptProperties: { SEQ_SAL_26: '500001', SEQ_ORD_26: '7' },
  });
  const existingInvoices = [{ invoice_number: 'SAL-261115-500009' }];

  assert.equal(
    backend._generateSalesInvoiceNumber_(
      existingInvoices,
      new Date('2026-11-15T10:00:00.000Z'),
    ),
    'SAL-261115-500010',
  );
  assert.equal(
    backend._generateSalesInvoiceNumber_(
      existingInvoices,
      new Date('2026-11-16T10:00:00.000Z'),
    ),
    'SAL-261116-500011',
  );
  assert.equal(
    backend._generateSalesInvoiceNumber_(
      [],
      new Date('2027-01-01T10:00:00.000Z'),
    ),
    'SAL-270101-500001',
  );
  assert.equal(backend.PropertiesService.getScriptProperties()
    .getProperty('SEQ_ORD_26'), '7');
});

test('annual SAL sequence refuses overflow and invalid counters', () => {
  const exhausted = loadBackend({
    scriptProperties: { SEQ_SAL_26: '999999' },
  });
  assert.throws(
    () => exhausted._generateSalesInvoiceNumber_(
      [],
      new Date('2026-12-31T23:59:00Z'),
    ),
    error => error.code === 'SALES_INVOICE_SEQUENCE_EXHAUSTED',
  );

  const invalid = loadBackend({
    scriptProperties: { SEQ_SAL_26: '500000x' },
  });
  assert.throws(
    () => invalid._generateSalesInvoiceNumber_(
      [],
      new Date('2026-12-31T23:59:00Z'),
    ),
    error => error.code === 'SALES_INVOICE_SEQUENCE_INVALID',
  );
});

test('sales invoice create is role-checked, globally numbered and idempotent', () => {
  const backend = loadBackend({
    scriptProperties: {
      SALES_INVOICE_CURRENCY: 'USD',
      SALES_USD_DECIMALS: '2',
      SALES_SYP_DECIMALS: '0',
    },
  });
  let uuid = 0;
  backend._ensureCurrencySchema_ = () => {};
  backend._currencyRateRows_ = () => [{
    id: 'EXR-1',
    rate: 15000,
    base_pair: 'USD_SYP',
    effective_from: '2024-01-01T00:00:00.000Z',
  }];
  backend.Utilities.getUuid = () => `uuid-${++uuid}`;
  const tables = {
    Users: [
      { user_id: 'sales-1', role: 'salesperson', status: 'active' },
      { user_id: 'manager-1', role: 'manager', status: 'active' },
      { user_id: 'accountant-1', role: 'accountant', status: 'active' },
      { user_id: 'admin-1', role: 'admin', status: 'active' },
    ],
    Customers: [
      {
        customer_id: 'customer-1',
        full_name: 'Customer',
        phone: '0123456789',
        status: 'active',
      },
    ],
    Products: [
      {
        code: 'P-1',
        name: 'Part',
        unit_1: 'piece',
        unit_2: 'box',
        factor_2: 2,
        currency: 'USD',
        quantity: 50,
      },
    ],
    Customer_Product_Prices: [],
    App_Settings: [],
    Exchange_Rates: [],
    Orders: [],
    Order_Items: [],
    Sales_Invoices: [],
    Sales_Invoice_Items: [],
    Sales_Invoice_Audit: [],
    Sales_Invoice_Allocations: [],
    Sales_Discounts: [],
    Inventory_Movements: [],
    Payments: [],
  };
  backend._all = name => tables[name] || [];
  backend._add = (name, row) => tables[name].push(row);
  backend._saveCustomerPriceSuggestions_ = records => {
    tables.Customer_Product_Prices.push(...records);
  };
  backend._requireColumns_ = () => {};
  backend._setProductStockQuantity_ = (code, quantity) => {
    tables.Products.find(product => product.code === code).quantity = quantity;
  };
  backend._cashBoxSnapshot_ = () => ({});
  backend._restoreBoxBalance_ = () => {};
  backend._writeSalesPayment_ = (line, input) => {
    const payment = {
      payment_id: `payment-${tables.Payments.length + 1}`,
      order_id: input.invoice_id,
      action_type: input.action_type,
      ...line,
    };
    tables.Payments.push(payment);
    return payment;
  };
  backend._updateByField = (name, field, value, updates) => {
    const row = tables[name].find(item => String(item[field]) === String(value));
    if (!row) return false;
    Object.assign(row, updates);
    return true;
  };
  backend._deleteRowsByField_ = (name, field, value) => {
    tables[name] = tables[name].filter(
      row => String(row[field]) !== String(value),
    );
  };
  const receivedLines = [
    { method: 'cash_usd', amount: 5 },
    { method: 'sham_cash_usd', amount: 5 },
    { method: 'cash_syp', amount: 75000, exchange_rate: 15000 },
    { method: 'sham_cash_syp', amount: 75000, exchange_rate: 15000 },
  ];
  const invoiceBody = {
    client_request_id: 'same-request-id-12345',
    customer_id: 'customer-1',
    items: [{ code: 'P-1', unit: 'box', quantity: 1, unit_price: 20 }],
    discount: 1,
    discount_reason: 'حسم تجاري',
    received_lines: receivedLines,
    refunded_lines: [{ method: 'cash_usd', amount: 1 }],
  };

  const salespersonInvoice = backend._handleCreateSalesInvoiceV2(
    invoiceBody,
    { user_id: 'sales-1', role: 'salesperson' },
  );
  assert.match(salespersonInvoice.invoice_number, /^SAL-\d{6}-500001$/);
  assert.equal(salespersonInvoice.invoice.created_by_role, 'salesperson');
  assert.equal(salespersonInvoice.invoice.seller_id, 'sales-1');
  assert.equal(salespersonInvoice.financial_status, 'paid');
  assert.equal(salespersonInvoice.total_received_usd, 20);
  assert.equal(salespersonInvoice.total_refunded_usd, 1);
  assert.equal(salespersonInvoice.net_paid_usd, 19);
  assert.equal(tables.Payments.length, 5);
  assert.equal(tables.Products[0].quantity, 48);
  assert.equal(tables.Inventory_Movements[0].quantity, 2);
  assert.equal(tables.Sales_Discounts[0].amount, 1);
  assert.equal(tables.Sales_Discounts[0].account_code, 'SALES-DISCOUNT');
  assert.equal(tables.Sales_Invoice_Items[0].unit, 'box');
  assert.equal(tables.Customer_Product_Prices.length, 1);
  assert.equal(tables.Customer_Product_Prices[0].unit_factor, 2);
  assert.equal(tables.Customer_Product_Prices[0].unit_price, 20);
  assert.equal(tables.Customer_Product_Prices[0].source_type, 'invoice');

  const duplicate = backend._handleCreateSalesInvoiceV2(
    invoiceBody,
    { user_id: 'sales-1', role: 'salesperson' },
  );
  assert.equal(duplicate.duplicate, true);
  assert.equal(duplicate.invoice_number, salespersonInvoice.invoice_number);
  assert.equal(tables.Sales_Invoices.length, 1);
  assert.equal(tables.Payments.length, 5);
  assert.equal(tables.Inventory_Movements.length, 1);
  assert.equal(tables.Products[0].quantity, 48);
  const searchResults = backend._handleListSalesInvoicesV2(
    { query: salespersonInvoice.invoice_number.slice(0, 10) },
    { user_id: 'admin-1', role: 'admin' },
  );
  assert.equal(searchResults.invoices.length, 1);
  assert.equal(
    searchResults.invoices[0].invoice_number,
    salespersonInvoice.invoice_number,
  );
  assert.equal(searchResults.invoices[0].phone, '0123456789');

  for (const [userId, role] of [
    ['manager-1', 'manager'],
    ['accountant-1', 'accountant'],
    ['admin-1', 'admin'],
  ]) {
    const result = backend._handleCreateSalesInvoiceV2(
      {
        ...invoiceBody,
        client_request_id: `${role}-request-123456`,
        received_lines: [],
        refunded_lines: [],
        discount: 0,
      },
      { user_id: userId, role },
    );
    assert.match(result.invoice_number, /^SAL-\d{6}-50000[234]$/);
    assert.equal(result.invoice.created_by, userId);
    assert.equal(result.invoice.created_by_role, role);
    assert.equal(result.invoice.seller_id, '');
  }
  assert.equal(tables.Products[0].quantity, 42);

  const numberBeforeVoid = salespersonInvoice.invoice_number;
  backend._handleVoidSalesInvoice(
    {
      invoice_id: salespersonInvoice.invoice_id,
      reason: 'duplicate sale',
      client_request_id: 'void-request-123456',
    },
    { user_id: 'admin-1', role: 'admin' },
  );
  assert.equal(tables.Products[0].quantity, 44);
  assert.equal(
    tables.Sales_Invoices[0].invoice_number,
    numberBeforeVoid,
  );
  assert.equal(tables.Payments.length, 5);

  assert.throws(
    () => backend._handleCreateSalesInvoiceV2(
      {
        ...invoiceBody,
        client_request_id: 'rejected-role-request-123',
      },
      { user_id: 'customer-1', role: 'customer' },
    ),
    error => error.message.includes('ليست لديك الصلاحية'),
  );
  assert.equal(tables.Products[0].quantity, 44);
});

test('reservations and approvals count unit factors in base units', () => {
  const backend = loadBackend({ role: 'admin' });
  const tables = {
    Products: [{ code: 'P-1', quantity: 30, unit_1: 'piece', unit_2: 'box', factor_2: 12 }],
    Orders: [{
      order_id: 'O-1', status: 'approved', reservation_status: 'reserved',
      reserved_at: new Date().toISOString(),
    }],
    Order_Items: [{
      order_id: 'O-1', code: 'P-1', unit: 'box', unit_factor: 12,
      quantity_requested: 2, quantity_approved: '', status: 'approved',
    }],
  };
  backend._all = name => tables[name] || [];

  const summary = backend._reservationSummaryByCode_();
  assert.equal(summary['P-1'].reserved_quantity, 24);
  assert.equal(summary['P-1'].available_for_sale, 6);

  const order = tables.Orders[0];
  assert.doesNotThrow(() => backend._ensureOrderReservationAvailable_(
    order, [{ code: 'P-1', unit_factor: 12, quantity_approved: 2 }],
  ));
  assert.throws(
    () => backend._ensureOrderReservationAvailable_(
      order, [{ code: 'P-1', unit_factor: 12, quantity_approved: 3 }],
    ),
    error => error.code === 'INSUFFICIENT_STOCK',
  );
});

test('sales return receipt restocks base units and replays idempotently', () => {
  const backend = loadBackend({ role: 'accountant' });
  const tables = {
    Products: [{ code: 'P-1', quantity: 10 }],
    Sales_Returns: [{
      return_id: 'RET-1', status: 'settled', original_invoice_id: 'INV-1',
      source_type: 'sales_invoice', original_order_id: '', received_at: '',
    }],
    Sales_Return_Items: [{
      return_item_id: 'RI-1', return_id: 'RET-1', code: 'P-1', quantity: 3,
      unit_factor: 2, received_quantity: 0, disposition: 'restock',
    }],
    Inventory_Movements: [],
    Sales_Invoice_Audit: [],
  };
  const find = (name, field, value) =>
    tables[name].find(row => String(row[field]) === String(value)) || null;
  backend._handleSalesReturnRequireRole_ = () => {};
  backend._salesReturnRequireSchema_ = () => {};
  backend._salesReturnSource_ = () => ({ stock_source: 'central', seller_id: '' });
  backend._salesReturnFind_ = find;
  backend._salesReturnRows_ = name => tables[name] || [];
  backend._setProductStockQuantity_ = (code, quantity) => {
    find('Products', 'code', code).quantity = quantity;
  };
  backend._add = (name, row) => tables[name].push(row);
  backend._updateByField = (name, field, value, updates) => {
    const row = find(name, field, value);
    if (!row) return false;
    Object.assign(row, updates);
    return true;
  };
  backend._salesReturnAppendAudit_ = () => {};
  backend.LockService = {
    getScriptLock: () => ({ tryLock: () => true, releaseLock() {} }),
  };
  backend.generateId = prefix => `${prefix}-1`;
  const user = { user_id: 'accountant-1', username: 'acc', role: 'accountant' };
  const requestId = 'receive-request-12345';

  backend._handleReceiveSalesReturn_({
    return_item_id: 'RI-1', quantity: 2, client_request_id: requestId,
  }, user);

  assert.equal(tables.Products[0].quantity, 14);
  assert.equal(tables.Inventory_Movements[0].quantity, 4);
  assert.equal(tables.Sales_Return_Items[0].received_quantity, 2);

  const replay = backend._handleReceiveSalesReturn_({
    return_item_id: 'RI-1', quantity: 2, client_request_id: requestId,
  }, user);
  assert.equal(replay.duplicate, true);
  assert.equal(tables.Products[0].quantity, 14);
  assert.equal(tables.Inventory_Movements.length, 1);

  assert.throws(
    () => backend._handleReceiveSalesReturn_({
      return_item_id: 'RI-1', quantity: 1, client_request_id: requestId,
    }, user),
    error => error.message.includes('مستخدم لعملية مختلفة'),
  );
});

test('sales return receipt cannot exceed the net sold quantity of its order', () => {
  const backend = loadBackend({ role: 'accountant' });
  const tables = {
    Products: [{ code: 'P-1', quantity: 10 }],
    Sales_Returns: [{
      return_id: 'RET-1', status: 'settled', original_order_id: 'ORD-1',
      original_invoice_id: '', source_type: 'order', received_at: '',
    }],
    Sales_Return_Items: [{
      return_item_id: 'RI-1', return_id: 'RET-1', code: 'P-1', quantity: 3,
      unit_factor: 1, received_quantity: 0, disposition: 'restock',
    }],
    Inventory_Movements: [
      { movement_id: 'MV-1', type: 'sale', reference_id: 'ORD-1', code: 'P-1', quantity: 2, is_correction: 'false' },
    ],
    Sales_Invoice_Audit: [],
  };
  const find = (name, field, value) =>
    tables[name].find(row => String(row[field]) === String(value)) || null;
  backend._handleSalesReturnRequireRole_ = () => {};
  backend._salesReturnRequireSchema_ = () => {};
  backend._salesReturnSource_ = () => ({ stock_source: 'central', seller_id: '' });
  backend._salesReturnFind_ = find;
  backend._salesReturnRows_ = name => tables[name] || [];
  backend._setProductStockQuantity_ = (code, quantity) => {
    find('Products', 'code', code).quantity = quantity;
  };
  backend._add = (name, row) => tables[name].push(row);
  backend._updateByField = (name, field, value, updates) => {
    const row = find(name, field, value);
    if (!row) return false;
    Object.assign(row, updates);
    return true;
  };
  backend._salesReturnAppendAudit_ = () => {};
  backend.LockService = { getScriptLock: () => ({ tryLock: () => true, releaseLock() {} }) };
  backend.generateId = prefix => `${prefix}-1`;
  const user = { user_id: 'accountant-1', username: 'acc', role: 'accountant' };

  assert.throws(
    () => backend._handleReceiveSalesReturn_({
      return_item_id: 'RI-1', quantity: 3, client_request_id: 'receive-over-net-0001',
    }, user),
    error => error.code === 'SALES_RETURN_EXCEEDS_NET_SOLD',
  );
  assert.equal(tables.Products[0].quantity, 10);
  assert.equal(tables.Inventory_Movements.length, 1);

  backend._handleReceiveSalesReturn_({
    return_item_id: 'RI-1', quantity: 2, client_request_id: 'receive-within-net-0002',
  }, user);
  assert.equal(tables.Products[0].quantity, 12);
});

test('sales return source rejects cancelled or deleted orders', () => {
  const backend = loadBackend({ role: 'accountant' });
  backend._salesReturnFind_ = (name, field, value) =>
    name === 'Orders' ? { order_id: value, status: 'cancelled', currency: 'USD', total: 10 } : null;
  assert.throws(
    () => backend._salesReturnSource_('order', 'ORD-1'),
    error => error.code === 'SALES_RETURN_INVALID',
  );
});

test('sales return handlers return BUSY when the lock is unavailable', () => {
  const backend = loadBackend({ role: 'accountant' });
  backend._handleSalesReturnRequireRole_ = () => {};
  backend._salesReturnRequireSchema_ = () => {};
  backend.LockService = { getScriptLock: () => ({ tryLock: () => false, releaseLock() {} }) };
  assert.throws(
    () => backend._handleReceiveSalesReturn_({
      return_item_id: 'RI-1', quantity: 1, client_request_id: 'receive-busy-0001',
    }, { user_id: 'accountant-1', role: 'accountant' }),
    error => error.code === 'BUSY' && error.retryable === true,
  );
});

test('sales return router hides unexpected internal error messages', () => {
  const backend = loadBackend({ role: 'accountant' });
  backend._validateApplicationSecret_ = () => {};
  backend._ensureSecuritySheets_ = () => {};
  backend._auth = () => ({ user_id: 'accountant-1', role: 'accountant', must_change_password: false });
  backend._handleReceiveSalesReturn_ = () => { throw new Error('Sheet internals: Sales_Return_Items!F7'); };
  const response = JSON.parse(backend.doPost({
    postData: { contents: JSON.stringify({ action: 'sales_return_receive', token: 't' }) },
  }).content);
  assert.equal(response.success, false);
  assert.equal(response.error.code, 'SALES_RETURN_FAILED');
  assert.ok(!response.error.message.includes('Sheet internals'));
});

test('order cancellation writes by actual sheet headers and is idempotent', () => {
  const backend = loadBackend({ role: 'admin' });
  const headers = [
    'order_id',
    'customer_id',
    'customer_name',
    'status',
    'cancellation_reason',
    'created_at',
    'updated_at',
    'cancelled_at',
    'cancelled_by',
    'reservation_status',
    'reservation_released_at',
    'reservation_released_by',
    'reservation_release_reason',
  ];
  const row = [
    'order-1',
    'customer-1',
    'Customer',
    'pending',
    '',
    '',
    '',
    '',
    '',
    '',
    '',
    '',
    '',
  ];
  const writes = [];
  backend._all = name => {
    if (name === 'Orders') {
      return [{
        order_id: row[0],
        customer_id: row[1],
        status: row[3],
        order_number: 'ORD-260101-00001',
      }];
    }
    return [];
  };
  const sheetData = [headers, Array(headers.length).fill(''), row];
  const sheet = gridSheet(sheetData, (rowNumber, columnNumber, value) => {
    writes.push({ rowNumber, columnNumber, value });
  });
  backend._ss = () => ({ getSheetByName: () => sheet });
  backend._getHeaders = () => headers;
  backend.generateId = prefix => `${prefix}-A2600000001`;
  let reversals = 0;
  backend._reverseOrderInventoryForCancellation_ = () => reversals++;
  backend._add = () => {};
  backend._sendNotificationToRoles = () => {};
  backend._sendNotification = () => {};

  const user = { user_id: 'admin-1', role: 'admin' };
  const first = backend._handleCancelOrder(
    { order_id: 'order-1', reason: 'duplicate' },
    user,
  );
  const second = backend._handleCancelOrder(
    { order_id: 'order-1', reason: 'duplicate' },
    user,
  );

  assert.equal(first.status, 'cancelled');
  assert.equal(second.is_duplicate, true);
  assert.equal(row[1], 'customer-1');
  assert.equal(row[3], 'cancelled');
  assert.equal(row[4], 'duplicate');
  assert.equal(reversals, 1);
  assert.ok(writes.every(write => write.rowNumber === 3));
});

test('posted order cancellation reverses its financial posting under the same posting id', () => {
  const backend = loadBackend({ role: 'admin' });
  const headers = [
    'order_id', 'customer_id', 'status', 'cancellation_reason', 'cancelled_at',
    'cancelled_by', 'updated_at', 'reservation_status', 'reservation_released_at',
    'reservation_released_by', 'reservation_release_reason', 'financial_posting_status',
  ];
  const row = ['order-9', 'customer-9', 'approved', '', '', '', '', 'consumed', '', '', '', 'posted'];
  const order = {
    order_id: 'order-9', customer_id: 'customer-9', customer_name: 'Customer',
    order_number: 'ORD-9', status: 'approved', posting_id: 'PST-9',
    financial_posting_id: 'PST-9', financial_posting_status: 'posted',
    currency: 'USD', subtotal: 100, discount: 5,
  };
  const discounts = [{
    discount_entry_id: 'DSC-1', source_type: 'order', source_id: 'order-9',
    entry_type: 'sale_discount', amount: 5, currency: 'USD', discount_type: 'amount',
    discount_input: '5', subtotal: 100, net_total: 95, customer_id: 'customer-9',
    customer_name: 'Customer',
  }];
  let payments = [];
  backend._all = name => {
    if (name === 'Orders') return [order];
    if (name === 'Payments') return payments;
    if (name === 'Sales_Discounts') return discounts;
    return [];
  };
  const sheetData = [headers, row];
  const sheet = gridSheet(sheetData);
  backend._ss = () => ({ getSheetByName: () => sheet });
  backend._getHeaders = () => headers;
  backend._requireColumns_ = () => {};
  backend._salesCurrencyDecimals_ = () => 2;
  backend.generateId = prefix => `${prefix}-A2600000003`;
  let reversals = 0;
  backend._reverseOrderInventoryForCancellation_ = () => reversals++;
  const adds = [];
  backend._add = (name, entry) => adds.push({ name, row: entry });
  backend._sendNotificationToRoles = () => {};
  backend._sendNotification = () => {};

  const user = { user_id: 'admin-1', role: 'admin' };
  payments = [{ payment_id: 'PAY-1', order_id: 'order-9', reversal_of: '' }];
  assert.throws(
    () => backend._handleCancelOrder({ order_id: 'order-9', reason: 'duplicate' }, user),
    error => error.code === 'ORDER_HAS_PAYMENTS',
  );
  assert.equal(reversals, 0);
  assert.equal(row[2], 'approved');

  payments = [];
  const result = backend._handleCancelOrder({ order_id: 'order-9', reason: 'duplicate' }, user);
  assert.equal(result.status, 'cancelled');
  assert.equal(row[2], 'cancelled');
  assert.equal(row[11], 'reversed');
  const reversal = adds.find(entry => entry.name === 'Sales_Discounts').row;
  assert.equal(reversal.invoice_id, 'PST-9');
  assert.equal(reversal.amount, -5);
  assert.equal(reversal.reversal_of, 'DSC-1');
  assert.equal(reversal.entry_type, 'order_discount_reversal');
  assert.ok(adds.some(entry =>
    entry.name === 'Audit_Log' && entry.row.action === 'REVERSE_ORDER_FINANCIAL_AT_CANCEL'
  ));
});

test('order deletion rejects posted orders and keys its update by order_id', () => {
  const backend = loadBackend({ role: 'admin' });
  const orders = [
    { order_id: 'posted-1', status: 'approved', posting_id: 'PST-1', order_number: 'P' },
    { order_id: 'draft-1', status: 'pending', financial_posting_status: 'pending', order_number: 'D' },
  ];
  backend._all = name => (name === 'Orders' ? orders : []);
  backend._requireColumns_ = () => {};
  let reversals = 0;
  backend._reverseOrderInventoryForCancellation_ = () => reversals++;
  const keyedUpdates = [];
  backend._updateByField = (sheet, keyField, keyValue, updates) => {
    keyedUpdates.push({ sheet, keyField, keyValue, updates });
    return true;
  };
  const audits = [];
  backend._add = (name, row) => audits.push({ name, row });
  backend.generateId = prefix => `${prefix}-A2600000002`;
  backend._ss = () => { throw new Error('sheet must not be written directly'); };

  const user = { user_id: 'admin-1', role: 'admin' };
  assert.throws(
    () => backend._handleDeleteOrder({ order_id: 'posted-1' }, user),
    error => error.code === 'INVALID_STATE',
  );
  assert.equal(reversals, 0);
  assert.equal(keyedUpdates.length, 0);

  const result = backend._handleDeleteOrder({ order_id: 'draft-1', reason: 'duplicate' }, user);
  assert.equal(result.success, true);
  assert.equal(reversals, 1);
  assert.equal(keyedUpdates[0].keyField, 'order_id');
  assert.equal(keyedUpdates[0].keyValue, 'draft-1');
  assert.equal(keyedUpdates[0].updates.status, 'deleted');
  assert.equal(audits[0].row.action, 'DELETE_ORDER');
});

test('mark-as-read writes flags to the order row matched by id past blank rows', () => {
  const backend = loadBackend({ role: 'manager' });
  const headers = ['order_id', 'status', 'is_read', 'is_new'];
  const sheetData = [headers, ['', '', '', ''], ['order-7', 'approved', '', 'true']];
  const writes = [];
  backend._all = name => (name === 'Orders' ? [{ order_id: 'order-7' }] : []);
  backend._getHeaders = () => headers;
  const sheet = gridSheet(sheetData, (rowNumber, columnNumber, value) => {
    writes.push({ rowNumber, columnNumber, value });
  });
  backend._ss = () => ({ getSheetByName: () => sheet });

  const user = { user_id: 'manager-1', role: 'manager' };
  assert.equal(backend._handleMarkOrderAsRead({ order_id: 'order-7' }, user).success, true);
  assert.deepEqual(writes.map(write => write.rowNumber), [3, 3]);
  assert.equal(sheetData[2][2], 'true');
  assert.equal(sheetData[2][3], 'false');
  assert.throws(
    () => backend._handleMarkOrderAsRead({ order_id: 'missing' }, user),
    error => error.code === 'ORDER_NOT_FOUND',
  );
});

test('reservation release rejects orders whose reservation was consumed by approval', () => {
  const backend = loadBackend({ role: 'admin' });
  const order = { order_id: 'order-5', status: 'approved', reservation_status: 'consumed' };
  backend._all = name => (name === 'Orders' ? [order] : []);
  backend._requireColumns_ = () => {};
  let updates = 0;
  backend._updateByField = () => { updates++; return true; };

  assert.throws(
    () => backend._handleReleaseOrderReservation_(
      { order_id: 'order-5', reason: 'manual release' },
      { user_id: 'admin-1', role: 'admin' },
    ),
    error => error.code === 'INVALID_STATE',
  );
  assert.equal(updates, 0);
});

test('SYP order value reads canonical exchange_rate_used with legacy rate fallback', () => {
  const backend = loadBackend();
  const sypOrder = {
    order_id: 'syp-1',
    currency: 'SYP',
    subtotal: 120000,
    discount: 0,
    exchange_rate_used: 12000,
  };
  assert.equal(backend._orderNetTotalUsd_(sypOrder, []), 10);
  assert.equal(
    backend._orderNetTotalUsd_({ ...sypOrder, exchange_rate_used: '', rate_syp_per_usd: 12000 }, []),
    10,
  );
  assert.equal(backend._orderNetTotalUsd_({ ...sypOrder, exchange_rate_used: '' }, []), null);
});

test('inventory reservations preserve physical stock and prioritize confirmed orders', () => {
  const backend = loadBackend();
  backend._all = name => {
    if (name === 'Products') {
      return [{
        code: 'A',
        quantity: 10,
        isolated_quantity: 1,
        damaged_quantity: 1,
        expected_inbound_quantity: 7,
      }];
    }
    if (name === 'Orders') {
      return [
        {
          order_id: 'pending-first',
          status: 'pending',
          reservation_status: 'reserved',
          created_at: '2026-01-01T10:00:00.000Z',
        },
        {
          order_id: 'confirmed-later',
          status: 'customer_confirmed',
          reservation_status: 'reserved',
          created_at: '2026-01-02T10:00:00.000Z',
        },
      ];
    }
    if (name === 'Order_Items') {
      return [
        { order_id: 'pending-first', code: 'A', quantity_requested: 8 },
        { order_id: 'confirmed-later', code: 'A', quantity_requested: 5 },
      ];
    }
    return [];
  };

  const summary = backend._reservationSummaryByCode_().A;
  assert.equal(summary.physical_quantity, 10);
  assert.equal(summary.saleable_physical_quantity, 8);
  assert.equal(summary.reserved_quantity, 13);
  assert.equal(summary.allocated_by_order['confirmed-later'], 5);
  assert.equal(summary.allocated_by_order['pending-first'], 3);
  assert.equal(summary.available_for_sale, 0);
  assert.equal(summary.reservation_shortage_quantity, 5);
  assert.equal(summary.expected_inbound_quantity, 7);
});

test('shelf locations are audited, normalized and restricted to inventory roles', () => {
  const backend = loadBackend({ role: 'admin' });
  const product = { code: 'P-1', shelf_location: 'Old spot', version: 3 };
  const audit = [];
  backend._all = name => name === 'Products' ? [product] : [];
  backend._requireColumns_ = () => {};
  backend._updateByField = (name, field, key, updates) => {
    assert.equal(name, 'Products');
    assert.equal(field, 'code');
    assert.equal(key, 'P-1');
    Object.assign(product, updates);
  };
  backend._add = (name, row) => {
    if (name === 'Audit_Log') audit.push(row);
  };
  backend.generateId = prefix => `${prefix}-shelf-test`;
  backend.SpreadsheetApp.flush = () => {};

  assert.ok(backend.H.Products.includes('shelf_location'));
  const result = backend._handleUpdateProductLocation_(
    { code: 'P-1', shelf_location: '  Aisle   3  - Shelf B ' },
    { user_id: 'warehouse-1', role: 'warehouse' },
  );
  assert.equal(result.shelf_location, 'Aisle 3 - Shelf B');
  assert.equal(product.version, 4);
  assert.equal(audit.length, 1);
  assert.equal(audit[0].action, 'PRODUCT_SHELF_LOCATION_UPDATED');
  assert.deepEqual(JSON.parse(audit[0].details), {
    before: { shelf_location: 'Old spot' },
    after: { shelf_location: 'Aisle 3 - Shelf B' },
  });
  const staffProduct = backend._serializeProductForRole(
    product, 'warehouse', '', '', false, null,
  );
  const customerProduct = backend._serializeProductForRole(
    product, 'customer', '', '', false, null,
  );

  const cleared = backend._handleUpdateProductLocation_(
    { code: 'P-1', shelf_location: ' \t ' },
    { user_id: 'warehouse-1', role: 'warehouse' },
  );
  assert.equal(cleared.shelf_location, '');
  assert.equal(product.shelf_location, '');
  assert.equal(audit.length, 2);

  assert.throws(
    () => backend._handleUpdateProductLocation_(
      { code: 'P-1', shelf_location: 'x'.repeat(61) },
      { user_id: 'admin-1', role: 'admin' },
    ),
    error => error.code === 'INVALID_SHELF_LOCATION',
  );
  assert.throws(
    () => backend._handleUpdateProductLocation_(
      { code: 'P-1', shelf_location: 'Aisle 4' },
      { user_id: 'sales-1', role: 'salesperson' },
    ),
    error => error.message.includes('ليست لديك الصلاحية'),
  );

  assert.equal(staffProduct.shelf_location, 'Aisle 3 - Shelf B');
  assert.equal(Object.hasOwn(customerProduct, 'shelf_location'), false);
});

test('currency settings are shared, historically recorded and admin-only to edit', () => {
  const backend = loadBackend();
  const tables = {
    App_Settings: [],
    Exchange_Rates: [],
    Audit_Log: [],
  };
  backend._all = name => tables[name] || [];
  backend._add = (name, row) => {
    if (!tables[name]) tables[name] = [];
    tables[name].push(row);
  };
  backend._updateByField = (name, field, value, updates) => {
    const row = (tables[name] || []).find(
      item => String(item[field]) === String(value),
    );
    if (!row) return false;
    Object.assign(row, updates);
    return true;
  };
  backend._ensureCurrencySchema_ = () => {};
  backend.generateId = prefix => `${prefix}-${tables.Exchange_Rates.length + 1}`;
  let tick = 0;
  backend._now = () => new Date(Date.UTC(2024, 0, 1) + tick++ * 1000).toISOString();

  const admin = { user_id: 'admin-1', username: 'admin', role: 'admin' };
  assert.throws(
    () => backend._handleCurrencySettingsGet_(admin),
    error => error.code === 'EXCHANGE_RATE_NOT_CONFIGURED',
  );
  assert.equal(tables.Exchange_Rates.length, 0);
  backend._handleCurrencySettingsUpdate_({
    base_currency: 'SYP',
    exchange_rate: 15000,
    customer_display_currency: 'SYP',
    rounding: 1,
  }, admin);
  const defaults = backend._handleCurrencySettingsGet_(admin).settings;
  assert.deepEqual(JSON.parse(JSON.stringify(defaults)), {
    base_currency: 'SYP',
    exchange_rate: 15000,
    customer_display_currency: 'SYP',
    rounding: 1,
  });
  assert.equal(tables.Exchange_Rates.length, 1);
  assert.equal(tables.Exchange_Rates[0].base_pair, 'USD_SYP');

  backend._handleCurrencySettingsUpdate_({
    base_currency: 'USD',
    exchange_rate: 16000,
    customer_display_currency: 'USD',
    rounding: 500,
  }, admin);
  assert.equal(tables.Exchange_Rates.length, 2);
  assert.equal(tables.Exchange_Rates[0].rate, 15000);
  assert.equal(tables.Exchange_Rates[1].rate, 16000);
  assert.equal(backend._handleCurrencySettingsGet_(admin).settings.exchange_rate, 16000);
  assert.equal(backend._handleExchangeRateHistory_(admin).rates.length, 2);

  assert.throws(
    () => backend._handleCurrencySettingsUpdate_({
      base_currency: 'USD',
      exchange_rate: 17000,
      customer_display_currency: 'USD',
      rounding: 1,
    }, { user_id: 'manager-1', role: 'manager' }),
    error => error.message.includes('ليست لديك الصلاحية'),
  );
  assert.throws(
    () => backend._handleExchangeRateHistory_({
      user_id: 'manager-1',
      role: 'manager',
    }),
    error => error.message.includes('ليست لديك الصلاحية'),
  );
});

test('stocktake sessions persist matching counts and replay idempotently', () => {
  const backend = loadBackend({ role: 'warehouse' });
  const sessions = [];
  const items = [];
  const products = [
    { code: 'A', name: 'Product A', quantity: 5, version: 2 },
    { code: 'B', name: 'Product B', quantity: 3, version: 4 },
  ];
  backend._needRole = (user, roles) => {
    assert.ok(roles.includes(user.role));
  };
  backend._ensureFeatureSheets_ = () => {};
  backend._requireColumns_ = () => {};
  backend._ensureProductVersionColumn_ = () => {};
  backend._ss = () => ({ getSheetByName: () => ({}) });
  backend._all = name => {
    if (name === 'Products') return products;
    if (name === 'Stocktake_Sessions') return sessions;
    if (name === 'Stocktake_Items') return items;
    return [];
  };
  backend._appendStocktakeItemRows_ = rows => items.push(...rows);
  backend._add = (name, row) => {
    if (name === 'Stocktake_Sessions') sessions.push(row);
  };
  backend._now = () => '2026-12-21T00:00:00.000Z';
  backend.writeAudit = () => {};

  const user = {
    user_id: 'warehouse-1',
    username: 'warehouse',
    full_name: 'Warehouse User',
    role: 'warehouse',
  };
  const request = {
    request_id: 'stocktake-request-1',
    note: 'Cycle count',
    items: [
      {
        code: 'A',
        base_quantity: 5,
        counted_quantity: 5,
        expected_version: 2,
      },
      {
        code: 'B',
        base_quantity: 3,
        counted_quantity: 4,
        expected_version: 3,
      },
    ],
  };
  const created = backend._handleCreateStocktakeSession_(request, user);
  assert.equal(created.success, true);
  assert.equal(created.duplicate, false);
  assert.equal(created.item_count, 2);
  assert.equal(created.matched_count, 1);
  assert.equal(created.difference_count, 1);
  assert.equal(created.conflict_count, 1);
  assert.equal(sessions.length, 1);
  assert.equal(items.length, 2);
  assert.equal(items.find(row => row.code === 'A').difference, 0);
  assert.equal(items.find(row => row.code === 'B').version_changed, true);

  const replay = backend._handleCreateStocktakeSession_(request, user);
  assert.equal(replay.duplicate, true);
  assert.equal(replay.stocktake_id, created.stocktake_id);
  assert.equal(sessions.length, 1);
  assert.equal(items.length, 2);

  assert.throws(
    () => backend._handleCreateStocktakeSession_({
      ...request,
      note: 'Different note',
    }, user),
    error => error.code === 'REQUEST_ID_CONFLICT',
  );

  const staleQuantity = backend._handleCreateStocktakeSession_({
    request_id: 'stocktake-stale-quantity',
    note: 'Cycle count',
    items: [{ code: 'A', base_quantity: 4, counted_quantity: 8, expected_version: 2 }],
  }, user);
  assert.equal(staleQuantity.conflict_count, 1);
  assert.equal(items.find(row => row.request_id === 'stocktake-stale-quantity').version_changed, true);

  products.push({ code: 'A', name: 'Duplicate', quantity: 5, version: 2 });
  const duplicate = backend._handleCreateStocktakeSession_({
    request_id: 'stocktake-duplicate',
    note: 'Cycle count',
    items: [{ code: 'A', base_quantity: 5, counted_quantity: 8, expected_version: 2 }],
  }, user);
  assert.equal(duplicate.conflict_count, 1);
  const plan = backend._planStockBatch_([{
    code: 'A', operation: 'set', quantity: 8, expected_version: 2, reason: 'Count',
  }], products, {}, { conflictPolicy: 'abort' });
  assert.equal(plan.lines.length, 0);
  assert.match(plan.errors[0].message, /مكرر/);
  const staleBatch = backend._planStockBatch_([{
    code: 'A', operation: 'set', quantity: 8, base_quantity: 4,
    expected_version: 2, reason: 'Count',
  }], [products[0]], {}, { conflictPolicy: 'abort' });
  assert.equal(staleBatch.lines.length, 0);
  assert.equal(staleBatch.conflicts.length, 1);
  assert.equal(staleBatch.conflicts[0].server_quantity, 5);

  assert.throws(() => backend._handleCreateStocktakeSession_({
    request_id: 'stocktake-nonphysical',
    note: 'Cycle count',
    items: [{
      code: 'A', base_quantity: 0, counted_quantity: 1,
      expected_version: 2, target_field: 'damaged_quantity',
    }],
  }, user), error => error.code === 'INVALID_STOCKTAKE_ITEM');
  const parsed = backend._parseStockBatchItems_({
    items: [{ code: 'A', operation: 'set', quantity: 1,
      expected_version: 2, reason: 'Count', target_field: 'damaged_quantity' }],
  });
  assert.equal(backend._validateStockBatchItems_(parsed).length, 1);
  const rejected = backend._commitStockBatch_({
    items: parsed, batchId: 'batch', conflictPolicy: 'abort',
  });
  assert.equal(rejected.status, 'rejected_validation');
});

test('inventory movements paginate in newest-first order with signed deltas', () => {
  const backend = loadBackend({ role: 'warehouse' });
  const rows = [
    { movement_id: 'M1', code: 'A', type: 'sale', quantity: 2, created_at: '2026-03-01' },
    { movement_id: 'M2', code: 'A', type: 'sales_return', quantity: 1, created_at: '2026-03-02' },
    { movement_id: 'M3', code: 'A', type: 'correction', quantity: 4, created_at: '2026-03-03' },
    { movement_id: 'M4', code: 'A', type: 'receipt', quantity: 3, created_at: '2026-03-04' },
    { movement_id: 'M5', code: 'B', type: 'sale', quantity: 1, created_at: '2026-03-05' },
  ];
  backend._needRole = (user, roles) => {
    assert.ok(roles.includes(user.role));
  };
  backend._all = name => {
    if (name === 'Inventory_Movements') return rows;
    if (name === 'Stock_Batches') {
      return [{
        batch_id: 'BATCH-1',
        result_json: JSON.stringify({
          applied: [{
            code: 'A',
            previous_quantity: 8,
            next_quantity: 12,
          }],
        }),
      }];
    }
    return [];
  };

  const first = backend._handleGetInventoryMovements({
    code: 'A',
    page: 1,
    page_size: 2,
  }, { role: 'warehouse' });
  assert.deepEqual(first.movements.map(row => row.movement_id), ['M4', 'M3']);
  assert.equal(first.movements[0].delta, 3);
  assert.equal(first.movements[1].delta, null);
  assert.equal(first.total, 4);
  assert.equal(first.has_more, true);

  rows[2].reference_id = 'BATCH-1';
  const second = backend._handleGetInventoryMovements({
    code: 'A',
    page: 2,
    page_size: 2,
  }, { role: 'warehouse' });
  assert.deepEqual(second.movements.map(row => row.movement_id), ['M2', 'M1']);
  assert.equal(second.movements[0].delta, 1);
  assert.equal(second.movements[1].delta, -2);
  assert.equal(second.has_more, false);
});

test('audit serialization redacts sensitive keys, inline credentials, and unknown statuses', () => {
  const backend = loadBackend();
  const safe = JSON.parse(backend._auditStringify_({
    password: 'pass-value',
    nested: { access_token: 'token-value', name: 'Visible' },
    note: 'Authorization: bearer-secret user@example.com',
  }));
  assert.equal(safe.password, '[مخفي]');
  assert.equal(safe.nested.access_token, '[مخفي]');
  assert.equal(safe.nested.name, 'Visible');
  assert.match(safe.note, /\[محجوب\]/);
  assert.doesNotMatch(safe.note, /bearer-secret|user@example\.com/);
  assert.equal(backend._auditStatusOf_({ status: '' }), 'unknown');
  assert.equal(backend._auditStatusOf_({ status: 'pending-review' }), 'pending-review');
  assert.equal(backend._auditStatusOf_({ status: 'failed' }), 'failed');
});

test('security session response marks only the authenticated session as current', () => {
  const backend = loadBackend();
  const currentHash = backend._sessionTokenHash_('admin-session-token');
  backend._needRole = (user, roles) => assert.ok(roles.includes(user.role));
  backend._all = name => {
    if (name === 'Users') {
      return [{
        user_id: 'admin-1',
        username: 'admin',
        full_name: 'Admin',
        role: 'admin',
        status: 'active',
      }];
    }
    if (name === 'Sessions') {
      return [
        {
          session_id: 'current-session',
          user_id: 'admin-1',
          token_hash: currentHash,
          device_name: 'Current device',
          active: true,
        },
        {
          session_id: 'other-session',
          user_id: 'admin-1',
          token_hash: 'another-hash',
          device_name: 'Other device',
          active: true,
        },
      ];
    }
    return [];
  };
  backend._ss = () => ({
    getSheetByName: () => ({ getLastRow: () => 0 }),
  });

  const response = backend._handleSecuritySessionsList_(
    { role: 'admin' },
    'admin-session-token',
  );
  assert.equal(response.users[0].sessions[0].is_current, true);
  assert.equal(response.users[0].sessions[1].is_current, false);
});

test('voids are blocked by active sales returns and allow rejected-only returns', () => {
  const backend = loadBackend();
  let returns = [];
  backend._all = name => name === 'Sales_Returns' ? returns : [];
  returns = [{ return_id: 'RET-1', original_invoice_id: 'INV-1', status: 'rejected' }];
  assert.doesNotThrow(() => backend._assertNoActiveSalesReturns_('INV-1'));
  for (const status of ['pending_approval', 'approved', 'settled']) {
    returns = [{ return_id: 'RET-2', original_invoice_id: 'INV-1', status }];
    assert.throws(
      () => backend._assertNoActiveSalesReturns_('INV-1'),
      error => error.code === 'INVOICE_HAS_SALES_RETURNS' ||
        /INVOICE_HAS_SALES_RETURNS/.test(String(error.message || error)),
    );
  }
  returns = [{ return_id: 'RET-3', original_invoice_id: 'INV-2', status: 'approved' }];
  assert.doesNotThrow(() => backend._assertNoActiveSalesReturns_('INV-1'));
});

test('notifications created in business actions are queued and sent only by flush', () => {
  const backend = loadBackend();
  const added = [];
  const sent = [];
  backend._all = name => name === 'Users'
    ? [{ user_id: 'user-2', role: 'salesperson', status: 'active' }]
    : [];
  backend._add = (sheet, row) => { if (sheet === 'Notifications') added.push(row); };
  backend._attemptNotificationSend_ = id => { sent.push(id); return true; };
  backend.generateId = () => 'NTF-1';
  backend._createNotificationRecord_('user-2', 'عنوان', 'نص', {
    event_type: 'order.status', entity_id: 'ORD-1', id_lock_held: true,
  });
  backend._createNotificationRecord_('user-2', 'عنوان', 'نص', {
    event_type: 'order.status', entity_id: 'ORD-2',
  });
  assert.equal(added.length, 2);
  assert.equal(sent.length, 0);

  backend._flushDeferredNotifications_();
  assert.equal(sent.length, 2);
});

test('seller cash reconciliation groups payments per seller, box and currency', () => {
  const backend = loadBackend({ role: 'accountant' });
  backend._all = name => {
    if (name === 'Sales_Invoices') return [{ invoice_id: 'INV-1', seller_id: 'sales-1' }];
    if (name === 'Payments') return [
      { seller_id: 'sales-1', box_type: 'cashbox', currency: 'USD', amount: '100', action_type: 'receive' },
      { order_id: 'INV-1', box_type: 'cashbox', currency: 'USD', amount: 50, action_type: 'receive' },
      { seller_id: 'sales-1', box_type: 'cashbox', currency: 'USD', amount: 30, action_type: 'pay' },
      { order_id: '', box_type: 'cashbox', currency: 'USD', amount: 20, action_type: 'receive' },
      { payment_method: 'opening_balance', box_type: 'cashbox', currency: 'USD', amount: 999, action_type: 'receive' },
    ];
    return [];
  };
  const report = JSON.parse(JSON.stringify(
    backend._handleSellerCashReconciliation_({}, { user_id: 'acc-1', role: 'accountant' }),
  ));
  assert.deepEqual(report.rows.map(row => [row.seller_id, row.received, row.refunded, row.net, row.payments_count]), [
    ['', 20, 0, 20, 1],
    ['sales-1', 150, 30, 120, 3],
  ]);
  assert.throws(() => backend._handleSellerCashReconciliation_({}, { user_id: 's-1', role: 'salesperson' }));
});
