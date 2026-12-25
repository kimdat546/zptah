// The switch of the app handoff (docs/app-handoff.md) and what ends its open sign-ins. It imports no handler, so the
// session, recovery and admin modules can use it without a cycle.
import type { MiddlewareHandler } from "hono";
import type { Env } from "../../env.ts";
import { apiError, type AppEnv } from "../../http.ts";
import type { StatementCondition } from "../audit/audit.ts";
import { branchCte, MEMBERS } from "../admin/branch.ts";

/** Off unless `APP_HANDOFF` is exactly `on`. */
export function handoffOn(env: Pick<Env, "APP_HANDOFF">): boolean {
  return env.APP_HANDOFF === "on";
}

/** The paths of the handoff routes, for `app.use`. A pattern `/x/*` also matches `/x`. */
export const HANDOFF_PATHS = ["/api/auth/app/*", "/api/app/*"] as const;

/** While the feature is off its paths answer what an unknown path answers. Runs before every other check. */
export const handoffGate: MiddlewareHandler<AppEnv> = async (c, next) => {
  if (!handoffOn(c.env)) return apiError(c, 404, "not_found", "Not found");
  return next();
};

export const DELETE_APPROVED_SIGN_INS_SQL = "DELETE FROM app_handoffs WHERE user_id = ? AND action = 'sign-in'";
/** Binds root, admin (see admin/branch.ts). */
export const deleteBranchSignInsSql = (cascade: boolean): string =>
  `${branchCte(cascade)} DELETE FROM app_handoffs WHERE action = 'sign-in' AND user_id IN ${MEMBERS}`;

/**
 * For the batch that revokes sessions of a user: deletes the sign-ins that were approved but not collected, which would
 * otherwise become a session after it. Requests for an action go with their session row. Nothing while the feature is off.
 */
export function endApprovedSignIns(env: Pick<Env, "DB" | "APP_HANDOFF">, userId: string, when?: StatementCondition): D1PreparedStatement[] {
  if (!handoffOn(env)) return [];
  if (!when) return [env.DB.prepare(DELETE_APPROVED_SIGN_INS_SQL).bind(userId)];
  return [env.DB.prepare(`${DELETE_APPROVED_SIGN_INS_SQL} AND ${when.sql}`).bind(userId, ...when.params)];
}

/** The same for an admin block of a user or a branch. */
export function endBranchSignIns(env: Pick<Env, "DB" | "APP_HANDOFF">, cascade: boolean, rootId: string, adminId: string): D1PreparedStatement[] {
  return handoffOn(env) ? [env.DB.prepare(deleteBranchSignInsSql(cascade)).bind(rootId, adminId)] : [];
}
