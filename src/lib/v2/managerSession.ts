/**
 * Manager elevation lives in memory only.
 * Reload, logout, lock, or an invalid token returns the browser to operational mode.
 */

export const MANAGER_TOKEN_HEADER = 'x-mlaiko-manager-token';
export const MANAGER_IDLE_MS = 5 * 60 * 1000;

type Listener = () => void;

let token: string | null = null;
let businessId: string | null = null;
let expiresAt = 0;
let generation = 0;
const listeners = new Set<Listener>();

const emit = () => listeners.forEach((listener) => listener());

export const subscribeManagerSession = (listener: Listener) => {
  listeners.add(listener);
  return () => listeners.delete(listener);
};

export const managerSessionSnapshot = () => ({
  elevated: Boolean(token && businessId && Date.now() < expiresAt),
  businessId,
  generation,
});

export const managerRequestToken = () => (managerSessionSnapshot().elevated ? token : null);

export const managerSessionGeneration = () => generation;

export function elevateManagerSession(nextBusinessId: string, nextToken: string, nextExpiresAt: string | number) {
  token = nextToken;
  businessId = nextBusinessId;
  expiresAt = typeof nextExpiresAt === 'number' ? nextExpiresAt : Date.parse(nextExpiresAt);
  if (!Number.isFinite(expiresAt)) expiresAt = Date.now() + MANAGER_IDLE_MS;
  generation += 1;
  emit();
}

export function touchManagerSessionLocally() {
  if (!token) return;
  expiresAt = Date.now() + MANAGER_IDLE_MS;
  emit();
}

export function clearManagerSession() {
  if (!token && !businessId) return;
  token = null;
  businessId = null;
  expiresAt = 0;
  generation += 1;
  emit();
}

export function managerFetch(input: RequestInfo | URL, init?: RequestInit): Promise<Response> {
  const current = managerRequestToken();
  if (!current) return fetch(input, init);
  const headers = new Headers(init?.headers ?? (input instanceof Request ? input.headers : undefined));
  headers.set(MANAGER_TOKEN_HEADER, current);
  return fetch(input, { ...init, headers });
}
