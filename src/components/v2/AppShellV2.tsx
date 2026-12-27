import React, { useRef, useState } from 'react';
import { useLocation } from 'react-router-dom';
import { Menu } from 'lucide-react';
import { Header } from '@/components/layout/Header';
import { BillingReadOnlyBanner } from '@/components/billing/BillingReadOnlyBanner';
import { Sheet, SheetContent, SheetHeader, SheetTitle } from '@/components/ui/sheet';
import { useIsMobile, useIsSidebarDrawer } from '@/hooks/use-mobile';
import { useNativeAppShell, useShellScrollRestoration } from '@/lib/v2/nativeAppShell';
import { useMediaQuery } from './useMediaQuery';
import { SidebarV2 } from './SidebarV2';
import { MobileBottomNav, MOBILE_NAV_HEIGHT } from './MobileBottomNav';
import { ManagerModeControls } from './ManagerModeControls';
import mlaikoLogo from '@/assets/mlaiko-logo-full.png';

/**
 * V2 application shell. Same providers, guards and billing banner as the legacy MainLayout —
 * only the chrome changes. ≥1440: 232px sidebar · 1024–1439: 76px rail · 768–1023: drawer · <768: bottom nav.
 */
export const AppShellV2: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const { pathname } = useLocation();
  const isMobile = useIsMobile();
  const isDrawer = useIsSidebarDrawer();
  const isWide = useMediaQuery('(min-width: 1440px)');
  const [drawerOpen, setDrawerOpen] = useState(false);
  const mainRef = useRef<HTMLElement>(null);
  // On the wide dashboard the page title row owns the single user-control cluster.
  const dashboardOwnsHeader = pathname === '/dashboard' && !isDrawer;
  useNativeAppShell(isDrawer);
  useShellScrollRestoration(isDrawer, mainRef);

  const sidebarWidth = isDrawer ? 0 : isWide ? 232 : 76;
  const padding = isMobile ? 16 : isWide ? 24 : 20;

  return (
    <div dir="rtl" className={isDrawer ? 'v2-root v2-app-shell w-full' : 'v2-root min-h-screen w-full overflow-x-hidden'}>
      {!isDrawer && (
        <aside className="fixed right-0 top-0 h-screen z-30 border-l border-v2-border v2-safe-top" style={{ width: sidebarWidth }}>
          <SidebarV2 collapsed={!isWide} />
        </aside>
      )}

      <div
        className={isDrawer ? 'v2-app-column relative min-w-0' : 'relative flex flex-col min-h-screen min-w-0'}
        style={{ marginRight: sidebarWidth }}
      >
        <BillingReadOnlyBanner />
        {!dashboardOwnsHeader && (
        <header className={`bg-v2-surface border-b border-v2-border flex items-center gap-2 v2-app-header ${isDrawer ? 'v2-app-header-locked' : 'sticky top-0 z-20'}`}>
          {isDrawer && !isMobile && (
            <Sheet open={drawerOpen} onOpenChange={setDrawerOpen}>
              <button
                type="button"
                onClick={() => setDrawerOpen(true)}
                className="min-h-[44px] min-w-[44px] inline-flex items-center justify-center rounded-v2-control text-v2-navy hover:bg-v2-table-head"
                aria-label="פתיחת תפריט"
              >
                <Menu className="h-5 w-5" aria-hidden />
              </button>
              <SheetContent side="right" className="v2-root w-[280px] p-0" dir="rtl">
                <SheetHeader className="sr-only">
                  <SheetTitle>תפריט</SheetTitle>
                </SheetHeader>
                <SidebarV2 onNavigate={() => setDrawerOpen(false)} />
              </SheetContent>
            </Sheet>
          )}
          {isDrawer && <img src={mlaikoLogo} alt="Mlaiko" className="h-10 w-10 object-contain shrink-0" />}
          <div className="ms-auto flex items-center gap-2">
            {isDrawer && <ManagerModeControls compact />}
            <Header variant="inline" />
          </div>
        </header>
        )}

        <main
          ref={mainRef}
          className={isDrawer ? 'v2-app-main w-full min-w-0' : 'flex-1 w-full min-w-0 overflow-x-hidden'}
          style={{
            paddingTop: dashboardOwnsHeader ? `calc(${padding}px + env(safe-area-inset-top))` : padding,
            paddingBottom: isMobile && !isDrawer ? `calc(${MOBILE_NAV_HEIGHT + padding}px + env(safe-area-inset-bottom))` : padding,
            paddingLeft: `calc(${padding}px + env(safe-area-inset-left))`,
            paddingRight: `calc(${padding}px + env(safe-area-inset-right))`,
          }}
        >
          {children}
        </main>
      </div>

      {isMobile && <MobileBottomNav docked={isDrawer} />}
    </div>
  );
};
