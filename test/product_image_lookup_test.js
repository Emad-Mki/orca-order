const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const ctx = { Logger: { log() {} } };
vm.createContext(ctx);
vm.runInContext(fs.readFileSync('Code.gs', 'utf8'), ctx);

function row(name, id) {
  return { image_name: name, file_id: id, status: 'active', image_url: id };
}

test('lookup respects explicit name, code, name and ignores stale file id', () => {
  const maps = ctx._buildImageIndexMaps_([
    row('custom.jpg', 'explicit'), row('001.png', 'code'),
    row('اسم المادة.webp', 'name'), row('other.jpg', 'old'),
  ]);
  assert.equal(ctx._findIndexedProductImage_({
    image_name: 'custom', code: '001', name: 'اسم المادة', image_file_id: 'old',
  }, maps).file_id, 'explicit');
  assert.equal(ctx._findIndexedProductImage_({ code: '001', name: 'اسم المادة' }, maps).file_id, 'code');
  assert.equal(ctx._findIndexedProductImage_({ code: '', name: 'اسم المادة' }, maps).file_id, 'name');
  assert.equal(ctx._findIndexedProductImage_({ image_name: ' \u200b ', code: '001' }, maps).file_id, 'code');
  assert.equal(ctx._findIndexedProductImage_({ image_name: 'missing', code: '001' }, maps), null);
});

test('normalizes Arabic variants, spaces, invisible characters and supported extensions', () => {
  const maps = ctx._buildImageIndexMaps_([row('  إبرة--يَدَوِيّة.JPG ', 'a')]);
  assert.equal(ctx.normalizeImageName_(' إبرة--يدوية.JPG '), ctx.normalizeImageName_('ابره يدوية'));
  const simple = ctx._buildImageIndexMaps_([row('إبرة--يدوية.JPG', 'b')]);
  assert.equal(ctx._findIndexedProductImage_({ code: ' ابره\u200b   يدويه ' }, simple).file_id, 'b');
  assert.ok(maps);
});

test('colliding normalized names are not chosen arbitrarily', () => {
  const maps = ctx._buildImageIndexMaps_([row('أبرة.jpg', 'a'), row('ابرة.png', 'b')]);
  assert.equal(ctx._findIndexedProductImage_({ code: 'ابره' }, maps), null);
});

test('serializer returns the resolved image identity and modification time', () => {
  const result = ctx._serializeProductForRole(
    { code: '001', name: 'n', image_file_id: 'old' }, 'admin',
    'url', '', false, { file_id: 'new', modified_time: 'v1' },
  );
  assert.equal(result.image_file_id, 'new');
  assert.equal(result.image_modified_time, 'v1');
});

test('formatted numeric codes are used for matching without altering stored identity', () => {
  const rows = [['code', 'name'], [1, 'product'], [1001, 'other']];
  const sheet = {
    getDataRange: () => ({ getValues: () => rows, getDisplayValues: () => rows }),
    getRange: () => ({ getDisplayValues: () => [['0001'], ['1001.0']] }),
  };
  ctx._ss = () => ({ getSheetByName: () => sheet });
  const products = ctx._all('Products');
  assert.equal(products[0].code, 1);
  assert.equal(products[0]._image_lookup_code, '0001');
  assert.equal(Object.keys(products[0]).includes('_image_lookup_code'), false);
  assert.equal(products[1]._image_lookup_code, '1001');
  const maps = ctx._buildImageIndexMaps_([row('0001.png', 'padded')]);
  assert.equal(ctx._findIndexedProductImage_(products[0], maps).file_id, 'padded');
});

test('diagnostic reports private files and checks only the requested page', () => {
  const products = [
    { code: 'a', name: 'one' },
    { code: 'b', name: 'two' },
  ];
  const images = [row('a.png', 'a')];
  ctx._all = name => name === 'Products' ? products : name === 'New_Products' ? [] : images;
  const calls = [];
  ctx.DriveApp = {
    Access: { ANYONE: 'anyone', ANYONE_WITH_LINK: 'link' },
    getFileById: id => {
      calls.push(id);
      return { getSharingAccess: () => 'private' };
    },
  };
  const report = ctx.diagnoseImages({ limit: 1 });
  assert.equal(report.total, 2);
  assert.equal(report.without_indexed_image, 1);
  assert.equal(report.missing[0].reason, 'الصورة ليست متاحة برابط عام');
  assert.equal(report.next_offset, 1);
  assert.deepEqual(calls, ['a']);
});
