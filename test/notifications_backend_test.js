const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

function backend() {
  const ctx = vm.createContext({
    Date, JSON, Math, Object, Array, String, Number, Error, RegExp, Set, Map,
    Logger: { log() {} },
    CacheService: { getScriptCache: () => ({ get: () => null, put() {}, remove() {} }) },
    PropertiesService: { getScriptProperties: () => ({ getProperty: () => null, setProperty() {} }) },
    LockService: { getScriptLock: () => ({ tryLock: () => true, releaseLock() {} }) },
    Utilities: { getUuid: () => 'uuid-test' },
  });
  vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8'), ctx);
  ctx._all = () => [];
  return ctx;
}

function makeSheet(headers, rows) {
  const data = [headers.slice(), ...rows.map(row => row.slice())];
  const sheet = {
    writes: 0,
    getLastRow: () => data.length,
    getLastColumn: () => headers.length,
    getDataRange: () => ({ getValues: () => data.map(row => row.slice()) }),
    getRange(row, col, numRows = 1, numCols = 1) {
      const read = () => {
        const out = [];
        for (let r = 0; r < numRows; r++) {
          out.push([]);
          for (let c = 0; c < numCols; c++) out[r].push((data[row - 1 + r] || [])[col - 1 + c]);
        }
        return out;
      };
      return {
        getValues: read,
        setValue(value) { sheet.writes++; data[row - 1][col - 1] = value; },
        setValues(values) {
          sheet.writes++;
          values.forEach((vals, r) => vals.forEach((value, c) => { data[row - 1 + r][col - 1 + c] = value; }));
        },
      };
    },
    deleteRows(start, count) { data.splice(start - 1, count); },
    data,
  };
  return sheet;
}

function withSheets(ctx, sheets) {
  ctx._ss = () => ({ getSheetByName: name => sheets[name] || null });
  return sheets;
}

function daysAgo(days) {
  return new Date(Date.UTC(2025, 5, 30) - days * 86400000).toISOString();
}

test('a failed deferred send marks the notification failed instead of throwing', () => {
  const ctx = backend();
  const updates = [];
  ctx._attemptNotificationSend_ = () => { throw new Error('FCM down'); };
  ctx._updateByField = (sheet, field, value, changes) => updates.push({ sheet, field, value, changes });
  vm.runInContext("_deferredNotificationIds_.push('NTF-9')", ctx);

  ctx._flushDeferredNotifications_();
  assert.equal(updates.length, 1);
  assert.equal(updates[0].value, 'NTF-9');
  assert.equal(updates[0].changes.status, 'failed');
});

test('notification list returns the requested page with has_more', () => {
  const ctx = backend();
  const user = { user_id: 'u1', role: 'customer' };
  ctx._all = () => [0, 1, 2, 3, 4].map(i => ({
    notification_id: 'n' + i,
    target_user_id: 'u1',
    created_at: daysAgo(i),
    status: 'sent',
  }));

  const first = ctx._handleGetNotifications({ page: 1, page_size: 2 }, user);
  assert.deepEqual(first.notifications.map(n => n.notification_id), ['n0', 'n1']);
  assert.equal(first.total, 5);
  assert.equal(first.has_more, true);

  const last = ctx._handleGetNotifications({ page: 3, page_size: 2 }, user);
  assert.deepEqual(last.notifications.map(n => n.notification_id), ['n4']);
  assert.equal(last.has_more, false);
});

test('mark-all-read writes each column in one batch call', () => {
  const ctx = backend();
  const sheet = makeSheet(
    ['notification_id', 'target_user_id', 'read_at', 'is_read'],
    [
      ['n1', 'u1', '', false],
      ['n2', 'u2', '', false],
      ['n3', 'u1', '', false],
      ['n4', 'u1', '', false],
    ]
  );
  withSheets(ctx, { Notifications: sheet });

  const result = ctx._handleMarkAllNotificationsAsRead({ user_id: 'u1' });
  assert.equal(result.updated, 3);
  assert.equal(sheet.writes, 2);
  assert.equal(sheet.data[2][3], false);
  assert.equal(sheet.data[1][3], true);
  assert.equal(sheet.data[3][3], true);
  assert.equal(sheet.data[4][3], true);
});

test('recent rows read covers the last N sheet rows and skips blank ones', () => {
  const ctx = backend();
  const rows = [];
  for (let i = 0; i < 600; i++) rows.push(['n' + i, 'pending']);
  rows.splice(550, 0, ['', '']);
  withSheets(ctx, { Notifications: makeSheet(['notification_id', 'status'], rows) });

  const recent = Array.from(ctx._recentRowObjects_('Notifications', 500));
  assert.equal(recent.length, 499);
  assert.equal(recent[0].notification_id, 'n101');
  assert.equal(recent[recent.length - 1].notification_id, 'n599');
});

test('retention removes old sent notifications but keeps unsent ones', () => {
  const ctx = backend();
  const sheet = makeSheet(
    ['notification_id', 'created_at', 'status'],
    [
      ['old-sent', daysAgo(200), 'sent'],
      ['old-pending', daysAgo(200), 'pending'],
      ['old-failed', daysAgo(200), 'failed'],
      ['recent-sent', daysAgo(5), 'sent'],
    ]
  );
  withSheets(ctx, { Notifications: sheet });

  const removed = ctx._cleanupOldNotifications_(Date.parse('2025-06-30T00:00:00Z'));
  assert.equal(removed, 1);
  const remainingIds = sheet.data.slice(1).map(row => row[0]);
  assert.deepEqual(remainingIds, ['old-pending', 'old-failed', 'recent-sent']);
});
