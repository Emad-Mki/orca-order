const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

function server() {
  let settings = null;
  const audit = [];
  const files = new Map();
  let counter = 0;
  let failAudit = false;
  let publicFolder = false;
  const ctx = vm.createContext({
    Date, JSON, Math, Object, Array, String, Number, Error, RegExp,
    Logger: { log() {} },
    LockService: { getScriptLock: () => ({ tryLock: () => true, releaseLock() {} }) },
    PropertiesService: { getScriptProperties: () => ({ getProperty: () => 'private-folder' }) },
    Utilities: {
      getUuid: () => `uuid-${++counter}`,
      base64Decode: value => [...Buffer.from(value, 'base64')],
      base64Encode: value => Buffer.from(value).toString('base64'),
      newBlob: (bytes, mime, name) => ({ bytes, mime, name }),
    },
    DriveApp: {
      Access: { PRIVATE: 'private' },
      getFolderById: () => ({
        getSharingAccess: () => publicFolder ? 'anyone' : 'private',
        createFile: blob => {
          const id = `file-${++counter}`;
          const file = {
            id, blob, trashed: false,
            getId() { return this.id; },
            getSharingAccess() { return 'private'; },
            getSize() { return this.blob.bytes.length; },
            getMimeType() { return this.blob.mime; },
            getBlob() { return { getBytes: () => this.blob.bytes }; },
            setTrashed(value) { this.trashed = value; },
          };
          files.set(id, file);
          return file;
        },
      }),
      getFileById: id => {
        const file = files.get(id);
        if (!file || file.trashed) throw new Error('missing');
        return file;
      },
    },
  });
  vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8'), ctx);
  ctx._ensureFeatureSheets_ = () => {};
  ctx._all = name => name === 'App_Settings'
    ? settings ? [settings] : []
    : name === 'Customers' ? [{ customer_id: 'customer-1' }] : [];
  ctx._updateByField = (_sheet, _field, _value, updates) => {
    if (!settings) return false;
    settings = { ...settings, ...updates };
    return true;
  };
  ctx._add = (sheet, value) => {
    if (sheet === 'App_Settings') settings = { ...value };
    if (sheet === 'Audit_Log') {
      if (failAudit) throw new Error('audit unavailable');
      audit.push(value);
    }
  };
  ctx.generateId = () => `audit-${++counter}`;
  const png = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3]).toString('base64');
  return {
    ctx, audit, files, png,
    get settings() { return settings && JSON.parse(settings.value); },
    set failAudit(value) { failAudit = value; },
    set publicFolder(value) { publicFolder = value; },
  };
}

const admin = { user_id: 'admin-1', role: 'admin' };
const customer = { user_id: 'user-1', role: 'customer', customer_id: 'customer-1' };
const update = (s, extra = {}) => s.ctx._handleShamCashUpdate_({
  account_name: 'Account', identifier: 'abc12345678901234567890123456789',
  enabled: true, image_base64: s.png, expected_version: '', ...extra,
}, admin);

test('any signed-in role can read; only admin can update', () => {
  const s = server();
  update(s);
  assert.equal(s.ctx._handleShamCashGet_({}, customer).available, true);
  assert.equal(s.ctx._handleShamCashGet_({}, { user_id: 'w-1', role: 'warehouse' }).available, true);
  assert.throws(() => s.ctx._handleShamCashGet_({}, {}));
  assert.throws(() => s.ctx._handleShamCashGet_({}, { role: 'customer', customer_id: 'missing' }));
  assert.throws(() => s.ctx._handleShamCashUpdate_({}, { role: 'manager' }));
  const response = s.ctx._handleShamCashGet_({}, customer);
  assert.equal(response.settings.file_id, undefined);
  assert.equal(s.ctx._handleShamCashImage_({ image_version: response.settings.image_version }, customer).image_base64, s.png);
});

test('replacement uploads before changing settings and audits without image bytes', () => {
  const s = server();
  update(s);
  const before = s.settings;
  const old = s.files.get(before.file_id);
  update(s, { expected_version: before.version });
  assert.notEqual(s.settings.file_id, before.file_id);
  assert.equal(old.trashed, true);
  assert.equal(s.audit.length, 2);
  assert.equal(s.audit[1].details.includes(s.png), false);
  assert.ok(s.settings.image_updated_at);
  assert.throws(() => update(s, { expected_version: before.version }), /تغيرت الإعدادات/);
});

test('audit failure restores prior settings and removes uploaded file', () => {
  const s = server();
  update(s);
  const before = s.settings;
  s.failAudit = true;
  assert.throws(() => update(s, { expected_version: before.version }), /سجل التدقيق/);
  assert.equal(s.settings.file_id, before.file_id);
  assert.equal(s.files.get(before.file_id).trashed, false);
  assert.equal([...s.files.values()].filter(f => f.trashed).length, 1);
});

test('disabled configuration hides data from customers and denies image access', () => {
  const s = server();
  update(s);
  const before = s.settings;
  s.ctx._handleShamCashUpdate_({
    account_name: before.account_name, identifier: before.identifier,
    enabled: false, expected_version: before.version,
  }, admin);
  assert.equal(s.ctx._handleShamCashGet_({}, customer).available, false);
  assert.equal(s.ctx._handleShamCashGet_({}, customer).settings, undefined);
  assert.throws(() => s.ctx._handleShamCashImage_({ image_version: before.image_version }, customer));
  assert.equal(s.ctx._handleShamCashGet_({}, admin).settings.enabled, false);
});

test('rejects invalid identifier, image type and public folders', () => {
  const s = server();
  assert.throws(() => update(s, { identifier: 'short' }));
  assert.throws(() => update(s, { image_base64: Buffer.from('not an image').toString('base64') }));
  s.publicFolder = true;
  assert.throws(() => update(s), /غير خاص/);
  assert.equal(s.files.size, 0);
});

test('reports cleanup failure without deleting the newly active image', () => {
  const s = server();
  update(s);
  const before = s.settings;
  s.files.get(before.file_id).setTrashed = () => { throw new Error('quota'); };
  assert.throws(() => update(s, { expected_version: before.version }), /حُفظت الإعدادات/);
  assert.notEqual(s.settings.file_id, before.file_id);
  assert.equal(s.files.get(s.settings.file_id).trashed, false);
});

test('refuses to serve a file that became publicly shared', () => {
  const s = server();
  update(s);
  const current = s.settings;
  s.files.get(current.file_id).getSharingAccess = () => 'anyone';
  assert.throws(
    () => s.ctx._handleShamCashImage_({ image_version: current.image_version }, customer),
    /غير خاص/,
  );
});
