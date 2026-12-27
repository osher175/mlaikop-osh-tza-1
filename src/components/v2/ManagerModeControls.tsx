import React, { useState } from 'react';
import { Lock, ShieldCheck } from 'lucide-react';
import { useManagerMode } from '@/hooks/useManagerMode';
import { ManagerPinDialog } from './ManagerPinDialog';

export const ManagerModeControls: React.FC<{ compact?: boolean; iconOnly?: boolean }> = ({ compact = false, iconOnly = false }) => {
  const { elevated, lock } = useManagerMode();
  const [open, setOpen] = useState(false);

  if (elevated) {
    return (
      <div className={compact ? 'flex items-center gap-2' : 'space-y-2 px-2'}>
        <span className="inline-flex items-center gap-1 rounded-full bg-[#e9f9ef] px-2.5 py-1 text-xs font-bold text-v2-green">
          <ShieldCheck className="h-3.5 w-3.5" aria-hidden />
          {!iconOnly && 'מצב מנהל'}
          {iconOnly && <span className="sr-only">מצב מנהל</span>}
        </span>
        <button type="button" className="inline-flex h-10 items-center gap-2 rounded-xl border border-v2-border px-3 text-sm font-semibold" onClick={() => { void lock(); }} aria-label="נעילת מצב מנהל">
          <Lock className="h-4 w-4" aria-hidden />
          {!iconOnly && 'נעילת מצב מנהל'}
        </button>
      </div>
    );
  }

  return (
    <>
      <button type="button" className={compact ? 'inline-flex h-10 items-center gap-2 rounded-xl border border-v2-border px-3 text-sm font-semibold' : 'mx-2 mb-2 inline-flex h-11 w-[calc(100%-1rem)] items-center justify-center gap-2 rounded-xl border border-v2-border text-sm font-semibold'} onClick={() => setOpen(true)}>
        <Lock className="h-4 w-4" aria-hidden />
        {!iconOnly && 'כניסת מנהל'}
        {iconOnly && <span className="sr-only">כניסת מנהל</span>}
      </button>
      <ManagerPinDialog open={open} onOpenChange={setOpen} />
    </>
  );
};
