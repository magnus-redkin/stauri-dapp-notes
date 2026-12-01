/**
 * The theme, as Stauri sends it.
 *
 * The host sends **token values**, not a theme name: this UI uses the same
 * `var(--…)` names as Stauri, so a theme added there reaches it without a
 * change here. Three paths, all of them cheap:
 *
 * 1. `?theme=<name>` in the frame URL — read before the first paint; only the
 *    name, the values follow.
 * 2. A `postMessage` after the frame loads and on every theme change.
 * 3. `call('theme')` — for the case where the message went by before this
 *    script ran, or the page was reloaded on its own.
 *
 * Anything that fails leaves the built-in fallback in `app.css`, which is the
 * dark palette: the app's default theme. A plugin is never unstyled.
 */

import { call } from './bridge.js';

const PROTOCOL = 2;

function apply(message) {
  if (!message || message.protocol !== PROTOCOL || message.type !== 'theme') return;
  const root = document.documentElement;
  for (const [name, value] of Object.entries(message.tokens || {})) {
    if (typeof value === 'string' && value) root.style.setProperty(`--${name}`, value);
  }
  if (typeof message.theme === 'string' && message.theme) root.dataset.theme = message.theme;
}

export function initTheme() {
  const fromUrl = new URL(location.href).searchParams.get('theme');
  if (fromUrl) document.documentElement.dataset.theme = fromUrl;

  window.addEventListener('message', (event) => {
    // Only the host frame may theme this page; anything else is ignored.
    if (event.source !== window.parent) return;
    apply(event.data);
  });

  // A late mount: the frame may have been themed before this script loaded.
  call('theme')
    .then(apply)
    .catch(() => {
      // Dev host and test environments answer nothing: the fallback stands.
    });
}
