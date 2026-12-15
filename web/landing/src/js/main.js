// Entry point of the landing page.
import { initHero } from './hero.js';
import { initDemo } from './demo-embed.js';
import { initReveal } from './reveal.js';
import { initCopy, initInstall, initTrust } from './extras.js';

const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');

initHero(reducedMotion);
initDemo();
initTrust();
initInstall();
initCopy();
initReveal();
