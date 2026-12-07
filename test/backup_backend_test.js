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

test('maintenance mode allows only read and session actions', () => {
  const ctx = backend();
  const allowed = Array.from(vm.runInContext('BACKUP_MAINTENANCE_ALLOWED_', ctx));
  assert.ok(allowed.includes('backup_status'));
  assert.ok(allowed.includes('logout'));
  assert.ok(!allowed.includes('backup_restore'));
  assert.ok(!allowed.includes('sales_summary'));
});
