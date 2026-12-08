const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const IMAGE_HEADERS = [
  'image_name', 'normalized_name', 'file_id', 'image_url',
  'mime_type', 'last_checked', 'status', 'modified_time',
];
const PRODUCT_HEADERS = ['code', 'name', 'image_name', 'image_file_id', 'image_url'];
const MODIFIED = '2026-01-01T00:00:00Z';

function thumb(fileId, modified = MODIFIED) {
  return `https://drive.google.com/thumbnail?id=${fileId}&sz=w600&v=${encodeURIComponent(modified)}`;
}

function indexRow(fileId, { name = `${fileId}.png`, url = thumb(fileId), modified = MODIFIED } = {}) {
  return [name, name.toLowerCase(), fileId, url, 'image/png', MODIFIED, 'active', modified];
}

function makeTableSheet(name, headers, rows) {
  const values = [headers.slice(), ...rows.map(r => headers.map(h => r[h] ?? ''))];
  return {
    name,
    getName: () => name,
    getDataRange: () => ({ getValues: () => values.map(r => r.slice()) }),
  };
}

function makeImageSheet(rows) {
  const sheet = {
    name: 'Product_Images',
    values: [IMAGE_HEADERS.slice(), ...rows.map(r => r.slice())],
    maxRows: 1000,
    maxColumns: 8,
    writes: 0,
    getName() { return this.name; },
    getLastRow() { return this.values.length; },
    getLastColumn() { return IMAGE_HEADERS.length; },
    getMaxRows() { return this.maxRows; },
    getMaxColumns() { return this.maxColumns; },
    setFrozenRows() {},
    insertRowsAfter(after, count) { this.maxRows += count; },
    deleteColumns() {},
    getRange(row, column, rowCount = 1, columnCount = 1) {
      const sheetRef = this;
      return {
        getValues: () => Array.from({ length: rowCount }, (_, r) =>
          Array.from({ length: columnCount }, (_, c) =>
            sheetRef.values[row + r - 1]?.[column + c - 1] ?? '')),
        setValues(values) {
          sheetRef.writes++;
          values.forEach((valueRow, r) => {
            const index = row + r - 1;
            sheetRef.values[index] ||= [];
            valueRow.forEach((value, c) => { sheetRef.values[index][column + c - 1] = value; });
          });
        },
        clearContent() { sheetRef.writes++; },
      };
    },
  };
  return sheet;
}

function createBackend({ products = [], newProducts = [], imageRows = [], files = {}, probe = null } = {}) {
  const driveCalls = [];
  const fetchedUrls = [];
  const imageSheet = makeImageSheet(imageRows);
  const sheets = [
    makeTableSheet('Products', PRODUCT_HEADERS, products),
    makeTableSheet('New_Products', PRODUCT_HEADERS, newProducts),
    imageSheet,
  ];
  const spreadsheet = { getSheetByName: name => sheets.find(s => s.name === name) || null };
  const properties = { SPREADSHEET_ID: 'test-sheet' };

  const driveFiles = Object.fromEntries(Object.entries(files).map(([id, f]) => [id, {
    id,
    name: f.name || `${id}.png`,
    mime: f.mime === undefined ? 'image/png' : f.mime,
    size: f.size === undefined ? 1024 : f.size,
    trashed: f.trashed === true,
    access: f.access || 'ANYONE_WITH_LINK',
    lastUpdated: f.lastUpdated || new Date(MODIFIED),
    setSharingCalls: [],
  }]));

  const DriveAccess = { ANYONE: 'ANYONE', ANYONE_WITH_LINK: 'ANYONE_WITH_LINK', PRIVATE: 'PRIVATE' };
  const DrivePermission = { VIEW: 'VIEW', EDIT: 'EDIT' };

  const context = {
    Date, JSON, Math, Object, Array, String, Number, Error, RegExp,
    Logger: { log() {} },
    Utilities: { getUuid: () => 'job-test' },
    PropertiesService: {
      getScriptProperties: () => ({
        getProperty: key => properties[key] ?? null,
        setProperty: (key, value) => { properties[key] = value; },
        deleteProperty: key => { delete properties[key]; },
      }),
    },
    SpreadsheetApp: { openById: () => spreadsheet },
    LockService: { getScriptLock: () => ({ tryLock: () => true, releaseLock() {} }) },
    ScriptApp: { getOAuthToken: () => 'test-token' },
    DriveApp: {
      Access: DriveAccess,
      Permission: DrivePermission,
      getFileById(id) {
        driveCalls.push(['getFileById', id]);
        const f = driveFiles[id];
        if (!f) throw new Error('File not found: ' + id);
        return {
          getId: () => f.id,
          getName: () => f.name,
          getMimeType: () => f.mime,
          getSize: () => f.size,
          isTrashed: () => f.trashed,
          getSharingAccess: () => f.access,
          getLastUpdated: () => f.lastUpdated,
          setSharing(access, permission) {
            f.access = access;
            f.setSharingCalls.push([access, permission]);
            driveCalls.push(['setSharing', id, access, permission]);
          },
        };
      },
    },
    UrlFetchApp: {
      fetch(url) {
        fetchedUrls.push(url);
        const result = probe ? probe(url) : { code: 200, type: 'image/png' };
        return {
          getResponseCode: () => result.code,
          getHeaders: () => ({ 'Content-Type': result.type }),
          getContentText: () => '',
        };
      },
    },
  };
  vm.createContext(context);
  vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8'), context);
  return { context, imageSheet, driveFiles, driveCalls, fetchedUrls, properties };
}

// Fixture covering every reason the classifier can return.
function fixture() {
  const products = [
    { code: 'OK1', name: 'ok', image_name: 'OK1', image_file_id: 'f-ok' },
    { code: 'NI1', name: 'not indexed', image_name: 'NI1', image_file_id: 'f-ni' },
    { code: 'MISS1', name: 'missing', image_name: 'MISS1', image_file_id: 'f-missing' },
    { code: 'PRIV1', name: 'private', image_name: 'PRIV1', image_file_id: 'f-priv' },
    { code: 'EMPTY1', name: 'empty url', image_name: 'EMPTY1', image_file_id: 'f-empty' },
    { code: 'FMT1', name: 'uc url', image_name: 'FMT1', image_file_id: 'f-fmt' },
    { code: 'NONE1', name: 'no image', image_name: '', image_file_id: '' },
    { code: 'PDF1', name: 'pdf', image_name: 'PDF1', image_file_id: 'f-pdf' },
    { code: 'TRASH1', name: 'trashed', image_name: 'TRASH1', image_file_id: 'f-trash' },
  ];
  const imageRows = [
    indexRow('f-ok'),
    indexRow('f-priv'),
    indexRow('f-empty', { url: '' }),
    indexRow('f-fmt', { url: `https://drive.google.com/uc?export=view&id=f-fmt` }),
  ];
  const files = {
    'f-ok': {},
    'f-ni': { lastUpdated: new Date('2026-02-03T04:05:06.000Z') },
    'f-priv': { access: 'PRIVATE' },
    'f-empty': {},
    'f-fmt': {},
    'f-pdf': { mime: 'application/pdf' },
    'f-trash': { trashed: true },
  };
  return { products, imageRows, files };
}

function reasonsOf(report) {
  return Object.fromEntries(report.affected_items.map(i => [i.code, i.reason]));
}

test('thumbnail URL uses the same format as the index writer', () => {
  const { context } = createBackend();
  assert.equal(
    context._productImageThumbnailUrl_('abc', '2026-02-03T04:05:06.000Z'),
    'https://drive.google.com/thumbnail?id=abc&sz=w600&v=2026-02-03T04%3A05%3A06.000Z',
  );
  assert.equal(
    context._productImageThumbnailUrl_('abc', ''),
    'https://drive.google.com/thumbnail?id=abc&sz=w600&v=',
  );
});

test('diagnose classifies each failure reason with the first failing check', () => {
  const { products, imageRows, files } = fixture();
  const { context } = createBackend({ products, imageRows, files });
  const report = context.diagnoseProductImages({});
  assert.equal(report.total, 9);
  const reasons = reasonsOf(report);
  assert.equal(reasons.NI1, 'NOT_INDEXED');
  assert.equal(reasons.MISS1, 'DRIVE_FILE_MISSING');
  assert.equal(reasons.PRIV1, 'NOT_LINK_SHARED');
  assert.equal(reasons.EMPTY1, 'EMPTY_INDEX_URL');
  assert.equal(reasons.FMT1, 'URL_FORMAT_DIFFERS');
  assert.equal(reasons.PDF1, 'NOT_IMAGE_FILE');
  assert.equal(reasons.TRASH1, 'DRIVE_FILE_TRASHED');
  assert.equal(reasons.OK1, undefined, 'healthy products are not listed as affected');
  assert.equal(reasons.NONE1, undefined, 'products without any image are not listed as affected');
  assert.equal(report.by_reason.OK.count, 1);
  assert.equal(report.by_reason.NO_IMAGE.count, 1);
  assert.equal(report.affected, 7);
});

test('diagnose reports percentages and codes per reason', () => {
  const { products, imageRows, files } = fixture();
  const { context } = createBackend({ products, imageRows, files });
  const report = context.diagnoseProductImages({});
  assert.equal(report.by_reason.NOT_INDEXED.count, 1);
  assert.equal(report.by_reason.NOT_INDEXED.percent, 11.1);
  assert.deepEqual(Array.from(report.by_reason.NOT_INDEXED.codes), ['NI1']);
  assert.equal(report.affected_percent, 77.8);
});

test('diagnose paginates with offset and limit', () => {
  const { products, imageRows, files } = fixture();
  const { context } = createBackend({ products, imageRows, files });
  const first = context.diagnoseProductImages({ limit: 4 });
  assert.equal(first.total, 4);
  assert.equal(first.next_offset, 4);
  assert.equal(first.catalog_size, 9);
  const last = context.diagnoseProductImages({ offset: 8, limit: 4 });
  assert.equal(last.total, 1);
  assert.equal(last.next_offset, null);
});

test('diagnose probes the URL and maps HTTP and HTML responses to reasons', () => {
  const products = [{ code: 'OK1', name: 'ok', image_name: 'OK1', image_file_id: 'f-ok' }];
  const imageRows = [indexRow('f-ok')];
  const files = { 'f-ok': {} };
  const cases = [
    [{ code: 404, type: 'text/html' }, 'HTTP_404'],
    [{ code: 403, type: 'text/html' }, 'HTTP_403'],
    [{ code: 429, type: 'text/html' }, 'HTTP_429'],
    [{ code: 200, type: 'text/html' }, 'NOT_IMAGE_RESPONSE'],
    [{ code: 200, type: 'image/jpeg' }, 'OK'],
  ];
  for (const [response, expected] of cases) {
    const { context, fetchedUrls } = createBackend({
      products, imageRows, files, probe: () => response,
    });
    const report = context.diagnoseProductImages({ probeUrls: true });
    assert.deepEqual(fetchedUrls, [thumb('f-ok')]);
    const reason = report.by_reason[expected] ? expected : Object.keys(report.by_reason)[0];
    assert.equal(reason, expected, `expected ${expected} for ${JSON.stringify(response)}`);
  }
});

test('repair defaults to dry run and never writes or changes sharing', () => {
  const { products, imageRows, files } = fixture();
  const { context, imageSheet, driveCalls } = createBackend({ products, imageRows, files });
  const before = JSON.stringify(imageSheet.values);
  const report = context.repairProductImages({});
  assert.equal(report.dry_run, true);
  assert.equal(report.set_sharing, false);
  assert.equal(JSON.stringify(imageSheet.values), before);
  assert.equal(imageSheet.writes, 0);
  assert.equal(driveCalls.filter(c => c[0] === 'setSharing').length, 0);
  assert.ok(report.planned.some(p => p.code === 'NI1' && p.reason === 'NOT_INDEXED'));
});

test('apply without setSharing indexes missing files and asks confirmation for sharing', () => {
  const { products, imageRows, files } = fixture();
  const { context, imageSheet, driveFiles, driveCalls } = createBackend({ products, imageRows, files });
  const report = context.repairProductImages({ dryRun: false });
  assert.equal(report.dry_run, false);
  assert.equal(report.index_rows_written, 3, 'NOT_INDEXED, EMPTY_INDEX_URL and URL_FORMAT_DIFFERS are rewritten');
  assert.equal(driveCalls.filter(c => c[0] === 'setSharing').length, 0);
  assert.equal(driveFiles['f-priv'].access, 'PRIVATE');
  const priv = report.unfixable.find(u => u.code === 'PRIV1');
  assert.equal(priv.reason, 'NOT_LINK_SHARED');
  assert.equal(priv.needs_confirmation, true);

  const niRow = imageSheet.values.find(r => r[2] === 'f-ni');
  assert.ok(niRow, 'index row for f-ni was added');
  assert.equal(niRow[3], thumb('f-ni', '2026-02-03T04:05:06.000Z'));
  assert.equal(niRow[6], 'active');
  const emptyRow = imageSheet.values.find(r => r[2] === 'f-empty');
  // Drive's lastUpdated serializes with milliseconds, matching the Drive API modifiedTime format.
  assert.equal(emptyRow[3], thumb('f-empty', '2026-01-01T00:00:00.000Z'));
});

test('apply with setSharing sets Anyone-with-link Viewer only on NOT_LINK_SHARED files', () => {
  const { products, imageRows, files } = fixture();
  const { context, driveFiles, driveCalls } = createBackend({ products, imageRows, files });
  const report = context.repairProductImages({ dryRun: false, setSharing: true });
  assert.equal(report.sharing_updated, 1);
  assert.deepEqual(driveFiles['f-priv'].setSharingCalls, [['ANYONE_WITH_LINK', 'VIEW']]);
  assert.equal(driveCalls.filter(c => c[0] === 'setSharing').length, 1);
  assert.ok(report.fixed.some(f => f.code === 'PRIV1'));
});

test('repair reports products it cannot fix without changing them', () => {
  const { products, imageRows, files } = fixture();
  const { context, driveCalls } = createBackend({ products, imageRows, files });
  const report = context.repairProductImages({ dryRun: false, setSharing: true });
  const unfixable = Object.fromEntries(report.unfixable.map(u => [u.code, u.reason]));
  assert.equal(unfixable.MISS1, 'DRIVE_FILE_MISSING');
  assert.equal(unfixable.PDF1, 'NOT_IMAGE_FILE');
  assert.equal(unfixable.TRASH1, 'DRIVE_FILE_TRASHED');
  assert.equal(driveCalls.filter(c => c[0] === 'setSharing' && c[1] !== 'f-priv').length, 0);
});

test('serializer emits image_file_id for the Flutter fallback', () => {
  const { context } = createBackend();
  const item = context._serializeProductForRole(
    { code: 'A1', name: 'n', image_file_id: ' f-ok ', price: 1 },
    'admin', '', 'USD', false,
  );
  assert.equal(item.image_file_id, 'f-ok');
});
