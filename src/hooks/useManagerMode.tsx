import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { supabase } from '@/integrations/supabase/client';
import { useAuth } from '@/hooks/useAuth';
import { useBusinessAccess } from '@/hooks/useBusinessAccess';
import {
  MANAGER_IDLE_MS,
  clearManagerSession,
  elevateManagerSession,
  managerSessionSnapshot,
  subscribeManagerSession,
  touchManagerSessionLocally,
} from '@/lib/v2/managerSession';
import { clearSensitiveSaleDrafts } from '@/lib/v2/saleDraft';

interface ManagerModeValue {
  elevated: boolean;
  configured: boolean | null;
  lockedUntil: string | null;
  busy: boolean;
  error: string | null;
  refreshStatus: () => Promise<void>;
  unlock: (pin: string) => Promise<boolean>;
  lock: () => Promise<void>;
  setupPin: (password: string, pin: string) => Promise<boolean>;
}

const ManagerModeContext = createContext<ManagerModeValue | undefined>(undefined);

const FINANCIAL_QUERY_PREFIXES = [
  'inventory-products-page',
  'v2-inventory-available',
  'catalog-completion-page',
  'products',
  'reports',
  'reports_aggregate',
  'insights',
  'yoy',
  'dashboard',
  'movements',
  'purchase',
  'import',
  'supplier',
  'historical',
];

async function clearSensitiveCaches(queryClient: ReturnType<typeof useQueryClient>) {
  await queryClient.cancelQueries();
  queryClient.removeQueries({
    predicate: (query) => FINANCIAL_QUERY_PREFIXES.some((prefix) => String(query.queryKey[0] ?? '').includes(prefix)),
  });
  clearSensitiveSaleDrafts();
}

export const ManagerModeProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const queryClient = useQueryClient();
  const { user, session } = useAuth();
  const { businessContext } = useBusinessAccess();
  const businessId = businessContext?.business_id ?? null;
  const [elevated, setElevated] = useState(() => managerSessionSnapshot().elevated);
  const [configured, setConfigured] = useState<boolean | null>(null);
  const [lockedUntil, setLockedUntil] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => subscribeManagerSession(() => {
    setElevated(managerSessionSnapshot().elevated);
  }), []);

  const lock = useCallback(async () => {
    const currentBusiness = managerSessionSnapshot().businessId ?? businessId;
    clearManagerSession();
    await clearSensitiveCaches(queryClient);
    if (currentBusiness && user) {
      try {
        await supabase.rpc('manager_pin_lock', { p_business_id: currentBusiness });
      } catch {
        // Local elevation is already cleared. The server session expires on its own if the lock call fails.
      }
    }
  }, [businessId, queryClient, user]);

  const refreshStatus = useCallback(async () => {
    if (!businessId || !user) {
      setConfigured(null);
      return;
    }
    const { data, error: statusError } = await supabase.rpc('manager_pin_status', { p_business_id: businessId });
    if (statusError) {
      setConfigured(null);
      return;
    }
    const payload = (data ?? {}) as { configured?: boolean; elevated?: boolean; locked_until?: string | null };
    setConfigured(Boolean(payload.configured));
    setLockedUntil(payload.locked_until ?? null);
    if (managerSessionSnapshot().elevated && payload.elevated === false) {
      await lock();
    }
  }, [businessId, lock, user]);

  useEffect(() => {
    void refreshStatus();
  }, [refreshStatus]);

  useEffect(() => {
    if (!session) {
      clearManagerSession();
      void clearSensitiveCaches(queryClient);
    }
  }, [queryClient, session]);

  useEffect(() => {
    if (!elevated || !businessId) return;
    let idleTimer: number | undefined;
    const arm = () => {
      window.clearTimeout(idleTimer);
      idleTimer = window.setTimeout(() => { void lock(); }, MANAGER_IDLE_MS);
    };
    const onActivity = () => {
      if (!managerSessionSnapshot().elevated) return;
      touchManagerSessionLocally();
      arm();
      void supabase.rpc('manager_pin_touch', { p_business_id: businessId });
    };
    const events: Array<keyof WindowEventMap> = ['pointerdown', 'keydown', 'touchstart'];
    events.forEach((event) => window.addEventListener(event, onActivity, { passive: true }));
    arm();
    const expiryWatch = window.setInterval(() => {
      if (!managerSessionSnapshot().elevated) void lock();
    }, 15000);
    return () => {
      window.clearTimeout(idleTimer);
      window.clearInterval(expiryWatch);
      events.forEach((event) => window.removeEventListener(event, onActivity));
    };
  }, [businessId, elevated, lock]);

  const unlock = useCallback(async (pin: string) => {
    if (!businessId) return false;
    setBusy(true);
    setError(null);
    try {
      const { data, error: verifyError } = await supabase.rpc('manager_pin_verify', {
        p_business_id: businessId,
        p_pin: pin,
      });
      if (verifyError) {
        setError('אימות מנהל נכשל.');
        return false;
      }
      const payload = (data ?? {}) as { success?: boolean; token?: string; expires_at?: string; locked_until?: string | null };
      if (!payload.success || !payload.token) {
        setLockedUntil(payload.locked_until ?? null);
        setError(payload.locked_until ? 'הגישה ננעלה זמנית אחרי ניסיונות שגויים.' : 'קוד המנהל שגוי.');
        return false;
      }
      elevateManagerSession(businessId, payload.token, payload.expires_at ?? Date.now() + MANAGER_IDLE_MS);
      await queryClient.cancelQueries();
      await queryClient.invalidateQueries();
      return true;
    } finally {
      setBusy(false);
    }
  }, [businessId, queryClient]);

  const setupPin = useCallback(async (password: string, pin: string) => {
    if (!businessId) return false;
    setBusy(true);
    setError(null);
    try {
      const { data, error: setupError } = await supabase.functions.invoke('manager-pin-manage', {
        body: { business_id: businessId, password, new_pin: pin },
      });
      if (setupError || !(data as { configured?: boolean } | null)?.configured) {
        setError('הגדרת קוד המנהל נכשלה. נדרש אימות בעלים.');
        return false;
      }
      setConfigured(true);
      return true;
    } finally {
      setBusy(false);
    }
  }, [businessId]);

  const value = useMemo(() => ({
    elevated, configured, lockedUntil, busy, error, refreshStatus, unlock, lock, setupPin,
  }), [busy, configured, elevated, error, lock, lockedUntil, refreshStatus, setupPin, unlock]);

  return <ManagerModeContext.Provider value={value}>{children}</ManagerModeContext.Provider>;
};

export const useManagerMode = () => {
  const context = useContext(ManagerModeContext);
  if (!context) throw new Error('useManagerMode must be used within ManagerModeProvider');
  return context;
};
