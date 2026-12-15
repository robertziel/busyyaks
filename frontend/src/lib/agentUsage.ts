// Agent usage: what every agent session spent — GET /api/usage/summary (the window in figures, grouped) and
// GET /api/usage (the activity) as what the page shows. Pure: the filters ↔ the URL query, the API keys, the number
// formats, the chart's stacked bars, the readout of a bucket. Nothing is guessed: a count the server sent as null shows
// "—", never 0; a figure summed over rows some of which had no count is the sum of the rest and carries `unread` (how
// many rows lacked a count): it is shown "at least" (≥), never as a plain figure.

import { cardPath } from "./subBoard";

export const GROUPS = ["type", "column", "project", "card", "model"] as const;
export type Group = (typeof GROUPS)[number];
export const METRICS = ["output", "input", "cache_read", "cache_write"] as const;
export type Metric = (typeof METRICS)[number];

// the window switch: 24 h · 7 d · 30 d (the server takes 1..2160 hours)
export const WINDOWS = [24, 168, 720] as const;
export const DEFAULT_HOURS = 24;
export const REFRESH_MS = 30_000;
// the activity list: this many entries at first, "Older" adds as many again, at most LIST_MAX (one request each time)
export const LIST_START = 25;
export const LIST_STEP = 25;
export const LIST_MAX = 500;
// the chart names this many groups, the rest is one "other" stack
export const CHART_GROUPS = 7;
// skin tokens (--vivid-*): both base skins define them; the legend says what the colour is, colour is never the only cue
export const SWATCHES = ["blue", "orange", "green", "purple", "pink", "teal", "yellow"] as const;

// the notifier's last pass at reading the collector (null = no pass yet): when, the last one that read, why it failed
export type Read = { last_at: number; ok_at: number | null; generated_at: number | null; error: string | null };
export type ReadView =
  | { state: "never" }
  | { state: "ok"; okAt: number }
  | { state: "failed"; error: string; lastAt: number; okAt: number | null };

// what the page says of the last read: never, fine (since ok_at), or failed — with the last good read beside it
export function readView(read: Read | null | undefined): ReadView {
  if (!read) return { state: "never" };
  if (read.error) return { state: "failed", error: read.error, lastAt: read.last_at, okAt: read.ok_at };
  return read.ok_at === null ? { state: "never" } : { state: "ok", okAt: read.ok_at };
}

export type Counts = {
  input: number | null;
  output: number | null;
  cache_read: number | null;
  cache_write: number | null;
  messages: number | null;
  tool_calls: number | null;
  // how many of the rows this figure sums had no count at all (0 = every row was read)
  unread: number;
};
export type GroupRow = Counts & { key: string | number | null; sessions: number; share: number | null };
export type SeriesRest = Record<Metric, (number | null)[]> & { unread: number[] };
export type SeriesGroup = { key: string | number | null } & SeriesRest;
export type Summary = {
  hours: number;
  since: number;
  group_by: Group;
  retention_days: number;
  totals: Counts & { sessions: number };
  groups: GroupRow[];
  more: number;
  series: { bucket_seconds: number; buckets: number[]; groups: SeriesGroup[]; rest: SeriesRest | null };
  filters: { types: string[]; projects: string[]; columns: string[]; models: string[] };
  unmeasured: { launcher: string; sessions: number }[] | null;
  read: Read | null;
};
export type Entry = Counts & {
  first_at: number;
  last_at: number;
  session: string | null;
  session_id: string;
  agent_id: string;
  type: string | null;
  project: string | null;
  card: number | null;
  column: string | null;
  model: string;
};
export type Feed = { entries: Entry[]; total: number };

export type Filters = {
  hours: number;
  group: Group;
  metric: Metric;
  type: string;
  project: string;
  column: string;
  model: string;
  card: string;
};
export const NO_FILTERS: Filters = {
  hours: DEFAULT_HOURS,
  group: "type",
  metric: "output",
  type: "",
  project: "",
  column: "",
  model: "",
  card: "",
};

const oneOf = <T extends string>(list: readonly T[], v: string | null, none: T): T => list.find((x) => x === v) ?? none;
const text = (v: string | null): string => (v ?? "").slice(0, 200);
const TYPE = /^(subagent(:[a-z0-9][a-z0-9_-]{0,39})?|[A-Za-z0-9][\w-]{0,59})$/;

// the page's filters from its URL query; a value that is not one of the page's own is dropped (the URL is typed by hand)
export function parseFilters(search: URLSearchParams): Filters {
  const card = search.get("card") ?? "";
  const hours = Number(search.get("hours"));
  const type = search.get("type") ?? "";
  return {
    hours: WINDOWS.some((w) => w === hours) ? hours : DEFAULT_HOURS,
    group: oneOf(GROUPS, search.get("group"), "type"),
    metric: oneOf(METRICS, search.get("metric"), "output"),
    type: TYPE.test(type) ? type : "",
    project: text(search.get("project")),
    column: text(search.get("column")),
    model: text(search.get("model")),
    card: /^[1-9]\d{0,9}$/.test(card) ? card : "",
  };
}

// the URL query of the filters: only what differs from the default, so an unfiltered page has a clean URL
export function filtersQuery(f: Filters): URLSearchParams {
  const q = new URLSearchParams();
  if (f.hours !== DEFAULT_HOURS) q.set("hours", String(f.hours));
  if (f.group !== "type") q.set("group", f.group);
  if (f.metric !== "output") q.set("metric", f.metric);
  for (const k of ["type", "project", "column", "model", "card"] as const) if (f[k]) q.set(k, f[k]);
  return q;
}

// A value in the page's address that the page does not know: the parameter and what it holds. An absent parameter is its
// documented default; one that is there and wrong is refused in words — never shown as the default view.
export type BadParam = { name: string; value: string };
export function badParams(search: URLSearchParams): BadParam[] {
  const valid: Record<string, (v: string) => boolean> = {
    hours: (v) => WINDOWS.some((w) => String(w) === v),
    group: (v) => GROUPS.some((g) => g === v),
    metric: (v) => METRICS.some((m) => m === v),
    type: (v) => TYPE.test(v),
    project: (v) => v.length > 0 && v.length <= 200,
    column: (v) => v.length > 0 && v.length <= 200,
    model: (v) => v.length > 0 && v.length <= 200,
    card: (v) => /^[1-9]\d{0,9}$/.test(v),
  };
  return Object.entries(valid).flatMap(([name, ok]) => {
    const value = search.get(name);
    return value !== null && !ok(value) ? [{ name, value: value.slice(0, 80) }] : [];
  });
}

export const filtered = (f: Filters) => !!(f.type || f.project || f.column || f.model || f.card);

function apiQuery(f: Filters): URLSearchParams {
  const q = new URLSearchParams();
  q.set("hours", String(f.hours));
  for (const k of ["type", "project", "column", "model", "card"] as const) if (f[k]) q.set(k, f[k]);
  return q;
}

export function summaryKey(f: Filters): string {
  const q = apiQuery(f);
  q.set("group_by", f.group);
  return `/api/usage/summary?${q.toString()}`;
}

// the activity: ONE request for the newest `limit` entries, so every refresh is one consistent answer
export function feedKey(f: Filters, limit: number = LIST_START): string {
  const q = apiQuery(f);
  q.set("limit", String(limit));
  return `/api/usage?${q.toString()}`;
}

// what the list is of: the window and the filters, not how long it is (a longer list keeps its place)
export const feedScope = (f: Filters): string => feedKey(f, 0);

export const nextLimit = (limit: number): number => Math.min(LIST_MAX, limit + LIST_STEP);

// the list's footer: "all" shown, "more" (an Older button), or "capped" (LIST_MAX shown of more — said, never cut silently)
export function listState(shown: number, total: number, limit: number): "all" | "more" | "capped" {
  if (shown >= total) return "all";
  return limit >= LIST_MAX ? "capped" : "more";
}

// the rows to show: the answer of the request in hand, else what was last shown for the same filters (a longer list is
// loading, or its refresh failed) — never the rows of other filters
export function heldFeed(current: Feed | undefined, kept: { scope: string; feed: Feed } | null, scope: string) {
  return current ?? (kept && kept.scope === scope ? kept.feed : undefined);
}

// ── numbers ──────────────────────────────────────────────────────────────────────────────────────

// a count in the UI locale, whole; unknown (null) is a dash, a real 0 is 0
export const full = (n: number | null | undefined, loc: string): string =>
  n == null ? "—" : new Intl.NumberFormat(loc).format(n);

// a count in a tile or a cell: 3 significant digits above 1000 (2.04M · 205K · 1.23K), a value under 1000 as it is (the
// whole number is the title)
export function compact(n: number | null | undefined, loc: string): string {
  if (n == null) return "—";
  if (n < 1000) return new Intl.NumberFormat(loc).format(n);
  return new Intl.NumberFormat(loc, { notation: "compact", maximumSignificantDigits: 3 }).format(n);
}

// a figure that sums rows some of which could not be read is "at least": ≥ before it
export const atLeast = (text: string, unread: number): string => (unread > 0 && text !== "—" ? `≥${text}` : text);

// a share (0..1) in the UI locale ("62.5%"); null = unknown
export function percent(v: number | null | undefined, loc: string): string {
  if (v == null) return "—";
  return new Intl.NumberFormat(loc, { style: "percent", maximumFractionDigits: 1 }).format(v);
}

// ── what a group key is ──────────────────────────────────────────────────────────────────────────

export type KeyLabel = { kind: "none" } | { kind: "subagent"; role: string | null } | { kind: "text"; text: string };

// a type key of the API: `subagent:<role>` and `subagent` are the server's words, any other is the agent type's own key
export function keyLabel(group: Group, key: string | number | null): KeyLabel {
  if (key === null) return { kind: "none" };
  if (group === "card") return { kind: "text", text: `#${key}` };
  const k = String(key);
  if (group === "type" && k === "subagent") return { kind: "subagent", role: null };
  if (group === "type" && k.startsWith("subagent:")) return { kind: "subagent", role: k.slice("subagent:".length) };
  return { kind: "text", text: k };
}

// the filter a group row sets (null = a group with no key cannot be filtered to)
export function filterOfKey(group: Group, key: string | number | null): Partial<Filters> | null {
  if (key === null) return null;
  return { [group]: String(key) };
}

export const groupFilterValue = (f: Filters, group: Group): string => f[group];

// where a card's number leads: its board, the card dialog open — only when the project is known
export function cardHref(e: Pick<Entry, "card" | "project">): string | null {
  if (e.card == null || !e.project) return null;
  return cardPath(e.project, e.card);
}

// ── the chart ────────────────────────────────────────────────────────────────────────────────────

export type Stack = {
  key: string | number | null;
  swatch: number | null;
  values: (number | null)[];
  // per bucket: the rows of that bucket that had no count
  unread: number[];
};

// a swatch's colour class: the colour only — the legend's own size class is the legend's, never the chart bar's
export const swatchColour = (swatch: number | null): string => `sw-${swatch === null ? "other" : SWATCHES[swatch]}`;

// the chart's stacks for a metric: the CHART_GROUPS groups with the most of it, the rest summed into one `other`
// (swatch null); a bucket nobody could read the count of stays null, one partly read is the sum of what was read
export function stacks(groups: SeriesGroup[], metric: Metric, listedRest: SeriesRest | null = null): Stack[] {
  const total = (g: SeriesGroup) => g[metric].reduce<number>((a, v) => a + (v ?? 0), 0);
  const ranked = [...groups].sort((a, b) => total(b) - total(a));
  const named = ranked
    .slice(0, CHART_GROUPS)
    .map((g, i): Stack => ({ key: g.key, swatch: i, values: g[metric], unread: g.unread }));
  // what is not named: the listed groups past the seventh, and the groups the server did not list at all (`rest`)
  const rest: SeriesRest[] = [...ranked.slice(CHART_GROUPS), ...(listedRest ? [listedRest] : [])];
  if (rest.length === 0) return named;
  const n = rest[0]![metric].length;
  const values = Array.from({ length: n }, (_, i) =>
    rest.every((g) => g[metric][i] === null) ? null : rest.reduce((a, g) => a + (g[metric][i] ?? 0), 0),
  );
  const unread = Array.from({ length: n }, (_, i) => rest.reduce((a, g) => a + (g.unread[i] ?? 0), 0));
  return [...named, { key: OTHER, swatch: null, values, unread }];
}
export const OTHER = "\u0000other";

export type Bar = { x: number; width: number; segments: { stack: number; y: number; height: number }[] };

// the bars of a chart `width` × `height` wide: one per bucket, the stacks bottom up, heights to the tallest bucket; an
// unknown value has no height (the readout says it is unknown)
export function bars(stackList: Stack[], buckets: number, width: number, height: number): { bars: Bar[]; max: number } {
  const sum = (i: number) => stackList.reduce((a, s) => a + (s.values[i] ?? 0), 0);
  const max = Math.max(0, ...Array.from({ length: buckets }, (_, i) => sum(i)));
  const slot = buckets === 0 ? width : width / buckets;
  const gap = Math.min(4, slot * 0.2);
  const out = Array.from({ length: buckets }, (_, i): Bar => {
    let y = height;
    const segments = stackList.flatMap((s, k) => {
      const v = s.values[i];
      if (!v || max === 0) return [];
      const h = Math.max(1, (v / max) * height);
      y -= h;
      return [{ stack: k, y, height: h }];
    });
    return { x: i * slot + gap / 2, width: Math.max(1, slot - gap), segments };
  });
  return { bars: out, max };
}

// the readout of one bucket: what each stack spent in it, the biggest first; stacks that spent nothing are left out
export function readout(stackList: Stack[], i: number): { stack: number; value: number | null }[] {
  return stackList
    .map((s, k) => ({ stack: k, value: s.values[i] ?? null }))
    .filter((r) => r.value === null || r.value > 0)
    .sort((a, b) => (b.value ?? -1) - (a.value ?? -1));
}

// the bucket the chart opens on: the latest one anything ran in (the running hour is often still empty), else the last
export function latestBucket(stackList: Stack[], n: number): number {
  for (let i = n - 1; i >= 0; i--) if (readout(stackList, i).length > 0) return i;
  return n - 1;
}

// the x axis' labels: bucket indexes, the first and the last always, some between where they fit (at most `fit` in all)
export function axisTicks(n: number, fit = 6): number[] {
  if (n <= 0) return [];
  if (n === 1) return [0];
  const step = Math.ceil((n - 1) / (fit - 1));
  const out: number[] = [];
  for (let i = 0; i <= n - 1; i += step) out.push(i);
  if (out.at(-1) !== n - 1) {
    if (n - 1 - out.at(-1)! < step / 2) out.pop();
    out.push(n - 1);
  }
  return out;
}

// the bar a key moves the selection to (roving focus: one Tab stop, the arrows, Home and End move within the chart);
// null = not a chart key
export function barStep(sel: number, key: string, n: number): number | null {
  if (n <= 0) return null;
  switch (key) {
    case "ArrowLeft":
      return Math.max(0, sel - 1);
    case "ArrowRight":
      return Math.min(n - 1, sel + 1);
    case "Home":
      return 0;
    case "End":
      return n - 1;
    default:
      return null;
  }
}

// a bucket's start as a label: "14:00" for an hour of today's window, "Dec 14" for a day
// A day is the server's UTC day, so it is named in UTC (and says so); an hour is a real instant: in the browser's zone
// (`zone` only for a test), where a half-hour zone's hour starts at :30.
export function bucketLabel(epoch: number, seconds: number, loc: string, zone?: string): string {
  const d = new Date(epoch * 1000);
  if (seconds >= 86_400) {
    return `${new Intl.DateTimeFormat(loc, { month: "short", day: "numeric", timeZone: "UTC" }).format(d)} UTC`;
  }
  return new Intl.DateTimeFormat(loc, {
    month: "short",
    day: "numeric",
    hour: "2-digit",
    minute: "2-digit",
    timeZone: zone,
  }).format(d);
}

// ── the activity ─────────────────────────────────────────────────────────────────────────────────

export const entryKey = (e: Entry): string =>
  [e.session_id, e.agent_id, e.model, e.card ?? "", e.column ?? "", e.type ?? ""].join("|");
