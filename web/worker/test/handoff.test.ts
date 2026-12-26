// The app handoff (docs/app-handoff.md) through the real routes with the virtual authenticator: every rule about who gets
// a session or a ticket, and everything that must not give one.
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import { API_ROUTES, AppHandoffAction, AppHandoffFeature } from "@monoptah/protocol";
import { randomToken, sha256Hex } from "../src/lib/crypto.ts";
import { DELETE_APPROVED_SIGN_INS_SQL, deleteBranchSignInsSql } from "../src/modules/handoff/gate.ts";
import { cleanup, CLEANUP_QUERIES } from "../src/modules/handoff/cleanup.ts";
import {
  ACTION_TARGET_SQL,
  APPROVE_HANDOFF_SQL,
  DELETE_EXPIRED_HANDOFFS_SQL,
  DESCRIBE_HANDOFF_SQL,
  MINT_MONO_TICKET_SQL,
  MINT_RESET_TICKET_SQL,
  MINT_SELECTION_TICKET_SQL,
  OPEN_HANDOFF_SQL,
  s256,
  SET_HANDOFF_CHALLENGE_SQL,
  SIGN_IN_USER_SQL,
  SIGN_IN_VALID_SQL,
  TAKE_HANDOFF_CHALLENGE_SQL,
  USE_ACTION_CODE_SQL,
  USE_SIGN_IN_CODE_SQL,
} from "../src/modules/handoff/handlers.ts";
import { LIMITS } from "../src/modules/ratelimit/index.ts";
import { BROWSER_HEADERS, call, callWithEnv } from "./helpers.ts";
import { fakeRoom, json, pairDesktop, registerDevice, reportState, requestGrant, tokenCall, withEnv } from "./relay/support/api-support.ts";
import { authedCall, createTestInvite, createTestUser, freshIp, loginAs, postJson, registerUser, setCookies, type RegisteredUser } from "./support/accounts.ts";
import type { VirtualAuthenticator } from "./support/authenticator.ts";

const CLIENT = "zptah-ios";
const good = { origin: env.RP_ORIGIN, rpId: env.RP_ID };
const room = withEnv({ ROOM: fakeRoom().namespace });
const code = async (res: Response) => ((await res.json()) as { code: string }).code;
const now = () => Math.floor(Date.now() / 1000);
const cookieOf = (res: Response) => setCookies(res)[0]?.split(";")[0] ?? "";
const newUser = async () => registerUser((await createTestInvite(env)).code);

interface Pending {
  request: string;
  verifier: string;
}

async function startSignIn(): Promise<Pending> {
  const verifier = randomToken(32);
  const res = await postJson("/api/auth/app/start", { client: CLIENT, challenge: await s256(verifier) });
  expect(res.status).toBe(200);
  return { request: ((await res.json()) as { request: string }).request, verifier };
}

const describeIt = (request: string) => postJson("/api/auth/app/describe", { request });

/** The page: options, the passkey, approve. */
async function approveWith(key: VirtualAuthenticator, request: string, ceremony: Partial<Parameters<VirtualAuthenticator["get"]>[1]> = {}): Promise<Response> {
  const res = await postJson("/api/auth/app/options", { request });
  if (res.status !== 200) return res;
  const { options } = (await res.json()) as { options: Parameters<VirtualAuthenticator["get"]>[0] };
  return postJson("/api/auth/app/approve", { request, response: await key.get(options, { ...good, ...ceremony }) });
}

async function approved(key: VirtualAuthenticator, pending: Pending): Promise<Pending & { code: string }> {
  const res = await approveWith(key, pending.request);
  expect(res.status).toBe(200);
  expect(setCookies(res)).toEqual([]);
  return { ...pending, code: ((await res.json()) as { code: string }).code };
}

type Ready = Pending & { code: string };
const exchangeBody = (r: Ready, over: Record<string, string> = {}) => ({ client: CLIENT, request: r.request, code: r.code, verifier: r.verifier, ...over });
const exchange = (r: Ready, over: Record<string, string> = {}, cookie?: string) => postJson("/api/auth/app/exchange", exchangeBody(r, over), { cookie, testEnv: room });
const sessionsOf = async (userId: string) => (await env.DB.prepare("SELECT * FROM sessions WHERE user_id = ?").bind(userId).all<Record<string, unknown>>()).results;
const signIn = async (user: RegisteredUser) => cookieOf(await exchange(await approved(user.key, await startSignIn())));

/** The exchange fails, gives no cookie and leaves the number of sessions as it was. */
async function refused(user: RegisteredUser, attempt: Promise<Response>, status = 404): Promise<void> {
  const before = (await sessionsOf(user.userId)).length;
  const res = await attempt;
  expect(res.status).toBe(status);
  expect(setCookies(res)).toEqual([]);
  expect((await sessionsOf(user.userId)).length).toBe(before);
}

/** A signed-in phone with a Control grant on a paired computer. */
async function phone(permission: "read" | "control" | null = "control") {
  const user = await newUser();
  const web = { user: { id: user.userId, handle: user.handle }, session: await loginAs(user.userId, { fresh: true }) };
  const desktop = await pairDesktop(web, { testEnv: room });
  const app = { cookie: await signIn(user) };
  const account = { user: web.user, session: { ...web.session, ...app } };
  const device = await registerDevice(account, "My iPhone", room);
  await requestGrant(account, desktop.desktopId, device.deviceId, room);
  if (permission) await reportState(desktop.token, device.deviceId, { state: "confirmed", permission }, room);
  return { user, web, desktop, app, device };
}
type Phone = Awaited<ReturnType<typeof phone>>;

const appCall = (p: Pick<Phone, "app">, path: string, body: unknown) => authedCall(p.app, path, json(body), room);
async function startAction(p: Phone, over: Record<string, unknown> = {}): Promise<{ res: Response; verifier: string }> {
  const verifier = randomToken(32);
  const body = { client: CLIENT, challenge: await s256(verifier), action: "selection-widen", desktopId: p.desktop.desktopId, deviceId: p.device.deviceId, ...over };
  return { res: await appCall(p, "/api/app/actions/start", body), verifier };
}
const MONO = { action: "mono-full-access", monoId: "mono-1" };
async function readyAction(p: Phone, over: Record<string, unknown> = {}): Promise<Ready> {
  const { res, verifier } = await startAction(p, over);
  expect(res.status).toBe(200);
  return approved(p.user.key, { request: ((await res.json()) as { request: string }).request, verifier });
}
const collect = (p: Pick<Phone, "app">, r: Ready, over: Record<string, string> = {}) => appCall(p, "/api/app/actions/exchange", exchangeBody(r, over));
const TICKET_TABLES = ["selection_tickets", "mono_browser_tickets", "mono_reset_tickets", "device_approve_tickets", "terminal_tickets"];
const ticketCount = async (userId: string) =>
  (await env.DB.prepare(`SELECT ${TICKET_TABLES.map((table) => `(SELECT count(*) FROM ${table} WHERE user_id = ?1)`).join(" + ")} AS n`).bind(userId).first<{ n: number }>())?.n;
const spend = (p: Phone, kind: "selection-ticket" | "mono-browser-ticket" | "mono-reset-ticket" | "approve-ticket", body: unknown, deviceId = p.device.deviceId, token = p.desktop.token) =>
  tokenCall(`/api/desktop/grants/${deviceId}/${kind}`, token, json(body), room);

async function noTicket(p: Phone, attempt: Promise<Response>, status = 404): Promise<void> {
  expect((await attempt).status).toBe(status);
  expect(await ticketCount(p.user.userId)).toBe(0);
}

describe("while APP_HANDOFF is off", () => {
  const ROUTES = API_ROUTES.filter((route) => route.module === "handoff");

  it.each([undefined, "", "off", "ON", "true"])("%s: every route answers like an unknown path and touches no database", async (value) => {
    const off = withEnv({ APP_HANDOFF: value, DB: undefined });
    const unknown = await callWithEnv(off, "/api/nope", { method: "POST", headers: BROWSER_HEADERS, body: "{}" });
    const expected = await unknown.text();
    expect(ROUTES.length).toBe(8);
    for (const route of ROUTES) {
      // No Origin, no CSRF header, no JSON, too large: none of those checks may answer first.
      for (const init of [{ method: route.method }, { method: "POST", body: "x".repeat(40_000) }, { method: "PUT" }]) {
        const res = await callWithEnv(off, route.path, init);
        expect(res.status, route.path).toBe(404);
        expect(await res.text()).toBe(expected);
      }
    }
  });

  it("a request started before it was turned off gives nothing", async () => {
    const user = await newUser();
    const ready = await approved(user.key, await startSignIn());
    await refused(user, postJson("/api/auth/app/exchange", exchangeBody(ready), { testEnv: withEnv({ APP_HANDOFF: "off" }) }));
  });

  it("revoking a session, recovery and blocking work without the table", async () => {
    const user = await newUser();
    const session = { cookie: user.cookie };
    const db = new Proxy(env.DB, {
      get: (target, key) => {
        const value: unknown = Reflect.get(target, key, target);
        if (key === "prepare") return (sql: string) => { if (sql.includes("app_handoffs")) throw new Error("no such table"); return target.prepare(sql); };
        return typeof value === "function" ? value.bind(target) : value;
      },
    });
    const list = (await (await authedCall(session, "/api/sessions")).json()) as { sessions: { id: string }[] };
    const old = withEnv({ APP_HANDOFF: "off", DB: db }, room);
    expect((await authedCall(session, `/api/sessions/${list.sessions[0]?.id}`, { method: "DELETE" }, old)).status).toBe(200);
    expect((await postJson("/api/auth/recover", { handle: user.handle, code: user.recoveryCodes[0] }, { testEnv: old })).status).toBe(200);
    const admin = await loginAs((await createTestUser(env, { role: "admin" })).id, { fresh: true });
    expect((await authedCall(admin, `/api/admin/users/${user.userId}/block`, json({ cascade: true, reason: "test" }), old)).status).toBe(200);
  });

  it("leaves other paths alone", async () => {
    expect((await callWithEnv(withEnv({ APP_HANDOFF: "off" }), "/api/health")).status).toBe(200);
  });
});

describe("sign-in", () => {
  it("gives the app its own session, listed as the iPhone app and never fresh", async () => {
    const user = await newUser();
    const pending = await startSignIn();
    expect(await (await describeIt(pending.request)).json()).toMatchObject({ client: CLIENT, action: "sign-in", desktopName: null, deviceName: null, deviceFingerprint: null, monoId: null });
    const ready = await approved(user.key, pending);
    const res = await postJson("/api/auth/app/exchange", exchangeBody(ready));
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ user: expect.objectContaining({ id: user.userId, handle: user.handle }) as unknown });
    expect(setCookies(res)[0]).toMatch(/^__Host-mc_session=.*HttpOnly.*Secure.*SameSite=Strict/);
    const app = { cookie: cookieOf(res) };

    const row = (await sessionsOf(user.userId)).find((s) => s.user_agent === "zptah iPhone app");
    expect(row).toMatchObject({ reauth_at: null, recovery_only: 0, amr: "passkey" });
    const list = (await (await authedCall(app, "/api/sessions")).json()) as { sessions: { id: string; userAgent: string; current: boolean }[] };
    const mine = list.sessions.find((s) => s.current);
    expect(mine?.userAgent).toBe("zptah iPhone app");

    // Fresh routes refuse it, as they refuse any session without a recent passkey check.
    for (const [path, method] of [["/api/recovery-codes/regenerate", "POST"], ["/api/devices/x", "DELETE"], ["/api/desktops/x/grants/y/selection-ticket", "POST"], ["/api/desktops/x/grants/y/terminal-ticket", "POST"]] as const) {
      const fresh = await authedCall(app, path, { method, body: "{}" });
      expect([fresh.status, await code(fresh)], path).toEqual([403, "fresh_required"]);
    }

    // Another session can revoke it.
    expect((await authedCall({ cookie: user.cookie }, `/api/sessions/${mine?.id}`, { method: "DELETE" }, room)).status).toBe(200);
    expect((await authedCall(app, "/api/me")).status).toBe(401);

    const audit = await env.DB.prepare("SELECT meta FROM audit_log WHERE actor_user_id = ? AND action = 'account.login'").bind(user.userId).first<{ meta: string }>();
    expect(JSON.parse(audit?.meta ?? "{}")).toMatchObject({ client: CLIENT });
  });

  it("stores no secret in the clear", async () => {
    const user = await newUser();
    const ready = await approved(user.key, await startSignIn());
    const rows = JSON.stringify((await env.DB.prepare("SELECT * FROM app_handoffs").all()).results);
    for (const secret of [ready.request, ready.code, ready.verifier]) expect(rows).not.toContain(secret);
    expect(rows).toContain(await sha256Hex(ready.code));
    await exchange(ready);
    const audit = JSON.stringify((await env.DB.prepare("SELECT * FROM audit_log").all()).results);
    for (const secret of [ready.request, ready.code, ready.verifier]) expect(audit).not.toContain(secret);
  });

  it("a code works once, also when two calls race", async () => {
    const user = await newUser();
    const ready = await approved(user.key, await startSignIn());
    const before = (await sessionsOf(user.userId)).length;
    const both = await Promise.all([exchange(ready), exchange(ready)]);
    expect(both.map((r) => r.status).sort()).toEqual([200, 404]);
    expect((await sessionsOf(user.userId)).length).toBe(before + 1);
    await refused(user, exchange(ready));
  });

  it("a wrong verifier or request gets nothing and uses the code up", async () => {
    const user = await newUser();
    for (const over of [{ verifier: randomToken(32) }, { request: randomToken(32) }] as Record<string, string>[]) {
      const ready = await approved(user.key, await startSignIn());
      await refused(user, exchange(ready, over));
      await refused(user, exchange(ready));
    }
    // The challenge is not a verifier.
    const ready = await approved(user.key, await startSignIn());
    await refused(user, exchange(ready, { verifier: await s256(ready.verifier) }));
  });

  it("a code is bound to its own request", async () => {
    const user = await newUser();
    const a = await approved(user.key, await startSignIn());
    const b = await startSignIn();
    await refused(user, exchange(a, { request: b.request, verifier: b.verifier }));
  });

  it("a wrong code changes nothing", async () => {
    const user = await newUser();
    const ready = await approved(user.key, await startSignIn());
    await refused(user, exchange(ready, { code: randomToken(32) }));
    expect((await exchange(ready)).status).toBe(200);
  });

  it("an unknown client and a bound but different client are refused", async () => {
    const user = await newUser();
    const ready = await approved(user.key, await startSignIn());
    await refused(user, exchange(ready, { client: "other" }), 400);
    await env.DB.prepare("UPDATE app_handoffs SET client = 'other' WHERE request_hash = ?").bind(await sha256Hex(ready.request)).run();
    await refused(user, exchange(ready));
    expect((await postJson("/api/auth/app/start", { client: "other", challenge: await s256("x") })).status).toBe(400);
  });

  it("an expired code and an expired request are refused", async () => {
    const user = await newUser();
    const ready = await approved(user.key, await startSignIn());
    const left = await env.DB.prepare("SELECT expires_at FROM app_handoffs WHERE request_hash = ?").bind(await sha256Hex(ready.request)).first<{ expires_at: number }>();
    expect(left?.expires_at).toBeLessThanOrEqual(now() + 60);
    await env.DB.prepare("UPDATE app_handoffs SET expires_at = ? WHERE request_hash = ?").bind(now() - 1, await sha256Hex(ready.request)).run();
    await refused(user, exchange(ready));

    const pending = await startSignIn();
    await env.DB.prepare("UPDATE app_handoffs SET expires_at = ? WHERE request_hash = ?").bind(now() - 1, await sha256Hex(pending.request)).run();
    expect((await describeIt(pending.request)).status).toBe(404);
    expect((await approveWith(user.key, pending.request)).status).toBe(404);
  });

  it("unknown, approved and used requests answer the same", async () => {
    const user = await newUser();
    const pending = await startSignIn();
    const ready = await approved(user.key, pending);
    const answers = [await (await describeIt(randomToken(32))).text(), await (await describeIt(pending.request)).text()];
    await exchange(ready);
    answers.push(await (await describeIt(pending.request)).text());
    expect(new Set(answers).size).toBe(1);
    expect((await approveWith(user.key, pending.request)).status).toBe(404);
  });

  it("two approvals of one request give one code", async () => {
    const { request } = await startSignIn();
    const { options } = (await (await postJson("/api/auth/app/options", { request })).json()) as { options: Parameters<VirtualAuthenticator["get"]>[0] };
    // Both answer the same challenge correctly.
    const responses = await Promise.all([await newUser(), await newUser()].map((user) => user.key.get(options, good)));
    const statuses = (await Promise.all(responses.map((response) => postJson("/api/auth/app/approve", { request, response })))).map((r) => r.status);
    expect(statuses.filter((s) => s === 200).length).toBe(1);
    expect(statuses.filter((s) => s === 400 || s === 404).length).toBe(1);
  });

  it("the approval itself checks the counter update, the account and the block again", async () => {
    const p = await phone();
    const other = await newUser();
    const { res } = await startAction(p);
    const hash = await sha256Hex(((await res.json()) as { request: string }).request);
    const passkey = async (userId: string) => (await env.DB.prepare("SELECT id FROM passkeys WHERE user_id = ?").bind(userId).first<{ id: string }>())?.id ?? "";
    /** The two statements of an approval, the first standing in for the counter update. */
    const run = async (userId: string, counterApplied = true) => {
      const batch = await env.DB.batch([
        env.DB.prepare("UPDATE users SET handle = handle WHERE id = ?").bind(counterApplied ? userId : "nobody"),
        env.DB.prepare(APPROVE_HANDOFF_SQL).bind(await sha256Hex(randomToken(32)), userId, await passkey(userId), now() + 60, hash, now(), userId, userId),
      ]);
      return batch[1]?.meta.changes;
    };
    const block = (status: string) => env.DB.prepare("UPDATE users SET status = ? WHERE id = ?").bind(status, p.user.userId).run();
    expect(await run(p.user.userId, false)).toBe(0);
    expect(await run(other.userId)).toBe(0);
    await block("blocked");
    expect(await run(p.user.userId)).toBe(0);
    await block("active");
    expect(await run(p.user.userId)).toBe(1);
    expect(await run(p.user.userId)).toBe(0);
  });

  it("a start cannot choose an account or an action", async () => {
    const res = await postJson("/api/auth/app/start", { client: CLIENT, challenge: await s256("x"), userId: "someone", action: "mono-full-access", monoId: "mono-1" });
    const { request } = (await res.json()) as { request: string };
    const row = await env.DB.prepare("SELECT action, user_id, mono_id FROM app_handoffs WHERE request_hash = ?").bind(await sha256Hex(request)).first();
    expect(row).toEqual({ action: "sign-in", user_id: null, mono_id: null });
  });

  it("needs a real passkey check for this request", async () => {
    const user = await newUser();
    for (const bad of [{ userVerified: false }, { origin: "https://evil.example" }, { rpId: "evil.example" }]) {
      expect((await approveWith(user.key, (await startSignIn()).request, bad)).status).toBe(401);
    }
    // Without a challenge, and with the assertion of another request.
    const { request } = await startSignIn();
    const first = (await (await postJson("/api/auth/app/options", { request: (await startSignIn()).request })).json()) as { options: Parameters<VirtualAuthenticator["get"]>[0] };
    const response = await user.key.get(first.options, good);
    expect((await postJson("/api/auth/app/approve", { request, response })).status).toBe(400);
    await postJson("/api/auth/app/options", { request });
    expect((await postJson("/api/auth/app/approve", { request, response })).status).toBe(401);
    // That failure used the challenge up.
    expect((await postJson("/api/auth/app/approve", { request, response })).status).toBe(400);
  });

  it("a browser's own session approves nothing and the options list no credential", async () => {
    const user = await newUser();
    const { request } = await startSignIn();
    const res = await postJson("/api/auth/app/options", { request }, { cookie: user.cookie });
    const { options } = (await res.json()) as { options: { allowCredentials?: unknown; userVerification: string } };
    expect(options.allowCredentials).toBeUndefined();
    expect(options.userVerification).toBe("required");
    expect((await postJson("/api/auth/app/approve", { request }, { cookie: user.cookie })).status).toBe(400);
  });

  it("a counter that does not increase is refused and audited", async () => {
    const user = await newUser();
    await env.DB.prepare("UPDATE passkeys SET counter = 1000000 WHERE user_id = ?").bind(user.userId).run();
    expect((await approveWith(user.key, (await startSignIn()).request, { counter: 5 })).status).toBe(401);
    expect(await env.DB.prepare("SELECT 1 AS ok FROM audit_log WHERE actor_user_id = ? AND action = 'account.login_refused_counter'").bind(user.userId).first()).not.toBeNull();
  });

  it("a blocked user approves nothing and collects nothing", async () => {
    const user = await newUser();
    const ready = await approved(user.key, await startSignIn());
    await env.DB.prepare("UPDATE users SET status = 'blocked' WHERE id = ?").bind(user.userId).run();
    await refused(user, exchange(ready));
    expect((await approveWith(user.key, (await startSignIn()).request)).status).toBe(403);
  });

  it("an admin block, a deleted passkey, recovery and signing out end an approved sign-in", async () => {
    const admin = await loginAs((await createTestUser(env, { role: "admin" })).id, { fresh: true });
    const ends: Record<string, (user: RegisteredUser) => Promise<Response>> = {
      block: (user) => authedCall(admin, `/api/admin/users/${user.userId}/block`, json({ cascade: false, reason: "test" }), room),
      passkey: async (user) => {
        await env.DB.prepare("DELETE FROM passkeys WHERE user_id = ?").bind(user.userId).run();
        return new Response();
      },
      recovery: (user) => postJson("/api/auth/recover", { handle: user.handle, code: user.recoveryCodes[0] }, { testEnv: room }),
      "sign out everywhere else": async (user) => {
        await loginAs(user.userId);
        const list = (await (await authedCall(user, "/api/sessions")).json()) as { sessions: { id: string; current: boolean }[] };
        return authedCall(user, `/api/sessions/${list.sessions.find((s) => !s.current)?.id}`, { method: "DELETE" }, room);
      },
    };
    for (const [name, end] of Object.entries(ends)) {
      const user = await newUser();
      const ready = await approved(user.key, await startSignIn());
      expect((await end(user)).status, name).toBe(200);
      await env.DB.prepare("UPDATE users SET status = 'active' WHERE id = ?").bind(user.userId).run();
      await refused(user, exchange(ready));
    }
  });

  it("replaces the session the app had", async () => {
    const user = await newUser();
    const old = await signIn(user);
    await refused(user, exchange(await approved(user.key, await startSignIn()), { verifier: randomToken(32) }, old));
    expect((await authedCall({ cookie: old }, "/api/me")).status).toBe(200);
    const res = await exchange(await approved(user.key, await startSignIn()), {}, old);
    expect(res.status).toBe(200);
    expect((await authedCall({ cookie: old }, "/api/me")).status).toBe(401);
    expect((await authedCall({ cookie: cookieOf(res) }, "/api/me")).status).toBe(200);
  });

  it("needs the Origin and the CSRF header", async () => {
    const body = JSON.stringify({ client: CLIENT, challenge: await s256("x") });
    for (const drop of ["Origin", "X-Monoptah-CSRF"] as const) {
      const headers: Record<string, string> = { ...BROWSER_HEADERS, "CF-Connecting-IP": freshIp() };
      Reflect.deleteProperty(headers, drop);
      expect((await call("/api/auth/app/start", { method: "POST", headers, body })).status, drop).toBe(403);
    }
  });

  it("is limited per address", async () => {
    const ip = freshIp();
    let last = 0;
    for (let i = 0; i <= LIMITS["app-handoff"].limit; i++) last = (await postJson("/api/auth/app/describe", { request: randomToken(32) }, { ip })).status;
    expect(last).toBe(429);
  });
});

describe("actions", () => {
  it("a selection ticket works once, for this device and this computer only", async () => {
    const p = await phone();
    const { res, verifier } = await startAction(p);
    const { request } = (await res.json()) as { request: string };
    const shown = (await (await describeIt(request)).json()) as Record<string, unknown>;
    expect(shown).toMatchObject({ action: "selection-widen", deviceName: "My iPhone", desktopName: "Work Mac", monoId: null });
    expect(shown.deviceFingerprint).toMatch(/^[0-9a-f]{64}$/);
    const done = await collect(p, await approved(p.user.key, { request, verifier }));
    expect(done.status).toBe(200);
    const { action, ticket, expiresAt } = (await done.json()) as { action: string; ticket: string; expiresAt: number };
    expect(action).toBe("selection-widen");
    expect(expiresAt).toBeLessThanOrEqual(now() + 120);

    const other = await phone();
    expect((await spend(p, "selection-ticket", { ticket }, other.device.deviceId)).status).toBe(404);
    expect((await spend(p, "selection-ticket", { ticket }, p.device.deviceId, other.desktop.token)).status).toBe(404);
    expect((await spend(p, "mono-browser-ticket", { ticket, monoId: "mono-1" })).status).toBe(404);
    expect((await spend(p, "selection-ticket", { ticket })).status).toBe(200);
    expect((await spend(p, "selection-ticket", { ticket })).status).toBe(404);
  });

  it("a Mono ticket works for that Mono only", async () => {
    const p = await phone();
    const done = await collect(p, await readyAction(p, MONO));
    const { ticket } = (await done.json()) as { ticket: string };
    expect((await spend(p, "selection-ticket", { ticket })).status).toBe(404);
    expect((await spend(p, "mono-browser-ticket", { ticket, monoId: "mono-2" })).status).toBe(404);
    expect((await spend(p, "mono-browser-ticket", { ticket, monoId: "mono-1" })).status).toBe(200);
    expect((await spend(p, "mono-browser-ticket", { ticket, monoId: "mono-1" })).status).toBe(404);
  });

  it("refuses the vault word, a Mono for the wrong action and a missing one", async () => {
    const p = await phone();
    for (const over of [{ ...MONO, monoId: "vault" }, { action: "mono-full-access" }, { monoId: "mono-1" }, { action: "terminal" }, { action: "sign-in" }]) {
      expect((await startAction(p, over)).res.status, JSON.stringify(over)).toBe(400);
    }
  });

  it("starts only for an own live device with Control on an own live computer", async () => {
    const p = await phone();
    const other = await phone();
    expect((await startAction(p, { desktopId: other.desktop.desktopId })).res.status).toBe(404);
    expect((await startAction(p, { deviceId: other.device.deviceId })).res.status).toBe(403);
    expect((await startAction(await phone("read"))).res.status).toBe(403);
    expect((await startAction(await phone(null))).res.status).toBe(403);
  });

  it("only the account that started it can approve", async () => {
    const p = await phone();
    const { res } = await startAction(p);
    const { request } = (await res.json()) as { request: string };
    expect((await approveWith((await newUser()).key, request)).status).toBe(403);
    expect((await approveWith(p.user.key, request)).status).toBe(200);
  });

  it("only the session that started it can collect", async () => {
    const p = await phone();
    await noTicket(p, collect({ app: { cookie: await signIn(p.user) } }, await readyAction(p)));
    await noTicket(p, collect({ app: { cookie: (await phone()).app.cookie } }, await readyAction(p)));
    const ready = await readyAction(p);
    await noTicket(p, postJson("/api/app/actions/exchange", exchangeBody(ready)), 401);
  });

  it("a code of one kind gives nothing at the other exchange", async () => {
    const p = await phone();
    await refused(p.user, exchange(await readyAction(p)));
    await noTicket(p, collect(p, await approved(p.user.key, await startSignIn())));
  });

  it("wrong verifier, wrong request, replay and expiry give no second ticket", async () => {
    const p = await phone();
    for (const over of [{ verifier: randomToken(32) }, { request: randomToken(32) }] as Record<string, string>[]) {
      const ready = await readyAction(p);
      await noTicket(p, collect(p, ready, over));
      await noTicket(p, collect(p, ready));
    }
    const late = await readyAction(p);
    await env.DB.prepare("UPDATE app_handoffs SET expires_at = ? WHERE request_hash = ?").bind(now() - 1, await sha256Hex(late.request)).run();
    await noTicket(p, collect(p, late));
    const ready = await readyAction(p, MONO);
    expect((await Promise.all([collect(p, ready), collect(p, ready)])).map((r) => r.status).sort()).toEqual([200, 404]);
    expect(await ticketCount(p.user.userId)).toBe(1);
  });

  it("losing Control, the device, the computer or the session in between gives no ticket", async () => {
    const at = now();
    const losses: Record<string, (p: Phone) => Promise<unknown>> = {
      control: (p) => reportState(p.desktop.token, p.device.deviceId, { state: "confirmed", permission: "read" }, room),
      device: (p) => env.DB.prepare("UPDATE devices SET revoked_at = ? WHERE id = ?").bind(at, p.device.deviceId).run(),
      computer: (p) => env.DB.prepare("UPDATE desktops SET revoked_at = ? WHERE id = ?").bind(at, p.desktop.desktopId).run(),
    };
    for (const lose of Object.values(losses)) {
      const p = await phone();
      const ready = await readyAction(p);
      await lose(p);
      await noTicket(p, collect(p, ready));
    }
    const p = await phone();
    const ready = await readyAction(p);
    await authedCall(p.app, "/api/auth/logout", json({}), room);
    expect(await env.DB.prepare("SELECT 1 AS ok FROM app_handoffs WHERE request_hash = ?").bind(await sha256Hex(ready.request)).first()).toBeNull();
    await noTicket(p, collect(p, ready), 401);
  });

  it("a recovery session cannot start one", async () => {
    const p = await phone();
    const recovery = await loginAs(p.user.userId, { recoveryOnly: true });
    expect((await startAction({ ...p, app: recovery })).res.status).toBe(403);
  });

  it("Mono approvals share the limit of Mono tickets; starting one, without a passkey, does not use it up", async () => {
    const p = await phone();
    const web = async () => (await authedCall(p.web.session, `/api/desktops/${p.desktop.desktopId}/grants/${p.device.deviceId}/mono-browser-ticket`, json({ monoId: "mono-1" }), room)).status;
    const { limit } = LIMITS["mono-browser-ticket"];
    for (let i = 0; i < limit; i++) expect((await startAction(p, MONO)).res.status).toBe(200);
    for (let i = 0; i < limit; i++) expect(await web()).toBe(200);
    expect(await web()).toBe(429);
    const { res } = await startAction(p, MONO);
    expect((await approveWith(p.user.key, ((await res.json()) as { request: string }).request)).status).toBe(429);
    for (let i = limit + 1; i < LIMITS["app-action"].limit; i++) expect((await startAction(p)).res.status).toBe(200);
    expect((await startAction(p)).res.status).toBe(429);
  });

  it("an approval counts as one Mono ticket", async () => {
    const p = await phone();
    const { limit } = LIMITS["mono-browser-ticket"];
    for (let i = 0; i < limit; i++) await readyAction(p, MONO);
    const { res } = await startAction(p, MONO);
    expect((await approveWith(p.user.key, ((await res.json()) as { request: string }).request)).status).toBe(429);
  });
});

const RESET = { action: "mono-reset", monoId: "mono-1" };
const ticketOf = async (p: Phone, over: Record<string, unknown>) => {
  const res = await collect(p, await readyAction(p, over));
  expect(res.status).toBe(200);
  return ((await res.json()) as { ticket: string }).ticket;
};

/** Every action that `APP_HANDOFF_ACTIONS` turns on: how to ask for it, and the ticket it must give. */
const FURTHER: { feature: string; over: Record<string, unknown>; kind: "mono-browser-ticket" | "mono-reset-ticket"; bound: Record<string, unknown>; audit: string }[] = [
  { feature: "mono-reset", over: RESET, kind: "mono-reset-ticket", bound: { monoId: "mono-1" }, audit: "mono.reset.ticket" },
  { feature: "mono-reset", over: { ...RESET, action: "mono-reset-files" }, kind: "mono-reset-ticket", bound: { monoId: "mono-1" }, audit: "mono.reset.ticket" },
  { feature: "mono-delete", over: { ...RESET, action: "mono-delete" }, kind: "mono-reset-ticket", bound: { monoId: "delete:mono-1" }, audit: "mono.reset.ticket" },
];
/** What a ticket for anything else would be spent on. */
const SPENDS = [
  ["selection-ticket", {}],
  ["mono-browser-ticket", { monoId: "mono-1" }],
  ["mono-browser-ticket", { monoId: "vault" }],
  ["mono-reset-ticket", { monoId: "mono-1" }],
  ["mono-reset-ticket", { monoId: "mono-2" }],
  ["mono-reset-ticket", { monoId: "delete:mono-1" }],
] as const;

describe("the further actions", () => {
  it("are named by the status, and only the listed ones", async () => {
    const features = async (value?: string) => ((await (await callWithEnv(withEnv({ APP_HANDOFF_ACTIONS: value }), "/api/auth/app")).json()) as { features: string[] }).features;
    expect(await features()).toEqual([]);
    expect(await features("")).toEqual([]);
    expect(await features("on, *, all, Mono-Reset")).toEqual([]);
    expect(await features(" mono-reset , nonsense")).toEqual(["mono-reset"]);
  });

  it("cover every action of the protocol beyond the first two", () => {
    expect(FURTHER.map((f) => f.over.action)).toEqual(AppHandoffAction.options.slice(2));
  });

  describe.each(FURTHER)("$over.action", ({ feature, over, kind, bound, audit }) => {
    it("is refused unless its group is listed, also when it is taken off halfway", async () => {
      const p = await phone();
      const off = withEnv({ APP_HANDOFF_ACTIONS: AppHandoffFeature.options.filter((f) => f !== feature).join(",") }, room);
      const body = { client: CLIENT, challenge: await s256("x"), desktopId: p.desktop.desktopId, deviceId: p.device.deviceId, ...over };
      expect((await authedCall(p.app, "/api/app/actions/start", json(body), off)).status).toBe(403);

      const { res, verifier } = await startAction(p, over);
      const { request } = (await res.json()) as { request: string };
      expect((await postJson("/api/auth/app/describe", { request }, { testEnv: off })).status).toBe(404);
      const { options } = (await (await postJson("/api/auth/app/options", { request })).json()) as { options: Parameters<VirtualAuthenticator["get"]>[0] };
      expect((await postJson("/api/auth/app/approve", { request, response: await p.user.key.get(options, good) }, { testEnv: off })).status).toBe(404);
      const ready = await approved(p.user.key, { request, verifier });
      await noTicket(p, authedCall(p.app, "/api/app/actions/exchange", json(exchangeBody(ready)), off));
      expect((await collect(p, ready)).status).toBe(200);
    });

    it("gives one ticket of 60 seconds, for this action, target, device and computer only", async () => {
      const p = await phone();
      const res = await collect(p, await readyAction(p, over));
      const { action, ticket, expiresAt } = (await res.json()) as { action: string; ticket: string; expiresAt: number };
      expect(action).toBe(over.action);
      expect(expiresAt).toBeLessThanOrEqual(now() + 60);
      expect(await ticketCount(p.user.userId)).toBe(1);
      const other = await phone();
      expect((await spend(p, kind, { ticket, ...bound }, other.device.deviceId)).status).toBe(404);
      expect((await spend(p, kind, { ticket, ...bound }, p.device.deviceId, other.desktop.token)).status).toBe(404);
      for (const [wrong, what] of SPENDS) {
        if (wrong === kind && JSON.stringify(what) === JSON.stringify(bound)) continue;
        expect((await spend(p, wrong, { ticket, ...what })).status, `${wrong} ${JSON.stringify(what)}`).toBe(404);
      }
      expect((await spend(p, kind, { ticket, ...bound })).status).toBe(200);
      expect((await spend(p, kind, { ticket, ...bound })).status).toBe(404);
    });

    it("expires", async () => {
      const p = await phone();
      const ticket = await ticketOf(p, over);
      for (const table of TICKET_TABLES) await env.DB.prepare(`UPDATE ${table} SET expires_at = ? WHERE user_id = ?`).bind(now() - 1, p.user.userId).run();
      expect((await spend(p, kind, { ticket, ...bound })).status).toBe(404);
    });

    it("another account, another session, a wrong verifier and a replay get nothing", async () => {
      const p = await phone();
      const { res } = await startAction(p, over);
      expect((await approveWith((await newUser()).key, ((await res.json()) as { request: string }).request)).status).toBe(403);
      await noTicket(p, collect({ app: { cookie: await signIn(p.user) } }, await readyAction(p, over)));
      const wrong = await readyAction(p, over);
      await noTicket(p, collect(p, wrong, { verifier: randomToken(32) }));
      await noTicket(p, collect(p, wrong));
      const ready = await readyAction(p, over);
      expect((await Promise.all([collect(p, ready), collect(p, ready)])).map((r) => r.status).sort()).toEqual([200, 404]);
      expect(await ticketCount(p.user.userId)).toBe(1);
    });

    it("a request changed after the approval gives nothing the page did not name", async () => {
      const p = await phone();
      const ready = await readyAction(p, over);
      // The exchange takes no action or target of its own: extra fields change nothing.
      const res = await collect(p, ready, { action: "selection-widen", monoId: "mono-2", desktopId: "x" });
      expect(((await res.json()) as { action: string }).action).toBe(over.action);
      const ticket = await ticketOf(p, over);
      if ("monoId" in over) expect((await spend(p, kind, { ticket, monoId: "mono-2" })).status).toBe(404);
    });

    it("is in the activity log as what was confirmed, without a secret", async () => {
      const p = await phone();
      const ready = await readyAction(p, over);
      const { ticket } = (await (await collect(p, ready)).json()) as { ticket: string };
      const rows = (await env.DB.prepare("SELECT action, meta FROM audit_log WHERE actor_user_id = ?").bind(p.user.userId).all<{ action: string; meta: string }>()).results;
      expect(rows.filter((row) => row.action === audit).map((row) => JSON.parse(row.meta) as unknown)).toEqual([expect.objectContaining({ handoff: over.action })]);
      for (const secret of [ticket, ready.code, ready.request, ready.verifier]) expect(JSON.stringify(rows)).not.toContain(secret);
    });

    it("counts against the allowance of its ticket, after the passkey", async () => {
      const p = await phone();
      const { limit } = LIMITS[kind];
      for (let i = 0; i < limit; i++) await readyAction(p, over);
      const { res } = await startAction(p, over);
      expect((await approveWith(p.user.key, ((await res.json()) as { request: string }).request)).status).toBe(429);
    });
  });

  it("a Mono id that means something else to a ticket is refused", async () => {
    const p = await phone();
    for (const action of ["mono-full-access", "mono-reset", "mono-reset-files", "mono-delete"]) {
      for (const monoId of ["vault", "delete:mono-1", "delete:", "", undefined, "x".repeat(250)]) {
        expect((await startAction(p, { action, monoId })).res.status, `${action} ${monoId}`).toBe(400);
      }
    }
  });

  it("a row with an action this version does not know gives nothing", async () => {
    const p = await phone();
    const ready = await readyAction(p, RESET);
    await env.DB.prepare("UPDATE app_handoffs SET action = 'later' WHERE request_hash = ?").bind(await sha256Hex(ready.request)).run();
    await noTicket(p, collect(p, ready));
  });
});

describe("the table", () => {
  it("expired requests go when a new one starts and with the daily cleanup", async () => {
    const old = await startSignIn();
    const hash = await sha256Hex(old.request);
    const there = () => env.DB.prepare("SELECT 1 AS ok FROM app_handoffs WHERE request_hash = ?").bind(hash).first();
    await env.DB.prepare("UPDATE app_handoffs SET expires_at = 5 WHERE request_hash = ?").bind(hash).run();
    await startSignIn();
    expect(await there()).toBeNull();
    const next = await startSignIn();
    await cleanup(env, now() + 300 + 3600 + 5);
    expect(await env.DB.prepare("SELECT 1 AS ok FROM app_handoffs WHERE request_hash = ?").bind(await sha256Hex(next.request)).first()).toBeNull();
  });

  const s = "x";
  const valid = [s, s, s, s, 1];
  const action = [...valid, s, s, s, s, s, s, s, s];
  it.each([
    ["delete expired", DELETE_EXPIRED_HANDOFFS_SQL, [1]],
    ["describe", DESCRIBE_HANDOFF_SQL, [s, 1]],
    ["options", SET_HANDOFF_CHALLENGE_SQL, [s, s, 1]],
    ["open", OPEN_HANDOFF_SQL, [s, 1]],
    ["take challenge", TAKE_HANDOFF_CHALLENGE_SQL, [s, s]],
    ["approve", APPROVE_HANDOFF_SQL, [s, s, s, 1, s, 1, s, s]],
    ["user of a code", SIGN_IN_USER_SQL, [s]],
    ["target of a code", ACTION_TARGET_SQL, [s]],
    ["use sign-in", USE_SIGN_IN_CODE_SQL, [1, s]],
    ["use action", USE_ACTION_CODE_SQL, [1, s]],
    ["valid sign-in", `SELECT 1 WHERE ${SIGN_IN_VALID_SQL}`, valid],
    ["mint selection", MINT_SELECTION_TICKET_SQL, [s, s, s, s, 1, 2, ...action]],
    ["mint Mono", MINT_MONO_TICKET_SQL, [s, s, s, s, s, 1, 2, ...action]],
    ["mint reset", MINT_RESET_TICKET_SQL, [s, s, s, s, s, 1, 2, ...action]],
    ["end sign-ins", DELETE_APPROVED_SIGN_INS_SQL, [s]],
    ["end branch sign-ins", deleteBranchSignInsSql(false), [s, s]],
    ["cleanup", CLEANUP_QUERIES[0]?.sql ?? "", [1]],
  ] as [string, string, unknown[]][])("%s uses indexes", async (_name, sql, bind) => {
    const { results } = await env.DB.prepare(`EXPLAIN QUERY PLAN ${sql}`).bind(...bind).all<{ detail: string }>();
    for (const { detail } of results) if (detail !== "SCAN CONSTANT ROW" && detail !== "SCAN branch") expect(detail).not.toMatch(/^SCAN /);
    expect(results.some((r) => /^SEARCH .* USING (COVERING )?INDEX/.test(r.detail))).toBe(true);
  });
});
