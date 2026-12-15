const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

function backend() {
  const queued = [];
  const context = {
    Utilities: { getUuid: () => 'notification-1' },
  };
  vm.createContext(context);
  vm.runInContext(
    fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8'),
    context,
  );
  context._normalizeRole = role => String(role || '').toLowerCase();
  context._all = name => name === 'Users'
    ? [
        { user_id: 'warehouse-1', role: 'warehouse', status: 'active' },
        { user_id: 'warehouse-2', role: 'warehouse', status: 'active' },
        { user_id: 'admin-1', role: 'admin', status: 'active' },
      ]
    : [];
  context._sendNotification = (...args) => queued.push(args);
  return { context, queued };
}

test('legacy role broadcast queues one per-user notification', () => {
  const { context, queued } = backend();
  const result = context.sendFCMNotification(
    'role_warehouse', 'Title', 'Body', '/orders', 42,
  );
  assert.equal(result.success, true);
  assert.equal(result.queued, 2);
  assert.equal(queued.length, 2);
  assert.equal(queued[0][0], 'warehouse-1');
  assert.equal(queued[0][3].order_id, '42');
  assert.equal(queued[0][3].deep_link, '/orders');
  assert.equal(queued[0][3].target_role, 'warehouse');
});

test('rejects invalid roles and routes', () => {
  const { context, queued } = backend();
  assert.throws(
    () => context.sendFCMNotification('role_customer', 'x', 'y', '/orders', ''),
    /missing order ID/,
  );
  assert.throws(
    () => context.sendFCMNotification('unknown', 'x', 'y', '/notifications', ''),
    /Invalid FCM role topic/,
  );
  assert.throws(
    () => context.sendFCMNotification('role_admin', 'x', 'y', 'https://example.com', ''),
    /Invalid FCM route/,
  );
  assert.equal(queued.length, 0);
});

test('Apps Script manifest includes existing service scopes and FCM', () => {
  const manifest = JSON.parse(
    fs.readFileSync(path.join(__dirname, '..', 'appsscript.json'), 'utf8'),
  );
  for (const scope of [
    'spreadsheets',
    'drive',
    'script.external_request',
    'script.scriptapp',
    'firebase.messaging',
  ]) {
    assert.ok(manifest.oauthScopes.includes(
      `https://www.googleapis.com/auth/${scope}`,
    ));
  }
});
