import { MockDesktop } from "@monoptah/mock-desktop";
import { describe, expect, it } from "vitest";
import { DEMO_MONO, replyPlan, scriptReplies, seedDemo } from "./demoWorld";

function makeWorld() {
  const desktop = new MockDesktop({ desktopId: "demo", name: "MacBook Pro", now: () => Date.now() });
  seedDemo(desktop);
  const timers: Array<{ run: () => void; at: number }> = [];
  const scheduler = { setTimeout: (run: () => void, at: number) => timers.push({ run, at }) };
  scriptReplies(desktop.world, scheduler);
  const flush = () => {
    for (const t of timers.sort((a, b) => a.at - b.at).splice(0)) t.run();
  };
  return { world: desktop.world, flush, timers };
}

const texts = (turn: { items: Array<{ type: string }> } | undefined) => (turn?.items ?? []).filter((i) => i.type === "text").map((i) => (i as unknown as { text: string }).text);

describe("the landing demo world", () => {
  it("dresses the fixtures with demo names and per-harness model names", () => {
    const { world: w } = makeWorld();
    const world = w;
    expect(world.projects().map((p) => p.name)).toContain("zptah-web");
    expect(world.monos().map((m) => m.name)).toEqual(expect.arrayContaining(["Scout", "Reviewer"]));
    const s = world.session("sess-local-1");
    expect(world.card(s).modelName).toBe("Claude Opus 5");
    expect(JSON.stringify(world.projects())).not.toMatch(/Example/);
  });

  it("streams a scripted reply to a sent message instead of the canned one", () => {
    const { world, flush, timers } = makeWorld();
    world.send("sess-local-1", "Add a health check");
    const s = world.session("sess-local-1");
    expect(s.busy).toBe(true);
    expect(JSON.stringify(s.turns)).not.toMatch(/Canned reply/);
    expect(timers.length).toBeGreaterThan(5);
    flush();
    const last = s.turns.at(-1);
    expect(s.busy).toBe(false);
    expect(last?.items.map((i) => i.type)).toEqual(["header", "work", "text"]);
    expect(texts(last)[0]).toMatch(/Add a health check/);
    expect(last?.completedAt).toBeTypeOf("number");
  });

  it("starts a new session that works, and answers an approval with PR ready", () => {
    const { world, flush } = makeWorld();
    const { sessionId } = world.startSession({ projectId: "proj-alpha", text: "Write docs" });
    flush();
    expect(texts(world.session(sessionId).turns.at(-1)).join(" ")).toMatch(/Write docs/);
    world.answerApproval("sess-local-approval", "41");
    flush();
    const s = world.session("sess-local-approval");
    expect(s.approvals).toEqual([]);
    expect(texts(s.turns.at(-1)).join(" ")).toMatch(/PR ready/);
  });

  it("lets a Mono delegate a session", () => {
    const { world, flush } = makeWorld();
    world.send(`mono:${DEMO_MONO}`, "Look at the flaky test");
    flush();
    expect(world.session(`mono:${DEMO_MONO}`).turns.at(-1)?.items.map((i) => i.type)).toEqual(["header", "text", "sessions"]);
  });

  it("plans only local steps (no network) with a short total time", () => {
    const total = replyPlan("x", "claude", "session").reduce((sum, step) => sum + step.wait, 0);
    expect(total).toBeLessThan(15_000);
  });
});

