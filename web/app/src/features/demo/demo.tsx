// The live demo of the landing page (web/landing embeds it in an iframe at /demo/). The real web app and router
// run against the in-browser MockDesktop of the dev preview, dressed and scripted by demoWorld.ts. No account, no
// relay, no network: the accounts API is the mock transport, the desktop link is an InMemoryRelay, and any other
// fetch is refused. Built only by vite.demo.config.ts, never by `vite build` (the app's dist).
import "@/trusted-types-init";
import { QueryClientProvider } from "@tanstack/react-query";
import { RouterProvider, createMemoryHistory } from "@tanstack/react-router";
import { MotionConfig } from "motion/react";
import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { installMockApi } from "@/features/accounts/mock";
import { pickerSeenKey } from "@/features/settings/desktopLink";
import "@/styles/index.css";
import { DESKTOP_ID, connectMockDesktop } from "../sessions/dev/mockLink";
import { DEMO_MONO, DEMO_PROJECT, scriptReplies, seedDemo } from "./demoWorld";

// The demo must never talk to a server: only same-origin static files (lazy chunks) may load.
const realFetch = window.fetch.bind(window);
window.fetch = ((input: RequestInfo | URL, init?: RequestInit) => {
  const url = new URL(input instanceof Request ? input.url : String(input), window.location.href);
  if (url.origin !== window.location.origin || url.pathname.startsWith("/api")) return Promise.reject(new TypeError("The demo is offline"));
  return realFetch(input, init);
}) as typeof fetch;

const params = new URLSearchParams(window.location.search);
localStorage.setItem(pickerSeenKey(DESKTOP_ID), "1");
sessionStorage.setItem("monoptah.mock.signedIn", "1");
installMockApi();

const { desktop } = connectMockDesktop({
  autoAdvanceMs: 2500,
  name: "MacBook Pro",
  seed: (d) => {
    seedDemo(d);
    scriptReplies(d.world);
  },
});
// Scripted steps (cloud startup) advance on the timer; the approval waits for the visitor.
void desktop;

const START: Record<string, string> = {
  home: `/d/${DESKTOP_ID}`,
  project: `/d/${DESKTOP_ID}/p/${DEMO_PROJECT}`,
  session: `/d/${DESKTOP_ID}/s/sess-local-1`,
  approval: `/d/${DESKTOP_ID}/s/sess-local-approval`,
  mono: `/d/${DESKTOP_ID}/monos/${DEMO_MONO}`,
  monos: `/d/${DESKTOP_ID}/monos`,
  new: `/d/${DESKTOP_ID}/p/${DEMO_PROJECT}/new`,
};

async function start() {
  const { useAppearance } = await import("@/lib/appearance");
  useAppearance.getState().setAppearance("dark");
  await Promise.all([
    import("@/features/cloud/register"),
    import("@/features/desktops/register"),
    import("@/features/layout/register"),
    import("@/features/monos/register"),
    import("@/features/settings/register"),
  ]);
  const [{ createAppRouter }, { queryClient }, { Toaster }] = await Promise.all([import("@/router"), import("@/lib/queryClient"), import("@/ui/sonner")]);
  const history = createMemoryHistory({ initialEntries: [START[params.get("to") ?? ""] ?? START["project"]!] });
  const router = createAppRouter({ history });
  // The landing page's buttons ("Open a Mono", "Approve a card") navigate the demo through postMessage.
  window.addEventListener("message", (event) => {
    if (event.origin !== window.location.origin || typeof event.data !== "object" || event.data === null) return;
    const to = (event.data as { zptahDemo?: unknown }).zptahDemo;
    if (typeof to === "string" && START[to]) void router.navigate({ to: START[to] });
  });
  const container = document.getElementById("root");
  if (!container) throw new Error("Missing #root element");
  createRoot(container).render(
    <StrictMode>
      <MotionConfig reducedMotion="user">
        <QueryClientProvider client={queryClient}>
          <RouterProvider router={router} />
          <Toaster />
        </QueryClientProvider>
      </MotionConfig>
    </StrictMode>,
  );
}

void start();
