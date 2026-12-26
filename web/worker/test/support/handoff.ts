// The app handoff through the real routes with the virtual authenticator, for handoff.test.ts and handoffActions.test.ts.
import { env } from "cloudflare:workers";
import { expect } from "vitest";
import { randomToken } from "../../src/lib/crypto.ts";
import { s256 } from "../../src/modules/handoff/handlers.ts";
import { fakeRoom, json, pairDesktop, registerDevice, reportState, requestGrant, tokenCall, withEnv } from "../relay/support/api-support.ts";
import { authedCall, createTestInvite, loginAs, postJson, registerUser, setCookies, type RegisteredUser, withVars } from "./accounts.ts";
import type { VirtualAuthenticator } from "./authenticator.ts";

export const CLIENT = "zptah-ios";
export const good = { origin: env.RP_ORIGIN, rpId: env.RP_ID };
export const room = withEnv({ ROOM: fakeRoom().namespace });
export const code = async (res: Response) => ((await res.json()) as { code: string }).code;
export const now = () => Math.floor(Date.now() / 1000);
export const cookieOf = (res: Response) => setCookies(res)[0]?.split(";")[0] ?? "";
/** Without the cap of 150 users: these files make more. */
export const newUser = async () => registerUser((await createTestInvite(env)).code, { testEnv: withVars(env, { MAX_USERS: "0" }) });

export interface Pending {
  request: string;
  verifier: string;
}

export async function startSignIn(): Promise<Pending> {
  const verifier = randomToken(32);
  const res = await postJson("/api/auth/app/start", { client: CLIENT, challenge: await s256(verifier) });
  expect(res.status).toBe(200);
  return { request: ((await res.json()) as { request: string }).request, verifier };
}

export const describeIt = (request: string) => postJson("/api/auth/app/describe", { request });

/** The page: options, the passkey, approve. */
export async function approveWith(key: VirtualAuthenticator, request: string, ceremony: Partial<Parameters<VirtualAuthenticator["get"]>[1]> = {}): Promise<Response> {
  const res = await postJson("/api/auth/app/options", { request });
  if (res.status !== 200) return res;
  const { options } = (await res.json()) as { options: Parameters<VirtualAuthenticator["get"]>[0] };
  return postJson("/api/auth/app/approve", { request, response: await key.get(options, { ...good, ...ceremony }) });
}

export async function approved(key: VirtualAuthenticator, pending: Pending): Promise<Pending & { code: string }> {
  const res = await approveWith(key, pending.request);
  expect(res.status).toBe(200);
  expect(setCookies(res)).toEqual([]);
  return { ...pending, code: ((await res.json()) as { code: string }).code };
}

export type Ready = Pending & { code: string };
export const exchangeBody = (r: Ready, over: Record<string, string> = {}) => ({ client: CLIENT, request: r.request, code: r.code, verifier: r.verifier, ...over });
export const exchange = (r: Ready, over: Record<string, string> = {}, cookie?: string) => postJson("/api/auth/app/exchange", exchangeBody(r, over), { cookie, testEnv: room });
export const sessionsOf = async (userId: string) => (await env.DB.prepare("SELECT * FROM sessions WHERE user_id = ?").bind(userId).all<Record<string, unknown>>()).results;
export const signIn = async (user: RegisteredUser) => cookieOf(await exchange(await approved(user.key, await startSignIn())));

/** The exchange fails, gives no cookie and leaves the number of sessions as it was. */
export async function refused(user: RegisteredUser, attempt: Promise<Response>, status = 404): Promise<void> {
  const before = (await sessionsOf(user.userId)).length;
  const res = await attempt;
  expect(res.status).toBe(status);
  expect(setCookies(res)).toEqual([]);
  expect((await sessionsOf(user.userId)).length).toBe(before);
}

/** A signed-in phone with a Control grant on a paired computer. */
export async function phone(permission: "read" | "control" | null = "control") {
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
export type Phone = Awaited<ReturnType<typeof phone>>;

export const appCall = (p: Pick<Phone, "app">, path: string, body: unknown) => authedCall(p.app, path, json(body), room);
export async function startAction(p: Phone, over: Record<string, unknown> = {}): Promise<{ res: Response; verifier: string }> {
  const verifier = randomToken(32);
  const body = { client: CLIENT, challenge: await s256(verifier), action: "selection-widen", desktopId: p.desktop.desktopId, deviceId: p.device.deviceId, ...over };
  return { res: await appCall(p, "/api/app/actions/start", body), verifier };
}
export const MONO = { action: "mono-full-access", monoId: "mono-1" };
export async function readyAction(p: Phone, over: Record<string, unknown> = {}): Promise<Ready> {
  const { res, verifier } = await startAction(p, over);
  expect(res.status).toBe(200);
  return approved(p.user.key, { request: ((await res.json()) as { request: string }).request, verifier });
}
export const collect = (p: Pick<Phone, "app">, r: Ready, over: Record<string, string> = {}) => appCall(p, "/api/app/actions/exchange", exchangeBody(r, over));
export const TICKET_TABLES = ["selection_tickets", "mono_browser_tickets", "mono_reset_tickets", "device_approve_tickets", "terminal_tickets"];
export const ticketCount = async (userId: string) =>
  (await env.DB.prepare(`SELECT ${TICKET_TABLES.map((table) => `(SELECT count(*) FROM ${table} WHERE user_id = ?1)`).join(" + ")} AS n`).bind(userId).first<{ n: number }>())?.n;
export const spend = (p: Phone, kind: "selection-ticket" | "mono-browser-ticket" | "mono-reset-ticket" | "approve-ticket", body: unknown, deviceId = p.device.deviceId, token = p.desktop.token) =>
  tokenCall(`/api/desktop/grants/${deviceId}/${kind}`, token, json(body), room);

export async function noTicket(p: Phone, attempt: Promise<Response>, status = 404): Promise<void> {
  expect((await attempt).status).toBe(status);
  expect(await ticketCount(p.user.userId)).toBe(0);
}
