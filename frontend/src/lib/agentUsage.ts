// Agent usage: what every agent session spent — GET /api/usage/summary (the window in figures,
// grouped), GET /api/usage (the activity) and GET /api/usage/export (the same as a file) as what the page shows. Pure: the filters ↔ the URL query, the API keys, the number
// formats, the chart's stacked bars, the readout of a bucket. Nothing is guessed: a count the server sent as null shows
// "—", never 0; a figure summed over rows some of which had no count is the sum of the rest and carries `unread` (how
// many rows lacked a count): it is shown "at least" (≥), never as a plain figure.

import { cardPath } from "./subBoard";

export const GROUPS = ["type", "column", "project", "card", "model", "session"] as const;
export type Group = (typeof GROUPS)[number];
export const METRICS = ["output", "input", "cache_read", "cache_write", "messages", "tool_calls"] as const;
export type Metric = (typeof METRICS)[number];
export const ORDERS = ["recent", "top"] as const;
export type Order = (typeof ORDERS)[number];
// the dimensions a row can lack ("not attributed"): the API's `none`
export const NONE_DIMS = ["type", "project", "column", "card"] as const;
export type NoneDim = (typeof NONE_DIMS)[number];
export const EXPORTS = ["groups", "activity", "series"] as const;
export type ExportWhat = (typeof EXPORTS)[number];
export const FORMATS = ["csv", "xlsx", "json"] as const;
export type Format = (typeof FORMATS)[number];

// the window switch: 24 h · 3 d · 7 d · 14 d · 30 d (the server takes 1..2160 hours), or two UTC days (at most 90)
export const WINDOWS = [24, 72, 168, 336, 720] as const;
export const DEFAULT_HOURS = 24;
export const MAX_DAYS = 90;
export const REFRESH_MS = 30_000;
// the activity list: this many entries at first, "Older" adds as many again, at most LIST_MAX (one request each time)
export const LIST_START = 25;
export const LIST_STEP = 25;
export const LIST_MAX = 500;
// the chart names this many groups, the rest is one "other" stack
export const CHART_GROUPS = 7;
// skin tokens (--vivid-*): both base skins define them; the legend says what the colour is, colour is never the only cue
export const SWATCHES = ["blue", "orange", "green", "purple", "pink", "teal", "yellow"] as const;

// The line under the page's title before any figures are in: what it will say is not known, how long it will be
// nearly is. These stand in for its values (a two-digit count of days, a date, a read half a minute ago — the
// notifier reads every minute or so) in a copy of the line that is never drawn (routes/AgentUsage.tsx): it only keeps
// the line as tall as it will be — two or three lines on a phone — so the controls under it do not move when the
// figures land. Never shown, never a figure.
export const META_ROOM = { retention_days: 30, first_at: 0, read_ago_s: 30 } as const;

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
export type Totals = Counts & { sessions: number; active_minutes: number };
export type GroupRow = Totals & {
  key: string | number | null;
  share: number | null;
  // by card: its title and project; by session: the tmux session name (all null when not known)
  label?: string | null;
  project?: string | null;
  // set by tellApart: the name and the start of the id that `label` joins, so a table can cut the one and not the other
  name?: string;
  tag?: string;
};
export type SeriesRest = Record<Metric, (number | null)[]> & { unread: number[] };
export type SeriesGroup = { key: string | number | null } & SeriesRest;
export type CardChoice = { id: number; title: string };
export type Summary = {
  hours: number | null;
  from: string | null;
  to: string | null;
  since: number;
  until: number;
  group_by: Group;
  metric: Metric;
  retention_days: number;
  first_at: number | null;
  totals: Totals;
  previous: { since: number; until: number; totals: Totals } | null;
  groups: GroupRow[];
  more: number;
  series: { bucket_seconds: number; buckets: number[]; groups: SeriesGroup[]; rest: SeriesRest | null };
  filters: {
    types: string[];
    projects: string[];
    columns: string[];
    models: string[];
    cards: CardChoice[];
    none: NoneDim[];
  };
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
  card_title: string | null;
  column: string | null;
  model: string;
};
export type Feed = { entries: Entry[]; total: number };

export type Filters = {
  hours: number;
  // both "" (an `hours` window) or two UTC days
  from: string;
  to: string;
  group: Group;
  metric: Metric;
  order: Order;
  type: string;
  project: string;
  column: string;
  model: string;
  card: string;
  session: string;
  none: NoneDim[];
};
export const NO_FILTERS: Filters = {
  hours: DEFAULT_HOURS,
  from: "",
  to: "",
  group: "type",
  metric: "output",
  order: "recent",
  type: "",
  project: "",
  column: "",
  model: "",
  card: "",
  session: "",
  none: [],
};
// the filters that are one value each
const VALUE_KEYS = ["type", "project", "column", "model", "card", "session"] as const;

const oneOf = <T extends string>(list: readonly T[], v: string | null, none: T): T => list.find((x) => x === v) ?? none;
const text = (v: string | null): string => (v ?? "").slice(0, 200);
const TYPE = /^(subagent(:[a-z0-9][a-z0-9_-]{0,39})?|[A-Za-z0-9][\w-]{0,59})$/;

const CARD = /^[1-9]\d{0,9}$/;

// a real calendar day as YYYY-MM-DD → its UTC midnight in ms, else null
function dayMs(v: string): number | null {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(v)) return null;
  const ms = Date.parse(`${v}T00:00:00Z`);
  return !Number.isNaN(ms) && new Date(ms).toISOString().startsWith(v) ? ms : null;
}

// what is wrong with a from/to pair: the parameter at fault, null = a range the server takes
export function rangeFault(from: string, to: string): "from" | "to" | null {
  const a = dayMs(from);
  const b = dayMs(to);
  if (a === null) return "from";
  if (b === null) return "to";
  return a > b || (b - a) / 86_400_000 >= MAX_DAYS ? "from" : null;
}

export const dayOf = (epoch: number): string => new Date(epoch * 1000).toISOString().slice(0, 10);

const noneOf = (v: string): NoneDim[] => NONE_DIMS.filter((d) => v.split(",").includes(d));
const noneValid = (v: string): boolean => v.split(",").every((n) => NONE_DIMS.some((d) => d === n));

// the page's filters from its URL query; a value that is not one of the page's own is dropped (the URL is typed by hand)
export function parseFilters(search: URLSearchParams): Filters {
  const card = search.get("card") ?? "";
  const hours = Number(search.get("hours"));
  const type = search.get("type") ?? "";
  const from = search.get("from") ?? "";
  const to = search.get("to") ?? "";
  const range = rangeFault(from, to) === null;
  return {
    hours: !range && WINDOWS.some((w) => w === hours) ? hours : DEFAULT_HOURS,
    from: range ? from : "",
    to: range ? to : "",
    group: oneOf(GROUPS, search.get("group"), "type"),
    metric: oneOf(METRICS, search.get("metric"), "output"),
    order: oneOf(ORDERS, search.get("order"), "recent"),
    type: TYPE.test(type) ? type : "",
    project: text(search.get("project")),
    column: text(search.get("column")),
    model: text(search.get("model")),
    card: CARD.test(card) ? card : "",
    session: text(search.get("session")),
    none: noneOf(search.get("none") ?? ""),
  };
}

function windowQuery(q: URLSearchParams, f: Filters): void {
  if (f.from) {
    q.set("from", f.from);
    q.set("to", f.to);
  } else q.set("hours", String(f.hours));
}

function setFilters(q: URLSearchParams, f: Filters): void {
  for (const k of VALUE_KEYS) if (f[k]) q.set(k, f[k]);
  if (f.none.length) q.set("none", f.none.join(","));
}

// the URL query of the filters: only what differs from the default, so an unfiltered page has a clean URL
export function filtersQuery(f: Filters): URLSearchParams {
  const q = new URLSearchParams();
  if (f.from || f.hours !== DEFAULT_HOURS) windowQuery(q, f);
  if (f.group !== "type") q.set("group", f.group);
  if (f.metric !== "output") q.set("metric", f.metric);
  if (f.order !== "recent") q.set("order", f.order);
  setFilters(q, f);
  return q;
}

// A value in the page's address that the page does not know: the parameter and what it holds. An absent parameter is its
// documented default; one that is there and wrong is refused in words — never shown as the default view.
export type BadParam = { name: string; value: string };
export function badParams(search: URLSearchParams): BadParam[] {
  const short = (v: string) => v.length > 0 && v.length <= 200;
  const from = search.get("from");
  const to = search.get("to");
  const fault = from === null && to === null ? null : rangeFault(from ?? "", to ?? "");
  const valid: Record<string, (v: string) => boolean> = {
    hours: (v) => WINDOWS.some((w) => String(w) === v) && from === null && to === null,
    from: () => fault !== "from",
    to: () => fault !== "to",
    group: (v) => GROUPS.some((g) => g === v),
    metric: (v) => METRICS.some((m) => m === v),
    order: (v) => ORDERS.some((o) => o === v),
    type: (v) => TYPE.test(v),
    project: short,
    column: short,
    model: short,
    card: (v) => CARD.test(v),
    session: short,
    // not beside the filter of the same dimension
    none: (v) => noneValid(v) && noneOf(v).every((d) => !search.has(d)),
  };
  return Object.entries(valid).flatMap(([name, ok]) => {
    // one end of a range without the other is named as the missing one, with an empty value
    const value = search.get(name) ?? (name === fault ? "" : null);
    return value !== null && !ok(value) ? [{ name, value: value.slice(0, 80) }] : [];
  });
}

export const filtered = (f: Filters) => VALUE_KEYS.some((k) => !!f[k]) || f.none.length > 0;

// Clear filters: the window, the grouping, the metric and the order stay
export const cleared = (f: Filters): Filters => ({
  ...NO_FILTERS,
  hours: f.hours,
  from: f.from,
  to: f.to,
  group: f.group,
  metric: f.metric,
  order: f.order,
});

// ── drill ────────────────────────────────────────────────────────────────────────────────────────

const DRILL: readonly Group[] = ["project", "card", "type", "model", "column", "session"];
const isFiltered = (f: Filters, g: Group): boolean => !!f[g] || f.none.some((d) => d === g);

// the dimensions not filtered yet, in drill order from the one after `from`, wrapping
function ahead(f: Filters, from: Group): Group[] {
  const at = DRILL.indexOf(from);
  return [...DRILL.slice(at + 1), ...DRILL.slice(0, at)].filter((g) => !isFiltered(f, g));
}

// The ways on from a table of one row: the page is grouped by a dimension it is filtered on (an address that asks for
// both — it is shown as asked, never regrouped by itself). Empty when the grouped dimension is not filtered.
export const regroupChoices = (f: Filters): Group[] => (isFiltered(f, f.group) ? ahead(f, f.group) : []);

// The filters after a change: a filter set on the dimension the page is grouped by moves the grouping to the next
// dimension not yet filtered (one row left is nothing to compare), unless the change names a group; clearing a filter
// never moves it.
export function drill(f: Filters, next: Partial<Filters>): Filters {
  const out = { ...f, ...next };
  const set = !isFiltered(f, f.group) || (next[f.group] !== undefined && next[f.group] !== f[f.group]);
  if (next.group !== undefined || !isFiltered(out, f.group) || !set) return out;
  const to = ahead(out, f.group)[0];
  return to ? { ...out, group: to } : out;
}

// ── API keys ─────────────────────────────────────────────────────────────────────────────────────

function apiQuery(f: Filters): URLSearchParams {
  const q = new URLSearchParams();
  windowQuery(q, f);
  setFilters(q, f);
  return q;
}

export function summaryKey(f: Filters): string {
  const q = apiQuery(f);
  q.set("group_by", f.group);
  if (f.metric !== "output") q.set("metric", f.metric);
  return `/api/usage/summary?${q.toString()}`;
}

// what a summary's figures are of: its address without the metric, which only ranks them
export const summaryScope = (f: Filters): string => summaryKey({ ...f, metric: "output" });

// The summary to show: the answer of the address in hand; while that one loads after a change of the metric alone, the
// last answer (the page keeps its place and focus). Never one of other filters, group or window, and none beside a
// failed read.
export function heldSummary(
  current: Summary | undefined,
  failed: boolean,
  kept: { scope: string; summary: Summary } | null,
  scope: string,
): Summary | undefined {
  if (current || failed) return current;
  return kept?.scope === scope ? kept.summary : undefined;
}

// the activity: ONE request for the newest `limit` entries, so every refresh is one consistent answer
export function feedKey(f: Filters, limit: number = LIST_START): string {
  const q = apiQuery(f);
  if (f.order === "top") {
    q.set("order", f.order);
    q.set("metric", f.metric);
  }
  q.set("limit", String(limit));
  return `/api/usage?${q.toString()}`;
}

export function exportUrl(f: Filters, what: ExportWhat, format: Format): string {
  const q = apiQuery(f);
  q.set("group_by", f.group);
  q.set("metric", f.metric);
  q.set("order", f.order);
  q.set("what", what);
  q.set("format", format);
  return `/api/usage/export?${q.toString()}`;
}

// the file name the server's Content-Disposition gives; null = it gave none
export const filenameOf = (disposition: string | null): string | null =>
  /filename="([^"/\\]+)"/.exec(disposition ?? "")?.[1] ?? null;

// the arrows over the export menu's grid of `count` buttons, `cols` a row (null = not an arrow)
export function gridStep(i: number, key: string, cols: number, count: number): number | null {
  const by = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -cols, ArrowDown: cols }[key];
  if (by === undefined) return null;
  const to = i + by;
  return to < 0 || to >= count ? i : to;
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

// ── figures ──────────────────────────────────────────────────────────────────────────────────────

// the share of the prompt's tokens that came from the cache; null when any part is unknown or there were none
export function hitRate(c: Pick<Counts, "input" | "cache_read" | "cache_write">): number | null {
  if (c.input === null || c.cache_read === null || c.cache_write === null) return null;
  const all = c.input + c.cache_read + c.cache_write;
  return all === 0 ? null : c.cache_read / all;
}

export type Figure = keyof Counts | "sessions" | "active_minutes" | "hit_rate";

// The change against the window before: a ratio (0.12 = +12 %), for the hit rate a difference in points. null = nothing
// to say: no window before, either value unknown, a ratio over 0, or — for what the counts make (a count, the hit rate) —
// a side with minutes that could not be read. Sessions and active time come from the rows themselves: always whole.
export function delta(now: Totals, before: Totals | null | undefined, figure: Figure): number | null {
  const whole = figure === "sessions" || figure === "active_minutes";
  if (!before || (!whole && (now.unread > 0 || before.unread > 0))) return null;
  const [a, b] = [figure === "hit_rate" ? hitRate(now) : now[figure], valueOf(before, figure)];
  // over 0 there is no ratio; a difference in points is still one
  if (a === null || b === null || (b === 0 && figure !== "hit_rate")) return null;
  return figure === "hit_rate" ? (a - b) * 100 : (a - b) / b;
}

export const valueOf = (t: Totals, figure: Figure): number | null => (figure === "hit_rate" ? hitRate(t) : t[figure]);

export const durationParts = (minutes: number): { h: number; m: number } => ({
  h: Math.floor(minutes / 60),
  m: minutes % 60,
});

export const signed = (ratio: number, loc: string): string =>
  new Intl.NumberFormat(loc, { style: "percent", maximumFractionDigits: 0, signDisplay: "exceptZero" }).format(ratio);

export const signedPoints = (points: number, loc: string): string =>
  new Intl.NumberFormat(loc, { maximumFractionDigits: 1, signDisplay: "exceptZero" }).format(points);

// ── what a group key is ──────────────────────────────────────────────────────────────────────────

export type KeyLabel = { kind: "none" } | { kind: "subagent"; role: string | null } | { kind: "text"; text: string };

export const shortId = (id: string): string => id.slice(0, 8);

// where a box scrolled sideways must stand to show the item (its left edge in the box's content) whole: unmoved when it
// already does; an item wider than the box starts at its left edge
export function scrollToShow(
  box: { scrollLeft: number; clientWidth: number },
  item: { left: number; width: number },
): number {
  if (item.left < box.scrollLeft || item.width > box.clientWidth) return item.left;
  return Math.max(box.scrollLeft, item.left + item.width - box.clientWidth);
}

// by session, one tmux name can stand for several sessions: those take the start of their id as well
export function tellApart(s: Summary): Summary {
  if (s.group_by !== "session") return s;
  const seen = new Map<string, number>();
  for (const g of s.groups) if (g.label != null) seen.set(g.label, (seen.get(g.label) ?? 0) + 1);
  const groups = s.groups.map((g) => {
    if (g.label == null || seen.get(g.label)! < 2) return g;
    const tag = shortId(String(g.key));
    return { ...g, name: g.label, tag, label: `${g.label} · ${tag}` };
  });
  return { ...s, groups };
}

// a type key of the API: `subagent:<role>` and `subagent` are the server's words, any other is the agent type's own key.
// A card is "#n"; a session is its tmux name, else the start of its id.
export function keyLabel(group: Group, key: string | number | null, label?: string | null): KeyLabel {
  if (key === null) return { kind: "none" };
  if (group === "card") return { kind: "text", text: `#${key}` };
  const k = String(key);
  if (group === "session") return { kind: "text", text: label ?? shortId(k) };
  if (group === "type" && k === "subagent") return { kind: "subagent", role: null };
  if (group === "type" && k.startsWith("subagent:")) return { kind: "subagent", role: k.slice("subagent:".length) };
  return { kind: "text", text: k };
}

export const cardText = (id: number | string, title: string | null | undefined): string =>
  title ? `#${id} ${title}` : `#${id}`;

const without = (f: Filters, group: Group): NoneDim[] => f.none.filter((d) => d !== group);
const noneDim = (group: Group): NoneDim | undefined => NONE_DIMS.find((d) => d === group);

// the filter a group row sets: its key, or "not attributed" for the row without one (null = it cannot be filtered to)
export function filterOfKey(f: Filters, group: Group, key: string | number | null): Partial<Filters> | null {
  if (key !== null) return { [group]: String(key), none: without(f, group) };
  const dim = noneDim(group);
  return dim ? { [dim]: "", none: [...without(f, group), dim] } : null;
}

export const keyChosen = (f: Filters, group: Group, key: string | number | null): boolean =>
  key === null ? f.none.some((d) => d === group) : f[group] === String(key);

export const clearKey = (f: Filters, group: Group): Partial<Filters> => ({ [group]: "", none: without(f, group) });

// a dropdown's value: the filter's own, or NONE for "not attributed" (no real value starts with a NUL)
export const NONE = "\u0000none";
export const selectValue = (f: Filters, dim: "type" | "project" | "column" | "model"): string =>
  f.none.some((d) => d === dim) ? NONE : f[dim];
export function selectChange(f: Filters, dim: "type" | "project" | "column" | "model", v: string): Partial<Filters> {
  if (v === NONE) return filterOfKey(f, dim, null) ?? {};
  return { [dim]: v, none: without(f, dim) };
}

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
