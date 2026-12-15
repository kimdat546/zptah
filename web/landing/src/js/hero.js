// The hero's Mono playground. The Monos lean toward the cursor, hop and talk when clicked, and act out a small loop:
// a ticket drops in, Scout walks over and picks it up, carries it to the tab bar, a Codex tab opens and works, then
// "PR ready" pops up. With reduced motion the scene stays still (the ticket, tab and PR card are shown at rest) and a
// click only shows the speech bubble.
import { $, $$ } from './dom.js';

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

export function initHero(reducedMotion) {
  const play = $('#play');
  if (!play) return;
  const monos = $$('.crew', play);
  const task = $('#task');
  const tab = $('#newtab');
  const pr = $('#pr');
  const live = $('#play-live');
  const still = () => reducedMotion.matches;

  // Click a Mono: it hops and says its line (also announced to screen readers).
  const timers = new Map();
  monos.forEach((m) => {
    m.addEventListener('click', () => {
      const say = $('.say', m);
      say.textContent = m.dataset.line;
      say.classList.add('on');
      live.textContent = m.getAttribute('aria-label').split(',')[0] + ' says: ' + m.dataset.line;
      if (!still()) {
        m.classList.remove('hop');
        void m.offsetWidth;
        m.classList.add('hop');
      }
      clearTimeout(timers.get(m));
      timers.set(
        m,
        setTimeout(() => say.classList.remove('on'), 2600),
      );
    });
  });

  // Lean toward the cursor (a few pixels and degrees), on a fine pointer only.
  if (matchMedia('(pointer: fine)').matches) {
    let raf = 0;
    window.addEventListener(
      'pointermove',
      (e) => {
        if (still() || raf) return;
        raf = requestAnimationFrame(() => {
          raf = 0;
          for (const m of monos) {
            const r = m.getBoundingClientRect();
            const dx = e.clientX - (r.left + r.width / 2);
            const dy = e.clientY - (r.top + r.height / 2);
            const d = Math.hypot(dx, dy) || 1;
            const pull = Math.min(1, 260 / d);
            m.style.setProperty('--lx', ((dx / d) * 6 * pull).toFixed(2));
            m.style.setProperty('--ly', ((dy / d) * 3 * pull).toFixed(2));
          }
        });
      },
      { passive: true },
    );
  }

  if (still()) {
    task.classList.add('on');
    tab.classList.add('on');
    pr.classList.add('on');
    return;
  }

  // The loop, only while the hero is on screen.
  let visible = true;
  new IntersectionObserver((entries) => {
    visible = entries[0].isIntersecting;
  }).observe(play);
  const scout = monos[0];
  const home = getComputedStyle(scout).getPropertyValue('--x');
  const until = async (ms) => {
    await wait(ms);
    while (!visible || document.hidden) await wait(400);
  };

  (async function loop() {
    for (;;) {
      // A ticket drops in, far left.
      task.style.setProperty('--tx', '4%');
      task.style.setProperty('--ty', '170px');
      task.classList.add('on');
      await until(1200);
      // Scout walks over and picks it up.
      scout.classList.add('busy');
      scout.style.setProperty('--x', '9%');
      await until(1700);
      task.style.setProperty('--ty', '118px');
      await until(500);
      // Carries it to the right, toward the tab bar.
      scout.style.setProperty('--x', '74%');
      task.style.setProperty('--tx', '68%');
      await until(1800);
      // Hands it over: a Codex tab opens and works.
      task.classList.remove('on');
      tab.classList.add('on');
      monos[3].classList.add('busy');
      await until(2600);
      // PR ready.
      monos[3].classList.remove('busy');
      pr.classList.add('on');
      monos[1].click();
      await until(2600);
      // Back home, reset.
      scout.classList.remove('busy');
      scout.style.setProperty('--x', home || '12%');
      pr.classList.remove('on');
      tab.classList.remove('on');
      await until(2400);
    }
  })();
}
