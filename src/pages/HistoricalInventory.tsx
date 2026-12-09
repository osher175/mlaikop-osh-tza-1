import { MainLayout } from '@/components/layout/MainLayout';
import { ProtectedRoute } from '@/components/ProtectedRoute';
import { HistoricalInventoryReport } from '@/components/v2/reports/HistoricalInventoryReport';

export const HistoricalInventory = () => (
  <MainLayout>
    <div className="mx-auto w-full max-w-6xl px-4 py-6 md:px-6">
      <HistoricalInventoryReport />
    </div>
  </MainLayout>
);

export const HistoricalInventoryRoute = () => {
  if (import.meta.env.DEV && new URLSearchParams(window.location.search).get('fixture') === '1') {
    return <HistoricalInventory />;
  }
  return (
    <ProtectedRoute allowedRoles={['admin', 'OWNER', 'smart_master_user', 'elite_pilot_user']}>
      <HistoricalInventory />
    </ProtectedRoute>
  );
};
