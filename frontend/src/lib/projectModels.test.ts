import { describe, expect, it } from "vitest";
import {
  cell,
  choices,
  overridden,
  rows,
  sameOverrides,
  setCell,
  type Overrides,
  type ProjectModelsData,
} from "./projectModels";

const data = (overrides: Overrides): ProjectModelsData => ({
  project: "o/r",
  revision: null,
  overrides,
  global: {
    types: { lead: { claude: "opus", local: "gw-1" }, team: { claude: null } },
    subagents: { qa: { claude: "sonnet", local: "gw-1" } },
  },
  harnesses: { claude: ["opus", "sonnet"], local: ["gw-1", "gw-2"] },
  types: [
    { key: "lead", label: "Lead", launchers: ["claude", "local"] },
    { key: "team", label: "Team", launchers: ["claude"] },
  ],
  subagents: ["qa"],
  history: [],
});
const none: Overrides = { types: {}, subagents: {} };

describe("project models", () => {
  it("a row per type over its launchers, then a row per subagent over every launcher", () => {
    expect(rows(data(none)).map((r) => [r.level, r.key, r.harnesses])).toEqual([
      ["types", "lead", ["claude", "local"]],
      ["types", "team", ["claude"]],
      ["subagents", "qa", ["claude", "local"]],
    ]);
  });

  it("the override wins; a cleared override is the global model again; no global is null, never a guess", () => {
    const d = data(none);
    const [lead, team, qa] = rows(d);
    const over = setCell(none, lead!, "claude", "sonnet");
    expect(cell(d, over, lead!, "claude")).toEqual({ global: "opus", override: "sonnet", effective: "sonnet" });
    const back = setCell(over, lead!, "claude", null);
    expect(cell(d, back, lead!, "claude")).toEqual({ global: "opus", override: null, effective: "opus" });
    expect(back).toEqual(none); // a key left with no override is dropped
    expect(cell(d, none, team!, "claude").effective).toBeNull();
    expect(cell(d, setCell(none, qa!, "local", "gw-2"), qa!, "local").effective).toBe("gw-2");
  });

  it("counts the overrides and compares forms whatever their key order", () => {
    const [lead, , qa] = rows(data(none));
    const a = setCell(setCell(none, lead!, "claude", "sonnet"), qa!, "local", "gw-2");
    const b = setCell(setCell(none, qa!, "local", "gw-2"), lead!, "claude", "sonnet");
    expect(overridden(a)).toBe(2);
    expect(sameOverrides(a, b)).toBe(true);
    expect(sameOverrides(a, none)).toBe(false);
  });

  it("the choices are the harness's ids, plus an override it no longer runs (shown, the save refuses it)", () => {
    const d = data({ types: { lead: { claude: "gone" } }, subagents: {} });
    const lead = rows(d)[0]!;
    expect(choices(d, "claude", cell(d, d.overrides, lead, "claude"))).toEqual(["opus", "sonnet", "gone"]);
    expect(choices(d, "local", cell(d, d.overrides, lead, "local"))).toEqual(["gw-1", "gw-2"]);
  });
});
