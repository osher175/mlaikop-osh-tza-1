import React from 'react';
import { Navigate, useLocation } from 'react-router-dom';
import { useUserRole } from '@/hooks/useUserRole';
import { useManagerMode } from '@/hooks/useManagerMode';
import { isOperationalPath, isPlatformAdminPath } from '@/lib/v2/managerRoutes';

export const OperationalRouteGuard: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const { pathname } = useLocation();
  const { permissions } = useUserRole();
  const { elevated } = useManagerMode();

  if (permissions.isPlatformAdmin && isPlatformAdminPath(pathname)) return <>{children}</>;
  if (elevated || isOperationalPath(pathname)) return <>{children}</>;
  return <Navigate to="/inventory" replace />;
};
