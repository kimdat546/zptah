// The pixel Mono mascots of the app, drawn as inline SVG at build time. The sprites come from the web app's own
// table (web/app/src/features/sessions/projectMascots.ts, a copy of the desktop's), read by Node's type stripping, so
// the landing and the app cannot drift. Each mascot carries its rest and talk frames; CSS swaps them (no script).
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const table = await import(pathToFileURL(path.join(import.meta.dirname, '..', '..', '..', 'app', 'src', 'features', 'sessions', 'projectMascots.ts')).href);

/** name -> { rest, talk } SVG path data over an 8x8 grid. */
export const MASCOTS = Object.fromEntries(table.PROJECT_MASCOTS.map((m) => [m.name, { rest: m.restPath, talk: m.talkPath }]));

/** `<svg class="mascot">` of `name` in `color`; `label` makes it an image with that name, otherwise it is decorative. */
export function mascot(name, color, cls = '', label = '') {
  const m = MASCOTS[name];
  if (!m) throw new Error('unknown mascot ' + name);
  const a11y = label ? `role="img" aria-label="${label}"` : 'aria-hidden="true"';
  return `<svg class="mascot ${cls}" viewBox="0 0 8 8" shape-rendering="crispEdges" style="color:${color}" ${a11y}><path class="fr" d="${m.rest}" fill="currentColor"/><path class="ft" d="${m.talk}" fill="currentColor"/></svg>`;
}
