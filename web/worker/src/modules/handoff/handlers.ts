// App handoff (docs/app-handoff.md): the iPhone app starts a request, the user confirms it with a passkey on the server's
// page, and the app collects the result with a one-time code and its PKCE verifier. The page never has a session. The
// result is a session that is never fresh, or one of the existing single-use tickets.
import type { Handler } from "hono";
import {
  AppActionExchangeResponse,
  AppActionStartBody,
  AppHandoffApproveBody,
  AppHandoffApproveResponse,
  AppHandoffDescribeResponse,
  AppHandoffExchangeBody,
  AppHandoffOptionsResponse,
  AppHandoffRequestBody,
  AppHandoffStartBody,
  AppHandoffStartResponse,
  AppHandoffStatusResponse,
  APP_HANDOFF_ACTIONS,
  LoginVerifyResponse,
  type AppHandoffAction,
  type AppHandoffClient,
} from "@monoptah/protocol";
import type { Env } from "../../env.ts";
import { apiError, respond, type AppContext, type AppEnv } from "../../http.ts";
import { randomToken, sha256Hex, toBase64Url } from "../../lib/crypto.ts";
import { clientIp, identifierHash, ipHash } from "../../lib/ip.ts";
import { nowSeconds } from "../../lib/time.ts";
import { requireAuth } from "../../middleware/auth.ts";
import { auditStatement, PREVIOUS_CHANGED } from "../audit/audit.ts";
import { auditCounterRefused, findPasskey, parseTransports, PASSKEY_USE_APPLIED_SQL, passkeyUseParams, publicKeyBytes, UPDATE_PASSKEY_USE_SQL } from "../auth/login.ts";
import { APPROVE_TICKET_TTL_SECONDS, APPROVER_GRANT_SQL, CONTROL_GRANT_SQL, MONO_BROWSER_TICKET_TTL_SECONDS, MONO_RESET_TICKET_TTL_SECONDS, OWN_DESKTOP_SQL, PENDING_TARGET_SQL, SELECTION_TICKET_TTL_SECONDS } from "../grants/handlers.ts";
import { buildAuthenticationOptions, verifyAuthentication } from "../passkeys/webauthn.ts";
import { auditBreach, consume, LIMITS, rateLimitKey } from "../ratelimit/index.ts";
import { actionOn, handoffFeatures } from "./gate.ts";
import { closeSessionSockets, createSession, currentSessionHash, deleteSessionStatement, SESSION_CREATED_SQL } from "../sessions/session.ts";

/** How long a request waits for its approval, seconds. */
export const HANDOFF_REQUEST_TTL_SECONDS = 300;
/** How long the code of an approved request lives, seconds: also the age limit of the passkey check behind a ticket. */
export const HANDOFF_CODE_TTL_SECONDS = 60;
/** The stored user agent of the session, a constant: the caller's own text could name a browser. */
export const HANDOFF_USER_AGENTS: Record<AppHandoffClient, string> = { "zptah-ios": "zptah iPhone app" };

export const DELETE_EXPIRED_HANDOFFS_SQL = "DELETE FROM app_handoffs WHERE expires_at <= ?";
/** `mono_id` holds the target of the action, whatever it is: a Mono, the device to confirm or a vault entry. */
export const INSERT_HANDOFF_SQL =
  "INSERT INTO app_handoffs (request_hash, client, challenge, action, user_id, session_hash, desktop_id, device_id, mono_id, created_at, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)";
/** A request that still waits for its approval. Every other state answers like an unknown one. Binds: request hash, now. */
const OPEN = "request_hash = ? AND code_hash IS NULL AND expires_at > ?";
export const DESCRIBE_HANDOFF_SQL = `SELECT h.client, h.action, h.mono_id, h.expires_at, d.name AS desktop_name, dv.name AS device_name, dv.fingerprint AS device_fingerprint, t.name AS target_name, t.fingerprint AS target_fingerprint FROM app_handoffs h LEFT JOIN desktops d ON d.id = h.desktop_id LEFT JOIN devices dv ON dv.id = h.device_id LEFT JOIN devices t ON h.action = 'device-confirm' AND t.id = h.mono_id AND t.user_id = h.user_id WHERE h.${OPEN}`;
export const SET_HANDOFF_CHALLENGE_SQL = `UPDATE app_handoffs SET webauthn_challenge = ? WHERE ${OPEN}`;
export const OPEN_HANDOFF_SQL = `SELECT action, user_id, webauthn_challenge FROM app_handoffs WHERE ${OPEN}`;
/** Takes the WebAuthn challenge out: only one approval attempt gets it, whether it succeeds or not. */
export const TAKE_HANDOFF_CHALLENGE_SQL = "UPDATE app_handoffs SET webauthn_challenge = NULL WHERE request_hash = ? AND webauthn_challenge = ?";
/** Runs right after `UPDATE_PASSKEY_USE_SQL`. Binds: code hash, user, passkey, code expiry, request hash, now, user, user. */
export const APPROVE_HANDOFF_SQL = `UPDATE app_handoffs SET code_hash = ?, user_id = ?, passkey_id = ?, expires_at = ? WHERE ${PASSKEY_USE_APPLIED_SQL} AND ${OPEN} AND (user_id IS NULL OR user_id = ?) AND EXISTS (SELECT 1 FROM users WHERE id = ? AND status = 'active')`;

export const SIGN_IN_USER_SQL =
  "SELECT u.id, u.handle, u.display_name, u.role, h.passkey_id FROM app_handoffs h JOIN users u ON u.id = h.user_id WHERE h.code_hash = ? AND h.action = 'sign-in'";
/** The first call with the right code uses it up, whatever else is wrong with that call. */
export const USE_SIGN_IN_CODE_SQL = "UPDATE app_handoffs SET used_at = ? WHERE code_hash = ? AND used_at IS NULL AND action = 'sign-in'";
export const USE_ACTION_CODE_SQL = "UPDATE app_handoffs SET used_at = ? WHERE code_hash = ? AND used_at IS NULL AND action <> 'sign-in'";
/**
 * True only right after one of the two statements above used the code in this batch, and when everything the code is bound
 * to is right. Binds: code hash, request hash, client, S256(verifier), now.
 */
const CODE_VALID =
  "changes() > 0 AND EXISTS (SELECT 1 FROM app_handoffs h JOIN users u ON u.id = h.user_id AND u.status = 'active' JOIN passkeys p ON p.id = h.passkey_id AND p.user_id = h.user_id WHERE h.code_hash = ? AND h.request_hash = ? AND h.client = ? AND h.challenge = ? AND h.expires_at > ?";
export const SIGN_IN_VALID_SQL = `${CODE_VALID} AND h.action = 'sign-in')`;
/** Also: started by this very session, and the computer and the Control grant are still there. */
const ACTION_OF_SESSION = `${CODE_VALID} AND h.action = ? AND h.user_id = ? AND h.session_hash = ?) AND EXISTS (${OWN_DESKTOP_SQL})`;
export const ACTION_VALID_SQL = `${ACTION_OF_SESSION} AND EXISTS (${CONTROL_GRANT_SQL})`;
/** The same for confirming a device: as in the web app any confirmed device may ask, and the other one must still wait. */
export const DEVICE_CONFIRM_VALID_SQL = `${ACTION_OF_SESSION} AND EXISTS (${APPROVER_GRANT_SQL}) AND EXISTS (${PENDING_TARGET_SQL})`;
export const ACTION_TARGET_SQL = "SELECT action, desktop_id, device_id, mono_id FROM app_handoffs WHERE code_hash = ? AND action <> 'sign-in'";
export const MINT_SELECTION_TICKET_SQL = `INSERT INTO selection_tickets (token_hash, user_id, desktop_id, device_id, created_at, expires_at) SELECT ?, ?, ?, ?, ?, ? WHERE ${ACTION_VALID_SQL}`;
const mintMonoTicketSql = (table: "mono_browser_tickets" | "mono_reset_tickets"): string =>
  `INSERT INTO ${table} (token_hash, user_id, desktop_id, device_id, mono_id, created_at, expires_at) SELECT ?, ?, ?, ?, ?, ?, ? WHERE ${ACTION_VALID_SQL}`;
export const MINT_MONO_TICKET_SQL = mintMonoTicketSql("mono_browser_tickets");
export const MINT_RESET_TICKET_SQL = mintMonoTicketSql("mono_reset_tickets");
export const MINT_APPROVE_TICKET_SQL = `INSERT INTO device_approve_tickets (token_hash, user_id, desktop_id, device_id, target_device_id, decision, created_at, expires_at) SELECT ?, ?, ?, ?, ?, 'confirm', ?, ? WHERE ${DEVICE_CONFIRM_VALID_SQL}`;

/** The existing ticket an action ends in. */
type TicketKind = "selection" | "mono-browser" | "mono-reset" | "device-approve";
const TICKET_OF: Record<AppHandoffAction, TicketKind> = {
  "selection-widen": "selection",
  "mono-full-access": "mono-browser",
  "mono-reset": "mono-reset",
  "mono-reset-files": "mono-reset",
  "mono-delete": "mono-reset",
  "mono-browser-on": "mono-browser",
  "mono-browser-profile": "mono-browser",
  "mono-browser-act": "mono-browser",
  "mono-browser-full-auto": "mono-browser",
  "mono-browser-unblock": "mono-browser",
  "mono-browser-allow": "mono-browser",
  "mono-browser-any-site": "mono-browser",
  "device-confirm": "device-approve",
  "vault-value": "mono-browser",
  "vault-site": "mono-browser",
  "vault-value-site": "mono-browser",
  "vault-remove": "mono-browser",
  "vault-reveal": "mono-browser",
};
/**
 * What a Mono ticket is bound to: the Mono, or `delete:<id>`, which the desktop asks for before it deletes one, so a reset
 * ticket never deletes. For the vault the desktop asks for the word `vault` and names no entry (docs/app-handoff.md "Limits").
 */
const scopeOf = (action: AppHandoffAction, target: string | null): string | null =>
  action === "mono-delete" ? `delete:${target}` : APP_HANDOFF_ACTIONS[action].target === "entry" ? "vault" : target;
/** Each kind keeps the lifetime, allowance and audit action that a ticket from the web app has. */
const TICKETS = {
  selection: { ttl: SELECTION_TICKET_TTL_SECONDS, limit: null, audit: "selection.ticket" },
  "mono-browser": { ttl: MONO_BROWSER_TICKET_TTL_SECONDS, limit: "mono-browser-ticket", audit: "mono.browser.ticket" },
  "mono-reset": { ttl: MONO_RESET_TICKET_TTL_SECONDS, limit: "mono-reset-ticket", audit: "mono.reset.ticket" },
  "device-approve": { ttl: APPROVE_TICKET_TTL_SECONDS, limit: "approve-ticket", audit: "device.approve.ticket" },
} as const satisfies Record<TicketKind, unknown>;

const invalid = (c: AppContext): Response => apiError(c, 400, "invalid", "Invalid request");
/** Unknown, expired, approved and used requests are one answer, so nobody learns which it was or who approved it. */
const gone = (c: AppContext): Response => apiError(c, 404, "not_found", "This request expired or was already used");
const bodyOf = (c: AppContext): Promise<unknown> => c.req.json().catch(() => null);

/** The PKCE S256 challenge of a verifier (RFC 7636): base64url of the SHA-256 of its ASCII text. */
export async function s256(verifier: string): Promise<string> {
  return toBase64Url(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier))));
}

interface NewHandoff {
  client: AppHandoffClient;
  challenge: string;
  action: "sign-in" | AppHandoffAction;
  userId?: string;
  sessionHash?: string;
  desktopId?: string;
  deviceId?: string;
  /** A Mono, the device to confirm or a vault entry. */
  target?: string;
}

async function store(env: Pick<Env, "DB">, input: NewHandoff): Promise<{ request: string; expiresAt: number }> {
  const request = randomToken(32);
  const now = nowSeconds();
  const expiresAt = now + HANDOFF_REQUEST_TTL_SECONDS;
  await env.DB.batch([
    // A self-hosted copy may run without the daily cleanup, so old requests also go here.
    env.DB.prepare(DELETE_EXPIRED_HANDOFFS_SQL).bind(now),
    env.DB.prepare(INSERT_HANDOFF_SQL).bind(
      await sha256Hex(request),
      input.client,
      input.challenge,
      input.action,
      input.userId ?? null,
      input.sessionHash ?? null,
      input.desktopId ?? null,
      input.deviceId ?? null,
      input.target ?? null,
      now,
      expiresAt,
    ),
  ]);
  return { request, expiresAt };
}

/** `GET /api/auth/app`: how the app learns that this server has the feature (a 404 otherwise). */
export const status: Handler<AppEnv> = (c) => respond(c, AppHandoffStatusResponse, { enabled: true, features: handoffFeatures(c.env) });

export const startSignIn: Handler<AppEnv> = async (c) => {
  const body = AppHandoffStartBody.safeParse(await bodyOf(c));
  if (!body.success) return invalid(c);
  return respond(c, AppHandoffStartResponse, await store(c.env, { ...body.data, action: "sign-in" }));
};

/** Counts a call of the signed-in user, or returns the 429. */
async function limitUser(c: AppContext, group: "app-action" | "mono-browser-ticket" | "mono-reset-ticket" | "approve-ticket", userId: string): Promise<Response | null> {
  const spec = LIMITS[group];
  const limit = await consume(c.env, rateLimitKey(group, "user", await identifierHash(c.env, "user", userId)), spec.limit, spec.windowSeconds);
  if (limit.ok) return null;
  if (limit.firstBreach) await auditBreach(c, group, spec, userId);
  c.header("Retry-After", String(limit.retryAfter));
  return apiError(c, 429, "rate_limited", "Too many requests");
}

export const startAction: Handler<AppEnv> = async (c) => {
  const { user, session } = requireAuth(c);
  const body = AppActionStartBody.safeParse(await bodyOf(c));
  if (!body.success) return invalid(c);
  const { client, challenge, action, desktopId, deviceId, monoId, targetDeviceId, entryId } = body.data;
  if (!actionOn(c.env, action)) return apiError(c, 403, "forbidden", "This server does not take this from the app");
  if ((await c.env.DB.prepare(OWN_DESKTOP_SQL).bind(desktopId, user.id).first()) === null) return apiError(c, 404, "not_found", "Not found");
  if (targetDeviceId === undefined) {
    if ((await c.env.DB.prepare(CONTROL_GRANT_SQL).bind(desktopId, deviceId, user.id).first()) === null) return apiError(c, 403, "forbidden", "This device does not have Control access to this desktop");
  } else {
    if ((await c.env.DB.prepare(APPROVER_GRANT_SQL).bind(desktopId, deviceId, user.id).first()) === null) return apiError(c, 403, "forbidden", "This device is not confirmed on this desktop");
    if ((await c.env.DB.prepare(PENDING_TARGET_SQL).bind(desktopId, targetDeviceId, user.id).first()) === null) return apiError(c, 404, "not_found", "Pending device not found");
  }
  const limited = await limitUser(c, "app-action", user.id);
  if (limited) return limited;
  return respond(c, AppHandoffStartResponse, await store(c.env, { client, challenge, action, desktopId, deviceId, target: monoId ?? targetDeviceId ?? entryId, userId: user.id, sessionHash: session.idHash }));
};

interface DescribeRow {
  client: AppHandoffClient;
  action: "sign-in" | AppHandoffAction;
  mono_id: string | null;
  expires_at: number;
  desktop_name: string | null;
  device_name: string | null;
  device_fingerprint: string | null;
  target_name: string | null;
  target_fingerprint: string | null;
}

/** What the page shows before the user confirms. No account data: the reader may not be who started the request. */
export const describeRequest: Handler<AppEnv> = async (c) => {
  const body = AppHandoffRequestBody.safeParse(await bodyOf(c));
  if (!body.success) return invalid(c);
  const row = await c.env.DB.prepare(DESCRIBE_HANDOFF_SQL).bind(await sha256Hex(body.data.request), nowSeconds()).first<DescribeRow>();
  if (!row || !actionOn(c.env, row.action)) return gone(c);
  const target = row.action === "sign-in" ? "none" : APP_HANDOFF_ACTIONS[row.action].target;
  return respond(c, AppHandoffDescribeResponse, {
    client: row.client,
    action: row.action,
    expiresAt: row.expires_at,
    desktopName: row.desktop_name,
    deviceName: row.device_name,
    deviceFingerprint: row.device_fingerprint,
    monoId: target === "mono" ? row.mono_id : null,
    entryId: target === "entry" ? row.mono_id : null,
    targetName: row.target_name,
    targetFingerprint: row.target_fingerprint,
  });
};

/** A discoverable ceremony, like login: the account's credential ids are never listed. A new call replaces the challenge. */
export const options: Handler<AppEnv> = async (c) => {
  const body = AppHandoffRequestBody.safeParse(await bodyOf(c));
  if (!body.success) return invalid(c);
  const requestHash = await sha256Hex(body.data.request);
  const open = await c.env.DB.prepare(OPEN_HANDOFF_SQL).bind(requestHash, nowSeconds()).first<{ action: DescribeRow["action"] }>();
  if (!open || !actionOn(c.env, open.action)) return gone(c);
  const built = await buildAuthenticationOptions(c.env);
  const set = await c.env.DB.prepare(SET_HANDOFF_CHALLENGE_SQL).bind(built.challenge, requestHash, nowSeconds()).run();
  if (set.meta.changes !== 1) return gone(c);
  return respond(c, AppHandoffOptionsResponse, { options: { ...built } });
};

export const approve: Handler<AppEnv> = async (c) => {
  const body = AppHandoffApproveBody.safeParse(await bodyOf(c));
  if (!body.success) return invalid(c);
  const requestHash = await sha256Hex(body.data.request);
  const open = await c.env.DB.prepare(OPEN_HANDOFF_SQL).bind(requestHash, nowSeconds()).first<{ action: DescribeRow["action"]; user_id: string | null; webauthn_challenge: string | null }>();
  if (!open || !actionOn(c.env, open.action)) return gone(c);
  if (open.webauthn_challenge === null) return invalid(c);
  const taken = await c.env.DB.prepare(TAKE_HANDOFF_CHALLENGE_SQL).bind(requestHash, open.webauthn_challenge).run();
  if (taken.meta.changes !== 1) return invalid(c);

  const failed = (): Response => apiError(c, 401, "unauthorized", "The passkey was not accepted");
  const passkey = await findPasskey(c, body.data.response.id);
  if (!passkey) return failed();
  const result = await verifyAuthentication(
    c.env,
    body.data.response,
    open.webauthn_challenge,
    { id: passkey.id, publicKey: publicKeyBytes(passkey), counter: passkey.counter, transports: parseTransports(passkey.transports) },
    passkey.user_id,
  );
  if (!result.ok && result.reason === "invalid") return failed();
  const now = nowSeconds();
  const refused = async (): Promise<Response> => {
    await auditCounterRefused(c, { passkeyId: passkey.id, userId: passkey.user_id, ipHash: await ipHash(c.env, clientIp(c.req.raw)), now });
    return failed();
  };
  if (!result.ok) return refused();
  if (passkey.status === "blocked") return apiError(c, 403, "blocked", "Account blocked");
  // Told only to someone who holds a valid passkey here.
  if (open.user_id !== null && open.user_id !== passkey.user_id) return apiError(c, 403, "forbidden", "This passkey belongs to another account");
  // One approval gives at most one ticket, so there are no more of a kind than today. Counted after the passkey: a
  // session alone must not use the allowance up.
  const group = open.action === "sign-in" ? null : TICKETS[TICKET_OF[open.action]].limit;
  const limited = group ? await limitUser(c, group, passkey.user_id) : null;
  if (limited) return limited;

  const code = randomToken(32);
  const results = await c.env.DB.batch([
    c.env.DB.prepare(UPDATE_PASSKEY_USE_SQL).bind(...passkeyUseParams(result.newCounter, result.backedUp, now, passkey.id)),
    c.env.DB.prepare(APPROVE_HANDOFF_SQL).bind(await sha256Hex(code), passkey.user_id, passkey.id, now + HANDOFF_CODE_TTL_SECONDS, requestHash, now, passkey.user_id, passkey.user_id),
  ]);
  if ((results[0]?.meta.changes ?? 0) === 0) return refused();
  if ((results[1]?.meta.changes ?? 0) === 0) return gone(c);
  return respond(c, AppHandoffApproveResponse, { code });
};

interface SignInRow {
  id: string;
  handle: string;
  display_name: string;
  role: "user" | "admin";
  passkey_id: string;
}

/** The app collects its session. It is never fresh: whatever needs a recent passkey check still needs one. */
export const exchangeSignIn: Handler<AppEnv> = async (c) => {
  const body = AppHandoffExchangeBody.safeParse(await bodyOf(c));
  if (!body.success) return invalid(c);
  const { client, request, code, verifier } = body.data;
  const codeHash = await sha256Hex(code);
  const user = await c.env.DB.prepare(SIGN_IN_USER_SQL).bind(codeHash).first<SignInRow>();
  if (!user) return gone(c);

  const now = nowSeconds();
  const previous = await currentSessionHash(c.env, c.req.raw);
  const session = await createSession(c.env, {
    userId: user.id,
    amr: "passkey",
    userAgent: HANDOFF_USER_AGENTS[client],
    reauthAt: null,
    now,
    when: { sql: SIGN_IN_VALID_SQL, params: [codeHash, await sha256Hex(request), client, await s256(verifier), now] },
  });
  const created = { sql: SESSION_CREATED_SQL, params: [session.idHash] };
  const results = await c.env.DB.batch([
    c.env.DB.prepare(USE_SIGN_IN_CODE_SQL).bind(now, codeHash),
    session.statement,
    ...(previous ? [deleteSessionStatement(c.env, previous.userId, previous.idHash, created)] : []),
    auditStatement(
      c.env,
      {
        action: "account.login",
        meta: { passkeyId: user.passkey_id, ipHash: await ipHash(c.env, clientIp(c.req.raw)), client },
        actorUserId: user.id,
        targetType: "user",
        targetId: user.id,
        ts: now,
      },
      created,
    ),
  ]);
  if ((results[1]?.meta.changes ?? 0) === 0) return gone(c);
  if (previous) await closeSessionSockets(c.env, previous.userId, [previous.idHash]);
  c.header("Set-Cookie", session.cookie, { append: true });
  return respond(c, LoginVerifyResponse, { user: { id: user.id, handle: user.handle, displayName: user.display_name, role: user.role } });
};

/** The app collects the ticket of an approved action: the same ticket, with the same rules, that a re-auth in the web app gives. */
export const exchangeAction: Handler<AppEnv> = async (c) => {
  const { user, session } = requireAuth(c);
  const body = AppHandoffExchangeBody.safeParse(await bodyOf(c));
  if (!body.success) return invalid(c);
  const { client, request, code, verifier } = body.data;
  const codeHash = await sha256Hex(code);
  const target = await c.env.DB.prepare(ACTION_TARGET_SQL).bind(codeHash).first<{ action: AppHandoffAction; desktop_id: string; device_id: string; mono_id: string | null }>();
  if (!target || !actionOn(c.env, target.action)) return gone(c);

  const { action, desktop_id: desktopId, device_id: deviceId, mono_id: targetId } = target;
  const kind = TICKET_OF[action];
  const ticket = randomToken(32);
  const ticketHash = await sha256Hex(ticket);
  const now = nowSeconds();
  const expiresAt = now + TICKETS[kind].ttl;
  const valid = [codeHash, await sha256Hex(request), client, await s256(verifier), now, action, user.id, session.idHash, desktopId, user.id, desktopId, deviceId, user.id];
  const mint =
    kind === "selection"
      ? c.env.DB.prepare(MINT_SELECTION_TICKET_SQL).bind(ticketHash, user.id, desktopId, deviceId, now, expiresAt, ...valid)
      : kind === "device-approve"
      ? c.env.DB.prepare(MINT_APPROVE_TICKET_SQL).bind(ticketHash, user.id, desktopId, deviceId, targetId, now, expiresAt, ...valid, desktopId, targetId, user.id)
      : c.env.DB.prepare(kind === "mono-reset" ? MINT_RESET_TICKET_SQL : MINT_MONO_TICKET_SQL).bind(ticketHash, user.id, desktopId, deviceId, scopeOf(action, targetId), now, expiresAt, ...valid);
  const results = await c.env.DB.batch([
    c.env.DB.prepare(USE_ACTION_CODE_SQL).bind(now, codeHash),
    mint,
    auditStatement(
      c.env,
      // As the web app's route writes it: about the device that is decided on.
      kind === "device-approve"
        ? { action: "device.approve.ticket", actorUserId: user.id, targetType: "grant", targetId: targetId ?? "", meta: { deviceId, targetDeviceId: targetId ?? "", desktopId, decision: "confirm", handoff: action }, ts: now }
        : { action: TICKETS[kind].audit, actorUserId: user.id, targetType: "grant", targetId: deviceId, meta: { deviceId, desktopId, handoff: action }, ts: now },
      PREVIOUS_CHANGED,
    ),
  ]);
  if ((results[1]?.meta.changes ?? 0) === 0) return gone(c);
  return respond(c, AppActionExchangeResponse, { action, ticket, expiresAt });
};
