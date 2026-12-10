/**
 * Sale money in integer agorot. One shekel is 100 agorot.
 * Rounding is half away from zero, matching PostgreSQL numeric round.
 * The line total is the amount the customer paid. The unit price is derived from it.
 */

export type PriceBasis = 'unit' | 'total';

export const SALE_MONEY_MESSAGES = {
  unitNotNumber: 'מחיר היחידה אינו מספר.',
  unitNegative: 'מחיר היחידה לא יכול להיות שלילי.',
  unitScale: 'מחיר היחידה יכול להכיל עד 8 ספרות אחרי הנקודה.',
  unitTooBig: 'מחיר היחידה גדול מדי.',
  unitMissing: 'יש להזין מחיר יחידה.',
  totalNotNumber: 'סכום השורה אינו מספר.',
  totalNegative: 'סכום השורה לא יכול להיות שלילי.',
  totalScale: 'סכום השורה חייב להיות באגורות שלמות.',
  totalTooBig: 'סכום השורה גדול מדי.',
  totalMissing: 'יש להזין סכום שורה.',
  quantity: 'הכמות אינה תקינה.',
} as const;

const UNIT_MAX_SCALE = 8;
const UNIT_MAX_AGOROT = 999999999n;
const QTY_MAX = 10000;

export interface ParsedMoney {
  scaled: bigint;
  scale: number;
  negative: boolean;
}

export type ParseFailure = 'empty' | 'nan' | 'format' | 'negative' | 'scale';

/** Half away from zero. Divisor must be positive. */
export function roundHalfAway(numerator: bigint, divisor: bigint): bigint {
  if (divisor <= 0n) throw new Error('invalid divisor');
  const negative = numerator < 0n;
  const abs = negative ? -numerator : numerator;
  const quotient = abs / divisor;
  const remainder = abs % divisor;
  const rounded = remainder * 2n >= divisor ? quotient + 1n : quotient;
  return negative ? -rounded : rounded;
}

export function formatAgorot(agorot: number): string {
  if (!Number.isSafeInteger(agorot)) return '';
  const negative = agorot < 0;
  const abs = Math.abs(agorot);
  const shekel = Math.floor(abs / 100);
  const cents = abs % 100;
  return `${negative ? '-' : ''}${shekel}.${String(cents).padStart(2, '0')}`;
}

export function agorotToNumber(agorot: bigint): number {
  return Number(formatAgorot(Number(agorot)));
}

/** A JS money value that is already within a fraction of a whole agora. */
export function moneyNumberToAgorot(value: number): number | null {
  if (!Number.isFinite(value)) return null;
  const text = value.toFixed(2);
  if (Math.abs(Number(text) - value) > 0.02) return null;
  const negative = text.startsWith('-');
  const agorot = Number(text.replace('-', '').replace('.', ''));
  if (!Number.isSafeInteger(agorot)) return null;
  return negative ? -agorot : agorot;
}

export function netAgorotFromGross(grossAgorot: bigint): bigint {
  return roundHalfAway(grossAgorot * 100n, 118n);
}

export function vatAgorotFromGross(grossAgorot: bigint): bigint {
  return grossAgorot - netAgorotFromGross(grossAgorot);
}

/** Ex-VAT profit for one sale row. Cost is the unit cost excluding VAT. */
export function saleProfitAgorot(gross: number, unitCost: number, quantity: number): number | null {
  const grossAgorot = moneyNumberToAgorot(gross);
  const costAgorot = moneyNumberToAgorot(unitCost);
  if (grossAgorot === null || costAgorot === null || !Number.isFinite(quantity)) return null;
  const units = BigInt(Math.abs(Math.trunc(quantity)));
  const net = netAgorotFromGross(BigInt(grossAgorot));
  return Number(net - BigInt(costAgorot) * units);
}

export function maxLineAgorot(quantity: number): bigint {
  return UNIT_MAX_AGOROT * BigInt(quantity);
}

/**
 * Dot is the decimal separator. A comma is the decimal separator when it is the
 * only separator, so 216,666 is 216.666. 1,500.00 keeps the comma as thousands.
 */
export function parseDecimalText(raw: string): { ok: true; text: string; negative: boolean } | { ok: false; reason: ParseFailure } {
  const compact = raw.trim().replace(/[\s\u00a0]/g, '');
  if (compact === '') return { ok: false, reason: 'empty' };
  if (/nan|infinity/i.test(compact) || /[eE]/.test(compact)) return { ok: false, reason: 'nan' };
  let body = compact;
  let negative = false;
  if (body.startsWith('-')) {
    negative = true;
    body = body.slice(1);
  } else if (body.startsWith('+')) {
    return { ok: false, reason: 'format' };
  }
  if (body === '' || body.includes('-') || body.includes('+')) return { ok: false, reason: 'format' };

  const lastComma = body.lastIndexOf(',');
  const lastDot = body.lastIndexOf('.');
  let text = body;
  if (lastComma >= 0 && lastDot >= 0) {
    if (lastDot > lastComma) {
      const grouped = body.slice(0, lastDot);
      const fraction = body.slice(lastDot + 1);
      if (!/^\d{1,3}(,\d{3})+$/.test(grouped) || !/^\d+$/.test(fraction)) return { ok: false, reason: 'format' };
      text = `${grouped.replace(/,/g, '')}.${fraction}`;
    } else {
      const grouped = body.slice(0, lastComma);
      const fraction = body.slice(lastComma + 1);
      if (!/^\d{1,3}(\.\d{3})+$/.test(grouped) || !/^\d+$/.test(fraction)) return { ok: false, reason: 'format' };
      text = `${grouped.replace(/\./g, '')}.${fraction}`;
    }
  } else if (lastComma >= 0) {
    const parts = body.split(',');
    if (parts.length !== 2 || !/^\d+$/.test(parts[0]) || !/^\d+$/.test(parts[1])) return { ok: false, reason: 'format' };
    text = `${parts[0]}.${parts[1]}`;
  } else if (!/^\d+(\.\d+)?$/.test(body)) {
    return { ok: false, reason: 'format' };
  }

  if (negative) return { ok: false, reason: 'negative' };
  const scale = text.includes('.') ? text.split('.')[1].length : 0;
  if (scale > UNIT_MAX_SCALE) return { ok: false, reason: 'scale' };
  return { ok: true, text, negative: false };
}

export function scaledFromDecimal(text: string): ParsedMoney {
  const [whole, fraction = ''] = text.split('.');
  return { scaled: BigInt(whole + fraction), scale: fraction.length, negative: false };
}

export function lineAgorotFromUnit(raw: string, quantity: number): bigint | null {
  const parsed = parseDecimalText(raw);
  if (!parsed.ok) return null;
  if (!Number.isInteger(quantity) || quantity < 1 || quantity > QTY_MAX) return null;
  const money = scaledFromDecimal(parsed.text);
  const agorot = roundHalfAway(money.scaled * BigInt(quantity) * 100n, 10n ** BigInt(money.scale));
  if (agorot > maxLineAgorot(quantity)) return null;
  const storedUnit = roundHalfAway(agorot, BigInt(quantity));
  if (storedUnit > UNIT_MAX_AGOROT) return null;
  return agorot;
}

export function lineAgorotFromTotal(raw: string, quantity: number): bigint | null {
  const parsed = parseDecimalText(raw);
  if (!parsed.ok) return null;
  if (!Number.isInteger(quantity) || quantity < 1 || quantity > QTY_MAX) return null;
  const money = scaledFromDecimal(parsed.text);
  if (money.scale > 2) return null;
  const agorot = money.scaled * 10n ** BigInt(2 - money.scale);
  if (agorot > maxLineAgorot(quantity)) return null;
  const storedUnit = roundHalfAway(agorot, BigInt(quantity));
  if (storedUnit > UNIT_MAX_AGOROT) return null;
  return agorot;
}

export function storedUnitText(totalAgorot: bigint, quantity: number): string {
  return formatAgorot(Number(roundHalfAway(totalAgorot, BigInt(quantity))));
}

/** Average unit price for display. Not the amount that is stored. */
export function formatAverageUnit(totalAgorot: number, quantity: number): string {
  if (!Number.isSafeInteger(totalAgorot) || !Number.isInteger(quantity) || quantity < 1) return '';
  const scale = 6;
  const scaled = roundHalfAway(BigInt(totalAgorot) * 10n ** BigInt(scale), BigInt(quantity) * 100n);
  const base = 10n ** BigInt(scale);
  const whole = scaled / base;
  let fraction = (scaled % base).toString().padStart(scale, '0').replace(/0+$/, '');
  if (fraction.length < 2) fraction = fraction.padEnd(2, '0');
  return `${whole}.${fraction}`;
}

/** Recover a short decimal from a draft number. 216.666 stays 216.666. */
export function numberToDecimalText(value: number): string | null {
  if (!Number.isFinite(value) || value < 0) return null;
  const text = value.toFixed(UNIT_MAX_SCALE).replace(/\.?0+$/, '');
  if (!/^\d+(\.\d+)?$/.test(text)) return null;
  if (Math.abs(Number(text) - value) > 1e-6) return null;
  return text;
}

export function moneyFieldError(raw: string, kind: 'unit' | 'total', quantity: number): string | null {
  const messages = kind === 'unit'
    ? {
      nan: SALE_MONEY_MESSAGES.unitNotNumber,
      format: SALE_MONEY_MESSAGES.unitNotNumber,
      negative: SALE_MONEY_MESSAGES.unitNegative,
      scale: SALE_MONEY_MESSAGES.unitScale,
      empty: SALE_MONEY_MESSAGES.unitMissing,
      tooBig: SALE_MONEY_MESSAGES.unitTooBig,
      totalScale: SALE_MONEY_MESSAGES.unitNotNumber,
    }
    : {
      nan: SALE_MONEY_MESSAGES.totalNotNumber,
      format: SALE_MONEY_MESSAGES.totalNotNumber,
      negative: SALE_MONEY_MESSAGES.totalNegative,
      scale: SALE_MONEY_MESSAGES.totalScale,
      empty: SALE_MONEY_MESSAGES.totalMissing,
      tooBig: SALE_MONEY_MESSAGES.totalTooBig,
      totalScale: SALE_MONEY_MESSAGES.totalScale,
    };
  if (!Number.isInteger(quantity) || quantity < 1 || quantity > QTY_MAX) return SALE_MONEY_MESSAGES.quantity;
  const parsed = parseDecimalText(raw);
  if (parsed.ok === false) return messages[parsed.reason];
  const money = scaledFromDecimal(parsed.text);
  if (kind === 'total' && money.scale > 2) return messages.totalScale;
  if (kind === 'unit' && money.scale > UNIT_MAX_SCALE) return messages.scale;
  const agorot = kind === 'unit' ? lineAgorotFromUnit(raw, quantity) : lineAgorotFromTotal(raw, quantity);
  if (agorot === null) return messages.tooBig;
  return null;
}

export interface ResolvedLineMoney {
  ok: true;
  totalAgorot: number;
  totalText: string;
  storedUnitText: string;
  netAgorot: number;
  vatAgorot: number;
  netText: string;
  vatText: string;
}

export interface RejectedLineMoney {
  ok: false;
  field: 'unit' | 'total' | 'quantity';
  message: string;
}

export function resolveLineMoney(line: {
  quantity: number;
  unitPriceGross: number | null;
  priceBasis?: PriceBasis;
  unitPriceInput?: string;
  lineTotalInput?: string;
  lineTotalAgorot?: number | null;
}): ResolvedLineMoney | RejectedLineMoney {
  if (!Number.isInteger(line.quantity) || line.quantity < 1 || line.quantity > QTY_MAX) {
    return { ok: false, field: 'quantity', message: SALE_MONEY_MESSAGES.quantity };
  }
  const basis = line.priceBasis ?? 'unit';
  if (basis === 'total') {
    const raw = line.lineTotalInput ?? (typeof line.lineTotalAgorot === 'number' ? formatAgorot(line.lineTotalAgorot) : '');
    const message = moneyFieldError(raw, 'total', line.quantity);
    if (message) return { ok: false, field: 'total', message };
    const agorot = lineAgorotFromTotal(raw, line.quantity);
    if (agorot === null) return { ok: false, field: 'total', message: SALE_MONEY_MESSAGES.totalTooBig };
    return finish(agorot, line.quantity);
  }
  const raw = line.unitPriceInput ?? (line.unitPriceGross === null ? '' : numberToDecimalText(line.unitPriceGross) ?? '');
  if (line.unitPriceInput === undefined && line.unitPriceGross !== null && raw === '') {
    return { ok: false, field: 'unit', message: SALE_MONEY_MESSAGES.unitNotNumber };
  }
  const message = moneyFieldError(raw, 'unit', line.quantity);
  if (message) return { ok: false, field: 'unit', message };
  const agorot = lineAgorotFromUnit(raw, line.quantity);
  if (agorot === null) return { ok: false, field: 'unit', message: SALE_MONEY_MESSAGES.unitTooBig };
  return finish(agorot, line.quantity);
}

function finish(agorot: bigint, quantity: number): ResolvedLineMoney {
  const net = netAgorotFromGross(agorot);
  const vat = agorot - net;
  const totalAgorot = Number(agorot);
  return {
    ok: true,
    totalAgorot,
    totalText: formatAgorot(totalAgorot),
    storedUnitText: storedUnitText(agorot, quantity),
    netAgorot: Number(net),
    vatAgorot: Number(vat),
    netText: formatAgorot(Number(net)),
    vatText: formatAgorot(Number(vat)),
  };
}

/** Discount against the catalog list, in agorot. Null when the list price is unknown. */
export function lineDiscountAgorot(listUnit: number | null, chargedAgorot: number, quantity: number): number | null {
  if (listUnit === null) return null;
  const unit = moneyNumberToAgorot(listUnit);
  if (unit === null || !Number.isInteger(quantity) || quantity < 1) return null;
  const raw = unit * quantity - chargedAgorot;
  return raw > 0 ? raw : 0;
}
