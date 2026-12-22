// CODE FREEZE: Subscription lock and payment flow are stable.
// Do not modify without explicit approval. See CODE_FREEZE_SUBSCRIPTION.md

import React, { useRef, useState, createContext, useContext } from 'react';
import { Sidebar } from './Sidebar';
import { Header } from './Header';
import { useIsMobile, useIsSidebarDrawer } from '@/hooks/use-mobile';
import { Drawer, DrawerContent, DrawerTrigger } from '@/components/ui/drawer';
import { Menu } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { BusinessDiagnosticPanel } from '@/components/dev/BusinessDiagnosticPanel';
import { BillingReadOnlyBanner } from '@/components/billing/BillingReadOnlyBanner';
import mlaikoLogo from '@/assets/mlaiko-logo-full.png';
import { useV2UiEnabled } from '@/lib/v2/uiFlag';
import { useNativeAppShell, useShellScrollRestoration } from '@/lib/v2/nativeAppShell';
import { AppShellV2 } from '@/components/v2/AppShellV2';

interface MainLayoutProps {
  children: React.ReactNode;
}

// Context to detect nested MainLayout — when an outer layout is already mounted (e.g. via
// a shared route layout), inner per-page MainLayouts become passthroughs so the chrome
// (Sidebar/Header) doesn't unmount on every navigation.
const MainLayoutMountedContext = createContext(false);

export const MainLayout: React.FC<MainLayoutProps> = ({ children }) => {
  const alreadyMounted = useContext(MainLayoutMountedContext);
  const isMobile = useIsMobile();
  const isSidebarDrawer = useIsSidebarDrawer();
  const [isDrawerOpen, setIsDrawerOpen] = useState(false);
  const v2Enabled = useV2UiEnabled();
  const mainRef = useRef<HTMLElement>(null);
  const ownsLegacyShell = !alreadyMounted && !v2Enabled;
  useNativeAppShell(ownsLegacyShell && isSidebarDrawer);
  useShellScrollRestoration(ownsLegacyShell && isSidebarDrawer, mainRef);

  if (alreadyMounted) {
    return <>{children}</>;
  }

  // V2 shell (opt-in flag, default off). AppShellV2 renders BillingReadOnlyBanner unchanged.
  if (v2Enabled) {
    return (
      <MainLayoutMountedContext.Provider value={true}>
        <AppShellV2>{children}</AppShellV2>
      </MainLayoutMountedContext.Provider>
    );
  }

  return (
    <MainLayoutMountedContext.Provider value={true}>
      <div className={isSidebarDrawer ? 'v2-app-shell bg-gray-50 w-full' : 'min-h-screen bg-gray-50 w-full overflow-x-hidden'}>
        <BillingReadOnlyBanner />
        {/* Mobile/Tablet Header with Hamburger Menu */}
        {isSidebarDrawer && (
          <div className="bg-white border-b border-gray-200 px-3 md:px-4 py-2 md:py-3 flex items-center justify-between v2-app-header-locked z-40 w-full v2-safe-top">
            <div className="flex items-center gap-2 min-w-0 flex-1">
              <Drawer open={isDrawerOpen} onOpenChange={setIsDrawerOpen}>
                <DrawerTrigger asChild>
                  <Button variant="ghost" size="sm" className="px-3 gap-2 hover:bg-gray-100 flex-shrink-0 min-h-[44px]">
                    <Menu className="h-5 w-5" />
                    <span className="text-sm font-medium">תפריט</span>
                  </Button>
                </DrawerTrigger>
                <DrawerContent className="h-full max-h-full z-50">
                  <div className="h-full overflow-hidden">
                    <Sidebar onNavigate={() => setIsDrawerOpen(false)} isMobileDrawer />
                  </div>
                </DrawerContent>
              </Drawer>
              <div className="flex items-center gap-2 min-w-0 flex-1">
                <img
                  src={mlaikoLogo}
                  alt="Mlaiko Logo"
                  className="h-8 md:h-10 flex-shrink-0 object-contain"
                />
              </div>
            </div>
            <div className="flex-shrink-0">
              <Header />
            </div>
          </div>
        )}

        {/* Main Layout Container */}
        <div className={isSidebarDrawer ? 'v2-app-column flex w-full' : 'flex min-h-screen w-full'}>
          {/* Fixed Sidebar for >=1024px (lg) */}
          {!isSidebarDrawer && (
            <div className="w-64 fixed right-0 top-0 h-screen z-30 border-l border-gray-200 bg-white v2-safe-top">
              <Sidebar />
            </div>
          )}

          {/* Main Content Area */}
          <div
            className={`${isSidebarDrawer ? 'v2-app-column' : 'flex-1 flex flex-col min-h-screen'} w-full min-w-0 ${
              !isSidebarDrawer ? 'mr-64' : ''
            }`}
          >
            {/* Desktop Header */}
            {!isSidebarDrawer && (
              <div className="sticky top-0 z-20 bg-white border-b border-gray-200 w-full v2-safe-top">
                <Header />
              </div>
            )}

            {/* Main Content - Scrollable */}
            <main ref={mainRef} className={isSidebarDrawer ? 'v2-app-main w-full' : 'flex-1 overflow-y-auto w-full'}>
              <div
                className={`${isMobile ? 'p-3' : isSidebarDrawer ? 'p-5 md:p-6' : 'p-4 md:p-6 lg:p-8'} min-h-full w-full max-w-full overflow-x-hidden`}
                style={isSidebarDrawer ? {
                  paddingBottom: `calc(${isMobile ? 0.75 : 1.5}rem + env(safe-area-inset-bottom))`,
                  paddingLeft: `calc(${isMobile ? 0.75 : 1.25}rem + env(safe-area-inset-left))`,
                  paddingRight: `calc(${isMobile ? 0.75 : 1.25}rem + env(safe-area-inset-right))`,
                } : undefined}
              >
                {children}
              </div>
            </main>
          </div>
        </div>
        <BusinessDiagnosticPanel />
      </div>
    </MainLayoutMountedContext.Provider>
  );
};