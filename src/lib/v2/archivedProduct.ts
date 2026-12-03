export const ARCHIVED_PRODUCT_TOKEN = 'ARCHIVED_PRODUCT';

export const reactivationConfirmation = 'המוצר בארכיון. השבת המלאי תחזיר אותו לפעילות. לאשר החזרה לפעילות והשבת המלאי?';

export const messageOf = (error: unknown) => {
  if (error instanceof Error) return error.message;
  if (error && typeof error === 'object' && 'message' in error) return String(error.message);
  return '';
};

export const requiresReactivation = (error: unknown) => messageOf(error).includes(ARCHIVED_PRODUCT_TOKEN);
