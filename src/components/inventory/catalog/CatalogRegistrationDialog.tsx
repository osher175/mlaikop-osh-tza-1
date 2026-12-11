import React, { useEffect, useState } from 'react';
import { Dialog, DialogContent, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';

interface CatalogRegistrationDialogProps {
  open: boolean;
  kind: 'manufacturer' | 'model';
  manufacturerName?: string;
  pending: boolean;
  error: string | null;
  onOpenChange: (open: boolean) => void;
  onSubmit: (name: string, aliases: string[]) => void;
}

const splitAliases = (value: string) => value
  .split(/[,،\n]/)
  .map((item) => item.trim())
  .filter((item) => item.length > 0);

export const CatalogRegistrationDialog: React.FC<CatalogRegistrationDialogProps> = ({
  open, kind, manufacturerName, pending, error, onOpenChange, onSubmit,
}) => {
  const [name, setName] = useState('');
  const [aliases, setAliases] = useState('');
  useEffect(() => {
    if (open) {
      setName('');
      setAliases('');
    }
  }, [open]);
  const model = kind === 'model';
  const title = model ? 'הוספת דגם חדש' : 'הוספת יצרן חדש';

  return (
    <Dialog open={open} onOpenChange={(next) => { if (!pending) onOpenChange(next); }}>
      <DialogContent className="max-w-md gap-3 p-4 sm:p-5" dir="rtl">
        <DialogHeader>
          <DialogTitle className="text-base">{title}</DialogTitle>
        </DialogHeader>
        {model ? (
          <div>
            <Label className="text-xs">יצרן</Label>
            <Input className="mt-1 h-9" dir="auto" value={manufacturerName || ''} readOnly disabled />
          </div>
        ) : null}
        <div>
          <Label className="text-xs">{model ? 'שם הדגם' : 'שם היצרן'} *</Label>
          <Input
            className="mt-1 h-9"
            dir="auto"
            value={name}
            disabled={pending}
            autoFocus
            onChange={(event) => setName(event.target.value)}
          />
        </div>
        <div>
          <Label className="text-xs">שמות נוספים או כינויים</Label>
          <Input
            className="mt-1 h-9"
            dir="auto"
            value={aliases}
            disabled={pending}
            placeholder="אופציונלי, מופרדים בפסיק"
            onChange={(event) => setAliases(event.target.value)}
          />
        </div>
        <p className="text-xs text-muted-foreground">הרישום אינו שומר את המוצר ואינו מאמת את המפרט.</p>
        {error ? <p className="rounded-md border border-destructive/40 bg-destructive/5 p-2 text-sm text-destructive">{error}</p> : null}
        <div className="flex justify-end gap-2">
          <Button type="button" variant="outline" className="h-9" disabled={pending} onClick={() => onOpenChange(false)}>ביטול</Button>
          <Button
            type="button"
            className="h-9"
            disabled={pending || name.trim().length === 0}
            onClick={() => onSubmit(name.trim(), splitAliases(aliases))}
          >
            {pending ? 'רושם…' : 'רישום'}
          </Button>
        </div>
      </DialogContent>
    </Dialog>
  );
};
