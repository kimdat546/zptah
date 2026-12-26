// The fragment of `/authorize#r=<request>&s=<state>[&n=<Mono name>][&d=<site or profile>]` (docs/app-handoff.md). main.tsx imports this file
// before the router, so the request is out of the address bar, the history entry and the router's state before any of them
// can keep it. It lives in this module's memory only.

export interface HandoffLink {
  request: string;
  state: string;
  /** The app's own words: the server does not know Mono names. */
  name: string | null;
  /** Also the app's words: the site or browser profile a browser change is about. */
  detail: string | null;
}

const TOKEN = /^[A-Za-z0-9_-]{43}$/;

export function parseHandoffFragment(hash: string): HandoffLink | null {
  const params = new URLSearchParams(hash.replace(/^#/, ""));
  const request = params.get("r") ?? "";
  const state = params.get("s") ?? "";
  if (!TOKEN.test(request) || !TOKEN.test(state)) return null;
  return { request, state, name: params.get("n"), detail: params.get("d") };
}

let link: HandoffLink | null = null;

/** Takes the fragment out of the address when the page is `/authorize`. */
export function takeHandoffFragment(): void {
  const { pathname, hash } = window.location;
  if (!/^\/authorize\/?$/.test(pathname) || hash === "") return;
  link = parseHandoffFragment(hash);
  window.history.replaceState(window.history.state, "", pathname);
}

export function handoffLink(): HandoffLink | null {
  return link;
}

/** Another link opened in the same tab changes only the fragment: load the page again, so it shows that request. */
export function onHandoffHashChange(reload: () => void = () => window.location.reload()): void {
  if (/^\/authorize\/?$/.test(window.location.pathname) && window.location.hash !== "") reload();
}

takeHandoffFragment();
window.addEventListener("hashchange", () => onHandoffHashChange());
