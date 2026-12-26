import type { AppHandoffDescription } from "@monoptah/protocol";
import { QueryClientProvider } from "@tanstack/react-query";
import { createMemoryHistory, RouterProvider } from "@tanstack/react-router";
import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const lib = vi.hoisted(() => ({
  startRegistration: vi.fn(),
  startAuthentication: vi.fn(),
  browserSupportsWebAuthn: vi.fn(() => true),
}));
vi.mock("@simplewebauthn/browser", () => lib);

import { setApiTransport } from "@/features/accounts/api";
import { createQueryClient } from "@/lib/queryClient";
import { createAppRouter } from "@/router";
import { callbackUrl, navigation } from "./callback";
import { handoffLink, onHandoffHashChange, parseHandoffFragment, takeHandoffFragment } from "./fragment";

const REQUEST = "r".repeat(43);
const STATE = "s".repeat(43);
const CODE = "c".repeat(43);
const SIGN_IN: AppHandoffDescription = { client: "zptah-ios", action: "sign-in", expiresAt: 1, desktopName: null, deviceName: null, deviceFingerprint: null, monoId: null, entryId: null, targetName: null, targetFingerprint: null };
const MONO: AppHandoffDescription = { ...SIGN_IN, action: "mono-full-access", desktopName: "Work Mac", deviceName: "My iPhone", deviceFingerprint: "ab".repeat(32), monoId: "mono-1" };

let calls: { url: string; body: unknown }[] = [];
let answers: Record<string, [number, unknown]> = {};
let restore: (() => void) | undefined;
const leave = vi.spyOn(navigation, "leave");

function open(hash = `#r=${REQUEST}&s=${STATE}`) {
  window.history.replaceState({ key: "k" }, "", `/authorize${hash}`);
  takeHandoffFragment();
  const queryClient = createQueryClient();
  const router = createAppRouter({ history: createMemoryHistory({ initialEntries: ["/authorize"] }), queryClient });
  render(
    <QueryClientProvider client={queryClient}>
      <RouterProvider router={router} />
    </QueryClientProvider>,
  );
  return { queryClient };
}
const confirm = async () => userEvent.click(await screen.findByRole("button", { name: /Continue with passkey/ }));

beforeEach(() => {
  calls = [];
  answers = { describe: [200, SIGN_IN], options: [200, { options: { challenge: "x" } }], approve: [200, { code: CODE }] };
  leave.mockReset().mockImplementation(() => {});
  lib.startAuthentication.mockReset().mockResolvedValue({ id: "cred", rawId: "cred", type: "public-key", response: {}, clientExtensionResults: {} });
  restore = setApiTransport((url, init) => {
    calls.push({ url, body: JSON.parse(typeof init.body === "string" ? init.body : "null") });
    const [status, body] = answers[url.replace("/api/auth/app/", "")] ?? [404, { error: "Not found", code: "not_found" }];
    return Promise.resolve(new Response(JSON.stringify(body), { status }));
  });
});
afterEach(() => {
  restore?.();
  window.history.replaceState(null, "", "/");
});

describe("the fragment", () => {
  it("leaves the address at once and keeps the history state", () => {
    window.history.replaceState({ key: "k" }, "", `/authorize#r=${REQUEST}&s=${STATE}&n=Ops`);
    takeHandoffFragment();
    expect(window.location.href).not.toContain(REQUEST);
    expect(window.location.hash).toBe("");
    expect(window.history.state).toEqual({ key: "k" });
    expect(handoffLink()).toEqual({ request: REQUEST, state: STATE, name: "Ops", detail: null });
  });

  it("is left alone on other pages", () => {
    window.history.replaceState(null, "", "/register#invite=ABC");
    takeHandoffFragment();
    expect(window.location.hash).toBe("#invite=ABC");
  });

  it("of a second link in the same tab loads the page again", () => {
    const reload = vi.fn();
    window.history.replaceState(null, "", "/register#invite=ABC");
    onHandoffHashChange(reload);
    window.history.replaceState(null, "", "/authorize");
    onHandoffHashChange(reload);
    expect(reload).not.toHaveBeenCalled();
    window.history.replaceState(null, "", `/authorize#r=${REQUEST}&s=${STATE}`);
    onHandoffHashChange(reload);
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it.each(["", "#r=short&s=short", `#r=${REQUEST}`, `#r=${REQUEST}&s=${STATE}!`])("%s is not a request", (hash) => {
    expect(parseHandoffFragment(hash)).toBeNull();
  });
});

describe("the way back", () => {
  it("is always the app's own address", () => {
    expect(callbackUrl(STATE, { code: CODE })).toBe(`zptah://app-handoff?code=${CODE}&state=${STATE}`);
    expect(callbackUrl("&code=x#y", { error: "cancelled" })).toBe("zptah://app-handoff?error=cancelled&state=%26code%3Dx%23y");
  });

  it("ignores a redirect in the link", async () => {
    open(`#r=${REQUEST}&s=${STATE}&redirect=https://evil.example&redirect_uri=evil://x`);
    await confirm();
    await waitFor(() => expect(leave).toHaveBeenCalledWith(`zptah://app-handoff?code=${CODE}&state=${STATE}`));
  });
});

describe("/authorize", () => {
  it("names the app and what it gets before anything is confirmed", async () => {
    open();
    expect(await screen.findByRole("heading", { name: "Sign in on this iPhone?" })).toBeInTheDocument();
    expect(screen.getByText(/says it is zptah/)).toBeInTheDocument();
    expect(screen.getByText("Only if you just asked for this in the app")).toBeInTheDocument();
    expect(calls).toEqual([{ url: "/api/auth/app/describe", body: { request: REQUEST } }]);
    expect(lib.startAuthentication).not.toHaveBeenCalled();
    expect(leave).not.toHaveBeenCalled();
  });

  it("confirms with a passkey and hands the code to the app without showing or storing it", async () => {
    const { queryClient } = open();
    await confirm();
    expect(await screen.findByRole("heading", { name: "Confirmed" })).toBeInTheDocument();
    expect(calls.map((c) => c.url)).toEqual(["/api/auth/app/describe", "/api/auth/app/options", "/api/auth/app/approve"]);
    expect(leave).toHaveBeenCalledTimes(1);
    expect(document.body.textContent).not.toContain(CODE);
    for (const node of document.querySelectorAll("*")) for (const attribute of node.attributes) expect(attribute.value).not.toContain(CODE);
    expect(JSON.stringify([...Object.entries(localStorage), ...Object.entries(sessionStorage)])).not.toMatch(new RegExp(`${CODE}|${REQUEST}`));
    expect(JSON.stringify(queryClient.getQueryCache().getAll().map((q) => q.queryKey))).not.toContain(REQUEST);
    await userEvent.click(screen.getByRole("button", { name: "Back to the app" }));
    expect(leave).toHaveBeenCalledTimes(2);
  });

  it("a dismissed passkey prompt stays on the page and can be tried again", async () => {
    lib.startAuthentication.mockRejectedValueOnce(Object.assign(new Error("no"), { name: "NotAllowedError" }));
    open();
    await confirm();
    await waitFor(() => expect(screen.getByRole("button", { name: /Continue with passkey/ })).toBeEnabled());
    expect(leave).not.toHaveBeenCalled();
    await confirm();
    await waitFor(() => expect(leave).toHaveBeenCalledTimes(1));
  });

  it("Cancel tells the app and approves nothing", async () => {
    open();
    await userEvent.click(await screen.findByRole("button", { name: "Cancel" }));
    expect(leave).toHaveBeenCalledWith(`zptah://app-handoff?error=cancelled&state=${STATE}`);
    expect(calls).toHaveLength(1);
  });

  it("shows the Mono, its id, the computer and the phone's key", async () => {
    answers.describe = [200, MONO];
    open(`#r=${REQUEST}&s=${STATE}&n=${encodeURIComponent("Ops\u202e\u0007 bot")}`);
    expect(await screen.findByRole("heading", { name: "Give a Mono full access?" })).toBeInTheDocument();
    expect(screen.getByText("Ops bot")).toBeInTheDocument();
    expect(screen.getByText(/Name given by the app\. Its id is mono-1/)).toBeInTheDocument();
    expect(screen.getByText("Work Mac")).toBeInTheDocument();
    expect(screen.getByText("My iPhone")).toBeInTheDocument();
    expect(screen.getByText(/abab abab/)).toBeInTheDocument();
    expect(screen.getByText(/browser settings/)).toBeInTheDocument();
    expect(screen.getByText(/another Mono there/)).toBeInTheDocument();
  });

  it("says the widest effect of adding projects and Monos", async () => {
    answers.describe = [200, { ...MONO, action: "selection-widen", monoId: null }];
    open();
    expect(await screen.findByRole("heading", { name: "Show a device more?" })).toBeInTheDocument();
    expect(screen.getByText(/any project or Mono there, including ones made later/)).toBeInTheDocument();
  });

  it.each([
    ["mono-reset", "Session files are kept"],
    ["mono-reset-files", "Session files are deleted too"],
  ] as const)("%s says what goes and what stays, and takes no word for it from the link", async (action, files) => {
    answers.describe = [200, { ...MONO, action }];
    open(`#r=${REQUEST}&s=${STATE}&n=Ops&action=sign-in&files=other`);
    expect(await screen.findByRole("heading", { name: "Reset a Mono's conversation?" })).toBeInTheDocument();
    expect(screen.getByText(/on Work Mac will be deleted.*can't be undone.*soul, memory and habits will be kept/)).toBeInTheDocument();
    expect(screen.getByText(files)).toBeInTheDocument();
    expect(screen.queryAllByText(/could use this to delete the AI provider's session files too/)).toHaveLength(action === "mono-reset" ? 1 : 0);
    expect(screen.getByText("Ops")).toBeInTheDocument();
    expect(screen.getByText(/Its id is mono-1/)).toBeInTheDocument();
    expect(screen.getByText(/The device that asks\. Its key: abab/)).toBeInTheDocument();
  });

  it("mono-delete says what is removed and what is kept", async () => {
    answers.describe = [200, { ...MONO, action: "mono-delete" }];
    open(`#r=${REQUEST}&s=${STATE}&n=Ops`);
    expect(await screen.findByRole("heading", { name: "Delete a Mono?" })).toBeInTheDocument();
    expect(screen.getByText(/removed from Work Mac for good/)).toBeInTheDocument();
    expect(screen.getByText(/browser data and its action log/)).toBeInTheDocument();
    expect(screen.getByText(/saved conversation, sessions and notes.*soul, memory and habits/)).toBeInTheDocument();
    expect(screen.getByText("Ops")).toBeInTheDocument();
    expect(screen.getByText(/Its id is mono-1/)).toBeInTheDocument();
  });

  it.each([
    ["mono-browser-on", "Let a Mono use the browser?", /with the accounts signed in to its profile/, "Trust level and browser profile"],
    ["mono-browser-profile", "Change a Mono's browser profile?", /another browser profile on Work Mac/, "Browser profile"],
    ["mono-browser-act", "Let a Mono act in the browser?", /asks before risky steps/, null],
    ["mono-browser-full-auto", "Turn on Full auto in the browser?", /without asking first.*Payments and banking still ask/, null],
    ["mono-browser-unblock", "Unblock a site for a Mono?", /blocked for it now/, "Site"],
    ["mono-browser-allow", "Allow a Mono one more site?", /added to that list/, "Site"],
    ["mono-browser-any-site", "Let a Mono open any site?", /The limit is removed/, null],
  ] as const)("%s says what it allows, whose words the name is, and the widest effect", async (action, heading, text, label) => {
    answers.describe = [200, { ...MONO, action }];
    open(`#r=${REQUEST}&s=${STATE}&n=Ops&d=${encodeURIComponent("https://a.example\u202e")}`);
    expect(await screen.findByRole("heading", { name: heading })).toBeInTheDocument();
    expect(screen.getByText(text)).toBeInTheDocument();
    if (label) {
      expect(screen.getByText("https://a.example")).toBeInTheDocument();
      expect(screen.getByText(`${label}. Named by the app`)).toBeInTheDocument();
    } else expect(screen.queryByText("https://a.example")).toBeNull();
    expect(screen.getByText(/another browser setting of the Mono or for full access, also of another Mono on Work Mac/)).toBeInTheDocument();
  });

  it.each([
    ["vault-value", "Change a vault value?", /The old value is gone/, false],
    ["vault-site", "Change a vault entry's site?", /only on its site\. That site changes/, true],
    ["vault-value-site", "Change a vault value and its site?", /only on the new site/, true],
    ["vault-remove", "Delete a vault entry?", /deleted from Work Mac.*can't be undone/, false],
    ["vault-reveal", "Show a vault value?", /gets the value of this entry from Work Mac/, false],
  ] as const)("%s names the entry, the step and the widest effect", async (action, heading, text, site) => {
    answers.describe = [200, { ...MONO, action, monoId: null, entryId: "entry-1" }];
    open(`#r=${REQUEST}&s=${STATE}&n=Shop&d=${encodeURIComponent("https://a.example")}`);
    expect(await screen.findByRole("heading", { name: heading })).toBeInTheDocument();
    expect(screen.getByText(text)).toBeInTheDocument();
    expect(screen.getByText("Shop")).toBeInTheDocument();
    expect(screen.getByText(/Name given by the app\. Its id is entry-1/)).toBeInTheDocument();
    expect(screen.queryAllByText("New site. Named by the app")).toHaveLength(site ? 1 : 0);
    expect(screen.queryAllByText(/new name, username or note typed with it is saved too/)).toHaveLength(["vault-remove", "vault-reveal"].includes(action) ? 0 : 1);
    expect(screen.getByText(/see, change or delete any one entry of the vault on Work Mac/)).toBeInTheDocument();
  });

  it("device-confirm shows the new device and its key from the server, whatever the link says", async () => {
    answers.describe = [200, { ...MONO, action: "device-confirm", monoId: null, targetName: "New\u202e laptop", targetFingerprint: "cd".repeat(32) }];
    open(`#r=${REQUEST}&s=${STATE}&n=Mine&d=Mine`);
    expect(await screen.findByRole("heading", { name: "Confirm a new device?" })).toBeInTheDocument();
    expect(screen.getByText(/read the same projects and Monos on Work Mac as the device that asks.*cannot change anything/)).toBeInTheDocument();
    expect(screen.getByText("New laptop")).toBeInTheDocument();
    expect(screen.getByText(/Continue only if it shows this key: cdcd cdcd/)).toBeInTheDocument();
    expect(screen.getByText("My iPhone")).toBeInTheDocument();
    expect(screen.queryByText("Mine")).toBeNull();
  });

  it("says so when the app did not name the site", async () => {
    answers.describe = [200, { ...MONO, action: "mono-browser-unblock" }];
    open();
    expect(await screen.findByText("Not named by the app")).toBeInTheDocument();
  });

  it("an ended request offers only the way back", async () => {
    answers.describe = [404, { error: "gone", code: "not_found" }];
    open();
    expect(await screen.findByRole("heading", { name: "This request has ended" })).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: /passkey/ })).toBeNull();
  });

  it.each([
    [401, "unauthorized", /not recognised/],
    [403, "forbidden", /another account/],
    [403, "blocked", /cannot sign in/],
  ])("explains a refused passkey (%s %s)", async (status, code, text) => {
    answers.approve = [status, { error: "no", code }];
    open();
    await confirm();
    expect(await screen.findByText(text)).toBeInTheDocument();
    expect(leave).not.toHaveBeenCalled();
  });

  it("without a request it says where to start", async () => {
    open("#r=x");
    expect(await screen.findByRole("heading", { name: "Open this page from the app" })).toBeInTheDocument();
    expect(calls).toEqual([]);
  });
});
