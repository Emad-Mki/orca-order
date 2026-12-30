/**
* ============================================================
* Orca Order Backend - Google Apps Script
* ============================================================
*/

function setupSystem() {
  const ss = _ss();

  const props = PropertiesService.getScriptProperties();
  if (!props.getProperty('PRODUCT_IMAGES_FOLDER_ID')) {
    Logger.log('PRODUCT_IMAGES_FOLDER_ID غير مضبوط في Script Properties');
  }

  Object.keys(H).forEach((name) => {
    let sheet = ss.getSheetByName(name);
    if (!sheet) sheet = ss.insertSheet(name);
    if (sheet.getLastRow() === 0) {
      sheet.appendRow(H[name]);
    } else {
      // تحديث الأعمدة الناقصة
      const existingHeaders = sheet.getRange(1, 1, 1, sheet.getLastColumn()).getValues()[0].map(String);
      const missingCols = H[name].filter(h => !existingHeaders.includes(h));
      missingCols.forEach(col => {
        sheet.getRange(1, existingHeaders.length + missingCols.indexOf(col) + 1).setValue(col);
      });
    }
    sheet.setFrozenRows(1);
    _formatTextColumns_(sheet);
    if (['Sessions', 'LoginAttempts', 'SecurityLog'].includes(name)) {
      _protectSecuritySheet_(sheet);
    }
  });

  _migrateSessionTokens_();
  PropertiesService.getScriptProperties()
    .setProperty('ORCA_SECURITY_SCHEMA_VERSION', '1');
  ['Sessions', 'LoginAttempts', 'SecurityLog'].forEach(name => {
    const sheet = ss.getSheetByName(name);
    if (sheet && !sheet.isSheetHidden()) sheet.hideSheet();
  });
  _ensureShopCustomer_();
  try {
    installNotificationRetryTrigger();
  } catch (error) {
    Logger.log('Notification retry trigger setup failed: ' + String(error));
  }
  try {
    installWeeklyCustomerBalanceTrigger();
  } catch (error) {
    Logger.log('Weekly balance trigger setup failed: ' + String(error));
  }
}

// ============================================================
// 1. مخطط الجداول (Schema)
// ============================================================
const H = {
  Users: ['user_id','username','password_hash','salt','full_name','phone','role','customer_id','status','must_change_password','created_at','last_login','city','address','email','customer_type','internal_notes','sales_stock_id','cash_box_id','updated_at','updated_by','can_view_wholesale_price','wholesale_price_permission_updated_by','wholesale_price_permission_updated_at','notification_preferences','creation_request_id','creation_payload_hash'],
  Customers: ['customer_id','full_name','company_name','phone','address','province','notes','opening_usd','opening_syp','status','created_at','is_system_record','creation_request_id','credit_limit_usd','payment_term_days','credit_limit_enabled','credit_margin_percent','credit_limit_note','display_currency'],
  Customer_Opening_Requests: ['request_id','customer_id','requested_by','requested_at','reason','opening_usd_before','opening_syp_before','opening_usd_after','opening_syp_after','status','decided_by','decided_at','decision_reason'],
  Products: ['code','name','image_name','group','origin','unit_1','quantity','minimum_stock','unit_2','factor_2','quantity_2','unit_3','factor_3','quantity_3','display_price','price_2','price_3','currency','notes','updated_at','updated_by','image_file_id','sub_group','oem','availability_status','wholesale_price','quantity_price','quantity_threshold','quantity_unit','shelf_location',  'isolated_quantity','damaged_quantity',  'expected_inbound_quantity','version','barcode','created_at','created_by','cost_usd'],
  Offers: ['offer_id','product_code','title','unit','old_price','offer_price','currency','min_quantity','starts_at','ends_at','note','enabled','sort_order','revision','created_at','created_by','updated_at','updated_by','archived_at','archived_by','bundle_items'],
  Orders: ['order_id', 'order_number', 'customer_id', 'customer_name', 'status', 'currency', 'note', 'accounting_invoice_no', 'accounting_invoice_no_updated_by', 'accounting_invoice_no_updated_at', 'discount_type', 'discount_input', 'discount', 'discount_reason', 'discount_status', 'discount_approved_by', 'discount_approved_at', 'is_read', 'is_new', 'cancellation_reason', 'cancelled_at', 'cancelled_by', 'created_at', 'updated_at', 'created_by', 'subtotal', 'total', 'priced_by', 'priced_at', 'accountant_notes', 'posting_id', 'posted_at', 'matching_status', 'revision_no', 'client_request_id','financial_posting_status','financial_posting_id','financial_posted_at','due_date','payment_term_days','credit_override_reason','credit_override_by','credit_override_at','reservation_status','reserved_at','reservation_expires_at','reservation_released_at','reservation_released_by','reservation_release_reason','preorder_accepted','exchange_rate_used','rate_id'],
  Order_Items: ['item_id', 'order_id', 'order_number', 'code', 'name_snapshot', 'unit', 'unit_factor', 'base_price_snapshot', 'unit_price_snapshot', 'unit_1', 'unit_2', 'factor_2', 'unit_3', 'factor_3', 'quantity_requested', 'quantity_approved', 'quantity_prepared', 'display_price_snapshot', 'final_price', 'currency', 'status', 'customer_note', 'accountant_note', 'warehouse_note', 'warehouse_package_numbers', 'warehouse_package_type', 'warehouse_custom_package_type', 'total_price', 'offer_id', 'offer_revision', 'offer_old_price', 'offer_min_quantity', 'offer_starts_at', 'offer_ends_at','price_currency','price_syp','fx_rate','fx_source','price_usd_snapshot','cost_usd_snapshot'],
  Customer_Product_Prices: ['customer_id','product_code','unit','unit_factor','currency','unit_price','source_type','source_id','source_number','updated_at','updated_by'],
  Payments: ['payment_id','customer_id','order_id','amount','currency','box_type','method','payment_date','note','created_by','created_at','action_type','payment_method','invoice_currency','invoice_equivalent','exchange_rate','reference','client_request_id','change_amount','change_currency','receipt_id','reversal_of','return_id','credit_source_invoice_id','payment_voucher_id','payee','receipt_input_rate_json','opening_input_amount_json','seller_id','payment_source'],
  Boxes_Balance: ['box_id','box_name','currency','balance','last_updated'],
  Sham_Cash_Balance: ['id','currency','balance','last_updated'],
  Inventory_Movements: ['movement_id','code','type','quantity','note','created_by','created_at', 'reference_id', 'posting_id', 'is_correction','return_item_id','client_request_id','delta'],
  Inventory_Receipt_Reviews: ['review_id','movement_id','code','quantity','status','created_by','created_at','reviewed_by','reviewed_at','reversal_movement_id'],
  Inventory_Receipt_Requests: ['request_id','user_id','code','quantity','note','created_at','unit_snapshot_json'],
  Inventory_Receipts: ['receipt_id','document_number','supplier','supplier_invoice_reference','note','attachment_base64','status','created_by','created_at','approved_by','approved_at','stock_batch_id','client_request_id','request_payload_json'],
  Inventory_Receipt_Items: ['item_id','receipt_id','code','name_snapshot','unit_snapshot','quantity','note','movement_id'],
  Shipments: ['shipment_id','order_id','delivery_method','carrier','tracking_no','province','shipping_cost_internal','shipping_cost_currency','package_count','carton_count','bag_count','shipping_date','status','note','warehouse_note','invoice_id','package_types_json','weight_kg','dimensions','client_request_id'],
  Low_Stock_Requests: ['request_id','code','requested_qty','status','note','created_by','created_at'],
  Notifications: ['notification_id','event_id','event_type','title','body','target_role','target_user_id','customer_id','order_id','invoice_id','product_id','deep_link','created_at','sent_at','read_at','is_read','status','created_by','retry_count','last_error','last_attempt_at','delivered_device_ids','user_id','type','entity_type','entity_id','recipient_type','recipient_count','client_request_id','request_payload_hash'],
  User_Devices: ['device_id','user_id','fcm_token','fcm_target_type','platform','app_version','last_active_at','is_active','enabled','created_at','updated_at'],
  Audit_Log: ['log_id','user_id','action','entity','entity_id','details','created_at'],
  Sessions: ['session_id','user_id','token_hash','device_id','device_name','created_at','last_seen','revoked_at','version','session_type','revoked_reason','token','expires_at','active','ip','login_at','last_activity','previous_token_hash','previous_token_valid_until'],
  LoginAttempts: ['key','type','failed_count','first_failed_at','locked_until','last_device_id','notified','version'],
  SecurityLog: ['event_id','time','event','username','user_id','device_id','details','is_read','read_by','read_at'],
  Product_Images: ['image_name', 'normalized_name', 'file_id', 'image_url', 'mime_type', 'last_checked', 'status', 'modified_time'],
  New_Products: ['code','name','description','unit','price','image_url','show_in_new','created_at'],
  Sales_Stock: ['user_id','code','quantity','updated_at','updated_by'],
  Sales_Invoices: ['invoice_id','invoice_number','created_by','created_by_role','customer_id','customer_name','buyer_name','buyer_phone','seller_id','invoice_date','created_at','updated_at','modified_by','revision','status','stock_source','currency','subtotal','discount','discount_type','discount_input','discount_reason','net_total','amount_received','payment_currency','payment_method','rate_syp_per_usd','equivalent_received','change_amount','net_received','notes','payment_reference','cash_box_id','client_request_id','total_received_usd','total_refunded_usd','net_paid_usd','balance_due_usd','financial_status','payment_detail_version','void_request_id','void_reason','due_date','payment_term_days','credit_override_reason','credit_override_by','credit_override_at','exchange_rate_used','rate_id'],
  Sales_Invoice_Items: ['item_id','invoice_id','code','name_snapshot','unit','unit_factor','quantity','unit_price','line_total','note','stock_source'],
  Sales_Invoice_Audit: ['audit_id','invoice_id','user_id','created_at','action','reason','before_json','after_json','return_id'],
  Sales_Invoice_Allocations: ['allocation_id','receipt_id','invoice_id','customer_id','amount_usd','created_by','created_at','client_request_id','allocation_type','return_id','currency','exchange_rate','reversal_of'],
  Sales_Returns: ['return_id','source_type','original_invoice_id','original_order_id','invoice_number','customer_id','customer_name','return_date','status','reason','note','currency','subtotal','discount_allocated','net_total','settlement_method','client_request_id','created_by','approved_by','approved_at','received_at','updated_at'],
  Sales_Return_Items: ['return_item_id','return_id','original_item_id','code','name_snapshot','unit','unit_factor','original_quantity','previously_returned_quantity','quantity','unit_price','gross_amount','discount_allocated','net_amount','disposition','received_quantity'],
  Sales_Return_Allocations: ['return_allocation_id','return_id','invoice_id','customer_id','allocation_type','amount_usd','currency','amount','exchange_rate','exchange_source','reference','created_at','created_by','client_request_id'],
  Sales_Discounts: ['discount_entry_id','account_code','account_name','source_type','source_id','invoice_id','customer_id','customer_name','discount_type','discount_input','amount','currency','subtotal','net_total','reason','entry_type','reversal_of','created_by','created_at','exchange_rate','exchange_reference'],
  App_Settings: ['key','value','updated_at','updated_by'],
  Exchange_Rates: ['id','rate','base_pair','effective_from','created_by','note'],
  Support_Tickets: ['ticket_id','user_id','username','created_at','type','description','diagnostics_json','attachment_base64','status','response','updated_at','updated_by','client_request_id'],
  Stock_Batches: ['batch_id','request_id','status','requested_by','requested_by_name','requested_role','note','item_count','items_json','result_json','created_at','decided_by','decided_at','decision_note'],
  Stocktake_Sessions: ['stocktake_id','request_id','request_payload_hash','status','requested_by','requested_by_name','requested_role','note','item_count','difference_count','matched_count','conflict_count','created_at'],
  Stocktake_Items: ['stocktake_id','request_id','request_payload_hash','item_index','code','base_quantity','counted_quantity','difference','server_quantity','current_difference','expected_version','server_version','version_changed','product_found'],
  Counters: ['prefix','series','year','last_number','updated_at'],
}
const ID_PREFIXES = {
  USR: { sheet: 'Users', field: 'user_id' },
  CUS: { sheet: 'Customers', field: 'customer_id' },
  OFR: { sheet: 'Offers', field: 'offer_id' },
  ORD: { sheet: 'Orders', field: 'order_id' },
  ITM: { sheet: 'Order_Items', field: 'item_id' },
  PAY: { sheet: 'Payments', field: 'payment_id' },
  SIV: { sheet: 'Sales_Invoices', field: 'invoice_id' },
  EXR: { sheet: 'Exchange_Rates', field: 'id' },
  SII: { sheet: 'Sales_Invoice_Items', field: 'item_id' },
  ALC: { sheet: 'Sales_Invoice_Allocations', field: 'allocation_id' },
  RCP: { sheet: 'Payments', field: 'receipt_id' },
  PVO: { sheet: 'Payments', field: 'payment_voucher_id' },
  SHP: { sheet: 'Shipments', field: 'shipment_id' },
  LSR: { sheet: 'Low_Stock_Requests', field: 'request_id' },
  TKT: { sheet: 'Support_Tickets', field: 'ticket_id' },
  MOV: { sheet: 'Inventory_Movements', field: 'movement_id' },
  GRN: { sheet: 'Inventory_Receipts', field: 'receipt_id' },
  PST: { sheet: 'Orders', field: 'posting_id' },
  AUD: { sheet: 'Audit_Log', field: 'log_id' },
  AIA: { sheet: 'Sales_Invoice_Audit', field: 'audit_id' },
  NTF: { sheet: 'Notifications', field: 'notification_id' },
  RMA: { sheet: 'Sales_Returns', field: 'return_id' },
  RIT: { sheet: 'Sales_Return_Items', field: 'return_item_id' },
  RAL: { sheet: 'Sales_Return_Allocations', field: 'return_allocation_id' },
  DSC: { sheet: 'Sales_Discounts', field: 'discount_entry_id' },
};
const SALES_RETURN_ID_PREFIXES_ = {
  return: 'RMA',
  item: 'RIT',
  allocation: 'RAL',
};
const _PASSWORD_HASH_ITERATIONS_ = 120000;
const _SHA256_CONSTANTS_ = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
  0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
  0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
  0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

// ============================================================
// 2. الدوال المساعدة الأساسية (Core Helpers)
// ============================================================
let _spreadsheetCache_ = null;

function _ss() {
  const id = PropertiesService.getScriptProperties().getProperty('SPREADSHEET_ID');
  if (!id) throw new Error('SPREADSHEET_ID غير مضبوط في Script Properties');
  if (!_spreadsheetCache_ || _spreadsheetCache_.id !== id) {
    _spreadsheetCache_ = { id: id, ss: SpreadsheetApp.openById(id) };
  }
  return _spreadsheetCache_.ss;
}

function _requiredScriptProperty_(name) {
  const value = String(PropertiesService.getScriptProperties().getProperty(name) || '').trim();
  if (!value) throw new Error(name + ' غير مضبوط في Script Properties');
  return value;
}

function _isActiveStatus_(status) {
  const value = String(status || '').trim().toLowerCase();
  return value === '' || value === 'active';
}

function _now() {
  return new Date().toISOString();
}

function _idSequenceWidth_() {
  const configured = Number(
    PropertiesService.getScriptProperties().getProperty('ID_SEQUENCE_WIDTH') || 8
  );
  if (!Number.isInteger(configured) || configured < 6 || configured > 12) {
    throw new Error('إعداد عرض التسلسل غير صالح؛ يجب أن يكون بين 6 و12 خانة');
  }
  return configured;
}

function isValidNewId(id, prefix) {
  const entry = ID_PREFIXES[String(prefix || '')];
  if (!entry || !/^[A-Z]{3,5}$/.test(String(prefix))) return false;
  return new RegExp(
    '^' + prefix + '-[A-Z]\\d{2}\\d{' + _idSequenceWidth_() + '}$'
  ).test(String(id || ''));
}

function generateId(prefix, count, lockHeld) {
  const key = String(prefix || '').trim().toUpperCase();
  const target = ID_PREFIXES[key];
  const batchSize = count === undefined ? 1 : Number(count);
  if (!target || !Number.isSafeInteger(batchSize) || batchSize < 1 || batchSize > 5000) {
    throw new Error('نوع المعرّف أو عدد المعرّفات المطلوبة غير صالح');
  }
  const lock = lockHeld ? null : LockService.getScriptLock();
  if (lock && !lock.tryLock(20000)) {
    throw new Error('عدادات المعرّفات مشغولة؛ أعد المحاولة بعد قليل');
  }
  try {
    const ss = _ss();
    let counterSheet = ss.getSheetByName('Counters');
    if (!counterSheet) {
      counterSheet = ss.insertSheet('Counters');
    }
    if (counterSheet.getLastRow() === 0) {
      counterSheet.appendRow(H.Counters);
    }

    const width = _idSequenceWidth_();
    const year = Number(Utilities.formatDate(new Date(), Session.getScriptTimeZone(), 'yyyy'));
    const yearText = String(year).slice(-2);
    const series = String(
      PropertiesService.getScriptProperties().getProperty('ID_SERIES_' + key) || 'A'
    ).toUpperCase();
    if (!/^[A-Z]$/.test(series)) throw new Error('حرف سلسلة المعرّف غير صالح للبادئة ' + key);

    const counterValues = counterSheet.getDataRange().getValues();
    const headers = (counterValues[0] || []).map(String);
    const prefixIndex = headers.indexOf('prefix');
    const seriesIndex = headers.indexOf('series');
    const yearIndex = headers.indexOf('year');
    const numberIndex = headers.indexOf('last_number');
    const updatedIndex = headers.indexOf('updated_at');
    if ([prefixIndex, seriesIndex, yearIndex, numberIndex, updatedIndex].some(i => i < 0)) {
      throw new Error('أعمدة ورقة Counters غير مكتملة؛ شغّل setupSystem أولاً');
    }
    let counterRow = -1;
    let lastNumber = 0;
    for (let i = 1; i < counterValues.length; i++) {
      if (String(counterValues[i][prefixIndex]) === key &&
          String(counterValues[i][seriesIndex]) === series &&
          Number(counterValues[i][yearIndex]) === year) {
        if (counterRow >= 0) {
          throw new Error('يوجد أكثر من عدّاد للبادئة والسلسلة والسنة المحددة');
        }
        counterRow = i + 1;
        lastNumber = Number(counterValues[i][numberIndex]);
      }
    }

    const targetSheet = ss.getSheetByName(target.sheet);
    if (!targetSheet) throw new Error('جدول المعرّفات غير موجود: ' + target.sheet);
    const targetHeaders = _getHeaders(target.sheet);
    const idColumn = targetHeaders.indexOf(target.field) + 1;
    if (idColumn < 1) throw new Error('عمود المعرّف غير موجود: ' + target.sheet + '.' + target.field);
    if (counterRow < 0) {
      // بذر العدّاد الجديد من المعرّفات الموجودة مرة واحدة فقط؛ بعدها صف Counters هو الفهرس
      const lastRow = targetSheet.getLastRow();
      if (lastRow > 1) {
        const existingIds = targetSheet.getRange(2, idColumn, lastRow - 1, 1).getValues();
        const pattern = new RegExp(
          '^' + key + '-' + series + yearText + '(\\d{' + width + '})$'
        );
        existingIds.forEach(row => {
          const match = pattern.exec(String(row[0] || ''));
          if (match) lastNumber = Math.max(lastNumber, Number(match[1]));
        });
      }
    }
    const maxSequence = Math.pow(10, width) - 1;
    if (!Number.isSafeInteger(lastNumber) || lastNumber < 0 || lastNumber > maxSequence) {
      throw new Error('قيمة عدّاد المعرّفات غير صالحة للبادئة ' + key);
    }
    if (lastNumber + batchSize > maxSequence) {
      throw new Error(
        'نفد تسلسل ' + key + '-' + series + ' لسنة ' + year +
        '؛ اضبط حرف سلسلة جديدًا يدويًا قبل إنشاء سجلات إضافية'
      );
    }
    const ids = [];
    for (let i = 1; i <= batchSize; i++) {
      ids.push(
        key + '-' + series + yearText +
        String(lastNumber + i).padStart(width, '0')
      );
    }
    const now = _now();
    const rowValues = [key, series, year, lastNumber + batchSize, now];
    if (counterRow < 0) {
      counterSheet.getRange(counterSheet.getLastRow() + 1, 1, 1, H.Counters.length)
        .setValues([rowValues]);
    } else {
      counterSheet.getRange(counterRow, 1, 1, H.Counters.length).setValues([rowValues]);
    }
    return batchSize === 1 ? ids[0] : ids;
  } finally {
    if (lock) lock.releaseLock();
  }
}

function _digest(str) {
  return Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, str)
    .map((b) => ('0' + (b & 255).toString(16)).slice(-2))
    .join('');
}

/**
 * قراءة جميع الصفوف من ورقة مع تحويلها إلى كائنات باستخدام العناوين الفعلية
 */
function _all(name) {
  const ss = _ss();
  const sheet = ss.getSheetByName(name);
  if (!sheet) return [];
  const values = name === 'Product_Images'
    ? sheet.getLastRow()
      ? sheet.getRange(
        1,
        1,
        sheet.getLastRow(),
        Math.min(sheet.getLastColumn(), H.Product_Images.length)
      ).getValues()
      : []
    : sheet.getDataRange().getValues();
  if (values.length === 0) return [];
  const headers = values.shift();
  let displayCodes = null;
  let codeColumn = -1;
  if ((name === 'Products' || name === 'New_Products') &&
      typeof sheet.getDataRange().getDisplayValues === 'function') {
    codeColumn = headers.findIndex(h => String(h).trim() === 'code');
    if (codeColumn >= 0 && values.length) {
      displayCodes = sheet.getRange(2, codeColumn + 1, values.length, 1).getDisplayValues();
    }
  }
  return values.map((row, index) => {
    if (row.join('').trim() === '') return null;
    const item = Object.fromEntries(headers.map((h, i) => [String(h).trim(), row[i]]));
    if (displayCodes) {
      let code = String(displayCodes[index][0] || '').trim();
      if (typeof row[codeColumn] === 'number' && Number.isInteger(row[codeColumn])) {
        code = code.replace(/^(\d+)\.0+$/, '$1');
      }
      Object.defineProperty(item, '_image_lookup_code', { value: code });
    }
    return item;
  }).filter(Boolean);
}

// Read the displayed phone text so numeric Sheets cells retain their formatting.
function _displayTextByIdForPrint_(sheetName, idColumn, valueColumn) {
  const sheet = _ss().getSheetByName(sheetName);
  if (!sheet) return {};
  const rows = sheet.getDataRange().getDisplayValues();
  if (!rows.length) return {};
  const headers = rows[0].map(h => String(h).trim());
  const id = headers.indexOf(idColumn);
  const phone = headers.indexOf(valueColumn);
  if (id < 0 || phone < 0) return {};
  const result = {};
  rows.slice(1).forEach(row => {
    const key = String(row[id] || '').trim();
    if (key) result[key] = String(row[phone] || '').trim();
  });
  return result;
}

// Phone of the signed-in account only, read as display text (keeps leading 0 / +).
function _ownPhoneText_(userId) {
  const id = String(userId || '').trim();
  if (!id) return '';
  return _displayTextByIdForPrint_('Users', 'user_id', 'phone')[id] || '';
}

function _customerPhonesForPrint_() {
  return _displayTextByIdForPrint_('Customers', 'customer_id', 'phone');
}

/**
 * الحصول على رؤوس الأعمدة الفعلية من ورقة
 */
function _getHeaders(sheetName) {
  const sheet = _ss().getSheetByName(sheetName);
  if (!sheet) return [];
  const lastCol = sheet.getLastColumn();
  if (lastCol === 0) return [];
  return sheet.getRange(1, 1, 1, lastCol).getValues()[0].map(h => String(h).trim());
}

function _requireColumns_(sheetName, requiredColumns) {
  const headers = _getHeaders(sheetName);
  const missing = requiredColumns.filter(column => headers.indexOf(column) < 0);
  if (missing.length) {
    throw _apiError(
      'SCHEMA_NOT_READY',
      'مخطط ورقة ' + sheetName + ' غير مهيأ (' + missing.join(', ') + ')؛ شغّل setupSystem أولاً',
      false
    );
  }
}

function _ensureFeatureSheets_() {
  const ss = _ss();
  [
    'App_Settings', 'Exchange_Rates', 'Support_Tickets', 'Stock_Batches',
    'Inventory_Receipts', 'Inventory_Receipt_Items', 'Inventory_Receipt_Reviews', 'Notifications',
    'Stocktake_Sessions', 'Stocktake_Items', 'Customer_Opening_Requests',
  ].forEach(name => {
    let sheet = ss.getSheetByName(name);
    if (!sheet) sheet = ss.insertSheet(name);
    const expected = H[name];
    if (sheet.getLastRow() === 0) {
      sheet.appendRow(expected);
      return;
    }
    const headers = _getHeaders(name);
    expected.filter(column => headers.indexOf(column) < 0).forEach(column => {
      sheet.getRange(1, sheet.getLastColumn() + 1).setValue(column);
    });
  });
}

const SHEET_TEXT_COLUMN_PATTERN_ = /^(code|barcode|reference)$|(^|_)phone$/i;

function _isSheetTextColumn_(header) {
  return SHEET_TEXT_COLUMN_PATTERN_.test(String(header || '').trim());
}

// يضبط تنسيق النص على العمود كاملاً حتى تحفظ الصفوف الجديدة الأصفار البادئة
function _formatTextColumns_(sheet) {
  const lastColumn = sheet.getLastColumn();
  const dataRows = sheet.getMaxRows() - 1;
  if (lastColumn < 1 || dataRows < 1) return;
  const headers = sheet.getRange(1, 1, 1, lastColumn).getValues()[0];
  headers.forEach((header, index) => {
    if (_isSheetTextColumn_(header)) {
      sheet.getRange(2, index + 1, dataRows, 1).setNumberFormat('@');
    }
  });
}

// يمنع تفسير النص كصيغة (مثل =IMPORTDATA) دون المساس بالأرقام
function _safeSheetCell_(value) {
  if (typeof value !== 'string' || !/^\s*[=+\-@]/.test(value)) return value;
  const trimmed = value.trim();
  if (trimmed !== '' && Number.isFinite(Number(trimmed))) return value;
  return "'" + value;
}

function _sheetCellValue_(header, value) {
  if (_isSheetTextColumn_(header)) return _safeSheetCell_(String(value ?? ''));
  return _safeSheetCell_(value);
}

/**
 * كتابة كائن إلى ورقة باستخدام العناوين الفعلية (وليس الترتيب الثابت)
 * هذه الدالة تقرأ العناوين الفعلية من الورقة ثم تكتب القيم في الأعمدة الصحيحة
 */
function _add(name, obj) {
  try {
    return _addRow_(name, obj);
  } finally {
    if (name === 'Payments') _bumpPaymentsRevision_();
  }
}

function _addRow_(name, obj) {
  if (name === 'Audit_Log') return _auditAppendLegacy_(obj);
  const sheet = _ss().getSheetByName(name);
  if (!sheet) throw new Error('الجدول غير موجود: ' + name);

  // قراءة العناوين الفعلية من الورقة
  const actualHeaders = _getHeaders(name);

  if (actualHeaders.length === 0) {
    // إذا لم تكن هناك عناوين، نستخدم المخطط H ونضيفه أولاً
    const schemaHeaders = H[name] || [];
    if (schemaHeaders.length > 0) {
      sheet.appendRow(schemaHeaders);
      const rowNumber = sheet.getLastRow() + 1;
      schemaHeaders.forEach((header, index) => {
        if (_isSheetTextColumn_(header)) {
          sheet.getRange(rowNumber, index + 1).setNumberFormat('@');
        }
      });
      sheet.getRange(rowNumber, 1, 1, schemaHeaders.length).setValues([
        schemaHeaders.map((key) => _sheetCellValue_(key, obj[key] ?? '')),
      ]);
    }
    return;
  }

  // كتابة القيم حسب العناوين الفعلية الموجودة في الورقة
  const row = actualHeaders.map((header) => {
    // البحث عن قيمة مطابقة في الكائن المدخل
    // ندعم عدة صيغ لاسم الحقل
    const possibleKeys = [
      header,
      header.toLowerCase(),
      header.replace(/_/g, '').toLowerCase(),
      header.replace(/-/g, '_').toLowerCase()
    ];

    for (const key of possibleKeys) {
      if (obj[key] !== undefined && obj[key] !== null) {
        return obj[key];
      }
    }

    // محاولة البحث بمطابقة جزئية
    for (const objKey of Object.keys(obj)) {
      if (String(objKey).toLowerCase().replace(/_/g, '') === header.toLowerCase().replace(/_/g, '')) {
        return obj[objKey];
      }
    }

    return '';
  });

  const rowNumber = sheet.getLastRow() + 1;
  actualHeaders.forEach((header, index) => {
    if (_isSheetTextColumn_(header)) {
      sheet.getRange(rowNumber, index + 1).setNumberFormat('@');
    }
  });
  const cells = row.map((value, index) => _sheetCellValue_(actualHeaders[index], value));
  sheet.getRange(rowNumber, 1, 1, actualHeaders.length).setValues([cells]);
}

/**
 * تحديث صف موجود بناءً على مفتاح
 */
function _updateByField(sheetName, keyField, keyValue, updates) {
  const sheet = _ss().getSheetByName(sheetName);
  if (!sheet) throw new Error('الجدول غير موجود: ' + sheetName);

  const lastRow = sheet.getLastRow();
  if (lastRow < 2) return false;
  const lastColumn = sheet.getLastColumn();
  const headers = sheet.getRange(1, 1, 1, lastColumn).getValues()[0].map(h => String(h).trim());
  const keyIndex = headers.indexOf(keyField);

  if (keyIndex === -1) throw new Error('حقل المفتاح غير موجود: ' + keyField);

  const keys = sheet.getRange(2, keyIndex + 1, lastRow - 1, 1).getValues();
  const wanted = String(keyValue).trim();
  const found = keys.findIndex(row => String(row[0]).trim() === wanted);
  if (found === -1) return false;

  const rowNumber = found + 2;
  const row = sheet.getRange(rowNumber, 1, 1, headers.length).getValues()[0];
  for (const field of Object.keys(updates)) {
    const colIndex = headers.indexOf(field);
    if (colIndex === -1) continue;
    if (_isSheetTextColumn_(field)) {
      sheet.getRange(rowNumber, colIndex + 1).setNumberFormat('@');
    }
    row[colIndex] = _sheetCellValue_(field, updates[field]);
  }
  sheet.getRange(rowNumber, 1, 1, headers.length).setValues([row]);
  return true;
}

/**
 * البحث عن صفوف بناءً على حقل وقيمة
 */
function _findByField(sheetName, fieldName, value) {
  const allData = _all(sheetName);
  return allData.filter(row => String(row[fieldName] ?? '').trim() === String(value).trim());
}

function _json(o) {
  // تأكد من عدم وجود تعارض بين ok و success
  if (o.success !== undefined && o.ok === undefined) o.ok = o.success;
  return ContentService.createTextOutput(JSON.stringify(o))
    .setMimeType(ContentService.MimeType.JSON);
}

/**
 * نموذج استجابة موحد للـ API
 */
let _usdResponseAllowed_ = false;
const USD_RESPONSE_FIELDS_ = ['fx_rate', 'fx_source', 'price_usd_snapshot', 'cost_usd', 'cost_usd_snapshot'];

function _stripUsdFields_(value) {
  if (Array.isArray(value)) return value.map(_stripUsdFields_);
  if (!value || typeof value !== 'object') return value;
  const out = {};
  Object.keys(value).forEach(function(key) {
    if (USD_RESPONSE_FIELDS_.indexOf(key) < 0) out[key] = _stripUsdFields_(value[key]);
  });
  return out;
}

function _apiResponse(data, error = null, requestId = null) {
  const ok = error === null;
  const res = {
    ok: ok,
    success: ok,
    api_version: "1.3.0",
    request_id: requestId || Utilities.getUuid(),
  };

  if (error) {
    res.data = null;
    const message = typeof error === 'string'
      ? error
      : (error.message || 'خطأ غير معروف في الخادم');
    res.error = {
      code: error.code || 'SERVER_ERROR',
      message: message,
      retryable: error.retryable === true
    };
    res.code = error.code || 'SERVER_ERROR';
    if (error.details) res.error.details = error.details;
    if (error.details && error.details.remaining_seconds !== undefined) {
      res.remaining_seconds = error.details.remaining_seconds;
    }
    res.message = message;
  } else {
    res.data = _usdResponseAllowed_ ? data : _stripUsdFields_(data);
    res.error = null;
  }

  return ContentService.createTextOutput(JSON.stringify(res))
    .setMimeType(ContentService.MimeType.JSON);
}

function _apiError(code, message, retryable, details) {
  const error = new Error(message);
  error.code = code;
  error.retryable = retryable === true;
  if (details) error.details = details;
  return error;
}

function _normalizeRole(role) {
  const value = String(role || '').trim().toLowerCase();
  const aliases = {
    admin: ['admin', 'مدير', 'المدير العام'],
    manager: ['manager', 'مدير فرع'],
    accountant: ['accountant', 'محاسب', 'المحاسب'],
    warehouse: ['warehouse', 'مستودع', 'أمين المستودع'],
    salesperson: ['salesperson', 'sales', 'مندوب مبيعات', 'مندوب', 'موظف مبيعات'],
    customer: ['customer', 'عميل', 'زبون'],
  };
  for (const canonical in aliases) {
    if (aliases[canonical].includes(value)) return canonical;
  }
  return '';
}

function _isTrue_(value) {
  return value === true || ['1', 'true', 'yes', 'active']
    .includes(String(value || '').trim().toLowerCase());
}

function _sha256Bytes_(input) {
  const bytes = input.map(value => value & 255);
  const bitLength = bytes.length * 8;
  bytes.push(0x80);
  while (bytes.length % 64 !== 56) bytes.push(0);
  bytes.push(
    0, 0, 0, 0,
    (bitLength >>> 24) & 255,
    (bitLength >>> 16) & 255,
    (bitLength >>> 8) & 255,
    bitLength & 255
  );

  const state = [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ];
  const words = new Array(64);
  const rotateRight = (value, count) =>
    (value >>> count) | (value << (32 - count));
  for (let offset = 0; offset < bytes.length; offset += 64) {
    for (let i = 0; i < 16; i++) {
      const position = offset + i * 4;
      words[i] = (
        (bytes[position] << 24) |
        (bytes[position + 1] << 16) |
        (bytes[position + 2] << 8) |
        bytes[position + 3]
      ) >>> 0;
    }
    for (let i = 16; i < 64; i++) {
      const x = words[i - 15];
      const y = words[i - 2];
      const s0 = rotateRight(x, 7) ^ rotateRight(x, 18) ^ (x >>> 3);
      const s1 = rotateRight(y, 17) ^ rotateRight(y, 19) ^ (y >>> 10);
      words[i] = (words[i - 16] + s0 + words[i - 7] + s1) >>> 0;
    }

    let a = state[0];
    let b = state[1];
    let c = state[2];
    let d = state[3];
    let e = state[4];
    let f = state[5];
    let g = state[6];
    let h = state[7];
    for (let i = 0; i < 64; i++) {
      const sum1 = rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25);
      const choose = (e & f) ^ (~e & g);
      const temp1 = (h + sum1 + choose + _SHA256_CONSTANTS_[i] + words[i]) >>> 0;
      const sum0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22);
      const majority = (a & b) ^ (a & c) ^ (b & c);
      const temp2 = (sum0 + majority) >>> 0;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) >>> 0;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) >>> 0;
    }
    state[0] = (state[0] + a) >>> 0;
    state[1] = (state[1] + b) >>> 0;
    state[2] = (state[2] + c) >>> 0;
    state[3] = (state[3] + d) >>> 0;
    state[4] = (state[4] + e) >>> 0;
    state[5] = (state[5] + f) >>> 0;
    state[6] = (state[6] + g) >>> 0;
    state[7] = (state[7] + h) >>> 0;
  }
  const output = [];
  state.forEach(word => output.push(
    (word >>> 24) & 255,
    (word >>> 16) & 255,
    (word >>> 8) & 255,
    word & 255
  ));
  return output;
}

function _hmacSha256Bytes_(message, key) {
  let normalizedKey = key.map(value => value & 255);
  if (normalizedKey.length > 64) normalizedKey = _sha256Bytes_(normalizedKey);
  while (normalizedKey.length < 64) normalizedKey.push(0);
  const inner = [];
  const outer = [];
  for (let i = 0; i < 64; i++) {
    inner.push(normalizedKey[i] ^ 0x36);
    outer.push(normalizedKey[i] ^ 0x5c);
  }
  return _sha256Bytes_(outer.concat(_sha256Bytes_(inner.concat(message))));
}

function _passwordHash_(password, salt, iterations) {
  const rounds = iterations || _PASSWORD_HASH_ITERATIONS_;
  const passwordBytes = Utilities.newBlob(String(password)).getBytes();
  const saltBytes = Utilities.newBlob(String(salt)).getBytes();
  const firstBlockInput = saltBytes.concat([0, 0, 0, 1]);
  let block = _hmacSha256Bytes_(firstBlockInput, passwordBytes);
  const result = block.slice();
  for (let i = 1; i < rounds; i++) {
    block = _hmacSha256Bytes_(block, passwordBytes);
    for (let j = 0; j < result.length; j++) result[j] ^= block[j];
  }
  const hex = result.map(b => ('0' + (b & 255).toString(16)).slice(-2)).join('');
  return 'pbkdf2-sha256$' + rounds + '$' + hex;
}

function _verifyPassword_(password, user) {
  const stored = String(user.password_hash || '');
  if (stored.indexOf('pbkdf2-sha256$') === 0) {
    const parts = stored.split('$');
    const rounds = Number(parts[1]);
    if (!Number.isInteger(rounds) || rounds < 10000 || rounds > 250000 ||
        !parts[2]) return false;
    return _secureStringEquals_(
      _passwordHash_(password, user.salt, rounds),
      stored
    );
  }
  return _secureStringEquals_(
    _digest(String(password) + String(user.salt || '')),
    stored
  );
}

const LOGIN_FAILURE_WINDOW_MS_ = 10 * 60 * 1000;
const LOGIN_LOCK_DURATION_MS_ = 7 * 60 * 1000;
const LOGIN_ACCOUNT_FAILURE_LIMIT_ = 5;
const LOGIN_DELAY_BASE_MS_ = 30 * 1000;
const LOGIN_DELAY_MAX_MS_ = 15 * 60 * 1000;
const LOGIN_LOCK_MESSAGE_ = 'تعذر تسجيل الدخول؛ حاول مجددًا بعد انتهاء مهلة الحماية';

function _securityTable_(name) {
  const sheet = _ss().getSheetByName(name);
  if (!sheet || sheet.getLastRow() < 1) return { sheet: sheet, headers: [], rows: [] };
  const values = sheet.getDataRange().getValues();
  return {
    sheet: sheet,
    headers: values[0].map(value => String(value).trim()),
    rows: values.slice(1).map(row => {
      const record = {};
      values[0].forEach((header, index) => {
        record[String(header).trim()] = row[index];
      });
      return record;
    }),
  };
}

function _securityRecord_(table, type, key) {
  return table.rows.find(row =>
    String(row.type || '') === type && String(row.key || '') === key
  ) || null;
}

function _writeSecurityRecord_(table, record) {
  const values = table.headers.map(header =>
    record[header] === undefined || record[header] === null ? '' : record[header]
  );
  const existingIndex = table.rows.findIndex(row =>
    String(row.type || '') === String(record.type || '') &&
    String(row.key || '') === String(record.key || '')
  );
  if (existingIndex < 0) {
    table.sheet.getRange(table.rows.length + 2, 1, 1, values.length)
      .setValues([values]);
    table.rows.push(record);
    return;
  }
  table.sheet.getRange(existingIndex + 2, 1, 1, values.length).setValues([values]);
  table.rows[existingIndex] = record;
}

function _loginLockRemaining_(record, now) {
  const until = record ? Date.parse(String(record.locked_until || '')) : NaN;
  return Number.isFinite(until) && until > now
      ? Math.ceil((until - now) / 1000)
      : 0;
}

function _loginPairKey_(username, deviceId) {
  return String(username || '').trim().toLowerCase() + '|' + String(deviceId || '');
}

function _loginUserLockRemaining_(table, username, now) {
  const prefix = _loginPairKey_(username, '');
  return table.rows.reduce((max, row) => {
    if (String(row.type || '') !== 'user_device' ||
        String(row.key || '').indexOf(prefix) !== 0) {
      return max;
    }
    return Math.max(max, _loginLockRemaining_(row, now));
  }, _loginLockRemaining_(_securityRecord_(table, 'username', String(username || '').trim().toLowerCase()), now));
}

function _loginStatus_(username, deviceId) {
  const now = Date.now();
  const normalized = String(username || '').trim().toLowerCase();
  const table = _securityTable_('LoginAttempts');
  const account = _securityRecord_(table, 'username', normalized);
  const pair = deviceId
      ? _securityRecord_(table, 'user_device', _loginPairKey_(normalized, deviceId))
      : null;
  const remaining = Math.max(
    _loginLockRemaining_(account, now),
    _loginLockRemaining_(pair, now)
  );
  return {
    locked: remaining > 0,
    remaining_seconds: remaining,
    message: remaining > 0 ? LOGIN_LOCK_MESSAGE_ : '',
  };
}

function _resetLoginAttempt_(table, type, key, now) {
  const record = _securityRecord_(table, type, key);
  if (!record) return;
  _writeSecurityRecord_(table, Object.assign({}, record, {
    failed_count: 0,
    first_failed_at: '',
    locked_until: '',
    notified: false,
    version: Number(record.version || 0) + 1,
  }));
}

function _loginProgressiveDelayMs_(overLimit) {
  return Math.min(
    LOGIN_DELAY_MAX_MS_,
    LOGIN_DELAY_BASE_MS_ * Math.pow(2, Math.max(0, overLimit))
  );
}

// الحساب يتأخر تصاعدياً فقط؛ زوج (المستخدم، الجهاز) يُقفل كليًا إلا للمدير العام.
function _recordLoginFailure_(table, type, key, deviceId, now, hardLock) {
  const existing = _securityRecord_(table, type, key);
  const existingFirst = existing ? Date.parse(String(existing.first_failed_at || '')) : NaN;
  const existingUntil = existing ? Date.parse(String(existing.locked_until || '')) : NaN;
  const windowAnchor = Math.max(
    Number.isFinite(existingFirst) ? existingFirst : 0,
    Number.isFinite(existingUntil) ? existingUntil : 0
  );
  const withinWindow = windowAnchor > 0 &&
      now - windowAnchor < LOGIN_FAILURE_WINDOW_MS_;
  const count = withinWindow ? Number(existing.failed_count || 0) + 1 : 1;
  const firstFailedAt = withinWindow
      ? String(existing.first_failed_at)
      : new Date(now).toISOString();
  let lockedUntil = '';
  if (count >= LOGIN_ACCOUNT_FAILURE_LIMIT_) {
    const lockMs = type === 'user_device' && hardLock
        ? LOGIN_LOCK_DURATION_MS_
        : _loginProgressiveDelayMs_(count - LOGIN_ACCOUNT_FAILURE_LIMIT_);
    lockedUntil = new Date(now + lockMs).toISOString();
  }
  const fields = Object.assign({}, existing || {}, {
    key: key,
    type: type,
    failed_count: count,
    first_failed_at: firstFailedAt,
    locked_until: lockedUntil,
    last_device_id: deviceId || '',
    notified: count === LOGIN_ACCOUNT_FAILURE_LIMIT_
        ? false
        : Boolean(existing && existing.notified),
    version: Number(existing && existing.version || 0) + 1,
  });
  _writeSecurityRecord_(table, fields);
  return { locked: Boolean(lockedUntil), count: count, record: fields };
}

function _securityLog_(event, username, userId, deviceId, details) {
  const table = _securityTable_('SecurityLog');
  if (!table.sheet) return;
  const record = {
    event_id: Utilities.getUuid(),
    time: new Date().toISOString(),
    event: String(event || ''),
    username: String(username || ''),
    user_id: String(userId || ''),
    device_id: String(deviceId || ''),
    details: String(details || '').slice(0, 1000),
    is_read: false,
    read_by: '',
    read_at: '',
  };
  const values = table.headers.map(header => record[header] ?? '');
  table.sheet.getRange(table.rows.length + 2, 1, 1, values.length).setValues([values]);
}

function _secureStringEquals_(left, right) {
  const a = String(left || '');
  const b = String(right || '');
  let difference = a.length ^ b.length;
  const length = Math.max(a.length, b.length);
  for (let i = 0; i < length; i++) {
    difference |= (a.charCodeAt(i) || 0) ^ (b.charCodeAt(i) || 0);
  }
  return difference === 0;
}

function _sessionTokenHash_(token) {
  return _digest(String(token || ''));
}

function _sessionIsActive_(session) {
  const sessionType = String(session.session_type || 'session');
  const activeValue = session.active;
  const active = activeValue === '' || activeValue === undefined ||
      activeValue === null || _isTrue_(activeValue);
  return active &&
      sessionType === 'session' &&
      !session.revoked_at;
}

function _revokeUserSessions_(userId, reason, exceptTokenHash) {
  const table = _securityTable_('Sessions');
  let revoked = 0;
  const now = new Date().toISOString();
  const values = table.sheet.getDataRange().getValues();
  const headers = values[0].map(value => String(value).trim());
  let changed = false;
  for (let i = 1; i < values.length; i++) {
    const session = {};
    headers.forEach((header, index) => { session[header] = values[i][index]; });
    const tokenHash = String(session.token_hash || '') ||
        _sessionTokenHash_(session.token);
    if (String(session.user_id) !== String(userId) ||
        tokenHash === String(exceptTokenHash || '') ||
        session.revoked_at) continue;
    const indexOf = field => headers.indexOf(field);
    const revokeIndex = indexOf('revoked_at');
    const versionIndex = indexOf('version');
    const reasonIndex = indexOf('revoked_reason');
    const tokenIndex = indexOf('token');
    if (revokeIndex >= 0) values[i][revokeIndex] = now;
    if (versionIndex >= 0) values[i][versionIndex] = Number(session.version || 0) + 1;
    if (reasonIndex >= 0) values[i][reasonIndex] = reason || 'revoked';
    if (tokenIndex >= 0) values[i][tokenIndex] = '';
    changed = true;
    revoked++;
  }
  if (changed) {
    table.sheet.getRange(1, 1, values.length, headers.length).setValues(values);
  }
  return revoked;
}

function _enforceSingleActiveSession_(userId, keepTokenHash) {
  const table = _securityTable_('Sessions');
  if (!table.sheet || table.sheet.getLastRow() < 3) return;
  const data = table.sheet.getDataRange().getValues();
  const headers = data[0].map(value => String(value).trim());
  const indexes = {};
  headers.forEach((header, index) => { indexes[header] = index; });
  const now = new Date().toISOString();
  let changed = false;
  for (let i = 1; i < data.length; i++) {
    const row = {};
    headers.forEach((header, index) => { row[header] = data[i][index]; });
    const hash = String(row.token_hash || '') ||
        _sessionTokenHash_(row.token);
    if (String(row.user_id || '') !== String(userId) ||
        !_sessionIsActive_(row) ||
        hash === String(keepTokenHash || '')) continue;
    if (indexes.revoked_at !== undefined) data[i][indexes.revoked_at] = now;
    if (indexes.revoked_reason !== undefined) {
      data[i][indexes.revoked_reason] = 'new_device_login';
    }
    if (indexes.version !== undefined) {
      data[i][indexes.version] = Number(row.version || 0) + 1;
    }
    if (indexes.token !== undefined) data[i][indexes.token] = '';
    changed = true;
  }
  if (changed) {
    table.sheet.getRange(1, 1, data.length, headers.length).setValues(data);
  }
}

function _passwordChangeAttemptKey_(userId) {
  const cache = CacheService.getScriptCache();
  const key = 'password-change-attempts:' +
    _digest(String(userId || '')).slice(0, 32);
  const attempts = Number(cache.get(key) || 0);
  if (attempts >= 5) {
    throw _apiError(
      'PASSWORD_CHANGE_RATE_LIMITED',
      'تعذر التحقق من كلمة المرور حاليًا. حاول بعد 15 دقيقة',
      false
    );
  }
  return key;
}

function _recordPasswordChangeAttempt_(key, failed) {
  const cache = CacheService.getScriptCache();
  if (!failed) {
    cache.remove(key);
    return;
  }
  cache.put(key, String(Number(cache.get(key) || 0) + 1), 900);
}

function _removeSessionsForUser_(userId) {
  _revokeUserSessions_(userId, 'credentials_changed');
}

function _touchSessionLastSeen_(token, tokenHash) {
  const cache = CacheService.getScriptCache();
  const cacheKey = 'session-last-seen:' + tokenHash;
  if (cache.get(cacheKey)) return;
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) {
    throw _apiError('BUSY', 'الخادم مشغول، أعد المحاولة بعد قليل', true);
  }
  try {
    if (cache.get(cacheKey)) return;
    const session = _all('Sessions').find(row =>
      String(row.token_hash || '') === tokenHash ||
      (!row.token_hash && String(row.token || '') === String(token || ''))
    );
    if (!session || !_sessionIsActive_(session)) {
      throw _apiError(
        'SESSION_REVOKED',
        'تم إنهاء الجلسة؛ يرجى تسجيل الدخول مجددًا',
        false
      );
    }
    const lastSeen = Date.parse(String(session.last_seen || session.last_activity || ''));
    const now = Date.now();
    if (!Number.isFinite(lastSeen) || now - lastSeen >= 60 * 1000) {
      const timestamp = new Date(now).toISOString();
      _updateByField(
        'Sessions',
        session.token_hash ? 'token_hash' : 'token',
        session.token_hash || session.token,
        {
          last_seen: timestamp,
          last_activity: timestamp,
          version: Number(session.version || 0) + 1,
        }
      );
    }
    cache.put(cacheKey, '1', 60);
  } finally {
    lock.releaseLock();
  }
}

function _auth(token, skipLastSeenUpdate) {
  const normalizedToken = String(token || '').trim();
  if (!normalizedToken) {
    throw _apiError('AUTH_REQUIRED', 'يجب تسجيل الدخول أولاً', false);
  }
  const sessions = _all('Sessions');
  const tokenHash = _sessionTokenHash_(normalizedToken);
  const s = sessions.find(x =>
    (String(x.token_hash || '') === tokenHash) ||
    (!x.token_hash && String(x.token || '') === normalizedToken)
  );
  if (!s) {
    throw _apiError('SESSION_REVOKED', 'تم إنهاء الجلسة؛ يرجى تسجيل الدخول مجددًا', false);
  }
  if (!_sessionIsActive_(s)) {
    const replaced = String(s.revoked_reason || '') === 'new_device_login';
    throw _apiError(
      'SESSION_REVOKED',
      replaced
          ? 'تم تسجيل الدخول بحسابك من جهاز آخر'
          : 'تم إنهاء الجلسة؛ يرجى تسجيل الدخول مجددًا',
      false
    );
  }
  const users = _all('Users');
  const u = users.find((x) =>
    String(x.user_id) === String(s.user_id) &&
    _isActiveStatus_(x.status)
  );
  if (!u) {
    _revokeUserSessions_(s.user_id, 'account_inactive');
    _deactivateAllUserDevices_(s.user_id);
    throw _apiError('ACCOUNT_INACTIVE', 'الحساب غير نشط', false);
  }
  const role = _normalizeRole(u.role);
  if (!role) {
    throw _apiError('ROLE_NOT_ALLOWED', 'الدور غير معروف أو غير مفعل', false);
  }
  if (!skipLastSeenUpdate) _touchSessionLastSeen_(normalizedToken, tokenHash);
  return Object.assign({}, u, { role: role, original_role: u.role });
}

function _handleLogout(token, deviceId, user) {
  if (deviceId && user) {
    _handleDeactivateUserDevice({ device_id: deviceId }, user);
  }
  const tokenHash = _sessionTokenHash_(token);
  const session = _all('Sessions').find(row =>
    String(row.token_hash || '') === tokenHash ||
    (!row.token_hash && String(row.token || '') === String(token))
  );
  if (session) {
    _updateByField(
      'Sessions',
      session.token_hash ? 'token_hash' : 'token',
      session.token_hash || session.token,
      {
        token: '',
        token: '',
        active: false,
        revoked_at: new Date().toISOString(),
        revoked_reason: 'manual_logout',
        version: Number(session.version || 0) + 1,
      }
    );
  }
  _securityLog_(
    'LOGOUT',
    user ? user.username : '',
    user ? user.user_id : '',
    deviceId || '',
    'manual_logout'
  );
  writeAudit({
    action: 'LOGOUT',
    entity: 'Sessions',
    entity_id: user ? String(user.user_id || '') : '',
    entity_label: user ? String(user.username || '') : '',
    status: 'success',
  }, user || null);
  return { success: true, message: 'تم تسجيل الخروج بنجاح' };
}

// ============================================================
// سجل العمليات (Audit Log)
// ============================================================
// أعمدة إضافية تُضاف إلى ورقة Audit_Log عند الحاجة (إضافة فقط، دون حذف)
const AUDIT_EXTRA_COLUMNS_ = [
  'user_name', 'role', 'module', 'entity_label', 'old_value', 'new_value',
  'status', 'app_version', 'notes', 'timestamp_display', 'prev_hash', 'hash',
];
// الحقول الداخلة في التجزئة (يجب أن تبقى ثابتة لأن التحقق يعتمد عليها)
const AUDIT_HASH_FIELDS_ = [
  'log_id', 'created_at', 'user_id', 'role', 'action', 'module',
  'entity', 'entity_id', 'old_value', 'new_value', 'status',
];
const AUDIT_SENSITIVE_KEY_RE_ = /password|passwd|token|salt|secret|session|otp|cookie|authorization|credential|api_?key|private_?key|^pin$|email|phone|mobile|address|account_?number|iban|national_?id/i;
const AUDIT_SENSITIVE_ACTION_RE_ = /DELETE|RESTORE|PERMISSION|ROLE|DISABLE|PASSWORD|PRICE_(EDIT|UPDATE|OVERRIDE)|PAYMENT_(UPDATE|EDIT|DELETE)|UPDATE_PAYMENT/i;
const AUDIT_VALUE_MAX_ = 4000;
const AUDIT_PAGE_SIZE_DEFAULT_ = 30;
const AUDIT_PAGE_SIZE_MAX_ = 100;
const AUDIT_TZ_ = 'Asia/Damascus';
const AUDIT_MODULE_BY_ENTITY_ = {
  Orders: 'orders',
  Offers: 'pricing',
  Sales_Invoices: 'invoices',
  Sales_Invoice_Audit: 'invoices',
  Sales_Invoice_Allocations: 'invoices',
  Payments: 'payments',
  Boxes_Balance: 'payments',
  Products: 'inventory',
  Shipping: 'shipping',
  Users: 'accounts',
  Customers: 'accounts',
  Sessions: 'auth',
  Backup: 'system',
  App_Settings: 'system',
  Settings: 'system',
  ScriptProperties: 'system',
  Support_Tickets: 'system',
};
const AUDIT_ENTITY_LABELS_ = {
  Orders: 'الطلب',
  Offers: 'عرض السعر',
  Sales_Invoices: 'الفاتورة',
  Sales_Invoice_Audit: 'الفاتورة',
  Payments: 'الدفعة',
  Boxes_Balance: 'الصندوق',
  Products: 'المنتج',
  Users: 'المستخدم',
  Customers: 'العميل',
  Sessions: 'الجلسة',
  Backup: 'النسخة الاحتياطية',
  App_Settings: 'الإعدادات',
  Settings: 'الإعدادات',
  Support_Tickets: 'التذكرة',
};
// وحدات مسموحة لكل دور (المدير العام يرى الكل)
const AUDIT_ROLE_MODULES_ = {
  accountant: ['orders', 'pricing', 'invoices', 'payments'],
  warehouse: ['inventory', 'shipping'],
};

const AUDIT_LOG_SHEET_ = 'Audit_Log';
const AUDIT_ARCHIVE_SHEET_ = 'Audit_Archive';
const AUDIT_ARCHIVE_AGE_DAYS_ = 365;
const AUDIT_ARCHIVE_BATCH_ = 2000;
const AUDIT_ANCHOR_PROPERTY_ = 'AUDIT_ARCHIVE_ANCHOR';
const AUDIT_ALERT_EMAIL_PROPERTY_ = 'ADMIN_ALERT_EMAIL';
const AUDIT_EXPORT_MAX_ = 2000;
const AUDIT_LOGIN_FAIL_LIMIT_ = 5;
const AUDIT_LOGIN_FAIL_WINDOW_MS_ = 15 * 60 * 1000;
const AUDIT_ALERT_TAIL_ROWS_ = 300;

function _auditModuleFor_(entity, explicitModule) {
  const explicit = String(explicitModule || '').trim();
  if (explicit) return explicit;
  return AUDIT_MODULE_BY_ENTITY_[String(entity || '')] || 'system';
}

function _auditSanitize_(value, depth) {
  if (value === null || value === undefined) return value;
  if (depth > 5) return '[عميق]';
  if (Array.isArray(value)) {
    return value.slice(0, 50).map(item => _auditSanitize_(item, depth + 1));
  }
  if (typeof value === 'object') {
    const out = {};
    Object.keys(value).forEach(key => {
      out[key] = AUDIT_SENSITIVE_KEY_RE_.test(key)
        ? '[مخفي]'
        : _auditSanitize_(value[key], depth + 1);
    });
    return out;
  }
  if (typeof value === 'string') {
    const redacted = _auditRedactText_(value);
    return redacted.length > 500 ? redacted.slice(0, 500) : redacted;
  }
  return value;
}

function _auditRedactText_(value) {
  return String(value || '')
    .replace(
      /((?:password|passwd|token|secret|session|cookie|authorization|credential|api_?key|salt|private_?key|pin|otp)\s*[:=]\s*)(?:"[^"]*"|'[^']*'|[^\s,;]+)/ig,
      '$1[محجوب]'
    )
    .replace(/\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b/ig, '[بريد محجوب]')
    .replace(/(?:\+\d|00\d)[\d\s()-]{7,}\d/g, '[رقم هاتف محجوب]');
}

/**
 * تحويل القيمة إلى نص مختصر وآمن: الكائنات تُنقّى من الحقول الحساسة،
 * والنصوص التي تبدو كـ JSON تُنقّى أيضاً.
 */
function _auditStringify_(value) {
  if (value === undefined || value === null || value === '') return '';
  let text;
  if (typeof value === 'string') {
    const trimmed = value.trim();
    text = value;
    if (/^[\[{]/.test(trimmed)) {
      try {
        text = JSON.stringify(_auditSanitize_(JSON.parse(trimmed), 0));
      } catch (_) {
        text = value;
      }
    }
  } else {
    text = JSON.stringify(_auditSanitize_(value, 0));
  }
  text = _auditRedactText_(text);
  return text.length > AUDIT_VALUE_MAX_ ? text.slice(0, AUDIT_VALUE_MAX_) : text;
}

function _auditTimeText_(value) {
  if (value instanceof Date) return isNaN(value.getTime()) ? '' : value.toISOString();
  return String(value || '');
}

function _auditStatusOf_(row) {
  const status = String(row.status || '').trim().toLowerCase();
  if (status === 'failed' || status === 'failure' || status === 'فشل') {
    return 'failed';
  }
  if (status === 'success' || status === 'succeeded' || status === 'ok' ||
      status === 'نجاح') {
    return 'success';
  }
  return status ? status : 'unknown';
}

function _auditStatusFilter_(value) {
  const v = String(value || '').trim().toLowerCase();
  if (v === 'success' || v === 'نجاح') return 'success';
  if (v === 'failed' || v === 'فشل') return 'failed';
  return '';
}

function _auditComputeHash_(row, prevHash) {
  const payload = [prevHash || ''].concat(
    AUDIT_HASH_FIELDS_.map(field => String(row[field] === undefined || row[field] === null ? '' : row[field]))
  ).join('\u001f');
  return _digest(payload);
}

/**
 * آخر تجزئة مسجلة في الورقة (تتجاهل الصفوف القديمة غير المجزأة)
 */
function _auditLastHash_() {
  const sheet = _ss().getSheetByName('Audit_Log');
  if (!sheet || sheet.getLastRow() < 2) return _auditAnchorHash_();
  const hashIndex = _getHeaders('Audit_Log').indexOf('hash');
  if (hashIndex < 0) return _auditAnchorHash_();
  const values = sheet.getRange(2, hashIndex + 1, sheet.getLastRow() - 1, 1).getValues();
  for (let i = values.length - 1; i >= 0; i--) {
    const hash = String(values[i][0] || '').trim();
    if (hash) return hash;
  }
  return _auditAnchorHash_();
}

/**
 * تجزئة آخر صف أُرشف من ورقة Audit_Log؛ تبقى سلسلة التحقق متصلة بعد الأرشفة
 */
function _auditAnchorHash_() {
  return String(PropertiesService.getScriptProperties().getProperty(AUDIT_ANCHOR_PROPERTY_) || '');
}

function _auditAppendRow_(row) {
  const sheet = _ss().getSheetByName('Audit_Log');
  const headers = _getHeaders('Audit_Log');
  const values = headers.map(header =>
    row[header] === undefined || row[header] === null ? '' : String(row[header])
  );
  const rowNumber = sheet.getLastRow() + 1;
  const range = sheet.getRange(rowNumber, 1, 1, headers.length);
  range.setNumberFormat('@');
  range.setValues([values]);
  if (row.hash) _auditSaveCheckpoint_(row.log_id, row.hash);
}

// نقطة تحقق خارج الورقة: آخر صف مكتوب وتجزئته، فيكشف حذف الصفوف الأخيرة.
const AUDIT_CHECKPOINT_PROPERTY_ = 'AUDIT_CHECKPOINT';

function _auditSaveCheckpoint_(logId, hash) {
  PropertiesService.getScriptProperties().setProperty(
    AUDIT_CHECKPOINT_PROPERTY_,
    JSON.stringify({ log_id: String(logId || ''), hash: String(hash || '') })
  );
}

function _auditCheckpoint_() {
  const raw = PropertiesService.getScriptProperties().getProperty(AUDIT_CHECKPOINT_PROPERTY_);
  if (!raw) return null;
  try {
    const checkpoint = JSON.parse(raw);
    return checkpoint && checkpoint.log_id ? checkpoint : null;
  } catch (error) {
    return null;
  }
}

function _auditTailCheck_(liveRows, archiveRows) {
  const checkpoint = _auditCheckpoint_();
  if (!checkpoint) return { ok: true, status: 'no_checkpoint' };
  const inLive = liveRows.find(row => String(row.log_id || '') === checkpoint.log_id);
  if (inLive) {
    return String(inLive.hash || '') === String(checkpoint.hash || '')
      ? { ok: true, status: 'matched' }
      : { ok: false, status: 'hash_mismatch' };
  }
  const archived = archiveRows.some(row => String(row.log_id || '') === checkpoint.log_id);
  return archived ? { ok: true, status: 'archived' } : { ok: false, status: 'missing' };
}

/**
 * المسار القديم لـ _add('Audit_Log', ...) يكتب بنفس صيغة writeAudit وبسلسلة التجزئة.
 * معظم الاستدعاءات تأتي داخل قفل السكربت أصلاً، لذلك لا يُؤخذ قفل إضافي هنا.
 */
function _auditAppendLegacy_(src) {
  const obj = src || {};
  _ensureAuditSchema_();
  const now = new Date();
  const createdText = obj.created_at ? _auditTimeText_(obj.created_at) : now.toISOString();
  const createdDate = new Date(createdText);
  const displayDate = isNaN(createdDate.getTime()) ? now : createdDate;
  const row = {
    log_id: String(obj.log_id || generateId('AUD', 1, true)),
    created_at: createdText,
    timestamp_display: Utilities.formatDate(displayDate, AUDIT_TZ_, 'yyyy-MM-dd HH:mm:ss'),
    user_id: String(obj.user_id || ''),
    user_name: String(obj.user_name || ''),
    role: String(obj.role || ''),
    action: String(obj.action || '').trim(),
    module: _auditModuleFor_(obj.entity, obj.module),
    entity: String(obj.entity || ''),
    entity_id: String(obj.entity_id || ''),
    entity_label: String(obj.entity_label || '').slice(0, 200),
    old_value: _auditStringify_(obj.old_value),
    new_value: _auditStringify_(obj.new_value !== undefined ? obj.new_value : obj.details),
    status: obj.status === undefined || obj.status === null || obj.status === ''
      ? 'success' : _auditStatusOf_({ status: obj.status }),
    app_version: String(obj.app_version || '').slice(0, 50),
    notes: _auditRedactText_(obj.notes || '').slice(0, 300),
  };
  row.prev_hash = _auditLastHash_();
  row.hash = _auditComputeHash_(row, row.prev_hash);
  _auditAppendRow_(row);
  _auditAlertSafe_(row);
}

/**
 * بدل حذف سجل عند التراجع (ممنوع في سجل إضافة فقط) نسجّل صفاً فاشلاً يوضح التراجع.
 */
function _auditRecordRollback_(refId) {
  try {
    _auditAppendLegacy_({
      action: 'ROLLBACK',
      entity: 'Audit_Log',
      entity_id: String(refId || ''),
      status: 'failed',
      notes: 'تم التراجع عن عملية بعد فشل جزئي',
    });
  } catch (error) {
    Logger.log('Audit rollback record failed: ' + (error && error.message));
  }
}

/**
 * يُستدعى بعد تحرير القفل لأن writeAudit يطلب القفل بنفسه (أقفال Apps Script غير قابلة لإعادة الدخول).
 * لا يرمي أخطاء: فشل التسجيل لا يُفشل الإجراء الأصلي.
 */
function _writeAuditAfterUnlock_(entry, user) {
  if (!entry) return;
  try {
    writeAudit(entry, user);
  } catch (error) {
    Logger.log('Deferred audit failed: ' + (error && error.message));
  }
}

function _ensureAuditSchema_() {
  const sheet = _ss().getSheetByName('Audit_Log');
  if (!sheet) {
    throw _apiError('SCHEMA_NOT_READY', 'ورقة Audit_Log غير موجودة؛ شغّل setupSystem أولاً', false);
  }
  if (sheet.getLastRow() === 0) {
    sheet.appendRow(H.Audit_Log.concat(AUDIT_EXTRA_COLUMNS_));
    return;
  }
  const headers = _getHeaders('Audit_Log');
  const missing = AUDIT_EXTRA_COLUMNS_.filter(column => headers.indexOf(column) < 0);
  if (missing.length) {
    sheet.getRange(1, headers.length + 1, 1, missing.length).setValues([missing]);
  }
}

/**
 * كتابة سجل عملية (إضافة فقط). لا تُرمى الأخطاء للمستدعي:
 * فشل التسجيل لا يُفشل الإجراء الأصلي.
 * entry: {action, module, entity, entity_id, entity_label, old_value, new_value, status, notes, app_version, user_id, user_name, role}
 * old_value/new_value يجب أن تحتوي الحقول المتغيرة فقط.
 * user: كائن المستخدم من _auth، أو null لمحاولات الدخول الفاشلة.
 */
function writeAudit(entry, user) {
  let lock = null;
  let savedRow = null;
  try {
    const e = entry || {};
    _ensureAuditSchema_();
    lock = LockService.getScriptLock();
    if (!lock.tryLock(10000)) {
      lock = null;
      return false;
    }
    const now = new Date();
    const row = {
      log_id: generateId('AUD', 1, true),
      created_at: now.toISOString(),
      timestamp_display: Utilities.formatDate(now, AUDIT_TZ_, 'yyyy-MM-dd HH:mm:ss'),
      user_id: String(user ? user.user_id || '' : e.user_id || ''),
      user_name: String(user ? (user.full_name || user.username || '') : (e.user_name || '')),
      role: String(user ? (_normalizeRole(user.role) || user.role || '') : (e.role || '')),
      action: String(e.action || '').trim(),
      module: _auditModuleFor_(e.entity, e.module),
      entity: String(e.entity || ''),
      entity_id: String(e.entity_id || ''),
      entity_label: String(e.entity_label || '').slice(0, 200),
      old_value: _auditStringify_(e.old_value),
      new_value: _auditStringify_(e.new_value),
      status: e.status === undefined || e.status === null || e.status === ''
        ? 'success' : _auditStatusOf_({ status: e.status }),
      app_version: String(e.app_version || '').slice(0, 50),
      notes: _auditRedactText_(e.notes || '').slice(0, 300),
    };
    row.prev_hash = _auditLastHash_();
    row.hash = _auditComputeHash_(row, row.prev_hash);
    _auditAppendRow_(row);
    savedRow = row;
    return true;
  } catch (error) {
    Logger.log('writeAudit failed: ' + (error && error.message));
    return false;
  } finally {
    if (lock) lock.releaseLock();
    if (savedRow) _auditAlertSafe_(savedRow);
  }
}

function _auditTailRows_(count) {
  const sheet = _ss().getSheetByName('Audit_Log');
  if (!sheet || sheet.getLastRow() < 2) return [];
  const headers = _getHeaders('Audit_Log');
  const last = sheet.getLastRow();
  const start = Math.max(2, last - count + 1);
  return sheet.getRange(start, 1, last - start + 1, headers.length).getValues().map(values => {
    const obj = {};
    headers.forEach((header, index) => { obj[header] = values[index]; });
    return obj;
  });
}

/**
 * تنبيهات المدير بالبريد: عمليات حساسة، ومحاولات دخول فاشلة متكررة.
 * تُستدعى بعد تحرير القفل، ولا ترمي أخطاء.
 */
function _auditAlertSafe_(row) {
  try {
    _auditAlertIfNeeded_(row);
  } catch (error) {
    Logger.log('audit alert failed: ' + (error && error.message));
  }
}

function _auditAlertIfNeeded_(row) {
  const email = String(PropertiesService.getScriptProperties().getProperty(AUDIT_ALERT_EMAIL_PROPERTY_) || '').trim();
  if (!email) return;
  const action = String(row.action || '').trim();
  const detail = [
    'العملية: ' + action,
    'الوحدة: ' + String(row.entity || ''),
    'الكيان: ' + String(row.entity_label || row.entity_id || ''),
    'المستخدم: ' + String(row.user_name || row.user_id || ''),
    'الدور: ' + String(row.role || ''),
    'الوقت: ' + String(row.timestamp_display || _auditTimeText_(row.created_at)),
    'الحالة: ' + String(row.status || ''),
  ].join('\n');

  if (action === 'LOGIN_FAILED') {
    return;
  }

  if (AUDIT_SENSITIVE_ACTION_RE_.test(action)) {
    MailApp.sendEmail(email, 'تنبيه: عملية حساسة - Orca', detail);
  }
}

function _auditLoginFailed_(username, userRow, reason) {
  writeAudit({
    action: 'LOGIN_FAILED',
    entity: 'Sessions',
    entity_id: userRow ? String(userRow.user_id || '') : '',
    entity_label: String(username || '').slice(0, 100),
    user_id: userRow ? String(userRow.user_id || '') : '',
    user_name: String(username || '').slice(0, 100),
    status: 'failed',
    notes: reason,
  }, null);
}

function _auditMeta_(row) {
  const action = String(row.action || '').trim();
  const userId = String(row.user_id || '').trim();
  const entity = String(row.entity || '');
  return {
    row: row,
    module: _auditModuleFor_(entity, row.module),
    status: _auditStatusOf_(row),
    created_at: _auditTimeText_(row.created_at),
    user_id: userId,
    user_label: String(row.user_name || userId || '').trim(),
    role: _normalizeRole(row.role) || String(row.role || '').trim(),
    action: action,
    sensitive: AUDIT_SENSITIVE_ACTION_RE_.test(action),
    search_text: [row.log_id, row.user_name, userId, action, entity, row.entity_id, row.entity_label, row.notes]
      .map(value => String(value || '')).join(' ').toLowerCase(),
  };
}

function _auditVisibility_(user) {
  const role = _normalizeRole(user && user.role);
  if (role === 'admin' || role === 'manager') return { modules: null, ownOnly: false };
  if (role === 'accountant') return { modules: AUDIT_ROLE_MODULES_.accountant, ownOnly: false };
  if (role === 'warehouse') return { modules: AUDIT_ROLE_MODULES_.warehouse, ownOnly: true };
  throw _apiError('PERMISSION_DENIED', 'ليست لديك صلاحية عرض سجل العمليات', false);
}

function _auditIsVisible_(meta, vis, user) {
  if (vis.modules && vis.modules.indexOf(meta.module) < 0) return false;
  if (vis.ownOnly && meta.user_id !== String(user.user_id)) return false;
  return true;
}

function _auditMatches_(meta, f, fromMs, toMs) {
  if (f.module && meta.module !== f.module) return false;
  if (f.action && meta.action !== f.action) return false;
  if (f.user_id && meta.user_id !== f.user_id) return false;
  if (f.role && meta.role !== f.role) return false;
  if (f.status && meta.status !== f.status) return false;
  if (f.sensitive_only && !meta.sensitive) return false;
  if (f.search && meta.search_text.indexOf(f.search) < 0) return false;
  if (fromMs !== -Infinity || toMs !== Infinity) {
    const ts = Date.parse(meta.created_at);
    if (!Number.isFinite(ts) || ts < fromMs || ts > toMs) return false;
  }
  return true;
}

function _auditDayKey_(text) {
  const ms = Date.parse(text);
  return Number.isFinite(ms) ? Utilities.formatDate(new Date(ms), AUDIT_TZ_, 'yyyy-MM-dd') : '';
}

function _auditDescribe_(row) {
  const entity = String(row.entity || '');
  const label = AUDIT_ENTITY_LABELS_[entity] || entity;
  const target = String(row.entity_label || row.entity_id || '').trim();
  return [String(row.action || '').trim(), label, target].filter(Boolean).join(' - ');
}

function _auditNormalizeRow_(row) {
  const meta = _auditMeta_(row);
  return {
    log_id: String(row.log_id || ''),
    timestamp: meta.created_at,
    timestamp_display: String(row.timestamp_display || ''),
    user_id: meta.user_id,
    user: meta.user_label,
    user_name: String(row.user_name || ''),
    role: meta.role,
    action: meta.action,
    module: meta.module,
    entity: String(row.entity || ''),
    entity_id: String(row.entity_id || ''),
    entity_label: String(row.entity_label || ''),
    description: _auditRedactText_(_auditDescribe_(row)),
    old_value: meta.sensitive ? '[محجوب]' : _auditStringify_(row.old_value),
    new_value: meta.sensitive ? '[محجوب]' : _auditStringify_(row.new_value || row.details),
    status: meta.status,
    notes: meta.sensitive ? '[محجوب]' : _auditRedactText_(row.notes || ''),
    app_version: String(row.app_version || ''),
    is_sensitive: meta.sensitive,
  };
}

function _auditParseFilters_(body) {
  const filters = {
    date_from: String(body.date_from || '').trim(),
    date_to: String(body.date_to || '').trim(),
    user_id: String(body.user_id || '').trim(),
    role: _normalizeRole(body.role) || String(body.role || '').trim(),
    module: String(body.module || '').trim(),
    action: String(body.action_type || '').trim(),
    status: _auditStatusFilter_(body.status),
    search: String(body.search || '').trim().toLowerCase(),
    sensitive_only: _isTrue_(body.sensitive_only),
  };
  const fromMs = filters.date_from ? Date.parse(filters.date_from + 'T00:00:00+03:00') : -Infinity;
  const toMs = filters.date_to ? Date.parse(filters.date_to + 'T23:59:59.999+03:00') : Infinity;
  if (Number.isNaN(fromMs) || Number.isNaN(toMs)) {
    throw _apiError('INVALID_REQUEST', 'صيغة التاريخ يجب أن تكون YYYY-MM-DD', false);
  }
  return { filters: filters, fromMs: fromMs, toMs: toMs };
}

function _handleGetAuditLogs(body, user) {
  const vis = _auditVisibility_(user);
  const page = Math.max(1, Math.floor(Number(body.page) || 1));
  const pageSize = Math.min(
    AUDIT_PAGE_SIZE_MAX_,
    Math.max(1, Math.floor(Number(body.page_size) || AUDIT_PAGE_SIZE_DEFAULT_))
  );
  const parsed = _auditParseFilters_(body);
  const filters = parsed.filters;
  const fromMs = parsed.fromMs;
  const toMs = parsed.toMs;

  const cache = CacheService.getScriptCache();
  const cacheKey = 'audit_logs_' + _digest(JSON.stringify({
    u: String(user.user_id),
    r: _normalizeRole(user.role),
    p: page,
    s: pageSize,
    f: filters,
  }));
  const cached = cache.get(cacheKey);
  if (cached) return JSON.parse(cached);

  const metas = _all('Audit_Log')
    .map(_auditMeta_)
    .filter(meta => _auditIsVisible_(meta, vis, user));

  const todayKey = Utilities.formatDate(new Date(), AUDIT_TZ_, 'yyyy-MM-dd');
  const today = metas.filter(meta => _auditDayKey_(meta.created_at) === todayKey);
  const countsByUser = {};
  today.forEach(meta => {
    countsByUser[meta.user_label] = (countsByUser[meta.user_label] || 0) + 1;
  });
  const summary = {
    today_count: today.length,
    today_failed: today.filter(meta => meta.status === 'failed').length,
    top_users: Object.keys(countsByUser)
      .map(name => ({ user: name, count: countsByUser[name] }))
      .sort((a, b) => b.count - a.count)
      .slice(0, 3),
  };

  const matched = metas
    .filter(meta => _auditMatches_(meta, filters, fromMs, toMs))
    .sort((a, b) => (b.created_at > a.created_at ? 1 : b.created_at < a.created_at ? -1 : 0));
  const start = (page - 1) * pageSize;
  const result = {
    logs: matched.slice(start, start + pageSize).map(meta => _auditNormalizeRow_(meta.row)),
    page: page,
    page_size: pageSize,
    total: matched.length,
    has_more: start + pageSize < matched.length,
    summary: summary,
  };

  const json = JSON.stringify(result);
  if (json.length < 90000) cache.put(cacheKey, json, 30);
  return result;
}

/**
 * تصدير السجل المفلتر (حتى AUDIT_EXPORT_MAX_ صفاً، الأحدث أولاً).
 * الصلاحية نفسها المطبقة على getAuditLogs، ويُسجَّل كل تصدير كعملية.
 */
function _handleExportAuditLogs(body, user) {
  const vis = _auditVisibility_(user);
  const parsed = _auditParseFilters_(body);
  const matched = _all('Audit_Log')
    .map(_auditMeta_)
    .filter(meta => _auditIsVisible_(meta, vis, user))
    .filter(meta => _auditMatches_(meta, parsed.filters, parsed.fromMs, parsed.toMs))
    .sort((a, b) => (b.created_at > a.created_at ? 1 : b.created_at < a.created_at ? -1 : 0));
  const exportedRows = matched.slice(0, AUDIT_EXPORT_MAX_).map(meta => _auditNormalizeRow_(meta.row));
  const result = {
    logs: exportedRows,
    total: matched.length,
    exported: exportedRows.length,
    truncated: matched.length > exportedRows.length,
    generated_at: new Date().toISOString(),
  };
  writeAudit({
    action: 'AUDIT_EXPORT',
    entity: 'Audit_Log',
    entity_label: 'تصدير سجل العمليات',
    new_value: { total: result.total, exported: result.exported, filters: parsed.filters },
    status: 'success',
  }, user);
  return result;
}

function _handleGetEntityAuditHistory(body, user) {
  const vis = _auditVisibility_(user);
  const entity = String(body.entity || '').trim();
  const entityId = String(body.entity_id || '').trim();
  if (!entity || !entityId) {
    throw _apiError('INVALID_REQUEST', 'حقلا entity و entity_id مطلوبان', false);
  }
  const logs = _all('Audit_Log')
    .map(_auditMeta_)
    .filter(meta => String(meta.row.entity || '') === entity &&
      String(meta.row.entity_id || '') === entityId)
    .filter(meta => _auditIsVisible_(meta, vis, user))
    .sort((a, b) => (b.created_at > a.created_at ? 1 : b.created_at < a.created_at ? -1 : 0))
    .slice(0, 200)
    .map(meta => _auditNormalizeRow_(meta.row));
  return { logs: logs, entity: entity, entity_id: entityId, total: logs.length };
}

function _auditVerifyRows_(rows, startPrev) {
  let previous = startPrev || '';
  let checked = 0;
  const broken = [];
  rows.forEach((row, index) => {
    const hash = String(row.hash || '').trim();
    if (!hash) return;
    checked++;
    if (String(row.prev_hash || '').trim() !== previous ||
        _auditComputeHash_(row, previous) !== hash) {
      broken.push(index + 2);
    }
    previous = hash;
  });
  return { checked: checked, broken: broken };
}

/**
 * التحقق من سلسلة التجزئة: يكشف أي تعديل مباشر في ورقة Audit_Log أو Audit_Archive (للمدير فقط).
 * سلسلة Audit_Log تبدأ من تجزئة آخر صف مؤرشف، وسلسلة الأرشيف تبدأ من الصف الأول.
 */
function _handleVerifyAuditIntegrity(user) {
  _needRole(user, ['admin']);
  const liveRows = _all(AUDIT_LOG_SHEET_);
  const live = _auditVerifyRows_(liveRows, _auditAnchorHash_());
  const archiveRows = _ss().getSheetByName(AUDIT_ARCHIVE_SHEET_) ? _all(AUDIT_ARCHIVE_SHEET_) : [];
  const archive = _auditVerifyRows_(archiveRows, '');
  const tail = _auditTailCheck_(liveRows, archiveRows);
  const brokenCount = live.broken.length + archive.broken.length + (tail.ok ? 0 : 1);
  return {
    ok: brokenCount === 0,
    checked: live.checked + archive.checked,
    broken_count: brokenCount,
    broken_rows: live.broken.slice(0, 50),
    archive_checked: archive.checked,
    archive_broken_rows: archive.broken.slice(0, 50),
    checkpoint_status: tail.status,
  };
}

/**
 * أرشفة السجلات الأقدم من AUDIT_ARCHIVE_AGE_DAYS_ إلى Audit_Archive (بدون حذف بيانات).
 * الترتيب: كتابة الأرشيف ← حذف الصفوف من Audit_Log ← تحديث المرساة.
 * بهذا لو فشل الحذف تبقى السلسلة متصلة (قد تتكرر صفوف في الأرشيف فقط).
 */
function archiveOldLogs() {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(30000)) {
    Logger.log('archiveOldLogs: lock busy');
    return { archived: 0, skipped: true };
  }
  let archived = 0;
  try {
    const ss = _ss();
    const live = ss.getSheetByName(AUDIT_LOG_SHEET_);
    if (!live || live.getLastRow() < 2) return { archived: 0 };
    const headers = _getHeaders(AUDIT_LOG_SHEET_);
    const createdIndex = headers.indexOf('created_at');
    const hashIndex = headers.indexOf('hash');
    const cutoff = Date.now() - AUDIT_ARCHIVE_AGE_DAYS_ * 24 * 60 * 60 * 1000;
    const count = Math.min(AUDIT_ARCHIVE_BATCH_, live.getLastRow() - 1);
    const values = live.getRange(2, 1, count, headers.length).getValues();

    let n = 0;
    while (n < values.length) {
      const ms = Date.parse(_auditTimeText_(values[n][createdIndex]));
      if (!Number.isFinite(ms) || ms >= cutoff) break;
      n++;
    }
    if (n === 0) return { archived: 0 };

    let archive = ss.getSheetByName(AUDIT_ARCHIVE_SHEET_);
    if (!archive) {
      archive = ss.insertSheet(AUDIT_ARCHIVE_SHEET_);
      archive.getRange(1, 1, 1, headers.length).setValues([headers]);
    }
    const archiveHeaders = _getHeaders(AUDIT_ARCHIVE_SHEET_);
    const outRows = values.slice(0, n).map(row =>
      archiveHeaders.map(header => {
        const index = headers.indexOf(header);
        return index < 0 ? '' : String(row[index] === undefined || row[index] === null ? '' : row[index]);
      })
    );
    const startRow = archive.getLastRow() + 1;
    const target = archive.getRange(startRow, 1, n, archiveHeaders.length);
    target.setNumberFormat('@');
    target.setValues(outRows);
    SpreadsheetApp.flush();
    if (archive.getLastRow() !== startRow + n - 1) {
      throw new Error('فشل التحقق من كتابة الأرشيف؛ لم يُحذف شيء من Audit_Log');
    }

    let anchor = '';
    for (let i = n - 1; i >= 0; i--) {
      const hash = String(values[i][hashIndex] || '').trim();
      if (hash) { anchor = hash; break; }
    }

    live.deleteRows(2, n);
    archived = n;
    if (anchor) {
      PropertiesService.getScriptProperties().setProperty(AUDIT_ANCHOR_PROPERTY_, anchor);
    }
  } catch (error) {
    Logger.log('archiveOldLogs failed: ' + (error && error.message));
    return { archived: archived, error: String(error && error.message) };
  } finally {
    lock.releaseLock();
  }
  writeAudit({
    action: 'AUDIT_ARCHIVE',
    entity: 'Audit_Log',
    entity_label: 'أرشفة سجل العمليات',
    user_name: 'system',
    role: 'system',
    new_value: { archived: archived },
    status: 'success',
  }, null);
  return { archived: archived };
}

/**
 * تثبيت مشغّل الأرشفة اليومي (يحذف المشغّلات القديمة أولاً لتجنب التكرار)
 */
function installAuditArchiveTrigger() {
  ScriptApp.getProjectTriggers().forEach(trigger => {
    if (trigger.getHandlerFunction() === 'archiveOldLogs') ScriptApp.deleteTrigger(trigger);
  });
  ScriptApp.newTrigger('archiveOldLogs').timeBased().everyDays(1).atHour(3).create();
}

/**
 * حماية ورقتي السجل: لا يعدّلها إلا حساب المالك (يُشغَّل يدوياً مرة واحدة)
 */
function protectAuditSheets() {
  const ss = _ss();
  const owner = Session.getEffectiveUser().getEmail();
  [AUDIT_LOG_SHEET_, AUDIT_ARCHIVE_SHEET_].forEach(name => {
    const sheet = ss.getSheetByName(name);
    if (!sheet) return;
    sheet.getProtections(SpreadsheetApp.ProtectionType.SHEET).forEach(existing => existing.remove());
    const protection = sheet.protect().setDescription('سجل العمليات - محمي');
    const others = protection.getEditors().filter(user => user.getEmail() && user.getEmail() !== owner);
    if (others.length) protection.removeEditors(others);
    if (protection.canDomainEdit()) protection.setDomainEdit(false);
  });
}


function canPriceOrder_(role) {
  const normalized = _normalizeRole(role);
  return ['admin', 'manager', 'accountant'].includes(normalized);
}

function _isAdmin(role) {
  return _normalizeRole(role) === 'admin';
}

/**
 * التحقق من ملكية البيانات أو الصلاحيات الإدارية
 */
function _checkOwnership(user, ownerId) {
  if (!user) throw new Error('غير مصرح');
  const role = _normalizeRole(user.role);
  if (['admin', 'manager', 'accountant'].includes(role)) return true;
  const sessionOwnerId = role === 'customer' ? user.customer_id : user.user_id;
  if (sessionOwnerId && String(sessionOwnerId) === String(ownerId)) return true;
  throw new Error('ليس لديك صلاحية الوصول لهذه البيانات');
}

function _needRole(user, roles) {
  if (!user) {
    throw new Error('يجب تسجيل الدخول أولاً (رمز الجلسة مفقود أو غير صالح)');
  }

  const userRole = _normalizeRole(user.role);
  const normalizedRequiredRoles = roles.map(_normalizeRole);
  if (!userRole || !normalizedRequiredRoles.includes(userRole)) {
    throw new Error('ليست لديك الصلاحية لهذه العملية (الدور: ' + user.role + ')');
  }
}

function _requireOrderOwnership(user, order) {
  if (!user || !order) throw new Error('الطلب غير موجود');
  if (_normalizeRole(user.role) === 'customer' &&
      (!user.customer_id ||
       String(order.customer_id) !== String(user.customer_id))) {
    throw _apiError('FORBIDDEN', 'ليس لديك صلاحية الوصول لهذا الطلب', false);
  }
}

function _withoutFinancialFields(record, role) {
  if (role === 'admin' || role === 'manager' || role === 'accountant') return record;

  const financialFields = [
    'price', 'display_price', 'display_price_snapshot', 'price_offer', 'offer_old_price',
    'price_2', 'price_3', 'wholesale_price', 'quantity_price',
    'quantity_threshold', 'quantity_unit',
    'unit_price_snapshot', 'base_price_snapshot',
    'final_price', 'default_price', 'total_price', 'subtotal', 'total',
    'total_amount', 'grand_total', 'invoice_total', 'balance',
    'discount', 'discount_type', 'discount_input', 'discount_reason',
    'accounting_invoice_no_updated_by', 'accounting_invoice_no_updated_at',
    'previous_balance', 'current_balance', 'opening_usd', 'opening_syp',
    'accountant_notes', 'priced_by', 'priced_at', 'accounting_invoice_no',
    'posting_id', 'posted_at', 'matching_status',
    'shipping_cost_internal', 'shipping_cost_currency'
  ];
  const safe = Object.assign({}, record);
  financialFields.forEach((field) => delete safe[field]);
  return safe;
}

function _withoutInternalOrderFields(record) {
  const safe = Object.assign({}, record);
  [
    'accountant_notes',
    'accounting_invoice_no',
    'accounting_invoice_no_updated_by',
    'accounting_invoice_no_updated_at',
    'discount',
    'discount_type',
    'discount_input',
    'discount_reason',
    'posting_id',
    'posted_at',
    'matching_status'
  ].forEach(field => delete safe[field]);
  return safe;
}

function _canViewWholesalePrices_(user) {
  const role = _normalizeRole(user && user.role);
  return role === 'admin' || role === 'accountant' ||
    _isTrue_(user && user.can_view_wholesale_price);
}

function _baseQuantityOf_(quantity, unitFactor) {
  const factor = Number(unitFactor);
  return Number(quantity) * (Number.isFinite(factor) && factor > 0 ? factor : 1);
}

function _productFactorForUnit_(product, unit) {
  const selected = String(unit || '').trim();
  if (!selected) return null;
  const unit1 = String(product.unit_1 || product.unit || '').trim();
  if (selected === unit1) return 1;
  if (selected === String(product.unit_2 || '').trim()) {
    const factor = Number(product.factor_2);
    return Number.isFinite(factor) && factor > 0 ? factor : null;
  }
  if (selected === String(product.unit_3 || '').trim()) {
    const factor = Number(product.factor_3);
    return Number.isFinite(factor) && factor > 0 ? factor : null;
  }
  return null;
}

function _productPriceForUnit_(product, basePrice, unit) {
  if (basePrice == null || String(basePrice).trim() === '') return null;
  const price = Number(basePrice);
  const factor = _productFactorForUnit_(product, unit);
  if (!Number.isFinite(price) || price < 0 || factor == null) return null;
  return _roundOrderAmount_(price * factor);
}

function _orderItemFactorForUnit_(item, product, unit) {
  const selected = String(unit || '').trim();
  if (!selected) return null;
  const unit1 = String(item && (item.unit_1 || item.unit) || '').trim();
  if (unit1 && selected === unit1) return 1;
  const unit2 = String(item && item.unit_2 || '').trim();
  const factor2 = Number(item && item.factor_2);
  if (unit2 && selected === unit2) {
    return Number.isFinite(factor2) && factor2 > 0 ? factor2 : null;
  }
  const unit3 = String(item && item.unit_3 || '').trim();
  const factor3 = Number(item && item.factor_3);
  if (unit3 && selected === unit3) {
    return Number.isFinite(factor3) && factor3 > 0 ? factor3 : null;
  }
  if (unit1 || unit2 || unit3) return null;
  return _productFactorForUnit_(product || {}, selected);
}

function _serializeProductForRole(
    product, role, imageUrl, defaultProductCurrency, canViewWholesale, indexedImage) {
  const userRole = _normalizeRole(role);
  const canSeeWholesale = userRole === 'admin' ||
    userRole === 'accountant' || canViewWholesale === true;
  const basePrice = product.display_price === '' || product.display_price == null
    ? (product.price === '' || product.price == null ? null : Number(product.price))
    : Number(product.display_price);
  const item = {
    code: product.code,
    name: product.name,
    category: product.group || product.category || 'عام',
    group: product.group || product.category || '',
    sub_group: product.sub_group || product.subGroup || '',
    origin: product.origin || '',
    oem: product.oem || product.OEM || '',
    availability_status: product.availability_status || '',
    image_url: imageUrl || '',
    image_name: product.image_name || '',
    image_file_id: indexedImage ? indexedImage.file_id : '',
    image_modified_time: indexedImage ? indexedImage.modified_time || '' : '',
    unit: product.unit_1 || product.unit || '',
    unit_1: product.unit_1 || product.unit || '',
    unit_2: product.unit_2 || '',
    factor_2: product.factor_2 === '' ? null : product.factor_2,
    unit_3: product.unit_3 || '',
    factor_3: product.factor_3 === '' ? null : product.factor_3,
    currency: product.currency ||
      (userRole === 'salesperson'
        ? (defaultProductCurrency === undefined
          ? _salesProperty_('DEFAULT_PRODUCT_CURRENCY')
          : defaultProductCurrency)
        : 'USD'),
    notes: product.notes || product.description || '',
    is_new: product.show_in_new === 'true' ||
      product.show_in_new === true,
    created_at: product.created_at || '',
    version: Number(product.version || 0) || 0
  };
  if (['admin', 'manager', 'accountant', 'salesperson'].includes(userRole)) {
    item.price = basePrice;
    item.price_2 = _productPriceForUnit_(product, basePrice, product.unit_2);
    item.price_3 = _productPriceForUnit_(product, basePrice, product.unit_3);
    item.price_configured = Number.isFinite(basePrice);
    if (['admin', 'accountant'].includes(userRole)) {
      item.quantity_price = product.quantity_price === '' ||
          product.quantity_price == null
        ? null
        : Number(product.quantity_price);
      item.quantity_threshold = product.quantity_threshold === '' ||
          product.quantity_threshold == null
        ? null
        : Number(product.quantity_threshold);
      item.quantity_unit = product.quantity_unit || product.unit_1 || '';
    }
    if (canSeeWholesale) {
      item.wholesale_price = product.wholesale_price === '' ||
          product.wholesale_price == null
        ? null
        : Number(product.wholesale_price);
    }
  }
  if (['admin', 'manager', 'accountant', 'warehouse', 'salesperson'].includes(userRole)) {
    item.quantity = Number(product.quantity === '' || product.quantity == null
      ? (product.stock === '' || product.stock == null ? 0 : product.stock)
      : product.quantity);
    item.stock = item.quantity;
  } else if (userRole === 'customer') {
    item.price = basePrice;
    item.price_2 = _productPriceForUnit_(product, basePrice, product.unit_2);
    item.price_3 = _productPriceForUnit_(product, basePrice, product.unit_3);
  }
  if (['admin', 'manager', 'accountant', 'warehouse'].includes(userRole)) {
    item.shelf_location = String(product.shelf_location || '');
  }
  if (canSeeWholesale) {
    item.wholesale_price = product.wholesale_price === '' ||
        product.wholesale_price == null
      ? null
      : Number(product.wholesale_price);
  } else {
    delete item.wholesale_price;
  }
  return item;
}

function _getSalesStockQuantity_(user, code) {
  const stockId = String(user && user.sales_stock_id || '');
  if (!stockId) return 0;
  const row = _all('Sales_Stock').find(item =>
    String(item.user_id) === stockId && String(item.code) === String(code)
  );
  const quantity = Number(row && row.quantity || 0);
  return Number.isFinite(quantity) && quantity > 0 ? quantity : 0;
}

function _getSalesStockMap_(user) {
  const stockId = String(user && user.sales_stock_id || '');
  const map = {};
  if (!stockId) return map;
  _all('Sales_Stock').forEach(item => {
    if (String(item.user_id) === stockId) {
      const quantity = Number(item.quantity || 0);
      map[String(item.code)] = Number.isFinite(quantity) && quantity > 0 ? quantity : 0;
    }
  });
  return map;
}

function _getStatusTextAr(status) {
  if (!status) return '';
  switch (String(status).toLowerCase()) {
    case 'pending': return 'قيد الانتظار';
    case 'submitted': return 'قيد المراجعة';
    case 'priced': return 'بانتظار تأكيدك (مسعرة)';
    case 'customer_changed': return 'تم تعديل الزبون (تحتاج مراجعة)';
    case 'customer_confirmed': return 'مؤكدة من الزبون';
    case 'approved': return 'معتمدة (قيد التجهيز)';
    case 'prepared': return 'جاهزة للشحن';
    case 'shipping': return 'قيد الشحن';
    case 'delivered': return 'تم التسليم';
    case 'returned': return 'مرتجع';
    case 'cancelled': return 'ملغاة';
    case 'deleted': return 'محذوفة';
    default: return status;
  }
}

function _isOrderFinanciallyPosted_(order) {
  const postingStatus = String(order.financial_posting_status || '').toLowerCase();
  if (postingStatus === 'pending') return false;
  if (postingStatus === 'posted') return true;
  return ['approved', 'prepared', 'shipping', 'shipped', 'delivered'].includes(
    String(order.status || '').toLowerCase()
  );
}

function _orderExchangeRate_(order) {
  return Number(order.exchange_rate_used || order.exchange_rate || order.rate_syp_per_usd || 0);
}

function _orderNetTotalUsd_(order, items) {
  const total = _orderNetTotalInCurrency_(order, items);
  if (total === null) return null;
  const currency = String(order.currency || 'USD').toUpperCase();
  if (currency === 'USD') return _roundOrderAmount_(total);
  const rate = _orderExchangeRate_(order);
  return currency === 'SYP' && Number.isFinite(rate) && rate > 0
    ? _roundOrderAmount_(total / rate)
    : null;
}

function _orderNetTotalInCurrency_(order, items) {
  const currency = String(order.currency || 'USD').toUpperCase();
  const round = amount => _roundOrderCurrencyAmount_(amount, currency);
  const discount = Number(order.discount || 0);
  if (!Number.isFinite(discount) || discount < 0) return null;
  const subtotal = Number(order.subtotal);
  const hasSubtotal = order.subtotal !== '' && order.subtotal != null &&
    Number.isFinite(subtotal);
  let netTotal;
  if (hasSubtotal) {
    netTotal = round(subtotal - discount);
  } else {
    const storedTotal = Number(order.total);
    if (order.total !== '' && order.total != null &&
        Number.isFinite(storedTotal)) {
      // Old rows often store the net in total without a subtotal.
      netTotal = round(storedTotal);
    } else {
      const lineTotal = (items || [])
        .filter(item => String(item.order_id) === String(order.order_id))
        .reduce((sum, item) => {
          if (String(item.status || '').toLowerCase() === 'unavailable') return sum;
          const price = item.final_price === '' || item.final_price == null
            ? item.display_price_snapshot : item.final_price;
          const quantity = item.quantity_approved === '' || item.quantity_approved == null
            ? item.quantity_requested : item.quantity_approved;
          const storedLineTotal = Number(item.total_price);
          return sum + (item.total_price !== '' && item.total_price != null &&
              Number.isFinite(storedLineTotal)
            ? storedLineTotal
            : Number(price || 0) * Number(quantity || 0));
        }, 0);
      netTotal = round(lineTotal - discount);
    }
  }
  return Number.isFinite(netTotal) && netTotal >= 0
    ? round(netTotal)
    : null;
}

function _buildSalesDiscountEntry_(data) {
  const amount = Number(data.amount || 0);
  if (!Number.isFinite(amount) || amount <= 0) return null;
  const currency = String(data.currency || '').toUpperCase();
  if (!['USD', 'SYP'].includes(currency)) {
    throw _apiError(
      'DISCOUNT_CURRENCY_UNSUPPORTED',
      'لا يمكن ترحيل الحسم دون عملة فاتورة مدعومة',
      false
    );
  }
  const precision = (() => {
    try { return _salesCurrencyDecimals_(currency); }
    catch (error) {
      if (error && error.code === 'SALES_CURRENCY_NOT_CONFIGURED') return 2;
      throw error;
    }
  })();
  const factor = Math.pow(10, precision);
  const roundedAmount = Math.round((amount + Number.EPSILON) * factor) / factor;
  return {
    discount_entry_id: generateId('DSC', 1, true),
    account_code: 'SALES-DISCOUNT',
    account_name: 'حسومات المبيعات',
    source_type: data.sourceType,
    source_id: data.sourceId,
    invoice_id: data.invoiceId || data.sourceId,
    customer_id: data.customerId || '',
    customer_name: data.customerName || '',
    discount_type: data.type || 'amount',
    discount_input: data.input || '',
    amount: roundedAmount,
    currency: currency,
    subtotal: Number(data.subtotal || 0),
    net_total: Number(data.netTotal || 0),
    reason: data.reason || '',
    entry_type: 'sale_discount',
    reversal_of: '',
    created_by: data.userId || '',
    created_at: data.createdAt || _now(),
    exchange_rate: data.exchangeRate || '',
    exchange_reference: data.exchangeReference || '',
  };
}

function _orderDiscountManagerApprovalRequired_(discount, subtotal, currency) {
  const amount = Number(discount || 0);
  if (!Number.isFinite(amount) || amount <= 0) return false;
  const raw = PropertiesService.getScriptProperties()
    .getProperty('ORDER_DISCOUNT_ACCOUNTANT_LIMITS');
  let limits = {};
  if (raw) {
    try {
      limits = JSON.parse(raw);
    } catch (error) {
      throw _apiError(
        'INVALID_DISCOUNT_LIMIT_CONFIGURATION',
        'إعداد حدود حسومات المحاسب غير صالح؛ راجع ORDER_DISCOUNT_ACCOUNTANT_LIMITS',
        false
      );
    }
    if (!limits || typeof limits !== 'object' || Array.isArray(limits)) {
      throw _apiError(
        'INVALID_DISCOUNT_LIMIT_CONFIGURATION',
        'إعداد حدود حسومات المحاسب يجب أن يكون كائنًا حسب العملة',
        false
      );
    }
  }
  const currencyLimits = limits[String(currency || 'USD').toUpperCase()] || {};
  const maxAmount = Number(currencyLimits.amount || 0);
  const maxPercent = Number(currencyLimits.percent || 0);
  if (!Number.isFinite(maxAmount) || maxAmount < 0 ||
      !Number.isFinite(maxPercent) || maxPercent < 0 || maxPercent > 100) {
    throw _apiError(
      'INVALID_DISCOUNT_LIMIT_CONFIGURATION',
      'حد الحسم يجب أن يكون مبلغًا ونسبة غير سالبين والنسبة لا تتجاوز 100%',
      false
    );
  }
  const appliedPercent = Number(subtotal) > 0
    ? amount * 100 / Number(subtotal)
    : 0;
  return amount > maxAmount || appliedPercent > maxPercent;
}

function _handleOrderDiscountApproval_(body, user) {
  _needRole(user, ['admin', 'manager']);
  const orderId = resolveOrderIdentifier_(body);
  const decision = String(body.decision || '').trim().toLowerCase();
  const reason = String(body.reason || '').trim();
  if (!orderId || !['approve', 'reject'].includes(decision) ||
      reason.length < 3) {
    throw _apiError(
      'INVALID_DISCOUNT_APPROVAL',
      'حدد الطلب والقرار وسببًا لا يقل عن 3 أحرف',
      false
    );
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(15000)) {
    throw _apiError('BUSY', 'النظام مشغول، أعد المحاولة لاحقًا', true);
  }
  try {
    _requireColumns_('Orders', [
      'order_id', 'discount', 'discount_status', 'discount_approved_by',
      'discount_approved_at', 'discount_reason', 'financial_posting_status',
      'updated_at',
    ]);
    const order = _all('Orders').find(row =>
      String(row.order_id) === String(orderId)
    );
    if (!order) throw _apiError('ORDER_NOT_FOUND', 'الطلب غير موجود', false);
    if (String(order.financial_posting_status || '').toLowerCase() === 'posted' ||
        ['approved', 'prepared', 'shipping', 'shipped', 'delivered'].includes(
          String(order.status || '').toLowerCase()
        )) {
      throw _apiError(
        'DISCOUNT_LOCKED',
        'الحسم مقفل بعد الترحيل المالي؛ استخدم تصحيحًا محاسبيًا موثقًا',
        false
      );
    }
    if (Number(order.discount || 0) <= 0 ||
        !['proposed', 'pending_approval'].includes(
          String(order.discount_status || '').toLowerCase()
        )) {
      throw _apiError(
        'DISCOUNT_NOT_PENDING',
        'لا يوجد حسم مقترح بانتظار موافقة المدير',
        false
      );
    }
    const now = _now();
    const old = {
      status: order.discount_status,
      approved_by: order.discount_approved_by || '',
      approved_at: order.discount_approved_at || '',
    };
    const status = decision === 'approve' ? 'approved' : 'rejected';
    const updates = {
      discount_status: status,
      discount_approved_by: status === 'approved'
        ? String(user.user_id || '') : '',
      discount_approved_at: status === 'approved' ? now : '',
      discount_reason: String(order.discount_reason || '') +
        ' | قرار المدير: ' + reason,
      updated_at: now,
    };
    if (!_updateByField('Orders', 'order_id', orderId, updates)) {
      throw _apiError('DISCOUNT_APPROVAL_FAILED', 'تعذر حفظ قرار الحسم', false);
    }
    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: decision === 'approve'
        ? 'ORDER_DISCOUNT_APPROVED'
        : 'ORDER_DISCOUNT_REJECTED',
      entity: 'Orders',
      entity_id: orderId,
      details: JSON.stringify({
        previous: old,
        new: {
          status: status,
          approved_by: updates.discount_approved_by,
          approved_at: updates.discount_approved_at,
        },
        amount: Number(order.discount || 0),
        currency: String(order.currency || 'USD'),
        reason: reason,
      }),
      created_at: now,
    });
    return { success: true, order_id: orderId, discount_status: status };
  } finally {
    lock.releaseLock();
  }
}

function _appendSalesDiscountEntry_(entry) {
  if (!entry) return null;
  _requireColumns_('Sales_Discounts', H.Sales_Discounts);
  const existing = _all('Sales_Discounts').find(row =>
    String(row.source_type) === String(entry.source_type) &&
    String(row.source_id) === String(entry.source_id) &&
    String(row.entry_type || 'sale_discount') === 'sale_discount'
  );
  if (existing) {
    if (Number(existing.amount) !== Number(entry.amount) ||
        String(existing.currency).toUpperCase() !== entry.currency) {
      throw _apiError(
        'DISCOUNT_LEDGER_CONFLICT',
        'يوجد قيد حسم سابق مختلف لهذا المستند؛ يلزم فحص محاسبي',
        false
      );
    }
    return existing.discount_entry_id;
  }
  _add('Sales_Discounts', entry);
  return entry.discount_entry_id;
}

function _addPaymentTermDays_(dateValue, days) {
  const date = new Date(dateValue);
  if (!Number.isFinite(date.getTime())) {
    throw _apiError('INVALID_INVOICE_DATE', 'تاريخ الفاتورة غير صالح', false);
  }
  date.setUTCDate(date.getUTCDate() + Number(days || 0));
  return date.toISOString().slice(0, 10);
}

function _invoiceAging_(dueDate, balance, today) {
  const amount = Number(balance || 0);
  if (amount <= 0.005) return { due_status: 'settled', days_overdue: 0 };
  const due = Date.parse(String(dueDate || '').slice(0, 10) + 'T00:00:00Z');
  if (!dueDate || !Number.isFinite(due)) {
    return { due_status: 'unknown_due_date', days_overdue: 0 };
  }
  const current = today || new Date();
  const currentDay = Date.UTC(
    current.getUTCFullYear(), current.getUTCMonth(), current.getUTCDate()
  );
  if (due >= currentDay) return { due_status: 'not_due', days_overdue: 0 };
  return {
    due_status: 'overdue',
    days_overdue: Math.floor((currentDay - due) / 86400000),
  };
}

function _groupRowsBy_(list, keyOf) {
  const map = new Map();
  list.forEach(row => {
    const key = keyOf(row);
    if (!map.has(key)) map.set(key, []);
    map.get(key).push(row);
  });
  return map;
}

// فهرسة الجداول مرة واحدة: كل زبون يقرأ صفوفه مباشرة بدل مسح الجداول كلها
function _customerAccountIndex_(sourceData) {
  const rows = name => sourceData && Array.isArray(sourceData[name])
    ? sourceData[name]
    : _all(name);
  const orders = rows('Orders');
  const payments = rows('Payments');
  const allocations = rows('Sales_Invoice_Allocations');
  return {
    indexed: true,
    Orders: _groupRowsBy_(orders, row => String(row.customer_id)),
    Order_Items: _groupRowsBy_(rows('Order_Items'), row => String(row.order_id)),
    Sales_Invoices: _groupRowsBy_(rows('Sales_Invoices'), row => String(row.customer_id)),
    Payments: _groupRowsBy_(payments, row => String(row.customer_id)),
    Sales_Returns: _groupRowsBy_(rows('Sales_Returns'), row => String(row.customer_id)),
    Sales_Invoice_Allocations: _groupRowsBy_(allocations, row => String(row.customer_id)),
    allocations_by_invoice: _groupRowsBy_(allocations, row => String(row.invoice_id)),
  };
}

function _customerAccountSnapshot_(customer, sourceData) {
  const index = sourceData && sourceData.indexed
    ? sourceData
    : _customerAccountIndex_(sourceData);
  const customerId = String(customer.customer_id);
  const ofCustomer = name => index[name].get(customerId) || [];
  const allOrders = ofCustomer('Orders').filter(order =>
    _isOrderFinanciallyPosted_(order) &&
    String(order.status || '').trim().toLowerCase() !== 'deleted'
  );
  const invoices = ofCustomer('Sales_Invoices').filter(invoice =>
    String(invoice.status).toLowerCase() === 'posted'
  );
  const payments = ofCustomer('Payments');
  const paymentsByOrder = _groupRowsBy_(payments, row => String(row.order_id || ''));
  const returns = ofCustomer('Sales_Returns').filter(ret =>
    ['settled', 'approved'].includes(String(ret.status || '').toLowerCase())
  );
  const invoiceAllocations = ofCustomer('Sales_Invoice_Allocations');

  const openingUsd = Number(customer.opening_usd || 0);
  let debit = Number.isFinite(openingUsd) ? openingUsd : 0;
  let needsReview = Number(customer.opening_syp || 0) !== 0 || !Number.isFinite(openingUsd);
  const postedInvoiceRows = [];
  allOrders.forEach(order => {
    const value = _orderNetTotalUsd_(order, index.Order_Items.get(String(order.order_id)) || []);
    if (value === null) {
      needsReview = true;
      return;
    }
    debit += value;
    postedInvoiceRows.push({
      id: String(order.order_id),
      due_date: order.due_date || '',
      amount_usd: value,
      source_type: 'order',
    });
  });
  invoices.forEach(invoice => {
    if (String(invoice.currency || 'USD').toUpperCase() !== 'USD') {
      needsReview = true;
      return;
    }
    const value = Number(invoice.net_total || 0);
    if (!Number.isFinite(value)) {
      needsReview = true;
      return;
    }
    debit += value;
    postedInvoiceRows.push({
      id: String(invoice.invoice_id),
      due_date: invoice.due_date || '',
      amount_usd: value,
      source_type: 'sales_invoice',
    });
  });

  let paid = 0;
  payments.forEach(payment => {
    const equivalent = _paymentEquivalentUsd_(payment);
    if (equivalent === null) {
      needsReview = true;
      return;
    }
    paid += String(payment.action_type || 'receive') === 'pay'
      ? -equivalent : equivalent;
  });
  let returnCredits = 0;
  returns.forEach(ret => {
    if (String(ret.currency || 'USD').toUpperCase() !== 'USD') {
      needsReview = true;
      return;
    }
    returnCredits += Number(ret.net_total || 0);
  });

  const balance = Number((debit - paid - returnCredits).toFixed(2));
  const invoiceIds = new Set(postedInvoiceRows.map(row => row.id));
  const allocatedReceiptIds = new Set(invoiceAllocations.map(allocation =>
    String(allocation.receipt_id || '')
  ).filter(Boolean));
  const agedRows = postedInvoiceRows.map(row => {
    let outstanding = row.amount_usd;
    if (row.source_type === 'sales_invoice') {
      const invoice = invoices.find(item => String(item.invoice_id) === row.id);
      outstanding = invoice
        ? _salesInvoicePaymentSummary_(invoice, {
            Payments: paymentsByOrder.get(row.id) || [],
            Sales_Invoice_Allocations: index.allocations_by_invoice.get(row.id) || [],
          }).balance_due_usd
        : row.amount_usd;
    } else {
      (paymentsByOrder.get(row.id) || []).forEach(payment => {
        const equivalent = _paymentEquivalentUsd_(payment);
        if (equivalent === null) return;
        outstanding -= String(payment.action_type || 'receive') === 'pay'
          ? -equivalent : equivalent;
      });
    }
    return { ...row, balance_usd: outstanding };
  });

  const unlinkedPayments = payments.filter(payment =>
    !invoiceIds.has(String(payment.order_id || '')) &&
    !allocatedReceiptIds.has(String(payment.receipt_id || ''))
  );
  let unlinkedCredit = 0;
  unlinkedPayments.forEach(payment => {
    const equivalent = _paymentEquivalentUsd_(payment);
    if (equivalent === null) return;
    unlinkedCredit += String(payment.action_type || 'receive') === 'pay'
      ? -equivalent : equivalent;
  });
  unlinkedCredit += returnCredits;
  const openingBalance = Number(customer.opening_usd || 0);
  unlinkedCredit += Math.max(0, -openingBalance);
  agedRows.forEach(row => {
    if (row.balance_usd < 0) {
      unlinkedCredit += Math.abs(row.balance_usd);
      row.balance_usd = 0;
    }
  });
  agedRows.sort((a, b) =>
    Date.parse(a.due_date || '9999-12-31') -
    Date.parse(b.due_date || '9999-12-31')
  );
  agedRows.forEach(row => {
    if (unlinkedCredit <= 0 || row.balance_usd <= 0) return;
    const applied = Math.min(row.balance_usd, unlinkedCredit);
    row.balance_usd -= applied;
    unlinkedCredit -= applied;
  });

  const aging = {
    not_due_usd: 0,
    overdue_1_30_usd: 0,
    overdue_31_60_usd: 0,
    overdue_61_90_usd: 0,
    overdue_over_90_usd: 0,
    unknown_due_date_usd: Math.max(0, openingBalance),
  };
  agedRows.forEach(row => {
    if (row.balance_usd <= 0.005) return;
    const status = _invoiceAging_(row.due_date, row.balance_usd);
    if (status.due_status === 'not_due') {
      aging.not_due_usd += row.balance_usd;
    } else if (status.due_status === 'overdue' && status.days_overdue <= 30) {
      aging.overdue_1_30_usd += row.balance_usd;
    } else if (status.due_status === 'overdue' && status.days_overdue <= 60) {
      aging.overdue_31_60_usd += row.balance_usd;
    } else if (status.due_status === 'overdue' && status.days_overdue <= 90) {
      aging.overdue_61_90_usd += row.balance_usd;
    } else if (status.due_status === 'overdue') {
      aging.overdue_over_90_usd += row.balance_usd;
    } else {
      aging.unknown_due_date_usd += row.balance_usd;
    }
  });
  if (unlinkedCredit < -0.005) {
    aging.unknown_due_date_usd += Math.abs(unlinkedCredit);
  }
  Object.keys(aging).forEach(key => {
    aging[key] = Number(aging[key].toFixed(2));
  });
  return { balance, needs_financial_review: needsReview, aging };
}

function _creditLimitStatus_(customer, sourceData, accountOverride, additionalDueUsd) {
  const rawEnabled = customer.credit_limit_enabled;
  const limit = Number(customer.credit_limit_usd || 0);
  const enabled = rawEnabled === '' || rawEnabled == null
    ? limit > 0 : _isTrue_(rawEnabled);
  const account = accountOverride || _customerAccountSnapshot_(customer, sourceData);
  const balance = Number(account.balance);
  if (!Number.isFinite(balance)) {
    throw _apiError('CREDIT_REVIEW_REQUIRED', 'تعذر التحقق من رصيد الزبون', false);
  }
  const extra = additionalDueUsd === undefined || additionalDueUsd === null
    ? 0 : Number(additionalDueUsd);
  if (!Number.isFinite(extra) || extra < 0) {
    throw _apiError('INVALID_CREDIT_AMOUNT', 'المبلغ الجديد على الزبون غير صالح', false);
  }
  const projectedBalance = balance + extra;
  if (!enabled) return {
    allowed: true,
    enabled: false,
    currency: 'USD',
    current_balance: balance,
    additional_due_usd: extra,
    projected_balance: projectedBalance,
    limit: 0,
    block_threshold: 0,
    remaining: null,
    needs_financial_review: account.needs_financial_review,
    reason: account.needs_financial_review
      ? 'الرصيد يحتاج إلى مراجعة يدوية' : 'حد السحب غير مفعل',
  };
  if (account.needs_financial_review) return {
    allowed: false,
    enabled: enabled,
    currency: 'USD',
    current_balance: balance,
    additional_due_usd: extra,
    projected_balance: projectedBalance,
    limit: Number.isFinite(limit) ? limit : 0,
    block_threshold: 0,
    remaining: null,
    needs_financial_review: true,
    reason: 'الرصيد يحتاج إلى مراجعة يدوية',
  };
  if (!Number.isFinite(limit) || limit < 0) {
    throw _apiError('INVALID_CREDIT_LIMIT', 'إعداد حد السحب غير صالح؛ راجع المسؤول', false);
  }
  const configuredMargin = customer.credit_margin_percent;
  const defaultMargin = PropertiesService.getScriptProperties().getProperty('CREDIT_MARGIN_PERCENT');
  const margin = configuredMargin === '' || configuredMargin == null
    ? (defaultMargin === '' || defaultMargin == null ? 5 : Number(defaultMargin))
    : Number(configuredMargin);
  if (!Number.isFinite(margin) || margin < 0 || margin > 100) {
    throw _apiError('INVALID_CREDIT_MARGIN', 'هامش حد السحب غير صالح؛ راجع المسؤول', false);
  }
  const threshold = limit * (1 - margin / 100);
  const allowed = projectedBalance < 0 || projectedBalance < threshold;
  return {
    allowed: allowed,
    enabled: true,
    currency: 'USD',
    current_balance: balance,
    additional_due_usd: extra,
    projected_balance: projectedBalance,
    limit: limit,
    margin_percent: margin,
    block_threshold: threshold,
    remaining: Math.max(0, limit - projectedBalance),
    reason: allowed ? '' : projectedBalance > limit
      ? 'تجاوز حد السحب' : 'وصل إلى حد السحب',
  };
}

function _creditLimitDataSnapshot_() {
  return _customerAccountIndex_();
}

function _handleCreditLimitStatus_(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'salesperson', 'customer']);
  const customerId = _normalizeRole(user.role) === 'customer'
    ? String(user.customer_id || '') : String(body.customer_id || '').trim();
  const currency = String(body.currency || 'USD').toUpperCase();
  if (currency !== 'USD') {
    throw _apiError(
      'UNSUPPORTED_CREDIT_CURRENCY',
      'حد السحب متاح حاليًا بالدولار فقط؛ لا يمكن خلطه مع أرصدة الليرة',
      false
    );
  }
  const customer = _all('Customers').find(row =>
    String(row.customer_id) === customerId
  );
  if (!customer) throw _apiError('CUSTOMER_NOT_FOUND', 'الزبون غير موجود', false);
  return { credit_limit: _creditLimitStatus_(customer, _creditLimitDataSnapshot_()) };
}

function _creditLimitDefaults_() {
  const properties = PropertiesService.getScriptProperties();
  const rawEnabled = properties.getProperty('CREDIT_LIMIT_DEFAULT_ENABLED');
  const rawLimit = properties.getProperty('CREDIT_LIMIT_DEFAULT_USD');
  const rawMargin = properties.getProperty('CREDIT_MARGIN_PERCENT');
  const limit = rawLimit === '' || rawLimit == null ? 0 : Number(rawLimit);
  const margin = rawMargin === '' || rawMargin == null ? 5 : Number(rawMargin);
  if (!Number.isFinite(limit) || limit < 0 || !Number.isFinite(margin) ||
      margin < 0 || margin > 100) {
    throw _apiError('INVALID_CREDIT_LIMIT_SETTINGS', 'إعدادات حد السحب العامة غير صالحة', false);
  }
  return {
    enabled: rawEnabled === '' || rawEnabled == null ? false : _isTrue_(rawEnabled),
    limit_usd: limit,
    margin_percent: margin,
  };
}

function _newCustomerCreditDefaults_() {
  const defaults = _creditLimitDefaults_();
  return {
    credit_limit_usd: defaults.limit_usd,
    credit_limit_enabled: defaults.enabled,
    credit_margin_percent: '',
    credit_limit_note: '',
  };
}

function _handleCreditLimitSettingsGet_(user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  return { settings: _creditLimitDefaults_() };
}

function _handleCreditLimitSettingsUpdate_(body, user) {
  _needRole(user, ['admin', 'manager']);
  if (typeof body.enabled !== 'boolean') {
    throw _apiError('INVALID_CREDIT_LIMIT_SETTINGS', 'حالة حد السحب العام غير صالحة', false);
  }
  const limit = Number(body.limit_usd);
  const margin = Number(body.margin_percent);
  if (!Number.isFinite(limit) || limit < 0 || !Number.isFinite(margin) ||
      margin < 0 || margin > 100) {
    throw _apiError('INVALID_CREDIT_LIMIT_SETTINGS', 'تحقق من الحد العام ونسبة الهامش', false);
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw _apiError('BUSY', 'النظام مشغول، حاول مجددًا', true);
  try {
    const before = _creditLimitDefaults_();
    const after = {
      enabled: body.enabled,
      limit_usd: _roundSalesAmount_(limit, 'USD'),
      margin_percent: margin,
    };
    const properties = PropertiesService.getScriptProperties();
    properties.setProperty('CREDIT_LIMIT_DEFAULT_ENABLED', String(after.enabled));
    properties.setProperty('CREDIT_LIMIT_DEFAULT_USD', String(after.limit_usd));
    properties.setProperty('CREDIT_MARGIN_PERCENT', String(after.margin_percent));
    try {
      _add('Audit_Log', {
        log_id: generateId('AUD', 1, true),
        user_id: user.user_id,
        action: 'UPDATE_GLOBAL_CREDIT_LIMIT_SETTINGS',
        entity: 'ScriptProperties',
        entity_id: 'CREDIT_LIMIT',
        details: JSON.stringify({ before: before, after: after }),
        created_at: _now(),
      });
    } catch (error) {
      properties.setProperty('CREDIT_LIMIT_DEFAULT_ENABLED', String(before.enabled));
      properties.setProperty('CREDIT_LIMIT_DEFAULT_USD', String(before.limit_usd));
      properties.setProperty('CREDIT_MARGIN_PERCENT', String(before.margin_percent));
      throw error;
    }
    return { success: true, settings: after };
  } finally {
    lock.releaseLock();
  }
}

function _handleSellerCashReconciliation_(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const invoiceSeller = {};
  _all('Sales_Invoices').forEach(invoice => {
    if (invoice.invoice_id) {
      invoiceSeller[String(invoice.invoice_id)] = String(invoice.seller_id || '');
    }
  });
  const groups = {};
  _all('Payments').forEach(payment => {
    if (String(payment.payment_method || '') === 'opening_balance') return;
    const action = String(payment.action_type || '');
    if (action !== 'receive' && action !== 'pay') return;
    const amount = Number(payment.amount);
    if (!isFinite(amount)) return;
    // الصفوف القديمة بلا seller_id تُنسب إلى مندوب الفاتورة المرتبطة
    const sellerId = String(payment.seller_id ||
      invoiceSeller[String(payment.order_id || '')] || '');
    const box = String(payment.box_type || '');
    const currency = String(payment.currency || '');
    const key = [sellerId, box, currency].join('|');
    if (!groups[key]) {
      groups[key] = {
        seller_id: sellerId,
        box_type: box,
        currency: currency,
        received: 0,
        refunded: 0,
        payments_count: 0,
      };
    }
    const group = groups[key];
    if (action === 'receive') group.received += amount;
    else group.refunded += amount;
    group.payments_count += 1;
  });
  const round2 = value => Math.round(value * 100) / 100;
  const rows = Object.keys(groups).map(key => {
    const group = groups[key];
    return Object.assign({}, group, {
      received: round2(group.received),
      refunded: round2(group.refunded),
      net: round2(group.received - group.refunded),
    });
  }).sort((a, b) =>
    a.seller_id.localeCompare(b.seller_id) ||
    a.box_type.localeCompare(b.box_type) ||
    a.currency.localeCompare(b.currency)
  );
  return { rows: rows, generated_at: _now() };
}

function _handleCreditLimitReport_(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const cacheKey = 'credit_limit_report_v1';
  try {
    const hit = CacheService.getScriptCache().get(cacheKey);
    if (hit) return JSON.parse(hit);
  } catch (e) {
    // الكاش اختياري
  }
  const data = _creditLimitDataSnapshot_();
  const rows = _all('Customers').filter(customer =>
    String(customer.status || '').toLowerCase() !== 'deleted'
  ).map(customer => {
    const status = _creditLimitStatus_(customer, data);
    return Object.assign({
      customer_id: customer.customer_id,
      customer_name: customer.full_name || '',
      note: customer.credit_limit_note || '',
    }, status);
  }).filter(row => row.enabled && (row.allowed === false ||
    row.current_balance >= Number(row.limit || 0) * 0.8))
    .sort((a, b) => Number(b.current_balance) - Number(a.current_balance));
  const overrides = [];
  const seenLogIds = new Set();
  _all('Audit_Log').concat(_all(AUDIT_ARCHIVE_SHEET_)).forEach(log => {
    const logId = String(log.log_id || '');
    if (logId) {
      if (seenLogIds.has(logId)) return;
      seenLogIds.add(logId);
    }
    if (!['POST_ORDER_FINANCIAL_AT_APPROVAL',
          'POST_ORDER_FINANCIAL_AT_SHIPMENT'].includes(String(log.action || ''))) return;
    let details;
    try { details = JSON.parse(String(log.details || '{}')); }
    catch (_) { return; }
    if (!details.override_reason) return;
    overrides.push({
      entity_type: 'order',
      entity_id: log.entity_id || '',
      customer_id: details.customer_id || '',
      customer_name: details.customer_name || '',
      current_balance: details.credit_status && details.credit_status.current_balance,
      limit: details.credit_status && details.credit_status.limit,
      reason: details.override_reason,
      user_id: log.user_id || '',
      created_at: log.created_at || '',
    });
  });
  _all('Sales_Invoice_Audit').forEach(log => {
    if (String(log.action || '') !== 'CREATE_POSTED_SALES_INVOICE') return;
    let details;
    try { details = JSON.parse(String(log.after_json || '{}')); }
    catch (_) { return; }
    if (!details.credit_override_reason) return;
    const invoice = details.invoice || {};
    overrides.push({
      entity_type: 'invoice',
      entity_id: log.invoice_id || invoice.invoice_id || '',
      customer_id: invoice.customer_id || '',
      customer_name: invoice.customer_name || '',
      current_balance: details.credit_status && details.credit_status.current_balance,
      limit: details.credit_status && details.credit_status.limit,
      reason: details.credit_override_reason,
      user_id: log.user_id || '',
      created_at: log.created_at || '',
    });
  });
  const result = { rows: rows, overrides: overrides, currency: 'USD' };
  try {
    const json = JSON.stringify(result);
    if (json.length < 90000) {
      CacheService.getScriptCache().put(cacheKey, json, 20);
    }
  } catch (e) {
    // الكاش اختياري
  }
  return result;
}

function _creditLimitOverride_(customer, additionalDueUsd, user, reason) {
  const status = _creditLimitStatus_(customer, null, null, additionalDueUsd);
  if (status.enabled && status.needs_financial_review) {
    throw _apiError(
      'CREDIT_REVIEW_REQUIRED',
      'تعذر التحقق من حد الائتمان بسبب حركة مالية تحتاج مراجعة يدوية',
      false, status
    );
  }
  if (status.allowed) return null;

  const overrideReason = String(reason || '').trim();
  const role = _normalizeRole(user && user.role);
  if (!['admin', 'manager'].includes(role) ||
      overrideReason.length < 3) {
    throw _apiError(
      'CREDIT_LIMIT_EXCEEDED',
      (status.projected_balance > status.limit
        ? 'تجاوز الحد المسموح للسحب'
        : 'وصل إلى حد السحب') + ': الرصيد بعد العملية (' +
        status.projected_balance.toFixed(2) + ')' +
        ' USD، والحد ' + status.limit.toFixed(2) +
        ' USD. يرجى سداد الحساب لمتابعة الطلب.',
      false, status
    );
  }
  return {
    credit_override_reason: overrideReason,
    credit_override_by: String(user.user_id || ''),
    credit_override_at: _now(),
    credit_status: status,
  };
}

// ============================================================
// 3. تهيئة النظام (Setup)
// ============================================================
function _protectSecuritySheet_(sheet) {
  const protections = sheet.getProtections(SpreadsheetApp.ProtectionType.SHEET);
  const protection = protections.length
      ? protections[0]
      : sheet.protect().setDescription('Orca security data; owner-managed');
  protection.setWarningOnly(false);
  const editors = protection.getEditors();
  if (editors.length) protection.removeEditors(editors);
  if (protection.canDomainEdit()) protection.setDomainEdit(false);
}

function _ensureSecuritySheets_() {
  const ss = _ss();
  const props = PropertiesService.getScriptProperties();
  const names = ['Sessions', 'LoginAttempts', 'SecurityLog'];
  let migrationNeeded =
      props.getProperty('ORCA_SECURITY_SCHEMA_VERSION') !== '1';
  let setupNeeded = false;
  names.forEach(name => {
    const sheet = ss.getSheetByName(name);
    if (!sheet) {
      setupNeeded = true;
      migrationNeeded = true;
      return;
    }
    const existing = sheet.getLastColumn()
        ? sheet.getRange(1, 1, 1, sheet.getLastColumn())
          .getValues()[0].map(value => String(value).trim())
        : [];
    if (H[name].some(header => !existing.includes(header))) {
      setupNeeded = true;
      migrationNeeded = true;
    }
  });
  if (setupNeeded) {
    const lock = LockService.getScriptLock();
    if (!lock.tryLock(10000)) {
      throw _apiError('BUSY', 'الخادم مشغول، أعد المحاولة بعد قليل', true);
    }
    try {
      names.forEach(name => {
        let sheet = ss.getSheetByName(name);
        if (!sheet) sheet = ss.insertSheet(name);
        if (!sheet.getLastRow()) {
          sheet.getRange(1, 1, 1, H[name].length).setValues([H[name]]);
        } else {
          const existing = sheet.getRange(1, 1, 1, sheet.getLastColumn())
            .getValues()[0].map(value => String(value).trim());
          const missing = H[name].filter(header => !existing.includes(header));
          if (missing.length) {
            sheet.getRange(1, existing.length + 1, 1, missing.length)
              .setValues([missing]);
          }
        }
        sheet.setFrozenRows(1);
        _protectSecuritySheet_(sheet);
        if (!sheet.isSheetHidden()) sheet.hideSheet();
      });
    } finally {
      lock.releaseLock();
    }
  }
  if (migrationNeeded) {
    _migrateSessionTokens_();
    props.setProperty('ORCA_SECURITY_SCHEMA_VERSION', '1');
  }
}

function _migrateSessionTokens_() {
  const sheet = _ss().getSheetByName('Sessions');
  if (!sheet || sheet.getLastRow() < 2) return;
  const lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    const data = sheet.getDataRange().getValues();
    const headers = data[0].map(value => String(value).trim());
    const columns = {};
    headers.forEach((header, index) => { columns[header] = index; });
    const cell = (row, field) =>
      columns[field] === undefined ? '' : row[columns[field]];
    for (let i = 1; i < data.length; i++) {
      const row = data[i];
      const legacyToken = String(cell(row, 'token') || '');
      let createdAt = cell(row, 'created_at') || cell(row, 'login_at') || '';
      if (!createdAt && cell(row, 'expires_at')) {
        const oldExpiry = Date.parse(String(cell(row, 'expires_at')));
        if (Number.isFinite(oldExpiry)) {
          createdAt = new Date(oldExpiry - 86400000).toISOString();
        }
      }
      if (legacyToken && !cell(row, 'token_hash')) {
        row[columns.token_hash] = _sessionTokenHash_(legacyToken);
      }
      if (columns.token !== undefined) row[columns.token] = '';
      if (columns.session_id !== undefined && !cell(row, 'session_id')) {
        row[columns.session_id] = Utilities.getUuid();
      }
      if (columns.session_type !== undefined && !cell(row, 'session_type')) {
        row[columns.session_type] = 'session';
      }
      if (columns.version !== undefined && !cell(row, 'version')) {
        row[columns.version] = 1;
      }
      if (columns.expires_at !== undefined) row[columns.expires_at] = '';
      if (columns.active !== undefined && !cell(row, 'active')) {
        row[columns.active] = true;
      }
      if (columns.created_at !== undefined) row[columns.created_at] = createdAt;
      if (columns.last_seen !== undefined) {
        row[columns.last_seen] = cell(row, 'last_seen') ||
            cell(row, 'last_activity') || createdAt;
      }
    }
    const sessionsByUser = {};
    for (let i = 1; i < data.length; i++) {
      const row = data[i];
      const session = {};
      headers.forEach((header, index) => { session[header] = row[index]; });
      if (!_sessionIsActive_(session)) continue;
      const userId = String(session.user_id || '');
      if (!userId) continue;
      if (!sessionsByUser[userId]) sessionsByUser[userId] = [];
      sessionsByUser[userId].push({ row: row, session: session });
    }
    Object.keys(sessionsByUser).forEach(userId => {
      const entries = sessionsByUser[userId];
      const sessions = entries.map(entry => entry.session);
      if (sessions.length < 2) return;
      entries.sort((a, b) =>
        _sessionCreatedAt_(b.session) - _sessionCreatedAt_(a.session)
      );
      entries.slice(1).forEach(entry => {
        const row = entry.row;
        if (columns.revoked_at !== undefined) {
          row[columns.revoked_at] = new Date().toISOString();
        }
        if (columns.revoked_reason !== undefined) {
          row[columns.revoked_reason] = 'new_device_login';
        }
        if (columns.version !== undefined) {
          row[columns.version] = Number(row[columns.version] || 0) + 1;
        }
      });
    });
    sheet.getRange(1, 1, data.length, headers.length).setValues(data);
  } finally {
    lock.releaseLock();
  }
}

function _sessionCreatedAt_(session) {
  const loginAt = Date.parse(String(session.login_at || session.created_at || ''));
  if (Number.isFinite(loginAt)) return loginAt;
  const expiresAt = Date.parse(String(session.expires_at || ''));
  return Number.isFinite(expiresAt) ? expiresAt - 86400000 : 0;
}

function _ensureShopCustomer_() {
  const existing = _all('Customers').find(c =>
    String(c.customer_id || '') === 'CUS-SHOP'
  );
  if (existing) return existing.customer_id;
  _add('Customers', {
    customer_id: 'CUS-SHOP',
    full_name: 'زبائن محل',
    company_name: 'سجل داخلي للمبيعات النقدية',
    status: 'active',
    is_system_record: true,
    created_at: _now(),
  });
  return 'CUS-SHOP';
}

// يُشغَّل يدوياً من محرر Apps Script. تُقرأ هوية المدير العام من خصائص السكربت:
// ADMIN_USERNAME و ADMIN_FULL_NAME و ADMIN_PHONE، وتُمرَّر كلمة المرور كمعامل.
function seedAdmin(password) {
  const props = PropertiesService.getScriptProperties();
  const username = String(props.getProperty('ADMIN_USERNAME') || '').trim();
  const fullName = String(props.getProperty('ADMIN_FULL_NAME') || '').trim();
  const phone = String(props.getProperty('ADMIN_PHONE') || '').trim();
  if (!username || !fullName || !phone) {
    throw new Error('اضبط ADMIN_USERNAME و ADMIN_FULL_NAME و ADMIN_PHONE في خصائص السكربت.');
  }
  if (String(password || '').length < 10) {
    throw new Error('كلمة مرور المدير العام يجب أن تكون 10 محارف على الأقل.');
  }
  const salt = Utilities.getUuid();
  _add('Users', {
    user_id: 'USR-00001',
    username: username,
    password_hash: _passwordHash_(password, salt),
    salt: salt,
    full_name: fullName,
    phone: phone,
    role: 'admin',
    status: 'active',
    must_change_password: 'yes',
    created_at: _now(),
  });
}

function _sheetLiteralText_(value) {
  const text = String(value == null ? '' : value);
  return /^[=+\-@]/.test(text) ? "'" + text : text;
}

// ============================================================
// 4. نقاط الدخول API (Entry Points)
// ============================================================
function doGet(e) {
  return _apiResponse({ message: 'Orca API is running' });
}

function _validateApplicationSecret_(body) {
  const expected = String(
    PropertiesService.getScriptProperties().getProperty('ORCA_APP_SECRET') || ''
  );
  // بدون سر مضبوط يُرفض كل طلب (fail-closed).
  if (!expected) throw _apiError('APP_INVALID', 'تعذر التحقق من التطبيق', false);
  const supplied = String(body.application_secret || '');
  if (!_secureStringEquals_(supplied, expected)) {
    throw _apiError('APP_INVALID', 'تعذر التحقق من التطبيق', false);
  }
}

function doPost(e) {
  const requestId = Utilities.getUuid();
  let actionName = '';
  try {
    // يُقرأ JSON من جسم POST حتى عند إرساله بنوع text/plain من الويب.
    const rawBody = (e && e.postData && e.postData.contents) || '{}';
    const body = JSON.parse(rawBody);
    if (!body || typeof body !== 'object' || Array.isArray(body)) {
      throw _apiError('INVALID_REQUEST', 'محتوى الطلب غير صالح', false);
    }
    let result = {};
    const action = _canonicalizeApiAction_(body.action);
    actionName = action;

    if (!action) {
      throw _apiError('INVALID_REQUEST', 'حقل action مطلوب', false);
    }
    _validateApplicationSecret_(body);
    _ensureSecuritySheets_();

    if (action === 'login_status') {
      result = _loginStatus_(
        String(body.username || '').trim().toLowerCase(),
        String(body.device_id || '')
      );
      return _apiResponse(result, null, requestId);
    }

    if (action === 'login') {
      result = _handleLogin(body);
      return _apiResponse(result, null, requestId);
    }
    if (action === 'biometric_login') {
      result = _handleBiometricLogin_(body);
      return _apiResponse(result, null, requestId);
    }

    const token = String(body.token || body.sessionToken || '').trim();
    if (!token) {
      throw _apiError('AUTH_REQUIRED', 'يجب تسجيل الدخول أولاً', false);
    }

    const user = _auth(token);
    _usdResponseAllowed_ = _isAdmin(user.role);
    if (_isTrue_(user.must_change_password) &&
        !['logout', 'user_update'].includes(action)) {
      throw _apiError(
        'PASSWORD_CHANGE_REQUIRED',
        'يجب تغيير كلمة المرور المؤقتة قبل استخدام التطبيق',
        false
      );
    }
    if (_backupMaintenanceActive_() && BACKUP_MAINTENANCE_ALLOWED_.indexOf(action) === -1) {
      throw _apiError(
        'MAINTENANCE',
        'التطبيق في وضع صيانة لاستعادة النسخة الاحتياطية؛ حاول بعد قليل',
        true
      );
    }
    if (action === 'invoice_template_update') _invoiceTemplateRejectDuplicateJsonKeys_(rawBody);

    // تسجيل النشاط (Audit Log)
    Logger.log('Action: ' + action);

    switch (action) {
      case 'logout':
        result = _handleLogout(token, body.device_id, user);
        break;
      case 'biometric_credential_register':
        result = _handleBiometricCredentialRegister_(body, user, token);
        break;
      case 'biometric_credential_forget':
        result = _handleBiometricCredentialForget_(body, user);
        break;
      case 'getAuditLogs':
        result = _handleGetAuditLogs(body, user);
        break;
      case 'exportAuditLogs':
        result = _handleExportAuditLogs(body, user);
        break;
      case 'getEntityAuditHistory':
        result = _handleGetEntityAuditHistory(body, user);
        break;
      case 'verifyAuditIntegrity':
        result = _handleVerifyAuditIntegrity(user);
        break;
      case 'validate_session':
        result = {
          valid: true,
          user: {
            username: user.username,
            role: user.role,
            phone: _ownPhoneText_(user.user_id)
          }
        };
        break;
      case 'offer_list':
        result = _handleOfferList_(body, user);
        break;
      case 'offer_save':
        result = _handleOfferSave_(body, user);
        break;
      case 'offer_archive':
        result = _handleOfferArchive_(body, user);
        break;
      // --- المنتجات ---
      case 'product_list':
      case 'getProducts':
      case 'products':
        result = _handleProducts(body, user);
        break;
      case 'product_share_image':
        result = _handleProductShareImage_(body, user);
        break;
      case 'product_search':
      case 'searchProducts':
      case 'search_products':
        result = _handleSearchProducts(body, user);
        break;
      case 'product_categories':
      case 'getProductCategories':
      case 'get_product_categories':
        result = _handleGetProductCategories(body, user);
        break;
      case 'rebuildImageIndex':
        _needRole(user, ['admin']);
        result = rebuildImageIndex(body);
        break;
      case 'diagnoseImages':
        _needRole(user, ['admin']);
        result = diagnoseImages(body);
        break;
      case 'image_index_status':
        _needRole(user, ['admin']);
        result = _imageIndexJobStatus_();
        break;
      case 'image_index_resume':
        _needRole(user, ['admin']);
        result = resumeImageIndexJob();
        break;
      case 'image_index_cancel':
        _needRole(user, ['admin']);
        result = cancelImageIndexJob();
        break;
      case 'image_index_restart':
        _needRole(user, ['admin']);
        result = rebuildImageIndex({
          operation: 'restart',
          confirmed: body.confirmed,
        });
        break;
      case 'image_index_schedule':
        _needRole(user, ['admin']);
        result = _imageIndexSetSchedule_(
          body.enabled === true || String(body.enabled) === 'true'
        );
        break;
      case 'product_update_qty':
      case 'updateProductQuantity':
      case 'adjust_inventory':
        result = _handleUpdateProductQuantity(body, user);
        break;
      case 'product_receive':
      case 'receive_goods':
        result = _handleReceiveGoods(body, user);
        break;
      case 'receive_goods_review':
        result = _handleReviewReceivedGoods_(body, user);
        break;
      case 'inventory_receipt_create':
        result = _handleCreateInventoryReceipt_(body, user);
        break;
      case 'inventory_receipt_result':
        result = _handleGetInventoryReceiptResult_(body, user);
        break;
      case 'inventory_receipt_list':
        result = _handleListInventoryReceipts_(body, user);
        break;
      case 'inventory_receipt_approve':
        result = _handleApproveInventoryReceipt_(body, user);
        break;
      case 'inventory_stock_status_update':
        result = _handleInventoryStockStatusUpdate_(body, user);
        break;
      case 'order_reservation_settings_get':
        result = _handleGetOrderReservationSettings_(user);
        break;
      case 'order_reservation_settings_update':
        result = _handleUpdateOrderReservationSettings_(body, user);
        break;
      case 'product_create':
        result = _handleCreateProduct(body, user);
        break;
      case 'product_update':
        result = _handleUpdateProduct_(body, user);
        break;
      case 'product_location_update':
        result = _handleUpdateProductLocation_(body, user);
        break;
      case 'product_locations_update':
        result = _handleUpdateProductLocations_(body, user);
        break;
      case 'stock_page':
      case 'getStockPage':
        result = _handleGetStockPage_(body, user);
        break;
      case 'product_minimum_update':
      case 'updateProductMinimum':
        result = _handleUpdateProductMinimum_(body, user);
        break;
      case 'stock_duplicates_check':
      case 'checkStockDuplicates':
        result = _handleCheckStockDuplicates_(body, user);
        break;
      case 'stock_batch_update':
      case 'updateStockBatch':
        result = _handleUpdateStockBatch_(body, user);
        break;
      case 'stocktake_session_create':
        result = _handleCreateStocktakeSession_(body, user);
        break;
      case 'stock_batch_list':
      case 'getStockBatches':
        result = _handleListStockBatches_(body, user);
        break;
      case 'stock_batch_approve':
      case 'approveStockBatch':
        result = _handleApproveStockBatch_(body, user);
        break;
      case 'stock_batch_reject':
      case 'rejectStockBatch':
        result = _handleRejectStockBatch_(body, user);
        break;
      case 'stock_batch_undo':
      case 'undoStockBatch':
        result = _handleUndoStockBatch_(body, user);
        break;
      case 'stock_history':
      case 'getStockHistory':
        result = _handleGetStockHistory_(body, user);
        break;
      case 'product_price_update':
        result = _handleUpdateProductPrice(body, user);
        break;
      // --- الطلبات ---
      case 'order_list':
      case 'getOrders':
        result = _handleGetOrders(body, user);
        break;
      case 'order_details':
      case 'getOrderDetails':
        result = _handleOrderDetails(body, user);
        break;
      case 'get_order_by_client_request_id':
        result = _handleGetOrderByClientRequestId_(body, user);
        break;
      case 'order_price':
      case 'price_order':
      case 'updateOrderPricing':
        result = _handleUpdateOrderPricing(body, user);
        break;
      case 'order_accounting_invoice_update':
        result = _handleUpdateAccountingInvoiceNumber(body, user);
        break;
      case 'order_discount_approval':
        result = _handleOrderDiscountApproval_(body, user);
        break;
      case 'order_create':
      case 'createOrder':
      case 'create_order':
        result = _handleCreateOrder(body, user);
        break;
      case 'updateCustomerOrder':
        result = _handleUpdateCustomerOrder(body, user);
        break;
      case 'edit_order':
        result = _handleEditOrder(body, user);
        break;
      case 'order_status_update':
      case 'update_order_status':
      case 'updateOrderStatus':
        result = _handleUpdateOrderStatus(body, user);
        break;
      case 'deliver_order':
        result = _handleDeliverOrder(body, user);
        break;
      case 'order_reservation_release':
      case 'release_order_reservation':
        result = _handleReleaseOrderReservation_(body, user);
        break;
      case 'confirmWarehousePrep':
        result = _handleConfirmWarehousePrep(body, user);
        break;
      case 'markOrderAsRead':
        result = _handleMarkOrderAsRead(body, user);
        break;
      case 'order_cancel':
      case 'cancelOrder':
      case 'cancel_order':
        result = _handleCancelOrder(body, user);
        break;
      case 'order_delete':
      case 'deleteOrder':
      case 'delete_order':
        result = _handleDeleteOrder(body, user);
        break;
      // --- العملاء ---
      case 'customer_list':
      case 'getCustomers':
        result = _handleGetCustomers(body, user);
        break;
      case 'sales_customer_list':
        result = _handleSalesCustomerList(body, user);
        break;
      case 'sales_customer_create':
        result = _handleCreateSalesCustomer(body, user);
        break;
      case 'customer_create':
      case 'createCustomer':
      case 'add_customer':
        result = _handleCreateCustomer(body, user);
        break;
      case 'customer_update':
      case 'updateCustomer':
      case 'update_customer':
        result = _handleUpdateCustomer(body, user);
        break;
      case 'customer_opening_request_list':
        result = _handleListCustomerOpeningRequests(user);
        break;
      case 'customer_opening_request_decide':
        result = _handleDecideCustomerOpeningRequest(body, user);
        break;
      case 'credit_limit_status':
        result = _handleCreditLimitStatus_(body, user);
        break;
      case 'credit_limit_settings_get':
        result = _handleCreditLimitSettingsGet_(user);
        break;
      case 'credit_limit_settings_update':
        result = _handleCreditLimitSettingsUpdate_(body, user);
        break;
      case 'credit_limit_report':
        result = _handleCreditLimitReport_(body, user);
        break;
      case 'seller_cash_reconciliation':
        result = _handleSellerCashReconciliation_(body, user);
        break;
      case 'customer_statement':
      case 'getCustomerStatement':
      case 'get_customer_statement':
        result = _handleGetCustomerStatement(body, user);
        break;
      case 'sham_cash_get':
        result = _handleShamCashGet_(body, user);
        break;
      case 'sham_cash_image':
        result = _handleShamCashImage_(body, user);
        break;
      case 'sham_cash_update':
        result = _handleShamCashUpdate_(body, user);
        break;
      case 'backup_create':
      case 'backup_list':
      case 'backup_status':
      case 'backup_logs':
      case 'backup_settings_get':
      case 'backup_settings_update':
      case 'backup_restore_preview':
      case 'backup_restore':
      case 'backup_pin':
      case 'backup_verify':
      case 'backup_delete':
        result = _handleBackupAction_(action, body, user);
        break;
      case 'exportStatement':
        result = _handleExportStatement(body, user);
        break;
      // --- الدفعات والصناديق ---
      case 'payment_list':
      case 'getPayments':
        result = _handleGetPayments(body, user);
        break;
      case 'payment_add':
      case 'addPayment':
      case 'add_payment':
      case 'record_payment':
      case 'recordPayment':
        result = _handleRecordPayment(body, user);
        break;
      case 'payment_voucher_create':
        result = _handleCreatePaymentVoucher(body, user);
        break;
      case 'payment_update':
      case 'updatePayment':
        result = _handleUpdatePayment(body, user);
        break;
      case 'payment_delete':
      case 'deletePayment':
        result = _handleDeletePayment(body, user);
        break;
      case 'payment_reverse':
        result = _handleReversePayment(body, user);
        break;
      case 'voucher_list':
      case 'getVouchers':
        result = _handleGetVouchers(body, user);
        break;
      case 'voucher_get_by_id':
        result = _handleGetVoucherById(body, user);
        break;
      case 'voucher_summary':
      case 'getVoucherSummary':
        result = _handleGetVoucherSummary(body, user);
        break;
      case 'box_balances':
      case 'getBoxBalances':
        result = _handleGetBoxBalances(body, user);
        break;
      case 'cash_box_statement':
        result = _handleCashBoxStatement(body, user);
        break;
      case 'cash_box_opening_balance':
        result = _handleCashBoxOpeningBalance(body, user);
        break;
      case 'customer_receipt_create':
        result = _handleCreateCustomerReceipt(body, user);
        break;
      case 'sales_invoice_collect':
        result = _handleCollectSalesInvoice(body, user);
        break;
      case 'sales_invoice_allocate':
        result = _handleAllocateCustomerReceipt(body, user);
        break;
      // --- المخزون ---
      case 'inventory_movements':
      case 'getInventoryMovements':
        result = _handleGetInventoryMovements(body, user);
        break;
      // --- الشحن ---
      case 'shipment_list':
      case 'getShipments':
        result = _handleGetShipments(body, user);
        break;
      case 'shipment_save':
      case 'shipment':
        result = _handleShipment(body, user);
        break;
      case 'shipment_status_update':
      case 'updateShipmentStatus':
        result = _handleUpdateShipmentStatus(body, user);
        break;
      // --- النواقص ---
      case 'low_stock_create':
      case 'createLowStockRequest':
        result = _handleCreateLowStockRequest(body, user);
        break;
      case 'low_stock_list':
      case 'getLowStockRequests':
        result = _handleGetLowStockRequests(body, user);
        break;
      // --- الإشعارات ---
      case 'notification_list':
      case 'getNotifications':
        result = _handleGetNotifications(body, user);
        break;
      case 'notification_unread_count':
        result = _handleGetNotificationUnreadCount_(user);
        break;
      case 'notification_read':
      case 'markNotificationRead':
      case 'markNotificationAsRead':
        result = _handleMarkNotificationAsRead(body, user);
        break;
      case 'notification_send':
      case 'sendNotification':
        result = _handleSendNotification(body, user);
        break;
      case 'notification_preview':
        result = _handlePreviewNotificationRecipients_(body, user);
        break;
      case 'notification_mark_all_read':
        result = _handleMarkAllNotificationsAsRead(user);
        break;
      case 'notification_retry':
        result = _handleRetryNotification(body, user);
        break;
      case 'notification_preferences_get':
        result = _handleGetNotificationPreferences_(user);
        break;
      case 'notification_preferences_save':
        result = _handleSaveNotificationPreferences_(body, user);
        break;
      case 'user_device_upsert':
        result = _handleRegisterUserDevice(body, user);
        break;
      case 'user_device_deactivate':
        result = _handleDeactivateUserDevice(body, user);
        break;
      // --- المزامنة والإعدادات ---
      case 'sync_drive':
      case 'syncFromDrive':
        result = _handleSyncFromDrive(body, user);
        break;
      case 'config_update':
      case 'updateConfig':
        result = _handleUpdateConfig(body, user);
        break;
      case 'id_numbering_config_get':
        result = _handleGetIdNumberingConfig_(body, user);
        break;
      // --- التقارير والإحصائيات ---
      case 'reports':
      case 'getReports':
        result = _handleReports(body, user);
        break;
      case 'discounts_report':
        result = _handleSalesDiscountsReport_(body, user);
        break;
      case 'report_sales_invoices':
        result = _handleReportSalesInvoices_(body, user);
        break;
      case 'dashboard_stats':
      case 'getDashboardStats':
        result = _handleDashboardStats(body, user);
        break;
      case 'best_sellers':
      case 'getBestSellers':
        result = _handleBestSellers(body, user);
        break;
      case 'new_products':
      case 'getNewProducts':
        result = _handleNewProducts(body, user);
        break;
      // --- المستخدم ---
      case 'user_update':
      case 'change_password':
        result = _handleUpdateUser(body, user);
        break;
      case 'users_list':
        result = _handleListUsers(body, user);
        break;
      case 'security_sessions_list':
        result = _handleSecuritySessionsList_(user, body.token);
        break;
      case 'security_events_list':
        result = _handleSecurityEventsList_(user);
        break;
      case 'security_events_mark_read':
        result = _handleSecurityEventsMarkRead_(body, user);
        break;
      case 'security_unlock_user':
        result = _handleSecurityUnlockUser_(body, user);
        break;
      case 'security_revoke_session':
        result = _handleSecurityRevokeSession_(body, user);
        break;
      case 'user_create':
        result = _handleCreateManagedUser(body, user);
        break;
      case 'user_update_admin':
        result = _handleUpdateManagedUser(body, user);
        break;
      case 'user_status':
        result = _handleSetUserStatus(body, user);
        break;
      case 'user_reset_password':
        result = _handleResetManagedPassword(body, user);
        break;
      case 'contact_info_get':
        result = _handleContactInfoGet_(body, user);
        break;
      case 'contact_info_update':
        result = _handleContactInfoUpdate_(body, user);
        break;
      case 'support_faq_list':
        result = _handleSupportFaqList_(body, user);
        break;
      case 'support_faq_update':
        result = _handleSupportFaqUpdate_(body, user);
        break;
      case 'support_ticket_create':
        result = _handleSupportTicketCreate_(body, user);
        break;
      case 'support_ticket_list':
        result = _handleSupportTicketList_(body, user);
        break;
      case 'support_ticket_admin_list':
        result = _handleSupportTicketAdminList_(body, user);
        break;
      case 'support_ticket_attachment':
        result = _handleSupportTicketAttachment_(body, user);
        break;
      case 'support_ticket_update':
        result = _handleSupportTicketUpdate_(body, user);
        break;
      case 'salespeople_list':
        result = _handleSalespeopleList(body, user);
        break;
      case 'sales_configuration':
        result = _handleSalesConfiguration(body, user);
        break;
      case 'sales_settings_get':
        result = _handleGetSalesSettings(body, user);
        break;
      case 'sales_settings_update':
        result = _handleUpdateSalesSettings(body, user);
        break;
      case 'currency_settings_get':
        result = _handleCurrencySettingsGet_(user);
        break;
      case 'currency_settings_update':
        result = _handleCurrencySettingsUpdate_(body, user);
        break;
      case 'exchange_rate_history':
        result = _handleExchangeRateHistory_(user);
        break;
      case 'getExchangeRate':
        result = _handleGetExchangeRate_(user);
        break;
      case 'setExchangeRate':
        result = _handleSetExchangeRate_(body, user);
        break;
      case 'getAnalytics':
        result = _handleGetAnalytics_(body, user);
        break;
      case 'invoice_template_get':
        result = _handleInvoiceTemplateGet_(body, user);
        break;
      case 'invoice_template_update':
        result = _handleInvoiceTemplateUpdate_(body, user);
        break;
      case 'sales_invoice_create':
        result = _handleCreateSalesInvoiceV2(body, user);
        break;
      case 'sales_invoice_list':
        result = _handleListSalesInvoicesV2(body, user);
        break;
      case 'sales_invoice_void':
        result = _handleVoidSalesInvoice(body, user);
        break;
      case 'sales_return_sources':
        result = _handleListSalesReturnSources_(body, user);
        break;
      case 'sales_return_create':
        result = _handleCreateSalesReturn_(body, user);
        break;
      case 'sales_return_update':
        result = _handleUpdateSalesReturn_(body, user);
        break;
      case 'sales_return_list':
        result = _handleListSalesReturns_(body, user);
        break;
      case 'sales_return_approve':
        result = _handleApproveSalesReturn_(body, user);
        break;
      case 'sales_return_credit_apply':
        result = _handleApplySalesReturnCredit_(body, user);
        break;
      case 'sales_return_reject':
        result = _handleRejectSalesReturn_(body, user);
        break;
      case 'sales_return_receive':
        result = _handleReceiveSalesReturn_(body, user);
        break;
      case 'sales_return_disposition':
        result = _handleSalesReturnDisposition_(body, user);
        break;
      case 'sales_summary':
        result = _handleSalesSummary(body, user);
        break;
      default:
        const err = new Error('عملية غير معروفة: ' + action);
        err.code = 'UNKNOWN_ACTION';
        throw err;
    }

    _flushDeferredNotifications_();
    return _apiResponse(result, null, requestId);
  } catch (err) {
    _flushDeferredNotifications_();
    let error = err instanceof Error ? err : new Error(String(err));
    if (actionName.indexOf('sales_return_') === 0 && !error.code) {
      Logger.log('Sales return ' + actionName + ' failed: ' + (error.stack || error));
      error = _apiError('SALES_RETURN_FAILED', 'تعذر تنفيذ عملية المرتجع؛ حاول مجددًا', false);
    } else if (error instanceof SyntaxError) {
      error.code = 'INVALID_JSON';
      error.retryable = false;
      error.message = 'تعذر قراءة JSON الخاص بالطلب';
    } else if (!error.code) {
      Logger.log('Request ' + requestId + ' action=' + actionName + ' failed: ' + (error.stack || error));
      error = _apiError('SERVER_ERROR', 'حدث خطأ داخلي في الخادم؛ أعد المحاولة وأرفق رقم الطلب عند التواصل مع الدعم', false);
    }
    return _apiResponse(null, error, requestId);
  }
}

function _canonicalizeApiAction_(action) {
  const value = String(action || '').trim();
  const aliases = {
    record_payment: 'recordPayment',
    markNotificationRead: 'markNotificationAsRead',
    backupData: 'backup_create',
  };
  return aliases[value] || value;
}

// ============================================================
// 5. المصادقة (Authentication)
// ============================================================
function _handleLogin(body) {
  const username = String(body.username || '').trim().toLowerCase();
  const password = typeof body.password === 'string' ? body.password : '';
  const deviceId = String(body.device_id || '').trim().slice(0, 200);
  const deviceName = String(body.device_name || '').trim().slice(0, 200);
  if (!username || !password) {
    throw _apiError('BAD_CREDENTIALS', 'اسم المستخدم أو كلمة المرور غير صحيح', false);
  }

  const gate = LockService.getScriptLock();
  if (!gate.tryLock(10000)) {
    throw _apiError('BUSY', 'الخادم مشغول، أعد المحاولة بعد قليل', true);
  }
  try {
    const status = _loginStatus_(username, deviceId);
    if (status.locked) {
      throw _apiError('LOCKED', LOGIN_LOCK_MESSAGE_, false, {
        remaining_seconds: status.remaining_seconds,
      });
    }
  } finally {
    gate.releaseLock();
  }

  let u = _all('Users').find(x =>
    String(x.username || '').trim().toLowerCase() === username
  );
  if (!u) _passwordHash_(password, 'unknown-user-timing-salt');
  const passwordValid = Boolean(
    u && u.salt && u.password_hash &&
    _verifyPassword_(password, u) &&
    _isActiveStatus_(u.status)
  );
  if (!passwordValid) {
    let remaining = 0;
    let sendLockNotification = false;
    let failedCount = 0;
    let gateHeld = false;
    try {
      if (!gate.tryLock(10000)) {
        throw _apiError('BUSY', 'الخادم مشغول، أعد المحاولة بعد قليل', true);
      }
      gateHeld = true;
      const currentStatus = _loginStatus_(username, deviceId);
      if (currentStatus.locked) {
        remaining = currentStatus.remaining_seconds;
      } else {
        const now = Date.now();
        const attempts = _securityTable_('LoginAttempts');
        const isGeneralAdmin = Boolean(u) && _normalizeRole(u.role) === 'admin';
        const account = _recordLoginFailure_(
          attempts, 'username', username, deviceId, now, false
        );
        const pair = deviceId
            ? _recordLoginFailure_(
                attempts, 'user_device', _loginPairKey_(username, deviceId),
                deviceId, now, !isGeneralAdmin
              )
            : { locked: false, count: 0, record: null };
        failedCount = account.count;
        remaining = Math.max(
          _loginLockRemaining_(account.record, now),
          _loginLockRemaining_(pair.record, now)
        );
        sendLockNotification = account.locked &&
            !_isTrue_(account.record.notified);
        if (sendLockNotification) {
          account.record.notified = true;
          _writeSecurityRecord_(attempts, account.record);
        }
        _securityLog_(
          remaining > 0 ? 'LOGIN_LOCKED' : 'LOGIN_FAILED',
          username,
          u && u.user_id,
          deviceId,
          'attempts=' + Math.max(account.count, pair.count) +
            '; lock_seconds=' + remaining
        );
      }
    } finally {
      if (gateHeld) gate.releaseLock();
    }
    if (remaining > 0) {
      if (sendLockNotification) {
        _notifyLoginLock_(username, u, deviceId, deviceName, failedCount);
      }
      throw _apiError('LOCKED', LOGIN_LOCK_MESSAGE_, false, {
        remaining_seconds: remaining,
      });
    }
    _auditLoginFailed_(username, u, 'invalid_credentials');
    throw _apiError('BAD_CREDENTIALS', 'اسم المستخدم أو كلمة المرور غير صحيح', false);
  }

  let role = _normalizeRole(u.role);
  if (!role) {
    throw _apiError('ROLE_NOT_ALLOWED', 'الدور غير معروف أو غير مفعل', false);
  }
  const token = Utilities.getUuid() + Utilities.getUuid() + Utilities.getUuid();
  const now = Date.now();
  const loginAt = new Date(now).toISOString();
  const storedPasswordHash = String(u.password_hash);
  const storedRounds = storedPasswordHash.indexOf('pbkdf2-sha256$') === 0
    ? Number(storedPasswordHash.split('$')[1])
    : 0;
  const loginUpdates = { last_login: loginAt };
  if (storedRounds !== _PASSWORD_HASH_ITERATIONS_) {
    const migratedSalt = Utilities.getUuid();
    loginUpdates.password_hash = _passwordHash_(password, migratedSalt);
    loginUpdates.salt = migratedSalt;
    loginUpdates.updated_by = 'password_migration';
    loginUpdates.updated_at = loginAt;
  }

  let revokedSessions = 0;
  if (!gate.tryLock(10000)) {
    throw _apiError('BUSY', 'الخادم مشغول، أعد المحاولة بعد قليل', true);
  }
  try {
    const status = _loginStatus_(username, deviceId);
    if (status.locked) {
      throw _apiError('LOCKED', LOGIN_LOCK_MESSAGE_, false, {
        remaining_seconds: status.remaining_seconds,
      });
    }
    const latestUser = _all('Users').find(account =>
      String(account.user_id || '') === String(u.user_id || '')
    );
    if (!latestUser ||
        !_isActiveStatus_(latestUser.status) ||
        String(latestUser.password_hash || '') !== String(u.password_hash || '') ||
        String(latestUser.salt || '') !== String(u.salt || '') ||
        String(latestUser.role || '') !== String(u.role || '')) {
      throw _apiError('BAD_CREDENTIALS', 'اسم المستخدم أو كلمة المرور غير صحيح', false);
    }
    u = latestUser;
    role = _normalizeRole(u.role);
    if (!role) {
      throw _apiError('ROLE_NOT_ALLOWED', 'الدور غير معروف أو غير مفعل', false);
    }
    revokedSessions = _revokeUserSessions_(u.user_id, 'new_device_login');
    const attempts = _securityTable_('LoginAttempts');
    _resetLoginAttempt_(attempts, 'username', username, now);
    if (deviceId) {
      _resetLoginAttempt_(attempts, 'user_device', _loginPairKey_(username, deviceId), now);
    }
    _updateByField('Users', 'user_id', u.user_id, loginUpdates);
    _appendSession_({
      session_id: Utilities.getUuid(),
      user_id: u.user_id,
      device_id: deviceId,
      device_name: deviceName,
      token_hash: _sessionTokenHash_(token),
      created_at: loginAt,
      last_seen: loginAt,
      version: 1,
      session_type: 'session',
      revoked_at: '',
      revoked_reason: '',
    });
    _enforceSingleActiveSession_(u.user_id, _sessionTokenHash_(token));
    if (revokedSessions > 0) {
      _securityLog_(
        'SESSION_REPLACED',
        username,
        u.user_id,
        deviceId,
        'previous_sessions=' + revokedSessions
      );
    }
    _securityLog_('LOGIN_SUCCESS', username, u.user_id, deviceId, 'session_created');
  } finally {
    gate.releaseLock();
  }
  writeAudit({
    action: 'LOGIN',
    entity: 'Sessions',
    entity_id: String(u.user_id || ''),
    entity_label: String(u.username || ''),
    status: 'success',
  }, Object.assign({}, u, { role: role }));
  return {
    previous_sessions_revoked: revokedSessions > 0,
    session: {
      token: token,
      user_id: u.user_id,
      username: u.username,
      full_name: u.full_name,
      role: role,
      customer_id: u.customer_id,
      last_login: loginAt,
      must_change_password: _isTrue_(u.must_change_password),
      can_view_wholesale_price: _isTrue_(u.can_view_wholesale_price),
      id: u.user_id,
      name: u.full_name,
      phone: _ownPhoneText_(u.user_id),
    },
    user: {
      user_id: u.user_id,
      id: u.user_id,
      username: u.username,
      full_name: u.full_name,
      name: u.full_name,
      phone: _ownPhoneText_(u.user_id),
      role: role,
      customer_id: u.customer_id,
      last_login: loginAt,
      must_change_password: _isTrue_(u.must_change_password),
      can_view_wholesale_price: _isTrue_(u.can_view_wholesale_price),
    },
  };
}

function _appendSession_(record) {
  const table = _securityTable_('Sessions');
  if (!table.sheet) throw _apiError('SERVER_ERROR', 'جدول الجلسات غير مهيأ', false);
  const values = table.headers.map(header =>
    record[header] === undefined || record[header] === null ? '' : record[header]
  );
  table.sheet.getRange(table.rows.length + 2, 1, 1, values.length).setValues([values]);
}

function _notifyLoginLock_(username, user, deviceId, deviceName, failedCount) {
  try {
    const email = String(
      PropertiesService.getScriptProperties()
        .getProperty('ORCA_SECURITY_ADMIN_EMAIL') || ''
    ).trim();
    if (!email || !user) return;
    MailApp.sendEmail({
      to: email,
      subject: 'تنبيه أمني: قفل تسجيل الدخول',
      body: [
        'الحساب: ' + username,
        'الوقت: ' + new Date().toISOString(),
        'عدد المحاولات: ' + failedCount,
        'device_id: ' + (deviceId || 'غير متاح'),
        'الجهاز: ' + (deviceName || 'غير معروف'),
      ].join('\n'),
    });
  } catch (error) {
    Logger.log('Security lock notification failed.');
  }
}

// الرمز البيومتري السابق يبقى صالحاً لفترة قصيرة بعد التدوير حتى لا يتعطل الدخول إذا ضاع الرد.
const BIOMETRIC_TOKEN_GRACE_MS_ = 2 * 60 * 1000;

function _isBiometricSessionMatch_(row, credentialHash, deviceId, nowMs) {
  if (String(row.session_type || '') !== 'biometric' ||
      String(row.device_id || '') !== deviceId ||
      row.revoked_at) return false;
  if (String(row.token_hash || '') === credentialHash) return true;
  return String(row.previous_token_hash || '') === credentialHash &&
      Number(row.previous_token_valid_until || 0) > nowMs;
}

function _handleBiometricLogin_(body) {
  const credential = String(body.biometric_token || '');
  const deviceId = String(body.device_id || '').trim().slice(0, 200);
  const deviceName = String(body.device_name || '').trim().slice(0, 200);
  if (!credential || !deviceId) {
    throw _apiError('BAD_CREDENTIALS', 'الدخول المحفوظ غير صالح', false);
  }
  const credentialHash = _sessionTokenHash_(credential);
  const sessions = _all('Sessions');
  let biometric = sessions.find(row =>
    _isBiometricSessionMatch_(row, credentialHash, deviceId, Date.now())
  );
  if (!biometric) {
    throw _apiError('SESSION_REVOKED', 'انتهت صلاحية الدخول بالبصمة؛ أدخل كلمة المرور', false);
  }
  let user = _all('Users').find(row =>
    String(row.user_id || '') === String(biometric.user_id || '') &&
    _isActiveStatus_(row.status)
  );
  if (!user) {
    throw _apiError('SESSION_REVOKED', 'انتهت صلاحية الدخول بالبصمة؛ أدخل كلمة المرور', false);
  }
  let role = _normalizeRole(user.role);
  if (!role) throw _apiError('ROLE_NOT_ALLOWED', 'الدور غير معروف أو غير مفعل', false);

  const sessionToken = Utilities.getUuid() + Utilities.getUuid() + Utilities.getUuid();
  const nextBiometricToken = Utilities.getUuid() + Utilities.getUuid() + Utilities.getUuid();
  const now = new Date().toISOString();
  const gate = LockService.getScriptLock();
  if (!gate.tryLock(10000)) {
    throw _apiError('BUSY', 'الخادم مشغول، أعد المحاولة بعد قليل', true);
  }
  let revokedSessions = 0;
  try {
    const latestBiometric = _all('Sessions').find(row =>
      _isBiometricSessionMatch_(row, credentialHash, deviceId, Date.now())
    );
    const latestUser = _all('Users').find(row =>
      String(row.user_id || '') === String(user.user_id || '') &&
      _isActiveStatus_(row.status)
    );
    if (!latestBiometric || !latestUser ||
        String(latestUser.password_hash || '') !== String(user.password_hash || '') ||
        String(latestUser.salt || '') !== String(user.salt || '')) {
      throw _apiError(
        'SESSION_REVOKED',
        'انتهت صلاحية الدخول بالبصمة؛ أدخل كلمة المرور',
        false
      );
    }
    biometric = latestBiometric;
    user = latestUser;
    role = _normalizeRole(user.role);
    if (!role) {
      throw _apiError('ROLE_NOT_ALLOWED', 'الدور غير معروف أو غير مفعل', false);
    }
    const status = _loginStatus_(user.username, deviceId);
    if (status.locked) {
      throw _apiError('LOCKED', LOGIN_LOCK_MESSAGE_, false, {
        remaining_seconds: status.remaining_seconds,
      });
    }
    const attempts = _securityTable_('LoginAttempts');
    _resetLoginAttempt_(attempts, 'username', user.username.toLowerCase(), Date.now());
    if (deviceId) {
      _resetLoginAttempt_(
        attempts,
        'user_device',
        _loginPairKey_(user.username, deviceId),
        Date.now()
      );
    }
    _updateByField('Users', 'user_id', user.user_id, { last_login: now });
    revokedSessions = _revokeUserSessions_(
      user.user_id,
      'new_device_login',
      String(biometric.token_hash || '')
    );
    _appendSession_({
      session_id: Utilities.getUuid(),
      user_id: user.user_id,
      token_hash: _sessionTokenHash_(sessionToken),
      device_id: deviceId,
      device_name: deviceName,
      created_at: now,
      last_seen: now,
      revoked_at: '',
      version: 1,
      session_type: 'session',
      revoked_reason: '',
    });
    _enforceSingleActiveSession_(
      user.user_id,
      _sessionTokenHash_(sessionToken)
    );
    const usedCurrentToken = String(biometric.token_hash || '') === credentialHash;
    _updateByField('Sessions', 'token_hash', String(biometric.token_hash || ''), {
      token_hash: _sessionTokenHash_(nextBiometricToken),
      previous_token_hash: usedCurrentToken
        ? credentialHash
        : String(biometric.previous_token_hash || ''),
      previous_token_valid_until: usedCurrentToken
        ? Date.now() + BIOMETRIC_TOKEN_GRACE_MS_
        : Number(biometric.previous_token_valid_until || 0),
      device_name: deviceName,
      version: Number(biometric.version || 0) + 1,
    });
    if (revokedSessions > 0) {
      _securityLog_(
        'SESSION_REPLACED',
        user.username,
        user.user_id,
        deviceId,
        'previous_sessions=' + revokedSessions
      );
    }
    _securityLog_('BIOMETRIC_LOGIN', user.username, user.user_id, deviceId, 'session_created');
  } finally {
    gate.releaseLock();
  }
  return {
    previous_sessions_revoked: revokedSessions > 0,
    biometric_token: nextBiometricToken,
    session: _loginSessionPayload_(user, role, sessionToken, now),
  };
}

function _loginSessionPayload_(user, role, token, loginAt) {
  return {
    token: token,
    user_id: user.user_id,
    username: user.username,
    full_name: user.full_name,
    role: role,
    customer_id: user.customer_id,
    last_login: loginAt,
    must_change_password: _isTrue_(user.must_change_password),
    can_view_wholesale_price: _isTrue_(user.can_view_wholesale_price),
    id: user.user_id,
    name: user.full_name,
    phone: _ownPhoneText_(user.user_id),
  };
}

function _handleBiometricCredentialRegister_(body, user, sessionToken) {
  const deviceId = String(body.device_id || '').trim().slice(0, 200);
  const deviceName = String(body.device_name || '').trim().slice(0, 200);
  if (!deviceId) throw _apiError('INVALID_REQUEST', 'معرف الجهاز مطلوب', false);
  const token = Utilities.getUuid() + Utilities.getUuid() + Utilities.getUuid();
  const gate = LockService.getScriptLock();
  if (!gate.tryLock(10000)) {
    throw _apiError('BUSY', 'الخادم مشغول، أعد المحاولة بعد قليل', true);
  }
  try {
    user = _auth(sessionToken, true);
    const activeSession = _all('Sessions').find(session =>
      String(session.token_hash || '') === _sessionTokenHash_(sessionToken) &&
      _sessionIsActive_(session)
    );
    if (!activeSession || String(activeSession.device_id || '') !== deviceId) {
      throw _apiError(
        'DEVICE_MISMATCH',
        'لا يمكن تفعيل الدخول بالبصمة لهذا الجهاز',
        false
      );
    }
    _revokeBiometricCredentials_(user.user_id, null);
    _appendSession_({
      session_id: Utilities.getUuid(),
      user_id: user.user_id,
      token_hash: _sessionTokenHash_(token),
      device_id: deviceId,
      device_name: deviceName,
      created_at: new Date().toISOString(),
      last_seen: '',
      revoked_at: '',
      version: 1,
      session_type: 'biometric',
      revoked_reason: '',
    });
  } finally {
    gate.releaseLock();
  }
  _securityLog_('BIOMETRIC_ENABLED', user.username, user.user_id, deviceId, 'credential_registered');
  return { biometric_token: token };
}

function _revokeBiometricCredentials_(userId, exceptHash) {
  const table = _securityTable_('Sessions');
  if (!table.sheet || table.rows.length === 0) return;
  const headers = table.headers;
  const data = table.sheet.getDataRange().getValues();
  const typeIndex = headers.indexOf('session_type');
  const userIndex = headers.indexOf('user_id');
  const hashIndex = headers.indexOf('token_hash');
  const revokedIndex = headers.indexOf('revoked_at');
  const reasonIndex = headers.indexOf('revoked_reason');
  const versionIndex = headers.indexOf('version');
  const tokenIndex = headers.indexOf('token');
  const now = new Date().toISOString();
  let changed = false;
  for (let i = 1; i < data.length; i++) {
    if (String(data[i][userIndex]) !== String(userId) ||
        String(data[i][typeIndex] || '') !== 'biometric' ||
        data[i][revokedIndex] ||
        String(data[i][hashIndex] || '') === String(exceptHash || '')) continue;
    data[i][revokedIndex] = now;
    if (reasonIndex >= 0) data[i][reasonIndex] = 'credential_replaced';
    if (versionIndex >= 0) data[i][versionIndex] = Number(data[i][versionIndex] || 0) + 1;
    if (tokenIndex >= 0) data[i][tokenIndex] = '';
    changed = true;
  }
  if (changed) table.sheet.getRange(1, 1, data.length, headers.length).setValues(data);
}

function _handleBiometricCredentialForget_(body, user) {
  const deviceId = String(body.device_id || '').trim();
  const table = _securityTable_('Sessions');
  if (!table.sheet) return { success: true };
  const headers = table.headers;
  const data = table.sheet.getDataRange().getValues();
  const typeIndex = headers.indexOf('session_type');
  const userIndex = headers.indexOf('user_id');
  const deviceIndex = headers.indexOf('device_id');
  const revokedIndex = headers.indexOf('revoked_at');
  const reasonIndex = headers.indexOf('revoked_reason');
  const versionIndex = headers.indexOf('version');
  const tokenIndex = headers.indexOf('token');
  let changed = false;
  for (let i = 1; i < data.length; i++) {
    if (String(data[i][userIndex]) !== String(user.user_id) ||
        String(data[i][typeIndex] || '') !== 'biometric' ||
        (deviceId && String(data[i][deviceIndex] || '') !== deviceId) ||
        data[i][revokedIndex]) continue;
    data[i][revokedIndex] = new Date().toISOString();
    if (reasonIndex >= 0) data[i][reasonIndex] = 'forgot_device';
    if (versionIndex >= 0) data[i][versionIndex] = Number(data[i][versionIndex] || 0) + 1;
    if (tokenIndex >= 0) data[i][tokenIndex] = '';
    changed = true;
  }
  if (changed) table.sheet.getRange(1, 1, data.length, headers.length).setValues(data);
  _securityLog_('BIOMETRIC_FORGOT', user.username, user.user_id, deviceId, 'credential_revoked');
  return { success: true };
}

function _requireSecurityAdmin_(user) {
  if (_normalizeRole(user && user.role) !== 'admin') {
    throw _apiError('PERMISSION_DENIED', 'هذه العملية متاحة للمدير العام فقط', false);
  }
}

function _handleSecuritySessionsList_(user, token) {
  _requireSecurityAdmin_(user);
  const users = _all('Users');
  const now = Date.now();
  const currentSessionHash = _sessionTokenHash_(token);
  const activeSessions = _all('Sessions').filter(_sessionIsActive_);
  const sessionsByUser = {};
  activeSessions.forEach(session => {
    const userId = String(session.user_id || '');
    if (!sessionsByUser[userId]) sessionsByUser[userId] = [];
    sessionsByUser[userId].push({
      session_id: String(session.session_id || ''),
      device_id: String(session.device_id || ''),
      device_name: String(session.device_name || ''),
      created_at: String(session.created_at || session.login_at || ''),
      last_seen: String(session.last_seen || session.last_activity || ''),
      is_current: String(session.token_hash || '') === currentSessionHash,
    });
  });
  const attempts = _securityTable_('LoginAttempts');
  return {
    users: users.map(account => {
      const security = _securityRecord_(
        attempts,
        'username',
        String(account.username || '').trim().toLowerCase()
      );
      return {
        user_id: String(account.user_id || ''),
        username: String(account.username || ''),
        full_name: String(account.full_name || ''),
        role: String(account.role || ''),
        status: String(account.status || ''),
        last_login: String(account.last_login || ''),
        locked_remaining_seconds: _loginUserLockRemaining_(
          attempts,
          String(account.username || ''),
          now
        ),
        failed_count: Number(security && security.failed_count || 0),
        sessions: sessionsByUser[String(account.user_id || '')] || [],
      };
    }),
  };
}

function _handleSecurityUnlockUser_(body, user) {
  _requireSecurityAdmin_(user);
  const target = _all('Users').find(account =>
    String(account.user_id || '') === String(body.user_id || '') ||
    String(account.username || '').toLowerCase() ===
        String(body.username || '').trim().toLowerCase()
  );
  if (!target) throw _apiError('USER_NOT_FOUND', 'الحساب غير موجود', false);
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) {
    throw _apiError('BUSY', 'الخادم مشغول، أعد المحاولة بعد قليل', true);
  }
  try {
    const attempts = _securityTable_('LoginAttempts');
    const username = String(target.username || '').trim().toLowerCase();
    const now = Date.now();
    const pairKeys = attempts.rows
      .filter(row => String(row.type || '') === 'user_device' &&
          String(row.key || '').indexOf(_loginPairKey_(username, '')) === 0)
      .map(row => String(row.key));
    _resetLoginAttempt_(attempts, 'username', username, now);
    pairKeys.forEach(key => _resetLoginAttempt_(attempts, 'user_device', key, now));
  } finally {
    lock.releaseLock();
  }
  _securityLog_(
    'LOGIN_UNLOCKED',
    target.username,
    target.user_id,
    '',
    'administrator=' + String(user.user_id || '')
  );
  writeAudit({
    action: 'LOGIN_UNLOCKED',
    entity: 'LoginAttempts',
    entity_id: String(target.user_id || ''),
    entity_label: String(target.username || ''),
    status: 'success',
  }, user);
  return { success: true };
}

function _handleSecurityRevokeSession_(body, user) {
  _requireSecurityAdmin_(user);
  const sessionId = String(body.session_id || '').trim();
  if (!sessionId) {
    throw _apiError('INVALID_REQUEST', 'معرف الجلسة مطلوب', false);
  }
  const session = _all('Sessions').find(row =>
    String(row.session_id || '') === sessionId &&
    _sessionIsActive_(row)
  );
  if (!session) throw _apiError('SESSION_NOT_FOUND', 'الجلسة غير موجودة', false);
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) {
    throw _apiError('BUSY', 'الخادم مشغول، أعد المحاولة بعد قليل', true);
  }
  try {
    _updateByField(
      'Sessions',
      'session_id',
      session.session_id,
      {
        token: '',
        active: false,
        revoked_at: new Date().toISOString(),
        revoked_reason: 'admin_terminated',
        version: Number(session.version || 0) + 1,
      }
    );
  } finally {
    lock.releaseLock();
  }
  const targetUser = _all('Users').find(row =>
    String(row.user_id || '') === String(session.user_id || '')
  );
  _securityLog_(
    'SESSION_TERMINATED',
    targetUser && targetUser.username,
    session.user_id,
    session.device_id,
    'administrator=' + String(user.user_id || '')
  );
  writeAudit({
    action: 'SESSION_TERMINATED',
    entity: 'Sessions',
    entity_id: String(session.user_id || ''),
    entity_label: String(session.device_name || ''),
    status: 'success',
  }, user);
  return { success: true };
}

function _handleSecurityEventsList_(user) {
  _requireSecurityAdmin_(user);
  const sheet = _ss().getSheetByName('SecurityLog');
  if (!sheet || sheet.getLastRow() < 2) {
    return { events: [], unread_count: 0 };
  }
  const headers = sheet.getRange(1, 1, 1, sheet.getLastColumn())
    .getValues()[0].map(value => String(value).trim());
  const start = Math.max(2, sheet.getLastRow() - 49);
  const values = sheet.getRange(
    start,
    1,
    sheet.getLastRow() - start + 1,
    headers.length
  ).getValues();
  const events = values.map(row => {
    const event = {};
    headers.forEach((header, index) => { event[header] = row[index]; });
    return event;
  }).reverse();
  return {
    events: events,
    unread_count: events.filter(event => !_isTrue_(event.is_read)).length,
  };
}

function _handleSecurityEventsMarkRead_(body, user) {
  _requireSecurityAdmin_(user);
  const ids = Array.isArray(body.event_ids)
      ? body.event_ids.map(value => String(value))
      : [];
  if (!ids.length) return { success: true };
  const sheet = _ss().getSheetByName('SecurityLog');
  if (!sheet || sheet.getLastRow() < 2) return { success: true };
  const values = sheet.getDataRange().getValues();
  const headers = values[0].map(value => String(value).trim());
  const eventIndex = headers.indexOf('event_id');
  const readIndex = headers.indexOf('is_read');
  const readByIndex = headers.indexOf('read_by');
  const readAtIndex = headers.indexOf('read_at');
  if (eventIndex < 0 || readIndex < 0) return { success: true };
  const allowed = new Set(ids);
  let changed = false;
  for (let i = 1; i < values.length; i++) {
    if (!allowed.has(String(values[i][eventIndex]))) continue;
    values[i][readIndex] = true;
    if (readByIndex >= 0) values[i][readByIndex] = String(user.user_id || '');
    if (readAtIndex >= 0) values[i][readAtIndex] = new Date().toISOString();
    changed = true;
  }
  if (changed) sheet.getRange(1, 1, values.length, headers.length).setValues(values);
  return { success: true };
}

function _handleUpdateUser(body, user) {
  if (body.role !== undefined ||
      body.user_id !== undefined ||
      body.target_username !== undefined ||
      body.can_view_wholesale_price !== undefined ||
      body.is_active !== undefined ||
      body.status !== undefined) {
    throw _apiError('FORBIDDEN', 'لا يمكن تعديل الدور أو حالة الحساب من هذه العملية', false);
  }
  if (body.full_name !== undefined &&
      !['admin', 'accountant'].includes(_normalizeRole(user.role))) {
    throw _apiError('FORBIDDEN', 'تعديل الاسم الكامل متاح للمدير والمحاسب فقط', false);
  }
  const ss = _ss();
  const sheet = ss.getSheetByName('Users');
  const data = sheet.getDataRange().getValues();
  const headers = data[0];
  const userIdIdx = headers.indexOf('user_id');
  const passHashIdx = headers.indexOf('password_hash');
  const saltIdx = headers.indexOf('salt');

  for (let i = 1; i < data.length; i++) {
    if (data[i][userIdIdx] === user.user_id) {
      if (_isTrue_(user.must_change_password) && !body.new_password) {
        throw _apiError(
          'PASSWORD_CHANGE_REQUIRED',
          'يجب تغيير كلمة المرور المؤقتة قبل استخدام التطبيق',
          false
        );
      }
      const updates = { updated_at: _now(), updated_by: user.user_id };
      const previousName = String(data[i][headers.indexOf('full_name')] || '');
      if (body.full_name !== undefined) {
        const nextName = String(body.full_name).trim();
        if (!nextName || nextName.length > 120) {
          throw _apiError('INVALID_NAME', 'أدخل اسمًا صحيحًا لا يتجاوز 120 محرفًا', false);
        }
        updates.full_name = nextName;
      }
      if (body.phone !== undefined) {
        const phone = String(body.phone).trim();
        if (phone.length > 30 || (phone &&
            !/^\+?[0-9 ()-]{7,30}$/.test(phone))) {
          throw _apiError('INVALID_PHONE', 'أدخل رقم هاتف صحيحًا', false);
        }
        updates.phone = phone;
      }
      if (body.new_password) {
        if (!body.old_password) {
          throw _apiError('OLD_PASSWORD_REQUIRED', 'أدخل كلمة المرور الحالية أولاً', false);
        }
        const attemptKey = _passwordChangeAttemptKey_(user.user_id);
        const password = String(body.new_password);
        if (password.length < 10 || !/[A-Za-z]/.test(password) ||
            !/\d/.test(password) || !/[!@#$%^&*(),.?":{}|<>]/.test(password) ||
            /^(password|password123|1234567890|qwerty123|admin123|welcome1)$/i.test(password)) {
          throw _apiError(
            'WEAK_PASSWORD',
            'استخدم 10 محارف على الأقل، مع أحرف وأرقام ورمز خاص، وتجنب كلمات المرور الشائعة',
            false
          );
        }
        const passwordUser = {
          password_hash: data[i][passHashIdx],
          salt: data[i][saltIdx]
        };
        if (!_verifyPassword_(String(body.old_password), passwordUser)) {
          _recordPasswordChangeAttempt_(attemptKey, true);
          throw _apiError('INVALID_CREDENTIALS', 'كلمة المرور الحالية غير صحيحة', false);
        }
        _recordPasswordChangeAttempt_(attemptKey, false);
        if (String(body.old_password) === password) {
          throw _apiError('PASSWORD_REUSE', 'اختر كلمة مرور مختلفة عن الحالية', false);
        }
        const newSalt = Utilities.getUuid();
        updates.password_hash = _passwordHash_(password, newSalt);
        updates.salt = newSalt;
        updates.must_change_password = false;
        const previousValues = {};
        Object.keys(updates).forEach(key => {
          const index = headers.indexOf(key);
          if (index >= 0) previousValues[key] = data[i][index];
        });
        const linkedCustomer = user.customer_id
          ? _all('Customers').find(customer =>
              String(customer.customer_id) === String(user.customer_id)
            )
          : null;
        const previousCustomerProfile = linkedCustomer
          ? { full_name: linkedCustomer.full_name, phone: linkedCustomer.phone }
          : null;
        let linkedCustomerUpdated = false;
        const auditLogId = generateId('AUD');
        const passwordLock = LockService.getScriptLock();
        if (!passwordLock.tryLock(10000)) {
          throw _apiError('BUSY', 'الخادم مشغول، أعد المحاولة بعد قليل', true);
        }
        try {
          const currentUser = _all('Users').find(account =>
            String(account.user_id || '') === String(user.user_id || '')
          );
          if (!currentUser || !_isActiveStatus_(currentUser.status) ||
              String(currentUser.password_hash || '') !==
                  String(passwordUser.password_hash || '') ||
              String(currentUser.salt || '') !== String(passwordUser.salt || '')) {
            throw _apiError(
              'SESSION_REVOKED',
              'تغيرت بيانات الحساب؛ أعد تسجيل الدخول ثم حاول مجددًا',
              false
            );
          }
          const updated = _updateByField('Users', 'user_id', user.user_id, updates);
          if (!updated) throw new Error('فشل تحديث كلمة المرور');
          try {
            if (linkedCustomer &&
                (updates.full_name !== undefined || updates.phone !== undefined)) {
              const customerUpdates = {};
              if (updates.full_name !== undefined) {
                customerUpdates.full_name = updates.full_name;
              }
              if (updates.phone !== undefined) customerUpdates.phone = updates.phone;
              linkedCustomerUpdated = _updateByField(
                'Customers',
                'customer_id',
                user.customer_id,
                customerUpdates
              );
              if (!linkedCustomerUpdated) {
                throw new Error('فشل تحديث بيانات الزبون المرتبط بالحساب');
              }
            }
            _add('Audit_Log', {
              log_id: auditLogId,
              user_id: user.user_id,
              action: updates.full_name !== undefined && updates.full_name !== previousName
                ? 'CHANGE_PASSWORD_AND_NAME'
                : 'CHANGE_PASSWORD',
              entity: 'Users',
              entity_id: user.user_id,
              details: JSON.stringify({
                password_changed: true,
                ...(updates.full_name !== undefined && updates.full_name !== previousName
                  ? { previous_name: previousName, new_name: updates.full_name }
                  : {})
              }),
              created_at: _now(),
            });
          } catch (error) {
            _updateByField('Users', 'user_id', user.user_id, previousValues);
            if (linkedCustomerUpdated && previousCustomerProfile) {
              _updateByField(
              'Customers',
              'customer_id',
              user.customer_id,
              previousCustomerProfile
              );
            }
            throw error;
          }
          _removeSessionsForUser_(user.user_id);
          _deactivateAllUserDevices_(user.user_id);
          return {
            success: true,
            message: 'تم تغيير كلمة المرور، سجّل الدخول من جديد',
            session_revoked: true
          };
        } finally {
          passwordLock.releaseLock();
        }
      }
      const previousPhoneIndex = headers.indexOf('phone');
      const previousProfile = {
        full_name: previousName,
        phone: previousPhoneIndex >= 0 ? data[i][previousPhoneIndex] : '',
        updated_at: data[i][headers.indexOf('updated_at')],
        updated_by: data[i][headers.indexOf('updated_by')]
      };
      const linkedCustomer = user.customer_id
        ? _all('Customers').find(customer =>
            String(customer.customer_id) === String(user.customer_id)
          )
        : null;
      const previousCustomerProfile = linkedCustomer
        ? { full_name: linkedCustomer.full_name, phone: linkedCustomer.phone }
        : null;
      if (!_updateByField('Users', 'user_id', user.user_id, updates)) {
        throw new Error('فشل تحديث بيانات المستخدم');
      }
      let linkedCustomerUpdated = false;
      try {
        if (linkedCustomer &&
            (updates.full_name !== undefined || updates.phone !== undefined)) {
          const customerUpdates = {};
          if (updates.full_name !== undefined) {
            customerUpdates.full_name = updates.full_name;
          }
          if (updates.phone !== undefined) customerUpdates.phone = updates.phone;
          linkedCustomerUpdated = _updateByField(
            'Customers',
            'customer_id',
            user.customer_id,
            customerUpdates
          );
          if (!linkedCustomerUpdated) {
            throw new Error('فشل تحديث بيانات الزبون المرتبط بالحساب');
          }
        }
        if (updates.full_name !== undefined && updates.full_name !== previousName) {
          _add('Audit_Log', {
            log_id: generateId('AUD'),
            user_id: user.user_id,
            action: 'UPDATE_USER_NAME',
            entity: 'Users',
            entity_id: user.user_id,
            details: JSON.stringify({
              changed_by: user.user_id,
              previous_name: previousName,
              new_name: updates.full_name
            }),
            created_at: _now(),
          });
        }
      } catch (error) {
        _updateByField('Users', 'user_id', user.user_id, previousProfile);
        if (linkedCustomerUpdated && previousCustomerProfile) {
          _updateByField('Customers', 'customer_id', user.customer_id, previousCustomerProfile);
        }
        throw error;
      }
      return { success: true, message: 'تم تحديث البيانات بنجاح' };
    }
  }
  throw new Error('المستخدم غير موجود');
}

function _publicAppSettings_() {
  _ensureFeatureSheets_();
  const row = _all('App_Settings').find(item =>
    String(item.key || '') === 'public_app_settings'
  );
  if (!row || !row.value) {
    return {
      contact_info: {},
      legal_content: {},
      faq: [],
      last_updated: ''
    };
  }
  try {
    const parsed = JSON.parse(String(row.value));
    return {
      contact_info: parsed.contact_info || {},
      legal_content: parsed.legal_content || {},
      faq: Array.isArray(parsed.faq) ? parsed.faq : [],
      last_updated: row.updated_at || ''
    };
  } catch (error) {
    throw _apiError('APP_SETTINGS_INVALID', 'تعذر قراءة إعدادات التطبيق', false);
  }
}

/* ---------------- النسخ الاحتياطي ---------------- */
const BACKUP_FOLDER_NAME_ = 'Orca_Backups';
const BACKUP_APP_VERSION_ = '1.3.0';
const BACKUP_MAINTENANCE_TTL_MS_ = 15 * 60 * 1000;
const BACKUP_EXCLUDED_SHEETS_ = [
  'Sessions',
  'LoginAttempts',
  'SecurityLog',
  'Audit_Log',
  'User_Devices',
];
const BACKUP_OPTIONAL_SHEETS_ = ['Users'];
// أوراق مترابطة: استعادة إحداها تستلزم الباقي في المجموعة نفسها.
const BACKUP_RESTORE_GROUPS_ = [
  ['Products', 'Inventory_Movements'],
  ['Orders', 'Order_Items'],
  ['Payments', 'Boxes_Balance'],
  ['Sales_Invoices', 'Sales_Invoice_Items', 'Sales_Invoice_Allocations', 'Sales_Invoice_Audit'],
  ['Sales_Returns', 'Sales_Return_Items', 'Sales_Return_Allocations'],
  ['Inventory_Receipts', 'Inventory_Receipt_Items', 'Inventory_Receipt_Reviews', 'Inventory_Movements'],
];
const BACKUP_USER_CREDENTIAL_COLUMNS_ = ['password_hash', 'salt'];
const BACKUP_USER_STATE_COLUMNS_ = ['status', 'must_change_password'];
// تُفرَّغ من كل نسخة: الجلسات وسجلات الدخول والأجهزة (رموز الإشعارات)، وأعمدة كلمات المرور في Users.
const BACKUP_STRIPPED_SHEETS_ = ['Sessions', 'LoginAttempts', 'SecurityLog', 'User_Devices'];
const BACKUP_STRIPPED_COLUMNS_ = { Users: BACKUP_USER_CREDENTIAL_COLUMNS_ };
// عند استعادة Users تبقى كلمات المرور وحالة الحساب الحالية لكل مستخدم بدل قيم النسخة.
const BACKUP_RESTORE_KEEP_LIVE_ = {
  Users: { key: 'user_id', columns: BACKUP_USER_CREDENTIAL_COLUMNS_.concat(BACKUP_USER_STATE_COLUMNS_) }
};
const BACKUP_RESTORE_JOB_KEY_ = 'BACKUP_RESTORE_JOB';
const BACKUP_RESTORE_BUDGET_MS_ = 4 * 60 * 1000;
const BACKUP_KEEP_DAILY_ = 14;
const BACKUP_KEEP_WEEKLY_ = 8;
const BACKUP_KEEP_SAFETY_ = 5;
const BACKUP_MAX_ATTEMPTS_ = 3;
const BACKUP_RESTORE_CONFIRM_ = 'استعادة';
const BACKUP_MAINTENANCE_ALLOWED_ = ['logout', 'validate_session', 'backup_status', 'backup_list', 'backup_logs', 'backup_restore'];
const BACKUP_WEEKDAY_NAMES_ = ['MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY', 'SUNDAY'];
const BACKUP_SETTINGS_DEFAULTS_ = { schedule: 'off', hour: 2, weekday: 1, notify_email: '', email_enabled: false, version: '' };

function _backupWrap_(fn) {
  try {
    return fn();
  } catch (error) {
    const code = String((error && error.code) || '');
    if (code.indexOf('BACKUP_') === 0 || ['BUSY', 'UNKNOWN_ACTION', 'PASSWORD_CHANGE_RATE_LIMITED'].includes(code)) throw error;
    Logger.log('Backup error: ' + (error && error.message));
    throw _apiError('BACKUP_FAILED', 'تعذر تنفيذ عملية النسخ الاحتياطي؛ راجع سجل العمليات', true);
  }
}

function _backupWithLock_(fn) {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) throw _apiError('BUSY', 'عملية نسخ أخرى قيد التنفيذ؛ حاول بعد قليل', true);
  try {
    return fn();
  } finally {
    lock.releaseLock();
  }
}

function _backupRootFolder_() {
  const props = PropertiesService.getScriptProperties();
  const storedId = props.getProperty('BACKUP_FOLDER_ID');
  if (storedId) {
    try {
      const stored = DriveApp.getFolderById(storedId);
      if (!stored.isTrashed()) return stored;
    } catch (error) {
      Logger.log('Stored backup folder unavailable; searching by name');
    }
  }
  let folder = null;
  const named = DriveApp.getFoldersByName(BACKUP_FOLDER_NAME_);
  while (named.hasNext() && !folder) {
    const candidate = named.next();
    if (!candidate.isTrashed()) folder = candidate;
  }
  if (!folder) folder = DriveApp.createFolder(BACKUP_FOLDER_NAME_);
  try {
    folder.setSharing(DriveApp.Access.PRIVATE, DriveApp.Permission.NONE);
  } catch (error) {
    Logger.log('Could not restrict backup folder sharing');
  }
  props.setProperty('BACKUP_FOLDER_ID', folder.getId());
  return folder;
}

// يقبل فقط مجلدات نسخ مباشرة داخل Orca_Backups لمنع الوصول إلى أي مجلد آخر.
function _backupFolderFor_(backupId) {
  const id = String(backupId || '').trim();
  const notFound = () => _apiError('BACKUP_NOT_FOUND', 'النسخة الاحتياطية غير موجودة', false);
  if (!/^[A-Za-z0-9_-]{10,}$/.test(id)) throw notFound();
  const root = _backupRootFolder_();
  let folder = null;
  try {
    folder = DriveApp.getFolderById(id);
  } catch (error) {
    throw notFound();
  }
  const parents = folder.getParents();
  let inRoot = false;
  while (parents.hasNext()) {
    if (parents.next().getId() === root.getId()) inRoot = true;
  }
  if (!inRoot || folder.isTrashed()) throw notFound();
  return folder;
}

function _backupReadMeta_(folder) {
  const files = folder.getFilesByName('metadata.json');
  if (!files.hasNext()) return null;
  try {
    const meta = JSON.parse(files.next().getBlob().getDataAsString());
    return meta && typeof meta === 'object' ? meta : null;
  } catch (error) {
    return null;
  }
}

function _backupWriteMeta_(folder, meta) {
  const content = JSON.stringify(meta, null, 2);
  const files = folder.getFilesByName('metadata.json');
  if (files.hasNext()) files.next().setContent(content);
  else folder.createFile('metadata.json', content, 'application/json');
}

function _backupSpreadsheetFile_(folder) {
  const files = folder.getFilesByType(MimeType.GOOGLE_SHEETS);
  return files.hasNext() ? files.next() : null;
}

function _backupLoad_(backupId) {
  const folder = _backupFolderFor_(backupId);
  const meta = _backupReadMeta_(folder);
  if (!meta) throw _apiError('BACKUP_NOT_FOUND', 'النسخة الاحتياطية غير موجودة', false);
  return { folder: folder, meta: meta };
}

function _backupCountRows_(values) {
  return (values || []).slice(1).filter(row => row.join('').trim() !== '').length;
}

function _backupReadGrids_(sheet) {
  const rows = sheet.getLastRow();
  const cols = sheet.getLastColumn();
  if (!rows || !cols) return { values: [], formulas: [] };
  const range = sheet.getRange(1, 1, rows, cols);
  return { values: range.getValues(), formulas: range.getFormulas() };
}

function _backupHeadersOf_(sheet) {
  if (!sheet || !sheet.getLastColumn()) return [];
  return sheet.getRange(1, 1, 1, sheet.getLastColumn()).getValues()[0].map(h => String(h).trim());
}

function _backupSheetStats_(spreadsheet) {
  const names = spreadsheet.getSheets().map(sheet => sheet.getName()).sort();
  const rowCounts = {};
  const digests = [];
  let sizeBytes = 0;
  names.forEach(name => {
    const values = _backupReadGrids_(spreadsheet.getSheetByName(name)).values;
    rowCounts[name] = _backupCountRows_(values);
    const dump = JSON.stringify(values);
    sizeBytes += Utilities.newBlob(dump).getBytes().length;
    digests.push(name + ':' + _digest(dump));
  });
  return { row_counts: rowCounts, checksum: _digest(digests.join('\n')), size_bytes: sizeBytes };
}

function _backupCountsEqual_(a, b) {
  const left = Object.keys(a || {}).sort();
  const right = Object.keys(b || {}).sort();
  return left.join('|') === right.join('|') &&
    left.every(key => Number(a[key]) === Number(b[key]));
}

function _backupPublic_(meta) {
  return {
    backup_id: meta.backup_id,
    name: meta.name || '',
    type: meta.type || 'unknown',
    created_at: meta.created_at || '',
    created_by: meta.created_by || '',
    size_bytes: Number(meta.size_bytes || 0),
    row_counts: meta.row_counts || {},
    app_version: meta.app_version || '',
    checksum: meta.checksum || '',
    verification_status: meta.verification_status || 'pending',
    verified_at: meta.verified_at || '',
    pinned: meta.pinned === true
  };
}

function _backupStripCopy_(copySs) {
  BACKUP_STRIPPED_SHEETS_.forEach(name => {
    const sheet = copySs.getSheetByName(name);
    if (sheet && sheet.getLastRow() > 1) sheet.deleteRows(2, sheet.getLastRow() - 1);
  });
  Object.keys(BACKUP_STRIPPED_COLUMNS_).forEach(name => {
    const sheet = copySs.getSheetByName(name);
    if (!sheet || sheet.getLastRow() < 2) return;
    const headers = _backupHeadersOf_(sheet);
    BACKUP_STRIPPED_COLUMNS_[name].forEach(column => {
      const index = headers.indexOf(column);
      if (index >= 0) sheet.getRange(2, index + 1, sheet.getLastRow() - 1, 1).clearContent();
    });
  });
}

// ينسخ الملف ويتحقق منه؛ لا يأخذ القفل بنفسه، والمستدعي يقرر هل يحتاجه.
// onFolderCreated يُستدعى بمعرّف المجلد قبل بدء النسخ، ليُسجَّل في علامة الصيانة.
function _backupCreateCopy_(type, actorId, onFolderCreated) {
  const root = _backupRootFolder_();
  const name = 'OrcaBackup_' + Utilities.formatDate(new Date(), Session.getScriptTimeZone(), 'yyyy-MM-dd_HH-mm');
  const folder = root.createFolder(name);
  try {
    if (onFolderCreated) onFolderCreated(folder.getId());
    const copy = DriveApp.getFileById(_ss().getId()).makeCopy(name, folder);
    try {
      copy.setSharing(DriveApp.Access.PRIVATE, DriveApp.Permission.NONE);
    } catch (error) {
      throw _apiError('BACKUP_SHARING_FAILED', 'تعذر تقييد مشاركة النسخة؛ أُلغي إنشاؤها', true);
    }
    const copySs = SpreadsheetApp.openById(copy.getId());
    _backupStripCopy_(copySs);
    const stats = _backupSheetStats_(copySs);
    _backupWriteMeta_(folder, {
      backup_id: folder.getId(),
      name: name,
      type: type,
      created_at: _now(),
      created_by: actorId,
      size_bytes: stats.size_bytes,
      row_counts: stats.row_counts,
      app_version: BACKUP_APP_VERSION_,
      checksum: stats.checksum,
      verification_status: 'pending',
      verified_at: '',
      pinned: false
    });
    const verified = _backupVerifyFolder_(folder);
    if (!verified || verified.verification_status !== 'ok') {
      throw _apiError('BACKUP_VERIFY_FAILED', 'فشل التحقق من النسخة الجديدة؛ تم تجاهلها', true);
    }
    return verified;
  } catch (error) {
    try {
      folder.setTrashed(true);
    } catch (cleanupError) {
      Logger.log('Failed backup folder cleanup');
    }
    throw error;
  }
}

// يُستدعى بعد إنشاء النسخة خارج القفل؛ القفل قصير ويتحقق من عدم وجود استعادة جارية قبل التسجيل.
function _backupRegisterCopy_(meta, actorId, details) {
  return _backupWithLock_(() => {
    if (_backupMaintenanceActive_()) {
      _backupLoad_(meta.backup_id).folder.setTrashed(true);
      throw _apiError('BUSY', 'استعادة قيد التنفيذ؛ أعد إنشاء النسخة بعد انتهائها', true);
    }
    _backupAudit_(actorId, 'BACKUP_CREATE', meta.backup_id, Object.assign({ row_counts: meta.row_counts }, details));
    return meta;
  });
}

function _backupVerifyFolder_(folder) {
  const meta = _backupReadMeta_(folder);
  if (!meta) return null;
  const copy = _backupSpreadsheetFile_(folder);
  let status = 'corrupt';
  if (copy) {
    try {
      const stats = _backupSheetStats_(SpreadsheetApp.openById(copy.getId()));
      if (stats.checksum === meta.checksum && _backupCountsEqual_(stats.row_counts, meta.row_counts)) {
        status = 'ok';
      }
    } catch (error) {
      Logger.log('Backup verification read failed');
    }
  }
  meta.verification_status = status;
  meta.verified_at = _now();
  _backupWriteMeta_(folder, meta);
  return meta;
}

function _backupCollect_() {
  const root = _backupRootFolder_();
  const items = [];
  const folders = root.getFolders();
  while (folders.hasNext()) {
    const folder = folders.next();
    let meta = _backupReadMeta_(folder);
    if (!meta || meta.backup_id !== folder.getId()) {
      meta = {
        backup_id: folder.getId(),
        name: folder.getName(),
        type: 'unknown',
        created_at: folder.getDateCreated().toISOString(),
        verification_status: 'corrupt',
        pinned: false,
        row_counts: {},
        size_bytes: 0
      };
    }
    items.push({ folder: folder, meta: meta });
  }
  return items;
}

function _backupStorageInfo_() {
  try {
    const used = Number(DriveApp.getStorageUsed() || 0);
    const limit = Number(DriveApp.getStorageLimit() || 0);
    if (!(limit > 0)) return { used_bytes: used, limit_bytes: 0, warning: false };
    return { used_bytes: used, limit_bytes: limit, warning: used / limit >= 0.9 };
  } catch (error) {
    return { used_bytes: 0, limit_bytes: 0, warning: false, unavailable: true };
  }
}

function _backupParseJson_(text) {
  if (!text) return null;
  try {
    const value = JSON.parse(String(text));
    return value && typeof value === 'object' && !Array.isArray(value) ? value : null;
  } catch (error) {
    return null;
  }
}

function _backupSaveSetting_(key, value, userId) {
  _ensureFeatureSheets_();
  const row = { key: key, value: JSON.stringify(value), updated_at: _now(), updated_by: userId };
  if (!_updateByField('App_Settings', 'key', key, row)) _add('App_Settings', row);
}

function _backupStatus_() {
  _ensureFeatureSheets_();
  const row = _all('App_Settings').find(item => String(item.key) === 'backup_status');
  return _backupParseJson_(row && row.value) || {};
}

function _backupWriteStatus_(patch) {
  _backupSaveSetting_('backup_status', Object.assign({}, _backupStatus_(), patch), 'SYSTEM');
}

function _backupSettings_() {
  _ensureFeatureSheets_();
  const row = _all('App_Settings').find(item => String(item.key) === 'backup_settings');
  return Object.assign({}, BACKUP_SETTINGS_DEFAULTS_, _backupParseJson_(row && row.value) || {});
}

function _backupNormalizeSettings_(input) {
  const invalid = () => _apiError('BACKUP_SETTINGS_INVALID', 'إعدادات النسخ الاحتياطي غير صالحة', false);
  const schedule = String(input.schedule || 'off');
  if (!['off', 'daily', 'weekly'].includes(schedule)) throw invalid();
  const hour = input.hour === undefined ? 2 : Number(input.hour);
  if (!Number.isInteger(hour) || hour < 0 || hour > 23) throw invalid();
  const weekday = input.weekday === undefined ? 1 : Number(input.weekday);
  if (!Number.isInteger(weekday) || weekday < 1 || weekday > 7) throw invalid();
  const email = String(input.notify_email || '').trim();
  if (email.length > 254 || (email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))) throw invalid();
  return {
    schedule: schedule,
    hour: hour,
    weekday: weekday,
    notify_email: email,
    email_enabled: input.email_enabled === true && !!email
  };
}

// إنشاء/حذف المشغّل الزمني؛ يُنشأ الجديد أولاً ثم تُحذف المشغّلات القديمة لهذه الدالة.
function _backupApplyTrigger_(settings) {
  const handler = 'runScheduledBackup';
  let created = null;
  if (settings.schedule !== 'off') {
    const builder = ScriptApp.newTrigger(handler).timeBased();
    created = settings.schedule === 'weekly'
      ? builder
        .onWeekDay(ScriptApp.WeekDay[BACKUP_WEEKDAY_NAMES_[settings.weekday - 1]])
        .atHour(settings.hour)
        .create()
      : builder.everyDays(1).atHour(settings.hour).create();
  }
  ScriptApp.getProjectTriggers().forEach(trigger => {
    if (trigger.getHandlerFunction() !== handler) return;
    if (created && trigger.getUniqueId() === created.getUniqueId()) return;
    ScriptApp.deleteTrigger(trigger);
  });
  return created;
}

function _backupAudit_(userId, action, entityId, details) {
  try {
    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: userId,
      action: action,
      entity: 'Backup',
      entity_id: String(entityId || ''),
      details: JSON.stringify(details || {}),
      created_at: _now()
    });
    return true;
  } catch (error) {
    Logger.log('Backup audit write failed: ' + action);
    return false;
  }
}

function _backupWeekKey_(ms) {
  const d = new Date(ms);
  const dayIndex = (d.getUTCDay() + 6) % 7;
  const monday = Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate() - dayIndex);
  return new Date(monday).toISOString().slice(0, 10);
}

// يُرجع معرّفات النسخ المطلوب حذفها فقط؛ اليدوية والمثبّتة لا تُحذف تلقائيًا.
function _backupSelectRetention_(items) {
  const valid = (items || []).filter(item => Number.isFinite(Date.parse(item.created_at)));
  const newestFirst = (a, b) => Date.parse(b.created_at) - Date.parse(a.created_at);
  const deletable = [];

  const auto = valid.filter(item => item.type === 'auto' && !item.pinned).sort(newestFirst);
  const keep = new Set(auto.slice(0, BACKUP_KEEP_DAILY_).map(item => item.backup_id));
  const weeks = new Set();
  auto.forEach(item => {
    const key = _backupWeekKey_(Date.parse(item.created_at));
    if (!weeks.has(key)) {
      if (weeks.size < BACKUP_KEEP_WEEKLY_) keep.add(item.backup_id);
      weeks.add(key);
    }
  });
  auto.forEach(item => { if (!keep.has(item.backup_id)) deletable.push(item.backup_id); });

  const safety = valid.filter(item => item.type === 'safety' && !item.pinned).sort(newestFirst);
  safety.slice(BACKUP_KEEP_SAFETY_).forEach(item => deletable.push(item.backup_id));
  return deletable;
}

function cleanupOldBackups() {
  const items = _backupCollect_().map(entry => ({
    folder: entry.folder,
    backup_id: entry.meta.backup_id,
    type: entry.meta.type,
    created_at: entry.meta.created_at,
    pinned: entry.meta.pinned === true
  }));
  const ids = _backupSelectRetention_(items);
  let removed = 0;
  items.filter(item => ids.includes(item.backup_id)).forEach(item => {
    item.folder.setTrashed(true);
    removed++;
    _backupAudit_('SYSTEM', 'BACKUP_RETENTION', item.backup_id, { type: item.type, created_at: item.created_at });
  });
  return removed;
}

function _backupStorageWarningPatch_() {
  const storage = _backupStorageInfo_();
  return { storage_warning: storage.warning === true };
}

function _backupRecordFailure_(error, settings) {
  const code = error && error.code ? String(error.code) : 'BACKUP_FAILED';
  const message = error && error.code
    ? error.message
    : 'تعذر إنشاء النسخة الاحتياطية التلقائية؛ راجع سجل العمليات';
  const at = _now();
  const lock = LockService.getScriptLock();
  if (lock.tryLock(30000)) {
    try {
      _backupWriteStatus_({ last_attempt_at: at, last_failure_at: at, last_error_code: code, last_error_message: message });
      _backupAudit_('SYSTEM', 'BACKUP_FAILED', 'auto', { code: code, attempts: BACKUP_MAX_ATTEMPTS_ });
    } finally {
      lock.releaseLock();
    }
  }
  _all('Users')
    .filter(u => _normalizeRole(u.role) === 'admin' && _isActiveStatus_(u.status))
    .forEach(u => {
      try {
        _createNotificationRecord_(u.user_id, 'فشل النسخ الاحتياطي التلقائي',
          'تعذر إنشاء النسخة الاحتياطية بعد ' + BACKUP_MAX_ATTEMPTS_ + ' محاولات. راجع شاشة النسخ الاحتياطي.',
          { event_type: 'backup.failed', event_id: 'backup.failed:' + at + ':' + u.user_id, entity_type: 'backup', entity_id: 'auto' });
      } catch (notifyError) {
        Logger.log('Backup failure notification failed');
      }
    });
  if (settings.email_enabled && settings.notify_email) {
    try {
      MailApp.sendEmail(settings.notify_email, 'فشل النسخ الاحتياطي - Orca', 'تعذر إنشاء النسخة الاحتياطية التلقائية بعد ' + BACKUP_MAX_ATTEMPTS_ + ' محاولات. راجع شاشة النسخ الاحتياطي في التطبيق.');
    } catch (mailError) {
      Logger.log('Backup failure email failed');
    }
  }
}

// نقطة دخول المشغّل الزمني (يجب أن تكون عامة بلا شرطة سفلية).
function runScheduledBackup() {
  const settings = _backupSettings_();
  if (settings.schedule === 'off') return;
  let meta = null;
  let lastError = null;
  for (let attempt = 1; attempt <= BACKUP_MAX_ATTEMPTS_ && !meta; attempt++) {
    try {
      meta = _backupRegisterCopy_(_backupCreateCopy_('auto', 'SYSTEM'), 'SYSTEM', { type: 'auto', attempt: attempt });
    } catch (error) {
      lastError = error;
      Logger.log('Scheduled backup attempt ' + attempt + ' failed');
    }
    if (!meta && attempt < BACKUP_MAX_ATTEMPTS_) Utilities.sleep(30000 * attempt);
  }
  if (meta) {
    const lock = LockService.getScriptLock();
    if (lock.tryLock(30000)) {
      try {
        _backupWriteStatus_(Object.assign({
          last_attempt_at: _now(),
          last_success_at: meta.created_at,
          last_success_backup_id: meta.backup_id,
          last_error_code: '',
          last_error_message: ''
        }, _backupStorageWarningPatch_()));
      } finally {
        lock.releaseLock();
      }
    }
    try {
      cleanupOldBackups();
    } catch (error) {
      Logger.log('Backup retention failed');
    }
  } else {
    _backupRecordFailure_(lastError, settings);
  }
}

function _backupMaintenanceActive_() {
  // استعادة لم تكتمل تبقي وضع الصيانة حتى يكملها مدير، لأن أوراقها قد تكون مكتوبة جزئياً.
  if (_backupRestoreJobLoad_()) return true;
  const raw = PropertiesService.getScriptProperties().getProperty('BACKUP_MAINTENANCE');
  if (!raw) return false;
  try {
    const since = Date.parse(JSON.parse(raw).since);
    return Number.isFinite(since) && Date.now() - since < BACKUP_MAINTENANCE_TTL_MS_;
  } catch (error) {
    return false;
  }
}

function _backupSetMaintenance_(on, userId, safetyBackupId) {
  const props = PropertiesService.getScriptProperties();
  if (on) {
    props.setProperty('BACKUP_MAINTENANCE', JSON.stringify({
      since: _now(),
      by: userId,
      safety_backup_id: String(safetyBackupId || '')
    }));
  } else {
    props.deleteProperty('BACKUP_MAINTENANCE');
  }
}

function _backupRestoreJobLoad_() {
  const raw = PropertiesService.getScriptProperties().getProperty(BACKUP_RESTORE_JOB_KEY_);
  if (!raw) return null;
  try {
    return JSON.parse(raw);
  } catch (error) {
    return null;
  }
}

function _backupRestoreJobSave_(job) {
  PropertiesService.getScriptProperties().setProperty(BACKUP_RESTORE_JOB_KEY_, JSON.stringify(job));
}

function _backupRestoreJobClear_() {
  PropertiesService.getScriptProperties().deleteProperty(BACKUP_RESTORE_JOB_KEY_);
}

function _backupOpenCopy_(backupId) {
  const copy = _backupSpreadsheetFile_(_backupFolderFor_(backupId));
  if (!copy) throw _apiError('BACKUP_NOT_FOUND', 'النسخة الاحتياطية غير موجودة', false);
  return SpreadsheetApp.openById(copy.getId());
}

// Users لا تُستعاد افتراضياً إلا بطلب صريح (include_users أو ذكرها في sheets).
function _backupRestoreSheetNames_(backupSs, requested, options) {
  const available = backupSs.getSheets().map(sheet => sheet.getName());
  const includeOptional = !!(options && options.include_users);
  const wanted = Array.isArray(requested) && requested.length
    ? [...new Set(requested.map(name => String(name)))]
    : available.filter(name => !BACKUP_EXCLUDED_SHEETS_.includes(name) &&
        (includeOptional || !BACKUP_OPTIONAL_SHEETS_.includes(name)));
  wanted.forEach(name => {
    if (BACKUP_EXCLUDED_SHEETS_.includes(name)) {
      throw _apiError('BACKUP_SHEET_EXCLUDED', 'لا يمكن استعادة الورقة: ' + name, false);
    }
    if (!available.includes(name)) {
      throw _apiError('BACKUP_SHEET_MISSING', 'الورقة غير موجودة في النسخة: ' + name, false);
    }
  });
  // كل مجموعة مترابطة تُستعاد كاملة؛ نكرر لأن الأوراق قد تنتمي لأكثر من مجموعة.
  let grew = true;
  while (grew) {
    grew = false;
    BACKUP_RESTORE_GROUPS_.forEach(group => {
      if (!group.some(name => wanted.includes(name))) return;
      group.forEach(name => {
        if (wanted.includes(name)) return;
        if (!available.includes(name)) {
          throw _apiError('BACKUP_SHEET_MISSING', 'النسخة لا تحوي ورقة مترابطة مطلوبة: ' + name, false);
        }
        wanted.push(name);
        grew = true;
      });
    });
  }
  return wanted;
}

function _backupLiveStateByKey_(sheet, width, keep) {
  const headers = sheet.getRange(1, 1, 1, width).getValues()[0].map(h => String(h).trim());
  const keyIndex = headers.indexOf(keep.key);
  const byKey = {};
  if (keyIndex < 0 || sheet.getLastRow() < 2) return byKey;
  sheet.getRange(2, 1, sheet.getLastRow() - 1, width).getValues().forEach(row => {
    byKey[String(row[keyIndex])] = row;
  });
  return byKey;
}

function _backupKeepLiveColumns_(matrix, headers, liveByKey, keep) {
  const keyIndex = headers.indexOf(keep.key);
  const columns = keep.columns.map(column => headers.indexOf(column)).filter(index => index >= 0);
  for (let r = 1; r < matrix.length; r++) {
    const live = liveByKey[String(matrix[r][keyIndex])];
    if (live) columns.forEach(index => { matrix[r][index] = live[index]; });
  }
}

// يطابق الأعمدة بالاسم؛ الأعمدة الحالية غير الموجودة في النسخة تُترك فارغة، والأعمدة المحذوفة تُذكر في المعاينة فقط.
function _backupRestoreSheets_(sourceSs, names) {
  const ss = _ss();
  const counts = {};
  names.forEach(name => {
    const src = sourceSs.getSheetByName(name);
    const dst = ss.getSheetByName(name);
    if (!src || !dst) {
      throw _apiError('BACKUP_SHEET_MISSING', 'ورقة غير موجودة في النسخة أو في الملف الحالي: ' + name, false);
    }
    const source = _backupReadGrids_(src);
    const liveWidth = dst.getLastColumn();
    if (!liveWidth) throw _apiError('BACKUP_SCHEMA_MISSING', 'رؤوس الورقة الحالية غير موجودة: ' + name, false);
    const liveHeaders = dst.getRange(1, 1, 1, liveWidth).getValues()[0].map(h => String(h).trim());
    const sourceHeaders = (source.values[0] || []).map(h => String(h).trim());
    const map = liveHeaders.map(h => sourceHeaders.indexOf(h));
    const matrix = [liveHeaders];
    for (let r = 1; r < source.values.length; r++) {
      matrix.push(map.map((si) => {
        if (si < 0) return '';
        const formula = source.formulas[r][si];
        return formula ? formula : source.values[r][si];
      }));
    }
    const keep = BACKUP_RESTORE_KEEP_LIVE_[name];
    if (keep) _backupKeepLiveColumns_(matrix, liveHeaders, _backupLiveStateByKey_(dst, liveWidth, keep), keep);
    dst.clearContents();
    const extraRows = matrix.length - dst.getMaxRows();
    if (extraRows > 0) dst.insertRowsAfter(dst.getMaxRows(), extraRows);
    for (let start = 0; start < matrix.length; start += 2000) {
      const chunk = matrix.slice(start, start + 2000);
      dst.getRange(start + 1, 1, chunk.length, liveWidth).setValues(chunk);
    }
    const expected = _backupCountRows_(source.values);
    const actual = _backupCountRows_(_backupReadGrids_(dst).values);
    if (actual !== expected) {
      throw _apiError('BACKUP_RESTORE_VERIFY_FAILED', 'عدد السجلات بعد الاستعادة لا يطابق النسخة: ' + name, false);
    }
    counts[name] = expected;
  });
  return counts;
}

function _backupRestorePreview_(body) {
  const loaded = _backupLoad_(body.backup_id);
  const copy = _backupSpreadsheetFile_(loaded.folder);
  if (!copy) throw _apiError('BACKUP_NOT_FOUND', 'النسخة الاحتياطية غير موجودة', false);
  const backupSs = SpreadsheetApp.openById(copy.getId());
  const names = _backupRestoreSheetNames_(backupSs, body.sheets, { include_users: body.include_users === true });
  const sheets = names.map(name => {
    const src = backupSs.getSheetByName(name);
    const dst = _ss().getSheetByName(name);
    const srcHeaders = _backupHeadersOf_(src);
    const dstHeaders = _backupHeadersOf_(dst);
    return {
      name: name,
      backup_rows: Number((loaded.meta.row_counts || {})[name] || 0),
      current_rows: dst ? _backupCountRows_(_backupReadGrids_(dst).values) : 0,
      columns_blank: dstHeaders.filter(h => h && !srcHeaders.includes(h)),
      columns_dropped: srcHeaders.filter(h => h && !dstHeaders.includes(h))
    };
  });
  return {
    backup: _backupPublic_(loaded.meta),
    sheets: sheets,
    excluded_sheets: BACKUP_EXCLUDED_SHEETS_
  };
}

function _backupRestore_(body, user) {
  if (String(body.confirm_text || '').trim() !== BACKUP_RESTORE_CONFIRM_) {
    throw _apiError('BACKUP_CONFIRM_REQUIRED', 'اكتب كلمة "استعادة" للتأكيد', false);
  }
  const attemptKey = _passwordChangeAttemptKey_(user.user_id);
  const passwordOk = _verifyPassword_(String(body.password || ''), user);
  _recordPasswordChangeAttempt_(attemptKey, !passwordOk);
  if (!passwordOk) throw _apiError('BACKUP_PASSWORD_INVALID', 'كلمة المرور غير صحيحة', false);

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) throw _apiError('BUSY', 'عملية نسخ أخرى قيد التنفيذ؛ حاول بعد قليل', true);
  try {
    const job = _backupRestoreJobLoad_();
    return job ? _backupRestoreResume_(job, body, user) : _backupRestoreStart_(body, user);
  } finally {
    lock.releaseLock();
  }
}

function _backupRestoreStart_(body, user) {
  const folder = _backupFolderFor_(body.backup_id);
  const backupId = folder.getId();
  const copy = _backupSpreadsheetFile_(folder);
  if (!copy) throw _apiError('BACKUP_NOT_FOUND', 'النسخة الاحتياطية غير موجودة', false);
  const verified = _backupVerifyFolder_(folder);
  if (!verified || verified.verification_status !== 'ok') {
    throw _apiError('BACKUP_CORRUPT', 'النسخة تالفة أو غير مكتملة؛ لا يمكن استعادتها', false);
  }
  const backupSs = SpreadsheetApp.openById(copy.getId());
  const names = _backupRestoreSheetNames_(backupSs, body.sheets, { include_users: body.include_users === true });

  // معرّف نسخة الأمان يُسجَّل في علامة الصيانة فور إنشاء مجلدها، قبل نسخ الملف، ليبقى متاحاً إن انقطع التنفيذ.
  _backupSetMaintenance_(true, user.user_id);
  let job = null;
  try {
    const safety = _backupCreateCopy_('safety', user.user_id, safetyId => {
      _backupSetMaintenance_(true, user.user_id, safetyId);
    });
    job = {
      backup_id: backupId,
      safety_backup_id: safety.backup_id,
      user_id: user.user_id,
      started_at: _now(),
      pending: names,
      done: [],
      counts: {}
    };
    _backupRestoreJobSave_(job);
  } catch (error) {
    _backupSetMaintenance_(false, user.user_id);
    throw error;
  }
  return _backupRestoreStep_(job, backupSs, user);
}

function _backupRestoreResume_(job, body, user) {
  if (String(body.backup_id || '') !== String(job.backup_id)) {
    throw _apiError('BACKUP_RESTORE_IN_PROGRESS', 'توجد استعادة غير مكتملة؛ أكملها قبل بدء استعادة أخرى', false);
  }
  return _backupRestoreStep_(job, _backupOpenCopy_(job.backup_id), user);
}

// كل ورقة تُكتب بعد حفظ الحالة؛ عند انتهاء الوقت تُحفظ الحالة ويُرجع has_more ليستأنف العميل.
function _backupRestoreStep_(job, backupSs, user) {
  const started = Date.now();
  while (job.pending.length && Date.now() - started < BACKUP_RESTORE_BUDGET_MS_) {
    const name = job.pending[0];
    try {
      Object.assign(job.counts, _backupRestoreSheets_(backupSs, [name]));
    } catch (error) {
      return _backupRestoreRollback_(job, name, user, error);
    }
    job.done.push(job.pending.shift());
    _backupRestoreJobSave_(job);
  }
  if (job.pending.length) {
    _backupRestoreJobSave_(job);
    return {
      success: true,
      has_more: true,
      restored_sheets: job.done.slice(),
      remaining_sheets: job.pending.slice(),
      safety_backup_id: job.safety_backup_id
    };
  }
  _backupRestoreJobClear_();
  _backupSetMaintenance_(false, user.user_id);
  _backupAudit_(job.user_id, 'BACKUP_RESTORE', job.backup_id, {
    sheets: job.done, row_counts: job.counts, safety_backup_id: job.safety_backup_id, finished_by: user.user_id
  });
  return {
    success: true,
    has_more: false,
    restored_sheets: job.done,
    row_counts: job.counts,
    safety_backup_id: job.safety_backup_id
  };
}

function _backupRestoreRollback_(job, failed, user, error) {
  const touched = job.done.concat([failed]);
  let rolledBack = true;
  try {
    _backupRestoreSheets_(_backupOpenCopy_(job.safety_backup_id), touched);
  } catch (rollbackError) {
    rolledBack = false;
    Logger.log('Backup rollback failed');
  }
  _backupRestoreJobClear_();
  _backupSetMaintenance_(false, user.user_id);
  _backupAudit_(job.user_id, 'BACKUP_RESTORE_FAILED', job.backup_id, {
    sheets: touched, rolled_back: rolledBack, safety_backup_id: job.safety_backup_id,
    code: String(error && error.code || 'BACKUP_FAILED')
  });
  if (rolledBack) {
    throw _apiError('BACKUP_RESTORE_ROLLED_BACK', 'فشلت الاستعادة وأُعيدت البيانات السابقة تلقائيًا', true);
  }
  throw _apiError('BACKUP_ROLLBACK_FAILED', 'فشلت الاستعادة وتعذر التراجع التلقائي؛ استعد نسخة الأمان يدويًا من قائمة النسخ', false);
}

function _backupSettingsUpdate_(body, user) {
  const normalized = _backupNormalizeSettings_(body);
  return _backupWithLock_(() => {
    const old = _backupSettings_();
    if (String(body.expected_version || '') !== String(old.version || '')) {
      throw _apiError('BACKUP_CONFLICT', 'تغيّرت إعدادات النسخ؛ أعد تحميلها قبل الحفظ', false);
    }
    const next = Object.assign({}, normalized, {
      version: Utilities.getUuid(),
      updated_at: _now(),
      updated_by: user.user_id
    });
    _backupApplyTrigger_(next);
    try {
      _backupSaveSetting_('backup_settings', next, user.user_id);
      _add('Audit_Log', {
        log_id: generateId('AUD', 1, true),
        user_id: user.user_id,
        action: 'BACKUP_SCHEDULE_UPDATE',
        entity: 'Backup',
        entity_id: 'backup_settings',
        details: JSON.stringify({ before: old, after: next }),
        created_at: _now()
      });
    } catch (error) {
      try { _backupSaveSetting_('backup_settings', old, user.user_id); } catch (revertError) {
        Logger.log('Backup settings revert failed');
      }
      try { _backupApplyTrigger_(old); } catch (triggerError) {
        Logger.log('Backup trigger revert failed');
      }
      throw _apiError('BACKUP_SETTINGS_SAVE_FAILED', 'تعذر حفظ إعدادات النسخ؛ لم تتغير الجدولة', true);
    }
    return { settings: next };
  });
}

function _handleBackupAction_(action, body, user) {
  _needRole(user, action === 'backup_logs' ? ['admin', 'accountant'] : ['admin']);
  return _backupWrap_(() => {
    switch (action) {
      case 'backup_create': {
        const meta = _backupRegisterCopy_(_backupCreateCopy_('manual', user.user_id), user.user_id, { type: 'manual' });
        return { backup: _backupPublic_(meta) };
      }
      case 'backup_list': {
        const backups = _backupCollect_()
          .map(entry => _backupPublic_(entry.meta))
          .sort((a, b) => String(b.created_at).localeCompare(String(a.created_at)));
        return { backups: backups, storage: _backupStorageInfo_() };
      }
      case 'backup_status':
        return {
          status: _backupStatus_(),
          storage: _backupStorageInfo_(),
          maintenance: _backupMaintenanceActive_(),
          settings: _backupSettings_()
        };
      case 'backup_logs': {
        const logs = _all('Audit_Log')
          .filter(row => String(row.action || '').indexOf('BACKUP_') === 0)
          .sort((a, b) => String(b.created_at).localeCompare(String(a.created_at)))
          .slice(0, 100)
          .map(row => ({
            log_id: String(row.log_id || ''),
            action: String(row.action || ''),
            user_id: String(row.user_id || ''),
            entity_id: String(row.entity_id || ''),
            details: _backupParseJson_(row.details) || {},
            created_at: String(row.created_at || '')
          }));
        return { logs: logs };
      }
      case 'backup_settings_get':
        return { settings: _backupSettings_() };
      case 'backup_settings_update':
        return _backupSettingsUpdate_(body, user);
      case 'backup_restore_preview':
        return _backupRestorePreview_(body);
      case 'backup_restore':
        return _backupRestore_(body, user);
      case 'backup_pin':
        return _backupWithLock_(() => {
          const loaded = _backupLoad_(body.backup_id);
          loaded.meta.pinned = body.pinned === true;
          _backupWriteMeta_(loaded.folder, loaded.meta);
          _backupAudit_(user.user_id, 'BACKUP_PIN', loaded.meta.backup_id, { pinned: loaded.meta.pinned });
          return { backup: _backupPublic_(loaded.meta) };
        });
      case 'backup_verify':
        return _backupWithLock_(() => {
          const loaded = _backupLoad_(body.backup_id);
          const meta = _backupVerifyFolder_(loaded.folder);
          _backupAudit_(user.user_id, 'BACKUP_VERIFY', meta.backup_id, { status: meta.verification_status });
          return { backup: _backupPublic_(meta) };
        });
      case 'backup_delete':
        return _backupWithLock_(() => {
          const loaded = _backupLoad_(body.backup_id);
          if (loaded.meta.pinned === true) {
            throw _apiError('BACKUP_PINNED', 'النسخة مثبّتة؛ ألغِ التثبيت أولًا ثم احذفها', false);
          }
          loaded.folder.setTrashed(true);
          _backupAudit_(user.user_id, 'BACKUP_DELETE', loaded.meta.backup_id, { type: loaded.meta.type });
          return { success: true };
        });
      default:
        throw _apiError('UNKNOWN_ACTION', 'عملية نسخ غير معروفة', false);
    }
  });
}

function _shamCashSettings_() {
  _ensureFeatureSheets_();
  const row = _all('App_Settings').find(item => String(item.key) === 'sham_cash');
  if (!row || !row.value) {
    return { enabled: false, account_name: '', identifier: '', file_id: '', image_version: '', image_updated_at: '', version: '' };
  }
  try {
    const value = JSON.parse(String(row.value));
    if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error();
    return value;
  } catch (error) {
    throw _apiError('SHAM_CASH_SETTINGS_INVALID', 'تعذر قراءة إعدادات شام كاش', false);
  }
}

function _shamCashAuthorize_(user) {
  if (!user || !user.role) {
    throw _apiError('SHAM_CASH_FORBIDDEN', 'كشف الحساب غير متاح لهذا الحساب', false);
  }
  if (_normalizeRole(user.role) === 'customer' &&
      (!user.customer_id || !_all('Customers').some(c =>
        String(c.customer_id) === String(user.customer_id)))) {
    throw _apiError('SHAM_CASH_FORBIDDEN', 'كشف الحساب غير متاح لهذا الحساب', false);
  }
}

function _handleShamCashGet_(body, user) {
  _shamCashAuthorize_(user);
  const settings = _shamCashSettings_();
  const admin = _normalizeRole(user.role) === 'admin';
  if (!admin && !settings.enabled) return { available: false };
  return {
    available: !!settings.enabled,
    settings: {
      enabled: !!settings.enabled,
      account_name: settings.account_name || '',
      identifier: settings.identifier || '',
      has_image: !!settings.file_id,
      image_version: settings.image_version || '',
      image_updated_at: settings.image_updated_at || '',
      version: settings.version || ''
    }
  };
}

function _handleShamCashImage_(body, user) {
  _shamCashAuthorize_(user);
  const settings = _shamCashSettings_();
  if ((!settings.enabled && _normalizeRole(user.role) !== 'admin') ||
      !settings.file_id || String(body.image_version || '') !== settings.image_version) {
    throw _apiError('SHAM_CASH_IMAGE_UNAVAILABLE', 'الصورة غير متاحة؛ حدّث البيانات وحاول مجددًا', false);
  }
  try {
    const file = DriveApp.getFileById(settings.file_id);
    if (file.getSharingAccess() !== DriveApp.Access.PRIVATE ||
        file.getSize() > 512 * 1024 ||
        !['image/png', 'image/jpeg'].includes(file.getMimeType())) {
      throw _apiError('SHAM_CASH_IMAGE_INVALID', 'ملف الصورة غير صالح أو غير خاص؛ راجع إعدادات Drive', false);
    }
    const blob = file.getBlob();
    return { image_base64: Utilities.base64Encode(blob.getBytes()), image_version: settings.image_version };
  } catch (error) {
    if (error.code === 'SHAM_CASH_IMAGE_INVALID') throw error;
    throw _apiError('SHAM_CASH_IMAGE_ERROR', 'تعذر تحميل الصورة من Drive؛ حاول لاحقًا', true);
  }
}

function _handleShamCashUpdate_(body, user) {
  _needRole(user, ['admin']);
  const name = String(body.account_name || '').trim();
  const identifier = String(body.identifier || '').replace(/\s/g, '');
  const enabled = body.enabled === true;
  if (name.length > 120 || (identifier && !/^[A-Za-z0-9]{32}$/.test(identifier))) {
    throw _apiError('SHAM_CASH_INVALID', 'المعرّف يجب أن يتكون من 32 حرفًا إنجليزيًا أو رقمًا، واسم الحساب لا يتجاوز 120 محرفًا', false);
  }
  const encoded = String(body.image_base64 || '');
  if (encoded.length > 700000 || (encoded && !/^[A-Za-z0-9+/]+={0,2}$/.test(encoded))) {
    throw _apiError('SHAM_CASH_IMAGE_INVALID', 'الصورة غير صالحة أو تتجاوز 512 كيلوبايت', false);
  }
  let bytes = null;
  let mime = '';
  if (encoded) {
    try { bytes = Utilities.base64Decode(encoded); } catch (error) {
      throw _apiError('SHAM_CASH_IMAGE_INVALID', 'تعذر قراءة الصورة', false);
    }
    const png = bytes.length >= 8 && [137, 80, 78, 71, 13, 10, 26, 10].every((v, i) => (bytes[i] & 255) === v);
    const jpeg = bytes.length >= 3 && (bytes[0] & 255) === 255 && (bytes[1] & 255) === 216 && (bytes[2] & 255) === 255;
    if (bytes.length > 512 * 1024 || !(png || jpeg)) {
      throw _apiError('SHAM_CASH_IMAGE_INVALID', 'استخدم صورة PNG أو JPG بحجم لا يتجاوز 512 كيلوبايت', false);
    }
    mime = png ? 'image/png' : 'image/jpeg';
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) throw _apiError('BUSY', 'الإعدادات قيد التحديث؛ حاول مجددًا', true);
  let newFile = null;
  let saved = false;
  let old = null;
  try {
    old = _shamCashSettings_();
    if (String(body.expected_version || '') !== String(old.version || '')) {
      throw _apiError('SHAM_CASH_CONFLICT', 'تغيرت الإعدادات؛ أعد تحميلها قبل الحفظ', false);
    }
    if (enabled && (!name || !identifier || (!bytes && (body.remove_image === true || !old.file_id)))) {
      throw _apiError('SHAM_CASH_INCOMPLETE', 'أدخل اسم الحساب والمعرّف وأضف صورة QR قبل التفعيل', false);
    }
    if (bytes) {
      const folderId = PropertiesService.getScriptProperties().getProperty('SHAM_CASH_FOLDER_ID');
      if (!folderId) throw _apiError('SHAM_CASH_FOLDER_MISSING', 'مجلد صور شام كاش غير مضبوط لدى مسؤول النظام', false);
      try {
        const folder = DriveApp.getFolderById(folderId);
        if (folder.getSharingAccess() !== DriveApp.Access.PRIVATE) {
          throw _apiError('SHAM_CASH_FOLDER_PUBLIC', 'مجلد صور شام كاش غير خاص؛ راجع إعدادات مشاركة Drive', false);
        }
        newFile = folder.createFile(
          Utilities.newBlob(bytes, mime, 'sham-cash-' + Utilities.getUuid() + (mime === 'image/png' ? '.png' : '.jpg'))
        );
      } catch (error) {
        if (error.code === 'SHAM_CASH_FOLDER_PUBLIC') throw error;
        throw _apiError('SHAM_CASH_DRIVE_ERROR', 'تعذر رفع الصورة إلى Drive؛ تحقق من الصلاحيات والحصة وحاول لاحقًا', true);
      }
    }
    const next = {
      enabled: enabled, account_name: name, identifier: identifier,
      file_id: newFile ? newFile.getId() : (body.remove_image === true ? '' : old.file_id || ''),
      image_version: newFile ? Utilities.getUuid() : (body.remove_image === true ? '' : old.image_version || ''),
      image_updated_at: newFile ? _now() : (body.remove_image === true ? '' : old.image_updated_at || ''),
      version: Utilities.getUuid()
    };
    const update = { key: 'sham_cash', value: JSON.stringify(next), updated_at: _now(), updated_by: user.user_id };
    if (!_updateByField('App_Settings', 'key', 'sham_cash', update)) _add('App_Settings', update);
    saved = true;
    try {
      _add('Audit_Log', {
        log_id: generateId('AUD', 1, true), user_id: user.user_id,
        action: 'UPDATE_SHAM_CASH', entity: 'App_Settings', entity_id: 'sham_cash',
        details: JSON.stringify({ before: old, after: next }), created_at: _now()
      });
    } catch (error) {
      _updateByField('App_Settings', 'key', 'sham_cash', {
        value: JSON.stringify(old), updated_at: _now(), updated_by: user.user_id
      });
      saved = false;
      throw _apiError('SHAM_CASH_AUDIT_ERROR', 'تعذر حفظ سجل التدقيق؛ لم تُحفظ الإعدادات', true);
    }
    if (old.file_id && old.file_id !== next.file_id) {
      try { DriveApp.getFileById(old.file_id).setTrashed(true); } catch (error) {
        throw _apiError('SHAM_CASH_CLEANUP_ERROR', 'حُفظت الإعدادات لكن تعذر نقل الصورة السابقة إلى السلة؛ راجع Drive', false);
      }
    }
    return { success: true };
  } catch (error) {
    if (error.code && (String(error.code).indexOf('SHAM_CASH_') === 0 || error.code === 'BUSY')) {
      throw error;
    }
    throw _apiError('SHAM_CASH_SAVE_ERROR', 'تعذر حفظ إعدادات شام كاش؛ راجع الإعدادات وDrive قبل إعادة المحاولة', true);
  } finally {
    let cleanupFailed = false;
    if (newFile && !saved) {
      try {
        if (String(_shamCashSettings_().file_id || '') !== String(newFile.getId())) {
          newFile.setTrashed(true);
        }
      } catch (error) {
        Logger.log('Sham Cash image cleanup failed');
        cleanupFailed = true;
      }
    }
    lock.releaseLock();
    if (cleanupFailed) {
      throw _apiError('SHAM_CASH_CLEANUP_ERROR', 'تعذر تنظيف الصورة المرفوعة؛ راجع مجلد Drive', false);
    }
  }
}

function _savePublicAppSettings_(settings, user, changedSections) {
  const serialized = JSON.stringify(settings);
  if (serialized.length > 18000) {
    throw _apiError('APP_SETTINGS_TOO_LARGE', 'حجم إعدادات التواصل والمحتوى كبير جدًا', false);
  }
  _ensureFeatureSheets_();
  const previous = _publicAppSettings_();
  const updates = {
    key: 'public_app_settings',
    value: serialized,
    updated_at: _now(),
    updated_by: user.user_id
  };
  if (!_updateByField('App_Settings', 'key', 'public_app_settings', updates)) {
    _add('App_Settings', updates);
  }
  try {
    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'UPDATE_PUBLIC_APP_SETTINGS',
      entity: 'App_Settings',
      entity_id: 'public_app_settings',
      details: JSON.stringify({
        sections: changedSections,
        before: previous,
        after: settings
      }),
      created_at: _now()
    });
  } catch (error) {
    const original = JSON.stringify(previous);
    _updateByField('App_Settings', 'key', 'public_app_settings', {
      value: original,
      updated_at: _now(),
      updated_by: user.user_id
    });
    throw error;
  }
  return updates.updated_at;
}

function _validatePublicAppSettings_(input, current) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) {
    throw _apiError('INVALID_APP_SETTINGS', 'بيانات الإعدادات غير صالحة', false);
  }
  const result = {
    contact_info: Object.assign({}, current.contact_info),
    legal_content: Object.assign({}, current.legal_content),
    faq: current.faq.slice()
  };
  const contactKeys = [
    'company_name', 'phone', 'whatsapp', 'facebook', 'telegram',
    'instagram', 'email', 'working_hours', 'address', 'location_name',
    'location_url', 'support_hours',
    'expected_response_time', 'extra_name', 'extra_value'
  ];
  const textLimits = {
    company_name: 120, working_hours: 200, address: 300,
    location_name: 200, location_url: 500,
    support_hours: 200, expected_response_time: 200,
    extra_name: 50, extra_value: 250
  };
  if (input.contact_info !== undefined) {
    if (!input.contact_info || typeof input.contact_info !== 'object' ||
        Array.isArray(input.contact_info)) {
      throw _apiError('INVALID_CONTACT_INFO', 'بيانات التواصل غير صالحة', false);
    }
    const contact = Object.assign({}, result.contact_info);
    Object.keys(input.contact_info).forEach(key => {
      if (contactKeys.indexOf(key) < 0) {
        throw _apiError('INVALID_CONTACT_FIELD', 'حقل تواصل غير معروف', false);
      }
      const value = String(input.contact_info[key] == null ? '' : input.contact_info[key]).trim();
      if (value.length > (textLimits[key] || 250)) {
        throw _apiError('INVALID_CONTACT_FIELD', 'تجاوز أحد حقول التواصل الحد المسموح', false);
      }
      if (['phone', 'whatsapp'].includes(key) && value &&
          !/^\+[1-9]\d{7,14}$/.test(value)) {
        throw _apiError('INVALID_PHONE', 'أدخل رقمًا دوليًا يبدأ بعلامة +', false);
      }
      if (key === 'email' && value &&
          !/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(value)) {
        throw _apiError('INVALID_EMAIL', 'أدخل بريدًا إلكترونيًا صحيحًا', false);
      }
      const socialHosts = {
        facebook: /^(?:www\.)?facebook\.com$/i,
        telegram: /^(?:www\.)?(?:t\.me|telegram\.me)$/i,
        instagram: /^(?:www\.)?instagram\.com$/i
      };
      if (['facebook', 'telegram', 'instagram'].includes(key) && value) {
        const match = value.match(/^https:\/\/([^/?#]+)(?:[/?#]|$)/i);
        const host = match ? match[1].toLowerCase().split(':')[0] : '';
        if (!match || !socialHosts[key].test(host)) {
          throw _apiError('INVALID_SOCIAL_URL', 'استخدم رابط HTTPS صحيحًا للقناة المحددة', false);
        }
      }
      if (key === 'location_url' && value) {
        const match = value.match(/^https:\/\/([^/?#]+)(?:[/?#]|$)/i);
        const host = match ? match[1].toLowerCase().split(':')[0] : '';
        const mapHosts = [
          'maps.app.goo.gl', 'maps.google.com', 'goo.gl', 'google.com',
          'www.google.com', 'maps.apple.com', 'openstreetmap.org',
          'www.openstreetmap.org'
        ];
        const path = value.slice(match ? match[0].length : 0).split(/[?#]/)[0];
        if (!match || mapHosts.indexOf(host) < 0 ||
            (host === 'goo.gl' && !path.toLowerCase().startsWith('/maps'))) {
          throw _apiError('INVALID_LOCATION_URL', 'أدخل رابط خرائط HTTPS صالحًا', false);
        }
      }
      if (key === 'extra_value' && /^https?:\/\//i.test(value) &&
          !/^https:\/\/[^/?#]+(?:[/?#]|$)/i.test(value)) {
        throw _apiError('INVALID_EXTRA_URL', 'يجب أن يبدأ الرابط الإضافي الآمن بـ HTTPS', false);
      }
      contact[key] = value;
    });
    result.contact_info = contact;
  }
  if (input.legal_content !== undefined) {
    if (!input.legal_content || typeof input.legal_content !== 'object' ||
        Array.isArray(input.legal_content)) {
      throw _apiError('INVALID_LEGAL_CONTENT', 'المحتوى القانوني غير صالح', false);
    }
    const legal = Object.assign({}, result.legal_content);
    ['terms', 'privacy_policy'].forEach(key => {
      if (input.legal_content[key] !== undefined) {
        const value = String(input.legal_content[key] || '').trim();
        if (value.length > 8000) {
          throw _apiError('INVALID_LEGAL_CONTENT', 'يجب ألا يتجاوز كل نص 8000 محرف', false);
        }
        legal[key] = value;
      }
    });
    result.legal_content = legal;
  }
  if (input.faq !== undefined) {
    if (!Array.isArray(input.faq) || input.faq.length > 50) {
      throw _apiError('INVALID_FAQ', 'الأسئلة الشائعة غير صالحة أو تجاوزت الحد', false);
    }
    result.faq = input.faq.map(item => {
      if (!item || typeof item !== 'object') {
        throw _apiError('INVALID_FAQ', 'تحقق من صيغة الأسئلة والأجوبة', false);
      }
      const question = String(item.question || '').trim();
      const answer = String(item.answer || '').trim();
      if (!question || !answer || question.length > 250 || answer.length > 1500) {
        throw _apiError('INVALID_FAQ', 'يجب أن يكون السؤال والجواب مكتملين وبحجم مناسب', false);
      }
      return { question: question, answer: answer };
    });
  }
  return result;
}

function _handleContactInfoGet_(body, user) {
  const settings = _publicAppSettings_();
  return {
    contact_info: settings.contact_info,
    legal_content: settings.legal_content,
    faq: settings.faq,
    last_updated: settings.last_updated
  };
}

function _handleContactInfoUpdate_(body, user) {
  _needRole(user, ['admin']);
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) {
    throw _apiError('BUSY', 'إعدادات التطبيق قيد التحديث، حاول مجددًا', true);
  }
  try {
    const current = _publicAppSettings_();
    if (Object.prototype.hasOwnProperty.call(body, 'expected_last_updated') &&
        String(body.expected_last_updated || '') !== String(current.last_updated || '')) {
      throw _apiError(
        'APP_SETTINGS_CONFLICT',
        'تغيرت الإعدادات؛ أعد تحميلها قبل الحفظ',
        false
      );
    }
    const next = _validatePublicAppSettings_(body.settings, current);
    const changedSections = ['contact_info', 'legal_content', 'faq'].filter(key =>
      JSON.stringify(current[key]) !== JSON.stringify(next[key])
    );
    const lastUpdated = changedSections.length
      ? _savePublicAppSettings_(next, user, changedSections)
      : current.last_updated;
    return { success: true, settings: next, last_updated: lastUpdated };
  } finally {
    lock.releaseLock();
  }
}

function _handleSupportFaqList_(body, user) {
  return { faq: _publicAppSettings_().faq };
}

function _handleSupportFaqUpdate_(body, user) {
  _needRole(user, ['admin']);
  return _handleContactInfoUpdate_({
    settings: { faq: body.faq }
  }, user);
}

function _assertImageAttachment_(attachment) {
  if (attachment.length > 40000 || !/^[A-Za-z0-9+/]+={0,2}$/.test(attachment)) {
    throw _apiError('INVALID_ATTACHMENT', 'تعذر إرفاق الصورة؛ الحد الأقصى 30 كيلوبايت', false);
  }
  let bytes;
  try {
    bytes = Utilities.base64Decode(attachment);
  } catch (error) {
    throw _apiError('INVALID_ATTACHMENT', 'صيغة الصورة المرفقة غير صالحة', false);
  }
  const isJpeg = bytes.length >= 3 && (bytes[0] & 255) === 255 &&
    (bytes[1] & 255) === 216 && (bytes[2] & 255) === 255;
  const isPng = bytes.length >= 8 &&
    [137, 80, 78, 71, 13, 10, 26, 10].every((value, index) =>
      (bytes[index] & 255) === value
    );
  const isWebp = bytes.length >= 12 &&
    String.fromCharCode.apply(null, bytes.slice(0, 4)) === 'RIFF' &&
    String.fromCharCode.apply(null, bytes.slice(8, 12)) === 'WEBP';
  if (bytes.length > 30000 || !(isJpeg || isPng || isWebp)) {
    throw _apiError('INVALID_ATTACHMENT', 'يُقبل ملف صورة فقط وبحجم لا يتجاوز 30 كيلوبايت', false);
  }
}

function _handleSupportTicketCreate_(body, user) {
  _ensureFeatureSheets_();
  const description = String(body.description || '').trim();
  const type = String(body.type || '').trim();
  const requestId = String(body.client_request_id || '').trim() || Utilities.getUuid();
  const allowedTypes = ['bug', 'account', 'order', 'payment', 'suggestion', 'other'];
  if (allowedTypes.indexOf(type) < 0 || !description || description.length > 3000) {
    throw _apiError('INVALID_TICKET', 'حدد نوع البلاغ واكتب وصفًا لا يتجاوز 3000 محرف', false);
  }
  if (requestId.length < 12 || requestId.length > 100) {
    throw _apiError('INVALID_TICKET_REQUEST_ID', 'معرف إرسال البلاغ غير صالح', false);
  }
  const attachment = String(body.attachment_base64 || '');
  if (attachment) _assertImageAttachment_(attachment);
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) {
    throw _apiError('BUSY', 'تعذر تسجيل البلاغ الآن؛ يرجى إعادة المحاولة', true);
  }
  try {
    const cache = CacheService.getScriptCache();
    const rateKey = 'support-ticket:' + _digest(String(user.user_id)).slice(0, 32);
    const prior = _all('Support_Tickets').find(ticket =>
      String(ticket.client_request_id || '') === requestId
    );
    if (prior) {
      if (String(prior.user_id) !== String(user.user_id) ||
          String(prior.type) !== type ||
          String(prior.description) !== _sheetLiteralText_(description)) {
        throw _apiError('IDEMPOTENCY_KEY_CONFLICT', 'معرف الإرسال مستخدم لبلاغ آخر', false);
      }
      return { success: true, ticket_id: prior.ticket_id, status: prior.status, duplicate: true };
    }
    const count = Number(cache.get(rateKey) || 0);
    if (count >= 3) {
      throw _apiError('TICKET_RATE_LIMITED', 'تم إرسال بلاغات مؤخرًا. يرجى الانتظار قليلًا', false);
    }
    const ticketId = generateId('TKT', 1, true);
    let diagnostics = '';
    if (body.attach_diagnostics === true && body.diagnostics &&
        typeof body.diagnostics === 'object' &&
        !Array.isArray(body.diagnostics)) {
      const diagnosticRecord = {
        app_version: String(body.diagnostics.app_version || '').slice(0, 40),
        build_number: String(body.diagnostics.build_number || '').slice(0, 40),
        device: String(body.diagnostics.device || '').slice(0, 200),
        user_id: String(user.user_id || '').slice(0, 100)
      };
      const operation = body.diagnostics.operation_context;
      const allowedDocumentTypes = [
        'order', 'sales_invoice', 'inventory_receipt', 'product',
      ];
      if (operation && typeof operation === 'object' &&
          !Array.isArray(operation) &&
          allowedDocumentTypes.indexOf(String(operation.document_type || '')) >= 0) {
        diagnosticRecord.operation_context = {
          document_type: String(operation.document_type),
          document_id: String(operation.document_id || '').replace(/[\u0000-\u001f\u007f]/g, '').slice(0, 100),
          error_code: String(operation.error_code || '').replace(/[\u0000-\u001f\u007f]/g, '').slice(0, 100),
          request_id: String(operation.request_id || '').replace(/[\u0000-\u001f\u007f]/g, '').slice(0, 100),
        };
      }
      diagnostics = JSON.stringify(diagnosticRecord);
    }
    _add('Support_Tickets', {
      ticket_id: ticketId,
      user_id: user.user_id,
      username: user.username,
      created_at: _now(),
      type: type,
      description: _sheetLiteralText_(description),
      diagnostics_json: diagnostics,
      attachment_base64: attachment,
      status: 'open',
      response: '',
      updated_at: _now(),
      updated_by: user.user_id,
      client_request_id: requestId
    });
    cache.put(rateKey, String(count + 1), 600);
    return { success: true, ticket_id: ticketId, status: 'open' };
  } finally {
    lock.releaseLock();
  }
}

function _handleSupportTicketList_(body, user) {
  _ensureFeatureSheets_();
  const rows = _all('Support_Tickets').filter(item =>
    String(item.user_id) === String(user.user_id)
  );
  return {
    tickets: rows.slice(-100).reverse().map(item => {
      const ticket = Object.assign({}, item);
      delete ticket.attachment_base64;
      delete ticket.diagnostics_json;
      return ticket;
    })
  };
}

function _handleSupportTicketAdminList_(body, user) {
  _needRole(user, ['admin']);
  _ensureFeatureSheets_();
  return {
    tickets: _all('Support_Tickets').slice(-200).reverse().map(item => {
      const ticket = Object.assign({}, item);
      ticket.has_attachment = String(item.attachment_base64 || '') !== '';
      delete ticket.attachment_base64;
      return ticket;
    })
  };
}

function _handleSupportTicketAttachment_(body, user) {
  _needRole(user, ['admin']);
  _ensureFeatureSheets_();
  const ticketId = String(body.ticket_id || '').trim();
  if (!ticketId) {
    throw _apiError('INVALID_TICKET', 'معرّف البلاغ مطلوب', false);
  }
  const ticket = _all('Support_Tickets').find(item =>
    String(item.ticket_id) === ticketId
  );
  if (!ticket) {
    throw _apiError('NOT_FOUND', 'البلاغ غير موجود', false);
  }
  return {
    ticket_id: ticketId,
    attachment_base64: String(ticket.attachment_base64 || '')
  };
}

function _handleSupportTicketUpdate_(body, user) {
  _needRole(user, ['admin']);
  const ticketId = String(body.ticket_id || '').trim();
  const status = String(body.status || '').trim();
  const response = String(body.response || '').trim();
  const expectedUpdatedAt = String(body.expected_updated_at || '').trim();
  if (!ticketId || !['open', 'in_progress', 'resolved'].includes(status) ||
      response.length > 2000 || !expectedUpdatedAt) {
    throw _apiError('INVALID_TICKET_UPDATE', 'حالة البلاغ أو الرد غير صالح', false);
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) {
    throw _apiError('BUSY', 'تعذر تحديث البلاغ الآن؛ يرجى إعادة المحاولة', true);
  }
  try {
    const ticket = _all('Support_Tickets').find(item =>
      String(item.ticket_id) === ticketId
    );
    if (!ticket) {
      throw _apiError('TICKET_NOT_FOUND', 'لم يتم العثور على البلاغ', false);
    }
    if (String(ticket.updated_at || '').trim() !== expectedUpdatedAt) {
      throw _apiError(
        'TICKET_CONFLICT',
        'تغير البلاغ على الخادم؛ أعد تحميله وراجع التعديلات قبل الحفظ',
        false
      );
    }
    const updates = {
      status: status,
      response: _sheetLiteralText_(response),
      updated_at: _now(),
      updated_by: user.user_id
    };
    if (!_updateByField('Support_Tickets', 'ticket_id', ticketId, updates)) {
      throw new Error('فشل تحديث البلاغ');
    }
    _add('Audit_Log', {
      log_id: generateId('AUD'),
      user_id: user.user_id,
      action: 'UPDATE_SUPPORT_TICKET',
      entity: 'Support_Tickets',
      entity_id: ticketId,
      details: JSON.stringify({
        before_status: ticket.status,
        status: status,
        response: response
      }),
      created_at: _now()
    });
    return { success: true };
  } finally {
    lock.releaseLock();
  }
}

const _CUSTOMER_TYPES_ = ['زبون جملة', 'زبون نصف جملة', 'زبون مفرق', 'زبون موزع'];
const _MANAGED_ROLES_ = ['admin', 'manager', 'accountant', 'warehouse', 'salesperson', 'customer'];

function _managedUserView_(user) {
  return {
    user_id: user.user_id,
    username: user.username,
    full_name: user.full_name,
    phone: user.phone || '',
    city: user.city || '',
    address: user.address || '',
    email: user.email || '',
    role: _normalizeRole(user.role) || String(user.role || '').trim(),
    customer_id: user.customer_id || '',
    customer_type: user.customer_type || '',
    internal_notes: user.internal_notes || '',
    status: _isActiveStatus_(user.status) ? 'active' : 'inactive',
    must_change_password: _isTrue_(user.must_change_password),
    sales_stock_id: user.sales_stock_id || '',
    cash_box_id: user.cash_box_id || '',
    can_view_wholesale_price: _isTrue_(user.can_view_wholesale_price),
    wholesale_price_permission_updated_by:
      user.wholesale_price_permission_updated_by || '',
    wholesale_price_permission_updated_at:
      user.wholesale_price_permission_updated_at || '',
    created_at: user.created_at || '',
    updated_at: user.updated_at || '',
    updated_by: user.updated_by || '',
  };
}

function _managedUserSnapshot_(user) {
  const view = _managedUserView_(user);
  delete view.internal_notes;
  return view;
}

function _assertUniqueUsername_(username, exceptUserId) {
  const normalized = String(username || '').trim().toLowerCase();
  if (!/^[a-z0-9._-]{3,32}$/.test(normalized)) {
    throw _apiError(
      'INVALID_USERNAME',
      'اسم الدخول يجب أن يتكون من 3 إلى 32 حرفًا إنجليزيًا أو رقمًا أو . _ -',
      false
    );
  }
  const duplicate = _all('Users').some(u =>
    String(u.username || '').trim().toLowerCase() === normalized &&
    String(u.user_id) !== String(exceptUserId || '')
  );
  if (duplicate) throw _apiError('USERNAME_EXISTS', 'اسم الدخول مستخدم مسبقًا', false);
  return normalized;
}

function _validateManagedUser_(body, existing) {
  const fullName = String(body.full_name ?? (existing ? existing.full_name : '') ?? '').trim();
  if (!fullName) throw _apiError('INVALID_USER', 'الاسم الكامل مطلوب', false);
  const role = _normalizeRole(body.role ?? (existing ? existing.role : undefined));
  if (!_MANAGED_ROLES_.includes(role)) {
    throw _apiError('INVALID_ROLE', 'الدور المحدد غير صالح', false);
  }
  const customerType = String(body.customer_type ?? (existing ? existing.customer_type : '') ?? '').trim();
  const legacyUnclassifiedCustomer = !!existing &&
    _normalizeRole(existing.role) === 'customer' &&
    !String(existing.customer_type || '').trim() &&
    !String(body.customer_type || '').trim();
  if (role === 'customer' &&
      !_CUSTOMER_TYPES_.includes(customerType) &&
      !legacyUnclassifiedCustomer) {
    throw _apiError('CUSTOMER_TYPE_REQUIRED', 'نوع الزبون مطلوب وصالح للحسابات الجديدة', false);
  }
  const phone = String(body.phone ?? (existing ? existing.phone : '') ?? '').trim();
  const email = String(body.email ?? (existing ? existing.email : '') ?? '').trim();
  if (phone.length > 32 || (email && !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email))) {
    throw _apiError('INVALID_CONTACT', 'رقم الهاتف أو البريد الإلكتروني غير صالح', false);
  }
  return { full_name: fullName, role, customer_type: role === 'customer' ? customerType : '' };
}

function _assertAdminRemains_(target, nextRole, nextStatus) {
  const wasActiveAdmin = _normalizeRole(target.role) === 'admin' &&
    _isActiveStatus_(target.status);
  const remainsActiveAdmin = nextRole === 'admin' && nextStatus === 'active';
  if (!wasActiveAdmin || remainsActiveAdmin) return;
  const activeAdmins = _all('Users').filter(u =>
    _normalizeRole(u.role) === 'admin' &&
    _isActiveStatus_(u.status)
  ).length;
  if (activeAdmins <= 1) {
    throw _apiError('LAST_ACTIVE_ADMIN', 'لا يمكن تعطيل أو تغيير دور آخر مدير مفعل', false);
  }
}

function _managedUserAudit_(user, action, targetId, before, after, details) {
  _add('Audit_Log', {
    log_id: generateId('AUD', 1, true),
    user_id: user.user_id,
    action: action,
    entity: 'Users',
    entity_id: targetId,
    details: JSON.stringify({ message: details, before: before, after: after }),
    created_at: _now(),
  });
}

function _handleListUsers(body, user) {
  _needRole(user, ['admin', 'accountant']);
  const query = String(body.query || '').trim().toLowerCase();
  const roleFilter = String(body.role || '').trim();
  const statusFilter = String(body.status || '').trim().toLowerCase();
  const users = _all('Users')
    .map(_managedUserView_)
    .filter(u =>
      (!query || [u.full_name, u.username, u.phone, u.city, u.customer_type]
        .join(' ').toLowerCase().includes(query)) &&
      (!roleFilter || roleFilter === 'all' || u.role === _normalizeRole(roleFilter)) &&
      (!statusFilter || statusFilter === 'all' || u.status === statusFilter)
    );
  return { users: users };
}

const _MANAGED_USER_DELEGABLE_ROLES_ = ['warehouse', 'salesperson', 'customer'];
const _TEMP_PASSWORD_ALPHABET_ = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const _TEMP_PASSWORD_LENGTH_ = 8;

function _assertManagedUserRolePermission_(actor, target, nextRole) {
  if (_normalizeRole(actor && actor.role) === 'admin') return;
  const targetRole = target ? _normalizeRole(target.role) : '';
  if (
    (target && !_MANAGED_USER_DELEGABLE_ROLES_.includes(targetRole)) ||
    !_MANAGED_USER_DELEGABLE_ROLES_.includes(nextRole)
  ) {
    throw _apiError(
      'ROLE_ASSIGNMENT_FORBIDDEN',
      'يقتصر إدارة حسابات المدير العام والمدراء والمحاسبين على المدير العام',
      false
    );
  }
}

// Each UUID carries 122 random bits; hashing the concatenation yields
// uniform bytes, and 256 is a multiple of the alphabet length so bytes map without bias.
function _generateTemporaryPassword_() {
  const seed = Utilities.getUuid() + Utilities.getUuid();
  const bytes = Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, seed);
  return bytes.slice(0, _TEMP_PASSWORD_LENGTH_)
    .map(b => _TEMP_PASSWORD_ALPHABET_[(b & 255) % _TEMP_PASSWORD_ALPHABET_.length])
    .join('');
}

function _ensureManagedUserCreateColumns_() {
  const sheet = _ss().getSheetByName('Users');
  if (!sheet) throw new Error('Users sheet is missing');
  const lastCol = Math.max(sheet.getLastColumn(), 1);
  const headers = sheet.getRange(1, 1, 1, lastCol).getValues()[0]
    .map(header => String(header).trim());
  ['creation_request_id', 'creation_payload_hash'].forEach(column => {
    if (headers.indexOf(column) >= 0) return;
    sheet.getRange(1, sheet.getLastColumn() + 1).setValue(column);
  });
}

function _managedUserCreateFingerprint_(
  body, validated, normalizedUsername, actorUserId
) {
  const status = body.status === 'inactive' || body.is_active === false ||
    String(body.is_active || '') === '0' ? 'inactive' : 'active';
  return _digest(JSON.stringify({
    created_by: String(actorUserId || ''),
    username: normalizedUsername,
    full_name: validated.full_name,
    phone: String(body.phone || '').trim(),
    city: String(body.city || '').trim(),
    address: String(body.address || '').trim(),
    email: String(body.email || '').trim(),
    internal_notes: String(body.internal_notes || '').trim(),
    role: validated.role,
    customer_type: validated.customer_type,
    status: status,
    can_view_wholesale_price: _isTrue_(body.can_view_wholesale_price),
    cash_box_id: validated.role === 'salesperson'
      ? String(body.cash_box_id || '').trim() : '',
  }));
}

function _handleCreateManagedUser(body, user) {
  _needRole(user, ['admin', 'accountant']);
  if (body.can_view_wholesale_price !== undefined) {
    _needRole(user, ['admin']);
    _requireColumns_('Users', [
      'can_view_wholesale_price',
      'wholesale_price_permission_updated_by',
      'wholesale_price_permission_updated_at'
    ]);
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) throw _apiError('BUSY', 'تعذر قفل إدارة الحسابات، حاول مجددًا', true);
  let createdCustomerId = '';
  let createdUserId = '';
  try {
    const requestId = String(body.client_request_id || '').trim();
    if (requestId && (requestId.length < 12 || requestId.length > 100)) {
      throw _apiError('INVALID_REQUEST_ID', 'معرف إنشاء الحساب غير صالح', false);
    }
    if (requestId) {
      _ensureManagedUserCreateColumns_();
      _requireColumns_('Users', ['creation_request_id', 'creation_payload_hash']);
      const validated = _validateManagedUser_(body);
      const normalizedUsername = String(body.username || '').trim().toLowerCase();
      const payloadHash = _managedUserCreateFingerprint_(
        body, validated, normalizedUsername, user.user_id
      );
      const previous = _all('Users').find(account =>
        String(account.creation_request_id || '') === requestId
      );
      if (previous) {
        if (String(previous.creation_payload_hash || '') !== payloadHash) {
          throw _apiError(
            'IDEMPOTENCY_KEY_CONFLICT',
            'معرف إنشاء الحساب مستخدم لبيانات مختلفة',
            false
          );
        }
        return {
          success: true,
          user: _managedUserView_(previous),
          duplicate: true,
        };
      }
      body = Object.assign({}, body, {
        creation_request_id: requestId,
        creation_payload_hash: payloadHash,
      });
    }
    const validated = _validateManagedUser_(body);
    _assertManagedUserRolePermission_(user, null, validated.role);
    const username = _assertUniqueUsername_(body.username);
    const userId = generateId('USR', 1, true);
    const customerId = validated.role === 'customer'
      ? generateId('CUS', 1, true)
      : '';
    const temporaryPassword = _generateTemporaryPassword_();
    const salt = Utilities.getUuid();
    const status = body.status === 'inactive' || body.is_active === false ||
      String(body.is_active || '') === '0' ? 'inactive' : 'active';
    const now = _now();
    const cashBoxId = validated.role === 'salesperson'
      ? String(body.cash_box_id || '').trim() || ('sales_' + userId)
      : '';
    const record = {
      user_id: userId,
      username: username,
      password_hash: _passwordHash_(temporaryPassword, salt),
      salt: salt,
      full_name: validated.full_name,
      phone: String(body.phone || '').trim(),
      role: validated.role,
      customer_id: customerId,
      status: status,
      must_change_password: true,
      created_at: now,
      last_login: '',
      city: String(body.city || '').trim(),
      address: String(body.address || '').trim(),
      email: String(body.email || '').trim(),
      customer_type: validated.customer_type,
      internal_notes: String(body.internal_notes || '').trim(),
      sales_stock_id: '',
      cash_box_id: cashBoxId,
      can_view_wholesale_price:
        body.can_view_wholesale_price === true ||
        body.can_view_wholesale_price === 1 ||
        body.can_view_wholesale_price === '1' ||
        body.can_view_wholesale_price === 'true',
      wholesale_price_permission_updated_by:
        body.can_view_wholesale_price === true ||
            body.can_view_wholesale_price === 1 ||
            body.can_view_wholesale_price === '1' ||
            body.can_view_wholesale_price === 'true'
          ? user.user_id
          : '',
      wholesale_price_permission_updated_at:
        body.can_view_wholesale_price === true ||
            body.can_view_wholesale_price === 1 ||
            body.can_view_wholesale_price === '1' ||
            body.can_view_wholesale_price === 'true'
          ? now
          : '',
      updated_at: now,
      updated_by: user.user_id,
      creation_request_id: String(body.creation_request_id || ''),
      creation_payload_hash: String(body.creation_payload_hash || ''),
    };
    if (customerId) {
      createdCustomerId = customerId;
      _add('Customers', {
        customer_id: customerId,
        full_name: record.full_name,
        phone: record.phone,
        address: record.address,
        province: record.city,
        status: status,
        created_at: now,
        is_system_record: false,
      });
    }
    createdUserId = userId;
    _add('Users', record);
    _managedUserAudit_(user, 'CREATE_USER', userId, null, _managedUserSnapshot_(record), 'إنشاء حساب');
    return {
      success: true,
      user: _managedUserView_(record),
      temporary_password: temporaryPassword,
    };
  } catch (error) {
    if (createdUserId) _deleteRowsByField_('Users', 'user_id', createdUserId);
    if (createdCustomerId) _deleteRowsByField_('Customers', 'customer_id', createdCustomerId);
    throw error;
  } finally {
    lock.releaseLock();
  }
}

function _handleUpdateManagedUser(body, user) {
  _needRole(user, ['admin', 'accountant']);
  if (body.can_view_wholesale_price !== undefined) {
    _needRole(user, ['admin']);
    _requireColumns_('Users', [
      'can_view_wholesale_price',
      'wholesale_price_permission_updated_by',
      'wholesale_price_permission_updated_at'
    ]);
    if (![true, false, 1, 0, '1', '0', 'true', 'false']
      .includes(body.can_view_wholesale_price)) {
      throw _apiError('INVALID_PERMISSION', 'قيمة صلاحية سعر الجملة غير صالحة', false);
    }
  }
  const targetId = String(body.user_id || '').trim();
  if (!targetId) throw _apiError('USER_ID_REQUIRED', 'معرف الحساب مطلوب', false);
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) throw _apiError('BUSY', 'تعذر قفل إدارة الحسابات، حاول مجددًا', true);
  try {
    const target = _all('Users').find(u => String(u.user_id) === targetId);
    if (!target) throw _apiError('USER_NOT_FOUND', 'الحساب غير موجود', false);
    _assertManagedUserRolePermission_(user, target, _normalizeRole(target.role));
    const validated = _validateManagedUser_(body, target);
    _assertManagedUserRolePermission_(user, target, validated.role);
    const username = _assertUniqueUsername_(body.username ?? target.username, targetId);
    const status = body.status === undefined && body.is_active === undefined
      ? (_isActiveStatus_(target.status) ? 'active' : 'inactive')
      : (body.status === 'active' || body.is_active === true ||
          String(body.is_active || '') === '1' ? 'active' : 'inactive');
    if (targetId === String(user.user_id) &&
        (status !== (_isActiveStatus_(target.status) ? 'active' : 'inactive') ||
         validated.role !== _normalizeRole(target.role))) {
      throw _apiError(
        'SELF_ROLE_OR_STATUS_CHANGE',
        'لا يمكن تغيير دور حسابك أو حالته من هذه الجلسة',
        false
      );
    }
    _assertAdminRemains_(target, validated.role, status);
    const before = _managedUserSnapshot_(target);
    const now = _now();
    const updates = {
      username: username,
      full_name: validated.full_name,
      phone: String(body.phone ?? target.phone ?? '').trim(),
      role: validated.role,
      status: status,
      city: String(body.city ?? target.city ?? '').trim(),
      address: String(body.address ?? target.address ?? '').trim(),
      email: String(body.email ?? target.email ?? '').trim(),
      customer_type: validated.customer_type,
      internal_notes: String(body.internal_notes ?? target.internal_notes ?? '').trim(),
      updated_at: now,
      updated_by: user.user_id,
    };
    if (body.can_view_wholesale_price !== undefined) {
      const enabled = body.can_view_wholesale_price === true ||
        body.can_view_wholesale_price === 1 ||
        body.can_view_wholesale_price === '1' ||
        body.can_view_wholesale_price === 'true';
      updates.can_view_wholesale_price = enabled;
      if (enabled !== _isTrue_(target.can_view_wholesale_price)) {
        updates.wholesale_price_permission_updated_by = user.user_id;
        updates.wholesale_price_permission_updated_at = now;
      }
    }
    if (validated.role === 'salesperson') {
      updates.cash_box_id = String(body.cash_box_id ?? target.cash_box_id ?? '').trim() ||
        ('sales_' + target.user_id);
    }
    const customer = target.customer_id
      ? _all('Customers').find(row => String(row.customer_id) === String(target.customer_id))
      : null;
    let userUpdated = false;
    let customerUpdated = false;
    try {
      userUpdated = _updateByField('Users', 'user_id', targetId, updates);
      if (!userUpdated) throw new Error('فشل تحديث سجل الحساب');
      const updated = Object.assign({}, target, updates);
      if (target.customer_id && customer) {
        customerUpdated = _updateByField('Customers', 'customer_id', target.customer_id, {
          full_name: updates.full_name,
          phone: updates.phone,
          address: updates.address,
          province: updates.city,
          status: status,
        });
        if (!customerUpdated) throw new Error('فشل تحديث سجل الزبون المرتبط');
      }
      if (String(target.role) !== String(validated.role) ||
          (_isActiveStatus_(target.status) ? 'active' : 'inactive') !== status) {
        _removeSessionsForUser_(targetId);
        if (typeof _deactivateAllUserDevices_ === 'function') {
          _deactivateAllUserDevices_(targetId);
        }
      }
      _managedUserAudit_(user, 'UPDATE_USER', targetId, before, _managedUserSnapshot_(updated), 'تعديل بيانات الحساب');
      return { success: true, user: _managedUserView_(updated) };
    } catch (error) {
      const rollbackErrors = [];
      if (userUpdated) {
        try {
          const restore = {};
          Object.keys(updates).forEach(key => {
            if (Object.prototype.hasOwnProperty.call(target, key)) {
              restore[key] = target[key];
            } else {
              restore[key] = '';
            }
          });
          _updateByField('Users', 'user_id', targetId, restore);
        } catch (rollbackError) {
          rollbackErrors.push(String(rollbackError));
        }
      }
      if (customerUpdated && customer) {
        try {
          _updateByField('Customers', 'customer_id', target.customer_id, {
            full_name: customer.full_name,
            phone: customer.phone,
            address: customer.address,
            province: customer.province,
            status: customer.status,
          });
        } catch (rollbackError) {
          rollbackErrors.push(String(rollbackError));
        }
      }
      if (rollbackErrors.length) {
        throw _apiError(
          'ACCOUNT_UPDATE_ROLLBACK_FAILED',
          'فشل تحديث الحساب وتعذر إكمال التراجع. تحقق من سجل العمليات',
          false
        );
      }
      throw error;
    }
  } finally {
    lock.releaseLock();
  }
}

function _handleSetUserStatus(body, user) {
  const updateBody = {
    user_id: body.user_id,
    status: body.status === 'active' || body.is_active === true ||
      String(body.is_active || '') === '1' ? 'active' : 'inactive',
  };
  return _handleUpdateManagedUser(updateBody, user);
}

function _handleResetManagedPassword(body, user) {
  _needRole(user, ['admin', 'accountant']);
  const targetId = String(body.user_id || '').trim();
  if (!targetId) throw _apiError('USER_ID_REQUIRED', 'معرف الحساب مطلوب', false);
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) throw _apiError('BUSY', 'تعذر قفل إدارة الحسابات، حاول مجددًا', true);
  try {
    const target = _all('Users').find(u => String(u.user_id) === targetId);
    if (!target) throw _apiError('USER_NOT_FOUND', 'الحساب غير موجود', false);
    _assertManagedUserRolePermission_(user, target, _normalizeRole(target.role));
    const temporaryPassword = _generateTemporaryPassword_();
    const salt = Utilities.getUuid();
    const updates = {
      password_hash: _passwordHash_(temporaryPassword, salt),
      salt: salt,
      must_change_password: true,
      updated_at: _now(),
      updated_by: user.user_id,
    };
    const updated = _updateByField('Users', 'user_id', targetId, updates);
    if (!updated) throw new Error('فشل إعادة تعيين كلمة المرور');
    try {
      _managedUserAudit_(
        user,
        'RESET_USER_PASSWORD',
        targetId,
        _managedUserSnapshot_(target),
        Object.assign({}, _managedUserSnapshot_(target), { must_change_password: true }),
        'إعادة تعيين كلمة المرور وإبطال الجلسات'
      );
    } catch (error) {
      const restore = {};
      ['password_hash', 'salt', 'must_change_password', 'updated_at', 'updated_by']
        .forEach(key => { restore[key] = target[key] || ''; });
      _updateByField('Users', 'user_id', targetId, restore);
      throw error;
    }
    _removeSessionsForUser_(targetId);
    if (typeof _deactivateAllUserDevices_ === 'function') {
      _deactivateAllUserDevices_(targetId);
    }
    return {
      success: true,
      must_change_password: true,
      temporary_password: temporaryPassword,
    };
  } finally {
    lock.releaseLock();
  }
}

// ============================================================
// 6. المنتجات (Products)
// ============================================================
// Offers are separate from product prices and share the order-creation script lock.
function _offerError_(code, message) {
  throw _apiError(code, message, false);
}

function _offerBoolean_(value) {
  if (value === true || value === 1 || value === '1') return true;
  if (value === false || value === 0 || value === '0') return false;
  if (typeof value === 'string') {
    const text = value.trim().toLowerCase();
    if (text === 'true' || text === 'yes') return true;
    if (text === 'false' || text === 'no') return false;
  }
  _offerError_('INVALID_OFFER', 'قيمة منطقية غير صالحة');
}

function _offerTime_(value) {
  if (value instanceof Date) {
    if (Number.isFinite(value.getTime())) return value.toISOString();
    _offerError_('INVALID_OFFER', 'تاريخ العرض غير صالح');
  }
  if (typeof value !== 'string') _offerError_('INVALID_OFFER', 'التاريخ يتطلب توقيت UTC أو إزاحة');
  const m = value.match(/^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,3}))?(Z|[+-]\d{2}:\d{2})$/);
  if (!m) _offerError_('INVALID_OFFER', 'التاريخ يتطلب توقيت UTC أو إزاحة');
  const year = Number(m[1]), month = Number(m[2]), day = Number(m[3]);
  const hour = Number(m[4]), minute = Number(m[5]), second = Number(m[6]);
  const calendar = new Date(0);
  calendar.setUTCFullYear(year, month - 1, day);
  calendar.setUTCHours(hour, minute, second, 0);
  if (month < 1 || month > 12 || day < 1 || hour > 23 || minute > 59 || second > 59 ||
      calendar.getUTCFullYear() !== year || calendar.getUTCMonth() !== month - 1 || calendar.getUTCDate() !== day) {
    _offerError_('INVALID_OFFER', 'تاريخ العرض غير صالح');
  }
  if (m[8] !== 'Z') {
    const offsetHour = Number(m[8].slice(1, 3)), offsetMinute = Number(m[8].slice(4, 6));
    if (offsetHour > 14 || offsetMinute > 59 || (offsetHour === 14 && offsetMinute !== 0)) {
      _offerError_('INVALID_OFFER', 'إزاحة التوقيت غير صالحة');
    }
  }
  const ms = Date.parse(value);
  if (!Number.isFinite(ms)) _offerError_('INVALID_OFFER', 'تاريخ العرض غير صالح');
  return new Date(ms).toISOString();
}

function _offerStatus_(offer, now) {
  if (offer.archived_at) return 'archived';
  if (!_offerBoolean_(offer.enabled)) return 'disabled';
  const start = Date.parse(_offerTime_(offer.starts_at));
  const end = Date.parse(_offerTime_(offer.ends_at));
  if (now < start) return 'scheduled';
  return now < end ? 'active' : 'expired';
}

function _offerPublic_(offer, role, now) {
  const result = {};
  H.Offers.forEach(key => { result[key] = offer[key] === undefined ? '' : offer[key]; });
  let bundleItems = [];
  if (Array.isArray(offer.bundle_items)) {
    bundleItems = offer.bundle_items;
  } else if (String(offer.bundle_items || '').trim()) {
    try {
      bundleItems = JSON.parse(offer.bundle_items);
    } catch (error) {
      _offerError_('INVALID_OFFER', 'بيانات مكونات الحزمة غير صالحة');
    }
  }
  if (!Array.isArray(bundleItems)) {
    _offerError_('INVALID_OFFER', 'بيانات مكونات الحزمة غير صالحة');
  }
  result.bundle_items = bundleItems;
  result.enabled = _offerBoolean_(offer.enabled);
  ['old_price', 'offer_price', 'min_quantity', 'sort_order', 'revision'].forEach(key => {
    result[key] = Number(offer[key]);
  });
  ['starts_at', 'ends_at', 'created_at', 'updated_at', 'archived_at'].forEach(key => {
    if (result[key]) result[key] = _offerTime_(result[key]);
  });
  result.status = _offerStatus_(offer, now);
  if (_normalizeRole(role) === 'warehouse') {
    delete result.old_price;
    delete result.offer_price;
    result.bundle_items = bundleItems.map(item => {
      const safeItem = Object.assign({}, item);
      delete safeItem.old_price;
      delete safeItem.offer_price;
      return safeItem;
    });
  }
  return result;
}

function _offerManager_(user) {
  if (!canPriceOrder_(user.role)) _offerError_('FORBIDDEN', 'ليست لديك صلاحية إدارة العروض');
}

function _offerNumber_(value, positive) {
  if ((typeof value !== 'number' && typeof value !== 'string') ||
      String(value).trim() === '' || !Number.isFinite(Number(value)) ||
      (positive && Number(value) <= 0)) {
    _offerError_('INVALID_OFFER', 'قيمة رقمية غير صالحة');
  }
  return Number(value);
}

function _offerText_(value, required) {
  if (typeof value !== 'string' || (required && !value.trim()) || value.length > 2000) {
    _offerError_('INVALID_OFFER', 'نص العرض غير صالح');
  }
  return value.trim();
}

function _offerProductPrice_(product, unit) {
  if (!product) return null;
  const basePrice = product.display_price === '' || product.display_price == null
    ? product.price
    : product.display_price;
  const price = _productPriceForUnit_(product, basePrice, unit);
  return price != null && price > 0 ? price : null;
}

function _offerMatchesProduct_(offer, product) {
  const bundleItems = _offerBundleItems_(offer);
  if (bundleItems.length > 1) {
    return bundleItems.every(item => {
      const componentProduct = product && String(product.code).trim() ===
        String(item.product_code).trim()
        ? product
        : _all('Products').find(candidate =>
          String(candidate.code).trim() === String(item.product_code).trim());
      const normalPrice = _offerProductPrice_(componentProduct, String(item.unit).trim());
      return normalPrice !== null &&
        Number.isFinite(Number(item.old_price)) &&
        Number.isFinite(Number(item.offer_price)) &&
        Number(item.offer_price) > 0 &&
        Number(item.offer_price) < Number(item.old_price) &&
        Number(item.old_price) <= normalPrice &&
        String(componentProduct.currency || 'USD').trim().toUpperCase() ===
          String(offer.currency || '').trim().toUpperCase();
    });
  }
  const price = _offerProductPrice_(product, String(offer.unit || '').trim());
  const oldPrice = Number(offer.old_price), offerPrice = Number(offer.offer_price);
  return price !== null && Number.isFinite(oldPrice) && Number.isFinite(offerPrice) &&
    offerPrice > 0 && offerPrice < oldPrice && oldPrice <= price &&
    String(product.currency || 'USD').trim().toUpperCase() === String(offer.currency || '').trim().toUpperCase();
}

function _offerBundleItems_(offer) {
  if (Array.isArray(offer.bundle_items)) return offer.bundle_items;
  const raw = String(offer.bundle_items || '').trim();
  if (!raw) return [];
  try {
    const items = JSON.parse(raw);
    if (!Array.isArray(items)) _offerError_('INVALID_OFFER', 'بيانات مكونات الحزمة غير صالحة');
    return items;
  } catch (error) {
    _offerError_('INVALID_OFFER', 'بيانات مكونات الحزمة غير صالحة');
  }
}

function _offerInputBundleItems_(input) {
  const value = input.bundle_items;
  if (value == null || value === '') return [];
  if (Array.isArray(value)) return value;
  if (typeof value === 'string') {
    return _offerBundleItems_({ bundle_items: value });
  }
  _offerError_('INVALID_OFFER', 'بيانات مكونات الحزمة غير صالحة');
}

function _offerOverlapKeys_(offer) {
  const bundleItems = _offerBundleItems_(offer);
  if (bundleItems.length > 1) {
    return bundleItems.map(item =>
      String(item.product_code).trim() + '\u001f' + String(item.unit).trim());
  }
  return [String(offer.product_code).trim() + '\u001f' +
    String(offer.unit).trim()];
}

function _offerComponentFor_(offer, code, unit) {
  const component = _offerBundleItems_(offer).find(item =>
    String(item.product_code).trim() === String(code || '').trim() &&
    String(item.unit).trim() === String(unit || '').trim());
  return component || null;
}

function _offerComponent_(input, products, currency) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) {
    _offerError_('INVALID_OFFER', 'مكوّن الحزمة غير صالح');
  }
  const productCode = _offerText_(input.product_code, true);
  const product = products.find(candidate =>
    String(candidate.code).trim() === productCode);
  if (!product) _offerError_('PRODUCT_NOT_FOUND', 'منتج في الحزمة غير موجود');
  const unit = _offerText_(input.unit, true);
  if (![product.unit_1, product.unit_2, product.unit_3]
      .map(value => String(value || '').trim()).filter(Boolean).includes(unit)) {
    _offerError_('INVALID_PRODUCT_UNIT', 'وحدة منتج في الحزمة غير معرفة');
  }
  if (String(product.currency || 'USD').trim().toUpperCase() !== currency) {
    _offerError_('INVALID_OFFER', 'يجب توحيد عملة جميع منتجات الحزمة');
  }
  const quantity = _offerNumber_(input.quantity, true);
  if (!Number.isSafeInteger(quantity)) {
    _offerError_('INVALID_OFFER', 'كمية كل منتج في الحزمة يجب أن تكون عدداً صحيحاً');
  }
  const oldPrice = _offerNumber_(input.old_price, true);
  const offerPrice = _offerNumber_(input.offer_price, true);
  const regularPrice = _offerProductPrice_(product, unit);
  if (offerPrice >= oldPrice || regularPrice === null || oldPrice > regularPrice) {
    _offerError_('INVALID_OFFER', 'سعر مكوّن الحزمة لا يطابق سعر المنتج أو لا يتضمن تخفيضاً');
  }
  return {
    product_code: productCode,
    product_name: String(product.name || ''),
    unit: unit,
    quantity: quantity,
    old_price: oldPrice,
    offer_price: offerPrice,
  };
}

function _offerValidate_(input, product) {
  const offer = {};
  offer.title = _offerText_(input.title == null ? '' : input.title, false);
  offer.note = _offerText_(input.note == null ? '' : input.note, false);
  offer.currency = _offerText_(input.currency, true).toUpperCase();
  const products = _all('Products');
  const suppliedBundle = _offerInputBundleItems_(input);
  if (suppliedBundle.length > 1) {
    const bundleItems = suppliedBundle.map(item =>
      _offerComponent_(item, products, offer.currency));
    const keys = new Set();
    bundleItems.forEach(item => {
      const key = item.product_code + '\u001f' + item.unit;
      if (keys.has(key)) _offerError_('INVALID_OFFER', 'لا تكرر المنتج والوحدة ضمن الحزمة');
      keys.add(key);
    });
    offer.bundle_items = JSON.stringify(bundleItems);
    offer.product_code = bundleItems[0].product_code;
    offer.unit = 'حزمة';
    offer.old_price = bundleItems.reduce(
      (sum, item) => sum + item.quantity * item.old_price, 0);
    offer.offer_price = bundleItems.reduce(
      (sum, item) => sum + item.quantity * item.offer_price, 0);
    offer.min_quantity = 1;
    const totalOld = bundleItems.reduce(
      (sum, item) => sum + item.quantity * item.old_price, 0);
    if (!(offer.offer_price > 0 && offer.offer_price < totalOld)) {
      _offerError_('INVALID_OFFER', 'سعر الحزمة يجب أن يكون أقل من مجموع أسعارها السابقة');
    }
  } else {
    offer.bundle_items = '';
    offer.product_code = _offerText_(input.product_code, true);
    offer.unit = _offerText_(input.unit, true);
    if (!product) _offerError_('PRODUCT_NOT_FOUND', 'المنتج غير موجود');
    if (![product.unit_1, product.unit_2, product.unit_3].map(v => String(v || '').trim()).filter(Boolean).includes(offer.unit)) {
      _offerError_('INVALID_PRODUCT_UNIT', 'الوحدة غير معرفة للمنتج');
    }
    const productCurrency = String(product.currency || 'USD').trim().toUpperCase();
    if (!['USD', 'SYP'].includes(offer.currency) || offer.currency !== productCurrency) {
      _offerError_('INVALID_OFFER', 'عملة العرض غير مدعومة أو لا تطابق المنتج');
    }
    offer.old_price = _offerNumber_(input.old_price, true);
    offer.offer_price = _offerNumber_(input.offer_price, true);
    if (offer.offer_price >= offer.old_price) _offerError_('INVALID_OFFER', 'سعر العرض يجب أن يكون أقل من السعر القديم');
    if (!_offerMatchesProduct_(offer, product)) {
      _offerError_('INVALID_OFFER', 'أسعار العرض تتجاوز سعر وحدة المنتج المهيأ أو سعر الوحدة غير صالح');
    }
    offer.min_quantity = _offerNumber_(input.min_quantity, true);
  }
  if (!['USD', 'SYP'].includes(offer.currency)) {
    _offerError_('INVALID_OFFER', 'عملة العرض غير مدعومة');
  }
  if (!product) _offerError_('PRODUCT_NOT_FOUND', 'المنتج غير موجود');
  offer.sort_order = _offerNumber_(input.sort_order == null ? 0 : input.sort_order, false);
  offer.enabled = _offerBoolean_(input.enabled == null ? true : input.enabled);
  // API timestamps must be strings with an explicit zone, never local sheet dates.
  if (typeof input.starts_at !== 'string' || typeof input.ends_at !== 'string') {
    _offerError_('INVALID_OFFER', 'تاريخ العرض يتطلب توقيت UTC أو إزاحة');
  }
  offer.starts_at = _offerTime_(input.starts_at);
  offer.ends_at = _offerTime_(input.ends_at);
  if (Date.parse(offer.ends_at) <= Date.parse(offer.starts_at)) _offerError_('INVALID_OFFER', 'نهاية العرض يجب أن تلي بدايته');
  return offer;
}

function _offerWrite_(offer, existing) {
  const sheet = _ss().getSheetByName('Offers');
  const data = sheet.getDataRange().getValues();
  const headers = data[0].map(h => String(h).trim());
  const safe = value => typeof value === 'string' && /^[=+\-@]/.test(value) ? "'" + value : value;
  if (!existing) {
    sheet.appendRow(headers.map(key => safe(offer[key] == null ? '' : offer[key])));
    return;
  }
  const idIndex = headers.indexOf('offer_id');
  const rowIndex = data.findIndex((row, i) => i > 0 && String(row[idIndex]) === String(existing.offer_id));
  if (rowIndex < 1) _offerError_('OFFER_NOT_FOUND', 'العرض غير موجود');
  const row = headers.map((key, index) =>
    Object.prototype.hasOwnProperty.call(offer, key) ? safe(offer[key]) : data[rowIndex][index]);
  sheet.getRange(rowIndex + 1, 1, 1, headers.length).setValues([row]);
}

function _offerAudit_(user, action, before, after, now) {
  const timestamp = new Date(now).toISOString();
  _add('Audit_Log', {
    log_id: generateId('AUD', 1, true),
    user_id: user.user_id,
    action: action,
    entity: 'Offers',
    entity_id: after.offer_id,
    details: JSON.stringify({
      before: before ? _offerPublic_(before, 'admin', now) : null,
      after: _offerPublic_(after, 'admin', now)
    }),
    created_at: timestamp
  });
}

function _handleOfferList_(body, user) {
  const manage = body.manage == null ? false : _offerBoolean_(body.manage);
  if (manage) _offerManager_(user);
  _requireColumns_('Offers', H.Offers);
  const now = Date.now();
  const products = new Map((manage ? [] : _all('Products'))
    .map(product => [String(product.code).trim(), product]));
  const offers = _all('Offers').filter(offer => manage ||
    (_offerStatus_(offer, now) === 'active' && _offerMatchesProduct_(offer,
      products.get(String(offer.product_code).trim()))))
    .map(offer => _offerPublic_(offer, user.role, now))
    .sort((a, b) => a.sort_order - b.sort_order || String(a.offer_id).localeCompare(String(b.offer_id)));
  return { offers: offers, server_time: new Date(now).toISOString() };
}

function _handleOfferSave_(body, user) {
  _offerManager_(user);
  if (!body.offer || typeof body.offer !== 'object' || Array.isArray(body.offer)) _offerError_('INVALID_OFFER', 'بيانات العرض مطلوبة');
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) throw _apiError('BUSY', 'العروض قيد التحديث، حاول مجدداً', true);
  try {
    _requireColumns_('Offers', H.Offers);
    _requireColumns_('Audit_Log', H.Audit_Log);
    const input = body.offer;
    const id = String(input.offer_id || '').trim();
    const offers = _all('Offers');
    const previous = id ? offers.find(o => String(o.offer_id) === id) : null;
    if (id && !previous) _offerError_('OFFER_NOT_FOUND', 'العرض غير موجود');
    if (previous && previous.archived_at) _offerError_('OFFER_ARCHIVED', 'لا يمكن تعديل عرض مؤرشف');
    if (previous && (!Number.isSafeInteger(Number(input.revision)) || Number(input.revision) !== Number(previous.revision))) {
      _offerError_('OFFER_CHANGED', 'تغير العرض، يرجى إعادة تحميله');
    }
    const merged = Object.assign({}, previous || {}, input);
    if (previous) {
      if (!Object.prototype.hasOwnProperty.call(input, 'starts_at')) merged.starts_at = _offerTime_(previous.starts_at);
      if (!Object.prototype.hasOwnProperty.call(input, 'ends_at')) merged.ends_at = _offerTime_(previous.ends_at);
    }
    const code = typeof merged.product_code === 'string' ? merged.product_code.trim() : '';
    const product = _all('Products').find(p => String(p.code).trim() === code);
    const offer = _offerValidate_(merged, product);
    if (offer.enabled) {
      const offerKeys = new Set(_offerOverlapKeys_(offer));
      const overlap = offers.some(other => {
        if (String(other.offer_id) === id || other.archived_at ||
            !_offerBoolean_(other.enabled) ||
            !_offerOverlapKeys_(other).some(key => offerKeys.has(key))) return false;
        return Date.parse(_offerTime_(other.starts_at)) < Date.parse(offer.ends_at) &&
          Date.parse(offer.starts_at) < Date.parse(_offerTime_(other.ends_at));
      });
      if (overlap) _offerError_('OFFER_OVERLAP', 'يوجد عرض مفعل متداخل للمنتج والوحدة');
    }
    const nowMs = Date.now();
    const now = new Date(nowMs).toISOString();
    Object.assign(offer, {
      offer_id: previous ? previous.offer_id : generateId('OFR', 1, true),
      revision: previous ? Number(previous.revision) + 1 : 1,
      created_at: previous ? previous.created_at : now,
      created_by: previous ? previous.created_by : user.user_id,
      updated_at: now, updated_by: user.user_id,
      archived_at: '', archived_by: ''
    });
    const action = !previous ? 'OFFER_CREATE' :
      _offerBoolean_(previous.enabled) !== offer.enabled
        ? (offer.enabled ? 'OFFER_ENABLE' : 'OFFER_DISABLE') : 'OFFER_UPDATE';
    _offerAudit_(user, action, previous, offer, nowMs);
    SpreadsheetApp.flush();
    _offerWrite_(offer, previous);
    SpreadsheetApp.flush();
    return { offer: _offerPublic_(offer, user.role, Date.now()) };
  } finally {
    lock.releaseLock();
  }
}

function _handleOfferArchive_(body, user) {
  _offerManager_(user);
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) throw _apiError('BUSY', 'العروض قيد التحديث، حاول مجدداً', true);
  try {
    _requireColumns_('Offers', H.Offers);
    _requireColumns_('Audit_Log', H.Audit_Log);
    const id = String(body.offer_id || '').trim();
    const offer = _all('Offers').find(o => String(o.offer_id) === id);
    if (!offer) _offerError_('OFFER_NOT_FOUND', 'العرض غير موجود');
    if (!Number.isSafeInteger(Number(body.revision)) || Number(body.revision) !== Number(offer.revision)) {
      _offerError_('OFFER_CHANGED', 'تغير العرض، يرجى إعادة تحميله');
    }
    if (offer.archived_at) _offerError_('OFFER_ARCHIVED', 'العرض مؤرشف');
    const before = Object.assign({}, offer);
    const nowMs = Date.now();
    const now = new Date(nowMs).toISOString();
    Object.assign(offer, { enabled: false, revision: Number(offer.revision) + 1,
      updated_at: now, updated_by: user.user_id, archived_at: now, archived_by: user.user_id });
    _offerAudit_(user, 'OFFER_ARCHIVE', before, offer, nowMs);
    SpreadsheetApp.flush();
    _offerWrite_(offer, offer);
    SpreadsheetApp.flush();
    return { offer: _offerPublic_(offer, user.role, Date.now()) };
  } finally {
    lock.releaseLock();
  }
}

function _orderOfferClaim_(item, offers, currency, now) {
  const keys = ['offer_id', 'offer_revision', 'offer_price'];
  const claimed = keys.some(key => Object.prototype.hasOwnProperty.call(item, key));
  if (!claimed) return null;
  const changed = () => _offerError_('OFFER_CHANGED', 'العرض تغير أو لم يعد مؤهلاً، يرجى تحديث الطلب');
  if (!keys.every(key => Object.prototype.hasOwnProperty.call(item, key)) ||
      typeof item.offer_id !== 'string' || !item.offer_id.trim() ||
      !['number', 'string'].includes(typeof item.offer_revision) ||
      String(item.offer_revision).trim() === '' ||
      !Number.isSafeInteger(Number(item.offer_revision)) || Number(item.offer_revision) <= 0 ||
      !['number', 'string'].includes(typeof item.offer_price) || String(item.offer_price).trim() === '' ||
      !Number.isFinite(Number(item.offer_price))) changed();
  const offer = offers.find(o => String(o.offer_id) === item.offer_id.trim());
  if (!offer) changed();
  try {
    const quantity = Number(item.quantity ?? item.quantity_requested);
    const bundleItems = _offerBundleItems_(offer);
    if (bundleItems.length > 1) {
      const component = bundleItems.find(entry =>
        String(entry.product_code).trim() === String(item.code || '').trim() &&
        String(entry.unit).trim() === String(item.unit || '').trim());
      const bundleCount = component
        ? quantity / Number(component.quantity)
        : NaN;
      if (_offerStatus_(offer, now) !== 'active' ||
          String(offer.currency).trim().toUpperCase() !== currency ||
          !component ||
          !Number.isFinite(quantity) || quantity <= 0 ||
          !Number.isSafeInteger(bundleCount) || bundleCount < 1 ||
          Number(item.offer_revision) !== Number(offer.revision) ||
          Number(item.offer_price) !== Number(component.offer_price) ||
          !Number.isFinite(Number(component.old_price)) ||
          Number(component.old_price) <= Number(component.offer_price) ||
          Date.parse(_offerTime_(offer.ends_at)) <= Date.parse(_offerTime_(offer.starts_at))) {
        changed();
      }
      return offer;
    }
    if (_offerStatus_(offer, now) !== 'active' ||
        String(offer.product_code).trim() !== String(item.code || '').trim() ||
        String(offer.unit).trim() !== String(item.unit || '').trim() ||
        String(offer.currency).trim().toUpperCase() !== currency ||
        !Number.isFinite(quantity) || quantity <= 0 ||
        !Number.isFinite(Number(offer.min_quantity)) || Number(offer.min_quantity) <= 0 ||
        quantity < Number(offer.min_quantity) ||
        Number(item.offer_revision) !== Number(offer.revision) ||
        Number(item.offer_price) !== Number(offer.offer_price) ||
        !Number.isFinite(Number(offer.offer_price)) || Number(offer.offer_price) <= 0 ||
        !Number.isFinite(Number(offer.old_price)) || Number(offer.old_price) <= Number(offer.offer_price) ||
        Date.parse(_offerTime_(offer.ends_at)) <= Date.parse(_offerTime_(offer.starts_at))) changed();
  } catch (error) {
    changed();
  }
  return offer;
}

function _validateOfferBundles_(validatedItems) {
  const grouped = new Map();
  validatedItems.forEach(validated => {
    if (!validated.offer) return;
    const components = _offerBundleItems_(validated.offer);
    if (components.length < 2) return;
    const group = grouped.get(validated.offer.offer_id) || [];
    group.push(validated);
    grouped.set(validated.offer.offer_id, group);
  });
  grouped.forEach((lines, offerId) => {
    const offer = lines[0].offer;
    const components = _offerBundleItems_(offer);
    const changed = () => _offerError_('OFFER_CHANGED', 'يجب طلب مكونات الحزمة كاملة وبالكميات المحددة');
    if (lines.length !== components.length) changed();
    const bundleCounts = [];
    const seen = new Set();
    lines.forEach(line => {
      const key = line.code + '\u001f' + line.unit;
      if (seen.has(key)) changed();
      seen.add(key);
      const component = components.find(entry =>
        String(entry.product_code).trim() === line.code &&
        String(entry.unit).trim() === line.unit);
      if (!component) changed();
      const count = line.quantity / Number(component.quantity);
      if (!Number.isSafeInteger(count) || count < 1) changed();
      bundleCounts.push(count);
    });
    if (bundleCounts.some(count => count !== bundleCounts[0])) changed();
    if (components.some(component =>
      !seen.has(String(component.product_code).trim() + '\u001f' +
        String(component.unit).trim()))) changed();
    if (String(offer.offer_id) !== offerId) changed();
  });
}

function _validateUnchangedOfferItem_(input, previous, partial) {
  const reject = () => _offerError_('OFFER_REQUOTE_REQUIRED', 'تغيير بند العرض يتطلب إعادة اقتباس');
  if (input.action === 'delete') reject();
  const sameNumber = (a, b) => a != null && b != null &&
    String(a).trim() !== '' && String(b).trim() !== '' &&
    Number.isFinite(Number(a)) && Number.isFinite(Number(b)) && Number(a) === Number(b);
  if (!sameNumber(input.quantity, previous.quantity_requested)) reject();
  if ((!partial || input.unit !== undefined) &&
      String(input.unit || '').trim() !== String(previous.unit || '').trim()) reject();
  if (input.code !== undefined && String(input.code).trim() !== String(previous.code).trim()) reject();
  const snapshotFields = [
    'offer_id', 'offer_revision', 'offer_old_price', 'offer_min_quantity',
    'offer_starts_at', 'offer_ends_at', 'unit_price_snapshot', 'display_price_snapshot',
    'base_price_snapshot', 'unit_factor', 'unit_1', 'unit_2', 'unit_3', 'factor_2', 'factor_3',
    'quantity_requested', 'quantity_approved', 'final_price', 'total_price', 'currency', 'status'
  ];
  const numericFields = ['offer_revision', 'offer_old_price', 'offer_min_quantity',
    'unit_price_snapshot', 'display_price_snapshot', 'base_price_snapshot', 'unit_factor', 'factor_2', 'factor_3',
    'quantity_requested', 'quantity_approved', 'final_price', 'total_price'];
  snapshotFields.forEach(field => {
    if (!Object.prototype.hasOwnProperty.call(input, field)) return;
    const a = input[field], b = previous[field];
    if ((a == null || a === '') && (b == null || b === '')) return;
    if (field === 'offer_starts_at' || field === 'offer_ends_at') {
      try {
        if (_offerTime_(a) !== _offerTime_(b)) reject();
      } catch (error) {
        reject();
      }
    } else if (numericFields.includes(field) ? !sameNumber(a, b) : String(a) !== String(b)) reject();
  });
  if (input.offer_price !== undefined && !sameNumber(input.offer_price, previous.unit_price_snapshot)) reject();
  if (input.price !== undefined && input.price !== null && input.price !== '') {
    const price = previous.final_price !== '' && previous.final_price != null
      ? previous.final_price : previous.unit_price_snapshot;
    if (!sameNumber(input.price, price)) reject();
  }
}

function _handleProducts(body, user) {
  const q = String(body.q || '').toLowerCase();
  const defaultProductCurrency = _normalizeRole(user.role) === 'salesperson'
    ? _salesProperty_('DEFAULT_PRODUCT_CURRENCY')
    : '';
  const products = _all('Products');
  const newProducts = _all('New_Products');
  const imageIndex = _all('Product_Images');
  const inventorySummary = _reservationSummaryByCode_();
  const newProductMap = {};
  newProducts.forEach(product => {
    newProductMap[String(product.code)] = product;
  });

  // بناء خريطة للبحث السريع عن الصور O(1)
  const imageMaps = _buildImageIndexMaps_(imageIndex);

  // دمج المنتجات من Sheet الأساسية والجديدة
  const allList = _mergeProductCatalog_(products, newProducts);

  return {
    products: allList
      .filter(p =>
        !q ||
        String(p.code).toLowerCase().includes(q) ||
        String(p.name).toLowerCase().includes(q) ||
        String(p.group || '').toLowerCase().includes(q) ||
        String(p.oem || p.OEM || '').toLowerCase().includes(q)
      )
      .map(p => {
        const imgData = _findIndexedProductImage_(p, imageMaps);

        const item = _serializeProductForRole(
          p,
          user.role,
          imgData ? imgData.image_url : '',
          defaultProductCurrency,
          _canViewWholesalePrices_(user),
          imgData
        );
        _applyInventorySummaryForRole_(item, p, user.role, inventorySummary);
        const newProduct = newProductMap[String(p.code)];
        item.is_new = p.show_in_new === 'true' ||
          p.show_in_new === true ||
          !!newProduct;
        if (!item.created_at && newProduct && newProduct.created_at) {
          item.created_at = newProduct.created_at;
        }
        return item;
      })
  };
}

function _mergeProductCatalog_(products, newProducts) {
  const allList = [...products];
  const knownProductCodes = new Set(products.map(product => product.code));
  newProducts.forEach(np => {
    if (!knownProductCodes.has(np.code)) {
      knownProductCodes.add(np.code);
      allList.push(np);
    }
  });

  return allList;
}

function _handleNewProducts(body, user) {
  const defaultProductCurrency = _normalizeRole(user.role) === 'salesperson'
    ? _salesProperty_('DEFAULT_PRODUCT_CURRENCY')
    : '';
  const catalogProducts = {};
  _all('Products').forEach(product => {
    catalogProducts[String(product.code)] = product;
  });
  const imageMaps = _buildImageIndexMaps_(_all('Product_Images'));
  const inventorySummary = _reservationSummaryByCode_();
  const newProducts = _all('New_Products')
    .filter(p =>
      (p.show_in_new === 'true' || p.show_in_new === true) &&
      p.created_at &&
      !isNaN(Date.parse(p.created_at))
    )
    .sort((a, b) => Date.parse(b.created_at) - Date.parse(a.created_at));
  return {
    products: newProducts.map(p => {
      const baseProduct = catalogProducts[String(p.code)] || {};
      const mergedProduct = Object.assign({}, baseProduct, p);
      Object.defineProperty(mergedProduct, '_image_lookup_code', {
        value: p._image_lookup_code === undefined ? baseProduct._image_lookup_code : p._image_lookup_code,
      });
      const indexedImage = _findIndexedProductImage_(mergedProduct, imageMaps);
      const imageUrl = (indexedImage && indexedImage.image_url) || '';
      const product = _serializeProductForRole(
        mergedProduct,
        user.role,
        imageUrl,
        defaultProductCurrency,
        _canViewWholesalePrices_(user),
        indexedImage
      );
      _applyInventorySummaryForRole_(
        product, mergedProduct, user.role, inventorySummary
      );
      product.is_new = true;
      return product;
    })
  };
}

function _handleBestSellers(body, user) {
  const orderItems = _all('Order_Items');
  const products = [..._all('Products'), ..._all('New_Products')];
  const productsByCode = new Map();
  products.forEach(product => {
    const code = String(product.code);
    if (!productsByCode.has(code)) productsByCode.set(code, product);
  });
  const orders = _all('Orders');
  const imageIndex = _all('Product_Images');
  const thirtyDaysAgo = new Date();
  thirtyDaysAgo.setDate(thirtyDaysAgo.getDate() - 30);
  const approvedOrderIds = {};
  orders.forEach(order => {
    const status = String(order.status || '').toLowerCase();
    const createdAt = Date.parse(order.created_at || '');
    if (
      ['approved', 'prepared'].includes(status) &&
      !isNaN(createdAt) &&
      createdAt >= thirtyDaysAgo.getTime()
    ) {
      approvedOrderIds[String(order.order_id)] = true;
    }
  });

  const salesMap = {};
  orderItems.forEach(item => {
    const code = String(item.code || '');
    const quantity = Number(item.quantity_approved || 0);
    if (
      code &&
      approvedOrderIds[String(item.order_id)] &&
      isFinite(quantity) &&
      quantity > 0
    ) {
      salesMap[code] = (salesMap[code] || 0) + quantity;
    }
  });

  const userRole = _normalizeRole(user.role);
  if (!['admin', 'manager', 'accountant', 'warehouse', 'customer', 'salesperson'].includes(userRole)) {
    throw new Error('غير مصرح لك بعرض المنتجات');
  }
  const defaultProductCurrency = userRole === 'salesperson'
    ? _salesProperty_('DEFAULT_PRODUCT_CURRENCY')
    : '';

  const imageMaps = _buildImageIndexMaps_(imageIndex);

  const bestSellers = Object.keys(salesMap)
    .map(code => {
      const product = productsByCode.get(code);
      if (!product) return null;
      const image = _findIndexedProductImage_(product, imageMaps);
      const safeProduct = _serializeProductForRole(
        product,
        userRole,
        image ? image.image_url : '',
        defaultProductCurrency,
        _canViewWholesalePrices_(user),
        image
      );
      safeProduct.order_units = salesMap[code];
      return safeProduct;
    })
    .filter(Boolean)
    .sort((a, b) =>
      b.order_units - a.order_units || String(a.code).localeCompare(String(b.code))
    )
    .slice(0, 10);

  return { products: bestSellers };
}

function _handleSearchProducts(body, user) {
  const query = String(body.q || body.query || '').toLowerCase();
  const category = body.category || body.group || '';
  const defaultProductCurrency = _normalizeRole(user.role) === 'salesperson'
    ? _salesProperty_('DEFAULT_PRODUCT_CURRENCY')
    : '';
  const products = _all('Products');
  const imageIndex = _all('Product_Images');
  const imageMaps = _buildImageIndexMaps_(imageIndex);
  const inventorySummary = _reservationSummaryByCode_();

  let filtered = products;

  // تصفية حسب البحث النصي
  if (query) {
    filtered = filtered.filter(p =>
      String(p.code).toLowerCase().includes(query) ||
      String(p.name).toLowerCase().includes(query) ||
      String(p.group).toLowerCase().includes(query) ||
      String(p.oem || p.OEM || '').toLowerCase().includes(query)
    );
  }

  // تصفية حسب الفئة
  if (category) {
    filtered = filtered.filter(p => String(p.group).toLowerCase() === String(category).toLowerCase());
  }

  return {
    products: filtered.map(p => {
      const imgData = _findIndexedProductImage_(p, imageMaps);
      const product = _serializeProductForRole(
        p,
        user.role,
        imgData ? imgData.image_url : '',
        defaultProductCurrency,
        _canViewWholesalePrices_(user),
        imgData
      );
      _applyInventorySummaryForRole_(product, p, user.role, inventorySummary);
      product.image_name = p.image_name || p.code;
      product.image_id = imgData ? imgData.file_id : (p.image_id || '');
      product.origin = p.origin;
      return product;
    })
  };
}

function _handleGetProductCategories(body, user) {
  const products = _all('Products');
  const categories = [...new Set(products.map(p => String(p.group || '').trim()).filter(g => g))];
  return { categories: categories.sort() };
}

function _handleUpdateProductQuantity(body, user) {
  _needRole(user, ['admin']);
  const requestId = String(body.client_request_id || '').trim();
  if (!requestId) {
    throw _apiError('REQUEST_ID_REQUIRED', 'معرّف طلب تعديل المخزون مطلوب', false);
  }
  if (requestId.length < 12 || requestId.length > 100) {
    throw _apiError('INVALID_REQUEST_ID', 'معرّف طلب تعديل المخزون غير صالح', false);
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'المخزون قيد التحديث، حاول مجددًا', true);
  }
  let result = null;
  let notifications = [];
  try {
    _requireColumns_('Inventory_Movements', H.Inventory_Movements);
    const code = String(body.code || '').trim();
    const delta = Number(body.quantity);
    if (!code) throw new Error('كود المنتج مطلوب');
    if (!Number.isFinite(delta) || delta === 0) {
      throw _apiError(
        'INVALID_INVENTORY_DELTA',
        'أدخل كمية تعديل صالحة أكبر من صفر',
        false
      );
    }
    const note = body.note || 'تحديث مخزون يدوي';
    const movementType = delta > 0 ? 'receipt' : 'adjustment';
    const previous = _all('Inventory_Movements').find(movement =>
      String(movement.client_request_id || '') === requestId &&
      String(movement.created_by || '') === String(user.user_id || '')
    );
    if (previous) {
      if (String(previous.code) !== String(code) ||
          Number(previous.quantity) !== Math.abs(delta) ||
          String(previous.type) !== movementType ||
          String(previous.note || '') !== String(note)) {
        throw _apiError(
          'REQUEST_ID_CONFLICT',
          'معرّف الطلب مستخدم لتعديل مخزون مختلف',
          false
        );
      }
      result = { success: true, duplicate: true, saved: true };
    } else {
      const currentProduct = _all('Products').find(
        product => String(product.code) === String(code)
      );
      if (!currentProduct) throw new Error('المنتج غير موجود');
      const nextPhysical = Number(currentProduct.quantity || 0) + delta;
      const unavailablePhysical =
        Number(currentProduct.isolated_quantity || 0) +
        Number(currentProduct.damaged_quantity || 0);
      if (delta < 0 && nextPhysical < unavailablePhysical - 0.000001) {
        throw _apiError(
          'INVENTORY_STATUS_EXCEEDS_PHYSICAL',
          'لا يمكن خفض الموجود الفعلي إلى أقل من مجموع المعزول والتالف',
          false
        );
      }
      if (!_updateProductQuantity(code, delta)) throw new Error('المنتج غير موجود');
      try {
        _add('Inventory_Movements', {
          movement_id: generateId('MOV', 1, true),
          code: code,
          type: movementType,
          quantity: Math.abs(delta),
          delta: delta,
          note: note,
          created_by: user.user_id,
          created_at: _now(),
          client_request_id: requestId,
        });
      } catch (error) {
        _updateProductQuantity(code, -delta);
        throw error;
      }
      const product = _all('Products').find(p => String(p.code) === String(code));
      const productName = product ? product.name : code;
      notifications.push({
        roles: 'admin,accountant,warehouse',
        title: 'تم تحديث المخزون',
        body: 'تم تحديث كمية المنتج ' + productName + '.',
        eventType: 'inventory.quantity_updated',
        entityId: code,
        metadata: { product_id: code, high_priority: false },
      });
      const minimum = Number(product && (
        product.minimum_stock || product.min_stock || product.minimum_quantity
      ) || 0);
      const updatedQuantity = Number(product && product.quantity || 0);
      if (minimum > 0 && updatedQuantity < minimum) {
        notifications.push({
          roles: 'admin,accountant',
          title: 'تنبيه انخفاض المخزون',
          body: 'انخفض مخزون المنتج ' + productName + ' عن الحد الأدنى.',
          eventType: 'alert.low_stock',
          entityId: code,
          metadata: { product_id: code, high_priority: true },
        });
      }
      result = { success: true, message: 'تم تحديث المخزون' };
    }
  } finally {
    lock.releaseLock();
  }
  notifications.forEach(item => _sendNotificationToRoles(
    item.roles, item.title, item.body, item.eventType, item.entityId, item.metadata,
    false, true
  ));
  return result;
}

function _ensureInventoryReceiptRequests_() {
  const ss = _ss();
  let sheet = ss.getSheetByName('Inventory_Receipt_Requests');
  if (!sheet) sheet = ss.insertSheet('Inventory_Receipt_Requests');
  if (sheet.getLastRow() === 0) {
    sheet.appendRow(H.Inventory_Receipt_Requests);
  } else {
    const headers = sheet.getRange(1, 1, 1, sheet.getLastColumn()).getValues()[0]
      .map(header => String(header).trim());
    if (!headers.includes('unit_snapshot_json')) {
      sheet.getRange(1, sheet.getLastColumn() + 1).setValue('unit_snapshot_json');
    }
  }
  _requireColumns_('Inventory_Receipt_Requests', H.Inventory_Receipt_Requests);
}

function _handleReceiveGoods(body, user) {
  _needRole(user, ['admin', 'accountant', 'warehouse']);
  const requestId = String(body.client_request_id || '').trim();
  if (requestId.length < 12 || requestId.length > 100) {
    throw _apiError('INVALID_REQUEST_ID', 'معرّف طلب الاستلام غير صالح', false);
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'المخزون قيد التحديث، حاول مجددًا', true);
  }
  try {
    const code = String(body.code || '').trim();
    const qty = Number(body.quantity);
    const unit = String(body.unit || '').trim();
    const unitSnapshot = JSON.stringify(unit);
    if (!code || !Number.isFinite(qty) || qty <= 0) {
      throw _apiError(
        'INVALID_RECEIPT',
        'رمز المادة وكمية استلام أكبر من صفر مطلوبان',
        false
      );
    }

    if (requestId) {
      _requireColumns_('Inventory_Movements', H.Inventory_Movements);
      const previous = _all('Inventory_Movements').find(movement =>
        String(movement.client_request_id || '') === requestId &&
        String(movement.created_by || '') === String(user.user_id || '')
      );
      if (previous) {
        if (String(previous.code) !== code ||
            Number(previous.quantity) !== qty ||
            String(previous.note || '') !== String(body.note || '') ||
            String(previous.type) !== 'receipt') {
          throw _apiError(
            'REQUEST_ID_CONFLICT',
            'معرّف الطلب مستخدم لاستلام مختلف',
            false
          );
        }
      }
      _ensureInventoryReceiptRequests_();
      const pending = _all('Inventory_Receipt_Requests').find(entry =>
        String(entry.request_id || '') === requestId &&
        String(entry.user_id || '') === String(user.user_id || '')
      );
      if (pending) {
        if (String(pending.code) !== code ||
            Number(pending.quantity) !== qty ||
            String(pending.note || '') !== String(body.note || '')) {
          throw _apiError(
            'REQUEST_ID_CONFLICT',
            'معرّف الطلب مستخدم لاستلام مختلف',
            false
          );
        }
        if (!pending.unit_snapshot_json) {
          throw _apiError(
            'RECEIPT_REQUIRES_RECONCILIATION',
            'لا تتوفر وحدة الاستلام السابق؛ راجع الرصيد وسجل الحركات مع المسؤول',
            false
          );
        }
        if (String(pending.unit_snapshot_json) !== unitSnapshot) {
          throw _apiError('REQUEST_ID_CONFLICT', 'معرّف الطلب مستخدم لاستلام بوحدة مختلفة', false);
        }
        if (previous) {
          const previousProduct = _all('Products').find(
            product => String(product.code) === code
          );
          return {
            success: true,
            saved: true,
            duplicate: true,
            movement_id: previous.movement_id,
            movement: Object.assign({}, previous, {
              name: previousProduct ? previousProduct.name : code,
              unit: unit,
            }),
          };
        }
        throw _apiError(
          'RECEIPT_REQUIRES_RECONCILIATION',
          'نتيجة استلام سابق غير مؤكدة؛ راجع رصيد المادة وسجل الحركات مع المسؤول قبل إعادة المحاولة',
          false
        );
      }
      if (previous) {
        throw _apiError(
          'RECEIPT_REQUIRES_RECONCILIATION',
          'لا تتوفر بيانات طلب الاستلام السابق؛ راجع الرصيد وسجل الحركات مع المسؤول',
          false
        );
      }
      const matches = _all('Products').filter(
        product => String(product.code) === code
      );
      if (matches.length !== 1) {
        throw _apiError(
          'RECEIPT_PRODUCT_INVALID',
          'يجب وجود سجل واحد فقط للمادة قبل الاستلام',
          false
        );
      }
      const productUnit = String(matches[0].unit_1 || matches[0].unit || '').trim();
      if (unit !== productUnit) {
        throw _apiError(
          'RECEIPT_PRODUCT_INVALID',
          'تغيرت وحدة المادة؛ حدّث القائمة وراجع الكمية قبل الاستلام',
          false
        );
      }
      _add('Inventory_Receipt_Requests', {
        request_id: _sheetLiteralText_(requestId),
        user_id: _sheetLiteralText_(String(user.user_id || '')),
        code: _sheetLiteralText_(code),
        quantity: qty,
        note: _sheetLiteralText_(String(body.note || '')),
        created_at: _now(),
        unit_snapshot_json: unitSnapshot,
      });
      SpreadsheetApp.flush();
    }

    if (_updateProductQuantity(code, qty)) {
      if (requestId) SpreadsheetApp.flush();
      const product = _all('Products').find(p => String(p.code) === String(code));
      const productName = product ? product.name : code;
      const movement = {
        movement_id: generateId('MOV', 1, true),
        code: code,
        type: 'receipt',
        quantity: qty,
        note: body.note || '',
        created_by: user.user_id,
        created_at: _now(),
        client_request_id: requestId,
        delta: qty,
      };
      _add('Inventory_Movements', movement);
      _ensureFeatureSheets_();
      _add('Inventory_Receipt_Reviews', {
        review_id: generateId('RRV', 1, true),
        movement_id: movement.movement_id,
        code: code,
        quantity: qty,
        status: 'pending',
        created_by: user.user_id || '',
        created_at: movement.created_at,
        reviewed_by: '',
        reviewed_at: '',
        reversal_movement_id: '',
      });
      if (requestId) SpreadsheetApp.flush();
      try {
        _sendNotificationToRoles(
          'admin',
          'استلام مواد بانتظار الاعتماد',
          'تم استلام ' + qty + ' من المنتج ' + productName + ' وبانتظار اعتمادك.',
          'inventory.received',
          code,
          { product_id: code },
          true,
          true
        );
      } catch (notificationError) {
        Logger.log('Receive notification failed: ' + notificationError);
      }
      return {
        success: true,
        saved: true,
        movement_id: movement.movement_id,
        movement: Object.assign({}, movement, {
          name: productName,
          unit: unit,
        }),
        duplicate: false,
      };
    }
    throw new Error('المنتج غير موجود');
  } finally {
    lock.releaseLock();
  }
}

const INVENTORY_RECEIPT_ROLES_ = ['admin', 'accountant', 'warehouse'];

function _handleReviewReceivedGoods_(body, user) {
  _needRole(user, ['admin']);
  _ensureFeatureSheets_();
  _requireColumns_('Inventory_Receipt_Reviews', H.Inventory_Receipt_Reviews);
  _requireColumns_('Inventory_Movements', H.Inventory_Movements);
  const movementId = String(body.movement_id || '').trim();
  const decision = String(body.decision || '').trim();
  if (!movementId) {
    throw _apiError('MOVEMENT_ID_REQUIRED', 'معرّف حركة الاستلام مطلوب', false);
  }
  if (decision !== 'approve' && decision !== 'reject') {
    throw _apiError('INVALID_DECISION', 'قرار الاعتماد غير صالح', false);
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'المخزون قيد التحديث، حاول مجددًا', true);
  }
  try {
    const review = _all('Inventory_Receipt_Reviews').find(item =>
      String(item.movement_id || '') === movementId
    );
    if (!review) {
      throw _apiError('RECEIPT_REVIEW_NOT_FOUND', 'لم يُعثر على استلام بهذا المعرّف', false);
    }
    const targetStatus = decision === 'approve' ? 'approved' : 'reversed';
    const currentStatus = String(review.status || '');
    if (currentStatus === targetStatus) {
      return { success: true, duplicate: true, movement_id: movementId, status: currentStatus };
    }
    if (currentStatus !== 'pending') {
      throw _apiError('RECEIPT_REVIEW_CLOSED', 'تمت مراجعة هذا الاستلام مسبقًا', false);
    }
    const reviewedAt = _now();
    const reviewer = user.user_id || '';
    const code = String(review.code || '');
    const qty = Number(review.quantity) || 0;
    let reversalId = '';
    if (decision === 'reject') {
      const product = _all('Products').find(item => String(item.code) === code);
      if (!product) {
        throw _apiError('INVALID_PRODUCT', 'المادة غير موجودة', false);
      }
      if ((Number(product.quantity) || 0) < qty) {
        throw _apiError(
          'RECEIPT_REVERSAL_BLOCKED',
          'لا يمكن إلغاء الاستلام لأن رصيد المادة الحالي أقل من الكمية المستلمة',
          false
        );
      }
      reversalId = generateId('MOV', 1, true);
      _add('Inventory_Movements', {
        movement_id: reversalId,
        code: code,
        type: 'receipt_reversal',
        quantity: qty,
        delta: -qty,
        note: 'إلغاء استلام ' + movementId,
        created_by: reviewer,
        created_at: reviewedAt,
        reference_id: movementId,
        client_request_id: '',
      });
      _updateProductQuantity(code, -qty);
    }
    _updateByField('Inventory_Receipt_Reviews', 'review_id', review.review_id, {
      status: targetStatus,
      reviewed_by: reviewer,
      reviewed_at: reviewedAt,
      reversal_movement_id: reversalId,
    });
    writeAudit({
      action: decision === 'approve' ? 'RECEIVED_GOODS_APPROVED' : 'RECEIVED_GOODS_REVERSED',
      entity: 'Inventory_Movements',
      entity_id: movementId,
      entity_label: code,
      new_value: { quantity: qty, reversal_movement_id: reversalId },
      status: 'success',
    }, user);
    return {
      success: true,
      duplicate: false,
      movement_id: movementId,
      status: targetStatus,
      reversal_movement_id: reversalId,
    };
  } finally {
    lock.releaseLock();
  }
}

function _inventoryReceiptSheets_() {
  _ensureFeatureSheets_();
  _requireColumns_('Inventory_Receipts', H.Inventory_Receipts);
  _requireColumns_('Inventory_Receipt_Items', H.Inventory_Receipt_Items);
}

function _inventoryReceiptItems_(receiptId) {
  return _all('Inventory_Receipt_Items')
    .filter(item => String(item.receipt_id) === String(receiptId));
}

function _inventoryReceiptResult_(receipt, includeAttachment) {
  const items = _inventoryReceiptItems_(receipt.receipt_id);
  return {
    receipt: {
      receipt_id: String(receipt.receipt_id || ''),
      document_number: String(receipt.document_number || ''),
      supplier: String(receipt.supplier || ''),
      supplier_invoice_reference: String(receipt.supplier_invoice_reference || ''),
      note: String(receipt.note || ''),
      status: String(receipt.status || ''),
      created_by: String(receipt.created_by || ''),
      created_at: String(receipt.created_at || ''),
      approved_by: String(receipt.approved_by || ''),
      approved_at: String(receipt.approved_at || ''),
      stock_batch_id: String(receipt.stock_batch_id || ''),
      client_request_id: String(receipt.client_request_id || ''),
      ...(includeAttachment
        ? { attachment_base64: String(receipt.attachment_base64 || '') }
        : {}),
    },
    items: items.map(item => ({
      item_id: String(item.item_id || ''),
      code: String(item.code || ''),
      name: String(item.name_snapshot || ''),
      unit: String(item.unit_snapshot || ''),
      quantity: Number(item.quantity) || 0,
      note: String(item.note || ''),
      movement_id: String(item.movement_id || ''),
    })),
  };
}

function _handleCreateInventoryReceipt_(body, user) {
  _needRole(user, INVENTORY_RECEIPT_ROLES_);
  _inventoryReceiptSheets_();
  const requestId = String(body.client_request_id || '').trim();
  const supplier = String(body.supplier || '').trim();
  const supplierReference = String(body.supplier_invoice_reference || '').trim();
  const note = String(body.note || '').trim();
  const attachment = String(body.attachment_base64 || '');
  const inputItems = body.items;
  if (requestId.length < 12 || requestId.length > 100) {
    throw _apiError('INVALID_REQUEST_ID', 'معرّف طلب الاستلام غير صالح', false);
  }
  if (supplier.length < 2 || supplier.length > 150 ||
      supplierReference.length > 100 || note.length > 500) {
    throw _apiError('INVALID_RECEIPT', 'بيانات المورد أو المرجع أو الملاحظة غير صالحة', false);
  }
  if (!Array.isArray(inputItems) || inputItems.length < 1 || inputItems.length > 200) {
    throw _apiError('INVALID_RECEIPT_ITEMS', 'يجب أن يحتوي المستند على بند واحد إلى 200 بند', false);
  }
  if (attachment) _assertImageAttachment_(attachment);
  const productsByCode = {};
  _all('Products').forEach(product => {
    productsByCode[String(product.code || '').trim()] = product;
  });
  const seenCodes = {};
  const items = inputItems.map((item, index) => {
    if (!item || typeof item !== 'object') {
      throw _apiError('INVALID_RECEIPT_ITEMS', 'أحد بنود الاستلام غير صالح', false);
    }
    const code = String(item.code || '').trim();
    const rawQuantity = Number(item.quantity);
    const quantity = Math.round(rawQuantity * 1000) / 1000;
    const lineNote = String(item.note || '').trim();
    const product = productsByCode[code];
    if (!code || !product || !Number.isFinite(rawQuantity) || quantity <= 0 ||
        quantity > 1000000 || Math.abs(rawQuantity - quantity) > 1e-9 ||
        lineNote.length > 300) {
      throw _apiError(
        'INVALID_RECEIPT_ITEMS',
        'تحقق من رمز المادة والكمية والملاحظة في البند رقم ' + (index + 1),
        false
      );
    }
    if (seenCodes[code]) {
      throw _apiError(
        'DUPLICATE_RECEIPT_ITEM',
        'المادة ' + code + ' مكررة؛ اجمع كميتها في بند واحد',
        false
      );
    }
    seenCodes[code] = true;
    return {
      code: code,
      name: String(product.name || code),
      unit: String(product.unit_1 || product.unit || ''),
      quantity: quantity,
      note: lineNote,
    };
  });
  const payload = {
    supplier: supplier,
    supplier_invoice_reference: supplierReference,
    note: note,
    attachment_base64: attachment,
    items: items,
  };
  const payloadJson = JSON.stringify(payload);
  if (payloadJson.length > 45000) {
    throw _apiError(
      'RECEIPT_TOO_LARGE',
      'بيانات المستند والمرفق تتجاوز الحد المسموح؛ صغّر المرفق أو قسّم المستند',
      false
    );
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'المخزون قيد التحديث، حاول مجددًا', true);
  }
  let receiptId = '';
  try {
    const previous = _all('Inventory_Receipts').find(receipt =>
      String(receipt.client_request_id || '') === requestId &&
      String(receipt.created_by || '') === String(user.user_id || '')
    );
    if (previous) {
      if (String(previous.request_payload_json || '') !== payloadJson) {
        throw _apiError(
          'REQUEST_ID_CONFLICT',
          'معرّف الطلب مستخدم لمستند استلام ببيانات مختلفة',
          false
        );
      }
      const previousItems = _inventoryReceiptItems_(previous.receipt_id);
      if (previousItems.length !== items.length) {
        throw _apiError(
          'RECEIPT_INCOMPLETE',
          'المستند موجود لكن بنوده غير مكتملة؛ يلزم تدخل إداري قبل إعادة المحاولة',
          false
        );
      }
      return Object.assign(
        { success: true, duplicate: true },
        _inventoryReceiptResult_(previous)
      );
    }
    receiptId = generateId('GRN', 1, true);
    _add('Inventory_Receipts', {
      receipt_id: receiptId,
      document_number: receiptId,
      supplier: _sheetLiteralText_(supplier),
      supplier_invoice_reference: _sheetLiteralText_(supplierReference),
      note: _sheetLiteralText_(note),
      attachment_base64: attachment,
      status: 'pending',
      created_by: user.user_id || '',
      created_at: _now(),
      approved_by: '',
      approved_at: '',
      stock_batch_id: '',
      client_request_id: requestId,
      request_payload_json: payloadJson,
    });
    items.forEach(item => _add('Inventory_Receipt_Items', {
      item_id: Utilities.getUuid(),
      receipt_id: receiptId,
      code: item.code,
      name_snapshot: _sheetLiteralText_(item.name),
      unit_snapshot: _sheetLiteralText_(item.unit),
      quantity: item.quantity,
      note: _sheetLiteralText_(item.note),
      movement_id: '',
    }));
  } finally {
    lock.releaseLock();
  }
  const receipt = _all('Inventory_Receipts').find(item =>
    String(item.receipt_id) === receiptId
  );
  writeAudit({
    action: 'INVENTORY_RECEIPT_CREATED',
    entity: 'Inventory_Receipts',
    entity_id: receiptId,
    entity_label: 'استلام من ' + supplier,
    new_value: { status: 'pending', items: items },
    status: 'success',
  }, user);
  return Object.assign({ success: true, duplicate: false }, _inventoryReceiptResult_(receipt));
}

function _handleGetInventoryReceiptResult_(body, user) {
  _needRole(user, INVENTORY_RECEIPT_ROLES_);
  _inventoryReceiptSheets_();
  const requestId = String(body.client_request_id || '').trim();
  if (!requestId) {
    throw _apiError('REQUEST_ID_REQUIRED', 'معرّف العملية مطلوب للاستعلام', false);
  }
  const receipt = _all('Inventory_Receipts').find(item =>
    String(item.client_request_id || '') === requestId
  );
  if (!receipt) {
    throw _apiError('RECEIPT_NOT_FOUND', 'لم يُعثر على مستند بهذا المعرّف', false);
  }
  const result = _inventoryReceiptResult_(receipt, true);
  const movements = receipt.stock_batch_id
    ? _all('Inventory_Movements')
        .filter(item => String(item.reference_id || '') === String(receipt.stock_batch_id))
        .map(item => ({
          movement_id: String(item.movement_id || ''),
          code: String(item.code || ''),
          quantity: Number(item.quantity) || 0,
          type: String(item.type || ''),
          created_at: String(item.created_at || ''),
        }))
    : [];
  return Object.assign({ success: true, movements: movements }, result);
}

function _handleListInventoryReceipts_(body, user) {
  _needRole(user, INVENTORY_RECEIPT_ROLES_);
  _inventoryReceiptSheets_();
  const requestedStatus = String(body.status || 'all');
  const allowedStatuses = ['all', 'pending', 'approved'];
  if (allowedStatuses.indexOf(requestedStatus) < 0) {
    throw _apiError('INVALID_RECEIPT_STATUS', 'حالة الاستلام غير صالحة', false);
  }
  const receipts = _all('Inventory_Receipts')
    .filter(item => requestedStatus === 'all' ||
      String(item.status || '') === requestedStatus)
    .sort((a, b) => String(b.created_at || '').localeCompare(String(a.created_at || '')))
    .slice(0, 100)
    .map(item => _inventoryReceiptResult_(item));
  return { success: true, receipts: receipts };
}

function _handleApproveInventoryReceipt_(body, user) {
  _needRole(user, ['admin']);
  _inventoryReceiptSheets_();
  const receiptId = String(body.receipt_id || '').trim();
  if (!receiptId) {
    throw _apiError('RECEIPT_ID_REQUIRED', 'رقم مستند الاستلام مطلوب', false);
  }
  const receipt = _all('Inventory_Receipts').find(item =>
    String(item.receipt_id || '') === receiptId ||
    String(item.document_number || '') === receiptId
  );
  if (!receipt) throw _apiError('RECEIPT_NOT_FOUND', 'مستند الاستلام غير موجود', false);
  if (String(receipt.status) === 'approved') {
    return Object.assign({ success: true, duplicate: true }, _inventoryReceiptResult_(receipt));
  }
  if (String(receipt.status) !== 'pending') {
    throw _apiError('RECEIPT_NOT_PENDING', 'مستند الاستلام ليس بانتظار الاعتماد', false);
  }
  const items = _inventoryReceiptItems_(receipt.receipt_id);
  if (!items.length) {
    throw _apiError('RECEIPT_ITEMS_MISSING', 'لا يحتوي المستند على بنود', false);
  }
  const stockRequestId = 'inventory-receipt:' + String(receipt.receipt_id);
  const stockResult = _handleUpdateStockBatch_({
    request_id: stockRequestId,
    note: 'اعتماد مستند الاستلام ' + String(receipt.document_number),
    conflict_policy: 'abort',
    items: items.map(item => ({
      code: String(item.code),
      operation: 'add',
      quantity: Number(item.quantity),
      reason: 'استلام مستند ' + String(receipt.document_number),
    })),
  }, user);
  if (!stockResult || stockResult.success !== true ||
      !['applied', 'partially_applied'].includes(String(stockResult.status))) {
    throw _apiError(
      'RECEIPT_STOCK_POST_FAILED',
      'لم يعتمد المستند لأن أثر المخزون لم يكتمل: ' +
        String(stockResult && stockResult.status || 'خطأ غير معروف'),
      false
    );
  }
  const stockBatchId = String(stockResult.batch_id || '');
  const movementByCode = {};
  _all('Inventory_Movements')
    .filter(item => String(item.reference_id || '') === stockBatchId)
    .forEach(item => { movementByCode[String(item.code || '')] = item; });
  items.forEach(item => {
    const movement = movementByCode[String(item.code || '')];
    if (movement) {
      _updateByField('Inventory_Receipt_Items', 'item_id', item.item_id, {
        movement_id: String(movement.movement_id || ''),
      });
    }
  });
  _updateByField('Inventory_Receipts', 'receipt_id', receipt.receipt_id, {
    status: 'approved',
    approved_by: user.user_id || '',
    approved_at: _now(),
    stock_batch_id: stockBatchId,
  });
  const updated = _all('Inventory_Receipts').find(item =>
    String(item.receipt_id) === String(receipt.receipt_id)
  ) || Object.assign({}, receipt, {
    status: 'approved',
    approved_by: user.user_id || '',
    approved_at: _now(),
    stock_batch_id: stockBatchId,
  });
  writeAudit({
    action: 'INVENTORY_RECEIPT_APPROVED',
    entity: 'Inventory_Receipts',
    entity_id: String(receipt.receipt_id),
    entity_label: String(receipt.document_number),
    new_value: { status: 'approved', stock_batch_id: stockBatchId },
    status: 'success',
  }, user);
  return Object.assign({ success: true, duplicate: false }, _inventoryReceiptResult_(updated));
}

const STOCK_STATUS_GM_APPROVAL_THRESHOLD_ = 10;

function _handleInventoryStockStatusUpdate_(body, user) {
  _needRole(user, ['admin', 'manager', 'warehouse']);
  const code = String(body.code || '').trim();
  const note = String(body.note || '').trim();
  const isolated = Number(body.isolated_quantity);
  const damaged = Number(body.damaged_quantity);
  const inbound = Number(body.expected_inbound_quantity);
  if (!code || !note || note.length < 3 ||
      ![isolated, damaged, inbound].every(value =>
        Number.isFinite(value) && value >= 0)) {
    throw _apiError(
      'INVALID_INVENTORY_STATUS',
      'المنتج والسبب والكميات غير السالبة مطلوبة',
      false
    );
  }
  const rawVersion = body.expected_version;
  const expectedVersion = rawVersion == null || String(rawVersion).trim() === ''
    ? NaN : Number(rawVersion);
  if (!Number.isInteger(expectedVersion) || expectedVersion < 0) {
    throw _apiError(
      'EXPECTED_VERSION_REQUIRED',
      'أعد تحميل المادة ثم حاول مجدداً (رقم الإصدار مطلوب)',
      false
    );
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'المخزون قيد التحديث، حاول مجددًا', true);
  }
  let pendingAudit = null;
  try {
    _requireColumns_('Products', [
      'quantity', 'isolated_quantity', 'damaged_quantity',
      'expected_inbound_quantity',
    ]);
    _requireColumns_('Inventory_Movements', H.Inventory_Movements);
    _ensureProductVersionColumn_(_ss().getSheetByName('Products'));
    const product = _all('Products').find(row => String(row.code) === code);
    if (!product) throw _apiError('PRODUCT_NOT_FOUND', 'المنتج غير موجود', false);
    if ((Number(product.version) || 0) !== expectedVersion) {
      throw _apiError(
        'INVENTORY_VERSION_CONFLICT',
        'تغيّرت بيانات المادة منذ آخر تحميل، أعد التحميل ثم حاول مجدداً',
        false
      );
    }
    const physical = Math.max(0, Number(product.quantity || 0));
    if (isolated + damaged > physical + 0.000001) {
      throw _apiError(
        'INVENTORY_STATUS_EXCEEDS_PHYSICAL',
        'مجموع الكمية المعزولة والتالفة لا يمكن أن يتجاوز الموجود فعليًا',
        false
      );
    }
    const previousStatus = {
      isolated_quantity: Number(product.isolated_quantity || 0),
      damaged_quantity: Number(product.damaged_quantity || 0),
      expected_inbound_quantity: Number(product.expected_inbound_quantity || 0),
    };
    const unavailableIncrease =
      isolated + damaged - previousStatus.isolated_quantity - previousStatus.damaged_quantity;
    if (unavailableIncrease > STOCK_STATUS_GM_APPROVAL_THRESHOLD_ &&
        _normalizeRole(user.role) !== 'admin') {
      throw _apiError(
        'GENERAL_MANAGER_APPROVAL_REQUIRED',
        'زيادة المعزول والتالف بأكثر من ' + STOCK_STATUS_GM_APPROVAL_THRESHOLD_ +
          ' وحدات تتطلب موافقة المدير العام',
        false
      );
    }
    _updateByField('Products', 'code', code, {
      isolated_quantity: isolated,
      damaged_quantity: damaged,
      expected_inbound_quantity: inbound,
      version: (Number(product.version) || 0) + 1,
      updated_at: _now(),
      updated_by: user.user_id || '',
    });
    const damagedIncrease = damaged - previousStatus.damaged_quantity;
    if (damagedIncrease > 0) {
      _add('Inventory_Movements', {
        movement_id: generateId('MOV', 1, true),
        code: code,
        type: 'write_off',
        quantity: damagedIncrease,
        delta: 0,
        note: note,
        created_by: user.user_id || '',
        created_at: _now(),
        client_request_id: '',
      });
    }
    pendingAudit = {
      action: 'UPDATE_INVENTORY_STOCK_STATUS',
      entity: 'Products',
      entity_id: code,
      old_value: previousStatus,
      new_value: {
        isolated_quantity: isolated,
        damaged_quantity: damaged,
        expected_inbound_quantity: inbound,
      },
      notes: note,
      status: 'success',
    };
  } finally {
    lock.releaseLock();
  }
  writeAudit(pendingAudit, user);
  return { success: true };
}

/**
 * تطبيع نص للبحث: توحيد الهمزات والتاء المربوطة والألف المقصورة، وإزالة التشكيل والتطويل،
 * وتحويل الأحرف اللاتينية إلى صغيرة، وتوحيد المسافات.
 */
function _normalizeSearchText_(value) {
  return String(value == null ? '' : value)
    .normalize('NFKD')
    .replace(/[\u0300-\u036f\u0610-\u061a\u064b-\u065f\u0670\u0640]/g, '')
    .replace(/[\u0622\u0623\u0625\u0671]/g, '\u0627')
    .replace(/\u0629/g, '\u0647')
    .replace(/\u0649/g, '\u064a')
    .toLowerCase()
    .replace(/\s+/g, ' ')
    .trim();
}

/** مفتاح رمز المادة: حروف وأرقام فقط (يتجاهل المسافات والرموز مثل - _ . /). */
function _normalizeStockCode_(value) {
  return _normalizeSearchText_(value).replace(/[^\p{L}\p{N}]+/gu, '');
}

/** معلومات اسم المادة للمقارنة: مفتاح موحّد وكلمات منفصلة. */
function _stockNameInfo_(value) {
  const tokens = _normalizeSearchText_(value)
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .split(' ')
    .filter(Boolean);
  return { key: tokens.join(''), tokens: new Set(tokens) };
}

/** تشابه الأسماء: تطابق المفتاح، أو تشابه الكلمات (Jaccard ≥ 0.8) مع كلمتين على الأقل. */
function _stockNamesSimilar_(a, b) {
  if (!a.key || !b.key) return false;
  if (a.key === b.key) return true;
  if (a.tokens.size < 2 || b.tokens.size < 2) return false;
  let shared = 0;
  a.tokens.forEach(token => {
    if (b.tokens.has(token)) shared++;
  });
  const union = a.tokens.size + b.tokens.size - shared;
  return union > 0 && shared / union >= 0.8;
}

function _stockDuplicateMember_(product) {
  return {
    code: String(product.code || ''),
    name: String(product.name || ''),
    quantity: Number(product.quantity || 0),
  };
}

/** يعيد المواد المكررة لرمز/اسم مرشح: تطابق رمز بعد التطبيع أو اسم مشابه. */
function _findStockDuplicates_(products, code, name) {
  const codeKey = _normalizeStockCode_(code);
  const nameInfo = _stockNameInfo_(name);
  const matches = [];
  products.forEach(product => {
    if (codeKey && _normalizeStockCode_(product.code) === codeKey) {
      matches.push(Object.assign({ match: 'code' }, _stockDuplicateMember_(product)));
      return;
    }
    if (nameInfo.key &&
        _stockNamesSimilar_(nameInfo, _stockNameInfo_(product.name))) {
      matches.push(Object.assign({ match: 'name' }, _stockDuplicateMember_(product)));
    }
  });
  return matches;
}

/** فحص تكرار شامل للمواد: مجموعات رموز متطابقة وأزواج أسماء متشابهة (للمدير). */
function _scanStockDuplicates_(products) {
  const byCode = {};
  products.forEach(product => {
    const key = _normalizeStockCode_(product.code);
    if (!key) return;
    (byCode[key] = byCode[key] || []).push(_stockDuplicateMember_(product));
  });
  const codeGroups = Object.keys(byCode)
    .filter(key => byCode[key].length > 1)
    .map(key => byCode[key])
    .slice(0, 200);

  const infos = [];
  products.forEach(product => {
    const info = _stockNameInfo_(product.name);
    if (info.key) {
      infos.push({ member: _stockDuplicateMember_(product), info: info });
    }
  });
  const buckets = {};
  const keysOf = info => ['#' + info.key].concat([...info.tokens]);
  infos.forEach((entry, index) => {
    keysOf(entry.info).forEach(key => {
      (buckets[key] = buckets[key] || []).push(index);
    });
  });
  const namePairs = [];
  infos.forEach((entry, index) => {
    if (namePairs.length >= 200) return;
    const candidates = new Set();
    keysOf(entry.info).forEach(key => {
      const bucket = buckets[key];
      if (bucket.length > 300) return;
      bucket.forEach(other => {
        if (other > index) candidates.add(other);
      });
    });
    candidates.forEach(other => {
      if (namePairs.length >= 200) return;
      if (_stockNamesSimilar_(entry.info, infos[other].info)) {
        namePairs.push([entry.member, infos[other].member]);
      }
    });
  });
  return {
    code_groups: codeGroups,
    name_pairs: namePairs,
    scanned_count: products.length,
    scanned_at: _now(),
  };
}

/** حد إعادة الطلب للمادة، و0 يعني أنه غير محدد. */
function _stockMinimumOf_(product) {
  const minimum = Number((product && product.minimum_stock) || 0);
  return Number.isFinite(minimum) && minimum > 0 ? minimum : 0;
}

/**
 * منخفض: إذا حُدد حد إعادة الطلب تُستخدم قيمته، وإلا فالمادة منخفضة عند أقل من 20.
 * يجب أن تطابق هذه القاعدة الدالة isLowStock في lib/models/stock_models.dart.
 */
function _isLowStock_(available, minimum) {
  if (!(available > 0)) return false;
  return minimum > 0 ? available <= minimum : available < 20;
}

/** الكمية المتاحة للبيع للمادة، وتعتمد على ملخص الحجوزات إن وُجد. */
function _availableForSaleOf_(product, summaryByCode) {
  const summary = (summaryByCode && summaryByCode[String(product.code)]) || {};
  return Number(
    summary.available_for_sale != null
      ? summary.available_for_sale
      : product.quantity || 0
  );
}

/** التعريف الوحيد للمخزون المنخفض في لوحة المعلومات والمخزون وتنبيه الاعتماد. */
function _isProductLowStock_(product, summaryByCode) {
  return _isLowStock_(_availableForSaleOf_(product, summaryByCode), _stockMinimumOf_(product));
}

const RESERVATION_SUMMARY_CACHE_KEY_ = 'reservation_summary_v1';
const RESERVATION_SUMMARY_CACHE_SECONDS_ = 30;

/** ملخص قصير العمر للقراءات فقط؛ لا يُستخدم في مسارات التحقق قبل الكتابة. */
function _cachedReservationSummaryByCode_() {
  try {
    const cached = CacheService.getScriptCache().get(RESERVATION_SUMMARY_CACHE_KEY_);
    if (cached) return JSON.parse(cached);
  } catch (error) {
    Logger.log('reservation summary cache read skipped: ' + error);
  }
  const summary = _reservationSummaryByCode_();
  try {
    const json = JSON.stringify(summary);
    if (json.length < 95000) {
      CacheService.getScriptCache().put(
        RESERVATION_SUMMARY_CACHE_KEY_, json, RESERVATION_SUMMARY_CACHE_SECONDS_
      );
    }
  } catch (error) {
    Logger.log('reservation summary cache write skipped: ' + error);
  }
  return summary;
}


/**
 * تحديد حد إعادة الطلب لمادة (للمدير فقط). القيمة 0 تلغي الحد.
 */
function _handleUpdateProductMinimum_(body, user) {
  _needRole(user, ['admin']);
  const code = String(body.code || '').trim();
  const rawMinimum = body.minimum_stock;
  const minimum = rawMinimum == null || String(rawMinimum).trim() === ''
    ? 0
    : Number(rawMinimum);
  if (!code || !Number.isFinite(minimum) || minimum < 0) {
    throw _apiError(
      'INVALID_MINIMUM_STOCK',
      'رمز المادة وحد إعادة الطلب (رقم غير سالب) مطلوبان',
      false
    );
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) {
    throw _apiError('BUSY', 'المخزون قيد التحديث، حاول مجدداً', true);
  }
  let product;
  let previousMinimum = 0;
  try {
    _requireColumns_('Products', ['code', 'name', 'minimum_stock']);
    _ensureProductVersionColumn_(_ss().getSheetByName('Products'));
    product = _all('Products').find(row => String(row.code) === code);
    if (!product) throw _apiError('PRODUCT_NOT_FOUND', 'المنتج غير موجود', false);
    previousMinimum = _stockMinimumOf_(product);
    _updateByField('Products', 'code', code, {
      minimum_stock: minimum,
      version: (Number(product.version) || 0) + 1,
      updated_at: _now(),
      updated_by: user.user_id || '',
    });
    SpreadsheetApp.flush();
  } finally {
    lock.releaseLock();
  }
  writeAudit({
    action: 'PRODUCT_MINIMUM_STOCK_UPDATED',
    entity: 'Products',
    entity_id: code,
    entity_label: String(product.name || code),
    old_value: { minimum_stock: previousMinimum },
    new_value: { minimum_stock: minimum },
    status: 'success',
  }, user);
  return { success: true, code: code, minimum_stock: minimum };
}

/**
 * صفحة مخزون مرقّمة (50 مادة افتراضياً، 100 كحد أقصى).
 * يُرجع المواد من ورقة Products فقط لأنها المصدر الوحيد لتعديل الكميات.
 */
function _handleGetStockPage_(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'warehouse']);
  _requireColumns_('Products', ['code', 'name', 'quantity']);
  const page = Math.max(1, Math.floor(Number(body.page) || 1));
  const pageSize = Math.min(100, Math.max(1, Math.floor(Number(body.page_size) || 50)));
  const filter = String(body.filter || 'all');
  const sort = String(body.sort || 'name');
  const group = _normalizeSearchText_(body.group || '');
  const rawQuery = String(body.q || '');
  const queryText = _normalizeSearchText_(rawQuery);
  const queryKey = _normalizeStockCode_(rawQuery);
  const summaryByCode = _cachedReservationSummaryByCode_();

  const rows = _all('Products').map(product => {
    const code = String(product.code || '');
    const summary = summaryByCode[code] || {};
    const available = _availableForSaleOf_(product, summaryByCode);
    return {
      product: product,
      available: available,
      reserved: Number(summary.reserved_quantity || 0),
      out: available <= 0,
      low: _isProductLowStock_(product, summaryByCode),
      codeKey: _normalizeStockCode_(code),
      nameKey: _normalizeStockCode_(product.name),
      groupText: _normalizeSearchText_(product.group),
    };
  });

  const filtered = rows.filter(row => {
    if (queryKey || queryText) {
      const hit =
        (queryKey && (row.codeKey.includes(queryKey) || row.nameKey.includes(queryKey))) ||
        (queryText && row.groupText.includes(queryText));
      if (!hit) return false;
    }
    if (group && row.groupText !== group) return false;
    if (filter === 'out') return row.out;
    if (filter === 'low') return row.low;
    if (filter === 'reserved') return row.reserved > 0;
    return true;
  });

  const sorters = {
    name: (a, b) => String(a.product.name || '').localeCompare(String(b.product.name || '')),
    code: (a, b) => a.codeKey.localeCompare(b.codeKey),
    quantity: (a, b) => a.available - b.available,
    updated: (a, b) => String(b.product.updated_at || '').localeCompare(String(a.product.updated_at || '')),
  };
  filtered.sort(sorters[sort] || sorters.name);

  const total = filtered.length;
  const start = (page - 1) * pageSize;
  const slice = filtered.slice(start, start + pageSize);
  const imageMaps = _buildImageIndexMaps_(_all('Product_Images'));
  const canViewWholesale = _canViewWholesalePrices_(user);
  const items = slice.map(row => {
    const product = row.product;
    const imgData = _findIndexedProductImage_(product, imageMaps);
    const item = _serializeProductForRole(
      product,
      user.role,
      imgData ? imgData.image_url : '',
      '',
      canViewWholesale,
      imgData
    );
    _applyInventorySummaryForRole_(item, product, user.role, summaryByCode);
    item.stock_status = row.out ? 'out' : (row.low ? 'low' : 'ok');
    item.minimum_stock = _stockMinimumOf_(product);
    return item;
  });

  const summary = rows.reduce((acc, row) => {
    acc.total_products++;
    if (row.out) acc.out_of_stock++;
    if (row.low) acc.low_stock++;
    if (row.reserved > 0) acc.reserved_products++;
    return acc;
  }, { total_products: 0, out_of_stock: 0, low_stock: 0, reserved_products: 0 });

  return {
    items: items,
    total: total,
    page: page,
    page_size: pageSize,
    has_more: start + pageSize < total,
    summary: summary,
  };
}

/**
 * فحص التكرار: mode = 'candidate' (افتراضي) لرمز/اسم مرشح، و'scan' (للمدير) لفحص كل المواد.
 */
function _handleCheckStockDuplicates_(body, user) {
  const mode = String(body.mode || 'candidate');
  if (mode === 'scan') {
    _needRole(user, ['admin']);
    return _scanStockDuplicates_(_all('Products'));
  }
  _needRole(user, ['admin', 'manager', 'accountant', 'warehouse']);
  const code = String(body.code || '').trim();
  const name = String(body.name || '').trim();
  if (!code && !name) {
    throw _apiError('INVALID_PRODUCT', 'رمز المادة أو اسمها مطلوب للفحص', false);
  }
  return {
    duplicates: _findStockDuplicates_(_all('Products'), code, name).slice(0, 20),
  };
}

/* ---------- دفعات تعديل المخزون (Stock_Batches) ---------- */
const STOCK_BATCH_MAX_ITEMS_ = 200;
const STOCK_BATCH_OPERATIONS_ = ['set', 'add', 'subtract'];
const STOCK_BATCH_CONFLICT_POLICIES_ = ['abort', 'server', 'client'];
const STOCK_BATCH_SUBMIT_ROLES_ = ['admin', 'manager', 'warehouse'];
const STOCK_BATCH_VIEW_ROLES_ = ['admin', 'manager', 'warehouse'];

function _handleCreateStocktakeSession_(body, user) {
  _needRole(user, STOCK_BATCH_SUBMIT_ROLES_);
  const requestId = String(body.request_id || '').trim();
  const note = String(body.note || '').trim();
  const rawItems = Array.isArray(body.items) ? body.items : [];
  if (!requestId) {
    throw _apiError('REQUEST_ID_REQUIRED', 'معرّف طلب الجرد مطلوب', false);
  }
  if (note.length < 2 || note.length > 500) {
    throw _apiError('INVALID_STOCKTAKE_NOTE', 'سبب الجرد غير صالح', false);
  }
  if (!rawItems.length || rawItems.length > STOCK_BATCH_MAX_ITEMS_) {
    throw _apiError(
      'INVALID_STOCKTAKE_ITEMS',
      'يجب أن يحتوي الجرد على مادة واحدة على الأقل وألا يتجاوز 200 مادة',
      false
    );
  }

  const seen = new Set();
  const items = rawItems.map((source, index) => {
    const item = source || {};
    const code = String(item.code || '').trim();
    const baseQuantity = item.base_quantity === '' || item.base_quantity == null
      ? NaN : Number(item.base_quantity);
    const countedQuantity = item.counted_quantity === '' || item.counted_quantity == null
      ? NaN : Number(item.counted_quantity);
    const expectedVersion = item.expected_version === '' || item.expected_version == null
      ? NaN : Number(item.expected_version);
    const targetField = String(item.target_field || 'physical_quantity').trim();
    if (!code || code.length > 100 || seen.has(code) ||
        !Number.isFinite(baseQuantity) ||
        !Number.isFinite(countedQuantity) || countedQuantity < 0 ||
        !Number.isInteger(expectedVersion) || expectedVersion < 0 ||
        targetField !== 'physical_quantity') {
      throw _apiError(
        'INVALID_STOCKTAKE_ITEM',
        'بيانات المادة رقم ' + (index + 1) + ' في الجرد غير صالحة أو مكررة',
        false
      );
    }
    seen.add(code);
    return {
      code: code,
      base_quantity: baseQuantity,
      counted_quantity: countedQuantity,
      expected_version: expectedVersion,
    };
  });
  const payloadHash = _digest(JSON.stringify({ note: note, items: items }));
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'المخزون قيد التحديث، حاول مجددًا', true);
  }
  let response = null;
  let audit = null;
  try {
    _ensureFeatureSheets_();
    _requireColumns_('Products', ['code', 'name', 'quantity']);
    _ensureProductVersionColumn_(_ss().getSheetByName('Products'));
    _requireColumns_('Products', ['version']);
    _requireColumns_('Stocktake_Sessions', [
      'stocktake_id', 'request_id', 'request_payload_hash', 'status',
      'requested_by', 'requested_by_name', 'requested_role', 'note',
      'item_count', 'difference_count', 'matched_count', 'conflict_count',
      'created_at',
    ]);
    _requireColumns_('Stocktake_Items', [
      'stocktake_id', 'request_id', 'request_payload_hash', 'item_index',
      'code', 'base_quantity', 'counted_quantity', 'difference',
      'server_quantity', 'current_difference', 'expected_version',
      'server_version', 'version_changed', 'product_found',
    ]);

    const existing = _all('Stocktake_Sessions').find(
      row => String(row.request_id) === requestId
    );
    if (existing) {
      if (String(existing.request_payload_hash || '') !== payloadHash) {
        throw _apiError(
          'REQUEST_ID_CONFLICT',
          'استُخدم معرّف طلب الجرد مع بيانات مختلفة',
          false
        );
      }
      response = {
        success: true,
        duplicate: true,
        stocktake_id: String(existing.stocktake_id || ''),
        status: String(existing.status || 'recorded'),
        item_count: Number(existing.item_count) || 0,
        difference_count: Number(existing.difference_count) || 0,
        matched_count: Number(existing.matched_count) || 0,
        conflict_count: Number(existing.conflict_count) || 0,
      };
    } else {
      const storedItems = _all('Stocktake_Items').filter(
        row => String(row.request_id) === requestId
      );
      if (storedItems.some(row =>
        String(row.request_payload_hash || '') !== payloadHash
      )) {
        throw _apiError(
          'REQUEST_ID_CONFLICT',
          'استُخدم معرّف طلب الجرد مع بيانات مختلفة',
          false
        );
      }
      const stocktakeId = storedItems.length
        ? String(storedItems[0].stocktake_id || '')
        : 'STK-' + Utilities.getUuid();
      const storedByIndex = {};
      storedItems.forEach(row => {
        const index = Number(row.item_index);
        if (!Number.isInteger(index) || index < 0 || index >= items.length ||
            storedByIndex[index]) {
          throw _apiError(
            'STOCKTAKE_RECORD_INVALID',
            'سجل الجرد المحفوظ غير متوافق مع الطلب',
            false
          );
        }
        storedByIndex[index] = row;
      });
      const productsByCode = Object.create(null);
      const duplicateCodes = new Set();
      _all('Products').forEach(product => {
        const code = String(product.code || '').trim();
        if (Object.prototype.hasOwnProperty.call(productsByCode, code)) {
          duplicateCodes.add(code);
        }
        productsByCode[code] = product;
      });
      const missingRows = [];
      items.forEach((item, index) => {
        if (storedByIndex[index]) return;
        const product = productsByCode[item.code] || null;
        const difference = item.counted_quantity - item.base_quantity;
        const serverQuantity = product ? Number(product.quantity) : NaN;
        const serverVersion = product ? Number(product.version) || 0 : null;
        const productFound = product !== null;
        const versionChanged = !productFound || duplicateCodes.has(item.code) ||
          !Number.isFinite(serverQuantity) ||
          item.expected_version !== serverVersion ||
          item.base_quantity !== serverQuantity;
        missingRows.push({
          stocktake_id: stocktakeId,
          request_id: _sheetLiteralText_(requestId),
          request_payload_hash: payloadHash,
          item_index: index,
          code: _sheetLiteralText_(item.code),
          base_quantity: item.base_quantity,
          counted_quantity: item.counted_quantity,
          difference: difference,
          server_quantity: Number.isFinite(serverQuantity) ? serverQuantity : null,
          current_difference: Number.isFinite(serverQuantity)
            ? item.counted_quantity - serverQuantity : null,
          expected_version: item.expected_version,
          server_version: serverVersion,
          version_changed: versionChanged,
          product_found: productFound,
        });
      });
      if (missingRows.length) {
        _appendStocktakeItemRows_(missingRows);
      }
      const recordedItems = _all('Stocktake_Items')
        .filter(row => String(row.request_id) === requestId)
        .sort((a, b) => Number(a.item_index) - Number(b.item_index));
      if (recordedItems.length !== items.length) {
        throw _apiError(
          'STOCKTAKE_RECORD_INCOMPLETE',
          'لم تكتمل كتابة تفاصيل الجرد؛ أعد المحاولة بالطلب نفسه',
          true
        );
      }
      const differenceCount = recordedItems.filter(
        row => Number(row.difference) !== 0
      ).length;
      const matchedCount = recordedItems.length - differenceCount;
      const conflictCount = recordedItems.filter(
        row => row.version_changed === true ||
          String(row.version_changed).toLowerCase() === 'true'
      ).length;
      const status = conflictCount > 0
        ? 'recorded_with_conflicts' : 'recorded';
      const createdAt = _now();
      _add('Stocktake_Sessions', {
        stocktake_id: stocktakeId,
        request_id: _sheetLiteralText_(requestId),
        request_payload_hash: payloadHash,
        status: status,
        requested_by: user.user_id || '',
        requested_by_name: _sheetLiteralText_(
          user.full_name || user.username || ''
        ),
        requested_role: _normalizeRole(user.role),
        note: _sheetLiteralText_(note),
        item_count: recordedItems.length,
        difference_count: differenceCount,
        matched_count: matchedCount,
        conflict_count: conflictCount,
        created_at: createdAt,
      });
      response = {
        success: true,
        duplicate: false,
        stocktake_id: stocktakeId,
        status: status,
        item_count: recordedItems.length,
        difference_count: differenceCount,
        matched_count: matchedCount,
        conflict_count: conflictCount,
      };
      audit = {
        action: 'STOCKTAKE_SESSION_RECORDED',
        entity: 'Stocktake_Sessions',
        entity_id: stocktakeId,
        entity_label: recordedItems.length + ' مادة',
        new_value: {
          status: status,
          item_count: recordedItems.length,
          difference_count: differenceCount,
          matched_count: matchedCount,
          conflict_count: conflictCount,
        },
        status: 'success',
        notes: _sheetLiteralText_(note),
      };
    }
  } finally {
    lock.releaseLock();
  }
  if (audit) writeAudit(audit, user);
  return response;
}

function _appendStocktakeItemRows_(rows) {
  if (!rows.length) return;
  const sheet = _ss().getSheetByName('Stocktake_Items');
  if (!sheet) throw new Error('الجدول غير موجود: Stocktake_Items');
  const headers = _getHeaders('Stocktake_Items');
  const values = rows.map(row => headers.map(header => row[header] ?? ''));
  sheet.getRange(
    sheet.getLastRow() + 1,
    1,
    values.length,
    headers.length
  ).setValues(values);
}

function _parseStockBatchItems_(body) {
  const raw = Array.isArray(body.items) ? body.items : [];
  if (!raw.length) {
    throw _apiError('STOCK_BATCH_EMPTY', 'لا توجد مواد في الدفعة', false);
  }
  if (raw.length > STOCK_BATCH_MAX_ITEMS_) {
    throw _apiError(
      'STOCK_BATCH_TOO_LARGE',
      'عدد المواد في الدفعة يتجاوز الحد المسموح (' + STOCK_BATCH_MAX_ITEMS_ + ')',
      false
    );
  }
  return raw.map(item => {
    const source = item || {};
    const quantityRaw = source.quantity;
    const expectedRaw = source.expected_version;
    const baseRaw = source.base_quantity;
    return {
      code: String(source.code || '').trim(),
      operation: String(source.operation || 'set').trim(),
      target_field: String(source.target_field || 'physical_quantity').trim(),
      quantity: quantityRaw === '' || quantityRaw == null
        ? NaN : Number(quantityRaw),
      base_quantity: baseRaw === undefined || baseRaw === null
        ? null : baseRaw === '' ? NaN : Number(baseRaw),
      expected_version: expectedRaw === '' || expectedRaw == null
        ? null : Number(expectedRaw),
      reason: String(source.reason || '').trim(),
    };
  });
}

function _validateStockBatchItems_(items) {
  const errors = [];
  const seen = new Set();
  items.forEach((item, index) => {
    const line = 'سطر ' + (index + 1) + ': ';
    if (!item.code) {
      errors.push({ index: index, code: '', message: line + 'رمز المادة مطلوب' });
    } else if (seen.has(item.code)) {
      errors.push({
        index: index,
        code: item.code,
        message: line + 'المادة ' + item.code + ' مكررة في الدفعة',
      });
    } else {
      seen.add(item.code);
    }
    if (STOCK_BATCH_OPERATIONS_.indexOf(item.operation) < 0) {
      errors.push({ index: index, code: item.code, message: line + 'نوع التعديل غير صالح' });
    }
    if ((item.target_field || 'physical_quantity') !== 'physical_quantity') {
      errors.push({
        index: index,
        code: item.code,
        message: line + 'تعديل المعزول أو التالف غير متاح حاليًا من سلة المخزون',
      });
    }
    if (!Number.isFinite(item.quantity) || item.quantity < 0) {
      errors.push({
        index: index,
        code: item.code,
        message: line + 'الكمية يجب أن تكون رقمًا غير سالب',
      });
    }
    if (item.base_quantity != null && !Number.isFinite(item.base_quantity)) {
      errors.push({
        index: index,
        code: item.code,
        message: line + 'رصيد لقطة المادة غير صالح',
      });
    }
    if (item.reason.length < 2) {
      errors.push({ index: index, code: item.code, message: line + 'سبب التعديل مطلوب' });
    }
  });
  return errors;
}

/**
 * يحسب نتيجة الدفعة دون كتابة. الحقل allowReservedShortage يسمح للمدير
 * بأن تنخفض الكمية المتاحة (الكمية - المحجوز) إلى ما دون الصفر.
 */
function _planStockBatch_(items, products, reservations, options) {
  const productByCode = Object.create(null);
  const duplicateCodes = new Set();
  products.forEach(product => {
    const code = String(product.code || '').trim();
    if (Object.prototype.hasOwnProperty.call(productByCode, code)) {
      duplicateCodes.add(code);
    }
    productByCode[code] = product;
  });
  const plan = { lines: [], conflicts: [], errors: [] };
  items.forEach((item, index) => {
    const product = productByCode[item.code];
    if (duplicateCodes.has(item.code)) {
      plan.errors.push({
        index: index,
        code: item.code,
        message: 'رمز المادة ' + item.code + ' مكرر في المخزون',
      });
      return;
    }
    if (!product) {
      plan.errors.push({
        index: index,
        code: item.code,
        message: 'المادة ' + item.code + ' غير موجودة',
      });
      return;
    }
    const name = String(product.name || item.code);
    const version = Number(product.version) || 0;
    const current = Number(product.quantity) || 0;
    if (options.conflictPolicy !== 'client' &&
        ((item.expected_version != null &&
          item.expected_version !== version) ||
         (item.base_quantity != null && item.base_quantity !== current))) {
      plan.conflicts.push({
        index: index,
        code: item.code,
        name: name,
        expected_version: item.expected_version,
        server_version: version,
        server_quantity: current,
      });
      return;
    }
    let next;
    if (item.operation === 'set') {
      next = item.quantity;
    } else if (item.operation === 'add') {
      next = current + item.quantity;
    } else {
      next = current - item.quantity;
    }
    const unavailable =
      (Number(product.isolated_quantity) || 0) +
      (Number(product.damaged_quantity) || 0);
    const reserved = reservations && reservations[item.code]
      ? Number(reservations[item.code].reserved_quantity) || 0
      : 0;
    let message = '';
    if (next < 0) {
      message = 'الكمية لا يمكن أن تكون سالبة';
    } else if (next < unavailable - 0.000001) {
      message = 'لا يمكن أن تقل الكمية عن المعزول والتالف (' + unavailable + ')';
    } else if (!options.allowReservedShortage && next < reserved) {
      message = 'الكمية لا تكفي للمحجوز بالطلبات المعتمدة (' + reserved + ')';
    }
    if (message) {
      plan.errors.push({ index: index, code: item.code, name: name, message: 'المادة ' + name + ': ' + message });
      return;
    }
    plan.lines.push({
      index: index,
      code: item.code,
      name: name,
      operation: item.operation,
      reason: item.reason,
      quantity: item.quantity,
      previous_quantity: current,
      next_quantity: next,
      delta: next - current,
      version: version,
    });
  });
  return plan;
}

function _previewStockBatch_(items, conflictPolicy, allowReservedShortage) {
  const products = _all('Products');
  const reservations = _reservationSummaryByCode_();
  return _planStockBatch_(items, products, reservations, {
    conflictPolicy: conflictPolicy,
    allowReservedShortage: allowReservedShortage,
  });
}

function _writeStockBatchLines_(sheet, lines, batchId, requestId, user) {
  const values = sheet.getDataRange().getValues();
  const headers = values[0].map(h => String(h).trim());
  const codeIdx = headers.indexOf('code');
  const qtyIdx = headers.indexOf('quantity');
  const versionIdx = headers.indexOf('version');
  const updatedIdx = headers.indexOf('updated_at');
  const updatedByIdx = headers.indexOf('updated_by');
  const minimumIdx = headers.indexOf('minimum_stock');
  const rowByCode = {};
  for (let r = 1; r < values.length; r++) {
    rowByCode[String(values[r][codeIdx])] = r;
  }
  const now = _now();
  const crossedMinimum = [];
  lines.forEach(line => {
    const r = rowByCode[line.code];
    const row = values[r];
    const minimum = minimumIdx >= 0 ? _stockMinimumOf_({ minimum_stock: row[minimumIdx] }) : 0;
    if (minimum > 0 && line.previous_quantity >= minimum && line.next_quantity < minimum) {
      crossedMinimum.push({ code: line.code, name: line.name });
    }
    row[qtyIdx] = line.next_quantity;
    if (versionIdx >= 0) row[versionIdx] = (Number(row[versionIdx]) || 0) + 1;
    if (updatedIdx >= 0) row[updatedIdx] = now;
    if (updatedByIdx >= 0) row[updatedByIdx] = user.user_id || '';
    sheet.getRange(r + 1, 1, 1, headers.length).setValues([row]);
    if (line.delta !== 0) {
      _add('Inventory_Movements', {
        movement_id: generateId('MOV', 1, true),
        code: line.code,
        type: line.delta > 0 ? 'receipt' : 'adjustment',
        quantity: Math.abs(line.delta),
        delta: line.delta,
        note: line.reason,
        created_by: user.user_id || '',
        created_at: now,
        reference_id: batchId,
        client_request_id: requestId,
      });
    }
  });
  return crossedMinimum;
}

/** يطبّق الدفعة داخل القفل. يجب استدعاؤها بعد التحقق من الصلاحية. */
function _commitStockBatch_(ctx) {
  const shapeErrors = _validateStockBatchItems_(ctx.items);
  if (shapeErrors.length) {
    return { status: 'rejected_validation', batch_id: ctx.batchId, errors: shapeErrors, conflicts: [], applied: [] };
  }
  const plan = _previewStockBatch_(
    ctx.items, ctx.conflictPolicy, ctx.allowReservedShortage
  );
  if (plan.errors.length) {
    return { status: 'rejected_validation', batch_id: ctx.batchId, errors: plan.errors, conflicts: [], applied: [] };
  }
  if (plan.conflicts.length && (ctx.conflictPolicy === 'abort' || !plan.lines.length)) {
    return { status: 'conflict', batch_id: ctx.batchId, errors: [], conflicts: plan.conflicts, applied: [] };
  }
  if (typeof ctx.beforeApply === 'function') ctx.beforeApply();
  const crossedMinimum = _writeStockBatchLines_(
    _ss().getSheetByName('Products'), plan.lines, ctx.batchId, ctx.requestId, ctx.user
  );
  if (crossedMinimum.length) {
    const names = crossedMinimum.slice(0, 5).map(item => item.name).join('، ');
    _sendNotificationToRoles(
      'admin,accountant',
      'تنبيه انخفاض المخزون',
      'انخفض مخزون ' + crossedMinimum.length + ' مادة عن حد إعادة الطلب: ' + names + '.',
      'alert.low_stock',
      ctx.batchId,
      { high_priority: true, batch_id: ctx.batchId },
      true
    );
  }
  return {
    status: plan.conflicts.length ? 'partially_applied' : 'applied',
    batch_id: ctx.batchId,
    errors: [],
    conflicts: plan.conflicts,
    applied: plan.lines.map(line => ({
      index: line.index,
      code: line.code,
      name: line.name,
      operation: line.operation,
      quantity: line.quantity,
      previous_quantity: line.previous_quantity,
      next_quantity: line.next_quantity,
      delta: line.delta,
    })),
  };
}

function _stockBatchSucceeded_(status) {
  return status === 'applied' || status === 'partially_applied' || status === 'pending';
}

/**
 * حالة تُكتب قبل تعديل المخزون؛ إن بقيت كما هي فالتطبيق توقف في منتصفه ويحتاج مراجعة يدوية.
 */
const STOCK_BATCH_APPLYING_ = 'applying';


function _parseStockBatchStored_(row) {
  let parsed = {};
  try {
    parsed = JSON.parse(row.items_json || '{}') || {};
  } catch (error) {
    parsed = {};
  }
  return {
    items: Array.isArray(parsed.items) ? parsed.items : [],
    conflict_policy: STOCK_BATCH_CONFLICT_POLICIES_.indexOf(parsed.conflict_policy) >= 0
      ? parsed.conflict_policy : 'abort',
  };
}

function _stockBatchReplay_(row) {
  let stored = {};
  try {
    stored = JSON.parse(row.result_json || '{}') || {};
  } catch (error) {
    stored = {};
  }
  const status = String(row.status || '');
  return Object.assign({}, stored, {
    success: _stockBatchSucceeded_(status),
    batch_id: String(row.batch_id || ''),
    status: status,
    duplicate: true,
    needs_review: status === STOCK_BATCH_APPLYING_,
  });
}

function _serializeStockBatchRow_(row) {
  const stored = _parseStockBatchStored_(row);
  return {
    batch_id: String(row.batch_id || ''),
    request_id: String(row.request_id || ''),
    status: String(row.status || ''),
    requested_by: String(row.requested_by || ''),
    requested_by_name: String(row.requested_by_name || ''),
    requested_role: String(row.requested_role || ''),
    note: String(row.note || ''),
    item_count: Number(row.item_count) || 0,
    conflict_policy: stored.conflict_policy,
    items: stored.items,
    created_at: String(row.created_at || ''),
    decided_by: String(row.decided_by || ''),
    decided_at: String(row.decided_at || ''),
    decision_note: String(row.decision_note || ''),
  };
}

function _handleUpdateStockBatch_(body, user) {
  _needRole(user, STOCK_BATCH_SUBMIT_ROLES_);
  const role = _normalizeRole(user.role);
  const isAdmin = role === 'admin';
  const requestId = String(body.request_id || '').trim();
  if (!requestId) {
    throw _apiError('REQUEST_ID_REQUIRED', 'معرّف الطلب مطلوب', false);
  }
  const conflictPolicy = STOCK_BATCH_CONFLICT_POLICIES_.indexOf(body.conflict_policy) >= 0
    ? body.conflict_policy : 'abort';
  const note = String(body.note || '').trim();
  if (conflictPolicy === 'client' && !isAdmin) {
    throw _apiError(
      'CONFLICT_POLICY_FORBIDDEN',
      'تجاهل التعارض (client) متاح للمدير العام فقط',
      false
    );
  }
  const items = _parseStockBatchItems_(body);
  const shapeErrors = _validateStockBatchItems_(items);
  if (shapeErrors.length) {
    return { success: false, status: 'rejected_validation', errors: shapeErrors, conflicts: [], applied: [] };
  }
  const allowReservedShortage = isAdmin && body.allow_negative === true;

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'المخزون قيد التحديث، حاول مجددًا', true);
  }
  let response = null;
  let audit = null;
  try {
    _ensureFeatureSheets_();
    _requireColumns_('Products', ['code', 'quantity', 'isolated_quantity', 'damaged_quantity']);
    _ensureProductVersionColumn_(_ss().getSheetByName('Products'));
    _requireColumns_('Stock_Batches', ['batch_id', 'request_id', 'status', 'result_json']);

    const replayRow = _all('Stock_Batches').find(
      row => String(row.request_id) === requestId
    );
    if (replayRow) {
      response = _stockBatchReplay_(replayRow);
    } else {
      const batchId = 'SBT-' + Utilities.getUuid();
      const submitter = {
        requested_by: user.user_id || '',
        requested_by_name: String(user.full_name || user.username || ''),
        requested_role: role,
      };
      if (!isAdmin) {
        const plan = _previewStockBatch_(items, conflictPolicy, false);
        if (plan.errors.length) {
          response = { success: false, status: 'rejected_validation', errors: plan.errors, conflicts: [], applied: [] };
        } else if (plan.conflicts.length && conflictPolicy === 'abort') {
          response = { success: false, status: 'conflict', errors: [], conflicts: plan.conflicts, applied: [] };
        } else {
          const pendingResult = { status: 'pending', batch_id: batchId, errors: [], conflicts: [], applied: [] };
          _add('Stock_Batches', Object.assign({
            batch_id: batchId,
            request_id: requestId,
            status: 'pending',
            note: note,
            item_count: items.length,
            items_json: JSON.stringify({ items: items, conflict_policy: conflictPolicy }),
            result_json: JSON.stringify(pendingResult),
            created_at: _now(),
            decided_by: '',
            decided_at: '',
            decision_note: '',
          }, submitter));
          response = Object.assign({}, pendingResult, { success: true });
          audit = {
            action: 'STOCK_BATCH_SUBMITTED',
            entity: 'Products',
            entity_id: batchId,
            entity_label: items.length + ' مادة',
            new_value: items.map(item => ({ code: item.code, operation: item.operation, quantity: item.quantity })),
            status: 'success',
            notes: note,
          };
        }
      } else {
        const outcome = _commitStockBatch_({
          items: items,
          conflictPolicy: conflictPolicy,
          allowReservedShortage: allowReservedShortage,
          user: user,
          batchId: batchId,
          requestId: requestId,
          beforeApply: () => _add('Stock_Batches', Object.assign({
            batch_id: batchId,
            request_id: requestId,
            status: STOCK_BATCH_APPLYING_,
            note: note,
            item_count: items.length,
            items_json: JSON.stringify({ items: items, conflict_policy: conflictPolicy }),
            result_json: JSON.stringify({ status: STOCK_BATCH_APPLYING_, batch_id: batchId, errors: [], conflicts: [], applied: [] }),
            created_at: _now(),
            decided_by: user.user_id || '',
            decided_at: _now(),
            decision_note: '',
          }, submitter)),
        });
        if (_stockBatchSucceeded_(outcome.status)) {
          _updateByField('Stock_Batches', 'batch_id', batchId, {
            status: outcome.status,
            result_json: JSON.stringify(outcome),
            decided_at: _now(),
          });
        }
        response = Object.assign({}, outcome, { success: _stockBatchSucceeded_(outcome.status) });
        audit = _stockBatchAuditEntry_(outcome, items, note);
      }
    }
  } finally {
    lock.releaseLock();
  }
  if (audit) writeAudit(audit, user);
  return response;
}

function _stockBatchAuditEntry_(outcome, items, note) {
  if (!_stockBatchSucceeded_(outcome.status) || outcome.status === 'pending') {
    return {
      action: 'STOCK_BATCH_FAILED',
      entity: 'Products',
      entity_id: outcome.batch_id || '',
      entity_label: items.length + ' مادة',
      new_value: { status: outcome.status },
      status: 'failed',
      notes: note,
    };
  }
  return {
    action: 'STOCK_BATCH_APPLIED',
    entity: 'Products',
    entity_id: outcome.batch_id || '',
    entity_label: items.length + ' مادة',
    old_value: (outcome.applied || []).map(line => ({ code: line.code, quantity: line.previous_quantity })),
    new_value: (outcome.applied || []).map(line => ({ code: line.code, quantity: line.next_quantity })),
    status: 'success',
    notes: note,
  };
}

const STOCK_UNDO_WINDOW_MS_ = 24 * 60 * 60 * 1000;

function _stockBatchTimeMs_(value) {
  if (value instanceof Date) return value.getTime();
  return Date.parse(String(value || ''));
}

/**
 * تراجع المدير عن آخر دفعة مطبّقة (ضمن يوم واحد) بشرط ألا تكون كميات المواد
 * قد تغيّرت منذ تطبيقها، وإلا يُرفض التراجع دون تعديل أي شيء.
 */
function _handleUndoStockBatch_(body, user) {
  _needRole(user, ['admin']);
  const requestedId = String(body.batch_id || '').trim();
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'المخزون قيد التحديث، حاول مجددًا', true);
  }
  let response = null;
  let batchId = '';
  let reversed = [];
  try {
    _ensureFeatureSheets_();
    _requireColumns_('Products', ['code', 'quantity', 'isolated_quantity', 'damaged_quantity']);
    _ensureProductVersionColumn_(_ss().getSheetByName('Products'));
    _requireColumns_('Stock_Batches', ['batch_id', 'status', 'result_json', 'created_at', 'decided_at']);

    const latest = _all('Stock_Batches')
      .filter(row => String(row.status) === 'applied' || String(row.status) === 'partially_applied')
      .sort((a, b) => String(b.created_at).localeCompare(String(a.created_at)))[0];
    if (!latest) {
      throw _apiError('NOTHING_TO_UNDO', 'لا توجد دفعة مطبّقة للتراجع عنها', false);
    }
    if (requestedId && requestedId !== String(latest.batch_id)) {
      throw _apiError('UNDO_NOT_LATEST', 'يمكن التراجع عن آخر دفعة مطبّقة فقط', false);
    }
    const appliedAt = _stockBatchTimeMs_(latest.decided_at) || _stockBatchTimeMs_(latest.created_at);
    if (!Number.isFinite(appliedAt) || Date.now() - appliedAt > STOCK_UNDO_WINDOW_MS_) {
      throw _apiError('UNDO_EXPIRED', 'انتهت مهلة التراجع (24 ساعة)', false);
    }
    let stored = {};
    try {
      stored = JSON.parse(latest.result_json || '{}') || {};
    } catch (error) {
      stored = {};
    }
    const applied = Array.isArray(stored.applied) ? stored.applied : [];
    if (!applied.length) {
      throw _apiError('UNDO_NOT_AVAILABLE', 'لا توجد تفاصيل كافية للتراجع عن هذه الدفعة', false);
    }

    const products = _all('Products');
    const productByCode = {};
    products.forEach(product => { productByCode[String(product.code)] = product; });
    const changed = [];
    const lines = applied.map((line, index) => {
      const product = productByCode[String(line.code)];
      const current = product ? Number(product.quantity) || 0 : null;
      if (current === null || current !== Number(line.next_quantity)) {
        changed.push(String(line.name || line.code));
      }
      return {
        index: index,
        code: String(line.code),
        name: String(line.name || line.code),
        operation: 'set',
        reason: 'تراجع عن دفعة ' + String(latest.batch_id),
        quantity: Number(line.previous_quantity) || 0,
        previous_quantity: Number(line.next_quantity) || 0,
        next_quantity: Number(line.previous_quantity) || 0,
        delta: (Number(line.previous_quantity) || 0) - (Number(line.next_quantity) || 0),
      };
    });
    if (changed.length) {
      throw _apiError(
        'UNDO_CONFLICT',
        'تعذر التراجع لأن كميات بعض المواد تغيّرت بعد الدفعة: ' + changed.slice(0, 5).join('، '),
        false
      );
    }

    batchId = String(latest.batch_id);
    const undoBatchId = 'UND-' + Utilities.getUuid();
    _writeStockBatchLines_(_ss().getSheetByName('Products'), lines, undoBatchId, undoBatchId, user);
    reversed = lines.map(line => ({
      code: line.code,
      name: line.name,
      previous_quantity: line.previous_quantity,
      next_quantity: line.next_quantity,
    }));
    _updateByField('Stock_Batches', 'batch_id', batchId, {
      status: 'undone',
      decided_by: user.user_id || '',
      decided_at: _now(),
      decision_note: 'تراجع المدير',
    });
    response = { success: true, status: 'undone', batch_id: batchId, undo_batch_id: undoBatchId, reversed: reversed };
  } finally {
    lock.releaseLock();
  }
  writeAudit({
    action: 'STOCK_BATCH_UNDONE',
    entity: 'Products',
    entity_id: batchId,
    entity_label: reversed.length + ' مادة',
    old_value: reversed.map(line => ({ code: line.code, quantity: line.previous_quantity })),
    new_value: reversed.map(line => ({ code: line.code, quantity: line.next_quantity })),
    status: 'success',
  }, user);
  return response;
}

function _handleListStockBatches_(body, user) {
  _needRole(user, STOCK_BATCH_VIEW_ROLES_);
  const isAdmin = _normalizeRole(user.role) === 'admin';
  const statusFilter = String(body.status || 'all').trim();
  const page = Math.max(1, Math.floor(Number(body.page) || 1));
  const pageSize = Math.min(100, Math.max(1, Math.floor(Number(body.page_size) || 30)));
  if (!_ss().getSheetByName('Stock_Batches')) {
    return { items: [], total: 0, page: page, page_size: pageSize, has_more: false };
  }
  const rows = _all('Stock_Batches')
    .filter(row => isAdmin || String(row.requested_by) === String(user.user_id))
    .filter(row => statusFilter === 'all' || String(row.status) === statusFilter)
    .sort((a, b) => String(b.created_at).localeCompare(String(a.created_at)));
  const total = rows.length;
  const start = (page - 1) * pageSize;
  return {
    items: rows.slice(start, start + pageSize).map(_serializeStockBatchRow_),
    total: total,
    page: page,
    page_size: pageSize,
    has_more: start + pageSize < total,
  };
}

/**
 * سجل حركة مادة واحدة (الأحدث أولاً) مع القيمة السابقة والجديدة عند توفرها من الدفعة.
 */
function _movementSignedDelta_(row) {
  const stored = row.delta == null ? '' : String(row.delta).trim();
  if (stored !== '' && Number.isFinite(Number(stored))) return Number(stored);
  const qty = Number(row.quantity) || 0;
  return LEGACY_INBOUND_MOVEMENT_TYPES_.indexOf(String(row.type)) >= 0 ? qty : -qty;
}

const LEGACY_INBOUND_MOVEMENT_TYPES_ = ['receipt', 'sales_return', 'sale_void'];

function _handleGetStockHistory_(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'warehouse']);
  const code = String(body.code || '').trim();
  if (!code) {
    throw _apiError('INVALID_PRODUCT', 'رمز المادة مطلوب', false);
  }
  const page = Math.max(1, Math.floor(Number(body.page) || 1));
  const pageSize = Math.min(100, Math.max(1, Math.floor(Number(body.page_size) || 30)));

  const batchLines = {};
  _all('Stock_Batches').forEach(batch => {
    let applied = [];
    try {
      const result = JSON.parse(String(batch.result_json || '{}'));
      applied = Array.isArray(result.applied) ? result.applied : [];
    } catch (e) {
      applied = [];
    }
    applied.forEach(line => {
      if (String(line.code) === code) {
        batchLines[String(batch.batch_id) + '|' + code] = line;
      }
    });
  });

  const rows = _all('Inventory_Movements')
    .filter(row => String(row.code) === code)
    .sort((a, b) => String(b.created_at).localeCompare(String(a.created_at)));
  const total = rows.length;
  const start = (page - 1) * pageSize;
  const items = rows.slice(start, start + pageSize).map(row => {
    const qty = Number(row.quantity) || 0;
    const line = batchLines[String(row.reference_id) + '|' + code] || null;
    const prev = line ? Number(line.previous_quantity) : null;
    const next = line ? Number(line.next_quantity) : null;
    const delta = (line && isFinite(prev) && isFinite(next))
      ? next - prev
      : _movementSignedDelta_(row);
    return {
      movement_id: String(row.movement_id || ''),
      type: String(row.type || ''),
      delta: delta,
      reference_id: String(row.reference_id || ''),
      note: String(row.note || ''),
      created_by: String(row.created_by || ''),
      created_at: String(row.created_at || ''),
      previous_quantity: isFinite(prev) ? prev : null,
      next_quantity: isFinite(next) ? next : null,
    };
  });
  return {
    code: code,
    items: items,
    total: total,
    page: page,
    page_size: pageSize,
    has_more: start + pageSize < total,
  };
}

function _findPendingStockBatch_(batchId) {
  if (!batchId) {
    throw _apiError('BATCH_ID_REQUIRED', 'معرّف الدفعة مطلوب', false);
  }
  const row = _all('Stock_Batches').find(item => String(item.batch_id) === batchId);
  if (!row) throw _apiError('STOCK_BATCH_NOT_FOUND', 'الدفعة غير موجودة', false);
  if (String(row.status) === STOCK_BATCH_APPLYING_) {
    throw _apiError(
      'STOCK_BATCH_NEEDS_REVIEW',
      'تعذّر إكمال تطبيق هذه الدفعة سابقاً وتحتاج مراجعة يدوية قبل أي إجراء',
      false
    );
  }
  if (String(row.status) !== 'pending') {
    throw _apiError('STOCK_BATCH_NOT_PENDING', 'هذه الدفعة تمت معالجتها مسبقًا', false);
  }
  return row;
}

function _handleApproveStockBatch_(body, user) {
  _needRole(user, ['admin']);
  const batchId = String(body.batch_id || '').trim();
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'المخزون قيد التحديث، حاول مجددًا', true);
  }
  let response = null;
  let storedItems = [];
  try {
    _ensureFeatureSheets_();
    _requireColumns_('Products', ['code', 'quantity', 'isolated_quantity', 'damaged_quantity']);
    _ensureProductVersionColumn_(_ss().getSheetByName('Products'));
    _requireColumns_('Stock_Batches', ['batch_id', 'request_id', 'status', 'items_json', 'result_json']);
    const row = _findPendingStockBatch_(batchId);
    const stored = _parseStockBatchStored_(row);
    storedItems = stored.items;
    const nonAdminClientPolicy = stored.conflict_policy === 'client' &&
      String(row.requested_role || '') !== 'admin';
    const outcome = _commitStockBatch_({
      items: stored.items,
      conflictPolicy: nonAdminClientPolicy ? 'abort' : stored.conflict_policy,
      allowReservedShortage: user.role === 'admin' && body.allow_negative === true,
      user: user,
      batchId: batchId,
      requestId: String(row.request_id || batchId),
      beforeApply: () => _updateByField('Stock_Batches', 'batch_id', batchId, {
        status: STOCK_BATCH_APPLYING_,
        decided_by: user.user_id || '',
        decided_at: _now(),
      }),
    });
    const succeeded = _stockBatchSucceeded_(outcome.status);
    if (succeeded) {
      _updateByField('Stock_Batches', 'batch_id', batchId, {
        status: outcome.status,
        decided_by: user.user_id || '',
        decided_at: _now(),
        decision_note: String(body.decision_note || '').trim(),
        result_json: JSON.stringify(outcome),
      });
    }
    response = Object.assign({}, outcome, { success: succeeded });
  } finally {
    lock.releaseLock();
  }
  writeAudit(_stockBatchAuditEntry_(response, storedItems, ''), user);
  return response;
}

function _handleRejectStockBatch_(body, user) {
  _needRole(user, ['admin']);
  const batchId = String(body.batch_id || '').trim();
  const decisionNote = String(body.decision_note || '').trim();
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'المخزون قيد التحديث، حاول مجددًا', true);
  }
  try {
    _ensureFeatureSheets_();
    _requireColumns_('Stock_Batches', ['batch_id', 'status', 'decided_by', 'decided_at', 'decision_note']);
    _findPendingStockBatch_(batchId);
    _updateByField('Stock_Batches', 'batch_id', batchId, {
      status: 'rejected',
      decided_by: user.user_id || '',
      decided_at: _now(),
      decision_note: decisionNote,
    });
  } finally {
    lock.releaseLock();
  }
  writeAudit({
    action: 'STOCK_BATCH_REJECTED',
    entity: 'Products',
    entity_id: batchId,
    entity_label: 'رفض دفعة مخزون',
    status: 'success',
    notes: decisionNote,
  }, user);
  return { success: true, status: 'rejected', batch_id: batchId };
}

/** اسم ملف صورة المادة الآمن: أحرف إنكليزية وأرقام ومسافات و- و_ و. فقط. */
function _productImageBaseName_(code) {
  return String(code || '').trim()
    .replace(/[^A-Za-z0-9 _.\-]+/g, '_')
    .replace(/^[. ]+|[. ]+$/g, '')
    .slice(0, 100);
}

function _productImagesFolderId_() {
  return _requiredScriptProperty_('PRODUCT_IMAGES_FOLDER_ID');
}

/** يحفظ صورة PNG (بترميز base64) باسم رمز المادة بعد التحقق من التوقيع والحجم. ويسمح باستبدال ملف المادة نفسها فقط. */
function _savePngProductImage_(baseName, base64, ownFileId) {
  const bytes = Utilities.base64Decode(base64);
  const PNG_SIGNATURE = [137, 80, 78, 71, 13, 10, 26, 10];
  if (bytes.length > 5 * 1024 * 1024 ||
      PNG_SIGNATURE.some((value, index) => (bytes[index] & 0xff) !== value)) {
    throw _apiError('PRODUCT_IMAGE_INVALID', 'صورة المادة غير صالحة أو أكبر من 5 ميغابايت', false);
  }
  const fileName = baseName + '.png';
  try {
    const folder = DriveApp.getFolderById(_productImagesFolderId_());
    const sameName = folder.getFilesByName(fileName);
    while (sameName.hasNext()) {
      const existing = sameName.next();
      if (!ownFileId || existing.getId() !== String(ownFileId)) {
        throw _apiError('PRODUCT_IMAGE_NAME_EXISTS', 'توجد صورة بنفس اسم المادة مسبقاً', false);
      }
    }
    const file = folder.createFile(Utilities.newBlob(bytes, 'image/png', fileName));
    return { file_name: fileName, file_id: file.getId() };
  } catch (error) {
    if (error.code) throw error;
    throw _apiError('PRODUCT_IMAGE_ERROR', 'تعذر حفظ صورة المادة في Drive', true);
  }
}

/** يتحقق من بيانات المادة ويُرجع القيم المُنقّاة المشتركة بين الإضافة والتعديل. */
function _parseProductInput_(body) {
  const code = String(body.code || '').trim();
  const name = String(body.name || '').trim();
  const rawPrice = body.display_price ?? body.price;
  const priceProvided = rawPrice != null && String(rawPrice).trim() !== '';
  const price = Number(rawPrice ?? 0);
  const subGroup = String(body.sub_group || '').trim();
  const barcode = String(body.barcode || '').trim();
  const imageBase64 = String(body.image_base64 || '').trim();
  const imageBaseName = imageBase64 ? _productImageBaseName_(code) : '';
  const quantity = Number(body.quantity || 0);
  const currency = String(body.currency || 'USD').trim().toUpperCase();
  const origin = String(body.origin || '').trim();
  const notes = String(body.notes || '').trim();
  const oem = String(body.oem || '').trim();

  const unit1 = String(body.unit_1 || body.unit || '').trim();
  const unit2 = String(body.unit_2 || '').trim();
  const unit3 = String(body.unit_3 || '').trim();
  const normalizeUnitName = value =>
    String(value || '').trim().replace(/\s+/g, ' ').toLowerCase();
  const normalizedUnits = [unit1, unit2, unit3]
    .map(normalizeUnitName)
    .filter(Boolean);
  if (new Set(normalizedUnits).size !== normalizedUnits.length) {
    throw _apiError(
      'DUPLICATE_PRODUCT_UNIT',
      'يجب أن تكون أسماء وحدات المادة مختلفة',
      false
    );
  }
  const factor2 = unit2 ? Number(body.factor_2) : null;
  const factor3 = unit3 ? Number(body.factor_3) : null;
  const wholesalePrice = body.wholesale_price == null ||
      String(body.wholesale_price).trim() === ''
    ? ''
    : Number(body.wholesale_price);
  const quantityPrice = body.quantity_price == null ||
      String(body.quantity_price).trim() === ''
    ? ''
    : Number(body.quantity_price);
  const quantityThreshold = body.quantity_threshold == null ||
      String(body.quantity_threshold).trim() === ''
    ? ''
    : Number(body.quantity_threshold);
  const quantityUnit = String(body.quantity_unit || unit1).trim();
  const group = String(body.group || body.category || '').trim();
  if (!code || !name || !group || !unit1 || !priceProvided || !Number.isFinite(price) || price < 0 ||
      !Number.isFinite(quantity) || quantity < 0 ||
      !['USD', 'SYP'].includes(currency) ||
      origin.length > 100 || notes.length > 500 || oem.length > 100 ||
      !subGroup || (imageBase64 && !imageBaseName) ||
      (unit2 && (!Number.isFinite(factor2) || factor2 <= 0)) ||
      (unit3 && (!Number.isFinite(factor3) || factor3 <= 0)) ||
      (wholesalePrice !== '' &&
        (!Number.isFinite(wholesalePrice) || wholesalePrice < 0)) ||
      (quantityPrice !== '' &&
        (!Number.isFinite(quantityPrice) || quantityPrice < 0)) ||
      (quantityThreshold !== '' &&
        (!Number.isFinite(quantityThreshold) || quantityThreshold <= 0)) ||
      ((quantityPrice !== '' || quantityThreshold !== '') &&
        (quantityPrice === '' || quantityThreshold === '' ||
         ![unit1, unit2, unit3].filter(Boolean).includes(quantityUnit)))) {
    throw _apiError('INVALID_PRODUCT', 'بيانات المنتج غير صالحة', false);
  }
  return {
    code, name, price, subGroup, barcode, imageBase64, imageBaseName, quantity,
    unit1, unit2, unit3, factor2, factor3, wholesalePrice, quantityPrice,
    quantityThreshold, quantityUnit, group, currency,
    origin: _sheetLiteralText_(origin),
    notes: _sheetLiteralText_(notes),
    oem: _sheetLiteralText_(oem),
  };
}

function _handleCreateProduct(body, user) {
  _needRole(user, ['admin', 'accountant']);
  const {
    code, name, price, subGroup, barcode, imageBase64, imageBaseName, quantity,
    unit1, unit2, unit3, factor2, factor3, wholesalePrice, quantityPrice,
    quantityThreshold, quantityUnit, group, currency, origin, notes, oem
  } = _parseProductInput_(body);
  _ensureProductVersionColumn_(_ss().getSheetByName('Products'));
  _requireColumns_('Products', H.Products);
  const existingProducts = _all('Products');
  const duplicates = _findStockDuplicates_(existingProducts, code, name);
  const codeDuplicate = duplicates.find(item => item.match === 'code');
  if (codeDuplicate) {
    throw _apiError('PRODUCT_EXISTS', 'رمز المادة مستخدم مسبقًا', false, {
      existing_code: codeDuplicate.code,
      existing_name: codeDuplicate.name,
    });
  }
  if (barcode) {
    const barcodeDuplicate = existingProducts.find(
      product => String(product.barcode || '').trim() === barcode);
    if (barcodeDuplicate) {
      throw _apiError('PRODUCT_BARCODE_EXISTS', 'الباركود مستخدم مسبقًا', false, {
        existing_code: String(barcodeDuplicate.code || ''),
      });
    }
  }
  const nameDuplicate = duplicates.find(item => item.match === 'name');
  if (nameDuplicate) {
    throw _apiError(
      'PRODUCT_NAME_DUPLICATE',
      'اسم المادة موجود مسبقًا',
      false,
      { existing_code: nameDuplicate.code, existing_name: nameDuplicate.name }
    );
  }
  const imageFile = imageBase64 ? _savePngProductImage_(imageBaseName, imageBase64) : null;
  let productWritten = false;
  try {
    _add('Products', {
    code: code,
    name: name,
    image_name: imageFile ? imageFile.file_name : '',
    image_file_id: imageFile ? imageFile.file_id : '',
    group: group,
    origin: origin,
    unit_1: unit1,
    quantity: quantity,
    minimum_stock: Number(body.minimum_stock || 0),
    unit_2: unit2,
    factor_2: factor2 == null ? '' : factor2,
    unit_3: unit3,
    factor_3: factor3 == null ? '' : factor3,
    display_price: price,
    wholesale_price: wholesalePrice,
    quantity_price: quantityPrice,
    quantity_threshold: quantityThreshold,
    quantity_unit: quantityUnit,
    currency: currency,
    notes: notes,
    updated_at: _now(),
    updated_by: user.user_id,
    sub_group: subGroup,
    oem: oem,
    barcode: barcode,
    created_at: _now(),
    created_by: user.user_id
    });
    productWritten = true;
    if (quantity > 0) {
      _add('Inventory_Movements', {
        movement_id: generateId('MOV', 1, true),
        code: code,
        type: 'opening',
        quantity: quantity,
        delta: quantity,
        note: 'رصيد افتتاحي عند إنشاء المادة',
        created_by: user.user_id,
        created_at: _now(),
        client_request_id: '',
      });
    }
  } catch (error) {
    if (productWritten) {
      try {
        _deleteRowsByField_('Products', 'code', code);
      } catch (cleanupError) {
        Logger.log('Product rollback failed: ' + cleanupError);
      }
    }
    if (imageFile) {
      try {
        DriveApp.getFileById(imageFile.file_id).setTrashed(true);
      } catch (cleanupError) {
        Logger.log('Product image cleanup failed: ' + cleanupError);
      }
    }
    throw error;
  }
  _sendNotificationToRoles(
    'admin,accountant',
    'تمت إضافة منتج جديد',
    'تمت إضافة المنتج ' + name + ' إلى الكتالوج.',
    'inventory.product_created',
    code,
    { product_id: code, created_by: user.user_id }
  );
  if (quantity > 0) {
    _sendNotificationToRoles(
      'admin,accountant,warehouse',
      'تم تحديث المخزون',
      'تم تسجيل كمية ابتدائية للمنتج ' + name + '.',
      'inventory.quantity_updated',
      code,
      { product_id: code, created_by: user.user_id }
    );
  }
  return { success: true, code: code };
}

/**
 * تعديل بيانات مادة موجودة. الرمز لا يُعدَّل ولا تُكتب الكمية أو تاريخ الإنشاء.
 * لا يُكتب إلا الحقول المرسلة فعلاً في الطلب، فتبقى بقية القيم كما هي.
 */
function _handleUpdateProductLocation_(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'warehouse']);
  const code = String(body.code || '').trim();
  const location = String(body.shelf_location || '')
    .trim()
    .replace(/\s+/g, ' ');
  if (!code) {
    throw _apiError('INVALID_PRODUCT_CODE', 'رمز المادة مطلوب', false);
  }
  if (location.length > 60) {
    throw _apiError('INVALID_SHELF_LOCATION', 'مكان الرف يجب ألا يتجاوز 60 حرفًا', false);
  }

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) {
    throw _apiError('BUSY', 'المخزون قيد التحديث، حاول مجددًا', true);
  }
  try {
    _ensureProductVersionColumn_(_ss().getSheetByName('Products'));
    _requireColumns_('Products', H.Products);
    _requireColumns_('Audit_Log', H.Audit_Log);
    const product = _all('Products').find(item => String(item.code) === code);
    if (!product) throw _apiError('PRODUCT_NOT_FOUND', 'المادة غير موجودة', false);

    const before = String(product.shelf_location || '');
    if (before === location) {
      return { success: true, code: code, shelf_location: location, unchanged: true };
    }

    const fields = {
      shelf_location: location,
      version: (Number(product.version) || 0) + 1,
      updated_at: _now(),
      updated_by: user.user_id,
    };
    _updateByField('Products', 'code', code, fields);
    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'PRODUCT_SHELF_LOCATION_UPDATED',
      entity: 'Products',
      entity_id: code,
      details: JSON.stringify({
        before: { shelf_location: before },
        after: { shelf_location: location },
      }),
      created_at: _now(),
    });
    SpreadsheetApp.flush();
    return { success: true, code: code, shelf_location: location };
  } finally {
    lock.releaseLock();
  }
}

function _handleUpdateProductLocations_(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'warehouse']);
  const requestId = String(body.client_request_id || '').trim();
  const items = Array.isArray(body.items) ? body.items : [];
  if (requestId.length < 12 || requestId.length > 100 ||
      !items.length || items.length > 200) {
    throw _apiError(
      'INVALID_PRODUCT_LOCATION_BATCH',
      'معرّف الطلب وقائمة مواد صالحة (حتى 200 مادة) مطلوبة',
      false
    );
  }
  const normalized = items.map(item => ({
    code: String(item && item.code || '').trim(),
    location: String(item && item.shelf_location || '')
      .trim().replace(/\s+/g, ' '),
    expectedVersion: Number(item && item.expected_version),
  }));
  if (normalized.some(item =>
    !item.code || item.location.length > 60 ||
    !Number.isInteger(item.expectedVersion) || item.expectedVersion < 0
  ) || new Set(normalized.map(item => item.code)).size !== normalized.length) {
    throw _apiError(
      'INVALID_PRODUCT_LOCATION_BATCH',
      'تحقق من رموز المواد ومواقع الرف وإصداراتها؛ لا يسمح بتكرار المادة',
      false
    );
  }

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) {
    throw _apiError('BUSY', 'المخزون قيد التحديث، حاول مجددًا', true);
  }
  try {
    _ensureProductVersionColumn_(_ss().getSheetByName('Products'));
    _requireColumns_('Products', H.Products);
    _requireColumns_('Audit_Log', H.Audit_Log);

    const previous = _all('Audit_Log').find(log =>
      String(log.action || '') === 'PRODUCT_SHELF_LOCATION_BATCH_UPDATED' &&
      String(log.entity_id || '') === requestId &&
      String(log.user_id || '') === String(user.user_id || '')
    );
    if (previous) {
      let saved;
      try {
        saved = JSON.parse(String(previous.details || '{}'));
      } catch (_) {
        throw _apiError(
          'IDEMPOTENCY_RESULT_INVALID',
          'تعذر استعادة نتيجة طلب حفظ سابق؛ راجع سجل العمليات',
          false
        );
      }
      if (Array.isArray(saved.results)) {
        if (saved.request_payload !== JSON.stringify(normalized)) {
          throw _apiError(
            'REQUEST_ID_CONFLICT',
            'معرّف الطلب مستخدم لحفظ مواقع مختلفة',
            false
          );
        }
        return { success: true, duplicate: true, results: saved.results };
      }
    }

    const sheet = _ss().getSheetByName('Products');
    const values = sheet.getDataRange().getValues();
    const headers = values.length
      ? values[0].map(header => String(header).trim())
      : [];
    const columns = {
      code: headers.indexOf('code'),
      location: headers.indexOf('shelf_location'),
      version: headers.indexOf('version'),
      updatedAt: headers.indexOf('updated_at'),
      updatedBy: headers.indexOf('updated_by'),
    };
    if (Object.keys(columns).some(key => columns[key] < 0)) {
      throw _apiError(
        'PRODUCT_COLUMNS_MISSING',
        'أعمدة موقع الرف أو إصدار المادة غير موجودة',
        false
      );
    }
    const rowByCode = new Map();
    for (let index = 1; index < values.length; index++) {
      const code = String(values[index][columns.code] || '').trim();
      if (code) rowByCode.set(code, index);
    }

    const now = _now();
    const results = [];
    const changedIndexes = [];
    normalized.forEach(item => {
      const rowIndex = rowByCode.get(item.code);
      if (rowIndex === undefined) {
        results.push({
          code: item.code,
          success: false,
          message: 'المادة غير موجودة',
        });
        return;
      }
      const row = values[rowIndex];
      const currentVersion = Number(row[columns.version]) || 0;
      const currentLocation = String(row[columns.location] || '');
      if (currentVersion !== item.expectedVersion) {
        results.push({
          code: item.code,
          success: false,
          message: 'عُدلت المادة بواسطة مستخدم آخر؛ أعد تحميل المخزون',
          conflict: true,
          server_version: currentVersion,
          server_shelf_location: currentLocation,
        });
        return;
      }
      if (currentLocation === item.location) {
        results.push({
          code: item.code,
          success: true,
          unchanged: true,
          version: currentVersion,
          shelf_location: item.location,
        });
        return;
      }
      row[columns.location] = _safeSheetCell_(item.location);
      row[columns.version] = currentVersion + 1;
      row[columns.updatedAt] = now;
      row[columns.updatedBy] = String(user.user_id || '');
      changedIndexes.push(rowIndex);
      results.push({
        code: item.code,
        success: true,
        version: currentVersion + 1,
        shelf_location: item.location,
      });
    });

    // Write only the four affected columns, grouped into contiguous ranges.
    changedIndexes.sort((a, b) => a - b);
    ['location', 'version', 'updatedAt', 'updatedBy'].forEach(key => {
      const column = columns[key];
      let start = 0;
      while (start < changedIndexes.length) {
        let end = start;
        while (end + 1 < changedIndexes.length &&
            changedIndexes[end + 1] === changedIndexes[end] + 1) end++;
        const rows = changedIndexes.slice(start, end + 1);
        const fieldValues = rows.map(rowIndex =>
          [values[rowIndex][column]]
        );
        sheet.getRange(rows[0] + 1, column + 1, rows.length, 1)
          .setValues(fieldValues);
        start = end + 1;
      }
    });
    if (changedIndexes.length) SpreadsheetApp.flush();
    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'PRODUCT_SHELF_LOCATION_BATCH_UPDATED',
      entity: 'Products',
      entity_id: requestId,
      details: JSON.stringify({
        request_id: requestId,
        request_payload: JSON.stringify(normalized),
        results: results,
      }),
      created_at: now,
    });
    return {
      success: results.some(result => result.success),
      request_id: requestId,
      results: results,
    };
  } finally {
    lock.releaseLock();
  }
}

function _handleUpdateProduct_(body, user) {
  _needRole(user, ['admin', 'accountant']);
  const parsed = _parseProductInput_(body);
  const has = key => Object.prototype.hasOwnProperty.call(body, key);
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) throw _apiError('BUSY', 'المواد قيد التحديث، حاول مجدداً', true);
  let imageFile = null;
  let dbWritten = false;
  let oldImageFileId = '';
  let before = {};
  let fields = {};
  try {
    _ensureProductVersionColumn_(_ss().getSheetByName('Products'));
    _requireColumns_('Products', H.Products);
    _requireColumns_('Audit_Log', H.Audit_Log);
    const allProducts = _all('Products');
    const product = allProducts.find(item => String(item.code) === parsed.code);
    if (!product) throw _apiError('PRODUCT_NOT_FOUND', 'المادة غير موجودة', false);
    const expectedVersion = Number(body.expected_version);
    if (!has('expected_version') ||
        !Number.isInteger(expectedVersion) || expectedVersion < 0) {
      throw _apiError(
        'EXPECTED_VERSION_REQUIRED',
        'إصدار المادة المتوقع مطلوب؛ أعد تحميل المادة قبل التعديل',
        false
      );
    }
    const currentVersion = Number(product.version) || 0;
    if (expectedVersion !== currentVersion) {
      const proposedValues = {
        name: parsed.name,
        group: parsed.group,
        sub_group: parsed.subGroup,
        unit_1: parsed.unit1,
        display_price: parsed.price,
      };
      if (has('origin')) proposedValues.origin = String(body.origin || '');
      if (has('notes')) proposedValues.notes = String(body.notes || '');
      if (has('oem')) proposedValues.oem = String(body.oem || '');
      if (has('minimum_stock')) {
        proposedValues.minimum_stock = Number(body.minimum_stock || 0);
      }
      if (has('barcode')) proposedValues.barcode = parsed.barcode;
      if (has('unit_2') || has('factor_2')) {
        proposedValues.unit_2 = parsed.unit2;
        proposedValues.factor_2 = parsed.factor2 == null ? '' : parsed.factor2;
      }
      if (has('unit_3') || has('factor_3')) {
        proposedValues.unit_3 = parsed.unit3;
        proposedValues.factor_3 = parsed.factor3 == null ? '' : parsed.factor3;
      }
      if (has('wholesale_price')) {
        proposedValues.wholesale_price = parsed.wholesalePrice;
      }
      if (has('quantity_price')) {
        proposedValues.quantity_price = parsed.quantityPrice;
      }
      if (has('quantity_threshold')) {
        proposedValues.quantity_threshold = parsed.quantityThreshold;
      }
      if (has('quantity_price') || has('quantity_threshold') ||
          has('quantity_unit')) {
        proposedValues.quantity_unit = parsed.quantityUnit;
      }
      const currentValues = {};
      Object.keys(proposedValues).forEach(key => {
        currentValues[key] = product[key] == null ? '' : product[key];
      });
      throw _apiError(
        'PRODUCT_VERSION_CONFLICT',
        'تغيّرت المادة منذ فتحها؛ لم تُحفظ التعديلات',
        false,
        {
          expected_version: expectedVersion,
          actual_version: currentVersion,
          current_values: currentValues,
          proposed_values: proposedValues,
        }
      );
    }
    const others = allProducts.filter(item => String(item.code) !== parsed.code);
    const nameDuplicate = _findStockDuplicates_(others, parsed.code, parsed.name)
      .find(item => item.match === 'name');
    if (nameDuplicate) {
      throw _apiError('PRODUCT_NAME_DUPLICATE', 'اسم المادة موجود مسبقاً', false, {
        existing_code: nameDuplicate.code,
        existing_name: nameDuplicate.name,
      });
    }
    if (parsed.barcode) {
      const barcodeDuplicate = others.find(
        item => String(item.barcode || '').trim() === parsed.barcode);
      if (barcodeDuplicate) {
        throw _apiError('PRODUCT_BARCODE_EXISTS', 'الباركود مستخدم مسبقاً', false, {
          existing_code: String(barcodeDuplicate.code || ''),
        });
      }
    }

    fields = {
      name: parsed.name,
      group: parsed.group,
      sub_group: parsed.subGroup,
      unit_1: parsed.unit1,
      display_price: parsed.price,
    };
    if (has('origin')) fields.origin = String(body.origin || '');
    if (has('notes')) fields.notes = String(body.notes || '');
    if (has('oem')) fields.oem = String(body.oem || '');
    if (has('currency')) fields.currency = String(body.currency || 'USD');
    if (has('minimum_stock')) fields.minimum_stock = Number(body.minimum_stock || 0);
    if (has('barcode')) fields.barcode = parsed.barcode;
    if (has('unit_2') || has('factor_2')) {
      fields.unit_2 = parsed.unit2;
      fields.factor_2 = parsed.factor2 == null ? '' : parsed.factor2;
    }
    if (has('unit_3') || has('factor_3')) {
      fields.unit_3 = parsed.unit3;
      fields.factor_3 = parsed.factor3 == null ? '' : parsed.factor3;
    }
    if (has('wholesale_price')) fields.wholesale_price = parsed.wholesalePrice;
    if (has('quantity_price')) fields.quantity_price = parsed.quantityPrice;
    if (has('quantity_threshold')) fields.quantity_threshold = parsed.quantityThreshold;
    if (has('quantity_price') || has('quantity_threshold') || has('quantity_unit')) {
      fields.quantity_unit = parsed.quantityUnit;
    }
    if (parsed.imageBase64) {
      imageFile = _savePngProductImage_(
        parsed.imageBaseName, parsed.imageBase64, product.image_file_id);
      fields.image_name = imageFile.file_name;
      fields.image_file_id = imageFile.file_id;
      oldImageFileId = String(product.image_file_id || '');
    }
    before = {};
    Object.keys(fields).forEach(key => { before[key] = product[key]; });
    fields.version = (Number(product.version) || 0) + 1;
    fields.updated_at = _now();
    fields.updated_by = user.user_id;

    _updateByField('Products', 'code', parsed.code, fields);
    dbWritten = true;
    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'PRODUCT_UPDATED',
      entity: 'Products',
      entity_id: parsed.code,
      details: JSON.stringify({ before: before, after: fields }),
      created_at: _now()
    });
    SpreadsheetApp.flush();
  } catch (error) {
    if (imageFile && !dbWritten) {
      try {
        DriveApp.getFileById(imageFile.file_id).setTrashed(true);
      } catch (cleanupError) {
        Logger.log('Product image cleanup failed: ' + cleanupError);
      }
    }
    throw error;
  } finally {
    lock.releaseLock();
  }
  if (imageFile && oldImageFileId && oldImageFileId !== imageFile.file_id) {
    try {
      DriveApp.getFileById(oldImageFileId).setTrashed(true);
    } catch (cleanupError) {
      Logger.log('Old product image cleanup failed: ' + cleanupError);
    }
  }
  _sendNotificationToRoles(
    'admin,accountant',
    'تم تعديل مادة',
    'تم تعديل بيانات المادة ' + parsed.name + '.',
    'inventory.product_updated',
    parsed.code,
    { product_id: parsed.code, updated_by: user.user_id }
  );
  return { success: true, code: parsed.code };
}

function _handleUpdateProductPrice(body, user) {
  _needRole(user, ['admin', 'accountant']);
  const code = String(body.code || '').trim();
  const price = Number(body.display_price ?? body.price);
  if (!code || !Number.isFinite(price) || price < 0) {
    throw _apiError('INVALID_PRODUCT_PRICE', 'رمز المنتج والسعر الجديد مطلوبان', false);
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) throw _apiError('BUSY', 'الأسعار قيد التحديث، حاول مجدداً', true);
  let product;
  try {
    product = _all('Products').find(item => String(item.code) === code);
    if (!product) throw _apiError('PRODUCT_NOT_FOUND', 'المنتج غير موجود', false);
    const updates = {
      display_price: price,
      currency: body.currency || product.currency || 'USD',
      updated_at: _now(),
      updated_by: user.user_id
    };
    const before = {
      display_price: product.display_price,
      wholesale_price: product.wholesale_price,
      quantity_price: product.quantity_price,
      quantity_threshold: product.quantity_threshold,
      quantity_unit: product.quantity_unit,
      currency: product.currency
    };
    ['wholesale_price', 'quantity_price', 'quantity_threshold']
      .forEach(field => {
        if (!Object.prototype.hasOwnProperty.call(body, field)) return;
        const value = body[field];
        if (value == null || String(value).trim() === '') {
          updates[field] = '';
          return;
        }
        const number = Number(value);
        const isThreshold = field === 'quantity_threshold';
        if (!Number.isFinite(number) || (isThreshold ? number <= 0 : number < 0)) {
          throw _apiError('INVALID_PRODUCT_PRICE', 'بيانات أسعار المنتج غير صالحة', false);
        }
        updates[field] = number;
      });
    if (Object.prototype.hasOwnProperty.call(body, 'quantity_unit')) {
      const unit = String(body.quantity_unit || '').trim();
      if (unit && ![product.unit_1, product.unit_2, product.unit_3]
        .map(value => String(value || '').trim()).filter(Boolean).includes(unit)) {
        throw _apiError('INVALID_PRODUCT_UNIT', 'وحدة حد سعر الكمية غير معرفة', false);
      }
      updates.quantity_unit = unit;
    }
    const nextQuantityPrice = Object.prototype.hasOwnProperty.call(updates, 'quantity_price')
      ? updates.quantity_price
      : product.quantity_price;
    const nextThreshold = Object.prototype.hasOwnProperty.call(updates, 'quantity_threshold')
      ? updates.quantity_threshold
      : product.quantity_threshold;
    if ((nextQuantityPrice !== '' && nextQuantityPrice != null) !==
        (nextThreshold !== '' && nextThreshold != null)) {
      throw _apiError(
        'INVALID_PRODUCT_PRICE',
        'سعر الكمية يتطلب تحديد حد الكمية ووحدته معًا',
        false
      );
    }
    if ((nextQuantityPrice !== '' && nextQuantityPrice != null) &&
        !String(updates.quantity_unit || product.quantity_unit || product.unit_1 || '').trim()) {
      throw _apiError(
        'INVALID_PRODUCT_UNIT',
        'سعر الكمية يتطلب تحديد وحدة حد الكمية',
        false
      );
    }
    _requireColumns_(
      'Products',
      ['code', 'display_price'].concat(
        Object.keys(updates).filter(field =>
          ['wholesale_price', 'quantity_price', 'quantity_threshold', 'quantity_unit']
            .includes(field)
        )
      )
    );
    _requireColumns_('Audit_Log', H.Audit_Log);
    _updateByField('Products', 'code', code, updates);
    const after = Object.assign({}, before, updates);
    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'PRODUCT_PRICES_UPDATED',
      entity: 'Products',
      entity_id: code,
      details: JSON.stringify({ before: before, after: after }),
      created_at: _now()
    });
    SpreadsheetApp.flush();
  } finally {
    lock.releaseLock();
  }
  _sendNotificationToRoles(
    'admin,accountant',
    'تم تحديث سعر منتج',
    'تم تحديث بيانات السعر للمنتج ' + product.name + '.',
    'inventory.price_updated',
    code,
    { product_id: code, created_by: user.user_id }
  );
  return { success: true, code: code };
}

/**
 * يضمن وجود عمود version في ورقة Products ويُرجع رقم عموده (1-based).
 * يُستدعى داخل القفل قبل أي كتابة على الكمية.
 */
function _ensureProductVersionColumn_(sheet) {
  const lastCol = Math.max(sheet.getLastColumn(), 1);
  const headers = sheet.getRange(1, 1, 1, lastCol).getValues()[0]
    .map(h => String(h).trim());
  const existing = headers.indexOf('version');
  if (existing >= 0) return existing + 1;
  sheet.getRange(1, lastCol + 1).setValue('version');
  return lastCol + 1;
}

/**
 * يرفع version للصف ويحدّث updated_at (إن وُجد). القيمة الفارغة تُعامل كـ 0.
 */
function _bumpProductVersionRow_(sheet, rowNumber, headers, currentRow) {
  const versionIdx = headers.indexOf('version');
  if (versionIdx >= 0) {
    const current = Number(currentRow && currentRow[versionIdx]) || 0;
    sheet.getRange(rowNumber, versionIdx + 1).setValue(current + 1);
  }
  const updatedIdx = headers.indexOf('updated_at');
  if (updatedIdx >= 0) {
    sheet.getRange(rowNumber, updatedIdx + 1).setValue(_now());
  }
}

function _updateProductQuantity(code, delta) {
  const ss = _ss();
  const sheet = ss.getSheetByName('Products');
  _ensureProductVersionColumn_(sheet);
  const data = sheet.getDataRange().getValues();
  const headers = data[0].map(h => String(h).trim());
  const codeIdx = headers.indexOf('code');
  const qtyIdx = headers.indexOf('quantity');

  for (let i = 1; i < data.length; i++) {
    if (String(data[i][codeIdx]) === String(code)) {
      const currentQty = Number(data[i][qtyIdx] || 0);
      sheet.getRange(i + 1, qtyIdx + 1).setValue(currentQty + delta);
      _bumpProductVersionRow_(sheet, i + 1, headers, data[i]);
      return true;
    }
  }
  return false;
}

function _setProductStockQuantity_(code, quantity) {
  const sheet = _ss().getSheetByName('Products');
  if (!sheet) throw new Error('ورقة المنتجات غير موجودة');
  _ensureProductVersionColumn_(sheet);
  const values = sheet.getDataRange().getValues();
  if (!values.length) throw new Error('ورقة المنتجات لا تحتوي على عناوين');
  const headers = values[0].map(header => String(header).trim());
  const codeIndex = headers.indexOf('code');
  const quantityIndex = headers.indexOf('quantity');
  if (codeIndex < 0 || quantityIndex < 0) {
    throw new Error('مخطط ورقة المنتجات لا يحتوي حقول الرمز والكمية');
  }
  const matchingRows = values
    .map((row, index) => ({ row: row, index: index }))
    .filter(entry =>
      entry.index > 0 && String(entry.row[codeIndex]) === String(code)
    );
  if (matchingRows.length !== 1) {
    throw _apiError(
      'PRODUCT_STOCK_ROW_INVALID',
      'يجب وجود سجل مخزون واحد فقط للمادة ' + code,
      false
    );
  }
  const rowIndex = matchingRows[0].index;
  sheet.getRange(rowIndex + 1, quantityIndex + 1).setValue(quantity);
  _bumpProductVersionRow_(sheet, rowIndex + 1, headers, values[rowIndex]);
}

// ============================================================
// 7. صور المنتجات (Product Images - Indexing)
// ============================================================
function normalizeImageName_(value) {
  if (value == null) return '';
  return String(value).normalize('NFKC').toLowerCase()
    .replace(/[\u200b-\u200f\u202a-\u202e\u2060\ufeff]/g, '')
    .trim().replace(/\.(jpe?g|png|webp)$/i, '')
    .replace(/[أإآٱ]/g, 'ا').replace(/ة/g, 'ه').replace(/[ىئ]/g, 'ي')
    .replace(/[<>:"/\\|?*\u0000-\u001f]/g, '')
    .replace(/[\s_\-‐‑‒–—―]+/g, ' ').trim();
}

function _buildImageIndexMaps_(imageIndex) {
  const byId = Object.create(null);
  const byName = Object.create(null);
  const conflicts = Object.create(null);
  imageIndex.forEach(image => {
    if (image.status !== 'active') return;
    const fileId = String(image.file_id || '').trim();
    const normalizedName = normalizeImageName_(image.image_name || image.normalized_name);
    if (fileId) byId[fileId] = image;
    if (normalizedName) {
      if (conflicts[normalizedName]) return;
      const current = byName[normalizedName];
      if (current && String(current.file_id || '') !== fileId) {
        delete byName[normalizedName];
        conflicts[normalizedName] = true;
        Logger.log('Image index name conflict: ' + normalizedName);
      } else {
        byName[normalizedName] = image;
      }
    }
  });
  return { byId: byId, byName: byName, conflicts: conflicts };
}

function _findIndexedProductImage_(product, imageMaps) {
  return imageMaps.byName[normalizeImageName_(_productImageLookupName_(product))] || null;
}

function _productImageLookupName_(product) {
  return [product.image_name,
    product._image_lookup_code === undefined ? product.code : product._image_lookup_code,
    product.name]
    .map(value => value == null ? '' :
      String(value).replace(/[\u200b-\u200f\u202a-\u202e\u2060\ufeff]/g, '').trim())
    .find(value => value !== '') || '';
}

function diagnoseImages(options) {
  const startedAt = Date.now();
  const opts = options || {};
  const readStartedAt = Date.now();
  const products = _mergeProductCatalog_(_all('Products'), _all('New_Products'));
  const catalogReadMs = Date.now() - readStartedAt;
  const indexReadStartedAt = Date.now();
  const index = _all('Product_Images');
  const indexReadMs = Date.now() - indexReadStartedAt;
  const mapStartedAt = Date.now();
  const maps = _buildImageIndexMaps_(index);
  const active = index.filter(image => image.status === 'active');
  const mapsBuiltMs = Date.now() - mapStartedAt;
  const namesByPrefix = Object.create(null);
  active.forEach(image => {
    const key = normalizeImageName_(image.image_name);
    if (!key) return;
    const prefix = key.slice(0, 2);
    if (!namesByPrefix[prefix]) namesByPrefix[prefix] = [];
    namesByPrefix[prefix].push(image);
  });
  const offset = Math.max(0, Math.floor(Number(opts.offset) || 0));
  const limit = Math.max(1, Math.min(500, Math.floor(Number(opts.limit) || 250)));
  const pageProducts = products.slice(offset, offset + limit);
  const missing = [];
  const accessByFileId = Object.create(null);
  let pageWithImage = 0;
  const classifyStartedAt = Date.now();
  pageProducts.forEach(product => {
    const requested = _productImageLookupName_(product);
    const image = _findIndexedProductImage_(product, maps);
    if (image) {
      let reason = '';
      try {
        const fileId = String(image.file_id || '').trim();
        if (!Object.prototype.hasOwnProperty.call(accessByFileId, fileId)) {
          accessByFileId[fileId] =
            DriveApp.getFileById(fileId).getSharingAccess();
        }
        const access = accessByFileId[fileId];
        if (access === DriveApp.Access.ANYONE || access === DriveApp.Access.ANYONE_WITH_LINK) {
          pageWithImage++;
          return;
        }
        reason = 'الصورة ليست متاحة برابط عام';
      } catch (error) {
        Logger.log('Image permission check failed: ' + _imageIndexSafeError_(error));
        reason = 'الملف المفهرس غير موجود أو تعذر الوصول إليه';
      }
      missing.push(_imageMissingRow_(product, requested, reason, []));
      return;
    }
    const key = normalizeImageName_(requested);
    const suggestions = key ? (namesByPrefix[key.slice(0, 2)] || []).filter(candidate => {
      const other = normalizeImageName_(candidate.image_name);
      return other && (other.indexOf(key) >= 0 || key.indexOf(other) >= 0);
    }).slice(0, 3).map(candidate => candidate.image_name) : [];
    const reason = maps.conflicts[key] ? 'يوجد أكثر من ملف مطابق للاسم' :
      (suggestions.length ? 'اسم غير مطابق' : 'لا يوجد ملف مطابق في الفهرس');
    missing.push(_imageMissingRow_(product, requested, reason, suggestions));
  });
  const classifyMs = Date.now() - classifyStartedAt;
  const catalogSignature = _digest(products.map(product =>
    [
      String(product.code || ''),
      _productImageLookupName_(product),
      String(product.name || ''),
      String(product.group || ''),
      String(product.sub_group || ''),
      String(product.origin || ''),
      String(product.oem || product.OEM || ''),
      String(product.unit_1 || product.unit || ''),
    ].join('\u001f')
  ).join('\u001e'));
  const imageIndexSignature = _digest(index.map(image =>
    [
      String(image.file_id || ''),
      String(image.image_name || ''),
      String(image.image_url || ''),
      String(image.mime_type || ''),
      String(image.last_checked || ''),
      String(image.status || ''),
      String(image.modified_time || ''),
    ].join('\u001f')
  ).join('\u001e'));
  return {
    total: products.length,
    offset: offset,
    limit: limit,
    next_offset: offset + limit < products.length ? offset + limit : null,
    page_total: pageProducts.length,
    first_code: pageProducts.length ? String(pageProducts[0].code || '') : '',
    last_code: pageProducts.length
      ? String(pageProducts[pageProducts.length - 1].code || '') : '',
    catalog_signature: catalogSignature,
    image_index_signature: imageIndexSignature,
    timing_ms: {
      catalog_read: catalogReadMs,
      image_index_read: indexReadMs,
      map_build: mapsBuiltMs,
      classify: classifyMs,
      total: Date.now() - startedAt,
    },
    page_with_image: pageWithImage,
    page_without_image: pageProducts.length - pageWithImage,
    missing: missing,
    message: 'المادة لها صورة فقط إذا وُجد ملف نشط في الفهرس وكان متاحاً برابط عام.',
  };
}

function _imageMissingRow_(product, requested, reason, suggestions) {
  return {
    code: String(product.code || ''),
    name: String(product.name || ''),
    group: String(product.group || ''),
    sub_group: String(product.sub_group || ''),
    origin: String(product.origin || ''),
    oem: String(product.oem || ''),
    unit: String(product.unit_1 || ''),
    requested_name: requested,
    reason: reason,
    suggestions: suggestions,
  };
}

function _handleProductShareImage_(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'warehouse', 'salesperson', 'customer']);
  const code = String(body.code || '').trim();
  const requestedUrl = String(body.image_url || '').trim();
  if (!code || !requestedUrl) {
    throw _apiError('PRODUCT_IMAGE_UNAVAILABLE', 'صورة المنتج غير متاحة', false);
  }
  const product = _all('Products').concat(_all('New_Products'))
    .find(p => String(p.code || '').trim() === code);
  const indexed = product && _findIndexedProductImage_(product, _buildImageIndexMaps_(_all('Product_Images')));
  if (!indexed || String(indexed.image_url || '').trim() !== requestedUrl) {
    throw _apiError('PRODUCT_IMAGE_UNAVAILABLE', 'صورة المنتج غير مفهرسة أو تغيرت؛ حدّث المنتجات', false);
  }
  try {
    const file = DriveApp.getFileById(String(indexed.file_id));
    if (file.isTrashed() || file.getSize() <= 0 || file.getSize() > 10 * 1024 * 1024 ||
        !String(file.getMimeType()).startsWith('image/')) {
      throw _apiError('PRODUCT_IMAGE_INVALID', 'ملف صورة المنتج غير صالح أو يتجاوز 10 ميغابايت', false);
    }
    return { image_base64: Utilities.base64Encode(file.getBlob().getBytes()) };
  } catch (error) {
    if (error.code === 'PRODUCT_IMAGE_INVALID') throw error;
    throw _apiError('PRODUCT_IMAGE_ERROR', 'تعذر تحميل صورة المنتج من Drive', true);
  }
}

/**
 * The index is stored in one canonical table and keyed by stable Drive file id.
 */
const IMAGE_INDEX_JOB_PROPERTY_ = 'PRODUCT_IMAGES_INDEX_JOB_V3';
const IMAGE_INDEX_CHANGES_TOKEN_PROPERTY_ = 'PRODUCT_IMAGES_CHANGES_TOKEN';
const IMAGE_INDEX_FOLDER_PROPERTY_ = 'PRODUCT_IMAGES_INDEXED_FOLDER_ID';
const IMAGE_INDEX_SCHEDULED_PROPERTY_ = 'PRODUCT_IMAGES_SCHEDULED';
const IMAGE_INDEX_TRIGGER_FUNCTION_ = 'continueImageIndexJob';
const IMAGE_INDEX_SCHEDULE_TRIGGER_FUNCTION_ = 'scheduledImageIndexUpdate';
const IMAGE_INDEX_BATCH_SIZE_ = 200;
const IMAGE_INDEX_MAX_BATCH_SIZE_ = 500;
const IMAGE_INDEX_MAX_ERRORS_ = 20;

function rebuildImageIndex(options) {
  const opts = options || {};
  const operation = String(opts.operation || 'update').trim().toLowerCase();
  if (operation === 'status') return _imageIndexJobStatus_();
  if (operation === 'resume') return resumeImageIndexJob();
  if (operation === 'cancel') return cancelImageIndexJob();
  const full = operation === 'full' || operation === 'restart';
  if (full && opts.confirmed !== true && String(opts.confirmed) !== 'true') {
    throw _apiError('CONFIRMATION_REQUIRED', 'إعادة بناء الفهرس الكامل تتطلب confirmed=true', false);
  }
  return _startImageIndexJob_(full);
}

function _imageIndexReadJob_() {
  const raw = PropertiesService.getScriptProperties().getProperty(IMAGE_INDEX_JOB_PROPERTY_);
  if (!raw) return null;
  try {
    return JSON.parse(raw);
  } catch (error) {
    Logger.log('Image index state is invalid: ' + _imageIndexSafeError_(error));
    throw _apiError('IMAGE_INDEX_STATE_INVALID', 'تعذر قراءة حالة فهرسة الصور', false);
  }
}

function _imageIndexSaveJob_(job) {
  job.last_progress_at = _now();
  PropertiesService.getScriptProperties().setProperty(IMAGE_INDEX_JOB_PROPERTY_, JSON.stringify(job));
}

function _imageIndexConfig_() {
  const raw = PropertiesService.getScriptProperties().getProperty('IMAGE_INDEX_BATCH_SIZE');
  const configured = raw == null || String(raw).trim() === '' ? NaN : Number(raw);
  return { batchSize: Number.isInteger(configured) ? Math.max(10, Math.min(IMAGE_INDEX_MAX_BATCH_SIZE_, configured)) : IMAGE_INDEX_BATCH_SIZE_ };
}

function _imageIndexPublicStatus_(job) {
  if (!job) return {
    success: true, status: 'idle', scheduled_update: _imageIndexScheduleStatus_(),
    message: 'لا توجد مهمة فهرسة صور حالية',
  };
  return {
    success: true,
    jobId: job.job_id,
    status: job.status,
    mode: job.mode,
    phase: job.phase || '',
    files_scanned: job.files_scanned || 0,
    files_indexed: job.files_indexed || 0,
    files_added: job.files_added || 0,
    files_updated: job.files_updated || 0,
    files_unavailable: job.files_unavailable || 0,
    files_skipped: job.files_skipped || 0,
    error_count: job.error_count || 0,
    errors: job.errors || [],
    token_restarts: job.token_restarts || 0,
    started_at: job.started_at,
    completed_at: job.completed_at || null,
    last_progress_at: job.last_progress_at,
    last_error: job.last_error || null,
    duration_ms: Math.max(0, (job.completed_at ? Date.parse(job.completed_at) : Date.now()) - Date.parse(job.started_at)),
    scheduled_update: _imageIndexScheduleStatus_(),
    message: _imageIndexStatusMessage_(job),
  };
}

function _imageIndexStatusMessage_(job) {
  const labels = {
    pending: 'بانتظار البدء', running: 'قيد الفهرسة', continuing: 'قيد الاستكمال',
    completed: 'اكتملت الفهرسة', completed_with_errors: 'اكتملت الفهرسة مع أخطاء',
    failed: 'فشلت المهمة؛ أعد المحاولة أو استأنفها', cancelled: 'أُلغيت المهمة',
  };
  return (labels[job.status] || job.status) +
    ' — فُحص ' + (job.files_scanned || 0) +
    '، أُضيف ' + (job.files_added || 0) +
    '، عُدّل ' + (job.files_updated || 0) +
    '، غير متاح ' + (job.files_unavailable || 0) +
    '، أخطاء ' + (job.error_count || 0);
}

function _imageIndexSafeError_(error) {
  return String(error && error.message ? error.message : error || 'Unknown error')
    .replace(/https?:\/\/\S+/gi, '[URL removed]')
    .replace(/(?:ya29\.[\w.-]+|AIza[\w-]{20,})/g, '[credential removed]')
    .replace(/[\r\n\t]+/g, ' ')
    .slice(0, 240);
}

function _imageIndexSheet_() {
  const sheet = _ss().getSheetByName('Product_Images');
  if (!sheet) throw _apiError('IMAGE_INDEX_SHEET_MISSING', 'ورقة Product_Images غير موجودة؛ شغّل setupSystem أولاً', false);
  return sheet;
}

function _imageIndexEnsureSchema_(sheet) {
  const headers = H.Product_Images;
  const lastColumn = Math.max(sheet.getLastColumn(), headers.length);
  const allHeaders = sheet.getRange(1, 1, 1, lastColumn).getValues()[0].map(value => String(value || '').trim());
  const properties = PropertiesService.getScriptProperties();
  const activeColumn = Number(properties.getProperty('PRODUCT_IMAGES_ACTIVE_COLUMN') || 1);
  let sourceColumn = 1;
  let sourceHeaders = allHeaders.slice(0, headers.length);
  if (Number.isInteger(activeColumn) && activeColumn > 1 && activeColumn + headers.length - 1 <= lastColumn) {
    const activeHeaders = sheet.getRange(1, activeColumn, 1, headers.length).getValues()[0].map(value => String(value || '').trim());
    if (headers.every(header => activeHeaders.indexOf(header) >= 0)) {
      sourceColumn = activeColumn;
      sourceHeaders = activeHeaders;
    }
  }
  const positions = Object.create(null);
  sourceHeaders.forEach((header, index) => {
    if (header && positions[header] === undefined) positions[header] = index;
  });
  if (!headers.some(header => positions[header] !== undefined)) {
    throw _apiError('IMAGE_INDEX_SCHEMA', 'تعذر تحديد أعمدة بيانات Product_Images', false);
  }
  const lastRow = sheet.getLastRow();
  const sourceRows = lastRow > 1 ? sheet.getRange(2, sourceColumn, lastRow - 1, headers.length).getValues() : [];
  const rows = sourceRows.filter(row => row.some(value => value !== '' && value != null))
    .map(row => headers.map(header => positions[header] === undefined ? '' : row[positions[header]]));
  const currentHeaders = sheet.getRange(1, 1, 1, headers.length).getValues()[0].map(value => String(value || '').trim());
  if (sourceColumn !== 1 || currentHeaders.join('\u001f') !== headers.join('\u001f')) {
    sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
    if (lastRow > 1) sheet.getRange(2, 1, lastRow - 1, headers.length).clearContent();
    _imageIndexEnsureRows_(sheet, rows.length + 1);
    if (rows.length) sheet.getRange(2, 1, rows.length, headers.length).setValues(rows);
  }
  const extraColumns = sheet.getMaxColumns() - headers.length;
  if (extraColumns > 0) sheet.deleteColumns(headers.length + 1, extraColumns);
  properties.deleteProperty('PRODUCT_IMAGES_ACTIVE_COLUMN');
  properties.deleteProperty('PRODUCT_IMAGES_ACTIVE_SHEET');
}

function _imageIndexEnsureRows_(sheet, requiredLastRow) {
  const current = sheet.getMaxRows();
  if (requiredLastRow > current) sheet.insertRowsAfter(current, requiredLastRow - current);
}

function _imageIndexDriveApi_(resource, params) {
  const query = Object.keys(params || {}).map(key => encodeURIComponent(key) + '=' + encodeURIComponent(params[key])).join('&');
  const response = UrlFetchApp.fetch('https://www.googleapis.com/drive/v3/' + resource + (query ? '?' + query : ''), {
    method: 'get',
    headers: { Authorization: 'Bearer ' + ScriptApp.getOAuthToken() },
    muteHttpExceptions: true,
  });
  const code = response.getResponseCode();
  const body = response.getContentText();
  if (code < 200 || code >= 300) throw new Error('Drive API ' + code + ': ' + body.slice(0, 300));
  return JSON.parse(body);
}

function _imageIndexStartToken_() {
  const response = _imageIndexDriveApi_('changes/startPageToken', { supportsAllDrives: true });
  const token = String(response.startPageToken || '');
  if (!token) throw new Error('Drive API did not return a changes token');
  return token;
}

function _imageIndexMetadataRow_(file, folderId) {
  if (!file || !file.id || !file.name || !file.mimeType || !Array.isArray(file.parents)) {
    throw new Error('بيانات ملف Drive غير مكتملة');
  }
  if (file.trashed || file.parents.indexOf(folderId) < 0 || String(file.mimeType).indexOf('image/') !== 0) return null;
  const fileId = String(file.id).trim();
  const fileName = String(file.name).trim();
  if (!fileId || !fileName) throw new Error('معرف أو اسم ملف Drive فارغ');
  const modifiedTime = String(file.modifiedTime || '');
  return [
    fileName, normalizeImageName_(fileName), fileId,
    'https://drive.google.com/thumbnail?id=' + fileId + '&sz=w600&v=' + encodeURIComponent(modifiedTime),
    String(file.mimeType), _now(), 'active', modifiedTime,
  ];
}

function _imageIndexNewJob_(mode, folderId, startToken) {
  return {
    job_id: Utilities.getUuid(),
    mode: mode,
    phase: mode === 'update' ? 'changes' : 'files',
    status: 'pending',
    folder_id: folderId,
    start_token: startToken || '',
    page_token: mode === 'update' ? startToken : '',
    files_scanned: 0, files_indexed: 0, files_added: 0, files_updated: 0,
    files_unavailable: 0, files_skipped: 0, error_count: 0, errors: [],
    token_restarts: 0, batch_failures: 0, started_at: _now(),
    last_progress_at: _now(), completed_at: null, last_error: null,
  };
}

function _imageIndexClearRows_(sheet) {
  const lastRow = sheet.getLastRow();
  if (lastRow > 1) sheet.getRange(2, 1, lastRow - 1, H.Product_Images.length).clearContent();
}

function _startImageIndexJob_(full) {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(5000)) throw _apiError('IMAGE_INDEX_BUSY', 'يتم تحديث فهرس الصور؛ حاول مجدداً', true);
  try {
    const current = _imageIndexReadJob_();
    if (current && ['pending', 'running', 'continuing'].indexOf(current.status) >= 0) {
      if (!full) return _imageIndexPublicStatus_(current);
      current.status = 'cancelled';
      current.completed_at = _now();
      _imageIndexSaveJob_(current);
    }
    if (!full && current && current.status === 'failed' &&
        ['full', 'bootstrap'].indexOf(current.mode) >= 0) {
      return _imageIndexPublicStatus_(current);
    }
    const properties = PropertiesService.getScriptProperties();
    const folderId = _requiredScriptProperty_('PRODUCT_IMAGES_FOLDER_ID');
    const indexedFolder = properties.getProperty(IMAGE_INDEX_FOLDER_PROPERTY_);
    const storedToken = properties.getProperty(IMAGE_INDEX_CHANGES_TOKEN_PROPERTY_) || '';
    const bootstrap = full || !storedToken || indexedFolder !== folderId;
    const mode = full ? 'full' : (bootstrap ? 'bootstrap' : 'update');
    const startToken = bootstrap ? _imageIndexStartToken_() : storedToken;
    const sheet = _imageIndexSheet_();
    _imageIndexEnsureSchema_(sheet);
    if (bootstrap) _imageIndexClearRows_(sheet);
    _imageIndexSaveJob_(_imageIndexNewJob_(mode, folderId, startToken));
  } finally {
    lock.releaseLock();
  }
  continueImageIndexJob();
  let status = _imageIndexJobStatus_();
  if (['pending', 'running', 'continuing'].indexOf(status.status) >= 0) {
    try {
      _imageIndexEnsureTrigger_();
    } catch (error) {
      const job = _imageIndexReadJob_();
      if (job) {
        job.status = 'failed';
        job.last_error = 'تعذر إنشاء مشغّل الاستكمال؛ تحقق من أذونات Apps Script';
        _imageIndexSaveJob_(job);
      }
      throw _apiError('IMAGE_INDEX_TRIGGER_FAILED', 'تعذر إنشاء مشغّل استكمال فهرسة الصور', false);
    }
    status = _imageIndexJobStatus_();
  }
  return status;
}

function _imageIndexAppendError_(job, error) {
  const message = _imageIndexSafeError_(error);
  job.error_count++;
  job.last_error = message;
  if (job.errors.length < IMAGE_INDEX_MAX_ERRORS_) job.errors.push({ message: message, at: _now() });
  Logger.log('Image index error: ' + message);
}

function _imageIndexApplyChanges_(job, changes) {
  const sheet = _imageIndexSheet_();
  const lastRow = sheet.getLastRow();
  const existingRows = lastRow > 1 ? sheet.getRange(2, 1, lastRow - 1, H.Product_Images.length).getValues() : [];
  const byId = Object.create(null);
  existingRows.forEach((row, index) => {
    const id = String(row[2] || '').trim();
    if (id) byId[id] = { row: index + 2, values: row };
  });
  const latest = Object.create(null);
  changes.forEach(change => {
    const id = String(change.fileId || change.file && change.file.id || '').trim();
    if (id) latest[id] = change;
  });
  const updates = [];
  const additions = [];
  Object.keys(latest).forEach(id => {
    const change = latest[id];
    const old = byId[id];
    let row = null;
    if (!change.removed && !change.file) {
      _imageIndexAppendError_(job, new Error('Drive لم يُرجع بيانات الملف المتغير؛ بقيت حالته كما هي'));
      return;
    }
    if (!change.removed) {
      try {
        row = _imageIndexMetadataRow_(change.file, job.folder_id);
      } catch (error) {
        _imageIndexAppendError_(job, error);
        return;
      }
    }
    job.files_scanned++;
    if (!row) {
      if (old && String(old.values[6]).toLowerCase() === 'active') {
        const inactive = old.values.slice();
        inactive[5] = _now();
        inactive[6] = 'inactive';
        updates.push({ row: old.row, values: inactive });
        job.files_unavailable++;
      } else {
        job.files_skipped++;
      }
    } else if (!old) {
      additions.push(row);
      job.files_added++;
    } else if (String(old.values[0]) !== row[0] || String(old.values[4]) !== row[4] ||
        String(old.values[6]) !== 'active' || String(old.values[7] || '') !== row[7]) {
      updates.push({ row: old.row, values: row });
      job.files_updated++;
    } else {
      job.files_skipped++;
    }
  });
  updates.sort((a, b) => a.row - b.row);
  let group = [];
  const flush = () => {
    if (!group.length) return;
    sheet.getRange(group[0].row, 1, group.length, H.Product_Images.length).setValues(group.map(item => item.values));
    group = [];
  };
  updates.forEach(item => {
    if (group.length && item.row !== group[group.length - 1].row + 1) flush();
    group.push(item);
  });
  flush();
  if (additions.length) {
    const startRow = Math.max(2, lastRow + 1);
    _imageIndexEnsureRows_(sheet, startRow + additions.length - 1);
    sheet.getRange(startRow, 1, additions.length, H.Product_Images.length).setValues(additions);
  }
  job.files_indexed += additions.length + updates.length;
}

function _imageIndexRunFilesBatch_(job) {
  const params = {
    q: "'" + job.folder_id.replace(/'/g, "\\'") + "' in parents and trashed = false",
    pageSize: _imageIndexConfig_().batchSize,
    fields: 'nextPageToken,files(id,name,mimeType,modifiedTime,parents,trashed)',
    supportsAllDrives: true,
    includeItemsFromAllDrives: true,
  };
  if (job.page_token) params.pageToken = job.page_token;
  const response = _imageIndexDriveApi_('files', params);
  const rows = [];
  (response.files || []).forEach(file => {
    job.files_scanned++;
    try {
      const row = _imageIndexMetadataRow_(file, job.folder_id);
      if (row) rows.push(row);
      else job.files_skipped++;
    } catch (error) {
      _imageIndexAppendError_(job, error);
    }
  });
  if (rows.length) {
    const sheet = _imageIndexSheet_();
    const lastRow = sheet.getLastRow();
    const existingRows = lastRow > 1
      ? sheet.getRange(2, 1, lastRow - 1, H.Product_Images.length).getValues()
      : [];
    const rowById = Object.create(null);
    existingRows.forEach((old, index) => {
      const id = String(old[2] || '').trim();
      if (id) rowById[id] = { row: index + 2, values: old };
    });
    const updates = [];
    const additions = [];
    rows.forEach(row => {
      const existing = rowById[String(row[2])];
      if (!existing) {
        additions.push(row);
        job.files_added++;
      } else {
        if (existing.values.some((value, index) => String(value || '') !== String(row[index] || ''))) {
          updates.push({ row: existing.row, values: row });
          job.files_updated++;
        } else {
          job.files_skipped++;
        }
      }
    });
    updates.forEach(update => {
      sheet.getRange(update.row, 1, 1, H.Product_Images.length).setValues([update.values]);
    });
    if (additions.length) {
      const firstRow = Math.max(2, lastRow + 1);
      _imageIndexEnsureRows_(sheet, firstRow + additions.length - 1);
      sheet.getRange(firstRow, 1, additions.length, H.Product_Images.length).setValues(additions);
    }
    job.files_indexed += additions.length + updates.length;
  }
  if (response.nextPageToken) {
    job.page_token = response.nextPageToken;
  } else {
    job.phase = 'changes';
    job.page_token = job.start_token;
  }
  job.status = 'continuing';
}

function _imageIndexRunChangesBatch_(job) {
  const response = _imageIndexDriveApi_('changes', {
    pageToken: job.page_token,
    pageSize: _imageIndexConfig_().batchSize,
    includeRemoved: true,
    supportsAllDrives: true,
    includeItemsFromAllDrives: true,
    fields: 'nextPageToken,newStartPageToken,changes(fileId,removed,file(id,name,mimeType,modifiedTime,parents,trashed))',
  });
  const changes = response.changes || [];
  if (changes.length) _imageIndexApplyChanges_(job, changes);
  if (response.nextPageToken) {
    job.page_token = response.nextPageToken;
    job.status = 'continuing';
    return;
  }
  if (!response.newStartPageToken) throw new Error('Drive API did not return the next changes token');
  const properties = PropertiesService.getScriptProperties();
  properties.setProperty(IMAGE_INDEX_CHANGES_TOKEN_PROPERTY_, response.newStartPageToken);
  properties.setProperty(IMAGE_INDEX_FOLDER_PROPERTY_, job.folder_id);
  job.page_token = '';
  job.status = job.error_count ? 'completed_with_errors' : 'completed';
  job.completed_at = _now();
}

function _imageIndexRestartAsFull_(job) {
  const token = _imageIndexStartToken_();
  const sheet = _imageIndexSheet_();
  _imageIndexEnsureSchema_(sheet);
  _imageIndexClearRows_(sheet);
  job.mode = 'bootstrap';
  job.phase = 'files';
  job.start_token = token;
  job.page_token = '';
  job.files_scanned = 0;
  job.files_indexed = 0;
  job.files_added = 0;
  job.files_updated = 0;
  job.files_unavailable = 0;
  job.files_skipped = 0;
  job.error_count = 0;
  job.errors = [];
  job.batch_failures = 0;
  job.token_restarts = Number(job.token_restarts || 0) + 1;
  job.last_error = 'انتهت صلاحية رمز Drive؛ بدأ فحص كامل جديد';
  job.status = 'continuing';
}

function _imageIndexEnsureTrigger_() {
  const exists = ScriptApp.getProjectTriggers().some(trigger =>
    trigger.getHandlerFunction() === IMAGE_INDEX_TRIGGER_FUNCTION_);
  if (!exists) ScriptApp.newTrigger(IMAGE_INDEX_TRIGGER_FUNCTION_).timeBased().everyMinutes(1).create();
}

function _imageIndexDeleteTriggers_() {
  ScriptApp.getProjectTriggers().forEach(trigger => {
    if (trigger.getHandlerFunction() === IMAGE_INDEX_TRIGGER_FUNCTION_) ScriptApp.deleteTrigger(trigger);
  });
}

function continueImageIndexJob() {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(1000)) return;
  try {
    const job = _imageIndexReadJob_();
    if (!job || !['pending', 'running', 'continuing'].includes(job.status)) {
      _imageIndexDeleteTriggers_();
      return;
    }
    job.status = 'running';
    job.last_error = null;
    try {
      if (job.phase === 'files') _imageIndexRunFilesBatch_(job);
      else _imageIndexRunChangesBatch_(job);
      job.batch_failures = 0;
    } catch (error) {
      const message = _imageIndexSafeError_(error);
      if (/Drive API 410|page.?token|start.?page.?token/i.test(message) &&
          Number(job.token_restarts || 0) < 2) {
        _imageIndexRestartAsFull_(job);
      } else {
        job.batch_failures = Number(job.batch_failures || 0) + 1;
        job.last_error = message;
        if (job.batch_failures >= 3) {
          job.status = 'failed';
          job.completed_at = _now();
        } else {
          job.status = 'continuing';
        }
        _imageIndexAppendError_(job, error);
      }
    }
    _imageIndexSaveJob_(job);
    if (['completed', 'completed_with_errors', 'failed', 'cancelled'].includes(job.status)) {
      _imageIndexDeleteTriggers_();
    }
  } finally {
    lock.releaseLock();
  }
}

function _imageIndexJobStatus_() {
  return _imageIndexPublicStatus_(_imageIndexReadJob_());
}

function resumeImageIndexJob() {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(5000)) throw _apiError('IMAGE_INDEX_BUSY', 'يتم تحديث حالة فهرس الصور؛ حاول مجدداً', true);
  try {
    const job = _imageIndexReadJob_();
    if (!job || !['failed', 'pending', 'running', 'continuing'].includes(job.status)) {
      throw _apiError('IMAGE_INDEX_NOT_RESUMABLE', 'لا توجد مهمة قابلة للاستكمال', false);
    }
    job.status = 'continuing';
    job.batch_failures = 0;
    job.last_error = null;
    _imageIndexSaveJob_(job);
    _imageIndexEnsureTrigger_();
    return _imageIndexPublicStatus_(job);
  } finally {
    lock.releaseLock();
  }
}

function cancelImageIndexJob() {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(5000)) throw _apiError('IMAGE_INDEX_BUSY', 'يتم تحديث حالة فهرس الصور؛ حاول مجدداً', true);
  try {
    const job = _imageIndexReadJob_();
    if (!job || !['pending', 'running', 'continuing'].includes(job.status)) return _imageIndexPublicStatus_(job);
    job.status = 'cancelled';
    job.completed_at = _now();
    _imageIndexSaveJob_(job);
    _imageIndexDeleteTriggers_();
    return _imageIndexPublicStatus_(job);
  } finally {
    lock.releaseLock();
  }
}

function _imageIndexScheduleStatus_() {
  return PropertiesService.getScriptProperties().getProperty(IMAGE_INDEX_SCHEDULED_PROPERTY_) === 'true';
}

function _imageIndexSetSchedule_(enabled) {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(5000)) throw _apiError('IMAGE_INDEX_BUSY', 'يتم تحديث حالة فهرس الصور؛ حاول مجدداً', true);
  try {
    const matching = ScriptApp.getProjectTriggers().filter(trigger =>
      trigger.getHandlerFunction() === IMAGE_INDEX_SCHEDULE_TRIGGER_FUNCTION_);
    if (enabled && !matching.length) {
      ScriptApp.newTrigger(IMAGE_INDEX_SCHEDULE_TRIGGER_FUNCTION_).timeBased().everyHours(6).create();
    } else if (!enabled) {
      matching.forEach(trigger => ScriptApp.deleteTrigger(trigger));
    }
    PropertiesService.getScriptProperties().setProperty(IMAGE_INDEX_SCHEDULED_PROPERTY_, enabled ? 'true' : 'false');
    return { success: true, scheduled_update: enabled };
  } finally {
    lock.releaseLock();
  }
}

function scheduledImageIndexUpdate() {
  return rebuildImageIndex({ operation: 'update' });
}

// ============================================================
// 8. الطلبات (Orders)
// ============================================================
function _handleGetOrders(body, user) {
  const startedAt = Date.now();
  const userRole = _normalizeRole(user.role);
  let orders = _all('Orders');

  if (userRole === 'customer') {
    const customerId = user.customer_id;
    if (!customerId) {
      throw _apiError('ACCOUNT_NOT_LINKED', 'حساب العميل غير مرتبط بملف عميل', false);
    }
    orders = orders.filter(o => String(o.customer_id) === String(customerId));
  } else if (['admin', 'manager', 'accountant', 'warehouse'].includes(userRole)) {
    // الإدارة ترى الكل أو حسب الفلتر
    if (body.customer_id) {
      orders = orders.filter(o => String(o.customer_id) === String(body.customer_id));
    }
  } else {
    throw new Error('غير مصرح لك بعرض الطلبات');
  }

  orders = orders.filter(o => o.status !== 'deleted');
  if (body.status) {
    orders = orders.filter(o => String(o.status) === String(body.status));
  }
  const customersById = {};
  _all('Customers').forEach(customer => {
    customersById[String(customer.customer_id)] = customer;
  });
  const orderItems = _all('Order_Items');
  orders = orders.map(o => {
    const customer = customersById[String(o.customer_id)];
    const netTotal = _orderNetTotalInCurrency_(o, orderItems);
    return {
      ...(userRole === 'admin' || userRole === 'manager' || userRole === 'accountant'
          ? o
          : _withoutInternalOrderFields(_withoutFinancialFields(o, userRole))),
      total_amount: netTotal,
      currency_decimals: _orderCurrencyDecimals_(o.currency || 'USD'),
      // إضافة id كمرادف لـ order_id للتوافق مع Flutter
      id: o.order_id || '',
      order_number: o.order_number || o.order_id || '',
      customer_name: o.customer_name || (customer ? customer.full_name : 'غير معروف'),
      status_text: _getStatusTextAr(o.status),
      is_new: o.is_new === 'true' || o.is_new === true || o.is_read === 'false' || o.is_read === false || o.is_read === '0',
    };
  });

  orders.sort((a, b) => {
    const dateA = new Date(a.created_at || 0);
    const dateB = new Date(b.created_at || 0);
    return dateB - dateA;
  });

  Logger.log(
    'orders_list_ms=' + (Date.now() - startedAt) +
    ' order_count=' + orders.length +
    ' role=' + userRole
  );
  return { orders: orders };
}

/**
 * معالجة جلب تفاصيل الطلب
 * تدعم البحث بـ order_id أو order_number
 */
function _handleOrderDetails(body, user) {
  const identifier = resolveOrderIdentifier_(body);

  if (!identifier) {
    throw _apiError('ORDER_IDENTIFIER_REQUIRED', 'رقم أو معرف الطلب مطلوب.', false);
  }

  // 1. البحث عن المعرف المرجعي الحقيقي (order_id)
  const orders = _all('Orders');
  const order = orders.find(o =>
    String(o.order_id) === String(identifier) ||
    String(o.order_number || o.order_no) === String(identifier)
  );

  if (!order) {
    throw _apiError('ORDER_NOT_FOUND', 'الطلب غير موجود.', false);
  }

  const realOrderId = String(order.order_id);
  _requireOrderOwnership(user, order);

  // 2. استخدام المعرف المرجعي الحقيقي لجلب جميع البيانات المرتبطة
  return _handleOrderDetailsWithRealId(order, realOrderId, user);
}

function _handleOrderDetailsWithRealId(order, orderId, user) {
  const startedAt = Date.now();
  const userRole = _normalizeRole(user.role);
  const allOrderItems = _all('Order_Items');
  const items = allOrderItems.filter(i => String(i.order_id) === orderId);
  const products = _all('Products');
  const inventorySummary = _reservationSummaryByCode_();
  const productsByCode = {};
  products.forEach(product => {
    productsByCode[String(product.code)] = product;
  });
  const imageIndex = _all('Product_Images');
  const allOrderShipments = _all('Shipments')
    .filter(s => String(s.order_id) === orderId);
  const shipment = allOrderShipments.length
    ? allOrderShipments[allOrderShipments.length - 1]
    : null;
  const customer = _all('Customers').find(c => c.customer_id === order.customer_id);

  // بناء خريطة للبحث السريع عن الصور O(1)
  const imageMaps = _buildImageIndexMaps_(imageIndex);

  const detailedItems = items.map(i => {
    const p = productsByCode[String(i.code)];
    let imageUrl = '';

    if (p) {
      const imgData = _findIndexedProductImage_(p, imageMaps);

      if (imgData) {
        imageUrl = imgData.image_url;
      }
    }

    const item = {
      item_id: i.item_id || '',
      code: i.code || '',
      name: i.name_snapshot || (p ? p.name : (i.name || 'منتج غير معروف')),
      unit: i.unit || (p ? p.unit : ''),
      unit_factor: i.unit_factor !== undefined && i.unit_factor !== '' ? Number(i.unit_factor) : null,
      base_price_snapshot: i.base_price_snapshot !== undefined && i.base_price_snapshot !== '' ? Number(i.base_price_snapshot) : null,
      unit_price_snapshot: i.unit_price_snapshot !== undefined && i.unit_price_snapshot !== ''
        ? Number(i.unit_price_snapshot)
        : (i.display_price_snapshot !== undefined && i.display_price_snapshot !== ''
            ? Number(i.display_price_snapshot)
            : null),
      unit_1: i.unit_1 || (p ? p.unit_1 || '' : ''),
      unit_2: i.unit_2 || (p ? p.unit_2 || '' : ''),
      factor_2: i.factor_2 !== undefined && i.factor_2 !== '' ? Number(i.factor_2) : (p && p.factor_2 !== '' ? Number(p.factor_2) : null),
      unit_3: i.unit_3 || (p ? p.unit_3 || '' : ''),
      factor_3: i.factor_3 !== undefined && i.factor_3 !== '' ? Number(i.factor_3) : (p && p.factor_3 !== '' ? Number(p.factor_3) : null),
      image_url: imageUrl,

      // الكميات الصريحة
      quantity_requested: i.quantity_requested !== undefined && i.quantity_requested !== '' ? Number(i.quantity_requested) : null,
      quantity_approved: i.quantity_approved !== undefined && i.quantity_approved !== '' ? Number(i.quantity_approved) : null,
      quantity_prepared: i.quantity_prepared !== undefined && i.quantity_prepared !== '' ? Number(i.quantity_prepared) : null,

      // الأسعار (سيتم حذفها للأدوار غير المصرح لها)
      price_offer: i.display_price_snapshot !== undefined && i.display_price_snapshot !== '' ? Number(i.display_price_snapshot) : null,
      final_price: i.final_price !== undefined && i.final_price !== '' ? Number(i.final_price) : null,
      default_price: i.unit_price_snapshot !== undefined && i.unit_price_snapshot !== ''
        ? Number(i.unit_price_snapshot)
        : (i.display_price_snapshot !== undefined && i.display_price_snapshot !== ''
            ? Number(i.display_price_snapshot)
            : null),
      total_price: i.total_price !== undefined && i.total_price !== '' ? Number(i.total_price) : null,

      status: i.status || 'pending',
      stock_available: p ? Number(p.quantity || 0) : 0,
      accountant_note: i.accountant_note || '',
      warehouse_note: i.warehouse_note || '',
      warehouse_package_numbers: i.warehouse_package_numbers || '',
      warehouse_package_type: i.warehouse_package_type || '',
      warehouse_custom_package_type: i.warehouse_custom_package_type || '',
      customer_note: i.customer_note || i.note || '',
      note: i.customer_note || i.note || ''
    };
    if (p) {
      _applyInventorySummaryForRole_(
        item, p, userRole, inventorySummary
      );
    }

    if (i.offer_id) {
      item.offer_id = i.offer_id;
      item.offer_revision = Number(i.offer_revision);
      item.offer_old_price = Number(i.offer_old_price);
      item.offer_min_quantity = Number(i.offer_min_quantity);
      item.offer_starts_at = _offerTime_(i.offer_starts_at);
      item.offer_ends_at = _offerTime_(i.offer_ends_at);
    }

    // تطبيق أمان الحقول على مستوى العناصر
    if (userRole === 'warehouse') {
      delete item.base_price_snapshot;
      delete item.unit_price_snapshot;
      delete item.offer_old_price;
      delete item.price_offer;
      delete item.final_price;
      delete item.default_price;
      delete item.total_price;
    } else if (userRole === 'customer') {
      delete item.stock_available;
      delete item.warehouse_note;
      delete item.warehouse_package_numbers;
      delete item.warehouse_package_type;
      delete item.warehouse_custom_package_type;
    } else if (!['admin', 'manager', 'accountant'].includes(userRole)) {
      delete item.accountant_note;
      delete item.warehouse_note;
    }
    return item;
  });
  if (['admin', 'accountant'].includes(userRole)) {
    detailedItems.forEach(item => {
      const product = productsByCode[String(item.code)];
      if (!product) return;
      const wholesalePrice = _productPriceForUnit_(
        product,
        product.wholesale_price,
        item.unit
      );
      const quantityPrice = _productPriceForUnit_(
        product,
        product.quantity_price,
        item.unit
      );
      if (wholesalePrice != null) item.wholesale_price = wholesalePrice;
      if (quantityPrice != null) item.quantity_price = quantityPrice;
      item.quantity_threshold = product.quantity_threshold === '' ||
          product.quantity_threshold == null
        ? null
        : Number(product.quantity_threshold);
      item.quantity_unit =
        product.quantity_unit || product.unit_1 || '';
    });
  }
  if (['admin', 'manager', 'accountant'].includes(userRole) &&
      order.customer_id) {
    const suggestionSheet = _ss().getSheetByName('Customer_Product_Prices');
    const suggestionRows = suggestionSheet
      ? _all('Customer_Product_Prices')
      : [];
    detailedItems.forEach(item => {
      const product = productsByCode[String(item.code)];
      const suggestion = _customerPriceSuggestion_(
        suggestionRows,
        order.customer_id,
        product,
        item.unit,
        order.currency || 'USD',
        orderId
      );
      if (!suggestion) return;
      item.suggested_price = suggestion.price;
      item.suggested_price_factor = suggestion.factor;
      item.suggested_price_currency = suggestion.currency;
      item.suggested_price_updated_at = suggestion.updated_at;
      item.suggested_price_source =
        suggestion.source_number || suggestion.source_type;
    });
  }

  // تطبيق أمان الحقول على مستوى الطلب الرئيسي
  let safeOrder = Object.assign({}, order);
  if (userRole === 'warehouse') {
    safeOrder = _withoutFinancialFields(safeOrder, userRole);
    safeOrder = _withoutInternalOrderFields(safeOrder);
  } else if (userRole === 'customer') {
    safeOrder = _withoutInternalOrderFields(safeOrder);
  }

  // حساب معلومات الرصيد بشكل منفصل وصحيح
  let balanceInfo = null;
  let currentOrderTotal = 0;
  if (customer && userRole !== 'warehouse') {
    const allPayments = _all('Payments');
    const allOrders = _all('Orders');
    const itemsByOrderId = {};
    allOrderItems.forEach(item => {
      const itemOrderId = String(item.order_id || '').trim();
      if (!itemsByOrderId[itemOrderId]) itemsByOrderId[itemOrderId] = [];
      itemsByOrderId[itemOrderId].push(item);
    });

    // تصفية الدفعات والطلبات للعميل الحالي
    const customerPayments = allPayments.filter(p => p.customer_id === order.customer_id);
    const customerOrders = allOrders.filter(o =>
      o.customer_id === order.customer_id &&
      !['cancelled', 'deleted'].includes(String(o.status || '').toLowerCase())
    );

    // حساب إجمالي الدفعات
    let paymentsNeedFinancialReview = false;
    const totalPaid = customerPayments.reduce((sum, payment) => {
      const equivalent = _paymentEquivalentUsd_(payment);
      if (equivalent === null) {
        paymentsNeedFinancialReview = true;
        return sum;
      }
      return sum + (String(payment.action_type || 'receive') === 'pay'
        ? -equivalent : equivalent);
    }, 0);

    // حساب الرصيد السابق (الفواتير السابقة فقط، باستثناء الطلب الحالي)
    let previousOrdersTotal = 0;
    let ordersNeedFinancialReview = false;
    const currentOrderId = String(order.order_id || '').trim();

    customerOrders.forEach(o => {
      const orderItems = itemsByOrderId[String(o.order_id || '').trim()] || [];

      let orderSum = 0;
      orderItems.forEach(item => {
        // حساب فقط البنود المتوفرة والمسعرة
        const isUnavailable = String(item.status || '').toLowerCase() === 'unavailable';
        if (!isUnavailable) {
          const price = Number(item.final_price || item.display_price_snapshot || 0);
          const qty = Number(item.quantity_approved || item.quantity_requested || 0);
          orderSum += price * qty;
        }
      });

      const isFinancialStatus = _isOrderFinanciallyPosted_(o);

      // إذا كان هذا هو الطلب الحالي، لا تدخله في الرصيد السابق
      if (String(o.order_id || '').trim() === currentOrderId) {
        currentOrderTotal = orderSum;
      } else if (isFinancialStatus) {
        // تضاف فقط الطلبات "المرحلة" للرصيد السابق
        const savedTotal = Number(o.total);
        const savedDiscount = Number(o.discount || 0);
        let orderValue = o.total !== '' && o.total != null && Number.isFinite(savedTotal)
          ? savedTotal
          : _roundOrderAmount_(orderSum - (Number.isFinite(savedDiscount) ? savedDiscount : 0));
        const currency = String(o.currency || 'USD').toUpperCase();
        const rate = _orderExchangeRate_(o);
        if (currency === 'SYP') {
          if (rate > 0) orderValue /= rate;
          else {
            ordersNeedFinancialReview = true;
            return;
          }
        } else if (currency !== 'USD') {
          ordersNeedFinancialReview = true;
          return;
        }
        previousOrdersTotal += orderValue;
      }
    });
    const canonicalCurrentTotal = _orderNetTotalInCurrency_(order, allOrderItems);
    currentOrderTotal = canonicalCurrentTotal === null
      ? _roundOrderAmount_(currentOrderTotal - Number(order.discount || 0))
      : canonicalCurrentTotal;
    const currentCurrency = String(order.currency || 'USD').toUpperCase();
    const currentRate = _orderExchangeRate_(order);
    if (currentCurrency === 'SYP') {
      if (currentRate > 0) currentOrderTotal /= currentRate;
      else {
        ordersNeedFinancialReview = true;
        currentOrderTotal = 0;
      }
    } else if (currentCurrency !== 'USD') {
      ordersNeedFinancialReview = true;
      currentOrderTotal = 0;
    }

    // الرصيد السابق = مجموع الفواتير السابقة - مجموع الدفعات السابقة + الرصيد الافتتاحي
    const openingBalance = Number(customer.opening_usd || 0);
    const previousBalance = previousOrdersTotal - totalPaid + openingBalance;

    // الرصيد الجديد = الرصيد السابق + صافي الفاتورة الحالية
    const financialCurrentTotal = _isOrderFinanciallyPosted_(order)
      ? currentOrderTotal : 0;
    const newBalance = previousBalance + financialCurrentTotal;

    balanceInfo = {
      previous_balance: previousBalance,
      current_invoice_total: financialCurrentTotal,
      current_order_not_financially_posted: !_isOrderFinanciallyPosted_(order),
      total_paid: totalPaid,
      needs_financial_review: paymentsNeedFinancialReview || ordersNeedFinancialReview,
      opening_balance: openingBalance,
      new_balance: newBalance,
      currency: 'USD'
    };
  }

  const orderResponse = {
    order_id: orderId,
    order_number: order.order_number || order.order_no || orderId,
    customer_id: order.customer_id || '',
    customer_name: order.customer_name || (customer ? customer.full_name : '') || 'غير معروف',
    customer_phone: customer ? (_customerPhonesForPrint_()[String(order.customer_id)] ||
      (typeof customer.phone === 'string' ? customer.phone : '')) : '',
    status: order.status || '',
    normalized_status: _getStatusTextAr(order.status),
    currency: order.currency || 'USD',
    currency_decimals: _orderCurrencyDecimals_(order.currency || 'USD'),
    note: order.note || '',
    accountant_notes: ['admin', 'manager', 'accountant', 'customer', 'warehouse']
      .includes(userRole) ? order.accountant_notes || '' : '',
    accounting_invoice_no: order.accounting_invoice_no == null
      ? ''
      : String(order.accounting_invoice_no),
    accounting_invoice_no_updated_by: order.accounting_invoice_no_updated_by || '',
    accounting_invoice_no_updated_at: order.accounting_invoice_no_updated_at || '',
    created_at: order.created_at || '',
    updated_at: order.updated_at || '',
    created_by: order.created_by || '',
    preorder_accepted: String(order.preorder_accepted || '').toLowerCase() === 'true',
    financial_posting_status: String(order.financial_posting_status || ''),
    financial_posting_id: String(order.financial_posting_id || ''),
    financial_posted_at: String(order.financial_posted_at || ''),
    due_date: String(order.due_date || ''),
    payment_term_days: Number(order.payment_term_days || 0),
    credit_override_reason: ['admin', 'manager', 'accountant'].includes(userRole)
      ? String(order.credit_override_reason || '')
      : '',
    items: detailedItems
  };
  if (userRole !== 'warehouse') {
    orderResponse.total_amount = currentOrderTotal;
    if (['admin', 'manager', 'accountant'].includes(userRole)) {
      orderResponse.subtotal = Number(order.subtotal || 0);
    }
    orderResponse.total_requested = detailedItems.reduce(
      (sum, item) => sum + ((item.price_offer || item.default_price || 0) * (item.quantity_requested || 0)),
      0
    );
    orderResponse.total_final = currentOrderTotal;
    if (['admin', 'manager', 'accountant'].includes(userRole)) {
      orderResponse.discount = Number(order.discount || 0);
      orderResponse.discount_type = order.discount_type || '';
      orderResponse.discount_input = order.discount_input || '';
      orderResponse.discount_reason = order.discount_reason || '';
      orderResponse.discount_status = order.discount_status || '';
      orderResponse.discount_approved_by = order.discount_approved_by || '';
      orderResponse.discount_approved_at = order.discount_approved_at || '';
    }
  } else {
    delete orderResponse.accounting_invoice_no;
    delete orderResponse.accounting_invoice_no_updated_by;
    delete orderResponse.accounting_invoice_no_updated_at;
  }
  if (userRole === 'customer') {
    delete orderResponse.accounting_invoice_no;
    delete orderResponse.accounting_invoice_no_updated_by;
    delete orderResponse.accounting_invoice_no_updated_at;
    delete orderResponse.discount;
    delete orderResponse.discount_type;
    delete orderResponse.discount_input;
    delete orderResponse.discount_reason;

    const invoiceStatuses = [
      'priced', 'customer_confirmed', 'approved', 'preparing', 'prepared',
      'ready_for_shipping', 'shipping', 'shipped', 'delivered', 'completed'
    ];
    if (invoiceStatuses.includes(String(order.status || '').toLowerCase())) {
      const invoiceDiscount = Number(order.discount || 0);
      const storedSubtotal = order.subtotal === '' || order.subtotal == null
        ? null
        : Number(order.subtotal);
      const invoiceNetTotal = _orderNetTotalInCurrency_(order, allOrderItems);
      const invoiceSubtotal = storedSubtotal != null &&
          Number.isFinite(storedSubtotal)
        ? storedSubtotal
        : (invoiceNetTotal != null && Number.isFinite(invoiceDiscount)
            ? _roundOrderCurrencyAmount_(
                invoiceNetTotal + invoiceDiscount,
                order.currency || 'USD'
              )
            : null);

      if (invoiceSubtotal != null &&
          Number.isFinite(invoiceDiscount) &&
          invoiceNetTotal != null) {
        orderResponse.invoice_subtotal = invoiceSubtotal;
        orderResponse.invoice_discount = invoiceDiscount;
        orderResponse.invoice_net_total = invoiceNetTotal;
      }
    }
  }
  if (!['admin', 'manager', 'accountant'].includes(userRole)) {
    delete orderResponse.accounting_invoice_no;
    delete orderResponse.accounting_invoice_no_updated_by;
    delete orderResponse.accounting_invoice_no_updated_at;
    delete orderResponse.discount;
    delete orderResponse.discount_type;
    delete orderResponse.discount_input;
    delete orderResponse.discount_reason;
  }

  const orderMap = {};
  orderMap[orderId] = order;
  const invoiceMap = {};
  const safeShipments = allOrderShipments.map(item => {
    const enriched = _shipmentWithSummary_(item, orderMap, invoiceMap);
    if (['admin', 'manager', 'accountant'].includes(userRole)) return enriched;
    const safe = Object.assign({}, enriched);
    delete safe.accounting_invoice_no;
    delete safe.accounting_invoice_no_updated_by;
    delete safe.accounting_invoice_no_updated_at;
    return userRole === 'warehouse'
      ? _withoutFinancialFields(safe, userRole)
      : safe;
  });
  const safeShipment = safeShipments.length
    ? Object.assign({}, safeShipments[safeShipments.length - 1], {
        all_shipments: safeShipments
      })
    : null;

  Logger.log(
    'order_details_ms=' + (Date.now() - startedAt) +
    ' item_count=' + detailedItems.length +
    ' role=' + userRole
  );
  return {
    order: orderResponse,
    shipment: safeShipment,
    balanceInfo: userRole === 'warehouse' ? null : balanceInfo
  };
}


/**
 * دالة موحدة لاستخراج معرف الطلب من body
 * تدعم عدة صيغ لاسم الحقل
 */
function resolveOrderIdentifier_(body) {
  if (!body || typeof body !== 'object') return '';

  const possibleKeys = [
    'order_id', 'orderId', 'orderid',
    'order_number', 'orderNumber', 'ordernumber',
    'order_no', 'orderNo',
    'id'
  ];

  for (const key of possibleKeys) {
    const val = body[key];
    if (val !== undefined && val !== null && String(val).trim() !== '') {
      return String(val).trim();
    }
  }

  return '';
}

/**
 * Generates ORD-YYMMDD-NNNNN with an annual sequence while the caller holds ScriptLock.
 */
function _generateOrderNumber(existingOrders, now) {
  const createdAt = now || new Date();
  const timeZone = Session.getScriptTimeZone();
  const datePrefix = Utilities.formatDate(createdAt, timeZone, 'yyMMdd');
  const yearPrefix = 'ORD-' + datePrefix.substring(0, 2);
  const props = PropertiesService.getScriptProperties();
  const propKey = 'SEQ_ORD_' + datePrefix.substring(0, 2);
  const savedSequence = props.getProperty(propKey);
  let current = savedSequence == null ? 0 : Number(savedSequence);
  if (!Number.isSafeInteger(current) || current < 0) {
    throw _apiError('ORDER_SEQUENCE_INVALID', 'عداد أرقام الطلبات غير صالح', false);
  }

  // Recover from a missing/reset annual property. This full scan is one-time per
  // annual sequence; subsequent allocations use the centrally locked property.
  if (savedSequence == null) {
    (existingOrders || []).forEach(order => {
      const number = String(order.order_number || '');
      const match = number.match(/^ORD-(\d{6})-(\d{5})$/);
      if (match && number.startsWith(yearPrefix)) {
        current = Math.max(current, Number(match[2]));
      }
    });
  }
  if (current >= 99999) {
    throw _apiError('ORDER_SEQUENCE_EXHAUSTED', 'اكتمل تسلسل الطلبات لهذه السنة', false);
  }

  const next = current + 1;
  props.setProperty(propKey, String(next));
  return 'ORD-' + datePrefix + '-' + String(next).padStart(5, '0');
}

/**
 * Generates a globally shared SAL number while the caller holds ScriptLock.
 */
function _generateSalesInvoiceNumber_(existingInvoices, createdAt) {
  const date = createdAt || new Date();
  const datePrefix = Utilities.formatDate(
    date,
    Session.getScriptTimeZone(),
    'yyMMdd'
  );
  const year = datePrefix.substring(0, 2);
  const propertyKey = 'SEQ_SAL_' + year;
  const properties = PropertiesService.getScriptProperties();
  const savedValue = properties.getProperty(propertyKey);
  let current = savedValue == null ? 500000 : Number(savedValue);
  if (!Number.isSafeInteger(current) || current < 500000) {
    throw _apiError(
      'SALES_INVOICE_SEQUENCE_INVALID',
      'عداد فواتير المبيعات لهذه السنة غير صالح',
      false
    );
  }

  (existingInvoices || []).forEach(invoice => {
    const match = String(invoice.invoice_number || '')
      .match(/^SAL-(\d{6})-(\d{6})$/);
    if (match && match[1].substring(0, 2) === year) {
      current = Math.max(current, Number(match[2]));
    }
  });
  if (current >= 999999) {
    throw _apiError(
      'SALES_INVOICE_SEQUENCE_EXHAUSTED',
      'اكتمل نطاق أرقام فواتير المبيعات لهذه السنة؛ لم يُعد العداد إلى البداية',
      false
    );
  }

  const next = current + 1;
  properties.setProperty(propertyKey, String(next));
  return 'SAL-' + datePrefix + '-' + String(next).padStart(6, '0');
}

/**
 * معالجة إنشاء طلب جديد
 * ينشئ order_id فريد ويربط البنود به
 */
function _handleCreateOrder(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'customer']);
  // استخدام LockService لمنع التكرار
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) {
    throw _apiError('BUSY', 'جاري معالجة طلب آخر، يرجى الانتظار قليلاً', true);
  }
  let lockHeld = true;

  try {
    // التحقق من هوية العميل
    let customerId = '';
    if (user && user.role === 'customer') {
      customerId = user.customer_id;
    } else {
      customerId = body.customer_id || body.customerId;
    }

    if (!customerId) {
      throw _apiError('CUSTOMER_REQUIRED', 'لم يتم تحديد العميل', false);
    }

    // التحقق من وجود بنود
    const items = body.items || body.orderItems;
    if (!items || !Array.isArray(items) || items.length === 0) {
      throw _apiError('EMPTY_ORDER', 'لا يمكن إرسال طلب فارغ', false);
    }

    const clientRequestId = String(
      body.client_request_id || body.request_id || body.requestId || ''
    ).trim();
    if (!clientRequestId) {
      throw _apiError('CLIENT_REQUEST_ID_REQUIRED', 'معرف العملية مطلوب لإرسال الطلب بأمان', false);
    }

    const existingOrders = _all('Orders');
    const existing = existingOrders.find(o =>
      String(o.client_request_id || '').trim() === clientRequestId
    );
    if (existing) {
      _requireOrderOwnership(user, existing);
      if (String(existing.customer_id) !== String(customerId)) {
        throw _apiError('REQUEST_ID_CONFLICT', 'معرف العملية مستخدم لطلب آخر', false);
      }
      const savedItems = _all('Order_Items').filter(
        item => String(item.order_id) === String(existing.order_id)
      );
      if (savedItems.length !== items.length) {
        throw _apiError('ORDER_RETRY_INCOMPLETE', 'تعذر التحقق من اكتمال الطلب السابق؛ يرجى مراجعة الدعم قبل إعادة الإرسال', false);
      }
      return {
        success: true,
        message: 'تم استلام الطلب مسبقاً',
        order_id: existing.order_id,
        order_number: existing.order_number || existing.order_id,
        is_duplicate: true
      };
    }

    const customer = _all('Customers').find(c => c.customer_id === customerId);
    if (!customer && user.role === 'customer') {
      throw _apiError('CUSTOMER_NOT_FOUND', 'ملف العميل المرتبط بالحساب غير موجود', false);
    }
    if (customer) _creditLimitOverride_(customer, 0, null, '');

    // Validate every line before writing the order header or any item.
    const productsByCode = {};
    _all('Products').forEach(product => {
      productsByCode[String(product.code)] = product;
    });
    _ensureCurrencySchema_();
    const rateRows = _currencyRateRows_().sort(function(a, b) {
      return Date.parse(b.effective_from) - Date.parse(a.effective_from);
    });
    const activeRate = rateRows[0];
    if (!activeRate) {
      throw _apiError(
        'EXCHANGE_RATE_NOT_CONFIGURED',
        'لا يوجد سعر صرف محفوظ؛ لا يمكن حفظ الطلب قبل إدخال سعر الصرف',
        false
      );
    }
    const fxRate = Number(activeRate.rate);
    const currencySettings = _currencySettings_();
    const requestedCurrency = user.role === 'customer'
      ? (_customerDisplayCurrencyOrNull_(user.customer_id) ||
          currencySettings.customer_display_currency)
      : currencySettings.base_currency;
    const hasOfferClaims = items.some(item => item && typeof item === 'object' &&
      ['offer_id', 'offer_revision', 'offer_price'].some(key => Object.prototype.hasOwnProperty.call(item, key)));
    if (hasOfferClaims) _requireColumns_('Offers', H.Offers);
    const offers = hasOfferClaims ? _all('Offers') : [];
    const offerCheckTime = Date.now();
    const validatedItems = items.map(item => {
      if (!item || typeof item !== 'object' || Array.isArray(item)) {
        throw _apiError('INVALID_ORDER_ITEM', 'بند الطلب غير صالح', false);
      }
      const qty = Number(item.quantity ?? item.quantity_requested);
      const code = String(item.code || '').trim();
      if (!code || !Number.isFinite(qty) || qty <= 0) {
        throw _apiError('INVALID_ORDER_ITEM', 'يوجد بند بكمية أو كود غير صالح', false);
      }
      const product = productsByCode[code];
      if (!product) {
        throw _apiError('PRODUCT_NOT_FOUND', 'المنتج غير موجود: ' + code, false);
      }
      const productCurrency =
        String(product.currency || 'USD').trim().toUpperCase();
      if (!['USD', 'SYP'].includes(productCurrency)) {
        throw _apiError('INVALID_PRODUCT_CURRENCY', 'عملة المنتج غير مدعومة: ' + code, false);
      }
      const offer = _orderOfferClaim_(item, offers, productCurrency, offerCheckTime);
      if (offer && !_offerMatchesProduct_(offer, product)) {
        _offerError_('OFFER_CHANGED', 'سعر وحدة المنتج المرتبط بالعرض تغير');
      }
      const unit1 = String(product.unit_1 || '').trim();
      const unit2 = String(product.unit_2 || '').trim();
      const unit3 = String(product.unit_3 || '').trim();
      const duplicateUnits = {};
      [
        [unit1, '1', product.display_price],
        [unit2, product.factor_2, product.price_2],
        [unit3, product.factor_3, product.price_3]
      ].forEach(definition => {
        const label = definition[0];
        if (!label) return;
        const data = String(definition[1]) + '|' + String(definition[2]);
        if (duplicateUnits[label] && duplicateUnits[label] !== data) {
          throw _apiError('CONFLICTING_PRODUCT_UNITS', 'تعريف وحدات المنتج متعارض: ' + code, false);
        }
        duplicateUnits[label] = data;
      });
      const unit = String(item.unit || unit1).trim();
      if (!unit || ![unit1, unit2, unit3].filter(Boolean).includes(unit)) {
        if (offer) _offerError_('OFFER_CHANGED', 'وحدة المنتج المرتبط بالعرض تغيرت');
        throw _apiError('INVALID_PRODUCT_UNIT', 'الوحدة المحددة غير معرفة للمنتج ' + code, false);
      }
      const factor = _productFactorForUnit_(product, unit);
      if (factor == null) {
        throw _apiError('UNIT_CONVERSION_REQUIRED', 'معامل تحويل الوحدة غير مضبوط للمنتج ' + code, false);
      }
      const basePrice = product.display_price === '' ||
          product.display_price == null
        ? product.price
        : product.display_price;
      const unitPrice = _productPriceForUnit_(product, basePrice, unit);
      if (unitPrice == null || String(unitPrice).trim() === '' || !Number.isFinite(Number(unitPrice))) {
        if (Object.prototype.hasOwnProperty.call(item, 'expected_unit_price')) {
          _offerError_('PRICE_CHANGED', 'سعر الوحدة تغير، يرجى تحديث الطلب');
        }
        throw _apiError('UNIT_PRICE_REQUIRED', 'سعر الوحدة غير مضبوط للمنتج ' + code, false);
      }
      const offerComponent = offer ? _offerComponentFor_(offer, code, unit) : null;
      const sourceUnitPrice = offer
        ? Number(offerComponent ? offerComponent.offer_price : offer.offer_price)
        : Number(unitPrice);
      if (Object.prototype.hasOwnProperty.call(item, 'expected_unit_price') &&
          (!['number', 'string'].includes(typeof item.expected_unit_price) ||
           String(item.expected_unit_price).trim() === '' ||
           !Number.isFinite(Number(item.expected_unit_price)) ||
           Number(item.expected_unit_price) !== sourceUnitPrice)) {
        _offerError_('PRICE_CHANGED', 'سعر الوحدة تغير، يرجى تحديث الطلب');
      }
      const convertedPrice = _currencyConvert_(
        sourceUnitPrice, productCurrency, requestedCurrency,
        currencySettings.exchange_rate
      );
      const authoritativePrice = _currencyRound_(
        convertedPrice, requestedCurrency, currencySettings.rounding
      );
      const priceSypUnit = requestedCurrency === 'SYP'
        ? authoritativePrice
        : _currencyRound_(authoritativePrice * fxRate, 'SYP', currencySettings.rounding);
      const priceSyp = _roundSalesAmount_(qty * priceSypUnit, 'SYP');
      const costPerBaseUnit = product.cost_usd === '' || product.cost_usd == null
        ? null
        : Number(product.cost_usd);
      return { item: item, product: product, code: code, unit: unit, quantity: qty, factor: factor,
        unitPrice: authoritativePrice, sourceUnitPrice: sourceUnitPrice,
        priceCurrency: productCurrency, offer: offer,
        priceSyp: priceSyp,
        priceUsdSnapshot: _roundSalesAmount_(priceSyp / fxRate, 'USD'),
        costUsdSnapshot: costPerBaseUnit !== null && Number.isFinite(costPerBaseUnit)
          ? _roundSalesAmount_(qty * factor * costPerBaseUnit, 'USD')
          : '' };
    });
    _validateOfferBundles_(validatedItems);
    const inventorySummary = _reservationSummaryByCode_();
    const requiresPreorderAcceptance = validatedItems.some(line => {
      const summary = inventorySummary[line.code];
      return summary &&
        line.quantity * line.factor > summary.available_for_sale + 0.000001;
    });
    if (requiresPreorderAcceptance && body.preorder_accepted !== true) {
      throw _apiError(
        'PREORDER_CONFIRMATION_REQUIRED',
        'الكمية المتاحة لا تكفي؛ أكد إرسال الطلب كطلب مسبق',
        false
      );
    }

    _requireColumns_('Orders', [
      'order_id', 'order_number', 'customer_id', 'status', 'created_at',
      'updated_at', 'client_request_id', 'reservation_status', 'reserved_at',
      'reservation_expires_at', 'preorder_accepted'
    ]);
    _requireColumns_('Order_Items', [
      'item_id', 'order_id', 'order_number', 'code', 'name_snapshot',
      'unit', 'unit_factor', 'base_price_snapshot', 'unit_price_snapshot',
      'quantity_requested', 'display_price_snapshot'
    ]);
    if (hasOfferClaims) _requireColumns_('Order_Items', [
      'offer_id', 'offer_revision', 'offer_old_price', 'offer_min_quantity',
      'offer_starts_at', 'offer_ends_at'
    ]);

    // The global script lock protects both the annual sequence and this write.
    const orderNumber = _generateOrderNumber(existingOrders);
    const orderId = generateId('ORD', 1, true);
    const itemIds = [].concat(generateId('ITM', validatedItems.length, true));

    const orderObj = {
      order_id: orderId,
      order_number: orderNumber,
      customer_id: customerId,
      customer_name: body.customer_name || (customer ? (customer.full_name || customer.company_name) : 'عميل غير معروف'),
      status: 'pending',
      currency: requestedCurrency,
      exchange_rate_used: currencySettings.exchange_rate,
      rate_id: activeRate.id,
      note: body.note || body.notes || '',
      is_new: 'true',
      is_read: 'false',
      created_at: _now(),
      updated_at: _now(),
      reservation_status: 'reserved',
      reserved_at: _now(),
      reservation_expires_at: '',
      preorder_accepted: requiresPreorderAcceptance ? 'true' : 'false',
      created_by: user ? (user.username || user.user_id) : 'unknown',
      created_by_role: user ? user.role : '',
      client_request_id: clientRequestId
    };

    // حفظ الطلب الرئيسي
    _add('Orders', orderObj);
    if (requiresPreorderAcceptance) {
      _add('Audit_Log', {
        log_id: generateId('AUD', 1, true),
        user_id: user.user_id || '',
        action: 'ACCEPT_PREORDER_SHORTAGE',
        entity: 'Orders',
        entity_id: orderId,
        details: JSON.stringify({
          order_number: orderNumber,
          shortages: validatedItems
            .filter(line => {
              const summary = inventorySummary[line.code];
              return summary &&
                line.quantity * line.factor > summary.available_for_sale + 0.000001;
            })
            .map(line => ({
              code: line.code,
              requested_quantity: line.quantity * line.factor,
              available_quantity:
                Number(inventorySummary[line.code].available_for_sale || 0),
            })),
        }),
        created_at: _now(),
      });
    }

    // حفظ البنود
    let itemsSaved = 0;
    for (let itemIndex = 0; itemIndex < validatedItems.length; itemIndex++) {
      const validated = validatedItems[itemIndex];
      const item = validated.item;
      const product = validated.product;
      const offerComponent = validated.offer
        ? _offerComponentFor_(validated.offer, validated.code, validated.unit) ||
          validated.offer
        : null;
      const offerOldPrice = offerComponent
        ? _currencyRound_(
            _currencyConvert_(
              Number(offerComponent.old_price),
              validated.priceCurrency,
              orderObj.currency,
              currencySettings.exchange_rate
            ),
            orderObj.currency,
            currencySettings.rounding
          )
        : '';
      _add('Order_Items', {
        item_id: itemIds[itemIndex],
        order_id: orderId,
        order_number: orderNumber,
        code: validated.code,
        name_snapshot: product.name || '',
        unit: validated.unit,
        unit_factor: validated.factor,
        base_price_snapshot: product.display_price === '' || product.display_price == null ? '' : Number(product.display_price),
        unit_price_snapshot: validated.unitPrice,
        unit_1: product.unit_1 || '',
        unit_2: product.unit_2 || '',
        factor_2: product.factor_2 || '',
        unit_3: product.unit_3 || '',
        factor_3: product.factor_3 || '',
        quantity_requested: validated.quantity,
        display_price_snapshot: validated.unitPrice,
        offer_id: validated.offer ? validated.offer.offer_id : '',
        offer_revision: validated.offer ? Number(validated.offer.revision) : '',
        offer_old_price: offerOldPrice,
        offer_min_quantity: validated.offer
          ? Number(offerComponent.quantity ?? validated.offer.min_quantity)
          : '',
        offer_starts_at: validated.offer ? _offerTime_(validated.offer.starts_at) : '',
        offer_ends_at: validated.offer ? _offerTime_(validated.offer.ends_at) : '',
        currency: orderObj.currency,
        price_currency: validated.priceCurrency,
        price_syp: validated.priceSyp,
        fx_rate: fxRate,
        fx_source: 'Exchange_Rates:' + activeRate.id,
        price_usd_snapshot: validated.priceUsdSnapshot,
        cost_usd_snapshot: validated.costUsdSnapshot,
        customer_note: item.note || item.customer_note || ''
      });
      itemsSaved++;
    }

    if (itemsSaved === 0) {
      throw new Error('لم يتم حفظ أي بنود في الطلب');
    }
    SpreadsheetApp.flush();
    lock.releaseLock();
    lockHeld = false;
    _sendNotificationToRoles(
      'admin,manager,accountant',
      'طلب جديد',
      'تم استلام طلب جديد رقم #' + orderNumber + ' من ' + orderObj.customer_name,
      'order.created',
      orderId,
      {
        order_id: orderId,
        customer_id: customerId,
        event_id: 'order.created:' + clientRequestId
      },
      false,
      true
    );

    return {
      success: true,
      message: 'تم إرسال الطلبية بنجاح',
      order_id: orderId,
      order_number: orderNumber
    };
  } catch (e) {
    Logger.log('خطأ في إنشاء الطلب: ' + e.message);
    throw e;
  } finally {
    if (lockHeld) lock.releaseLock();
  }
}

function _handleGetOrderByClientRequestId_(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'customer']);
  const clientRequestId = String(body.client_request_id || '').trim();
  if (!clientRequestId || clientRequestId.length > 120) {
    throw _apiError('INVALID_CLIENT_REQUEST_ID', 'معرف العملية غير صالح', false);
  }
  const order = _all('Orders').find(item =>
    String(item.client_request_id || '').trim() === clientRequestId
  );
  if (!order) return { found: false };
  _requireOrderOwnership(user, order);
  return {
    found: true,
    order_id: String(order.order_id || ''),
    order_number: String(order.order_number || order.order_id || ''),
    status: String(order.status || ''),
  };
}

function _prepareOrderFinancialPosting_(order, user, reason, postingStage) {
  _requireColumns_('Orders', [
    'financial_posting_status', 'financial_posting_id',
    'financial_posted_at', 'due_date', 'payment_term_days',
    'credit_override_reason', 'credit_override_by', 'credit_override_at',
  ]);
  const customer = _all('Customers').find(row =>
    String(row.customer_id) === String(order.customer_id)
  );
  if (!customer) {
    throw _apiError('CUSTOMER_NOT_FOUND', 'الزبون المرتبط بالطلب غير موجود', false);
  }
  const orderTotalUsd = _orderNetTotalUsd_(order, _all('Order_Items'));
  if (orderTotalUsd === null) {
    throw _apiError(
      'FINANCIAL_REVIEW_REQUIRED',
      'لا يمكن ترحيل الطلب ماليًا قبل تثبيت سعر صرف موثق لعملته',
      false
    );
  }
  const creditOverride = _creditLimitOverride_(
    customer,
    orderTotalUsd,
    user,
    reason
  );
  const financialPostingId = generateId('PST', 1, true);
  const financialPostedAt = _now();
  const paymentTermDays = Math.max(0, Number(customer.payment_term_days || 0));
  const updates = {
    financial_posting_status: 'posted',
    financial_posting_id: financialPostingId,
    financial_posted_at: financialPostedAt,
    payment_term_days: paymentTermDays,
    due_date: _addPaymentTermDays_(financialPostedAt, paymentTermDays),
  };
  if (Number(order.discount || 0) > 0) {
    _requireColumns_('Sales_Discounts', H.Sales_Discounts);
    const discountStatus = String(order.discount_status || '').toLowerCase();
    if (discountStatus === 'rejected') {
      throw _apiError(
        'DISCOUNT_REJECTED',
        'الحسم مرفوض؛ أعد تسعير الطلب قبل اعتماده',
        false
      );
    }
    const managerApprovalRequired = _orderDiscountManagerApprovalRequired_(
      Number(order.discount || 0),
      Number(order.subtotal || 0),
      String(order.currency || 'USD').toUpperCase()
    );
    const priorApprover = _all('Users').find(row =>
      String(row.user_id) === String(order.discount_approved_by || '') &&
      ['admin', 'manager'].includes(_normalizeRole(row.role))
    );
    const managerApproved = discountStatus === 'approved' && !!priorApprover;
    const role = _normalizeRole(user && user.role);
    const managerCanApproveNow = ['admin', 'manager'].includes(role);
    if ((discountStatus === 'pending_approval' &&
          !managerApproved && !managerCanApproveNow) ||
        (managerApprovalRequired &&
          !managerCanApproveNow && !managerApproved)) {
      throw _apiError(
        'DISCOUNT_MANAGER_APPROVAL_REQUIRED',
        'يتجاوز الحسم حد المحاسب؛ يجب أن يعتمد المدير الحسم والفاتورة',
        false
      );
    }
    updates.discount_status = 'approved';
    updates.discount_approved_by = managerApproved
      ? String(order.discount_approved_by)
      : String(user.user_id || '');
    updates.discount_approved_at = managerApproved
      ? String(order.discount_approved_at || financialPostedAt)
      : financialPostedAt;
  }
  if (creditOverride) {
    updates.credit_override_reason = creditOverride.credit_override_reason;
    updates.credit_override_by = creditOverride.credit_override_by;
    updates.credit_override_at = creditOverride.credit_override_at;
  }
  return {
    updates,
    audit: {
      posting_id: financialPostingId,
      amount_usd: orderTotalUsd,
      customer_id: String(order.customer_id || ''),
      customer_name: String(order.customer_name || ''),
      due_date: updates.due_date,
      posted_at: financialPostedAt,
      override_reason: creditOverride
        ? creditOverride.credit_override_reason : '',
      credit_status: creditOverride ? creditOverride.credit_status : null,
      posting_stage: postingStage || 'shipment',
      discount: Number(order.discount || 0),
    },
    discountEntry: Number(order.discount || 0) > 0
      ? _buildSalesDiscountEntry_({
          sourceType: 'order',
          sourceId: String(order.order_id),
          invoiceId: financialPostingId,
          customerId: String(order.customer_id || ''),
          customerName: String(order.customer_name || ''),
          type: String(order.discount_type || 'amount'),
          input: String(order.discount_input || order.discount || ''),
          amount: Number(order.discount || 0),
          currency: String(order.currency || 'USD').toUpperCase(),
          subtotal: Number(order.subtotal || 0),
          netTotal: _orderNetTotalInCurrency_(order, _all('Order_Items')),
          reason: String(order.discount_reason || ''),
          userId: String(user.user_id || ''),
          createdAt: financialPostedAt,
          exchangeRate: _orderExchangeRate_(order) || '',
          exchangeReference: order.exchange_rate_reference || '',
        })
      : null,
  };
}

/**
 * معالجة تحديث حالة الطلب مع ضوابط مالية صارمة
 */
function _handleUpdateOrderStatus(body, user) {
  const orderId = body.orderId || body.order_id;
  const newStatus = String(body.status || '').trim().toLowerCase();
  const requestId = body.request_id || Utilities.getUuid();
  const proxyForCustomer = body.proxy_for_customer === true ||
    String(body.proxy_for_customer || '').toLowerCase() === 'true';
  const proxyReason = String(body.reason || '').trim();
  const creditOverrideReason = String(body.credit_override_reason || '').trim();

  if (!orderId || !newStatus) throw new Error('بيانات غير صالحة');
  if (proxyForCustomer) {
    if (!['admin', 'manager', 'accountant'].includes(_normalizeRole(user.role))) {
      throw _apiError('FORBIDDEN', 'لا يملك هذا الحساب تفويض تأكيد الزبون', false);
    }
    if (String(newStatus).trim().toLowerCase() !== 'customer_confirmed') {
      throw _apiError('INVALID_PROXY_ACTION', 'التفويض مسموح لتأكيد عرض السعر فقط', false);
    }
    if (proxyReason.length < 3) {
      throw _apiError('PROXY_REASON_REQUIRED', 'سبب مختصر مطلوب للتأكيد نيابةً عن الزبون', false);
    }
  }
  if (String(newStatus).trim().toLowerCase() === 'cancelled') {
    return _handleCancelOrder({
      order_id: orderId,
      cancellation_reason: body.cancellation_reason || body.reason || ''
    }, user);
  }

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw new Error('النظام مشغول بعملية ترحيل أخرى، يرجى المحاولة بعد قليل');

  try {
    const orders = _all('Orders');
    const orderIndex = orders.findIndex(o => String(o.order_id) === String(orderId));
    if (orderIndex === -1) throw new Error('الطلب غير موجود');
    const order = orders[orderIndex];
    _requireOrderOwnership(user, order);
    if (newStatus === 'customer_confirmed' &&
        (String(order.reservation_status || '').toLowerCase() === 'released' ||
         _orderReservationExpired_(order))) {
      throw _apiError(
        'RESERVATION_EXPIRED',
        'لا يوجد حجز فعال لهذا العرض؛ اطلب تحديث السعر والحجز قبل التأكيد',
        false
      );
    }
    if (String(newStatus).trim().toLowerCase() === 'approved') {
      const accountingInvoiceNo = String(order.accounting_invoice_no || '')
        .replace(/\s+/g, ' ').trim().toLowerCase();
      if (accountingInvoiceNo && orders.some(item =>
        String(item.order_id) !== String(orderId) &&
        String(item.accounting_invoice_no || '').replace(/\s+/g, ' ').trim().toLowerCase() === accountingInvoiceNo
      )) {
        throw _apiError(
          'DUPLICATE_ACCOUNTING_INVOICE',
          'رقم الفاتورة المحاسبي مكرر؛ صححه قبل الاعتماد النهائي',
          false
        );
      }
    }

    // التحقق من صلاحية الانتقال
    _validateStateTransition(order.status, newStatus, user.role, {
      proxyForCustomer: proxyForCustomer,
    });

    const updates = {
      'status': newStatus,
      'updated_at': _now()
    };

    let preparedFinancialPosting = null;
    // اعتماد الطلب يثبت ذمة الزبون بصافي الفاتورة، إلى جانب حجز المخزون.
    if (newStatus === 'approved') {
      if (order.status === 'approved' || order.posting_id) {
        return { success: true, message: 'الطلب معتمد مخزنيًا مسبقًا', already_posted: true };
      }
      _requireColumns_('Orders', [
        'financial_posting_status', 'financial_posting_id',
        'financial_posted_at', 'due_date', 'payment_term_days',
        'discount_status', 'discount_approved_by', 'discount_approved_at',
        'reservation_status'
      ]);
      updates.posting_id = generateId('PST', 1, true);
      preparedFinancialPosting = _prepareOrderFinancialPosting_(
        order, user, creditOverrideReason, 'approval'
      );
      Object.assign(updates, preparedFinancialPosting.updates);
      _executeFinalPosting(order, user, updates.posting_id);
      updates.reservation_status = 'consumed';
    }

    if (newStatus === 'approved') {
      updates['posted_at'] = _now();
      updates['revision_no'] = (Number(order.revision_no || 0) + 1);
    }

    let financialPostingAudit = preparedFinancialPosting
      ? preparedFinancialPosting.audit : null;
    let financialDiscountEntry = preparedFinancialPosting
      ? preparedFinancialPosting.discountEntry : null;
    if (newStatus === 'shipping' &&
        String(order.financial_posting_status || '').toLowerCase() === 'pending') {
      const posting = _prepareOrderFinancialPosting_(
        order, user, creditOverrideReason, 'shipment'
      );
      Object.assign(updates, posting.updates);
      financialPostingAudit = posting.audit;
      financialDiscountEntry = posting.discountEntry;
    } else if (creditOverrideReason && newStatus !== 'approved') {
      throw _apiError(
        'INVALID_CREDIT_OVERRIDE',
        'لا يمكن تسجيل تجاوز حد الائتمان في هذا الإجراء',
        false
      );
    }

    _updateByField('Orders', 'order_id', orderId, updates);

    if (financialDiscountEntry) {
      _appendSalesDiscountEntry_(financialDiscountEntry);
    }

    if (financialPostingAudit) {
      _add('Audit_Log', {
        log_id: generateId('AUD', 1, true),
        user_id: user.user_id,
        action: financialPostingAudit.posting_stage === 'approval'
          ? 'POST_ORDER_FINANCIAL_AT_APPROVAL'
          : 'POST_ORDER_FINANCIAL_AT_SHIPMENT',
        entity: 'Orders',
        entity_id: orderId,
        details: JSON.stringify(financialPostingAudit),
        created_at: financialPostingAudit.posted_at || _now(),
      });
      if (financialPostingAudit.override_reason) {
        _sendNotificationToRoles(
          'admin',
          'تم تجاوز حد سحب زبون',
          'تم تجاوز حد السحب عند ترحيل الطلب ' +
            (order.order_number || orderId) + ' للزبون ' +
            String(order.customer_name || order.customer_id) +
            '. السبب: ' + financialPostingAudit.override_reason,
          'credit_limit.override',
          orderId,
          { order_id: orderId, customer_id: order.customer_id,
            event_id: 'credit_limit.override:' + requestId, id_lock_held: true },
          true
        );
      }
    }

    // إرسال الإشعارات بناءً على الحالة الجديدة
    _dispatchStatusNotifications(order, newStatus, requestId, true);

    // إرسال إشعار للشحن إذا تم شحن الطلب
    if (newStatus === 'shipped') {
       _sendNotificationToRoles(
        'admin,manager',
        'تم شحن الطلب',
        'تم شحن الطلب رقم #' + (order.order_number || order.order_id),
        'shipping.shipped',
        order.order_id,
        { order_id: order.order_id, customer_id: order.customer_id }
      );
    }

    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: newStatus === 'delivered' ? 'DELIVER_ORDER' : 'UPDATE_ORDER_STATUS',
      entity: 'Orders',
      entity_id: orderId,
      details: proxyForCustomer
        ? 'تأكيد عرض السعر نيابةً عن الزبون بواسطة ' + _normalizeRole(user.role) +
          ' | السبب: ' + proxyReason + ' | الحالة السابقة: ' + order.status +
          ' | الحالة الجديدة: ' + newStatus
        : newStatus === 'delivered'
          ? 'تأكيد تسليم الطلب | الحالة السابقة: ' + order.status +
            ' | الحالة الجديدة: ' + newStatus
          : 'تحديث الحالة إلى: ' + newStatus + (updates.posting_id ? ' | Posting: ' + updates.posting_id : ''),
      created_at: _now(),
    });

    return {
      success: true,
      status: newStatus,
      posting_id: updates.posting_id
    };

  } finally {
    lock.releaseLock();
  }
}

function _handleDeliverOrder(body, user) {
  if (!_canDeliverOrder(user.role)) {
    throw _apiError('FORBIDDEN', 'ليس لديك صلاحية تسليم الطلبات', false);
  }
  const orderId = body.orderId || body.order_id;
  if (!orderId) throw new Error('رقم الطلب مطلوب');
  return _handleUpdateOrderStatus({ order_id: orderId, status: 'delivered' }, user);
}

/**
 * التحقق من قواعد انتقال الحالات (RBAC + Workflow)
 */
function _canDeliverOrder(role) {
  return ['admin', 'manager', 'warehouse'].includes(_normalizeRole(role));
}

function _validateStateTransition(oldStatus, newStatus, role, options) {
  const r = _normalizeRole(role);
  const proxyForCustomer = !!(options && options.proxyForCustomer);
  const from = String(oldStatus || '').trim().toLowerCase();
  const to = String(newStatus || '').trim().toLowerCase();
  const canApproveFinancially = ['admin', 'manager', 'accountant'].includes(r);
  const canManageWarehouse = ['admin', 'manager', 'warehouse'].includes(r);
  const canDeliver = _canDeliverOrder(r);
  const isCustomer = r === 'customer';

  // منع تعديل طلب ملغى أو محذوف
  if (['cancelled', 'deleted'].includes(from)) {
    throw new Error('لا يمكن تعديل طلب ملغى أو محذوف');
  }

  // قواعد الانتقال
  if (to === 'customer_confirmed') {
    if (!isCustomer && !proxyForCustomer) {
      throw new Error('فقط الزبون أو مفوض مخول يمكنه تأكيد الطلبية');
    }
    if (proxyForCustomer && !['admin', 'manager', 'accountant'].includes(r)) {
      throw new Error('هذا الدور ليس مخولاً للتأكيد نيابةً عن الزبون');
    }
    if (from !== 'priced') {
      throw new Error('يجب تسعير الطلب أولاً قبل تأكيد السعر');
    }
  } else if (to === 'approved') {
    if (!canApproveFinancially) throw new Error('ليس لديك صلاحية الاعتماد المالي والترحيل');
    if (from !== 'customer_confirmed' && from !== 'approved') {
      throw new Error('يجب تأكيد السعر من الزبون أولاً قبل الاعتماد النهائي');
    }
  } else if (to === 'preparing') {
    if (!canManageWarehouse) {
      throw new Error('ليس لديك صلاحية تحديث حالة التجهيز/الشحن');
    }
    if (from !== 'approved') {
      throw new Error('يجب اعتماد الطلب وتثبيت المخزون قبل بدء التجهيز');
    }
  } else if (to === 'shipping') {
    if (!canManageWarehouse) {
      throw new Error('ليس لديك صلاحية تحديث حالة التجهيز/الشحن');
    }
    if (from !== 'prepared') {
      throw new Error('يجب تجهيز الطلب قبل شحنه');
    }
  } else if (to === 'delivered') {
    if (!canDeliver) {
      throw new Error('ليس لديك صلاحية تسليم الطلبات');
    }
    if (from !== 'shipping') {
      throw new Error('يجب شحن الطلب قبل تأكيد التسليم');
    }
  } else {
    throw new Error('حالة الطلب المطلوبة لا تدعم التحديث المباشر');
  }

  // منع التراجع عن اعتماد المخزون إلى حالات سابقة دون تصحيح.
  if (from === 'approved' && ['pending', 'priced', 'customer_confirmed'].includes(to)) {
    throw new Error('لا يمكن إعادة الطلب لحالة المسودة بعد الترحيل المالي. استخدم طلب تصحيح.');
  }
}

/**
 * تثبيت المخزون عند اعتماد الطلب قبل بدء التجهيز.
 */
function _executeFinalPosting(order, user, postingId) {
  const items = _all('Order_Items').filter(i => String(i.order_id) === String(order.order_id));
  const movementItems = items.filter(item =>
    Number(item.quantity_approved || item.quantity_requested || 0) > 0 &&
    String(item.status).toLowerCase() !== 'unavailable'
  );
  _ensureOrderReservationAvailable_(order, movementItems);
  const movementIds = movementItems.length
    ? [].concat(generateId('MOV', movementItems.length, true))
    : [];
  const productsSheet = _ss().getSheetByName('Products');
  _ensureProductVersionColumn_(productsSheet);
  const prodData = productsSheet.getDataRange().getValues();
  const prodHeaders = prodData[0];
  const codeIdx = prodHeaders.indexOf('code');
  const qtyIdx = prodHeaders.indexOf('quantity');
  const prodVersionIdx = prodHeaders.map(h => String(h).trim()).indexOf('version');
  const prodUpdatedIdx = prodHeaders.map(h => String(h).trim()).indexOf('updated_at');

  // تجميع الكميات المطلوب خصمها لكل منتج (في حال تكرر نفس المنتج في الطلب)
  const deductions = {};
  const productMinStocks = {};
  const productNames = {};

  // قراءة الحد الأدنى لكل منتج
  const minStockIdx = prodHeaders.indexOf('minimum_stock');
  const nameIdx = prodHeaders.indexOf('name');

  movementItems.forEach(item => {
    const qtyToDeduct = _baseQuantityOf_(
      Number(item.quantity_approved || item.quantity_requested || 0), item.unit_factor
    );
    const isUnavailable = String(item.status).toLowerCase() === 'unavailable';
    if (qtyToDeduct > 0 && !isUnavailable) {
      const code = String(item.code);
      deductions[code] = (deductions[code] || 0) + qtyToDeduct;
    }
  });

  // تحديث البيانات في الذاكرة والتحقق من الحد الأدنى
  let modified = false;
  const lowStockAlerts = [];

  for (let j = 1; j < prodData.length; j++) {
    const code = String(prodData[j][codeIdx]);
    if (deductions[code]) {
      const currentQty = Number(prodData[j][qtyIdx] || 0);
      const newQty = currentQty - deductions[code];
      prodData[j][qtyIdx] = newQty;
      if (prodVersionIdx >= 0) prodData[j][prodVersionIdx] = (Number(prodData[j][prodVersionIdx]) || 0) + 1;
      if (prodUpdatedIdx >= 0) prodData[j][prodUpdatedIdx] = _now();
      modified = true;

      const minStock = _stockMinimumOf_({ minimum_stock: prodData[j][minStockIdx] });
      if (_isLowStock_(newQty, minStock)) {
        lowStockAlerts.push({
          code: code,
          name: String(prodData[j][nameIdx] || code),
          quantity: newQty
        });
      }


    }
  }

  // حفظ التغييرات دفعة واحدة إذا حدث تعديل
  if (modified) {
    productsSheet.getDataRange().setValues(prodData);

    // إرسال تنبيهات نقص المخزون
    lowStockAlerts.forEach(alert => {
      _sendNotificationToRoles(
        'admin,accountant,warehouse',
        'تنبيه انخفاض المخزون',
        'انخفض مخزون المنتج ' + alert.name + ' عن الحد الأدنى بعد ترحيل الطلب.',
        'alert.low_stock',
        alert.code,
        { product_id: alert.code, high_priority: true },
        true
      );
    });
  }

  // تسجيل حركات المخزون
  movementItems.forEach((item, index) => {
    const qtyToDeduct = _baseQuantityOf_(
      Number(item.quantity_approved || item.quantity_requested || 0), item.unit_factor
    );
    const isUnavailable = String(item.status).toLowerCase() === 'unavailable';

    if (qtyToDeduct > 0 && !isUnavailable) {
      _add('Inventory_Movements', {
        movement_id: movementIds[index],
        code: item.code,
        type: 'sale',
        quantity: qtyToDeduct,
        delta: -qtyToDeduct,
        note: 'ترحيل نهائي للطلب: ' + (order.order_id),
        created_by: user.user_id,
        created_at: _now(),
        reference_id: order.order_id,
        posting_id: postingId,
        is_correction: 'false'
      });
    }
  });
}

const ORDER_RESERVATION_ACTIVE_STATUSES_ = [
  'pending', 'submitted', 'processing', 'customer_changed', 'priced',
  'customer_confirmed', 'approved'
];

function _orderReservationHours_() {
  const configured = Number(
    PropertiesService.getScriptProperties().getProperty('ORDER_RESERVATION_HOURS')
  );
  return Number.isInteger(configured) && configured >= 1 && configured <= 720
    ? configured : 48;
}

function _orderReservationExpiryAt_(baseTime) {
  const base = new Date(baseTime);
  if (!Number.isFinite(base.getTime())) {
    throw _apiError('INVALID_RESERVATION_DATE', 'تعذر تحديد وقت الحجز', false);
  }
  base.setTime(base.getTime() + _orderReservationHours_() * 60 * 60 * 1000);
  return base.toISOString();
}

function _handleGetOrderReservationSettings_(user) {
  _needRole(user, ['admin', 'manager']);
  return { reservation_hours: _orderReservationHours_() };
}

function _handleUpdateOrderReservationSettings_(body, user) {
  _needRole(user, ['admin', 'manager']);
  const hours = Number(body.reservation_hours);
  if (!Number.isInteger(hours) || hours < 1 || hours > 720) {
    throw _apiError(
      'INVALID_RESERVATION_DURATION',
      'مدة الحجز يجب أن تكون بين ساعة و720 ساعة',
      false
    );
  }
  const previous = _orderReservationHours_();
  PropertiesService.getScriptProperties()
    .setProperty('ORDER_RESERVATION_HOURS', String(hours));
  _add('Audit_Log', {
    log_id: generateId('AUD', 1, true),
    user_id: user.user_id,
    action: 'UPDATE_ORDER_RESERVATION_POLICY',
    entity: 'Settings',
    entity_id: 'ORDER_RESERVATION_HOURS',
    details: JSON.stringify({ previous_hours: previous, hours: hours }),
    created_at: _now(),
  });
  return { success: true, reservation_hours: hours };
}

function _orderReservationExpired_(order, nowMillis) {
  const status = String(order.status || '').toLowerCase();
  if (status === 'customer_confirmed' || status === 'approved') return false;
  let expiresAt = String(order.reservation_expires_at || '').trim();
  if (!expiresAt && status === 'priced' && order.priced_at) {
    const pricedAt = Date.parse(order.priced_at);
    if (Number.isFinite(pricedAt)) {
      expiresAt = new Date(
        pricedAt + _orderReservationHours_() * 60 * 60 * 1000
      ).toISOString();
    }
  }
  if (!expiresAt) return false;
  const expiresMillis = Date.parse(expiresAt);
  return Number.isFinite(expiresMillis) && expiresMillis <=
    (nowMillis == null ? Date.now() : nowMillis);
}

function _reservationSummaryByCode_() {
  const products = _all('Products');
  const productByCode = {};
  products.forEach(product => {
    productByCode[String(product.code)] = product;
  });
  const summary = {};
  Object.keys(productByCode).forEach(code => {
    const product = productByCode[code];
    const physical = Math.max(0, Number(product.quantity || 0));
    const isolated = Math.max(0, Number(product.isolated_quantity || 0));
    const damaged = Math.max(0, Number(product.damaged_quantity || 0));
    summary[code] = {
      physical_quantity: physical,
      isolated_quantity: isolated,
      damaged_quantity: damaged,
      expected_inbound_quantity: Math.max(
        0, Number(product.expected_inbound_quantity || 0)
      ),
      saleable_physical_quantity: Math.max(0, physical - isolated - damaged),
      reserved_quantity: 0,
      allocated_reserved_quantity: 0,
      reservation_shortage_quantity: 0,
      available_for_sale: 0,
      allocated_by_order: {}
    };
  });

  const nowMillis = Date.now();
  const orders = _all('Orders')
    .filter(order => {
      const status = String(order.status || '').toLowerCase();
      const reservationStatus = String(order.reservation_status || '').toLowerCase();
      return ORDER_RESERVATION_ACTIVE_STATUSES_.includes(status) &&
        reservationStatus !== 'released' &&
        reservationStatus !== 'consumed' &&
        reservationStatus !== 'expired' &&
        !_orderReservationExpired_(order, nowMillis);
    })
    .sort((a, b) => {
      const aPriority = ['approved', 'customer_confirmed'].includes(
        String(a.status || '').toLowerCase()
      ) ? 0 : 1;
      const bPriority = ['approved', 'customer_confirmed'].includes(
        String(b.status || '').toLowerCase()
      ) ? 0 : 1;
      if (aPriority !== bPriority) return aPriority - bPriority;
      const aTime = Date.parse(a.reserved_at || a.created_at || '') || 0;
      const bTime = Date.parse(b.reserved_at || b.created_at || '') || 0;
      return aTime - bTime ||
        String(a.order_id).localeCompare(String(b.order_id));
    });
  const orderIds = new Set(orders.map(order => String(order.order_id)));
  const itemsByOrder = {};
  _all('Order_Items').forEach(item => {
    const orderId = String(item.order_id || '');
    const code = String(item.code || '');
    if (!orderIds.has(orderId) || !summary[code] ||
        String(item.status || '').toLowerCase() === 'unavailable') return;
    const approved = item.quantity_approved;
    const quantity = _baseQuantityOf_(Number(approved !== '' && approved != null
      ? approved : item.quantity_requested || 0), item.unit_factor);
    if (!Number.isFinite(quantity) || quantity <= 0) return;
    if (!itemsByOrder[orderId]) itemsByOrder[orderId] = {};
    itemsByOrder[orderId][code] = (itemsByOrder[orderId][code] || 0) + quantity;
    summary[code].reserved_quantity += quantity;
  });

  const remainingByCode = {};
  Object.keys(summary).forEach(code => {
    remainingByCode[code] = summary[code].saleable_physical_quantity;
  });
  orders.forEach(order => {
    const orderId = String(order.order_id);
    const orderItems = itemsByOrder[orderId] || {};
    Object.keys(orderItems).forEach(code => {
      const summaryItem = summary[code];
      const quantity = orderItems[code];
      const allocated = Math.min(quantity, Math.max(0, remainingByCode[code]));
      remainingByCode[code] -= allocated;
      summaryItem.allocated_by_order[orderId] =
        (summaryItem.allocated_by_order[orderId] || 0) + allocated;
    });
  });

  Object.keys(summary).forEach(code => {
    const item = summary[code];
    item.reservation_shortage_quantity = Math.max(
      0, item.reserved_quantity - item.saleable_physical_quantity
    );
    item.allocated_reserved_quantity = Math.max(
      0, item.reserved_quantity - item.reservation_shortage_quantity
    );
    item.available_for_sale = Math.max(
      0,
      item.saleable_physical_quantity - item.reserved_quantity
    );
  });
  return summary;
}

function _ensureOrderReservationAvailable_(order, movementItems) {
  const orderId = String(order.order_id);
  const reservationStatus = String(order.reservation_status || '').toLowerCase();
  if (reservationStatus === 'released' || reservationStatus === 'consumed' ||
      _orderReservationExpired_(order)) {
    throw _apiError(
      'RESERVATION_EXPIRED',
      'انتهى حجز الطلب أو تم فكه؛ أعد تسعير الطلب لتجديد الحجز قبل اعتماده',
      false
    );
  }
  const summary = _reservationSummaryByCode_();
  const requestedByCode = {};
  movementItems.forEach(item => {
    const code = String(item.code || '');
    const quantity = _baseQuantityOf_(
      Number(item.quantity_approved || item.quantity_requested || 0), item.unit_factor
    );
    requestedByCode[code] = (requestedByCode[code] || 0) + quantity;
  });
  Object.keys(requestedByCode).forEach(code => {
    const productSummary = summary[code];
    const allocated = productSummary
      ? Number(productSummary.allocated_by_order[orderId] || 0) : 0;
    if (!productSummary || allocated + 0.000001 < requestedByCode[code]) {
      throw _apiError(
        'INSUFFICIENT_STOCK',
        'الكمية المتاحة لا تكفي لاعتماد الطلب حسب أولوية أقدم الحجوزات للصنف ' + code,
        false
      );
    }
  });
}

function _applyInventorySummaryForRole_(item, product, role, summaryByCode) {
  const userRole = _normalizeRole(role);
  if (!['admin', 'manager', 'accountant', 'warehouse'].includes(userRole)) return item;
  const code = String(product.code || '');
  const summary = summaryByCode[code] || {
    physical_quantity: Number(product.quantity || 0),
    isolated_quantity: Number(product.isolated_quantity || 0),
    damaged_quantity: Number(product.damaged_quantity || 0),
    expected_inbound_quantity: Number(product.expected_inbound_quantity || 0),
    reserved_quantity: 0,
    reservation_shortage_quantity: 0,
    available_for_sale: Number(product.quantity || 0)
  };
  item.physical_quantity = summary.physical_quantity;
  item.reserved_quantity = summary.reserved_quantity;
  item.isolated_quantity = summary.isolated_quantity;
  item.damaged_quantity = summary.damaged_quantity;
  item.available_for_sale = summary.available_for_sale;
  item.expected_inbound_quantity = summary.expected_inbound_quantity;
  item.reservation_shortage_quantity = summary.reservation_shortage_quantity;
  return item;
}

/**
 * إرسال الإشعارات بناءً على الحالة
 */
function _dispatchStatusNotifications(order, newStatus, requestId, idLockHeld) {
  const eventId = 'order.status:' + order.order_id + ':' + newStatus + ':' +
    String(requestId || order.updated_at || '');
  if (newStatus === 'customer_confirmed') {
    _sendNotificationToRoles(
      'accountant,admin',
      'تمت الموافقة على الطلب',
      'وافق العميل على الطلب #' + (order.order_number || order.order_id) + '.',
      'order.customer_confirmed',
      order.order_id,
      {
        order_id: order.order_id,
        customer_id: order.customer_id,
        event_id: eventId,
        id_lock_held: idLockHeld === true
      }
    );
  } else if (newStatus === 'approved') {
    _sendNotificationToRoles(
      'warehouse',
      'طلب جاهز للتجهيز',
      'تم اعتماد الطلب #' + (order.order_number || order.order_id) + '، يرجى البدء بالتجهيز.',
      'order.ready_for_preparation',
      order.order_id,
      {
        order_id: order.order_id,
        customer_id: order.customer_id,
        high_priority: true,
        event_id: eventId,
        id_lock_held: idLockHeld === true
      }
    );
    const customerUser = _all('Users').find(u => u.customer_id === order.customer_id);
    if (customerUser) {
      _sendNotification(customerUser.user_id, 'تم اعتماد طلبك', 'طلبك #' + (order.order_number || order.order_id) + ' قيد التجهيز الآن.', {
        event_type: 'order.approved',
        event_id: eventId,
        id_lock_held: idLockHeld === true,
        order_id: order.order_id,
        customer_id: order.customer_id
      });
    }
  } else if (newStatus === 'shipping') {
    const customerUser = _all('Users').find(u => u.customer_id === order.customer_id);
    const orderShipments = _all('Shipments')
      .filter(s => String(s.order_id) === String(order.order_id));
    const shipment = orderShipments.length
      ? orderShipments[orderShipments.length - 1]
      : {};
    const shippingBody = 'تم شحن الطلب #' + (order.order_number || order.order_id) +
      (shipment.carrier ? ' عبر ' + shipment.carrier : '') +
      (shipment.package_count ? '، ' + _shipmentPackageSummary_(shipment) : '') +
      (shipment.province ? '، الوجهة: ' + shipment.province : '') +
      (shipment.tracking_no ? '، التتبع: ' + shipment.tracking_no : '') + '.';
    const metadata = {
      event_type: 'shipping.shipped',
      order_id: order.order_id,
      customer_id: order.customer_id,
      high_priority: true,
      id_lock_held: idLockHeld === true
    };
    if (customerUser) {
      _sendNotification(customerUser.user_id, 'تم شحن طلبك', shippingBody, metadata);
      const postedOrder = _all('Orders').find(row =>
        String(row.order_id) === String(order.order_id)
      );
      if (postedOrder &&
          String(postedOrder.financial_posting_status || '').toLowerCase() === 'posted') {
        _sendNotification(
          customerUser.user_id,
          'تم ترحيل فاتورتك',
          'تم ترحيل الفاتورة ماليًا. تاريخ الاستحقاق: ' +
            String(postedOrder.due_date || 'غير محدد') + '.',
          {
            event_type: 'invoice.created',
            event_id: eventId + ':financial',
            id_lock_held: idLockHeld === true,
            order_id: order.order_id,
            invoice_id: postedOrder.financial_posting_id || order.order_id,
            customer_id: order.customer_id,
          }
        );
      }
    }
    _sendNotificationToRoles('accountant,admin', 'تم شحن الطلب', shippingBody, 'shipping.shipped', order.order_id, metadata);
    const postedOrder = _all('Orders').find(row =>
      String(row.order_id) === String(order.order_id)
    );
    if (postedOrder &&
        String(postedOrder.financial_posting_status || '').toLowerCase() === 'posted') {
      _sendNotificationToRoles(
        'accountant,admin',
        'تم ترحيل فاتورة الطلب',
        'رُحّل الطلب #' + (order.order_number || order.order_id) +
          ' ماليًا. الاستحقاق: ' + String(postedOrder.due_date || 'غير محدد') + '.',
        'invoice.created',
        order.order_id,
        {
          order_id: order.order_id,
          invoice_id: postedOrder.financial_posting_id || order.order_id,
          customer_id: order.customer_id,
          event_id: eventId + ':financial',
          id_lock_held: idLockHeld === true,
        }
      );
    }
  } else if (newStatus === 'delivered') {
    const customerUser = _all('Users').find(u => u.customer_id === order.customer_id);
    const metadata = {
      event_type: 'shipping.delivered',
      order_id: order.order_id,
      customer_id: order.customer_id,
      id_lock_held: idLockHeld === true
    };
    const body = 'تم تسليم الطلب #' + (order.order_number || order.order_id) + ' بنجاح.';
    if (customerUser) {
      _sendNotification(customerUser.user_id, 'تم تسليم طلبك', body, metadata);
    }
    _sendNotificationToRoles('accountant,admin', 'تم تسليم الطلب', body, 'shipping.delivered', order.order_id, metadata);
  }
}

function _handleMarkOrderAsRead(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const orderId = String(body.orderId || body.order_id || '').trim();
  if (!orderId) throw _apiError('ORDER_ID_REQUIRED', 'رقم الطلب مطلوب', false);

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'النظام مشغول، يرجى المحاولة لاحقاً', true);
  }
  try {
    const order = _all('Orders').find(item => String(item.order_id) === orderId);
    if (!order) throw _apiError('ORDER_NOT_FOUND', 'الطلب غير موجود', false);
    _updateByField('Orders', 'order_id', orderId, { is_read: 'true', is_new: 'false' });
    return { success: true };
  } finally {
    lock.releaseLock();
  }
}

function _prepareOrderFinancialReversal_(order, user, reason) {
  _requireColumns_('Orders', ['financial_posting_status']);
  const orderId = String(order.order_id);
  const postingId = String(order.financial_posting_id || order.posting_id || '');
  if (!postingId) {
    throw _apiError('FINANCIAL_POSTING_MISSING', 'تعذر عكس الترحيل المالي: رقم الترحيل غير موجود', false);
  }
  const payments = _all('Payments').filter(row => String(row.order_id || '') === orderId);
  const reversedPaymentIds = new Set(
    payments.map(row => String(row.reversal_of || '')).filter(Boolean)
  );
  const hasActivePayment = payments.some(row =>
    !String(row.reversal_of || '') && !reversedPaymentIds.has(String(row.payment_id))
  );
  if (hasActivePayment) {
    throw _apiError(
      'ORDER_HAS_PAYMENTS',
      'لا يمكن إلغاء طلب عليه دفعات مسجلة؛ عكس الدفعات أو استخدم المرتجع أولاً',
      false
    );
  }

  const now = _now();
  const sourceDiscount = _all('Sales_Discounts').find(entry =>
    String(entry.source_type) === 'order' &&
    String(entry.source_id) === orderId &&
    String(entry.entry_type || 'sale_discount') === 'sale_discount'
  );
  let discountReversal = null;
  if (sourceDiscount) {
    _requireColumns_('Sales_Discounts', H.Sales_Discounts);
    discountReversal = _buildSalesDiscountEntry_({
      sourceType: 'order',
      sourceId: orderId,
      invoiceId: postingId,
      customerId: sourceDiscount.customer_id || '',
      customerName: sourceDiscount.customer_name || '',
      type: sourceDiscount.discount_type || 'amount',
      input: sourceDiscount.discount_input || '',
      amount: Math.abs(Number(sourceDiscount.amount || 0)),
      currency: sourceDiscount.currency,
      subtotal: Number(sourceDiscount.subtotal || 0),
      netTotal: Number(sourceDiscount.net_total || 0),
      reason: reason,
      userId: user.user_id || '',
      createdAt: now,
      exchangeRate: sourceDiscount.exchange_rate || '',
      exchangeReference: sourceDiscount.exchange_reference || '',
    });
    if (discountReversal) {
      discountReversal.amount = -discountReversal.amount;
      discountReversal.entry_type = 'order_discount_reversal';
      discountReversal.reversal_of = sourceDiscount.discount_entry_id;
    }
  }

  return {
    discountReversal: discountReversal,
    audit: {
      posting_id: postingId,
      order_id: orderId,
      amount_usd: _orderNetTotalUsd_(order, _all('Order_Items')),
      discount_reversal_entry_id: discountReversal ? discountReversal.discount_entry_id : '',
      reason: reason,
      reversed_at: now,
    },
  };
}

function _handleCancelOrder(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'customer']);
  const orderId = String(body.orderId || body.order_id || '');
  const reason = String(body.cancellation_reason || body.reason || '').trim();
  if (!orderId) throw new Error('رقم الطلب مطلوب');

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw new Error('النظام مشغول، يرجى المحاولة لاحقاً');
  try {
    const orders = _all('Orders');
    const orderIndex = orders.findIndex(o => String(o.order_id) === orderId);
    if (orderIndex === -1) throw new Error('الطلب غير موجود');
    const order = orders[orderIndex];
    const role = _normalizeRole(user.role);
    const status = String(order.status || '').trim().toLowerCase();
    _requireOrderOwnership(user, order);

    if (['cancelled', 'deleted'].includes(status)) {
      if (status === 'cancelled') {
        return { success: true, status: 'cancelled', is_duplicate: true };
      }
      throw _apiError('INVALID_STATE', 'لا يمكن إلغاء طلب محذوف', false);
    }
    if (role === 'customer' &&
        !['pending', 'submitted', 'processing', 'customer_changed', 'priced'].includes(status)) {
      throw _apiError('INVALID_STATE', 'يمكن للزبون إلغاء الطلب في مرحلتي المعالجة والتسعير فقط', false);
    }

    const headers = _getHeaders('Orders');
    const requiredColumns = [
      'status',
      'cancellation_reason',
      'cancelled_at',
      'cancelled_by',
      'updated_at',
      'reservation_status',
      'reservation_released_at',
      'reservation_released_by',
      'reservation_release_reason'
    ];
    const missingColumn = requiredColumns.find(field => headers.indexOf(field) < 0);
    if (missingColumn) {
      throw new Error('عمود الطلب غير مهيأ: ' + missingColumn + '؛ شغّل setupSystem أولاً');
    }
    const financialReversal = _isOrderFinanciallyPosted_(order)
      ? _prepareOrderFinancialReversal_(order, user, reason || 'إلغاء الفاتورة')
      : null;
    _reverseOrderInventoryForCancellation_(order, user, reason || 'إلغاء الفاتورة');
    if (financialReversal && financialReversal.discountReversal) {
      _add('Sales_Discounts', financialReversal.discountReversal);
    }

    const cancelledAt = _now();
    const cancelUpdates = {
      status: 'cancelled',
      cancellation_reason: reason,
      cancelled_at: cancelledAt,
      cancelled_by: user.user_id || '',
      updated_at: cancelledAt,
      reservation_status: 'released',
      reservation_released_at: cancelledAt,
      reservation_released_by: user.user_id || '',
      reservation_release_reason: reason || 'إلغاء الطلب',
    };
    if (financialReversal) cancelUpdates.financial_posting_status = 'reversed';
    _updateByField('Orders', 'order_id', orderId, cancelUpdates);

    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'CANCEL_ORDER',
      entity: 'Orders',
      entity_id: orderId,
      details: 'إلغاء الفاتورة وعكس حركات المخزون المرحلة. السبب: ' + (reason || 'غير محدد'),
      created_at: _now(),
    });
    if (financialReversal) {
      _add('Audit_Log', {
        log_id: generateId('AUD', 1, true),
        user_id: user.user_id,
        action: 'REVERSE_ORDER_FINANCIAL_AT_CANCEL',
        entity: 'Orders',
        entity_id: orderId,
        details: JSON.stringify(financialReversal.audit),
        created_at: financialReversal.audit.reversed_at,
      });
    }

    _sendNotificationToRoles(
      'admin,accountant,warehouse',
      'تم إلغاء الطلب',
      'تم إلغاء الطلب #' + (order.order_number || orderId) +
        (reason ? '. ' + _safeCancellationReason_(reason) : '.'),
      'order.cancelled',
      orderId,
      { order_id: orderId, customer_id: order.customer_id, id_lock_held: true },
      true
    );
    const customerUser = _all('Users').find(u => u.customer_id === order.customer_id);
    if (customerUser) {
      _sendNotification(
        customerUser.user_id,
        'تم إلغاء الطلب',
        'تم إلغاء الطلب #' + (order.order_number || orderId) +
          (reason ? '. ' + _safeCancellationReason_(reason) : '.'),
        {
          event_type: 'order.cancelled',
          order_id: orderId,
          customer_id: order.customer_id,
          id_lock_held: true
        }
      );
    }

    return { success: true, status: 'cancelled' };
  } finally {
    lock.releaseLock();
  }
}

function _handleReleaseOrderReservation_(body, user) {
  _needRole(user, ['admin', 'manager']);
  const orderId = String(body.order_id || body.orderId || '').trim();
  const reason = String(body.reason || '').trim();
  if (!orderId || reason.length < 3) {
    throw _apiError(
      'RESERVATION_RELEASE_REASON_REQUIRED',
      'معرف الطلب وسبب فك الحجز (3 أحرف على الأقل) مطلوبان',
      false
    );
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'النظام مشغول، يرجى المحاولة لاحقاً', true);
  }
  try {
    const orders = _all('Orders');
    const order = orders.find(item => String(item.order_id) === orderId);
    if (!order) throw _apiError('ORDER_NOT_FOUND', 'الطلب غير موجود', false);
    _requireOrderOwnership(user, order);
    _requireColumns_('Orders', [
      'reservation_status', 'reserved_at', 'reservation_expires_at',
      'reservation_released_at', 'reservation_released_by',
      'reservation_release_reason'
    ]);
    const status = String(order.status || '').toLowerCase();
    if (!ORDER_RESERVATION_ACTIVE_STATUSES_.includes(status)) {
      throw _apiError('INVALID_STATE', 'لا يوجد حجز قابل للفك في حالة الطلب الحالية', false);
    }
    if (String(order.reservation_status || '').toLowerCase() === 'consumed') {
      throw _apiError('INVALID_STATE', 'تم استهلاك الحجز عند الاعتماد ولا يمكن فكه', false);
    }
    if (String(order.reservation_status || '').toLowerCase() === 'released') {
      return { success: true, already_released: true };
    }
    _requireColumns_('Orders', [
      'reservation_status', 'reservation_released_at',
      'reservation_released_by', 'reservation_release_reason',
    ]);
    const releasedAt = _now();
    _updateByField('Orders', 'order_id', orderId, {
      reservation_status: 'released',
      reservation_released_at: releasedAt,
      reservation_released_by: user.user_id || '',
      reservation_release_reason: reason,
      updated_at: releasedAt,
    });
    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'RELEASE_ORDER_RESERVATION',
      entity: 'Orders',
      entity_id: orderId,
      details: JSON.stringify({
        reason: reason,
        order_status: status,
        reservation_status: order.reservation_status || 'reserved',
      }),
      created_at: releasedAt,
    });
    return { success: true, reservation_status: 'released' };
  } finally {
    lock.releaseLock();
  }
}

function _reverseOrderInventoryForCancellation_(order, user, reason) {
  const orderId = String(order.order_id);
  const movements = _all('Inventory_Movements').filter(
    movement => String(movement.reference_id || '') === orderId
  );
  if (!movements.length) return;

  const netConsumedByCode = {};
  movements.forEach(movement => {
    const quantity = Number(movement.quantity || 0);
    if (!Number.isFinite(quantity) || quantity <= 0) return;
    const type = String(movement.type || '').toLowerCase();
    const sign = type === 'sale' ? 1 : type === 'correction' ? -1 : 0;
    if (sign) {
      const code = String(movement.code || '');
      netConsumedByCode[code] = (netConsumedByCode[code] || 0) + sign * quantity;
    }
  });

  const productsSheet = _ss().getSheetByName('Products');
  const productData = productsSheet.getDataRange().getValues();
  const headers = productData[0].map(String);
  const codeIdx = headers.indexOf('code');
  const quantityIdx = headers.indexOf('quantity');
  if (codeIdx < 0 || quantityIdx < 0) throw new Error('تعذر عكس المخزون: أعمدة المنتج غير موجودة');

  const changes = [];
  Object.keys(netConsumedByCode).forEach(code => {
    const netQuantity = netConsumedByCode[code];
    if (Math.abs(netQuantity) < 0.000001) return;
    const rowIndex = productData.findIndex((row, index) =>
      index > 0 && String(row[codeIdx]) === code
    );
    if (rowIndex < 0) throw new Error('تعذر عكس المخزون للصنف غير الموجود: ' + code);
    changes.push({ code: code, rowIndex: rowIndex, quantity: netQuantity });
  });

  changes.forEach(change => {
    const currentQuantity = Number(productData[change.rowIndex][quantityIdx] || 0);
    const updatedQuantity = currentQuantity + change.quantity;
    if (updatedQuantity < 0) {
      throw new Error('تعذر إلغاء الفاتورة لأن مخزون الصنف ' + change.code + ' غير كافٍ لعكس الحركات السابقة');
    }
  });

  changes.forEach(change => {
    const currentQuantity = Number(productData[change.rowIndex][quantityIdx] || 0);
    productsSheet.getRange(change.rowIndex + 1, quantityIdx + 1)
      .setValue(currentQuantity + change.quantity);
    _add('Inventory_Movements', {
      movement_id: generateId('MOV', 1, true),
      code: change.code,
      type: change.quantity > 0 ? 'correction' : 'sale',
      quantity: Math.abs(change.quantity),
      delta: change.quantity,
      note: 'عكس إلغاء الفاتورة ' + orderId + ' - السبب: ' + reason,
      created_by: user.user_id,
      created_at: _now(),
      reference_id: orderId,
      posting_id: order.posting_id || '',
      is_correction: 'true'
    });
  });
}

function _handleDeleteOrder(body, user) {
  _needRole(user, ['admin', 'manager']);
  const orderId = String(body.orderId || body.order_id || '').trim();
  const reason = String(body.cancellation_reason || body.reason || '').trim();
  if (!orderId) throw _apiError('ORDER_ID_REQUIRED', 'رقم الطلب مطلوب', false);

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'النظام مشغول، يرجى المحاولة لاحقاً', true);
  }
  try {
    const order = _all('Orders').find(item => String(item.order_id) === orderId);
    if (!order) throw _apiError('ORDER_NOT_FOUND', 'الطلب غير موجود', false);
    const status = String(order.status || '').trim().toLowerCase();
    if (status === 'deleted') {
      return { success: true, status: 'deleted', is_duplicate: true };
    }
    if (_isOrderFinanciallyPosted_(order) || order.posting_id) {
      throw _apiError(
        'INVALID_STATE',
        'لا يمكن حذف طلب مرحّل ماليًا، استخدم المرتجع أو الإلغاء المحاسبي',
        false
      );
    }
    _requireColumns_('Orders', [
      'status', 'cancellation_reason', 'updated_at',
      'reservation_status', 'reservation_released_at',
      'reservation_released_by', 'reservation_release_reason',
    ]);
    _reverseOrderInventoryForCancellation_(order, user, reason || 'حذف الطلب');

    const deletedAt = _now();
    _updateByField('Orders', 'order_id', orderId, {
      status: 'deleted',
      cancellation_reason: reason,
      updated_at: deletedAt,
      reservation_status: 'released',
      reservation_released_at: deletedAt,
      reservation_released_by: user.user_id || '',
      reservation_release_reason: reason || 'حذف الطلب',
    });

    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'DELETE_ORDER',
      entity: 'Orders',
      entity_id: orderId,
      details: JSON.stringify({
        previous_status: status,
        reason: reason,
        order_number: order.order_number || '',
      }),
      created_at: deletedAt,
    });

    return { success: true, status: 'deleted' };
  } finally {
    lock.releaseLock();
  }
}

function _roundOrderAmount_(amount) {
  return Math.round((Number(amount) + Number.EPSILON) * 100) / 100;
}

function _roundOrderCurrencyAmount_(amount, currency) {
  const factor = Math.pow(10, _orderCurrencyDecimals_(currency));
  return Math.round((Number(amount) + Number.EPSILON) * factor) / factor;
}

function _orderCurrencyDecimals_(currency) {
  const code = String(currency || 'USD').toUpperCase();
  try {
    return _salesCurrencyDecimals_(code);
  } catch (error) {
    if (!error || error.code !== 'SALES_CURRENCY_NOT_CONFIGURED') throw error;
    return 2;
  }
}

function _customerPriceSuggestion_(
    rows, customerId, product, selectedUnit, currency, excludeSourceId) {
  const selectedFactor = _productFactorForUnit_(product, selectedUnit);
  if (!customerId || !product || selectedFactor == null) return null;
  const candidates = (rows || []).filter(row =>
    String(row.customer_id || '') === String(customerId) &&
    String(row.product_code || '') === String(product.code || '') &&
    String(row.currency || '').trim().toUpperCase() ===
      String(currency || '').trim().toUpperCase() &&
    String(row.source_id || '') !== String(excludeSourceId || '') &&
    Number.isFinite(Number(row.unit_price)) &&
    Number(row.unit_price) >= 0 &&
    Number.isFinite(Number(row.unit_factor)) &&
    Number(row.unit_factor) > 0
  );
  candidates.sort((a, b) =>
    Date.parse(b.updated_at || '') - Date.parse(a.updated_at || ''));
  const latest = candidates[0];
  if (!latest) return null;
  return {
    price: _roundOrderAmount_(
      Number(latest.unit_price) / Number(latest.unit_factor) * selectedFactor
    ),
    factor: selectedFactor,
    currency: String(currency || '').trim().toUpperCase(),
    updated_at: latest.updated_at || '',
    source_type: latest.source_type || '',
    source_number: latest.source_number || ''
  };
}

function _prepareCustomerPriceSuggestionRecords_(
    order, items, user, savedItemDefinitions, sourceType) {
  const customerId = String(order.customer_id || '').trim();
  if (!customerId) return [];
  _requireColumns_('Customer_Product_Prices', H.Customer_Product_Prices);
  const productsByCode = new Map(
    _all('Products').map(product => [String(product.code).trim(), product])
  );
  const orderId = String(order.order_id || '');
  const orderNumber = String(order.order_number || orderId);
  const currency = String(order.currency || 'USD').trim().toUpperCase();
  const timestamp = _now();

  return items.filter(item => item && item.status !== 'unavailable').map(item => {
    const code = String(item.productId || item.code || '').trim();
    const product = productsByCode.get(code);
    const unit = String(item.unit || (product && product.unit_1) || '').trim();
    const factor = _orderItemFactorForUnit_(
      (savedItemDefinitions || {})[code],
      product,
      unit
    );
    const price = Number(
      item.final_price !== undefined
        ? item.final_price
        : (item.price !== undefined ? item.price : item.unitPrice)
    );
    if (!product || !unit || factor == null ||
        !Number.isFinite(price) || price < 0) {
      throw _apiError(
        'INVALID_PRICE_SUGGESTION',
        'تعذر حفظ سعر مقترح بسبب منتج أو وحدة أو سعر غير صالح',
        false
      );
    }

    return {
      customer_id: customerId,
      product_code: code,
      unit: unit,
      unit_factor: factor,
      currency: currency,
      unit_price: _roundOrderAmount_(price),
      source_type: sourceType || 'order',
      source_id: orderId,
      source_number: orderNumber,
      updated_at: timestamp,
      updated_by: user.user_id || ''
    };
  });
}

function _saveCustomerPriceSuggestions_(records) {
  if (!records || !records.length) return;
  const sheet = _ss().getSheetByName('Customer_Product_Prices');
  const data = sheet.getDataRange().getValues();
  const headers = data[0].map(header => String(header).trim());

  records.forEach(record => {
    const existingIndex = data.findIndex((row, index) =>
      index > 0 &&
      String(row[headers.indexOf('customer_id')]) === record.customer_id &&
      String(row[headers.indexOf('product_code')]) === record.product_code &&
      String(row[headers.indexOf('unit')]) === record.unit &&
      String(row[headers.indexOf('currency')]).trim().toUpperCase() === record.currency &&
      String(row[headers.indexOf('source_id')]) === record.source_id
    );
    if (existingIndex < 1) {
      _add('Customer_Product_Prices', record);
      data.push(headers.map(header => record[header] == null ? '' : record[header]));
    } else {
      const nextRow = headers.map((header, index) =>
        Object.prototype.hasOwnProperty.call(record, header)
          ? record[header]
          : data[existingIndex][index]
      );
      sheet.getRange(existingIndex + 1, 1, 1, headers.length).setValues([nextRow]);
      data[existingIndex] = nextRow;
    }
  });
}

function _parseOrderDiscount_(input, subtotal, currency) {
  const round = amount => _roundOrderCurrencyAmount_(amount, currency);
  const raw = String(input == null ? '' : input).trim();
  if (!raw) {
    return { type: 'none', input: '', amount: 0, netTotal: round(subtotal) };
  }
  const digits = {
    '٠': '0', '١': '1', '٢': '2', '٣': '3', '٤': '4',
    '٥': '5', '٦': '6', '٧': '7', '٨': '8', '٩': '9',
    '۰': '0', '۱': '1', '۲': '2', '۳': '3', '۴': '4',
    '۵': '5', '۶': '6', '۷': '7', '۸': '8', '۹': '9'
  };
  let normalized = raw.replace(/[٠-٩۰-۹]/g, digit => digits[digit]);
  const arabicGrouped = /^\d{1,3}(?:٬\d{3})+(?:٫\d{1,2})?$/.test(normalized);
  normalized = arabicGrouped
    ? normalized.replace(/٬/g, '').replace(/٫/g, '.')
    : normalized.replace(/٫/g, '.').replace(/٬/g, ',');
  if (/\d\s+\d/.test(normalized)) {
    throw _apiError('INVALID_DISCOUNT', 'المسافات داخل الرقم تجعل قيمة الحسم غامضة', false);
  }
  normalized = normalized.replace(/\s/g, '');
  const percentMarks = (normalized.match(/[%٪]/g) || []).length;
  const type = percentMarks ? 'percent' : 'amount';
  if (percentMarks) {
    if (percentMarks !== 1 || !/[%٪]$/.test(normalized)) {
      throw _apiError('INVALID_DISCOUNT', 'صيغة الحسم غير واضحة؛ ضع % بعد النسبة', false);
    }
    normalized = normalized.slice(0, -1);
  }
  if (normalized.includes(',') && normalized.includes('.')) {
    if (!/^\d{1,3}(?:,\d{3})+\.\d{1,2}$/.test(normalized)) {
      throw _apiError('INVALID_DISCOUNT', 'صيغة الحسم غير واضحة', false);
    }
    normalized = normalized.replace(/,/g, '');
  } else if (normalized.includes(',')) {
    if (!/^\d+,\d{1,2}$/.test(normalized)) {
      throw _apiError('INVALID_DISCOUNT', 'الفاصلة ملتبسة؛ استخدم فاصلة عشرية واضحة', false);
    }
    normalized = normalized.replace(',', '.');
  }
  if (!/^\d+(?:\.\d{1,2})?$/.test(normalized)) {
    throw _apiError('INVALID_DISCOUNT', 'أدخل مبلغاً أو نسبة صحيحة؛ لا تستخدم فواصل آلاف أو قيمة سالبة', false);
  }
  const numeric = Number(normalized);
  if (!Number.isFinite(numeric) || numeric < 0) {
    throw _apiError('INVALID_DISCOUNT', 'قيمة الحسم يجب أن تكون رقماً غير سالب', false);
  }
  let amount;
  if (type === 'percent') {
    if (numeric > 100) {
      throw _apiError('INVALID_DISCOUNT', 'نسبة الحسم يجب ألا تتجاوز 100%', false);
    }
    amount = round(subtotal * numeric / 100);
  } else {
    amount = round(numeric);
    if (amount > round(subtotal)) {
      throw _apiError('INVALID_DISCOUNT', 'مبلغ الحسم لا يجوز أن يتجاوز إجمالي الفاتورة', false);
    }
  }
  return {
    type: type,
    input: raw.replace(/\s+/g, ' ').trim(),
    amount: amount,
    netTotal: round(subtotal - amount)
  };
}

function _handleUpdateAccountingInvoiceNumber(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const orderId = resolveOrderIdentifier_(body);
  if (!orderId) throw _apiError('ORDER_IDENTIFIER_REQUIRED', 'رقم الطلب مطلوب', false);
  const input = String(body.accounting_invoice_no == null ? '' : body.accounting_invoice_no)
    .replace(/\s+/g, ' ').trim();
  if (input.length > 64) {
    throw _apiError('ACCOUNTING_INVOICE_TOO_LONG', 'رقم الفاتورة المحاسبي يجب ألا يتجاوز 64 حرفاً', false);
  }

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(15000)) {
    throw _apiError('BUSY', 'النظام مشغول، يرجى المحاولة لاحقاً', true);
  }
  try {
    _requireColumns_('Orders', [
      'order_id', 'accounting_invoice_no', 'accounting_invoice_no_updated_by',
      'accounting_invoice_no_updated_at', 'updated_at'
    ]);
    const orders = _all('Orders');
    const order = orders.find(item => String(item.order_id) === String(orderId));
    if (!order) throw _apiError('ORDER_NOT_FOUND', 'الطلب غير موجود', false);
    const previous = String(order.accounting_invoice_no || '').replace(/\s+/g, ' ').trim();
    const duplicate = input && orders.some(item =>
      String(item.order_id) !== String(orderId) &&
      String(item.accounting_invoice_no || '').replace(/\s+/g, ' ').trim().toLowerCase() === input.toLowerCase()
    );
    if (duplicate) {
      throw _apiError('DUPLICATE_ACCOUNTING_INVOICE', 'رقم الفاتورة المحاسبي مستخدم في طلب آخر', false);
    }
    if (previous === input) return { success: true, accounting_invoice_no: input };

    _requireColumns_('Audit_Log', ['log_id', 'user_id', 'action', 'entity', 'entity_id', 'details', 'created_at']);
    const now = _now();
    _updateByField('Orders', 'order_id', orderId, {
      accounting_invoice_no: input,
      accounting_invoice_no_updated_by: user.user_id || user.username || '',
      accounting_invoice_no_updated_at: now,
      updated_at: now
    });
    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'ORDER_ACCOUNTING_INVOICE_UPDATED',
      entity: 'Orders',
      entity_id: orderId,
      details: JSON.stringify({ previous: previous, new: input }),
      created_at: now
    });
    return {
      success: true,
      accounting_invoice_no: input,
      accounting_invoice_no_updated_by: user.user_id || user.username || '',
      accounting_invoice_no_updated_at: now
    };
  } finally {
    lock.releaseLock();
  }
}

function _handleUpdateOrderPricing(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);

  const orderId = resolveOrderIdentifier_(body);
  if (!orderId) {
    throw new Error('رقم الطلب مطلوب');
  }

  const itemsUpdates = body.items || [];
  if (!Array.isArray(itemsUpdates)) {
    throw new Error('بيانات البنود غير صالحة');
  }

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(15000)) {
    throw new Error('جاري معالجة الطلب، يرجى الانتظار قليلاً');
  }

  try {
    const ss = _ss();
    const ordersSheet = ss.getSheetByName('Orders');
    const ordersData = ordersSheet.getDataRange().getValues();
    const ordersHeaders = ordersData[0].map(h => String(h).trim());
    const oIdColIdx = ordersHeaders.indexOf('order_id');
    let currentOrderData = null;
    for (let i = 1; i < ordersData.length; i++) {
      if (String(ordersData[i][oIdColIdx]).trim() === orderId) {
        currentOrderData = Object.fromEntries(ordersHeaders.map((h, j) => [h, ordersData[i][j]]));
        break;
      }
    }
    if (!currentOrderData) throw new Error('الطلب غير موجود');
    if (String(currentOrderData.financial_posting_status || '').toLowerCase() === 'posted') {
      throw _apiError(
        'ORDER_FINANCIALLY_POSTED',
        'لا يمكن تعديل فاتورة مرحلة؛ يلزم إجراء تصحيح مالي موثق',
        false
      );
    }
    _requireColumns_('Customer_Product_Prices', H.Customer_Product_Prices);
    _requireColumns_('Orders', [
      'order_id', 'subtotal', 'total', 'discount', 'discount_type',
      'discount_input', 'discount_reason', 'updated_at',
      'discount_status', 'discount_approved_by', 'discount_approved_at',
      'reservation_status', 'reserved_at', 'reservation_expires_at',
      'reservation_released_at', 'reservation_released_by',
      'reservation_release_reason'
    ]);
    const previousDiscount = Number(currentOrderData.discount || 0);
    if (!Number.isFinite(previousDiscount) || previousDiscount < 0) {
      throw _apiError('INVALID_STORED_DISCOUNT', 'بيانات الحسم المحفوظة غير صالحة', false);
    }
    if (body.last_updated_at && currentOrderData.updated_at) {
      const clientTs = new Date(body.last_updated_at).getTime();
      const serverTs = new Date(currentOrderData.updated_at).getTime();
      if (Math.abs(serverTs - clientTs) > 2000 && serverTs > clientTs) {
        throw new Error('فشل الحفظ: قام مستخدم آخر بتعديل الطلب بالفعل. يرجى تحديث البيانات والمحاولة مرة أخرى.');
      }
    }

    // 1. تحديث بنود الطلب في ورقة Order_Items
    const itemsSheet = ss.getSheetByName('Order_Items');
    const itemsData = itemsSheet.getDataRange().getValues();
    const itemsHeaders = itemsData[0].map(h => String(h).trim());

    const idIdx = itemsHeaders.indexOf('item_id');
    const oIdIdx = itemsHeaders.indexOf('order_id');
    const codeIdx = itemsHeaders.indexOf('code');
    const qtyAppIdx = itemsHeaders.indexOf('quantity_approved');
    const finalPriceIdx = itemsHeaders.indexOf('final_price');
    const statusIdx = itemsHeaders.indexOf('status');
    const accNoteIdx = itemsHeaders.indexOf('accountant_note');
    const totalIdx = itemsHeaders.indexOf('total_price');
    const unitIdx = itemsHeaders.indexOf('unit');
    const offerIdIdx = itemsHeaders.indexOf('offer_id');
    const offerMinIdx = itemsHeaders.indexOf('offer_min_quantity');
    const offerPriceIdx = itemsHeaders.indexOf('unit_price_snapshot');

    // تجميع الأكواد الموجودة حالياً لهذا الطلب
    const existingItems = {};
    const offerItems = new Map();
    const duplicateCodes = new Set();
    for (let i = 1; i < itemsData.length; i++) {
      if (String(itemsData[i][oIdIdx]).trim() === orderId) {
        const code = String(itemsData[i][codeIdx]).trim();
        if (Object.prototype.hasOwnProperty.call(existingItems, code)) duplicateCodes.add(code);
        existingItems[code] = i + 1;
        if (offerIdIdx >= 0 && String(itemsData[i][offerIdIdx] || '').trim()) {
          offerItems.set(code, itemsData[i]);
        }
      }
    }
    const savedItemDefinitions = {};
    const productsByCode = new Map(
      _all('Products').map(row => [String(row.code).trim(), row])
    );
    Object.keys(existingItems).forEach(code => {
      const row = itemsData[existingItems[code] - 1];
      savedItemDefinitions[code] = Object.fromEntries(
        itemsHeaders.map((header, index) => [header, row[index]])
      );
    });
    const customerPriceSuggestionRecords =
      _prepareCustomerPriceSuggestionRecords_(
        currentOrderData,
        itemsUpdates,
        user,
        savedItemDefinitions
      );
    if (offerItems.size) {
      const rejectOfferPricing = () => _offerError_('OFFER_REQUOTE_REQUIRED',
        'تعذر تسعير العرض بشروط مختلفة عن لقطة الطلب؛ يلزم إعادة اقتباس');
      const overrides = [];
      if (offerMinIdx < 0 || offerPriceIdx < 0 || unitIdx < 0 ||
          qtyAppIdx < 0 || finalPriceIdx < 0 || statusIdx < 0 || totalIdx < 0) {
        rejectOfferPricing();
      }
      const submitted = new Map();
      itemsUpdates.forEach(item => {
        if (!item || typeof item !== 'object' || Array.isArray(item)) rejectOfferPricing();
        const code = String(item.productId || item.code || '').trim();
        if (!code || submitted.has(code)) rejectOfferPricing();
        submitted.set(code, item);
      });
      offerItems.forEach((row, code) => {
        const item = submitted.get(code);
        if (duplicateCodes.has(code) || !item) rejectOfferPricing();
        const unit = String(row[unitIdx] || '').trim();
        const min = row[offerMinIdx], price = row[offerPriceIdx];
        if (!unit || min == null || String(min).trim() === '' ||
            !Number.isFinite(Number(min)) || Number(min) <= 0 ||
            price == null || String(price).trim() === '' ||
            !Number.isFinite(Number(price)) || Number(price) <= 0 ||
            (item.unit != null && String(item.unit).trim() !== '' &&
             String(item.unit).trim() !== unit)) rejectOfferPricing();
        if (item.status !== 'unavailable') {
          const qty = item.quantity_approved !== undefined ? item.quantity_approved : item.quantity;
          const finalPrice = item.final_price !== undefined ? item.final_price :
            (item.price !== undefined ? item.price : item.unitPrice);
          if (!['number', 'string'].includes(typeof qty) || String(qty).trim() === '' || !Number.isFinite(Number(qty)) ||
              Number(qty) < Number(min) || !['number', 'string'].includes(typeof finalPrice) || String(finalPrice).trim() === '' ||
              !Number.isFinite(Number(finalPrice)) || Number(finalPrice) < 0 ||
              (Number(finalPrice) !== Number(price) && body.confirm_offer_price_override !== true)) {
            rejectOfferPricing();
          }
          if (Number(finalPrice) !== Number(price)) {
            overrides.push({
              item_id: idIdx >= 0 ? row[idIdx] : '', code: code, unit: unit,
              offer_id: row[offerIdIdx], offer_price: Number(price),
              previous_final_price: finalPriceIdx >= 0 && row[finalPriceIdx] !== '' ? Number(row[finalPriceIdx]) : null,
              final_price: Number(finalPrice), quantity_approved: Number(qty)
            });
          }
        }
      });
      if (overrides.length) {
        _requireColumns_('Audit_Log', H.Audit_Log);
        _add('Audit_Log', {
          log_id: generateId('AUD', 1, true), user_id: user.user_id,
          action: 'OFFER_PRICE_OVERRIDE', entity: 'Orders', entity_id: orderId,
          details: JSON.stringify({ overrides: overrides }), created_at: _now()
        });
        SpreadsheetApp.flush();
      }
    }

    const orderCurrency = String(currentOrderData.currency || 'USD').toUpperCase();
    let calculatedSubtotal = 0;
    const submittedCodesForTotals = new Set();
    itemsUpdates.forEach(item => {
      if (!item || typeof item !== 'object' || Array.isArray(item)) {
        throw _apiError('INVALID_PRICING_ITEM', 'بيانات أحد البنود غير صالحة', false);
      }
      const code = String(item.productId || item.code || '').trim();
      if (!code || submittedCodesForTotals.has(code)) {
        throw _apiError('INVALID_PRICING_ITEM', 'رمز المنتج مطلوب ولا يجوز تكرار البند', false);
      }
      submittedCodesForTotals.add(code);
      if (item.status === 'unavailable') return;
      const rawQuantity = item.quantity_approved !== undefined ? item.quantity_approved : (item.quantity || 0);
      const rawPrice = item.final_price !== undefined ? item.final_price : (item.price !== undefined ? item.price : (item.unitPrice || 0));
      const quantity = Number(rawQuantity);
      const price = Number(rawPrice);
      if (!Number.isFinite(quantity) || quantity < 0 ||
          !Number.isFinite(price) || price < 0) {
        throw _apiError('INVALID_PRICING_ITEM', 'الكمية والسعر يجب أن يكونا رقمين غير سالبين', false);
      }
      calculatedSubtotal += _roundOrderCurrencyAmount_(quantity * price, orderCurrency);
    });
    calculatedSubtotal = _roundOrderCurrencyAmount_(calculatedSubtotal, orderCurrency);

    const hasDiscountInput = Object.prototype.hasOwnProperty.call(body, 'discount_input');
    const previousType = String(currentOrderData.discount_type || (previousDiscount > 0 ? 'amount' : 'none'));
    const storedPreviousInput = String(currentOrderData.discount_input || '');
    const previousInput = storedPreviousInput || (previousDiscount > 0 ? String(previousDiscount) : '');
    let parsedDiscount;
    if (hasDiscountInput) {
      parsedDiscount = _parseOrderDiscount_(body.discount_input, calculatedSubtotal, orderCurrency);
    } else if (previousType === 'percent' && previousInput) {
      parsedDiscount = _parseOrderDiscount_(previousInput, calculatedSubtotal, orderCurrency);
    } else {
      parsedDiscount = {
        type: previousDiscount > 0 ? 'amount' : 'none',
        input: previousInput,
        amount: _roundOrderCurrencyAmount_(previousDiscount, orderCurrency),
        netTotal: _roundOrderCurrencyAmount_(calculatedSubtotal - previousDiscount, orderCurrency)
      };
      if (parsedDiscount.amount > calculatedSubtotal) {
        throw _apiError('INVALID_DISCOUNT', 'مبلغ الحسم المحفوظ يتجاوز إجمالي الفاتورة', false);
      }
    }
    const discountChanged =
      previousDiscount !== parsedDiscount.amount ||
      previousType !== parsedDiscount.type ||
      (storedPreviousInput !== '' && previousInput !== parsedDiscount.input);
    if (discountChanged && String(body.discount_reason || '').trim().length < 3) {
      throw _apiError('DISCOUNT_REASON_REQUIRED', 'أدخل سبباً مختصراً للحسم', false);
    }
    if (discountChanged &&
        (currentOrderData.posting_id ||
        ['approved', 'prepared', 'shipping', 'shipped', 'delivered', 'returned'].includes(
          String(currentOrderData.status || '').toLowerCase()
        ))) {
      throw _apiError('DISCOUNT_LOCKED', 'لا يمكن تعديل الحسم بعد الاعتماد النهائي؛ يلزم إجراء تصحيح مالي مخوّل', false);
    }
    if (discountChanged) {
      _requireColumns_('Audit_Log', ['log_id', 'user_id', 'action', 'entity', 'entity_id', 'details', 'created_at']);
    }

    // معالجة التحديثات والإضافات وحساب الإجمالي من البنود المحفوظة
    itemsUpdates.forEach(item => {
      const code = String(item.productId || item.code || '').trim();
      const isOfferItem = offerItems.has(code);
      const available = item.status !== 'unavailable';
      const status = available ? 'available' : 'unavailable';
      const rawQuantity = item.quantity_approved !== undefined ? item.quantity_approved : (item.quantity || 0);
      const rawPrice = item.final_price !== undefined ? item.final_price : (item.price !== undefined ? item.price : (item.unitPrice || 0));
      const qty = !available ? 0 : Number(rawQuantity);
      const price = !available ? 0 : Number(rawPrice);
      if (!Number.isFinite(qty) || qty < 0 || !Number.isFinite(price) || price < 0) {
        throw _apiError('INVALID_PRICING_ITEM', 'الكمية والسعر يجب أن يكونا رقمين غير سالبين', false);
      }
      const note = item.accountant_note || item.note || '';
      const lineTotal = available
        ? _roundOrderCurrencyAmount_(qty * price, orderCurrency)
        : 0;
      const unit = item.unit || '';

      // Additional tracking fields
      const savedDefinition = savedItemDefinitions[code];
      const product = productsByCode.get(code);
      const unitFactor =
        _orderItemFactorForUnit_(savedDefinition, product, unit);
      if (unitFactor == null) {
        throw _apiError(
          'INVALID_PRODUCT_UNIT',
          'الوحدة أو عامل تحويلها غير صالح للمنتج ' + code,
          false
        );
      }
      const basePriceSnapshot = savedDefinition
        ? savedDefinition.base_price_snapshot
        : (product && product.display_price != null &&
            String(product.display_price).trim() !== ''
            ? Number(product.display_price)
            : '');
      const unit1 = savedDefinition
        ? savedDefinition.unit_1
        : (product && (product.unit_1 || product.unit) || '');
      const unit2 = savedDefinition
        ? savedDefinition.unit_2
        : (product && product.unit_2 || '');
      const factor2 = savedDefinition
        ? savedDefinition.factor_2
        : (product && product.factor_2 || '');
      const unit3 = savedDefinition
        ? savedDefinition.unit_3
        : (product && product.unit_3 || '');
      const factor3 = savedDefinition
        ? savedDefinition.factor_3
        : (product && product.factor_3 || '');

      if (existingItems[code]) {
        // تحديث بند موجود
        const row = existingItems[code];
        if (qtyAppIdx !== -1) itemsSheet.getRange(row, qtyAppIdx + 1).setValue(qty);
        if (finalPriceIdx !== -1) itemsSheet.getRange(row, finalPriceIdx + 1).setValue(price);
        if (statusIdx !== -1) itemsSheet.getRange(row, statusIdx + 1).setValue(status);
        if (accNoteIdx !== -1) itemsSheet.getRange(row, accNoteIdx + 1).setValue(note);
        if (totalIdx !== -1) itemsSheet.getRange(row, totalIdx + 1).setValue(lineTotal);
        if (!isOfferItem && unitIdx !== -1 && unit) itemsSheet.getRange(row, unitIdx + 1).setValue(unit);

        // Update new tracking fields if present
        if (!isOfferItem) {
          const ufIdx = itemsHeaders.indexOf('unit_factor');
          if (ufIdx !== -1 && unitFactor !== undefined) itemsSheet.getRange(row, ufIdx + 1).setValue(unitFactor);

        }
      } else {
        // إضافة بند جديد
        _add('Order_Items', {
          item_id: generateId('ITM', 1, true),
          order_id: orderId,
          order_number: currentOrderData.order_number || '',
          code: code,
          unit: unit,
          unit_factor: unitFactor,
          base_price_snapshot: basePriceSnapshot,
          unit_1: unit1,
          unit_2: unit2,
          factor_2: factor2,
          unit_3: unit3,
          factor_3: factor3,
          quantity_requested: qty,
          quantity_approved: qty,
          final_price: price,
          status: status,
          accountant_note: note,
          total_price: lineTotal,
          currency: body.currency || 'USD'
        });
      }
    });
    // حذف البنود التي لم تعد موجودة في القائمة المرسلة (الحذف من الأسفل للأعلى لتجنب إزاحة الفهرس)
    const newCodes = itemsUpdates.map(item => String(item.productId || item.code || '').trim());
    const rowsToDelete = [];
    Object.keys(existingItems).forEach(oldCode => {
      if (!newCodes.includes(oldCode)) {
        rowsToDelete.push(existingItems[oldCode]);
      }
    });

    rowsToDelete.sort((a, b) => b - a).forEach(row => {
      itemsSheet.deleteRow(row);
    });

    // 2. تحديث الطلب الرئيسي في ورقة Orders
    const updates = {
      'updated_at': _now(),
      'subtotal': calculatedSubtotal,
      'total': parsedDiscount.netTotal,
      'discount_type': parsedDiscount.type,
      'discount_input': parsedDiscount.input,
      'discount': parsedDiscount.amount,
      'discount_status': discountChanged
        ? (parsedDiscount.amount > 0 &&
            _orderDiscountManagerApprovalRequired_(
              parsedDiscount.amount,
              calculatedSubtotal,
              orderCurrency
            ) &&
            _normalizeRole(user && user.role) === 'accountant'
              ? 'pending_approval'
              : (parsedDiscount.amount > 0
                  ? 'proposed'
                  : (previousDiscount > 0 ? 'cancelled' : 'none')))
        : (currentOrderData.discount_status ||
            (String(currentOrderData.financial_posting_status || '').toLowerCase() === 'posted'
              ? 'approved' : (parsedDiscount.amount > 0 ? 'proposed' : 'none'))),
      'discount_approved_by': discountChanged
        ? '' : (currentOrderData.discount_approved_by || ''),
      'discount_approved_at': discountChanged
        ? '' : (currentOrderData.discount_approved_at || ''),
      'discount_reason': discountChanged ? String(body.discount_reason || '').trim() : (currentOrderData.discount_reason || ''),
      'accountant_notes': body.notes || '',
      'priced_by': body.pricedBy || user.user_id,
      'priced_at': _now()
    };

      if (body.submitForCustomer === true) {
        updates['status'] = 'priced';
        const pricingTime = new Date();
        updates['reservation_status'] = 'reserved';
        updates['reservation_expires_at'] =
          _orderReservationExpiryAt_(pricingTime);
        if (String(currentOrderData.reservation_status || '').toLowerCase() === 'released' ||
            _orderReservationExpired_(currentOrderData)) {
          updates['reserved_at'] = pricingTime.toISOString();
          updates['reservation_released_at'] = '';
          updates['reservation_released_by'] = '';
          updates['reservation_release_reason'] = '';
        }
      }

      _updateByField('Orders', 'order_id', orderId, updates);
      _saveCustomerPriceSuggestions_(customerPriceSuggestionRecords);
      if (discountChanged) {
        _add('Audit_Log', {
          log_id: generateId('AUD', 1, true),
          user_id: user.user_id,
          action: 'ORDER_DISCOUNT_UPDATED',
          entity: 'Orders',
          entity_id: orderId,
          details: JSON.stringify({
            previous: {
              type: previousType,
              input: previousInput,
              amount: previousDiscount,
              subtotal: Number(currentOrderData.subtotal || 0),
              total: Number(currentOrderData.total || currentOrderData.subtotal || 0)
            },
            new: {
              type: parsedDiscount.type,
              input: parsedDiscount.input,
              amount: parsedDiscount.amount,
              subtotal: calculatedSubtotal,
              total: parsedDiscount.netTotal
            },
            reason: String(body.discount_reason || '').trim()
          }),
          created_at: _now()
        });
      }

      // إشعار للزبون والإدارة بعد إرسال التسعير للمراجعة
      if (body.submitForCustomer === true) {
        const order = _all('Orders').find(o => String(o.order_id).trim() === orderId);
        if (order) {
          const customerUser = _all('Users').find(u => u.customer_id === order.customer_id);
          if (customerUser) {
            _sendNotification(customerUser.user_id, 'تم تسعير طلبك', 'الطلب #' + (order.order_number || orderId) + ' جاهز للمراجعة.', {
              event_type: 'order.priced',
              order_id: orderId,
              customer_id: order.customer_id,
              id_lock_held: true
            });
          }
          _sendNotificationToRoles('admin', 'تم تسعير الطلب', 'تم تسعير الطلب #' + (order.order_number || orderId) + ' وإرساله للعميل للمراجعة.', 'order.priced', orderId, {
            order_id: orderId,
            customer_id: order.customer_id,
            id_lock_held: true
          }, true);
        }
      }

      return {
        success: true,
        message: body.submitForCustomer ? 'تم اعتماد التسعير وإرساله للزبون' : 'تم حفظ المسودة بنجاح',
        orderId: orderId,
        status: body.submitForCustomer ? 'priced' : undefined
      };

    } catch (e) {
    Logger.log('Error in price_order: ' + e.message);
    throw e;
  } finally {
    lock.releaseLock();
  }
}

function _handleEditOrder(body, user) {
  const role = _normalizeRole(user && user.role);
  const orderId = String(body.orderId || body.order_id || '').trim();
  const submittedItems = body.items;
  if (!orderId || !Array.isArray(submittedItems) || !submittedItems.length) {
    throw _apiError('INVALID_ORDER', 'بيانات الطلب أو الأصناف غير صالحة', false);
  }

  const customerCanEdit = role === 'customer';
  const financialCanEdit = ['admin', 'manager', 'accountant'].includes(role);
  if (!customerCanEdit && !financialCanEdit) {
    throw _apiError('FORBIDDEN', 'ليس لديك صلاحية تعديل الطلب', false);
  }

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'النظام مشغول، يرجى المحاولة لاحقاً', true);
  }
  let lockHeld = true;

  try {
    const orders = _all('Orders');
    const order = orders.find(item => String(item.order_id) === orderId);
    if (!order) throw _apiError('ORDER_NOT_FOUND', 'الطلب غير موجود', false);
    if (!customerCanEdit &&
        String(order.financial_posting_status || '').toLowerCase() === 'posted') {
      throw _apiError(
        'ORDER_FINANCIALLY_POSTED',
        'لا يمكن تعديل فاتورة مرحلة؛ يلزم إجراء تصحيح مالي موثق',
        false
      );
    }
    _requireOrderOwnership(user, order);
    if (customerCanEdit && body.last_updated_at && order.updated_at) {
      const clientUpdatedAt = Date.parse(String(body.last_updated_at));
      const serverUpdatedAt = Date.parse(String(order.updated_at));
      if (!Number.isFinite(clientUpdatedAt) || !Number.isFinite(serverUpdatedAt) ||
          serverUpdatedAt > clientUpdatedAt) {
        throw _apiError(
          'ORDER_MODIFIED',
          'تم تعديل الطلب منذ فتحه؛ حدّث التفاصيل ثم أعد المحاولة',
          false
        );
      }
    }
    _requireColumns_('Orders', [
      'reservation_status', 'reserved_at', 'reservation_expires_at',
      'reservation_released_at', 'reservation_released_by',
      'reservation_release_reason', 'discount_status',
      'discount_approved_by', 'discount_approved_at'
    ]);

    const status = String(order.status || '').trim().toLowerCase();
    const customerStatuses = ['pending', 'submitted', 'processing', 'customer_changed'];
    const financialStatuses = [
      'pending', 'submitted', 'processing', 'customer_changed', 'priced',
      'customer_confirmed', 'approved'
    ];
    if (!(customerCanEdit ? customerStatuses : financialStatuses).includes(status)) {
      throw _apiError('INVALID_STATE', 'لا يمكن تعديل الطلب في مرحلته الحالية', false);
    }
    if (!customerCanEdit && ['priced', 'customer_confirmed', 'approved'].includes(status)) {
      _requireColumns_('Orders', [
        'subtotal', 'total', 'discount', 'discount_type', 'discount_input',
        'discount_reason'
      ]);
    }
    const ss = _ss();
    const itemsSheet = ss.getSheetByName('Order_Items');
    const itemsData = itemsSheet.getDataRange().getValues();
    if (itemsData.length === 0) throw new Error('جدول أصناف الطلبات غير مهيأ');
    const headers = itemsData[0].map(header => String(header).trim());
    const col = name => headers.indexOf(name);
    const requiredColumns = ['item_id', 'order_id', 'code', 'unit', 'quantity_requested'];
    if (requiredColumns.some(name => col(name) < 0)) {
      throw new Error('أعمدة أصناف الطلب غير مهيأة. شغّل setupSystem أولاً');
    }

    const existingRows = new Map();
    const orderIdCol = col('order_id');
    const itemIdCol = col('item_id');
    for (let rowIndex = 1; rowIndex < itemsData.length; rowIndex++) {
      if (String(itemsData[rowIndex][orderIdCol]).trim() === orderId) {
        existingRows.set(String(itemsData[rowIndex][itemIdCol]), {
          rowNumber: rowIndex + 1,
          values: itemsData[rowIndex]
        });
      }
    }
    const existingOffers = new Map();
    existingRows.forEach((row, id) => {
      const previous = Object.fromEntries(headers.map((header, index) => [header, row.values[index]]));
      if (String(previous.offer_id || '').trim()) existingOffers.set(id, previous);
    });
    const offerIds = new Set();
    submittedItems.forEach(item => {
      if (!item || typeof item !== 'object' || Array.isArray(item)) {
        throw _apiError('INVALID_ORDER_ITEM', 'بند الطلب غير صالح', false);
      }
      if (!financialCanEdit &&
          ['price', 'final_price', 'unitPrice'].some(field =>
            Object.prototype.hasOwnProperty.call(item, field))) {
        throw _apiError('FORBIDDEN', 'ليس لديك صلاحية تعديل سعر الطلب', false);
      }
      const id = String(item.item_id || '').trim();
      const previous = existingOffers.get(id);
      if (previous) {
        if (offerIds.has(id)) _offerError_('OFFER_REQUOTE_REQUIRED', 'تكرار بند العرض يتطلب إعادة اقتباس');
        offerIds.add(id);
        _validateUnchangedOfferItem_(item, previous, false);
      } else if (item.offer_id || item.offer_revision || item.offer_price) {
        _offerError_('OFFER_REQUOTE_REQUIRED', 'إضافة عرض تتطلب إعادة اقتباس');
      }
    });
    if (offerIds.size !== existingOffers.size) {
      _offerError_('OFFER_REQUOTE_REQUIRED', 'حذف بند العرض يتطلب إعادة اقتباس');
    }

    const products = _all('Products');
    const productsByCode = new Map(
      products.map(product => [String(product.code).trim(), product])
    );
    const submittedIds = new Set();
    const codes = new Set();
    const normalizedItems = submittedItems.map(item => {
      const code = String(item.code || '').trim();
      const quantity = Number(item.quantity);
      const unit = String(item.unit || '').trim();
      const itemId = String(item.item_id || '').trim();
      if (!code || !Number.isFinite(quantity) || quantity <= 0 || !unit) {
        throw _apiError('INVALID_ORDER_ITEM', 'تحقق من رمز الصنف والكمية والوحدة', false);
      }
      if (codes.has(code)) {
        throw _apiError('DUPLICATE_ORDER_ITEM', 'لا يمكن تكرار الصنف نفسه في الطلب', false);
      }
      codes.add(code);

      let existing = null;
      if (itemId) {
        if (submittedIds.has(itemId) || !existingRows.has(itemId)) {
          throw _apiError('INVALID_ORDER_ITEM', 'أحد أصناف الطلب غير صالح', false);
        }
        submittedIds.add(itemId);
        existing = existingRows.get(itemId);
        if (String(existing.values[col('code')]).trim() !== code) {
          throw _apiError('INVALID_ORDER_ITEM', 'لا يمكن تغيير رمز الصنف الحالي', false);
        }
      }

      const previousOffer = existingOffers.get(itemId);
      if (previousOffer) {
        const approvedQuantity = previousOffer.quantity_approved !== '' && previousOffer.quantity_approved != null
          ? Number(previousOffer.quantity_approved) : Number(previousOffer.quantity_requested);
        const savedTotal = previousOffer.total_price !== '' && previousOffer.total_price != null
          ? Number(previousOffer.total_price) : 0;
        if (!Number.isFinite(approvedQuantity) || !Number.isFinite(savedTotal)) {
          _offerError_('OFFER_REQUOTE_REQUIRED', 'لقطة العرض غير صالحة');
        }
        return {
          itemId: itemId, existing: existing, previous: previousOffer, isOffer: true,
          code: code, quantity: quantity, approvedQuantity: approvedQuantity,
          unit: unit, status: String(previousOffer.status || '').trim().toLowerCase(),
          lineTotal: savedTotal, note: item.note === undefined ? null : String(item.note || '').trim()
        };
      }
      const product = productsByCode.get(code);
      if (!product) {
        throw _apiError('PRODUCT_NOT_FOUND', 'الصنف غير موجود: ' + code, false);
      }

      const previous = existing
        ? Object.fromEntries(headers.map((header, index) => [header, existing.values[index]]))
        : {};
      let unitFactor = _productFactorForUnit_(product, unit);
      if (unitFactor == null && existing &&
          unit === String(previous.unit || '').trim()) {
        const historicalFactor = Number(previous.unit_factor);
        if (Number.isFinite(historicalFactor) && historicalFactor > 0) {
          unitFactor = historicalFactor;
        }
      }

      const allowedUnits = [
        product.unit_1, product.unit, product.unit_2, product.unit_3,
        existing ? previous.unit : ''
      ].map(value => String(value || '').trim()).filter(Boolean);
      if (allowedUnits.length && !allowedUnits.includes(unit)) {
        throw _apiError('INVALID_UNIT', 'وحدة القياس غير صالحة للصنف ' + code, false);
      }
      if (unitFactor == null || !Number.isFinite(unitFactor) || unitFactor <= 0) {
        throw _apiError('INVALID_UNIT', 'معامل تحويل الوحدة غير صالح للصنف ' + code, false);
      }

      let lineStatus = String(previous.status || '').trim().toLowerCase();
      if (customerCanEdit || !lineStatus) {
        lineStatus = ['approved', 'priced', 'customer_confirmed'].includes(status)
          ? 'available'
          : 'pending';
      }
      if (customerCanEdit) lineStatus = 'pending';

      let price = null;
      if (!customerCanEdit) {
        const candidate = item.price !== undefined && item.price !== null && item.price !== ''
          ? Number(item.price)
          : Number(previous.final_price || previous.display_price_snapshot || product.display_price || 0);
        if (!Number.isFinite(candidate) || candidate < 0) {
          throw _apiError('INVALID_PRICE', 'سعر الصنف غير صالح: ' + code, false);
        }
        price = candidate;
      }

      const snapshotPrice = Number(previous.display_price_snapshot ||
          product.display_price || 0);
      if (!Number.isFinite(snapshotPrice) || snapshotPrice < 0) {
        throw _apiError('INVALID_PRICE', 'سعر الصنف غير صالح: ' + code, false);
      }
      const previousBasePrice = previous.base_price_snapshot;
      const parsedPreviousBasePrice = previousBasePrice == null ||
          String(previousBasePrice).trim() === ''
        ? null : Number(previousBasePrice);
      const basePriceSnapshot = parsedPreviousBasePrice != null &&
          Number.isFinite(parsedPreviousBasePrice) && parsedPreviousBasePrice >= 0
        ? parsedPreviousBasePrice
        : Number(product.display_price || 0);
      if (!Number.isFinite(basePriceSnapshot) || basePriceSnapshot < 0) {
        throw _apiError('INVALID_PRICE', 'لقطة السعر الأساسية غير صالحة: ' + code, false);
      }
      const approvedStage = ['priced', 'customer_confirmed', 'approved'].includes(status);
      const orderCurrency = String(order.currency || 'USD').toUpperCase();
      const lineTotal = !customerCanEdit && approvedStage && lineStatus !== 'unavailable'
        ? _roundOrderCurrencyAmount_(quantity * price, orderCurrency)
        : 0;
      return {
        itemId: itemId,
        existing: existing,
        previous: previous,
        code: code,
        product: product,
        quantity: quantity,
        unit: unit,
        unitFactor: unitFactor,
        basePriceSnapshot: basePriceSnapshot,
        note: String(item.note || '').trim(),
        status: lineStatus,
        price: price,
        snapshotPrice: snapshotPrice,
        lineTotal: lineTotal
      };
    });

    const previousConsumption = {};
    if (status === 'approved') {
      existingRows.forEach(existing => {
        const values = existing.values;
        if (String(values[col('status')] || '').toLowerCase() === 'unavailable') return;
        const code = String(values[col('code')]).trim();
        const approved = col('quantity_approved') >= 0 ? values[col('quantity_approved')] : '';
        const quantity = Number(approved !== '' && approved != null ? approved : values[col('quantity_requested')] || 0);
        const unitFactor = col('unit_factor') >= 0 ? values[col('unit_factor')] : 1;
        previousConsumption[code] = (previousConsumption[code] || 0) +
          _baseQuantityOf_(quantity, unitFactor);
      });
    }

    const nextConsumption = {};
    if (status === 'approved') {
      normalizedItems.forEach(item => {
        if (item.status === 'unavailable') return;
        nextConsumption[item.code] = (nextConsumption[item.code] || 0) +
          _baseQuantityOf_(item.isOffer ? item.approvedQuantity : item.quantity, item.unitFactor);
      });

      const productsSheet = ss.getSheetByName('Products');
      _ensureProductVersionColumn_(productsSheet);
      const productData = productsSheet.getDataRange().getValues();
      const productHeaders = productData[0].map(header => String(header).trim());
      const productCodeCol = productHeaders.indexOf('code');
      const productQuantityCol = productHeaders.indexOf('quantity');
      const currentInventorySummary = _reservationSummaryByCode_();
      if (productCodeCol < 0 || productQuantityCol < 0) {
        throw new Error('أعمدة مخزون المنتجات غير مهيأة');
      }
      const stockChanges = [];
      Object.keys(Object.assign({}, previousConsumption, nextConsumption)).forEach(code => {
        const delta = (previousConsumption[code] || 0) - (nextConsumption[code] || 0);
        if (Math.abs(delta) < 0.000001) return;
        const productRow = productData.findIndex((row, index) =>
          index > 0 && String(row[productCodeCol]).trim() === code
        );
        if (productRow < 0) throw new Error('المنتج غير موجود في المخزون: ' + code);
        const currentStock = Number(productData[productRow][productQuantityCol] || 0);
        if (currentStock + delta < 0) {
          throw _apiError('INSUFFICIENT_STOCK', 'المخزون غير كافٍ للصنف ' + code, false);
        }
        const availableForSale = currentInventorySummary[code]
          ? Number(currentInventorySummary[code].available_for_sale || 0) : 0;
        if (delta < 0 && -delta > availableForSale + 0.000001) {
          throw _apiError(
            'INSUFFICIENT_STOCK',
            'الكمية الإضافية تتعارض مع حجوزات أقدم أو معزولة للصنف ' + code,
            false
          );
        }
        stockChanges.push({
          code: code,
          row: productRow + 1,
          newStock: currentStock + delta,
          delta: delta
        });
      });
      stockChanges.forEach(change => {
        productsSheet.getRange(change.row, productQuantityCol + 1).setValue(change.newStock);
        _bumpProductVersionRow_(productsSheet, change.row, productHeaders, productData[change.row - 1]);
        _add('Inventory_Movements', {
          movement_id: generateId('MOV', 1, true),
          code: change.code,
          type: change.delta > 0 ? 'correction' : 'sale',
          quantity: Math.abs(change.delta),
          delta: change.delta,
          note: 'تعديل أصناف الطلب المعتمد: ' + orderId,
          created_by: user.user_id,
          created_at: _now(),
          reference_id: orderId,
          posting_id: order.posting_id || '',
          is_correction: change.delta > 0 ? 'true' : 'false'
        });
      });
    }

    const fieldCol = name => col(name);
    const hasPricing = ['priced', 'customer_confirmed', 'approved'].includes(status);
    const setItemFields = (rowNumber, fields) => {
      Object.keys(fields).forEach(name => {
        const index = fieldCol(name);
        if (index >= 0) itemsSheet.getRange(rowNumber, index + 1).setValue(fields[name]);
      });
    };
    let subtotal = 0;
    normalizedItems.forEach(item => {
      if (item.isOffer) {
        if (item.note !== null) {
          const noteFields = {};
          noteFields[customerCanEdit ? 'customer_note' : 'accountant_note'] = item.note;
          setItemFields(item.existing.rowNumber, noteFields);
        }
        if (!customerCanEdit && hasPricing && item.status !== 'unavailable') subtotal += item.lineTotal;
        return;
      }
      const fields = {
        code: item.code,
        unit: item.unit,
        unit_factor: item.unitFactor,
        base_price_snapshot: item.basePriceSnapshot,
        unit_1: item.product.unit_1 || '',
        unit_2: item.product.unit_2 || '',
        factor_2: item.product.factor_2 || '',
        unit_3: item.product.unit_3 || '',
        factor_3: item.product.factor_3 || '',
        quantity_requested: item.quantity,
        status: item.status,
        display_price_snapshot: item.snapshotPrice
      };
      if (customerCanEdit) {
        fields.quantity_approved = '';
        fields.final_price = '';
        fields.total_price = '';
        fields.accountant_note = '';
        fields.customer_note = item.note;
      } else {
        if (['priced', 'customer_confirmed', 'approved'].includes(status)) {
          fields.quantity_approved = item.quantity;
          fields.final_price = item.price;
          fields.total_price = item.lineTotal;
          fields.accountant_note = item.note;
          subtotal += item.lineTotal;
        } else if (item.note) {
          fields.accountant_note = item.note;
        }
      }

      if (item.existing) {
        setItemFields(item.existing.rowNumber, fields);
      } else {
        _add('Order_Items', Object.assign({
          item_id: generateId('ITM', 1, true),
          order_id: orderId,
          order_number: order.order_number || '',
          code: item.code,
          unit: item.unit,
          unit_factor: item.unitFactor,
          base_price_snapshot: item.basePriceSnapshot,
          unit_1: item.product.unit_1 || '',
          unit_2: item.product.unit_2 || '',
          factor_2: item.product.factor_2 || '',
          unit_3: item.product.unit_3 || '',
          factor_3: item.product.factor_3 || '',
          quantity_requested: item.quantity,
          display_price_snapshot: item.snapshotPrice,
          currency: order.currency || 'USD',
          status: item.status,
          customer_note: customerCanEdit ? item.note : '',
          accountant_note: customerCanEdit ? '' : item.note,
          final_price: hasPricing ? item.price : '',
          quantity_approved: hasPricing ? item.quantity : '',
          total_price: item.lineTotal
        }, fields));
      }
    });

    const deletedRows = [];
    existingRows.forEach((existing, itemId) => {
      if (!submittedIds.has(itemId)) deletedRows.push(existing.rowNumber);
    });
    deletedRows.sort((a, b) => b - a).forEach(rowNumber => itemsSheet.deleteRow(rowNumber));

    const nextStatus = customerCanEdit ? 'customer_changed' : status;
    const orderUpdates = {
      note: String(body.note || '').trim(),
      status: nextStatus,
      updated_at: _now()
    };
    if (String(order.reservation_status || '').toLowerCase() === 'released' ||
        _orderReservationExpired_(order)) {
      orderUpdates.reservation_status = 'reserved';
      orderUpdates.reserved_at = _now();
      orderUpdates.reservation_expires_at = '';
      orderUpdates.reservation_released_at = '';
      orderUpdates.reservation_released_by = '';
      orderUpdates.reservation_release_reason = '';
    }
    if (customerCanEdit) {
      orderUpdates.reservation_status = 'reserved';
      orderUpdates.reservation_expires_at = '';
      orderUpdates.subtotal = 0;
      orderUpdates.total = 0;
      orderUpdates.discount = 0;
      orderUpdates.discount_type = 'none';
      orderUpdates.discount_input = '';
      orderUpdates.discount_reason = '';
      orderUpdates.discount_status = Number(order.discount || 0) > 0
        ? 'cancelled' : 'none';
      orderUpdates.discount_approved_by = '';
      orderUpdates.discount_approved_at = '';
      orderUpdates.accountant_notes = '';
      orderUpdates.priced_by = '';
      orderUpdates.priced_at = '';
    } else if (['priced', 'customer_confirmed', 'approved'].includes(status)) {
      const orderCurrency = String(order.currency || 'USD').toUpperCase();
      subtotal = _roundOrderCurrencyAmount_(subtotal, orderCurrency);
      const previousDiscount = Number(order.discount || 0);
      const discountType = String(order.discount_type || (previousDiscount > 0 ? 'amount' : 'none'));
      const discountInput = String(order.discount_input || (previousDiscount > 0 ? previousDiscount : ''));
      const recalculatedDiscount = discountType === 'percent' && discountInput
        ? _parseOrderDiscount_(discountInput, subtotal, orderCurrency)
        : _parseOrderDiscount_(discountType === 'none' ? '' : (discountInput || previousDiscount), subtotal, orderCurrency);
      orderUpdates.subtotal = subtotal;
      orderUpdates.total = recalculatedDiscount.netTotal;
      orderUpdates.discount = recalculatedDiscount.amount;
      orderUpdates.discount_type = recalculatedDiscount.type;
      orderUpdates.discount_input = recalculatedDiscount.input;
      orderUpdates.discount_reason = order.discount_reason || '';
      const discountChanged =
        previousDiscount !== recalculatedDiscount.amount ||
        discountType !== recalculatedDiscount.type ||
        discountInput !== recalculatedDiscount.input;
      orderUpdates.discount_status = discountChanged
        ? (recalculatedDiscount.amount > 0 &&
            _orderDiscountManagerApprovalRequired_(
              recalculatedDiscount.amount,
              subtotal,
              String(order.currency || 'USD').toUpperCase()
            ) &&
            _normalizeRole(user && user.role) === 'accountant'
              ? 'pending_approval'
              : (recalculatedDiscount.amount > 0
                  ? 'proposed'
                  : (previousDiscount > 0 ? 'cancelled' : 'none')))
        : (order.discount_status || (recalculatedDiscount.amount > 0
            ? 'proposed' : 'none'));
      if (discountChanged) {
        orderUpdates.discount_approved_by = '';
        orderUpdates.discount_approved_at = '';
      }
      if (Math.abs(previousDiscount - recalculatedDiscount.amount) >= 0.005) {
        _add('Audit_Log', {
          log_id: generateId('AUD', 1, true),
          user_id: user.user_id,
          action: 'ORDER_DISCOUNT_RECALCULATED',
          entity: 'Orders',
          entity_id: orderId,
          details: JSON.stringify({
            previous: { type: discountType, input: discountInput, amount: previousDiscount },
            new: {
              type: recalculatedDiscount.type,
              input: recalculatedDiscount.input,
              amount: recalculatedDiscount.amount
            },
            reason: 'إعادة احتساب حسم الفاتورة بعد تعديل أصناف الطلب صراحةً'
          }),
          created_at: _now()
        });
      }
    }
    _updateByField('Orders', 'order_id', orderId, orderUpdates);

    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: customerCanEdit ? 'CUSTOMER_EDIT_ORDER' : 'STAFF_EDIT_ORDER',
      entity: 'Orders',
      entity_id: orderId,
      details: customerCanEdit
        ? 'تعديل الزبون للطلب؛ أعيدت الطلبية إلى مراجعة المحاسب لإعادة التسعير'
        : 'تعديل أصناف الطلب مع الإبقاء على المرحلة: ' + status,
      created_at: _now()
    });
    if (customerCanEdit) {
      lock.releaseLock();
      lockHeld = false;
      _sendNotificationToRoles(
        'admin,accountant',
        'تم تعديل الطلب',
        'قام العميل بتعديل الطلب #' + (order.order_number || orderId) + ' ويحتاج إلى مراجعة.',
        'order.customer_updated',
        orderId,
        { order_id: orderId, customer_id: order.customer_id },
        false,
        true
      );
    }

    return { success: true, status: nextStatus };
  } finally {
    if (lockHeld) lock.releaseLock();
  }
}

function _handleUpdateCustomerOrder(body, user) {
  _needRole(user, ['customer']);
  const orderId = body.orderId || body.order_id;
  const items = body.items;
  if (!orderId || !Array.isArray(items)) throw new Error('بيانات غير صالحة');

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw _apiError('BUSY', 'النظام مشغول، يرجى المحاولة لاحقاً', true);
  try {
    const order = _all('Orders').find(o => String(o.order_id) === String(orderId));
    if (!order) throw _apiError('ORDER_NOT_FOUND', 'الطلب غير موجود', false);
    _requireOrderOwnership(user, order);
    if (body.last_updated_at && order.updated_at) {
      const clientUpdatedAt = Date.parse(String(body.last_updated_at));
      const serverUpdatedAt = Date.parse(String(order.updated_at));
      if (!Number.isFinite(clientUpdatedAt) || !Number.isFinite(serverUpdatedAt) ||
          serverUpdatedAt > clientUpdatedAt) {
        throw _apiError(
          'ORDER_MODIFIED',
          'تم تعديل الطلب منذ فتحه؛ حدّث التفاصيل ثم أعد المحاولة',
          false
        );
      }
    }
    _requireColumns_('Orders', [
      'reservation_status', 'reserved_at', 'reservation_expires_at',
      'reservation_released_at', 'reservation_released_by',
      'reservation_release_reason'
    ]);
    if (!['pending', 'submitted', 'processing', 'customer_changed'].includes(
        String(order.status || '').trim().toLowerCase())) {
      throw _apiError('INVALID_STATE', 'لا يمكن تعديل الطلب في حالته الحالية', false);
    }
    const ss = _ss();
    const itemsSheet = ss.getSheetByName('Order_Items');
    const itemsData = itemsSheet.getDataRange().getValues();
    const headers = itemsData[0];
    const itemIdIdx = headers.indexOf('item_id');
    const qtyReqIdx = headers.indexOf('quantity_requested');
    const qtyAppIdx = headers.indexOf('quantity_approved');
    const codeIdx = headers.indexOf('code');

    let actions = [];
    items.forEach(upd => {
      const index = itemsData.findIndex((row, i) =>
        i > 0 &&
        String(row[itemIdIdx]) === String(upd.item_id) &&
        String(row[headers.indexOf('order_id')]) === String(orderId)
      );
      if (index < 1) {
        throw _apiError('ORDER_ITEM_NOT_FOUND', 'أحد بنود الطلب غير موجود', false);
      }
      if (!['update', 'delete'].includes(upd.action)) {
        throw _apiError('INVALID_ORDER_ITEM_ACTION', 'إجراء تعديل البند غير صالح', false);
      }
      const previous = Object.fromEntries(headers.map((header, j) => [String(header).trim(), itemsData[index][j]]));
      if (String(previous.offer_id || '').trim()) {
        _validateUnchangedOfferItem_(upd, previous, true);
      }
      actions.push({ row: index + 1, data: itemsData[index], update: upd });
    });

    const updates = actions.filter(a => a.update.action === 'update');
    updates.forEach(a => {
      const approved = Number(a.data[qtyAppIdx] || 0);
      const requested = Number(a.update.quantity);
      if (!Number.isFinite(requested) || requested <= 0) {
        throw _apiError('INVALID_QUANTITY', 'الكمية المطلوبة يجب أن تكون أكبر من صفر', false);
      }
      if (requested < approved) {
        throw new Error('غير مسموح بتخفيض الكمية المصادق عليها للصنف (' + a.data[codeIdx] + '). المعتمد: ' + approved);
      }
    });
    updates.forEach(a => {
      if (!String(a.data[headers.indexOf('offer_id')] || '').trim()) {
        itemsSheet.getRange(a.row, qtyReqIdx + 1).setValue(Number(a.update.quantity));
      }
    });

    const deletes = actions.filter(a => a.update.action === 'delete').sort((a, b) => b.row - a.row);
    deletes.forEach(a => {
      itemsSheet.deleteRow(a.row);
    });

    _updateStatusInternal(orderId, 'customer_changed');
    const reservationUpdates = { reservation_expires_at: '' };
    if (String(order.reservation_status || '').toLowerCase() === 'released' ||
        _orderReservationExpired_(order)) {
      reservationUpdates.reservation_status = 'reserved';
      reservationUpdates.reserved_at = _now();
      reservationUpdates.reservation_released_at = '';
      reservationUpdates.reservation_released_by = '';
      reservationUpdates.reservation_release_reason = '';
    }
    _updateByField('Orders', 'order_id', orderId, reservationUpdates);

    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'CUSTOMER_UPDATE_ORDER',
      entity: 'Orders',
      entity_id: orderId,
      details: 'الزبون قام بتعديل الطلبية. بنود محدثة: ' + updates.length + ', بنود محذوفة: ' + deletes.length,
      created_at: _now(),
    });

    _sendNotificationToRoles(
      'admin,accountant',
      'تم تعديل الطلب',
      'قام العميل بتعديل الطلب #' + (order.order_number || orderId) + ' ويحتاج إلى مراجعة.',
      'order.customer_updated',
      orderId,
      { order_id: orderId, customer_id: order.customer_id, id_lock_held: true },
      false,
      true
    );

    return { success: true };
  } finally {
    lock.releaseLock();
  }
}

function _handleConfirmWarehousePrep(body, user) {
  _needRole(user, ['admin', 'manager', 'warehouse']);
  const orderId = body.orderId || body.order_id;
  const itemsUpdates = body.items;
  if (!orderId || !Array.isArray(itemsUpdates)) throw new Error('بيانات غير صالحة');

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw new Error('النظام مشغول، يرجى المحاولة لاحقاً');
  try {
    const orders = _all('Orders');
    const order = orders.find(o => String(o.order_id) === String(orderId));
    if (!order) throw new Error('الطلب غير موجود');
    _requireOrderOwnership(user, order);
    if (String(order.status || '').trim().toLowerCase() !== 'preparing') {
      throw new Error('يجب بدء تجهيز الطلب قبل تأكيد التعبئة');
    }

    const ss = _ss();
    const itemsSheet = ss.getSheetByName('Order_Items');
    const itemsData = itemsSheet.getDataRange().getValues();
    const itemHeaders = itemsData[0].map(String);
    const itemIdIdx = itemHeaders.indexOf('item_id');
    const orderIdIdx = itemHeaders.indexOf('order_id');
    const approvedIdx = itemHeaders.indexOf('quantity_approved');
    const requestedIdx = itemHeaders.indexOf('quantity_requested');
    const preparedIdx = itemHeaders.indexOf('quantity_prepared');
    const priceIdx = itemHeaders.indexOf('final_price');
    const snapshotIdx = itemHeaders.indexOf('display_price_snapshot');
    const statusIdx = itemHeaders.indexOf('status');
    const codeIdx = itemHeaders.indexOf('code');
    const packageNumbersIdx = itemHeaders.indexOf('warehouse_package_numbers');
    const packageTypeIdx = itemHeaders.indexOf('warehouse_package_type');
    const customPackageTypeIdx = itemHeaders.indexOf('warehouse_custom_package_type');
    const warehouseNoteIdx = itemHeaders.indexOf('warehouse_note');
    const totalPriceIdx = itemHeaders.indexOf('total_price');
    const requiredItemColumns = [
      itemIdIdx, orderIdIdx, approvedIdx, requestedIdx, preparedIdx, priceIdx,
      snapshotIdx, statusIdx, codeIdx, packageNumbersIdx, packageTypeIdx,
      customPackageTypeIdx, warehouseNoteIdx, totalPriceIdx
    ];
    if (requiredItemColumns.some(index => index < 0)) {
      throw new Error('أعمدة التعبئة غير مهيأة. شغّل setupSystem أولاً');
    }

    const orderItems = _all('Order_Items').filter(
      item => String(item.order_id) === String(orderId)
    );
    if (!orderItems.length) throw new Error('لا توجد بنود لتجهيزها في هذه الفاتورة');
    if (itemsUpdates.length !== orderItems.length) {
      throw new Error('يجب إرسال بيانات التعبئة لجميع بنود الفاتورة');
    }

    const updatesById = {};
    itemsUpdates.forEach(update => {
      const itemId = String(update.item_id || '');
      if (!itemId || updatesById[itemId]) throw new Error('بيانات بند التعبئة غير صالحة');
      updatesById[itemId] = update;
    });

    const stockDeltaByCode = {};
    const packageNumbersSet = {};
    const packageTypeByNumber = {};
    const validatedUpdates = orderItems.map(item => {
      const itemId = String(item.item_id || '');
      const update = updatesById[itemId];
      if (!update) throw new Error('بيانات التعبئة مفقودة لأحد بنود الفاتورة');

      const preparedQuantity = Number(update.quantity_prepared);
      if (!Number.isFinite(preparedQuantity) || preparedQuantity < 0) {
        throw new Error('الكمية المجهزة يجب أن تكون رقماً غير سالب');
      }
      const packageNumbers = String(update.warehouse_package_numbers || '').trim();
      const packageType = String(update.warehouse_package_type || '').trim();
      const customPackageType = String(update.warehouse_custom_package_type || '').trim();
      if (preparedQuantity > 0 &&
          !/^\d+(?:-\d+)?(?:,\s*\d+(?:-\d+)?)*$/.test(packageNumbers)) {
        throw new Error('أدخل أرقام الطرود بهذا الشكل: 1 أو 1-2 أو 1,2');
      }
      if (preparedQuantity > 0 && !['carton', 'bag', 'other'].includes(packageType)) {
        throw new Error('اختر نوع الطرد لكل بند مجهز');
      }
      if (preparedQuantity > 0 &&
          packageType === 'other' && !customPackageType) {
        throw new Error('اكتب نوع الطرد عند اختيار أخرى');
      }
      if (preparedQuantity > 0) {
        packageNumbers.split(',').forEach(part => {
          const range = part.trim().split('-').map(Number);
          const first = range[0];
          const last = range.length > 1 ? range[1] : first;
          if (!Number.isSafeInteger(first) || !Number.isSafeInteger(last) ||
              first < 1 || last < first || last - first > 1000) {
            throw new Error('رقم الطرد أو النطاق غير صالح');
          }
          for (let packageNumber = first; packageNumber <= last; packageNumber++) {
            const key = String(packageNumber);
            const packageTypeKey = packageType === 'other'
              ? packageType + ':' + customPackageType
              : packageType;
            const existingType = packageTypeByNumber[key];
            if (existingType && existingType !== packageTypeKey) {
              throw new Error('يجب أن يكون نوع الطرد موحداً لكل رقم طرد');
            }
            packageTypeByNumber[key] = packageTypeKey;
            packageNumbersSet[key] = true;
          }
        });
      }

      const isUnavailable = String(item.status || '').toLowerCase() === 'unavailable';
      if (isUnavailable && preparedQuantity > 0) {
        throw new Error('لا يمكن تجهيز كمية لبند غير متوفر: ' + item.code);
      }
      const oldQuantityValue = item.quantity_approved;
      const oldQuantity = oldQuantityValue !== undefined && oldQuantityValue !== ''
        ? Number(oldQuantityValue)
        : Number(item.quantity_requested || 0);
      const delta = isUnavailable
        ? 0
        : _baseQuantityOf_(preparedQuantity - oldQuantity, item.unit_factor);
      const code = String(item.code || '');
      if (delta !== 0) {
        stockDeltaByCode[code] = (stockDeltaByCode[code] || 0) + delta;
      }
      return {
        item: item,
        update: update,
        preparedQuantity: isUnavailable ? 0 : preparedQuantity,
        packageNumbers: packageNumbers,
        packageType: packageType,
        customPackageType: customPackageType,
        rowIndex: itemsData.findIndex((row, index) =>
          index > 0 && String(row[itemIdIdx]) === itemId &&
          String(row[orderIdIdx]) === String(orderId)
        )
      };
    });

    if (Object.keys(updatesById).length !== orderItems.length) {
      throw new Error('تحتوي بيانات التعبئة على بنود لا تتبع هذه الفاتورة');
    }
    if (validatedUpdates.some(update => update.rowIndex < 1)) {
      throw new Error('تعذر العثور على أحد بنود الفاتورة في التخزين');
    }

    const productsSheet = ss.getSheetByName('Products');
    _ensureProductVersionColumn_(productsSheet);
    const productData = productsSheet.getDataRange().getValues();
    const productHeaders = productData[0].map(String);
    const productCodeIdx = productHeaders.indexOf('code');
    const productQuantityIdx = productHeaders.indexOf('quantity');
    if (productCodeIdx < 0 || productQuantityIdx < 0) {
      throw new Error('تعذر تحديث المخزون: أعمدة المنتج غير موجودة');
    }
    const stockChanges = Object.keys(stockDeltaByCode).map(code => {
      const rowIndex = productData.findIndex((row, index) =>
        index > 0 && String(row[productCodeIdx]) === code
      );
      if (rowIndex < 0) throw new Error('الصنف غير موجود في المخزون: ' + code);
      const delta = stockDeltaByCode[code];
      const currentQuantity = Number(productData[rowIndex][productQuantityIdx] || 0);
      if (delta > currentQuantity) {
        throw new Error('المخزون غير كافٍ للكمية الإضافية للصنف: ' + code);
      }
      return { code: code, rowIndex: rowIndex, delta: delta };
    });

    let orderSubtotal = 0;
    validatedUpdates.forEach(update => {
      const row = update.rowIndex;
      const item = update.item;
      const quantity = update.preparedQuantity;
      const price = Number(item.final_price || item.display_price_snapshot || 0);
      const lineTotal = String(item.status || '').toLowerCase() === 'unavailable'
        ? 0
        : price * quantity;
      orderSubtotal += lineTotal;
      itemsSheet.getRange(row + 1, preparedIdx + 1).setValue(quantity);
      itemsSheet.getRange(row + 1, approvedIdx + 1).setValue(quantity);
      itemsSheet.getRange(row + 1, packageNumbersIdx + 1).setValue(update.packageNumbers);
      itemsSheet.getRange(row + 1, packageTypeIdx + 1).setValue(update.packageType);
      itemsSheet.getRange(row + 1, customPackageTypeIdx + 1).setValue(update.customPackageType);
      itemsSheet.getRange(row + 1, warehouseNoteIdx + 1)
        .setValue(String(update.update.warehouse_note || '').trim());
      itemsSheet.getRange(row + 1, totalPriceIdx + 1).setValue(lineTotal);
    });

    stockChanges.forEach(change => {
      const currentQuantity = Number(productData[change.rowIndex][productQuantityIdx] || 0);
      productsSheet.getRange(change.rowIndex + 1, productQuantityIdx + 1)
        .setValue(currentQuantity - change.delta);
      _bumpProductVersionRow_(productsSheet, change.rowIndex + 1, productHeaders.map(h => String(h).trim()), productData[change.rowIndex]);
      _add('Inventory_Movements', {
        movement_id: generateId('MOV', 1, true),
        code: change.code,
        type: change.delta > 0 ? 'sale' : 'correction',
        quantity: Math.abs(change.delta),
        delta: change.delta,
        note: 'تعديل كمية التجهيز للطلب: ' + orderId,
        created_by: user.user_id,
        created_at: _now(),
        reference_id: orderId,
        posting_id: order.posting_id || '',
        is_correction: change.delta > 0 ? 'false' : 'true'
      });
    });

    const packageTypeCounts = {};
    Object.keys(packageTypeByNumber).forEach(packageNumber => {
      const typeKey = packageTypeByNumber[packageNumber];
      packageTypeCounts[typeKey] = (packageTypeCounts[typeKey] || 0) + 1;
    });
    const packageTypes = Object.keys(packageTypeCounts).map(typeKey => {
      if (typeKey === 'carton') {
        return { type: 'carton', label: 'كرتونة', count: packageTypeCounts[typeKey] };
      }
      if (typeKey === 'bag') {
        return { type: 'bag', label: 'كيس', count: packageTypeCounts[typeKey] };
      }
      return {
        type: 'custom',
        label: typeKey.substring('other:'.length),
        count: packageTypeCounts[typeKey]
      };
    });
    const packageSummary = _shipmentPackageSummary_({
      package_count: Object.keys(packageNumbersSet).length,
      package_types: packageTypes
    });
    _add('Shipments', {
      shipment_id: generateId('SHP', 1, true),
      order_id: orderId,
      package_count: Object.keys(packageNumbersSet).length,
      carton_count: packageTypeCounts.carton || 0,
      bag_count: packageTypeCounts.bag || 0,
      package_types_json: JSON.stringify(packageTypes),
      status: 'prepared',
      shipping_date: _now(),
      warehouse_note: String(body.warehouse_note || '').trim(),
      note: String(body.warehouse_note || '').trim()
    });

    _updateByField('Orders', 'order_id', orderId, {
      status: 'prepared',
      subtotal: orderSubtotal,
      total: orderSubtotal,
      updated_at: _now()
    });
    const readyOrder = _all('Orders').find(o => String(o.order_id) === String(orderId));
    const preparedBody = 'تم تجهيز الطلب #' + (readyOrder ? (readyOrder.order_number || orderId) : orderId) +
      '؛ ' + packageSummary + '.';
    const preparedMetadata = {
      event_type: 'warehouse.prepared',
      order_id: orderId,
      customer_id: order.customer_id,
      id_lock_held: true
    };
    _sendNotificationToRoles(
      'accountant,admin',
      'تم تجهيز الطلب',
      preparedBody,
      'warehouse.prepared',
      orderId,
      preparedMetadata
    );
    const preparedCustomer = _all('Users').find(u => u.customer_id === order.customer_id);
    if (preparedCustomer) {
      _sendNotification(preparedCustomer.user_id, 'تم تجهيز طلبك', preparedBody, preparedMetadata);
    }
    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'CONFIRM_WAREHOUSE_PREP',
      entity: 'Orders',
      entity_id: orderId,
      details: 'تم اعتماد التعبئة واكتمال تجهيز الفاتورة.',
      created_at: _now()
    });

    return { success: true, status: 'prepared' };
  } finally {
    lock.releaseLock();
  }
}

function _updateStatusInternal(orderId, newStatus) {
  const ss = _ss();
  const sheet = ss.getSheetByName('Orders');
  const data = sheet.getDataRange().getValues();
  const headers = data[0];
  const idIdx = headers.indexOf('order_id');
  const statusIdx = headers.indexOf('status');

  for (let i = 1; i < data.length; i++) {
    if (data[i][idIdx] === orderId) {
      sheet.getRange(i + 1, statusIdx + 1).setValue(newStatus);
      sheet.getRange(i + 1, headers.indexOf('updated_at') + 1).setValue(_now());
      break;
    }
  }
}

function _reserveStock(orderId, userId) {
  const items = _all('Order_Items').filter(i => i.order_id === orderId);
  items.forEach(item => {
    const qty = _baseQuantityOf_(Number(item.quantity_approved || 0), item.unit_factor);
    if (qty > 0) {
      const success = _updateProductQuantity(item.code, -qty);
      if (success) {
        _add('Inventory_Movements', {
          movement_id: generateId('MOV'),
          code: item.code,
          type: 'adjustment',
          quantity: qty,
          delta: -qty,
          note: 'حجز للطلب ' + orderId,
          created_by: userId,
          created_at: _now(),
        });
      }
    }
  });
}

// ============================================================
// 9. العملاء (Customers)
// ============================================================
function _handleGetCustomers(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  // preserve inactive records for audit/history; hide only deleted records
  let customers = _all('Customers').filter(c =>
    String(c.status || '').toLowerCase() !== 'deleted'
  );
  const paginated = body.limit !== undefined;
  let nextOffset = null;
  if (paginated) {
    const limit = Number(body.limit);
    const offset = Number(body.offset || 0);
    if (!Number.isInteger(limit) || limit < 1 || limit > 100 ||
        !Number.isInteger(offset) || offset < 0) {
      throw _apiError('INVALID_PAGINATION', 'معلمات صفحات العملاء غير صالحة', false);
    }
    const query = String(body.query || '').trim().toLowerCase();
    const status = String(body.status || 'all').trim().toLowerCase();
    if (!['all', 'active', 'inactive'].includes(status)) {
      throw _apiError('INVALID_STATUS', 'حالة العميل غير صالحة', false);
    }
    customers = customers.filter(c => {
      const customerStatus = String(c.status || 'active').toLowerCase();
      return (status === 'all' || status === customerStatus) &&
        (!query || [c.full_name, c.company_name, c.phone].join(' ').toLowerCase().includes(query));
    }).sort((a, b) => String(a.customer_id).localeCompare(String(b.customer_id)));
    nextOffset = offset + limit < customers.length ? offset + limit : null;
    customers = customers.slice(offset, offset + limit);
  }
  const customerTypes = new Map();
  _all('Users').forEach(account => {
    if (_normalizeRole(account.role) !== 'customer') return;
    const id = String(account.customer_id || '');
    const type = String(account.customer_type || '').trim();
    if (!id || !type) return;
    if (!customerTypes.has(id)) customerTypes.set(id, new Set());
    customerTypes.get(id).add(type);
  });
  const accountData = _customerAccountIndex_();

  return {
    ...(paginated ? { next_offset: nextOffset } : {}),
    customers: customers.map(c => {
      try {
        return _customerListEntry_(c, accountData, customerTypes);
      } catch (error) {
        return _corruptCustomerListEntry_(c);
      }
    })
  };
}

function _customerListEntry_(c, accountData, customerTypes) {
  const account = _customerAccountSnapshot_(c, accountData);
  const creditLimit = Number(c.credit_limit_usd || 0);
  const creditStatus = _creditLimitStatus_(c, accountData, account);

  return {
    customer_id: c.customer_id,
    full_name: c.full_name,
    company_name: c.company_name,
    phone: c.phone,
    address: c.address,
    province: c.province,
    notes: c.notes,
    opening_usd: c.opening_usd,
    opening_syp: c.opening_syp,
    status: c.status,
    credit_limit_usd: Number.isFinite(creditLimit) ? creditLimit : 0,
    credit_limit_enabled: c.credit_limit_enabled === '' || c.credit_limit_enabled == null
      ? creditLimit > 0 : _isTrue_(c.credit_limit_enabled),
    credit_margin_percent: c.credit_margin_percent == null ? '' : c.credit_margin_percent,
    credit_limit_note: c.credit_limit_note || '',
    payment_term_days: Number(c.payment_term_days || 0),
    credit_exceeded: creditStatus.enabled && !creditStatus.allowed,
    credit_near_limit: creditStatus.enabled && !creditStatus.needs_financial_review &&
      creditStatus.current_balance >= creditStatus.limit * 0.8,
    credit_limit: creditStatus,
    login_customer_types: Array.from(customerTypes.get(String(c.customer_id)) || []),
    balance: account.balance,
    aging: account.aging,
    needs_financial_review: account.needs_financial_review,
  };
}

// يعزل سجل عميل معطوب حتى لا يُسقط قائمة العملاء كلها
function _corruptCustomerListEntry_(c) {
  return {
    customer_id: c.customer_id,
    full_name: c.full_name,
    company_name: c.company_name,
    phone: c.phone,
    status: c.status,
    opening_usd: c.opening_usd,
    opening_syp: c.opening_syp,
    credit_exceeded: false,
    credit_near_limit: false,
    credit_limit: null,
    login_customer_types: [],
    balance: null,
    aging: null,
    needs_financial_review: true,
    record_corrupt: true,
  };
}

function _handleSalesCustomerList(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'salesperson']);
  const query = String(body.query || '').trim().toLowerCase();
  const creditData = _creditLimitDataSnapshot_();
  return {
    customers: _all('Customers')
      .filter(customer =>
        !['deleted', 'inactive'].includes(String(customer.status || '').toLowerCase()) &&
        String(customer.customer_id || '') !== 'CUS-SHOP' &&
        (!query || [
          customer.customer_id,
          customer.full_name,
          customer.company_name,
          customer.phone,
        ].join(' ').toLowerCase().includes(query))
      )
      .map(customer => {
        const status = _creditLimitStatus_(customer, creditData);
        return {
          customer_id: String(customer.customer_id),
          full_name: String(customer.full_name || ''),
          company_name: String(customer.company_name || ''),
          phone: String(customer.phone || ''),
          credit_limit: status,
        };
      }),
  };
}

const SALES_CUSTOMER_DAILY_LIMIT_ = 30;

// مفتاح مطبّع للهاتف: أرقام فقط دون بادئة 00 أو 0 الأولى
function _customerPhoneKey_(value) {
  let digits = String(value || '').replace(/\D/g, '');
  if (digits.startsWith('00')) digits = digits.slice(2);
  if (digits.startsWith('0')) digits = digits.slice(1);
  return digits;
}

function _handleCreateSalesCustomer(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'salesperson']);
  const fullName = String(body.full_name || '').trim();
  const phone = String(body.phone || '').trim();
  if (fullName.length < 2 || fullName.length > 120 || phone.length > 32) {
    throw _apiError('INVALID_CUSTOMER', 'اسم الزبون مطلوب ورقم الهاتف غير صالح', false);
  }
  const requestId = String(body.client_request_id || '').trim();
  if (requestId.length < 12) {
    throw _apiError('INVALID_REQUEST_ID', 'مفتاح الطلب مطلوب لإنشاء الزبون', false);
  }
  const phoneKey = _customerPhoneKey_(phone);
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) {
    throw _apiError('BUSY', 'إدارة الزبائن مشغولة، حاول مجددًا', true);
  }
  try {
    const prior = _all('Customers').find(row =>
      String(row.creation_request_id || '') === requestId
    );
    if (prior) return { success: true, customer: prior, duplicate: true };
    if (phoneKey && _all('Customers').some(row =>
      String(row.status || '').toLowerCase() !== 'deleted' &&
      _customerPhoneKey_(row.phone) === phoneKey
    )) {
      throw _apiError('DUPLICATE_CUSTOMER_PHONE', 'رقم الهاتف مسجل لزبون آخر', false);
    }
    if (_normalizeRole(user.role) === 'salesperson') {
      const since = Date.now() - 24 * 60 * 60 * 1000;
      const createdToday = _all('Audit_Log').filter(row =>
        row.action === 'CREATE_SALES_CUSTOMER_RECORD' &&
        String(row.user_id) === String(user.user_id) &&
        new Date(row.created_at).getTime() >= since
      ).length;
      if (createdToday >= SALES_CUSTOMER_DAILY_LIMIT_) {
        throw _apiError('SALES_CUSTOMER_DAILY_LIMIT', 'تجاوزت الحد اليومي لإنشاء الزبائن', false);
      }
    }
    const customerId = generateId('CUS', 1, true);
    const customer = Object.assign({
      customer_id: customerId,
      full_name: fullName,
      company_name: String(body.company_name || '').trim(),
      phone: phone,
      address: '',
      province: '',
      notes: String(body.notes || '').trim(),
      opening_usd: 0,
      opening_syp: '',
      credit_limit_usd: 0,
      payment_term_days: 0,
      status: 'active',
      created_at: _now(),
      is_system_record: false,
      creation_request_id: requestId,
    }, _newCustomerCreditDefaults_());
    _add('Customers', customer);
    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'CREATE_SALES_CUSTOMER_RECORD',
      entity: 'Customers',
      entity_id: customerId,
      details: JSON.stringify({
        full_name: fullName,
        phone: phone,
        role: _normalizeRole(user.role),
      }),
      created_at: _now(),
    });
    return { success: true, customer: customer };
  } finally {
    lock.releaseLock();
  }
}

function _handleCreateCustomer(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) throw _apiError('BUSY', 'إدارة الحسابات مشغولة، حاول مجددًا', true);
  let customerId = '';
  let customerAdded = false;
  let userId = '';
  let userAdded = false;
  try {
    const username = _assertUniqueUsername_(body.username);
    const fullName = String(body.full_name || '').trim();
    const customerType = String(body.customer_type || '').trim();
    if (!fullName) throw _apiError('INVALID_USER', 'اسم الزبون مطلوب', false);
    if (!_CUSTOMER_TYPES_.includes(customerType)) {
      throw _apiError('CUSTOMER_TYPE_REQUIRED', 'نوع الزبون مطلوب', false);
    }
    customerId = generateId('CUS', 1, true);
    userId = generateId('USR', 1, true);
    const temporaryPassword = _generateTemporaryPassword_();
    const salt = Utilities.getUuid();
    const now = _now();
    const opening = _openingBalanceUsdOnly_({
      opening_usd: body.opening_usd || 0,
      opening_syp: body.opening_syp || 0,
    });
    _add('Customers', Object.assign({
      customer_id: customerId,
      full_name: fullName,
      company_name: body.company_name || '',
      phone: body.phone || '',
      address: body.address || '',
      province: body.province || '',
      notes: body.notes || '',
      opening_usd: opening.opening_usd,
      opening_syp: opening.opening_syp,
      credit_limit_usd: 0,
      payment_term_days: 0,
      status: 'active',
      is_system_record: false,
      created_at: now
    }, _newCustomerCreditDefaults_()));
    customerAdded = true;
    const newUser = {
      user_id: userId,
      username: username,
      password_hash: _passwordHash_(temporaryPassword, salt),
      salt: salt,
      full_name: fullName,
      phone: body.phone || '',
      role: 'customer',
      customer_id: customerId,
      status: 'active',
      must_change_password: true,
      created_at: now,
      city: body.province || '',
      address: body.address || '',
      email: body.email || '',
      customer_type: customerType,
      internal_notes: '',
      updated_at: now,
      updated_by: user.user_id,
    };
    _add('Users', newUser);
    userAdded = true;
    _managedUserAudit_(user, 'CREATE_USER', userId, null, _managedUserSnapshot_(newUser), 'إنشاء حساب زبون');
    return {
      success: true,
      customer_id: customerId,
      temporary_password: temporaryPassword,
      message: 'تم إنشاء حساب الزبون',
    };
  } catch (error) {
    if (userAdded) _deleteRowsByField_('Users', 'user_id', userId);
    if (customerAdded) _deleteRowsByField_('Customers', 'customer_id', customerId);
    throw error;
  } finally {
    lock.releaseLock();
  }
}

const CUSTOMER_OPENING_MAX_ABS_ = 1000000000000;

function _parseOpeningBalance_(raw, currency) {
  const number = raw === '' || raw == null || typeof raw === 'boolean' ? NaN : Number(raw);
  if (!Number.isFinite(number) || Math.abs(number) > CUSTOMER_OPENING_MAX_ABS_) {
    throw _apiError('INVALID_OPENING_BALANCE', 'الرصيد الافتتاحي يجب أن يكون رقمًا صالحًا ضمن الحد المسموح', false);
  }
  return _roundSalesAmount_(number, currency);
}

function _openingBalanceUsdOnly_(opening) {
  const usd = _parseOpeningBalance_(opening.opening_usd, 'USD');
  const syp = _parseOpeningBalance_(opening.opening_syp, 'SYP');
  if (syp === 0) return { opening_usd: usd, opening_syp: 0 };
  const rate = _currencySettings_().exchange_rate;
  const sypInUsd = _roundSalesAmount_(_currencyConvert_(syp, 'SYP', 'USD', rate), 'USD');
  return { opening_usd: _roundSalesAmount_(usd + sypInUsd, 'USD'), opening_syp: 0 };
}

function _customerOpeningChangeFromBody_(body, customer) {
  if (body.opening_usd === undefined && body.opening_syp === undefined) return null;
  const before = {
    opening_usd: _parseOpeningBalance_(customer.opening_usd || 0, 'USD'),
    opening_syp: _parseOpeningBalance_(customer.opening_syp || 0, 'SYP'),
  };
  const after = _openingBalanceUsdOnly_({
    opening_usd: body.opening_usd === undefined ? before.opening_usd : body.opening_usd,
    opening_syp: body.opening_syp === undefined ? before.opening_syp : body.opening_syp,
  });
  const changed = Math.abs(after.opening_usd - before.opening_usd) > 0.005 ||
    Math.abs(after.opening_syp - before.opening_syp) > 0.005;
  return { before, after, changed };
}

function _auditCustomerOpening_(user, action, customerId, details) {
  _add('Audit_Log', {
    log_id: generateId('AUD', 1, true),
    user_id: user.user_id,
    action: action,
    entity: 'Customers',
    entity_id: String(customerId),
    details: JSON.stringify(details),
    created_at: _now(),
  });
}

function _createCustomerOpeningRequest_(customer, change, reason, user) {
  _ensureFeatureSheets_();
  _requireColumns_('Customer_Opening_Requests', H.Customer_Opening_Requests);
  const requestId = generateId('COR', 1, true);
  _add('Customer_Opening_Requests', {
    request_id: requestId,
    customer_id: String(customer.customer_id),
    requested_by: user.user_id,
    requested_at: _now(),
    reason: _sheetLiteralText_(reason),
    opening_usd_before: change.before.opening_usd,
    opening_syp_before: change.before.opening_syp,
    opening_usd_after: change.after.opening_usd,
    opening_syp_after: change.after.opening_syp,
    status: 'pending',
    decided_by: '',
    decided_at: '',
    decision_reason: '',
  });
  try {
    _auditCustomerOpening_(user, 'REQUEST_CUSTOMER_OPENING_BALANCE', customer.customer_id, {
      request_id: requestId, reason: reason, before: change.before, after: change.after,
    });
  } catch (error) {
    try {
      _updateByField('Customer_Opening_Requests', 'request_id', requestId,
        { status: 'cancelled', decision_reason: 'audit failed' });
    } catch (rollbackError) {
      Logger.log('Opening request cancel failed for ' + requestId + ': ' + rollbackError);
    }
    throw _apiError('OPENING_AUDIT_FAILED', 'تعذر تسجيل طلب تعديل الرصيد الافتتاحي؛ حاول مجددًا', true);
  }
  return requestId;
}

function _handleListCustomerOpeningRequests(user) {
  _needRole(user, ['admin', 'manager']);
  _ensureFeatureSheets_();
  _requireColumns_('Customer_Opening_Requests', H.Customer_Opening_Requests);
  return {
    requests: _all('Customer_Opening_Requests').filter(row => String(row.status) === 'pending'),
  };
}

function _handleDecideCustomerOpeningRequest(body, user) {
  _needRole(user, ['admin', 'manager']);
  _ensureFeatureSheets_();
  _requireColumns_('Customer_Opening_Requests', H.Customer_Opening_Requests);
  const requestId = String(body.request_id || '').trim();
  const decision = String(body.decision || '').trim();
  if (!requestId || !['approve', 'reject'].includes(decision)) {
    throw _apiError('INVALID_OPENING_REQUEST', 'طلب الرصيد الافتتاحي أو القرار غير صالح', false);
  }
  const decisionReason = _sheetLiteralText_(String(body.decision_reason || '').trim());

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw _apiError('BUSY', 'النظام مشغول، يرجى المحاولة مجددًا', true);
  try {
    const request = _all('Customer_Opening_Requests')
      .find(row => String(row.request_id) === requestId);
    if (!request) throw _apiError('OPENING_REQUEST_NOT_FOUND', 'طلب الرصيد الافتتاحي غير موجود', false);
    if (String(request.status) !== 'pending') {
      throw _apiError('OPENING_REQUEST_NOT_PENDING', 'تمت معالجة هذا الطلب سابقًا', false);
    }
    const decidedAt = _now();
    if (decision === 'reject') {
      _updateByField('Customer_Opening_Requests', 'request_id', requestId, {
        status: 'rejected', decided_by: user.user_id, decided_at: decidedAt, decision_reason: decisionReason,
      });
      return { request_id: requestId, status: 'rejected' };
    }

    if (String(request.requested_by) === String(user.user_id)) {
      throw _apiError('SELF_APPROVAL_FORBIDDEN', 'لا يمكن اعتماد طلب قدمته بنفسك', false);
    }
    const customerId = String(request.customer_id);
    const customer = _all('Customers').find(row => String(row.customer_id) === customerId);
    if (!customer) throw _apiError('CUSTOMER_NOT_FOUND', 'العميل غير موجود', false);
    const current = {
      opening_usd: _parseOpeningBalance_(customer.opening_usd || 0, 'USD'),
      opening_syp: _parseOpeningBalance_(customer.opening_syp || 0, 'SYP'),
    };
    const expectedUsd = Number(request.opening_usd_before);
    const expectedSyp = Number(request.opening_syp_before);
    if (Math.abs(current.opening_usd - expectedUsd) > 0.005 ||
        Math.abs(current.opening_syp - expectedSyp) > 0.005) {
      throw _apiError('OPENING_REQUEST_STALE',
        'تغير الرصيد الافتتاحي منذ تقديم الطلب؛ ارفض الطلب وأعد تقديمه', false);
    }
    const after = {
      opening_usd: _parseOpeningBalance_(request.opening_usd_after, 'USD'),
      opening_syp: _parseOpeningBalance_(request.opening_syp_after, 'SYP'),
    };
    const previous = {
      opening_usd: customer.opening_usd == null ? '' : customer.opening_usd,
      opening_syp: customer.opening_syp == null ? '' : customer.opening_syp,
    };

    _updateByField('Customers', 'customer_id', customerId, after);
    try {
      _auditCustomerOpening_(user, 'APPROVE_CUSTOMER_OPENING_BALANCE', customerId, {
        request_id: requestId,
        requested_by: request.requested_by,
        reason: request.reason,
        before: current,
        after: after,
      });
    } catch (error) {
      try {
        if (!_updateByField('Customers', 'customer_id', customerId, previous)) {
          throw new Error('customer row missing');
        }
      } catch (rollbackError) {
        Logger.log('Opening approval rollback failed for ' + customerId + ': ' + rollbackError);
        throw _apiError('OPENING_BALANCE_REVIEW_REQUIRED',
          'تعذر التراجع عن اعتماد الرصيد الافتتاحي؛ يلزم مراجعة حساب الزبون', false);
      }
      throw _apiError('OPENING_AUDIT_FAILED', 'تعذر تسجيل اعتماد الرصيد الافتتاحي؛ لم يُطبَّق التعديل', true);
    }
    _updateByField('Customer_Opening_Requests', 'request_id', requestId, {
      status: 'approved', decided_by: user.user_id, decided_at: decidedAt, decision_reason: decisionReason,
    });
    return { request_id: requestId, status: 'approved', customer_id: customerId, ...after };
  } finally {
    lock.releaseLock();
  }
}

function _handleUpdateCustomer(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const customerId = body.customer_id;
  if (!customerId) throw new Error('معرف العميل مطلوب');

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw _apiError('BUSY', 'النظام مشغول، يرجى المحاولة مجددًا', true);
  try {
  const customers = _all('Customers');
  const customer = customers.find(c => String(c.customer_id) === String(customerId));
  if (!customer) throw new Error('العميل غير موجود');
  if (String(customer.customer_id) === 'CUS-SHOP' ||
      _isTrue_(customer.is_system_record)) {
    throw _apiError('SYSTEM_CUSTOMER_READ_ONLY', 'سجل زبائن محل داخلي ولا يمكن تعديله', false);
  }
  // التحقق من اسم المستخدم قبل أي كتابة حتى لا يبقى تعديل نصف مطبّق
  const linkedUser = body.username
    ? _all('Users').find(u => String(u.customer_id) === String(customerId))
    : null;
  const newUsername = linkedUser ? _assertUniqueUsername_(body.username, linkedUser.user_id) : '';

  const updates = {};
  if (body.full_name !== undefined) updates.full_name = body.full_name;
  if (body.company_name !== undefined) updates.company_name = body.company_name;
  if (body.phone !== undefined) updates.phone = body.phone;
  if (body.address !== undefined) updates.address = body.address;
  if (body.province !== undefined) updates.province = body.province;
  if (body.notes !== undefined) updates.notes = body.notes;
  if (body.credit_limit_usd !== undefined) {
    _requireColumns_('Customers', ['credit_limit_usd']);
    const creditLimit = Number(body.credit_limit_usd || 0);
    if (!Number.isFinite(creditLimit) || creditLimit < 0) {
      throw _apiError('INVALID_CREDIT_LIMIT', 'حد الائتمان يجب أن يكون رقمًا غير سالب بالدولار', false);
    }
    updates.credit_limit_usd = _roundSalesAmount_(creditLimit, 'USD');
  }
  if (body.credit_limit_enabled !== undefined) {
    _requireColumns_('Customers', ['credit_limit_enabled']);
    if (typeof body.credit_limit_enabled !== 'boolean') {
      throw _apiError('INVALID_CREDIT_LIMIT', 'حالة حد السحب غير صالحة', false);
    }
    updates.credit_limit_enabled = body.credit_limit_enabled;
  }
  if (body.credit_margin_percent !== undefined) {
    _requireColumns_('Customers', ['credit_margin_percent']);
    const raw = body.credit_margin_percent;
    const margin = raw === '' || raw == null ? '' : Number(raw);
    if (margin !== '' && (!Number.isFinite(margin) || margin < 0 || margin > 100)) {
      throw _apiError('INVALID_CREDIT_MARGIN', 'هامش حد السحب يجب أن يكون بين 0 و100 بالمئة', false);
    }
    updates.credit_margin_percent = margin;
  }
  if (body.credit_limit_note !== undefined) {
    _requireColumns_('Customers', ['credit_limit_note']);
    updates.credit_limit_note = _sheetLiteralText_(String(body.credit_limit_note || '').trim());
  }
  if (body.payment_term_days !== undefined) {
    _requireColumns_('Customers', ['payment_term_days']);
    const paymentTermDays = Number(body.payment_term_days || 0);
    if (!Number.isInteger(paymentTermDays) || paymentTermDays < 0 || paymentTermDays > 3650) {
      throw _apiError('INVALID_PAYMENT_TERM', 'مدة السداد يجب أن تكون عدد أيام صحيحًا بين 0 و3650', false);
    }
    updates.payment_term_days = paymentTermDays;
  }
  if (body.status !== undefined) updates.status = body.status;
  if (body.display_currency !== undefined) {
    _ensureCurrencySchema_();
    _requireColumns_('Customers', ['display_currency']);
    const displayCurrency = String(body.display_currency || '').trim().toUpperCase();
    if (!['', 'SYP', 'USD'].includes(displayCurrency)) {
      throw _apiError('INVALID_CUSTOMER_CURRENCY', 'عملة عرض الزبون غير صالحة', false);
    }
    updates.display_currency = displayCurrency;
  }
  const openingDirect = ['admin', 'manager'].includes(_normalizeRole(user.role));
  const openingReason = String(body.opening_reason || '').trim();
  let openingRequestId = '';
  if (openingChange && openingChange.changed) {
    if (openingReason.length < 3) {
      throw _apiError('OPENING_REASON_REQUIRED', 'سبب تعديل الرصيد الافتتاحي مطلوب (3 أحرف على الأقل)', false);
    }
    if (openingDirect) {
      Object.assign(updates, openingChange.after);
    } else {
      openingRequestId = _createCustomerOpeningRequest_(customer, openingChange, openingReason, user);
    }
  }

  const updated = _updateByField('Customers', 'customer_id', customerId, updates);

  if (!updated) throw new Error('فشل تحديث بيانات العميل');
  const termFields = ['credit_limit_usd', 'credit_limit_enabled', 'credit_margin_percent',
    'credit_limit_note', 'payment_term_days'];
  const changedTerms = termFields.filter(field => updates[field] !== undefined);
  if (changedTerms.length) {
    try {
      _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'UPDATE_CUSTOMER_CREDIT_TERMS',
      entity: 'Customers',
      entity_id: customerId,
      details: JSON.stringify(changedTerms.reduce((result, field) => {
        result[field] = { before: customer[field] == null ? '' : customer[field], after: updates[field] };
        return result;
      }, {})),
      created_at: _now(),
      });
    } catch (error) {
      const previous = Object.keys(updates).reduce((result, field) => {
        result[field] = customer[field] == null ? '' : customer[field];
        return result;
      }, {});
      try {
        if (!_updateByField('Customers', 'customer_id', customerId, previous)) {
          throw new Error('customer row missing');
        }
      } catch (rollbackError) {
        Logger.log('Customer credit update rollback failed: ' + rollbackError);
        throw _apiError('CREDIT_TERMS_REVIEW_REQUIRED',
          'تعذر التراجع عن تعديل شروط الائتمان؛ يلزم مراجعة حساب الزبون', false);
      }
      throw error;
    }
  }

  if (openingChange && openingChange.changed && openingDirect) {
    try {
      _auditCustomerOpening_(user, 'UPDATE_CUSTOMER_OPENING_BALANCE', customerId, {
        reason: openingReason, before: openingChange.before, after: openingChange.after,
      });
    } catch (error) {
      const previous = Object.keys(updates).reduce((result, field) => {
        result[field] = customer[field] == null ? '' : customer[field];
        return result;
      }, {});
      try {
        if (!_updateByField('Customers', 'customer_id', customerId, previous)) {
          throw new Error('customer row missing');
        }
      } catch (rollbackError) {
        Logger.log('Customer opening rollback failed: ' + rollbackError);
        throw _apiError('OPENING_BALANCE_REVIEW_REQUIRED',
          'تعذر التراجع عن تعديل الرصيد الافتتاحي؛ يلزم مراجعة حساب الزبون', false);
      }
      throw error;
    }
  }

  // اسم المستخدم مُتحقَّق منه مسبقًا؛ تغييره يلغي جلسات الحساب المرتبط
  if (newUsername && linkedUser) {
    const usernameChanged = newUsername !== String(linkedUser.username || '').trim().toLowerCase();
    _updateByField('Users', 'user_id', linkedUser.user_id, {
      username: newUsername,
      full_name: body.full_name || linkedUser.full_name,
      phone: body.phone || linkedUser.phone
    });
    if (usernameChanged) _removeSessionsForUser_(linkedUser.user_id);
  }


  return {
    success: true,
    message: openingRequestId
      ? 'تم حفظ بيانات العميل، وطلب تعديل الرصيد الافتتاحي بانتظار اعتماد المدير'
      : 'تم تحديث بيانات العميل بنجاح',
    opening_change_pending: !!openingRequestId,
    opening_request_id: openingRequestId,
  };
  } finally {
    lock.releaseLock();
  }
}

// ============================================================
// 10. الدفعات والصناديق (Payments & Boxes)
// ============================================================
function _handleGetPayments(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  let payments = _all('Payments');
  if (body.customer_id) {
    payments = payments.filter(p => p.customer_id === body.customer_id);
  }
  if (body.box_type) {
    payments = payments.filter(p => p.box_type === body.box_type);
  }
  if (body.currency) {
    payments = payments.filter(p => p.currency === body.currency);
  }

  const customers = _all('Customers');
  payments = payments.map(p => {
    const customer = customers.find(c => c.customer_id === p.customer_id);
    return {
      ...p,
      customer_name: customer ? customer.full_name : 'غير معروف',
    };
  });

  payments.sort((a, b) => {
    const dateA = new Date(a.created_at || a.payment_date || 0);
    const dateB = new Date(b.created_at || b.payment_date || 0);
    return dateB - dateA;
  });

  return { payments: payments };
}

// ============================================================
// 10b. سندات القبض والدفع الموحّدة (Vouchers ledger over Payments)
// دفتر موحّد للقراءة فوق ورقة Payments: لا يُعدَّل ولا يُحذف شيء هنا.
// ============================================================
const VOUCHER_PAGE_SIZE_DEFAULT_ = 30;
const VOUCHER_PAGE_SIZE_MAX_ = 100;
const VOUCHER_CACHE_TTL_ = 30;
const VOUCHER_CACHE_MAX_CHARS_ = 90000;
const PAYMENTS_REV_KEY_ = 'payments_rev';
const VOUCHER_KINDS_ = ['all', 'receipt', 'voucher', 'legacy', 'reversal'];
const VOUCHER_DIRECTIONS_ = ['all', 'in', 'out'];
const VOUCHER_STATUSES_ = ['all', 'active', 'reversed', 'reversal'];

// يُستدعى بعد كل كتابة/حذف على Payments لإبطال كاش السندات.
function _bumpPaymentsRevision_() {
  try {
    CacheService.getScriptCache().put(PAYMENTS_REV_KEY_, Utilities.getUuid(), 21600);
  } catch (e) {
    // الكاش اختياري: فشله لا يُفسد الكتابة الأصلية
  }
}

function _paymentsRevision_() {
  try {
    return CacheService.getScriptCache().get(PAYMENTS_REV_KEY_) || '0';
  } catch (e) {
    return '0';
  }
}

function _voucherKind_(p) {
  // reversal_of يُفحص أولاً لأن سطر العكس ينسخ receipt_id/payment_voucher_id من الأصل
  if (String(p.reversal_of || '').trim()) return 'reversal';
  if (String(p.receipt_id || '').trim()) return 'receipt';
  if (String(p.payment_voucher_id || '').trim()) return 'voucher';
  return 'legacy';
}

function _voucherDirection_(p) {
  return String(p.action_type || '').trim().toLowerCase() === 'pay' ? 'out' : 'in';
}

function _voucherTimeMs_(v) {
  if (v instanceof Date) return isNaN(v.getTime()) ? 0 : v.getTime();
  const ms = Date.parse(String(v || ''));
  return Number.isNaN(ms) ? 0 : ms;
}

function _voucherDateKey_(p) {
  const pd = p.payment_date;
  if (pd instanceof Date && !isNaN(pd.getTime())) {
    return Utilities.formatDate(pd, AUDIT_TZ_, 'yyyy-MM-dd');
  }
  const s = String(pd || '').trim();
  if (/^\d{4}-\d{2}-\d{2}/.test(s)) return s.slice(0, 10);
  const ms = _voucherTimeMs_(p.created_at);
  return ms ? Utilities.formatDate(new Date(ms), AUDIT_TZ_, 'yyyy-MM-dd') : '';
}

// تطبيع للبحث: حروف صغيرة، إزالة التشكيل والتطويل، توحيد الألف والياء والتاء المربوطة
function _voucherNormalizeText_(v) {
  return String(v == null ? '' : v)
    .toLowerCase()
    .replace(/[\u064B-\u065F\u0670\u0640]/g, '')
    .replace(/[\u0622\u0623\u0625]/g, '\u0627')
    .replace(/\u0649/g, '\u064A')
    .replace(/\u0629/g, '\u0647')
    .replace(/\s+/g, ' ')
    .trim();
}

function _voucherRows_() {
  const payments = _all('Payments');
  const customers = _all('Customers');
  const nameById = {};
  const phoneById = {};
  customers.forEach(c => {
    nameById[String(c.customer_id)] = c.full_name;
    phoneById[String(c.customer_id)] = String(c.phone || '');
  });

  const reversedBy = {};
  payments.forEach(p => {
    const orig = String(p.reversal_of || '').trim();
    if (orig) reversedBy[orig] = String(p.payment_id || '');
  });

  return payments.map(p => {
    const id = String(p.payment_id || '');
    const kind = _voucherKind_(p);
    const reversed = reversedBy[id] || '';
    const status = kind === 'reversal' ? 'reversal' : (reversed ? 'reversed' : 'active');
    const customerId = String(p.customer_id || '');
    const equivalent = _paymentEquivalentUsd_(p);
    return {
      payment_id: id,
      kind: kind,
      direction: _voucherDirection_(p),
      status: status,
      is_active: status === 'active',
      reversed_by: reversed,
      reversal_of: String(p.reversal_of || ''),
      receipt_id: String(p.receipt_id || ''),
      payment_voucher_id: String(p.payment_voucher_id || ''),
      customer_id: customerId,
      customer_name: nameById[customerId] || '',
      customer_phone: phoneById[customerId] || '',
      payee: String(p.payee || ''),
      amount: Math.abs(Number(p.amount) || 0),
      currency: String(p.currency || '').toUpperCase(),
      method: String(p.method || p.payment_method || ''),
      payment_method: String(p.payment_method || ''),
      box_type: String(p.box_type || ''),
      order_id: String(p.order_id || ''),
      payment_date: _voucherDateKey_(p),
      created_at: p.created_at instanceof Date ? p.created_at.toISOString() : String(p.created_at || ''),
      created_by: String(p.created_by || ''),
      note: String(p.note || ''),
      reference: String(p.reference || ''),
      exchange_rate: Number(p.exchange_rate) || 0,
      equivalent_usd: equivalent === null ? null : Math.abs(equivalent),
      sort_ms: _voucherTimeMs_(p.created_at) || _voucherTimeMs_(p.payment_date),
    };
  });
}

function _voucherParseFilters_(body) {
  const kind = String(body.kind || 'all').trim().toLowerCase();
  const direction = String(body.direction || 'all').trim().toLowerCase();
  const status = String(body.status || 'all').trim().toLowerCase();
  if (VOUCHER_KINDS_.indexOf(kind) < 0) {
    throw _apiError('INVALID_REQUEST', 'نوع السند غير صالح', false);
  }
  if (VOUCHER_DIRECTIONS_.indexOf(direction) < 0) {
    throw _apiError('INVALID_REQUEST', 'اتجاه السند غير صالح', false);
  }
  if (VOUCHER_STATUSES_.indexOf(status) < 0) {
    throw _apiError('INVALID_REQUEST', 'حالة السند غير صالحة', false);
  }
  const dateFrom = String(body.date_from || '').trim();
  const dateTo = String(body.date_to || '').trim();
  const dateRe = /^\d{4}-\d{2}-\d{2}$/;
  if ((dateFrom && !dateRe.test(dateFrom)) || (dateTo && !dateRe.test(dateTo))) {
    throw _apiError('INVALID_REQUEST', 'صيغة التاريخ يجب أن تكون YYYY-MM-DD', false);
  }
  return {
    kind: kind,
    direction: direction,
    status: status,
    method: String(body.method || '').trim().toLowerCase(),
    currency: String(body.currency || '').trim().toUpperCase(),
    customer_id: String(body.customer_id || '').trim(),
    date_from: dateFrom,
    date_to: dateTo,
    search: _voucherNormalizeText_(body.search || ''),
  };
}

function _voucherMatches_(row, f) {
  if (f.kind !== 'all' && row.kind !== f.kind) return false;
  if (f.direction !== 'all' && row.direction !== f.direction) return false;
  if (f.status !== 'all' && row.status !== f.status) return false;
  if (f.method) {
    const m = row.method.toLowerCase();
    const pm = row.payment_method.toLowerCase();
    if (m !== f.method && pm !== f.method) return false;
  }
  if (f.currency && row.currency !== f.currency) return false;
  if (f.customer_id && row.customer_id !== f.customer_id) return false;
  if (f.date_from && row.payment_date < f.date_from) return false;
  if (f.date_to && row.payment_date > f.date_to) return false;
  if (f.search) {
    const hay = _voucherNormalizeText_([
      row.payment_id, row.receipt_id, row.payment_voucher_id, row.order_id,
      row.customer_name, row.customer_phone, row.payee, row.note, row.reference, row.amount,
      row.currency, row.method, row.payment_method, row.box_type,
      _voucherBoxLabel_(row.box_type), _voucherMethodLabel_(row.payment_method || row.method),
      row.payment_date,
    ].join(' | '));
    if (hay.indexOf(f.search) < 0) return false;
  }
  return true;
}

function _voucherBoxLabel_(boxType) {
  if (boxType === 'sham_cash') return 'شام كاش';
  if (boxType === 'cash_box') return 'نقدي صندوق';
  return '';
}

function _voucherMethodLabel_(method) {
  const labels = {
    cash_usd: 'نقدي دولار',
    cash_syp: 'نقدي سوري',
    sham_cash_usd: 'شام كاش دولار',
    sham_cash_syp: 'شام كاش سوري',
  };
  return labels[String(method || '').toLowerCase()] || '';
}

// الإجماليات تحسب السندات النشطة فقط: السند الملغى وسطر عكسه يلغيان أثر بعضهما
function _voucherSummary_(rows) {
  const r2 = v => Math.round(Number(v) * 100) / 100;
  const out = {
    count: 0,
    in_usd: 0,
    out_usd: 0,
    net_usd: 0,
    unconverted_count: 0,
    by_currency: {},
    by_method: {},
  };
  rows.forEach(r => {
    if (!r.is_active) return;
    out.count += 1;
    const isOut = r.direction === 'out';
    const cur = r.currency || 'UNKNOWN';
    if (!out.by_currency[cur]) out.by_currency[cur] = { in: 0, out: 0, net: 0 };
    const bc = out.by_currency[cur];
    if (isOut) bc.out += r.amount; else bc.in += r.amount;

    const methodKey = r.method || 'unknown';
    if (!out.by_method[methodKey]) out.by_method[methodKey] = { count: 0, in_usd: 0, out_usd: 0 };
    const bm = out.by_method[methodKey];
    bm.count += 1;

    if (r.equivalent_usd === null) {
      out.unconverted_count += 1;
    } else {
      if (isOut) {
        out.out_usd += r.equivalent_usd;
        bm.out_usd += r.equivalent_usd;
      } else {
        out.in_usd += r.equivalent_usd;
        bm.in_usd += r.equivalent_usd;
      }
    }
  });
  Object.keys(out.by_currency).forEach(cur => {
    const bc = out.by_currency[cur];
    bc.net = r2(bc.in - bc.out);
    bc.in = r2(bc.in);
    bc.out = r2(bc.out);
  });
  Object.keys(out.by_method).forEach(m => {
    const bm = out.by_method[m];
    bm.in_usd = r2(bm.in_usd);
    bm.out_usd = r2(bm.out_usd);
  });
  out.in_usd = r2(out.in_usd);
  out.out_usd = r2(out.out_usd);
  out.net_usd = r2(out.in_usd - out.out_usd);
  return out;
}

function _voucherCacheKey_(prefix, filters, extra) {
  return prefix + _digest(JSON.stringify({ rev: _paymentsRevision_(), f: filters, x: extra }));
}

function _voucherCacheGet_(key) {
  try {
    const hit = CacheService.getScriptCache().get(key);
    return hit ? JSON.parse(hit) : null;
  } catch (e) {
    return null;
  }
}

function _voucherCachePut_(key, result) {
  try {
    const json = JSON.stringify(result);
    if (json.length < VOUCHER_CACHE_MAX_CHARS_) {
      CacheService.getScriptCache().put(key, json, VOUCHER_CACHE_TTL_);
    }
  } catch (e) {
    // الكاش اختياري
  }
}

function _handleGetVouchers(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const page = Math.max(1, Math.floor(Number(body.page) || 1));
  const pageSize = Math.min(
    VOUCHER_PAGE_SIZE_MAX_,
    Math.max(1, Math.floor(Number(body.page_size) || VOUCHER_PAGE_SIZE_DEFAULT_))
  );
  const filters = _voucherParseFilters_(body);
  const cacheKey = _voucherCacheKey_('vouchers_', filters, { p: page, s: pageSize });
  const cached = _voucherCacheGet_(cacheKey);
  if (cached) return cached;

  const matched = _voucherRows_()
    .filter(row => _voucherMatches_(row, filters))
    .sort((a, b) => b.sort_ms - a.sort_ms || (b.payment_id > a.payment_id ? 1 : b.payment_id < a.payment_id ? -1 : 0));
  const start = (page - 1) * pageSize;
  const result = {
    vouchers: matched.slice(start, start + pageSize).map(row => {
      const out = Object.assign({}, row);
      delete out.sort_ms;
      return out;
    }),
    page: page,
    page_size: pageSize,
    total: matched.length,
    has_more: start + pageSize < matched.length,
    summary: _voucherSummary_(matched),
  };
  _voucherCachePut_(cacheKey, result);
  return result;
}

function _handleGetVoucherById(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const paymentId = String(body.payment_id || '').trim();
  if (!paymentId) {
    throw _apiError('INVALID_PAYMENT_ID', 'رقم السند مطلوب', false);
  }
  const row = _voucherRows_().find(item => item.payment_id === paymentId);
  return { voucher: row || null };
}

function _handleGetVoucherSummary(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const filters = _voucherParseFilters_(body);
  const cacheKey = _voucherCacheKey_('voucher_summary_', filters, {});
  const cached = _voucherCacheGet_(cacheKey);
  if (cached) return cached;

  const matched = _voucherRows_().filter(row => _voucherMatches_(row, filters));
  const result = {
    summary: _voucherSummary_(matched),
    total: matched.length,
  };
  _voucherCachePut_(cacheKey, result);
  return result;
}

function _requireClientRequestId_(value) {
  const requestId = String(value || '').trim();
  if (!/^[A-Za-z0-9_-]{12,100}$/.test(requestId)) {
    throw _apiError(
      'INVALID_CLIENT_REQUEST_ID',
      'معرف العملية مطلوب (12 إلى 100 حرف: أحرف لاتينية وأرقام و-_ فقط)',
      false
    );
  }
  return requestId;
}

function _handleRecordPayment(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const actionType = String(body.action_type || 'receive');
  if (actionType === 'pay') {
    throw _apiError(
      'PAYMENT_VOUCHER_REQUIRED',
      'صرف المال يتم عبر سند الدفع مع اسم المستفيد وسبب الصرف',
      false
    );
  }
  if (actionType !== 'receive') {
    throw _apiError('INVALID_CASH_MOVEMENT', 'نوع الحركة غير صالح', false);
  }
  const requestId = _requireClientRequestId_(body.client_request_id);
  const amount = Number(body.amount || 0);
  if (!Number.isFinite(amount) || amount <= 0) {
    throw new Error('المبلغ يجب أن يكون أكبر من صفر');
  }

  const boxType = body.box_type || 'cash_box';
  const currency = body.currency || 'USD';
  const customerId = String(body.customer_id || '');
  const orderId = String(body.order_id || '');
  const note = String(body.note || '').trim();

  if (!['cash_box', 'sham_cash'].includes(boxType) ||
      !['USD', 'SYP'].includes(currency)) {
    throw _apiError('INVALID_CASH_MOVEMENT', 'الصندوق أو العملة غير صالح', false);
  }
  if (!customerId) {
    throw new Error('يجب اختيار الزبون للاستلام');
  }

  let exchangeRate = '';
  let equivalentUsd = amount;
  if (currency === 'SYP') {
    exchangeRate = Number(body.exchange_rate);
    if (!Number.isFinite(exchangeRate) || exchangeRate <= 0) {
      throw _apiError(
        'EXCHANGE_RATE_REQUIRED',
        'أدخل سعر الصرف لاستلام الليرة السورية',
        false
      );
    }
    equivalentUsd = amount / exchangeRate;
  }
  equivalentUsd = _roundSalesAmount_(equivalentUsd, 'USD');
  if (equivalentUsd <= 0) {
    throw _apiError(
      'EXCHANGE_RATE_REQUIRED',
      'المقابل بالدولار يساوي صفرًا؛ تحقق من المبلغ وسعر الصرف',
      false
    );
  }

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw _apiError('BUSY', 'الصناديق قيد التحديث', true);
  let paymentId = '';
  let snapshot = null;
  let pendingAudit = null;
  try {
    const existing = _all('Payments').filter(
      payment => String(payment.client_request_id || '') === requestId
    );
    if (existing.length) {
      const same = existing.length === 1 &&
        String(existing[0].action_type) === 'receive' &&
        String(existing[0].created_by) === String(user.user_id) &&
        String(existing[0].customer_id || '') === customerId &&
        String(existing[0].order_id || '') === orderId &&
        String(existing[0].box_type) === boxType &&
        String(existing[0].currency) === currency &&
        Math.abs(Number(existing[0].amount) - amount) < 0.000001;
      if (!same) {
        throw _apiError(
          'IDEMPOTENCY_KEY_CONFLICT',
          'معرف العملية مستخدم لحركة قبض مختلفة',
          false
        );
      }
      return { success: true, payment_id: existing[0].payment_id, duplicate: true };
    }

    snapshot = _cashBoxSnapshot_(boxType, currency);
    const now = _now();
    const payment = _writeSalesPayment_({
      box: boxType,
      currency: currency,
      amount: amount,
      method: body.method || 'cash',
      equivalent_usd: equivalentUsd,
      exchange_rate: exchangeRate,
      reference: '',
      note: note,
    }, {
      customer_id: customerId,
      invoice_id: orderId,
      payment_source: orderId ? 'collect' : 'credit',
      receipt_id: '',
      payment_date: String(body.payment_date || now),
      created_at: now,
      user_id: user.user_id,
      action_type: 'receive',
      note: note,
      client_request_id: requestId,
    });
    paymentId = payment.payment_id;
    SpreadsheetApp.flush();
    pendingAudit = {
      action: 'RECORD_RECEIPT',
      entity: 'Payments',
      entity_id: paymentId,
      entity_label: customerId,
      new_value: JSON.stringify({
        customer_id: customerId,
        order_id: orderId,
        box_type: boxType,
        currency: currency,
        amount: amount,
        invoice_equivalent: equivalentUsd,
        exchange_rate: exchangeRate,
        client_request_id: requestId,
      }),
    };
  } catch (error) {
    if (snapshot) {
      try {
        _restoreBoxBalance_(boxType, currency, snapshot);
      } catch (rollbackError) {
        Logger.log('Record payment rollback failed: ' + rollbackError);
        throw _apiError(
          'PAYMENT_ROLLBACK_FAILED',
          'تعذر التراجع الكامل عن حركة القبض؛ رقم الحركة: ' + paymentId,
          false
        );
      }
    }
    throw error;
  } finally {
    lock.releaseLock();
    _writeAuditAfterUnlock_(pendingAudit, user);
  }

  _sendNotificationToRoles(
    'admin,manager,accountant',
    'تم تسجيل دفعة',
    'تم تسجيل دفعة جديدة للعميل.',
    'payment.recorded',
    paymentId,
    { invoice_id: orderId, customer_id: customerId }
  );
  const customerUser = _all('Users').find(u => u.customer_id === customerId);
  if (customerUser) {
    _sendNotification(customerUser.user_id, 'تم تسجيل دفعة', 'تم تسجيل دفعة جديدة على حسابكم.', {
      event_type: 'payment.recorded',
      event_id: 'payment.recorded:' + paymentId,
      customer_id: customerId,
      invoice_id: orderId
    });
  }

  return { success: true, payment_id: paymentId };
}

function _handleCreatePaymentVoucher(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const requestId = _requireClientRequestId_(body.client_request_id);
  const payee = String(body.payee || '').trim();
  const reason = String(body.reason || '').trim();
  if (payee.length < 2 || payee.length > 200 ||
      reason.length < 3 || reason.length > 500) {
    throw _apiError(
      'INVALID_PAYMENT_VOUCHER',
      'معرف العملية واسم المستفيد وسبب الدفع مطلوبة',
      false
    );
  }
  const lines = _normalizeSalesPaymentLines_(body.payment_lines, {
    label: 'الدفع',
    user: user,
    rate_override_reason: body.rate_override_reason,
  });
  if (!lines.length || lines.length > 20) {
    throw _apiError(
      'INVALID_PAYMENT_LINES',
      'أضف من سطر إلى 20 سطرًا في سند الدفع',
      false
    );
  }
  if (lines.some(line =>
    line.currency === 'SYP' &&
    (line.equivalent_usd === null || line.equivalent_usd <= 0)
  )) {
    throw _apiError(
      'EXCHANGE_RATE_REQUIRED',
      'أدخل المقابل بالدولار لكل سطر دفع بالليرة السورية',
      false
    );
  }
  const totalUsd = _roundSalesAmount_(
    lines.reduce((sum, line) => sum + Number(line.equivalent_usd || 0), 0),
    'USD'
  );
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'جارٍ ترحيل عملية أخرى، حاول مجددًا', true);
  }
  const boxSnapshots = {};
  const changedBoxes = [];
  const paymentIds = [];
  let auditAdded = false;
  let pendingAudit = null;
  let voucherId = '';
  try {
    const existingLines = _all('Payments')
      .filter(payment =>
        String(payment.client_request_id || '').startsWith(requestId + ':')
      )
      .sort((a, b) =>
        Number(String(a.client_request_id).slice(requestId.length + 1)) -
        Number(String(b.client_request_id).slice(requestId.length + 1))
      );
    if (existingLines.length) {
      const matchesRequest = existingLines.length === lines.length &&
        existingLines.every((payment, index) => {
          const line = lines[index];
          return String(payment.action_type) === 'pay' &&
            String(payment.payee || '') === payee &&
            String(payment.note || '') === reason &&
            String(payment.method || payment.payment_method || '') === line.method &&
            String(payment.currency || '').toUpperCase() === line.currency &&
            Math.abs(Number(payment.amount) - line.amount) < 0.000001 &&
            Math.abs(Number(payment.invoice_equivalent) - line.equivalent_usd) < 0.005 &&
            String(payment.reference || '') === line.reference;
        });
      if (!matchesRequest || !existingLines[0].payment_voucher_id) {
        throw _apiError(
          'IDEMPOTENCY_KEY_CONFLICT',
          'معرف العملية مستخدم لسند دفع مختلف',
          false
        );
      }
      return {
        success: true,
        payment_voucher_id: existingLines[0].payment_voucher_id,
        payment_ids: existingLines.map(payment => payment.payment_id),
        total_usd: totalUsd,
        duplicate: true,
      };
    }

    _requireColumns_('Payments', [
      'payment_voucher_id', 'payee', 'invoice_equivalent',
      'exchange_rate', 'client_request_id',
    ]);
    const amountsByBox = {};
    lines.forEach(line => {
      const key = line.box + ':' + line.currency;
      if (!Object.prototype.hasOwnProperty.call(boxSnapshots, key)) {
        boxSnapshots[key] = _cashBoxSnapshot_(line.box, line.currency);
      }
      amountsByBox[key] = (amountsByBox[key] || 0) + line.amount;
    });
    Object.keys(amountsByBox).forEach(key => {
      const parts = key.split(':');
      const balance = boxSnapshots[key]
        ? Number(boxSnapshots[key].balance || 0) : 0;
      if (!Number.isFinite(balance) || balance < amountsByBox[key]) {
        throw _apiError(
          'INSUFFICIENT_CASH_BOX_BALANCE',
          'الرصيد غير كافٍ في الصندوق ' + parts[0] + ' بعملة ' + parts[1],
          false
        );
      }
    });

    voucherId = generateId('PVO', 1, true);
    const now = _now();
    lines.forEach((line, index) => {
      const key = line.box + ':' + line.currency;
      changedBoxes.push(key);
      const payment = _writeSalesPayment_(line, {
        customer_id: '',
        invoice_id: '',
        receipt_id: '',
        payment_voucher_id: voucherId,
        payment_source: 'credit',
        payee: payee,
        payment_date: String(body.payment_date || now),
        created_at: now,
        user_id: user.user_id,
        action_type: 'pay',
        note: reason,
        client_request_id: requestId + ':' + index,
      });
      paymentIds.push(payment.payment_id);
    });
    pendingAudit = {
      action: 'CREATE_PAYMENT_VOUCHER',
      entity: 'Payments',
      entity_id: voucherId,
      entity_label: payee,
      new_value: JSON.stringify({
        payee: payee,
        reason: reason,
        total_usd: totalUsd,
        payment_ids: paymentIds,
        payment_lines: lines,
        client_request_id: requestId,
      }),
    };
    auditAdded = true;
    return {
      success: true,
      payment_voucher_id: voucherId,
      payment_ids: paymentIds,
      total_usd: totalUsd,
    };
  } catch (error) {
    const rollbackErrors = [];
    Array.from(new Set(changedBoxes)).reverse().forEach(key => {
      const parts = key.split(':');
      try {
        _restoreBoxBalance_(parts[0], parts[1], boxSnapshots[key]);
      } catch (rollbackError) {
        rollbackErrors.push(String(rollbackError));
      }
    });
    paymentIds.forEach(paymentId => {
      try {
        _deleteRowsByField_('Payments', 'payment_id', paymentId);
      } catch (rollbackError) {
        rollbackErrors.push(String(rollbackError));
      }
    });
    if (auditAdded) {
      pendingAudit = {
        action: 'ROLLBACK',
        entity: 'Payments',
        entity_id: String(voucherId || ''),
        status: 'failed',
        notes: 'تم التراجع عن عملية بعد فشل جزئي',
      };
    }
    if (rollbackErrors.length) {
      Logger.log(
        'Payment voucher rollback failed for ' + voucherId + ': ' +
          rollbackErrors.join('; ')
      );
      throw _apiError(
        'PAYMENT_VOUCHER_ROLLBACK_FAILED',
        'تعذر التراجع الكامل عن سند الدفع؛ رقم السند: ' + voucherId,
        false
      );
    }
    throw error;
  } finally {
    lock.releaseLock();
    _writeAuditAfterUnlock_(pendingAudit, user);
  }
}

function _handleUpdatePayment(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  throw _apiError(
    'PAYMENTS_IMMUTABLE',
    'الحركات المالية لا تعدل أو تحذف؛ استخدم إجراء العكس الموثق ثم سجل الحركة الصحيحة.',
    false
  );
}

function _handleDeletePayment(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  throw _apiError(
    'PAYMENTS_IMMUTABLE',
    'الحركات المالية لا تحذف؛ استخدم إجراء العكس الموثق للمحافظة على سجل التدقيق.',
    false
  );
}

function _handleReversePayment(body, user) {
  _needRole(user, ['admin', 'accountant']);
  const paymentId = body.payment_id;
  const reason = String(body.reason || '').trim();
  const requestId = String(body.client_request_id || '').trim();
  if (!paymentId || reason.length < 3 || requestId.length < 12) {
    throw _apiError(
      'INVALID_PAYMENT_REVERSAL',
      'رقم الحركة وسبب العكس ومعرف العملية مطلوبة',
      false
    );
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'جارٍ ترحيل عملية أخرى، حاول مجددًا', true);
  }
  let boxSnapshot = null;
  let boxTouched = false;
  let reversalAdded = false;
  let original = null;
  let pendingAudit = null;
  try {
    const duplicate = _all('Payments').find(payment =>
      String(payment.client_request_id || '') === requestId
    );
    if (duplicate) {
      if (String(duplicate.reversal_of || '') !== String(paymentId) ||
          String(duplicate.note || '').trim() !== reason) {
        throw _apiError(
          'IDEMPOTENCY_CONFLICT',
          'معرف العملية مستخدم لحمولة عكس مختلفة',
          false
        );
      }
      return {
        success: true,
        payment_id: duplicate.payment_id,
        duplicate: true,
      };
    }
    original = _all('Payments').find(payment =>
      String(payment.payment_id) === String(paymentId)
    );
    if (!original) {
      throw _apiError('PAYMENT_NOT_FOUND', 'الحركة المالية غير موجودة', false);
    }
    if (String(original.reversal_of || '').trim()) {
      throw _apiError('PAYMENT_ALREADY_REVERSED', 'لا يمكن عكس حركة عكسية', false);
    }
    if (_all('Payments').some(payment =>
      String(payment.reversal_of || '') === String(paymentId)
    )) {
      throw _apiError('PAYMENT_ALREADY_REVERSED', 'سبق عكس هذه الحركة', false);
    }
    const amount = Number(original.amount);
    const currency = String(original.currency || '').toUpperCase();
    const oldAction = String(original.action_type || 'receive');
    if (!Number.isFinite(amount) || amount <= 0 ||
        !['USD', 'SYP'].includes(currency) ||
        !['receive', 'pay'].includes(oldAction) ||
        !String(original.box_type || '').trim()) {
      throw _apiError('INVALID_PAYMENT', 'بيانات الحركة الأصلية غير صالحة للعكس', false);
    }
    const equivalent = _paymentEquivalentUsd_(original);
    if (currency === 'SYP' && equivalent === null) {
      throw _apiError(
        'PAYMENT_REQUIRES_MANUAL_REVIEW',
        'الحركة السورية القديمة بلا سعر صرف تاريخي؛ لا يمكن ربطها برصيد دولار. راجعها يدويًا قبل العكس.',
        false
      );
    }
    _requireColumns_('Payments', ['reversal_of', 'invoice_equivalent']);
    boxSnapshot = _cashBoxSnapshot_(original.box_type, currency);
    const reverseAction = oldAction === 'receive' ? 'pay' : 'receive';
    const reversal = {
      payment_id: generateId('PAY', 1, true),
      customer_id: original.customer_id || '',
      order_id: original.order_id || '',
      receipt_id: original.receipt_id || '',
      payment_voucher_id: original.payment_voucher_id || '',
      payee: original.payee || '',
      seller_id: original.seller_id || '',
      amount: amount,
      currency: currency,
      box_type: original.box_type,
      method: 'payment_reversal',
      payment_method: 'payment_reversal',
      payment_date: _now(),
      note: reason,
      created_by: user.user_id,
      created_at: _now(),
      action_type: reverseAction,
      invoice_currency: 'USD',
      invoice_equivalent: equivalent,
      exchange_rate: original.exchange_rate || '',
      reference: original.reference || '',
      client_request_id: requestId,
      reversal_of: paymentId,
      payment_source: _paymentSourceOf_(original),
    };
    _ensurePaymentSourceColumn_();
    _add('Payments', reversal);
    reversalAdded = true;
    boxTouched = true;
    _updateBoxBalance(
      original.box_type,
      currency,
      amount,
      reverseAction
    );
    pendingAudit = {
      action: 'REVERSE_PAYMENT',
      entity: 'Payments',
      entity_id: String(paymentId),
      entity_label: reason,
      new_value: JSON.stringify({
        reversal_payment_id: reversal.payment_id,
        reason: reason,
        before: original,
        after: reversal,
      }),
    };
    return {
      success: true,
      payment_id: reversal.payment_id,
      reversal_of: paymentId,
    };
  } catch (error) {
    const rollbackErrors = [];
    if (boxTouched && boxSnapshot) {
      try {
        _restoreBoxBalance_(
          original ? original.box_type : '',
          original ? original.currency : '',
          boxSnapshot
        );
      } catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    }
    if (reversalAdded) {
      try {
        const reversal = _all('Payments').find(row =>
          String(row.client_request_id || '') === requestId
        );
        if (reversal) {
          _deleteRowsByField_('Payments', 'payment_id', reversal.payment_id);
        }
      } catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    }
    if (rollbackErrors.length) {
      Logger.log('Payment reversal rollback failed: ' + rollbackErrors.join('; '));
      throw _apiError('PAYMENT_REVERSAL_ROLLBACK_FAILED', 'تعذر التراجع عن عكس الحركة المالية؛ راجع سجل النظام', false);
    }
    throw error;
  } finally {
    lock.releaseLock();
    _writeAuditAfterUnlock_(pendingAudit, user);
  }
}

function _handleGetBoxBalances(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw _apiError('BUSY', 'الصناديق قيد التحديث', true);
  try {
  _requireColumns_('Boxes_Balance', ['box_name', 'currency', 'balance']);
  _requireColumns_('Payments', ['box_type', 'currency', 'amount', 'action_type']);
  const boxesBalance = _all('Boxes_Balance');
  const payments = _all('Payments');
  const getBalance = (name, currency) => {
    const matches = boxesBalance.filter(box =>
      String(box.box_name) === name && String(box.currency).toUpperCase() === currency
    );
    if (matches.length > 1) {
      throw _apiError(
        'DUPLICATE_CASH_BOX',
        'يوجد أكثر من سجل للصندوق ' + name + ' بعملة ' + currency +
          '. يلزم توحيد السجلات يدويًا قبل استخدامه.',
        false
      );
    }
    const rawBalance = matches.length ? matches[0].balance : 0;
    const balance = rawBalance === '' || rawBalance == null ? NaN : Number(rawBalance);
    if (!Number.isFinite(balance)) {
      throw _apiError('INVALID_CASH_BALANCE', 'رصيد الصندوق غير صالح', false);
    }
    return balance;
  };

  const balances = {
      cash_box_syp: getBalance('cash_box', 'SYP'),
      cash_box_usd: getBalance('cash_box', 'USD'),
      sham_cash_syp: getBalance('sham_cash', 'SYP'),
      sham_cash_usd: getBalance('sham_cash', 'USD'),
  };
  const equivalents = {};
  ['cash_box', 'sham_cash'].forEach(name => {
    const rows = payments.filter(payment =>
      String(payment.box_type) === name &&
      String(payment.currency || '').toUpperCase() === 'SYP'
    );
    let total = 0;
    let nativeTotal = 0;
    let issue = '';
    rows.forEach(row => {
      const action = String(row.action_type || '').trim();
      const rawAmount = row.amount;
      const amount = rawAmount === '' || rawAmount == null ? NaN : Number(rawAmount);
      if (!['receive', 'pay'].includes(action)) {
        issue = 'unknown_action';
      } else if (!Number.isFinite(amount) || amount <= 0) {
        if (!issue) issue = 'missing_equivalent';
      } else {
        const sign = action === 'pay' ? -1 : 1;
        nativeTotal += sign * amount;
        let equivalent;
        try {
          equivalent = _paymentEquivalentUsd_(row);
        } catch (error) {
          if (error.code !== 'SALES_CURRENCY_NOT_CONFIGURED') throw error;
          if (!issue) issue = 'calculation_failed';
          return;
        }
        if (equivalent === null || !Number.isFinite(equivalent) || equivalent < 0) {
          if (!issue) issue = 'missing_equivalent';
        } else {
          total += sign * equivalent;
        }
      }
    });
    if (!issue && Math.abs(nativeTotal - balances[name + '_syp']) > 0.000001) {
      issue = 'incomplete_statement';
    }
    equivalents[name] = { usd: issue ? null : total, issue: issue };
  });
  return {
    balances: balances,
    syp_equivalents: equivalents,
    snapshot_at: _now(),
  };
  } finally {
    lock.releaseLock();
  }
}

function _updateBoxBalance(boxType, currency, amount, actionType, exactDecimals) {
  const boxesBalance = _all('Boxes_Balance');
  const normalizedCurrency = String(currency || '').toUpperCase();
  const matches = boxesBalance.filter(b =>
    String(b.box_name) === String(boxType) &&
    String(b.currency).toUpperCase() === normalizedCurrency
  );
  if (matches.length > 1) {
    throw _apiError(
      'DUPLICATE_CASH_BOX',
      'يوجد أكثر من سجل للصندوق ' + boxType + ' بعملة ' + normalizedCurrency +
        '. يلزم توحيد السجلات يدويًا قبل الترحيل.',
      false
    );
  }
  if (!Number.isFinite(Number(amount)) || Number(amount) <= 0 ||
      !['receive', 'pay'].includes(actionType) ||
      !['USD', 'SYP'].includes(normalizedCurrency)) {
    throw _apiError('INVALID_CASH_MOVEMENT', 'حركة الصندوق غير صالحة', false);
  }
  let box = matches.length ? matches[0] : null;
  const sheet = _ss().getSheetByName('Boxes_Balance');

  if (!box) {
    const boxId = 'box_' + boxType + '_' + currency.toLowerCase();
    _add('Boxes_Balance', {
      box_id: boxId,
      box_name: boxType,
      currency: normalizedCurrency,
      balance: 0,
      last_updated: _now(),
    });
    box = { box_id: boxId, box_name: boxType, currency: normalizedCurrency, balance: 0 };
  }

  const boxesBalanceUpdated = _all('Boxes_Balance');
  const boxIndex = boxesBalanceUpdated.findIndex(b => b.box_id === box.box_id);
  if (boxIndex === -1) {
    throw _apiError('INVALID_CASH_BALANCE', 'تعذر العثور على رصيد الصندوق بعد إنشائه', false);
  }

  const headers = _getHeaders('Boxes_Balance');
  const balanceCol = headers.indexOf('balance') + 1;
  const lastUpdatedCol = headers.indexOf('last_updated') + 1;
  if (balanceCol < 1 || lastUpdatedCol < 1) {
    throw new Error('أعمدة رصيد الصندوق غير مهيأة؛ شغّل setupSystem أولاً');
  }
  const rowIndex = boxIndex + 2;
  const currentBalance = Number(boxesBalanceUpdated[boxIndex].balance || 0);
  if (!Number.isFinite(currentBalance)) {
    throw _apiError('INVALID_CASH_BALANCE', 'رصيد الصندوق الحالي غير صالح', false);
  }
  if (actionType === 'pay' && currentBalance < Number(amount)) {
    throw _apiError(
      'INSUFFICIENT_CASH_BOX_BALANCE',
      'رصيد الصندوق ' + boxType + ' بعملة ' + normalizedCurrency + ' لا يكفي للصرف',
      false
    );
  }

  let newBalance;
  if (exactDecimals !== undefined && exactDecimals !== null) {
    let balanceUnits;
    try {
      balanceUnits = _receiptUnits_(boxesBalanceUpdated[boxIndex].balance || 0, exactDecimals);
    } catch (error) {
      throw _apiError(
        'CASH_BALANCE_REVIEW_REQUIRED',
        'رصيد الصندوق الحالي لا يطابق دقة العملة؛ راجعه قبل تسجيل السند',
        false
      );
    }
    const amountUnits = _receiptUnits_(amount, exactDecimals);
    const updatedUnits = actionType === 'receive'
      ? balanceUnits + amountUnits : balanceUnits - amountUnits;
    if (!Number.isSafeInteger(updatedUnits)) {
      throw _apiError('INVALID_FINANCIAL_AMOUNT', 'رصيد الصندوق يتجاوز الحد المسموح', false);
    }
    newBalance = _receiptAmount_(updatedUnits, exactDecimals);
  } else if (actionType === 'receive') {
    newBalance = currentBalance + amount;
  } else {
    newBalance = currentBalance - amount;
  }

  sheet.getRange(rowIndex, balanceCol).setValue(newBalance);
  sheet.getRange(rowIndex, lastUpdatedCol).setValue(_now());
}

function _restoreBoxBalance_(boxType, currency, snapshot) {
  const boxId = snapshot && snapshot.box_id ||
    ('box_' + boxType + '_' + currency.toLowerCase());
  if (!snapshot) {
    _deleteRowsByField_('Boxes_Balance', 'box_id', boxId);
    return;
  }
  _updateByField('Boxes_Balance', 'box_id', boxId, {
    balance: snapshot.balance,
    last_updated: snapshot.last_updated || _now(),
  });
}

function _deleteRowsByField_(sheetName, keyField, value) {
  try {
    _deleteRowsByFieldRaw_(sheetName, keyField, value);
  } finally {
    if (sheetName === 'Payments') _bumpPaymentsRevision_();
  }
}

function _deleteRowsByFieldRaw_(sheetName, keyField, value) {
  if (value === null || value === undefined || String(value).trim() === '') {
    throw new Error('مفتاح الحذف فارغ في ' + sheetName + '.' + keyField);
  }
  const sheet = _ss().getSheetByName(sheetName);
  if (!sheet || sheet.getLastRow() < 2) return;
  const data = sheet.getDataRange().getValues();
  const headers = data[0].map(h => String(h).trim());
  const keyIndex = headers.indexOf(keyField);
  if (keyIndex < 0) throw new Error('حقل المفتاح غير موجود: ' + keyField);
  for (let row = data.length - 1; row >= 1; row--) {
    if (String(data[row][keyIndex]) === String(value)) sheet.deleteRow(row + 1);
  }
}

function _setSalesStockQuantity_(userId, code, quantity) {
  const sheet = _ss().getSheetByName('Sales_Stock');
  if (!sheet) throw new Error('ورقة مخزون المندوبين القديمة غير موجودة');
  const values = sheet.getDataRange().getValues();
  if (!values.length) throw new Error('ورقة مخزون المندوبين القديمة فارغة');
  const headers = values[0].map(header => String(header).trim());
  const userIndex = headers.indexOf('user_id');
  const codeIndex = headers.indexOf('code');
  const quantityIndex = headers.indexOf('quantity');
  if ([userIndex, codeIndex, quantityIndex].some(index => index < 0)) {
    throw new Error('مخطط مخزون المندوبين التاريخي غير صالح');
  }
  const matchingRows = values
    .map((row, index) => ({ row: row, index: index }))
    .filter(entry =>
      entry.index > 0 &&
      String(entry.row[userIndex]) === String(userId) &&
      String(entry.row[codeIndex]) === String(code)
    );
  if (matchingRows.length !== 1) {
    throw _apiError(
      'LEGACY_SELLER_STOCK_ROW_INVALID',
      'تعذر تحديد رصيد تاريخي وحيد للمادة ' + code,
      false
    );
  }
  sheet.getRange(matchingRows[0].index + 1, quantityIndex + 1).setValue(quantity);
}

const _INVOICE_TEMPLATE_COLUMNS_ = [
  'index', 'image', 'name', 'quantity', 'unit', 'price', 'total', 'note',
];

function _invoiceTemplateRejectDuplicateJsonKeys_(source) {
  const stack = [];
  for (let i = 0; i < source.length; i++) {
    const ch = source[i];
    if (ch === '"') {
      const start = i++;
      while (i < source.length) {
        if (source[i] === '\\') {
          i += 2;
        } else if (source[i] === '"') {
          break;
        } else {
          i++;
        }
      }
      let next = i + 1;
      while (/\s/.test(source[next] || '') && next < source.length) next++;
      if (source[next] === ':' && stack.length && stack[stack.length - 1]) {
        const key = JSON.parse(source.slice(start, i + 1));
        const keys = stack[stack.length - 1];
        if (keys.has(key)) throw _invoiceTemplateInvalid_('مفتاح JSON مكرر');
        keys.add(key);
      }
    } else if (ch === '{') {
      stack.push(new Set());
    } else if (ch === '[') {
      stack.push(null);
    } else if (ch === '}' || ch === ']') {
      stack.pop();
    }
  }
}
const _INVOICE_TEMPLATE_KEYS_ = [
  'version', 'company_name', 'company_details', 'footer', 'primary_color',
  'font_size', 'margin', 'columns', 'column_widths', 'show_images', 'show_notes',
];

function _invoiceTemplateInvalid_(detail) {
  return _apiError('INVALID_INVOICE_TEMPLATE', 'قالب الفاتورة غير صالح: ' + detail, false);
}

function _invoiceTemplateSheet_() {
  const sheet = _ss().getSheetByName('Invoice_Template');
  if (!sheet) {
    throw _apiError('INVOICE_TEMPLATE_SHEET_MISSING', 'ورقة Invoice_Template غير موجودة', false);
  }
  const rows = sheet.getDataRange().getValues();
  if (!rows.length || rows[0][0] !== 'key' || rows[0][1] !== 'value' ||
      rows[0].slice(2).some(value => value !== '')) {
    throw _invoiceTemplateInvalid_('العناوين يجب أن تكون key و value');
  }
  const settings = Object.create(null);
  const positions = Object.create(null);
  rows.slice(1).forEach((row, index) => {
    if (row.every(value => value === '')) return;
    const key = row[0];
    if (typeof key !== 'string' ||
        !_INVOICE_TEMPLATE_KEYS_.concat(['logo_file_id']).includes(key) ||
        Object.prototype.hasOwnProperty.call(settings, key) ||
        row.slice(2).some(value => value !== '')) {
      throw _invoiceTemplateInvalid_('مفتاح مكرر أو غير معروف أو عمود إضافي');
    }
    settings[key] = row[1];
    positions[key] = index;
  });
  if (_INVOICE_TEMPLATE_KEYS_.some(key => !Object.prototype.hasOwnProperty.call(settings, key))) {
    throw _invoiceTemplateInvalid_('بعض المفاتيح المطلوبة مفقودة');
  }
  return { sheet: sheet, rows: rows.slice(1), settings: settings, positions: positions };
}

function _invoiceTemplateValidate_(input, fromSheet) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) {
    throw _invoiceTemplateInvalid_('template يجب أن يكون كائناً');
  }
  const allowed = _INVOICE_TEMPLATE_KEYS_.concat(['logo_file_id']);
  if (Object.keys(input).some(key => !allowed.includes(key)) ||
      _INVOICE_TEMPLATE_KEYS_.some(key => !Object.prototype.hasOwnProperty.call(input, key))) {
    throw _invoiceTemplateInvalid_('المفاتيح المطلوبة أو الإضافية');
  }
  function text(key, max, singleLine) {
    const value = input[key];
    if (typeof value !== 'string' || value.length > max ||
        /[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(value) ||
        (singleLine && /[\r\n\t\u2028\u2029]/.test(value))) {
      throw _invoiceTemplateInvalid_(key);
    }
    return value;
  }
  function number(key, min, max) {
    let value = input[key];
    if (fromSheet && typeof value === 'string' &&
        /^-?(?:\d+\.?\d*|\.\d+)$/.test(value)) value = Number(value);
    if (typeof value !== 'number' || !Number.isFinite(value) || value < min || value > max) {
      throw _invoiceTemplateInvalid_(key);
    }
    return value;
  }
  function bool(key) {
    const value = input[key];
    if (value === true || (fromSheet && value === 'true')) return true;
    if (value === false || (fromSheet && value === 'false')) return false;
    throw _invoiceTemplateInvalid_(key);
  }
  function json(key) {
    if (!fromSheet) return input[key];
    if (typeof input[key] !== 'string' || input[key].length > 4096) {
      throw _invoiceTemplateInvalid_(key);
    }
    try {
      return JSON.parse(input[key]);
    } catch (error) {
      throw _invoiceTemplateInvalid_(key);
    }
  }
  const version = text('version', 40);
  const color = text('primary_color', 7);
  const logoId = Object.prototype.hasOwnProperty.call(input, 'logo_file_id')
    ? text('logo_file_id', 200) : '';
  if (!/^[A-Za-z0-9._-]{1,40}$/.test(version) ||
      !/^#[0-9a-fA-F]{6}$/.test(color) ||
      (logoId && !/^[A-Za-z0-9_-]+$/.test(logoId))) {
    throw _invoiceTemplateInvalid_('version أو primary_color أو logo_file_id');
  }
  const columns = json('columns');
  if (!Array.isArray(columns) || columns.length !== _INVOICE_TEMPLATE_COLUMNS_.length ||
      columns.some(key => !_INVOICE_TEMPLATE_COLUMNS_.includes(key)) ||
      new Set(columns).size !== columns.length) {
    throw _invoiceTemplateInvalid_('columns');
  }
  const widths = json('column_widths');
  if (!widths || typeof widths !== 'object' || Array.isArray(widths) ||
      Object.keys(widths).length !== _INVOICE_TEMPLATE_COLUMNS_.length ||
      _INVOICE_TEMPLATE_COLUMNS_.some(key =>
        !Object.prototype.hasOwnProperty.call(widths, key) ||
        typeof widths[key] !== 'number' || !Number.isFinite(widths[key]) ||
        widths[key] < 0.4 || widths[key] > 4)) {
    throw _invoiceTemplateInvalid_('column_widths');
  }
  if (fromSheet) {
    _invoiceTemplateRejectDuplicateJsonKeys_(input.column_widths);
  }
  const margin = number('margin', 20, 50);
  const showImages = bool('show_images');
  const showNotes = bool('show_notes');
  const visible = columns.filter(key =>
    (key !== 'image' || showImages) && (key !== 'note' || showNotes)
  );
  const totalWidth = visible.reduce((sum, key) => sum + widths[key], 0);
  const availableWidth = 595.2756 - 2 * margin;
  if (visible.some(key => availableWidth * widths[key] / totalWidth < 28 - 1e-9)) {
    throw _invoiceTemplateInvalid_('عرض العمود الظاهر أقل من 28 نقطة');
  }
  return {
    version: version,
    company_name: text('company_name', 200, true),
    company_details: text('company_details', 2000),
    footer: text('footer', 120, true),
    primary_color: color,
    font_size: number('font_size', 8, 14),
    margin: margin,
    columns: columns,
    column_widths: widths,
    show_images: showImages,
    show_notes: showNotes,
    logo_file_id: logoId,
  };
}

function _invoiceTemplateResponse_(settings) {
  const template = Object.assign({}, settings);
  delete template.logo_file_id;
  if (settings.logo_file_id) {
    let bytes;
    try {
      const file = DriveApp.getFileById(settings.logo_file_id);
      if (file.getSize() > 1024 * 1024) throw new Error('size');
      const blob = file.getBlob();
      const mime = blob.getContentType();
      bytes = blob.getBytes();
      const png = bytes.length >= 8 && [137, 80, 78, 71, 13, 10, 26, 10]
        .every((value, index) => (bytes[index] & 255) === value);
      const jpeg = bytes.length >= 3 && (bytes[0] & 255) === 255 &&
        (bytes[1] & 255) === 216 && (bytes[2] & 255) === 255;
      if (bytes.length > 1024 * 1024 ||
          !((mime === 'image/png' && png) || (mime === 'image/jpeg' && jpeg))) {
        throw new Error('format');
      }
    } catch (error) {
      throw _apiError('INVALID_INVOICE_TEMPLATE_LOGO', 'تعذر قراءة شعار PNG/JPEG خاص بحجم لا يتجاوز 1MB', false);
    }
    template.logo_base64 = Utilities.base64Encode(bytes);
  }
  return { template: template };
}

function _handleInvoiceTemplateGet_(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'salesperson']);
  const data = _invoiceTemplateSheet_();
  return _invoiceTemplateResponse_(_invoiceTemplateValidate_(data.settings, true));
}

function _handleInvoiceTemplateUpdate_(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const settings = _invoiceTemplateValidate_(body.template, false);
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) {
    throw _apiError('BUSY', 'قالب الفاتورة قيد التحديث، حاول مجدداً', true);
  }
  try {
    const data = _invoiceTemplateSheet_();
    const response = _invoiceTemplateResponse_(settings);
    if (!Object.prototype.hasOwnProperty.call(data.positions, 'logo_file_id') && settings.logo_file_id) {
      data.positions.logo_file_id = data.rows.length;
      data.rows.push(['logo_file_id', '']);
    }
    Object.keys(data.positions).forEach(key => {
      const value = settings[key];
      const serialized = typeof value === 'object' ? JSON.stringify(value) : String(value);
      data.rows[data.positions[key]] = [key, "'" + serialized];
    });
    if (data.rows.length) data.sheet.getRange(2, 1, data.rows.length, 2).setValues(
      data.rows.map(row => [row[0], row[1]])
    );
    return response;
  } finally {
    lock.releaseLock();
  }
}

function _ensureCurrencySchema_() {
  _ensureFeatureSheets_();
  ['App_Settings', 'Exchange_Rates', 'Customers', 'Products', 'Orders', 'Order_Items', 'Sales_Invoices'].forEach(function(name) {
    const sheet = _ss().getSheetByName(name);
    if (!sheet && name !== 'App_Settings' && name !== 'Exchange_Rates') return;
    const expected = H[name];
    if (!sheet) {
      _ss().insertSheet(name).appendRow(expected);
      return;
    }
    if (sheet.getLastRow() === 0) {
      sheet.appendRow(expected);
      return;
    }
    const headers = _getHeaders(name);
    expected.filter(function(column) {
      return headers.indexOf(column) < 0;
    }).forEach(function(column) {
      sheet.getRange(1, sheet.getLastColumn() + 1).setValue(column);
    });
  });
}

function _currencySetting_(key) {
  const row = _all('App_Settings').find(function(item) {
    return String(item.key) === 'currency_' + key;
  });
  return row ? String(row.value || '') : '';
}

function _currencyRateRows_() {
  return _all('Exchange_Rates').filter(function(row) {
    return row.base_pair === 'USD_SYP' &&
      Number.isFinite(Number(row.rate)) && Number(row.rate) > 0 &&
      !isNaN(Date.parse(row.effective_from));
  });
}

function _ensureCurrencyRateMigration_() {
  _ensureCurrencySchema_();
  if (_currencyRateRows_().length) return;
  const rate = Number(_currencySetting_('exchange_rate'));
  if (!Number.isFinite(rate) || rate <= 0) {
    throw _apiError(
      'EXCHANGE_RATE_NOT_CONFIGURED',
      'لا يوجد سعر صرف رسمي للدولار؛ أدخل السعر من إعدادات العملة أولاً',
      false
    );
  }
  _add('Exchange_Rates', {
    id: generateId('EXR', 1, true),
    rate: rate,
    base_pair: 'USD_SYP',
    effective_from: _now(),
    created_by: 'ترحيل النظام',
    note: 'ترحيل آمن للسعر الحالي',
  });
}

const CURRENCY_ROUNDING_OPTIONS_ = [1, 2, 5, 10];

function _currencySettings_() {
  _ensureCurrencyRateMigration_();
  const rates = _currencyRateRows_().sort(function(a, b) {
    return Date.parse(b.effective_from) - Date.parse(a.effective_from);
  });
  const latest = rates[0];
  const savedBase = _currencySetting_('base_currency').toUpperCase();
  const savedDisplay = _currencySetting_('customer_display_currency').toUpperCase();
  const savedRounding = Number(_currencySetting_('rounding'));
  return {
    base_currency: ['SYP', 'USD'].includes(savedBase) ? savedBase : 'SYP',
    exchange_rate: Number(latest.rate),
    customer_display_currency: ['SYP', 'USD'].includes(savedDisplay)
      ? savedDisplay : 'SYP',
    rounding: CURRENCY_ROUNDING_OPTIONS_.includes(savedRounding) ? savedRounding : 1,
  };
}

function _currencyConvert_(amount, from, to, rate) {
  const value = Number(amount);
  if (!Number.isFinite(value) || !Number.isFinite(Number(rate)) ||
      Number(rate) <= 0) {
    throw _apiError('INVALID_CURRENCY_AMOUNT', 'قيمة التحويل أو سعر الصرف غير صالح', false);
  }
  if (from === to) return value;
  return from === 'USD' && to === 'SYP'
    ? value * Number(rate)
    : value / Number(rate);
}

function _currencyRound_(amount, currency, rounding) {
  const value = Number(amount);
  if (!Number.isFinite(value)) {
    throw _apiError('INVALID_CURRENCY_AMOUNT', 'قيمة السعر غير صالحة', false);
  }
  return currency === 'SYP'
    ? Math.round(value / Number(rounding)) * Number(rounding)
    : value;
}

function _customerDisplayCurrencyOrNull_(customerId) {
  const customer = _all('Customers').find(function(c) {
    return String(c.customer_id) === String(customerId);
  });
  const value = String(customer && customer.display_currency || '').trim().toUpperCase();
  return ['SYP', 'USD'].includes(value) ? value : null;
}

function _handleCurrencySettingsGet_(user) {
  if (!user || !user.user_id) {
    throw _apiError('AUTH_REQUIRED', 'يجب تسجيل الدخول أولاً', false);
  }
  const settings = _currencySettings_();
  if (user.role === 'customer') {
    const own = _customerDisplayCurrencyOrNull_(user.customer_id);
    if (own) settings.customer_display_currency = own;
  }
  return { settings: settings };
}

const CURRENCY_RATE_CONFIRM_THRESHOLD_ = 0.25;

function _currentOfficialRateOrNull_() {
  _ensureCurrencySchema_();
  if (_currencyRateRows_().length) return _currencySettings_().exchange_rate;
  const saved = Number(_currencySetting_('exchange_rate'));
  return Number.isFinite(saved) && saved > 0 ? saved : null;
}

function _handleCurrencySettingsUpdate_(body, user) {
  _needRole(user, ['admin']);
  const baseCurrency = String(body.base_currency || '').trim().toUpperCase();
  const customerCurrency =
    String(body.customer_display_currency || '').trim().toUpperCase();
  const rate = Number(body.exchange_rate);
  const rounding = Number(body.rounding);
  if (!['SYP', 'USD'].includes(baseCurrency) ||
      !['SYP', 'USD'].includes(customerCurrency) ||
      !Number.isFinite(rate) || rate <= 0 ||
      !CURRENCY_ROUNDING_OPTIONS_.includes(rounding)) {
    throw _apiError('INVALID_CURRENCY_SETTINGS', 'تحقق من العملة وسعر الصرف والتقريب', false);
  }

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) {
    throw _apiError('BUSY', 'إعدادات العملة قيد التحديث، حاول مجدداً', true);
  }
  try {
    const baseline = _currentOfficialRateOrNull_();
    if (baseline && Math.abs(rate - baseline) / baseline > CURRENCY_RATE_CONFIRM_THRESHOLD_ &&
        body.confirm_large_change !== true) {
      throw _apiError(
        'RATE_CHANGE_CONFIRMATION_REQUIRED',
        'تغيير سعر الصرف أكثر من 25% يحتاج تأكيداً صريحاً قبل الحفظ',
        false
      );
    }
    const updates = {
      base_currency: baseCurrency,
      exchange_rate: rate,
      customer_display_currency: customerCurrency,
      rounding: rounding,
    };
    if (baseline !== rate) {
      _add('Exchange_Rates', {
        id: generateId('EXR', 1, true),
        rate: rate,
        base_pair: 'USD_SYP',
        effective_from: _now(),
        created_by: String(user.full_name || user.username || user.user_id),
        note: String(body.note || ''),
      });
    }
    Object.keys(updates).forEach(function(key) {
      const settingKey = 'currency_' + key;
      const row = {
        key: settingKey,
        value: String(updates[key]),
        updated_at: _now(),
        updated_by: user.user_id,
      };
      if (!_updateByField('App_Settings', 'key', settingKey, row)) {
        _add('App_Settings', row);
      }
    });
    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'UPDATE_CURRENCY_SETTINGS',
      entity: 'App_Settings',
      entity_id: 'currency',
      details: JSON.stringify(updates),
      created_at: _now(),
    });
    return { success: true, settings: _currencySettings_() };
  } finally {
    lock.releaseLock();
  }
}

function _handleExchangeRateHistory_(user) {
  _needRole(user, ['admin', 'accountant']);
  _ensureCurrencyRateMigration_();
  const rates = _currencyRateRows_().sort(function(a, b) {
    return Date.parse(b.effective_from) - Date.parse(a.effective_from);
  });
  return { rates: rates };
}

function _latestExchangeRateRow_() {
  _ensureCurrencyRateMigration_();
  return _currencyRateRows_().sort(function(a, b) {
    return Date.parse(b.effective_from) - Date.parse(a.effective_from);
  })[0];
}

function _handleGetExchangeRate_(user) {
  if (!user || !user.user_id) {
    throw _apiError('AUTH_REQUIRED', 'يجب تسجيل الدخول أولاً', false);
  }
  const latest = _latestExchangeRateRow_();
  if (!latest) {
    throw _apiError('EXCHANGE_RATE_NOT_CONFIGURED', 'لم يتم تحديد سعر صرف بعد', false);
  }
  return { rate: Number(latest.rate), effective_from: latest.effective_from };
}

function _handleSetExchangeRate_(body, user) {
  _needRole(user, ['admin']);
  const rate = Number(body.rate);
  if (!Number.isFinite(rate) || rate <= 0) {
    throw _apiError('INVALID_EXCHANGE_RATE', 'سعر الصرف يجب أن يكون رقماً موجباً', false);
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) {
    throw _apiError('BUSY', 'سعر الصرف قيد التحديث، حاول مجدداً', true);
  }
  try {
    const baseline = _currentOfficialRateOrNull_();
    if (baseline && Math.abs(rate - baseline) / baseline > CURRENCY_RATE_CONFIRM_THRESHOLD_ &&
        body.confirm_large_change !== true) {
      throw _apiError(
        'RATE_CHANGE_CONFIRMATION_REQUIRED',
        'تغيير سعر الصرف أكثر من 25% يحتاج تأكيداً صريحاً قبل الحفظ',
        false
      );
    }
    const row = {
      id: generateId('EXR', 1, true),
      rate: rate,
      base_pair: 'USD_SYP',
      effective_from: _now(),
      created_by: String(user.full_name || user.username || user.user_id),
      note: String(body.note || '').slice(0, 200),
    };
    _add('Exchange_Rates', row);
    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'SET_EXCHANGE_RATE',
      entity: 'Exchange_Rates',
      entity_id: row.id,
      details: JSON.stringify({ rate: rate, previous: baseline }),
      created_at: _now(),
    });
    return { success: true, rate: rate, effective_from: row.effective_from };
  } finally {
    lock.releaseLock();
  }
}

function _numOrNull_(value) {
  if (value === '' || value === null || value === undefined) return null;
  const n = Number(value);
  return Number.isFinite(n) ? n : null;
}

function _handleGetAnalytics_(body, user) {
  _needRole(user, ['admin']);
  const DAY_MS = 86400000;
  const fromTime = body.from_date ? Date.parse(body.from_date) : -Infinity;
  const toDay = body.to_date ? Date.parse(body.to_date) : Infinity;
  if (isNaN(fromTime) || isNaN(toDay)) {
    throw _apiError('INVALID_DATE_RANGE', 'نطاق التاريخ غير صالح', false);
  }
  const toTime = toDay === Infinity ? Infinity : toDay + DAY_MS - 1;
  if (fromTime > toTime) {
    throw _apiError('INVALID_DATE_RANGE', 'نطاق التاريخ غير صالح', false);
  }
  const monthly = body.group === 'month';
  const excludedStatuses = ['cancelled', 'canceled', 'deleted', 'rejected'];
  const orderDates = {};
  _all('Orders').forEach(function(order) {
    const status = String(order.status || '').trim().toLowerCase();
    const createdAt = String(order.created_at || '');
    const date = Date.parse(createdAt);
    if (excludedStatuses.indexOf(status) >= 0 || !Number.isFinite(date) ||
        date < fromTime || date > toTime) return;
    orderDates[String(order.order_id)] = createdAt;
  });

  const totals = {
    orders_count: Object.keys(orderDates).length,
    lines_count: 0,
    sales_syp: 0,
    sales_usd: 0,
    cost_usd: 0,
    profit_usd: 0,
    cost_missing_lines: 0,
    legacy_lines_skipped: 0,
  };
  const periods = {};
  _all('Order_Items').forEach(function(item) {
    const createdAt = orderDates[String(item.order_id)];
    if (!createdAt) return;
    const status = String(item.status || '').trim().toLowerCase();
    if (excludedStatuses.indexOf(status) >= 0) return;
    const priceSyp = _numOrNull_(item.price_syp);
    const priceUsd = _numOrNull_(item.price_usd_snapshot);
    if (priceSyp === null || priceUsd === null) {
      totals.legacy_lines_skipped++;
      return;
    }
    const cost = _numOrNull_(item.cost_usd_snapshot);
    const key = monthly ? createdAt.slice(0, 7) : createdAt.slice(0, 10);
    const period = periods[key] || (periods[key] = {
      period: key, sales_syp: 0, sales_usd: 0, profit_usd: 0,
    });
    totals.lines_count++;
    totals.sales_syp += priceSyp;
    totals.sales_usd += priceUsd;
    period.sales_syp += priceSyp;
    period.sales_usd += priceUsd;
    if (cost === null) {
      totals.cost_missing_lines++;
    } else {
      totals.cost_usd += cost;
      totals.profit_usd += priceUsd - cost;
      period.profit_usd += priceUsd - cost;
    }
  });

  const avgRate = function(syp, usd) {
    return usd > 0 ? _roundSalesAmount_(syp / usd, 'USD') : null;
  };
  const series = Object.keys(periods).sort().map(function(key) {
    const p = periods[key];
    return {
      period: p.period,
      sales_syp: _roundSalesAmount_(p.sales_syp, 'SYP'),
      sales_usd: _roundSalesAmount_(p.sales_usd, 'USD'),
      profit_usd: _roundSalesAmount_(p.profit_usd, 'USD'),
      avg_rate: avgRate(p.sales_syp, p.sales_usd),
    };
  });
  return {
    from_date: body.from_date || '',
    to_date: body.to_date || '',
    group: monthly ? 'month' : 'day',
    totals: {
      orders_count: totals.orders_count,
      lines_count: totals.lines_count,
      sales_syp: _roundSalesAmount_(totals.sales_syp, 'SYP'),
      sales_usd: _roundSalesAmount_(totals.sales_usd, 'USD'),
      cost_usd: _roundSalesAmount_(totals.cost_usd, 'USD'),
      profit_usd: _roundSalesAmount_(totals.profit_usd, 'USD'),
      avg_rate: avgRate(totals.sales_syp, totals.sales_usd),
      cost_missing_lines: totals.cost_missing_lines,
      legacy_lines_skipped: totals.legacy_lines_skipped,
    },
    series: series,
  };
}

function _salesProperty_(key) {
  return String(PropertiesService.getScriptProperties().getProperty(key) || '').trim();
}

function _getSalesSettings_() {
  const invoiceCurrency = _salesProperty_('SALES_INVOICE_CURRENCY').toUpperCase();
  const shamCurrency = _salesProperty_('SHAM_CASH_CURRENCY').toUpperCase();
  const productCurrency = _salesProperty_('DEFAULT_PRODUCT_CURRENCY').toUpperCase();
  const usdDecimals = _salesProperty_('SALES_USD_DECIMALS');
  const sypDecimals = _salesProperty_('SALES_SYP_DECIMALS');
  return {
    invoice_currency: ['USD', 'SYP'].includes(invoiceCurrency) ? invoiceCurrency : '',
    sham_cash_currency: ['USD', 'SYP'].includes(shamCurrency) ? shamCurrency : '',
    default_product_currency: ['USD', 'SYP'].includes(productCurrency)
      ? productCurrency : '',
    rate_syp_per_usd: _currencySettings_().exchange_rate,
    usd_decimals: usdDecimals ? Number(usdDecimals) : null,
    syp_decimals: sypDecimals ? Number(sypDecimals) : null,
  };
}

function _handleGetSalesSettings(body, user) {
  _needRole(user, ['admin', 'accountant']);
  return { settings: _getSalesSettings_() };
}

function _handleUpdateSalesSettings(body, user) {
  _needRole(user, ['admin', 'accountant']);
  const invoiceCurrency = String(body.invoice_currency || '').trim().toUpperCase();
  const shamCurrency = String(body.sham_cash_currency || '').trim().toUpperCase();
  const productCurrency = String(body.default_product_currency || '').trim().toUpperCase();
  const usdDecimals = Number(body.usd_decimals);
  const sypDecimals = Number(body.syp_decimals);
  if (invoiceCurrency !== 'USD' ||
      !['USD', 'SYP'].includes(shamCurrency) ||
      !['USD', 'SYP'].includes(productCurrency) ||
      !Number.isInteger(usdDecimals) || usdDecimals < 0 || usdDecimals > 4 ||
      !Number.isInteger(sypDecimals) || sypDecimals < 0 || sypDecimals > 4) {
    throw _apiError(
      'INVALID_SALES_SETTINGS',
      'عملة الفواتير USD؛ تحقق من عملة شام كاش ودقة العملات',
      false
    );
  }

  const updates = {
    SALES_INVOICE_CURRENCY: invoiceCurrency,
    SHAM_CASH_CURRENCY: shamCurrency,
    DEFAULT_PRODUCT_CURRENCY: productCurrency,
    SALES_USD_DECIMALS: String(usdDecimals),
    SALES_SYP_DECIMALS: String(sypDecimals),
  };
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) {
    throw _apiError('BUSY', 'إعدادات البيع قيد التحديث، حاول مجددًا', true);
  }
  const properties = PropertiesService.getScriptProperties();
  const before = {};
  const changed = [];
  try {
    if (body.expected_settings !== undefined) {
      const expected = body.expected_settings;
      const current = _getSalesSettings_();
      if (!expected || typeof expected !== 'object' ||
          Object.keys(current).some(key => expected[key] !== current[key])) {
        throw _apiError(
          'SALES_SETTINGS_CONFLICT',
          'تغيرت إعدادات البيع لدى مستخدم آخر؛ أعد تحميلها قبل الحفظ',
          false
        );
      }
    }
    Object.keys(updates).forEach(key => {
      before[key] = properties.getProperty(key);
    });
    Object.keys(updates).forEach(key => {
      properties.setProperty(key, updates[key]);
      changed.push(key);
    });
    _add('Audit_Log', {
      log_id: generateId('AUD', 1, true),
      user_id: user.user_id,
      action: 'UPDATE_SALES_SETTINGS',
      entity: 'ScriptProperties',
      entity_id: 'sales',
      details: JSON.stringify({ before: before, after: updates }),
      created_at: _now(),
    });
    return { success: true, settings: _getSalesSettings_() };
  } catch (error) {
    const rollbackErrors = [];
    changed.forEach(key => {
      try {
        if (before[key] === null || before[key] === undefined) {
          properties.deleteProperty(key);
        } else {
          properties.setProperty(key, before[key]);
        }
      } catch (rollbackError) {
        rollbackErrors.push(String(rollbackError));
      }
    });
    if (rollbackErrors.length) {
      Logger.log('Sales settings rollback failed: ' + rollbackErrors.join('; '));
      throw _apiError(
        'SALES_SETTINGS_ROLLBACK_FAILED',
        'تعذر حفظ الإعدادات وإكمال التراجع عنها؛ راجع سجل النظام',
        false
      );
    }
    throw error;
  } finally {
    lock.releaseLock();
  }
}

function _salesCurrencyDecimals_(currency) {
  const key = currency === 'USD' ? 'SALES_USD_DECIMALS' : 'SALES_SYP_DECIMALS';
  const raw = _salesProperty_(key);
  const decimals = Number(raw);
  if (!raw || !Number.isInteger(decimals) || decimals < 0 || decimals > 4) {
    throw _apiError(
      'SALES_CURRENCY_NOT_CONFIGURED',
      'إعداد منازل العملة ' + currency + ' غير مضبوط. يجب ضبط ' + key,
      false
    );
  }
  return decimals;
}

function _roundSalesAmount_(amount, currency) {
  const factor = Math.pow(10, _salesCurrencyDecimals_(currency));
  return Math.round((Number(amount) + Number.EPSILON) * factor) / factor;
}

function _salesPaymentCurrency_(method) {
  if (method === 'cash_syp') return 'SYP';
  if (method === 'cash_usd') return 'USD';
  if (method === 'sham_cash_syp') return 'SYP';
  if (method === 'sham_cash_usd') return 'USD';
  if (method !== 'sham_cash') {
    throw _apiError('INVALID_PAYMENT_METHOD', 'طريقة القبض مطلوبة وصالحة', false);
  }
  const currency = _salesProperty_('SHAM_CASH_CURRENCY').toUpperCase();
  if (!['USD', 'SYP'].includes(currency)) {
    throw _apiError(
      'SHAM_CASH_CURRENCY_NOT_CONFIGURED',
      'يجب ضبط عملة شام كاش في Script Properties قبل استخدامها',
      false
    );
  }
  return currency;
}

function _handleSalesConfiguration(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'salesperson']);
  const settings = _getSalesSettings_();
  return {
    invoice_currency: settings.invoice_currency || 'USD',
    sham_cash_currency: settings.sham_cash_currency,
    default_product_currency: settings.default_product_currency,
    rate_syp_per_usd: _currencySettings_().exchange_rate,
    usd_decimals: settings.usd_decimals,
    syp_decimals: settings.syp_decimals,
  };
}

function _salesMethodInfo_(method) {
  const methods = {
    cash_usd: { currency: 'USD', box: 'cash_box' },
    cash_syp: { currency: 'SYP', box: 'cash_box' },
    sham_cash_usd: { currency: 'USD', box: 'sham_cash' },
    sham_cash_syp: { currency: 'SYP', box: 'sham_cash' },
  };
  const info = methods[String(method || '').trim()];
  if (!info) {
    throw _apiError('INVALID_PAYMENT_METHOD', 'اختر وسيلة دفع وصندوقًا صالحًا', false);
  }
  return info;
}

function _salesPositiveNumber_(value, fieldName) {
  const number = Number(value);
  if (!Number.isFinite(number) || number <= 0) {
    throw _apiError('INVALID_FINANCIAL_AMOUNT', fieldName + ' يجب أن يكون موجبًا', false);
  }
  return number;
}

const SALES_RATE_DEVIATION_LIMIT_ = 0.4;

// سعر الحركة السورية يجب ألا يبتعد عن السعر الرسمي أكثر من الحد، إلا بتجاوز من المدير مع سبب
function _assertSalesRateWithinLimit_(rate, options) {
  const official = Number(_currencySettings_().exchange_rate);
  if (!Number.isFinite(official) || official <= 0) {
    throw _apiError('EXCHANGE_RATE_UNAVAILABLE', 'السعر الرسمي للدولار غير متوفر', true);
  }
  if (Math.abs(rate - official) / official <= SALES_RATE_DEVIATION_LIMIT_) return;
  const reason = String(options.rate_override_reason || '').trim();
  const role = _normalizeRole(options.user && options.user.role);
  if (reason.length >= 3 && (role === 'admin' || role === 'manager')) return;
  throw _apiError(
    'EXCHANGE_RATE_DEVIATION',
    'سعر الصرف يبتعد عن السعر الرسمي أكثر من 40%؛ يلزم موافقة المدير مع سبب',
    false
  );
}

function _normalizeSalesPaymentLines_(rawLines, options) {
  const label = options.label || 'الحركة';
  if (rawLines === undefined || rawLines === null) return [];
  if (!Array.isArray(rawLines)) {
    throw _apiError('INVALID_PAYMENT_LINES', 'صيغة أسطر ' + label + ' غير صالحة', false);
  }
  return rawLines.map((raw, index) => {
    if (!raw || typeof raw !== 'object' || Array.isArray(raw)) {
      throw _apiError('INVALID_PAYMENT_LINE', 'سطر ' + label + ' رقم ' + (index + 1) + ' غير صالح', false);
    }
    const method = String(raw.method || '').trim();
    const methodInfo = _salesMethodInfo_(method);
    const currency = methodInfo.currency;
    const amount = _roundSalesAmount_(
      _salesPositiveNumber_(raw.amount, 'مبلغ ' + label),
      currency
    );
    if (amount <= 0) {
      throw _apiError('INVALID_FINANCIAL_AMOUNT', 'مبلغ ' + label + ' أقل من دقة العملة', false);
    }
    if (currency === 'USD') {
      return {
        method: method,
        box: methodInfo.box,
        currency: currency,
        amount: amount,
        equivalent_usd: _roundSalesAmount_(amount, 'USD'),
        exchange_rate: '',
        reference: String(raw.reference || '').trim(),
        note: String(raw.note || '').trim(),
      };
    }

    const equivalentInput = raw.equivalent_usd === '' ||
      raw.equivalent_usd === undefined || raw.equivalent_usd === null
      ? null : Number(raw.equivalent_usd);
    const rateInput = raw.exchange_rate === '' ||
      raw.exchange_rate === undefined || raw.exchange_rate === null
      ? null : Number(raw.exchange_rate);
    if (equivalentInput !== null &&
        (!Number.isFinite(equivalentInput) || equivalentInput <= 0)) {
      throw _apiError('INVALID_EXCHANGE_RATE', 'المقابل الدولاري يجب أن يكون موجبًا', false);
    }
    if (rateInput !== null && (!Number.isFinite(rateInput) || rateInput <= 0)) {
      throw _apiError('INVALID_EXCHANGE_RATE', 'سعر الصرف يجب أن يكون ليرات موجبة لكل دولار', false);
    }
    if (equivalentInput !== null && rateInput !== null) {
      const implied = amount / rateInput;
      if (Math.abs(implied - equivalentInput) > 0.011) {
        throw _apiError(
          'EXCHANGE_VALUES_MISMATCH',
          'المبلغ السوري وسعر الصرف لا يطابقان المقابل الدولاري',
          false
        );
      }
    }
    let equivalentUsd = equivalentInput === null
      ? rateInput === null ? null : _roundSalesAmount_(amount / rateInput, 'USD')
      : _roundSalesAmount_(equivalentInput, 'USD');
    let rate = equivalentUsd === null
      ? null : amount / equivalentUsd;
    if (equivalentUsd !== null && equivalentUsd <= 0) {
      throw _apiError('INVALID_EXCHANGE_RATE', 'المقابل الدولاري بعد التقريب يساوي صفرًا', false);
    }
    if (rate !== null) _assertSalesRateWithinLimit_(rate, options);
    return {
      method: method,
      box: methodInfo.box,
      currency: currency,
      amount: amount,
      equivalent_usd: equivalentUsd,
      exchange_rate: rate,
      reference: String(raw.reference || '').trim(),
      note: String(raw.note || '').trim(),
    };
  });
}

function _completeSalesPaymentRates_(received, refunded, options) {
  const missing = received.concat(refunded).filter(line =>
    line.currency === 'SYP' && line.equivalent_usd === null
  );
  const usdReceived = received.reduce((sum, line) =>
    sum + Number(line.equivalent_usd || 0), 0);
  const usdRefunded = refunded.reduce((sum, line) =>
    sum + Number(line.equivalent_usd || 0), 0);
  if (missing.length) {
    if (!options.settle_full) {
      throw _apiError(
        'EXCHANGE_RATE_REQUIRED',
        'أدخل المقابل الدولاري أو سعر الصرف لكل حركة سورية، أو اختر تسوية الفاتورة بالكامل',
        false
      );
    }
    const netSyp = missing
      .filter(line => received.includes(line))
      .reduce((sum, line) => sum + line.amount, 0) -
      missing
        .filter(line => refunded.includes(line))
        .reduce((sum, line) => sum + line.amount, 0);
    const knownNetUsd = usdReceived - usdRefunded;
    const targetNetUsd = Number(options.net_total) - knownNetUsd;
    if (Math.abs(netSyp) < 0.000001 ||
        Math.abs(targetNetUsd) < 0.005 ||
        netSyp * targetNetUsd <= 0) {
      throw _apiError(
        'EXCHANGE_RATE_UNDETERMINED',
        'لا يمكن استنتاج سعر صرف وحيد من هذه الحركات؛ أدخل المقابل الدولاري أو سعر الصرف لكل سطر',
        false
      );
    }
    const inferredRate = netSyp / targetNetUsd;
    if (!Number.isFinite(inferredRate) || inferredRate <= 0) {
      throw _apiError('INVALID_EXCHANGE_RATE', 'تعذر استنتاج سعر صرف موجب', false);
    }
    _assertSalesRateWithinLimit_(inferredRate, options);
    missing.forEach(line => {
      line.exchange_rate = inferredRate;
      line.equivalent_usd = _roundSalesAmount_(line.amount / inferredRate, 'USD');
    });
  }

  received.forEach(line => {
    if (line.currency === 'SYP') {
      line.exchange_rate = line.amount / line.equivalent_usd;
    }
  });
  refunded.forEach(line => {
    if (line.currency === 'SYP') {
      line.exchange_rate = line.amount / line.equivalent_usd;
    }
  });
  const totalReceivedUsd = _roundSalesAmount_(
    received.reduce((sum, line) => sum + line.equivalent_usd, 0),
    'USD'
  );
  const totalRefundedUsd = _roundSalesAmount_(
    refunded.reduce((sum, line) => sum + line.equivalent_usd, 0),
    'USD'
  );
  return {
    total_received_usd: totalReceivedUsd,
    total_refunded_usd: totalRefundedUsd,
    net_paid_usd: _roundSalesAmount_(totalReceivedUsd - totalRefundedUsd, 'USD'),
  };
}

function _cashBoxSnapshot_(boxName, currency) {
  const boxes = _all('Boxes_Balance').filter(box =>
    String(box.box_name) === String(boxName) &&
    String(box.currency).toUpperCase() === String(currency).toUpperCase()
  );
  if (boxes.length > 1) {
    throw _apiError(
      'DUPLICATE_CASH_BOX',
      'يوجد أكثر من سجل للصندوق ' + boxName + ' بعملة ' + currency +
        '. يلزم توحيدها يدويًا قبل الترحيل.',
      false
    );
  }
  return boxes.length ? Object.assign({}, boxes[0]) : null;
}

const PAYMENT_SOURCES_ = ['initial', 'collect', 'credit'];

function _ensurePaymentSourceColumn_() {
  _ensurePaymentSnapshotColumns_(['payment_source']);
}

function _paymentSourceOf_(payment) {
  const source = String(payment.payment_source || '');
  if (PAYMENT_SOURCES_.includes(source)) return source;
  return String(payment.client_request_id || '').indexOf(':collect:') >= 0
    ? 'collect' : 'initial';
}

function _writeSalesPayment_(line, input) {
  if (!PAYMENT_SOURCES_.includes(input.payment_source)) {
    throw _apiError('INVALID_PAYMENT_SOURCE', 'مصدر حركة الدفع غير صالح', false);
  }
  _ensurePaymentSourceColumn_();
  const sellerId = String(input.seller_id || '');
  if (sellerId) _ensurePaymentSnapshotColumns_(['seller_id']);
  const paymentId = generateId('PAY', 1, true);
  const record = {
    payment_source: input.payment_source,
    seller_id: sellerId,
    payment_id: paymentId,
    customer_id: input.customer_id,
    order_id: input.invoice_id || '',
    receipt_id: input.receipt_id || '',
    return_id: input.return_id || '',
    credit_source_invoice_id: input.credit_source_invoice_id || '',
    amount: line.amount,
    currency: line.currency,
    box_type: line.box,
    method: line.method,
    payment_method: line.method,
    payment_date: input.payment_date,
    note: _sheetLiteralText_(line.note || input.note || ''),
    created_by: input.user_id,
    created_at: input.created_at,
    action_type: input.action_type,
    invoice_currency: 'USD',
    invoice_equivalent: line.equivalent_usd,
    exchange_rate: line.currency === 'SYP' ? line.exchange_rate : '',
    reference: _sheetLiteralText_(line.reference || ''),
    client_request_id: input.client_request_id,
    payment_voucher_id: input.payment_voucher_id || '',
    payee: _sheetLiteralText_(input.payee || ''),
    receipt_input_rate_json: input.receipt_input_rate_json || '',
  };
  try {
    _add('Payments', record);
    _updateBoxBalance(
      line.box, line.currency, line.amount, input.action_type,
      input.balance_decimals
    );
  } catch (error) {
    try {
      _deleteRowsByField_('Payments', 'payment_id', paymentId);
    } catch (rollbackError) {
      Logger.log('Unable to remove unposted payment ' + paymentId + ': ' + rollbackError);
      throw _apiError(
        'PAYMENT_ROLLBACK_FAILED',
        'تعذر التراجع الكامل عن حركة الدفع؛ رقم الحركة: ' + paymentId,
        false
      );
    }
    throw error;
  }
  return record;
}

function _handleSalespeopleList(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'warehouse']);
  return {
    salespeople: _all('Users')
      .filter(account =>
        _normalizeRole(account.role) === 'salesperson' &&
        _isActiveStatus_(account.status)
      )
      .map(account => ({
        user_id: account.user_id,
        full_name: account.full_name,
        username: account.username,
      })),
  };
}

function _handleCreateSalesInvoiceV2(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'salesperson']);
  const creatorRole = _normalizeRole(user.role);
  const creatorId = String(user.user_id || '');
  const requestId = _requireClientRequestId_(body.client_request_id);
  const invoiceCurrency = String(_salesProperty_('SALES_INVOICE_CURRENCY') || 'USD').toUpperCase();
  if (invoiceCurrency !== 'USD') {
    throw _apiError(
      'SALES_CURRENCY_NOT_CONFIGURED',
      'عملة الفواتير بالدولار فقط؛ اضبط SALES_INVOICE_CURRENCY على USD',
      false
    );
  }
  const currencySettings = _currencySettings_();
  const currencyRateRows = _currencyRateRows_().sort(function(a, b) {
    return Date.parse(b.effective_from) - Date.parse(a.effective_from);
  });
  const activeCurrencyRate = currencyRateRows[0];
  const usdDecimals = _salesCurrencyDecimals_('USD');
  const sypDecimals = _salesCurrencyDecimals_('SYP');
  const discountInput = Object.prototype.hasOwnProperty.call(body, 'discount_input')
    ? body.discount_input
    : (body.discount == null ? 0 : body.discount);
  const discountReason = String(body.discount_reason || '').trim();
  const items = body.items;
  if (!Array.isArray(items) || items.length === 0) {
    throw _apiError('INVALID_SALES_INVOICE', 'بيانات الفاتورة أو الحسم غير صالحة', false);
  }
  const received = _normalizeSalesPaymentLines_(body.received_lines, {
    label: 'الاستلام',
    user: user,
    rate_override_reason: body.rate_override_reason,
  });
  const refunded = _normalizeSalesPaymentLines_(body.refunded_lines, {
    label: 'الباقي المعاد',
    user: user,
    rate_override_reason: body.rate_override_reason,
  });
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'جارٍ ترحيل عملية أخرى، حاول مجددًا', true);
  }

  const invoiceId = generateId('SIV', 1, true);
  const requestPrefix = requestId;
  const stockChanges = [];
  const boxSnapshots = {};
  const paymentIds = [];
  let invoiceAdded = false;
  let discountEntryId = '';
  let auditAdded = false;
  let itemsAdded = false;
  let movementsAdded = false;
  let customerPriceSuggestionsWriteStarted = false;
  let boxKeysChanged = [];
  try {
    const prior = _all('Sales_Invoices').find(row =>
      String(row.client_request_id) === requestId &&
      String(row.created_by || row.seller_id) === creatorId
    );
    if (prior) {
      return {
        success: true,
        invoice_id: prior.invoice_id,
        invoice_number: prior.invoice_number || '',
        balance_due_usd: prior.balance_due_usd || 0,
        financial_status: prior.financial_status || '',
        duplicate: true,
      };
    }
    if (_all('Sales_Invoices').some(row =>
      String(row.client_request_id) === requestId
    )) {
      throw _apiError('IDEMPOTENCY_KEY_CONFLICT', 'معرف العملية مستخدم لفاتورة أخرى', false);
    }

    const users = _all('Users');
    const creator = users.find(row =>
      String(row.user_id) === creatorId &&
      _normalizeRole(row.role) === creatorRole &&
      _isActiveStatus_(row.status)
    );
    if (!creator) {
      throw _apiError('CREATOR_SETUP_REQUIRED', 'حساب منشئ الفاتورة غير فعال', false);
    }
    const productRows = _all('Products');
    const productMap = {};
    productRows.forEach(row => productMap[String(row.code)] = row);
    const inventorySummary = _reservationSummaryByCode_();
    const seen = {};
    let subtotal = 0;
    const preparedItems = [];
    items.forEach(item => {
      const code = String(item.code || '').trim();
      const quantity = Number(item.quantity);
      const unitPrice = Number(item.unit_price);
      if (!code || seen[code] || !Number.isInteger(quantity) || quantity <= 0 ||
          !Number.isFinite(unitPrice) || unitPrice < 0) {
        throw _apiError(
          'INVALID_SALES_ITEM',
          'كل مادة يجب أن تكون فريدة وبكمية موجبة وسعر غير سالب',
          false
        );
      }
      seen[code] = true;
      const product = productMap[code];
      if (!product) throw _apiError('PRODUCT_NOT_FOUND', 'المادة غير موجودة: ' + code, false);
      const productCurrency = String(
        product.currency || _salesProperty_('DEFAULT_PRODUCT_CURRENCY') || ''
      ).toUpperCase();
      if (productCurrency !== 'USD') {
        throw _apiError(
          'PRODUCT_CURRENCY_MISMATCH',
          'عملة سعر المادة ' + (product.name || code) + ' ليست USD',
          false
        );
      }
      const available = Number(product.quantity || 0);
      if (!Number.isFinite(available)) {
        throw _apiError('INVALID_CENTRAL_STOCK', 'رصيد المخزون العام غير صالح للمادة ' + code, false);
      }
      const unit = String(item.unit || product.unit_1 || product.unit || '').trim();
      const unitFactor = _productFactorForUnit_(product, unit);
      if (!unit || unitFactor == null) {
        throw _apiError(
          'INVALID_PRODUCT_UNIT',
          'وحدة المادة أو معامل تحويلها غير صالح: ' + code,
          false
        );
      }
      const baseQuantity = _baseQuantityOf_(quantity, unitFactor);
      const availableForSale = inventorySummary[code]
        ? inventorySummary[code].available_for_sale : available;
      if (baseQuantity > availableForSale + 0.000001) {
        throw _apiError(
          'INSUFFICIENT_STOCK',
          'الكمية المتاحة للبيع بعد الحجوزات غير كافية للمادة ' + code,
          false
        );
      }
      const lineTotal = _roundSalesAmount_(quantity * unitPrice, 'USD');
      subtotal += lineTotal;
      preparedItems.push({
        code: code,
        name: String(product.name || code),
        unit: unit,
        unit_factor: unitFactor,
        quantity: quantity,
        base_quantity: baseQuantity,
        unit_price: _roundSalesAmount_(unitPrice, 'USD'),
        line_total: lineTotal,
        note: String(item.note || ''),
        available: available,
      });
    });
    subtotal = _roundSalesAmount_(subtotal, 'USD');
    const calculatedDiscount = _parseOrderDiscount_(
      discountInput,
      subtotal,
      'USD'
    );
    const discount = _roundSalesAmount_(calculatedDiscount.amount, 'USD');
    if (discount > 0 && discountReason.length < 3) {
      throw _apiError('DISCOUNT_REASON_REQUIRED', 'أدخل سبباً مختصراً للحسم', false);
    }
    const netTotal = _roundSalesAmount_(subtotal - discount, 'USD');
    const settlement = _completeSalesPaymentRates_(received, refunded, {
      settle_full: body.settle_full === true || String(body.settle_full) === 'true',
      net_total: netTotal,
      user: user,
      rate_override_reason: body.rate_override_reason,
    });
    const balanceDue = _roundSalesAmount_(netTotal - settlement.net_paid_usd, 'USD');
    const selectedCustomerId = String(body.customer_id || '').trim();
    const isWalkIn = !selectedCustomerId || selectedCustomerId === 'CUS-SHOP';
    const customerId = isWalkIn ? _ensureShopCustomer_() : selectedCustomerId;
    const customer = _all('Customers').find(row =>
      String(row.customer_id) === customerId &&
      !['inactive', 'deleted'].includes(String(row.status || '').toLowerCase())
    );
    if (!customer) {
      throw _apiError('CUSTOMER_NOT_FOUND', 'الزبون المحدد غير موجود أو غير فعال', false);
    }
    if (balanceDue > 0.005 && isWalkIn) {
      throw _apiError(
        'CUSTOMER_REQUIRED_FOR_DEBT',
        'يوجد مبلغ متبقٍ؛ اختر زبونًا محددًا لتسجيل الدين بدل «زبائن محل»',
        false
      );
    }
    if (balanceDue < -0.005 &&
        (isWalkIn || body.confirm_customer_credit !== true)) {
      throw _apiError(
        'CUSTOMER_CREDIT_CONFIRMATION_REQUIRED',
        'المقبوض الصافي يتجاوز الفاتورة؛ سجّل الباقي المعاد أو أكد الزيادة كرصيد دائن لزبون محدد',
        false
      );
    }
    const creditOverride = balanceDue > 0.005 && !isWalkIn
      ? _creditLimitOverride_(
          customer,
          balanceDue,
          user,
          body.credit_override_reason
        )
      : null;

    _requireColumns_('Products', ['code', 'quantity']);
    _requireColumns_('Sales_Invoices', [
      'invoice_number', 'created_by', 'created_by_role', 'stock_source',
      'financial_status', 'balance_due_usd', 'due_date', 'payment_term_days',
      'credit_override_reason', 'credit_override_by', 'credit_override_at',
    ]);
    _requireColumns_('Payments', ['receipt_id', 'invoice_equivalent']);
    const createdAt = new Date();
    const now = createdAt.toISOString();
    const paymentTermDays = Math.max(0, Number(customer.payment_term_days || 0));
    const dueDate = _addPaymentTermDays_(now, paymentTermDays);
    const invoiceNumber = _generateSalesInvoiceNumber_(
      _all('Sales_Invoices'),
      createdAt
    );
    const financialStatus = balanceDue <= 0.005
      ? 'paid' : settlement.net_paid_usd > 0 ? 'partial' : 'unpaid';
    const invoice = {
      invoice_id: invoiceId,
      invoice_number: invoiceNumber,
      created_by: creatorId,
      created_by_role: creatorRole,
      customer_id: customerId,
      customer_name: String(customer.full_name || 'زبائن محل'),
      buyer_name: String(body.buyer_name || '').trim(),
      buyer_phone: String(body.buyer_phone || '').trim(),
      seller_id: creatorRole === 'salesperson' ? creatorId : '',
      invoice_date: now,
      created_at: now,
      updated_at: '',
      modified_by: '',
      revision: 1,
      status: 'posted',
      stock_source: 'central',
      currency: 'USD',
      exchange_rate_used: currencySettings.exchange_rate,
      rate_id: activeCurrencyRate.id,
      subtotal: subtotal,
      discount: discount,
      discount_type: calculatedDiscount.type,
      discount_input: calculatedDiscount.input,
      discount_reason: discountReason,
      net_total: netTotal,
      amount_received: settlement.total_received_usd,
      payment_currency: 'USD',
      payment_method: 'mixed',
      rate_syp_per_usd: '',
      equivalent_received: settlement.total_received_usd,
      change_amount: settlement.total_refunded_usd,
      net_received: settlement.net_paid_usd,
      total_received_usd: settlement.total_received_usd,
      total_refunded_usd: settlement.total_refunded_usd,
      net_paid_usd: settlement.net_paid_usd,
      balance_due_usd: balanceDue,
      financial_status: financialStatus,
      payment_detail_version: 2,
      due_date: dueDate,
      payment_term_days: paymentTermDays,
      credit_override_reason: creditOverride
        ? creditOverride.credit_override_reason : '',
      credit_status: creditOverride ? creditOverride.credit_status : null,
      credit_override_by: creditOverride
        ? creditOverride.credit_override_by : '',
      credit_override_at: creditOverride
        ? creditOverride.credit_override_at : '',
      notes: String(body.notes || '').trim(),
      payment_reference: '',
      cash_box_id: '',
      client_request_id: requestId,
    };

    const customerPriceSuggestionRecords = isWalkIn
      ? []
      : _prepareCustomerPriceSuggestionRecords_(
          {
            customer_id: customerId,
            order_id: invoiceId,
            order_number: invoiceNumber,
            currency: 'USD',
          },
          preparedItems.map(item => ({
            code: item.code,
            unit: item.unit,
            final_price: item.unit_price,
          })),
          user,
          productMap,
          'invoice'
        );

    const invoiceItemIds = [].concat(generateId('SII', preparedItems.length, true));
    const movementIds = [].concat(generateId('MOV', preparedItems.length, true));
    preparedItems.forEach(item => {
      stockChanges.push({ code: item.code, before: item.available });
      _setProductStockQuantity_(item.code, item.available - item.base_quantity);
    });
    _add('Sales_Invoices', invoice);
    invoiceAdded = true;
    if (discount > 0) {
      const discountEntry = _buildSalesDiscountEntry_({
        sourceType: 'sales_invoice',
        sourceId: invoiceId,
        invoiceId: invoiceId,
        customerId: customerId,
        customerName: String(customer.full_name || 'زبائن محل'),
        type: calculatedDiscount.type,
        input: calculatedDiscount.input,
        amount: discount,
        currency: 'USD',
        subtotal: subtotal,
        netTotal: netTotal,
        reason: discountReason,
        userId: creatorId,
        createdAt: now,
      });
      discountEntryId = _appendSalesDiscountEntry_(discountEntry) || '';
    }
    itemsAdded = true;
    preparedItems.forEach((item, index) => {
      _add('Sales_Invoice_Items', {
        item_id: invoiceItemIds[index],
        invoice_id: invoiceId,
        code: item.code,
        name_snapshot: item.name,
        unit: item.unit,
        unit_factor: item.unit_factor || 1,
        quantity: item.quantity,
        unit_price: item.unit_price,
        line_total: item.line_total,
        note: item.note,
        stock_source: 'central',
      });
    });
    movementsAdded = true;
    preparedItems.forEach((item, index) => {
      _add('Inventory_Movements', {
        movement_id: movementIds[index],
        code: item.code,
        type: 'sale',
        quantity: item.base_quantity,
        delta: -item.base_quantity,
        note: 'فاتورة مبيع ' + invoiceId,
        created_by: user.user_id,
        created_at: now,
        reference_id: invoiceId,
        is_correction: 'false',
      });
    });
    const paymentInput = {
      customer_id: customerId,
      invoice_id: invoiceId,
      seller_id: creatorRole === 'salesperson' ? creatorId : '',
      receipt_id: '',
      payment_date: invoice.invoice_date,
      created_at: now,
      user_id: user.user_id,
      client_request_id: requestPrefix,
    };
    received.forEach((line, index) => {
      const beforeKey = line.box + ':' + line.currency;
      if (!Object.prototype.hasOwnProperty.call(boxSnapshots, beforeKey)) {
        boxSnapshots[beforeKey] = _cashBoxSnapshot_(line.box, line.currency);
      }
      boxKeysChanged.push(beforeKey);
      const payment = _writeSalesPayment_(line, Object.assign({}, paymentInput, {
        action_type: 'receive',
        client_request_id: requestPrefix + ':receive:' + index,
        payment_source: 'initial',
      }));
      paymentIds.push(payment.payment_id);
    });
    refunded.forEach((line, index) => {
      const beforeKey = line.box + ':' + line.currency;
      if (!Object.prototype.hasOwnProperty.call(boxSnapshots, beforeKey)) {
        boxSnapshots[beforeKey] = _cashBoxSnapshot_(line.box, line.currency);
      }
      boxKeysChanged.push(beforeKey);
      const payment = _writeSalesPayment_(line, Object.assign({}, paymentInput, {
        action_type: 'pay',
        client_request_id: requestPrefix + ':refund:' + index,
        payment_source: 'initial',
      }));
      paymentIds.push(payment.payment_id);
    });
    _add('Sales_Invoice_Audit', {
      audit_id: generateId('AIA', 1, true),
      invoice_id: invoiceId,
      user_id: user.user_id,
      created_at: now,
      action: 'CREATE_POSTED_SALES_INVOICE',
      reason: '',
      before_json: '',
      after_json: JSON.stringify({
        invoice: invoice,
        received_lines: received,
        refunded_lines: refunded,
        credit_override_reason: creditOverride
          ? creditOverride.credit_override_reason : '',
      }),
    });
    auditAdded = true;
    if (creditOverride) {
      _sendNotificationToRoles(
        'admin',
        'تم تجاوز حد سحب زبون',
        'تم تجاوز حد السحب عند إصدار الفاتورة ' + invoiceNumber +
          'للزبون ' + customer.full_name + '. السبب: ' +
          creditOverride.credit_override_reason,
        'credit_limit.override',
        invoiceId,
        { invoice_id: invoiceId, customer_id: customerId,
          event_id: 'credit_limit.override:' + requestId, id_lock_held: true },
        true
      );
    }
    if (customerPriceSuggestionRecords.length) {
      customerPriceSuggestionsWriteStarted = true;
      _saveCustomerPriceSuggestions_(customerPriceSuggestionRecords);
    }
    if (creatorRole === 'salesperson') {
      _sendNotificationToRoles(
        'admin,accountant',
        'فاتورة مبيع جديدة',
        'أنشأ مندوب المبيعات فاتورة جديدة رقم #' + invoiceNumber + '.',
        'invoice.sales_created',
        invoiceId,
        {
          invoice_id: invoiceId,
          customer_id: customerId,
          event_id: 'sales_invoice.created:' + requestId,
          id_lock_held: true
        },
        true
      );
    }
    return {
      success: true,
      invoice_id: invoiceId,
      invoice_number: invoiceNumber,
      invoice: invoice,
      received_lines: received,
      refunded_lines: refunded,
      total_received_usd: settlement.total_received_usd,
      total_refunded_usd: settlement.total_refunded_usd,
      net_paid_usd: settlement.net_paid_usd,
      balance_due_usd: balanceDue,
      financial_status: financialStatus,
    };
  } catch (error) {
    const rollbackErrors = [];
    stockChanges.forEach(change => {
      try {
        _setProductStockQuantity_(change.code, change.before);
      } catch (rollbackError) {
        rollbackErrors.push(String(rollbackError));
      }
    });
    Array.from(new Set(boxKeysChanged)).reverse().forEach(key => {
      const parts = key.split(':');
      try {
        _restoreBoxBalance_(parts[0], parts[1], boxSnapshots[key]);
      } catch (rollbackError) {
        rollbackErrors.push(String(rollbackError));
      }
    });
    paymentIds.forEach(paymentId => {
      try {
        _deleteRowsByField_('Payments', 'payment_id', paymentId);
      } catch (rollbackError) {
        rollbackErrors.push(String(rollbackError));
      }
    });
    if (invoiceAdded) {
      try { _deleteRowsByField_('Sales_Invoices', 'invoice_id', invoiceId); }
      catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    }
    if (discountEntryId) {
      try {
        _deleteRowsByField_('Sales_Discounts', 'discount_entry_id', discountEntryId);
      } catch (rollbackError) {
        rollbackErrors.push(String(rollbackError));
      }
    }
    if (itemsAdded) {
      try { _deleteRowsByField_('Sales_Invoice_Items', 'invoice_id', invoiceId); }
      catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    }
    if (movementsAdded) {
      try { _deleteRowsByField_('Inventory_Movements', 'reference_id', invoiceId); }
      catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    }
    if (auditAdded) {
      try { _deleteRowsByField_('Sales_Invoice_Audit', 'invoice_id', invoiceId); }
      catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    }
    if (customerPriceSuggestionsWriteStarted) {
      try {
        _deleteRowsByField_(
          'Customer_Product_Prices',
          'source_id',
          invoiceId
        );
      } catch (rollbackError) {
        rollbackErrors.push(String(rollbackError));
      }
    }
    if (rollbackErrors.length) {
      Logger.log('Sales invoice v2 rollback failed for ' + invoiceId + ': ' + rollbackErrors.join('; '));
      throw _apiError(
        'SALES_ROLLBACK_FAILED',
        'تعذر التراجع الكامل عن الفاتورة؛ رقم العملية: ' + invoiceId + '، راجع سجل النظام',
        false
      );
    }
    throw error;
  } finally {
    lock.releaseLock();
  }
}

// المرتجع المعلّق/المعتمد/المسوّى أعاد المخزون أو سيعيده، فلا يُلغى الأصل دون حسمه أولاً
function _assertNoActiveSalesReturns_(invoiceId) {
  const blocking = _all('Sales_Returns').find(ret =>
    String(ret.original_invoice_id || '') === String(invoiceId) &&
    _salesReturnActiveStatus_(ret.status)
  );
  if (blocking) {
    throw _apiError(
      'INVOICE_HAS_SALES_RETURNS',
      'لا يمكن إلغاء الفاتورة لوجود مرتجع ' + blocking.return_id +
        ' بحالة ' + blocking.status + '؛ أغلق المرتجع أولاً',
      false
    );
  }
}

function _handleVoidSalesInvoice(body, user) {
  const requestedInvoice = _all('Sales_Invoices').find(row =>
    String(row.invoice_id) === String(body.invoice_id || '').trim()
  );
  if (requestedInvoice && Number(requestedInvoice.payment_detail_version) >= 2) {
    return _handleVoidSalesInvoiceV2(body, user);
  }
  return _handleVoidSalesInvoiceLegacy(body, user);
}

function _handleVoidSalesInvoiceV2(body, user) {
  _needRole(user, ['admin', 'accountant']);
  const invoiceId = String(body.invoice_id || '').trim();
  const reason = String(body.reason || '').trim();
  const requestId = String(body.client_request_id || '').trim();
  if (!invoiceId || reason.length < 3 || requestId.length < 12) {
    throw _apiError(
      'INVALID_VOID_REQUEST',
      'رقم الفاتورة وسبب الإلغاء ومعرف العملية مطلوبة',
      false
    );
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'جارٍ ترحيل عملية أخرى، حاول مجددًا', true);
  }
  const restoredStock = [];
  const movementIds = [];
  const releasedAllocationIds = [];
  let invoiceBefore = null;
  let invoiceUpdated = false;
  let auditAdded = false;
  let allocationAdded = false;
  try {
    const invoice = _all('Sales_Invoices').find(row =>
      String(row.invoice_id) === invoiceId
    );
    if (!invoice) {
      throw _apiError('INVOICE_NOT_FOUND', 'الفاتورة غير موجودة', false);
    }
    if (String(invoice.status) !== 'posted') {
      if (String(invoice.status) === 'voided' &&
          String(invoice.void_request_id || '') === requestId) {
        return { success: true, invoice_id: invoiceId, duplicate: true };
      }
      throw _apiError('INVOICE_NOT_POSTED', 'لا يمكن إلغاء فاتورة غير مرحلة', false);
    }
    const items = _all('Sales_Invoice_Items').filter(row =>
      String(row.invoice_id) === invoiceId
    );
    if (!items.length) {
      throw _apiError('INVOICE_ITEMS_MISSING', 'تفاصيل الفاتورة غير موجودة', false);
    }
    _assertNoActiveSalesReturns_(invoiceId);
    if (String(invoice.stock_source || '') !== 'central') {
      throw _apiError(
        'LEGACY_INVOICE_REVIEW_REQUIRED',
        'هذه فاتورة تاريخية بمصدر مخزون قديم؛ راجعها يدويًا قبل الإلغاء',
        false
      );
    }
    const allocations = _all('Sales_Invoice_Allocations').filter(row =>
      String(row.invoice_id) === invoiceId && Number(row.amount_usd) > 0
    );
    if (allocations.length) {
      _requireColumns_('Sales_Invoice_Allocations', [
        'receipt_id', 'invoice_id', 'customer_id', 'amount_usd',
      ]);
    }
    const now = _now();
    items.forEach(item => {
      const product = _all('Products').find(row =>
        String(row.code) === String(item.code)
      );
      if (!product) {
        throw _apiError('PRODUCT_NOT_FOUND', 'المادة غير موجودة: ' + item.code, false);
      }
      const before = Number(product.quantity || 0);
      const quantity = Number(item.quantity);
      if (!Number.isFinite(before) || !Number.isInteger(quantity) || quantity <= 0) {
        throw _apiError('INVALID_CENTRAL_STOCK', 'بيانات مخزون الفاتورة غير صالحة', false);
      }
      const baseQuantity = _baseQuantityOf_(quantity, item.unit_factor);
      restoredStock.push({ code: item.code, before: before });
      _setProductStockQuantity_(item.code, before + baseQuantity);
      const movementId = generateId('MOV', 1, true);
      _add('Inventory_Movements', {
        movement_id: movementId,
        code: item.code,
        type: 'sale_void',
        quantity: baseQuantity,
        delta: baseQuantity,
        note: 'عكس فاتورة ' + invoiceId + ': ' + reason,
        created_by: user.user_id,
        created_at: now,
        reference_id: invoiceId,
        is_correction: 'true',
      });
      movementIds.push(movementId);
    });
    allocations.forEach(allocation => {
      const release = {
        allocation_id: generateId('ALC', 1, true),
        receipt_id: allocation.receipt_id,
        invoice_id: invoiceId,
        customer_id: invoice.customer_id,
        amount_usd: -Math.abs(Number(allocation.amount_usd)),
        created_by: user.user_id,
        created_at: now,
        client_request_id: requestId + ':release:' + allocation.allocation_id,
      };
      _add('Sales_Invoice_Allocations', release);
      releasedAllocationIds.push(release.allocation_id);
    });
    allocationAdded = allocations.length > 0;
    invoiceBefore = Object.assign({}, invoice);
    invoiceUpdated = _updateByField('Sales_Invoices', 'invoice_id', invoiceId, {
      status: 'voided',
      financial_status: 'voided',
      updated_at: now,
      modified_by: user.user_id,
      revision: Number(invoice.revision || 0) + 1,
      void_request_id: requestId,
      void_reason: reason,
    });
    if (!invoiceUpdated) throw new Error('تعذر تحديث حالة الفاتورة');
    _add('Sales_Invoice_Audit', {
      audit_id: generateId('AIA', 1, true),
      invoice_id: invoiceId,
      user_id: user.user_id,
      created_at: now,
      action: 'VOID_SALES_INVOICE_KEEP_RECEIPTS_AS_CUSTOMER_CREDIT',
      reason: reason,
      before_json: JSON.stringify(invoiceBefore),
      after_json: JSON.stringify({
        status: 'voided',
        cash_refunded: false,
        stock_restored: true,
        released_allocations: allocations.length,
      }),
    });
    auditAdded = true;
    return {
      success: true,
      invoice_id: invoiceId,
      status: 'voided',
      cash_refunded: false,
      message: 'عُكس المخزون وأُلغيت تخصيصات السداد؛ بقيت المقبوضات رصيدًا دائنًا للزبون ولم يُسجل رد نقدي.',
    };
  } catch (error) {
    const rollbackErrors = [];
    restoredStock.reverse().forEach(change => {
      try { _setProductStockQuantity_(change.code, change.before); }
      catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    });
    if (movementIds.length) {
      try {
        movementIds.forEach(id =>
          _deleteRowsByField_('Inventory_Movements', 'movement_id', id)
        );
      } catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    }
    if (allocationAdded) {
      releasedAllocationIds.forEach(id => {
        try {
          _deleteRowsByField_('Sales_Invoice_Allocations', 'allocation_id', id);
        } catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      });
    }
    if (invoiceUpdated && invoiceBefore) {
      try {
        _updateByField('Sales_Invoices', 'invoice_id', invoiceId, invoiceBefore);
      } catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    }
    if (auditAdded) {
      try {
        const audits = _all('Sales_Invoice_Audit').filter(row =>
          String(row.invoice_id) === invoiceId &&
          String(row.action) === 'VOID_SALES_INVOICE_KEEP_RECEIPTS_AS_CUSTOMER_CREDIT'
        );
        audits.forEach(row =>
          _deleteRowsByField_('Sales_Invoice_Audit', 'audit_id', row.audit_id)
        );
      } catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    }
    if (rollbackErrors.length) {
      Logger.log('Sales invoice void v2 rollback failed for ' + invoiceId + ': ' + rollbackErrors.join('; '));
      throw _apiError(
        'INVOICE_VOID_ROLLBACK_FAILED',
        'تعذر التراجع الكامل عن إلغاء الفاتورة؛ رقم العملية: ' + invoiceId,
        false
      );
    }
    throw error;
  } finally {
    lock.releaseLock();
  }
}

function _handleVoidSalesInvoiceLegacy(body, user) {
  _needRole(user, ['admin', 'accountant']);
  const invoiceId = String(body.invoice_id || '').trim();
  const reason = String(body.reason || '').trim();
  if (!invoiceId || reason.length < 3) {
    throw _apiError('INVALID_VOID_REQUEST', 'رقم الفاتورة وسبب الإلغاء مطلوبان', false);
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'جارٍ ترحيل عملية أخرى، حاول مجددًا', true);
  }
  const restoredStock = [];
  const addedMovementIds = [];
  let invoiceBefore = null;
  let invoiceUpdated = false;
  let boxBefore = null;
  let boxUpdated = false;
  let refundPaymentId = '';
  let auditId = '';
  let boxId = '';
  let paymentCurrency = '';
  try {
    const invoice = _all('Sales_Invoices').find(row =>
      String(row.invoice_id) === invoiceId
    );
    if (!invoice) throw _apiError('INVOICE_NOT_FOUND', 'الفاتورة غير موجودة', false);
    if (String(invoice.status) !== 'posted') {
      throw _apiError('INVOICE_NOT_POSTED', 'لا يمكن إلغاء فاتورة غير مرحلة أو ملغاة', false);
    }
    const items = _all('Sales_Invoice_Items').filter(row =>
      String(row.invoice_id) === invoiceId
    );
    if (!items.length) throw _apiError('INVOICE_ITEMS_MISSING', 'تفاصيل الفاتورة غير موجودة', false);
    _assertNoActiveSalesReturns_(invoiceId);
    paymentCurrency = String(invoice.payment_currency || '');
    boxId = String(invoice.cash_box_id || '');
    const refundAmount = Number(invoice.net_received);
    if (!['USD', 'SYP'].includes(paymentCurrency) || !boxId ||
        !Number.isFinite(refundAmount) || refundAmount < 0) {
      throw _apiError('INVALID_INVOICE_PAYMENT', 'بيانات قبض الفاتورة غير صالحة', false);
    }
    const currentBox = _all('Boxes_Balance').find(row =>
      String(row.box_name) === boxId && String(row.currency) === paymentCurrency
    );
    boxBefore = currentBox ? Object.assign({}, currentBox) : null;
    if (refundAmount > 0 &&
        (!currentBox || Number(currentBox.balance || 0) < refundAmount)) {
      throw _apiError(
        'INSUFFICIENT_BOX_BALANCE',
        'رصيد صندوق التحصيل لا يكفي لعكس المقبوضات. يلزم تسوية الصندوق أولاً',
        false
      );
    }
    const account = _all('Users').find(row =>
      String(row.user_id) === String(invoice.seller_id)
    );
    const stockId = String(account && account.sales_stock_id || invoice.seller_id);
    const now = _now();
    items.forEach(item => {
      if (String(invoice.stock_source || '') === 'central') {
        const product = _all('Products').find(row =>
          String(row.code) === String(item.code)
        );
        if (!product) {
          throw _apiError('PRODUCT_NOT_FOUND', 'المادة غير موجودة: ' + item.code, false);
        }
        const before = Number(product.quantity || 0);
        const quantity = _baseQuantityOf_(Number(item.quantity), item.unit_factor);
        if (!Number.isFinite(before) || !Number.isFinite(quantity) || quantity <= 0) {
          throw _apiError('INVALID_CENTRAL_STOCK', 'بيانات مخزون المادة غير صالحة', false);
        }
        restoredStock.push({
          source: 'central',
          code: item.code,
          before: before,
        });
        _setProductStockQuantity_(item.code, before + quantity);
      } else {
        const current = _all('Sales_Stock').find(row =>
          String(row.user_id) === stockId && String(row.code) === String(item.code)
        );
        if (!current) {
          throw _apiError(
            'SELLER_STOCK_ROW_MISSING',
            'تعذر عكس مخزون المندوب التاريخي للمادة ' + item.code,
            false
          );
        }
        const before = Number(current.quantity || 0);
        const quantity = _baseQuantityOf_(Number(item.quantity), item.unit_factor);
        if (!Number.isFinite(before) || !Number.isFinite(quantity) || quantity <= 0) {
          throw _apiError('INVALID_SELLER_STOCK', 'رصيد المندوب التاريخي غير صالح', false);
        }
        restoredStock.push({
          source: 'legacy_seller',
          stockId: stockId,
          code: item.code,
          before: before,
        });
        _setSalesStockQuantity_(stockId, item.code, before + quantity);
      }
      const movementId = generateId('MOV', 1, true);
      _add('Inventory_Movements', {
        movement_id: movementId,
        code: item.code,
        type: 'sale_void',
        quantity: _baseQuantityOf_(Number(item.quantity), item.unit_factor),
        delta: _baseQuantityOf_(Number(item.quantity), item.unit_factor),
        note: 'عكس فاتورة ' + invoiceId + ': ' + reason,
        created_by: user.user_id,
        created_at: now,
        reference_id: invoiceId,
        is_correction: 'true',
      });
      addedMovementIds.push(movementId);
    });
    if (refundAmount > 0) {
      _ensurePaymentSourceColumn_();
      refundPaymentId = generateId('PAY', 1, true);
      _add('Payments', {
        payment_id: refundPaymentId,
        customer_id: invoice.customer_id,
        order_id: invoiceId,
        amount: refundAmount,
        currency: paymentCurrency,
        box_type: boxId,
        method: 'invoice_void_refund',
        payment_date: now,
        note: 'عكس قبض فاتورة ' + invoiceId + ': ' + reason,
        created_by: user.user_id,
        created_at: now,
        action_type: 'pay',
        payment_method: 'invoice_void_refund',
        payment_source: 'initial',
        invoice_currency: invoice.currency,
        invoice_equivalent: invoice.net_total,
        exchange_rate: invoice.rate_syp_per_usd,
        reference: invoice.payment_reference || '',
        client_request_id: invoice.client_request_id + ':void',
      });
      boxUpdated = true;
      _updateBoxBalance(boxId, paymentCurrency, refundAmount, 'pay');
    }
    invoiceBefore = Object.assign({}, invoice);
    invoiceUpdated = _updateByField('Sales_Invoices', 'invoice_id', invoiceId, {
      status: 'voided',
      updated_at: now,
      modified_by: user.user_id,
      revision: Number(invoice.revision || 0) + 1,
    });
    if (!invoiceUpdated) throw new Error('تعذر تحديث حالة الفاتورة');
    auditId = generateId('AIA', 1, true);
    _add('Sales_Invoice_Audit', {
      audit_id: auditId,
      invoice_id: invoiceId,
      user_id: user.user_id,
      created_at: now,
      action: 'VOID_POSTED_CASH_SALE',
      reason: reason,
      before_json: JSON.stringify(invoice),
      after_json: JSON.stringify({
        invoice_id: invoiceId,
        status: 'voided',
        refund_payment_id: refundPaymentId,
      }),
    });
    return { success: true, invoice_id: invoiceId, status: 'voided' };
  } catch (error) {
    const rollbackErrors = [];
    [...restoredStock].reverse().forEach(change => {
      try {
        if (change.source === 'central') {
          _setProductStockQuantity_(change.code, change.before);
        } else {
          _setSalesStockQuantity_(change.stockId, change.code, change.before);
        }
      } catch (rollbackError) {
        rollbackErrors.push(String(rollbackError));
      }
    });
    const rollbackSteps = [
      () => {
        if (boxUpdated) _restoreBoxBalance_(boxId, paymentCurrency, boxBefore);
      },
      () => {
        if (invoiceUpdated && invoiceBefore) {
          _updateByField('Sales_Invoices', 'invoice_id', invoiceId, invoiceBefore);
        }
      },
      () => {
        if (refundPaymentId) {
          _deleteRowsByField_('Payments', 'payment_id', refundPaymentId);
        }
      },
      () => {
        addedMovementIds.forEach(id =>
          _deleteRowsByField_('Inventory_Movements', 'movement_id', id)
        );
      },
      () => {
        if (auditId) _deleteRowsByField_('Sales_Invoice_Audit', 'audit_id', auditId);
      },
    ];
    rollbackSteps.forEach(step => {
      try {
        step();
      } catch (rollbackError) {
        rollbackErrors.push(String(rollbackError));
      }
    });
    if (rollbackErrors.length) {
      Logger.log('Sales invoice void rollback failed for ' + invoiceId + ': ' + rollbackErrors.join('; '));
      throw _apiError(
        'SALES_VOID_ROLLBACK_FAILED',
        'تعذر إكمال التراجع عن إلغاء الفاتورة. رقم العملية: ' + invoiceId,
        false
      );
    }
    throw error;
  } finally {
    lock.releaseLock();
  }
}

function _handleSalesSummary(body, user) {
  _needRole(user, ['admin', 'accountant', 'manager', 'salesperson']);
  const role = _normalizeRole(user.role);
  const from = body.from_date ? Date.parse(body.from_date) : -Infinity;
  const to = body.to_date ? Date.parse(body.to_date) : Infinity;
  if (isNaN(from) || isNaN(to) || from > to) {
    throw _apiError('INVALID_DATE_RANGE', 'نطاق التاريخ غير صالح', false);
  }
  const invoices = _all('Sales_Invoices').filter(invoice => {
    const date = Date.parse(invoice.invoice_date || invoice.created_at || '');
    return invoice.status === 'posted' &&
      (role !== 'salesperson' || String(invoice.seller_id) === String(user.user_id)) &&
      (!body.seller_id || String(invoice.seller_id) === String(body.seller_id)) &&
      (!body.customer_id || String(invoice.customer_id) === String(body.customer_id)) &&
      Number.isFinite(date) && date >= from && date <= to;
  });
  const totals = {};
  const receipts = {};
  const financial = { paid_usd: 0, outstanding_usd: 0, partial_count: 0, unpaid_count: 0 };
  invoices.forEach(invoice => {
    const currency = String(invoice.currency || 'USD');
    totals[currency] = (totals[currency] || 0) + Number(invoice.net_total || 0);
    const paymentCurrency = String(invoice.payment_currency || currency);
    const key = paymentCurrency + ':' + String(invoice.payment_method || 'unknown');
    receipts[key] = (receipts[key] || 0) + Number(
      invoice.net_received ?? invoice.amount_received ?? 0
    );
    const paymentSummary = _salesInvoicePaymentSummary_(invoice);
    financial.paid_usd += paymentSummary.total_paid_usd;
    financial.outstanding_usd += Math.max(0, paymentSummary.balance_due_usd);
    if (paymentSummary.financial_status === 'partial') financial.partial_count++;
    if (paymentSummary.financial_status === 'unpaid') financial.unpaid_count++;
  });
  return {
    invoices_count: invoices.length,
    sales_by_invoice_currency: totals,
    receipts_by_payment_currency_and_method: receipts,
    financial_summary_usd: financial,
  };
}

function _paymentEquivalentUsd_(payment) {
  if (String(payment.invoice_currency || '').toUpperCase() === 'USD' &&
      payment.invoice_equivalent !== '' &&
      payment.invoice_equivalent !== null &&
      payment.invoice_equivalent !== undefined) {
    const saved = Number(payment.invoice_equivalent);
    if (Number.isFinite(saved)) return saved;
  }
  const amount = Number(payment.amount);
  if (!Number.isFinite(amount)) return null;
  const currency = String(payment.currency || '').toUpperCase();
  if (currency === 'USD') return amount;
  const rate = Number(payment.exchange_rate);
  if (currency === 'SYP' && Number.isFinite(rate) && rate > 0) {
    return _roundSalesAmount_(amount / rate, 'USD');
  }
  return null;
}

function _salesInvoicePaymentSummary_(invoice, sourceData) {
  const allPayments = sourceData && Array.isArray(sourceData.Payments)
    ? sourceData.Payments
    : _all('Payments');
  const allAllocations =
    sourceData && Array.isArray(sourceData.Sales_Invoice_Allocations)
      ? sourceData.Sales_Invoice_Allocations
      : _all('Sales_Invoice_Allocations');
  const payments = allPayments.filter(payment =>
    String(payment.order_id || '') === String(invoice.invoice_id)
  );
  const allocations = allAllocations.filter(allocation =>
    String(allocation.invoice_id) === String(invoice.invoice_id)
  );
  let netPaid = 0;
  let needsReview = false;
  payments.forEach(payment => {
    const equivalent = _paymentEquivalentUsd_(payment);
    if (equivalent === null) {
      needsReview = true;
      return;
    }
    netPaid += String(payment.action_type || 'receive') === 'pay'
      ? -equivalent : equivalent;
  });
  allocations.forEach(allocation => {
    const amount = Number(allocation.amount_usd);
    if (Number.isFinite(amount)) netPaid += amount;
    else needsReview = true;
  });
  const hasInitialPaymentRows = payments.some(payment =>
    _paymentSourceOf_(payment) === 'initial'
  );
  if (!hasInitialPaymentRows && Number.isFinite(Number(invoice.net_received))) {
    const collectedSinceLegacyBalance = payments
      .filter(payment => _paymentSourceOf_(payment) !== 'initial')
      .reduce((sum, payment) => {
        const equivalent = _paymentEquivalentUsd_(payment);
        if (equivalent === null) {
          needsReview = true;
          return sum;
        }
        return sum + (String(payment.action_type || 'receive') === 'pay'
          ? -equivalent : equivalent);
      }, 0);
    const savedAllocations = allocations.reduce(
      (sum, allocation) => sum + Number(allocation.amount_usd || 0),
      0
    );
    netPaid = Number(invoice.net_received) + collectedSinceLegacyBalance + savedAllocations;
  }
  const netTotal = Number(invoice.net_total || 0);
  const balance = _roundSalesAmount_(netTotal - netPaid, 'USD');
  let financialStatus = balance <= 0.005 ? 'paid' : netPaid > 0 ? 'partial' : 'unpaid';
  if (String(invoice.status) === 'voided') financialStatus = 'voided';
  return {
    total_paid_usd: _roundSalesAmount_(netPaid, 'USD'),
    balance_due_usd: balance,
    financial_status: financialStatus,
    needs_financial_review: needsReview,
  };
}

function _salesInvoicePageSize_(value) {
  if (value === undefined || value === null || value === '') return 50;
  const size = Number(value);
  if (!Number.isInteger(size) || size < 1) {
    throw _apiError('INVALID_PAGE', 'حجم الصفحة غير صالح', false);
  }
  return Math.min(size, 200);
}

function _salesInvoicePageOffset_(value) {
  if (value === undefined || value === null || value === '') return 0;
  const offset = Number(value);
  if (!Number.isInteger(offset) || offset < 0) {
    throw _apiError('INVALID_PAGE', 'بداية الصفحة غير صالحة', false);
  }
  return offset;
}

function _groupRowsByInvoiceKey_(rows, key) {
  const groups = Object.create(null);
  rows.forEach(row => {
    const id = String(row[key] || '');
    if (!id) return;
    if (!groups[id]) groups[id] = [];
    groups[id].push(row);
  });
  return groups;
}

function _indexFirstRowsBy_(rows, key) {
  const index = Object.create(null);
  rows.forEach(row => {
    const id = String(row[key]);
    if (!(id in index)) index[id] = row;
  });
  return index;
}

function _handleListSalesInvoicesV2(body, user, options) {
  _needRole(user, ['admin', 'accountant', 'manager', 'salesperson']);
  const role = _normalizeRole(user.role);
  const query = String(body.query || '').trim().toLowerCase();
  const invoiceIdFilter = String(body.invoice_id || '').trim();
  const from = body.from_date ? Date.parse(body.from_date) : -Infinity;
  const to = body.to_date ? Date.parse(body.to_date) : Infinity;
  if (isNaN(from) || isNaN(to) || from > to) {
    throw _apiError('INVALID_DATE_RANGE', 'نطاق التاريخ غير صالح', false);
  }
  const unpaged = !!(options && options.unpaged);
  const limit = _salesInvoicePageSize_(body.limit);
  const offset = _salesInvoicePageOffset_(body.offset);
  const receiptBalances = body.receipt_balances === true;
  const customersById = _indexFirstRowsBy_(_all('Customers'), 'customer_id');
  const customerPhones = _customerPhonesForPrint_();
  const buyerPhones = _displayTextByIdForPrint_('Sales_Invoices', 'invoice_id', 'buyer_phone');
  const usersById = _indexFirstRowsBy_(_all('Users'), 'user_id');
  const invoiceShipments = _all('Shipments');
  const paymentsByOrder = _groupRowsByInvoiceKey_(_all('Payments'), 'order_id');
  const allocationsByInvoice = _groupRowsByInvoiceKey_(_all('Sales_Invoice_Allocations'), 'invoice_id');
  const itemsByInvoice = _groupRowsByInvoiceKey_(_all('Sales_Invoice_Items'), 'invoice_id');
  const shipmentSummaryByInvoice = {};
  invoiceShipments.forEach(shipment => {
    const invoiceId = String(shipment.invoice_id || '');
    if (!invoiceId) return;
    const summary = _shipmentPackageSummary_(shipment);
    if (summary === 'لا توجد طرود مسجلة') return;
    if (!shipmentSummaryByInvoice[invoiceId]) {
      shipmentSummaryByInvoice[invoiceId] = [];
    }
    shipmentSummaryByInvoice[invoiceId].push(summary);
  });
  const matched = [];
  _all('Sales_Invoices').forEach(invoice => {
    const invoiceId = String(invoice.invoice_id);
    if (role === 'salesperson' && String(invoice.seller_id) !== String(user.user_id)) return;
    if (invoiceIdFilter && invoiceId !== invoiceIdFilter) return;
    const date = Date.parse(invoice.invoice_date || invoice.created_at || '');
    const sourceData = {
      Payments: paymentsByOrder[invoiceId] || [],
      Sales_Invoice_Allocations: allocationsByInvoice[invoiceId] || [],
    };
    const summary = receiptBalances
      ? _receiptInvoiceSummary_(invoice, sourceData)
      : _salesInvoicePaymentSummary_(invoice, sourceData);
    const customer = customersById[String(invoice.customer_id)];
    const seller = usersById[String(invoice.seller_id)];
    const paymentMatches = !body.payment_method ||
      sourceData.Payments.some(payment =>
        String(payment.payment_method || payment.method || '') === String(body.payment_method)
      );
    const passes = (!body.status || String(invoice.status) === String(body.status)) &&
      (!body.financial_status ||
        summary.financial_status === String(body.financial_status)) &&
      (!body.customer_id ||
        String(invoice.customer_id) === String(body.customer_id)) &&
      (!body.seller_id || String(invoice.seller_id) === String(body.seller_id)) &&
      paymentMatches &&
      Number.isFinite(date) && date >= from && date <= to &&
      (!query || [
        invoice.invoice_number,
        invoice.invoice_id,
        invoice.customer_name,
        customer && customer.full_name,
        invoice.buyer_name,
        invoice.buyer_phone,
        invoice.payment_method,
        invoice.status,
        seller && seller.full_name,
      ].join(' ').toLowerCase().includes(query));
    if (passes) matched.push({ invoice: invoice, summary: summary, date: date });
  });
  matched.sort((a, b) => b.date - a.date);
  const total = matched.length;
  const pageRows = unpaged ? matched : matched.slice(offset, offset + limit);
  return {
    ...(receiptBalances ? { receipt_balances_version: 1 } : {}),
    invoices: pageRows.map(({ invoice, summary }) => {
      const invoiceId = String(invoice.invoice_id);
      const customer = customersById[String(invoice.customer_id)];
      const seller = usersById[String(invoice.seller_id)];
      const creator = usersById[String(invoice.created_by || invoice.seller_id)];
      const shipmentSummary = (shipmentSummaryByInvoice[invoiceId] || []).join('؛ ');
      const aging = _invoiceAging_(invoice.due_date, summary.balance_due_usd);
      const result = Object.assign({}, invoice, summary, {
        customer_name: customer ? customer.full_name : invoice.customer_name,
        phone: customer && String(invoice.customer_id) !== 'CUS-SHOP'
          ? (customerPhones[String(invoice.customer_id)] ||
            (typeof customer.phone === 'string' ? customer.phone : ''))
          : '',
        buyer_phone: buyerPhones[invoiceId] ||
          (typeof invoice.buyer_phone === 'string' ? invoice.buyer_phone : ''),
        seller_name: seller ? seller.full_name : String(invoice.seller_id || ''),
        creator_name: creator
          ? creator.full_name
          : String(invoice.created_by || invoice.seller_id || ''),
        creator_role: _normalizeRole(
          invoice.created_by_role || (creator && creator.role) || ''
        ),
        ...aging,
        shipment_summary: shipmentSummary,
        items: itemsByInvoice[invoiceId] || [],
        payments: paymentsByOrder[invoiceId] || [],
      });
      if (role === 'salesperson') {
        delete result.credit_override_reason;
        delete result.credit_override_by;
        delete result.credit_override_at;
      }
      return result;
    }),
    total: total,
    offset: unpaged ? 0 : offset,
    limit: unpaged ? total : limit,
    has_more: unpaged ? false : offset + pageRows.length < total,
  };
}

function _receiptDecimal_(value) {
  const text = String(value === null || value === undefined ? '' : value).trim();
  const match = /^([+-]?)(\d+)(?:\.(\d*))?(?:[eE]([+-]?\d+))?$/.exec(text);
  if (!match || text.length > 150) {
    throw _apiError('INVALID_FINANCIAL_AMOUNT', 'قيمة مالية غير صالحة', false);
  }
  const exponent = Number(match[4] || 0);
  if (!Number.isInteger(exponent) || Math.abs(exponent) > 100) {
    throw _apiError('INVALID_FINANCIAL_AMOUNT', 'دقة القيمة المالية غير صالحة', false);
  }
  let coefficient = BigInt((match[1] || '') + match[2] + (match[3] || ''));
  let scale = (match[3] || '').length - exponent;
  if (scale < 0) {
    coefficient *= BigInt(10) ** BigInt(-scale);
    scale = 0;
  }
  if (scale > 100) {
    throw _apiError('INVALID_FINANCIAL_AMOUNT', 'دقة القيمة المالية غير صالحة', false);
  }
  return { coefficient: coefficient, scale: scale };
}

function _receiptUnits_(value, decimals) {
  const decimal = _receiptDecimal_(value);
  const numerator = decimal.coefficient * BigInt(10) ** BigInt(decimals);
  const divisor = BigInt(10) ** BigInt(decimal.scale);
  if (numerator % divisor !== BigInt(0)) {
    throw _apiError('INVALID_FINANCIAL_AMOUNT', 'المبلغ يتجاوز دقة العملة', false);
  }
  const units = numerator / divisor;
  if (units > BigInt(Number.MAX_SAFE_INTEGER) || units < -BigInt(Number.MAX_SAFE_INTEGER)) {
    throw _apiError('INVALID_FINANCIAL_AMOUNT', 'المبلغ يتجاوز الحد المسموح', false);
  }
  return Number(units);
}

function _receiptAmount_(units, decimals) {
  const amount = units / Math.pow(10, decimals);
  if (_receiptUnits_(amount, decimals) !== units) {
    throw _apiError('INVALID_FINANCIAL_AMOUNT', 'المبلغ يتجاوز دقة التخزين المتاحة', false);
  }
  return amount;
}

function _receiptConvertedUnits_(amountUnits, amountDecimals, rateValue, usdDecimals) {
  const rate = _receiptDecimal_(rateValue);
  if (rate.coefficient <= BigInt(0)) {
    throw _apiError('INVALID_EXCHANGE_RATE', 'سعر الصرف يجب أن يكون موجبًا', false);
  }
  const numerator = BigInt(amountUnits) * BigInt(10) ** BigInt(rate.scale + usdDecimals);
  const denominator = rate.coefficient * BigInt(10) ** BigInt(amountDecimals);
  const units = (numerator + denominator / BigInt(2)) / denominator;
  if (units > BigInt(Number.MAX_SAFE_INTEGER)) {
    throw _apiError('INVALID_FINANCIAL_AMOUNT', 'المبلغ يتجاوز الحد المسموح', false);
  }
  return Number(units);
}

function _receiptDecimalSnapshot_(value) {
  if (value === null || value === undefined || value === '') return 'null';
  const rate = _receiptDecimal_(value);
  while (rate.scale > 0 && rate.coefficient % BigInt(10) === BigInt(0)) {
    rate.coefficient /= BigInt(10);
    rate.scale--;
  }
  return JSON.stringify([String(rate.coefficient), rate.scale]);
}

function _ensurePaymentSnapshotColumns_(columns) {
  const sheet = _ss().getSheetByName('Payments');
  if (!sheet || !sheet.getLastColumn()) {
    throw _apiError('SCHEMA_NOT_READY', 'ورقة حركات الدفع غير مهيأة', false);
  }
  const headers = _getHeaders('Payments');
  columns.forEach(column => {
    if (!headers.includes(column)) {
      sheet.getRange(1, sheet.getLastColumn() + 1).setValue(column);
      headers.push(column);
    }
  });
  _requireColumns_('Payments', columns);
}

function _ensureCustomerReceiptRateColumn_() {
  _ensurePaymentSnapshotColumns_(['receipt_input_rate_json']);
}

function _receiptInvoiceSummary_(invoice, sourceData) {
  try {
    const usdDecimals = _salesCurrencyDecimals_('USD');
    const sypDecimals = _salesCurrencyDecimals_('SYP');
    const payments = (sourceData ? sourceData.Payments : _all('Payments'))
      .filter(payment => String(payment.order_id || '') === String(invoice.invoice_id));
    const allocations = (sourceData
      ? sourceData.Sales_Invoice_Allocations : _all('Sales_Invoice_Allocations'))
      .filter(row => String(row.invoice_id || '') === String(invoice.invoice_id));
    const add = (left, right) => {
      const sum = left + right;
      if (!Number.isSafeInteger(sum)) {
        throw _apiError('INVALID_FINANCIAL_AMOUNT', 'رصيد الفاتورة يتجاوز الحد المسموح', false);
      }
      return sum;
    };
    const paymentUnits = payment => {
      let units;
      if (String(payment.invoice_currency || '').toUpperCase() === 'USD' &&
          payment.invoice_equivalent !== '' &&
          payment.invoice_equivalent !== null &&
          payment.invoice_equivalent !== undefined) {
        units = _receiptUnits_(payment.invoice_equivalent, usdDecimals);
      } else if (String(payment.currency || '').toUpperCase() === 'USD') {
        units = _receiptUnits_(payment.amount, usdDecimals);
      } else if (String(payment.currency || '').toUpperCase() === 'SYP') {
        units = _receiptConvertedUnits_(
          _receiptUnits_(payment.amount, sypDecimals),
          sypDecimals, payment.exchange_rate, usdDecimals
        );
      } else {
        throw _apiError('INVALID_FINANCIAL_AMOUNT', 'عملة حركة الفاتورة غير صالحة', false);
      }
      const action = String(payment.action_type || 'receive');
      if (units < 0 || !['receive', 'pay'].includes(action)) {
        throw _apiError('INVALID_FINANCIAL_AMOUNT', 'حركة الفاتورة غير صالحة', false);
      }
      return action === 'pay' ? -units : units;
    };
    const allocationUnits = allocations.reduce(
      (sum, allocation) => add(sum, _receiptUnits_(allocation.amount_usd, usdDecimals)), 0
    );
    const hasInitial = payments.some(payment =>
      _paymentSourceOf_(payment) === 'initial'
    );
    if (invoice.net_total === '' || invoice.net_total === null ||
        invoice.net_total === undefined) {
      throw _apiError('INVALID_FINANCIAL_AMOUNT', 'إجمالي الفاتورة غير متاح', false);
    }
    if (!hasInitial && invoice.net_received !== '' &&
        invoice.net_received !== null && invoice.net_received !== undefined &&
        !Number.isFinite(Number(invoice.net_received))) {
      throw _apiError('INVALID_FINANCIAL_AMOUNT', 'مقبوض الفاتورة غير صالح', false);
    }
    let paid;
    if (!hasInitial && Number.isFinite(Number(invoice.net_received))) {
      paid = _receiptUnits_(invoice.net_received || 0, usdDecimals);
      payments.filter(payment =>
        _paymentSourceOf_(payment) !== 'initial'
      ).forEach(payment => { paid = add(paid, paymentUnits(payment)); });
    } else {
      paid = payments.reduce((sum, payment) => add(sum, paymentUnits(payment)), 0);
    }
    paid = add(paid, allocationUnits);
    const balance = add(_receiptUnits_(invoice.net_total, usdDecimals), -paid);
    return {
      total_paid_usd: _receiptAmount_(paid, usdDecimals),
      balance_due_usd: _receiptAmount_(balance, usdDecimals),
      financial_status: String(invoice.status) === 'voided'
        ? 'voided' : balance <= 0 ? 'paid' : paid > 0 ? 'partial' : 'unpaid',
      needs_financial_review: false,
    };
  } catch (error) {
    Logger.log('Receipt invoice balance requires review: ' + String(error));
    return {
      total_paid_usd: null,
      balance_due_usd: null,
      financial_status: 'review',
      needs_financial_review: true,
    };
  }
}

function _handleCreateCustomerReceipt(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const requestId = String(body.client_request_id || '').trim();
  const customerId = String(body.customer_id || '').trim();
  if (requestId.length < 12 || requestId.length > 100 || !customerId) {
    throw _apiError('INVALID_RECEIPT', 'معرف العملية والزبون مطلوبان', false);
  }
  const usdDecimals = _salesCurrencyDecimals_('USD');
  const sypDecimals = _salesCurrencyDecimals_('SYP');
  if (!Array.isArray(body.received_lines)) {
    throw _apiError('INVALID_PAYMENT_LINES', 'صيغة أسطر القبض غير صالحة', false);
  }
  const normalizedInputs = body.received_lines.map(raw => {
    if (!raw || typeof raw !== 'object' || Array.isArray(raw)) {
      throw _apiError('INVALID_PAYMENT_LINE', 'سطر القبض غير صالح', false);
    }
    const currency = _salesMethodInfo_(raw.method).currency;
    const amountDecimals = currency === 'USD' ? usdDecimals : sypDecimals;
    const amountUnits = _receiptUnits_(raw.amount, amountDecimals);
    if (amountUnits <= 0) {
      throw _apiError('INVALID_FINANCIAL_AMOUNT', 'مبلغ القبض يجب أن يكون موجبًا', false);
    }
    let equivalentUnits = amountUnits;
    if (currency === 'SYP') {
      const hasEquivalent = raw.equivalent_usd !== null &&
        raw.equivalent_usd !== undefined && raw.equivalent_usd !== '';
      const hasRate = raw.exchange_rate !== null &&
        raw.exchange_rate !== undefined && raw.exchange_rate !== '';
      if (!hasEquivalent && !hasRate) {
        throw _apiError('INVALID_EXCHANGE_RATE', 'حدد المقابل أو سعر الصرف', false);
      }
      const equivalent = hasEquivalent ? _receiptUnits_(raw.equivalent_usd, usdDecimals) : null;
      const calculated = hasRate
        ? _receiptConvertedUnits_(amountUnits, amountDecimals, raw.exchange_rate, usdDecimals)
        : null;
      if (equivalent !== null && calculated !== null && equivalent !== calculated) {
        throw _apiError('EXCHANGE_VALUES_MISMATCH', 'المبلغ وسعر الصرف لا يطابقان المقابل الدولاري', false);
      }
      equivalentUnits = equivalent === null ? calculated : equivalent;
    }
    if (equivalentUnits <= 0) {
      throw _apiError('INVALID_FINANCIAL_AMOUNT', 'المقابل الدولاري يجب أن يكون موجبًا', false);
    }
    return {
      currency: currency,
      amountUnits: amountUnits,
      equivalentUnits: equivalentUnits,
      inputRateSnapshot: currency === 'SYP' ? _receiptDecimalSnapshot_(raw.exchange_rate) : '',
      normalized: Object.assign({}, raw, {
        amount: _receiptAmount_(amountUnits, amountDecimals),
        equivalent_usd: _receiptAmount_(equivalentUnits, usdDecimals),
        exchange_rate: '',
      }),
    };
  });
  const lines = _normalizeSalesPaymentLines_(normalizedInputs.map(input => input.normalized), {
    label: 'القبض',
    user: user,
    rate_override_reason: body.rate_override_reason,
  });
  lines.forEach((line, index) => {
    const input = normalizedInputs[index];
    line.amount = _receiptAmount_(input.amountUnits, input.currency === 'USD' ? usdDecimals : sypDecimals);
    line.equivalent_usd = _receiptAmount_(input.equivalentUnits, usdDecimals);
    if (input.currency === 'SYP') line.exchange_rate = line.amount / line.equivalent_usd;
  });
  if (!lines.length) {
    throw _apiError('INVALID_RECEIPT', 'أضف مبلغًا واحدًا على الأقل إلى سند القبض', false);
  }
  const totalUnits = normalizedInputs.reduce((sum, input) => {
    const total = sum + input.equivalentUnits;
    if (!Number.isSafeInteger(total)) {
      throw _apiError('INVALID_FINANCIAL_AMOUNT', 'مجموع السند يتجاوز الحد المسموح', false);
    }
    return total;
  }, 0);
  const totalUsd = _receiptAmount_(totalUnits, usdDecimals);
  if (body.allocations !== undefined && !Array.isArray(body.allocations)) {
    throw _apiError('INVALID_ALLOCATION', 'صيغة التخصيصات غير صالحة', false);
  }
  const allocations = (body.allocations || []).map(row => {
    if (!row || typeof row !== 'object' || Array.isArray(row)) {
      throw _apiError('INVALID_ALLOCATION', 'صيغة التخصيص غير صالحة', false);
    }
    const invoiceId = String(row.invoice_id || '').trim();
    const units = _receiptUnits_(row.amount_usd, usdDecimals);
    if (!invoiceId || units <= 0) {
      throw _apiError('INVALID_ALLOCATION', 'الفاتورة ومبلغ التخصيص الموجب مطلوبان', false);
    }
    return { invoice_id: invoiceId, units: units };
  });
  const requestedInvoices = new Set();
  allocations.forEach(row => {
    if (requestedInvoices.has(row.invoice_id)) {
      throw _apiError('INVALID_ALLOCATION', 'الفاتورة مكررة في التخصيص', false);
    }
    requestedInvoices.add(row.invoice_id);
  });
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'جارٍ ترحيل عملية أخرى، حاول مجددًا', true);
  }
  let receiptId = '';
  const paymentIds = [];
  const boxSnapshots = {};
  const changedBoxes = [];
  let allocationRowsAdded = false;
  let auditAdded = false;
  let pendingAudit = null;
  try {
    _ensureCustomerReceiptRateColumn_();
    receiptId = generateId('RCP', 1, true);
    const existingReceipt = _all('Payments').find(payment =>
      String(payment.receipt_id || '') === requestId ||
      String(payment.client_request_id || '').startsWith(requestId + ':')
    );
    if (existingReceipt) {
      if (String(existingReceipt.customer_id) !== customerId) {
        throw _apiError('IDEMPOTENCY_KEY_CONFLICT', 'معرف سند القبض مستخدم لزبون آخر', false);
      }
      const existingPayments = _all('Payments')
        .filter(payment =>
          String(payment.receipt_id || '') === String(existingReceipt.receipt_id || '') ||
          String(payment.client_request_id || '').startsWith(requestId + ':')
        );
      if (existingPayments.some(payment =>
        String(payment.currency || '').toUpperCase() === 'SYP' &&
        !payment.receipt_input_rate_json
      )) {
        throw _apiError(
          'RECEIPT_REQUIRES_RECONCILIATION',
          'لا يتوفر سعر الصرف الأصلي للسند السابق؛ راجع السندات مع المسؤول',
          false
        );
      }
      const existingTotal = existingPayments.reduce((sum, payment) =>
        sum + _receiptUnits_(payment.invoice_equivalent, usdDecimals), 0);
      const existingAllocations = _all('Sales_Invoice_Allocations')
        .filter(row =>
          String(row.receipt_id || '') === String(existingReceipt.receipt_id || '')
        )
        .reduce((map, row) => {
          const invoiceId = String(row.invoice_id || '');
          map[invoiceId] = (map[invoiceId] || 0) +
            _receiptUnits_(row.amount_usd, usdDecimals);
          return map;
        }, {});
      const requestedAllocations = {};
      allocations.forEach(row => {
        requestedAllocations[row.invoice_id] = row.units;
      });
      const linesMatch = existingPayments.length === lines.length &&
        lines.every((line, index) => {
          const payment = existingPayments.find(entry =>
            String(entry.client_request_id || '') === requestId + ':' + index
          );
          if (!payment) return false;
          const decimals = line.currency === 'USD' ? usdDecimals : sypDecimals;
          return String(payment.box_type || '') === String(line.box || '') &&
            String(payment.currency || '').toUpperCase() === String(line.currency || '').toUpperCase() &&
            String(payment.payment_method || payment.method || '') === String(line.method || '') &&
            String(payment.reference || '') === String(_sheetLiteralText_(line.reference || '')) &&
            String(payment.note || '') === String(_sheetLiteralText_(line.note || body.note || '')) &&
            (line.currency !== 'SYP' ||
              String(payment.receipt_input_rate_json) === normalizedInputs[index].inputRateSnapshot) &&
            _receiptUnits_(payment.amount, decimals) === normalizedInputs[index].amountUnits &&
            _receiptUnits_(payment.invoice_equivalent, usdDecimals) === normalizedInputs[index].equivalentUnits;
        });
      const allocationsMatch =
        Object.keys(existingAllocations).length ===
          Object.keys(requestedAllocations).length &&
        Object.keys(requestedAllocations).every(invoiceId =>
          existingAllocations[invoiceId] === requestedAllocations[invoiceId]
        );
      if (existingTotal !== totalUnits || !linesMatch || !allocationsMatch) {
        throw _apiError(
          'IDEMPOTENCY_KEY_CONFLICT',
          'معرف سند القبض مستخدم لزبون أو مبالغ وتخصيصات مختلفة',
          false
        );
      }
      return {
        success: true,
        receipt_id: existingReceipt.receipt_id || existingReceipt.payment_id,
        duplicate: true,
      };
    }
    const customer = _all('Customers').find(row =>
      String(row.customer_id) === customerId &&
      !['inactive', 'deleted'].includes(String(row.status || '').toLowerCase())
    );
    if (!customer || customerId === 'CUS-SHOP') {
      throw _apiError(
        'CUSTOMER_REQUIRED',
        'سند القبض المستقل يتطلب سجل زبون محددًا، ولا يسجل على «زبائن محل»',
        false
      );
    }
    _requireColumns_('Payments', ['receipt_id', 'invoice_equivalent']);
    _requireColumns_('Sales_Invoice_Allocations', [
      'receipt_id', 'invoice_id', 'customer_id', 'amount_usd',
    ]);
    let allocationTotalUnits = 0;
    const validAllocations = allocations.map(row => {
      const invoiceId = row.invoice_id;
      const invoice = _all('Sales_Invoices').find(entry =>
        String(entry.invoice_id) === invoiceId &&
        String(entry.customer_id) === customerId &&
        String(entry.status) === 'posted' &&
        String(entry.currency || '').toUpperCase() === 'USD'
      );
      if (!invoice) {
        throw _apiError('INVALID_ALLOCATION', 'الفاتورة المحددة لا تخص هذا الزبون أو ليست قابلة للتخصيص', false);
      }
      const summary = _receiptInvoiceSummary_(invoice);
      if (summary.needs_financial_review ||
          row.units > _receiptUnits_(summary.balance_due_usd, usdDecimals)) {
        throw _apiError('ALLOCATION_EXCEEDS_BALANCE', 'التخصيص يتجاوز الرصيد المستحق على الفاتورة', false);
      }
      allocationTotalUnits += row.units;
      if (!Number.isSafeInteger(allocationTotalUnits)) {
        throw _apiError('INVALID_FINANCIAL_AMOUNT', 'مجموع التخصيص يتجاوز الحد المسموح', false);
      }
      return row;
    });
    if (allocationTotalUnits > totalUnits) {
      throw _apiError('ALLOCATION_EXCEEDS_RECEIPT', 'مجموع التخصيص يتجاوز قيمة سند القبض', false);
    }
    const unapplied = _receiptAmount_(totalUnits - allocationTotalUnits, usdDecimals);
    if (totalUnits > allocationTotalUnits && body.confirm_customer_credit !== true) {
      throw _apiError(
        'CUSTOMER_CREDIT_CONFIRMATION_REQUIRED',
        'يوجد مبلغ غير مخصص؛ أكد تسجيله رصيدًا دائنًا للزبون',
        false
      );
    }
    const now = _now();
    const paymentRecords = [];
    lines.forEach((line, index) => {
      const key = line.box + ':' + line.currency;
      if (!Object.prototype.hasOwnProperty.call(boxSnapshots, key)) {
        boxSnapshots[key] = _cashBoxSnapshot_(line.box, line.currency);
      }
      changedBoxes.push(key);
      const payment = _writeSalesPayment_(line, {
        customer_id: customerId,
        invoice_id: '',
        receipt_id: receiptId,
        payment_date: String(body.payment_date || now),
        created_at: now,
        user_id: user.user_id,
        action_type: 'receive',
        balance_decimals: line.currency === 'USD' ? usdDecimals : sypDecimals,
        note: String(body.note || '').trim(),
        client_request_id: requestId + ':' + index,
        payment_source: 'credit',
        receipt_input_rate_json: normalizedInputs[index].inputRateSnapshot,
      });
      paymentIds.push(payment.payment_id);
      paymentRecords.push(payment);
    });
    let lineIndex = 0;
    let remainingOnLine = normalizedInputs[0].equivalentUnits;
    validAllocations.forEach(allocation => {
      let allocationRemaining = allocation.units;
      while (allocationRemaining > 0) {
        const payment = paymentRecords[lineIndex];
        if (!payment) {
          throw _apiError('ALLOCATION_EXCEEDS_RECEIPT', 'تعذر ربط التخصيص بحركات السند', false);
        }
        const part = Math.min(allocationRemaining, remainingOnLine);
        allocationRowsAdded = true;
        _add('Sales_Invoice_Allocations', {
          allocation_id: generateId('ALC', 1, true),
          receipt_id: receiptId,
          invoice_id: allocation.invoice_id,
          customer_id: customerId,
          amount_usd: _receiptAmount_(part, usdDecimals),
          created_by: user.user_id,
          created_at: now,
          client_request_id: requestId,
        });
        allocationRemaining -= part;
        remainingOnLine -= part;
        if (remainingOnLine === 0) {
          lineIndex++;
          remainingOnLine = lineIndex < normalizedInputs.length
            ? normalizedInputs[lineIndex].equivalentUnits : 0;
        }
      }
    });
    pendingAudit = {
      action: 'CREATE_CUSTOMER_RECEIPT',
      entity: 'Payments',
      entity_id: receiptId,
      entity_label: customer.customer_name || customerId,
      new_value: JSON.stringify({
        customer_id: customerId,
        total_usd: totalUsd,
        unapplied_credit_usd: unapplied,
        request_id: requestId,
      }),
    };
    auditAdded = true;
    return {
      success: true,
      receipt_id: receiptId,
      payment_ids: paymentIds,
      total_usd: totalUsd,
      unapplied_credit_usd: unapplied,
    };
  } catch (error) {
    const rollbackErrors = [];
    if (error && error.code === 'PAYMENT_ROLLBACK_FAILED') {
      rollbackErrors.push(String(error.message));
    }
    Array.from(new Set(changedBoxes)).reverse().forEach(key => {
      const parts = key.split(':');
      try { _restoreBoxBalance_(parts[0], parts[1], boxSnapshots[key]); }
      catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    });
    paymentIds.forEach(paymentId => {
      try { _deleteRowsByField_('Payments', 'payment_id', paymentId); }
      catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    });
    if (allocationRowsAdded) {
      try { _deleteRowsByField_('Sales_Invoice_Allocations', 'receipt_id', receiptId); }
      catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    }
    if (auditAdded) {
      pendingAudit = {
        action: 'ROLLBACK',
        entity: 'Payments',
        entity_id: String(receiptId || ''),
        status: 'failed',
        notes: 'تم التراجع عن عملية بعد فشل جزئي',
      };
    }
    if (rollbackErrors.length) {
      Logger.log('Customer receipt rollback failed for ' + receiptId + ': ' + rollbackErrors.join('; '));
      throw _apiError('RECEIPT_ROLLBACK_FAILED', 'تعذر التراجع الكامل عن سند القبض؛ رقم السند: ' + receiptId, false);
    }
    throw error;
  } finally {
    lock.releaseLock();
    _writeAuditAfterUnlock_(pendingAudit, user);
  }
}

function _handleSalesReturnRequireRole_(user) {
  try {
    _needRole(user, ['admin', 'accountant', 'manager']);
  } catch (err) {
    throw _apiError('FORBIDDEN', err.message, false);
  }
}

function _salesReturnActiveStatus_(status) {
  return ['pending_approval', 'approved', 'settled'].indexOf(String(status || '').toLowerCase()) >= 0;
}

function _salesReturnRows_(name) {
  return _all(name);
}

function _salesReturnInvalid_(message) {
  return _apiError('SALES_RETURN_INVALID', message, false);
}

function _salesReturnFind_(sheetName, field, value) {
  var rows = _salesReturnRows_(sheetName);
  for (var i = 0; i < rows.length; i++) {
    if (String(rows[i][field] || '') === String(value || '')) return rows[i];
  }
  return null;
}

function _salesReturnRequireSchema_() {
  [
    'Sales_Returns',
    'Sales_Return_Items',
    'Sales_Return_Allocations',
    'Sales_Invoice_Items',
    'Sales_Invoice_Allocations',
    'Sales_Invoice_Audit',
    'Payments',
    'Boxes_Balance',
    'Inventory_Movements',
  ].forEach(function(name) {
    _requireColumns_(name, H[name]);
  });
}

function _salesReturnAppendAudit_(user, invoiceId, returnId, action, before, after, reason, auditId) {
  auditId = auditId || generateId('AIA', 1, true);
  _add('Sales_Invoice_Audit', {
    audit_id: auditId,
    invoice_id: invoiceId,
    return_id: returnId,
    action: action,
    reason: reason || '',
    user_id: user && (user.username || user.user_id) || '',
    created_at: new Date().toISOString(),
    before_json: JSON.stringify(before || {}),
    after_json: JSON.stringify(after || {})
  });
  return auditId;
}

function _salesReturnMoneyMinor_(value, currency) {
  var configuredDecimals = _salesCurrencyDecimals_(currency || 'USD');
  return Math.round((Number(value) || 0) * Math.pow(10, configuredDecimals));
}

function _salesReturnSource_(sourceType, sourceId) {
  var type = String(sourceType || '').toLowerCase();
  if (['order', 'sales_invoice', 'cash_sale'].indexOf(type) < 0) {
    throw _salesReturnInvalid_('نوع مصدر المرتجع غير مدعوم');
  }
  if (type === 'order') {
    var order = _salesReturnFind_('Orders', 'order_id', sourceId);
    if (!order || !_isSalesReturnableOrder_(order)) {
      throw _salesReturnInvalid_('الطلب غير مرحّل ماليًا أو ملغى أو غير متاح للإرجاع');
    }
    if (String(order.currency || 'USD').toUpperCase() !== 'USD') {
      throw _salesReturnInvalid_('المرتجعات متاحة حاليًا للطلبات المسجلة بالدولار فقط');
    }
    var orderItems = _salesReturnRows_('Order_Items')
      .filter(function(item) { return String(item.order_id || '') === String(sourceId); })
      .map(function(item) {
        var quantityValue = item.quantity_approved !== '' && item.quantity_approved != null
          ? Number(item.quantity_approved)
          : Number(item.quantity_requested);
        var priceValue = item.final_price !== '' && item.final_price != null
          ? Number(item.final_price)
          : Number(item.display_price_snapshot);
        var quantity = isFinite(quantityValue) ? quantityValue : 0;
        var price = isFinite(priceValue) ? priceValue : 0;
        var lineTotal = item.total_price !== '' && item.total_price != null &&
            isFinite(Number(item.total_price))
          ? Number(item.total_price)
          : quantity * price;
        return Object.assign({}, item, {
          item_id: item.item_id,
          quantity: quantity,
          unit_price: price,
          line_total: lineTotal,
        });
      });
    if (!orderItems.length) throw new Error('لا توجد بنود صالحة في الطلب');
    var subtotal = order.subtotal !== '' && order.subtotal != null
      ? Number(order.subtotal)
      : NaN;
    if (!isFinite(subtotal)) {
      subtotal = orderItems.reduce(function(sum, item) {
        return sum + Number(item.line_total || 0);
      }, 0);
    }
    return {
      source_type: 'order',
      source_id: String(sourceId),
      invoice_id: '',
      order_id: String(sourceId),
      invoice_number: String(order.order_number || sourceId),
      customer_id: String(order.customer_id || ''),
      customer_name: String(order.customer_name || ''),
      status: 'posted',
      currency: String(order.currency || 'USD'),
      subtotal: subtotal,
      discount: Number(order.discount || 0),
      net_total: _orderNetTotalUsd_(order, _salesReturnRows_('Order_Items')),
      balance_due_usd: _salesReturnOrderBalance_(order),
      source_date: String(order.financial_posted_at || order.created_at || ''),
      stock_source: 'central',
      seller_id: '',
      items: orderItems,
    };
  }

  var invoice = _salesReturnFind_('Sales_Invoices', 'invoice_id', sourceId);
  if (!invoice || String(invoice.status || '').toLowerCase() !== 'posted') {
    throw _salesReturnInvalid_('الفاتورة غير موجودة أو ملغاة');
  }
  if (String(invoice.approval_status || 'approved').toLowerCase() !== 'approved') {
    throw _salesReturnInvalid_('لا يمكن إرجاع فاتورة غير معتمدة');
  }
  if (String(invoice.currency || 'USD').toUpperCase() !== 'USD') {
    throw _salesReturnInvalid_('المرتجعات متاحة حاليًا لفواتير الدولار فقط');
  }
  var invoiceItems = _salesReturnRows_('Sales_Invoice_Items')
    .filter(function(item) { return String(item.invoice_id || '') === String(sourceId); });
  if (!invoiceItems.length) throw _salesReturnInvalid_('لا توجد بنود صالحة في الفاتورة');
  return {
    source_type: String(invoice.customer_id) === 'CUS-SHOP'
      ? 'cash_sale'
      : 'sales_invoice',
    source_id: String(sourceId),
    invoice_id: String(sourceId),
    order_id: '',
    invoice_number: String(invoice.invoice_number || sourceId),
    customer_id: String(invoice.customer_id || ''),
    customer_name: String(invoice.customer_name || ''),
    status: invoice.status,
    currency: invoice.currency,
    subtotal: Number(invoice.subtotal || 0),
    discount: Number(invoice.discount || 0),
    net_total: Number(invoice.net_total || 0),
    balance_due_usd: _salesInvoicePaymentSummary_(invoice).balance_due_usd,
    source_date: String(invoice.invoice_date || invoice.created_at || ''),
    stock_source: String(invoice.stock_source || 'central'),
    seller_id: String(invoice.seller_id || ''),
    items: invoiceItems,
  };
}

function _salesReturnOrderBalance_(order) {
  var total = _orderNetTotalUsd_(order, _salesReturnRows_('Order_Items'));
  if (total === null) return 0;
  var netPaid = _salesReturnRows_('Payments').filter(function(payment) {
    return String(payment.order_id || '') === String(order.order_id);
  }).reduce(function(sum, payment) {
    var equivalent = _paymentEquivalentUsd_(payment);
    if (equivalent === null) return sum;
    return sum + (String(payment.action_type || 'receive') === 'pay'
      ? -equivalent
      : equivalent);
  }, 0);
  var returns = _salesReturnRows_('Sales_Returns').filter(function(ret) {
    return String(ret.original_order_id || '') === String(order.order_id) &&
      ['approved', 'settled'].indexOf(String(ret.status || '').toLowerCase()) >= 0;
  }).reduce(function(sum, ret) {
    return sum + Number(ret.net_total || 0);
  }, 0);
  return _roundSalesAmount_(Math.max(0, total - netPaid - returns), 'USD');
}

function _salesReturnMatchesSource_(ret, sourceType, sourceId) {
  if (sourceType === 'order') {
    return String(ret.original_order_id || '') === String(sourceId);
  }
  return !ret.original_order_id &&
    String(ret.original_invoice_id || '') === String(sourceId);
}

function _isSalesReturnableOrder_(order) {
  const status = String(order.status || '').trim().toLowerCase();
  if (['cancelled', 'canceled', 'deleted'].indexOf(status) >= 0) return false;
  return _isOrderFinanciallyPosted_(order);
}

function _salesReturnNetSoldBase_(sourceId, code) {
  let sold = 0;
  let reversed = 0;
  _salesReturnRows_('Inventory_Movements').forEach(function(movement) {
    if (String(movement.reference_id || '') !== String(sourceId) ||
        String(movement.code || '') !== String(code)) return;
    const quantity = Number(movement.quantity) || 0;
    const isCorrection = String(movement.is_correction || '').toLowerCase() === 'true';
    if (String(movement.type) === 'sale' && !isCorrection) {
      sold += quantity;
    } else if (isCorrection || ['correction', 'sale_void'].indexOf(String(movement.type)) >= 0) {
      reversed += quantity;
    }
  });
  return { sold: sold, net: sold - reversed };
}

function _salesReturnRestockedBase_(sourceType, sourceId, code) {
  const returnIds = {};
  _salesReturnRows_('Sales_Returns').forEach(function(ret) {
    if (_salesReturnMatchesSource_(ret, sourceType, sourceId)) {
      returnIds[String(ret.return_id)] = true;
    }
  });
  return _salesReturnRows_('Inventory_Movements').reduce(function(sum, movement) {
    if (String(movement.type) !== 'sales_return' ||
        String(movement.code || '') !== String(code) ||
        !returnIds[String(movement.reference_id || '')]) return sum;
    return sum + (Number(movement.quantity) || 0);
  }, 0);
}

function _handleListSalesReturnSources_(body, user) {
  _handleSalesReturnRequireRole_(user);
  _salesReturnRequireSchema_();
  var invoices = _handleListSalesInvoicesV2({ status: 'posted' }, user, { unpaged: true }).invoices
    .filter(function(invoice) {
      return String(invoice.currency || 'USD').toUpperCase() === 'USD' &&
        String(invoice.approval_status || 'approved').toLowerCase() === 'approved' &&
        Array.isArray(invoice.items) && invoice.items.length;
    }).map(function(invoice) {
      var source = _salesReturnSource_('sales_invoice', invoice.invoice_id);
      source.source_type = String(invoice.customer_id) === 'CUS-SHOP'
        ? 'cash_sale'
        : 'sales_invoice';
      return source;
    });
  var orders = _salesReturnRows_('Orders').filter(function(order) {
    return _isSalesReturnableOrder_(order) &&
      String(order.currency || 'USD').toUpperCase() === 'USD' &&
      _salesReturnRows_('Order_Items').some(function(item) {
        return String(item.order_id || '') === String(order.order_id);
      });
  }).map(function(order) {
    return _salesReturnSource_('order', order.order_id);
  });
  return { success: true, sources: invoices.concat(orders) };
}

function _salesReturnAllocateMinor_(total, weights) {
  var weightTotal = weights.reduce(function(sum, item) { return sum + Math.max(0, item.weight); }, 0);
  if (!total || !weightTotal) return weights.map(function() { return 0; });
  var parts = weights.map(function(item, index) {
    var exact = total * Math.max(0, item.weight) / weightTotal;
    return { index: index, amount: Math.floor(exact), fraction: exact - Math.floor(exact) };
  });
  var remainder = total - parts.reduce(function(sum, item) { return sum + item.amount; }, 0);
  parts.slice().sort(function(a, b) { return b.fraction - a.fraction || a.index - b.index; })
    .slice(0, remainder).forEach(function(item) { parts[item.index].amount++; });
  return parts.map(function(item) { return item.amount; });
}

function _handleCreateSalesReturn_(body, user) {
  _handleSalesReturnRequireRole_(user);
  _salesReturnRequireSchema_();
  var sourceType = String(body.source_type ||
    (body.original_order_id ? 'order' : 'sales_invoice')).toLowerCase();
  var sourceId = String(body.source_id || body.original_order_id ||
    body.original_invoice_id || body.invoice_id || '').trim();
  var requestId = String(body.client_request_id || '').trim();
  var requestedItems = Array.isArray(body.items) ? body.items : [];
  if (!sourceId || requestId.length < 12 || !requestedItems.length) {
    throw _salesReturnInvalid_('بيانات المرتجع غير مكتملة');
  }
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw _apiError('BUSY', 'النظام مشغول، يرجى المحاولة مجددًا', true);
  try {
    var old = _salesReturnFind_('Sales_Returns', 'client_request_id', requestId);
    if (old) return { success: true, duplicate: true, return: old };

    var source = _salesReturnSource_(sourceType, sourceId);
    var invoiceItems = source.items;

    var allReturns = _salesReturnRows_('Sales_Returns');
    var allReturnItems = _salesReturnRows_('Sales_Return_Items');
    var previousItems = allReturnItems.filter(function(item) {
      var parent = allReturns.find(function(ret) { return String(ret.return_id) === String(item.return_id); });
      return parent && _salesReturnActiveStatus_(parent.status) &&
        _salesReturnMatchesSource_(parent, sourceType, sourceId);
    });
    var approvedItems = allReturnItems.filter(function(item) {
      var parent = allReturns.find(function(ret) { return String(ret.return_id) === String(item.return_id); });
      return parent && ['approved', 'settled'].indexOf(String(parent.status || '').toLowerCase()) >= 0 &&
        _salesReturnMatchesSource_(parent, sourceType, sourceId);
    });
    var approvedQty = {};
    var reservedQty = {};
    previousItems.forEach(function(item) {
      reservedQty[String(item.original_item_id)] = (reservedQty[String(item.original_item_id)] || 0) +
        (Number(item.quantity) || 0);
    });
    approvedItems.forEach(function(item) {
      approvedQty[String(item.original_item_id)] = (approvedQty[String(item.original_item_id)] || 0) +
        (Number(item.quantity) || 0);
    });
    var requestedById = {};
    requestedItems.forEach(function(item) {
      var itemId = String(item.original_item_id || item.item_id || '').trim();
      var quantity = Number(item.quantity);
      if (!itemId || !isFinite(quantity) || quantity <= 0 || requestedById[itemId]) {
        throw _salesReturnInvalid_('توجد كمية غير صالحة أو بند مكرر في المرتجع');
      }
      requestedById[itemId] = { quantity: quantity, disposition: String(item.disposition || 'inspection') };
      if (['restock', 'damaged', 'inspection'].indexOf(requestedById[itemId].disposition) < 0) {
        throw new Error('حالة البضاعة غير صالحة');
      }
    });
    var prepared = [];
    Object.keys(requestedById).forEach(function(itemId) {
      var original = invoiceItems.find(function(item) { return String(item.item_id) === itemId; });
      if (!original) throw _salesReturnInvalid_('بند المرتجع لا يتبع الفاتورة المحددة');
      var originalQty = Number(original.quantity) || 0;
      var soldLineMinor = _salesReturnMoneyMinor_(original.line_total);
      var priorQty = approvedQty[itemId] || 0;
      var remaining = Math.max(0, originalQty - (reservedQty[itemId] || 0));
      var quantity = requestedById[itemId].quantity;
      if (quantity - remaining > 0.000001) throw _salesReturnInvalid_('الكمية المطلوبة تتجاوز المتبقي القابل للإرجاع');
      var cumulativeQty = priorQty + quantity;
      var cumulativeGross = cumulativeQty >= originalQty - 0.000001 ? soldLineMinor :
        Math.round(soldLineMinor * cumulativeQty / originalQty);
      var priorGross = approvedItems.filter(function(item) {
        return String(item.original_item_id) === itemId;
      }).reduce(function(sum, item) { return sum + _salesReturnMoneyMinor_(item.gross_amount); }, 0);
      var gross = cumulativeGross - priorGross;
      prepared.push({
        original: original,
        quantity: quantity,
        grossMinor: gross,
        disposition: requestedById[itemId].disposition
      });
    });
    if (prepared.some(function(item) { return item.grossMinor <= 0; })) {
      throw _salesReturnInvalid_('قيمة المرتجع أقل من أصغر وحدة نقدية');
    }
    var invoiceSubtotalMinor = _salesReturnMoneyMinor_(source.subtotal);
    var invoiceDiscountMinor = _salesReturnMoneyMinor_(source.discount);
    var approvedGrossMinor = approvedItems.reduce(function(sum, item) {
      return sum + _salesReturnMoneyMinor_(item.gross_amount);
    }, 0);
    var requestedGrossMinor = prepared.reduce(function(sum, item) { return sum + item.grossMinor; }, 0);
    var discountTarget = requestedGrossMinor + approvedGrossMinor >= invoiceSubtotalMinor ?
      invoiceDiscountMinor : Math.round(invoiceDiscountMinor *
        (requestedGrossMinor + approvedGrossMinor) / Math.max(1, invoiceSubtotalMinor));
    var approvedDiscountMinor = allReturns.filter(function(ret) {
      return _salesReturnMatchesSource_(ret, sourceType, sourceId) &&
        ['approved', 'settled'].indexOf(String(ret.status || '').toLowerCase()) >= 0;
    }).reduce(function(sum, ret) { return sum + _salesReturnMoneyMinor_(ret.discount_allocated); }, 0);
    var discountToAllocate = Math.max(0, discountTarget - approvedDiscountMinor);
    if (discountToAllocate > requestedGrossMinor) {
      throw _salesReturnInvalid_('الحسم الموزع على المرتجع تجاوز إجمالي البنود');
    }
    var discountParts = _salesReturnAllocateMinor_(discountToAllocate, prepared.map(function(item) {
      return { weight: item.grossMinor };
    }));
    var netMinor = 0;
    prepared.forEach(function(item, index) {
      item.discountMinor = discountParts[index];
      item.netMinor = item.grossMinor - item.discountMinor;
      netMinor += item.netMinor;
    });
    if (netMinor <= 0) throw _salesReturnInvalid_('صافي المرتجع يجب أن يكون أكبر من صفر');

    var returnId = generateId(SALES_RETURN_ID_PREFIXES_.return, 1, true);
    var now = new Date().toISOString();
    var scale = Math.pow(10, _salesCurrencyDecimals_('USD'));
    var header = {
      return_id: returnId,
      source_type: source.source_type,
      original_invoice_id: source.invoice_id,
      original_order_id: source.order_id,
      invoice_number: source.invoice_number,
      customer_id: source.customer_id,
      customer_name: source.customer_name,
      return_date: now, status: 'pending_approval', reason: String(body.reason || '').trim(),
      note: String(body.note || '').trim(), currency: 'USD', subtotal: requestedGrossMinor / scale,
      discount_allocated: discountToAllocate / scale, net_total: netMinor / scale,
      settlement_method: '', client_request_id: requestId,
      created_by: user && (user.username || user.user_id) || '', updated_at: now
    };
    if (!header.reason) throw _salesReturnInvalid_('سبب الإرجاع مطلوب');
    var itemIdsAdded = [];
    var headerAdded = false;
    try {
      _add('Sales_Returns', header);
      headerAdded = true;
      prepared.forEach(function(item) {
        var original = item.original;
        var itemId = generateId(SALES_RETURN_ID_PREFIXES_.item, 1, true);
        _add('Sales_Return_Items', {
          return_item_id: itemId, return_id: returnId,
          original_item_id: original.item_id, code: original.code || '',
          name_snapshot: original.name_snapshot || original.name || '', unit: original.unit || '',
          unit_factor: Number(original.unit_factor) || 1, original_quantity: Number(original.quantity) || 0,
          previously_returned_quantity: approvedQty[String(original.item_id)] || 0,
          quantity: item.quantity, unit_price: Number(original.unit_price) || 0,
          gross_amount: item.grossMinor / scale,
          discount_allocated: item.discountMinor / scale,
          net_amount: item.netMinor / scale,
          disposition: item.disposition, received_quantity: 0
        });
        itemIdsAdded.push(itemId);
      });
      _salesReturnAppendAudit_(user, sourceId, returnId, 'return_created', {}, header, header.reason);
    } catch (error) {
      var rollbackErrors = [];
      try { itemIdsAdded.forEach(function(id) { _deleteRowsByField_('Sales_Return_Items', 'return_item_id', id); }); }
      catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      if (headerAdded) {
        try { _deleteRowsByField_('Sales_Returns', 'return_id', returnId); }
        catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      }
      try { _deleteRowsByField_('Sales_Invoice_Audit', 'return_id', returnId); }
      catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      if (rollbackErrors.length) {
        Logger.log('Sales return create rollback failed for ' + returnId + ': ' + rollbackErrors.join('; '));
        throw _apiError('SALES_RETURN_ROLLBACK_FAILED',
          'تعذر التراجع الكامل عن إنشاء المرتجع. رقم المرتجع: ' + returnId, false);
      }
      throw error;
    }
    return { success: true, return: header };
  } finally {
    lock.releaseLock();
  }
}

function _handleUpdateSalesReturn_(body, user) {
  _handleSalesReturnRequireRole_(user);
  _salesReturnRequireSchema_();
  var returnId = String(body.return_id || '').trim();
  var expectedUpdatedAt = String(body.expected_updated_at || '').trim();
  var reason = String(body.reason || '').trim();
  var requestedItems = Array.isArray(body.items) ? body.items : [];
  if (!returnId || !expectedUpdatedAt || !reason || !requestedItems.length) {
    throw _apiError('INVALID_SALES_RETURN', 'بيانات تعديل المرتجع غير مكتملة', false);
  }

  var lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw _apiError('BUSY', 'النظام مشغول، يرجى المحاولة مجددًا', true);
  try {
    var current = _salesReturnFind_('Sales_Returns', 'return_id', returnId);
    if (!current) throw _apiError('SALES_RETURN_NOT_FOUND', 'المرتجع غير موجود', false);
    if (String(current.status || '').toLowerCase() !== 'pending_approval') {
      throw _apiError(
        'SALES_RETURN_NOT_EDITABLE',
        'لا يمكن تعديل المرتجع بعد اعتماده أو رفضه',
        false
      );
    }
    if (String(current.updated_at || '') !== expectedUpdatedAt) {
      throw _apiError(
        'SALES_RETURN_CONFLICT',
        'تغير المرتجع منذ فتحه؛ حدّث الصفحة ثم أعد المحاولة',
        true
      );
    }
    if (_salesReturnRows_('Sales_Return_Allocations').some(function(row) {
      return String(row.return_id || '') === returnId;
    })) {
      throw _apiError(
        'SALES_RETURN_HAS_SETTLEMENT',
        'لا يمكن تعديل مرتجع له حركات تسوية مسجلة',
        false
      );
    }

    var oldItems = _salesReturnRows_('Sales_Return_Items').filter(function(item) {
      return String(item.return_id || '') === returnId;
    }).map(function(item) { return Object.assign({}, item); });
    if (oldItems.some(function(item) { return Number(item.received_quantity || 0) > 0; })) {
      throw _apiError(
        'SALES_RETURN_HAS_RECEIPTS',
        'لا يمكن تعديل مرتجع تم استلام جزء من بضاعته',
        false
      );
    }

    var sourceType = String(current.source_type ||
      (current.original_order_id ? 'order' : 'sales_invoice')).toLowerCase();
    var sourceId = String(current.original_order_id ||
      current.original_invoice_id || '').trim();
    if (!sourceId) {
      throw _apiError('SALES_RETURN_SOURCE_MISSING', 'مصدر المرتجع غير صالح', false);
    }
    var source = _salesReturnSource_(sourceType, sourceId);
    var allReturns = _salesReturnRows_('Sales_Returns');
    var allReturnItems = _salesReturnRows_('Sales_Return_Items');
    var previousItems = allReturnItems.filter(function(item) {
      var parent = allReturns.find(function(ret) {
        return String(ret.return_id) === String(item.return_id);
      });
      return String(item.return_id) !== returnId &&
        parent && _salesReturnActiveStatus_(parent.status) &&
        _salesReturnMatchesSource_(parent, sourceType, sourceId);
    });
    var approvedItems = allReturnItems.filter(function(item) {
      var parent = allReturns.find(function(ret) {
        return String(ret.return_id) === String(item.return_id);
      });
      return String(item.return_id) !== returnId &&
        parent && ['approved', 'settled'].indexOf(
          String(parent.status || '').toLowerCase()
        ) >= 0 &&
        _salesReturnMatchesSource_(parent, sourceType, sourceId);
    });
    var approvedQty = {};
    var reservedQty = {};
    previousItems.forEach(function(item) {
      var itemId = String(item.original_item_id);
      reservedQty[itemId] = (reservedQty[itemId] || 0) + (Number(item.quantity) || 0);
    });
    approvedItems.forEach(function(item) {
      var itemId = String(item.original_item_id);
      approvedQty[itemId] = (approvedQty[itemId] || 0) + (Number(item.quantity) || 0);
    });

    var requestedById = {};
    requestedItems.forEach(function(item) {
      var itemId = String(item.original_item_id || item.item_id || '').trim();
      var quantity = Number(item.quantity);
      if (!itemId || !isFinite(quantity) || quantity <= 0 || requestedById[itemId]) {
        throw _apiError(
          'INVALID_SALES_RETURN_ITEM',
          'توجد كمية غير صالحة أو بند مكرر في المرتجع',
          false
        );
      }
      var disposition = String(item.disposition || 'inspection');
      if (['restock', 'damaged', 'inspection'].indexOf(disposition) < 0) {
        throw _apiError('INVALID_SALES_RETURN_DISPOSITION', 'حالة البضاعة غير صالحة', false);
      }
      requestedById[itemId] = { quantity: quantity, disposition: disposition };
    });

    var prepared = [];
    Object.keys(requestedById).forEach(function(itemId) {
      var original = source.items.find(function(item) {
        return String(item.item_id) === itemId;
      });
      if (!original) {
        throw _apiError('INVALID_SALES_RETURN_ITEM', 'بند المرتجع لا يتبع مصدره', false);
      }
      var originalQty = Number(original.quantity) || 0;
      var soldLineMinor = _salesReturnMoneyMinor_(original.line_total, source.currency);
      var remaining = Math.max(0, originalQty - (reservedQty[itemId] || 0));
      var quantity = requestedById[itemId].quantity;
      if (quantity - remaining > 0.000001) {
        throw _apiError(
          'SALES_RETURN_QUANTITY_EXCEEDED',
          'الكمية المطلوبة تتجاوز المتبقي القابل للإرجاع',
          false
        );
      }
      var cumulativeQty = (approvedQty[itemId] || 0) + quantity;
      var cumulativeGross = cumulativeQty >= originalQty - 0.000001
        ? soldLineMinor
        : Math.round(soldLineMinor * cumulativeQty / originalQty);
      var priorGross = approvedItems.filter(function(item) {
        return String(item.original_item_id) === itemId;
      }).reduce(function(sum, item) {
        return sum + _salesReturnMoneyMinor_(item.gross_amount, source.currency);
      }, 0);
      prepared.push({
        original: original,
        quantity: quantity,
        grossMinor: cumulativeGross - priorGross,
        disposition: requestedById[itemId].disposition,
      });
    });
    if (prepared.some(function(item) { return item.grossMinor <= 0; })) {
      throw _apiError('SALES_RETURN_VALUE_TOO_LOW', 'قيمة المرتجع أقل من أصغر وحدة نقدية', false);
    }

    var invoiceSubtotalMinor = _salesReturnMoneyMinor_(source.subtotal, source.currency);
    var invoiceDiscountMinor = _salesReturnMoneyMinor_(source.discount, source.currency);
    var approvedGrossMinor = approvedItems.reduce(function(sum, item) {
      return sum + _salesReturnMoneyMinor_(item.gross_amount, source.currency);
    }, 0);
    var requestedGrossMinor = prepared.reduce(function(sum, item) {
      return sum + item.grossMinor;
    }, 0);
    var discountTarget = requestedGrossMinor + approvedGrossMinor >= invoiceSubtotalMinor
      ? invoiceDiscountMinor
      : Math.round(invoiceDiscountMinor *
        (requestedGrossMinor + approvedGrossMinor) / Math.max(1, invoiceSubtotalMinor));
    var approvedDiscountMinor = allReturns.filter(function(ret) {
      return String(ret.return_id) !== returnId &&
        _salesReturnMatchesSource_(ret, sourceType, sourceId) &&
        ['approved', 'settled'].indexOf(String(ret.status || '').toLowerCase()) >= 0;
    }).reduce(function(sum, ret) {
      return sum + _salesReturnMoneyMinor_(ret.discount_allocated, source.currency);
    }, 0);
    var discountToAllocate = Math.max(0, discountTarget - approvedDiscountMinor);
    if (discountToAllocate > requestedGrossMinor) {
      throw _apiError(
        'SALES_RETURN_DISCOUNT_INVALID',
        'الحسم الموزع على المرتجع تجاوز إجمالي البنود',
        false
      );
    }
    var discountParts = _salesReturnAllocateMinor_(
      discountToAllocate,
      prepared.map(function(item) { return { weight: item.grossMinor }; })
    );
    var netMinor = 0;
    prepared.forEach(function(item, index) {
      item.discountMinor = discountParts[index];
      item.netMinor = item.grossMinor - item.discountMinor;
      netMinor += item.netMinor;
    });
    if (netMinor <= 0) {
      throw _apiError('SALES_RETURN_NET_INVALID', 'صافي المرتجع يجب أن يكون أكبر من صفر', false);
    }

    var now = new Date().toISOString();
    var scale = Math.pow(10, _salesCurrencyDecimals_(source.currency));
    var updatedHeader = Object.assign({}, current, {
      reason: reason,
      note: String(body.note || '').trim(),
      subtotal: requestedGrossMinor / scale,
      discount_allocated: discountToAllocate / scale,
      net_total: netMinor / scale,
      updated_at: now,
    });
    var itemRows = prepared.map(function(item) {
      var original = item.original;
      return {
        return_item_id: generateId(SALES_RETURN_ID_PREFIXES_.item, 1, true),
        return_id: returnId,
        original_item_id: original.item_id,
        code: original.code || '',
        name_snapshot: original.name_snapshot || original.name || '',
        unit: original.unit || '',
        unit_factor: Number(original.unit_factor) || 1,
        original_quantity: Number(original.quantity) || 0,
        previously_returned_quantity: approvedQty[String(original.item_id)] || 0,
        quantity: item.quantity,
        unit_price: Number(original.unit_price) || 0,
        gross_amount: item.grossMinor / scale,
        discount_allocated: item.discountMinor / scale,
        net_amount: item.netMinor / scale,
        disposition: item.disposition,
        received_quantity: 0,
      };
    });
    var auditId = generateId('AIA', 1, true);
    var headerWriteAttempted = false;
    try {
      _deleteRowsByField_('Sales_Return_Items', 'return_id', returnId);
      itemRows.forEach(function(item) { _add('Sales_Return_Items', item); });
      headerWriteAttempted = true;
      if (!_updateByField('Sales_Returns', 'return_id', returnId, updatedHeader)) {
        throw new Error('تعذر حفظ بيانات المرتجع');
      }
      _salesReturnAppendAudit_(
        user,
        sourceId,
        returnId,
        'return_updated',
        { header: current, items: oldItems },
        { header: updatedHeader, items: itemRows },
        reason,
        auditId
      );
    } catch (error) {
      var rollbackErrors = [];
      try {
        _deleteRowsByField_('Sales_Return_Items', 'return_id', returnId);
        oldItems.forEach(function(item) { _add('Sales_Return_Items', item); });
      } catch (rollbackError) {
        rollbackErrors.push(String(rollbackError));
      }
      if (headerWriteAttempted) {
        try {
          if (!_updateByField('Sales_Returns', 'return_id', returnId, current)) {
            throw new Error('تعذر استعادة بيانات المرتجع');
          }
        } catch (rollbackError) {
          rollbackErrors.push(String(rollbackError));
        }
      }
      try {
        _deleteRowsByField_('Sales_Invoice_Audit', 'audit_id', auditId);
      } catch (rollbackError) {
        rollbackErrors.push(String(rollbackError));
      }
      if (rollbackErrors.length) {
        Logger.log(
          'Sales return update rollback failed for ' + returnId + ': ' +
          rollbackErrors.join('; ')
        );
        throw _apiError(
          'SALES_RETURN_ROLLBACK_FAILED',
          'تعذر التراجع الكامل عن تعديل المرتجع. رقمه: ' + returnId,
          false
        );
      }
      throw error;
    }
    return { success: true, return: updatedHeader };
  } finally {
    lock.releaseLock();
  }
}

function _handleListSalesReturns_(body, user) {
  _handleSalesReturnRequireRole_(user);
  _salesReturnRequireSchema_();
  var returns = _salesReturnRows_('Sales_Returns');
  var items = _salesReturnRows_('Sales_Return_Items');
  var allocations = _salesReturnRows_('Sales_Return_Allocations');
  var paymentGroups = {};
  _salesReturnRows_('Payments').forEach(function(payment) {
    var receiptId = String(payment.receipt_id || '');
    if (!receiptId || String(payment.action_type || 'receive') !== 'receive') return;
    if (!paymentGroups[receiptId]) {
      paymentGroups[receiptId] = {
        receipt_id: receiptId,
        customer_id: String(payment.customer_id || ''),
        total_usd: 0,
        needs_manual_review: false,
        source_invoice_ids: [],
        created_at: payment.payment_date || payment.created_at || ''
      };
    }
    var group = paymentGroups[receiptId];
    if (group.customer_id !== String(payment.customer_id || '')) {
      group.needs_manual_review = true;
    }
    var equivalent = _paymentEquivalentUsd_(payment);
    if (equivalent === null) {
      group.needs_manual_review = true;
    } else {
      group.total_usd += equivalent;
    }
    var sourceInvoiceId = String(payment.credit_source_invoice_id || '');
    if (sourceInvoiceId && group.source_invoice_ids.indexOf(sourceInvoiceId) < 0) {
      group.source_invoice_ids.push(sourceInvoiceId);
    }
  });
  var allocatedByReceipt = {};
  _salesReturnRows_('Sales_Invoice_Allocations').forEach(function(allocation) {
    var receiptId = String(allocation.receipt_id || '');
    if (!receiptId) return;
    allocatedByReceipt[receiptId] = (allocatedByReceipt[receiptId] || 0) +
      Number(allocation.amount_usd || 0);
  });
  var customers = _salesReturnRows_('Customers');
  var customerPhones = _customerPhonesForPrint_();
  var sourceInvoices = _salesReturnRows_('Sales_Invoices');
  var buyerPhones = _displayTextByIdForPrint_('Sales_Invoices', 'invoice_id', 'buyer_phone');
  var query = String(body.query || '').toLowerCase();
  var unappliedReceipts = Object.keys(paymentGroups).map(function(receiptId) {
    var group = paymentGroups[receiptId];
    var available = _roundSalesAmount_(
      group.total_usd - (allocatedByReceipt[receiptId] || 0),
      'USD'
    );
    var customer = customers.find(function(row) {
      return String(row.customer_id) === group.customer_id;
    });
    return Object.assign({}, group, {
      customer_name: customer && customer.full_name || '',
      available_credit_usd: Math.max(0, available)
    });
  }).filter(function(group) {
    return group.available_credit_usd > 0 &&
      [group.receipt_id, group.customer_id, group.customer_name]
        .join(' ').toLowerCase().indexOf(query) >= 0;
  });
  var creditBalances = {};
  allocations.forEach(function(allocation) {
    var returnId = String(allocation.return_id || '');
    if (!returnId) return;
    if (!creditBalances[returnId]) creditBalances[returnId] = 0;
    if (String(allocation.allocation_type) === 'customer_credit') {
      creditBalances[returnId] += _salesReturnMoneyMinor_(allocation.amount_usd);
    } else if (String(allocation.allocation_type) === 'customer_credit_application') {
      creditBalances[returnId] -= _salesReturnMoneyMinor_(allocation.amount_usd);
    }
  });
  return {
    success: true,
    returns: returns.filter(function(ret) {
      return !query || [
        ret.return_id, ret.invoice_number, ret.customer_name,
        ret.original_invoice_id, ret.original_order_id
      ]
        .join(' ').toLowerCase().indexOf(query) >= 0;
    }).map(function(ret) {
      var customerId = String(ret.customer_id || '');
      var customer = customerId && customers.find(function(row) {
        return String(row.customer_id || '') === customerId;
      });
      var source = ret.original_invoice_id && sourceInvoices.find(function(row) {
        return String(row.invoice_id || '') === String(ret.original_invoice_id) &&
          String(row.customer_id || '') === customerId;
      });
      var sourceType = String(ret.source_type || '');
      if (!sourceType) {
        sourceType = ret.original_order_id
          ? 'order'
          : source
            ? String(source.customer_id || '') === 'CUS-SHOP'
              ? 'cash_sale'
              : 'sales_invoice'
            : '';
      }
      return {
        header: Object.assign({}, ret, {
          source_type: sourceType,
          customer_phone: customer && customerId !== 'CUS-SHOP'
            ? (customerPhones[customerId] ||
              (typeof customer.phone === 'string' ? customer.phone : '')) : '',
          buyer_phone: source ? (buyerPhones[String(source.invoice_id)] ||
            (typeof source.buyer_phone === 'string' ? source.buyer_phone : '')) : '',
          available_customer_credit_usd:
            Math.max(0, creditBalances[String(ret.return_id)] || 0) /
            Math.pow(10, _salesCurrencyDecimals_('USD'))
        }),
        items: items.filter(function(item) { return String(item.return_id) === String(ret.return_id); }),
        allocations: allocations.filter(function(item) { return String(item.return_id) === String(ret.return_id); })
      };
    }),
    unapplied_receipts: unappliedReceipts
  };
}

function _handleApplySalesReturnCredit_(body, user) {
  _needRole(user, ['admin', 'accountant', 'manager']);
  _salesReturnRequireSchema_();
  var returnId = String(body.source_return_id || '').trim();
  var invoiceId = String(body.invoice_id || '').trim();
  var requestId = String(body.client_request_id || '').trim();
  var reason = String(body.reason || '').trim();
  if (!returnId || !invoiceId || requestId.length < 12 || requestId.length > 100 || !reason) {
    throw _salesReturnInvalid_('المرتجع والفاتورة ومبرر التخصيص ومعرف العملية مطلوبة');
  }
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw _apiError('BUSY', 'النظام مشغول، يرجى المحاولة مجددًا', true);
  try {
    var previous = _salesReturnFind_(
      'Sales_Return_Allocations', 'client_request_id', requestId
    );
    if (previous) {
      if (String(previous.return_id) !== returnId ||
          String(previous.invoice_id) !== invoiceId ||
          String(previous.allocation_type) !== 'customer_credit_application' ||
          _salesReturnMoneyMinor_(previous.amount_usd) !==
            _salesReturnMoneyMinor_(body.amount_usd)) {
        throw _salesReturnInvalid_('معرف العملية مستخدم لتخصيص مختلف');
      }
      return { success: true, duplicate: true, allocation: previous };
    }
    var source = _salesReturnFind_('Sales_Returns', 'return_id', returnId);
    var invoice = _salesReturnFind_('Sales_Invoices', 'invoice_id', invoiceId);
    if (!source || String(source.status || '') !== 'settled') {
      throw _salesReturnInvalid_('المرتجع المصدر غير معتمد أو غير مسوّى');
    }
    if (!invoice || String(invoice.status || '').toLowerCase() !== 'posted' ||
        String(invoice.customer_id) !== String(source.customer_id)) {
      throw _salesReturnInvalid_('الفاتورة غير متاحة أو لا تخص الزبون نفسه');
    }
    var allocations = _salesReturnRows_('Sales_Return_Allocations').filter(function(row) {
      return String(row.return_id) === returnId;
    });
    var issuedMinor = allocations.filter(function(row) {
      return String(row.allocation_type) === 'customer_credit';
    }).reduce(function(sum, row) {
      return sum + _salesReturnMoneyMinor_(row.amount_usd);
    }, 0);
    var usedMinor = allocations.filter(function(row) {
      return String(row.allocation_type) === 'customer_credit_application';
    }).reduce(function(sum, row) {
      return sum + _salesReturnMoneyMinor_(row.amount_usd);
    }, 0);
    var amountMinor = _salesReturnMoneyMinor_(body.amount_usd);
    if (amountMinor <= 0 || amountMinor > issuedMinor - usedMinor) {
      throw _salesReturnInvalid_('مبلغ التخصيص يتجاوز الرصيد الدائن المتاح لهذا المرتجع');
    }
    var invoiceBalance = _salesInvoicePaymentSummary_(invoice).balance_due_usd;
    if (amountMinor > _salesReturnMoneyMinor_(invoiceBalance)) {
      throw _salesReturnInvalid_('مبلغ التخصيص يتجاوز المستحق على الفاتورة');
    }
    var scale = Math.pow(10, _salesCurrencyDecimals_('USD'));
    var amount = amountMinor / scale;
    var now = new Date().toISOString();
    var returnAllocationId = generateId(SALES_RETURN_ID_PREFIXES_.allocation, 1, true);
    var invoiceAllocationId = generateId('ALC', 1, true);
    var auditId = generateId('AIA', 1, true);
    var returnAllocationAdded = false;
    var invoiceAllocationAdded = false;
    var auditAdded = false;
    try {
      returnAllocationAdded = true;
      _add('Sales_Return_Allocations', {
        return_allocation_id: returnAllocationId,
        return_id: returnId,
        invoice_id: invoiceId,
        customer_id: source.customer_id,
        allocation_type: 'customer_credit_application',
        amount_usd: amount,
        currency: 'USD',
        amount: amount,
        exchange_rate: 1,
        exchange_source: 'invoice_currency',
        reference: invoiceId,
        created_at: now,
        created_by: user && (user.username || user.user_id) || '',
        client_request_id: requestId
      });
      invoiceAllocationAdded = true;
      _add('Sales_Invoice_Allocations', {
        allocation_id: invoiceAllocationId,
        receipt_id: returnId,
        invoice_id: invoiceId,
        customer_id: source.customer_id,
        amount_usd: amount,
        created_by: user && (user.username || user.user_id) || '',
        created_at: now,
        client_request_id: requestId,
        allocation_type: 'customer_credit_application',
        return_id: returnId,
        currency: 'USD',
        exchange_rate: 1,
        reversal_of: ''
      });
      auditAdded = true;
      _salesReturnAppendAudit_(user, invoiceId, returnId,
        'customer_credit_applied_to_invoice',
        { available_credit_usd: (issuedMinor - usedMinor) / scale },
        { invoice_id: invoiceId, amount_usd: amount, available_credit_usd: (issuedMinor - usedMinor - amountMinor) / scale },
        reason, auditId);
    } catch (error) {
      var rollbackErrors = [];
      if (returnAllocationAdded) {
        try { _deleteRowsByField_('Sales_Return_Allocations', 'return_allocation_id', returnAllocationId); }
        catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      }
      if (invoiceAllocationAdded) {
        try { _deleteRowsByField_('Sales_Invoice_Allocations', 'allocation_id', invoiceAllocationId); }
        catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      }
      if (auditAdded) {
        try { _deleteRowsByField_('Sales_Invoice_Audit', 'audit_id', auditId); }
        catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      }
      if (rollbackErrors.length) {
        Logger.log('Customer credit application rollback failed for ' + returnId + ': ' + rollbackErrors.join('; '));
        throw _apiError('SALES_RETURN_CREDIT_ROLLBACK_FAILED',
          'تعذر التراجع عن تخصيص الرصيد الدائن؛ رقم المرتجع: ' + returnId, false);
      }
      throw error;
    }
    return {
      success: true,
      allocation: {
        return_allocation_id: returnAllocationId,
        allocation_id: invoiceAllocationId,
        return_id: returnId,
        invoice_id: invoiceId,
        amount_usd: amount,
        remaining_credit_usd: (issuedMinor - usedMinor - amountMinor) / scale
      }
    };
  } finally {
    lock.releaseLock();
  }
}

function _handleApproveSalesReturn_(body, user) {
  _handleSalesReturnRequireRole_(user);
  _salesReturnRequireSchema_();
  var returnId = String(body.return_id || '').trim();
  var allocations = Array.isArray(body.allocations) ? body.allocations : [];
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw _apiError('BUSY', 'النظام مشغول، يرجى المحاولة مجددًا', true);
  try {
    var ret = _salesReturnFind_('Sales_Returns', 'return_id', returnId);
    if (!ret) throw new Error('المرتجع غير موجود');
    if (['approved', 'settled'].indexOf(String(ret.status || '').toLowerCase()) >= 0) {
      return { success: true, duplicate: true, return: ret };
    }
    if (String(ret.status || '') !== 'pending_approval') throw _salesReturnInvalid_('حالة المرتجع لا تسمح بالاعتماد');
    var items = _salesReturnRows_('Sales_Return_Items').filter(function(item) {
      return String(item.return_id) === returnId;
    });
    var sourceType = String(ret.original_order_id ? 'order' : ret.source_type || 'sales_invoice');
    var sourceId = String(ret.original_order_id || ret.original_invoice_id || '');
    var source = _salesReturnSource_(sourceType, sourceId);
    var invoiceId = String(source.invoice_id || '');
    var invoice = invoiceId ? _salesReturnFind_('Sales_Invoices', 'invoice_id', invoiceId) : null;
    var invoiceItems = source.items;
    var priorReturns = _salesReturnRows_('Sales_Returns').filter(function(previous) {
      return _salesReturnMatchesSource_(previous, sourceType, sourceId) &&
        String(previous.return_id) !== returnId &&
        ['approved', 'settled'].indexOf(String(previous.status || '').toLowerCase()) >= 0;
    });
    var priorReturnIds = priorReturns.map(function(previous) { return String(previous.return_id); });
    var priorItems = _salesReturnRows_('Sales_Return_Items').filter(function(item) {
      return priorReturnIds.indexOf(String(item.return_id)) >= 0;
    });
    var priorQty = {};
    var priorGross = {};
    priorItems.forEach(function(item) {
      var key = String(item.original_item_id);
      priorQty[key] = (priorQty[key] || 0) + (Number(item.quantity) || 0);
      priorGross[key] = (priorGross[key] || 0) + _salesReturnMoneyMinor_(item.gross_amount);
    });
    var currentGrossTotal = 0;
    items.forEach(function(item) {
      var original = invoiceItems.find(function(row) { return String(row.item_id) === String(item.original_item_id); });
      if (!original) throw new Error('تعذر مطابقة بند المرتجع مع الفاتورة الأصلية');
      var originalQuantity = Number(original.quantity) || 0;
      var quantity = Number(item.quantity) || 0;
      var cumulativeQuantity = (priorQty[String(item.original_item_id)] || 0) + quantity;
      if (!(originalQuantity > 0) || cumulativeQuantity - originalQuantity > 0.000001) {
        throw _salesReturnInvalid_('الكمية المرتجعة تجاوزت الكمية المباعة');
      }
      var lineMinor = _salesReturnMoneyMinor_(original.line_total);
      var targetGross = cumulativeQuantity >= originalQuantity - 0.000001
        ? lineMinor : Math.round(lineMinor * cumulativeQuantity / originalQuantity);
      item._gross_minor = targetGross - (priorGross[String(item.original_item_id)] || 0);
      item._original = original;
      currentGrossTotal += item._gross_minor;
    });
    var invoiceSubtotalMinor = _salesReturnMoneyMinor_(source.subtotal);
    var previousGrossTotal = priorItems.reduce(function(sum, item) {
      return sum + _salesReturnMoneyMinor_(item.gross_amount);
    }, 0);
    var invoiceDiscountMinor = _salesReturnMoneyMinor_(source.discount);
    var targetDiscount = currentGrossTotal + previousGrossTotal >= invoiceSubtotalMinor
      ? invoiceDiscountMinor
      : Math.round(invoiceDiscountMinor *
          (currentGrossTotal + previousGrossTotal) / Math.max(1, invoiceSubtotalMinor));
    var previousDiscount = priorReturns.reduce(function(sum, previous) {
      return sum + _salesReturnMoneyMinor_(previous.discount_allocated);
    }, 0);
    var discountMinor = Math.max(0, targetDiscount - previousDiscount);
    if (discountMinor > currentGrossTotal) throw new Error('الحسم الموزع على المرتجع غير صالح');
    var itemDiscounts = _salesReturnAllocateMinor_(discountMinor, items.map(function(item) {
      return { weight: item._gross_minor };
    }));
    var netMinor = 0;
    items.forEach(function(item, index) {
      item._discount_minor = itemDiscounts[index];
      item._net_minor = item._gross_minor - item._discount_minor;
      netMinor += item._net_minor;
    });
    if (netMinor < 0) throw _salesReturnInvalid_('صافي المرتجع لا يمكن أن يكون سالبًا');
    var scale = Math.pow(10, _salesCurrencyDecimals_('USD'));
    var settlementRequests = allocations.map(function(line) {
      var type = String(line.allocation_type || '');
      if (type === 'cash_refund') {
        var normalized = _normalizeSalesPaymentLines_([line], {
          label: 'رد قيمة المرتجع',
          user: user,
          rate_override_reason: body.rate_override_reason,
        })[0];
        if (!normalized.equivalent_usd) {
          throw new Error('يلزم تحديد سعر صرف صالح للرد النقدي');
        }
        if (line.amount_usd !== undefined && line.amount_usd !== null &&
            line.amount_usd !== '' &&
            _salesReturnMoneyMinor_(line.amount_usd, 'USD') !==
              _salesReturnMoneyMinor_(normalized.equivalent_usd, 'USD')) {
          throw _apiError(
            'SALES_RETURN_CASH_AMOUNT_MISMATCH',
            'المقابل بالدولار هو المرجع المحاسبي، ويجب أن يطابق مبلغ الرد النقدي',
            false
          );
        }
        normalized.reference = String(normalized.reference || '').trim() || returnId;
        return Object.assign({}, line, {
          amount_usd: normalized.equivalent_usd,
          reference: normalized.reference,
          cash_line: normalized
        });
      }
      var amountMinor = _salesReturnMoneyMinor_(line.amount_usd, 'USD');
      if (['invoice_credit', 'customer_credit'].indexOf(type) < 0 || amountMinor <= 0) {
        throw _salesReturnInvalid_('نوع التسوية غير مدعوم؛ اختر خصم الفاتورة أو رصيدًا دائنًا أو ردًا نقديًا');
      }
      return Object.assign({}, line, { amount_usd: amountMinor / scale });
    });
    var settlementWeights = settlementRequests.map(function(line) {
      var amountMinor = _salesReturnMoneyMinor_(line.amount_usd, 'USD');
      if (amountMinor <= 0) throw _salesReturnInvalid_('مبلغ التسوية أقل من دقة العملة');
      return { weight: amountMinor };
    });
    var requestedSettlementMinor = settlementWeights.reduce(function(sum, item) {
      return sum + item.weight;
    }, 0);
    if (netMinor > 0 &&
        requestedSettlementMinor !== _salesReturnMoneyMinor_(ret.net_total, 'USD')) {
      throw _salesReturnInvalid_('يجب أن يساوي مجموع التسويات صافي المرتجع؛ سجّل الزيادة رصيدًا دائنًا صريحًا');
    }
    if (netMinor > 0 && !settlementWeights.length) {
      throw _salesReturnInvalid_('حدد طريقة تسوية صافي المرتجع');
    }
    if (netMinor === 0 && settlementWeights.length) {
      throw _salesReturnInvalid_('لا يلزم تسجيل تسوية عندما يكون صافي المرتجع صفرًا');
    }
    var normalizedSettlementMinor = netMinor > 0
      ? _salesReturnAllocateMinor_(netMinor, settlementWeights)
      : [];
    var settlementLines = settlementRequests.map(function(line, index) {
      return Object.assign({}, line, { amount_minor: normalizedSettlementMinor[index] });
    }).filter(function(line) { return line.amount_minor > 0; });
    var balance = sourceType === 'order'
      ? { balance_due_usd: source.balance_due_usd, needs_financial_review: false }
      : _salesInvoicePaymentSummary_(invoice);
    var invoiceCreditMinor = settlementLines.filter(function(line) {
      return String(line.allocation_type) === 'invoice_credit';
    }).reduce(function(sum, line) {
      return sum + line.amount_minor;
    }, 0);
    var customerCreditMinor = settlementLines.filter(function(line) {
      return String(line.allocation_type) === 'customer_credit';
    }).reduce(function(sum, line) {
      return sum + line.amount_minor;
    }, 0);
    var cashRefundMinor = settlementLines.filter(function(line) {
      return String(line.allocation_type) === 'cash_refund';
    }).reduce(function(sum, line) { return sum + line.amount_minor; }, 0);
    var dueMinor = Math.max(0, _salesReturnMoneyMinor_(balance.balance_due_usd, 'USD'));
    if (balance.needs_financial_review &&
        settlementLines.some(function(line) {
          return ['invoice_credit', 'cash_refund'].indexOf(String(line.allocation_type)) >= 0;
        })) {
      throw _salesReturnInvalid_('تحتاج حركات الفاتورة إلى مراجعة مالية قبل خصمها أو صرف النقد');
    }
    if (sourceType === 'order' && invoiceCreditMinor > 0) {
      throw _salesReturnInvalid_('لا يمكن تخصيص مرتجع الطلب إلى فاتورة مبيعات؛ استخدم رصيد الزبون');
    }
    if (invoiceCreditMinor > dueMinor) {
      throw _salesReturnInvalid_('تسوية رصيد الفاتورة تتجاوز إجمالي المستحق؛ سجّل الفرق رصيدًا دائنًا');
    }
    var debtCreditMinor = sourceType === 'order'
      ? customerCreditMinor
      : invoiceCreditMinor;
    if (cashRefundMinor > 0 && debtCreditMinor < Math.min(netMinor, dueMinor)) {
      throw _salesReturnInvalid_('يجب خصم المرتجع من الدين القائم قبل صرف الباقي نقدًا');
    }
    var now = new Date().toISOString();
    var returnAllocationIds = [];
    var invoiceAllocationIds = [];
    var paymentIds = [];
    var paymentRequestIds = [];
    var boxSnapshots = {};
    var changedBoxes = [];
    var itemSnapshots = [];
    var auditId = generateId('AIA', 1, true);
    var headerUpdateAttempted = false;
    var discountReversalEntryId = '';
    var previousHeader = JSON.parse(JSON.stringify(ret));
    try {
      settlementLines.forEach(function(line) {
        var type = String(line.allocation_type || '');
        var amountMinor = line.amount_minor;
        if (['invoice_credit', 'customer_credit', 'cash_refund'].indexOf(type) < 0 || amountMinor <= 0) {
          throw _salesReturnInvalid_('نوع التسوية أو مبلغها غير صالح');
        }
        var amount = amountMinor / scale;
        var currency = 'USD';
        var rate = 1;
        var cashLine = null;
        if (type === 'cash_refund') {
          cashLine = line.cash_line;
          currency = cashLine.currency;
          rate = currency === 'SYP' ? Number(cashLine.exchange_rate) : 1;
          // The rounded cash amount is posted to its currency box; amount_minor
          // remains the authoritative USD value for return settlement.
          amount = currency === 'SYP'
            ? _roundSalesAmount_(amount * rate, currency)
            : amount;
          if (amount <= 0 || !Number.isFinite(rate) || rate <= 0) {
            throw new Error('مبلغ أو سعر صرف الرد النقدي غير صالح');
          }
          var equivalent = currency === 'SYP'
            ? _roundSalesAmount_(amount / rate, 'USD')
            : amount;
          if (_salesReturnMoneyMinor_(equivalent, 'USD') !== amountMinor) {
            throw new Error('مبلغ الرد لا يطابق سعر الصرف ودقة العملة؛ عدّل السعر أو سجّل الفرق رصيدًا دائنًا');
          }
        }
        var returnAllocationId = generateId(SALES_RETURN_ID_PREFIXES_.allocation, 1, true);
        returnAllocationIds.push(returnAllocationId);
        _add('Sales_Return_Allocations', {
          return_allocation_id: returnAllocationId, return_id: returnId,
          invoice_id: invoiceId, customer_id: ret.customer_id || '',
          allocation_type: type, amount_usd: amountMinor / scale, currency: currency,
          amount: amount,
          exchange_rate: type === 'cash_refund' && currency === 'USD' ? '' : rate,
          exchange_source: String(line.exchange_source ||
            (type === 'cash_refund' ? 'payment_currency' : 'invoice_currency')),
          reference: String(line.reference || ''), created_at: now,
          created_by: user && (user.username || user.user_id) || '',
          client_request_id: String(body.client_request_id || '')
        });
        if (type === 'cash_refund') {
          var boxKey = cashLine.box + ':' + currency;
          if (!Object.prototype.hasOwnProperty.call(boxSnapshots, boxKey)) {
            boxSnapshots[boxKey] = _cashBoxSnapshot_(cashLine.box, currency);
          }
          changedBoxes.push(boxKey);
          var paymentRequestId =
            String(body.client_request_id || '') + ':refund:' + paymentIds.length;
          paymentRequestIds.push(paymentRequestId);
          var payment = _writeSalesPayment_(Object.assign({}, cashLine, {
            amount: amount,
            equivalent_usd: amountMinor / scale,
            exchange_rate: currency === 'SYP' ? rate : '',
            note: 'رد نقدي للمرتجع ' + returnId
          }), {
            customer_id: ret.customer_id || '',
            invoice_id: '',
            return_id: returnId,
            payment_date: now,
            created_at: now,
            user_id: user && (user.username || user.user_id) || '',
            action_type: 'pay',
            note: 'رد نقدي للمرتجع ' + returnId,
            client_request_id: paymentRequestId,
            payment_source: 'credit'
          });
          paymentIds.push(payment.payment_id);
        }
        if (type === 'invoice_credit') {
          if (!invoiceId) throw _salesReturnInvalid_('لا يمكن خصم مرتجع الطلب من فاتورة مبيعات');
          var invoiceAllocationId = generateId('ALC', 1, true);
          invoiceAllocationIds.push(invoiceAllocationId);
          _add('Sales_Invoice_Allocations', {
            allocation_id: invoiceAllocationId, receipt_id: returnId,
            invoice_id: invoiceId, customer_id: ret.customer_id || '',
            amount_usd: amount,
            created_by: user && (user.username || user.user_id) || '', created_at: now,
            client_request_id: String(body.client_request_id || ''),
            allocation_type: 'sales_return_credit', return_id: returnId,
            currency: currency, exchange_rate: rate, reversal_of: ''
          });
        }
      });
      items.forEach(function(item) {
        var snapshot = _salesReturnFind_('Sales_Return_Items', 'return_item_id', item.return_item_id);
        if (!snapshot) throw new Error('بند المرتجع غير موجود أثناء الاعتماد');
        itemSnapshots.push({
          return_item_id: item.return_item_id,
          row: JSON.parse(JSON.stringify(snapshot))
        });
        var updated = _updateByField('Sales_Return_Items', 'return_item_id', item.return_item_id, {
        original_quantity: Number(item._original.quantity) || 0,
        previously_returned_quantity: priorQty[String(item.original_item_id)] || 0,
        unit_price: Number(item._original.unit_price) || 0,
        unit_factor: Number(item._original.unit_factor) || 1,
        gross_amount: item._gross_minor / scale,
        discount_allocated: item._discount_minor / scale,
        net_amount: item._net_minor / scale
      });
        if (!updated) throw new Error('تعذر تحديث بنود المرتجع');
      });
      ret.status = 'settled';
      ret.subtotal = currentGrossTotal / scale;
      ret.discount_allocated = discountMinor / scale;
      ret.net_total = netMinor / scale;
      ret.settlement_method = settlementLines.length
        ? settlementLines.map(function(line) { return line.allocation_type; }).join(',')
        : 'no_refund_due_to_discount';
      ret.approved_by = user && (user.username || user.user_id) || '';
      ret.approved_at = now;
      ret.updated_at = now;
      headerUpdateAttempted = true;
      if (!_updateByField('Sales_Returns', 'return_id', returnId, ret)) {
        throw new Error('تعذر تحديث حالة المرتجع');
      }
      if (discountMinor > 0) {
        var sourceDiscount = _all('Sales_Discounts').find(function(entry) {
          return String(entry.source_id) === String(sourceId) &&
            String(entry.entry_type || 'sale_discount') === 'sale_discount';
        });
        var reversal = _buildSalesDiscountEntry_({
          sourceType: 'return',
          sourceId: returnId,
          invoiceId: invoiceId || sourceId,
          customerId: ret.customer_id || '',
          customerName: ret.customer_name || '',
          type: sourceDiscount && sourceDiscount.discount_type || 'amount',
          input: sourceDiscount && sourceDiscount.discount_input || '',
          amount: discountMinor / scale,
          currency: 'USD',
          subtotal: currentGrossTotal / scale,
          netTotal: netMinor / scale,
          reason: ret.reason || 'عكس حسم متناسب مع المرتجع',
          userId: user && (user.username || user.user_id) || '',
          createdAt: now,
        });
        reversal.amount = -reversal.amount;
        reversal.entry_type = 'return_discount_reversal';
        reversal.reversal_of = sourceDiscount
          ? sourceDiscount.discount_entry_id : String(sourceId);
        _requireColumns_('Sales_Discounts', H.Sales_Discounts);
        _add('Sales_Discounts', reversal);
        discountReversalEntryId = reversal.discount_entry_id;
      }
      _salesReturnAppendAudit_(user, sourceId, returnId, 'return_approved_and_settled',
        previousHeader, {
          return: ret,
          allocations: settlementLines.map(function(line) {
            return {
              allocation_type: line.allocation_type,
              amount_usd: line.amount_minor / scale,
              currency: line.cash_line ? line.cash_line.currency : 'USD',
              exchange_rate: line.cash_line ? line.cash_line.exchange_rate : '',
              exchange_source: line.exchange_source || '',
              reference: line.reference || ''
            };
          }),
          payment_ids: paymentIds
        }, String(body.reason || ''), auditId);
    } catch (error) {
      var rollbackErrors = [];
      returnAllocationIds.forEach(function(id) {
        try { _deleteRowsByField_('Sales_Return_Allocations', 'return_allocation_id', id); }
        catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      });
      invoiceAllocationIds.forEach(function(id) {
        try { _deleteRowsByField_('Sales_Invoice_Allocations', 'allocation_id', id); }
        catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      });
      paymentIds.forEach(function(id) {
        try { _deleteRowsByField_('Payments', 'payment_id', id); }
        catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      });
      paymentRequestIds.forEach(function(id) {
        try { _deleteRowsByField_('Payments', 'client_request_id', id); }
        catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      });
      changedBoxes.forEach(function(key) {
        try {
          var separator = key.lastIndexOf(':');
          var boxName = key.substring(0, separator);
          var boxCurrency = key.substring(separator + 1);
          _restoreBoxBalance_(boxName, boxCurrency, boxSnapshots[key]);
        } catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      });
      itemSnapshots.forEach(function(snapshot) {
        try {
          if (!_updateByField('Sales_Return_Items', 'return_item_id',
              snapshot.return_item_id, snapshot.row)) {
            throw new Error('تعذر استعادة بند المرتجع');
          }
        } catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      });
      if (headerUpdateAttempted) {
        try {
          if (!_updateByField('Sales_Returns', 'return_id', returnId, previousHeader)) {
            throw new Error('تعذر استعادة سجل المرتجع');
          }
          if (discountReversalEntryId) {
            try {
              _deleteRowsByField_(
                'Sales_Discounts',
                'discount_entry_id',
                discountReversalEntryId
              );
            } catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
          }
        } catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      }
      try { _deleteRowsByField_('Sales_Invoice_Audit', 'audit_id', auditId); }
      catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      if (rollbackErrors.length) {
        Logger.log('Sales return approval rollback failed for ' + returnId + ': ' + rollbackErrors.join('; '));
        throw _apiError('SALES_RETURN_APPROVAL_ROLLBACK_FAILED',
          'تعذر التراجع الكامل عن اعتماد المرتجع؛ رقم المرتجع: ' + returnId, false);
      }
      throw error;
    }
    return { success: true, return: ret };
  } finally {
    lock.releaseLock();
  }
}

function _handleRejectSalesReturn_(body, user) {
  _handleSalesReturnRequireRole_(user);
  _salesReturnRequireSchema_();
  var returnId = String(body.return_id || '').trim();
  var reason = String(body.reason || '').trim();
  if (!reason) throw _salesReturnInvalid_('سبب رفض المرتجع مطلوب');
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw _apiError('BUSY', 'النظام مشغول، يرجى المحاولة مجددًا', true);
  try {
    var ret = _salesReturnFind_('Sales_Returns', 'return_id', returnId);
    if (!ret || String(ret.status) !== 'pending_approval') throw _salesReturnInvalid_('لا يمكن رفض هذا المرتجع');
    var old = JSON.parse(JSON.stringify(ret));
    ret.status = 'rejected';
    ret.updated_at = new Date().toISOString();
    _updateByField('Sales_Returns', 'return_id', returnId, ret);
    _salesReturnAppendAudit_(user, ret.original_invoice_id, returnId, 'return_rejected', old, ret, reason);
    return { success: true, return: ret };
  } finally {
    lock.releaseLock();
  }
}

function _handleSalesReturnDisposition_(body, user) {
  _handleSalesReturnRequireRole_(user);
  _salesReturnRequireSchema_();
  var itemId = String(body.return_item_id || '').trim();
  var disposition = String(body.disposition || '');
  if (['restock', 'damaged'].indexOf(disposition) < 0) throw _salesReturnInvalid_('حالة الاستلام غير صالحة');
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw _apiError('BUSY', 'النظام مشغول، يرجى المحاولة مجددًا', true);
  try {
    var sheet = 'Sales_Return_Items';
    var item = _salesReturnFind_('Sales_Return_Items', 'return_item_id', itemId);
    if (!item || Number(item.received_quantity) > 0) throw _salesReturnInvalid_('لا يمكن تغيير حالة هذا البند');
    var ret = _salesReturnFind_('Sales_Returns', 'return_id', item.return_id);
    if (!ret || String(ret.status) !== 'settled') throw _salesReturnInvalid_('يجب اعتماد وتسوية المرتجع أولاً');
    var old = item.disposition;
    item.disposition = disposition;
    _updateByField(sheet, 'return_item_id', itemId, { disposition: disposition });
    _salesReturnAppendAudit_(user, ret.original_invoice_id, ret.return_id,
      'return_disposition_changed', { disposition: old }, { disposition: disposition }, String(body.reason || ''));
    return { success: true, item: item };
  } finally {
    lock.releaseLock();
  }
}

function _handleReceiveSalesReturn_(body, user) {
  _handleSalesReturnRequireRole_(user);
  _salesReturnRequireSchema_();
  var itemId = String(body.return_item_id || '').trim();
  var requestId = String(body.client_request_id || '').trim();
  var quantity = Number(body.quantity);
  if (!itemId || requestId.length < 12 || requestId.length > 100) {
    throw _salesReturnInvalid_('معرف عملية الاستلام ورقم البند مطلوبان');
  }
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw _apiError('BUSY', 'النظام مشغول، يرجى المحاولة مجددًا', true);
  try {
    var duplicateMovement = _salesReturnRows_('Inventory_Movements').find(function(movement) {
      return String(movement.client_request_id || '') === requestId;
    });
    if (duplicateMovement) {
      var duplicateItem = _salesReturnFind_('Sales_Return_Items', 'return_item_id', itemId);
      if (String(duplicateMovement.return_item_id || '') !== itemId ||
          Number(duplicateMovement.quantity) !== _baseQuantityOf_(quantity, duplicateItem && duplicateItem.unit_factor)) {
        throw _salesReturnInvalid_('معرف عملية الاستلام مستخدم لعملية مختلفة');
      }
      return {
        success: true,
        duplicate: true,
        movement_id: duplicateMovement.movement_id,
        item: duplicateItem
      };
    }
    var sheet = 'Sales_Return_Items';
    var item = _salesReturnFind_('Sales_Return_Items', 'return_item_id', itemId);
    if (!item || !(quantity > 0) || String(item.disposition) !== 'restock') {
      throw _salesReturnInvalid_('البند غير صالح لإعادة المخزون');
    }
    var pending = (Number(item.quantity) || 0) - (Number(item.received_quantity) || 0);
    if (quantity - pending > 0.000001) throw _salesReturnInvalid_('الكمية المستلمة تتجاوز المتبقي');
    var baseQuantity = _baseQuantityOf_(quantity, item.unit_factor);
    var ret = _salesReturnFind_('Sales_Returns', 'return_id', item.return_id);
    if (!ret || String(ret.status) !== 'settled') {
      throw _salesReturnInvalid_('يجب اعتماد وتسوية المرتجع قبل استلام البضاعة');
    }
    var source = _salesReturnSource_(
      ret.original_order_id ? 'order' : ret.source_type || 'sales_invoice',
      ret.original_order_id || ret.original_invoice_id
    );
    var product = _salesReturnFind_('Products', 'code', item.code);
    var sourceKey = ret.original_order_id || ret.original_invoice_id;
    var sourceKind = ret.original_order_id ? 'order' : ret.source_type || 'sales_invoice';
    var netSold = _salesReturnNetSoldBase_(sourceKey, item.code);
    if (netSold.sold > 0) {
      var restockedBefore = _salesReturnRestockedBase_(sourceKind, sourceKey, item.code);
      if (restockedBefore + baseQuantity - netSold.net > 0.000001) {
        throw _apiError('SALES_RETURN_EXCEEDS_NET_SOLD',
          'الكمية المستلمة تتجاوز صافي الكمية المباعة لهذا المصدر', false);
      }
    }
    var before;
    if (String(source.stock_source || 'central') === 'central') {
      if (!product) throw new Error('المنتج المرتبط بالمرتجع غير موجود');
      before = Number(product.quantity || 0);
    } else {
      var account = _salesReturnFind_('Users', 'user_id', source.seller_id);
      stockId = String(account && account.sales_stock_id || source.seller_id || '');
      var salesStock = _salesReturnRows_('Sales_Stock').find(function(row) {
        return String(row.user_id) === stockId && String(row.code) === String(item.code);
      });
      if (!salesStock) throw new Error('رصيد مخزون المندوب التاريخي غير موجود');
      before = Number(salesStock.quantity || 0);
    }
    if (!isFinite(before)) throw new Error('رصيد المخزون الحالي غير صالح');
    var after = before + baseQuantity;
    var movementId = generateId('MOV', 1, true);
    var auditId = generateId('AIA', 1, true);
    var previousReceived = item.received_quantity;
    var previousReceivedAt = ret.received_at;
    var stockAttempted = false;
    var movementAttempted = false;
    var itemAttempted = false;
    var headerAttempted = false;
    var auditAttempted = false;
    try {
      stockAttempted = true;
      if (String(source.stock_source || 'central') === 'central') {
        _setProductStockQuantity_(item.code, after);
      } else {
        _setSalesStockQuantity_(stockId, item.code, after);
      }
      movementAttempted = true;
      _add('Inventory_Movements', {
        movement_id: movementId, code: item.code, type: 'sales_return',
        quantity: baseQuantity, delta: baseQuantity, note: 'مرتجع ' + ret.return_id + ' (' + before + ' → ' + after + ')',
        reference_id: ret.return_id,
        return_item_id: itemId,
        client_request_id: requestId,
        created_by: user && (user.username || user.user_id) || '', created_at: new Date().toISOString(),
      });
      item.received_quantity = (Number(previousReceived) || 0) + quantity;
      itemAttempted = true;
      if (!_updateByField(sheet, 'return_item_id', itemId, { received_quantity: item.received_quantity })) {
        throw new Error('تعذر تحديث كمية الاستلام');
      }
      if (item.quantity - item.received_quantity <= 0.000001) {
        ret.received_at = new Date().toISOString();
        headerAttempted = true;
        if (!_updateByField('Sales_Returns', 'return_id', ret.return_id, { received_at: ret.received_at })) {
          throw new Error('تعذر تحديث تاريخ الاستلام');
        }
      }
      auditAttempted = true;
      _salesReturnAppendAudit_(user, ret.original_invoice_id, ret.return_id, 'return_stock_received',
        { received_quantity: Number(previousReceived) || 0 }, { received_quantity: item.received_quantity },
        String(body.reason || ''), auditId);
    } catch (error) {
      var rollbackErrors = [];
      function rollback(action) {
        try { action(); } catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
      }
      if (auditAttempted) rollback(function() {
        _deleteRowsByField_('Sales_Invoice_Audit', 'audit_id', auditId);
      });
      if (headerAttempted) rollback(function() {
        if (!_updateByField('Sales_Returns', 'return_id', ret.return_id, { received_at: previousReceivedAt })) {
          throw new Error('تعذر استعادة تاريخ الاستلام');
        }
      });
      if (itemAttempted) rollback(function() {
        if (!_updateByField(sheet, 'return_item_id', itemId, { received_quantity: previousReceived })) {
          throw new Error('تعذر استعادة كمية الاستلام');
        }
      });
      if (movementAttempted) rollback(function() {
        _deleteRowsByField_('Inventory_Movements', 'movement_id', movementId);
      });
      if (stockAttempted) rollback(function() {
        if (String(source.stock_source || 'central') === 'central') {
          _setProductStockQuantity_(item.code, before);
        } else {
          _setSalesStockQuantity_(stockId, item.code, before);
        }
      });
      if (rollbackErrors.length) {
        Logger.log('Sales return receipt rollback failed for ' + itemId + ': ' + rollbackErrors.join('; '));
        throw _apiError('SALES_RETURN_RECEIPT_ROLLBACK_FAILED',
          'تعذر التراجع الكامل عن استلام المرتجع. يلزم مراجعة البند: ' + itemId, false);
      }
      throw error;
    }
    return { success: true, item: item, movement_id: movementId };
  } finally {
    lock.releaseLock();
  }
}

function _handleCollectSalesInvoice(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'salesperson']);
  const invoiceId = String(body.invoice_id || '').trim();
  const requestId = _requireClientRequestId_(body.client_request_id);
  if (!invoiceId) {
    throw _apiError(
      'INVALID_INVOICE_COLLECTION',
      'رقم الفاتورة ومعرف عملية التحصيل مطلوبان',
      false
    );
  }
  const lines = _normalizeSalesPaymentLines_(body.received_lines, {
    label: 'التحصيل',
    user: user,
    rate_override_reason: body.rate_override_reason,
  });
  if (!lines.length) {
    throw _apiError('INVALID_INVOICE_COLLECTION', 'أضف مبلغًا واحدًا على الأقل', false);
  }

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'جارٍ ترحيل عملية أخرى، حاول مجددًا', true);
  }
  const paymentIds = [];
  const paymentRequestIds = [];
  const boxSnapshots = {};
  const changedBoxes = [];
  let creditReceiptId = '';
  let invoiceBefore = null;
  let invoiceUpdated = false;
  let auditAdded = false;
  let auditId = '';
  try {
    const duplicates = _all('Payments').filter(payment =>
      String(payment.client_request_id || '').startsWith(requestId + ':collect:')
    );
    if (duplicates.length) {
      if (duplicates.some(payment =>
        String(payment.order_id || '') !== invoiceId &&
        String(payment.credit_source_invoice_id || '') !== invoiceId
      )) {
        throw _apiError(
          'IDEMPOTENCY_KEY_CONFLICT',
          'معرف العملية مستخدم لتحصيل فاتورة أخرى',
          false
        );
      }
      const current = _all('Sales_Invoices').find(row =>
        String(row.invoice_id) === invoiceId
      );
      const creditPayment = duplicates.find(payment => payment.receipt_id);
      return {
        success: true,
        invoice_id: invoiceId,
        duplicate: true,
        credit_receipt_id: creditPayment ? creditPayment.receipt_id : '',
        customer_credit_usd: creditPayment
          ? _roundSalesAmount_(_all('Payments')
              .filter(payment => String(payment.receipt_id) === String(creditPayment.receipt_id))
              .reduce((sum, payment) => sum + Number(_paymentEquivalentUsd_(payment) || 0), 0), 'USD')
          : 0,
        ...(current ? _salesInvoicePaymentSummary_(current) : {}),
      };
    }

    const invoice = _all('Sales_Invoices').find(row =>
      String(row.invoice_id) === invoiceId
    );
    if (!invoice || String(invoice.status) !== 'posted' ||
        String(invoice.currency || '').toUpperCase() !== 'USD') {
      throw _apiError(
        'INVOICE_NOT_COLLECTIBLE',
        'الفاتورة غير موجودة أو غير مرحلة أو عملتها تحتاج مراجعة',
        false
      );
    }
    if (_normalizeRole(user.role) === 'salesperson' &&
        String(invoice.seller_id) !== String(user.user_id)) {
      throw _apiError(
        'ROLE_NOT_ALLOWED',
        'يمكن للمندوب تسجيل التحصيل على فواتيره فقط',
        false
      );
    }
    const customer = _all('Customers').find(row =>
      String(row.customer_id) === String(invoice.customer_id) &&
      !['inactive', 'deleted'].includes(String(row.status || '').toLowerCase())
    );
    if (!customer) {
      throw _apiError('CUSTOMER_NOT_FOUND', 'سجل زبون الفاتورة غير موجود أو غير فعال', false);
    }
    const beforeSummary = _salesInvoicePaymentSummary_(invoice);
    if (beforeSummary.needs_financial_review) {
      throw _apiError(
        'FINANCIAL_REVIEW_REQUIRED',
        'تحتوي الفاتورة على حركات تاريخية تحتاج مراجعة قبل تسجيل تحصيل جديد',
        false
      );
    }
    const collectedUsd = _roundSalesAmount_(
      lines.reduce((sum, line) => sum + line.equivalent_usd, 0),
      'USD'
    );
    if (lines.some(line =>
      !Number.isFinite(Number(line.equivalent_usd)) || Number(line.equivalent_usd) <= 0
    )) {
      throw _apiError(
        'INVALID_EXCHANGE_RATE',
        'يلزم حفظ المقابل الدولاري أو سعر صرف صالح لكل دفعة',
        false
      );
    }
    const newBalance = _roundSalesAmount_(
      beforeSummary.balance_due_usd - collectedUsd,
      'USD'
    );
    const appliedUsd = _roundSalesAmount_(
      Math.min(collectedUsd, Math.max(0, beforeSummary.balance_due_usd)),
      'USD'
    );
    const customerCreditUsd = _roundSalesAmount_(collectedUsd - appliedUsd, 'USD');
    if (newBalance < -0.005 &&
        (String(invoice.customer_id) === 'CUS-SHOP' ||
         body.confirm_customer_credit !== true)) {
      throw _apiError(
        'CUSTOMER_CREDIT_CONFIRMATION_REQUIRED',
        'يتجاوز التحصيل المتبقي؛ أكد رصيدًا دائنًا لزبون محدد أو عدل المبلغ',
        false
      );
    }
    _requireColumns_('Payments', [
      'receipt_id', 'invoice_equivalent', 'credit_source_invoice_id',
    ]);
    _requireColumns_('Sales_Invoices', [
      'financial_status', 'balance_due_usd', 'total_received_usd',
      'total_refunded_usd', 'net_paid_usd',
    ]);

    const now = _now();
    if (customerCreditUsd > 0) creditReceiptId = generateId('RCP', 1, true);
    let remainingToApplyUsd = appliedUsd;
    const paymentParts = lines.map((line, index) => {
      const lineUsd = _roundSalesAmount_(line.equivalent_usd, 'USD');
      const invoiceUsd = _roundSalesAmount_(
        Math.min(lineUsd, remainingToApplyUsd),
        'USD'
      );
      const creditUsd = _roundSalesAmount_(lineUsd - invoiceUsd, 'USD');
      remainingToApplyUsd = _roundSalesAmount_(
        remainingToApplyUsd - invoiceUsd,
        'USD'
      );
      const nativeScale = Math.pow(10, _salesCurrencyDecimals_(line.currency));
      const nativeMinor = Math.round(
        _roundSalesAmount_(line.amount, line.currency) * nativeScale
      );
      const nativeParts = _salesReturnAllocateMinor_(nativeMinor, [
        { weight: invoiceUsd },
        { weight: creditUsd },
      ]);
      if ((invoiceUsd > 0 && nativeParts[0] <= 0) ||
          (creditUsd > 0 && nativeParts[1] <= 0)) {
        throw _apiError(
          'INVALID_PAYMENT_SPLIT',
          'لا يمكن توزيع مبلغ الدفعة بين الفاتورة والرصيد الدائن بدقة العملة؛ عدل وسيلة أو مبلغ الدفع',
          false
        );
      }
      return {
        line: line,
        index: index,
        nativeScale: nativeScale,
        invoiceUsd: invoiceUsd,
        creditUsd: creditUsd,
        invoiceAmount: nativeParts[0] / nativeScale,
        creditAmount: nativeParts[1] / nativeScale,
      };
    });
    if (remainingToApplyUsd > 0.005) {
      throw new Error('تعذر مطابقة مبالغ التحصيل مع المستحق');
    }
    paymentParts.forEach(part => {
      const line = part.line;
      const key = line.box + ':' + line.currency;
      if (!Object.prototype.hasOwnProperty.call(boxSnapshots, key)) {
        boxSnapshots[key] = _cashBoxSnapshot_(line.box, line.currency);
      }
      changedBoxes.push(key);
      if (part.invoiceUsd > 0) {
        const clientRequestId = requestId + ':collect:' + part.index + ':invoice';
        paymentRequestIds.push(clientRequestId);
        const payment = _writeSalesPayment_(Object.assign({}, line, {
          amount: part.invoiceAmount,
          equivalent_usd: part.invoiceUsd,
        }), {
          customer_id: invoice.customer_id,
          invoice_id: invoiceId,
          seller_id: String(invoice.seller_id || ''),
          receipt_id: '',
          payment_date: String(body.payment_date || now),
          created_at: now,
          user_id: user.user_id,
          action_type: 'receive',
          note: String(body.note || '').trim(),
          client_request_id: clientRequestId,
          payment_source: 'collect',
        });
        paymentIds.push(payment.payment_id);
      }
      if (part.creditUsd > 0) {
        const clientRequestId = requestId + ':collect:' + part.index + ':credit';
        paymentRequestIds.push(clientRequestId);
        const payment = _writeSalesPayment_(Object.assign({}, line, {
          amount: part.creditAmount,
          equivalent_usd: part.creditUsd,
          note: 'رصيد دائن من زيادة تحصيل الفاتورة ' + invoiceId,
        }), {
          customer_id: invoice.customer_id,
          invoice_id: '',
          seller_id: String(invoice.seller_id || ''),
          receipt_id: creditReceiptId,
          credit_source_invoice_id: invoiceId,
          payment_date: String(body.payment_date || now),
          created_at: now,
          user_id: user.user_id,
          action_type: 'receive',
          note: 'رصيد دائن من زيادة تحصيل الفاتورة ' + invoiceId,
          client_request_id: clientRequestId,
          payment_source: 'credit',
        });
        paymentIds.push(payment.payment_id);
      }
    });

    const afterSummary = _salesInvoicePaymentSummary_(invoice);
    invoiceBefore = Object.assign({}, invoice);
    invoiceUpdated = _updateByField('Sales_Invoices', 'invoice_id', invoiceId, {
      total_received_usd: Number(invoice.total_received_usd || 0) + appliedUsd,
      net_paid_usd: afterSummary.total_paid_usd,
      balance_due_usd: afterSummary.balance_due_usd,
      financial_status: afterSummary.financial_status,
      updated_at: now,
      modified_by: user.user_id,
      revision: Number(invoice.revision || 0) + 1,
    });
    if (!invoiceUpdated) throw new Error('تعذر تحديث حالة السداد');
    auditId = generateId('AIA', 1, true);
    _add('Sales_Invoice_Audit', {
      audit_id: auditId,
      invoice_id: invoiceId,
      user_id: user.user_id,
      created_at: now,
      action: 'COLLECT_SALES_INVOICE',
      reason: String(body.note || '').trim(),
      before_json: JSON.stringify(beforeSummary),
      after_json: JSON.stringify({
        summary: afterSummary,
        payment_ids: paymentIds,
        collected_usd: collectedUsd,
        applied_usd: appliedUsd,
        customer_credit_usd: customerCreditUsd,
        credit_receipt_id: creditReceiptId,
      }),
    });
    auditAdded = true;
    return {
      success: true,
      invoice_id: invoiceId,
      payment_ids: paymentIds,
      total_collected_usd: collectedUsd,
      total_applied_usd: appliedUsd,
      customer_credit_usd: customerCreditUsd,
      credit_receipt_id: creditReceiptId,
      ...afterSummary,
    };
  } catch (error) {
    const rollbackErrors = [];
    Array.from(new Set(changedBoxes)).reverse().forEach(key => {
      const parts = key.split(':');
      try {
        _restoreBoxBalance_(parts[0], parts[1], boxSnapshots[key]);
      } catch (rollbackError) {
        rollbackErrors.push(String(rollbackError));
      }
    });
    paymentIds.forEach(paymentId => {
      try { _deleteRowsByField_('Payments', 'payment_id', paymentId); }
      catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    });
    paymentRequestIds.forEach(clientRequestId => {
      try { _deleteRowsByField_('Payments', 'client_request_id', clientRequestId); }
      catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    });
    if (invoiceUpdated && invoiceBefore) {
      try {
        _updateByField('Sales_Invoices', 'invoice_id', invoiceId, invoiceBefore);
      } catch (rollbackError) {
        rollbackErrors.push(String(rollbackError));
      }
    }
    if (auditAdded) {
      try {
        _deleteRowsByField_('Sales_Invoice_Audit', 'audit_id', auditId);
      } catch (rollbackError) {
        rollbackErrors.push(String(rollbackError));
      }
    }
    if (rollbackErrors.length) {
      Logger.log(
        'Invoice collection rollback failed for ' + invoiceId + ': ' +
          rollbackErrors.join('; ')
      );
      throw _apiError(
        'COLLECTION_ROLLBACK_FAILED',
        'تعذر التراجع الكامل عن التحصيل؛ رقم الفاتورة: ' + invoiceId,
        false
      );
    }
    throw error;
  } finally {
    lock.releaseLock();
  }
}

function _handleAllocateCustomerReceipt(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const receiptId = String(body.receipt_id || '').trim();
  const invoiceId = String(body.invoice_id || '').trim();
  const requestId = String(body.client_request_id || '').trim();
  const reason = String(body.reason || '').trim();
  const amountUsd = _roundSalesAmount_(
    _salesPositiveNumber_(body.amount_usd, 'مبلغ التخصيص بالدولار'),
    'USD'
  );
  if (!receiptId || !invoiceId || requestId.length < 12 ||
      requestId.length > 100 || reason.length < 3) {
    throw _apiError('INVALID_ALLOCATION', 'رقم السند والفاتورة والمبلغ والمبرر ومعرف العملية مطلوبة', false);
  }
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'جارٍ ترحيل عملية أخرى، حاول مجددًا', true);
  }
  try {
    const duplicate = _all('Sales_Invoice_Allocations').find(row =>
      String(row.client_request_id) === requestId
    );
    if (duplicate) {
      if (String(duplicate.receipt_id) !== receiptId ||
          String(duplicate.invoice_id) !== invoiceId ||
          _salesReturnMoneyMinor_(duplicate.amount_usd, 'USD') !==
            _salesReturnMoneyMinor_(amountUsd, 'USD')) {
        throw _apiError(
          'IDEMPOTENCY_KEY_CONFLICT',
          'معرف العملية مستخدم لتخصيص مختلف',
          false
        );
      }
      return { success: true, allocation_id: duplicate.allocation_id, duplicate: true };
    }
    const payments = _all('Payments').filter(row =>
      String(row.receipt_id || '') === receiptId &&
      String(row.action_type || '') === 'receive'
    );
    if (!payments.length) {
      throw _apiError('RECEIPT_NOT_FOUND', 'سند القبض غير موجود أو غير قابل للتخصيص', false);
    }
    const customerId = String(payments[0].customer_id || '');
    if (!customerId || payments.some(row =>
      String(row.customer_id) !== customerId
    )) {
      throw _apiError('INVALID_RECEIPT', 'حركات السند لا تتبع زبونًا واحدًا', false);
    }
    const paymentEquivalents = payments.map(_paymentEquivalentUsd_);
    if (paymentEquivalents.some(value =>
      value === null || !Number.isFinite(value) || value <= 0
    )) {
      throw _apiError(
        'FINANCIAL_REVIEW_REQUIRED',
        'يحتوي سند القبض على مبالغ أو أسعار صرف تحتاج مراجعة قبل التخصيص',
        false
      );
    }
    const invoice = _all('Sales_Invoices').find(row =>
      String(row.invoice_id) === invoiceId &&
      String(row.customer_id) === customerId &&
      String(row.status) === 'posted' &&
      String(row.currency || '').toUpperCase() === 'USD'
    );
    if (!invoice) {
      throw _apiError('INVALID_ALLOCATION', 'الفاتورة لا تخص زبون سند القبض أو ليست بالدولار', false);
    }
    const alreadyAllocated = _all('Sales_Invoice_Allocations')
      .filter(row => String(row.receipt_id) === receiptId)
      .reduce((sum, row) => sum + Number(row.amount_usd || 0), 0);
    const receiptTotal = paymentEquivalents.reduce((sum, value) => sum + value, 0);
    const summary = _salesInvoicePaymentSummary_(invoice);
    if (summary.needs_financial_review ||
        amountUsd - summary.balance_due_usd > 0.005 ||
        amountUsd + alreadyAllocated - receiptTotal > 0.005) {
      throw _apiError('ALLOCATION_EXCEEDS_BALANCE', 'التخصيص يتجاوز رصيد الفاتورة أو المتبقي من السند', false);
    }
    const allocation = {
      allocation_id: generateId('ALC', 1, true),
      receipt_id: receiptId,
      invoice_id: invoiceId,
      customer_id: customerId,
      amount_usd: amountUsd,
      created_by: user.user_id,
      created_at: _now(),
      client_request_id: requestId,
    };
    const auditId = generateId('AUD', 1, true);
    let allocationAdded = false;
    try {
      _add('Sales_Invoice_Allocations', allocation);
      allocationAdded = true;
      _add('Audit_Log', {
        log_id: auditId,
        user_id: user.user_id,
        action: 'ALLOCATE_EXISTING_CUSTOMER_RECEIPT',
        entity: 'Sales_Invoice_Allocations',
        entity_id: allocation.allocation_id,
        details: JSON.stringify({ allocation: allocation, reason: reason }),
        created_at: allocation.created_at,
      });
    } catch (error) {
      const rollbackErrors = [];
      if (allocationAdded) {
        try {
          _deleteRowsByField_(
            'Sales_Invoice_Allocations', 'allocation_id', allocation.allocation_id
          );
        } catch (rollbackError) {
          rollbackErrors.push(String(rollbackError));
        }
      }
      _auditRecordRollback_(auditId);
      if (rollbackErrors.length) {
        Logger.log(
          'Customer receipt allocation rollback failed for ' + receiptId + ': ' +
            rollbackErrors.join('; ')
        );
        throw _apiError(
          'ALLOCATION_ROLLBACK_FAILED',
          'تعذر التراجع الكامل عن تخصيص سند القبض؛ رقم السند: ' + receiptId,
          false
        );
      }
      throw error;
    }
    return { success: true, allocation_id: allocation.allocation_id };
  } finally {
    lock.releaseLock();
  }
}

function _handleCashBoxStatement(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const boxName = String(body.box_name || '').trim();
  const currency = String(body.currency || '').trim().toUpperCase();
  if (!['cash_box', 'sham_cash'].includes(boxName) ||
      !['USD', 'SYP'].includes(currency)) {
    throw _apiError('INVALID_CASH_BOX', 'حدد صندوقًا وعملة صالحين', false);
  }
  _requireColumns_('Boxes_Balance', ['box_name', 'currency', 'balance']);
  _requireColumns_('Payments', ['box_type', 'currency', 'amount', 'action_type']);
  const box = _cashBoxSnapshot_(boxName, currency);
  const rows = _all('Payments').filter(payment =>
    String(payment.box_type) === boxName &&
    String(payment.currency).toUpperCase() === currency
  ).map(payment => ({
    payment_id: payment.payment_id,
    customer_id: payment.customer_id || '',
    invoice_id: payment.order_id || '',
    receipt_id: payment.receipt_id || '',
    payment_voucher_id: payment.payment_voucher_id || '',
    payee: payment.payee || '',
    date: payment.payment_date || payment.created_at,
    action_type: String(payment.action_type || '').trim(),
    method: payment.payment_method || payment.method || '',
    amount: Number(payment.amount || 0),
    currency: currency,
    equivalent_usd: _paymentEquivalentUsd_(payment),
    exchange_rate: payment.exchange_rate || '',
    reference: payment.reference || '',
    note: payment.note || '',
  })).sort((a, b) => Date.parse(a.date || 0) - Date.parse(b.date || 0));
  let nativeTotal = 0;
  let complete = true;
  rows.forEach(row => {
    if (!['receive', 'pay'].includes(row.action_type) ||
        !Number.isFinite(row.amount) || row.amount <= 0) {
      complete = false;
    } else {
      nativeTotal += (row.action_type === 'pay' ? -1 : 1) * row.amount;
    }
  });
  const rawBalance = box ? box.balance : 0;
  const balance = rawBalance === '' || rawBalance == null ? NaN : Number(rawBalance);
  if (!Number.isFinite(balance)) {
    throw _apiError('INVALID_CASH_BALANCE', 'رصيد الصندوق غير صالح', false);
  }
  if (Math.abs(nativeTotal - balance) > 0.000001) {
    complete = false;
  }
  return {
    box_name: boxName,
    currency: currency,
    balance: balance,
    movements: rows,
    complete: complete,
    snapshot_at: _now(),
    needs_manual_review: rows.some(row =>
      row.currency === 'SYP' && row.equivalent_usd === null
    ),
  };
}

function _handleCashBoxOpeningBalance(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const boxName = String(body.box_name || '').trim();
  const currency = String(body.currency || '').trim().toUpperCase();
  const amount = Number(body.amount);
  const reason = String(body.reason || '').trim();
  const requestId = String(body.client_request_id || '').trim();
  const rate = body.exchange_rate === '' || body.exchange_rate === undefined ||
    body.exchange_rate === null ? null : Number(body.exchange_rate);
  if (!['cash_box', 'sham_cash'].includes(boxName) ||
      !['USD', 'SYP'].includes(currency) ||
      !Number.isFinite(amount) || amount <= 0 ||
      reason.length < 3 || requestId.length < 12 ||
      (currency === 'USD' && rate !== null) ||
      (rate !== null && (!Number.isFinite(rate) || rate <= 0))) {
    throw _apiError(
      'INVALID_OPENING_BALANCE',
      'الصندوق والعملة والرصيد الافتتاحي والسبب ومعرف العملية مطلوبة',
      false
    );
  }
  const rounded = _roundSalesAmount_(amount, currency);
  if (!Number.isFinite(rounded) || rounded <= 0) {
    throw _apiError('INVALID_OPENING_BALANCE', 'الرصيد بعد التقريب يجب أن يكون أكبر من صفر', false);
  }
  const inputAmountSnapshot = _receiptDecimalSnapshot_(body.amount);
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'جارٍ تحديث الصناديق، حاول مجددًا', true);
  }
  let boxAdded = false;
  let paymentId = '';
  let auditId = '';
  try {
    _ensurePaymentSnapshotColumns_(['opening_input_amount_json']);
    const priorPayment = _all('Payments').find(payment =>
      String(payment.client_request_id || '') === requestId
    );
    if (priorPayment) {
      const priorRate = priorPayment.exchange_rate === '' ||
        priorPayment.exchange_rate === undefined ||
        priorPayment.exchange_rate === null
        ? null : Number(priorPayment.exchange_rate);
      const priorAmount = Number(priorPayment.amount);
      const priorMatches =
        String(priorPayment.created_by || '') === String(user.user_id || '') &&
        String(priorPayment.box_type || '') === boxName &&
        String(priorPayment.currency || '').toUpperCase() === currency &&
        Number.isFinite(priorAmount) && priorAmount === rounded &&
        String(priorPayment.note || '').trim() === reason &&
        ((rate === null && priorRate === null) ||
         (rate !== null && priorRate !== null && rate === priorRate));
      if (!priorMatches) {
        throw _apiError(
          'REQUEST_ID_CONFLICT',
          'معرّف الرصيد الافتتاحي مستخدم لبيانات صندوق أو عملة مختلفة',
          false
        );
      }
      if (!priorPayment.opening_input_amount_json) {
        throw _apiError(
          'CASH_OPENING_REQUIRES_RECONCILIATION',
          'لا تتوفر قيمة الرصيد المدخلة للسجل السابق؛ راجع الحركات مع المسؤول',
          false
        );
      }
      if (String(priorPayment.opening_input_amount_json) !== inputAmountSnapshot) {
        throw _apiError(
          'REQUEST_ID_CONFLICT',
          'معرّف الرصيد الافتتاحي مستخدم لقيمة مدخلة مختلفة',
          false
        );
      }
      return { success: true, duplicate: true, payment_id: priorPayment.payment_id };
    }
    const auditRows = _all('Audit_Log').filter(row =>
      String(row.action) === 'OPEN_CASH_BOX'
    );
    for (const priorAudit of auditRows) {
      const auditText = String(priorAudit.new_value || priorAudit.details || '');
      let priorDetails;
      try {
        priorDetails = JSON.parse(auditText || '{}');
      } catch (_) {
        if (auditText.includes(requestId)) {
          throw _apiError(
            'CASH_OPENING_REQUIRES_RECONCILIATION',
            'تعذر التحقق من سجل الرصيد الافتتاحي؛ راجع الحركات مع المسؤول',
            false
          );
        }
        continue;
      }
      if (priorDetails && String(priorDetails.client_request_id || '') === requestId) {
        const priorRate = priorDetails.exchange_rate === '' ||
          priorDetails.exchange_rate === undefined ||
          priorDetails.exchange_rate === null
          ? null : Number(priorDetails.exchange_rate);
        const priorMatches =
          String(priorAudit.user_id || '') === String(user.user_id || '') &&
          String(priorAudit.entity_id || '') === boxName + ':' + currency &&
          String(priorDetails.currency || '').toUpperCase() === currency &&
          Number(priorDetails.amount) === rounded &&
          String(priorDetails.reason || '').trim() === reason &&
          ((rate === null && priorRate === null) ||
           (rate !== null && priorRate !== null && rate === priorRate));
        if (!priorMatches) {
          throw _apiError(
            'REQUEST_ID_CONFLICT',
            'معرّف الرصيد الافتتاحي مستخدم لبيانات صندوق أو عملة مختلفة',
            false
          );
        }
        throw _apiError(
          'CASH_OPENING_REQUIRES_RECONCILIATION',
          'سجل التدقيق موجود دون حركة الرصيد الافتتاحي؛ راجع الحركات مع المسؤول',
          false
        );
      }
    }
    if (_cashBoxSnapshot_(boxName, currency)) {
      throw _apiError(
        'CASH_BOX_ALREADY_INITIALIZED',
        'للصندوق رصيد أو سجل سابق؛ لا يجوز استبداله برصيد افتتاحي. استخدم حركة تسوية موثقة.',
        false
      );
    }
    _requireColumns_('Boxes_Balance', [
      'box_id', 'box_name', 'currency', 'balance', 'last_updated',
    ]);
    _requireColumns_('Payments', [
      'payment_id', 'amount', 'currency', 'box_type', 'action_type',
      'invoice_equivalent', 'exchange_rate', 'client_request_id',
    ]);
    const boxId = 'box_' + boxName + '_' + currency.toLowerCase();
    paymentId = generateId('PAY', 1, true);
    const receiptId = generateId('RCP', 1, true);
    const equivalentUsd = currency === 'USD'
      ? rounded
      : rate === null ? '' : _roundSalesAmount_(rounded / rate, 'USD');
    _add('Boxes_Balance', {
      box_id: boxId,
      box_name: boxName,
      currency: currency,
      balance: 0,
      last_updated: _now(),
    });
    boxAdded = true;
    if (rounded > 0) {
      _ensurePaymentSourceColumn_();
      _add('Payments', {
        payment_id: paymentId,
        customer_id: '',
        order_id: '',
        receipt_id: receiptId,
        amount: rounded,
        currency: currency,
        box_type: boxName,
        method: 'opening_balance',
        payment_method: 'opening_balance',
        payment_date: _now(),
        note: reason,
        created_by: user.user_id,
        created_at: _now(),
        action_type: 'receive',
        invoice_currency: 'USD',
        invoice_equivalent: equivalentUsd,
        exchange_rate: currency === 'SYP' ? rate || '' : '',
        reference: '',
        client_request_id: requestId,
        opening_input_amount_json: inputAmountSnapshot,
      });
      _updateBoxBalance(boxName, currency, rounded, 'receive');
    }
    auditId = generateId('AUD', 1, true);
    _add('Audit_Log', {
      log_id: auditId,
      user_id: user.user_id,
      action: 'OPEN_CASH_BOX',
      entity: 'Boxes_Balance',
      entity_id: boxName + ':' + currency,
      details: JSON.stringify({
        amount: rounded,
        currency: currency,
        reason: reason,
        exchange_rate: rate,
        client_request_id: requestId,
      }),
      created_at: _now(),
    });
    return {
      success: true,
      box_id: boxId,
      payment_id: paymentId,
      balance: rounded,
      manual_review_required: currency === 'SYP' && rounded > 0 && rate === null,
    };
  } catch (error) {
    const rollbackErrors = [];
    if (paymentId) {
      try { _deleteRowsByField_('Payments', 'payment_id', paymentId); }
      catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    }
    if (auditId) _auditRecordRollback_(auditId);
    if (boxAdded) {
      try {
        const snapshot = _cashBoxSnapshot_(boxName, currency);
        if (snapshot) _deleteRowsByField_('Boxes_Balance', 'box_id', snapshot.box_id);
      } catch (rollbackError) { rollbackErrors.push(String(rollbackError)); }
    }
    if (rollbackErrors.length) {
      Logger.log('Cash opening balance rollback failed: ' + rollbackErrors.join('; '));
      throw _apiError(
        'CASH_OPENING_ROLLBACK_FAILED',
        'تعذر التراجع الكامل عن الرصيد الافتتاحي؛ راجع سجل النظام',
        false
      );
    }
    throw error;
  } finally {
    lock.releaseLock();
  }
}

// ============================================================
// 11. المخزون (Inventory)
// ============================================================
function _handleGetInventoryMovements(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'warehouse']);
  const page = Math.max(1, Math.floor(Number(body.page) || 1));
  const pageSize = Math.min(100, Math.max(1, Math.floor(Number(body.page_size) || 50)));
  const code = String(body.code || '').trim();
  const rows = _all('Inventory_Movements')
    .filter(movement => !code || String(movement.code || '') === code)
    .sort((a, b) => {
      const byDate =
        String(b.created_at || '').localeCompare(String(a.created_at || ''));
      return byDate || String(b.movement_id || '').localeCompare(
        String(a.movement_id || '')
      );
    });
  const total = rows.length;
  const start = (page - 1) * pageSize;
  const pageRows = rows.slice(start, start + pageSize);
  const batchLines = {};
  const batchReferences = new Set(
    pageRows
      .filter(movement => String(movement.type || '') === 'correction')
      .map(movement => String(movement.reference_id || ''))
      .filter(Boolean)
  );
  if (batchReferences.size) {
    _all('Stock_Batches').forEach(batch => {
      if (!batchReferences.has(String(batch.batch_id || ''))) return;
      let applied = [];
      try {
        const result = JSON.parse(String(batch.result_json || '{}'));
        applied = Array.isArray(result.applied) ? result.applied : [];
      } catch (error) {
        applied = [];
      }
      applied.forEach(line => {
        if (!code || String(line.code || '') === code) {
          batchLines[String(batch.batch_id || '') + '|' + String(line.code || '')] =
            line;
        }
      });
    });
  }
  const movements = pageRows.map(movement => {
    const type = String(movement.type || '');
    const quantity = Number(movement.quantity);
    const line = batchLines[
      String(movement.reference_id || '') + '|' + String(movement.code || '')
    ];
    let delta = null;
    if (line && Number.isFinite(Number(line.previous_quantity)) &&
        Number.isFinite(Number(line.next_quantity))) {
      delta = Number(line.next_quantity) - Number(line.previous_quantity);
    } else if (['receipt', 'sales_return', 'sale_void'].includes(type)) {
      delta = Number.isFinite(quantity) ? Math.abs(quantity) : null;
    } else if (['sale', 'adjustment'].includes(type)) {
      delta = Number.isFinite(quantity) ? -Math.abs(quantity) : null;
    }
    return Object.assign({}, movement, { delta: delta });
  });
  return {
    movements: movements,
    total: total,
    page: page,
    page_size: pageSize,
    has_more: start + pageSize < total,
  };
}

// ============================================================
// 12. الشحن (Shipments)
// ============================================================
function _shipmentInteger_(value, fieldName) {
  const text = String(value === undefined || value === null ? '' : value).trim();
  if (text === '') return 0;
  const number = Number(text);
  if (!Number.isSafeInteger(number) || number < 0) {
    throw new Error('عدد الطرود في ' + fieldName + ' يجب أن يكون عددًا صحيحًا غير سالب');
  }
  return number;
}

function _shipmentPackageTypes_(shipment) {
  let raw = shipment.package_types;
  if (raw === undefined || raw === null || raw === '') {
    raw = shipment.package_types_json;
  }
  if (typeof raw === 'string' && raw.trim()) {
    try {
      raw = JSON.parse(raw);
    } catch (error) {
      throw new Error('بيانات أنواع الطرود المخزنة غير صالحة');
    }
  }
  if (Array.isArray(raw)) {
    if (raw.length > 20) throw new Error('عدد أنواع الطرود أكبر من الحد المسموح');
    const parsedTypes = raw.map(item => {
      if (!item || typeof item !== 'object' || Array.isArray(item)) {
        throw new Error('بيانات أنواع الطرود غير صالحة');
      }
      const count = _shipmentInteger_(item.count, 'نوع الطرد');
      const type = String(item.type || '').trim().toLowerCase();
      if (!['carton', 'bag', 'custom', 'other'].includes(type)) {
        throw new Error('نوع الطرد غير مدعوم');
      }
      const customType = type === 'custom' || type === 'other'
        ? String(item.label || item.custom_type || '').trim()
        : '';
      if (count > 0 && (type === 'custom' || type === 'other') && !customType) {
        throw new Error('اكتب اسم نوع الطرد المخصص');
      }
      if (customType.length > 40) throw new Error('اسم نوع الطرد طويل جدًا');
      return {
        type: type === 'other' ? 'custom' : type,
        label: type === 'carton' ? 'كرتونة'
          : type === 'bag' ? 'كيس' : customType,
        count: count
      };
    }).filter(item => item.count > 0);
    if (parsedTypes.length) return parsedTypes;
  }

  const cartonCount = _shipmentInteger_(shipment.carton_count, 'الكرتون');
  const bagCount = _shipmentInteger_(shipment.bag_count, 'الأكياس');
  const customCount = _shipmentInteger_(shipment.custom_count, 'النوع الآخر');
  const customType = String(shipment.custom_type || '').trim();
  if (customCount > 0 && !customType) throw new Error('اكتب اسم نوع الطرد المخصص');
  const legacyTypes = [];
  if (cartonCount > 0) legacyTypes.push({ type: 'carton', label: 'كرتونة', count: cartonCount });
  if (bagCount > 0) legacyTypes.push({ type: 'bag', label: 'كيس', count: bagCount });
  if (customCount > 0) legacyTypes.push({ type: 'custom', label: customType, count: customCount });
  return legacyTypes;
}

function _shipmentPackageSummary_(shipment) {
  const types = _shipmentPackageTypes_(shipment);
  const typedTotal = types.reduce((sum, item) => sum + item.count, 0);
  const legacyTotal = _shipmentInteger_(shipment.package_count, 'الإجمالي');
  const total = typedTotal > 0 ? typedTotal : legacyTotal;
  if (!total) return 'لا توجد طرود مسجلة';
  const totalNoun = total === 1 ? 'طرد واحد'
    : total === 2 ? 'طردان'
      : total <= 10 ? 'طرود' : 'طردًا';
  const detail = types.map(item => {
    const count = item.count;
    if (item.type === 'carton') {
      return count + ' ' + (count === 1 ? 'كرتونة'
        : count === 2 ? 'كرتونتان' : count <= 10 ? 'كراتين' : 'كرتونة');
    }
    if (item.type === 'bag') {
      return count + ' ' + (count === 1 ? 'كيس'
        : count === 2 ? 'كيسان' : count <= 10 ? 'أكياس' : 'كيس');
    }
    return item.label ? count + ' ' + item.label : '';
  }).filter(Boolean);
  return total + ' ' + totalNoun +
    (detail.length ? ' (' + detail.join('، ') + ')' : '');
}

function _shipmentWithSummary_(shipment, orderById, invoiceById) {
  const copy = Object.assign({}, shipment);
  const types = _shipmentPackageTypes_(copy);
  const typedTotal = types.reduce((sum, item) => sum + item.count, 0);
  if (types.length) {
    copy.package_types = types;
    copy.package_count = typedTotal;
  } else {
    copy.package_types = [];
  }
  copy.package_summary = _shipmentPackageSummary_(copy);
  const order = orderById[String(copy.order_id || '')];
  const invoice = invoiceById[String(copy.invoice_id || '')];
  if (order) {
    copy.order_number = order.order_number || order.order_id || '';
    copy.customer_name = order.customer_name || '';
    copy.accounting_invoice_no = order.accounting_invoice_no == null
      ? ''
      : String(order.accounting_invoice_no);
  } else if (invoice) {
    copy.order_number = '';
    copy.customer_name = invoice.customer_name || invoice.buyer_name || '';
    copy.accounting_invoice_no = invoice.invoice_number || invoice.invoice_id || '';
    copy.invoice_no = invoice.invoice_number || '';
  }
  return copy;
}

function _handleGetShipments(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'warehouse']);
  const orders = {};
  _all('Orders').forEach(order => {
    orders[String(order.order_id || '')] = order;
  });
  const invoices = {};
  _all('Sales_Invoices').forEach(invoice => {
    invoices[String(invoice.invoice_id || '')] = invoice;
  });
  const shipments = _all('Shipments').reverse();
  const userRole = _normalizeRole(user.role);
  return {
    shipments: shipments.map(s =>
      _withoutFinancialFields(_shipmentWithSummary_(s, orders, invoices), userRole)
    )
  };
}

function _handleShipment(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'warehouse']);
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(10000)) throw new Error('تعذر بدء حفظ الشحنة؛ حاول مجددًا');
  try {
    _ensureShipmentCurrencyColumn_();
    const shipmentId = String(body.shipment_id || body.shipmentId || '').trim();
    const requestId = String(body.client_request_id || '').trim();
    if (requestId) {
      const previous = _all('Shipments').find(s =>
        String(s.client_request_id || '') === requestId
      );
      if (previous && !shipmentId) {
        return { success: true, shipment_id: previous.shipment_id, duplicate: true };
      }
    }

    const identifier = String(body.order_id || body.orderId || body.invoice_id || '').trim();
    if (!identifier) throw new Error('رقم الطلب أو الفاتورة مطلوب');
    const existing = shipmentId
      ? _all('Shipments').find(item => String(item.shipment_id) === shipmentId)
      : null;
    if (shipmentId && !existing) throw new Error('الشحنة غير موجودة');
    const orders = _all('Orders');
    const order = orders.find(item =>
      [item.order_id, item.order_number, item.accounting_invoice_no]
        .some(value => String(value || '').trim() === identifier)
    ) || null;
    const invoices = _all('Sales_Invoices');
    const invoice = invoices.find(item =>
      [item.invoice_id, item.invoice_number]
        .some(value => String(value || '').trim() === identifier)
    ) || null;
    const retainedReference = existing &&
      [existing.order_id, existing.invoice_id]
        .some(value => String(value || '').trim() === identifier);
    if (!order && !invoice && !retainedReference) {
      throw new Error('الطلب أو الفاتورة غير موجودة');
    }
    if (existing) {
      const status = String(existing.status || '').toLowerCase();
      if (['delivered', 'closed', 'locked'].includes(status) &&
          _normalizeRole(user.role) !== 'admin') {
        throw new Error('لا يمكن تعديل شحنة مسلّمة أو مقفلة إلا للمدير العام');
      }
    }

    const packageTypes = _shipmentPackageTypes_(body);
    const packageCount = packageTypes.reduce((sum, item) => sum + item.count, 0) ||
      _shipmentInteger_(body.package_count, 'الإجمالي');
    if (!Number.isSafeInteger(packageCount)) throw new Error('إجمالي الطرود أكبر من الحد المسموح');
    const weight = String(body.weight_kg === undefined ? '' : body.weight_kg).trim();
    if (weight && (!Number.isFinite(Number(weight)) || Number(weight) <= 0)) {
      throw new Error('الوزن يجب أن يكون رقمًا موجبًا');
    }
    const allowedStatuses = ['prepared', 'shipping', 'in_transit', 'delivered', 'returned', 'closed'];
    const requestedStatus = String(body.status || (existing && existing.status) || 'shipping')
      .trim().toLowerCase();
    if (!allowedStatuses.includes(requestedStatus)) throw new Error('حالة الشحنة غير صالحة');
    if (requestedStatus === 'closed' && _normalizeRole(user.role) !== 'admin') {
      throw new Error('إقفال الشحنة متاح للمدير العام فقط');
    }
    const values = {
      order_id: order ? order.order_id : (existing ? existing.order_id : ''),
      invoice_id: invoice ? invoice.invoice_id : (existing ? existing.invoice_id || '' : ''),
      delivery_method: String(body.delivery_method || (existing && existing.delivery_method) || 'شحن').trim(),
      carrier: String(body.carrier || '').trim(),
      tracking_no: String(body.tracking_no || '').trim(),
      province: String(body.province || '').trim(),
      package_count: packageCount,
      carton_count: packageTypes.filter(item => item.type === 'carton')
        .reduce((sum, item) => sum + item.count, 0),
      bag_count: packageTypes.filter(item => item.type === 'bag')
        .reduce((sum, item) => sum + item.count, 0),
      package_types_json: JSON.stringify(packageTypes),
      weight_kg: weight,
      dimensions: String(body.dimensions || '').trim(),
      shipping_date: String(body.shipping_date || (existing && existing.shipping_date) || _now()).trim(),
      status: requestedStatus,
      note: String(body.note || '').trim(),
      warehouse_note: String(body.warehouse_note || (existing && existing.warehouse_note) || '').trim()
    };
    const hasShippingCost = Object.prototype.hasOwnProperty.call(body, 'shipping_cost_internal');
    const hasShippingCostCurrency = Object.prototype.hasOwnProperty.call(body, 'shipping_cost_currency');
    if (hasShippingCost || hasShippingCostCurrency || !existing) {
      if ((hasShippingCost || hasShippingCostCurrency) &&
          _normalizeRole(user.role) !== 'admin') {
        throw _apiError('FORBIDDEN', 'تعديل تكلفة الشحن الداخلية متاح للمدير العام فقط', false);
      }
      const shippingCost = Number(
        hasShippingCost ? body.shipping_cost_internal :
          (existing && existing.shipping_cost_internal) || 0
      );
      if (!Number.isFinite(shippingCost) || shippingCost < 0) {
        throw new Error('تكلفة الشحن يجب أن تكون رقمًا غير سالب');
      }
      const shippingCostCurrency = String(
        hasShippingCostCurrency ? body.shipping_cost_currency :
          (existing && existing.shipping_cost_currency) || ''
      ).trim().toUpperCase();
      if (shippingCostCurrency && !['USD', 'SYP'].includes(shippingCostCurrency)) {
        throw new Error('عملة تكلفة الشحن غير صالحة');
      }
      if (shippingCost > 0 && !shippingCostCurrency) {
        throw new Error('حدد عملة تكلفة الشحن');
      }
      values.shipping_cost_internal = shippingCost;
      values.shipping_cost_currency = shippingCostCurrency;
    }
    if (!Number.isFinite(Date.parse(values.shipping_date))) {
      throw new Error('تاريخ الشحن غير صالح');
    }
    const maxLengths = {
      delivery_method: 80, carrier: 120, tracking_no: 120, province: 120,
      dimensions: 80, note: 1000, warehouse_note: 1000
    };
    Object.keys(maxLengths).forEach(field => {
      if (values[field].length > maxLengths[field]) throw new Error('قيمة الحقل ' + field + ' طويلة جدًا');
    });

    let savedId = shipmentId;
    if (existing) {
      if (!_updateByField('Shipments', 'shipment_id', shipmentId, values)) {
        throw new Error('تعذر تحديث الشحنة');
      }
    } else {
      savedId = generateId('SHP', 1, true);
      values.shipment_id = savedId;
      values.client_request_id = requestId;
      _add('Shipments', values);
    }

    if (order && requestedStatus === 'shipping' &&
        (!existing || String(existing.status || '').toLowerCase() !== 'shipping')) {
      _dispatchStatusNotifications(order, 'shipping', '', true);
    }
    return { success: true, shipment_id: savedId };
  } finally {
    lock.releaseLock();
  }
}

function _ensureShipmentCurrencyColumn_() {
  const sheet = _ss().getSheetByName('Shipments');
  if (!sheet) throw new Error('جدول الشحنات غير موجود');
  const lastColumn = Math.max(sheet.getLastColumn(), 1);
  const headers = sheet.getRange(1, 1, 1, lastColumn).getValues()[0]
    .map(header => String(header).trim());
  if (headers.includes('shipping_cost_currency')) return;
  sheet.getRange(1, lastColumn + 1).setValue('shipping_cost_currency');
}

function _handleUpdateShipmentStatus(body, user) {
  _needRole(user, ['admin', 'manager', 'warehouse']);
  const shipmentId = body.shipmentId || body.shipment_id;
  const newStatus = String(body.status || '').trim().toLowerCase();
  const creditOverrideReason = String(body.credit_override_reason || '').trim();
  const allowedStatuses = ['prepared', 'shipping', 'in_transit', 'delivered', 'returned', 'closed'];
  if (!shipmentId || !allowedStatuses.includes(newStatus)) throw new Error('بيانات غير صالحة');
  if (newStatus === 'delivered' && !_canDeliverOrder(user.role)) {
    throw _apiError('FORBIDDEN', 'ليس لديك صلاحية تسليم الشحنات', false);
  }
  if (newStatus === 'closed' && _normalizeRole(user.role) !== 'admin') {
    throw new Error('إقفال الشحنة متاح للمدير العام فقط');
  }

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) throw new Error('النظام مشغول، يرجى المحاولة بعد قليل');
  try {
    const ss = _ss();
    const sheet = ss.getSheetByName('Shipments');
    if (!sheet) throw new Error('جدول الشحنات غير موجود');
    const data = sheet.getDataRange().getValues();
    if (!data.length) throw new Error('جدول الشحنات غير مهيأ');
    const headers = data[0];
    const idIdx = headers.indexOf('shipment_id');
    const statusIdx = headers.indexOf('status');
    if (idIdx < 0 || statusIdx < 0) throw new Error('أعمدة الشحنات غير مهيأة');

    for (let i = 1; i < data.length; i++) {
      if (String(data[i][idIdx]) !== String(shipmentId)) continue;
      const oldStatus = String(data[i][statusIdx] || '').toLowerCase();
      if (['delivered', 'closed', 'locked'].includes(oldStatus) &&
          _normalizeRole(user.role) !== 'admin' && oldStatus !== newStatus) {
        throw new Error('لا يمكن تعديل شحنة مسلّمة أو مقفلة إلا للمدير العام');
      }
      const shipment = Object.fromEntries(headers.map((header, index) => [header, data[i][index]]));
      const order = _all('Orders').find(o =>
        String(o.order_id) === String(shipment.order_id)
      );
      if (!order) throw new Error('الطلب المرتبط بالشحنة غير موجود');
      if (oldStatus === newStatus &&
          String(order.status || '').toLowerCase() === 'shipping' &&
          String(order.financial_posting_status || '').toLowerCase() !== 'pending') {
        return { success: true, already_updated: true };
      }

      const orderUpdates = { updated_at: _now() };
      let postingAudit = null;
      let postingDiscountEntry = null;
      if (newStatus === 'shipping') {
        const orderStatus = String(order.status || '').toLowerCase();
        if (orderStatus !== 'shipping') {
          _validateStateTransition(order.status, 'shipping', user.role, {});
          orderUpdates.status = 'shipping';
        }
        if (String(order.financial_posting_status || '').toLowerCase() === 'pending') {
          const posting = _prepareOrderFinancialPosting_(
            order, user, creditOverrideReason, 'shipment'
          );
          Object.assign(orderUpdates, posting.updates);
          postingAudit = posting.audit;
          postingDiscountEntry = posting.discountEntry;
        } else if (creditOverrideReason) {
          throw _apiError(
            'INVALID_CREDIT_OVERRIDE',
            'يمكن تسجيل تجاوز حد الائتمان عند ترحيل الفاتورة للشحن فقط',
            false
          );
        }
      } else if (creditOverrideReason) {
        throw _apiError(
          'INVALID_CREDIT_OVERRIDE',
          'يمكن تسجيل تجاوز حد الائتمان عند ترحيل الفاتورة للشحن فقط',
          false
        );
      }

      if (Object.keys(orderUpdates).length > 1) {
        _updateByField('Orders', 'order_id', order.order_id, orderUpdates);
      }
      if (postingDiscountEntry) {
        _appendSalesDiscountEntry_(postingDiscountEntry);
      }
      if (postingAudit) {
        _add('Audit_Log', {
          log_id: generateId('AUD', 1, true),
          user_id: user.user_id,
          action: 'POST_ORDER_FINANCIAL_AT_SHIPMENT',
          entity: 'Orders',
          entity_id: order.order_id,
          details: JSON.stringify(postingAudit),
          created_at: postingAudit.posted_at || _now(),
        });
      }
      if (orderUpdates.status) {
        _add('Audit_Log', {
          log_id: generateId('AUD', 1, true),
          user_id: user.user_id,
          action: 'UPDATE_ORDER_STATUS',
          entity: 'Orders',
          entity_id: order.order_id,
          details: 'تحديث الحالة عبر مسار الشحن إلى: ' + orderUpdates.status,
          created_at: orderUpdates.updated_at,
        });
      }

      sheet.getRange(i + 1, statusIdx + 1).setValues([[newStatus]]);
      if (newStatus === 'delivered' && oldStatus !== 'delivered') {
        _add('Audit_Log', {
          log_id: generateId('AUD', 1, true),
          user_id: user.user_id,
          action: 'DELIVER_SHIPMENT',
          entity: 'Shipments',
          entity_id: shipmentId,
          details: 'تأكيد تسليم الشحنة | الحالة السابقة: ' + oldStatus +
            ' | الحالة الجديدة: ' + newStatus,
          created_at: _now(),
        });
      }
      if (order && ['shipping', 'delivered'].includes(String(newStatus).toLowerCase())) {
        _dispatchStatusNotifications(
          Object.assign({}, order, orderUpdates),
          String(newStatus).toLowerCase(),
          '',
          false
        );
      }
      return { success: true };
    }
    throw new Error('الشحنة غير موجودة');
  } finally {
    lock.releaseLock();
  }
}

// ============================================================
// 13. طلبات النواقص (Low Stock Requests)
// ============================================================
function _handleCreateLowStockRequest(body, user) {
  _needRole(user, ['admin', 'manager', 'warehouse']);
  if (!body.code || !body.requested_qty) throw new Error('بيانات الطلب غير مكتملة');

  const requestId = generateId('LSR');
  _add('Low_Stock_Requests', {
    request_id: requestId,
    code: body.code,
    requested_qty: Number(body.requested_qty),
    status: 'pending',
    note: body.note || '',
    created_by: user.user_id,
    created_at: _now()
  });

  _sendNotificationToRoles(
    'admin,accountant',
    'طلب نواقص جديد',
    'قام المستودع بطلب مواد للمنتج ' + body.code + '.',
    'alert.low_stock_request',
    body.code,
    { product_id: body.code }
  );

  return { success: true, request_id: requestId };
}

function _handleGetLowStockRequests(body, user) {
  _needRole(user, ['admin', 'manager', 'warehouse']);
  return { requests: _all('Low_Stock_Requests').reverse() };
}

// ============================================================
// 14. الإشعارات (Notifications)
// ============================================================
function _handleGetNotifications(body, user) {
  if (!user) throw new Error('المستخدم غير معروف');
  const role = _normalizeRole(user.role);
  const isAdmin = role === 'admin';
  const canReviewDelivery = isAdmin || role === 'manager';
  const since = body.since_time ? Date.parse(body.since_time) : 0;
  const notifications = _all('Notifications')
    .filter(notification => {
      const ownerId = notification.target_user_id || notification.user_id;
      const isOwned = String(ownerId) === String(user.user_id);
      return isOwned ||
        (canReviewDelivery && ['failed', 'pending'].includes(String(notification.status || '')));
    })
    .filter(notification => {
      if (!Number.isFinite(since) || !since) return true;
      return [
        notification.created_at,
        notification.sent_at,
        notification.read_at,
        notification.last_attempt_at
      ].some(timestamp => Date.parse(timestamp || 0) >= since);
    })
    .sort((a, b) => Date.parse(b.created_at || 0) - Date.parse(a.created_at || 0));
  const page = Math.max(1, Math.floor(Number(body.page) || 1));
  const pageSize = Math.min(200, Math.max(1, Math.floor(Number(body.page_size) || 100)));
  const start = (page - 1) * pageSize;
  const pageItems = notifications
    .slice(start, start + pageSize)
    .map(notification => {
      const result = Object.assign({}, notification);
      result.is_read = result.is_read === true ||
        String(result.is_read).toLowerCase() === 'true' ||
        String(result.is_read) === '1' ||
        !!result.read_at;
      if (!canReviewDelivery) {
        delete result.last_error;
        delete result.retry_count;
      }
      return result;
    });
  return {
    notifications: pageItems,
    page: page,
    page_size: pageSize,
    total: notifications.length,
    has_more: start + pageSize < notifications.length
  };
}

function _handleGetNotificationUnreadCount_(user) {
  if (!user) throw _apiError('AUTH_REQUIRED', 'يجب تسجيل الدخول أولاً', false);
  const role = _normalizeRole(user.role);
  const canReviewDelivery = role === 'admin' || role === 'manager';
  const notifications = _all('Notifications').filter(notification => {
    const ownerId = notification.target_user_id || notification.user_id;
    const isOwned = String(ownerId) === String(user.user_id);
    const isDeliveryFailure = canReviewDelivery &&
      ['failed', 'pending'].includes(String(notification.status || ''));
    return isOwned || isDeliveryFailure;
  });
  const unreadCount = notifications.filter(notification => {
    const isRead = notification.is_read === true ||
      String(notification.is_read).toLowerCase() === 'true' ||
      String(notification.is_read) === '1' ||
      !!notification.read_at;
    return !isRead;
  }).length;
  return {
    unread_count: unreadCount,
    synced_at: _now(),
  };
}

function _handleMarkNotificationAsRead(body, user) {
  if (!user) throw new Error('المستخدم غير معروف');
  const notificationId = body.notificationId || body.notification_id;
  if (!notificationId) throw new Error('رقم الإشعار مطلوب');

  const ss = _ss();
  const sheet = ss.getSheetByName('Notifications');
  const data = sheet.getDataRange().getValues();
  const headers = data[0];
  const idIdx = headers.indexOf('notification_id');
  const targetOwnerIdx = headers.indexOf('target_user_id');
  const legacyOwnerIdx = headers.indexOf('user_id');

  for (let i = 1; i < data.length; i++) {
    if (String(data[i][idIdx]) === String(notificationId)) {
      const ownerId = targetOwnerIdx >= 0 && data[i][targetOwnerIdx]
        ? data[i][targetOwnerIdx]
        : legacyOwnerIdx >= 0 ? data[i][legacyOwnerIdx] : '';
      if (String(ownerId) !== String(user.user_id)) {
        throw _apiError('FORBIDDEN', 'ليس لديك صلاحية تعديل هذا الإشعار', false);
      }
      const updates = {
        read_at: _now(),
        is_read: true
      };
      Object.keys(updates).forEach(field => {
        const index = headers.indexOf(field);
        if (index >= 0) sheet.getRange(i + 1, index + 1).setValue(updates[field]);
      });
      return { success: true };
    }
  }
  throw new Error('الإشعار غير موجود');
}

function _handleMarkAllNotificationsAsRead(user) {
  const sheet = _ss().getSheetByName('Notifications');
  if (!sheet) return { success: true, updated: 0 };
  const data = sheet.getDataRange().getValues();
  if (data.length < 2) return { success: true, updated: 0 };
  const headers = data[0].map(String);
  const targetOwnerIdx = headers.indexOf('target_user_id');
  const legacyOwnerIdx = headers.indexOf('user_id');
  const readAtIdx = headers.indexOf('read_at');
  const readIdx = headers.indexOf('is_read');
  const rowCount = data.length - 1;
  const readAtValues = data.slice(1).map(row => [readAtIdx >= 0 ? row[readAtIdx] : '']);
  const readValues = data.slice(1).map(row => [readIdx >= 0 ? row[readIdx] : '']);
  const now = _now();
  let updated = 0;
  for (let i = 1; i < data.length; i++) {
    const ownerId = targetOwnerIdx >= 0 && data[i][targetOwnerIdx]
      ? data[i][targetOwnerIdx]
      : legacyOwnerIdx >= 0 ? data[i][legacyOwnerIdx] : '';
    if (String(ownerId) !== String(user.user_id)) continue;
    readAtValues[i - 1][0] = now;
    readValues[i - 1][0] = true;
    updated++;
  }
  if (updated > 0) {
    if (readAtIdx >= 0) sheet.getRange(2, readAtIdx + 1, rowCount, 1).setValues(readAtValues);
    if (readIdx >= 0) sheet.getRange(2, readIdx + 1, rowCount, 1).setValues(readValues);
  }
  return { success: true, updated: updated };
}

const NOTIFICATION_PREFERENCE_CATEGORIES_ = {
  orders: { title: 'الطلبات', events: [/^order\./] },
  invoices: { title: 'الفواتير والمدفوعات', events: [/^(invoice|payment|account)\./] },
  shipping: { title: 'الشحن والتسليم', events: [/^shipping\./] },
  offers: { title: 'العروض والإعلانات', events: [/^offer\./, /^general\./] },
  warehouse: { title: 'المستودع والتجهيز', events: [/^warehouse\./] },
  alerts: { title: 'التنبيهات والمخزون', events: [/^(alert|inventory)\./] }
};

function _notificationPreferenceKeysForRole_(role) {
  const normalized = _normalizeRole(role);
  const byRole = {
    customer: ['orders', 'invoices', 'shipping', 'offers'],
    salesperson: ['orders', 'invoices', 'shipping', 'offers'],
    warehouse: ['orders', 'shipping', 'warehouse', 'alerts'],
    accountant: ['orders', 'invoices', 'shipping', 'warehouse', 'alerts', 'offers'],
    manager: Object.keys(NOTIFICATION_PREFERENCE_CATEGORIES_),
    admin: Object.keys(NOTIFICATION_PREFERENCE_CATEGORIES_)
  };
  return byRole[normalized] || [];
}

function _notificationPreferences_(user) {
  try {
    const raw = user && user.notification_preferences;
    const parsed = typeof raw === 'string' ? JSON.parse(raw || '{}') : raw;
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed)
      ? parsed : {};
  } catch (_) {
    return {};
  }
}

function _notificationPreferenceEnabled_(user, eventType) {
  const type = String(eventType || '').toLowerCase();
  const category = Object.keys(NOTIFICATION_PREFERENCE_CATEGORIES_).find(key =>
    NOTIFICATION_PREFERENCE_CATEGORIES_[key].events.some(pattern => pattern.test(type))
  );
  if (!category || !_notificationPreferenceKeysForRole_(user && user.role).includes(category)) {
    return true;
  }
  const value = _notificationPreferences_(user)[category];
  return !(value === false || String(value).toLowerCase() === 'false' || String(value) === '0');
}

function _handleGetNotificationPreferences_(user) {
  if (!user) throw _apiError('AUTH_REQUIRED', 'يجب تسجيل الدخول أولاً', false);
  const preferences = _notificationPreferences_(user);
  const categories = _notificationPreferenceKeysForRole_(user.role).map(key => ({
    key: key,
    title: NOTIFICATION_PREFERENCE_CATEGORIES_[key].title,
    enabled: !(preferences[key] === false ||
      String(preferences[key]).toLowerCase() === 'false' ||
      String(preferences[key]) === '0')
  }));
  return { categories: categories };
}

function _handleSaveNotificationPreferences_(body, user) {
  if (!user) throw _apiError('AUTH_REQUIRED', 'يجب تسجيل الدخول أولاً', false);
  const supplied = body.preferences;
  if (!supplied || typeof supplied !== 'object' || Array.isArray(supplied)) {
    throw _apiError('INVALID_NOTIFICATION_PREFERENCES', 'تفضيلات الإشعارات غير صالحة', false);
  }
  const allowed = _notificationPreferenceKeysForRole_(user.role);
  const previous = _notificationPreferences_(user);
  const next = Object.assign({}, previous);
  Object.keys(supplied).forEach(key => {
    if (!allowed.includes(key) || typeof supplied[key] !== 'boolean') {
      throw _apiError('INVALID_NOTIFICATION_PREFERENCE', 'فئة الإشعار غير صالحة', false);
    }
    next[key] = supplied[key];
  });
  if (!_updateByField('Users', 'user_id', user.user_id, {
    notification_preferences: JSON.stringify(next),
    updated_at: _now(),
    updated_by: user.user_id
  })) {
    throw _apiError('USER_NOT_FOUND', 'تعذر حفظ تفضيلات الإشعارات', false);
  }
  _add('Audit_Log', {
    user_id: user.user_id,
    action: 'notification_preferences_updated',
    entity: 'Users',
    entity_id: user.user_id,
    details: JSON.stringify({ old: previous, new: next }),
    created_at: _now()
  });
  return _handleGetNotificationPreferences_(
    Object.assign({}, user, { notification_preferences: JSON.stringify(next) })
  );
}

function _resolveAnnouncementRecipients_(body) {
  const recipientType = String(body.recipient_type || body.target_type || '').trim().toLowerCase();
  const activeCustomerAccounts = _all('Users').filter(account =>
    _normalizeRole(account.role) === 'customer' &&
    String(account.status || '').toLowerCase() === 'active' &&
    String(account.customer_id || '').trim()
  );
  let recipients = [];
  let customerId = '';
  let customerTypes = [];
  if (recipientType === 'all') {
    recipients = activeCustomerAccounts;
  } else if (recipientType === 'customer') {
    customerId = String(body.customer_id || '').trim();
    if (!customerId) throw _apiError('CUSTOMER_REQUIRED', 'يجب اختيار زبون', false);
    recipients = activeCustomerAccounts.filter(account =>
      String(account.customer_id) === customerId
    );
  } else if (recipientType === 'customer_type') {
    customerTypes = Array.isArray(body.customer_types)
      ? body.customer_types.map(value => String(value).trim().toLowerCase()).filter(Boolean)
      : body.customer_type
        ? [String(body.customer_type).trim().toLowerCase()]
        : [];
    customerTypes = [...new Set(customerTypes)].sort();
    if (!customerTypes.length) throw _apiError('CUSTOMER_TYPE_REQUIRED', 'يجب اختيار نوع الزبائن', false);
    recipients = activeCustomerAccounts.filter(account =>
      customerTypes.includes(String(account.customer_type || '').trim().toLowerCase())
    );
  } else {
    throw _apiError('RECIPIENT_TYPE_REQUIRED', 'يجب تحديد نوع المستلمين', false);
  }
  recipients = recipients.filter(account => {
    const customer = _all('Customers').find(c =>
      String(c.customer_id) === String(account.customer_id)
    );
    if (!customer) return false;
    const status = String(customer.status || 'active').toLowerCase();
    const trialText = [
      customer.notes,
      customer.company_name,
      account.internal_notes,
      account.customer_type
    ].join(' ').toLowerCase();
    return status === 'active' &&
      !_isTrue_(customer.is_system_record) &&
      !/test|demo|trial|تجريب|اختبار/.test(trialText);
  });
  recipients = recipients.filter((account, index, list) =>
    list.findIndex(item => String(item.user_id) === String(account.user_id)) === index
  );
  return {
    recipient_type: recipientType,
    customer_id: customerId,
    customer_types: customerTypes,
    recipients: recipients,
  };
}

function _validateAnnouncementAdmin_(user) {
  if (!['admin', 'manager'].includes(_normalizeRole(user && user.role))) {
    throw _apiError('FORBIDDEN', 'ليس لديك صلاحية إرسال إشعارات إدارية', false);
  }
}

function _handlePreviewNotificationRecipients_(body, user) {
  _validateAnnouncementAdmin_(user);
  const title = String(body.title || '').trim();
  const messageBody = String(body.body || '').trim();
  if (!title || !messageBody) throw new Error('العنوان والرسالة مطلوبان');
  const target = _resolveAnnouncementRecipients_(body);
  return {
    success: true,
    recipient_count: target.recipients.length,
    recipient_type: target.recipient_type,
  };
}

function _handleSendNotification(body, user) {
  _validateAnnouncementAdmin_(user);
  const title = String(body.title || '').trim().substring(0, 100);
  const messageBody = String(body.body || '').trim().substring(0, 240);
  if (!title || !messageBody) throw new Error('العنوان والرسالة مطلوبان');
  const suppliedRequestId = String(body.client_request_id || '').trim();
  if (suppliedRequestId.length > 100) {
    throw _apiError('INVALID_CLIENT_REQUEST_ID', 'معرّف طلب الإرسال غير صالح', false);
  }
  const requestId = suppliedRequestId || 'legacy:' + Utilities.getUuid();
  const target = _resolveAnnouncementRecipients_(body);
  const requestPayloadHash = _digest(JSON.stringify({
    title: title,
    body: messageBody,
    recipient_type: target.recipient_type,
    customer_id: target.customer_id,
    customer_types: target.customer_types,
  }));
  _ensureFeatureSheets_();

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'هناك عملية إرسال إشعار قيد التنفيذ، حاول مجددًا', true);
  }
  let notificationIds = [];
  let isDuplicate = false;
  let resultRecipientCount = target.recipients.length;
  const requestNotificationByUser = {};
  try {
    const existing = _all('Notifications').filter(notification =>
      String(notification.created_by || '') === String(user.user_id || '') &&
      String(notification.client_request_id || '') === requestId
    );
    if (existing.length) {
      if (existing.some(notification =>
        String(notification.request_payload_hash || '') !== requestPayloadHash
      )) {
        throw _apiError(
          'CLIENT_REQUEST_ID_CONFLICT',
          'معرّف الإرسال مستخدم لمحتوى أو جمهور مختلف',
          false
        );
      }
      notificationIds = existing
        .map(notification => String(notification.notification_id || ''))
        .filter(Boolean);
      existing.forEach(notification => {
        requestNotificationByUser[
          String(notification.target_user_id || notification.user_id || '')
        ] = true;
      });
      isDuplicate = true;
      resultRecipientCount = Number(existing[0].recipient_count) || existing.length;
    }
    target.recipients.forEach(account => {
      const recipientUserId = String(account.user_id || '');
      if (requestNotificationByUser[recipientUserId]) return;
      const notificationId = _createNotificationRecord_(
        recipientUserId,
        title,
        messageBody,
        {
          event_type: 'general.announcement',
          event_id: 'announcement:' + requestId + ':' + recipientUserId,
          created_by: user.user_id,
          target_role: 'customer',
          customer_id: account.customer_id,
          recipient_type: target.recipient_type,
          recipient_count: resultRecipientCount,
          client_request_id: requestId,
          request_payload_hash: requestPayloadHash,
          deep_link: '/notifications',
          id_lock_held: true,
        },
        true
      );
      if (notificationId) {
        notificationIds.push(String(notificationId));
        requestNotificationByUser[recipientUserId] = true;
      }
    });
  } finally {
    lock.releaseLock();
  }

  let sentCount = 0;
  let pendingCount = 0;
  let failedCount = 0;
  let suppressedCount = 0;
  let expiredCount = 0;
  let unknownStatusCount = 0;
  notificationIds.forEach(notificationId => {
    try {
      _attemptNotificationSend_(notificationId);
    } catch (error) {
      Logger.log(
        'Announcement delivery failed id=' + notificationId + ': ' +
        String(error.message || error).substring(0, 200)
      );
    }
  });
  const notificationIdSet = {};
  notificationIds.forEach(id => { notificationIdSet[id] = true; });
  _all('Notifications').forEach(notification => {
    const id = String(notification.notification_id || '');
    if (!notificationIdSet[id]) return;
    switch (String(notification.status || '').toLowerCase()) {
      case 'sent':
        sentCount++;
        break;
      case 'pending':
        pendingCount++;
        break;
      case 'failed':
        failedCount++;
        break;
      case 'suppressed':
        suppressedCount++;
        break;
      case 'expired':
        expiredCount++;
        break;
      default:
        unknownStatusCount++;
    }
  });
  return {
    success: true,
    created_count: notificationIds.length,
    queued: notificationIds.length,
    recipient_count: resultRecipientCount,
    sent_count: sentCount,
    pending_count: pendingCount,
    failed_count: failedCount,
    suppressed_count: suppressedCount,
    expired_count: expiredCount,
    unknown_status_count: unknownStatusCount,
    recipient_type: target.recipient_type,
    client_request_id: requestId,
    notification_ids: notificationIds,
    is_duplicate: isDuplicate,
  };
}

function _sendNotification(userId, title, body, metadata, deferSend) {
  try {
    return _createNotificationRecord_(userId, title, body, metadata, deferSend);
  } catch (error) {
    Logger.log(
      'Notification queue failed for recipient ' + String(userId) + ': ' +
      String(error.message || error).substring(0, 300)
    );
    return null;
  }
}

function _createNotificationRecord_(userId, title, body, metadata, deferSend) {
  const recipient = _all('Users').find(account =>
    String(account.user_id) === String(userId) &&
    String(account.status || '').toLowerCase() === 'active'
  );
  if (!recipient) return null;

  const meta = metadata || {};
  const eventType = String(meta.event_type || meta.entity_type || 'general.notice');
  const orderId = String(meta.order_id || (meta.entity_type === 'order' ? meta.entity_id : '') || '');
  const invoiceId = String(meta.invoice_id || (meta.entity_type === 'invoice' ? meta.entity_id : '') || '');
  const productId = String(meta.product_id || (meta.entity_type === 'product' ? meta.entity_id : '') || '');
  const customerId = String(meta.customer_id || recipient.customer_id || '');
  const entityId = orderId || invoiceId || productId || String(meta.entity_id || '');
  const eventId = String(
    meta.event_id || eventType + ':' + (entityId || Utilities.getUuid())
  );
  const isCustomerRecipient = _normalizeRole(recipient.role) === 'customer';
  const deepLink = meta.deep_link || (orderId
    ? '/orders/' + encodeURIComponent(orderId)
    : invoiceId
      ? isCustomerRecipient
        ? '/statement'
        : '/invoices/' + encodeURIComponent(invoiceId)
      : productId
        ? '/products/' + encodeURIComponent(productId)
        : /^(payment|account)/.test(eventType)
          ? '/statement'
        : '/notifications');
  const now = _now();
  const dedupe = _notificationDedupe_();
  const dedupeKey = _notificationDedupeKey_(eventId, userId);
  if (dedupe[dedupeKey]) return dedupe[dedupeKey];

  const record = {
    notification_id: generateId('NTF', 1, meta.id_lock_held === true),
    event_id: eventId,
    event_type: eventType,
    title: String(title || '').substring(0, 100),
    body: String(body || '').substring(0, 240),
    target_role: _normalizeRole(meta.target_role || recipient.role),
    target_user_id: userId,
    customer_id: customerId,
    order_id: orderId,
    invoice_id: invoiceId,
    product_id: productId,
    deep_link: deepLink,
    created_at: now,
    sent_at: '',
    read_at: '',
    is_read: false,
    status: 'pending',
    created_by: meta.created_by || 'system',
    retry_count: 0,
    last_error: '',
    last_attempt_at: '',
    delivered_device_ids: '[]',
    user_id: userId,
    type: eventType.split('.')[0],
    entity_type: eventType.split('.')[0],
    entity_id: orderId || invoiceId || productId || '',
    recipient_type: String(meta.recipient_type || (meta.target_role ? 'role' : 'user')).substring(0, 40),
    recipient_count: Number(meta.recipient_count || 1),
    client_request_id: String(meta.client_request_id || ''),
    request_payload_hash: String(meta.request_payload_hash || '')
  };
  _add('Notifications', record);
  dedupe[dedupeKey] = record.notification_id;
  // لا يُرسل FCM داخل قفل العمل؛ يُرسل _flushDeferredNotifications_ بعد الإفراج عنه، والمتبقي يلتقطه retryPendingNotifications
  if (deferSend !== true) _deferredNotificationIds_.push(record.notification_id);
  return record.notification_id;
}

function _notifyRole(role, title, body, metadata) {
  const normalizedRole = _normalizeRole(role);
  const users = _all('Users').filter(u =>
    _normalizeRole(u.role) === normalizedRole &&
    String(u.status || '').toLowerCase() === 'active'
  );
  users.forEach(u => {
    _sendNotification(u.user_id, title, body, metadata);
  });
}

function _sendNotificationToRoles(rolesStr, title, messageBody, eventType, entityId, metadata, idLockHeld, deferSend) {
  try {
    const roles = String(rolesStr || '').split(',').map(_normalizeRole);
    const users = _all('Users').filter(u =>
      roles.includes(_normalizeRole(u.role)) &&
      String(u.status || '').toLowerCase() === 'active'
    );
    const resolvedEventType = eventType ||
      (metadata && metadata.event_type) || 'general.notice';
    const resolvedEntityId = entityId || (metadata && metadata.entity_id) || '';
    const meta = Object.assign({}, metadata || {}, {
      event_type: resolvedEventType,
      entity_id: resolvedEntityId,
      id_lock_held: idLockHeld === true || (metadata && metadata.id_lock_held === true),
      event_id: (metadata && metadata.event_id) ||
        resolvedEventType + ':' + (resolvedEntityId || Utilities.getUuid())
    });
    users.forEach(user => {
      _sendNotification(user.user_id, title, messageBody, Object.assign({}, meta, {
        target_role: _normalizeRole(user.role)
      }), deferSend === true);
    });
  } catch (error) {
    Logger.log(
      'Role notification queue failed: ' +
      String(error.message || error).substring(0, 300)
    );
  }
}

function _handleRegisterUserDevice(body, user) {
  const deviceId = String(body.device_id || '').trim();
  const fcmToken = String(body.fcm_token || '').trim();
  const fcmTargetType = String(body.fcm_target_type || 'token').trim().toLowerCase();
  if (!deviceId || deviceId.length > 120 || fcmToken.length < 20 || fcmToken.length > 4096) {
    throw _apiError('INVALID_DEVICE', 'بيانات الجهاز أو رمز الإشعارات غير صالحة', false);
  }
  if (fcmTargetType !== 'token' && fcmTargetType !== 'fid') {
    throw _apiError('INVALID_DEVICE_TARGET', 'نوع تسجيل الإشعارات غير صالح', false);
  }
  const platform = String(body.platform || '').toLowerCase();
  if (platform !== 'android' && platform !== 'ios') {
    throw _apiError('UNSUPPORTED_PLATFORM', 'نظام التشغيل هذا غير مدعوم حالياً للإشعارات', false);
  }

  const sheet = _ss().getSheetByName('User_Devices');
  if (!sheet) throw new Error('جدول الأجهزة غير مهيأ. شغّل setupSystem أولاً');
  const data = sheet.getDataRange().getValues();
  const headers = data[0].map(String);
  const deviceIdx = headers.indexOf('device_id');
  const userIdx = headers.indexOf('user_id');
  const tokenIdx = headers.indexOf('fcm_token');
  const activeIdx = headers.indexOf('is_active');
  const enabledIdx = headers.indexOf('enabled');
  const platformIdx = headers.indexOf('platform');
  const previousToken = String(body.previous_fcm_token || '').trim();

  for (let i = 1; i < data.length; i++) {
    const sameDevice = String(data[i][deviceIdx]) === deviceId;
    const sameToken = String(data[i][tokenIdx]) === fcmToken;
    const oldToken = previousToken && String(data[i][tokenIdx]) === previousToken &&
      String(data[i][userIdx]) === String(user.user_id);
    if (oldToken ||
        (sameToken && !sameDevice) ||
        ((sameDevice || sameToken) &&
          String(data[i][userIdx]) !== String(user.user_id))) {
      if (activeIdx >= 0) sheet.getRange(i + 1, activeIdx + 1).setValue(false);
      if (enabledIdx >= 0) sheet.getRange(i + 1, enabledIdx + 1).setValue(false);
    }
  }

  const now = _now();
  const existingRow = data.findIndex((row, index) =>
    index > 0 && String(row[deviceIdx]) === deviceId
  );
  const record = {
    device_id: deviceId,
    user_id: user.user_id,
    fcm_token: fcmToken,
    fcm_target_type: fcmTargetType,
    platform: platform,
    app_version: String(body.app_version || 'unknown').substring(0, 40),
    last_active_at: now,
    is_active: true,
    enabled: true,
    created_at: existingRow > 0
      ? data[existingRow][headers.indexOf('created_at')]
      : now,
    updated_at: now
  };
  if (existingRow > 0) {
    const rowNumber = existingRow + 1;
    headers.forEach((header, index) => {
      if (record[header] !== undefined) {
        sheet.getRange(rowNumber, index + 1).setValue(record[header]);
      }
    });
  } else {
    _add('User_Devices', record);
  }

  _all('Notifications')
    .filter(notification =>
      String(notification.target_user_id || notification.user_id) ===
        String(user.user_id) &&
      ['pending', 'failed'].includes(String(notification.status || ''))
    )
    .forEach(notification => {
      _updateByField('Notifications', 'notification_id', notification.notification_id, {
        status: 'pending',
        retry_count: 0,
        last_error: ''
      });
    });
  _retryPendingNotificationsForUser_(user.user_id);
  return { success: true, device_id: deviceId, is_active: true };
}

function _handleDeactivateUserDevice(body, user) {
  const deviceId = String(body.device_id || '').trim();
  if (!deviceId) throw _apiError('DEVICE_REQUIRED', 'معرف الجهاز مطلوب', false);
  const sheet = _ss().getSheetByName('User_Devices');
  const data = sheet.getDataRange().getValues();
  const headers = data[0].map(String);
  const deviceIdx = headers.indexOf('device_id');
  const userIdx = headers.indexOf('user_id');
  const activeIdx = headers.indexOf('is_active');
  const enabledIdx = headers.indexOf('enabled');
  const updatedIdx = headers.indexOf('updated_at');
  let deactivated = false;
  for (let i = 1; i < data.length; i++) {
    if (String(data[i][deviceIdx]) !== deviceId) continue;
    if (String(data[i][userIdx]) !== String(user.user_id)) {
      throw _apiError('FORBIDDEN', 'لا يمكن إلغاء تسجيل جهاز مستخدم آخر', false);
    }
    if (activeIdx >= 0) sheet.getRange(i + 1, activeIdx + 1).setValue(false);
    if (enabledIdx >= 0) sheet.getRange(i + 1, enabledIdx + 1).setValue(false);
    if (updatedIdx >= 0) sheet.getRange(i + 1, updatedIdx + 1).setValue(_now());
    deactivated = true;
  }
  return { success: true, deactivated: deactivated };
}

function _handleRetryNotification(body, user) {
  _needRole(user, ['admin', 'manager']);
  const notificationId = String(body.notification_id || '').trim();
  if (!notificationId) throw _apiError('NOTIFICATION_REQUIRED', 'معرف الإشعار مطلوب', false);
  const notification = _all('Notifications').find(item =>
    String(item.notification_id) === notificationId
  );
  if (!notification) throw _apiError('NOTIFICATION_NOT_FOUND', 'الإشعار غير موجود', false);
  if (!['failed', 'pending'].includes(String(notification.status || ''))) {
    throw _apiError('INVALID_NOTIFICATION_STATUS', 'لا يمكن إعادة إرسال هذا الإشعار', false);
  }
  _attemptNotificationSend_(notificationId);
  return { success: true };
}

function _notificationChannel_(eventType) {
  const type = String(eventType || '').toLowerCase();
  if (type.indexOf('order') === 0) return 'orders';
  if (/^(invoice|payment|account)/.test(type)) return 'invoices';
  if (type.indexOf('warehouse') === 0) return 'warehouse';
  if (type.indexOf('shipping') === 0) return 'shipping';
  if (/^(inventory|alert)/.test(type)) return 'alerts';
  return 'general';
}

let _deferredNotificationIds_ = [];
let _notificationDedupeCache_ = null;
const NOTIFICATION_RETENTION_DAYS_ = 90;
const NOTIFICATION_CLEANUP_PROPERTY_ = 'NOTIFICATIONS_CLEANUP_AT';

function _notificationDedupeKey_(eventId, userId) {
  return String(eventId || '') + '|' + String(userId || '');
}

function _notificationDedupe_() {
  if (_notificationDedupeCache_) return _notificationDedupeCache_;
  const index = Object.create(null);
  _all('Notifications').forEach(item => {
    const key = _notificationDedupeKey_(item.event_id, item.target_user_id || item.user_id);
    if (!index[key]) index[key] = item.notification_id;
  });
  _notificationDedupeCache_ = index;
  return index;
}

function _flushDeferredNotifications_() {
  const ids = _deferredNotificationIds_.splice(0);
  ids.forEach(notificationId => {
    try {
      _attemptNotificationSend_(notificationId);
    } catch (error) {
      const message = String(error.message || error).substring(0, 500);
      Logger.log('FCM notification attempt failed id=' + notificationId +
        ' code=' + message.substring(0, 100));
      try {
        _updateByField('Notifications', 'notification_id', notificationId, {
          status: 'failed',
          last_error: message
        });
      } catch (updateError) {
        Logger.log('Notification status update failed id=' + notificationId);
      }
    }
  });
}

function _recentRowObjects_(name, limit) {
  const sheet = _ss().getSheetByName(name);
  if (!sheet || sheet.getLastRow() < 2) return [];
  const width = sheet.getLastColumn();
  const headers = sheet.getRange(1, 1, 1, width).getValues()[0].map(h => String(h).trim());
  const first = Math.max(2, sheet.getLastRow() - limit + 1);
  return sheet.getRange(first, 1, sheet.getLastRow() - first + 1, width).getValues()
    .filter(row => row.join('').trim() !== '')
    .map(row => Object.fromEntries(headers.map((h, i) => [h, row[i]])));
}

function _cleanupOldNotifications_(now) {
  const sheet = _ss().getSheetByName('Notifications');
  if (!sheet || sheet.getLastRow() < 2) return 0;
  const width = sheet.getLastColumn();
  const values = sheet.getRange(1, 1, sheet.getLastRow(), width).getValues();
  const headers = values[0].map(h => String(h).trim());
  const createdIdx = headers.indexOf('created_at');
  const statusIdx = headers.indexOf('status');
  if (createdIdx < 0 || statusIdx < 0) return 0;
  const cutoff = now - NOTIFICATION_RETENTION_DAYS_ * 86400000;
  const rows = values.slice(1);
  // الإشعارات غير المرسلة تبقى لأن إعادة المحاولة تعتمد عليها
  const kept = rows.filter(row => {
    if (row.join('').trim() === '') return false;
    if (['pending', 'failed'].includes(String(row[statusIdx] || ''))) return true;
    const created = new Date(row[createdIdx]).getTime();
    return !(Number.isFinite(created) && created < cutoff);
  });
  const removed = rows.length - kept.length;
  if (removed === 0) return 0;
  if (kept.length) sheet.getRange(2, 1, kept.length, width).setValues(kept);
  sheet.deleteRows(kept.length + 2, removed);
  _notificationDedupeCache_ = null;
  return removed;
}

function _maybeCleanupOldNotifications_(now) {
  const properties = PropertiesService.getScriptProperties();
  const previous = properties.getProperty(NOTIFICATION_CLEANUP_PROPERTY_);
  if (previous && now - new Date(previous).getTime() < 24 * 3600000) return 0;
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(5000)) return 0;
  try {
    const removed = _cleanupOldNotifications_(now);
    properties.setProperty(NOTIFICATION_CLEANUP_PROPERTY_, new Date(now).toISOString());
    return removed;
  } finally {
    lock.releaseLock();
  }
}

function _attemptNotificationSend_(notificationId) {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(1000)) {
    throw new Error('NOTIFICATION_SEND_BUSY');
  }
  try {
    return _attemptNotificationSendLocked_(notificationId);
  } finally {
    lock.releaseLock();
  }
}

function _attemptNotificationSendLocked_(notificationId) {
  const startedAt = Date.now();
  const notification = _all('Notifications').find(item =>
    String(item.notification_id) === String(notificationId)
  );
  if (!notification) throw new Error('الإشعار غير موجود');
  if (String(notification.status || '') === 'sent') return true;
  const ownerId = notification.target_user_id || notification.user_id;
  const recipient = _all('Users').find(account =>
    String(account.user_id) === String(ownerId) &&
    String(account.status || '').toLowerCase() === 'active'
  );
  if (!recipient ||
      (notification.target_role &&
       _normalizeRole(notification.target_role) !== _normalizeRole(recipient.role))) {
    _deactivateAllUserDevices_(ownerId);
    _updateByField('Notifications', 'notification_id', notificationId, {
      status: 'failed',
      last_error: 'RECIPIENT_NOT_ACTIVE_OR_ROLE_CHANGED',
      last_attempt_at: _now()
    });
    return false;
  }
  if (!_notificationPreferenceEnabled_(recipient, notification.event_type)) {
    _updateByField('Notifications', 'notification_id', notificationId, {
      status: 'suppressed',
      last_error: '',
      last_attempt_at: _now()
    });
    Logger.log('FCM notification suppressed by recipient preference id=' +
      notificationId);
    return true;
  }
  const shortTtl = [
    'order.created',
    'order.ready_for_preparation',
    'shipping.shipped',
    'alert.low_stock'
  ].includes(String(notification.event_type || ''));
  const ttlMs = shortTtl ? 60 * 60 * 1000 : 6 * 60 * 60 * 1000;
  const createdAt = Date.parse(notification.created_at || 0);
  if (Number.isFinite(createdAt) && createdAt > 0 &&
      Date.now() - createdAt > ttlMs) {
    _updateByField('Notifications', 'notification_id', notificationId, {
      status: 'expired',
      last_error: 'NOTIFICATION_EXPIRED',
      last_attempt_at: _now()
    });
    Logger.log('FCM notification expired id=' + notificationId);
    return false;
  }
  const devices = _all('User_Devices').filter(device =>
    String(device.user_id) === String(ownerId) &&
    (device.enabled === undefined || device.enabled === null || device.enabled === ''
      ? (device.is_active === true ||
          String(device.is_active).toLowerCase() === 'true' ||
          String(device.is_active) === '1')
      : (device.enabled === true ||
          String(device.enabled).toLowerCase() === 'true' ||
          String(device.enabled) === '1')) &&
    String(device.fcm_token || '').length > 20
  );
  if (!devices.length) {
    const retryCount = Number(notification.retry_count || 0) + 1;
    _updateByField('Notifications', 'notification_id', notificationId, {
      status: 'pending',
      last_error: 'NO_ACTIVE_DEVICE',
      retry_count: retryCount,
      last_attempt_at: _now()
    });
    Logger.log('FCM notification pending id=' + notificationId + ' reason=no_active_device');
    return false;
  }

  let deliveredDeviceIds = [];
  try {
    const priorIds = JSON.parse(notification.delivered_device_ids || '[]');
    if (Array.isArray(priorIds)) deliveredDeviceIds = priorIds.map(String);
  } catch (error) {
    Logger.log(
      'Invalid delivery ledger for notification ' + notificationId + ': ' +
      String(error.message || error).substring(0, 120)
    );
  }
  const delivered = new Set(deliveredDeviceIds);
  const now = _now();
  const attempt = Number(notification.retry_count || 0) + 1;
  _updateByField('Notifications', 'notification_id', notificationId, {
    retry_count: attempt,
    last_attempt_at: now,
    last_error: ''
  });
  const channelId = _notificationChannel_(notification.event_type);
  const payload = {
    type: String(notification.event_type || 'general.notice'),
    order_id: String(notification.order_id || ''),
    invoice_id: String(notification.invoice_id || ''),
    product_id: String(notification.product_id || ''),
    notification_id: String(notification.notification_id),
    event_id: String(notification.event_id || ''),
    target_user_id: String(ownerId),
    target_role: _normalizeRole(recipient.role),
    event_time: String(notification.created_at || now),
    channel_id: channelId,
    deep_link: String(notification.deep_link || '/notifications'),
    title: String(notification.title || 'إشعار جديد'),
    body: String(notification.body || 'لديك إشعار جديد في Orca Order.'),
    entity_type: String(notification.entity_type || ''),
    entity_id: String(notification.entity_id || '')
  };
  let allDelivered = true;
  const errors = [];
  devices.forEach(device => {
    if (delivered.has(String(device.device_id))) return;
    try {
      _sendFcmMessage_(
        device.fcm_token,
        payload,
        true,
        String(device.fcm_target_type || 'token').toLowerCase(),
        ttlMs / 1000
      );
      delivered.add(String(device.device_id));
      _updateByField('Notifications', 'notification_id', notificationId, {
        delivered_device_ids: JSON.stringify(Array.from(delivered))
      });
    } catch (error) {
      allDelivered = false;
      const errorCode = String(error.message || error);
      errors.push(errorCode.substring(0, 120));
      if (errorCode.indexOf('UNREGISTERED') >= 0 ||
          errorCode.indexOf('SENDER_ID_MISMATCH') >= 0) {
        _updateByField('User_Devices', 'device_id', device.device_id, {
          is_active: false,
          enabled: false,
          updated_at: _now()
        });
      }
    }
  });
  allDelivered = allDelivered && devices.every(device =>
    delivered.has(String(device.device_id))
  );
  const retryableFailure = errors.length > 0 &&
    errors.every(_notificationErrorRetryable_);
  _updateByField('Notifications', 'notification_id', notificationId, allDelivered
    ? { status: 'sent', sent_at: _now(), last_error: '' }
    : {
        status: retryableFailure ? 'pending' : 'failed',
        last_error: errors.join(' | ').substring(0, 500)
      });
  Logger.log(
    'FCM notification ' + notificationId +
    ' accepted_devices=' + delivered.size +
    ' active_devices=' + devices.length +
    ' result=' + (allDelivered ? 'accepted' : 'partial_or_failed') +
    ' elapsed_ms=' + (Date.now() - startedAt)
  );
  return allDelivered;
}

function _notificationErrorRetryable_(error) {
  return /(?:HTTP_(?:408|429|5\d\d)|OAUTH_HTTP_(?:408|429|5\d\d)|UNAVAILABLE|INTERNAL|RESOURCE_EXHAUSTED|QUOTA_EXCEEDED|DEADLINE_EXCEEDED|NETWORK|TIMEOUT|TIMED OUT|SERVICE UNAVAILABLE|TOO MANY REQUESTS|NOTIFICATION_SEND_BUSY)/i
    .test(String(error || ''));
}

// Role topics are public broadcasts, not an authorization boundary.
function sendFCMNotification(topic, title, body, screenRoute, orderId) {
  const allowedTopics = ['role_admin', 'role_manager', 'role_accountant',
    'role_warehouse', 'role_salesperson', 'role_customer'];
  const target = String(topic || '').trim();
  const route = String(screenRoute || '/notifications').trim();
  const id = String(orderId || '').trim();
  if (!allowedTopics.includes(target)) throw new Error('Invalid FCM role topic');
  if (!String(title || '').trim() || !String(body || '').trim()) {
    throw new Error('FCM title and body are required');
  }
  if (!['/notifications', '/orders'].includes(route) ||
      (route === '/orders' && !id)) {
    throw new Error('Invalid FCM route or missing order ID');
  }
  const role = target.substring('role_'.length);
  const eventType = route === '/orders' ? 'order.notice' : 'general.announcement';
  const eventId = eventType + ':' + (id || Utilities.getUuid());
  const recipients = _all('Users').filter(account =>
    _normalizeRole(account.role) === _normalizeRole(role) &&
    String(account.status || '').toLowerCase() === 'active'
  );
  recipients.forEach(account => _sendNotification(
    account.user_id,
    String(title).trim().substring(0, 100),
    String(body).trim().substring(0, 240),
    {
      event_id: eventId,
      event_type: eventType,
      entity_type: route === '/orders' ? 'order' : 'general',
      entity_id: id,
      order_id: route === '/orders' ? id : '',
      target_role: role,
      recipient_type: 'role',
      recipient_count: recipients.length,
      deep_link: route
    }
  ));
  return { success: true, queued: recipients.length };
}

function _sendFcmMessage_(fcmToken, payload, highPriority, targetType, ttlSeconds) {
  const properties = PropertiesService.getScriptProperties();
  const serviceAccountText = properties.getProperty('FCM_SERVICE_ACCOUNT_JSON');
  if (!serviceAccountText) throw new Error('FCM_SERVICE_ACCOUNT_JSON is not configured');
  const serviceAccount = JSON.parse(serviceAccountText);
  const accessToken = _getFcmAccessToken_(serviceAccount);
  const targetField = String(targetType || 'token').toLowerCase() === 'fid'
    ? 'fid'
    : 'token';
  const ttl = ttlSeconds || (highPriority ? 3600 : 21600);
  const messageTarget = {};
  messageTarget[targetField] = fcmToken;
  const message = {
    message: Object.assign({
      notification: { title: payload.title, body: payload.body },
      data: Object.fromEntries(
        Object.keys(payload)
          .filter(key => key !== 'title' && key !== 'body')
          .map(key => [key, String(payload[key])])
      ),
      android: {
        priority: highPriority ? 'HIGH' : 'NORMAL',
        ttl: ttl + 's',
        notification: {
          channel_id: payload.channel_id,
          tag: String(payload.notification_id),
          visibility: 'PRIVATE',
          sound: 'default'
        }
      },
      apns: {
        headers: {
          'apns-push-type': 'alert',
          'apns-priority': '10',
          'apns-collapse-id': String(payload.notification_id),
          'apns-expiration': String(Math.floor(Date.now() / 1000) + ttl)
        }
      }
    }, messageTarget)
  };
  const response = UrlFetchApp.fetch(
    'https://fcm.googleapis.com/v1/projects/' +
      encodeURIComponent(serviceAccount.project_id) + '/messages:send',
    {
      method: 'post',
      contentType: 'application/json',
      headers: { Authorization: 'Bearer ' + accessToken },
      payload: JSON.stringify(message),
      muteHttpExceptions: true
    }
  );
  const code = response.getResponseCode();
  const content = response.getContentText();
  if (code < 200 || code >= 300) {
    let status = '';
    let errorCode = '';
    try {
      const parsed = JSON.parse(content || '{}');
      const details = parsed.error && Array.isArray(parsed.error.details)
        ? parsed.error.details : [];
      status = String(parsed.error && parsed.error.status || '');
      const fcmDetail = details.find(detail =>
        String(detail['@type'] || '').indexOf('FcmError') >= 0
      );
      errorCode = String(fcmDetail && fcmDetail.errorCode || status || '');
    } catch (error) {
      errorCode = 'UNPARSEABLE_RESPONSE';
    }
    throw new Error(
      'FCM_' + (errorCode || 'SEND_FAILED') + '_HTTP_' + code
    );
  }
}

function _getFcmAccessToken_(serviceAccount) {
  const cache = CacheService.getScriptCache();
  const cached = cache.get('orca_fcm_access_token');
  if (cached) return cached;
  if (!serviceAccount.client_email || !serviceAccount.private_key ||
      !serviceAccount.project_id) {
    throw new Error('FCM service account JSON is incomplete');
  }
  const now = Math.floor(Date.now() / 1000);
  const base64Url = value => Utilities.base64EncodeWebSafe(value).replace(/=+$/g, '');
  const header = base64Url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claims = base64Url(JSON.stringify({
    iss: serviceAccount.client_email,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token',
    iat: now,
    exp: now + 3600
  }));
  const unsignedJwt = header + '.' + claims;
  const signature = base64Url(
    Utilities.computeRsaSha256Signature(unsignedJwt, serviceAccount.private_key)
  );
  const response = UrlFetchApp.fetch('https://oauth2.googleapis.com/token', {
    method: 'post',
    contentType: 'application/x-www-form-urlencoded',
    payload: {
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion: unsignedJwt + '.' + signature
    },
    muteHttpExceptions: true
  });
  const code = response.getResponseCode();
  const result = JSON.parse(response.getContentText() || '{}');
  if (code < 200 || code >= 300 || !result.access_token) {
    throw new Error('FCM_OAUTH_HTTP_' + code + ': ' +
      String(result.error_description || result.error || 'OAuth token request failed'));
  }
  cache.put('orca_fcm_access_token', result.access_token, 3300);
  return result.access_token;
}

function _retryPendingNotificationsForUser_(userId) {
  _all('Notifications')
    .filter(notification =>
      String(notification.target_user_id || notification.user_id) === String(userId) &&
      ['pending', 'failed'].includes(String(notification.status || '')) &&
      Number(notification.retry_count || 0) < 5 &&
      (String(notification.status || '') !== 'failed' ||
        _notificationErrorRetryable_(notification.last_error))
    )
    .forEach(notification => {
      try {
        _attemptNotificationSend_(notification.notification_id);
      } catch (error) {
        Logger.log('Retry failed for ' + notification.notification_id + ': ' + error.message);
      }
    });
}

function retryPendingNotifications() {
  const retryDelaysMinutes = [1, 5, 15, 60, 240];
  const now = Date.now();
  _maybeCleanupOldNotifications_(now);
  _recentRowObjects_('Notifications', 500)
    .filter(notification => {
      const status = String(notification.status || '');
      const attempts = Number(notification.retry_count || 0);
      if (!['pending', 'failed'].includes(status) || attempts >= 5) return false;
      if (status === 'failed' &&
          !_notificationErrorRetryable_(notification.last_error)) return false;
      const lastAttempt = Date.parse(notification.last_attempt_at ||
        notification.created_at || 0);
      return !Number.isFinite(lastAttempt) ||
        now - lastAttempt >=
          retryDelaysMinutes[Math.max(0, Math.min(attempts - 1, 4))] * 60000;
    })
    .forEach(notification => {
      try {
        _attemptNotificationSend_(notification.notification_id);
      } catch (error) {
        Logger.log('Scheduled notification retry failed for ' +
          notification.notification_id + ': ' + error.message);
      }
    });
}

function sendWeeklyCustomerBalanceNotifications() {
  const now = new Date();
  const zone = Session.getScriptTimeZone() || 'Asia/Damascus';
  const dateKey = Utilities.formatDate(now, zone, 'yyyy-MM-dd');
  const hour = Number(Utilities.formatDate(now, zone, 'HH'));
  const minute = Number(Utilities.formatDate(now, zone, 'mm'));
  const weekDay = Utilities.formatDate(now, zone, 'EEE');
  if (weekDay !== 'Thu' && weekDay !== 'Thursday') return { success: true, sent: 0, skipped: 'not_thursday' };

  const syntheticAdmin = { user_id: 'SYSTEM', role: 'admin', status: 'active' };
  let sent = 0;
  _all('Customers').forEach(customer => {
    if (String(customer.status || 'active').toLowerCase() !== 'active') return;
    if (_isTrue_(customer.is_system_record) || String(customer.customer_id) === 'CUS-SHOP') return;
    const trialText = [
      customer.notes,
      customer.company_name,
      customer.full_name
    ].join(' ').toLowerCase();
    if (/test|demo|trial|تجريب|اختبار/.test(trialText)) return;

    const accounts = _all('Users').filter(account =>
      _normalizeRole(account.role) === 'customer' &&
      String(account.status || '').toLowerCase() === 'active' &&
      String(account.customer_id) === String(customer.customer_id)
    );
    if (!accounts.length) return;

    let finalBalance = 0;
    try {
      const statement = _handleGetCustomerStatement(
        { customer_id: customer.customer_id },
        syntheticAdmin
      );
      finalBalance = Number(statement.finalBalance || 0);
    } catch (error) {
      Logger.log('Weekly balance statement failed for ' + customer.customer_id + ': ' +
        String(error.message || error));
      return;
    }
    if (!Number.isFinite(finalBalance) || finalBalance <= 0) return;

    const roundedBalance = Math.round(finalBalance * 100) / 100;
    const eventId = 'balance.weekly:' + dateKey + ':' + customer.customer_id;
    accounts.forEach(account => {
      if (_notificationDedupe_()[_notificationDedupeKey_(eventId, account.user_id)]) return;
      const title = 'تنبيه رصيد متبقٍ';
      const body = 'لديك رصيد متبقٍ بقيمة: ' + roundedBalance.toFixed(2) + ' دولار. يرجى مراجعة كشف حسابك.';
      const created = _sendNotification(
        account.user_id,
        title,
        body,
        {
          event_id: eventId,
          event_type: 'account.balance_weekly',
          created_by: 'SYSTEM',
          target_role: 'customer',
          customer_id: customer.customer_id,
          recipient_type: 'weekly_customer',
          recipient_count: 1,
          deep_link: '/statement'
        }
      );
      if (created) sent++;
    });
  });
  _flushDeferredNotifications_();
  Logger.log('Weekly customer balance notifications date=' + dateKey +
    ' time=' + hour + ':' + minute + ' sent=' + sent);
  return { success: true, sent: sent, date: dateKey };
}

function installWeeklyCustomerBalanceTrigger() {
  ScriptApp.getProjectTriggers().forEach(trigger => {
    if (trigger.getHandlerFunction() === 'sendWeeklyCustomerBalanceNotifications') {
      ScriptApp.deleteTrigger(trigger);
    }
  });
  ScriptApp.newTrigger('sendWeeklyCustomerBalanceNotifications')
    .timeBased()
    .onWeekDay(ScriptApp.WeekDay.THURSDAY)
    .atHour(11)
    .nearMinute(11)
    .create();
}

function installNotificationRetryTrigger() {
  ScriptApp.getProjectTriggers().forEach(trigger => {
    if (trigger.getHandlerFunction() === 'retryPendingNotifications') {
      ScriptApp.deleteTrigger(trigger);
    }
  });
  ScriptApp.newTrigger('retryPendingNotifications').timeBased().everyMinutes(5).create();
}

function _deactivateAllUserDevices_(userId) {
  const sheet = _ss().getSheetByName('User_Devices');
  if (!sheet) return;
  const data = sheet.getDataRange().getValues();
  if (data.length < 2) return;
  const headers = data[0].map(String);
  const userIdx = headers.indexOf('user_id');
  const activeIdx = headers.indexOf('is_active');
  const enabledIdx = headers.indexOf('enabled');
  const updatedIdx = headers.indexOf('updated_at');
  for (let i = 1; i < data.length; i++) {
    if (String(data[i][userIdx]) !== String(userId)) continue;
    if (activeIdx >= 0) sheet.getRange(i + 1, activeIdx + 1).setValue(false);
    if (enabledIdx >= 0) sheet.getRange(i + 1, enabledIdx + 1).setValue(false);
    if (updatedIdx >= 0) sheet.getRange(i + 1, updatedIdx + 1).setValue(_now());
  }
}

function _hasRecentNotification_(eventType, entityId, since) {
  return _all('Notifications').some(notification =>
    String(notification.event_type || '') === eventType &&
    String(notification.order_id || '') === String(entityId) &&
    Date.parse(notification.created_at || 0) >= since
  );
}

function _safeCancellationReason_(reason) {
  const value = String(reason || '').trim().substring(0, 100);
  if (/[0-9$€£]/.test(value) ||
      /(usd|syp|دولار|ليرة|سعر|مبلغ|رصيد|هاتف|جوال|رقم هاتف)/i.test(value)) {
    return 'السبب محفوظ في تفاصيل الطلب';
  }
  return 'السبب: ' + value;
}

function runNotificationReminders() {
  const now = Date.now();
  const orders = _all('Orders');
  orders.forEach(order => {
    const status = String(order.status || '').toLowerCase();
    const updatedAt = Date.parse(order.updated_at || order.created_at || 0);
    const pricedAt = Date.parse(order.priced_at || order.updated_at || order.created_at || 0);
    if (!Number.isFinite(updatedAt)) return;
    if (['pending', 'submitted', 'customer_changed'].includes(status) &&
        now - updatedAt >= 30 * 60000 &&
        !_hasRecentNotification_('order.unpriced_reminder', order.order_id, now - 6 * 3600000)) {
      _sendNotificationToRoles(
        'admin,accountant',
        'طلب بانتظار التسعير',
        'الطلب #' + (order.order_number || order.order_id) + ' بانتظار المراجعة والتسعير.',
        'order.unpriced_reminder',
        order.order_id,
        { order_id: order.order_id, customer_id: order.customer_id, id_lock_held: true },
        true
      );
    }
    if (status === 'priced' && now - pricedAt >= 24 * 3600000 &&
        !_hasRecentNotification_('order.customer_approval_reminder', order.order_id, now - 24 * 3600000)) {
      const customerUser = _all('Users').find(account =>
        String(account.customer_id) === String(order.customer_id) &&
        String(account.status || '').toLowerCase() === 'active'
      );
      if (customerUser) {
        _sendNotification(
          customerUser.user_id,
          'طلب بانتظار موافقتك',
          'الطلب #' + (order.order_number || order.order_id) + ' بانتظار مراجعتك.',
          {
            event_type: 'order.customer_approval_reminder',
            order_id: order.order_id,
            customer_id: order.customer_id
          }
        );
      }
    }
  });
  _flushDeferredNotifications_();
}

function installNotificationRemindersTrigger() {
  ScriptApp.getProjectTriggers().forEach(trigger => {
    if (trigger.getHandlerFunction() === 'runNotificationReminders') {
      ScriptApp.deleteTrigger(trigger);
    }
  });
  ScriptApp.newTrigger('runNotificationReminders').timeBased().everyHours(1).create();
}

// ============================================================
// 15. التقارير والإحصائيات (Reports & Dashboard)
// ============================================================
function _handleSalesDiscountsReport_(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  const from = body.from_date
    ? Date.parse(String(body.from_date).slice(0, 10) + 'T00:00:00Z')
    : -Infinity;
  const to = body.to_date
    ? Date.parse(String(body.to_date).slice(0, 10) + 'T23:59:59.999Z')
    : Infinity;
  if (Number.isNaN(from) || Number.isNaN(to) || from > to) {
    throw _apiError('INVALID_DATE_RANGE', 'نطاق التاريخ غير صالح', false);
  }
  const entries = _all('Sales_Discounts').filter(row => {
    const time = Date.parse(row.created_at || '');
    return Number.isFinite(Number(row.amount)) &&
      Number.isFinite(time) && time >= from && time <= to &&
      (!body.customer_id || String(row.customer_id) === String(body.customer_id)) &&
      (!body.created_by || String(row.created_by) === String(body.created_by)) &&
      (!body.currency || String(row.currency).toUpperCase() ===
        String(body.currency).toUpperCase()) &&
      (!body.reason || String(row.reason || '').includes(String(body.reason)));
  }).sort((a, b) => Date.parse(a.created_at) - Date.parse(b.created_at));
  const allDiscountEntries = _all('Sales_Discounts');
  const hasPostedEntry = (sourceType, sourceId) => allDiscountEntries.some(row =>
    String(row.source_type) === sourceType &&
    String(row.source_id) === String(sourceId) &&
    String(row.entry_type || 'sale_discount') === 'sale_discount'
  );
  const legacyUnposted = [];
  _all('Orders').forEach(order => {
    const discount = Number(order.discount || 0);
    if (discount > 0 && _isOrderFinanciallyPosted_(order) &&
        !hasPostedEntry('order', order.order_id)) {
      legacyUnposted.push({
        source_type: 'order',
        source_id: order.order_id,
        customer_id: order.customer_id || '',
        customer_name: order.customer_name || '',
        amount: discount,
        currency: String(order.currency || 'USD').toUpperCase(),
        created_at: order.financial_posted_at || order.created_at || '',
        warning: 'حسم تاريخي غير ممثل في دفتر الحسومات؛ لم يُنشأ قيد تلقائي',
      });
    }
  });
  _all('Sales_Invoices').forEach(invoice => {
    const discount = Number(invoice.discount || 0);
    if (discount > 0 && String(invoice.status).toLowerCase() === 'posted' &&
        !hasPostedEntry('sales_invoice', invoice.invoice_id)) {
      legacyUnposted.push({
        source_type: 'sales_invoice',
        source_id: invoice.invoice_id,
        customer_id: invoice.customer_id || '',
        customer_name: invoice.customer_name || '',
        amount: discount,
        currency: String(invoice.currency || 'USD').toUpperCase(),
        created_at: invoice.invoice_date || invoice.created_at || '',
        warning: 'حسم تاريخي غير ممثل في دفتر الحسومات؛ لم يُنشأ قيد تلقائي',
      });
    }
  });
  const filteredLegacyUnposted = legacyUnposted.filter(row => {
    const time = Date.parse(row.created_at || '');
    return Number.isFinite(time) && time >= from && time <= to &&
      (!body.customer_id || String(row.customer_id) === String(body.customer_id)) &&
      (!body.currency || row.currency === String(body.currency).toUpperCase());
  });
  const totals = {};
  const group = (key, value) => {
    const id = String(key || 'غير محدد');
    totals[id] = Number(((totals[id] || 0) + value).toFixed(4));
  };
  entries.forEach(entry => {
    const amount = Number(entry.amount || 0);
    const currency = String(entry.currency || '').toUpperCase();
    group('currency:' + currency, amount);
    group('customer:' + (entry.customer_name || entry.customer_id), amount);
    group('user:' + (entry.created_by || 'غير محدد'), amount);
    group('reason:' + (entry.reason || 'غير محدد'), amount);
  });
  return {
    account_code: 'SALES-DISCOUNT',
    account_name: 'حسومات المبيعات',
    entries: entries,
    totals: totals,
    count: entries.length,
    legacy_unposted: filteredLegacyUnposted,
    from_date: body.from_date || '',
    to_date: body.to_date || '',
  };
}

function _handleReportSalesInvoices_(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'salesperson']);
  const role = _normalizeRole(user.role);
  if (role === 'salesperson' && !String(user.user_id || '').trim()) {
    throw _apiError('FORBIDDEN', 'لا يمكن تحديد حساب المندوب', false);
  }
  const zone = Session.getScriptTimeZone();
  const datePattern = /^\d{4}-\d{2}-\d{2}$/;
  const from = String(body.from_date || '');
  const to = String(body.to_date || '');
  function validDate(value) {
    if (!value) return true;
    if (!datePattern.test(value)) return false;
    const parsed = new Date(value + 'T00:00:00Z');
    return Number.isFinite(parsed.getTime()) &&
      parsed.toISOString().slice(0, 10) === value;
  }
  if (!validDate(from) || !validDate(to) || (from && to && from > to)) {
    throw _apiError('INVALID_DATE_RANGE', 'نطاق التاريخ غير صالح', false);
  }
  const page = Number(body.page === undefined ? 1 : body.page);
  const pageSize = Number(body.page_size === undefined ? 25 : body.page_size);
  if (!Number.isInteger(page) || page < 1 ||
      !Number.isInteger(pageSize) || pageSize < 1 || pageSize > 100) {
    throw _apiError('INVALID_REQUEST', 'رقم الصفحة أو حجمها غير صالح', false);
  }
  const status = String(body.status || 'posted');
  if (!['posted', 'voided'].includes(status)) {
    throw _apiError('INVALID_REQUEST', 'حالة الفاتورة غير صالحة', false);
  }
  const query = String(body.query || '').trim().toLowerCase().slice(0, 100);
  const customerId = String(body.customer_id || '').trim();
  const sellerId = String(body.seller_id || '').trim();
  const currency = String(body.currency || '').trim().toUpperCase();
  if (currency && !['USD', 'SYP'].includes(currency)) {
    throw _apiError('INVALID_REQUEST', 'العملة غير صالحة', false);
  }
  const invoices = _all('Sales_Invoices').filter(invoice => {
    if (String(invoice.status || '').toLowerCase() !== status) return false;
    if (role === 'salesperson' &&
        String(invoice.seller_id || '') !== String(user.user_id || '')) return false;
    if (customerId && String(invoice.customer_id || '') !== customerId) return false;
    if (sellerId && String(invoice.seller_id || '') !== sellerId) return false;
    if (currency && String(invoice.currency || 'USD').toUpperCase() !== currency) return false;
    const rawDate = invoice.invoice_date || invoice.created_at;
    const date = rawDate instanceof Date ? rawDate : new Date(rawDate);
    if (!Number.isFinite(date.getTime())) return false;
    const day = Utilities.formatDate(date, zone, 'yyyy-MM-dd');
    if ((from && day < from) || (to && day > to)) return false;
    return !query || [invoice.invoice_number, invoice.invoice_id,
      invoice.customer_name, invoice.buyer_name]
      .join(' ').toLowerCase().includes(query);
  });
  invoices.sort((a, b) => {
    const difference = new Date(b.invoice_date || b.created_at).getTime() -
      new Date(a.invoice_date || a.created_at).getTime();
    return difference || String(a.invoice_id).localeCompare(String(b.invoice_id));
  });
  const totals = {};
  invoices.forEach(invoice => {
    const curr = String(invoice.currency || 'USD').toUpperCase();
    if (!totals[curr]) totals[curr] = { count: 0, subtotal: 0, discount: 0, net_total: 0 };
    const total = totals[curr];
    total.count++;
    ['subtotal', 'discount', 'net_total'].forEach(key => {
      const amount = Number(invoice[key] || 0);
      if (!Number.isFinite(amount)) {
        throw _apiError('INVALID_REPORT_DATA', 'توجد بيانات فاتورة غير صالحة؛ يرجى مراجعتها', false);
      }
      total[key] += amount;
    });
  });
  Object.keys(totals).forEach(curr => {
    ['subtotal', 'discount', 'net_total'].forEach(key => {
      totals[curr][key] = _roundSalesAmount_(totals[curr][key], curr);
    });
  });
  const pageInvoices = invoices.slice((page - 1) * pageSize, page * pageSize);
  const pageIds = new Set(pageInvoices.map(invoice => String(invoice.invoice_id)));
  const paymentsByInvoice = {};
  const allocationsByInvoice = {};
  _all('Payments').forEach(payment => {
    const id = String(payment.order_id || '');
    if (!pageIds.has(id)) return;
    (paymentsByInvoice[id] || (paymentsByInvoice[id] = [])).push(payment);
  });
  _all('Sales_Invoice_Allocations').forEach(allocation => {
    const id = String(allocation.invoice_id || '');
    if (!pageIds.has(id)) return;
    (allocationsByInvoice[id] || (allocationsByInvoice[id] = [])).push(allocation);
  });
  const rows = pageInvoices.map(invoice => {
    const curr = String(invoice.currency || 'USD').toUpperCase();
    const financial = curr === 'USD' && status === 'posted'
      ? _salesInvoicePaymentSummary_(invoice, {
          Payments: paymentsByInvoice[String(invoice.invoice_id)] || [],
          Sales_Invoice_Allocations: allocationsByInvoice[String(invoice.invoice_id)] || [],
        })
      : null;
    const rawDate = invoice.invoice_date || invoice.created_at;
    return {
      invoice_id: String(invoice.invoice_id || ''),
      invoice_number: String(invoice.invoice_number || ''),
      date: Utilities.formatDate(new Date(rawDate), zone, 'yyyy-MM-dd'),
      customer_name: String(invoice.customer_name || invoice.buyer_name || ''),
      currency: curr,
      subtotal: Number(invoice.subtotal || 0),
      discount: Number(invoice.discount || 0),
      net_total: Number(invoice.net_total || 0),
      paid_usd: financial ? financial.total_paid_usd : null,
      balance_due_usd: financial ? financial.balance_due_usd : null,
      needs_financial_review: financial ? financial.needs_financial_review : false,
    };
  });
  _writeAuditAfterUnlock_({
    action: 'REPORT_VIEW', module: 'reports', entity: 'sales_invoice_report',
    notes: 'status=' + status + '; from=' + from + '; to=' + to,
  }, user);
  return {
    rows: rows, totals: totals, count: invoices.length, page: page,
    page_size: pageSize, time_zone: zone, status: status,
  };
}

function _handleReports(body, user) {
  _needRole(user, ['admin', 'manager']);
  const orders = _all('Orders');
  const items = _all('Order_Items');
  const products = _all('Products');

  const statusStats = {};
  orders.forEach(o => {
    statusStats[o.status] = (statusStats[o.status] || 0) + 1;
  });

  const categorySales = {};
  items.forEach(item => {
    const p = products.find(prod => prod.code === item.code);
    const cat = p ? p.group : 'غير مصنف';
    const total = Number(item.final_price || item.display_price_snapshot || 0) * Number(item.quantity_approved || item.quantity_requested || 0);
    categorySales[cat] = (categorySales[cat] || 0) + total;
  });

  return {
    statusStats: Object.entries(statusStats).map(([name, value]) => ({ name, value })),
    categorySales: Object.entries(categorySales).map(([name, value]) => ({ name, value: Number(value.toFixed(2)) }))
  };
}

function _handleDashboardStats(body, user) {
  const products = _all('Products');
  const orders = _all('Orders');
  const customers = _all('Customers');
  const payments = _all('Payments');

  if (user.role === 'customer') {
    const myOrders = orders.filter(o => o.customer_id === user.customer_id && o.status !== 'deleted');
    const myPayments = payments.filter(p => p.customer_id === user.customer_id);
    const totalSpent = myPayments.reduce((sum, payment) => {
      const equivalent = _paymentEquivalentUsd_(payment);
      if (equivalent === null) return sum;
      return sum + (String(payment.action_type || 'receive') === 'pay'
        ? -equivalent : equivalent);
    }, 0);
    return {
      stats: [
        { title: 'طلباتي', value: myOrders.length.toString(), icon: 'shopping_cart' },
        { title: 'إجمالي المدفوعات', value: totalSpent.toFixed(2) + ' $', icon: 'account_balance_wallet' },
        { title: 'حالة الحساب', value: user.status === 'active' ? 'نشط' : 'متوقف', icon: 'person' }
      ]
    };
  }

  const stats = [];
  if (['admin', 'manager', 'accountant'].includes(user.role)) {
    stats.push({ title: 'إجمالي العملاء', value: customers.length.toString(), icon: 'people' });
    const netReceipts = payments.reduce((sum, payment) => {
      const method = String(payment.payment_method || payment.method || '').toLowerCase();
      if (method === 'opening_balance') return sum;
      if (String(payment.action_type || 'receive') === 'pay') return sum;
      const equivalent = _paymentEquivalentUsd_(payment);
      return equivalent === null ? sum : sum + equivalent;
    }, 0);
    stats.push({ title: 'صافي المقبوضات', value: netReceipts.toFixed(2) + ' $', icon: 'attach_money' });
  }

  if (['admin', 'manager', 'accountant'].includes(user.role)) {
    const summaryByCode = _cachedReservationSummaryByCode_();
    const lowStock = products.filter(p => _isProductLowStock_(p, summaryByCode)).length;
    stats.push({ title: 'منتجات منخفضة المخزون', value: lowStock.toString(), icon: 'inventory' });
  }

  stats.push({ title: 'الطلبات الجديدة', value: orders.filter(o => ['pending', 'submitted'].includes(o.status)).length.toString(), icon: 'new_releases' });

  return { stats };
}

// ============================================================
// 16. كشف الحساب (Customer Statement)
// ============================================================
function _handleGetCustomerStatement(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'customer']);
  const userRole = _normalizeRole(user.role);

  const customerId = userRole === 'customer' ? user.customer_id : body.customer_id;

  if (!customerId) throw new Error('رقم العميل مطلوب');

  const customer = _all('Customers').find(c => String(c.customer_id) === String(customerId));
  if (!customer) throw new Error('العميل غير موجود');

  const payments = _all('Payments').filter(p =>
    String(p.customer_id) === String(customerId)
  );
  const orders = _all('Orders').filter(o =>
    String(o.customer_id) === String(customerId) &&
    _isOrderFinanciallyPosted_(o)
  );
  const orderItems = _all('Order_Items');
  const salesInvoices = _all('Sales_Invoices').filter(invoice =>
    String(invoice.customer_id) === String(customerId)
  );
  const salesReturns = _all('Sales_Returns').filter(ret =>
    String(ret.customer_id) === String(customerId) &&
    ['settled', 'approved'].indexOf(String(ret.status || '').toLowerCase()) >= 0
  );

  let statement = [];
  const openingUsd = Number(customer.opening_usd || 0);
  let needsManualReview = Number(customer.opening_syp || 0) !== 0;

  if (needsManualReview) {
    statement.push({
      date: customer.created_at || _now(),
      type: 'رصيد افتتاحي بعملة تحتاج مراجعة',
      ref: '-',
      debit: 0,
      credit: 0,
      note: 'يوجد رصيد افتتاحي بالليرة دون سعر صرف تاريخي محفوظ.',
      needs_manual_review: true,
    });
  }

  if (openingUsd !== 0) {
    statement.push({
      date: customer.created_at || _now(),
      type: 'رصيد افتتاحي',
      ref: '-',
      debit: openingUsd > 0 ? openingUsd : 0,
      credit: openingUsd < 0 ? Math.abs(openingUsd) : 0,
      note: 'رصيد مدور'
    });
  }

  orders.forEach(o => {
    const total = _orderNetTotalUsd_(o, orderItems);
    const currency = String(o.currency || 'USD').toUpperCase();
    if (total === null || currency !== 'USD' &&
        !(currency === 'SYP' && _orderExchangeRate_(o) > 0)) {
      needsManualReview = true;
      statement.push({
        date: o.created_at,
        type: 'طلب بعملة تاريخية تحتاج مراجعة',
        ref: o.order_id,
        debit: 0,
        credit: 0,
        note: 'عملة الطلب غير مدعومة في كشف الدولار.',
        needs_manual_review: true,
      });
      return;
    }
    if (currency !== 'USD' && currency !== 'SYP') {
      needsManualReview = true;
      statement.push({
        date: o.created_at,
        type: 'طلب بعملة تاريخية تحتاج مراجعة',
        ref: o.order_id,
        debit: 0,
        credit: 0,
        note: 'عملة الطلب غير مدعومة في كشف الدولار.',
        needs_manual_review: true,
      });
      return;
    }
    statement.push({
      date: o.financial_posted_at || o.created_at,
      type: 'طلب بضاعة',
      ref: o.order_id,
      debit: (() => {
        const discount = Number(o.discount || 0);
        const gross = Number(o.subtotal);
        if (Number.isFinite(gross) && o.subtotal !== '' && o.subtotal != null) {
          const currency = String(o.currency || 'USD').toUpperCase();
          const rate = _orderExchangeRate_(o);
          return currency === 'USD' ? _roundOrderAmount_(gross) :
            _roundOrderAmount_(gross / rate);
        }
        return _roundOrderAmount_(total + (String(o.currency || 'USD').toUpperCase() === 'SYP'
          ? Number(o.discount || 0) / _orderExchangeRate_(o)
          : discount));
      })(),
      credit: 0,
      due_date: o.due_date || '',
      due_status: _invoiceAging_(o.due_date, total).due_status,
      note: o.note || '',
    });
    const discount = Number(o.discount || 0);
    if (discount > 0) {
      const currency = String(o.currency || 'USD').toUpperCase();
      const rate = _orderExchangeRate_(o);
      statement.push({
        date: o.financial_posted_at || o.created_at,
        type: 'حسم فاتورة',
        ref: o.order_id,
        debit: 0,
        credit: currency === 'USD'
          ? _roundOrderAmount_(discount)
          : _roundOrderAmount_(discount / rate),
        note: (o.discount_reason || '') +
          ' · ' + (o.discount_type === 'percent' ? String(o.discount_input || '') + ' ' : '') +
          String(o.discount || 0) + ' ' + currency,
        invoice_id: o.order_id,
      });
    }
  });

  salesInvoices.forEach(invoice => {
    if (String(invoice.currency || 'USD').toUpperCase() !== 'USD') {
      needsManualReview = true;
      statement.push({
        date: invoice.invoice_date || invoice.created_at,
        type: 'فاتورة بعملة تحتاج مراجعة',
        ref: invoice.invoice_id,
        debit: 0,
        credit: 0,
        note: 'عملة الفاتورة غير مدعومة في كشف الدولار؛ لم يُعد تقييمها.',
        needs_manual_review: true,
      });
      return;
    }
    if (String(invoice.status) === 'posted') {
      const invoiceDiscount = Number(invoice.discount || 0);
      const invoiceGross = invoice.subtotal !== '' && invoice.subtotal != null &&
          Number.isFinite(Number(invoice.subtotal))
        ? Number(invoice.subtotal)
        : Number(invoice.net_total || 0) + invoiceDiscount;
      statement.push({
        date: invoice.invoice_date || invoice.created_at,
        type: 'فاتورة مبيع',
        ref: invoice.invoice_id,
        debit: invoiceGross,
        credit: 0,
        due_date: invoice.due_date || '',
        due_status: _invoiceAging_(
          invoice.due_date,
          _salesInvoicePaymentSummary_(invoice).balance_due_usd
        ).due_status,
        note: 'المجموع بعد الحسم؛ حالة السداد: ' +
          String(invoice.financial_status || 'تُحسب من الحركات'),
        invoice_id: invoice.invoice_id,
      });
      if (invoiceDiscount > 0) {
        statement.push({
          date: invoice.invoice_date || invoice.created_at,
          type: 'حسم فاتورة',
          ref: invoice.invoice_id,
          debit: 0,
          credit: invoiceDiscount,
          note: 'حسومات المبيعات · ' + invoiceDiscount + ' ' +
            String(invoice.currency || 'USD'),
          invoice_id: invoice.invoice_id,
        });
      }
    } else if (String(invoice.status) === 'voided') {
      statement.push({
        date: invoice.invoice_date || invoice.created_at,
        type: 'فاتورة مبيع ملغاة',
        ref: invoice.invoice_id,
        debit: Number(invoice.net_total || 0),
        credit: 0,
        note: 'أصل الفاتورة قبل الإلغاء.',
        invoice_id: invoice.invoice_id,
      });
      statement.push({
        date: invoice.updated_at || invoice.invoice_date || invoice.created_at,
        type: 'إلغاء فاتورة مبيع',
        ref: invoice.invoice_id,
        debit: 0,
        credit: Number(invoice.net_total || 0),
        note: 'إلغاء المديونية. أي قبض باقٍ يظهر كرصيد دائن حتى ردّه فعليًا.',
        invoice_id: invoice.invoice_id,
      });
    }
  });

  salesReturns.forEach(ret => {
    if (String(ret.currency || 'USD').toUpperCase() !== 'USD') {
      needsManualReview = true;
      statement.push({
        date: ret.return_date || ret.created_at,
        type: 'مرتجع بعملة تحتاج مراجعة',
        ref: ret.return_id,
        debit: 0,
        credit: 0,
        note: 'عملة المرتجع غير مدعومة في كشف الدولار؛ لم يُعد تقييمه.',
        needs_manual_review: true,
      });
      return;
    }
    statement.push({
      date: ret.approved_at || ret.return_date || ret.created_at,
      type: 'فاتورة مرتجع',
      ref: ret.return_id,
      debit: 0,
      credit: Number(ret.net_total || 0),
      note: 'إشعار دائن مرتبط بالفاتورة ' + String(ret.invoice_number || ret.original_invoice_id || ''),
      invoice_id: ret.original_invoice_id || '',
      return_id: ret.return_id,
    });
  });

  payments.forEach(p => {
    const equivalent = _paymentEquivalentUsd_(p);
    if (equivalent === null) {
      needsManualReview = true;
      statement.push({
        date: p.payment_date || p.created_at,
        type: String(p.action_type) === 'pay'
          ? 'صرف بعملة تاريخية غير مصنفة'
          : 'قبض بعملة تاريخية غير مصنفة',
        ref: p.payment_id,
        debit: 0,
        credit: 0,
        note: 'لم تُسجل قيمة دولارية أو سعر صرف تاريخي؛ لا يعاد التخمين.',
        needs_manual_review: true,
      });
      return;
    }
    const isPayout = String(p.action_type || '') === 'pay';
    statement.push({
      date: p.payment_date || p.created_at,
      type: isPayout ? 'مبلغ معاد للزبون' : 'دفعة زبون',
      ref: p.payment_id,
      debit: isPayout ? equivalent : 0,
      credit: isPayout ? 0 : equivalent,
      note: (p.note || p.method || '') +
        ' · ' + Number(p.amount || 0) + ' ' + String(p.currency || '') +
        (String(p.currency).toUpperCase() === 'SYP' && p.exchange_rate
          ? ' · سعر ' + p.exchange_rate + ' ل.س/USD'
          : '') +
        (p.reference ? ' · مرجع ' + p.reference : ''),
      source_currency: p.currency || '',
      source_amount: Number(p.amount || 0),
      equivalent_usd: equivalent,
      invoice_id: p.order_id || '',
      receipt_id: p.receipt_id || '',
      return_id: p.return_id || '',
    });
  });

  statement.sort((a, b) =>
    Date.parse(a.date || 0) - Date.parse(b.date || 0) ||
    String(a.ref || '').localeCompare(String(b.ref || ''))
  );

  let runningBalance = 0;
  statement = statement.map(s => {
    runningBalance += Number(s.debit || 0) - Number(s.credit || 0);
    return { ...s, balance: Number(runningBalance.toFixed(2)) };
  });

  return {
    customer: {
      full_name: customer.full_name,
      company_name: customer.company_name,
      customer_id: customer.customer_id
    },
    statement: statement.reverse(),
    finalBalance: Number(runningBalance.toFixed(2)),
    currency: 'USD',
    needs_manual_review: needsManualReview,
    credit_limit: _creditLimitStatus_(customer, null, {
      balance: Number(runningBalance.toFixed(2)),
      needs_financial_review: needsManualReview,
    }),
  };
}

function _handleExportStatement(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant', 'customer']);
  const res = _handleGetCustomerStatement(body, user);
  const customer = res.customer;
  const statement = res.statement;

  let html = '<div dir="rtl" style="font-family: Arial, sans-serif; padding: 20px;">';
  html += '<h1 style="color: #00658f; text-align: center;">كشف حساب عميل</h1><hr/>';
  html += '<table style="width: 100%; margin-bottom: 20px;">';
  html += '<tr><td><strong>العميل:</strong> ' + customer.full_name + '</td>';
  html += '<td style="text-align: left;"><strong>التاريخ:</strong> ' + new Date().toLocaleDateString('ar-EG') + '</td></tr>';
  html += '<tr><td><strong>الشركة:</strong> ' + (customer.company_name || '-') + '</td>';
  html += '<td style="text-align: left;"><strong>رقم العميل:</strong> ' + customer.customer_id + '</td></tr>';
  html += '</table>';
  html += '<table border="1" style="width: 100%; border-collapse: collapse; text-align: center;">';
  html += '<thead style="background-color: #f2f2f2;"><tr>';
  html += '<th>التاريخ</th><th>البيان</th><th>المرجع</th><th>مدين ($)</th><th>دائن ($)</th><th>الرصيد ($)</th>';
  html += '</tr></thead><tbody>';

  statement.forEach(s => {
    html += '<tr>';
    html += '<td>' + String(s.date).split('T')[0] + '</td>';
    html += '<td>' + s.type + '</td>';
    html += '<td>' + s.ref + '</td>';
    html += '<td style="color: ' + (s.debit > 0 ? 'red' : 'black') + '">' + (s.debit || '-') + '</td>';
    html += '<td style="color: ' + (s.credit > 0 ? 'green' : 'black') + '">' + (s.credit || '-') + '</td>';
    html += '<td style="font-weight: bold;">' + s.balance + '</td>';
    html += '</tr>';
  });

  html += '</tbody></table>';
  html += res.needs_manual_review
    ? '<div style="margin-top: 30px;"><h3>الرصيد يحتاج إلى مراجعة؛ الأرصدة المعروضة جزئية.</h3></div>'
    : '<div style="margin-top: 30px; text-align: left;"><h3>الرصيد الإجمالي: ' + res.finalBalance + ' $</h3></div>';
  html += '<div style="margin-top: 50px; text-align: center; color: #888; font-size: 10px;">';
  html += 'تم الإنشاء بواسطة نظام أوركا أوردر - ' + new Date().toLocaleString('ar-EG');
  html += '</div></div>';

  const blob = HtmlService.createHtmlOutput(html).getAs('application/pdf');
  blob.setName('Statement_' + customer.full_name + '_' + new Date().getTime() + '.pdf');

  return {
    pdfBase64: Utilities.base64Encode(blob.getBytes()),
    fileName: blob.getName()
  };
}

// ============================================================
// 17. المزامنة والإعدادات (Sync & Config)
// ============================================================
function _handleSyncFromDrive(body, user) {
  _needRole(user, ['admin', 'manager', 'accountant']);
  // ملف المزامنة من إعدادات الخادم فقط؛ لا يُقبل معرّف ملف من العميل
  const csvFileId = String(PropertiesService.getScriptProperties().getProperty('CSV_FILE_ID') || '').trim();
  if (!csvFileId) {
    throw _apiError('DRIVE_SYNC_NOT_CONFIGURED', 'ملف المزامنة غير مضبوط لدى مسؤول النظام', false);
  }

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(20000)) {
    throw _apiError('BUSY', 'المنتجات قيد التحديث، حاول مجددًا', true);
  }
  const batchId = generateId('SYNC', 1, true);
  let pendingAudit = null;
  let result = null;
  try {
    const file = DriveApp.getFileById(csvFileId);
    const csvContent = file.getBlob().getDataAsString('UTF-8');
    const csvData = Utilities.parseCsv(csvContent);

    if (csvData.length < 2) throw new Error('ملف CSV فارغ أو غير صالح');

    const csvHeaders = csvData.shift().map(h => String(h).trim().toLowerCase());
    const duplicateHeaders = csvHeaders.filter((header, index) =>
      csvHeaders.indexOf(header) !== index
    );
    if (duplicateHeaders.length || !csvHeaders.includes('code')) {
      throw _apiError(
        'INVALID_PRODUCT_IMPORT_HEADERS',
        'يجب أن يحتوي CSV على عمود code واحد فقط وألا تتكرر أسماء الأعمدة',
        false
      );
    }

    const restrictedPriceColumns = [
      'display_price',
      'price_2',
      'price_3',
      'factor_2',
      'factor_3',
      'wholesale_price',
      'quantity_price',
      'quantity_threshold',
      'quantity_unit',
    ];
    if (restrictedPriceColumns.some(header => csvHeaders.includes(header)) &&
        !['admin', 'accountant'].includes(_normalizeRole(user && user.role))) {
      throw _apiError(
        'FORBIDDEN',
        'لا تملك صلاحية استيراد أسعار المنتجات',
        false
      );
    }

    const productsSheet = _ss().getSheetByName('Products');
    if (!productsSheet) {
      throw _apiError('PRODUCTS_SHEET_MISSING', 'ورقة Products غير موجودة', false);
    }
    _ensureProductVersionColumn_(productsSheet);
    const sheetData = productsSheet.getDataRange().getValues();
    if (!sheetData.length || !sheetData[0].length) {
      throw _apiError('PRODUCTS_SCHEMA_NOT_READY', 'ورقة Products بلا عناوين', false);
    }
    const sheetHeaders = sheetData[0].map(header => String(header).trim());
    const headerIndexes = {};
    sheetHeaders.forEach((header, index) => {
      headerIndexes[header.toLowerCase()] = index;
    });
    const codeIdx = sheetHeaders.indexOf('code');
    const unknownHeaders = csvHeaders.filter(header =>
      !Object.prototype.hasOwnProperty.call(headerIndexes, header)
    );
    if (codeIdx < 0 || unknownHeaders.length) {
      throw _apiError(
        'INVALID_PRODUCT_IMPORT_HEADERS',
        unknownHeaders.length
          ? 'أعمدة CSV غير معروفة: ' + unknownHeaders.join(', ')
          : 'ورقة Products لا تحتوي عمود code',
        false
      );
    }

    const numericColumns = new Set([
      'quantity',
      'minimum_stock',
      'display_price',
      'factor_2',
      'factor_3',
      'wholesale_price',
      'quantity_price',
      'quantity_threshold',
    ]);
    const nonNegativeColumns = new Set([
      'quantity',
      'minimum_stock',
      'display_price',
      'wholesale_price',
      'quantity_price',
    ]);
    const positiveColumns = new Set([
      'factor_2',
      'factor_3',
      'quantity_threshold',
    ]);
    const knownProducts = new Map();
    for (let i = 1; i < sheetData.length; i++) {
      const code = String(sheetData[i][codeIdx] || '').trim();
      if (code) knownProducts.set(code, { rowIndex: i + 1, row: sheetData[i] });
    }
    const numberAt = (row, key) => {
      const index = headerIndexes[key];
      return index === undefined ? 0 : (Number(row[index]) || 0);
    };
    const barcodeOwners = new Map();
    for (let i = 1; i < sheetData.length; i++) {
      const barcode = headerIndexes.barcode === undefined
        ? ''
        : String(sheetData[i][headerIndexes.barcode] || '').trim();
      if (barcode) barcodeOwners.set(barcode, String(sheetData[i][codeIdx] || '').trim());
    }
    const importedBarcodes = new Map();
    const reservationByCode = _reservationSummaryByCode_();

    const rowsToWrite = [];
    const errors = [];
    const warnings = [];
    const importedCodes = new Set();
    csvData.forEach((row, rowIndex) => {
      if (!row.some(value => String(value || '').trim())) return;
      const rowData = {};
      csvHeaders.forEach((h, i) => { rowData[h] = row[i]; });
      const code = String(rowData.code || '').trim();
      const csvRow = rowIndex + 2;
      const rowErrors = [];
      if (!code) rowErrors.push('code مطلوب');
      if (importedCodes.has(code)) rowErrors.push('رمز المنتج مكرر داخل الملف');
      if (code) importedCodes.add(code);
      const existing = knownProducts.get(code);
      const nextRow = sheetHeaders.map((header, columnIndex) => {
        const key = header.toLowerCase();
        const value = rowData[key];
        if (key === 'updated_at') return _now();
        if (key === 'updated_by') return user ? user.user_id : 'SYSTEM';
        if (key === 'price_2' || key === 'price_3') {
          return existing ? existing.row[columnIndex] : '';
        }
        if (value === undefined) {
          return existing ? existing.row[columnIndex] : '';
        }
        if (key === 'code') return code;
        const text = String(value == null ? '' : value).trim();
        if (!text) {
          if (existing) return existing.row[columnIndex];
          return key === 'quantity' || key === 'minimum_stock' ? 0 : '';
        }
        if (numericColumns.has(key)) {
          const number = Number(text.replace(/,/g, ''));
          if (!Number.isFinite(number) ||
              (positiveColumns.has(key)
                ? number <= 0
                : (nonNegativeColumns.has(key) && number < 0))) {
            rowErrors.push(key + ' يجب أن يكون رقمًا صالحًا وموجبًا عند الحاجة');
            return '';
          }
          return number;
        }
        return value;
      });

      const valueFor = (key) => {
        const index = headerIndexes[key];
        return index === undefined ? '' : nextRow[index];
      };
      const unit1 = String(valueFor('unit_1') || '').trim();
      const unit2 = String(valueFor('unit_2') || '').trim();
      const unit3 = String(valueFor('unit_3') || '').trim();
      const factor2 = valueFor('factor_2');
      const factor3 = valueFor('factor_3');
      const quantityPrice = valueFor('quantity_price');
      const quantityThreshold = valueFor('quantity_threshold');
      const quantityUnit = String(valueFor('quantity_unit') || '').trim();
      const displayPrice = valueFor('display_price');
      const wholesalePrice = valueFor('wholesale_price');

      if (!unit1) rowErrors.push('unit_1 مطلوب');
      const barcode = String(valueFor('barcode') || '').trim();
      if (barcode) {
        const owner = barcodeOwners.get(barcode);
        if (owner && owner !== code) {
          rowErrors.push('barcode مستخدم بالفعل للمنتج ' + owner);
        }
        const importedOwner = importedBarcodes.get(barcode);
        if (importedOwner && importedOwner !== code) {
          rowErrors.push('barcode مكرر داخل الملف');
        }
        importedBarcodes.set(barcode, code);
      }
      if (!rowErrors.some(message => message.startsWith('quantity ')) &&
          numberAt(nextRow, 'quantity') <
            numberAt(nextRow, 'isolated_quantity') + numberAt(nextRow, 'damaged_quantity')) {
        rowErrors.push('quantity لا يمكن أن يكون أقل من المعزول والتالف');
      }
      if (unit2 &&
          !rowErrors.some(message => message.startsWith('factor_2 ')) &&
          (!Number.isFinite(Number(factor2)) || Number(factor2) <= 0)) {
        rowErrors.push('factor_2 يجب أن يكون موجبًا عند استخدام unit_2');
      }
      if (unit3 &&
          !rowErrors.some(message => message.startsWith('factor_3 ')) &&
          (!Number.isFinite(Number(factor3)) || Number(factor3) <= 0)) {
        rowErrors.push('factor_3 يجب أن يكون موجبًا عند استخدام unit_3');
      }
      const hasQuantityPrice = quantityPrice !== '' && quantityPrice != null;
      const hasQuantityThreshold =
        quantityThreshold !== '' && quantityThreshold != null;
      if (hasQuantityPrice !== hasQuantityThreshold) {
        rowErrors.push('quantity_price و quantity_threshold مطلوبان معًا');
      }
      if (hasQuantityPrice &&
          ![unit1, unit2, unit3].filter(Boolean).includes(quantityUnit)) {
        rowErrors.push('quantity_unit يجب أن يطابق إحدى وحدات المنتج');
      }

      if (!rowErrors.length) {
        const price = Number(displayPrice);
        const wholesale = wholesalePrice === '' ? null : Number(wholesalePrice);
        const quantity = hasQuantityPrice ? Number(quantityPrice) : null;
        const rowWarnings = [];
        ['price_2', 'price_3'].forEach(key => {
          if (csvHeaders.includes(key) && String(rowData[key] || '').trim()) {
            rowWarnings.push(
              key + ' حقل قديم وتم تجاهله؛ استخدم display_price مع معامل التحويل'
            );
          }
        });
        if (quantity != null && wholesale != null && quantity > wholesale) {
          rowWarnings.push('سعر الكمية أعلى من سعر الجملة');
        }
        if (wholesale != null && Number.isFinite(price) && wholesale > price) {
          rowWarnings.push('سعر الجملة أعلى من سعر المفرق');
        }
        if (quantity != null && Number.isFinite(price) && quantity > price) {
          rowWarnings.push('سعر الكمية أعلى من سعر المفرق');
        }
        const reserved = reservationByCode[code]
          ? Number(reservationByCode[code].reserved_quantity) || 0
          : 0;
        if (reserved > 0 && numberAt(nextRow, 'quantity') < reserved) {
          rowWarnings.push('الكمية الجديدة أقل من المحجوز للطلبات؛ يظهر عجز حجز');
        }
        rowWarnings.forEach(message =>
          warnings.push({ row: csvRow, code: code, message: message })
        );
        rowsToWrite.push({
          rowIndex: existing ? existing.rowIndex : -1,
          row: nextRow.map((value, columnIndex) =>
            _sheetCellValue_(sheetHeaders[columnIndex], value)
          ),
        });
      }
      rowErrors.forEach(message =>
        errors.push({ row: csvRow, code: code, message: message })
      );
    });

    if (errors.length) {
      return {
        success: false,
        message: 'لم تُستورد البيانات لوجود أخطاء في الملف',
        details: { updated: 0, created: 0, errors: errors, warnings: warnings },
      };
    }

    const versionIdx = headerIndexes.version;
    const now = _now();
    const finalRows = sheetData.map(row => row.slice());
    let changedRowCount = 0;
    const quantityMovements = [];
    let updated = 0;
    let created = 0;
    rowsToWrite.forEach(entry => {
      const previous = entry.rowIndex > 0 ? sheetData[entry.rowIndex - 1] : null;
      const changed = !previous || entry.row.some((value, columnIndex) => {
        const key = sheetHeaders[columnIndex].toLowerCase();
        return !['updated_at', 'updated_by', 'version'].includes(key) &&
          String(value) !== String(previous[columnIndex]);
      });
      if (previous) updated++; else created++;
      if (!changed) return;

      const row = entry.row.slice();
      if (versionIdx !== undefined) {
        row[versionIdx] = (previous ? numberAt(previous, 'version') : 0) + 1;
      }
      if (previous) {
        finalRows[entry.rowIndex - 1] = row;
      } else {
        finalRows.push(row);
      }
      changedRowCount++;
      const delta = numberAt(row, 'quantity') - (previous ? numberAt(previous, 'quantity') : 0);
      if (delta !== 0) {
        quantityMovements.push({ code: String(row[codeIdx]).trim(), delta: delta });
      }
    });

    if (changedRowCount) {
      sheetHeaders.forEach((header, columnIndex) => {
        if (_isSheetTextColumn_(header)) {
          productsSheet.getRange(2, columnIndex + 1, Math.max(productsSheet.getMaxRows() - 1, 1), 1)
            .setNumberFormat('@');
        }
      });
      productsSheet.getRange(1, 1, finalRows.length, sheetHeaders.length).setValues(finalRows);
      quantityMovements.forEach(movement => {
        _add('Inventory_Movements', {
          movement_id: generateId('MOV', 1, true),
          code: movement.code,
          type: movement.delta > 0 ? 'receipt' : 'adjustment',
          quantity: Math.abs(movement.delta),
          delta: movement.delta,
          note: 'مزامنة CSV ' + batchId,
          created_by: user.user_id || '',
          created_at: now,
          reference_id: batchId,
        });
      });
      pendingAudit = {
        action: 'SYNC_PRODUCTS_FROM_DRIVE',
        entity: 'Products',
        entity_id: batchId,
        new_value: {
          updated: updated,
          created: created,
          quantity_changes: quantityMovements.length,
        },
        notes: 'مزامنة منتجات من ملف CSV',
        status: 'success',
      };
    }

    result = {
      success: true,
      message: 'تمت المزامنة بنجاح: تحديث ' + updated + '، إضافة ' + created,
      details: {
        batch_id: batchId,
        updated,
        created,
        quantity_changes: quantityMovements.length,
        errors: [],
        warnings: warnings,
      }
    };
  } catch (e) {
    if (e && e.code) throw e;
    Logger.log('Drive sync failed: ' + (e && e.message ? e.message : e));
    throw _apiError('DRIVE_SYNC_FAILED', 'تعذّرت مزامنة ملف المنتجات، راجع سجل الخادم', false);
  } finally {
    lock.releaseLock();
  }
  if (pendingAudit) writeAudit(pendingAudit, user);
  return result;
}

function _validDriveId_(value, errorCode) {
  const id = String(value || '').trim();
  if (!/^[A-Za-z0-9_-]{20,100}$/.test(id)) {
    throw _apiError(errorCode, 'معرّف Google Drive غير صالح', false);
  }
  return id;
}

function _assertDriveTargetAccessible_(id, kind) {
  try {
    if (kind === 'spreadsheet') SpreadsheetApp.openById(id);
    else if (kind === 'folder') DriveApp.getFolderById(id);
    else DriveApp.getFileById(id);
  } catch (error) {
    throw _apiError('DRIVE_TARGET_INACCESSIBLE', 'تعذر الوصول إلى المعرّف المحدد؛ تحقق من الصلاحيات', false);
  }
}

function _handleUpdateConfig(body, user) {
  _needRole(user, ['admin']);
  const properties = PropertiesService.getScriptProperties();
  const changes = [];
  if (body.csv_file_id) {
    const csvFileId = _validDriveId_(body.csv_file_id, 'INVALID_CSV_FILE_ID');
    _assertDriveTargetAccessible_(csvFileId, 'file');
    changes.push({ key: 'CSV_FILE_ID', value: csvFileId, old: String(properties.getProperty('CSV_FILE_ID') || '') });
  }
  if (body.spreadsheet_id) {
    const spreadsheetId = _validDriveId_(body.spreadsheet_id, 'INVALID_SPREADSHEET_ID');
    const currentSpreadsheetId = String(properties.getProperty('SPREADSHEET_ID') || '').trim();
    if (spreadsheetId !== currentSpreadsheetId) {
      if (body.confirm_spreadsheet_change !== true) {
        throw _apiError('SPREADSHEET_CHANGE_NOT_CONFIRMED', 'تغيير قاعدة البيانات يتطلب تأكيداً صريحاً', false);
      }
      _assertDriveTargetAccessible_(spreadsheetId, 'spreadsheet');
      changes.push({ key: 'SPREADSHEET_ID', value: spreadsheetId, old: currentSpreadsheetId });
    }
  }
  if (body.product_images_folder_id) {
    const folderId = _validDriveId_(body.product_images_folder_id, 'INVALID_PRODUCT_IMAGES_FOLDER_ID');
    _assertDriveTargetAccessible_(folderId, 'folder');
    changes.push({
      key: 'PRODUCT_IMAGES_FOLDER_ID',
      value: folderId,
      old: String(properties.getProperty('PRODUCT_IMAGES_FOLDER_ID') || ''),
    });
  }
  if (body.id_sequence_width !== undefined) {
    const requestedWidth = Number(body.id_sequence_width);
    if (!Number.isInteger(requestedWidth) || requestedWidth < 6 || requestedWidth > 12) {
      throw _apiError('INVALID_ID_SEQUENCE_WIDTH', 'عرض التسلسل يجب أن يكون بين 6 و12 خانة', false);
    }
    const currentWidth = _idSequenceWidth_();
    if (requestedWidth !== currentWidth) {
      const lock = LockService.getScriptLock();
      if (!lock.tryLock(10000)) {
        throw _apiError('BUSY', 'عدادات المعرّفات قيد الاستخدام، حاول مجددًا', true);
      }
      try {
        const counters = _all('Counters');
        if (counters.some(row => Number(row.last_number || 0) > 0)) {
          throw _apiError(
            'ID_SEQUENCE_WIDTH_LOCKED',
            'لا يمكن تغيير عرض التسلسل بعد إصدار معرّفات؛ يمكن ضبطه فقط قبل بدء الترقيم',
            false
          );
        }
        properties.setProperty('ID_SEQUENCE_WIDTH', String(requestedWidth));
      } finally {
        lock.releaseLock();
      }
      changes.push({ key: 'ID_SEQUENCE_WIDTH', value: String(requestedWidth), old: String(currentWidth), applied: true });
    }
  }
  changes.filter(change => !change.applied).forEach(change => {
    properties.setProperty(change.key, change.value);
  });
  changes.forEach(change => {
    writeAudit({
      action: 'config.update',
      entity: 'config',
      entity_id: change.key,
      entity_label: change.key,
      old_value: change.old,
      new_value: change.value,
      status: 'success',
    }, user);
  });
  return { success: true, message: 'تم تحديث الإعدادات بنجاح' };
}

function _handleGetIdNumberingConfig_(body, user) {
  _needRole(user, ['admin']);
  return { id_sequence_width: _idSequenceWidth_() };
}
