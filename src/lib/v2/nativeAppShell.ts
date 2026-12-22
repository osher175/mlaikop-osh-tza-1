import { useEffect, useRef, type RefObject } from 'react';
import { useLocation } from 'react-router-dom';

export const NATIVE_SHELL_CLASS = 'v2-native-shell';

export const useNativeAppShell = (enabled: boolean) => {
  useEffect(() => {
    if (!enabled) return;
    const root = document.documentElement;
    root.classList.add(NATIVE_SHELL_CLASS);
    return () => root.classList.remove(NATIVE_SHELL_CLASS);
  }, [enabled]);
};

export const useShellScrollRestoration = (
  enabled: boolean,
  scroller: RefObject<HTMLElement | null>,
) => {
  const location = useLocation();
  const positions = useRef(new Map<string, number>());
  const key = `${location.pathname}${location.search}`;

  useEffect(() => {
    const node = scroller.current;
    if (!enabled || !node) return;
    node.scrollTop = positions.current.get(key) ?? 0;
    return () => {
      positions.current.set(key, node.scrollTop);
    };
  }, [enabled, key, scroller]);
};
