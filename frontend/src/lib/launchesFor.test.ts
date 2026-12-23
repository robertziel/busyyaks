// The page's launches narrowed to one board: a type that follows the lead gets the lead's launcher of THAT
// board — the Launch bar then locks the type's menu to it; no lead there → no follow.
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { describe, expect, it } from "vitest";
import { FlashProvider } from "../components/Flash";
import { Launch, launchesFor } from "../components/Launch";
import type { LaunchesData } from "../types";

const session = (s: string, type: string, project: string, launcher: string) => ({
  id: 1,
  session: s,
  socket: "default",
  project,
  type,
  launcher,
  agent: `claude-${s}`,
  launched_by: "op",
  launched: "2026-11-06T16:00:00+01:00",
  last_seen: null,
  ended: null,
  end_reason: null,
  lead_id: null,
  live: true,
  cards: 0,
});
const t = (key: string, follows: string | null) => ({
  key,
  label: key,
  launchers: [
    { key: "fullclaude", label: "fullclaude", kind: "claude_code" },
    { key: "localclaude", label: "localclaude", kind: "claude_code" },
  ],
  model: null,
  takes: [],
  max: null,
  max_per_project: null,
  prompt: true,
  running: 0,
  running_here: 0,
  under: follows,
  launchable: true,
  launch_label: null,
});
const all: LaunchesData = {
  types: [t("lead", null), t("team", "lead")],
  concurrency: {
    max_sessions: null,
    running: 2,
    free: null,
    types: {},
    sessions: [
      session("demo_app_teamlead", "lead", "demo_app", "localclaude"),
      session("busyyaks_teamlead", "lead", "busyyaks", "fullclaude"),
    ],
  },
  sessions_error: null,
};

describe("launchesFor", () => {
  it("a follower gets its board's lead launcher", () => {
    const team = launchesFor(all, "demo_app").types.find((x) => x.key === "team")!;
    expect(team.follows).toEqual({ type: "lead", session: "demo_app_teamlead", launcher: "localclaude" });
    expect(launchesFor(all, "busyyaks").types.find((x) => x.key === "team")!.follows).toEqual({
      type: "lead",
      session: "busyyaks_teamlead",
      launcher: "fullclaude",
    });
  });
  it("no lead on the board, or a type that follows nobody → no follow", () => {
    expect(launchesFor(all, "other_app").types.find((x) => x.key === "team")!.follows).toBeNull();
    expect(launchesFor(all, "demo_app").types.find((x) => x.key === "lead")!.follows).toBeNull();
  });
});

describe("Launch", () => {
  const first = (launcherError: string | null) =>
    renderToStaticMarkup(
      createElement(FlashProvider, null, createElement(Launch, { slug: "demo_app", launches: all, launcherError })),
    );
  it("draws every type's button in the first render: the row does not grow when the bar's data arrives", () => {
    // an empty first frame made Projects' Launch column 69px, then 288px
    expect(first(null).match(/class="ak-launch[ "]/g)).toHaveLength(all.types.length);
  });
  it("the launcher down: the first render says so too, never a button that looks ready", () => {
    expect(first("launcher socket: connection refused")).toContain("launcher socket: connection refused");
  });
});
