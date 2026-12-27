// The passkey steps the iPhone app hands to the server's page (web/docs/app-handoff.md), the real way: the requests of
// App/Sources/WorkerAPI.swift with the app's own session, the real /authorize page in Chromium with a virtual
// authenticator, the exchange, and then the call the app sends to the zptah app over the encrypted link. What changed is
// read on the desktop: its database, its vault and its provider session files. Every value is made up for the run.
//
// The Swift code itself does not run here (it needs iOS): the requests, the page's address, the callback check and the
// link calls below follow WorkerAPI.swift, WebHandoff.swift, LinkBackend+*.swift and ZptahWire.
import { createDecipheriv, createHash, randomBytes, randomUUID } from "node:crypto";
import { createRequire } from "node:module";
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { dirname, join } from "node:path";
import { DatabaseSync } from "node:sqlite";

export const HANDOFF_VARS = { APP_HANDOFF: "on", APP_HANDOFF_ACTIONS: "mono-reset,mono-delete,mono-browser,device-confirm,vault,vault-reveal" };
/** The server's lifetime of every ticket an action here ends in (MONO_*_TICKET_TTL_SECONDS, APPROVE_TICKET_TTL_SECONDS). */
const TICKET_SECONDS = 60;

/** What the page says for each action (web/app/src/features/appHandoff/words.ts). */
const PAGE_SAYS = {
  "vault-value": ["Change a vault value?"],
  "vault-site": ["Change a vault entry's site?"],
  "vault-value-site": ["Change a vault value and its site?"],
  "vault-reveal": ["Show a vault value?"],
  "vault-remove": ["Delete a vault entry?"],
  "mono-reset": ["Reset a Mono's conversation?", "Session files are kept"],
  "mono-reset-files": ["Reset a Mono's conversation?", "Session files are deleted too"],
  "mono-delete": ["Delete a Mono?"],
  "mono-browser-on": ["Let a Mono use the browser?"],
  "mono-browser-act": ["Let a Mono act in the browser?"],
  "mono-browser-full-auto": ["Turn on Full auto in the browser?"],
  "mono-browser-unblock": ["Unblock a site for a Mono?"],
  "mono-browser-allow": ["Allow a Mono one more site?"],
  "mono-browser-any-site": ["Let a Mono open any site?"],
  "device-confirm": ["Confirm a new device?"],
};

const random = () => randomBytes(32).toString("base64url");
/** WebHandoff.page: everything but letters, digits, "-" and "_" is percent-encoded. */
const fragment = (value) => [...Buffer.from(value, "utf8")].map((byte) => (/[A-Za-z0-9_-]/.test(String.fromCharCode(byte)) ? String.fromCharCode(byte) : `%${byte.toString(16).toUpperCase().padStart(2, "0")}`)).join("");

/** WebHandoff.code(from:state:): only this attempt's own answer is taken. */
function codeFrom(address, state) {
  const url = new URL(address);
  const items = [...url.searchParams];
  if (url.protocol !== "zptah:" || url.host !== "app-handoff" || url.pathname !== "" || url.username || url.port || url.hash || items.length !== 2 || url.searchParams.get("state") !== state) throw new Error("the page sent an answer that does not belong to this request");
  if (url.searchParams.get("error") === "cancelled") return null;
  const code = url.searchParams.get("code") ?? "";
  if (!/^[A-Za-z0-9_-]{43}$/.test(code)) throw new Error("the callback has no code");
  return code;
}

export async function handoffCases(ctx) {
  const { step, check, until, sleep, refused, repo, server, owner, api, desktopId, devices, connect, register, core, data, tmp, environment, sql, logs } = ctx;
  const origin = server.origin;
  const phoneDevice = devices.phone.deviceId;
  /** Every address the app and the page asked for, and every text the page showed: searched for a vault value. */
  const addresses = [];
  const shownTexts = [];
  const madeUp = [];
  const value = (label) => {
    const made = `made-up-${label}-${randomBytes(6).toString("hex")}`;
    madeUp.push(made);
    return made;
  };

  // --- The app's requests (WorkerAPI.swift): its own cookie, Origin and the CSRF header ---

  let cookie = null;
  /** As the web E2E harness does: an address per trip, for the server's limit per IP. */
  let trip = 0;
  const address = () => `203.0.113.${(trip % 250) + 1}`;
  async function app(method, path, body) {
    const headers = { Accept: "application/json", "CF-Connecting-IP": address() };
    if (cookie) headers.Cookie = `__Host-mc_session=${cookie}`;
    if (method !== "GET") Object.assign(headers, { Origin: origin, "X-Monoptah-CSRF": "1", "Content-Type": "application/json" });
    addresses.push(`${origin}${path}`);
    const reply = await fetch(`${origin}${path}`, { method, headers, body: method === "GET" ? undefined : JSON.stringify(body ?? {}) });
    const set = reply.headers.getSetCookie().find((line) => line.startsWith("__Host-mc_session="));
    if (set) cookie = set.split(";")[0].slice("__Host-mc_session=".length) || null;
    return { status: reply.status, json: await reply.json().catch(() => ({})) };
  }
  async function ok(method, path, body) {
    const reply = await app(method, path, body);
    if (reply.status >= 300) throw new Error(`${method} ${path.replace(/[0-9a-f-]{36}/g, ":id")} answered ${reply.status} ${reply.json.error?.code ?? ""}`);
    return reply.json;
  }
  /** The run makes far more requests than one person does in ten minutes, and the limiters are not what it tests:
   *  the counters per user in the local D1 are emptied, and the ones per IP see a new address. */
  const newWindow = async () => {
    trip++;
    await page.context().setExtraHTTPHeaders({ "CF-Connecting-IP": address() });
    sql("DELETE FROM rate_limits");
  };

  // --- The web sheet: a browser with no session, holding only a passkey ---

  let browser;
  let page;
  let leaving;
  const passkeyReady = await step("handoff setup: the account gets a passkey in the browser's virtual authenticator", async () => {
    const { chromium } = createRequire(join(repo, "web/e2e/package.json"))("@playwright/test");
    const { addVirtualAuthenticator } = await import(join(repo, "web/e2e/lib/webauthn.ts"));
    browser = await chromium.launch();
    const context = await browser.newContext({ viewport: { width: 390, height: 844 } });
    page = await context.newPage();
    await addVirtualAuthenticator(context, page);
    const debug = await context.newCDPSession(page);
    await debug.send("Page.enable");
    debug.on("Page.frameRequestedNavigation", ({ url }) => url.startsWith("zptah:") && leaving?.(url));
    page.on("request", (request) => addresses.push(request.url()));
    check((await owner.reauth()).status === 200, "re-auth failed");
    const { challengeId, options } = await api("POST", "/api/passkeys/options", {});
    await page.goto(`${origin}/authorize`);
    const response = await page.evaluate(async (options) => (await navigator.credentials.create({ publicKey: PublicKeyCredential.parseCreationOptionsFromJSON(options) })).toJSON(), options);
    await api("POST", "/api/passkeys/verify", { challengeId, response, name: "live test browser" });
  });
  if (!passkeyReady) return void (await browser?.close());

  /** Opens the page as ASWebAuthenticationSession does (nothing kept), presses one button and takes the callback. */
  async function sheet(url, button) {
    await page.context().clearCookies();
    await page.goto("about:blank");
    let timer;
    const callback = new Promise((resolve, reject) => {
      timer = setTimeout(async () => reject(new Error(`the page did not go back to the app: ${(await page.locator("body").innerText().catch(() => "")).slice(0, 300)}`)), 20_000);
      leaving = resolve;
    });
    callback.catch(() => {});
    try {
      addresses.push(url);
      await page.goto(url);
      const press = page.getByRole("button", { name: button });
      await press.waitFor().catch(async () => {
        throw new Error(`no "${button}" on the page: ${(await page.locator("body").innerText()).slice(0, 300)}`);
      });
      const shown = await page.locator("body").innerText();
      shownTexts.push(shown);
      check(page.url() === `${origin}/authorize`, "the fragment stayed in the address bar");
      await press.click();
      return { shown, callback: await callback };
    } finally {
      clearTimeout(timer);
    }
  }

  /** One trip over the page. `cancel` presses Cancel there. Returns what the exchange needs. */
  async function confirm(action, fields, { name, detail, cancel = false, start = "/api/app/actions/start" } = {}) {
    await newWindow();
    const verifier = random();
    const state = random();
    const challenge = createHash("sha256").update(verifier).digest("base64url");
    const body = action === "sign-in" ? { client: "zptah-ios", challenge } : { client: "zptah-ios", challenge, action, desktopId, deviceId: phoneDevice, ...fields };
    const { request } = await ok("POST", start, body);
    const extra = [["n", name], ["d", detail]].flatMap(([key, text]) => (text ? [`&${key}=${fragment(text)}`] : [])).join("");
    const { shown, callback } = await sheet(`${origin}/authorize#r=${request}&s=${state}${extra}`, cancel ? "Cancel" : "Continue with passkey");
    return { proof: { client: "zptah-ios", request, code: codeFrom(callback, state), verifier }, shown };
  }

  /** AppModel.ticket: a single-use ticket for exactly this action. */
  async function ticket(spec) {
    const { proof, shown } = await confirm(spec.action, spec.fields, spec);
    check(proof.code !== null, "the passkey step was cancelled");
    for (const words of [...PAGE_SAYS[spec.action], "Example Desktop", ...(spec.name ? [spec.name] : []), ...(spec.detail ? [spec.detail] : [])]) check(shown.includes(words), `the page does not say "${words}": ${shown.slice(0, 400)}`);
    const answer = await ok("POST", "/api/app/actions/exchange", proof);
    check(answer.action === spec.action && typeof answer.ticket === "string", `the exchange answered for ${answer.action}`);
    return answer.ticket;
  }

  const ticketCount = () => sql("SELECT (SELECT count(*) FROM mono_browser_tickets) + (SELECT count(*) FROM mono_reset_tickets) + (SELECT count(*) FROM device_approve_tickets) AS n")[0].n;

  // --- The app's link, with its own session ---

  let link;
  /** A command of its own, never the receipt of an earlier try. */
  const call = (method, params) => link.request(method, params, `handoff-${randomUUID()}`);
  const codeOf = async (promise) => {
    const error = await refused(promise);
    return { code: error.code ?? null, message: error.message };
  };

  // --- The desktop's own state ---

  const stores = () => readdirSync(data).filter((file) => /\.(db|sqlite3)$/.test(file)).map((file) => join(data, file));
  function read(table, statement) {
    return stores().flatMap((file) => {
      const db = new DatabaseSync(file);
      try {
        db.exec("PRAGMA busy_timeout = 5000");
        return db.prepare("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?").get(table) ? db.prepare(statement).all().map((row) => ({ ...row, file })) : [];
      } finally {
        db.close();
      }
    });
  }
  /** The vault as the computer holds it, opened with the computer's own key (monocode-core mono/vault.rs). */
  function vault() {
    return read("vault_entries", "SELECT id, name, origin, nonce, ciphertext FROM vault_entries").map((row) => {
      const sealed = Buffer.from(row.ciphertext);
      const open = createDecipheriv("aes-256-gcm", readFileSync(join(dirname(row.file), "credentials.key")), Buffer.from(row.nonce));
      open.setAAD(Buffer.from(`zptah-vault\0${row.id}`));
      open.setAuthTag(sealed.subarray(-16));
      return { id: row.id, name: row.name, origin: row.origin, value: Buffer.concat([open.update(sealed.subarray(0, -16)), open.final()]).toString("utf8") };
    });
  }
  const entry = (id) => vault().find((e) => e.id === id);
  function roster() {
    const settings = stores().flatMap((file) => {
      const db = new DatabaseSync(file);
      try {
        db.exec("PRAGMA busy_timeout = 5000");
        return db.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name LIKE '%setting%'").all().flatMap(({ name }) => db.prepare(`SELECT value FROM "${name}" WHERE key = 'mono-roster'`).all());
      } finally {
        db.close();
      }
    });
    check(settings.length === 1, `${settings.length} rosters on the desktop`);
    return JSON.parse(settings[0].value).monos;
  }
  const browserOf = (monoId) => {
    const set = roster().find((m) => m.id === monoId)?.browser ?? {};
    // The roster writes the levels in its own spelling, and a setting that names none is "act".
    const trust = { readOnly: "read-only", fullAuto: "full-auto" }[set.trust] ?? set.trust ?? "act";
    return { enabled: set.enabled ?? false, trust, blocked: set.blockedOrigins ?? [], allowed: set.allowedOrigins ?? [] };
  };
  const walk = (folder) => (existsSync(folder) ? readdirSync(folder, { withFileTypes: true }).flatMap((e) => (e.isDirectory() ? walk(join(folder, e.name)) : e.isFile() ? [join(folder, e.name)] : [])) : []);
  /** The agent's session files (in the run's HOME, or a home of an account) that hold `marker`. */
  const sessionFiles = (marker) => [...walk(join(environment.HOME, ".claude/projects")), ...walk(join(data, "provider-accounts"))].filter((file) => file.endsWith(".jsonl") && readFileSync(file, "utf8").includes(marker));
  const turns = async (monoId) => (await call("conversation.read", { conversationId: `mono:${monoId}` })).turns;
  const textOfTurns = async (monoId) => (await turns(monoId)).flatMap((t) => t.items.map((i) => i.text ?? "")).join("\n");
  const grant = (deviceId) => sql(`SELECT state, permission FROM device_grants WHERE device_id = '${deviceId}' AND desktop_id = '${desktopId}'`)[0];

  /** A new chat talks to the app's default provider (Codex); the model sheet moves it to the fake Claude. */
  const pickClaude = (monoId) =>
    until("the model of the Mono's chat", () => call("session.configure", { conversationId: `mono:${monoId}`, harness: ctx.claude.harness, model: ctx.claude.model }).then(() => true, () => false), 20_000, 500);
  async function say(monoId, marker) {
    await pickClaude(monoId);
    await call("conversation.send", { conversationId: `mono:${monoId}`, text: marker });
    await until(`the reply to ${marker}`, async () => {
      const chat = await call("conversation.read", { conversationId: `mono:${monoId}` });
      // A Mono's message goes to the agent with the desktop's own notes after it, so the echo is not of the marker.
      return !chat.busy && chat.turns.some((t) => t.items.some((i) => i.text?.includes(marker)) && t.items.some((i) => i.text?.startsWith("Echo:")));
    }, 40_000);
  }
  async function newMono(name) {
    const { monoId } = await call("mono.create", {});
    await call("mono.update", { monoId, name });
    await say(monoId, `marker ${name} first`);
    return { id: monoId, name };
  }
  /** A device that asks this computer for access and waits there. */
  async function waiting(name) {
    await register(name);
    const device = await connect(`new-${name}`, name);
    await device.reaches("pending");
    await until(`${name} waiting on the server`, () => grant(devices[name].deviceId)?.state === "pending");
    return { id: devices[name].deviceId, fingerprint: devices[name].fingerprint, link: device };
  }

  try {
    // --- Sign in ---

    const signedIn = await step("A01 sign in: the app gets its own session over /authorize, never a fresh one", async () => {
      const offered = await ok("GET", "/api/auth/app");
      check(offered.enabled === true && offered.features.length === 6, JSON.stringify(offered));
      const { proof, shown } = await confirm("sign-in", {}, { start: "/api/auth/app/start" });
      check(shown.includes("Sign in on this iPhone?"), shown.slice(0, 200));
      await ok("POST", "/api/auth/app/exchange", proof);
      check(cookie !== null && cookie !== owner.sessionCookie().value, "no session of its own");
      check((await app("GET", "/api/me")).status === 200, "the session does not work");
      const fresh = await app("POST", "/api/passkeys/options", {});
      check(fresh.status === 403, `a passkey-only route answered ${fresh.status}`);
      link = await connect("handoff-app", "phone", { cookie, skipGrant: true });
      await link.confirmed("control", 45_000);
      const capabilities = link.states.at(-1)?.capabilities ?? [];
      check(capabilities.includes("monoReset") && capabilities.includes("monoBrowserSetup"), `capabilities: ${JSON.stringify(link.states.at(-1)).slice(0, 600)}`);
      ctx.capabilities = capabilities;
    });
    if (!signedIn) return;

    // --- What the cases work on ---

    let shop;
    let spare;
    let target;
    let bystander;
    let surfer;
    let newcomer;
    const [site, otherSite, blocked, first, second] = ["https://shop.example", "https://other.example", "https://blocked.example", "https://first.example", "https://second.example"];
    const fixed = await step("handoff setup: two vault entries, three Monos with a chat, a device that waits", async () => {
      const add = async (name) => (await call("vault.add", { name, value: value("start"), origin: site })).added.id;
      shop = await add("Handoff shop");
      spare = await add("Handoff spare");
      target = await newMono("ResetTarget");
      bystander = await newMono("Bystander");
      surfer = await newMono("Surfer");
      // These only take something away, so they need no passkey: the start of the trust, unblock and allow cases.
      await call("mono.browserUpdate", { monoId: surfer.id, trust: "read-only" });
      await call("mono.browserUpdate", { monoId: surfer.id, addBlocked: [blocked] });
      await call("mono.browserUpdate", { monoId: surfer.id, addAllowed: [first] });
      newcomer = await waiting("newcomer");
    });
    if (!fixed) return;

    // --- The actions: what the page is asked, and what the app then sends the computer ---

    const entryAt = (id) => ({ fields: { entryId: id }, name: entry(id)?.name ?? "Handoff shop" });
    const monoAt = (mono) => ({ fields: { monoId: mono.id }, name: mono.name });
    const browserRaise = (action, params, detail) => ({ action, ...monoAt(surfer), detail, send: (t) => call("mono.browserUpdate", { monoId: surfer.id, ...params, ticket: t }) });
    const specs = () => ({
      "vault-value": { action: "vault-value", ...entryAt(shop), send: (t) => call("vault.update", { name: shop, value: value("other"), ticket: t }) },
      "vault-site": { action: "vault-site", ...entryAt(shop), detail: otherSite, send: (t) => call("vault.update", { name: shop, origin: otherSite, ticket: t }) },
      "vault-value-site": { action: "vault-value-site", ...entryAt(shop), detail: otherSite, send: (t) => call("vault.update", { name: shop, value: value("other"), origin: otherSite, ticket: t }) },
      "vault-reveal": { action: "vault-reveal", ...entryAt(shop), send: (t) => call("vault.reveal", { name: shop, ticket: t }) },
      "vault-remove": { action: "vault-remove", ...entryAt(shop), send: (t) => call("vault.remove", { name: shop, ticket: t }) },
      "mono-reset": { action: "mono-reset", ...monoAt(target), send: (t) => call("mono.reset", { monoId: target.id, deleteFiles: false, ticket: t }) },
      "mono-reset-files": { action: "mono-reset-files", ...monoAt(target), send: (t) => call("mono.reset", { monoId: target.id, deleteFiles: true, ticket: t }) },
      "mono-browser-on": browserRaise("mono-browser-on", { enabled: true }, "Read only"),
      "mono-browser-act": browserRaise("mono-browser-act", { trust: "act" }),
      "mono-browser-full-auto": browserRaise("mono-browser-full-auto", { trust: "full-auto", confirmFullAuto: true }),
      "mono-browser-unblock": browserRaise("mono-browser-unblock", { removeBlocked: [blocked] }, blocked),
      "mono-browser-allow": browserRaise("mono-browser-allow", { addAllowed: [second] }, second),
      "mono-browser-any-site": browserRaise("mono-browser-any-site", { removeAllowed: [first] }),
      "device-confirm": { action: "device-confirm", fields: { targetDeviceId: newcomer.id }, send: (t) => call("device.confirm", { deviceId: newcomer.id, ticket: t }) },
    });
    /** Everything an action here could change, as the desktop (and the server, for the grant) has it. */
    const state = async () =>
      JSON.stringify({
        vault: vault().map(({ file, ...e }) => e).sort((a, b) => a.id.localeCompare(b.id)),
        monos: roster().map((m) => m.id).sort(),
        browser: browserOf(surfer.id),
        chats: await Promise.all([target, bystander, surfer].map(async (m) => (await turns(m.id)).map((t) => t.id))),
        files: [target, bystander, surfer].map((m) => sessionFiles(`marker ${m.name}`).sort()),
        grant: grant(newcomer.id),
      });
    const unchanged = async (before, what) => {
      const now = await state();
      check(now === before, `${what} changed something: ${now} was ${before}`);
    };

    // --- Case 7: cancel, another action's ticket, an expired ticket ---

    await step("7 cancel on the page: the app gets 'cancelled', no ticket is made and nothing changes, for every action", async () => {
      const before = await state();
      const tickets = ticketCount();
      for (const spec of Object.values(specs())) {
        const { proof } = await confirm(spec.action, spec.fields, { ...spec, cancel: true });
        check(proof.code === null, `${spec.action}: Cancel gave a code`);
        const forced = await app("POST", "/api/app/actions/exchange", { ...proof, code: random() });
        check(forced.status === 404, `${spec.action}: an exchange after Cancel answered ${forced.status}`);
      }
      check(ticketCount() === tickets, "a ticket was made");
      await unchanged(before, "a cancelled step");
      return `${Object.keys(specs()).length} actions`;
    });

    await step("7 a ticket for another action, another Mono or another decision is refused for every action", async () => {
      const before = await state();
      // Each is a good ticket, only not for what it is tried on.
      const foreign = async () => ({
        vault: await ticket(specs()["vault-reveal"]),
        browser: await ticket(specs()["mono-browser-act"]),
        otherBrowser: await ticket({ action: "mono-browser-act", ...monoAt(bystander) }),
        reset: await ticket(specs()["mono-reset"]),
        otherReset: await ticket({ action: "mono-reset", ...monoAt(bystander) }),
        remove: await ticket({ action: "mono-delete", ...monoAt(target) }),
        deny: (await ok("POST", `/api/desktops/${desktopId}/grants/${phoneDevice}/approve-ticket`, { targetDeviceId: newcomer.id, decision: "deny" })).ticket,
      });
      const tries = (own) => {
        if (own.startsWith("vault-")) return ["browser", "reset"];
        if (own.startsWith("mono-reset")) return ["remove", "browser", "otherReset", "vault"];
        if (own.startsWith("mono-browser")) return ["reset", "vault", "otherBrowser"];
        return ["deny", "reset", "browser"];
      };
      // A ticket lives a minute, so each group of actions gets new ones.
      let count = 0;
      const groups = [["vault-"], ["mono-reset"], ["mono-browser"], ["device-confirm"]];
      for (const [group] of groups) {
        const tickets = await foreign();
        for (const [action, spec] of Object.entries(specs())) {
          if (!action.startsWith(group)) continue;
          for (const kind of tries(action)) {
            const error = await codeOf(spec.send(tickets[kind]));
            check(error.code === "fresh_required", `${action} with a ${kind} ticket: ${error.code} ${error.message}`);
            count++;
          }
        }
        // They were still good when they were refused: unused and not expired.
        const live = (table) => sql(`SELECT count(*) AS n FROM ${table} WHERE used_at IS NULL AND expires_at > ${Math.floor(Date.now() / 1000)}`)[0].n;
        check(live("mono_browser_tickets") >= 3 && live("mono_reset_tickets") >= 3 && live("device_approve_tickets") >= 1, "the foreign tickets had expired, so their refusal says nothing");
      }
      await unchanged(before, "a foreign ticket");
      return `${count} tries`;
    });

    await step(`7 an expired ticket is refused for every action (waits out its ${TICKET_SECONDS} s)`, async () => {
      const before = await state();
      const old = [];
      for (const [action, spec] of Object.entries(specs())) old.push([action, spec, await ticket(spec)]);
      await sleep((TICKET_SECONDS + 2) * 1000);
      for (const [action, spec, expired] of old) {
        const error = await codeOf(spec.send(expired));
        check(error.code === "fresh_required", `${action}: ${error.code} ${error.message}`);
      }
      await unchanged(before, "an expired ticket");
      return `${old.length} actions`;
    });

    // --- V10, V09, V11 ---

    /** Spends a ticket the way the app does, then tries the same ticket once more. */
    async function once(spec, verify, replay = spec.send) {
      const good = await ticket(spec);
      const reply = await spec.send(good);
      await verify(reply);
      const before = await state();
      const error = await codeOf(replay(good));
      check(error.code === "fresh_required", `the used ticket: ${error.code} ${error.message}`);
      await unchanged(before, "a used ticket");
    }

    await step("V10 change a value, a site, and both: the desktop holds exactly the new ones; a used ticket does nothing", async () => {
      const newValue = value("changed");
      await once(
        { action: "vault-value", ...entryAt(shop), send: (t) => call("vault.update", { name: shop, value: newValue, ticket: t }) },
        () => check(entry(shop).value === newValue && entry(shop).origin === site, "the desktop does not hold the new value"),
        (t) => call("vault.update", { name: shop, value: value("replayed"), ticket: t }),
      );
      await once(
        specs()["vault-site"],
        () => check(entry(shop).origin === otherSite && entry(shop).value === newValue, `site ${entry(shop).origin}`),
        (t) => call("vault.update", { name: shop, origin: site, ticket: t }),
      );
      const both = value("both");
      const third = "https://third.example";
      await once(
        { action: "vault-value-site", ...entryAt(shop), detail: third, send: (t) => call("vault.update", { name: shop, value: both, origin: third, ticket: t }) },
        () => check(entry(shop).value === both && entry(shop).origin === third, "not both changed"),
        (t) => call("vault.update", { name: shop, value: value("replayed"), origin: site, ticket: t }),
      );
      const listed = (await call("vault.list", {})).entries.find((e) => e.id === shop);
      check(listed.origin === third && !JSON.stringify(listed).includes(both), JSON.stringify(listed));
      check(entry(spare).origin === site, "the other entry changed");
    });

    let secret;
    await step("V09 reveal returns exactly the value; a used ticket returns nothing", async () => {
      secret = value("reveal");
      await call("vault.update", { name: shop, value: secret, ticket: await ticket(specs()["vault-value"]) });
      await once(specs()["vault-reveal"], (reply) => check(reply.value === secret, "another value came back"));
    });

    await step("V11 delete: the entry is gone, the other one stays, and doing it again does no harm", async () => {
      await once(specs()["vault-remove"], () => check(!entry(shop) && entry(spare), JSON.stringify(vault().map((e) => e.name))), (t) => call("vault.remove", { name: spare, ticket: t }));
      // The same tap again: a new passkey step, and the computer says there is no such entry.
      const again = await codeOf(call("vault.remove", { name: shop, ticket: await ticket({ action: "vault-remove", fields: { entryId: shop }, name: "Handoff shop" }) }));
      check(again.code === "not_found", `${again.code} ${again.message}`);
      check(entry(spare) && !(await call("vault.list", {})).entries.some((e) => e.id === shop), "the list is wrong");
      return `again: ${again.code} ${again.message}`;
    });

    // --- M24 ---

    await step("M24 reset, keeping the session files: the chat is new, the files stay, other Monos are untouched", async () => {
      const others = async () => JSON.stringify([await textOfTurns(bystander.id), await textOfTurns(surfer.id), sessionFiles("marker Bystander"), sessionFiles("marker Surfer")]);
      const before = await others();
      const files = sessionFiles("marker ResetTarget first");
      check(files.length === 1, `${files.length} session files of the Mono`);
      const good = await ticket(specs()["mono-reset"]);
      await specs()["mono-reset"].send(good);
      await until("a new chat", async () => !(await textOfTurns(target.id)).includes("marker ResetTarget first"));
      await sleep(2000); // the desktop deletes files after it answers
      check(existsSync(files[0]), "the session file was deleted");
      check((await others()) === before, "another Mono changed");
      await say(target.id, "marker ResetTarget second");
      const error = await codeOf(specs()["mono-reset"].send(good));
      check(error.code === "fresh_required", `the used ticket: ${error.code} ${error.message}`);
      check((await textOfTurns(target.id)).includes("marker ResetTarget second"), "a used ticket reset the chat");
    });

    await step("M24 reset, deleting the session files: they are gone, other Monos' files and chats stay", async () => {
      const others = async () => JSON.stringify([await textOfTurns(bystander.id), await textOfTurns(surfer.id), sessionFiles("marker Bystander"), sessionFiles("marker Surfer")]);
      const before = await others();
      const kept = sessionFiles("marker ResetTarget first");
      const current = sessionFiles("marker ResetTarget second");
      check(current.length === 1 && kept.length === 1 && current[0] !== kept[0], `current ${current}, kept ${kept}`);
      const good = await ticket(specs()["mono-reset-files"]);
      await specs()["mono-reset-files"].send(good);
      await until("the session file gone", () => !existsSync(current[0]));
      check(!(await textOfTurns(target.id)).includes("marker ResetTarget second"), "the chat was not reset");
      check((await others()) === before, "another Mono changed");
      await say(target.id, "marker ResetTarget third");
      const third = sessionFiles("marker ResetTarget third");
      const error = await codeOf(specs()["mono-reset-files"].send(good));
      check(error.code === "fresh_required", `the used ticket: ${error.code} ${error.message}`);
      await sleep(2000);
      check(third.length === 1 && existsSync(third[0]) && (await textOfTurns(target.id)).includes("marker ResetTarget third"), "a used ticket reset the chat");
      // The file of the conversation reset with "keep" belongs to no chat any more, so a later reset does not reach it.
      return `the file kept by the earlier reset is ${existsSync(kept[0]) ? "still there" : "gone"}`;
    });

    // --- M30 ---

    await step("M30 raise a Mono's browser: on, act, full auto, unblock, one more site, any site; lowering needs no passkey", async () => {
      const now = () => browserOf(surfer.id);
      const update = (params) => call("mono.browserUpdate", { monoId: surfer.id, ...params });
      const raises = [
        ["mono-browser-on", () => now().enabled, { enabled: false }],
        ["mono-browser-act", () => now().trust === "act", { trust: "read-only" }],
        ["mono-browser-full-auto", () => now().trust === "full-auto", { trust: "read-only" }],
        ["mono-browser-unblock", () => now().blocked.length === 0, { addBlocked: [blocked] }],
        ["mono-browser-allow", () => now().allowed.includes(second), { removeAllowed: [second] }],
        ["mono-browser-any-site", () => now().allowed.length === 0, { addAllowed: [first] }],
      ];
      for (const [action, raised, lower] of raises) {
        const spec = specs()[action];
        check(!raised(), `${action}: already so`);
        const without = await codeOf(spec.send(undefined));
        check(without.code === "fresh_required", `${action} without a ticket: ${without.code}`);
        const good = await ticket(spec);
        await spec.send(good);
        await until(`${action} on the desktop`, raised);
        const reply = await call("mono.browserSettings", { monoId: surfer.id });
        check(reply.setting.enabled === now().enabled && reply.setting.trust === now().trust, "the phone reads something else");
        await update(lower);
        await until(`${action} lowered again`, () => !raised());
        const error = await codeOf(spec.send(good));
        check(error.code === "fresh_required" && !raised(), `${action}, the used ticket: ${error.code} ${error.message}`);
        // As the user would leave it for the next step: raised, with a new passkey.
        if (action === "mono-browser-on") await spec.send(await ticket(spec));
      }
      check(browserOf(bystander.id).enabled === false, "another Mono's browser changed");
      return `${raises.length} raises; a browser profile cannot be chosen here (no Ardia)`;
    });

    // --- Confirm a new device ---

    await step("P26 and A11 confirm a new device: it gets Read; the used ticket confirms nothing more", async () => {
      const spec = specs()["device-confirm"];
      const { proof, shown } = await confirm(spec.action, spec.fields, spec);
      const shownKey = newcomer.fingerprint.replace(/[\s:-]/g, "").toLowerCase().slice(0, 32);
      check(shown.includes("Confirm a new device?") && shown.replace(/\s/g, "").includes(shownKey), `the page does not show the new device's key: ${shown.slice(0, 500)}`);
      const good = (await ok("POST", "/api/app/actions/exchange", proof)).ticket;
      await spec.send(good);
      await newcomer.link.confirmed("read", 45_000);
      await until("confirmed on the server", () => grant(newcomer.id)?.state === "confirmed" && grant(newcomer.id).permission === "read");
      const write = await codeOf(newcomer.link.request("conversation.send", { conversationId: `mono:${bystander.id}`, text: "no" }));
      check(write.code === "read_only", `the new device can write: ${write.code}`);
      const next = await waiting("newcomer2");
      const error = await codeOf(call("device.confirm", { deviceId: next.id, ticket: good }));
      check(error.code === "fresh_required", `the used ticket: ${error.code} ${error.message}`);
      const same = await codeOf(spec.send(good));
      check(grant(next.id).state === "pending" && next.link.status.status === "pending", "the second device was confirmed");
      return `again for the confirmed one: ${same.code} ${same.message}`;
    });

    // --- mono.delete ---

    await step("8 mono.delete on this desktop (without #352): not offered, and refused with a good ticket or without", async () => {
      check(!ctx.capabilities.includes("monoDelete"), "this desktop offers monoDelete");
      // The server does not know what a computer takes: it gives the ticket. The app does not ask (offersDelete).
      const good = await ticket({ action: "mono-delete", ...monoAt(target) });
      const before = await state();
      const withTicket = await codeOf(call("mono.delete", { monoId: target.id, ticket: good }));
      const without = await codeOf(call("mono.delete", { monoId: target.id }));
      const asReset = await codeOf(call("mono.reset", { monoId: target.id, ticket: good }));
      check(asReset.code === "fresh_required", `as a reset: ${asReset.code}`);
      await unchanged(before, "mono.delete");
      check(roster().some((m) => m.id === target.id) && (await call("workspace.list", {})).monos.some((m) => m.id === target.id), "the Mono is gone");
      return `${withTicket.code} ${withTicket.message}; without a ticket: ${without.code}`;
    });

    // --- The documented limits: what a changed copy of the app could do with a good ticket (app-handoff.md) ---

    await step("limit (needs a desktop change): a ticket is not bound to the step, so a reveal ticket also deletes an entry", async () => {
      const good = await ticket({ action: "vault-reveal", fields: { entryId: spare }, name: "Handoff spare" });
      await call("vault.remove", { name: spare, ticket: good });
      check(!entry(spare), "refused: the desktop now binds the step, update this case and app-handoff.md");
      return "the entry was deleted";
    });
    await step("limit (needs a desktop change): a 'keep the files' reset ticket also deletes the session files", async () => {
      const current = sessionFiles("marker ResetTarget third");
      const good = await ticket(specs()["mono-reset"]);
      await call("mono.reset", { monoId: target.id, deleteFiles: true, ticket: good });
      await until("refused: the desktop now binds the files, update this case and app-handoff.md", () => !existsSync(current[0]));
      return "the file was deleted";
    });
    await step("limit (needs a desktop change): a ticket for one browser raise also gives Full auto", async () => {
      await call("mono.browserUpdate", { monoId: surfer.id, trust: "read-only" });
      const good = await ticket(specs()["mono-browser-act"]);
      await call("mono.browserUpdate", { monoId: surfer.id, trust: "full-auto", confirmFullAuto: true, ticket: good });
      await until("refused: the desktop now binds the change, update this case and app-handoff.md", () => browserOf(surfer.id).trust === "full-auto");
      await call("mono.browserUpdate", { monoId: surfer.id, trust: "read-only" });
      return "Full auto was set";
    });

    // --- V09: where the values are not ---

    await step("V09 no vault value in a Worker log, D1, the relay's storage, an address, the page or a desktop log", async () => {
      const stateDir = join(tmp, readdirSync(tmp).find((name) => name.startsWith("monoptah-e2e-")));
      const files = (list) => list.map((file) => [file, readFileSync(file)]);
      const places = {
        "Worker log": files([logs.worker, ...walk(join(stateDir, "wrangler-logs"))]),
        "D1 and relay storage": files(walk(join(stateDir, "state"))),
        "addresses": [["addresses", Buffer.from(addresses.join("\n"))]],
        "page": [["page", Buffer.from(shownTexts.join("\n"))]],
        "desktop log": files([logs.desktop, ...[...walk(data), ...walk(environment.HOME)].filter((file) => /\.log$|\/logs\//.test(file))]),
        "desktop data and agent files": files([...walk(data), ...walk(environment.HOME)].filter((file) => statSync(file).size < 100 * 1024 * 1024)),
      };
      const has = (place, text) => places[place].some(([, bytes]) => bytes.includes(text));
      // The search finds what is there.
      check(has("Worker log", "/api/app/actions/start"), "the Worker log does not hold the requests");
      check(has("D1 and relay storage", "live test browser"), "D1 does not hold the passkey's name");
      check(has("addresses", "/authorize#r="), "no page address was recorded");
      check(has("desktop data and agent files", "Bare site"), "the desktop's data does not hold an entry's name");
      check(places["desktop log"].some(([, bytes]) => bytes.length > 0), "the desktop wrote no log, so there is nothing to search");
      const found = [];
      for (const made of madeUp) {
        for (const form of [made, Buffer.from(made).toString("base64").replace(/=+$/, ""), Buffer.from(made).toString("base64url"), Buffer.from(made).toString("hex"), encodeURIComponent(made)]) {
          for (const [place, list] of Object.entries(places)) for (const [file, bytes] of list) if (bytes.includes(form)) found.push(`${place}: ${file.replace(tmp, "")}`);
        }
      }
      check(found.length === 0, `a value is in ${[...new Set(found)].join(", ")}`);
      const sizes = Object.entries(places).map(([place, list]) => `${place} ${list.length} files ${Math.round(list.reduce((sum, [, bytes]) => sum + bytes.length, 0) / 1024)} KiB`);
      return `${madeUp.length} values, none found; searched: ${sizes.join(", ")}`;
    });
  } finally {
    await browser.close();
  }
}
