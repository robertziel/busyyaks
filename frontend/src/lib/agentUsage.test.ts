// Agent usage: the URL ↔ filters, the API keys, the number formats, the chart's stacks and bars, the readout.
import { describe, expect, it } from "vitest";
import {
  barStep,
  bars,
  bucketLabel,
  cardHref,
  cardText,
  cleared,
  clearKey,
  dayOf,
  delta,
  drill,
  durationParts,
  exportUrl,
  filenameOf,
  gridStep,
  hitRate,
  keyChosen,
  NONE,
  rangeFault,
  regroupChoices,
  selectChange,
  selectValue,
  signed,
  CHART_GROUPS,
  compact,
  feedKey,
  feedScope,
  filterOfKey,
  filtered,
  filtersQuery,
  full,
  keyLabel,
  NO_FILTERS,
  OTHER,
  parseFilters,
  percent,
  readout,
  atLeast,
  badParams,
  axisTicks,
  heldFeed,
  latestBucket,
  listState,
  LIST_MAX,
  LIST_START,
  nextLimit,
  readView,
  stacks,
  summaryKey,
  swatchColour,
  type SeriesGroup,
  type Totals,
  scrollToShow,
  tellApart,
  type Summary,
} from "./agentUsage";

const q = (s: string) => new URLSearchParams(s);
const group = (key: string | null, output: (number | null)[], input = output.map(() => 0)): SeriesGroup => ({
  key,
  output,
  input,
  cache_read: output.map(() => 0),
  cache_write: output.map(() => 0),
  messages: output.map(() => 0),
  tool_calls: output.map(() => 0),
  unread: output.map(() => 0),
});

describe("filters ↔ URL", () => {
  it("an empty URL is the defaults and the defaults make an empty URL", () => {
    expect(parseFilters(q(""))).toEqual(NO_FILTERS);
    expect(filtersQuery(NO_FILTERS).toString()).toBe("");
  });
  it("round-trips every filter", () => {
    const f = {
      ...NO_FILTERS,
      hours: 168,
      group: "column" as const,
      metric: "cache_read" as const,
      type: "subagent:qa",
      project: "o/r",
      column: "In progress",
      model: "m-big",
      card: "42",
    };
    expect(parseFilters(filtersQuery(f))).toEqual(f);
    expect(filtered(f)).toBe(true);
    expect(filtered(cleared(f))).toBe(false);
  });
  it("drops what is not the page's own: a typed URL cannot reach the API", () => {
    expect(parseFilters(q("hours=5&group=nope&metric=x&type=a%20b&card=0&project=" + "p".repeat(300)))).toEqual({
      ...NO_FILTERS,
      project: "p".repeat(200),
    });
    expect(parseFilters(q("hours=720")).hours).toBe(720);
    expect(parseFilters(q("card=007")).card).toBe("");
    expect(parseFilters(q("type=subagent")).type).toBe("subagent");
  });
});

describe("API keys", () => {
  it("the summary asks for the window, the grouping and the filters; the feed for a page", () => {
    const f = { ...NO_FILTERS, hours: 168, group: "model" as const, type: "worker", project: "o/r" };
    expect(summaryKey(f)).toBe("/api/usage/summary?hours=168&type=worker&project=o%2Fr&group_by=model");
    expect(feedKey(f)).toBe("/api/usage?hours=168&type=worker&project=o%2Fr&limit=25");
    expect(feedKey(NO_FILTERS, 50)).toBe("/api/usage?hours=24&limit=50");
  });
});

describe("numbers", () => {
  it("an unknown count is a dash, never 0; a real 0 is 0", () => {
    expect(full(null, "en")).toBe("—");
    expect(compact(undefined, "en")).toBe("—");
    expect(percent(null, "en")).toBe("—");
    expect(full(0, "en")).toBe("0");
    expect(compact(0, "en")).toBe("0");
  });
  it("shows three significant digits, and never rounds a value under 1000", () => {
    expect(compact(2_043_000, "en")).toBe("2.04M");
    expect(compact(205_300, "en")).toBe("205K");
    expect(compact(1234, "en")).toBe("1.23K");
    expect(compact(999, "en")).toBe("999");
    expect(compact(1000, "en")).toBe("1K");
    expect(compact(0, "en")).toBe("0");
  });
  it("compacts in the UI locale and keeps the whole number for a title", () => {
    expect(compact(950, "en")).toBe("950");
    expect(compact(1_234_567, "en")).toBe("1.23M");
    expect(full(1_234_567, "en")).toBe("1,234,567");
    expect(percent(0.625, "en")).toBe("62.5%");
  });
});

describe("group keys", () => {
  it("the server's subagent words, a missing key and a card", () => {
    expect(keyLabel("type", "subagent:qa")).toEqual({ kind: "subagent", role: "qa" });
    expect(keyLabel("type", "subagent")).toEqual({ kind: "subagent", role: null });
    expect(keyLabel("type", "worker")).toEqual({ kind: "text", text: "worker" });
    expect(keyLabel("column", "subagent")).toEqual({ kind: "text", text: "subagent" });
    expect(keyLabel("card", 7)).toEqual({ kind: "text", text: "#7" });
    expect(keyLabel("project", null)).toEqual({ kind: "none" });
  });
  it("a row filters to its key; a model or a session without one cannot be filtered to", () => {
    expect(filterOfKey(NO_FILTERS, "type", "lead")).toEqual({ type: "lead", none: [] });
    expect(filterOfKey(NO_FILTERS, "card", 7)).toEqual({ card: "7", none: [] });
    expect(filterOfKey(NO_FILTERS, "model", null)).toBeNull();
    expect(filterOfKey(NO_FILTERS, "session", null)).toBeNull();
  });
  it("a card leads to its board only when the project is known", () => {
    expect(cardHref({ card: 7, project: "o/r" })).toBe("/projects/o/r?tab=board&card=7");
    expect(cardHref({ card: 7, project: null })).toBeNull();
    expect(cardHref({ card: null, project: "o/r" })).toBeNull();
  });
});

describe("the chart", () => {
  it("names the groups with the most and sums the rest into one other stack", () => {
    const many = Array.from({ length: CHART_GROUPS + 2 }, (_, i) => group(`g${i}`, [i + 1, 0]));
    const s = stacks(many, "output");
    expect(s).toHaveLength(CHART_GROUPS + 1);
    expect(s[0]).toMatchObject({ key: `g${CHART_GROUPS + 1}`, swatch: 0 });
    const other = s.at(-1)!;
    expect([other.key, other.swatch, other.values]).toEqual([OTHER, null, [1 + 2, 0]]);
  });
  it("a bucket nobody could read stays unknown; the other stack sums what was read and counts what was not", () => {
    const rest = [group("a", [5, null]), group("b", [null, null])];
    rest[0]!.unread = [0, 2];
    rest[1]!.unread = [1, 1];
    const many = [...rest, ...Array.from({ length: CHART_GROUPS }, (_, i) => group(`z${i}`, [9, 9]))];
    const s = stacks(many, "output");
    const other = s.at(-1)!;
    expect([other.key, other.values, other.unread]).toEqual([OTHER, [5, null], [1, 3]]);
    expect(s.find((x) => x.key === "z0")!.unread).toEqual([0, 0]);
  });
  it("folds the groups the server did not list into Other, also with fewer than 7 listed groups", () => {
    const zero = [0, 0];
    const rest = {
      input: zero,
      output: [4, null],
      cache_read: zero,
      cache_write: zero,
      messages: zero,
      tool_calls: zero,
      unread: [0, 2],
    };
    const s = stacks([group("a", [10, 5])], "output", rest);
    expect(s.map((x) => x.key)).toEqual(["a", OTHER]);
    expect(s[1]!.values).toEqual([4, null]);
    expect(s[1]!.unread).toEqual([0, 2]);
    const many = [...Array.from({ length: CHART_GROUPS + 1 }, (_, i) => group(`g${i}`, [i + 1, 0]))];
    const o = stacks(many, "output", rest).at(-1)!;
    expect(o.values).toEqual([1 + 4, 0]);
    expect(stacks([group("a", [1])], "output", null)).toHaveLength(1);
  });
  it("opens on the latest bucket anything ran in, else the last one", () => {
    const s = stacks([group("a", [3, 4, 0, 0]), group("b", [0, 1, 0, 0])], "output");
    expect(latestBucket(s, 4)).toBe(1);
    expect(latestBucket(stacks([group("a", [0, 0, 0])], "output"), 3)).toBe(2);
    expect(latestBucket(stacks([group("a", [0, 0, 7])], "output"), 3)).toBe(2);
    expect(latestBucket([], 0)).toBe(-1);
  });
  it("a swatch is a colour class only: the legend's size class never reaches a chart bar", () => {
    expect(swatchColour(0)).toBe("sw-blue");
    expect(swatchColour(null)).toBe("sw-other");
    for (const i of [0, 1, 2, 3, 4, 5, 6, null]) expect(swatchColour(i)).not.toMatch(/us-sw/);
  });
  it("a figure with unread rows is at least; a read one and an unknown one are not marked", () => {
    expect(atLeast("1.2k", 2)).toBe("≥1.2k");
    expect(atLeast("1.2k", 0)).toBe("1.2k");
    expect(atLeast("—", 3)).toBe("—");
  });
  it("draws one bar per bucket, stacked bottom up to the tallest, an unknown value without height", () => {
    const s = stacks([group("a", [10, 5, null]), group("b", [10, 0, 4])], "output");
    const { bars: b, max } = bars(s, 3, 300, 100);
    expect(max).toBe(20);
    expect(b).toHaveLength(3);
    expect(b[0]!.segments.map((x) => [x.height, x.y])).toEqual([
      [50, 50],
      [50, 0],
    ]);
    expect(b[1]!.segments).toHaveLength(1);
    expect(b[2]!.segments.map((x) => x.height)).toEqual([20]);
    expect(b[0]!.x).toBeLessThan(b[1]!.x);
    expect(b.every((x) => x.x >= 0 && x.x + x.width <= 300)).toBe(true);
  });
  it("a window with nothing in it draws nothing and has no peak", () => {
    const { bars: b, max } = bars(stacks([group("a", [0, 0])], "output"), 2, 300, 100);
    expect([max, b.flatMap((x) => x.segments)]).toEqual([0, []]);
  });
  it("reads out a bucket: the biggest first, nothing left out as 0, unknown named", () => {
    const s = stacks([group("a", [1]), group("b", [9]), group("c", [0]), group("d", [null])], "output");
    expect(readout(s, 0).map((r) => [s[r.stack]!.key, r.value])).toEqual([
      ["b", 9],
      ["a", 1],
      ["d", null],
    ]);
  });
  it("moves the selection with the arrows, Home and End, never off the chart", () => {
    expect(barStep(3, "ArrowLeft", 5)).toBe(2);
    expect(barStep(0, "ArrowLeft", 5)).toBe(0);
    expect(barStep(3, "ArrowRight", 5)).toBe(4);
    expect(barStep(4, "ArrowRight", 5)).toBe(4);
    expect(barStep(2, "Home", 5)).toBe(0);
    expect(barStep(2, "End", 5)).toBe(4);
    expect(barStep(2, "Tab", 5)).toBeNull();
    expect(barStep(0, "End", 0)).toBeNull();
  });
  it("labels a bucket by hour or by day in the locale", () => {
    const t = Date.UTC(2026, 11, 14, 10, 0) / 1000;
    expect(bucketLabel(t, 3600, "en")).toMatch(/Dec/);
    expect(bucketLabel(t, 3600, "en")).toMatch(/:/);
  });
  it("a day is named in UTC whatever the browser's zone: the Dec 14 UTC bar is Dec 14 west of UTC too", () => {
    const day = Date.UTC(2026, 11, 14, 0, 0) / 1000;
    expect(bucketLabel(day, 86_400, "en")).toBe("Dec 14 UTC");
    expect(bucketLabel(day, 86_400, "en", "America/Los_Angeles")).toBe("Dec 14 UTC");
    expect(bucketLabel(day, 86_400, "en", "Pacific/Auckland")).toBe("Dec 14 UTC");
  });
  it("an hour is the browser's: in a half-hour zone the UTC hour starts at :30", () => {
    const hour = Date.UTC(2026, 11, 14, 10, 0) / 1000;
    expect(bucketLabel(hour, 3600, "en", "Asia/Kolkata")).toMatch(/3:30|15:30/);
    expect(bucketLabel(hour, 3600, "en", "UTC")).toMatch(/10:00/);
  });
});

describe("the last read", () => {
  it("no pass yet is never; a clean pass is ok since ok_at", () => {
    expect(readView(null)).toEqual({ state: "never" });
    expect(readView(undefined)).toEqual({ state: "never" });
    expect(readView({ last_at: 9, ok_at: 8, generated_at: 7, error: null })).toEqual({ state: "ok", okAt: 8 });
  });
  it("a failed pass names why and since when, with the last good read beside it", () => {
    expect(readView({ last_at: 9, ok_at: 5, generated_at: 4, error: "launcher not reachable" })).toEqual({
      state: "failed",
      error: "launcher not reachable",
      lastAt: 9,
      okAt: 5,
    });
    expect(readView({ last_at: 9, ok_at: null, generated_at: null, error: "x" })).toMatchObject({ okAt: null });
  });
});

describe("the activity list", () => {
  const feed = (n: number, total = n) => ({ entries: Array.from({ length: n }, () => ({}) as never), total });
  it("starts at 25, grows by 25 and stops at 500", () => {
    expect([LIST_START, nextLimit(25), nextLimit(475), nextLimit(500)]).toEqual([25, 50, 500, 500]);
  });
  it("says all, more (an Older button) or capped (the newest 500, narrow the filters) — never a silent cut", () => {
    expect(listState(25, 25, 25)).toBe("all");
    expect(listState(25, 63, 25)).toBe("more");
    expect(listState(LIST_MAX, 700, LIST_MAX)).toBe("capped");
    expect(listState(LIST_MAX, LIST_MAX, LIST_MAX)).toBe("all");
  });
  it("keeps the rows on screen while the longer list loads or its refresh fails, for the same filters only", () => {
    const shown = feed(25, 63);
    const kept = { scope: "/api/usage?hours=24&limit=0", feed: shown };
    expect(heldFeed(undefined, kept, kept.scope)).toBe(shown);
    expect(heldFeed(undefined, kept, "/api/usage?hours=24&type=lead&limit=0")).toBeUndefined();
    expect(heldFeed(undefined, null, kept.scope)).toBeUndefined();
    const longer = feed(50, 63);
    expect(heldFeed(longer, kept, kept.scope)).toBe(longer);
  });
  it("the scope ignores the length: Older keeps its place, a filter starts over", () => {
    const f = { ...NO_FILTERS };
    expect(feedScope(f)).toBe(feedScope(f));
    expect(feedScope({ ...f, type: "lead" })).not.toBe(feedScope(f));
    expect(feedScope(f)).not.toContain("limit=25");
  });
});

describe("the chart's axis", () => {
  it("always labels the first and the last bucket, and some between where they fit", () => {
    for (const n of [1, 2, 7, 24, 30, 48, 90]) {
      const ticks = axisTicks(n);
      expect(ticks[0]).toBe(0);
      expect(ticks.at(-1)).toBe(n - 1);
      expect(ticks.length).toBeLessThanOrEqual(7);
      expect(ticks).toEqual([...new Set(ticks)].sort((a, b) => a - b));
    }
    expect(axisTicks(24)).toEqual([0, 5, 10, 15, 20, 23]);
    expect(axisTicks(7)).toEqual([0, 2, 4, 6]);
    expect(axisTicks(0)).toEqual([]);
  });
  it("never puts the last label on top of the one before it", () => {
    for (let n = 2; n <= 100; n++) {
      const t = axisTicks(n);
      const step = Math.ceil((n - 1) / 5);
      expect(t.at(-1)! - t.at(-2)!).toBeGreaterThanOrEqual(Math.min(step / 2, n - 1));
    }
  });
});

describe("an address the page does not know", () => {
  it("an absent parameter is the default, a known value is fine", () => {
    expect(badParams(q(""))).toEqual([]);
    expect(
      badParams(q("hours=168&group=model&metric=cache_read&type=subagent:qa&project=o/r&column=Doing&model=m&card=7")),
    ).toEqual([]);
    expect(parseFilters(q(""))).toEqual(NO_FILTERS);
  });
  it("every parameter that is there and wrong is named with its value", () => {
    const bad: [string, string][] = [
      ["group", "nothing"],
      ["hours", "13"],
      ["order", "size"],
      ["session", ""],
      ["none", "model"],
      ["hours", ""],
      ["metric", "cash"],
      ["card", "0"],
      ["card", "x1"],
      ["type", "a b"],
      ["project", ""],
      ["column", "x".repeat(201)],
      ["model", ""],
    ];
    for (const [name, value] of bad) {
      expect(badParams(q(`${name}=${encodeURIComponent(value)}`)), `${name}=${value}`).toEqual([
        { name, value: value.slice(0, 80) },
      ]);
    }
    expect(badParams(q("group=x&hours=1&card=2")).map((b) => b.name)).toEqual(["hours", "group"]);
    expect(badParams(q("unrelated=1"))).toEqual([]);
  });
});

describe("the new address parameters", () => {
  const f = {
    ...NO_FILTERS,
    from: "2026-12-01",
    to: "2026-12-07",
    group: "session" as const,
    metric: "tool_calls" as const,
    order: "top" as const,
    session: "abc",
    none: ["type" as const, "card" as const],
  };
  it("round-trips a range, the order, a session and none", () => {
    expect(filtersQuery(f).toString()).toBe(
      "from=2026-12-01&to=2026-12-07&group=session&metric=tool_calls&order=top&session=abc&none=type%2Ccard",
    );
    expect(parseFilters(filtersQuery(f))).toEqual(f);
    expect(badParams(filtersQuery(f))).toEqual([]);
    expect(parseFilters(q("hours=72")).hours).toBe(72);
    expect(filtersQuery({ ...NO_FILTERS, hours: 336 }).toString()).toBe("hours=336");
  });
  it("names the parameter of a range that is not one", () => {
    const names = (s: string) => badParams(q(s)).map((b) => b.name);
    expect(names("from=2026-12-01")).toEqual(["to"]);
    expect(names("to=2026-12-01")).toEqual(["from"]);
    expect(names("from=2026-02-30&to=2026-03-01")).toEqual(["from"]);
    expect(names("from=2026-12-02&to=2026-12-01")).toEqual(["from"]);
    expect(names("from=2026-01-01&to=2026-12-01")).toEqual(["from"]);
    expect(names("from=2026-12-01&to=2026-12-02&hours=24")).toEqual(["hours"]);
    expect(names("none=type&type=lead")).toEqual(["none"]);
    expect([rangeFault("2026-09-03", "2026-12-01"), rangeFault("2026-09-02", "2026-12-01")]).toEqual([null, "from"]);
    expect(parseFilters(q("from=2026-12-02&to=2026-12-01")).from).toBe("");
  });
  it("asks the API for the same window, filters, metric and order", () => {
    expect(summaryKey(f)).toBe(
      "/api/usage/summary?from=2026-12-01&to=2026-12-07&session=abc&none=type%2Ccard&group_by=session&metric=tool_calls",
    );
    expect(feedKey(f)).toContain("&order=top&metric=tool_calls&limit=25");
    expect(exportUrl({ ...NO_FILTERS, project: "o/r" }, "series", "xlsx")).toBe(
      "/api/usage/export?hours=24&project=o%2Fr&group_by=type&metric=output&order=recent&what=series&format=xlsx",
    );
  });
  it("takes the file name the server gives, and never a path", () => {
    expect(filenameOf('attachment; filename="agent-usage-groups-2026-12-01_2026-12-07.csv"')).toBe(
      "agent-usage-groups-2026-12-01_2026-12-07.csv",
    );
    expect([filenameOf(null), filenameOf("attachment"), filenameOf('attachment; filename="../x"')]).toEqual([
      null,
      null,
      null,
    ]);
  });
  it("moves over the export menu's grid with the arrows", () => {
    expect([gridStep(0, "ArrowRight", 3, 9), gridStep(1, "ArrowDown", 3, 9), gridStep(7, "ArrowUp", 3, 9)]).toEqual([
      1, 4, 4,
    ]);
    expect([gridStep(8, "ArrowDown", 3, 9), gridStep(0, "ArrowLeft", 3, 9), gridStep(0, "Tab", 3, 9)]).toEqual([
      8,
      0,
      null,
    ]);
  });
});

describe("drill", () => {
  it("a filter on the grouped dimension moves the grouping to the next one not filtered", () => {
    const byProject = { ...NO_FILTERS, group: "project" as const };
    expect(drill(byProject, { project: "o/r" }).group).toBe("card");
    expect(drill({ ...byProject, card: "3" }, { project: "o/r" }).group).toBe("type");
    expect(drill(NO_FILTERS, { type: "lead" }).group).toBe("model");
    expect(drill(NO_FILTERS, { none: ["type"] }).group).toBe("model");
    expect(drill({ ...NO_FILTERS, group: "session" }, { session: "s" }).group).toBe("project");
    expect(drill({ ...NO_FILTERS, group: "column", model: "m" }, { column: "Doing" }).group).toBe("session");
  });
  it("leaves the grouping when another dimension is filtered, the filter is cleared or a group is named", () => {
    const held = { ...NO_FILTERS, group: "project" as const, project: "o/r" };
    expect(drill(NO_FILTERS, { project: "o/r" }).group).toBe("type");
    expect(drill(held, { project: "" }).group).toBe("project");
    expect(drill(held, { type: "lead" }).group).toBe("project");
    expect(drill(held, { metric: "input" }).group).toBe("project");
    expect(drill(NO_FILTERS, { group: "type", type: "lead" }).group).toBe("type");
    expect(drill(held, { project: "o/x" }).group).toBe("card");
  });
});

describe("the way on from a one-row table", () => {
  const at = (query: string) => regroupChoices(parseFilters(q(query)));
  it("offers the dimensions not filtered, in drill order, to an address grouped by the filtered one", () => {
    expect(at("hours=720&group=project&project=o%2Fr")).toEqual(["card", "type", "model", "column", "session"]);
    expect(at("group=card&card=3&project=o%2Fr")).toEqual(["type", "model", "column", "session"]);
    expect(at("group=type&none=type")).toEqual(["model", "column", "session", "project", "card"]);
  });
  it("offers nothing while the grouped dimension is not filtered", () => {
    expect(at("group=project")).toEqual([]);
    expect(at("group=project&type=lead")).toEqual([]);
  });
});

describe("not attributed", () => {
  it("a row without a key filters by none, and a second click clears it", () => {
    const next = filterOfKey({ ...NO_FILTERS, type: "lead" }, "type", null)!;
    expect(next).toEqual({ type: "", none: ["type"] });
    const on = { ...NO_FILTERS, ...next };
    expect(keyChosen(on, "type", null)).toBe(true);
    expect(clearKey(on, "type")).toEqual({ type: "", none: [] });
  });
  it("a dropdown holds it as its own value", () => {
    const on = { ...NO_FILTERS, ...selectChange(NO_FILTERS, "project", NONE) };
    expect([on.none, selectValue(on, "project")]).toEqual([["project"], NONE]);
    expect(selectChange(on, "project", "o/r")).toEqual({ project: "o/r", none: [] });
  });
});

describe("the figures", () => {
  const totals = (over: Partial<Totals> = {}): Totals => ({
    input: 100,
    output: 112,
    cache_read: 700,
    cache_write: 200,
    messages: 5,
    tool_calls: 0,
    unread: 0,
    sessions: 2,
    active_minutes: 90,
    ...over,
  });
  it("the hit rate is the cached part of the prompt, unknown when a part is or there is none", () => {
    expect(hitRate(totals())).toBe(0.7);
    expect(hitRate(totals({ input: null }))).toBeNull();
    expect(hitRate(totals({ input: 0, cache_read: 0, cache_write: 0 }))).toBeNull();
  });
  it("a change is a ratio, the rate's in points", () => {
    expect(delta(totals(), totals({ output: 100 }), "output")).toBeCloseTo(0.12);
    expect(delta(totals(), totals({ cache_read: 100, input: 700 }), "hit_rate")).toBeCloseTo(60);
    expect(signed(0.12, "en")).toBe("+12%");
    expect(signed(-0.5, "en")).toBe("-50%");
  });
  it("with unread minutes says nothing of the counts, and still of the sessions and the active time", () => {
    const now = totals({ unread: 1 });
    const before = totals({ sessions: 1, active_minutes: 1 });
    expect([delta(now, before, "output"), delta(now, before, "hit_rate")]).toEqual([null, null]);
    expect(delta(now, before, "sessions")).not.toBeNull();
    expect(delta(now, before, "active_minutes")).not.toBeNull();
  });
  it("a hit rate that was 0 has changed by points", () => {
    expect(delta(totals(), totals({ cache_read: 0 }), "hit_rate")).toBeCloseTo(70);
  });
  it("says nothing without a window before, over 0, over an unknown or with unread minutes", () => {
    expect(delta(totals(), null, "output")).toBeNull();
    expect(delta(totals(), totals({ tool_calls: 0 }), "tool_calls")).toBeNull();
    expect(delta(totals(), totals({ output: null }), "output")).toBeNull();
    expect(delta(totals({ output: null }), totals(), "output")).toBeNull();
    expect(delta(totals({ unread: 1 }), totals(), "output")).toBeNull();
    expect(delta(totals(), totals({ unread: 1 }), "output")).toBeNull();
  });
  it("splits a duration, names a card and a session, and a bucket's day", () => {
    expect(durationParts(750)).toEqual({ h: 12, m: 30 });
    expect([cardText(829, "Fix it"), cardText(829, null)]).toEqual(["#829 Fix it", "#829"]);
    expect(keyLabel("session", "0123456789ab", null)).toEqual({ kind: "text", text: "01234567" });
    expect(keyLabel("session", "0123456789ab", "by_x")).toEqual({ kind: "text", text: "by_x" });
    expect(dayOf(Date.UTC(2026, 11, 14) / 1000)).toBe("2026-12-14");
  });
});

describe("a segmented control's scroll", () => {
  const box = { scrollLeft: 100, clientWidth: 200 };
  it("stays when the item is already whole in the box", () => {
    expect(scrollToShow(box, { left: 150, width: 60 })).toBe(100);
  });
  it("moves just far enough to either side", () => {
    expect(scrollToShow(box, { left: 320, width: 60 })).toBe(180);
    expect(scrollToShow(box, { left: 40, width: 60 })).toBe(40);
  });
  it("starts an item wider than the box at its left edge", () => {
    expect(scrollToShow(box, { left: 300, width: 250 })).toBe(300);
  });
});

describe("sessions of one name", () => {
  const groups = [
    { key: "aaaaaaaa-1", label: "by_x" },
    { key: "bbbbbbbb-2", label: "by_x" },
    { key: "cccccccc-3", label: "by_y" },
  ];
  const labels = (group_by: string) => tellApart({ group_by, groups } as unknown as Summary).groups.map((g) => g.label);
  it("take the start of their id, a name of one session does not", () => {
    expect(labels("session")).toEqual(["by_x · aaaaaaaa", "by_x · bbbbbbbb", "by_y"]);
    const told = tellApart({ group_by: "session", groups } as unknown as Summary).groups;
    expect(told.map((g) => g.tag)).toEqual(["aaaaaaaa", "bbbbbbbb", undefined]);
  });
  it("is only a matter for the grouping by session", () => {
    expect(labels("card")).toEqual(["by_x", "by_x", "by_y"]);
  });
});
