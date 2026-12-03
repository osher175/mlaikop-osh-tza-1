export const ARCHIVED_PRODUCT_TOKEN = 'ARCHIVED_PRODUCT';

export const reactivationConfirmation = 'המוצר בארכיון. השבת המלאי תחזיר אותו לפעילות. לאשר החזרה לפעילות והשבת המלאי?';

export const messageOf = (error: unknown) => {
  if (error instanceof Error) return error.message;
  if (error && typeof error === 'object' && 'message' in error) return String(error.message);
  return '';
};

export const requiresReactivation = (error: unknown) => messageOf(error).includes(ARCHIVED_PRODUCT_TOKEN);

const fieldOf = (error: unknown, field: string) => {
  if (!error || typeof error !== 'object' || !(field in error)) return '';
  return String((error as Record<string, unknown>)[field] ?? '');
};

/** The archive columns and reactivation function arrive with the unapplied HI.1 migration. */
export const archiveMigrationPending = (error: unknown) => {
  const code = fieldOf(error, 'code');
  const text = `${messageOf(error)} ${fieldOf(error, 'details')} ${fieldOf(error, 'hint')}`;
  return code === '42703'
    || code === 'PGRST204'
    || /archived_at|archive_reason|reactivate_product/.test(text);
};
