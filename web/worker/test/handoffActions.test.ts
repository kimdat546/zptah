// Every action that `APP_HANDOFF_ACTIONS` turns on (docs/app-handoff.md), each through the same misuse cases. A file of its own:
// the tests make many users, and a test instance takes 150.
import { env } from "cloudflare:workers";
import { beforeAll, describe, expect, it } from "vitest";
import { AppHandoffAction, AppHandoffFeature } from "@monoptah/protocol";
import { randomToken, sha256Hex } from "../src/lib/crypto.ts";
import { s256 } from "../src/modules/handoff/handlers.ts";
import { LIMITS } from "../src/modules/ratelimit/index.ts";
import { callWithEnv } from "./helpers.ts";
import { json, withEnv } from "./relay/support/api-support.ts";
import { authedCall, postJson } from "./support/accounts.ts";
import type { VirtualAuthenticator } from "./support/authenticator.ts";
import { approved, approveWith, CLIENT, collect, exchangeBody, good, MONO, noTicket, now, phone, type Phone, readyAction, room, signIn, spend, startAction, TICKET_TABLES, ticketCount } from "./support/handoff.ts";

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
  ...(["on", "profile", "act", "full-auto", "unblock", "allow", "any-site"] as const).map((change) => ({
    feature: "mono-browser",
    over: { ...MONO, action: `mono-browser-${change}` },
    kind: "mono-browser-ticket" as const,
    bound: { monoId: "mono-1" },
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
] as const;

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
      expect((await approveWith(other.user.key, ((await res.json()) as { request: string }).request)).status).toBe(403);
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
    for (const action of ["mono-full-access", "mono-reset", "mono-reset-files", "mono-delete", "mono-browser-on", "mono-browser-full-auto"]) {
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
