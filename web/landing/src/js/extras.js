// The small interactive parts: the browser trust level switch, the install tabs and the copy buttons.
import { $, $$ } from './dom.js';

/** Story 4: pick a trust level and read what it allows. */
export function initTrust() {
  const data = $('#trust-data');
  const out = $('#trust-d');
  if (!data || !out) return;
  const copy = JSON.parse(data.textContent);
  const buttons = $$('.seg button');
  buttons.forEach((b) =>
    b.addEventListener('click', () => {
      buttons.forEach((x) => {
        x.classList.toggle('on', x === b);
        x.setAttribute('aria-selected', String(x === b));
      });
      out.textContent = copy[b.dataset.k];
    }),
  );
}

/** Install section: macOS, Linux, Windows and web tabs, preselected from the platform. */
export function initInstall() {
  const os = $$('.os');
  const panels = $$('.opanel');
  const pick = (name) => {
    os.forEach((b) => {
      b.classList.toggle('on', b.dataset.os === name);
      b.setAttribute('aria-selected', String(b.dataset.os === name));
    });
    panels.forEach((p) => p.classList.toggle('on', p.dataset.os === name));
  };
  os.forEach((b) => b.addEventListener('click', () => pick(b.dataset.os)));
  const platform = (navigator.platform || '') + (navigator.userAgent || '');
  if (/Android|iPhone|iPad/.test(platform)) pick('web');
  else if (/Win/.test(platform)) pick('win');
  else if (/Linux/.test(platform)) pick('linux');
}

/** Copy buttons: put `data-copy` on the clipboard and say so for a moment. */
export function initCopy() {
  $$('.copy').forEach((b) => {
    b.addEventListener('click', () => {
      const label = $('span', b);
      const done = () => {
        label.textContent = 'Copied';
        setTimeout(() => {
          label.textContent = 'Copy';
        }, 1600);
      };
      if (navigator.clipboard) navigator.clipboard.writeText(b.dataset.copy).then(done, done);
      else done();
    });
  });
}
