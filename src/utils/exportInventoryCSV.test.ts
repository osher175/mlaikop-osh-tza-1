import assert from 'node:assert/strict';
import * as XLSX from 'xlsx';
import { inventoryWorkbookBytes } from './exportInventoryCSV.ts';

const bytes = await inventoryWorkbookBytes([
  {
    name: 'צמיג בדיקה',
    barcode: '729000000001',
    product_categories: { name: 'צמיגים' },
    suppliers: { name: 'ספק בדיקה' },
    location: 'A1',
    quantity: 4,
    cost: 12.5,
    updated_at: '2026-12-03T10:00:00.000Z',
  },
]);
const book = XLSX.read(bytes, { type: 'array' });
const sheet = book.Sheets['מלאי'];
assert.ok(sheet, 'workbook opens the inventory sheet');
const rows = XLSX.utils.sheet_to_json(sheet, { header: 1 }) as unknown[][];
assert.deepEqual(rows[0], [
  'שם מוצר',
  'ברקוד',
  'קטגוריה',
  'ספק',
  'מיקום במלאי',
  'כמות במלאי',
  'עלות ליחידה (₪)',
  'שווי מלאי כולל (₪)',
  'תאריך עדכון אחרון',
]);
assert.equal(rows[1][0], 'צמיג בדיקה');
assert.equal(rows[1][1], '729000000001');
assert.equal(rows[1][2], 'צמיגים');
assert.equal(rows[1][3], 'ספק בדיקה');
assert.equal(rows[1][4], 'A1');
assert.equal(rows[1][5], 4);
assert.equal(rows[1][6], 12.5);
assert.equal(rows[1][7], 50);
console.log('inventory workbook assertions passed');
