const OPERATIONAL_PATHS = new Set([
  '/inventory',
  '/sale',
  '/profile',
  '/subscriptions',
  '/subscribe',
  '/onboarding',
  '/unauthorized',
]);

export function isOperationalPath(pathname: string): boolean {
  if (OPERATIONAL_PATHS.has(pathname)) return true;
  return pathname.startsWith('/inventory/') || pathname.startsWith('/sale/');
}

export function isPlatformAdminPath(pathname: string): boolean {
  return pathname === '/admin'
    || pathname.startsWith('/admin/')
    || pathname === '/users'
    || pathname.startsWith('/admin/user/');
}
