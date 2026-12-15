// The live demo: the real web app (built from web/app/src/features/demo, served at /demo/) in an iframe. It loads when
// the visitor presses "Start the live demo" or scrolls close to it, so the page itself stays light. The scene tabs and
// the Desktop/Phone switch talk to the iframe through postMessage (same origin only).
import { $, $$ } from './dom.js';

export function initDemo() {
  const device = $('#device');
  const screen = $('#dv-screen');
  if (!device || !screen) return;
  const tabs = $$('.dtab');
  let frame = null;
  let scene = 'session';
  // The scene the app was opened with, and whether it listens yet (it says so with a `zptahDemoReady` message).
  let shown = null;
  let ready = false;
  const show = () => {
    if (!frame || !ready || shown === scene) return;
    frame.contentWindow?.postMessage({ zptahDemo: scene }, location.origin);
    shown = scene;
  };
  window.addEventListener('message', (event) => {
    if (event.origin !== location.origin || !frame || event.source !== frame.contentWindow) return;
    if (event.data && event.data.zptahDemoReady === true) {
      ready = true;
      show();
    }
  });

  const load = () => {
    if (frame) return;
    frame = document.createElement('iframe');
    frame.title = 'zptah live demo: the real web app with scripted data';
    frame.src = '/demo/?to=' + scene;
    shown = scene;
    frame.setAttribute('loading', 'eager');
    frame.addEventListener('load', () => $('#dv-ph')?.remove());
    screen.append(frame);
  };
  const go = (to) => {
    scene = to;
    tabs.forEach((t) => {
      const on = t.dataset.to === to;
      t.classList.toggle('on', on);
      t.setAttribute('aria-selected', String(on));
    });
    if (!frame) load();
    else show();
  };

  // Pressing Start brings the whole frame into view (below the sticky header) and moves focus into the app.
  $('#dv-load')?.addEventListener('click', () => {
    load();
    device.scrollIntoView({ block: 'start', behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
    frame.focus();
  });
  tabs.forEach((t) => t.addEventListener('click', () => go(t.dataset.to)));
  $$('.dv-mode button', device).forEach((b) =>
    b.addEventListener('click', () => {
      device.dataset.mode = b.dataset.mode;
      $$('.dv-mode button', device).forEach((x) => {
        x.classList.toggle('on', x === b);
        x.setAttribute('aria-pressed', String(x === b));
      });
    }),
  );
  if ('IntersectionObserver' in window) {
    const io = new IntersectionObserver(
      (entries) => {
        if (entries.some((e) => e.isIntersecting)) {
          io.disconnect();
          load();
        }
      },
      { rootMargin: '300px 0px' },
    );
    io.observe(device);
  }
}
