const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const imageHeaders = [
  'image_name', 'normalized_name', 'file_id', 'image_url',
  'mime_type', 'last_checked', 'status', 'modified_time',
];
const productHeaders = ['code', 'name', 'image_name', 'image_url'];

function sheet(name, headers, rows) {
  const values = [headers, ...rows];
  return {
    name,
    getName: () => name,
    getDataRange: () => ({ getValues: () => values.map(row => row.slice()) }),
    getLastRow: () => values.length,
    getLastColumn: () => headers.length,
    getRange(row, column, rowCount, columnCount) {
      return {
        getValues: () => Array.from({ length: rowCount }, (_, r) =>
          Array.from({ length: columnCount }, (_, c) =>
            values[row + r - 1]?.[column + c - 1] ?? '',
          ),
        ),
      };
    },
  };
}

function createBackend(count, { duplicateImageNames = false } = {}) {
  const products = Array.from({ length: count }, (_, index) => [
    `P-${String(index).padStart(5, '0')}`,
    `Part ${index}`,
    duplicateImageNames ? 'shared-image' : `image-${index}`,
    '',
  ]);
  const images = Array.from({ length: count }, (_, index) => [
    duplicateImageNames && index > 0
      ? `other-${index}.png`
      : duplicateImageNames
          ? 'shared-image.png'
          : `image-${index}.png`,
    duplicateImageNames && index > 0
      ? `other-${index}`
      : duplicateImageNames
          ? 'shared-image'
          : `image-${index}`,
    `file-${index}`,
    `https://drive.google.com/thumbnail?id=file-${index}`,
    'image/png',
    '',
    'active',
    '2026-01-01T00:00:00.000Z',
  ]);
  const files = new Set(Array.from({ length: count }, (_, index) => `file-${index}`));
  const driveReads = new Map();
  const sheets = [
    sheet('Products', productHeaders, products),
    sheet('New_Products', productHeaders, []),
    sheet('Product_Images', imageHeaders, images),
  ];
  const context = {
    Date, JSON, Math, Object, Array, String, Number, Error, RegExp,
    Logger: { log() {} },
    Utilities: {
      DigestAlgorithm: { SHA_256: 'SHA-256' },
      computeDigest: (_, value) =>
        Array.from(crypto.createHash('sha256').update(value).digest()),
    },
    SpreadsheetApp: {
      openById: () => ({ getSheetByName: name => sheets.find(s => s.name === name) }),
    },
    PropertiesService: {
      getScriptProperties: () => ({ getProperty: () => 'test-sheet' }),
    },
    DriveApp: {
      Access: { ANYONE: 'ANYONE', ANYONE_WITH_LINK: 'ANYONE_WITH_LINK' },
      getFileById(id) {
        driveReads.set(id, (driveReads.get(id) || 0) + 1);
        if (!files.has(id)) throw new Error('not found');
        return { getSharingAccess: () => 'ANYONE_WITH_LINK' };
      },
    },
  };
  vm.createContext(context);
  vm.runInContext(
    fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8'),
    context,
  );
  return { context, driveReads };
}

async function benchmark(count, pageSize) {
  const backend = createBackend(count);
  const started = Date.now();
  let offset = 0;
  let requests = 0;
  let serverReportedMs = 0;
  while (true) {
    const result = backend.context.diagnoseImages({ offset, limit: pageSize });
    requests++;
    serverReportedMs += result.timing_ms.total;
    if (result.next_offset == null) break;
    offset = result.next_offset;
  }
  return {
    elapsedMs: Date.now() - started,
    requests,
    serverReportedMs,
    driveReads: [...backend.driveReads.values()].reduce((sum, count) => sum + count, 0),
  };
}

test('diagnostics accept up to 500 records and return stable source signatures and timings', () => {
  const backend = createBackend(600);
  const result = backend.context.diagnoseImages({ limit: 900 });
  assert.equal(result.limit, 500);
  assert.equal(result.page_total, 500);
  assert.equal(result.next_offset, 500);
  assert.equal(result.page_with_image, 500);
  assert.match(result.catalog_signature, /^[a-f0-9]{64}$/);
  assert.match(result.image_index_signature, /^[a-f0-9]{64}$/);
  assert.ok(result.timing_ms.catalog_read >= 0);
  assert.ok(result.timing_ms.image_index_read >= 0);
  assert.ok(result.timing_ms.map_build >= 0);
  assert.ok(result.timing_ms.classify >= 0);
  assert.ok(result.timing_ms.total >= 0);
});

test('Drive sharing is checked once per distinct file within a page', () => {
  const backend = createBackend(2, { duplicateImageNames: true });
  const report = backend.context.diagnoseImages({ limit: 2 });
  assert.equal(report.page_with_image, 2);
  assert.equal(backend.driveReads.get('file-0'), 1);
  assert.equal(backend.driveReads.has('file-1'), false);
});

test('synthetic scan records page-count and elapsed-time comparison at 600 products', async () => {
  const legacyPageSize = await benchmark(600, 50);
  const optimizedPageSize = await benchmark(600, 250);
  assert.equal(legacyPageSize.requests, 12);
  assert.equal(optimizedPageSize.requests, 3);
  assert.equal(legacyPageSize.driveReads, 600);
  assert.equal(optimizedPageSize.driveReads, 600);
  console.log(
    `600-product synthetic scan: page-size 50 = ${legacyPageSize.requests} requests, ` +
    `${legacyPageSize.elapsedMs}ms; page-size 250 = ${optimizedPageSize.requests} requests, ` +
    `${optimizedPageSize.elapsedMs}ms (server timers ${legacyPageSize.serverReportedMs}ms -> ` +
    `${optimizedPageSize.serverReportedMs}ms).`,
  );
});
