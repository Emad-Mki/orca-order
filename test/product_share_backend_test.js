const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

function server() {
  const url = 'https://drive.google.com/thumbnail?id=image1&sz=w600';
  const rows = {
    Products: [{ code: 'P1', image_name: 'P1' }],
    New_Products: [],
    Product_Images: [{
      normalized_name: 'p1', file_id: 'image1', image_url: url, status: 'active'
    }],
  };
  let fetched = null;
  const file = {
    isTrashed: () => false,
    getSize: () => 3,
    getMimeType: () => 'image/png',
    getBlob: () => ({ getBytes: () => [1, 2, 3] }),
  };
  const ctx = vm.createContext({
    Logger: { log() {} },
    DriveApp: { getFileById: id => { fetched = id; return file; } },
    Utilities: { base64Encode: bytes => Buffer.from(bytes).toString('base64') },
  });
  vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8'), ctx);
  ctx._all = name => rows[name] || [];
  return { ctx, rows, url, file, get fetched() { return fetched; } };
}

test('only the indexed image for a known product is returned to authorized roles', () => {
  const s = server();
  const body = { code: 'P1', image_url: s.url };
  const result = s.ctx._handleProductShareImage_(body, { role: 'customer' });
  assert.equal(result.image_base64, 'AQID');
  assert.equal(s.fetched, 'image1');
  assert.throws(() => s.ctx._handleProductShareImage_(body, { role: 'unknown' }));
  assert.throws(() => s.ctx._handleProductShareImage_({ ...body, image_url: 'other' }, { role: 'admin' }));
  assert.throws(() => s.ctx._handleProductShareImage_({ ...body, code: 'missing' }, { role: 'admin' }));
  s.file.getSize = () => 10 * 1024 * 1024 + 1;
  assert.throws(() => s.ctx._handleProductShareImage_(body, { role: 'admin' }));
  s.file.getSize = () => 3;
  s.file.getMimeType = () => 'text/html';
  assert.throws(() => s.ctx._handleProductShareImage_(body, { role: 'admin' }));
});
