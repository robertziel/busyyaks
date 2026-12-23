// @vitest-environment happy-dom
// The whole page over a stubbed API: a change of the metric keeps the page in place, a zoom is a history entry, one
// filtered project is left out of the activity, a custom range applies only when valid, the tiles say the change.
import { act, createElement, useEffect } from "react";
import { createRoot, type Root } from "react-dom/client";
import { MemoryRouter, useLocation, useNavigationType } from "react-router-dom";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import { AgentUsage } from "./AgentUsage";

const counts = {
  input: 10,
  output: 200,
  cache_read: 30,
  cache_write: 40,
  messages: 5,
  tool_calls: 6,
  unread: 0,
};
const totals = { ...counts, sessions: 2, active_minutes: 3 };
const DAY = 86_400;
const START = 1_700_000_000 - (1_700_000_000 % DAY);
const series = Object.fromEntries(Object.entries(counts).map(([k, v]) => [k, [v, v, v]]));

// the notifier's last read of the collector, as the summary says it (null = none yet)
let read: { last_at: number; ok_at: number | null; generated_at: number | null; error: string | null } | null = null;

function summaryFor(url: URL) {
  return {
    hours: 720,
    from: null,
    to: null,
    since: START,
    until: START + 3 * DAY,
    group_by: url.searchParams.get("group_by"),
    metric: url.searchParams.get("metric") ?? "output",
    retention_days: 30,
    first_at: START,
    totals,
    previous: { since: START - 3 * DAY, until: START, totals: { ...totals, output: 100 } },
    groups: [{ key: "worker", share: 1, ...totals }],
    more: 0,
    read,
    series: { bucket_seconds: DAY, buckets: [START, START + DAY, START + 2 * DAY], rest: null, groups: [] as object[] },
    filters: { types: ["worker"], projects: ["o/r"], columns: [], models: [], cards: [], none: [] },
    unmeasured: null,
  };
}

const entry = {
  first_at: START,
  last_at: START,
  session: "by_x",
  session_id: "s1",
  agent_id: "",
  type: "worker",
  project: "o/r",
  card: 7,
  card_title: "Fix it",
  column: null,
  model: "m-big",
  ...counts,
};

// `hold(url)` = true keeps that answer back until `release()`
function api(hold: (url: URL) => boolean = () => false) {
  const waiting: (() => void)[] = [];
  vi.stubGlobal("fetch", (path: string) => {
    const url = new URL(path, "http://x");
    const summary = url.pathname === "/api/usage/summary";
    const figures = summaryFor(url);
    figures.series.groups = [{ key: "worker", ...series }];
    const body = summary ? figures : { entries: [entry], total: 1 };
    const answer = () => new Response(JSON.stringify(body));
    if (!hold(url)) return Promise.resolve(answer());
    return new Promise<Response>((done) => waiting.push(() => done(answer())));
  });
  return { release: () => act(() => Promise.resolve(waiting.splice(0).forEach((go) => go()))) };
}

let root: Root;
let host: HTMLDivElement;
let where = { search: "", how: "" };

function Where() {
  const location = useLocation();
  const how = useNavigationType();
  useEffect(() => {
    where = { search: location.search, how };
  });
  return null;
}

async function open(address: string) {
  host = document.createElement("div");
  document.body.appendChild(host);
  root = createRoot(host);
  const page = [createElement(AgentUsage, { key: "page" }), createElement(Where, { key: "where" })];
  await act(() => Promise.resolve(root.render(createElement(MemoryRouter, { initialEntries: [address] }, page))));
}

const all = <T extends Element = HTMLButtonElement>(selector: string) => [...host.querySelectorAll<T>(selector)];
const button = (text: string) => all("button").find((b) => b.textContent === text)!;
const click = (el: HTMLElement) => act(() => Promise.resolve(el.click()));

// what React sees as typing into a controlled field
async function type(input: HTMLInputElement, value: string) {
  await act(() => {
    // the element's own setter, past React's, so the change is seen
    Reflect.set(HTMLInputElement.prototype, "value", value, input);
    input.dispatchEvent(new Event("input", { bubbles: true }));
    return Promise.resolve();
  });
}

beforeAll(() => {
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
});
afterEach(() => {
  act(() => root.unmount());
  host.remove();
  vi.unstubAllGlobals();
  read = null;
});

// every test opens its own window: the API cache is the module's, shared by the tests
describe("a change of the metric", () => {
  it("keeps the buttons, the focus and the picked bucket while the new ranking loads", async () => {
    const server = api((url) => url.searchParams.get("metric") === "input");
    await open("/usage?hours=24");
    await click(button("Earlier"));
    const picked = host.querySelector(".us-readout p b")!.textContent;
    const metric = button("Input");
    metric.focus();
    await click(metric);
    expect(where.search).toContain("metric=input");
    expect([metric.isConnected, document.activeElement === metric]).toEqual([true, true]);
    expect(host.querySelector(".us-readout p b")!.textContent).toBe(picked);
    // the held figures say what they are ranked by, and that newer ones are coming
    expect(host.querySelector(".us-groups th[aria-sort]")!.textContent).toContain("output");
    expect(all<HTMLElement>("section[aria-busy=true]")).toHaveLength(2);
    await server.release();
    expect(host.querySelector(".us-groups th[aria-sort]")!.textContent).toContain("input");
    expect(all<HTMLElement>("section[aria-busy=true]")).toHaveLength(0);
    expect([metric.isConnected, host.querySelector(".us-readout p b")!.textContent]).toEqual([true, picked]);
  });

  it("holds nothing over a change of the filters", async () => {
    api((url) => url.searchParams.get("type") === "worker");
    await open("/usage?hours=72");
    expect(all(".us-tile")).not.toHaveLength(0);
    await click(all(".us-groups .us-key")[0]!);
    expect(where.search).toContain("type=worker");
    expect(all(".us-tile")).toHaveLength(0);
    expect(host.querySelector(".us-groups")).toBeNull();
  });
});

describe("the page", () => {
  it("draws nothing below the figures before them: the filters and the feed wait for the first answer", async () => {
    const server = api((url) => url.pathname === "/api/usage/summary");
    await open("/usage?hours=168&metric=messages");
    // the feed is in, the figures are not: neither it nor the filters are drawn above where the tiles will be
    expect([host.querySelector(".us-filters"), host.querySelector("#us-feed-h")]).toEqual([null, null]);
    await server.release();
    expect(all(".us-tile")).not.toHaveLength(0);
    expect([!!host.querySelector(".us-filters"), !!host.querySelector("#us-feed-h")]).toEqual([true, true]);
  });
  it("keeps the room of the line under the title before its figures: a dash over its sentence, not drawn", async () => {
    const now = Math.floor(Date.now() / 1000);
    read = { last_at: now - 60, ok_at: now - 60, generated_at: now - 60, error: null };
    const server = api((url) => url.pathname === "/api/usage/summary");
    await open("/usage?hours=336&metric=tool_calls");
    const meta = host.querySelector(".us-meta")!;
    const room = meta.querySelector(".us-meta-room")!;
    // what is read is the dash; the sentence under it is hidden from a screen reader as from the eye (agent-usage.css)
    expect(meta.querySelector(".us-meta-none")!.textContent).toBe("—");
    expect(room.getAttribute("aria-hidden")).toBe("true");
    const reserved = room.textContent ?? "";
    expect(reserved).toMatch(/^last 14 d · 30 days of history kept · first record \d{4}-\d\d-\d\d · read 30s ago$/);
    await server.release();
    // the line itself: the same sentence over the real values — as long, so it wraps to as many lines
    expect([meta.querySelector(".us-meta-none"), meta.querySelector(".us-meta-room")]).toEqual([null, null]);
    const line = meta.textContent ?? "";
    expect(line).toMatch(/^last 14 d · 30 days of history kept · first record 2023-11-1\d · read 1m ago$/);
    expect(Math.abs(line.length - reserved.length)).toBeLessThanOrEqual(1);
    // between two views it is the last answer's own values that keep the room
    await click(button("7 d"));
    expect(host.querySelector(".us-meta-room")!.textContent).toBe(line.replace("last 14 d", "last 7 d"));
    await server.release();
    expect(host.querySelector(".us-meta-room")).toBeNull();
  });
  it("keeps the filters while a change of them loads, and the feed back until its figures are in", async () => {
    const server = api((url) => url.pathname === "/api/usage/summary" && url.searchParams.get("type") === "worker");
    await open("/usage?hours=72&metric=messages");
    await click(all(".us-groups .us-key")[0]!);
    expect([!!host.querySelector(".us-filters"), host.querySelector("#us-feed-h")]).toEqual([true, null]);
    await server.release();
    expect(!!host.querySelector("#us-feed-h")).toBe(true);
  });
  it("says each figure's change against the window before", async () => {
    api();
    await open("/usage?hours=168");
    expect(all<HTMLElement>(".us-delta").map((d) => d.textContent)).toContain("+100%");
  });
  it("pushes a zoom into a day, so Back returns; other changes replace the entry", async () => {
    api();
    await open("/usage?hours=336");
    await click(button("7 d"));
    expect(where.how).toBe("REPLACE");
    await click(host.querySelector<HTMLButtonElement>(".us-zoom")!);
    expect([where.how, where.search]).toEqual(["PUSH", expect.stringMatching(/from=(\d{4}-\d\d-\d\d)&to=\1/)]);
  });
  it("leaves the project out of the activity when it is filtered to one", async () => {
    api();
    await open("/usage?hours=720");
    const project = () => all<HTMLElement>('.us-feed [data-area="project"] > span').map((s) => s.textContent);
    expect(project()).toEqual(["o/r", "#7 Fix it"]);
    act(() => root.unmount());
    host.remove();
    await open("/usage?hours=720&project=o%2Fr");
    expect(project()).toEqual(["#7 Fix it"]);
  });
  it("applies custom days only when they make a range", async () => {
    api();
    await open("/usage");
    await click(button("Custom"));
    const [from, to] = all<HTMLInputElement>(".us-date input");
    await type(from!, "2026-03-10");
    await type(to!, "2026-03-01");
    expect(where.search).not.toContain("from=");
    expect(host.querySelector("#us-range-bad")).not.toBeNull();
    await type(to!, "2026-03-12");
    expect(where.search).toBe("?from=2026-03-10&to=2026-03-12");
  });
});
