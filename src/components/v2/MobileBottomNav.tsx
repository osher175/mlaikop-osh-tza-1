import React, { useEffect, useState } from 'react';
import { Link, useLocation } from 'react-router-dom';
import { MoreHorizontal } from 'lucide-react';
import { cn } from '@/lib/utils';
import { useUserRole } from '@/hooks/useUserRole';
import { Sheet, SheetContent, SheetHeader, SheetTitle } from '@/components/ui/sheet';
import { buildV2Nav, isNavActive } from './navConfig';
import { useManagerMode } from '@/hooks/useManagerMode';
import { SidebarV2 } from './SidebarV2';
import { isEditableElement, softwareKeyboardOpen } from '@/lib/v2/mobileKeyboard';

const PRIMARY_KEYS = ['dashboard', 'inventory', 'sales', 'purchasing'];

export const MOBILE_NAV_HEIGHT = 64;

export const MobileBottomNav: React.FC<{ docked?: boolean }> = ({ docked = false }) => {
  const { pathname } = useLocation();
  const { permissions } = useUserRole();
  const { elevated } = useManagerMode();
  const [moreOpen, setMoreOpen] = useState(false);
  const [keyboardOpen, setKeyboardOpen] = useState(false);
  const { primary } = buildV2Nav(permissions, elevated || permissions.isPlatformAdmin);
  const items = permissions.isPlatformAdmin
    ? primary.slice(0, 4)
    : elevated
      ? primary.filter((i) => PRIMARY_KEYS.includes(i.key))
      : primary.filter((i) => i.key === 'inventory' || i.key === 'sales');

  useEffect(() => {
    const viewport = window.visualViewport;
    if (!viewport) return;
    const update = () => setKeyboardOpen(softwareKeyboardOpen({
      innerHeight: window.innerHeight,
      viewportHeight: viewport.height,
      viewportScale: viewport.scale,
      editableFocused: isEditableElement(document.activeElement),
    }));
    update();
    viewport.addEventListener('resize', update);
    window.addEventListener('focusin', update);
    window.addEventListener('focusout', update);
    window.addEventListener('orientationchange', update);
    return () => {
      viewport.removeEventListener('resize', update);
      window.removeEventListener('focusin', update);
      window.removeEventListener('focusout', update);
      window.removeEventListener('orientationchange', update);
    };
  }, []);

  const cell = 'flex-1 min-w-[44px] min-h-[44px] flex flex-col items-center justify-center gap-0.5 text-[12px] font-semibold';

  return (
    <>
      <nav
        aria-label="ניווט תחתון"
        hidden={keyboardOpen}
        className={docked
          ? 'v2-bottom-nav-locked z-40 bg-v2-surface border-t border-v2-border v2-safe-bottom'
          : 'fixed bottom-0 z-40 bg-v2-surface border-t border-v2-border v2-safe-bottom'}
        style={docked ? undefined : { left: 'env(safe-area-inset-left)', right: 'env(safe-area-inset-right)' }}
      >
        <div className="flex items-stretch" style={{ height: MOBILE_NAV_HEIGHT }}>
          {items.map((item) => {
            const Icon = item.icon;
            const active = isNavActive(pathname, item.to);
            if (!item.to) {
              return (
                <div key={item.key} aria-disabled="true" className={cn(cell, 'text-v2-muted/60')}>
                  <Icon className="h-5 w-5" aria-hidden />
                  <span>{item.label}</span>
                  <span className="sr-only">עדיין לא זמין</span>
                </div>
              );
            }
            return (
              <Link
                key={item.key}
                to={item.to}
                aria-current={active ? 'page' : undefined}
                className={cn(cell, active ? 'text-v2-primary-dark' : 'text-v2-navy')}
              >
                <Icon className="h-5 w-5" aria-hidden />
                <span>{item.label}</span>
                {active && <span className="h-[3px] w-6 rounded-full bg-v2-primary" aria-hidden />}
              </Link>
            );
          })}
          {(elevated || permissions.isPlatformAdmin) && (
          <button type="button" onClick={() => setMoreOpen(true)} className={cn(cell, 'text-v2-navy')} aria-haspopup="dialog">
            <MoreHorizontal className="h-5 w-5" aria-hidden />
            <span>עוד</span>
          </button>
          )}
        </div>
      </nav>
      <Sheet open={moreOpen} onOpenChange={setMoreOpen}>
        <SheetContent side="bottom" className="v2-root h-[85vh] p-0 rounded-t-v2-panel v2-safe-bottom" dir="rtl">
          <SheetHeader className="sr-only">
            <SheetTitle>כל היעדים</SheetTitle>
          </SheetHeader>
          <SidebarV2 onNavigate={() => setMoreOpen(false)} />
        </SheetContent>
      </Sheet>
    </>
  );
};
