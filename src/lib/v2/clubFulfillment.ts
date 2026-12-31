import { supabase } from '@/integrations/supabase/client';
import { hebrewSaleError } from '@/lib/v2/saleErrors';

export interface ReadyClubAllocation {
  allocationId: string;
  clubReservationId: string;
  productId: string;
  productName: string;
  quantity: number;
  specSnapshot: Record<string, unknown> | null;
  customerDisplayName: string;
  vehicleDisplay: string;
  appointmentStartsAt: string;
  agreedPackageTotalAgorot: number;
  depositReceivedAgorot: number;
  remainingBalanceAgorot: number;
}

export interface ClubFulfillmentResult {
  transactionId: string;
  settlementId: string;
  replayed: boolean;
  agreedPackageTotalAgorot: number;
  depositReceivedAgorot: number;
  remainingBalanceAgorot: number;
  balanceReceivedAgorot: number;
}

const asRecord = (value: unknown): Record<string, unknown> | null =>
  value && typeof value === 'object' ? value as Record<string, unknown> : null;

const asInt = (value: unknown): number | null =>
  typeof value === 'number' && Number.isInteger(value) ? value : null;

export function formatAgorotIls(agorot: number): string {
  return new Intl.NumberFormat('he-IL', { style: 'currency', currency: 'ILS', maximumFractionDigits: 2 }).format(agorot / 100);
}

export function specLabel(spec: Record<string, unknown> | null): string {
  if (!spec) return '';
  const width = spec.section_width_mm;
  const aspect = spec.aspect_ratio;
  const rim = spec.rim_diameter_in;
  const load = spec.load_index;
  const speed = spec.speed_rating;
  if (typeof width !== 'number' || typeof aspect !== 'number' || typeof rim !== 'number') return '';
  return `${width}/${aspect}R${rim} ${load ?? ''}${typeof speed === 'string' ? speed : ''}`.trim();
}

export function availableForOrdinarySale(quantity: number | null | undefined, reserved: number | null | undefined): number {
  const physical = typeof quantity === 'number' ? quantity : 0;
  const held = typeof reserved === 'number' ? reserved : 0;
  return Math.max(physical - held, 0);
}

function readReadyAllocation(value: unknown): ReadyClubAllocation | null {
  const row = asRecord(value);
  if (!row) return null;
  const agreed = asInt(row.agreed_package_total_agorot);
  const deposit = asInt(row.deposit_received_agorot);
  const remaining = asInt(row.remaining_balance_agorot);
  const quantity = asInt(row.quantity);
  if (
    typeof row.allocation_id !== 'string'
    || typeof row.club_reservation_id !== 'string'
    || typeof row.product_id !== 'string'
    || typeof row.product_name !== 'string'
    || typeof row.customer_display_name !== 'string'
    || typeof row.vehicle_display !== 'string'
    || typeof row.appointment_starts_at !== 'string'
    || agreed === null || deposit === null || remaining === null || quantity === null
    || deposit + remaining !== agreed
  ) {
    return null;
  }
  return {
    allocationId: row.allocation_id,
    clubReservationId: row.club_reservation_id,
    productId: row.product_id,
    productName: row.product_name,
    quantity,
    specSnapshot: asRecord(row.spec_snapshot),
    customerDisplayName: row.customer_display_name,
    vehicleDisplay: row.vehicle_display,
    appointmentStartsAt: row.appointment_starts_at,
    agreedPackageTotalAgorot: agreed,
    depositReceivedAgorot: deposit,
    remainingBalanceAgorot: remaining,
  };
}

export async function listReadyClubAllocations(businessId: string): Promise<ReadyClubAllocation[]> {
  const { data, error } = await supabase.rpc('list_ready_club_allocations' as never, {
    p_business_id: businessId,
  } as never);
  if (error) throw new Error('לא הצלחנו לטעון שריוני מועדון.');
  const rows = Array.isArray(data) ? data : [];
  return rows.map(readReadyAllocation).filter((row): row is ReadyClubAllocation => row !== null);
}

export async function fulfillReadyClubAllocation(input: {
  businessId: string;
  allocation: ReadyClubAllocation;
  salespersonEmployeeId: string;
  idempotencyKey: string;
  balanceReceivedAgorot: number;
}): Promise<ClubFulfillmentResult> {
  if (!input.salespersonEmployeeId) {
    throw new Error('יש לבחור איש מכירות לפני אישור העסקה');
  }
  if (input.balanceReceivedAgorot !== input.allocation.remainingBalanceAgorot) {
    throw new Error('יש לאשר את גביית היתרה כפי שהתקבלה בפועל.');
  }
  const { data, error } = await supabase.rpc('fulfill_club_allocation_sale' as never, {
    p_business_id: input.businessId,
    p_allocation_id: input.allocation.allocationId,
    p_idempotency_key: input.idempotencyKey,
    p_salesperson_employee_id: input.salespersonEmployeeId,
    p_balance_received_agorot: input.balanceReceivedAgorot,
    p_notes: null,
  } as never);
  if (error) throw new Error(hebrewSaleError(error));
  const row = asRecord(data);
  if (!row || typeof row.transaction_id !== 'string' || typeof row.settlement_id !== 'string') {
    throw new Error('הפעולה נכשלה. לא התקבל אישור מהשרת.');
  }
  return {
    transactionId: row.transaction_id,
    settlementId: row.settlement_id,
    replayed: row.replayed === true,
    agreedPackageTotalAgorot: asInt(row.agreed_package_total_agorot) ?? input.allocation.agreedPackageTotalAgorot,
    depositReceivedAgorot: asInt(row.deposit_received_agorot) ?? input.allocation.depositReceivedAgorot,
    remainingBalanceAgorot: asInt(row.remaining_balance_agorot) ?? input.allocation.remainingBalanceAgorot,
    balanceReceivedAgorot: asInt(row.balance_received_agorot) ?? input.balanceReceivedAgorot,
  };
}
