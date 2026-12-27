import React, { useState } from 'react';
import { Lock } from 'lucide-react';
import { Dialog, DialogContent, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { useManagerMode } from '@/hooks/useManagerMode';
import { useBusinessAccess } from '@/hooks/useBusinessAccess';

const KEYS = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '⌫', '0'];

export const ManagerPinDialog: React.FC<{ open: boolean; onOpenChange: (open: boolean) => void }> = ({ open, onOpenChange }) => {
  const { unlock, setupPin, configured, busy, error, lockedUntil } = useManagerMode();
  const { businessContext } = useBusinessAccess();
  const [pin, setPin] = useState('');
  const [password, setPassword] = useState('');
  const [setupPinValue, setSetupPinValue] = useState('');
  const owner = businessContext?.is_owner === true;
  const needsSetup = configured === false && owner;

  const press = (key: string) => {
    if (key === '⌫') setPin((current) => current.slice(0, -1));
    else setPin((current) => (current.length < 6 ? current + key : current));
  };

  const submit = async () => {
    if (pin.length !== 6) return;
    const ok = await unlock(pin);
    if (ok) {
      setPin('');
      onOpenChange(false);
    }
  };

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent dir="rtl" className="max-w-sm rounded-[24px]">
        <DialogHeader>
          <DialogTitle className="text-center text-xl font-extrabold">כניסת מנהל</DialogTitle>
        </DialogHeader>
        <div className="flex flex-col items-center gap-3">
          <span className="inline-flex h-14 w-14 items-center justify-center rounded-full bg-v2-primary text-white">
            <Lock className="h-6 w-6" aria-hidden />
          </span>
          <p className="text-sm text-v2-muted">הזן קוד מנהל בן 6 ספרות</p>
          <div className="flex gap-2" aria-label="ספרות הקוד">
            {Array.from({ length: 6 }).map((_, index) => (
              <span key={index} className={`h-3 w-3 rounded-full ${index < pin.length ? 'bg-v2-navy' : 'bg-v2-border'}`} />
            ))}
          </div>
          <div className="grid w-full grid-cols-3 gap-2">
            {KEYS.map((key) => (
              <button key={key} type="button" className="h-12 rounded-2xl bg-v2-table-head text-lg font-bold" onClick={() => press(key)}>
                {key}
              </button>
            ))}
          </div>
          {lockedUntil && <p className="text-sm text-v2-red">הגישה נעולה עד {new Date(lockedUntil).toLocaleTimeString('he-IL')}</p>}
          {error && <p className="text-sm text-v2-red">{error}</p>}
          <button type="button" className="h-12 w-full rounded-2xl bg-v2-primary font-bold text-white disabled:opacity-50" disabled={busy || pin.length !== 6} onClick={() => { void submit(); }}>
            פתיחת מצב מנהל
          </button>
          <button type="button" className="text-sm font-semibold text-v2-primary-dark" onClick={() => onOpenChange(false)}>ביטול</button>
          {needsSetup && (
            <form className="mt-2 w-full space-y-2 border-t border-v2-border pt-3" onSubmit={(event) => {
              event.preventDefault();
              void setupPin(password, setupPinValue).then((ok) => { if (ok) { setPassword(''); setSetupPinValue(''); } });
            }}>
              <p className="text-sm font-semibold">הגדרת קוד מנהל ראשונית</p>
              <input type="password" autoComplete="current-password" className="h-11 w-full rounded-xl border border-v2-border px-3" placeholder="סיסמת בעל העסק" value={password} onChange={(event) => setPassword(event.target.value)} />
              <input type="password" inputMode="numeric" className="h-11 w-full rounded-xl border border-v2-border px-3" placeholder="קוד מנהל חדש" value={setupPinValue} onChange={(event) => setSetupPinValue(event.target.value.replace(/\D/g, '').slice(0, 6))} />
              <button type="submit" className="h-11 w-full rounded-xl border border-v2-border font-semibold" disabled={busy || setupPinValue.length !== 6 || !password}>שמירת קוד מנהל</button>
            </form>
          )}
        </div>
      </DialogContent>
    </Dialog>
  );
};
