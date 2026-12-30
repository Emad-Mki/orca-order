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

function isoDaysAgo(days) {
  return new Date(Date.UTC(2025, 5, 30) - days * 86400000).toISOString();
}

test('retention keeps newest 14 daily and never deletes manual or pinned backups', () => {
  const ctx = backend();
  const items = [];
  for (let i = 0; i < 20; i++) {
    items.push({ backup_id: 'auto-' + i, type: 'auto', pinned: false, created_at: isoDaysAgo(i) });
  }
  items.push({ backup_id: 'manual-old', type: 'manual', pinned: false, created_at: isoDaysAgo(400) });
  items.push({ backup_id: 'pinned-old', type: 'auto', pinned: true, created_at: isoDaysAgo(300) });

  const deleted = Array.from(ctx._backupSelectRetention_(items));
  assert.ok(!deleted.includes('manual-old'));
  assert.ok(!deleted.includes('pinned-old'));
  for (let i = 0; i <= 13; i++) assert.ok(!deleted.includes('auto-' + i), 'auto-' + i + ' is within the newest 14');
  deleted.forEach(id => {
    const n = Number(id.replace('auto-', ''));
    assert.ok(n >= 14 && n <= 19, id + ' must be one of the older auto backups');
  });
});

test('retention keeps only the newest 5 safety backups', () => {
  const ctx = backend();
  const items = [];
  for (let i = 0; i < 7; i++) {
    items.push({ backup_id: 'safety-' + i, type: 'safety', pinned: false, created_at: isoDaysAgo(i) });
  }
  const deleted = Array.from(ctx._backupSelectRetention_(items)).sort();
  assert.deepEqual(deleted, ['safety-5', 'safety-6']);
});

test('settings normalization accepts defaults and rejects invalid values', () => {
  const ctx = backend();
  const ok = ctx._backupNormalizeSettings_({});
  assert.equal(ok.schedule, 'off');
  assert.equal(ok.hour, 2);
  assert.equal(ok.weekday, 1);

  assert.throws(() => ctx._backupNormalizeSettings_({ schedule: 'hourly' }), err => err.code === 'BACKUP_SETTINGS_INVALID');
  assert.throws(() => ctx._backupNormalizeSettings_({ schedule: 'daily', hour: 24 }), err => err.code === 'BACKUP_SETTINGS_INVALID');
  assert.throws(() => ctx._backupNormalizeSettings_({ schedule: 'weekly', weekday: 0 }), err => err.code === 'BACKUP_SETTINGS_INVALID');
  assert.throws(() => ctx._backupNormalizeSettings_({ notify_email: 'bad email' }), err => err.code === 'BACKUP_SETTINGS_INVALID');
});

test('email notifications stay disabled without a recipient', () => {
  const ctx = backend();
  const settings = ctx._backupNormalizeSettings_({ email_enabled: true, notify_email: '' });
  assert.equal(settings.email_enabled, false);
});

test('mutating backup actions are admin-only on the server', () => {
  const ctx = backend();
  const accountant = { user_id: 'u-acc', role: 'accountant' };
  ['backup_create', 'backup_restore', 'backup_delete', 'backup_settings_update', 'backup_list', 'backup_status'].forEach(action => {
    assert.throws(
      () => ctx._handleBackupAction_(action, {}, accountant),
      /ليست لديك الصلاحية/,
      action + ' must reject accountant'
    );
  });
});

test('accountant may read the backup log only', () => {
  const ctx = backend();
  const result = ctx._handleBackupAction_('backup_logs', {}, { user_id: 'u-acc', role: 'accountant' });
  assert.equal(result.logs.length, 0);
});

test('unknown backup action is reported as UNKNOWN_ACTION, not BACKUP_FAILED', () => {
  const ctx = backend();
  assert.throws(
    () => ctx._handleBackupAction_('backup_nope', {}, { user_id: 'u-admin', role: 'admin' }),
    err => err.code === 'UNKNOWN_ACTION'
  );
});

test('maintenance mode allows only read, session and restore-resume actions', () => {
  const ctx = backend();
  const allowed = Array.from(vm.runInContext('BACKUP_MAINTENANCE_ALLOWED_', ctx));
  assert.ok(allowed.includes('backup_status'));
  assert.ok(allowed.includes('logout'));
  assert.ok(allowed.includes('backup_restore'));
  assert.ok(!allowed.includes('backup_create'));
  assert.ok(!allowed.includes('sales_summary'));
});

function fakeSheet(name, rows) {
  const data = rows.map(row => row.slice());
  return {
    getName: () => name,
    getLastRow: () => data.length,
    getLastColumn: () => (data[0] || []).length,
    getRange: (row, col, numRows = 1, numCols = 1) => ({
      getValues: () => data.slice(row - 1, row - 1 + numRows).map(r => r.slice(col - 1, col - 1 + numCols)),
      clearContent: () => {
        for (let r = row - 1; r < row - 1 + numRows; r++) {
          for (let c = col - 1; c < col - 1 + numCols; c++) data[r][c] = '';
        }
      },
    }),
    deleteRows: (start, count) => { data.splice(start - 1, count); },
    data: () => data,
  };
}

function fakeSpreadsheet(sheets) {
  const byName = {};
  sheets.forEach(sheet => { byName[sheet.getName()] = sheet; });
  return {
    getSheets: () => sheets,
    getSheetByName: name => byName[name] || null,
  };
}

test('restore expands partial groups and leaves Users out unless requested', () => {
  const ctx = backend();
  const names = ['Products', 'Inventory_Movements', 'Inventory_Receipts', 'Inventory_Receipt_Items',
    'Inventory_Receipt_Reviews', 'Users', 'Sessions', 'Payments', 'Boxes_Balance'];
  const ss = fakeSpreadsheet(names.map(name => fakeSheet(name, [['h']])));

  const defaults = Array.from(ctx._backupRestoreSheetNames_(ss, undefined, {}));
  assert.ok(!defaults.includes('Users'));
  assert.ok(!defaults.includes('Sessions'));
  assert.ok(defaults.includes('Inventory_Receipt_Reviews'));

  const products = Array.from(ctx._backupRestoreSheetNames_(ss, ['Products'], {}));
  assert.ok(products.includes('Inventory_Movements'));
  assert.ok(products.includes('Inventory_Receipts'), 'movements belong to the receipts group too');
  assert.ok(products.includes('Inventory_Receipt_Items'));

  assert.ok(Array.from(ctx._backupRestoreSheetNames_(ss, ['Users'], {})).includes('Users'));
  assert.ok(Array.from(ctx._backupRestoreSheetNames_(ss, undefined, { include_users: true })).includes('Users'));
});

test('backup copy stripping clears device tokens, sessions and credential columns', () => {
  const ctx = backend();
  const users = fakeSheet('Users', [
    ['user_id', 'username', 'password_hash', 'salt', 'status'],
    ['u1', 'ali', 'hash1', 'salt1', 'active'],
  ]);
  const devices = fakeSheet('User_Devices', [['device_id', 'fcm_token'], ['d1', 'token-secret']]);
  const sessions = fakeSheet('Sessions', [['token_hash'], ['s1']]);
  const copySs = fakeSpreadsheet([users, devices, sessions]);

  ctx._backupStripCopy_(copySs);

  assert.deepEqual(Array.from(devices.data()), [['device_id', 'fcm_token']]);
  assert.deepEqual(Array.from(sessions.data()), [['token_hash']]);
  assert.deepEqual(Array.from(users.data()[1]), ['u1', 'ali', '', '', 'active']);
});

test('safety backup id is reported as soon as its folder exists, before the copy starts', () => {
  const ctx = backend();
  const events = [];
  const folder = { getId: () => 'safety-folder', setTrashed() {}, createFolder() { return folder; } };
  ctx.DriveApp = {
    Access: { PRIVATE: 'PRIVATE' },
    Permission: { NONE: 'NONE' },
    getFileById: () => ({
      makeCopy: () => {
        events.push('copy');
        return { getId: () => 'copy-1', setSharing() {} };
      },
    }),
  };
  ctx.Session = { getScriptTimeZone: () => 'UTC' };
  ctx.Utilities.formatDate = () => '2025-01-01_00-00';
  ctx._backupRootFolder_ = () => folder;
  ctx._ss = () => ({ getId: () => 'live-1' });
  ctx.SpreadsheetApp = { openById: () => ({}) };
  ctx._backupStripCopy_ = () => {};
  ctx._backupSheetStats_ = () => ({ size_bytes: 1, row_counts: {}, checksum: 'x' });
  ctx._backupWriteMeta_ = () => {};
  ctx._backupVerifyFolder_ = () => ({ backup_id: 'safety-folder', verification_status: 'ok' });

  ctx._backupCreateCopy_('safety', 'u-admin', id => events.push('folder:' + id));
  assert.deepEqual(events, ['folder:safety-folder', 'copy']);
});

test('manual backup copies outside the script lock and holds it only to register', () => {
  const ctx = backend();
  let held = false;
  const events = [];
  ctx.LockService = {
    getScriptLock: () => ({
      tryLock: () => { held = true; return true; },
      releaseLock: () => { held = false; },
    }),
  };
  ctx._backupCreateCopy_ = () => {
    events.push(held ? 'copy-locked' : 'copy-unlocked');
    return { backup_id: 'b1', row_counts: {} };
  };
  ctx._backupMaintenanceActive_ = () => false;
  ctx._backupAudit_ = (userId, action) => events.push('audit:' + action);

  const result = ctx._handleBackupAction_('backup_create', {}, { user_id: 'u-admin', role: 'admin' });
  assert.deepEqual(events, ['copy-unlocked', 'audit:BACKUP_CREATE']);
  assert.equal(result.backup.backup_id, 'b1');
});

test('a copy finished while a restore is running is discarded, not registered', () => {
  const ctx = backend();
  let trashed = false;
  ctx._backupLoad_ = () => ({ folder: { setTrashed: () => { trashed = true; } } });
  ctx._backupMaintenanceActive_ = () => true;
  ctx._backupAudit_ = () => assert.fail('must not audit a discarded copy');

  assert.throws(
    () => ctx._backupRegisterCopy_({ backup_id: 'b2', row_counts: {} }, 'u-admin', { type: 'manual' }),
    err => err.code === 'BUSY'
  );
  assert.equal(trashed, true);
});

test('manual backup aborts when the copy cannot be restricted to private sharing', () => {
  const ctx = backend();
  const folder = { getId: () => 'folder-1', setTrashed() { this.trashed = true; }, createFolder() { return folder; } };
  ctx.DriveApp = {
    Access: { PRIVATE: 'PRIVATE' },
    Permission: { NONE: 'NONE' },
    getFileById: () => ({
      makeCopy: () => ({
        getId: () => 'copy-1',
        setSharing() { throw new Error('denied'); },
      }),
    }),
  };
  ctx.Session = { getScriptTimeZone: () => 'UTC' };
  ctx.Utilities.formatDate = () => '2025-01-01_00-00';
  ctx._backupRootFolder_ = () => folder;
  ctx._ss = () => ({ getId: () => 'live-1' });

  assert.throws(
    () => ctx._backupCreateCopy_('manual', 'u-admin'),
    err => err.code === 'BACKUP_SHARING_FAILED'
  );
  assert.equal(folder.trashed, true);
});

