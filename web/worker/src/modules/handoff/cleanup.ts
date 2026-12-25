import { RETENTION, runCleanupQueries, type Cleanup, type CleanupQuery } from "../cleanup.ts";

/** Requests past their expiry. Uses `app_handoffs_expires_at_idx`. */
export const CLEANUP_QUERIES: readonly CleanupQuery[] = [
  { name: "app_handoffs", sql: "DELETE FROM app_handoffs WHERE expires_at < ?1", bind: (now) => [now - RETENTION.appHandoffs] },
];

export const cleanup: Cleanup = (env, now) => runCleanupQueries(env.DB, CLEANUP_QUERIES, now);
