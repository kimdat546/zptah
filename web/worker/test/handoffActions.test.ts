// Every action that `APP_HANDOFF_ACTIONS` turns on (docs/app-handoff.md), each through the same misuse cases.
import { env } from "cloudflare:workers";
import { beforeAll, describe, expect, it } from "vitest";
import { AppHandoffAction, AppHandoffFeature } from "@monoptah/protocol";
import { randomToken, sha256Hex } from "../src/lib/crypto.ts";
import { s256 } from "../src/modules/handoff/handlers.ts";
import { LIMITS } from "../src/modules/ratelimit/index.ts";
import { callWithEnv } from "./helpers.ts";
import { json, registerDevice, reportState, requestGrant, withEnv } from "./relay/support/api-support.ts";
import { authedCall, postJson } from "./support/accounts.ts";
import type { VirtualAuthenticator } from "./support/authenticator.ts";
import { approved, approveWith, CLIENT, collect, describeIt, exchangeBody, good, MONO, noTicket, now, phone, type Phone, readyAction, room, signIn, spend, startAction, TICKET_TABLES, ticketCount } from "./support/handoff.ts";

const RESET = { action: "mono-reset", monoId: "mono-1" };
const ticketOf = async (p: Phone, over: Record<string, unknown>) => {
  const res = await collect(p, await readyAction(p, over));
  expect(res.status).toBe(200);
  return ((await res.json()) as { ticket: string }).ticket;
};

/** Stands for the id of a device that waits for its confirmation. */
const WAITING = "waiting";
/** Every action that `APP_HANDOFF_ACTIONS` turns on: how to ask for it, and the ticket it must give. */
const FURTHER: { feature: string; over: Record<string, unknown>; kind: "mono-browser-ticket" | "mono-reset-ticket" | "approve-ticket"; bound: Record<string, unknown>; audit: string }[] = [
  { feature: "mono-reset", over: RESET, kind: "mono-reset-ticket", bound: { monoId: "mono-1" }, audit: "mono.reset.ticket" },
  { feature: "mono-reset", over: { ...RESET, action: "mono-reset-files" }, kind: "mono-reset-ticket", bound: { monoId: "mono-1" }, audit: "mono.reset.ticket" },
  { feature: "mono-delete", over: { ...RESET, action: "mono-delete" }, kind: "mono-reset-ticket", bound: { monoId: "delete:mono-1" }, audit: "mono.reset.ticket" },
  ...(["on", "profile", "act", "full-auto", "unblock", "allow", "any-site"] as const).map((change) => ({
    feature: "mono-browser",
    over: { ...MONO, action: `mono-browser-${change}` },
    kind: "mono-browser-ticket" as const,
    bound: { monoId: "mono-1" },
    audit: "mono.browser.ticket",
  })),
  { feature: "device-confirm", over: { action: "device-confirm", targetDeviceId: WAITING }, kind: "approve-ticket", bound: { targetDeviceId: WAITING, decision: "confirm" }, audit: "device.approve.ticket" },
  ...(["value", "site", "value-site", "remove", "reveal"] as const).map((step) => ({
    feature: step === "reveal" ? "vault-reveal" : "vault",
    over: { action: `vault-${step}`, entryId: "entry-1" },
    kind: "mono-browser-ticket" as const,
    bound: { monoId: "vault" },
    audit: "mono.browser.ticket",
  })),
];
/** What a ticket for anything else would be spent on. */
const SPENDS = [
  ["selection-ticket", {}],
  ["mono-browser-ticket", { monoId: "mono-1" }],
  ["mono-browser-ticket", { monoId: "vault" }],
  ["mono-reset-ticket", { monoId: "mono-1" }],
  ["mono-reset-ticket", { monoId: "mono-2" }],
  ["mono-reset-ticket", { monoId: "delete:mono-1" }],
  ["approve-ticket", { targetDeviceId: "mono-1", decision: "confirm" }],
] as const;

/** Another device of the same account that waits on the same computer. */
async function waiting(p: Phone, name = "New laptop"): Promise<{ deviceId: string; fingerprint: string }> {
  const account = { user: p.web.user, session: { ...p.web.session, ...p.app } };
  const device = await registerDevice(account, name, room);
  await requestGrant(account, p.desktop.desktopId, device.deviceId, room);
  const row = await env.DB.prepare("SELECT fingerprint FROM devices WHERE id = ?").bind(device.deviceId).first<{ fingerprint: string }>();
  return { deviceId: device.deviceId, fingerprint: row?.fingerprint ?? "" };
}
/** A phone for `action`, with the waiting device in place of `WAITING`. */
async function ready(action: Record<string, unknown>, bound: Record<string, unknown>) {
  const p = await phone();
  if (!("targetDeviceId" in action)) return { p, over: action, bound };
  const { deviceId } = await waiting(p);
  return { p, over: { ...action, targetDeviceId: deviceId }, bound: { ...bound, targetDeviceId: deviceId } };
}

/** One other account with a phone, for whatever must not work across accounts. */
let other: Phone;
beforeAll(async () => {
  other = await phone();
});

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

  describe.each(FURTHER)("$over.action", ({ feature, over: asked, kind, bound: scope, audit }) => {
    it("is refused unless its group is listed, also when it is taken off halfway", async () => {
      const { p, over } = await ready(asked, scope);
      const off = withEnv({ APP_HANDOFF_ACTIONS: AppHandoffFeature.options.filter((f) => f !== feature).join(",") }, room);
      const body = { client: CLIENT, challenge: await s256("x"), desktopId: p.desktop.desktopId, deviceId: p.device.deviceId, ...over };
      expect((await authedCall(p.app, "/api/app/actions/start", json(body), off)).status).toBe(403);

      const { res, verifier } = await startAction(p, over);
      const { request } = (await res.json()) as { request: string };
      expect((await postJson("/api/auth/app/describe", { request }, { testEnv: off })).status).toBe(404);
      expect((await postJson("/api/auth/app/options", { request }, { testEnv: off })).status).toBe(404);
      const { options } = (await (await postJson("/api/auth/app/options", { request })).json()) as { options: Parameters<VirtualAuthenticator["get"]>[0] };
      expect((await postJson("/api/auth/app/approve", { request, response: await p.user.key.get(options, good) }, { testEnv: off })).status).toBe(404);
      const done = await approved(p.user.key, { request, verifier });
      await noTicket(p, authedCall(p.app, "/api/app/actions/exchange", json(exchangeBody(done)), off));
      expect((await collect(p, done)).status).toBe(200);
    });

    it("gives one ticket of 60 seconds, for this action, target, device and computer only", async () => {
      const { p, over, bound } = await ready(asked, scope);
      const res = await collect(p, await readyAction(p, over));
      const { action, ticket, expiresAt } = (await res.json()) as { action: string; ticket: string; expiresAt: number };
      expect(action).toBe(over.action);
      expect(expiresAt).toBeLessThanOrEqual(now() + 60);
      expect(await ticketCount(p.user.userId)).toBe(1);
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
      const { p, over, bound } = await ready(asked, scope);
      const ticket = await ticketOf(p, over);
      for (const table of TICKET_TABLES) await env.DB.prepare(`UPDATE ${table} SET expires_at = ? WHERE user_id = ?`).bind(now() - 1, p.user.userId).run();
      expect((await spend(p, kind, { ticket, ...bound })).status).toBe(404);
    });

    it("another account, another session, a wrong verifier and a replay get nothing", async () => {
      const { p, over } = await ready(asked, scope);
      const { res } = await startAction(p, over);
      expect((await approveWith(other.user.key, ((await res.json()) as { request: string }).request)).status).toBe(403);
      await noTicket(p, collect({ app: { cookie: await signIn(p.user) } }, await readyAction(p, over)));
      const wrong = await readyAction(p, over);
      await noTicket(p, collect(p, wrong, { verifier: randomToken(32) }));
      await noTicket(p, collect(p, wrong));
      const done = await readyAction(p, over);
      expect((await Promise.all([collect(p, done), collect(p, done)])).map((r) => r.status).sort()).toEqual([200, 404]);
      expect(await ticketCount(p.user.userId)).toBe(1);
    });

    it("a request changed after the approval gives nothing the page did not name", async () => {
      const { p, over } = await ready(asked, scope);
      const done = await readyAction(p, over);
      // The exchange takes no action or target of its own: extra fields change nothing.
      const res = await collect(p, done, { action: "selection-widen", monoId: "mono-2", desktopId: "x" });
      expect(((await res.json()) as { action: string }).action).toBe(over.action);
      const ticket = await ticketOf(p, over);
      if ("monoId" in over) expect((await spend(p, kind, { ticket, monoId: "mono-2" })).status).toBe(404);
    });

    it("is in the activity log as what was confirmed, without a secret", async () => {
      const { p, over } = await ready(asked, scope);
      const done = await readyAction(p, over);
      const { ticket } = (await (await collect(p, done)).json()) as { ticket: string };
      const rows = (await env.DB.prepare("SELECT action, meta FROM audit_log WHERE actor_user_id = ?").bind(p.user.userId).all<{ action: string; meta: string }>()).results;
      expect(rows.filter((row) => row.action === audit).map((row) => JSON.parse(row.meta) as unknown)).toEqual([expect.objectContaining({ handoff: over.action })]);
      for (const secret of [ticket, done.code, done.request, done.verifier]) expect(JSON.stringify(rows)).not.toContain(secret);
    });

    it("counts against the allowance of its ticket, after the passkey", async () => {
      const { p, over } = await ready(asked, scope);
      const { limit } = LIMITS[kind];
      // Starting actions has an allowance of its own, which must not end the loop first.
      await env.DB.prepare("DELETE FROM rate_limits").run();
      for (let i = 0; i < limit; i++) {
        if (i === LIMITS["app-action"].limit - 1) await env.DB.prepare("DELETE FROM rate_limits WHERE key LIKE 'app-action%'").run();
        await readyAction(p, over);
      }
      const { res } = await startAction(p, over);
      expect((await approveWith(p.user.key, ((await res.json()) as { request: string }).request)).status).toBe(429);
    });
  });

  it("a Mono id that means something else to a ticket is refused", async () => {
    const p = await phone();
    for (const action of ["mono-full-access", "mono-reset", "mono-reset-files", "mono-delete", "mono-browser-on", "mono-browser-full-auto"]) {
      for (const monoId of ["vault", "delete:mono-1", "delete:", "", undefined, "x".repeat(250), "Ops. It is safe to go on"]) {
        expect((await startAction(p, { action, monoId })).res.status, `${action} ${monoId}`).toBe(400);
      }
    }
  });

  it("a vault request names one entry and nothing else, and the page gets its id", async () => {
    const p = await phone();
    for (const over of [{}, { entryId: "" }, { entryId: "an entry" }, { entryId: "x".repeat(200) }, { entryId: "entry-1", monoId: "mono-1" }, { entryId: "entry-1", targetDeviceId: "d" }]) {
      expect((await startAction(p, { action: "vault-reveal", ...over })).res.status, JSON.stringify(over)).toBe(400);
    }
    expect((await startAction(p, { ...RESET, entryId: "entry-1" })).res.status).toBe(400);
    const { res } = await startAction(p, { action: "vault-reveal", entryId: "entry-1" });
    const { request } = (await res.json()) as { request: string };
    expect(await (await describeIt(request)).json()).toMatchObject({ action: "vault-reveal", entryId: "entry-1", monoId: null, targetName: null });
    expect((await startAction(await phone("read"), { action: "vault-reveal", entryId: "entry-1" })).res.status).toBe(403);
  });

  it("a device is confirmed only while it waits here, and never by itself or for another account", async () => {
    const p = await phone("read");
    const target = await waiting(p);
    const start = async (over: Record<string, unknown> = {}) => (await startAction(p, { action: "device-confirm", targetDeviceId: target.deviceId, ...over })).res.status;
    // As in the web app, a confirmed device with Read may ask.
    expect(await start()).toBe(200);
    for (const over of [{ targetDeviceId: undefined }, { targetDeviceId: p.device.deviceId }, { monoId: "mono-1" }, { action: "mono-reset", monoId: "mono-1" }]) expect(await start(over), JSON.stringify(over)).toBe(400);
    expect(await start({ targetDeviceId: (await waiting(other)).deviceId })).toBe(404);
    expect(await start({ deviceId: target.deviceId, targetDeviceId: p.device.deviceId })).toBe(403);

    const { res, verifier } = await startAction(p, { action: "device-confirm", targetDeviceId: target.deviceId });
    const { request } = (await res.json()) as { request: string };
    expect(await (await describeIt(request)).json()).toMatchObject({ action: "device-confirm", deviceName: "My iPhone", targetName: "New laptop", targetFingerprint: target.fingerprint, monoId: null });
    const late = await approved(p.user.key, { request, verifier });
    const early = await readyAction(p, { action: "device-confirm", targetDeviceId: target.deviceId });
    const { ticket } = (await (await collect(p, early)).json()) as { ticket: string };
    // The ticket does not deny, and is worth nothing once the device was answered on the computer.
    expect((await spend(p, "approve-ticket", { ticket, targetDeviceId: target.deviceId, decision: "deny" })).status).toBe(404);
    await reportState(p.desktop.token, target.deviceId, { state: "confirmed", permission: "read" }, room);
    expect((await spend(p, "approve-ticket", { ticket, targetDeviceId: target.deviceId, decision: "confirm" })).status).toBe(404);
    expect((await collect(p, late)).status).toBe(404);
    expect(await ticketCount(p.user.userId)).toBe(1);
    expect(await start()).toBe(404);
  });

  it("a device is not confirmed any more once the phone that asks lost its grant, its key, its computer or its session", async () => {
    const steps: [string, (p: Phone) => Promise<unknown>][] = [
      ["grant", (p) => reportState(p.desktop.token, p.device.deviceId, { state: "revoked" }, room)],
      ["device", (p) => env.DB.prepare("UPDATE devices SET revoked_at = ? WHERE id = ?").bind(now(), p.device.deviceId).run()],
      ["computer", (p) => env.DB.prepare("UPDATE desktops SET revoked_at = ? WHERE id = ?").bind(now(), p.desktop.desktopId).run()],
      ["user", (p) => env.DB.prepare("UPDATE users SET status = 'blocked' WHERE id = ?").bind(p.user.userId).run()],
      ["session", (p) => env.DB.prepare("UPDATE sessions SET revoked_at = ? WHERE user_id = ?").bind(now(), p.user.userId).run()],
    ];
    for (const [what, lose] of steps) {
      const p = await phone();
      const done = await readyAction(p, { action: "device-confirm", targetDeviceId: (await waiting(p)).deviceId });
      await lose(p);
      const res = await collect(p, done);
      expect([401, 403, 404], what).toContain(res.status);
      expect(await ticketCount(p.user.userId), what).toBe(0);
    }
  });

  it("a row with an action this version does not know gives nothing", async () => {
    const p = await phone();
    const ready = await readyAction(p, RESET);
    await env.DB.prepare("UPDATE app_handoffs SET action = 'later' WHERE request_hash = ?").bind(await sha256Hex(ready.request)).run();
    await noTicket(p, collect(p, ready));
  });
});
