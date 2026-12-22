import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync(new URL('../../../index.html', import.meta.url), 'utf8');
const css = readFileSync(new URL('../../index.css', import.meta.url), 'utf8');
const shell = readFileSync(new URL('../../components/v2/AppShellV2.tsx', import.meta.url), 'utf8');
const nav = readFileSync(new URL('../../components/v2/MobileBottomNav.tsx', import.meta.url), 'utf8');
const layout = readFileSync(new URL('../../components/layout/MainLayout.tsx', import.meta.url), 'utf8');
const helper = readFileSync(new URL('./nativeAppShell.ts', import.meta.url), 'utf8');

assert.equal(html.includes('maximum-scale=1.0'), true);
assert.equal(html.includes('user-scalable=no'), true);
assert.equal(html.includes('viewport-fit=cover'), true);
assert.equal(css.includes('html.v2-native-shell'), true);
assert.equal(css.includes('height: 100dvh'), true);
assert.equal(css.includes('.v2-app-main'), true);
assert.equal(css.includes('overscroll-behavior: contain'), true);
assert.equal(css.includes('touch-action: pan-x pan-y'), true);
assert.equal(css.includes('font-size: 16px !important'), true);
assert.equal(css.includes('touch-action: manipulation'), true);
assert.equal(shell.includes('v2-app-shell'), true);
assert.equal(shell.includes('v2-app-main'), true);
assert.equal(shell.includes('v2-app-header-locked'), true);
assert.equal(shell.includes('useNativeAppShell(isDrawer)'), true);
assert.equal(nav.includes('v2-bottom-nav-locked'), true);
assert.equal(nav.includes('softwareKeyboardOpen'), true);
assert.equal(layout.includes('useNativeAppShell(ownsLegacyShell && isSidebarDrawer)'), true);
assert.equal(helper.includes('v2-native-shell'), true);
assert.equal(css.includes('gesturestart'), false);
assert.equal(helper.includes('preventDefault'), false);

console.log('nativeAppShell.test.ts PASS');
