// The scripted workspace of the landing page demo (web/landing, "Not a screenshot"). It dresses the in-browser
// MockDesktop of the dev preview (sessions/dev/mockLink.ts) as a believable workspace and makes it answer: a message
// sent from the composer, a new session, an approval or a Mono chat gets a scripted reply that streams in step by
// step (header, tool phases, text), as a real desktop would send it. Everything is local data: no account, no relay,
// no network, no secrets.
import { CHIEF_CONVERSATION, MONO_EMOJI_FIXTURE_MONO_ID, type MockDesktop } from "@monoptah/mock-desktop";

type World = MockDesktop["world"];
type SessionRecord = NonNullable<ReturnType<World["sessions"]["get"]>>;
type MockTurn = SessionRecord["turns"][number];
type Item = Record<string, unknown> & { type: string; id: string };

export const DEMO_PROJECT = "proj-alpha";
export const DEMO_MONO = MONO_EMOJI_FIXTURE_MONO_ID;

/** Display names of the harnesses the demo sessions use (the card's model name). */
const MODELS: Record<string, string> = { claude: "Claude Opus 5", codex: "GPT-5.5 Codex", cursor: "Composer 2.5", grok: "Grok 4.6", opencode: "OpenCode" };

interface Scheduler {
  setTimeout: (run: () => void, ms: number) => unknown;
}

/** One step of a scripted reply: mutates the live turn; `wait` is the pause before it in ms. */
interface Step {
  wait: number;
  run: (turn: MockTurn, s: SessionRecord) => void;
}

const items = (turn: MockTurn) => turn.items as unknown as Item[];

function seedTurns(id: string, at: number, user: string, reply: string, phases: Array<{ kind: string; title: string; steps: string[] }>, harness = "claude"): MockTurn[] {
  return [
    { id: `${id}-t1`, stampAt: at - 9 * 60_000, items: [{ type: "user", id: `${id}-u1`, text: user, at: at - 9 * 60_000 }] },
    {
      id: `${id}-t2`,
      stampAt: at - 9 * 60_000,
      completedAt: at - 6 * 60_000,
      durationMs: 3 * 60_000,
      footer: true,
      copyText: reply,
      items: [
        { type: "header", id: `${id}-h`, live: false, durationMs: 3 * 60_000, model: MODELS[harness] ?? harness, harness, entries: [] },
        { type: "work", id: `${id}-w`, live: false, phases: phases.map((p, i) => ({ id: `${id}-p${i}`, kind: p.kind, title: p.title, steps: p.steps.map((label, j) => ({ id: `${id}-p${i}s${j}`, label })) })) },
        { type: "text", id: `${id}-a1`, text: reply },
      ],
    } as unknown as MockTurn,
  ];
}

/** Renames the fixtures and fills the sessions with believable work. Call from the `seed` of `connectMockDesktop`. */
export function seedDemo(desktop: MockDesktop): void {
  const { world } = desktop;
  const at = world.now();
  const projects = world.projects() as unknown as Array<Record<string, unknown>>;
  Object.assign(projects[0]!, { name: "zptah-web", path: "~/code/zptah-web", machine: "MacBook Pro", color: "#7c5cff" });
  Object.assign(projects[1]!, { name: "api-gateway", path: "~/code/api-gateway", machine: "MacBook Pro", color: "#e0894a" });
  projects.push({ id: "proj-gamma", name: "mobile-app", path: "~/code/mobile-app", machine: "build-box (SSH)", branch: "main", color: "#2bb673", busy: true });
  const monos = world.monos() as unknown as Array<Record<string, unknown>>;
  Object.assign(monos[0]!, { name: "Scout", mascot: "frog", color: "#39c363", unread: 1, status: "idle", lastActiveAt: at - 4 * 60_000, lastMessage: "Triaged 6 new issues. 2 need you." });
  monos.push({ id: "mono-reviewer", name: "Reviewer", mascot: "robot", color: "#4f8cff", projectIds: ["proj-alpha", "proj-beta"], unread: 0, status: "working", lastActiveAt: at - 60_000, lastMessage: "Reviewing PR #212" });

  // Sessions the demo does not need (fixtures for other screens).
  for (const id of ["sess-mermaid-types", "sess-visual-controls", "sess-local-files", "sess-sandbox-stopped"]) world.sessions.delete(id);

  const edit = (id: string, patch: Partial<SessionRecord>, turns?: MockTurn[]) => {
    const s = world.sessions.get(id);
    if (!s) return;
    Object.assign(s, patch);
    if (turns) s.turns = turns;
  };
  edit(
    "sess-local-1",
    { title: "Rate-limit the public API", branch: "feat/rate-limit", harness: "claude" },
    seedTurns(
      "sess-local-1",
      at,
      "Add a token-bucket rate limit to the public API, 100 requests a minute per key. Tests too.",
      "Done. `take()` in **src/middleware/rateLimit.ts** keeps one bucket per API key and refills it from the clock.\n\n- 100 requests a minute per key, configurable in `src/config/limits.ts`\n- a `429` carries `Retry-After`\n- 6 new tests in `test/rateLimit.test.ts`, all green\n\nThe diff is **+106 -1** on `feat/rate-limit`. Want me to open the PR?",
      [
        { kind: "research", title: "Read 4 files", steps: ["src/middleware/index.ts", "src/config/limits.ts", "src/util/clock.ts", "test/helpers.ts"] },
        { kind: "edit", title: "Edited 3 files", steps: ["src/middleware/rateLimit.ts", "src/config/limits.ts", "test/rateLimit.test.ts"] },
        { kind: "run", title: "Ran the tests", steps: ["pnpm vitest run test/rateLimit.test.ts"] },
      ],
    ),
  );
  edit("sess-local-approval", { title: "Retry failed webhooks", branch: "eng-482-webhook-retries", harness: "codex", script: [] });
  const approval = world.sessions.get("sess-local-approval");
  if (approval) {
    approval.approvals = [{ requestId: "41", label: "Run a shell command", detail: "pnpm test --filter webhooks" }];
    approval.turns = [
      { id: "sess-local-approval-t1", stampAt: at - 120_000, items: [{ type: "user", id: "sess-local-approval-u1", text: "ENG-482: failed webhooks should retry with backoff instead of being dropped.", at: at - 120_000 }] },
      {
        id: "sess-local-approval-t2",
        stampAt: at - 110_000,
        items: [
          { type: "header", id: "sess-local-approval-h", live: true, startedAt: at - 110_000, model: MODELS["codex"], harness: "codex", waiting: "approval", entries: [] },
          { type: "work", id: "sess-local-approval-w", live: true, phases: [{ id: "a-p1", kind: "research", title: "Read 3 files", steps: [{ id: "a-s1", label: "src/queue/retry.ts" }, { id: "a-s2", label: "src/webhooks/dispatcher.ts" }, { id: "a-s3", label: "test/retry.test.ts" }] }, { id: "a-p2", kind: "edit", title: "Edited 2 files", steps: [{ id: "a-s4", label: "src/queue/retry.ts" }, { id: "a-s5", label: "src/webhooks/dispatcher.ts" }] }] },
          { type: "text", id: "sess-local-approval-a1", text: "Retries now back off exponentially with jitter. I want to run the webhook tests next." },
        ],
      } as unknown as MockTurn,
    ];
  }
  edit("sess-codespace-1", { title: "Upgrade to React 19 in a Codespace", branch: "chore/react-19", harness: "cursor" });
  edit("sess-codespace-starting", { title: "Profile cold start (Docker Sandbox)", branch: "perf/cold-start", harness: "grok" });
  edit("sess-remote-1", { title: "Fix the iOS build on build-box", branch: "fix/ios-build", harness: "opencode" });
  edit("sess-visuals", { title: "Chart the p95 latency", harness: "claude" });
  const folder = world.folders.find((f) => f.id === "folder-parser");
  if (folder) folder.name = "API hardening";

  const titles: Array<[string, string, string]> = [
    ["Write the release notes for 1.6", "claude", "docs/release-notes"],
    ["Fix the flaky sync test", "codex", "fix/sync-retry"],
    ["Add dark mode to the settings page", "cursor", "feat/settings-dark"],
    ["Investigate the memory leak in the worker", "grok", "main"],
    ["Document the plugin API", "opencode", "docs/plugin-api"],
    ["Paginate the sessions endpoint", "claude", "feat/paginate"],
  ];
  const base = world.sessions.get("sess-local-1");
  titles.forEach(([title, harness, branch], i) => {
    if (!base) return;
    const id = `sess-demo-${i}`;
    world.sessions.set(id, {
      ...base,
      id,
      title,
      harness,
      branch,
      projectId: i % 3 === 2 ? "proj-beta" : "proj-alpha",
      updatedAt: at - (i + 1) * 23 * 60_000,
      busy: i === 1,
      turns: seedTurns(id, at - (i + 1) * 23 * 60_000, title + ".", `Done: ${title.toLowerCase()}. The checks pass and the branch \`${branch}\` is ready for review.`, [{ kind: "research", title: "Read 3 files", steps: ["README.md", "src/index.ts", "package.json"] }, { kind: "run", title: "Ran the checks", steps: ["pnpm test"] }], harness),
      approvals: [],
      script: [],
    });
  });

  // The Mono chat: a short history, a delegated session and the Chief relay of the fixtures.
  const mono = world.sessions.get(`mono:${DEMO_MONO}`);
  if (mono) {
    mono.title = "Scout";
    mono.turns = [
      { id: "mono-t1", stampAt: at - 30 * 60_000, items: [{ type: "user", id: "mono-u1", text: "Morning! Anything new in the tracker?", at: at - 30 * 60_000 }] },
      {
        id: "mono-t2",
        stampAt: at - 29 * 60_000,
        completedAt: at - 28 * 60_000,
        durationMs: 60_000,
        items: [
          { type: "text", id: "mono-a1", text: "Morning! Six new issues since yesterday. I took the webhook one myself and started a session with a goal: **retries with backoff, tests green**. Two need you: a pricing question and a flaky test on `main`." },
          { type: "sessions", id: "mono-s1", sessions: [{ id: "sess-local-approval", projectId: "proj-alpha", project: "zptah-web", title: "Retry failed webhooks", harness: "codex", state: "input" }] },
        ],
      } as unknown as MockTurn,
    ];
  }
  const chief = world.sessions.get(CHIEF_CONVERSATION);
  if (chief) chief.turns = [];
  for (const p of world.chief.proposals) {
    if (p.project === "Example Alpha") (p as { project: string }).project = "zptah-web";
    if (p.sessionTitle === "Run the example checks") (p as { sessionTitle: string }).sessionTitle = "Retry failed webhooks";
    if (p.sessionTitle === "Fix the example parser") (p as { sessionTitle: string }).sessionTitle = "Rate-limit the public API";
    if (p.sessionTitle === "Write the example report") (p as { sessionTitle: string }).sessionTitle = "Write the release notes for 1.6";
    if (p.route.type === "viaMono") Object.assign(p.route, { monoName: "Scout" });
  }

  // The card's model name follows the harness (the fixture card always says "Example Model One").
  const card = world.card.bind(world);
  world.card = (s) => ({ ...card(s), modelName: MODELS[s.harness] ?? s.harness });
}

/** A short reply plan for `text`: header, tool phases that fill in one by one, then streamed text. */
export function replyPlan(text: string, harness: string, kind: "session" | "mono" | "approved"): Step[] {
  const topic = text.trim().replace(/\s+/g, " ").slice(0, 80) || "the task";
  const steps: Step[] = [];
  const now = () => Date.now();
  steps.push({
    wait: 300,
    run: (turn) => {
      items(turn).push({ type: "header", id: `${turn.id}-h`, live: true, startedAt: now(), model: MODELS[harness] ?? harness, harness, entries: [] });
    },
  });
  if (kind === "mono") {
    const answer = `On it. I'll start a session for “${topic}” with a goal and check back when it's done. I'll ping you on your phone if it needs a decision.`;
    steps.push(...streamText(answer));
    steps.push({
      wait: 500,
      run: (turn) => {
        items(turn).push({ type: "sessions", id: `${turn.id}-s`, sessions: [{ id: "sess-demo-1", projectId: "proj-alpha", project: "zptah-web", title: topic.slice(0, 60), harness: "claude", state: "working" }] });
      },
    });
    return steps;
  }
  const phases =
    kind === "approved"
      ? [{ kind: "run", title: "Ran the tests", steps: ["pnpm test --filter webhooks", "14 passed"] }]
      : [
          { kind: "research", title: "Read 4 files", steps: ["README.md", "src/index.ts", "src/routes/api.ts", "test/api.test.ts"] },
          { kind: "edit", title: "Edited 2 files", steps: ["src/routes/api.ts", "test/api.test.ts"] },
          { kind: "run", title: "Ran the tests", steps: ["pnpm vitest run", "38 passed"] },
        ];
  phases.forEach((p, i) => {
    steps.push({
      wait: i === 0 ? 500 : 700,
      run: (turn) => {
        let work = items(turn).find((it) => it.type === "work") as (Item & { phases: unknown[] }) | undefined;
        if (!work) {
          work = { type: "work", id: `${turn.id}-w`, live: true, phases: [] };
          items(turn).push(work);
        }
        work.phases.push({ id: `${turn.id}-p${i}`, kind: p.kind, title: p.title, steps: [] });
      },
    });
    p.steps.forEach((label, j) =>
      steps.push({
        wait: 380,
        run: (turn) => {
          const work = items(turn).find((it) => it.type === "work") as (Item & { phases: Array<{ steps: unknown[] }> }) | undefined;
          work?.phases[work.phases.length - 1]?.steps.push({ id: `${turn.id}-p${i}s${j}`, label });
        },
      }),
    );
  });
  const answer =
    kind === "approved"
      ? "Thanks! **14 tests pass.** Failed webhooks now retry 5 times with exponential backoff and jitter, then land in the dead-letter queue.\n\nThe branch `eng-482-webhook-retries` is pushed. **PR ready** for review."
      : `Done: **${topic}**.\n\n- changed \`src/routes/api.ts\` and added two tests\n- \`pnpm vitest run\`: 38 passed\n\nThis ran in its own worktree, so your other sessions were not touched. Want me to open a PR?`;
  steps.push(...streamText(answer));
  return steps;
}

function streamText(answer: string): Step[] {
  const words = answer.split(/(?<= )/);
  const out: Step[] = [];
  for (let n = 3; n < words.length + 3; n += 3) {
    const part = words.slice(0, n).join("");
    out.push({
      wait: n === 3 ? 450 : 90,
      run: (turn) => {
        const list = items(turn);
        const text = list.find((it) => it.type === "text" && it.id === `${turn.id}-a`);
        if (text) text.text = part;
        else list.push({ type: "text", id: `${turn.id}-a`, text: part, streaming: true });
      },
    });
  }
  return out;
}

/** Runs `steps` on a new live turn of `sessionId`, notifying watchers after each one (through `world.advance`). */
export function playReply(world: World, sessionId: string, steps: Step[], timers: Scheduler = window): void {
  const s = world.sessions.get(sessionId);
  if (!s) return;
  const started = Date.now();
  const turn = { id: `${sessionId}-live-${started}`, stampAt: started, items: [] } as unknown as MockTurn;
  const push = (run: () => void) => {
    s.script.unshift(run);
    world.advance(sessionId);
  };
  push(() => {
    s.busy = true;
    s.turns.push(turn);
  });
  let at = 0;
  for (const step of steps) {
    at += step.wait;
    timers.setTimeout(() => push(() => step.run(turn, s)), at);
  }
  timers.setTimeout(
    () =>
      push(() => {
        for (const it of items(turn)) {
          if ("live" in it) it.live = false;
          if ("streaming" in it) delete it.streaming;
          if (it.type === "header") it.durationMs = Date.now() - started;
        }
        Object.assign(turn, { completedAt: Date.now(), durationMs: Date.now() - started, footer: true });
        s.busy = false;
        delete s.waiting;
      }),
    at + 300,
  );
}

/** Makes the world answer: sends, new sessions and approvals get a scripted streamed reply instead of the canned one. */
export function scriptReplies(world: World, timers: Scheduler = window): void {
  const send = world.send.bind(world);
  const start = world.startSession.bind(world);
  const approve = world.answerApproval.bind(world);
  const dropCanned = (s: SessionRecord) => {
    const last = s.turns.at(-1);
    if (last && (last.items as unknown as Item[]).some((it) => it.type === "text" && it.text === "Canned reply from the mock desktop.")) s.turns.pop();
  };
  world.send = (conversationId, text, wake) => {
    const result = send(conversationId, text, wake);
    const s = world.session(conversationId);
    if (s.pendingSend !== null) return result;
    dropCanned(s);
    const mono = conversationId.startsWith("mono:") || conversationId === CHIEF_CONVERSATION;
    playReply(world, conversationId, replyPlan(text, mono ? "claude" : s.harness, mono ? "mono" : "session"), timers);
    return result;
  };
  world.startSession = (params) => {
    const result = start(params);
    const s = world.session(result.sessionId);
    if (s.pendingSend === null) {
      dropCanned(s);
      s.branch = `task/${s.id.replace(/^sess-new-/, "")}`;
      playReply(world, s.id, replyPlan(params.text, s.harness, "session"), timers);
    }
    return result;
  };
  world.answerApproval = (conversationId, requestId) => {
    approve(conversationId, requestId);
    const s = world.session(conversationId);
    // The waiting turn of the seed carries on: its header stops waiting, then the run continues in a new turn.
    for (const turn of s.turns) for (const it of turn.items as unknown as Item[]) if (it.type === "header" && it.waiting) delete it.waiting;
    playReply(world, conversationId, replyPlan("", s.harness, "approved"), timers);
  };
}
